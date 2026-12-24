package node

import (
	"bufio"
	"context"
	"encoding/base64"
	"encoding/binary"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"time"

	"github.com/pion/webrtc/v4"

	"github.com/pcc-258/warpmesh/internal/protocol"
)

func (a *Node) sendScreenMediaError(sessionID, message string) error {
	return a.send(protocol.Message{
		Type:      protocol.TypeScreenMediaError,
		SessionID: sessionID,
		Error:     message,
	})
}

func (a *Node) handleScreenMediaStart(msg protocol.Message) error {
	helper := a.captureHelperPath()
	if !a.cfg.ScreenMedia || (a.cfg.CaptureHelper == "" && helper == "") {
		return a.sendScreenMediaError(msg.SessionID, screenMediaHint(a.cfg.ScreenMedia, a.cfg.CaptureHelper))
	}
	if helper == "" && runtime.GOOS != "darwin" {
		return a.sendScreenMediaError(msg.SessionID, "screen capture helper is unavailable; install warpmesh-capture on this node")
	}
	if helper == "" {
		if _, err := exec.LookPath("screencapture"); err != nil {
			return a.sendScreenMediaError(msg.SessionID, "macOS screencapture is unavailable")
		}
		if _, err := exec.LookPath("sips"); err != nil {
			return a.sendScreenMediaError(msg.SessionID, "macOS sips is unavailable")
		}
	}
	a.stopMediaStream(msg.SessionID)
	a.e2eeRemember(msg.SessionID, msg)
	ctx, cancel := context.WithCancel(context.Background())
	a.mu.Lock()
	a.mediaStreams[msg.SessionID] = cancel
	a.mu.Unlock()
	maxFPS := msg.MaxFPS
	if maxFPS <= 0 {
		maxFPS = 24
	}
	if maxFPS > 60 {
		maxFPS = 60
	}
	maxDim := msg.Width
	if maxDim <= 0 {
		maxDim = 1440
	}
	if maxDim > 3840 {
		maxDim = 3840
	}
	if a.usesCaptureHelper() {
		mode := msg.QualityMode
		if mode != "fluency" && mode != "clarity" {
			mode = "auto"
		}
		safeGo("screen capture helper", func() {
			a.captureWithHelper(ctx, msg.SessionID, maxFPS, maxDim, mode)
		})
	} else {
		safeGo("screen capture", func() {
			a.captureScreenLoop(ctx, msg.SessionID, maxFPS, maxDim)
		})
	}
	return nil
}

func executableFile(path string) bool {
	if path == "" {
		return false
	}
	info, err := os.Stat(path)
	return err == nil && !info.IsDir() && info.Mode()&0o111 != 0
}

// captureHelperPath resolves an explicit helper or, on Windows/Linux, the
// cross-platform warpmesh-capture helper from PATH or beside the node binary.
func (a *Node) captureHelperPath() string {
	if a.cfg.CaptureHelper != "" && a.cfg.CaptureHelper != "builtin" {
		if executableFile(a.cfg.CaptureHelper) {
			return a.cfg.CaptureHelper
		}
		return ""
	}
	if runtime.GOOS == "darwin" {
		return ""
	}
	name := "warpmesh-capture"
	if runtime.GOOS == "windows" {
		name += ".exe"
	}
	if p, err := exec.LookPath(name); err == nil && executableFile(p) {
		return p
	}
	if exe, err := os.Executable(); err == nil {
		candidate := filepath.Join(filepath.Dir(exe), name)
		if executableFile(candidate) {
			return candidate
		}
	}
	if exe, err := os.Executable(); err == nil {
		candidate := filepath.Join(filepath.Dir(exe), "..", "lib", "warpmesh", name)
		if executableFile(candidate) {
			return candidate
		}
	}
	if runtime.GOOS != "windows" {
		for _, candidate := range []string{"/usr/local/bin/warpmesh-capture", "/usr/bin/warpmesh-capture"} {
			if executableFile(candidate) {
				return candidate
			}
		}
	}
	return ""
}

func (a *Node) usesCaptureHelper() bool { return a.captureHelperPath() != "" }

