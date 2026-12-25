// Package node implements the outbound device node.
package node

import (
	"context"
	"crypto/rand"
	"crypto/tls"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"log"
	"net"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"runtime"
	"runtime/debug"
	"sort"
	"strings"
	"sync"
	"time"

	"github.com/gorilla/websocket"
	"github.com/pion/webrtc/v4"

	"github.com/pcc-258/warpmesh/internal/protocol"
	"github.com/pcc-258/warpmesh/internal/things"
	"github.com/pcc-258/warpmesh/internal/version"
)

// Config configures a device node.
type Config struct {
	ServerURL       string
	Token           string
	DeviceID        string
	Name            string
	Shell           string
	DataDir         string
	Insecure        bool
	AllowPaths      []string
	Forwards        []ForwardSpec
	STUNServers     []string
	ICEServers      []webrtc.ICEServer
	Agents          []AgentSpec
	AgentWorkspaces []string
	ScreenMedia     bool
	CaptureHelper   string
	VideoFPS        int
	VideoWidth      int
	VideoBitrate    int
	VideoDevice     string
	VideoDeviceSize string
	DshPort         int
	OpenWRTURL      string
	OpenWRTUser     string
	OpenWRTPassword string
	MatterURL       string
	MQTTURL         string
	MQTTUser        string
	MQTTPassword    string
	InputHelper     string
	VNCPort         int
	UIPort          int
	UIToken         string
	UpdateService   string
	AutoVNC         bool
}

// ForwardSpec exposes a local TCP listener that reaches a port on another
// device, direct-first with server relay fallback.
type ForwardSpec struct {
	LocalPort      int    `json:"localPort"`
	TargetDeviceID string `json:"targetDeviceId"`
	TargetPort     int    `json:"targetPort"`
}

type forwardConn struct {
	mu         sync.Mutex
	conn       net.Conn
	closed     bool
	ctx        context.Context
	cancel     context.CancelFunc
	writes     chan forwardWrite
	ws         *websocket.Conn
	writing    bool
	draining   bool
	drainTimer *time.Timer
}

type forwardWrite struct {
	data  []byte
	close bool
}

const forwardDrainTimeout = 5 * time.Second

func newForwardConn(conn net.Conn, ws *websocket.Conn) *forwardConn {
	ctx, cancel := context.WithCancel(context.Background())
	return &forwardConn{conn: conn, ctx: ctx, cancel: cancel, writes: make(chan forwardWrite, 65), ws: ws}
}

// Never hold mu across network IO: Close must interrupt blocked reads/writes.
func (f *forwardConn) connection() net.Conn {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.closed {
		return nil
	}
	return f.conn
}

func (f *forwardConn) attach(conn net.Conn) bool {
	f.mu.Lock()
	if f.closed {
		f.mu.Unlock()
		_ = conn.Close()
		return false
	}
	f.conn = conn
	f.mu.Unlock()
	return true
}

func (f *forwardConn) Read(p []byte) (int, error) {
	if conn := f.connection(); conn != nil {
		return conn.Read(p)
	}
	return 0, net.ErrClosed
}

func (f *forwardConn) Write(p []byte) (int, error) {
	if conn := f.connection(); conn != nil {
		return conn.Write(p)
	}
	return 0, net.ErrClosed
}

func (f *forwardConn) Close() error {
	f.mu.Lock()
	if f.closed {
		f.mu.Unlock()
		return nil
	}
	f.closed = true
	conn := f.conn
	timer := f.drainTimer
	f.mu.Unlock()
	if timer != nil {
		timer.Stop()
	}
	if f.cancel != nil {
		f.cancel()
	}
	if conn != nil {
		return conn.Close()
	}
	return nil
}

// Preserve frame order without letting a slow TCP peer block the control loop.
// A peer exceeding the bounded backlog loses its session rather than growing RAM.
func (f *forwardConn) enqueue(data []byte) {
	f.mu.Lock()
	if f.closed || f.draining {
		f.mu.Unlock()
		return
	}
	// Reserve one slot for an EOF marker even when the data backlog is full.
	if len(f.writes) >= cap(f.writes)-1 {
		f.mu.Unlock()
		_ = f.Close()
		return
	}
	f.writes <- forwardWrite{data: data}
	f.mu.Unlock()
}

func (f *forwardConn) startWriter() {
	f.mu.Lock()
	if f.closed || f.writing {
		f.mu.Unlock()
		return
	}
	f.writing = true
	f.mu.Unlock()
	safeGo("forward writer", f.writeLoop)
}

func (f *forwardConn) isDraining() bool {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.draining
}

// Relay EOF is ordered behind all preceding data, unlike forced cancellation.
// Keep the session registered while draining so reconnect can still abort it.
func (f *forwardConn) gracefulClose(timeout time.Duration) {
	f.mu.Lock()
	if f.closed || f.draining {
		f.mu.Unlock()
		return
	}
	if !f.writing || f.conn == nil {
		f.mu.Unlock()
		_ = f.Close()
		return
	}
	f.draining = true
	f.drainTimer = time.AfterFunc(timeout, func() { _ = f.Close() })
	conn := f.conn
	f.writes <- forwardWrite{close: true}
	f.mu.Unlock()
	_ = conn.SetWriteDeadline(time.Now().Add(timeout))
}

func (f *forwardConn) writeLoop() {
	for {
		select {
		case <-f.ctx.Done():
			return
		case item := <-f.writes:
			if item.close {
				_ = f.Close()
				return
			}
			if _, err := f.Write(item.data); err != nil {
				_ = f.Close()
				return
			}
		}
	}
}

