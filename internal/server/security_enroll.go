package server

import (
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"net/http"
	"strings"
	"time"

	"github.com/pcc-258/warpmesh/internal/trust"
)

type enrollToken struct {
	Token     string     `json:"token"`
	CreatedBy string     `json:"createdBy"`
	CreatedAt time.Time  `json:"createdAt"`
	ExpiresAt time.Time  `json:"expiresAt"`
	UsedAt    *time.Time `json:"usedAt,omitempty"`
}

func newEnrollToken() string {
	var b [16]byte
	_, _ = rand.Read(b[:])
	return "wren-" + hex.EncodeToString(b[:])
}

// handleEnrollToken is called by an already trusted device/admin to show a
// short-lived one-time QR code. Possession of the token lets a new device submit
// a public key, but the device still starts as pending and needs approval.
func (s *Server) handleEnrollToken(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		writeJSON(w, http.StatusMethodNotAllowed, map[string]any{"error": "method not allowed"})
		return
	}
	actor, ok := s.authenticate(r)
	if !ok || !s.isAdmin(actor) {
		writeJSON(w, http.StatusForbidden, map[string]any{"error": "admin role required"})
		return
	}
	now := time.Now().UTC()
	tok := enrollToken{Token: newEnrollToken(), CreatedBy: actor, CreatedAt: now, ExpiresAt: now.Add(120 * time.Second)}
	s.enrollMu.Lock()
	if s.enrollTokens == nil {
		s.enrollTokens = map[string]enrollToken{}
	}
	for k, v := range s.enrollTokens {
		if v.UsedAt != nil || now.After(v.ExpiresAt) {
			delete(s.enrollTokens, k)
		}
	}
	s.enrollTokens[tok.Token] = tok
	s.enrollMu.Unlock()
	_ = s.reg.RecordAudit(actor, "security.enroll.token", "device", "qr token issued")
	writeJSON(w, http.StatusOK, map[string]any{
		"token": tok.Token, "expiresAt": tok.ExpiresAt.Format(time.RFC3339),
		"qrPayload": "warpmesh://enroll?server=" + r.Host + "&token=" + tok.Token,
	})
}

// handleEnrollClaim is the unauthenticated half of QR enrollment. The token is
// single-use and expires in 120s; the resulting device is pending until a
// trusted device approves it.
func (s *Server) handleEnrollClaim(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		writeJSON(w, http.StatusMethodNotAllowed, map[string]any{"error": "method not allowed"})
		return
	}
	var req struct {
		Token     string   `json:"token"`
		ID        string   `json:"id"`
		Name      string   `json:"name"`
		Platform  string   `json:"platform"`
		PublicKey string   `json:"publicKey"`
		Scopes    []string `json:"scopes"`
		Attested  bool     `json:"attested"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<20)).Decode(&req); err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "invalid payload"})
		return
	}
	req.Token = strings.TrimSpace(req.Token)
	req.ID = strings.TrimSpace(req.ID)
	req.PublicKey = strings.TrimSpace(req.PublicKey)
	if req.Token == "" || req.ID == "" || req.Name == "" || len(req.PublicKey) < 32 {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "token, id, name and valid publicKey are required"})
		return
	}
	now := time.Now().UTC()
	s.enrollMu.Lock()
	tok, ok := s.enrollTokens[req.Token]
	if !ok || tok.UsedAt != nil || now.After(tok.ExpiresAt) {
		s.enrollMu.Unlock()
		writeJSON(w, http.StatusUnauthorized, map[string]any{"error": "enrollment token invalid, used or expired"})
		return
	}
	for _, scope := range req.Scopes {
		if scope != "owner-control" && scope != "approver" && scope != "read-only" {
			s.enrollMu.Unlock()
			writeJSON(w, http.StatusBadRequest, map[string]any{"error": "invalid scope"})
			return
		}
	}
	tok.UsedAt = &now
	s.enrollTokens[req.Token] = tok
	s.enrollMu.Unlock()
	settings := s.currentSecuritySettings()
	d := trust.ControlDevice{ID: req.ID, Name: req.Name, Platform: req.Platform, PublicKey: req.PublicKey, Status: trust.DevicePending, Scopes: req.Scopes, Attested: req.Attested, EnrolledBy: "qr:" + tok.CreatedBy, EnrolledAt: now}
	if settings.DeviceCoolingSeconds > 0 {
		d.CoolingUntil = now.Add(time.Duration(settings.DeviceCoolingSeconds) * time.Second)
	}
	s.securityDevicesMu.Lock()
	s.ensureControlDevicesLocked()
	if _, exists := s.controlDevices[d.ID]; exists {
		s.securityDevicesMu.Unlock()
		writeJSON(w, http.StatusConflict, map[string]any{"error": "device id already exists"})
		return
	}
	s.controlDevices[d.ID] = d
	s.saveControlDevicesLocked()
	s.securityDevicesMu.Unlock()
	_ = s.reg.RecordAudit("enroll-claim", "security.device.enroll", d.ID, d.Platform+" pending via qr")
	writeJSON(w, http.StatusOK, map[string]any{"device": d, "status": "pending", "approved": false})
}
