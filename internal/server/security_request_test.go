package server

import (
	"bytes"
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strconv"
	"testing"
	"time"

	"github.com/pcc-258/warpmesh/internal/trust"
)

func TestDeviceSignatureAndHardenedWhitelist(t *testing.T) {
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
	admin := func(method, path, body string) *http.Response {
		req, _ := http.NewRequest(method, ts.URL+path, bytes.NewBufferString(body))
		req.Header.Set("Authorization", "Bearer "+auth.Token)
		req.Header.Set("Content-Type", "application/json")
		r, e := http.DefaultClient.Do(req)
		if e != nil {
			t.Fatal(e)
		}
		return r
	}
	// Harden the profile.
	hardened, _ := json.Marshal(map[string]any{"settings": trust.DefaultSettings(trust.ProfileHardened), "confirm": true})
	if r := admin(http.MethodPatch, "/api/security/settings", string(hardened)); r.StatusCode != 200 {
		t.Fatalf("harden: %d", r.StatusCode)
	}
	// Enroll and approve phone Ed25519 key.
	pub, priv, _ := ed25519.GenerateKey(nil)
	enroll, _ := json.Marshal(map[string]any{"id": "phone-1", "name": "Phone", "platform": "android", "publicKey": hex.EncodeToString(pub), "scopes": []string{"owner-control", "approver"}})
	if r := admin(http.MethodPost, "/api/security/devices", string(enroll)); r.StatusCode != 200 {
		t.Fatalf("enroll: %d", r.StatusCode)
	}
	if r := admin(http.MethodPost, "/api/security/devices/phone-1/approve", ""); r.StatusCode != 200 {
		t.Fatalf("approve: %d", r.StatusCode)
	}
	body := []byte(`{"thingId":"missing","capability":"pc.fetch_url","args":{"url":"https://example.com"}}`)
	invoke := func(withSig bool, mutate bool) (*http.Response, map[string]any) {
		req, _ := http.NewRequest(http.MethodPost, ts.URL+"/api/things/invoke", bytes.NewReader(body))
		req.Header.Set("Authorization", "Bearer "+auth.Token)
		req.Header.Set("Content-Type", "application/json")
		if withSig {
			now := time.Now().Unix()
			nonce := "nonce-1"
			if mutate {
				nonce = "nonce-2"
			}
			sum := sha256.Sum256(body)
			canonical := "POST\n/api/things/invoke\n" + hex.EncodeToString(sum[:]) + "\n" + strconv.FormatInt(now, 10) + "\n" + nonce
			req.Header.Set("X-WarpMesh-Device", "phone-1")
			req.Header.Set("X-WarpMesh-Timestamp", strconv.FormatInt(now, 10))
			req.Header.Set("X-WarpMesh-Nonce", nonce)
			req.Header.Set("X-WarpMesh-Signature", base64.StdEncoding.EncodeToString(ed25519.Sign(priv, []byte(canonical))))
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
	if r, _ := invoke(false, false); r.StatusCode != http.StatusUnauthorized {
		t.Fatalf("unsigned should be 401, got %d", r.StatusCode)
	}
	// Signed but unknown thing: signature accepted, then 404 proves auth passed.
	if r, _ := invoke(true, false); r.StatusCode == http.StatusUnauthorized {
		t.Fatalf("valid signature rejected: %d", r.StatusCode)
	}
	// Replay same nonce rejected.
	if r, _ := invoke(true, false); r.StatusCode != http.StatusUnauthorized {
		t.Fatalf("nonce replay should be 401, got %d", r.StatusCode)
	}
}