// Node maintains one control connection to the relay server.
type Node struct {
	e2eeMu            sync.Mutex
	e2eeKeys          map[string][]byte
	identity          DeviceIdentity
	cfg               Config
	uiToken           string
	startedAt         time.Time
	sessions          map[string]*TermSession
	agentSessions     map[string]*TermSession
	acpSessions       map[string]*acpSession
	codexSessions     map[string]*codexChatSession
	mediaPeerConns    map[string]*webrtc.PeerConnection
	mediaChannels     map[string]*webrtc.DataChannel
	mediaPendingICE   map[string][]webrtc.ICECandidateInit
	mediaStreams      map[string]context.CancelFunc
	uploads           map[string]*os.File
	forwards          map[string]*forwardConn
	forwardPending    map[string]chan protocol.Message
	directPending     map[string]chan struct{}
	peerConns         map[string]*webrtc.PeerConnection
	dataChannels      map[string]*webrtc.DataChannel
	browserChannels   map[string]*webrtc.DataChannel
	browserDirect     map[string]bool
	pendingCandidates map[string][]webrtc.ICECandidateInit
	localConns        map[string]net.Conn
	pendingData       map[string][][]byte
	mu                sync.Mutex
	rtcMu             sync.RWMutex
	rtcConfig         []webrtc.ICEServer
	ws                *websocket.Conn
	writeMu           sync.Mutex
	forwardListeners  map[string]*forwardListener
	things            *things.Gateway
}

type forwardListener struct {
	spec         ForwardSpec
	ln           net.Listener
	active       int
	total        int
	lastActivity time.Time
}

// New creates an node and ensures a stable device identity.
func New(cfg Config) (*Node, error) {
	if cfg.DataDir != "" {
		if err := os.MkdirAll(filepath.Join(cfg.DataDir, "uploads"), 0o755); err != nil {
			return nil, err
		}
	}
	if cfg.Token == "" && cfg.DataDir != "" {
		if raw, err := os.ReadFile(filepath.Join(cfg.DataDir, "token")); err == nil {
			cfg.Token = strings.TrimSpace(string(raw))
		}
	}
	if cfg.Token == "" {
		return nil, fmt.Errorf("device token is required; enroll with warpmesh-node enroll or pass -token")
	}
	deviceID, err := loadOrCreateID(cfg)
	if err != nil {
		return nil, err
	}
	cfg.DeviceID = deviceID
	if cfg.Name == "" {
		if hostname, err := os.Hostname(); err == nil {
			cfg.Name = hostname
		}
	}
	if cfg.Shell == "" {
		cfg.Shell = defaultShell()
	}
	if len(cfg.AllowPaths) == 0 {
		if home, err := os.UserHomeDir(); err == nil {
			// Default scope is the OS account's home plus its temp directory;
			// the OS user's own permissions remain the hard boundary.
			cfg.AllowPaths = []string{home}
			if temp := strings.TrimSpace(os.TempDir()); temp != "" && temp != home {
				cfg.AllowPaths = append(cfg.AllowPaths, temp)
			}
		}
	}
	if len(cfg.Agents) == 0 {
		cfg.Agents = defaultAgentSpecs()
	}
	if cfg.VNCPort == 0 {
		cfg.VNCPort = 5900
	}
	if cfg.UIPort > 0 && cfg.UIToken == "" && cfg.DataDir != "" {
		token, err := LoadOrCreateUIToken(cfg.DataDir)
		if err != nil {
			return nil, fmt.Errorf("load local automation token: %w", err)
		}
		cfg.UIToken = token
	}
	identity, _ := loadOrCreateDeviceIdentity(cfg.DataDir)
	a := &Node{
		identity:          identity,
		e2eeKeys:          make(map[string][]byte),
		cfg:               cfg,
		uiToken:           cfg.UIToken,
		startedAt:         time.Now(),
		sessions:          make(map[string]*TermSession),
		agentSessions:     make(map[string]*TermSession),
		acpSessions:       make(map[string]*acpSession),
		codexSessions:     make(map[string]*codexChatSession),
		mediaPeerConns:    make(map[string]*webrtc.PeerConnection),
		mediaChannels:     make(map[string]*webrtc.DataChannel),
		mediaPendingICE:   make(map[string][]webrtc.ICECandidateInit),
		mediaStreams:      make(map[string]context.CancelFunc),
		rtcConfig:         append([]webrtc.ICEServer(nil), cfg.ICEServers...),
		uploads:           make(map[string]*os.File),
		forwards:          make(map[string]*forwardConn),
		forwardPending:    make(map[string]chan protocol.Message),
		directPending:     make(map[string]chan struct{}),
		peerConns:         make(map[string]*webrtc.PeerConnection),
		dataChannels:      make(map[string]*webrtc.DataChannel),
		browserChannels:   make(map[string]*webrtc.DataChannel),
		browserDirect:     make(map[string]bool),
		pendingCandidates: make(map[string][]webrtc.ICECandidateInit),
		localConns:        make(map[string]net.Conn),
		pendingData:       make(map[string][][]byte),
		forwardListeners:  make(map[string]*forwardListener),
	}
	a.startForwardListeners()
	a.initThingsGateway()
	if cfg.UIPort > 0 {
		a.startLocalUI()
	}
	if cfg.AutoVNC {
		go a.ensureVNCServer()
	}
	return a, nil
}

// Run connects and reconnects until the process exits.
func (a *Node) Run() {
	backoff := time.Second
	for {
		started := time.Now()
		err := a.connectOnce()
		if err != nil {
			// Report the next retry delay so a log reader can tell the
			// difference between a flapping link and an unreachable server.
			log.Printf("[node] disconnected from %s after %s, retrying in %s: %v",
				a.cfg.ServerURL, time.Since(started).Round(time.Second), (backoff + backoff/5).Round(time.Second), err)
		}
		// A connection that survived this long means the network recovered;
		// restart the backoff so reconnects stay fast.
		if time.Since(started) > 60*time.Second {
			backoff = time.Second
		}
		time.Sleep(backoff + backoff/5)
		if backoff < 30*time.Second {
			backoff *= 2
		}
	}
}

