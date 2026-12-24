package server

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestPasskeyOptionsFlow(t *testing.T) {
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
	do := func(method, path, body string, token string) (*http.Response, map[string]any) {
		req, _ := http.NewRequest(method, ts.URL+path, bytes.NewBufferString(body))
		req.Host = "warpmesh.test"
		req.Header.Set("Content-Type", "application/json")
		if token != "" {
			req.Header.Set("Authorization", "Bearer "+token)
		}
		r, e := http.DefaultClient.Do(req)
		if e != nil {
			t.Fatal(e)
		}
		var out map[string]any
		_ = json.NewDecoder(r.Body).Decode(&out)
		_ = r.Body.Close()
		return r, out
	}
	r, out := do(http.MethodPost, "/api/auth/passkey/register/options", "", auth.Token)
	if r.StatusCode != 200 || out["sessionId"] == "" || out["options"] == nil {
		t.Fatalf("register options: %d %+v", r.StatusCode, out)
	}
	if r, _ := do(http.MethodPost, "/api/auth/passkey/register/options", "", ""); r.StatusCode != 403 {
		t.Fatalf("unauthenticated register options should be 403, got %d", r.StatusCode)
	}
	if r, out := do(http.MethodPost, "/api/auth/passkey/login/options", "", ""); r.StatusCode != 400 || out["error"] != "no passkey registered" {
		t.Fatalf("login options before registration: %d %+v", r.StatusCode, out)
	}
}
