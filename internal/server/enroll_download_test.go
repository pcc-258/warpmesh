package server

import (
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func TestEnrollDownloadRequiresInviteCode(t *testing.T) {
	dir := t.TempDir()
	if err := os.WriteFile(filepath.Join(dir, "warpmesh-node-linux-amd64"), []byte("binary"), 0o600); err != nil {
		t.Fatal(err)
	}
	srv, err := NewServer(Config{AdminToken: "admin-token", DataDir: t.TempDir(), NodeDir: dir})
	if err != nil {
		t.Fatal(err)
	}
	defer func() { _ = srv.Close() }()
	ts := httptest.NewServer(srv.Handler())
	defer ts.Close()

	inv, err := srv.reg.CreateInvite("test node", time.Hour)
	if err != nil {
		t.Fatal(err)
	}
	resp, err := http.Get(ts.URL + "/api/enroll/download/linux-amd64?code=" + inv.Code)
	if err != nil {
		t.Fatal(err)
	}
	_ = resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("valid invite download status = %d", resp.StatusCode)
	}
	resp, err = http.Get(ts.URL + "/api/enroll/download/linux-amd64?code=bad-code")
	if err != nil {
		t.Fatal(err)
	}
	_ = resp.Body.Close()
	if resp.StatusCode != http.StatusUnauthorized {
		t.Fatalf("bad invite download status = %d, want 401", resp.StatusCode)
	}
	resp, err = http.Get(ts.URL + "/api/enroll/download/darwin-arm64?code=" + inv.Code)
	if err != nil {
		t.Fatal(err)
	}
	_ = resp.Body.Close()
	if resp.StatusCode != http.StatusNotFound {
		t.Fatalf("missing build status = %d, want 404", resp.StatusCode)
	}
	// Downloading does not consume the invite.
	if _, err := srv.reg.ValidateInvite(inv.Code); err != nil {
		t.Fatalf("invite should remain valid after download: %v", err)
	}
}
