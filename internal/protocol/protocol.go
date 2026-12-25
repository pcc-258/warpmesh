// Package protocol defines the JSON messages exchanged between the browser,
// the relay server and managed device nodes.
package protocol

import "encoding/base64"

// DeviceCapabilities reports services the node can currently offer.
// Desktop means the local VNC endpoint is reachable, not that a user session
// or operating-system capture permission has been verified.
type DeviceCapabilities struct {
	Terminal        bool   `json:"terminal"`
	Files           bool   `json:"files"`
	Desktop         bool   `json:"desktop"`
	DesktopHint     string `json:"desktopHint,omitempty"`
	Agents          bool   `json:"agents,omitempty"`
	AgentsHint      string `json:"agentsHint,omitempty"`
	ScreenMedia     bool   `json:"screenMedia,omitempty"`
	ScreenMediaHint string `json:"screenMediaHint,omitempty"`
	Browser         bool   `json:"browser,omitempty"`
	Media           bool   `json:"media,omitempty"`
	RunAs           string `json:"runAs,omitempty"`
	Home            string `json:"home,omitempty"`
	Privileged      bool   `json:"privileged,omitempty"`
	DeviceKey       string `json:"deviceKey,omitempty"`
	Fingerprint     string `json:"fingerprint,omitempty"`
	E2EEKey         string `json:"e2eeKey,omitempty"`
	E2EEFingerprint string `json:"e2eeFingerprint,omitempty"`
	DshWeb          bool   `json:"dshWeb,omitempty"`
	ThingsGateway   bool   `json:"thingsGateway,omitempty"`
}

// AgentInfo describes one agent adapter exposed by a node.
type AgentInfo struct {
	ID        string `json:"id"`
	Name      string `json:"name"`
	Kind      string `json:"kind"`
	Available bool   `json:"available"`
	Hint      string `json:"hint,omitempty"`
}

// ICEServer is one WebRTC ICE server entry returned by the control plane.
// Credentials are short-lived TURN credentials, never long-term secrets.
type ICEServer struct {
	URLs       []string `json:"urls"`
	Username   string   `json:"username,omitempty"`
	Credential string   `json:"credential,omitempty"`
}

// RTCConfig is returned by /api/rtc-config and /api/node-rtc-config.
type RTCConfig struct {
	ICEServers []ICEServer `json:"iceServers"`
	TTL        int         `json:"ttl,omitempty"`
}

// Message is the shared envelope for all WebSocket traffic.
type Message struct {
	Type string `json:"type"`

	// Node hello metadata.
	DeviceID     string              `json:"deviceId,omitempty"`
	Name         string              `json:"name,omitempty"`
	Hostname     string              `json:"hostname,omitempty"`
	OS           string              `json:"os,omitempty"`
	Arch         string              `json:"arch,omitempty"`
	LANIPs       []string            `json:"lanIPs,omitempty"`
	DirectPort   int                 `json:"directPort,omitempty"`
	Capabilities *DeviceCapabilities `json:"capabilities,omitempty"`
	Version      string              `json:"version,omitempty"`

	// Controlled Node updates use a server-issued task and a fixed download
	// path. UpdateURL is never supplied by the browser.
	UpdateID      string `json:"updateId,omitempty"`
	UpdateVersion string `json:"updateVersion,omitempty"`
	UpdateSHA256  string `json:"updateSha256,omitempty"`
	UpdateURL     string `json:"updateUrl,omitempty"`
	UpdateState   string `json:"updateState,omitempty"`
	UpdateService string `json:"updateService,omitempty"`
	UpdateError   string `json:"updateError,omitempty"`

	// Terminal and file sessions.
	SessionID string `json:"sessionId,omitempty"`
	Data      string `json:"data,omitempty"`
	Cols      int    `json:"cols,omitempty"`
	Rows      int    `json:"rows,omitempty"`
	Code      int    `json:"code,omitempty"`
	Error     string `json:"error,omitempty"`

	// File transfer.
	Size    int64  `json:"size,omitempty"`
	Path    string `json:"path,omitempty"`
	Target  string `json:"target,omitempty"`
	Port    int    `json:"port,omitempty"`
	IP      string `json:"ip,omitempty"`
	Service string `json:"service,omitempty"`

	Entries []FileEntry `json:"entries,omitempty"`

	// Agent sessions.
	AgentID         string      `json:"agentId,omitempty"`
	AgentName       string      `json:"agentName,omitempty"`
	AgentKind       string      `json:"agentKind,omitempty"`
	RemoteSessionID string      `json:"remoteSessionId,omitempty"`
	ConfigID        string      `json:"configId,omitempty"`
	ConfigValue     string      `json:"configValue,omitempty"`
	Agents          []AgentInfo `json:"agents,omitempty"`
	Seq             int64       `json:"seq,omitempty"`

	// RTC configuration pushed by the server.
	RTCConfig *RTCConfig `json:"rtcConfig,omitempty"`

	// Screen media and remote input.
	DisplayID   string        `json:"displayId,omitempty"`
	Displays    []DisplayInfo `json:"displays,omitempty"`
	X           float64       `json:"x,omitempty"`
	Y           float64       `json:"y,omitempty"`
	Width       int           `json:"width,omitempty"`
	Height      int           `json:"height,omitempty"`
	Button      int           `json:"button,omitempty"`
	Buttons     int           `json:"buttons,omitempty"`
	DeltaX      float64       `json:"deltaX,omitempty"`
	DeltaY      float64       `json:"deltaY,omitempty"`
	Modifiers   []string      `json:"modifiers,omitempty"`
	MaxFPS      int           `json:"maxFps,omitempty"`
	QualityMode string        `json:"qualityMode,omitempty"`
	Encrypted   bool          `json:"encrypted,omitempty"`
	E2EEPub     string        `json:"e2eePub,omitempty"`
	MaxBitrate  int           `json:"maxBitrate,omitempty"`
	Codec       string        `json:"codec,omitempty"`
}