func (a *Node) connectOnce() error {
	u, err := url.Parse(a.cfg.ServerURL)
	if err != nil {
		return err
	}
	a.refreshRTCConfig()

	dialer := websocket.DefaultDialer
	if a.cfg.Insecure {
		dialer.TLSClientConfig = &tls.Config{InsecureSkipVerify: true}
	}
	header := http.Header{}
	header.Set("Authorization", "Bearer "+a.cfg.Token)
	ws, _, err := dialer.Dial(u.String(), header)
	if err != nil {
		return err
	}
	a.mu.Lock()
	a.ws = ws
	a.mu.Unlock()
	defer func() {
		a.mu.Lock()
		a.ws = nil
		a.mu.Unlock()
		_ = ws.Close()
		a.cleanupSessions()
	}()

	if err := a.send(protocol.Message{
		Type:          protocol.TypeHello,
		DeviceID:      a.cfg.DeviceID,
		Name:          a.cfg.Name,
		Hostname:      a.cfg.Name,
		OS:            runtime.GOOS,
		Arch:          runtime.GOARCH,
		LANIPs:        lanIPs(),
		Capabilities:  a.capabilities(),
		UpdateService: a.cfg.UpdateService,
		Version:       version.Current().Version,
	}); err != nil {
		return err
	}
	log.Printf("node %s connected to %s", a.cfg.DeviceID, u.Host)
	a.sendThingsInventory()
	statusDone := make(chan struct{})
	defer close(statusDone)
	safeGo("device capabilities", func() {
		ticker := time.NewTicker(15 * time.Second)
		rtcTicker := time.NewTicker(5 * time.Minute)
		defer ticker.Stop()
		defer rtcTicker.Stop()
		for {
			select {
			case <-statusDone:
				return
			case <-rtcTicker.C:
				a.refreshRTCConfig()
			case <-ticker.C:
				if err := a.sendOn(ws, protocol.Message{
					Type:          protocol.TypeStatus,
					Capabilities:  a.capabilities(),
					UpdateService: a.cfg.UpdateService,
					Version:       version.Current().Version,
				}); err != nil {
					return
				}
			}
		}
	})

	for {
		var msg protocol.Message
		if err := ws.ReadJSON(&msg); err != nil {
			return err
		}
		if err := a.handleMessage(msg); err != nil {
			// Name the message: without the type and session this line is
			// impossible to attribute when several sessions run at once.
			log.Printf("[node] handle %s session=%s: %v", msg.Type, msg.SessionID, err)
		}
	}
}

// debugRTC enables the per-candidate ICE diagnostics, which are essential when
// a direct path fails to establish and pure noise otherwise. Opt in with
// DEVICE_RELAY_DEBUG_RTC=1. State transitions that an operator needs to see
// (channel open, ICE failure) stay at the default level.
var debugRTC = os.Getenv("DEVICE_RELAY_DEBUG_RTC") == "1"

// logDebug records a diagnostic line only when debugging is enabled.
func logDebug(format string, args ...any) {
	if !debugRTC {
		return
	}
	log.Printf("[node] "+format, args...)
}

// safeGo runs fn in its own goroutine and converts a panic into a logged error
// instead of letting it terminate the whole node process.
func safeGo(what string, fn func()) {
	go func() {
		defer func() {
			if r := recover(); r != nil {
				log.Printf("[node] panic in %s: %v\n%s", what, r, debug.Stack())
			}
		}()
		fn()
	}()
}

