package server

import (
	"encoding/json"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"time"

	"github.com/pcc-258/warpmesh/internal/trust"
)

func (s *Server) controlDevicesPath() string {
	if s.cfg.DataDir == "" {
		return ""
	}
	return filepath.Join(s.cfg.DataDir, "control_devices.json")
}

func (s *Server) ensureControlDevicesLocked() {
	if s.controlDevices != nil {
		return
	}
	s.controlDevices = map[string]trust.ControlDevice{}
	if raw, err := os.ReadFile(s.controlDevicesPath()); err == nil && len(raw) > 0 {
		var loaded map[string]trust.ControlDevice
		if json.Unmarshal(raw, &loaded) == nil && loaded != nil {
			s.controlDevices = loaded
		}
	}
}

func (s *Server) saveControlDevicesLocked() {
	path := s.controlDevicesPath()
	if path == "" {
		return
	}
	raw, _ := json.MarshalIndent(s.controlDevices, "", "  ")
	_ = os.MkdirAll(filepath.Dir(path), 0o700)
	_ = os.WriteFile(path, raw, 0o600)
}

func (s *Server) handleSecurityDevices(w http.ResponseWriter, r *http.Request) {
	actor, ok := s.authenticate(r)
	if !ok {
		writeJSON(w, http.StatusUnauthorized, map[string]any{"error": "unauthorized"})
		return
	}
	user, uok := s.actorInfo(actor)
	if !uok || user.Role != "admin" {
		writeJSON(w, http.StatusForbidden, map[string]any{"error": "admin role required"})
		return
	}
	switch r.Method {
	case http.MethodGet:
		s.securityDevicesMu.Lock()
		s.ensureControlDevicesLocked()
		list := make([]trust.ControlDevice, 0, len(s.controlDevices))
		for _, d := range s.controlDevices {
			list = append(list, d)
		}
		s.securityDevicesMu.Unlock()
		writeJSON(w, http.StatusOK, map[string]any{"devices": list})
	case http.MethodPost:
		var req struct {
			ID        string   `json:"id"`
			Name      string   `json:"name"`
			Platform  string   `json:"platform"`
			PublicKey string   `json:"publicKey"`
			Scopes    []string `json:"scopes"`
			Attested  bool     `json:"attested"`
		}
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<20)).Decode(&req); err != nil {
			writeJSON(w, http.StatusBadRequest, map[string]any{"error": "invalid device payload"})
			return
		}
		req.ID = strings.TrimSpace(req.ID)
		req.PublicKey = strings.TrimSpace(req.PublicKey)
		if req.ID == "" || req.PublicKey == "" || req.Name == "" {
			writeJSON(w, http.StatusBadRequest, map[string]any{"error": "id, name and publicKey are required"})
			return
		}
		if len(req.PublicKey) < 32 {
			writeJSON(w, http.StatusBadRequest, map[string]any{"error": "publicKey too short"})
			return
		}
		settings := s.currentSecuritySettings()
		now := time.Now().UTC()
		d := trust.ControlDevice{ID: req.ID, Name: req.Name, Platform: req.Platform, PublicKey: req.PublicKey, Status: trust.DevicePending, Scopes: req.Scopes, Attested: req.Attested, EnrolledBy: actor, EnrolledAt: now}
		if settings.DeviceCoolingSeconds > 0 {
			d.CoolingUntil = now.Add(time.Duration(settings.DeviceCoolingSeconds) * time.Second)
		}
		s.securityDevicesMu.Lock()
		s.ensureControlDevicesLocked()
		s.controlDevices[d.ID] = d
		s.saveControlDevicesLocked()
		s.securityDevicesMu.Unlock()
		_ = s.reg.RecordAudit(actor, "security.device.enroll", d.ID, d.Platform+" pending")
		writeJSON(w, http.StatusOK, d)
	default:
		writeJSON(w, http.StatusMethodNotAllowed, map[string]any{"error": "method not allowed"})
	}
}

func (s *Server) handleSecurityDeviceAction(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		writeJSON(w, http.StatusMethodNotAllowed, map[string]any{"error": "method not allowed"})
		return
	}
	actor, ok := s.authenticate(r)
	if !ok {
		writeJSON(w, http.StatusUnauthorized, map[string]any{"error": "unauthorized"})
		return
	}
	user, uok := s.actorInfo(actor)
	if !uok || user.Role != "admin" {
		writeJSON(w, http.StatusForbidden, map[string]any{"error": "admin role required"})
		return
	}
	rest := strings.TrimPrefix(r.URL.Path, "/api/security/devices/")
	parts := strings.Split(strings.Trim(rest, "/"), "/")
	if len(parts) != 2 {
		writeJSON(w, http.StatusNotFound, map[string]any{"error": "not found"})
		return
	}
	id, action := parts[0], parts[1]
	s.securityDevicesMu.Lock()
	defer s.securityDevicesMu.Unlock()
	s.ensureControlDevicesLocked()
	d, exists := s.controlDevices[id]
	if !exists {
		writeJSON(w, http.StatusNotFound, map[string]any{"error": "device not found"})
		return
	}
	now := time.Now().UTC()
	switch action {
	case "approve":
		if d.Status == trust.DeviceRevoked {
			writeJSON(w, http.StatusConflict, map[string]any{"error": "revoked device must enroll again"})
			return
		}
		d.Status = trust.DeviceTrusted
		if d.CoolingUntil.IsZero() {
			d.CoolingUntil = now
		}
		_ = s.reg.RecordAudit(actor, "security.device.approve", d.ID, d.Name)
	case "revoke":
		d.Status = trust.DeviceRevoked
		d.RevokedAt = &now
		_ = s.reg.RecordAudit(actor, "security.device.revoke", d.ID, d.Name)
	default:
		writeJSON(w, http.StatusNotFound, map[string]any{"error": "unknown action"})
		return
	}
	s.controlDevices[id] = d
	s.saveControlDevicesLocked()
	writeJSON(w, http.StatusOK, d)
}
