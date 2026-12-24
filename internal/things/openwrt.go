package things

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"strings"
	"time"
)

// OpenWRTAdapter controls an OpenWrt router through its ubus JSON-RPC HTTP
// endpoint (rpcd-mod-ucode / uhttpd). No agent is installed on the router; the
// gateway PC reaches it on the LAN. Credentials should come from the gateway
// secret store; the adapter accepts a secret lookup callback for production.
type OpenWRTAdapter struct {
	GatewayID string
	// ResolveSecret returns a credential value for a SecretRef. When nil, the
	// adapter falls back to locator.Config values (useful for tests/dev only).
	ResolveSecret func(ref string) (string, error)
	HTTPClient    *http.Client
}

func (OpenWRTAdapter) Manifest() Manifest {
	return Manifest{ID: "openwrt", Name: "OpenWrt Router (ubus)", Version: "1.0.0", Kinds: []Kind{KindRouter}, Runtime: "inprocess",
		Discovery: []string{"manual", "ssdp", "mdns"}, Transports: []string{"http", "ubus"}, Permissions: []string{"lan", "secrets"},
		Capabilities: []CapabilityDescriptor{
			{Name: "router.info", Description: "Router model, firmware and uptime", Risk: RiskSafe},
			{Name: "router.wan_status", Description: "WAN interface state, protocol, address and uptime", Risk: RiskSafe},
			{Name: "router.wifi_status", Description: "Wireless radios and SSIDs", Risk: RiskSafe},
			{Name: "router.reboot", Description: "Reboot the router", Risk: RiskConfirm, InputSchema: map[string]any{"type": "object", "properties": map[string]any{"confirm": map[string]any{"type": "boolean"}}}},
		}}
}

func (OpenWRTAdapter) Discover(context.Context, DiscoverRequest) ([]DiscoveredThing, error) {
	// OpenWrt discovery is manual in the first version; callers may pass a
	// configured address through PairRequest.
	return nil, nil
}

func (OpenWRTAdapter) Pair(_ context.Context, req PairRequest) (Locator, map[string]any, error) {
	address := strings.TrimSpace(req.Discovered.Address)
	if address == "" {
		address = fmt.Sprint(req.Config["address"])
	}
	if address == "" || address == "<nil>" {
		return Locator{}, nil, errors.New("openwrt: address is required")
	}
	return Locator{AdapterID: "openwrt", Protocol: "ubus", Address: address, Config: req.Config}, map[string]any{"vendor": "OpenWrt"}, nil
}

func (a OpenWRTAdapter) Open(_ context.Context, loc Locator, thingID ID) (ThingSession, error) {
	address := strings.TrimSpace(loc.Address)
	if address == "" {
		return nil, errors.New("openwrt: empty address")
	}
	if !strings.Contains(address, "://") {
		address = "http://" + address
	}
	address = strings.TrimRight(address, "/")
	client := a.HTTPClient
	if client == nil {
		client = &http.Client{Timeout: 12 * time.Second}
	}
	username := fmt.Sprint(loc.Config["username"])
	if loc.Config["username"] == nil {
		username = "root"
	}
	password := ""
	if passwordRef := fmt.Sprint(loc.Config["passwordRef"]); passwordRef != "" && passwordRef != "<nil>" && a.ResolveSecret != nil {
		if v, err := a.ResolveSecret(passwordRef); err == nil {
			password = v
		}
	}
	if password == "" {
		if v, ok := loc.Config["password"].(string); ok {
			password = v
		}
	}
	return &openWRTSession{baseURL: address, client: client, username: username, password: password, thingID: thingID}, nil
}

type openWRTSession struct {
	baseURL   string
	client    *http.Client
	username  string
	password  string
	sessionID string
	thingID   ID
}

func (s *openWRTSession) Descriptor() ThingDescriptor {
	return ThingDescriptor{Model: "OpenWrt", Capabilities: OpenWRTAdapter{}.Manifest().Capabilities}
}

func (s *openWRTSession) Close() error { return nil }

func (s *openWRTSession) Subscribe(context.Context, string) (<-chan Event, error) {
	return nil, ErrUnsupported
}

func (s *openWRTSession) Snapshot(ctx context.Context) (map[string]any, error) {
	info, err := s.ubusCall(ctx, "system", "info", map[string]any{})
	if err != nil {
		return nil, err
	}
	return map[string]any{"adapter": "openwrt", "reachable": true, "uptime": info["uptime"], "system": info["system"]}, nil
}

