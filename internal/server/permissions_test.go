package server

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"
)

func TestUserCapabilitiesRequireGrants(t *testing.T) {
	legacy := User{Role: "operator", DeviceIDs: []string{"dev-a"}}
	if legacy.HasCapability("dev-a", CapTerminal) || legacy.HasAnyAccess("dev-a") {
		t.Fatal("derived deviceIds must not grant access by themselves")
	}

	explicit := User{
		Role: "operator",
		Grants: []DeviceGrant{{
			DeviceID:     "dev-a",
			Capabilities: []string{CapDeviceView, CapAgent},
		}},
	}
	if !explicit.HasCapability("dev-a", CapAgent) {
		t.Fatal("explicit grant not applied")
	}
	if explicit.HasCapability("dev-a", CapTerminal) {
		t.Fatal("ungranted capability leaked")
	}
	if !explicit.HasAnyAccess("dev-a") || explicit.HasAnyAccess("dev-b") {
		t.Fatal("device visibility mismatch")
	}

	wildcard := User{Role: "operator", Grants: []DeviceGrant{{DeviceID: "*", Capabilities: []string{CapFiles}}}}
	if !wildcard.HasCapability("anything", CapFiles) || wildcard.HasCapability("anything", CapDesktop) {
		t.Fatal("wildcard grant mismatch")
	}

	denied := User{Role: "operator", Grants: []DeviceGrant{{DeviceID: "dev-a", Capabilities: []string{}}}}
	if denied.HasAnyAccess("dev-a") || denied.HasCapability("dev-a", CapTerminal) {
		t.Fatal("empty grant should deny access")
	}

	owner := User{Role: "admin"}
	if !owner.HasCapability("any-device", CapFiles) {
		t.Fatal("owner must have every capability")
	}
}

func TestNormalizeGrantsRejectsUnknownCapability(t *testing.T) {
	if _, err := normalizeGrants([]DeviceGrant{{DeviceID: "dev-a", Capabilities: []string{"root.everything"}}}); err == nil {
		t.Fatal("unknown capability should be rejected")
	}
	normalized, err := normalizeGrants([]DeviceGrant{
		{DeviceID: "dev-a", Capabilities: []string{CapTerminal, CapTerminal, CapAgent}},
	})
	if err != nil {
		t.Fatal(err)
	}
	if len(normalized) != 1 || len(normalized[0].Capabilities) != 2 {
		t.Fatalf("normalized grants = %+v", normalized)
	}
}