// captureWithHelper reads length-prefixed JPEG frames from the native
// ScreenCaptureKit helper and adapts JPEG quality to the relay write latency.
func (a *Node) captureWithHelper(ctx context.Context, sessionID string, maxFPS, maxDim int, mode string) {
	helper := a.captureHelperPath()
	quality := 0.72
	scale := 1.0
	cmd := exec.CommandContext(ctx, helper,
		"--fps", strconv.Itoa(maxFPS),
		"--width", strconv.Itoa(maxDim),
		"--quality", fmt.Sprintf("%.2f", quality),
		"--scale", fmt.Sprintf("%.2f", scale),
	)
	stdout, err := cmd.StdoutPipe()
	if err != nil {
		_ = a.sendScreenMediaError(sessionID, "capture helper stdout: "+err.Error())
		return
	}
	stdin, err := cmd.StdinPipe()
	if err != nil {
		_ = a.sendScreenMediaError(sessionID, "capture helper stdin: "+err.Error())
		return
	}
	stderr, _ := cmd.StderrPipe()
	if err := cmd.Start(); err != nil {
		_ = a.sendScreenMediaError(sessionID, "capture helper start: "+err.Error())
		return
	}
	defer func() {
		_ = stdin.Close()
		if cmd.Process != nil {
			_ = cmd.Process.Kill()
		}
		_, _ = io.Copy(io.Discard, stdout)
		_ = cmd.Wait()
	}()
	if stderr != nil {
		go func() {
			scanner := bufio.NewScanner(stderr)
			for scanner.Scan() {
				line := strings.TrimSpace(scanner.Text())
				if line != "" {
					log.Printf("[screen-media] %s", line)
				}
			}
		}()
	}
	reader := bufio.NewReaderSize(stdout, 2<<20)
	currentFPS := maxFPS
	lastAdjust := time.Now()
	congestStreak, spareStreak := 0, 0
	apply := func() {
		// Helper applies the three knobs live; keep commands ordered and sparse.
		_, _ = fmt.Fprintf(stdin, "fps %d\nquality %.2f\nscale %.2f\n", currentFPS, quality, scale)
		lastAdjust = time.Now()
	}
	for {
		if ctx.Err() != nil {
			return
		}
		var length uint32
		if err := binary.Read(reader, binary.BigEndian, &length); err != nil {
			if ctx.Err() == nil {
				_ = a.sendScreenMediaError(sessionID, "capture helper stopped: "+err.Error())
			}
			return
		}
		if length == 0 || length > 8<<20 {
			_ = a.sendScreenMediaError(sessionID, "capture helper returned invalid frame size")
			return
		}
		frame := make([]byte, int(length))
		if _, err := io.ReadFull(reader, frame); err != nil {
			if ctx.Err() == nil {
				_ = a.sendScreenMediaError(sessionID, "capture helper frame read: "+err.Error())
			}
			return
		}
		started := time.Now()
		if enc, pub, ok := a.e2eeEncrypt(sessionID, frame); ok {
			if err := a.send(protocol.Message{Type: protocol.TypeScreenMediaFrame, SessionID: sessionID, Data: enc, Encrypted: true, E2EEPub: pub}); err != nil {
				return
			}
		} else if err := a.send(protocol.Message{
			Type:      protocol.TypeScreenMediaFrame,
			SessionID: sessionID,
			Data:      protocol.EncodeData(frame),
		}); err != nil {
			return
		}
		sendDelay := time.Since(started)
		interval := time.Second / time.Duration(currentFPS)
		changed := false
		congested := sendDelay > interval*12/10
		spare := sendDelay < interval*5/10
		switch {
		case congested:
			spareStreak = 0
			congestStreak++
		case spare:
			congestStreak = 0
			spareStreak++
		default:
			congestStreak, spareStreak = 0, 0
		}
		if congested && congestStreak >= 2 && time.Since(lastAdjust) > 120*time.Millisecond {
			congestStreak = 0
			if mode == "auto" || mode == "fluency" {
				// 自动/流畅优先: sacrifice resolution first, then quality, keep FPS up.
				switch {
				case scale > 0.25:
					scale = max(0.25, scale-0.10)
				case quality > 0.40:
					quality = max(0.35, quality-0.06)
				case currentFPS > 12:
					currentFPS = max(12, currentFPS-4)
				case currentFPS > 6:
					currentFPS = max(6, currentFPS-2)
				}
			} else {
				// 高清优先: sacrifice FPS first, then compression quality; resolution last.
				switch {
				case currentFPS > 6:
					currentFPS = max(6, currentFPS-4)
				case quality > 0.50:
					quality = max(0.45, quality-0.06)
				case scale > 0.40:
					scale = max(0.40, scale-0.08)
				case currentFPS > 3:
					currentFPS = max(3, currentFPS-1)
				}
			}
			changed = true
		} else if spare && spareStreak >= 6 && time.Since(lastAdjust) > 300*time.Millisecond {
			spareStreak = 0
			if mode == "auto" || mode == "fluency" {
				// 自动/流畅优先: restore FPS first, then quality, then resolution.
				switch {
				case currentFPS < maxFPS:
					currentFPS = min(maxFPS, currentFPS+4)
				case quality < 0.85:
					quality = min(0.85, quality+0.04)
				case scale < 1.0:
					scale = min(1.0, scale+0.05)
				}
			} else {
				// 高清优先: restore resolution first, then quality, then FPS.
				switch {
				case scale < 1.0:
					scale = min(1.0, scale+0.05)
				case quality < 0.85:
					quality = min(0.85, quality+0.04)
				case currentFPS < maxFPS:
					currentFPS = min(maxFPS, currentFPS+2)
				}
			}
			changed = true
		}
		if changed {
			apply()
		}
	}
}
func (a *Node) stopMediaStream(sessionID string) {
	a.e2eeForget(sessionID)
	a.mu.Lock()
	cancel := a.mediaStreams[sessionID]
	delete(a.mediaStreams, sessionID)
	a.mu.Unlock()
	if cancel != nil {
		cancel()
	}
}

