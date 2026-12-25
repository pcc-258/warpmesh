package server

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestQREnrollmentTokenOneUsePending(t *testing.T) {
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
	req, _ := http.NewRequest(http.MethodPost, ts.URL+"/api/security/enroll/token", nil)
	req.Header.Set("Authorization", "Bearer "+auth.Token)
	tokResp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	var tok struct {
		Token     string `json:"token"`
		QrPayload string `json:"qrPayload"`
		ExpiresAt string `json:"expiresAt"`
	}
	_ = json.NewDecoder(tokResp.Body).Decode(&tok)
	_ = tokResp.Body.Close()
	if tokResp.StatusCode != 200 || tok.Token == "" || tok.QrPayload == "" {
		t.Fatalf("token: %d %+v", tokResp.StatusCode, tok)
	}
	claim, _ := json.Marshal(map[string]any{"token": tok.Token, "id": "phone-qr", "name": "Phone QR", "platform": "android", "publicKey": "abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789", "scopes": []string{"owner-control", "approver"}})
	r1, _ := http.Post(ts.URL+"/api/security/enroll/claim", "application/json", bytes.NewReader(claim))
	var out map[string]any
	_ = json.NewDecoder(r1.Body).Decode(&out)
	_ = r1.Body.Close()
	if r1.StatusCode != 200 || out["status"] != "pending" {
		t.Fatalf("claim: %d %+v", r1.StatusCode, out)
	}
	// Token reuse is rejected.
	r2, _ := http.Post(ts.URL+"/api/security/enroll/claim", "application/json", bytes.NewReader(claim))
	_ = r2.Body.Close()
	if r2.StatusCode != http.StatusUnauthorized {
		t.Fatalf("token reuse should be 401, got %d", r2.StatusCode)
	}
}
