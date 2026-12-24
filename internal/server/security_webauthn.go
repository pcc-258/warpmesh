package server

import (
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"time"

	"github.com/go-webauthn/webauthn/protocol"
	"github.com/go-webauthn/webauthn/webauthn"
)

type passkeyUser struct {
	name  string
	creds []webauthn.Credential
}

func (u *passkeyUser) WebAuthnID() []byte                         { return []byte("warpmesh-admin-v1") }
func (u *passkeyUser) WebAuthnName() string                       { return u.name }
func (u *passkeyUser) WebAuthnDisplayName() string                { return u.name }
func (u *passkeyUser) WebAuthnCredentials() []webauthn.Credential { return u.creds }

func (s *Server) passkeyStorePath() string {
	if s.cfg.DataDir == "" {
		return ""
	}
	return filepath.Join(s.cfg.DataDir, "webauthn.json")
}

func (s *Server) loadPasskeyUser() *passkeyUser {
	u := &passkeyUser{name: "admin"}
	path := s.passkeyStorePath()
	if path != "" {
		if raw, err := os.ReadFile(path); err == nil && len(raw) > 0 {
			_ = json.Unmarshal(raw, &u.creds)
		}
	}
	return u
}

func (s *Server) savePasskeyUser(u *passkeyUser) error {
	path := s.passkeyStorePath()
	if path == "" {
		return nil
	}
	raw, err := json.MarshalIndent(u.creds, "", "  ")
	if err != nil {
		return err
	}
	_ = os.MkdirAll(filepath.Dir(path), 0o700)
	return os.WriteFile(path, raw, 0o600)
}

func webauthnForRequest(r *http.Request) (*webauthn.WebAuthn, error) {
	host := r.Host
	if i := strings.LastIndex(host, ":"); i >= 0 && !strings.HasSuffix(host, "]") {
		host = host[:i]
	}
	scheme := "https"
	if r.TLS == nil {
		scheme = "http"
	}
	return webauthn.New(&webauthn.Config{RPID: host, RPDisplayName: "WarpMesh", RPOrigins: []string{scheme + "://" + r.Host}})
}

func newWAID() string {
	var b [16]byte
	_, _ = rand.Read(b[:])
	return hex.EncodeToString(b[:])
}

func (s *Server) takeWASession(id string) (webauthn.SessionData, bool) {
	s.waMu.Lock()
	defer s.waMu.Unlock()
	sd, ok := s.waSessions[id]
	if !ok || time.Now().After(sd.Expires) {
		delete(s.waSessions, id)
		return webauthn.SessionData{}, false
	}
	delete(s.waSessions, id)
	return sd, true
}

func (s *Server) handlePasskeyRegisterOptions(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		writeJSON(w, http.StatusMethodNotAllowed, map[string]any{"error": "method not allowed"})
		return
	}
	actor, ok := s.authenticate(r)
	if !ok || !s.isAdmin(actor) {
		writeJSON(w, http.StatusForbidden, map[string]any{"error": "admin role required"})
		return
	}
	wa, err := webauthnForRequest(r)
	if err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": err.Error()})
		return
	}
	user := s.loadPasskeyUser()
	creation, sd, err := wa.BeginRegistration(user, webauthn.WithAuthenticatorSelection(protocol.AuthenticatorSelection{ResidentKey: protocol.ResidentKeyRequirementPreferred, UserVerification: protocol.VerificationRequired}))
	if err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": err.Error()})
		return
	}
	id := newWAID()
	sd.Expires = time.Now().Add(5 * time.Minute)
	s.waMu.Lock()
	if s.waSessions == nil {
		s.waSessions = map[string]webauthn.SessionData{}
	}
	s.waSessions[id] = *sd
	s.waMu.Unlock()
	writeJSON(w, http.StatusOK, map[string]any{"sessionId": id, "options": creation})
}

func (s *Server) handlePasskeyRegisterVerify(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		writeJSON(w, http.StatusMethodNotAllowed, map[string]any{"error": "method not allowed"})
		return
	}
	actor, ok := s.authenticate(r)
	if !ok || !s.isAdmin(actor) {
		writeJSON(w, http.StatusForbidden, map[string]any{"error": "admin role required"})
		return
	}
	id := r.URL.Query().Get("sessionId")
	sd, ok := s.takeWASession(id)
	if !ok {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "passkey session missing or expired"})
		return
	}
	wa, err := webauthnForRequest(r)
	if err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": err.Error()})
		return
	}
	user := s.loadPasskeyUser()
	cred, err := wa.FinishRegistration(user, sd, r)
	if err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "registration verification failed"})
		return
	}
	user.creds = append(user.creds, *cred)
	if err := s.savePasskeyUser(user); err != nil {
		writeJSON(w, http.StatusInternalServerError, map[string]any{"error": "save credential"})
		return
	}
	_ = s.reg.RecordAudit(actor, "auth.passkey.register", "admin", "credential registered")
	writeJSON(w, http.StatusOK, map[string]any{"registered": true, "credentialId": cred.ID})
}

func (s *Server) handlePasskeyLoginOptions(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		writeJSON(w, http.StatusMethodNotAllowed, map[string]any{"error": "method not allowed"})
		return
	}
	wa, err := webauthnForRequest(r)
	if err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": err.Error()})
		return
	}
	user := s.loadPasskeyUser()
	if len(user.creds) == 0 {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "no passkey registered"})
		return
	}
	assertion, sd, err := wa.BeginLogin(user, webauthn.WithUserVerification(protocol.VerificationRequired))
	if err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": err.Error()})
		return
	}
	id := newWAID()
	sd.Expires = time.Now().Add(5 * time.Minute)
	s.waMu.Lock()
	if s.waSessions == nil {
		s.waSessions = map[string]webauthn.SessionData{}
	}
	s.waSessions[id] = *sd
	s.waMu.Unlock()
	writeJSON(w, http.StatusOK, map[string]any{"sessionId": id, "options": assertion})
}

func (s *Server) handlePasskeyLoginVerify(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		writeJSON(w, http.StatusMethodNotAllowed, map[string]any{"error": "method not allowed"})
		return
	}
	id := r.URL.Query().Get("sessionId")
	sd, ok := s.takeWASession(id)
	if !ok {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "passkey session missing or expired"})
		return
	}
	wa, err := webauthnForRequest(r)
	if err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": err.Error()})
		return
	}
	user := s.loadPasskeyUser()
	cred, err := wa.FinishLogin(user, sd, r)
	if err != nil || cred == nil {
		writeJSON(w, http.StatusUnauthorized, map[string]any{"error": "passkey verification failed"})
		return
	}
	for i := range user.creds {
		if string(user.creds[i].ID) == string(cred.ID) {
			user.creds[i] = *cred
		}
	}
	_ = s.savePasskeyUser(user)
	username := "admin"
	token, err := newSessionToken()
	if err != nil {
		writeJSON(w, http.StatusInternalServerError, map[string]any{"error": "session creation failed"})
		return
	}
	expiresAt := time.Now().Add(sessionTTL)
	_ = s.reg.SaveSession(token, username, expiresAt)
	s.sessionsMu.Lock()
	s.sessions[token] = sessionEntry{username: username, expiresAt: expiresAt}
	s.sessionsMu.Unlock()
	setSessionCookie(w, r, token)
	_ = s.reg.RecordAudit(username, "login.ok.passkey", username, "")
	writeJSON(w, http.StatusOK, map[string]any{"token": token, "username": username, "role": "admin"})
}