func (a *Node) captureScreenLoop(ctx context.Context, sessionID string, maxFPS, maxDim int) {
	dir, err := os.MkdirTemp("", "warpmesh-screen-*")
	if err != nil {
		_ = a.sendScreenMediaError(sessionID, "create capture temp dir: "+err.Error())
		return
	}
	defer func() { _ = os.RemoveAll(dir) }()
	raw := filepath.Join(dir, "raw.jpg")
	small := filepath.Join(dir, "small.jpg")
	interval := time.Second / time.Duration(maxFPS)
	for {
		if ctx.Err() != nil {
			return
		}
		started := time.Now()
		capture := exec.CommandContext(ctx, "screencapture", "-x", "-t", "jpg", "-m", raw)
		if output, err := capture.CombinedOutput(); err != nil {
			if ctx.Err() == nil {
				_ = a.sendScreenMediaError(sessionID, "screen capture failed: "+string(output))
			}
			return
		}
		resize := exec.CommandContext(ctx, "sips", "-Z", strconv.Itoa(maxDim), raw, "--out", small)
		if output, err := resize.CombinedOutput(); err != nil {
			if ctx.Err() == nil {
				_ = a.sendScreenMediaError(sessionID, "screen resize failed: "+string(output))
			}
			return
		}
		jpeg, err := os.ReadFile(small)
		if err != nil {
			if ctx.Err() == nil {
				_ = a.sendScreenMediaError(sessionID, "read screen frame: "+err.Error())
			}
			return
		}
		if ctx.Err() != nil {
			return
		}
		if enc, pub, ok := a.e2eeEncrypt(sessionID, jpeg); ok {
			if err := a.send(protocol.Message{Type: protocol.TypeScreenMediaFrame, SessionID: sessionID, Data: enc, Encrypted: true, E2EEPub: pub}); err != nil {
				return
			}
		} else if err := a.send(protocol.Message{
			Type:      protocol.TypeScreenMediaFrame,
			SessionID: sessionID,
			Data:      protocol.EncodeData(jpeg),
		}); err != nil {
			return
		}
		wait := interval - time.Since(started)
		if wait > 0 {
			select {
			case <-ctx.Done():
				return
			case <-time.After(wait):
			}
		}
	}
}

func (a *Node) handleScreenMediaDisplays(msg protocol.Message) error {
	if !a.cfg.ScreenMedia || (a.cfg.CaptureHelper == "" && a.captureHelperPath() == "") {
		return a.sendScreenMediaError(msg.SessionID, screenMediaHint(a.cfg.ScreenMedia, a.cfg.CaptureHelper))
	}
	return a.send(protocol.Message{
		Type:      protocol.TypeScreenMediaDisplaysResult,
		SessionID: msg.SessionID,
		Displays:  []protocol.DisplayInfo{},
	})
}

