package server

import (
	"encoding/json"
	"net/http"
	"os"
	"path/filepath"

	"github.com/pcc-258/warpmesh/internal/trust"
)

func (s *Server) securitySettingsPath() string {
	if s.cfg.DataDir == "" {
		return ""
	}
	return filepath.Join(s.cfg.DataDir, "security.json")
}

func (s *Server) currentSecuritySettings() trust.Settings {
	s.securityMu.Lock()
	defer s.securityMu.Unlock()
	if s.security == nil {
		settings := trust.DefaultSettings(trust.ProfileDev)
		if raw, err := os.ReadFile(s.securitySettingsPath()); err == nil && len(raw) > 0 {
			var loaded trust.Settings
			if json.Unmarshal(raw, &loaded) == nil && loaded.Validate() == nil {
				settings = trust.SafeSettings(loaded)
			}
		}
		s.security = &settings
	}
	return *s.security
}

func (s *Server) handleSecuritySettings(w http.ResponseWriter, r *http.Request) {
	actor, ok := s.authenticate(r)
	if !ok {
		writeJSON(w, http.StatusUnauthorized, map[string]any{"error": "unauthorized"})
		return
	}
	switch r.Method {
	case http.MethodGet:
		cur := s.currentSecuritySettings()
		writeJSON(w, http.StatusOK, map[string]any{
			"settings":   cur,
			"devWarning": cur.Profile == trust.ProfileDev,
			"capabilities": map[string]any{
				"webAuthn": false, "deviceWhitelist": cur.ControlWhitelist != trust.WhitelistOff,
				"stepUp": cur.StepUpConfirm || cur.StepUpSensitive, "riskEngine": cur.Profile != trust.ProfileDev,
			},
		})
	case http.MethodPatch:
		user, uok := s.actorInfo(actor)
		if !uok || user.Role != "admin" {
			writeJSON(w, http.StatusForbidden, map[string]any{"error": "admin role required"})
			return
		}
		var body struct {
			Settings trust.Settings `json:"settings"`
			Confirm  bool           `json:"confirm"`
		}
		dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<20))
		if err := dec.Decode(&body); err != nil {
			writeJSON(w, http.StatusBadRequest, map[string]any{"error": "invalid settings payload"})
			return
		}
		next := trust.SafeSettings(body.Settings)
		if err := next.Validate(); err != nil {
			writeJSON(w, http.StatusBadRequest, map[string]any{"error": err.Error()})
			return
		}
		cur := s.currentSecuritySettings()
		if cur.Profile != next.Profile && !body.Confirm {
			writeJSON(w, http.StatusBadRequest, map[string]any{"error": "profile change requires confirm=true"})
			return
		}
		if err := trust.CanChangeProfile(cur.Profile, next.Profile, false); err != nil {
			writeJSON(w, http.StatusForbidden, map[string]any{"error": err.Error()})
			return
		}
		s.securityMu.Lock()
		s.security = &next
		s.securityMu.Unlock()
		if path := s.securitySettingsPath(); path != "" {
			raw, _ := json.MarshalIndent(next, "", "  ")
			_ = os.MkdirAll(filepath.Dir(path), 0o700)
			_ = os.WriteFile(path, raw, 0o600)
		}
		_ = s.reg.RecordAudit(actor, "security.settings.update", "profile", string(cur.Profile)+" -> "+string(next.Profile))
		writeJSON(w, http.StatusOK, map[string]any{"settings": next, "devWarning": next.Profile == trust.ProfileDev})
	default:
		writeJSON(w, http.StatusMethodNotAllowed, map[string]any{"error": "method not allowed"})
	}
}
