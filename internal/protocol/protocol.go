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
	AgentID   string      `json:"agentId,omitempty"`
	AgentName string      `json:"agentName,omitempty"`
	AgentKind string      `json:"agentKind,omitempty"`
	Agents    []AgentInfo `json:"agents,omitempty"`
	Seq       int64       `json:"seq,omitempty"`

	// RTC configuration pushed by the server.
	RTCConfig *RTCConfig `json:"rtcConfig,omitempty"`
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
	TypeAgentList       = "agent:list"
	TypeAgentListResult = "agent:list:result"
	TypeAgentStart      = "agent:start"
	TypeAgentStarted    = "agent:started"
	TypeAgentInput      = "agent:input"
	TypeAgentOutput     = "agent:output"
	TypeAgentResize     = "agent:resize"
	TypeAgentInterrupt  = "agent:interrupt"
	TypeAgentClose      = "agent:close"
	TypeAgentExit       = "agent:exit"
	TypeAgentError      = "agent:error"

	// Node-side simple actions.
	TypeBrowserOpen = "browser:open"
	TypeMediaPlay   = "media:play"
	TypeRPCResult   = "rpc:result"
)

// EncodeData base64-encodes raw bytes for JSON transport.
func EncodeData(raw []byte) string {
	return base64.StdEncoding.EncodeToString(raw)
}

// DecodeData decodes base64 data from a message.
func DecodeData(data string) ([]byte, error) {
	return base64.StdEncoding.DecodeString(data)
}