func TestSingleOwnerAndTransfer(t *testing.T) {
	reg, err := NewRegistry(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer func() { _ = reg.Close() }()
	if err := reg.EnsureUser("owner", "secret", "admin"); err != nil {
		t.Fatal(err)
	}
	if err := reg.CreateUserWithGrants("second", "secret", "admin", nil, nil, time.Time{}); err == nil {
		t.Fatal("second owner creation should fail")
	}
	if err := reg.CreateUserWithGrants("alice", "secret", "operator", nil, []DeviceGrant{{DeviceID: "dev-a", Capabilities: []string{CapAgent}}}, time.Time{}); err != nil {
		t.Fatal(err)
	}
	alice, err := reg.GetUser("alice")
	if err != nil || len(alice.Grants) != 1 || len(alice.DeviceIDs) != 1 || alice.DeviceIDs[0] != "dev-a" {
		t.Fatalf("alice = %+v err=%v", alice, err)
	}
	if err := reg.TransferOwnerTo("alice"); err != nil {
		t.Fatal(err)
	}
	owner, _ := reg.GetUser("owner")
	alice, _ = reg.GetUser("alice")
	if owner.Role != "operator" || alice.Role != "admin" {
		t.Fatalf("roles after transfer owner=%q alice=%q", owner.Role, alice.Role)
	}
	if err := reg.TransferOwnerTo("alice"); err == nil {
		t.Fatal("transferring to current owner should fail")
	}
}

func TestUserDeviceAndCapabilityEndpoints(t *testing.T) {
	srv, err := NewServer(Config{AdminToken: "admin-token", DataDir: t.TempDir(), AdminUser: "owner", AdminPassword: "secret"})
	if err != nil {
		t.Fatal(err)
	}
	defer func() { _ = srv.Close() }()
	for _, id := range []string{"dev-a", "dev-b"} {
		if _, err := srv.reg.Upsert(id, id, id, "linux", "amd64", nil, ""); err != nil {
			t.Fatal(err)
		}
	}
	ts := httptest.NewServer(srv.Handler())
	defer ts.Close()
	login := func(username, password string) string {
		body, _ := json.Marshal(map[string]string{"username": username, "password": password})
		resp, err := http.Post(ts.URL+"/api/login", "application/json", bytes.NewReader(body))
		if err != nil {
			t.Fatal(err)
		}
		defer func() { _ = resp.Body.Close() }()
		var out struct {
			Token string `json:"token"`
		}
		if err := json.NewDecoder(resp.Body).Decode(&out); err != nil {
			t.Fatal(err)
		}
		return out.Token
	}
	ownerToken := login("owner", "secret")
	createBody := []byte(`{
		"username":"alice","password":"pw123456","role":"operator",
		"grants":[{"deviceId":"dev-a","capabilities":["device.view","agent","files"]}]
	}`)
	req, _ := http.NewRequest(http.MethodPost, ts.URL+"/api/users", bytes.NewReader(createBody))
	req.Header.Set("Authorization", "Bearer "+ownerToken)
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	_ = resp.Body.Close()
	if resp.StatusCode != http.StatusCreated {
		t.Fatalf("create user status = %d", resp.StatusCode)
	}
	aliceToken := login("alice", "pw123456")

	get := func(path, token string) int {
		req, _ := http.NewRequest(http.MethodGet, ts.URL+path, nil)
		req.Header.Set("Authorization", "Bearer "+token)
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		_ = resp.Body.Close()
		return resp.StatusCode
	}
	if code := get("/api/devices", aliceToken); code != http.StatusOK {
		t.Fatalf("devices status = %d", code)
	}
	resp, err = http.Get(ts.URL + "/api/health")
	if err != nil {
		t.Fatal(err)
	}
	_ = resp.Body.Close()
	if code := get("/api/devices/dev-b", aliceToken); code != http.StatusForbidden {
		t.Fatalf("dev-b detail status = %d, want 403", code)
	}
	if code := get("/api/devices/dev-a", aliceToken); code != http.StatusOK {
		t.Fatalf("dev-a detail status = %d, want 200", code)
	}

	ticket := func(kind string, token string) int {
		req, _ := http.NewRequest(http.MethodPost, ts.URL+"/api/ws-ticket?device=dev-a&kind="+kind, nil)
		req.Header.Set("Authorization", "Bearer "+token)
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		_ = resp.Body.Close()
		return resp.StatusCode
	}
	if code := ticket("agent", aliceToken); code != http.StatusOK {
		t.Fatalf("agent ticket status = %d, want 200", code)
	}
	if code := ticket("terminal", aliceToken); code != http.StatusForbidden {
		t.Fatalf("terminal ticket status = %d, want 403", code)
	}
	if code := ticket("desktop", aliceToken); code != http.StatusForbidden {
		t.Fatalf("desktop ticket status = %d, want 403", code)
	}
	if code := ticket("screen-media", aliceToken); code != http.StatusForbidden {
		t.Fatalf("screen-media ticket status = %d, want 403", code)
	}
	if code := srv.canAccessWS("alice", "dev-a", "files", "upload"); !code {
		t.Fatal("files grant should allow file operations")
	}
	if srv.canAccessWS("alice", "dev-a", "files", "upload") != srv.canAccessWS("alice", "dev-a", "files", "download") {
		t.Fatal("files capability must not split read and write")
	}

	// Only owner can manage users; capability catalog is admin-only.
	if code := get("/api/users", aliceToken); code != http.StatusForbidden {
		t.Fatalf("operator users list status = %d, want 403", code)
	}
	if code := get("/api/user-capabilities", ownerToken); code != http.StatusOK {
		t.Fatalf("owner capability catalog status = %d", code)
	}
}

func TestTransferOwnerEndpoint(t *testing.T) {
	srv, err := NewServer(Config{AdminToken: "admin-token", DataDir: t.TempDir(), AdminUser: "owner", AdminPassword: "secret"})
	if err != nil {
		t.Fatal(err)
	}
	defer func() { _ = srv.Close() }()
	if err := srv.reg.CreateUser("alice", "pw123456", "operator", nil, time.Time{}); err != nil {
		t.Fatal(err)
	}
	ts := httptest.NewServer(srv.Handler())
	defer ts.Close()
	req, _ := http.NewRequest(http.MethodPost, ts.URL+"/api/users/alice/transfer-owner", nil)
	req.Header.Set("Authorization", "Bearer admin-token")
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	_ = resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("transfer status = %d", resp.StatusCode)
	}
	owner, _ := srv.reg.GetUser("owner")
	alice, _ := srv.reg.GetUser("alice")
	if owner.Role != "operator" || alice.Role != "admin" {
		t.Fatalf("owner=%q alice=%q", owner.Role, alice.Role)
	}
}
