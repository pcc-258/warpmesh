package things

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/gorilla/websocket"
)

// MatterAdapter talks to a python-matter-server (matter-server) instance on the
// gateway PC. The server owns the Thread/Wi-Fi fabrics and controller; this
// adapter exposes generic Matter commands and state so locks, ACs, lights and
// sensors added to the fabric become Things without per-vendor code.
type MatterAdapter struct {
	ID           string                 `json:"id"`
	Name         string                 `json:"name"`
	Version      string                 `json:"version"`
	Kinds        []Kind                 `json:"kinds"`
	Capabilities []CapabilityDescriptor `json:"capabilities"`
	ServerURL    string                 `json:"serverUrl"` // ws://127.0.0.1:5580/ws
}

func (a MatterAdapter) effectiveID() string {
	if a.ID == "" {
		return "matter"
	}
	return a.ID
}
func (a MatterAdapter) effectiveName() string {
	if a.Name == "" {
		return "Matter / python-matter-server"
	}
	return a.Name
}

func (a MatterAdapter) Manifest() Manifest {
	v := a.Version
	if v == "" {
		v = "1.0.0"
	}
	kinds := a.Kinds
	if len(kinds) == 0 {
		kinds = []Kind{KindGeneric, KindLock, KindHVAC, KindSensor, KindMedia}
	}
	caps := a.Capabilities
	if len(caps) == 0 {
		caps = []CapabilityDescriptor{
			{Name: "matter.nodes", Description: "List nodes commissioned into the Matter fabric", Risk: RiskSafe},
			{Name: "matter.node_state", Description: "Get a node's endpoints and cluster attributes", Risk: RiskSafe, InputSchema: map[string]any{"type": "object", "required": []string{"node_id"}, "properties": map[string]any{"node_id": map[string]any{"type": "integer"}}}},
			{Name: "matter.command", Description: "Send a Matter cluster command to a node endpoint", Risk: RiskConfirm, InputSchema: map[string]any{"type": "object", "required": []string{"node_id", "endpoint_id", "cluster_id", "command_name"}, "properties": map[string]any{"node_id": map[string]any{"type": "integer"}, "endpoint_id": map[string]any{"type": "integer"}, "cluster_id": map[string]any{"type": "integer"}, "command_name": map[string]any{"type": "string"}, "payload": map[string]any{"type": "object"}}}},
		}
	}
	return Manifest{ID: a.effectiveID(), Name: a.effectiveName(), Version: v, Kinds: kinds, Capabilities: caps, Runtime: "inprocess", Transports: []string{"matter", "websocket"}, Permissions: []string{"lan"}, Discovery: []string{"matter"}}
}

func (a MatterAdapter) Discover(context.Context, DiscoverRequest) ([]DiscoveredThing, error) {
	return nil, nil
}

func (a MatterAdapter) Pair(context.Context, PairRequest) (Locator, map[string]any, error) {
	if strings.TrimSpace(a.ServerURL) == "" {
		return Locator{}, nil, errors.New("matter: serverUrl is required")
	}
	return Locator{AdapterID: a.effectiveID(), Protocol: "matter-ws", Address: a.ServerURL}, map[string]any{"vendor": "matter-server"}, nil
}

func (a MatterAdapter) Open(ctx context.Context, loc Locator, thingID ID) (ThingSession, error) {
	url := a.ServerURL
	if strings.TrimSpace(url) == "" {
		url = loc.Address
	}
	if strings.TrimSpace(url) == "" {
		return nil, errors.New("matter: serverUrl is required")
	}
	sess := &matterSession{adapter: a, url: url, pending: map[string]chan matterReply{}}
	if err := sess.start(ctx); err != nil {
		return nil, err
	}
	return sess, nil
}

type matterReply struct {
	Result json.RawMessage `json:"result"`
	Error  json.RawMessage `json:"error"`
}

type matterSession struct {
	adapter  MatterAdapter
	url      string
	mu       sync.Mutex
	conn     *websocket.Conn
	pending  map[string]chan matterReply
	closed   chan struct{}
	nextID   atomic.Uint64
	closeOne sync.Once
}

func (s *matterSession) start(ctx context.Context) error {
	dialer := websocket.Dialer{HandshakeTimeout: 8 * time.Second}
	conn, _, err := dialer.DialContext(ctx, s.url, nil)
	if err != nil {
		return fmt.Errorf("matter: connect %s: %w", s.url, err)
	}
	s.conn = conn
	s.closed = make(chan struct{})
	go s.readLoop()
	// start_listening returns the initial node snapshot on real matter-server.
	_, err = s.call(ctx, "start_listening", map[string]any{})
	if err != nil && !strings.Contains(strings.ToLower(err.Error()), "already") {
		// Some test doubles omit start_listening; continue only if get_nodes works.
		if _, nerr := s.call(ctx, "get_nodes", map[string]any{}); nerr != nil {
			_ = s.Close()
			return err
		}
	}
	return nil
}

