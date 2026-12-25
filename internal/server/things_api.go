package server

import (
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"io"
	"net/http"
	"time"

	"github.com/pcc-258/warpmesh/internal/protocol"
	"github.com/pcc-258/warpmesh/internal/things"
	"github.com/pcc-258/warpmesh/internal/trust"
)

func (s *Server) handleThings(w http.ResponseWriter, r *http.Request) {
	actor, ok := s.authenticate(r)
	if !ok {
		writeJSON(w, http.StatusUnauthorized, map[string]any{"error": "unauthorized"})
		return
	}
	if s.thingsReg == nil {
		writeJSON(w, http.StatusServiceUnavailable, map[string]any{"error": "things registry unavailable"})
		return
	}
	switch r.Method {
	case http.MethodGet:
		f := things.Filter{Room: r.URL.Query().Get("room"), GatewayID: r.URL.Query().Get("gateway")}
		if k := r.URL.Query().Get("kind"); k != "" {
			f.Kind = things.Kind(k)
		}
		list := s.thingsReg.List(f)
		visible := make([]things.Thing, 0, len(list))
		for _, t := range list {
			if s.canAccessDevice(actor, t.GatewayID) {
				visible = append(visible, t)
			}
		}
		writeJSON(w, http.StatusOK, map[string]any{"things": visible})
	case http.MethodPost:
		var t things.Thing
		dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, 2<<20))
		if err := dec.Decode(&t); err != nil {
			writeJSON(w, http.StatusBadRequest, map[string]any{"error": "invalid thing"})
			return
		}
		if t.ID == "" || t.GatewayID == "" || t.Kind == "" {
			writeJSON(w, http.StatusBadRequest, map[string]any{"error": "id, gatewayId and kind are required"})
			return
		}
		if !s.canAccessDevice(actor, t.GatewayID) {
			writeJSON(w, http.StatusForbidden, map[string]any{"error": "device not granted"})
			return
		}
		if t.AdapterID == "" {
			t.AdapterID = t.Locator.AdapterID
		}
		if err := s.thingsReg.Upsert(t); err != nil {
			writeJSON(w, http.StatusInternalServerError, map[string]any{"error": err.Error()})
			return
		}
		_ = s.reg.RecordAudit(actor, "thing.register", string(t.ID), string(t.Kind)+"@"+t.GatewayID)
		writeJSON(w, http.StatusOK, t)
	default:
		writeJSON(w, http.StatusMethodNotAllowed, map[string]any{"error": "method not allowed"})
	}
}

func (s *Server) handleThingInvoke(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		writeJSON(w, http.StatusMethodNotAllowed, map[string]any{"error": "method not allowed"})
		return
	}
	actor, ok := s.authenticate(r)
	if !ok {
		writeJSON(w, http.StatusUnauthorized, map[string]any{"error": "unauthorized"})
		return
	}
	rawBody, rerr := io.ReadAll(http.MaxBytesReader(w, r.Body, 1<<20))
	if rerr != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "read request body"})
		return
	}
	settings := s.currentSecuritySettings()
	dev, status, verr := s.verifyControlRequest(r, rawBody, settings)
	if verr != nil {
		writeJSON(w, status, map[string]any{"error": verr.Error()})
		return
	}
	var req things.InvokeRequest
	if err := json.Unmarshal(rawBody, &req); err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "invalid invoke request"})
		return
	}
	if req.ThingID == "" || req.Capability == "" {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "thingId and capability are required"})
		return
	}
	if req.RequestID == "" {
		var b [12]byte
		_, _ = rand.Read(b[:])
		req.RequestID = hex.EncodeToString(b[:])
	}
	req.Actor = actor
	if s.thingsReg == nil {
		writeJSON(w, http.StatusServiceUnavailable, map[string]any{"error": "things registry unavailable"})
		return
	}
	thing, exists := s.thingsReg.Get(req.ThingID)
	if !exists {
		writeJSON(w, http.StatusNotFound, map[string]any{"error": "thing not found"})
		return
	}
	if !s.canAccessDevice(actor, thing.GatewayID) {
		writeJSON(w, http.StatusForbidden, map[string]any{"error": "device not granted"})
		return
	}
	argsHash := things.ArgsHash(req.Capability, req.Args)
	var ticket *trust.StepUpTicket
	if req.StepUpID != "" {
		ticket = s.takeStepUpTicket(req.StepUpID, dev, req.Capability, argsHash)
	}
	riskScore, riskReasons, hardDeny := s.observeRisk(dev, req.Capability, clientIP(r), time.Now())
	if hardDeny {
		writeJSON(w, http.StatusForbidden, map[string]any{"error": "risk policy hard deny", "signals": riskReasons})
		return
	}
	if status, reasons, eerr := s.evaluateControlAction(dev, actor, req.Capability, thingRisk(thing, req.Capability), settings, argsHash, ticket, time.Now(), riskScore); eerr != nil {
		writeJSON(w, status, map[string]any{"error": eerr.Error(), "reasons": reasons, "riskSignals": riskReasons, "riskScore": riskScore})
		return
	}
	conn := s.getNode(thing.GatewayID)
	if conn == nil {
		writeJSON(w, http.StatusServiceUnavailable, map[string]any{"error": "gateway offline"})
		return
	}
	raw, err := json.Marshal(req)
	if err != nil {
		writeJSON(w, http.StatusInternalServerError, map[string]any{"error": "encode request"})
		return
	}
	wait := make(chan protocol.Message, 1)
	s.thingMu.Lock()
	if s.thingWaiters == nil {
		s.thingWaiters = make(map[string]chan protocol.Message)
	}
	s.thingWaiters[req.RequestID] = wait
	s.thingMu.Unlock()
	defer func() { s.thingMu.Lock(); delete(s.thingWaiters, req.RequestID); s.thingMu.Unlock() }()
	if err := conn.write(protocol.Message{Type: protocol.TypeThingInvoke, SessionID: req.RequestID, Data: protocol.EncodeData(raw)}); err != nil {
		writeJSON(w, http.StatusBadGateway, map[string]any{"error": "send to gateway failed"})
		return
	}
	select {
	case msg := <-wait:
		body, derr := protocol.DecodeData(msg.Data)
		if derr != nil {
			writeJSON(w, http.StatusBadGateway, map[string]any{"error": "invalid gateway response"})
			return
		}
		var res things.InvokeResult
		if jerr := json.Unmarshal(body, &res); jerr != nil {
			writeJSON(w, http.StatusBadGateway, map[string]any{"error": "invalid gateway result"})
			return
		}
		_ = s.reg.RecordAudit(actor, "thing.invoke", string(req.ThingID), req.Capability+" ok="+boolString(res.OK))
		writeJSON(w, http.StatusOK, res)
	case <-time.After(35 * time.Second):
		writeJSON(w, http.StatusGatewayTimeout, map[string]any{"error": "thing invoke timeout"})
	case <-r.Context().Done():
	}
}

func boolString(v bool) string {
	if v {
		return "true"
	}
	return "false"
}

func thingRisk(t things.Thing, capability string) things.Risk {
	for _, c := range t.Capabilities {
		if c.Name == capability {
			if c.Risk == "" {
				return things.RiskSafe
			}
			return c.Risk
		}
	}
	return things.RiskSafe
}