// handleScreenMediaOffer answers a browser/Flutter WebRTC offer. The skeleton
// establishes the data channel and ICE/DTLS path; the capture pipeline adds the
// video track to the same peer connection.
func (a *Node) handleScreenMediaOffer(msg protocol.Message) {
	if msg.Data == "" {
		_ = a.sendScreenMediaError(msg.SessionID, "missing screen-media offer")
		return
	}
	raw, err := base64.StdEncoding.DecodeString(msg.Data)
	if err != nil {
		_ = a.sendScreenMediaError(msg.SessionID, "invalid screen-media offer encoding")
		return
	}
	var offer webrtc.SessionDescription
	if err := json.Unmarshal(raw, &offer); err != nil {
		_ = a.sendScreenMediaError(msg.SessionID, "invalid screen-media offer")
		return
	}
	pc, err := webrtc.NewPeerConnection(webrtc.Configuration{ICEServers: a.iceServers()})
	if err != nil {
		_ = a.sendScreenMediaError(msg.SessionID, err.Error())
		return
	}
	a.mu.Lock()
	previous := a.mediaPeerConns[msg.SessionID]
	previousDC := a.mediaChannels[msg.SessionID]
	a.mediaPeerConns[msg.SessionID] = pc
	delete(a.mediaChannels, msg.SessionID)
	a.mu.Unlock()
	if previousDC != nil {
		_ = previousDC.Close()
	}
	if previous != nil {
		_ = previous.Close()
	}

	pc.OnICECandidate(func(candidate *webrtc.ICECandidate) {
		if candidate == nil {
			return
		}
		rawCandidate, err := json.Marshal(candidate.ToJSON())
		if err != nil {
			return
		}
		_ = a.send(protocol.Message{
			Type:      protocol.TypeScreenMediaICE,
			SessionID: msg.SessionID,
			Data:      protocol.EncodeData(rawCandidate),
		})
	})
	pc.OnICEConnectionStateChange(func(state webrtc.ICEConnectionState) {
		log.Printf("[node] screen-media %s: ice state %s", msg.SessionID, state)
		if state == webrtc.ICEConnectionStateFailed {
			_ = a.sendScreenMediaError(msg.SessionID, "ICE connection failed")
			a.closeScreenMedia(msg.SessionID)
		}
	})
	pc.OnDataChannel(func(dc *webrtc.DataChannel) {
		a.setupScreenMediaDataChannel(msg.SessionID, dc)
	})
	if strings.Contains(offer.SDP, "m=video") {
		track, terr := webrtc.NewTrackLocalStaticSample(webrtc.RTPCodecCapability{MimeType: webrtc.MimeTypeH264, ClockRate: 90000, SDPFmtpLine: "packetization-mode=1;profile-level-id=42e01f"}, "screen-video", "warpmesh-"+msg.SessionID)
		if terr != nil {
			_ = a.sendScreenMediaError(msg.SessionID, "create H264 video track: "+terr.Error())
		} else if _, aerr := pc.AddTrack(track); aerr != nil {
			_ = a.sendScreenMediaError(msg.SessionID, "add H264 video track: "+aerr.Error())
		} else {
			pc.OnConnectionStateChange(func(state webrtc.PeerConnectionState) {
				log.Printf("[node] screen-media %s: peer connection state %s", msg.SessionID, state)
				if state == webrtc.PeerConnectionStateConnected {
					ctx, cancel := context.WithCancel(context.Background())
					a.mu.Lock()
					if old := a.mediaStreams[msg.SessionID]; old != nil {
						old()
					}
					a.mediaStreams[msg.SessionID] = cancel
					a.mu.Unlock()
					safeGo("webrtc h264 video", func() { a.startWebRTCVideo(ctx, msg.SessionID, track) })
				}
			})
		}
	}

	if err := pc.SetRemoteDescription(offer); err != nil {
		_ = a.sendScreenMediaError(msg.SessionID, "set remote offer: "+err.Error())
		a.closeScreenMedia(msg.SessionID)
		return
	}
	a.flushScreenMediaCandidates(msg.SessionID, pc)
	answer, err := pc.CreateAnswer(nil)
	if err == nil {
		err = pc.SetLocalDescription(answer)
	}
	if err != nil {
		_ = a.sendScreenMediaError(msg.SessionID, "create answer: "+err.Error())
		a.closeScreenMedia(msg.SessionID)
		return
	}
	local := pc.LocalDescription()
	if local == nil {
		_ = a.sendScreenMediaError(msg.SessionID, "screen-media answer was not created")
		a.closeScreenMedia(msg.SessionID)
		return
	}
	encoded, err := json.Marshal(local)
	if err != nil {
		_ = a.sendScreenMediaError(msg.SessionID, err.Error())
		a.closeScreenMedia(msg.SessionID)
		return
	}
	if err := a.send(protocol.Message{
		Type:      protocol.TypeScreenMediaAnswer,
		SessionID: msg.SessionID,
		Data:      protocol.EncodeData(encoded),
	}); err != nil {
		a.closeScreenMedia(msg.SessionID)
	}
}