func (s *matterSession) readLoop() {
	defer s.closeOne.Do(func() { close(s.closed) })
	for {
		_, data, err := s.conn.ReadMessage()
		if err != nil {
			return
		}
		var msg struct {
			MessageID string          `json:"message_id"`
			Result    json.RawMessage `json:"result"`
			Error     json.RawMessage `json:"error"`
		}
		if json.Unmarshal(data, &msg) != nil || msg.MessageID == "" {
			continue
		}
		s.mu.Lock()
		ch := s.pending[msg.MessageID]
		s.mu.Unlock()
		if ch != nil {
			select {
			case ch <- matterReply{Result: msg.Result, Error: msg.Error}:
			default:
			}
		}
	}
}

func (s *matterSession) call(ctx context.Context, command string, args map[string]any) (json.RawMessage, error) {
	id := fmt.Sprint(s.nextID.Add(1))
	ch := make(chan matterReply, 1)
	s.mu.Lock()
	s.pending[id] = ch
	s.mu.Unlock()
	defer func() { s.mu.Lock(); delete(s.pending, id); s.mu.Unlock() }()
	payload, _ := json.Marshal(map[string]any{"message_id": id, "command": command, "args": args})
	s.mu.Lock()
	err := s.conn.WriteMessage(websocket.TextMessage, payload)
	s.mu.Unlock()
	if err != nil {
		return nil, err
	}
	select {
	case <-ctx.Done():
		return nil, ctx.Err()
	case <-s.closed:
		return nil, errors.New("matter: connection closed")
	case rep := <-ch:
		if len(rep.Error) > 0 && string(rep.Error) != "null" && string(rep.Error) != "{}" {
			return nil, fmt.Errorf("matter: %s: %s", command, string(rep.Error))
		}
		return rep.Result, nil
	}
}

func (s *matterSession) Descriptor() ThingDescriptor {
	return ThingDescriptor{Model: "matter-server", Capabilities: s.adapter.Manifest().Capabilities}
}
func (s *matterSession) Subscribe(context.Context, string) (<-chan Event, error) {
	return nil, ErrUnsupported
}
func (s *matterSession) Snapshot(ctx context.Context) (map[string]any, error) {
	raw, err := s.call(ctx, "get_nodes", map[string]any{})
	if err != nil {
		return nil, err
	}
	var nodes []map[string]any
	if json.Unmarshal(raw, &nodes) != nil {
		nodes = nil
	}
	return map[string]any{"adapter": "matter", "reachable": true, "nodeCount": len(nodes)}, nil
}

func numArg(args map[string]any, key string) (int, bool) {
	switch v := args[key].(type) {
	case float64:
		return int(v), true
	case int:
		return v, true
	case json.Number:
		n, err := v.Int64()
		return int(n), err == nil
	default:
		return 0, false
	}
}

func (s *matterSession) Invoke(ctx context.Context, capability string, args map[string]any) (map[string]any, error) {
	switch capability {
	case "matter.nodes":
		raw, err := s.call(ctx, "get_nodes", map[string]any{})
		if err != nil {
			return nil, err
		}
		var out any
		if json.Unmarshal(raw, &out) == nil {
			return map[string]any{"nodes": out}, nil
		}
		return map[string]any{"nodes": []any{}}, nil
	case "matter.node_state":
		nodeID, ok := numArg(args, "node_id")
		if !ok {
			return nil, errors.New("matter: node_id is required")
		}
		raw, err := s.call(ctx, "get_node", map[string]any{"node_id": nodeID})
		if err != nil {
			return nil, err
		}
		var out any
		if json.Unmarshal(raw, &out) == nil {
			return map[string]any{"node": out}, nil
		}
		return map[string]any{}, nil
	case "matter.command":
		nodeID, ok1 := numArg(args, "node_id")
		endpoint, ok2 := numArg(args, "endpoint_id")
		cluster, ok3 := numArg(args, "cluster_id")
		cmdName, _ := args["command_name"].(string)
		if !ok1 || !ok2 || !ok3 || cmdName == "" {
			return nil, errors.New("matter: node_id, endpoint_id, cluster_id and command_name are required")
		}
		payload, _ := args["payload"].(map[string]any)
		if payload == nil {
			payload = map[string]any{}
		}
		raw, err := s.call(ctx, "device_command", map[string]any{"node_id": nodeID, "endpoint_id": endpoint, "cluster_id": cluster, "command_name": cmdName, "payload": payload})
		if err != nil {
			return nil, err
		}
		var out map[string]any
		if json.Unmarshal(raw, &out) == nil && out != nil {
			return out, nil
		}
		return map[string]any{"sent": true}, nil
	}
	return nil, ErrUnsupported
}

func (s *matterSession) Close() error {
	var err error
	s.closeOne.Do(func() {
		if s.closed != nil {
			close(s.closed)
		}
		if s.conn != nil {
			err = s.conn.Close()
		}
	})
	return err
}