func (a *Node) handleMessage(msg protocol.Message) (err error) {
	// A malformed or hostile frame must not be able to crash the node: that
	// would drop every session on this device. Convert a panic into a logged
	// error and keep the control connection alive.
	defer func() {
		if r := recover(); r != nil {
			log.Printf("[node] panic handling %s: %v\n%s", msg.Type, r, debug.Stack())
			err = fmt.Errorf("panic handling %s: %v", msg.Type, r)
		}
	}()
	switch msg.Type {
	case protocol.TypePing:
		return a.send(protocol.Message{Type: protocol.TypePong})
	case protocol.TypeNodeUpdate:
		go a.handleUpdate(msg)
		return nil
	case protocol.TypeTermStart:
		a.e2eeRemember(msg.SessionID, msg)
		session, err := startTerminalSession(func(m protocol.Message) error {
			if m.Type == protocol.TypeTermOutput {
				raw, decodeErr := protocol.DecodeData(m.Data)
				if decodeErr != nil {
					return decodeErr
				}
				a.sendTerminalOutput(msg.SessionID, raw)
				return nil
			}
			return a.send(m)
		}, msg.SessionID, a.cfg.Shell, msg.Cols, msg.Rows)
		if err != nil {
			return a.send(protocol.Message{
				Type:      protocol.TypeTermError,
				SessionID: msg.SessionID,
				Error:     err.Error(),
			})
		}
		a.mu.Lock()
		a.sessions[msg.SessionID] = session
		a.mu.Unlock()
		return nil
	case protocol.TypeTermInput:
		data := msg.Data
		if msg.Encrypted || msg.E2EEPub != "" {
			plain, derr := a.e2eeDecrypt(&msg)
			if derr != nil {
				return derr
			}
			data = string(plain)
		}
		return a.writeSession(msg.SessionID, func(s *TermSession) error { return s.Input(data) })
	case protocol.TypeTermResize:
		a.e2eeRemember(msg.SessionID, msg)
		return a.writeSession(msg.SessionID, func(s *TermSession) error { return s.Resize(msg.Cols, msg.Rows) })
	case protocol.TypeTermStop:
		a.mu.Lock()
		session := a.sessions[msg.SessionID]
		delete(a.sessions, msg.SessionID)
		a.mu.Unlock()
		a.e2eeForget(msg.SessionID)
		if session != nil {
			return session.Close()
		}
		return nil
	case protocol.TypeAgentList:
		return a.handleAgentList(msg)
	case protocol.TypeAgentStart:
		return a.handleAgentStart(msg)
	case protocol.TypeAgentPrompt:
		return a.handleAgentPrompt(msg)
	case protocol.TypeAgentSessions:
		return a.handleAgentSessions(msg)
	case protocol.TypeAgentSessionNew:
		return a.handleAgentSessionNew(msg)
	case protocol.TypeAgentSessionResume:
		return a.handleAgentSessionResume(msg)
	case protocol.TypeAgentSessionClose:
		return a.handleAgentSessionClose(msg)
	case protocol.TypeAgentConfigSet:
		return a.handleAgentConfigSet(msg)
	case protocol.TypeAgentInput:
		return a.handleAgentInput(msg)
	case protocol.TypeAgentResize:
		return a.handleAgentResize(msg)
	case protocol.TypeAgentInterrupt:
		return a.handleAgentInterrupt(msg)
	case protocol.TypeAgentClose, protocol.TypeAgentExit:
		return a.handleAgentClose(msg)
	case protocol.TypeBrowserOpen:
		return a.handleBrowserOpen(msg)
	case protocol.TypeMediaPlay:
		return a.handleMediaPlay(msg)
	case protocol.TypeDshRequest:
		safeGo("dsh proxy", func() { a.handleDshRequest(msg) })
	case protocol.TypeThingInvoke:
		safeGo("thing invoke", func() { a.handleThingInvoke(msg) })
	case protocol.TypeScreenMediaStart:
		return a.handleScreenMediaStart(msg)
	case protocol.TypeScreenMediaDisplays:
		return a.handleScreenMediaDisplays(msg)
	case protocol.TypeScreenMediaOffer:
		safeGo("screen media offer", func() { a.handleScreenMediaOffer(msg) })
		return nil
	case protocol.TypeScreenMediaICE:
		a.handleScreenMediaICE(msg)
		return nil
	case protocol.TypeScreenMediaStop:
		a.closeScreenMedia(msg.SessionID)
		return nil
	case protocol.TypeInputPointer, protocol.TypeInputKey, protocol.TypeInputText, protocol.TypeInputScroll:
		return a.handleScreenMediaInput(msg)
	case protocol.TypeFileUpload:
		a.e2eeRemember(msg.SessionID, msg)
		name := filepath.Base(msg.Name)
		dir := filepath.Join(a.cfg.DataDir, "uploads")
		if msg.Path != "" {
			dir = msg.Path
		}
		f, err := a.openUpload(dir, name)
		if err != nil {
			return a.send(protocol.Message{Type: protocol.TypeFileError, SessionID: msg.SessionID, Error: err.Error()})
		}
		a.mu.Lock()
		previous := a.uploads[msg.SessionID]
		a.uploads[msg.SessionID] = f
		a.mu.Unlock()
		if previous != nil {
			_ = previous.Close()
		}
		return nil
	case protocol.TypeFileChunk:
		var raw []byte
		var err error
		if msg.Encrypted {
			raw, err = a.e2eeDecrypt(&msg)
		} else {
			raw, err = protocol.DecodeData(msg.Data)
		}
		if err != nil {
			a.mu.Lock()
			f := a.uploads[msg.SessionID]
			delete(a.uploads, msg.SessionID)
			a.mu.Unlock()
			if f != nil {
				_ = f.Close()
			}
			return a.send(protocol.Message{Type: protocol.TypeFileError, SessionID: msg.SessionID, Error: err.Error()})
		}
		a.mu.Lock()
		f := a.uploads[msg.SessionID]
		a.mu.Unlock()
		if f == nil {
			return nil
		}
		if _, err := f.Write(raw); err != nil {
			a.mu.Lock()
			if a.uploads[msg.SessionID] == f {
				delete(a.uploads, msg.SessionID)
			}
			a.mu.Unlock()
			_ = f.Close()
			return a.send(protocol.Message{Type: protocol.TypeFileError, SessionID: msg.SessionID, Error: err.Error()})
		}
		return nil
	case protocol.TypeFileUploadEnd, protocol.TypeFileError:
		a.mu.Lock()
		f := a.uploads[msg.SessionID]
		delete(a.uploads, msg.SessionID)
		a.mu.Unlock()
		if f == nil {
			if msg.Type == protocol.TypeFileUploadEnd {
				return a.send(protocol.Message{Type: protocol.TypeFileError, SessionID: msg.SessionID, Error: "upload session not found"})
			}
			return nil
		}
		err := f.Close()
		if msg.Type == protocol.TypeFileError {
			return err
		}
		if err != nil {
			return a.send(protocol.Message{Type: protocol.TypeFileError, SessionID: msg.SessionID, Error: err.Error()})
		}
		return a.send(protocol.Message{Type: protocol.TypeFileDone, SessionID: msg.SessionID})
	case protocol.TypeFileDownload:
		a.e2eeRemember(msg.SessionID, msg)
		// Stream in the background so a large transfer cannot block the control
		// loop, which must keep answering server pings.
		a.mu.Lock()
		ws := a.ws
		a.mu.Unlock()
		safeGo("file download", func() {
			if err := a.streamFileOn(msg, ws); err != nil {
				log.Printf("[node] stream %s: %v", msg.SessionID, err)
			}
		})
		return nil
	case protocol.TypeFileList:
		return a.handleFileList(msg)
	case protocol.TypeFileMkdir:
		return a.handleFileMkdir(msg)
	case protocol.TypeFileDelete:
		return a.handleFileDelete(msg)
	case protocol.TypeFileRename:
		return a.handleFileRename(msg)
	case protocol.TypeFileRoots:
		return a.handleFileRoots(msg)
	case protocol.TypeForwardConnect:
		return a.handleForwardTarget(msg)
	case protocol.TypeForwardOffer:
		safeGo("forward offer", func() { a.handleDirectOffer(msg) })
		return nil
	case protocol.TypeForwardAnswer:
		a.handleDirectAnswer(msg)
		return nil
	case protocol.TypeForwardICE:
		a.handleDirectICE(msg)
		return nil
	case protocol.TypeRTCOffer:
		safeGo("browser offer", func() { a.handleBrowserOffer(msg) })
		return nil
	case protocol.TypeRTCRelay:
		a.closeBrowserDirect(msg.SessionID)
		return nil
	case protocol.TypeRTCReady:
		a.startBrowserDesktop(msg.SessionID)
		return nil
	case protocol.TypeRTCStop:
		a.closeBrowserDirect(msg.SessionID)
		return nil
	case protocol.TypeRTCICE:
		a.handleBrowserICE(msg)
		return nil
	case protocol.TypeForwardDirectOK:
		return nil
	case protocol.TypeScreenStart:
		safeGo("screen link", func() { a.startScreenLink(msg.SessionID) })
		return nil
	case protocol.TypeForwardOpen, protocol.TypeForwardError:
		a.mu.Lock()
		pending := a.forwardPending[msg.SessionID]
		var failed *forwardConn
		if msg.Type == protocol.TypeForwardError {
			failed = a.forwards[msg.SessionID]
			delete(a.forwards, msg.SessionID)
		}
		a.mu.Unlock()
		if failed != nil {
			_ = failed.Close()
		}
		if pending != nil {
			select {
			case pending <- msg:
			default:
			}
		}
		return nil
	case protocol.TypeForwardData:
		raw, err := protocol.DecodeData(msg.Data)
		if err != nil {
			return err
		}
		a.mu.Lock()
		fc := a.forwards[msg.SessionID]
		a.mu.Unlock()
		if fc != nil {
			fc.enqueue(raw)
		}
		return nil
	case protocol.TypeForwardClose:
		a.mu.Lock()
		fc := a.forwards[msg.SessionID]
		a.mu.Unlock()
		if fc != nil {
			fc.gracefulClose(forwardDrainTimeout)
		}
		return nil
	}
	return nil
}

