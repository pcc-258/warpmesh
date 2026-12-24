package things

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strings"
	"time"
)

// HTTPAction describes how one capability maps to an HTTP endpoint. It is the
// configuration-driven adapter for vendor cloud APIs (AC, vehicle, camera,
// media server, generic LAN devices) that do not need custom Go code.
type HTTPAction struct {
	Method  string            `json:"method"`
	Path    string            `json:"path"` // may contain {arg} placeholders
	Headers map[string]string `json:"headers,omitempty"`
	Query   map[string]string `json:"query,omitempty"`
	Body    string            `json:"body,omitempty"` // JSON template; "{{args}}" injects remaining args
}

// HTTPJSONAdapter turns a manifest + endpoint map into a Thing adapter.
type HTTPJSONAdapter struct {
	ID            string                           `json:"id"`
	Name          string                           `json:"name"`
	Version       string                           `json:"version"`
	Kinds         []Kind                           `json:"kinds"`
	Capabilities  []CapabilityDescriptor           `json:"capabilities"`
	BaseURL       string                           `json:"baseUrl"`
	Actions       map[string]HTTPAction            `json:"actions"`
	Headers       map[string]string                `json:"headers,omitempty"`
	SecretRef     string                           `json:"secretRef,omitempty"`    // Authorization header bearer token or custom header via SecretHeader
	SecretHeader  string                           `json:"secretHeader,omitempty"` // default Authorization
	SecretPrefix  string                           `json:"secretPrefix,omitempty"` // e.g. "Bearer "
	ResolveSecret func(ref string) (string, error) `json:"-"`
	HTTPClient    *http.Client                     `json:"-"`
}

func (a HTTPJSONAdapter) Manifest() Manifest {
	v := a.Version
	if v == "" {
		v = "1.0.0"
	}
	return Manifest{ID: a.ID, Name: a.Name, Version: v, Kinds: a.Kinds, Capabilities: a.Capabilities,
		Runtime: "inprocess", Transports: []string{"http"}, Permissions: []string{"lan", "internet", "secrets"}, Discovery: []string{"manual"}}
}

func (a HTTPJSONAdapter) Discover(context.Context, DiscoverRequest) ([]DiscoveredThing, error) {
	return nil, nil
}

func (a HTTPJSONAdapter) Pair(_ context.Context, req PairRequest) (Locator, map[string]any, error) {
	if strings.TrimSpace(a.BaseURL) == "" {
		return Locator{}, nil, errors.New("httpjson: baseUrl is required")
	}
	return Locator{AdapterID: a.ID, Protocol: "http", Address: a.BaseURL, SecretRef: a.SecretRef, Config: map[string]any{"adapterId": a.ID}}, map[string]any{"vendor": "http-json"}, nil
}

func (a HTTPJSONAdapter) Open(context.Context, Locator, ID) (ThingSession, error) {
	if strings.TrimSpace(a.BaseURL) == "" {
		return nil, errors.New("httpjson: baseUrl is required")
	}
	client := a.HTTPClient
	if client == nil {
		client = &http.Client{Timeout: 15 * time.Second}
	}
	var secret string
	if a.SecretRef != "" && a.ResolveSecret != nil {
		v, err := a.ResolveSecret(a.SecretRef)
		if err != nil {
			return nil, err
		}
		secret = v
	}
	return &httpJSONSession{adapter: a, client: client, secret: secret}, nil
}

type httpJSONSession struct {
	adapter HTTPJSONAdapter
	client  *http.Client
	secret  string
}

func (s *httpJSONSession) Descriptor() ThingDescriptor {
	return ThingDescriptor{Model: s.adapter.ID, Capabilities: s.adapter.Capabilities}
}
func (s *httpJSONSession) Close() error { return nil }
func (s *httpJSONSession) Subscribe(context.Context, string) (<-chan Event, error) {
	return nil, ErrUnsupported
}
func (s *httpJSONSession) Snapshot(context.Context) (map[string]any, error) {
	return map[string]any{"adapter": s.adapter.ID, "reachable": true}, nil
}

func (s *httpJSONSession) Invoke(ctx context.Context, capability string, args map[string]any) (map[string]any, error) {
	action, ok := s.adapter.Actions[capability]
	if !ok {
		return nil, ErrUnsupported
	}
	method := strings.ToUpper(action.Method)
	if method == "" {
		method = http.MethodGet
	}
	remaining := map[string]any{}
	for k, v := range args {
		remaining[k] = v
	}
	path := action.Path
	for {
		i := strings.Index(path, "{")
		if i < 0 {
			break
		}
		j := strings.Index(path[i:], "}")
		if j < 0 {
			break
		}
		key := path[i+1 : i+j]
		val, exists := remaining[key]
		if !exists {
			return nil, fmt.Errorf("httpjson: missing path argument %q", key)
		}
		path = path[:i] + url.PathEscape(fmt.Sprint(val)) + path[i+j+1:]
		delete(remaining, key)
	}
	target := strings.TrimRight(s.adapter.BaseURL, "/") + "/" + strings.TrimLeft(path, "/")
	if method == http.MethodGet || method == http.MethodDelete {
		if len(remaining) > 0 {
			q := url.Values{}
			for k, v := range remaining {
				q.Set(k, fmt.Sprint(v))
			}
			target += "?" + q.Encode()
		}
	}
	var body io.Reader
	if method != http.MethodGet && method != http.MethodDelete {
		payload := remaining
		if action.Body != "" {
			switch {
			case strings.TrimSpace(action.Body) == "{{args}}":
				payload = remaining
			case strings.Contains(action.Body, "{{args}}"):
				merged := map[string]any{}
				if json.Unmarshal([]byte(action.Body), &merged) == nil {
					for k, v := range remaining {
						merged[k] = v
					}
					payload = merged
				} else {
					return nil, errors.New("httpjson: invalid body template")
				}
			default:
				raw := []byte(action.Body)
				body = bytes.NewReader(raw)
				payload = nil
			}
		}
		if payload != nil {
			raw, _ := json.Marshal(payload)
			body = bytes.NewReader(raw)
		}
	}
	req, err := http.NewRequestWithContext(ctx, method, target, body)
	if err != nil {
		return nil, err
	}
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	for k, v := range s.adapter.Headers {
		req.Header.Set(k, v)
	}
	for k, v := range action.Headers {
		req.Header.Set(k, v)
	}
	for k, v := range action.Query {
		req.Header.Set("X-Query-"+k, v)
	}
	if s.secret != "" {
		header := s.adapter.SecretHeader
		if header == "" {
			header = "Authorization"
		}
		prefix := s.adapter.SecretPrefix
		if prefix == "" && header == "Authorization" {
			prefix = "Bearer "
		}
		req.Header.Set(header, prefix+s.secret)
	}
	resp, err := s.client.Do(req)
	if err != nil {
		return nil, err
	}
	defer func() { _ = resp.Body.Close() }()
	raw, err := io.ReadAll(io.LimitReader(resp.Body, 4<<20))
	if err != nil {
		return nil, err
	}
	if resp.StatusCode >= 400 {
		return nil, fmt.Errorf("httpjson: HTTP %d: %s", resp.StatusCode, strings.TrimSpace(string(raw)))
	}
	out := map[string]any{"status": resp.StatusCode}
	var decoded map[string]any
	if json.Unmarshal(raw, &decoded) == nil {
		out["data"] = decoded
	} else {
		out["body"] = string(raw)
	}
	return out, nil
}
