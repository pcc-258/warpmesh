package things

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestHTTPJSONAdapterCloudAC(t *testing.T) {
	var gotAuth, gotMethod, gotPath string
	var gotBody map[string]any
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		gotAuth = r.Header.Get("Authorization")
		gotMethod = r.Method
		gotPath = r.URL.Path
		if r.Body != nil {
			_ = json.NewDecoder(r.Body).Decode(&gotBody)
		}
		switch r.URL.Path {
		case "/v1/ac/state":
			_ = json.NewEncoder(w).Encode(map[string]any{"power": true, "temperature": 26})
		case "/v1/ac/1/set":
			_ = json.NewEncoder(w).Encode(map[string]any{"ok": true})
		default:
			http.NotFound(w, r)
		}
	}))
	defer srv.Close()
	adapter := HTTPJSONAdapter{
		ID: "cloud-ac", Name: "Cloud AC", Kinds: []Kind{KindHVAC}, BaseURL: srv.URL, SecretRef: "ac/token",
		ResolveSecret: func(ref string) (string, error) {
			if ref == "ac/token" {
				return "tok-123", nil
			}
			return "", nil
		},
		Capabilities: []CapabilityDescriptor{{Name: "ac.state", Risk: RiskSafe}, {Name: "ac.set", Risk: RiskConfirm}},
		Actions: map[string]HTTPAction{
			"ac.state": {Method: "GET", Path: "/v1/ac/state"},
			"ac.set":   {Method: "POST", Path: "/v1/ac/{id}/set", Body: `{{args}}`},
		},
	}
	loc, _, err := adapter.Pair(context.Background(), PairRequest{})
	if err != nil {
		t.Fatal(err)
	}
	sess, err := adapter.Open(context.Background(), loc, "ac-1")
	if err != nil {
		t.Fatal(err)
	}
	out, err := sess.Invoke(context.Background(), "ac.state", nil)
	if err != nil || gotAuth != "Bearer tok-123" || gotMethod != "GET" || gotPath != "/v1/ac/state" {
		t.Fatalf("state out=%v err=%v auth=%s method=%s path=%s", out, err, gotAuth, gotMethod, gotPath)
	}
	out, err = sess.Invoke(context.Background(), "ac.set", map[string]any{"id": "1", "power": false, "temperature": 24})
	if err != nil || gotMethod != "POST" || gotPath != "/v1/ac/1/set" || gotBody["power"] != false || gotBody["temperature"] != float64(24) {
		t.Fatalf("set out=%v err=%v method=%s path=%s body=%v", out, err, gotMethod, gotPath, gotBody)
	}
	if _, err := sess.Invoke(context.Background(), "ac.nope", nil); err != ErrUnsupported {
		t.Fatalf("want unsupported, got %v", err)
	}
	if _, err := sess.Invoke(context.Background(), "ac.set", map[string]any{"power": true}); err == nil || !strings.Contains(err.Error(), "missing path argument") {
		t.Fatalf("want missing arg error, got %v", err)
	}
}