func (a *Node) writeSession(sessionID string, fn func(*TermSession) error) error {
	a.mu.Lock()
	session := a.sessions[sessionID]
	a.mu.Unlock()
	if session == nil {
		return nil
	}
	return fn(session)
}

func (a *Node) startForwardListeners() {
	for _, spec := range a.cfg.Forwards {
		if err := a.StartForward(spec); err != nil {
			log.Printf("forward %d failed: %v", spec.LocalPort, err)
		}
	}
}

// StartForward begins a dynamic local listener that relays to another device.
func (a *Node) StartForward(spec ForwardSpec) error {
	if err := validateForwardSpec(spec); err != nil {
		return err
	}
	key := fmt.Sprintf("%d", spec.LocalPort)
	a.mu.Lock()
	if _, ok := a.forwardListeners[key]; ok {
		a.mu.Unlock()
		return fmt.Errorf("forward %d already exists", spec.LocalPort)
	}
	ln, err := net.Listen("tcp", fmt.Sprintf("127.0.0.1:%d", spec.LocalPort))
	if err != nil {
		a.mu.Unlock()
		return err
	}
	a.forwardListeners[key] = &forwardListener{spec: spec, ln: ln}
	a.mu.Unlock()
	log.Printf("forward 127.0.0.1:%d -> %s:%d", spec.LocalPort, spec.TargetDeviceID, spec.TargetPort)
	go func() {
		for {
			conn, err := ln.Accept()
			if err != nil {
				return
			}
			a.mu.Lock()
			if current := a.forwardListeners[key]; current != nil {
				current.active++
				current.total++
				current.lastActivity = time.Now()
			}
			a.mu.Unlock()
			go func() {
				defer func() {
					a.mu.Lock()
					if current := a.forwardListeners[key]; current != nil && current.active > 0 {
						current.active--
						current.lastActivity = time.Now()
					}
					a.mu.Unlock()
				}()
				a.handleForwardClient(conn, spec)
			}()
		}
	}()
	return nil
}

// UpdateForward replaces the target of an existing local port and restores the
// old listener if the replacement cannot bind.
func (a *Node) UpdateForward(spec ForwardSpec) error {
	if err := validateForwardSpec(spec); err != nil {
		return err
	}
	key := fmt.Sprintf("%d", spec.LocalPort)
	a.mu.Lock()
	current := a.forwardListeners[key]
	a.mu.Unlock()
	if current == nil {
		return fmt.Errorf("forward %d not found", spec.LocalPort)
	}
	previous := current.spec
	if err := a.StopForward(spec.LocalPort); err != nil {
		return err
	}
	if err := a.StartForward(spec); err == nil {
		return nil
	} else {
		rollbackErr := a.StartForward(previous)
		if rollbackErr != nil {
			return fmt.Errorf("update forward: %w; rollback failed: %v", err, rollbackErr)
		}
		return fmt.Errorf("update forward: %w", err)
	}
}

func validateForwardSpec(spec ForwardSpec) error {
	if spec.LocalPort < 1 || spec.LocalPort > 65535 {
		return errors.New("localPort must be between 1 and 65535")
	}
	if spec.TargetPort < 1 || spec.TargetPort > 65535 {
		return errors.New("targetPort must be between 1 and 65535")
	}
	if strings.TrimSpace(spec.TargetDeviceID) == "" {
		return errors.New("targetDeviceId is required")
	}
	if len(spec.TargetDeviceID) > 200 {
		return errors.New("targetDeviceId is too long")
	}
	return nil
}

// StopForward removes a dynamic local listener.
func (a *Node) StopForward(localPort int) error {
	key := fmt.Sprintf("%d", localPort)
	a.mu.Lock()
	fwd, ok := a.forwardListeners[key]
	if ok {
		delete(a.forwardListeners, key)
	}
	a.mu.Unlock()
	if !ok {
		return fmt.Errorf("forward %d not found", localPort)
	}
	return fwd.ln.Close()
}

// ListForwards returns the active local forwarding listeners.
func (a *Node) ListForwards() []ForwardSpec {
	details := a.ListForwardDetails()
	out := make([]ForwardSpec, 0, len(details))
	for _, detail := range details {
		out = append(out, detail.ForwardSpec)
	}
	return out
}

// ForwardDetail is the local listener plus enough runtime state for the
// desktop client to show whether a link is active and how much it has been used.
type ForwardDetail struct {
	ForwardSpec
	Active       int    `json:"active"`
	Total        int    `json:"total"`
	LastActivity string `json:"lastActivity"`
}