func (s *openWRTSession) Invoke(ctx context.Context, capability string, _ map[string]any) (map[string]any, error) {
	switch capability {
	case "router.info":
		return s.ubusCall(ctx, "system", "info", map[string]any{})
	case "router.wan_status":
		raw, err := s.ubusCall(ctx, "network.interface", "dump", map[string]any{})
		if err != nil {
			return nil, err
		}
		interfaces, _ := raw["interface"].([]any)
		for _, item := range interfaces {
			m, _ := item.(map[string]any)
			name := fmt.Sprint(m["interface"])
			if name != "wan" && name != "wan6" && name != "wwan" {
				continue
			}
			ipv4, _ := m["ipv4-address"].([]any)
			var addr string
			if len(ipv4) > 0 {
				if first, ok := ipv4[0].(map[string]any); ok {
					addr = fmt.Sprint(first["address"])
				}
			}
			return map[string]any{"interface": name, "up": m["up"], "proto": m["proto"], "address": addr, "device": m["l3_device"]}, nil
		}
		return map[string]any{"interface": "wan", "up": false, "address": ""}, nil
	case "router.wifi_status":
		return s.ubusCall(ctx, "network.wireless", "status", map[string]any{})
	case "router.reboot":
		_, err := s.ubusCall(ctx, "system", "reboot", map[string]any{})
		if err != nil && !strings.Contains(strings.ToLower(err.Error()), "eof") {
			return nil, err
		}
		return map[string]any{"rebooting": true}, nil
	}
	return nil, ErrUnsupported
}

func (s *openWRTSession) ensureLogin(ctx context.Context) error {
	if s.sessionID != "" {
		return nil
	}
	var out struct {
		Result []json.RawMessage `json:"result"`
	}
	if err := s.rpc(ctx, "call", []any{"session", "login", map[string]any{"username": s.username, "password": s.password}}, &out); err != nil {
		return err
	}
	if len(out.Result) < 2 {
		return errors.New("openwrt: invalid login response")
	}
	var code int
	_ = json.Unmarshal(out.Result[0], &code)
	if code != 0 {
		return fmt.Errorf("openwrt: login failed (ubus code %d)", code)
	}
	var data struct {
		Session string `json:"ubus_rpc_session"`
	}
	if err := json.Unmarshal(out.Result[1], &data); err != nil || data.Session == "" {
		return errors.New("openwrt: missing ubus session")
	}
	s.sessionID = data.Session
	return nil
}

func (s *openWRTSession) ubusCall(ctx context.Context, object, method string, args map[string]any) (map[string]any, error) {
	if err := s.ensureLogin(ctx); err != nil {
		return nil, err
	}
	var out struct {
		Result []json.RawMessage `json:"result"`
	}
	if err := s.rpc(ctx, "call", []any{s.sessionID, object, method, args}, &out); err != nil {
		return nil, err
	}
	if len(out.Result) == 0 {
		return nil, errors.New("openwrt: empty ubus result")
	}
	var code int
	_ = json.Unmarshal(out.Result[0], &code)
	if code != 0 {
		return nil, fmt.Errorf("openwrt: ubus %s.%s failed (code %d)", object, method, code)
	}
	if len(out.Result) < 2 {
		return map[string]any{}, nil
	}
	var data map[string]any
	_ = json.Unmarshal(out.Result[1], &data)
	if data == nil {
		data = map[string]any{}
	}
	return data, nil
}

func (s *openWRTSession) rpc(ctx context.Context, method string, params any, out any) error {
	body, _ := json.Marshal(map[string]any{"jsonrpc": "2.0", "id": 1, "method": method, "params": params})
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, s.baseURL+"/ubus", bytes.NewReader(body))
	if err != nil {
		return err
	}
	req.Header.Set("Content-Type", "application/json")
	resp, err := s.client.Do(req)
	if err != nil {
		return err
	}
	defer func() { _ = resp.Body.Close() }()
	raw, err := io.ReadAll(io.LimitReader(resp.Body, 4<<20))
	if err != nil {
		return err
	}
	if resp.StatusCode >= 300 {
		return fmt.Errorf("openwrt: ubus HTTP %d", resp.StatusCode)
	}
	if err := json.Unmarshal(raw, out); err != nil {
		return fmt.Errorf("openwrt: bad ubus JSON: %w", err)
	}
	return nil
}
