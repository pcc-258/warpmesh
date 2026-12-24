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

func TestStepUpApprovalBoundToSignedInvoke(t *testing.T) {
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
	adminDo := func(method, path, body string) *http.Response {
		req, _ := http.NewRequest(method, ts.URL+path, bytes.NewBufferString(body))
		req.Header.Set("Authorization", "Bearer "+auth.Token)
		req.Header.Set("Content-Type", "application/json")
		r, e := http.DefaultClient.Do(req)
		if e != nil {
			t.Fatal(e)
		}
		return r
	}
	hs := trust.DefaultSettings(trust.ProfileHardened)
	hs.DeviceCoolingSeconds = 0
	hardened, _ := json.Marshal(map[string]any{"settings": hs, "confirm": true})
	if r := adminDo(http.MethodPatch, "/api/security/settings", string(hardened)); r.StatusCode != 200 {
		t.Fatalf("harden %d", r.StatusCode)
	}
	pub, priv, _ := ed25519.GenerateKey(nil)
	enroll, _ := json.Marshal(map[string]any{"id": "phone-1", "name": "Phone", "platform": "android", "publicKey": hex.EncodeToString(pub), "scopes": []string{"owner-control", "approver"}})
	if r := adminDo(http.MethodPost, "/api/security/devices", string(enroll)); r.StatusCode != 200 {
		t.Fatalf("enroll %d", r.StatusCode)
	}
	if r := adminDo(http.MethodPost, "/api/security/devices/phone-1/approve", ""); r.StatusCode != 200 {
		t.Fatalf("approve %d", r.StatusCode)
	}
	thingBody := `{"id":"lock-1","kind":"lock","name":"Front Door","gatewayId":"gw-1","capabilities":[{"name":"lock.state","risk":"safe"},{"name":"lock.lock","risk":"confirm"}]}`
	if r := adminDo(http.MethodPost, "/api/things", thingBody); r.StatusCode != 200 {
		t.Fatalf("register thing %d", r.StatusCode)
	}
	signDo := func(path, body, nonce string) *http.Response {
		now := time.Now().Unix()
		sum := sha256.Sum256([]byte(body))
		canonical := "POST\n" + path + "\n" + hex.EncodeToString(sum[:]) + "\n" + strconv.FormatInt(now, 10) + "\n" + nonce
		req, _ := http.NewRequest(http.MethodPost, ts.URL+path, bytes.NewBufferString(body))
		req.Header.Set("Authorization", "Bearer "+auth.Token)
		req.Header.Set("Content-Type", "application/json")
		req.Header.Set("X-WarpMesh-Device", "phone-1")
		req.Header.Set("X-WarpMesh-Timestamp", strconv.FormatInt(now, 10))
		req.Header.Set("X-WarpMesh-Nonce", nonce)
		req.Header.Set("X-WarpMesh-Signature", base64.StdEncoding.EncodeToString(ed25519.Sign(priv, []byte(canonical))))
		r, e := http.DefaultClient.Do(req)
		if e != nil {
			t.Fatal(e)
		}
		return r
	}
	approveBody := `{"stepUpId":"su-1","thingId":"lock-1","capability":"lock.lock","args":{"force":false},"method":"biometric","questionsPassed":true}`
	if r := signDo("/api/security/step-up/approve", approveBody, "n1"); r.StatusCode != 200 {
		t.Fatalf("stepup approve %d", r.StatusCode)
	}
	invoke := `{"thingId":"lock-1","capability":"lock.lock","args":{"force":false},"stepUpId":"su-1"}`
	if r := signDo("/api/things/invoke", invoke, "n2"); r.StatusCode == http.StatusForbidden {
		buf := new(bytes.Buffer)
		_, _ = buf.ReadFrom(r.Body)
		t.Fatalf("approved ticket rejected: %d %s", r.StatusCode, buf.String())
	}
	// Same ticket is burned after first use.
	if r := signDo("/api/things/invoke", invoke, "n3"); r.StatusCode != http.StatusForbidden {
		t.Fatalf("reused ticket should be forbidden, got %d", r.StatusCode)
	}
}