func (a *Node) setupScreenMediaDataChannel(sessionID string, dc *webrtc.DataChannel) {
	a.mu.Lock()
	a.mediaChannels[sessionID] = dc
	a.mu.Unlock()
	dc.OnOpen(func() {
		_ = a.send(protocol.Message{Type: protocol.TypeScreenMediaReady, SessionID: sessionID})
	})
	dc.OnMessage(func(message webrtc.DataChannelMessage) {
		var input protocol.Message
		if err := json.Unmarshal(message.Data, &input); err != nil {
			return
		}
		input.SessionID = sessionID
		_ = a.handleScreenMediaInput(input)
	})
}

func (a *Node) handleScreenMediaICE(msg protocol.Message) {
	raw, err := protocol.DecodeData(msg.Data)
	if err != nil {
		return
	}
	var candidate webrtc.ICECandidateInit
	if err := json.Unmarshal(raw, &candidate); err != nil {
		return
	}
	a.mu.Lock()
	pc := a.mediaPeerConns[msg.SessionID]
	ready := pc != nil && pc.RemoteDescription() != nil
	if !ready {
		a.mediaPendingICE[msg.SessionID] = append(a.mediaPendingICE[msg.SessionID], candidate)
		a.mu.Unlock()
		return
	}
	a.mu.Unlock()
	if err := pc.AddICECandidate(candidate); err != nil {
		log.Printf("[node] screen-media candidate: %v", err)
	}
}

func (a *Node) flushScreenMediaCandidates(sessionID string, pc *webrtc.PeerConnection) {
	a.mu.Lock()
	pending := a.mediaPendingICE[sessionID]
	delete(a.mediaPendingICE, sessionID)
	a.mu.Unlock()
	for _, candidate := range pending {
		if err := pc.AddICECandidate(candidate); err != nil {
			log.Printf("[node] screen-media candidate: %v", err)
		}
	}
}

func (a *Node) closeScreenMedia(sessionID string) {
	a.stopMediaStream(sessionID)
	a.mu.Lock()
	pc := a.mediaPeerConns[sessionID]
	dc := a.mediaChannels[sessionID]
	delete(a.mediaPeerConns, sessionID)
	delete(a.mediaChannels, sessionID)
	delete(a.mediaPendingICE, sessionID)
	a.mu.Unlock()
	if dc != nil {
		_ = dc.Close()
	}
	if pc != nil {
		_ = pc.Close()
	}
}

func (a *Node) handleScreenMediaInput(msg protocol.Message) error {
	if msg.Encrypted || (msg.E2EEPub != "" && msg.Type == protocol.TypeInputText) {
		if plain, derr := a.e2eeDecrypt(&msg); derr == nil {
			msg.Data = string(plain)
		} else if msg.Encrypted {
			return nil
		}
	}
	if a.cfg.InputHelper == "" || runtime.GOOS != "darwin" {
		return a.send(protocol.Message{
			Type:      protocol.TypeScreenMediaError,
			SessionID: msg.SessionID,
			Error:     "remote input helper is not configured",
		})
	}
	var args []string
	switch msg.Type {
	case protocol.TypeInputPointer:
		mode := msg.Data
		if mode == "" {
			mode = "click"
		}
		button := msg.Button
		if button <= 0 {
			button = 1
		}
		args = []string{"pointer", mode, strconv.FormatFloat(msg.X, 'f', 6, 64), strconv.FormatFloat(msg.Y, 'f', 6, 64), strconv.Itoa(button)}
	case protocol.TypeInputScroll:
		args = []string{"scroll", strconv.FormatFloat(msg.DeltaX, 'f', 2, 64), strconv.FormatFloat(msg.DeltaY, 'f', 2, 64)}
	case protocol.TypeInputText:
		args = []string{"text", base64.StdEncoding.EncodeToString([]byte(msg.Data))}
	case protocol.TypeInputKey:
		args = []string{"key", msg.Data}
	default:
		return nil
	}
	cmd := exec.Command(a.cfg.InputHelper, args...)
	if output, err := cmd.CombinedOutput(); err != nil {
		return a.send(protocol.Message{
			Type:      protocol.TypeScreenMediaError,
			SessionID: msg.SessionID,
			Error:     fmt.Sprintf("input helper: %v %s", err, string(output)),
		})
	}
	return nil
}
