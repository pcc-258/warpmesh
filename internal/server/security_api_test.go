package server

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/pcc-258/warpmesh/internal/trust"
)

func TestSecuritySettingsProfileRatchet(t *testing.T) {
	srv, err := NewServer(Config{AdminToken: "admin-token", DataDir: t.TempDir(), AdminUser: "admin", AdminPassword: "secret"})
	if err != nil {
		t.Fatal(err)
	}
	defer func() { _ = srv.Close() }()
	ts := httptest.NewServer(srv.Handler())
	defer ts.Close()
	login, _ := json.Marshal(map[string]string{"username": "admin", "password": "secret"})
	resp, err := http.Post(ts.URL+"/api/login", "application/json", bytes.NewReader(login))
	if err != nil {
		t.Fatal(err)
	}
	var auth struct {
		Token string `json:"token"`
	}
	_ = json.NewDecoder(resp.Body).Decode(&auth)
	_ = resp.Body.Close()
	if auth.Token == "" {
		t.Fatal("login failed")
	}
	call := func(method, body string) (*http.Response, map[string]any) {
		req, _ := http.NewRequest(method, ts.URL+"/api/security/settings", bytes.NewBufferString(body))
		req.Header.Set("Authorization", "Bearer "+auth.Token)
		req.Header.Set("Content-Type", "application/json")
		r, e := http.DefaultClient.Do(req)
		if e != nil {
			t.Fatal(e)
		}
		var out map[string]any
		_ = json.NewDecoder(r.Body).Decode(&out)
		_ = r.Body.Close()
		return r, out
	}
	if r, out := call(http.MethodGet, ""); r.StatusCode != 200 || out["devWarning"] != true {
		t.Fatalf("default settings: %d %+v", r.StatusCode, out)
	}
	var hardened trust.Settings = trust.DefaultSettings(trust.ProfileHardened)
	body, _ := json.Marshal(map[string]any{"settings": hardened})
	if r, _ := call(http.MethodPatch, string(body)); r.StatusCode != http.StatusBadRequest {
		t.Fatalf("profile change without confirm: %d", r.StatusCode)
	}
	body, _ = json.Marshal(map[string]any{"settings": hardened, "confirm": true})
	if r, out := call(http.MethodPatch, string(body)); r.StatusCode != 200 || out["devWarning"] != false {
		t.Fatalf("hardening failed: %d %+v", r.StatusCode, out)
	}
	var dev trust.Settings = trust.DefaultSettings(trust.ProfileDev)
	body, _ = json.Marshal(map[string]any{"settings": dev, "confirm": true})
	if r, _ := call(http.MethodPatch, string(body)); r.StatusCode != http.StatusForbidden {
		t.Fatalf("remote downgrade must be forbidden: %d", r.StatusCode)
	}
}
