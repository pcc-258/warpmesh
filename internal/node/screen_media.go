package node

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"log"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strconv"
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
	if !a.cfg.ScreenMedia || a.cfg.CaptureHelper == "" {
		return a.sendScreenMediaError(msg.SessionID, screenMediaHint(a.cfg.ScreenMedia, a.cfg.CaptureHelper))
	}
	if runtime.GOOS != "darwin" {
		return a.sendScreenMediaError(msg.SessionID, "built-in screen capture is currently implemented for macOS only")
	}
	if _, err := exec.LookPath("screencapture"); err != nil {
		return a.sendScreenMediaError(msg.SessionID, "macOS screencapture is unavailable")
	}
	if _, err := exec.LookPath("sips"); err != nil {
		return a.sendScreenMediaError(msg.SessionID, "macOS sips is unavailable")
	}
	a.stopMediaStream(msg.SessionID)
	ctx, cancel := context.WithCancel(context.Background())
	a.mu.Lock()
	a.mediaStreams[msg.SessionID] = cancel
	a.mu.Unlock()
	maxFPS := msg.MaxFPS
	if maxFPS <= 0 {
		maxFPS = 1
	}
	if maxFPS > 5 {
		maxFPS = 5
	}
	maxDim := msg.Width
	if maxDim <= 0 {
		maxDim = 1440
	}
	safeGo("screen capture", func() {
		a.captureScreenLoop(ctx, msg.SessionID, maxFPS, maxDim)
	})
	return nil
}

func (a *Node) stopMediaStream(sessionID string) {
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
		if err := a.send(protocol.Message{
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
	if !a.cfg.ScreenMedia || a.cfg.CaptureHelper == "" {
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
