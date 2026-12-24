package things

import (
	"bufio"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os/exec"
	"sync"
	"sync/atomic"
)

// StdioAdapter hosts an adapter written in any language as a subprocess. The
// wire protocol is newline-delimited JSON objects:
//
//	-> {"id":1,"method":"manifest","params":{}}
//	<- {"id":1,"result":{...Manifest...}}
//	-> {"id":2,"method":"invoke","params":{"thingId":"...","capability":"...","args":{...}}}
//	<- {"id":2,"result":{"data":{...}},"error":""}
//
// Methods: manifest, discover, pair, open, invoke, snapshot, subscribe, close.
// stderr is reserved for adapter logs; secrets in pair params use secretValues
// only in memory, never on the wire in production gateways.
type StdioAdapter struct {
	cmd      *exec.Cmd
	stdin    io.WriteCloser
	mu       sync.Mutex
	nextID   atomic.Uint64
	pending  map[uint64]chan rpcReply
	manifest Manifest
	closed   chan struct{}
	closeOne sync.Once
	procMu   sync.Mutex
}

type rpcReply struct {
	Result json.RawMessage `json:"result,omitempty"`
	Error  string          `json:"error,omitempty"`
}

func StartStdioAdapter(command string, args []string, env []string) (*StdioAdapter, error) {
	cmd := exec.Command(command, args...)
	if len(env) > 0 {
		cmd.Env = append(cmd.Environ(), env...)
	}
	stdin, err := cmd.StdinPipe()
	if err != nil {
		return nil, err
	}
	stdout, err := cmd.StdoutPipe()
	if err != nil {
		return nil, err
	}
	if err := cmd.Start(); err != nil {
		return nil, err
	}
	a := &StdioAdapter{cmd: cmd, stdin: stdin, pending: map[uint64]chan rpcReply{}, closed: make(chan struct{})}
	go a.readLoop(stdout)
	var m Manifest
	if err := a.call(context.Background(), "manifest", map[string]any{}, &m); err != nil {
		_ = a.Close()
		return nil, fmt.Errorf("adapter manifest: %w", err)
	}
	if err := ValidateManifest(m); err != nil {
		_ = a.Close()
		return nil, err
	}
	a.manifest = m
	return a, nil
}

func (a *StdioAdapter) Manifest() Manifest { return a.manifest }

func (a *StdioAdapter) call(ctx context.Context, method string, params any, out any) error {
	id := a.nextID.Add(1)
	ch := make(chan rpcReply, 1)
	a.mu.Lock()
	a.pending[id] = ch
	a.mu.Unlock()
	defer func() { a.mu.Lock(); delete(a.pending, id); a.mu.Unlock() }()
	raw, err := json.Marshal(map[string]any{"id": id, "method": method, "params": params})
	if err != nil {
		return err
	}
	raw = append(raw, '\n')
	if _, err := a.stdin.Write(raw); err != nil {
		return err
	}
	select {
	case <-ctx.Done():
		return ctx.Err()
	case <-a.closed:
		return errors.New("adapter closed")
	case rep := <-ch:
		if rep.Error != "" {
			return errors.New(rep.Error)
		}
		if out != nil && len(rep.Result) > 0 {
			if err := json.Unmarshal(rep.Result, out); err != nil {
				return err
			}
		}
		return nil
	}
}

func (a *StdioAdapter) readLoop(r io.Reader) {
	scanner := bufio.NewScanner(r)
	scanner.Buffer(make([]byte, 64*1024), 4<<20)
	for scanner.Scan() {
		var msg struct {
			ID     uint64          `json:"id"`
			Result json.RawMessage `json:"result"`
			Error  string          `json:"error"`
		}
		if json.Unmarshal(scanner.Bytes(), &msg) != nil {
			continue
		}
		a.mu.Lock()
		ch := a.pending[msg.ID]
		a.mu.Unlock()
		if ch != nil {
			ch <- rpcReply{Result: msg.Result, Error: msg.Error}
		}
	}
	a.closeOne.Do(func() { close(a.closed) })
}

func (a *StdioAdapter) Discover(ctx context.Context, req DiscoverRequest) ([]DiscoveredThing, error) {
	var out struct {
		Things []DiscoveredThing `json:"things"`
	}
	if err := a.call(ctx, "discover", req, &out); err != nil {
		return nil, err
	}
	return out.Things, nil
}

func (a *StdioAdapter) Pair(ctx context.Context, req PairRequest) (Locator, map[string]any, error) {
	var out struct {
		Locator  Locator        `json:"locator"`
		Metadata map[string]any `json:"metadata"`
	}
	if err := a.call(ctx, "pair", req, &out); err != nil {
		return Locator{}, nil, err
	}
	return out.Locator, out.Metadata, nil
}

func (a *StdioAdapter) Open(ctx context.Context, loc Locator, thingID ID) (ThingSession, error) {
	var desc ThingDescriptor
	if err := a.call(ctx, "open", map[string]any{"locator": loc, "thingId": thingID}, &desc); err != nil {
		return nil, err
	}
	return &stdioSession{a: a, thingID: thingID, desc: desc}, nil
}

type stdioSession struct {
	a       *StdioAdapter
	thingID ID
	desc    ThingDescriptor
}

func (s *stdioSession) Descriptor() ThingDescriptor { return s.desc }

func (s *stdioSession) Invoke(ctx context.Context, capability string, args map[string]any) (map[string]any, error) {
	var out struct {
		Data map[string]any `json:"data"`
	}
	err := s.a.call(ctx, "invoke", map[string]any{"thingId": s.thingID, "capability": capability, "args": args}, &out)
	return out.Data, err
}

func (s *stdioSession) Snapshot(ctx context.Context) (map[string]any, error) {
	var out struct {
		Data map[string]any `json:"data"`
	}
	err := s.a.call(ctx, "snapshot", map[string]any{"thingId": s.thingID}, &out)
	return out.Data, err
}

func (s *stdioSession) Subscribe(ctx context.Context, capability string) (<-chan Event, error) {
	return nil, errors.New("stdio streaming requires callback transport; use polling Snapshot for now")
}

func (s *stdioSession) Close() error {
	_ = s.a.call(context.Background(), "close", map[string]any{"thingId": s.thingID}, nil)
	return nil
}

func (a *StdioAdapter) Close() error {
	var err error
	a.closeOne.Do(func() {
		close(a.closed)
		_ = a.stdin.Close()
		if a.cmd != nil && a.cmd.Process != nil {
			_ = a.cmd.Process.Kill()
		}
		if a.cmd != nil {
			err = a.cmd.Wait()
		}
	})
	return err
}
