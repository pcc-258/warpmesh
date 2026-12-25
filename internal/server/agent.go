package server

import (
	"net/http"
	"time"

	"github.com/gorilla/websocket"

	"github.com/pcc-258/warpmesh/internal/protocol"
)

// handleAgentWS is the browser/client transport for one Agent session. The
// server owns authentication, device authorization, routing and audit; the
// node owns the process and any adapter-specific protocol.
func (s *Server) handleAgentWS(w http.ResponseWriter, r *http.Request) {
	actor, ok := s.authorizeWS(w, r, "agent")
	if !ok {
		return
	}
	deviceID := r.URL.Query().Get("device")
	node := s.getNode(deviceID)
	if node == nil {
		writeJSON(w, http.StatusConflict, map[string]any{"error": "device offline"})
		return
	}
	ws, err := s.upgradeBrowser(w, r)
	if err != nil {
		return
	}
	defer func() { _ = ws.Close() }()
	s.wsWG.Add(1)
	defer s.wsWG.Done()

	sessionID := newID()
	metricID, metricErr := s.reg.StartConnection(actor, deviceID, "", "agent", "negotiating", clientIP(r))
	if metricErr != nil {
		s.logf("record agent connection: %v", metricErr)
	}
	var traffic *trafficRecorder
	if metricErr == nil {
		traffic = newTrafficRecorder(s.reg, metricID)
	}
	sess := &termSession{deviceID: deviceID, browser: ws, traffic: traffic, connection: metricID, transport: "negotiating"}
	s.sessionsMu.Lock()
	s.agents[sessionID] = sess
	s.sessionsMu.Unlock()
	hardenBrowserConn(ws)
	pingBrowserConn(ws, &sess.writeMu)
	_ = s.reg.RecordAudit(actor, "agent.start", deviceID, "")
	s.logEvent("session.start", "kind", "agent", "session", sessionID, "actor", actor, "device", deviceID, "ip", clientIP(r))
	startedAt := time.Now()
	defer func() {
		s.sessionsMu.Lock()
		delete(s.agents, sessionID)
		s.sessionsMu.Unlock()
		_ = node.write(protocol.Message{Type: protocol.TypeAgentClose, SessionID: sessionID})
		if traffic != nil {
			traffic.Close("closed")
		}
		s.logEvent("session.end",
			"kind", "agent",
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
		case protocol.TypeAgentList, protocol.TypeAgentStart, protocol.TypeAgentInput, protocol.TypeAgentPrompt,
			protocol.TypeAgentResize, protocol.TypeAgentInterrupt, protocol.TypeAgentClose,
			protocol.TypeAgentSessions, protocol.TypeAgentSessionNew, protocol.TypeAgentSessionResume,
			protocol.TypeAgentSessionClose, protocol.TypeAgentConfigSet,
			protocol.TypeBrowserOpen, protocol.TypeMediaPlay:
			msg.SessionID = sessionID
			if err := node.write(msg); err != nil {
				return
			}
			if traffic != nil && (msg.Type == protocol.TypeAgentInput || msg.Type == protocol.TypeAgentPrompt) {
				traffic.Add(int64(len(msg.Data)), 0)
			}
		}
	}
}

// closeNodeAgents terminates agent transports when a node goes offline.
func (s *Server) closeNodeAgents(deviceID string) {
	s.sessionsMu.Lock()
	var browsers []*websocket.Conn
	for id, sess := range s.agents {
		if sess.deviceID == deviceID {
			browsers = append(browsers, sess.browser)
			delete(s.agents, id)
		}
	}
	s.sessionsMu.Unlock()
	for _, ws := range browsers {
		_ = ws.Close()
	}
}
