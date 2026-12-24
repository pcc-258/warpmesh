package server

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestSecurityControlDevicesEnrollApproveRevoke(t *testing.T) {
	srv, err := NewServer(Config{AdminToken: "admin-token", DataDir: t.TempDir(), AdminUser: "admin", AdminPassword: "secret"})
	if err != nil {
		t.Fatal(err)
	}
	defer func() { _ = srv.Close() }()
	ts := httptest.NewServer(srv.Handler())
	defer ts.Close()
	login, _ := json.Marshal(map[string]string{"username": "admin", "password": "secret"})
	resp, _ := http.Post(ts.URL+"/api/login", "application/json", bytes.NewReader(login))
	var auth struct {
		Token string `json:"token"`
	}
	_ = json.NewDecoder(resp.Body).Decode(&auth)
	_ = resp.Body.Close()
	do := func(method, path, body string) (*http.Response, map[string]any) {
		req, _ := http.NewRequest(method, ts.URL+path, bytes.NewBufferString(body))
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
	payload := `{"id":"phone-1","name":"Boi Phone","platform":"android","publicKey":"0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef","scopes":["owner-control","approver"]}`
	r, out := do(http.MethodPost, "/api/security/devices", payload)
	if r.StatusCode != 200 || out["status"] != "pending" {
		t.Fatalf("enroll: %d %+v", r.StatusCode, out)
	}
	if r, out = do(http.MethodPost, "/api/security/devices/phone-1/approve", ""); r.StatusCode != 200 || out["status"] != "trusted" {
		t.Fatalf("approve: %d %+v", r.StatusCode, out)
	}
	if r, out = do(http.MethodPost, "/api/security/devices/phone-1/revoke", ""); r.StatusCode != 200 || out["status"] != "revoked" {
		t.Fatalf("revoke: %d %+v", r.StatusCode, out)
	}
	reloaded, err := NewServer(Config{AdminToken: "admin-token", DataDir: srv.cfg.DataDir, AdminUser: "admin", AdminPassword: "secret"})
	if err != nil {
		t.Fatal(err)
	}
	defer func() { _ = reloaded.Close() }()
	reloaded.securityDevicesMu.Lock()
	reloaded.ensureControlDevicesLocked()
	got := reloaded.controlDevices["phone-1"]
	reloaded.securityDevicesMu.Unlock()
	if got.Status != "revoked" || len(got.Scopes) != 2 {
		t.Fatalf("reload mismatch: %+v", got)
	}
}
