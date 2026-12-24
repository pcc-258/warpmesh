package things

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestOpenWRTAdapterUbusFlow(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/ubus" {
			http.NotFound(w, r)
			return
		}
		var req struct {
			Method string `json:"method"`
			Params []any  `json:"params"`
		}
		_ = json.NewDecoder(r.Body).Decode(&req)
		if req.Method == "call" && len(req.Params) == 3 && req.Params[0] == "session" {
			_ = json.NewEncoder(w).Encode(map[string]any{"jsonrpc": "2.0", "id": 1, "result": []any{0, map[string]any{"ubus_rpc_session": "sid-123"}}})
			return
		}
		if req.Method == "call" && len(req.Params) == 4 {
			if req.Params[0] != "sid-123" {
				t.Errorf("session not propagated: %v", req.Params[0])
			}
			obj := req.Params[1].(string)
			method := req.Params[2].(string)
			switch obj + "." + method {
			case "system.info":
				_ = json.NewEncoder(w).Encode(map[string]any{"jsonrpc": "2.0", "id": 1, "result": []any{0, map[string]any{"uptime": 1234, "system": "OpenWrt"}}})
			case "network.interface.dump":
				_ = json.NewEncoder(w).Encode(map[string]any{"jsonrpc": "2.0", "id": 1, "result": []any{0, map[string]any{"interface": []any{map[string]any{"interface": "wan", "up": true, "proto": "dhcp", "l3_device": "eth0", "ipv4-address": []any{map[string]any{"address": "203.0.113.5"}}}}}}})
			case "network.wireless.status":
				_ = json.NewEncoder(w).Encode(map[string]any{"jsonrpc": "2.0", "id": 1, "result": []any{0, map[string]any{"radio0": map[string]any{"up": true}}}})
			default:
				_ = json.NewEncoder(w).Encode(map[string]any{"jsonrpc": "2.0", "id": 1, "result": []any{0, map[string]any{}}})
			}
			return
		}
	}))
	defer srv.Close()
	adapter := OpenWRTAdapter{GatewayID: "gw", HTTPClient: srv.Client()}
	loc, _, err := adapter.Pair(context.Background(), PairRequest{Discovered: DiscoveredThing{Address: srv.URL}, Config: map[string]any{"username": "root", "password": "secret"}})
	if err != nil {
		t.Fatal(err)
	}
	sess, err := adapter.Open(context.Background(), loc, "router-1")
	if err != nil {
		t.Fatal(err)
	}
	info, err := sess.Invoke(context.Background(), "router.info", nil)
	if err != nil || info["uptime"] != float64(1234) {
		t.Fatalf("info=%v err=%v", info, err)
	}
	wan, err := sess.Invoke(context.Background(), "router.wan_status", nil)
	if err != nil || wan["up"] != true || wan["address"] != "203.0.113.5" {
		t.Fatalf("wan=%v err=%v", wan, err)
	}
	wifi, err := sess.Invoke(context.Background(), "router.wifi_status", nil)
	if err != nil || wifi["radio0"] == nil {
		t.Fatalf("wifi=%v err=%v", wifi, err)
	}
	if _, err := sess.Invoke(context.Background(), "router.reboot", nil); err != nil {
		t.Fatalf("reboot: %v", err)
	}
	if _, err := sess.Invoke(context.Background(), "router.nope", nil); err == nil || !strings.Contains(err.Error(), "not supported") && err != ErrUnsupported {
		t.Fatalf("unsupported err=%v", err)
	}
}