// ListForwardDetails returns a stable, non-null snapshot for the local UI.
func (a *Node) ListForwardDetails() []ForwardDetail {
	a.mu.Lock()
	defer a.mu.Unlock()
	out := make([]ForwardDetail, 0, len(a.forwardListeners))
	for _, fwd := range a.forwardListeners {
		lastActivity := ""
		if !fwd.lastActivity.IsZero() {
			lastActivity = fwd.lastActivity.Format(time.RFC3339)
		}
		out = append(out, ForwardDetail{
			ForwardSpec:  fwd.spec,
			Active:       fwd.active,
			Total:        fwd.total,
			LastActivity: lastActivity,
		})
	}
	sort.Slice(out, func(i, j int) bool { return out[i].LocalPort < out[j].LocalPort })
	return out
}

func (a *Node) handleForwardClient(conn net.Conn, spec ForwardSpec) {
	sessionID := newSessionID()
	relayReady := make(chan protocol.Message, 2)
	directReady := make(chan struct{}, 1)
	a.mu.Lock()
	fc := newForwardConn(conn, a.ws)
	a.forwards[sessionID] = fc
	a.forwardPending[sessionID] = relayReady
	a.directPending[sessionID] = directReady
	a.mu.Unlock()
	fc.startWriter()
	defer func() {
		a.mu.Lock()
		delete(a.forwardPending, sessionID)
		delete(a.directPending, sessionID)
		a.mu.Unlock()
		a.finishForward(sessionID, fc)
	}()

	if err := a.sendOn(fc.ws, protocol.Message{
		Type:      protocol.TypeForwardConnect,
		SessionID: sessionID,
		Target:    spec.TargetDeviceID,
		Port:      spec.TargetPort,
	}); err != nil {
		_ = conn.Close()
		return
	}
	// Direct path uses WebRTC ICE; the server stays on standby to fall back.
	if err := a.startDirectOffer(sessionID, spec.TargetPort); err != nil {
		log.Printf("forward %s: direct offer failed, waiting for relay: %v", sessionID, err)
	}

	select {
	case <-fc.ctx.Done():
		return
	case msg := <-relayReady:
		if msg.Type == protocol.TypeForwardError || msg.Type == protocol.TypeForwardClose {
			_ = conn.Close()
			return
		}
	case <-directReady:
		a.mu.Lock()
		if fc.ctx.Err() != nil || a.forwards[sessionID] != fc {
			a.mu.Unlock()
			return
		}
		dc := a.dataChannels[sessionID]
		a.localConns[sessionID] = conn
		a.mu.Unlock()
		if dc == nil {
			_ = conn.Close()
			return
		}
		a.copyLocalToChannel(sessionID, conn, dc)
		return
	case <-time.After(10 * time.Second):
		_ = conn.Close()
		return
	}

	fc.startWriter()
	a.readForward(sessionID, fc)
}

func (a *Node) handleForwardTarget(msg protocol.Message) error {
	if msg.SessionID == "" || msg.Port <= 0 || msg.Port > 65535 {
		return a.send(protocol.Message{Type: protocol.TypeForwardError, SessionID: msg.SessionID, Error: "invalid forward request"})
	}
	// Reserve synchronously, before spawning: an immediately following close or
	// disconnect must cancel even a dial which has not started yet.
	a.mu.Lock()
	fc := newForwardConn(nil, a.ws)
	previous := a.forwards[msg.SessionID]
	a.forwards[msg.SessionID] = fc
	a.mu.Unlock()
	if previous != nil {
		_ = previous.Close()
	}
	safeGo("forward target", func() {
		defer a.finishForward(msg.SessionID, fc)
		dialer := net.Dialer{Timeout: 5 * time.Second}
		conn, err := dialer.DialContext(fc.ctx, "tcp", fmt.Sprintf("127.0.0.1:%d", msg.Port))
		if err != nil {
			if fc.ctx.Err() == nil {
				_ = a.sendOn(fc.ws, protocol.Message{Type: protocol.TypeForwardError, SessionID: msg.SessionID, Error: err.Error()})
			}
			return
		}
		if !fc.attach(conn) {
			return
		}
		fc.startWriter()
		if err := a.sendOn(fc.ws, protocol.Message{Type: protocol.TypeForwardOpen, SessionID: msg.SessionID}); err != nil {
			return
		}
		a.readForward(msg.SessionID, fc)
	})
	return nil
}

func (a *Node) finishForward(sessionID string, fc *forwardConn) {
	a.mu.Lock()
	if a.forwards[sessionID] == fc {
		delete(a.forwards, sessionID)
	}
	a.mu.Unlock()
	_ = fc.Close()
}

func (a *Node) readForward(sessionID string, fc *forwardConn) {
	buf := make([]byte, 32*1024)
	for {
		n, err := fc.Read(buf)
		if fc.ctx.Err() != nil {
			break
		}
		if fc.isDraining() {
			if err != nil {
				break
			}
			continue
		}
		if n > 0 {
			if serr := a.sendOn(fc.ws, protocol.Message{
				Type: protocol.TypeForwardData, SessionID: sessionID,
				Data: protocol.EncodeData(buf[:n]),
			}); serr != nil {
				break
			}
		}
		if err != nil {
			break
		}
	}
	// A TCP read-half EOF must not cancel queued writes during relay EOF drain.
	if fc.isDraining() {
		<-fc.ctx.Done()
		return
	}
	// Local IO errors/backlog overflow still need to notify the relay. Replacement
	// and reconnect already removed this exact registration.
	a.mu.Lock()
	registered := a.forwards[sessionID] == fc
	a.mu.Unlock()
	if registered {
		_ = a.sendOn(fc.ws, protocol.Message{Type: protocol.TypeForwardClose, SessionID: sessionID})
	}
}