// DisplayInfo describes one capturable display on a managed device.
type DisplayInfo struct {
	ID      string  `json:"id"`
	Name    string  `json:"name,omitempty"`
	Width   int     `json:"width"`
	Height  int     `json:"height"`
	Primary bool    `json:"primary,omitempty"`
	Scale   float64 `json:"scale,omitempty"`
}

// FileEntry describes one file system object on a managed device.
type FileEntry struct {
	Name    string `json:"name"`
	Path    string `json:"path"`
	IsDir   bool   `json:"isDir"`
	Size    int64  `json:"size"`
	ModTime string `json:"modTime"`
}

// Message types used by nodes, the server and the web UI.
const (
	TypeHello           = "hello"
	TypeStatus          = "device:status"
	TypeThingInvoke     = "thing:invoke"
	TypeThingResult     = "thing:result"
	TypeThingsInventory = "things:inventory"

	TypeDshRequest  = "dsh:request"
	TypeDshResponse = "dsh:response"

	TypePing            = "ping"
	TypePong            = "pong"
	TypeTermStart       = "terminal:start"
	TypeTermOutput      = "terminal:output"
	TypeTermInput       = "terminal:input"
	TypeTermResize      = "terminal:resize"
	TypeTermStop        = "terminal:stop"
	TypeTermExit        = "terminal:exit"
	TypeTermError       = "terminal:error"
	TypeFileUpload      = "file:upload:start"
	TypeFileChunk       = "file:chunk"
	TypeFileUploadEnd   = "file:upload:done"
	TypeFileDownload    = "file:download"
	TypeFileDone        = "file:done"
	TypeFileError       = "file:error"
	TypeFileList        = "file:list"
	TypeFileListResult  = "file:list:result"
	TypeFileMkdir       = "file:mkdir"
	TypeFileDelete      = "file:delete"
	TypeFileRename      = "file:rename"
	TypeFileRoots       = "file:roots"
	TypeFileRootsResult = "file:roots:result"
	TypeForwardConnect  = "forward:connect"
	TypeForwardOpen     = "forward:open"
	TypeForwardData     = "forward:data"
	TypeForwardClose    = "forward:close"
	TypeForwardError    = "forward:error"
	TypeForwardOffer    = "forward:offer"
	TypeForwardAnswer   = "forward:answer"
	TypeForwardICE      = "forward:ice"
	TypeForwardDirectOK = "forward:direct-ok"
	TypeRTCOffer        = "rtc:offer"
	TypeRTCAnswer       = "rtc:answer"
	TypeRTCICE          = "rtc:ice"
	TypeRTCDirectOK     = "rtc:direct-ok"
	TypeRTCDirectError  = "rtc:direct-error"
	TypeRTCFallback     = "rtc:fallback"
	TypeRTCRelay        = "rtc:relay"
	TypeRTCReady        = "rtc:ready"
	TypeRTCStop         = "rtc:stop"
	TypeScreenStart     = "screen:start"
	TypeScreenError     = "screen:error"
	TypeNodeUpdate      = "node:update"
	TypeNodeUpdateState = "node:update:state"

	// Agent sessions.
	TypeAgentList           = "agent:list"
	TypeAgentListResult     = "agent:list:result"
	TypeAgentStart          = "agent:start"
	TypeAgentStarted        = "agent:started"
	TypeAgentInput          = "agent:input"
	TypeAgentPrompt         = "agent:prompt"
	TypeAgentMessage        = "agent:message"
	TypeAgentSessions       = "agent:sessions"
	TypeAgentSessionsResult = "agent:sessions:result"
	TypeAgentSessionNew     = "agent:session:new"
	TypeAgentSessionResume  = "agent:session:resume"
	TypeAgentSessionClose   = "agent:session:close"
	TypeAgentSessionState   = "agent:session:state"
	TypeAgentConfigSet      = "agent:config:set"
	TypeAgentOutput         = "agent:output"
	TypeAgentResize         = "agent:resize"
	TypeAgentInterrupt      = "agent:interrupt"
	TypeAgentClose          = "agent:close"
	TypeAgentExit           = "agent:exit"
	TypeAgentError          = "agent:error"

	// Node-side simple actions.
	TypeBrowserOpen = "browser:open"
	TypeMediaPlay   = "media:play"
	TypeRPCResult   = "rpc:result"

	// Native screen media (WebRTC video + input data channel).
	TypeScreenMediaStart          = "screen-media:start"
	TypeScreenMediaStop           = "screen-media:stop"
	TypeScreenMediaOffer          = "screen-media:offer"
	TypeScreenMediaAnswer         = "screen-media:answer"
	TypeScreenMediaICE            = "screen-media:ice"
	TypeScreenMediaReady          = "screen-media:ready"
	TypeScreenMediaError          = "screen-media:error"
	TypeScreenMediaStats          = "screen-media:stats"
	TypeScreenMediaDisplays       = "screen-media:displays"
	TypeScreenMediaDisplaysResult = "screen-media:displays:result"
	TypeScreenMediaFrame          = "screen-media:frame"
	TypeInputPointer              = "input:pointer"
	TypeInputKey                  = "input:key"
	TypeInputText                 = "input:text"
	TypeInputScroll               = "input:scroll"
)

// EncodeData base64-encodes raw bytes for JSON transport.
func EncodeData(raw []byte) string {
	return base64.StdEncoding.EncodeToString(raw)
}

// DecodeData decodes base64 data from a message.
func DecodeData(data string) ([]byte, error) {
	return base64.StdEncoding.DecodeString(data)
}
