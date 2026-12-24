package server

import (
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"net/http"
	"time"

	"github.com/pcc-258/warpmesh/internal/things"
	"github.com/pcc-258/warpmesh/internal/trust"
)

type stepUpRequestRecord struct {
	ID         string         `json:"stepUpId"`
	ThingID    string         `json:"thingId"`
	Capability string         `json:"capability"`
	ArgsHash   string         `json:"argsHash"`
	ExpiresAt  string         `json:"expiresAt"`
	Method     string         `json:"method"`
	Args       map[string]any `json:"args,omitempty"`
}

func newStepUpID() string {
	var b [16]byte
	_, _ = rand.Read(b[:])
	return "su-" + hex.EncodeToString(b[:])
}

// handleStepUpRequest lets the control agent describe the exact action that
// needs approval. It creates no ticket; a human-approved device must call
// /api/security/step-up/approve with the same id and an Ed25519 signature.
func (s *Server) handleStepUpRequest(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		writeJSON(w, http.StatusMethodNotAllowed, map[string]any{"error": "method not allowed"})
		return
	}
	if _, ok := s.authenticate(r); !ok {
		writeJSON(w, http.StatusUnauthorized, map[string]any{"error": "unauthorized"})
		return
	}
	var req struct {
		ThingID    string         `json:"thingId"`
		Capability string         `json:"capability"`
		Args       map[string]any `json:"args"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<20)).Decode(&req); err != nil || req.ThingID == "" || req.Capability == "" {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "thingId and capability are required"})
		return
	}
	settings := s.currentSecuritySettings()
	id := newStepUpID()
	reqHash := things.ArgsHash(req.Capability, req.Args)
	rec := stepUpRequestRecord{ID: id, ThingID: req.ThingID, Capability: req.Capability, ArgsHash: reqHash, ExpiresAt: time.Now().Add(5 * time.Minute).UTC().Format(time.RFC3339), Method: "biometric+security_questions", Args: req.Args}
	s.stepUpMu.Lock()
	if s.stepUpPending == nil {
		s.stepUpPending = map[string]stepUpRequestRecord{}
	}
	s.stepUpPending[id] = rec
	s.stepUpMu.Unlock()
	writeJSON(w, http.StatusOK, map[string]any{"stepUpId": id, "argsHash": reqHash, "expiresAt": rec.ExpiresAt, "profile": settings.Profile, "approved": false})
}

// handleStepUpApprove is called by the trusted approver device after its local
// biometric/security-question prompt. Outside dev profile it must also carry a
// valid Ed25519 device signature (same headers as thing invoke) and the device
// must hold owner-control/approver scopes.
func (s *Server) handleStepUpApprove(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		writeJSON(w, http.StatusMethodNotAllowed, map[string]any{"error": "method not allowed"})
		return
	}
	if _, ok := s.authenticate(r); !ok {
		writeJSON(w, http.StatusUnauthorized, map[string]any{"error": "unauthorized"})
		return
	}
	raw, err := readAllLimit(r, 1<<20)
	if err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "read body"})
		return
	}
	settings := s.currentSecuritySettings()
	dev, status, verr := s.verifyControlRequest(r, raw, settings)
	if verr != nil {
		writeJSON(w, status, map[string]any{"error": verr.Error()})
		return
	}
	var req struct {
		StepUpID        string         `json:"stepUpId"`
		ThingID         string         `json:"thingId"`
		Capability      string         `json:"capability"`
		Args            map[string]any `json:"args"`
		Method          string         `json:"method"`
		QuestionsPassed bool           `json:"questionsPassed"`
	}
	if err := json.Unmarshal(raw, &req); err != nil || req.StepUpID == "" || req.ThingID == "" || req.Capability == "" {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "stepUpId, thingId and capability are required"})
		return
	}
	if settings.Profile != trust.ProfileDev {
		if dev == nil || dev.Status != trust.DeviceTrusted || (!dev.HasScope("approver") && !dev.HasScope("owner-control")) {
			writeJSON(w, http.StatusForbidden, map[string]any{"error": "approver device is not trusted"})
			return
		}
	}
	method := trust.StepUpBiometric
	if req.Method == "security_questions" {
		method = trust.StepUpQuestions
	}
	now := time.Now()
	ttl := time.Duration(settings.StepUpMaxAgeSeconds) * time.Second
	if ttl <= 0 || ttl > 2*time.Minute {
		ttl = 2 * time.Minute
	}
	t := &trust.StepUpTicket{ID: req.StepUpID, Method: method, Capability: req.Capability, ArgsHash: things.ArgsHash(req.Capability, req.Args), IssuedAt: now, ExpiresAt: now.Add(ttl), QuestionsPassed: req.QuestionsPassed}
	if dev != nil {
		t.DeviceID = dev.ID
		t.SessionID = "device:" + dev.ID
	}
	s.stepUpMu.Lock()
	if s.stepUpTickets == nil {
		s.stepUpTickets = map[string]*trust.StepUpTicket{}
	}
	s.stepUpTickets[t.ID] = t
	delete(s.stepUpPending, t.ID)
	for id, old := range s.stepUpTickets {
		if now.After(old.ExpiresAt) && old != t {
			delete(s.stepUpTickets, id)
		}
	}
	s.stepUpMu.Unlock()
	_ = s.reg.RecordAudit("approver", "security.stepup.approve", req.ThingID, req.Capability+" method="+string(method))
	writeJSON(w, http.StatusOK, map[string]any{"stepUpId": t.ID, "issued": true, "method": t.Method, "expiresAt": t.ExpiresAt.UTC().Format(time.RFC3339), "argsHash": t.ArgsHash})
}

// takeStepUpTicket returns an unused ticket matching session/device/capability/args
// and burns it immediately so one approval executes at most one action.
func (s *Server) takeStepUpTicket(id string, dev *trust.ControlDevice, capability, argsHash string) *trust.StepUpTicket {
	if id == "" {
		return nil
	}
	s.stepUpMu.Lock()
	defer s.stepUpMu.Unlock()
	t := s.stepUpTickets[id]
	if t == nil {
		return nil
	}
	if t.Used {
		return nil
	}
	if dev != nil {
		if t.DeviceID != "" && t.DeviceID != dev.ID {
			return nil
		}
		if t.SessionID != "device:"+dev.ID {
			return nil
		}
	}
	if t.Capability != capability || t.ArgsHash != argsHash {
		return nil
	}
	if time.Now().After(t.ExpiresAt) {
		return nil
	}
	t.Used = true
	usable := *t
	usable.Used = false
	return &usable
}

// handleStepUpPending lists approval requests waiting for a human approver.
func (s *Server) handleStepUpPending(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeJSON(w, http.StatusMethodNotAllowed, map[string]any{"error": "method not allowed"})
		return
	}
	actor, ok := s.authenticate(r)
	if !ok {
		writeJSON(w, http.StatusUnauthorized, map[string]any{"error": "unauthorized"})
		return
	}
	if !s.isAdmin(actor) {
		writeJSON(w, http.StatusForbidden, map[string]any{"error": "admin role required"})
		return
	}
	now := time.Now().UTC().Format(time.RFC3339)
	s.stepUpMu.Lock()
	out := make([]stepUpRequestRecord, 0, len(s.stepUpPending))
	for id, rec := range s.stepUpPending {
		if rec.ExpiresAt < now {
			delete(s.stepUpPending, id)
			continue
		}
		out = append(out, rec)
	}
	s.stepUpMu.Unlock()
	writeJSON(w, http.StatusOK, map[string]any{"requests": out})
}