func (a *Node) streamFileOn(msg protocol.Message, ws *websocket.Conn) error {
	send := func(v any) error { return a.sendOn(ws, v) }
	root, rel, err := a.fileRoot(msg.Path)
	if err != nil {
		return send(protocol.Message{Type: protocol.TypeFileError, SessionID: msg.SessionID, Error: err.Error()})
	}
	defer func() { _ = root.Close() }()
	f, err := root.Open(rel)
	if err != nil {
		return send(protocol.Message{Type: protocol.TypeFileError, SessionID: msg.SessionID, Error: err.Error()})
	}
	defer func() { _ = f.Close() }()

	if info, err := f.Stat(); err == nil && info.IsDir() {
		return send(protocol.Message{Type: protocol.TypeFileError, SessionID: msg.SessionID, Error: "path is a directory"})
	}

	const chunkSize = 64 * 1024
	buf := make([]byte, chunkSize)
	for {
		n, readErr := f.Read(buf)
		if n > 0 {
			payload := protocol.EncodeData(buf[:n])
			encrypted := false
			if enc, pub, ok := a.e2eeEncrypt(msg.SessionID, buf[:n]); ok {
				payload = enc
				encrypted = true
				_ = pub
			}
			if err := send(protocol.Message{
				Type: protocol.TypeFileChunk, SessionID: msg.SessionID,
				Data: payload, Encrypted: encrypted, E2EEPub: a.identity.AgreementPublicKey,
			}); err != nil {
				return err
			}
		}
		if readErr != nil {
			if errors.Is(readErr, io.EOF) {
				break
			}
			return send(protocol.Message{Type: protocol.TypeFileError, SessionID: msg.SessionID, Error: readErr.Error()})
		}
	}
	return send(protocol.Message{Type: protocol.TypeFileDone, SessionID: msg.SessionID})
}

func (a *Node) pathAllowed(path string) bool {
	if len(a.cfg.AllowPaths) == 0 {
		return true
	}
	abs, err := filepath.Abs(filepath.Clean(path))
	if err != nil {
		return false
	}
	// Resolve symlinks before comparing. A purely lexical prefix check can be
	// escaped by a symlink planted inside an allowed root that points outside
	// it, which would expose the whole filesystem.
	resolved := resolvePath(abs)
	for _, root := range a.cfg.AllowPaths {
		r, err := filepath.Abs(filepath.Clean(root))
		if err != nil {
			continue
		}
		realRoot := resolvePath(r)
		if resolved == realRoot || strings.HasPrefix(resolved, realRoot+string(filepath.Separator)) {
			return true
		}
	}
	return false
}

// resolvePath returns the real filesystem path for abs, resolving symlinks for
// the longest existing prefix. Paths that do not exist yet (an upload target,
// for example) are resolved through their nearest existing ancestor so that a
// symlinked parent directory cannot be used to escape an allowed root.
func resolvePath(abs string) string {
	current := abs
	var suffix []string
	for {
		if resolved, err := filepath.EvalSymlinks(current); err == nil {
			if len(suffix) == 0 {
				return resolved
			}
			parts := append([]string{resolved}, suffix...)
			return filepath.Join(parts...)
		} else if !errors.Is(err, fs.ErrNotExist) {
			// Permission or IO trouble: fail closed for this candidate.
			return abs
		}
		parent := filepath.Dir(current)
		if parent == current {
			return abs
		}
		suffix = append([]string{filepath.Base(current)}, suffix...)
		current = parent
	}
}

func (a *Node) handleFileList(msg protocol.Message) error {
	a.e2eeRemember(msg.SessionID, msg)
	if !a.pathAllowed(msg.Path) {
		return a.send(protocol.Message{Type: protocol.TypeFileError, SessionID: msg.SessionID, Error: "path is outside the allowed directories"})
	}
	entries, err := a.listDir(msg.Path)
	if err != nil {
		return a.send(protocol.Message{Type: protocol.TypeFileError, SessionID: msg.SessionID, Error: err.Error()})
	}
	if payload, err := json.Marshal(map[string]any{"path": msg.Path, "entries": entries}); err == nil {
		if enc, pub, ok := a.e2eeEncrypt(msg.SessionID, payload); ok {
			return a.send(protocol.Message{Type: protocol.TypeFileListResult, SessionID: msg.SessionID, Data: enc, Encrypted: true, E2EEPub: pub})
		}
	}
	return a.send(protocol.Message{Type: protocol.TypeFileListResult, SessionID: msg.SessionID, Path: msg.Path, Entries: entries})
}

func (a *Node) listDir(path string) ([]protocol.FileEntry, error) {
	raw, err := os.ReadDir(path)
	if err != nil {
		return nil, err
	}
	out := make([]protocol.FileEntry, 0, len(raw))
	for _, entry := range raw {
		info, err := entry.Info()
		if err != nil {
			continue
		}
		out = append(out, protocol.FileEntry{
			Name:    entry.Name(),
			Path:    filepath.Join(path, entry.Name()),
			IsDir:   entry.IsDir(),
			Size:    info.Size(),
			ModTime: info.ModTime().Format(time.RFC3339),
		})
	}
	sort.Slice(out, func(i, j int) bool {
		if out[i].IsDir != out[j].IsDir {
			return out[i].IsDir
		}
		return strings.ToLower(out[i].Name) < strings.ToLower(out[j].Name)
	})
	return out, nil
}

func (a *Node) handleFileMkdir(msg protocol.Message) error {
	if !a.pathAllowed(msg.Path) {
		return a.send(protocol.Message{Type: protocol.TypeFileError, SessionID: msg.SessionID, Error: "path is outside the allowed directories"})
	}
	if err := os.MkdirAll(msg.Path, 0o755); err != nil {
		return a.send(protocol.Message{Type: protocol.TypeFileError, SessionID: msg.SessionID, Error: err.Error()})
	}
	return a.send(protocol.Message{Type: protocol.TypeFileDone, SessionID: msg.SessionID})
}

func (a *Node) handleFileDelete(msg protocol.Message) error {
	if !a.pathAllowed(msg.Path) {
		return a.send(protocol.Message{Type: protocol.TypeFileError, SessionID: msg.SessionID, Error: "path is outside the allowed directories"})
	}
	if err := os.RemoveAll(msg.Path); err != nil {
		return a.send(protocol.Message{Type: protocol.TypeFileError, SessionID: msg.SessionID, Error: err.Error()})
	}
	return a.send(protocol.Message{Type: protocol.TypeFileDone, SessionID: msg.SessionID})
}

