package server

import (
	"crypto/hmac"
	"crypto/sha1"
	"encoding/base64"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/pcc-258/warpmesh/internal/protocol"
)

func TestRTCConfigForMintsTURNCredentials(t *testing.T) {
	secret := "test-secret"
	s := &Server{cfg: Config{
		STUNURLs:   []string{"stun:turn.example.test:3478"},
		TURNURLs:   []string{"turn:turn.example.test:3478?transport=udp", "turns:turn.example.test:5349?transport=tcp"},
		TURNSecret: secret,
		TURNTTL:    10 * time.Minute,
	}}
	now := time.Unix(1_700_000_000, 0)
	cfg := s.rtcConfigFor("dev-abc", now)
	if cfg.TTL != 600 {
		t.Fatalf("ttl = %d, want 600", cfg.TTL)
	}
	if len(cfg.ICEServers) != 2 {
		t.Fatalf("ice servers = %d, want 2", len(cfg.ICEServers))
	}
	turn := cfg.ICEServers[1]
	wantUser := "1700000600:dev-abc"
	if turn.Username != wantUser {
		t.Fatalf("username = %q, want %q", turn.Username, wantUser)
	}
	mac := hmac.New(sha1.New, []byte(secret))
	_, _ = mac.Write([]byte(wantUser))
	wantPass := base64.StdEncoding.EncodeToString(mac.Sum(nil))
	if turn.Credential != wantPass {
		t.Fatalf("credential = %q, want %q", turn.Credential, wantPass)
	}
}

func TestRTCConfigWithoutTURNOnlyReturnsSTUN(t *testing.T) {
	s := &Server{cfg: Config{STUNURLs: []string{"stun:turn.example.test:3478"}}}
	cfg := s.rtcConfigFor("user", time.Unix(0, 0))
	if len(cfg.ICEServers) != 1 || cfg.ICEServers[0].Username != "" {
		t.Fatalf("unexpected config: %+v", cfg)
	}
}

func TestRTCConfigRequiresOperatorSession(t *testing.T) {
	s := &Server{cfg: Config{STUNURLs: []string{"stun:turn.example.test:3478"}}, sessions: map[string]sessionEntry{}}
	rec := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodGet, "/api/rtc-config", nil)
	s.handleRTCConfig(rec, req)
	if rec.Code != http.StatusUnauthorized {
		t.Fatalf("status = %d, want 401", rec.Code)
	}
}

func TestRTCConfigResponseShape(t *testing.T) {
	cfg := protocol.RTCConfig{ICEServers: []protocol.ICEServer{{URLs: []string{"stun:x"}}}}
	raw, err := json.Marshal(cfg)
	if err != nil || len(raw) == 0 {
		t.Fatalf("marshal: %v", err)
	}
}
