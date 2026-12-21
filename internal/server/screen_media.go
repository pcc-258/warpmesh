package server

import (
	"net/http"
	"sync"
	"time"

	"github.com/gorilla/websocket"

	"github.com/pcc-258/warpmesh/internal/protocol"
)

// mediaSession is the signalling transport for one native screen-media WebRTC
// session. Media itself goes direct or through TURN; this socket only carries
// SDP, ICE, input events and status while the session is being established.
type mediaSession struct {
	deviceID   string
	browser    *websocket.Conn
	traffic    *trafficRecorder
	connection string
	transport  string
	writeMu    sync.Mutex
}

func (s *mediaSession) write(msg any) error {
	s.writeMu.Lock()
	defer s.writeMu.Unlock()
	return s.browser.WriteJSON(msg)
}

func (s *Server) handleScreenMediaWS(w http.ResponseWriter, r *http.Request) {
	actor, ok := s.authorizeWS(w, r, "screen-media")
	if !ok {
		return
	}
	deviceID := r.URL.Query().Get("device")
	node := s.getNode(deviceID)
	if node == nil {
		writeJSON(w, http.StatusConflict, map[string]any{"error": "device offline"})
		return
	}
	ws, err := s.upgrader.Upgrade(w, r, nil)
	if err != nil {
		return
	}
	defer func() { _ = ws.Close() }()
	s.wsWG.Add(1)
	defer s.wsWG.Done()

	sessionID := newID()
	metricID, metricErr := s.reg.StartConnection(actor, deviceID, "", "screen-media", "webrtc", clientIP(r))
	if metricErr != nil {
		s.logf("record screen-media connection: %v", metricErr)
	}
	var traffic *trafficRecorder
	if metricErr == nil {
		traffic = newTrafficRecorder(s.reg, metricID)
	}
	sess := &mediaSession{deviceID: deviceID, browser: ws, traffic: traffic, connection: metricID, transport: "webrtc"}
	s.sessionsMu.Lock()
	s.media[sessionID] = sess
	s.sessionsMu.Unlock()
	hardenBrowserConn(ws)
	pingBrowserConn(ws, &sess.writeMu)
	_ = s.reg.RecordAudit(actor, "screen.media.start", deviceID, "")
	s.logEvent("session.start", "kind", "screen-media", "session", sessionID, "actor", actor, "device", deviceID, "ip", clientIP(r))
	startedAt := time.Now()
	defer func() {
		s.sessionsMu.Lock()
		delete(s.media, sessionID)
		s.sessionsMu.Unlock()
		_ = node.write(protocol.Message{Type: protocol.TypeScreenMediaStop, SessionID: sessionID})
		if traffic != nil {
			traffic.Close("closed")
		}
		s.logEvent("session.end",
			"kind", "screen-media",
			"session", sessionID,
			"actor", actor,
			"device", deviceID,
			"dur", time.Since(startedAt).Round(time.Millisecond).String(),
			"reason", "client-disconnected",
		)
	}()

	for {
		var msg protocol.Message
		if err := ws.ReadJSON(&msg); err != nil {
			return
		}
		switch msg.Type {
		case protocol.TypeScreenMediaStart, protocol.TypeScreenMediaStop,
			protocol.TypeScreenMediaOffer, protocol.TypeScreenMediaICE,
			protocol.TypeScreenMediaStats, protocol.TypeScreenMediaDisplays,
			protocol.TypeInputPointer, protocol.TypeInputKey, protocol.TypeInputText, protocol.TypeInputScroll:
			msg.SessionID = sessionID
			if err := node.write(msg); err != nil {
				return
			}
			if msg.Type == protocol.TypeScreenMediaStop {
				return
			}
		}
	}
}

// closeNodeMedia terminates screen-media signalling sockets when a node goes
// offline. The browser then reconnects through a fresh session.
func (s *Server) closeNodeMedia(deviceID string) {
	s.sessionsMu.Lock()
	var browsers []*websocket.Conn
	for id, sess := range s.media {
		if sess.deviceID == deviceID {
			browsers = append(browsers, sess.browser)
			delete(s.media, id)
		}
	}
	s.sessionsMu.Unlock()
	for _, ws := range browsers {
		_ = ws.Close()
	}
}
