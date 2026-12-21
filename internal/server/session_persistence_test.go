package server

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestSessionSurvivesServerRestart(t *testing.T) {
	dataDir := t.TempDir()
	cfg := Config{
		AdminToken:    "admin-token",
		DataDir:       dataDir,
		AdminUser:     "owner",
		AdminPassword: "secret",
	}
	first, err := NewServer(cfg)
	if err != nil {
		t.Fatal(err)
	}
	ts := httptest.NewServer(first.Handler())
	body, _ := json.Marshal(map[string]string{"username": "owner", "password": "secret"})
	resp, err := http.Post(ts.URL+"/api/login", "application/json", bytes.NewReader(body))
	if err != nil {
		t.Fatal(err)
	}
	var login struct {
		Token string `json:"token"`
	}
	if err := json.NewDecoder(resp.Body).Decode(&login); err != nil {
		t.Fatal(err)
	}
	_ = resp.Body.Close()
	if login.Token == "" {
		t.Fatal("login did not return a token")
	}
	ts.Close()
	_ = first.Close()

	second, err := NewServer(cfg)
	if err != nil {
		t.Fatal(err)
	}
	defer func() { _ = second.Close() }()
	ts2 := httptest.NewServer(second.Handler())
	defer ts2.Close()

	req, _ := http.NewRequest(http.MethodGet, ts2.URL+"/api/devices", nil)
	req.Header.Set("Authorization", "Bearer "+login.Token)
	resp, err = http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	_ = resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("session after restart status = %d, want 200", resp.StatusCode)
	}

	// Logout must also invalidate the persisted session.
	logoutReq, _ := http.NewRequest(http.MethodPost, ts2.URL+"/api/logout", nil)
	logoutReq.Header.Set("Authorization", "Bearer "+login.Token)
	logoutResp, err := http.DefaultClient.Do(logoutReq)
	if err != nil {
		t.Fatal(err)
	}
	_ = logoutResp.Body.Close()
	if logoutResp.StatusCode != http.StatusNoContent {
		t.Fatalf("logout status = %d", logoutResp.StatusCode)
	}
	req2, _ := http.NewRequest(http.MethodGet, ts2.URL+"/api/devices", nil)
	req2.Header.Set("Authorization", "Bearer "+login.Token)
	resp2, err := http.DefaultClient.Do(req2)
	if err != nil {
		t.Fatal(err)
	}
	_ = resp2.Body.Close()
	if resp2.StatusCode != http.StatusUnauthorized {
		t.Fatalf("logged-out session status = %d, want 401", resp2.StatusCode)
	}
}