func (a *Node) handleFileRename(msg protocol.Message) error {
	if !a.pathAllowed(msg.Path) || !a.pathAllowed(msg.Target) {
		return a.send(protocol.Message{Type: protocol.TypeFileError, SessionID: msg.SessionID, Error: "path is outside the allowed directories"})
	}
	if err := os.Rename(msg.Path, msg.Target); err != nil {
		return a.send(protocol.Message{Type: protocol.TypeFileError, SessionID: msg.SessionID, Error: err.Error()})
	}
	return a.send(protocol.Message{Type: protocol.TypeFileDone, SessionID: msg.SessionID})
}

func (a *Node) handleFileRoots(msg protocol.Message) error {
	a.e2eeRemember(msg.SessionID, msg)
	roots := make([]protocol.FileEntry, 0, len(a.cfg.AllowPaths))
	for _, root := range a.cfg.AllowPaths {
		roots = append(roots, protocol.FileEntry{Name: root, Path: root, IsDir: true})
	}
	if payload, err := json.Marshal(map[string]any{"entries": roots}); err == nil {
		if enc, pub, ok := a.e2eeEncrypt(msg.SessionID, payload); ok {
			return a.send(protocol.Message{Type: protocol.TypeFileRootsResult, SessionID: msg.SessionID, Data: enc, Encrypted: true, E2EEPub: pub})
		}
	}
	return a.send(protocol.Message{Type: protocol.TypeFileRootsResult, SessionID: msg.SessionID, Entries: roots})
}

func (a *Node) send(v any) error {
	a.mu.Lock()
	ws := a.ws
	a.mu.Unlock()
	if ws == nil {
		return net.ErrClosed
	}
	return a.sendOn(ws, v)
}

// Background work belongs to its original control connection, not a reconnect.
func (a *Node) sendOn(ws *websocket.Conn, v any) error {
	a.writeMu.Lock()
	defer a.writeMu.Unlock()
	a.mu.Lock()
	current := a.ws
	a.mu.Unlock()
	if ws == nil || current != ws {
		return net.ErrClosed
	}
	return ws.WriteJSON(v)
}

func (a *Node) cleanupSessions() {
	a.mu.Lock()
	sessions := a.sessions
	agentSessions := a.agentSessions
	mediaPeerConns := a.mediaPeerConns
	mediaChannels := a.mediaChannels
	mediaStreams := a.mediaStreams
	uploads := a.uploads
	forwards := a.forwards
	peerConns := a.peerConns
	dataChannels := a.dataChannels
	browserChannels := a.browserChannels
	localConns := a.localConns
	a.sessions = make(map[string]*TermSession)
	a.agentSessions = make(map[string]*TermSession)
	a.mediaPeerConns = make(map[string]*webrtc.PeerConnection)
	a.mediaChannels = make(map[string]*webrtc.DataChannel)
	a.mediaPendingICE = make(map[string][]webrtc.ICECandidateInit)
	a.mediaStreams = make(map[string]context.CancelFunc)
	a.e2eeMu.Lock()
	a.e2eeKeys = make(map[string][]byte)
	a.e2eeMu.Unlock()
	a.uploads = make(map[string]*os.File)
	a.forwards = make(map[string]*forwardConn)
	a.peerConns = make(map[string]*webrtc.PeerConnection)
	a.dataChannels = make(map[string]*webrtc.DataChannel)
	a.browserChannels = make(map[string]*webrtc.DataChannel)
	a.browserDirect = make(map[string]bool)
	a.pendingCandidates = make(map[string][]webrtc.ICECandidateInit)
	a.localConns = make(map[string]net.Conn)
	clear(a.pendingData)
	clear(a.forwardPending)
	clear(a.directPending)
	a.mu.Unlock()
	for _, session := range sessions {
		_ = session.Close()
	}
	for _, session := range agentSessions {
		_ = session.Close()
	}
	for _, pc := range mediaPeerConns {
		_ = pc.Close()
	}
	for _, dc := range mediaChannels {
		_ = dc.Close()
	}
	for _, cancel := range mediaStreams {
		cancel()
	}
	for _, f := range uploads {
		_ = f.Close()
	}
	for _, fc := range forwards {
		_ = fc.Close()
	}
	for _, pc := range peerConns {
		_ = pc.Close()
	}
	for _, dc := range dataChannels {
		_ = dc.Close()
	}
	for _, dc := range browserChannels {
		_ = dc.Close()
	}
	for _, conn := range localConns {
		_ = conn.Close()
	}
}

func newSessionID() string {
	b := make([]byte, 16)
	if _, err := rand.Read(b); err != nil {
		panic(err)
	}
	return hex.EncodeToString(b)
}

func loadOrCreateID(cfg Config) (string, error) {
	if cfg.DeviceID != "" {
		return cfg.DeviceID, nil
	}
	path := filepath.Join(cfg.DataDir, "device-id")
	if raw, err := os.ReadFile(path); err == nil {
		if id := strings.TrimSpace(string(raw)); id != "" {
			return id, nil
		}
	}
	b := make([]byte, 8)
	if _, err := rand.Read(b); err != nil {
		return "", err
	}
	id := "dev-" + hex.EncodeToString(b)
	if cfg.DataDir != "" {
		if err := os.MkdirAll(cfg.DataDir, 0o755); err != nil {
			return "", err
		}
		if err := os.WriteFile(path, []byte(id), 0o600); err != nil {
			return "", err
		}
	}
	return id, nil
}

func lanIPs() []string {
	ifaces, err := net.Interfaces()
	if err != nil {
		return nil
	}
	var out []string
	for _, iface := range ifaces {
		addrs, err := iface.Addrs()
		if err != nil {
			continue
		}
		for _, addr := range addrs {
			ip, _, err := net.ParseCIDR(addr.String())
			if err == nil && !ip.IsLoopback() && !ip.IsLinkLocalUnicast() {
				out = append(out, ip.String())
			}
		}
	}
	return out
}

func defaultShell() string {
	if shell := os.Getenv("SHELL"); shell != "" {
		return shell
	}
	if runtime.GOOS == "windows" {
		if comspec := os.Getenv("COMSPEC"); comspec != "" {
			return comspec
		}
		return "cmd.exe"
	}
	return "/bin/sh"
}
