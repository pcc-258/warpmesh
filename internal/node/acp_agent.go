package node

import (
	"bufio"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"strings"
	"sync"
	"time"

	"github.com/pcc-258/warpmesh/internal/protocol"
)

// acpSession speaks Agent Client Protocol (JSON-RPC over stdio) to a structured
// agent such as DeepSeek Harness (`dsh --profile acp`). Unlike the PTY path,
// prompts and streaming messages are typed JSON, so clients render a chat page
// instead of a terminal emulator.
type acpSession struct {
	cmd       *exec.Cmd
	stdin     io.WriteCloser
	mu        sync.Mutex
	pending   map[uint64]chan acpReply
	nextID    uint64
	acpSID    string
	cwd       string
	agentID   string
	agentName string
	kind      string
	sessionID string
	closed    chan struct{}
	closeOnce sync.Once
	send      func(protocol.Message) error
}

type acpReply struct {
	Result json.RawMessage `json:"result"`
	Error  json.RawMessage `json:"error"`
}

func (a *Node) startACPAgent(msg protocol.Message, spec AgentSpec, info protocol.AgentInfo, cwd string) error {
	argv := append([]string(nil), spec.Command...)
	cmd := exec.Command(argv[0], argv[1:]...)
	if cwd != "" {
		cmd.Dir = cwd
	}
	stdin, err := cmd.StdinPipe()
	if err != nil {
		return err
	}
	stdout, err := cmd.StdoutPipe()
	if err != nil {
		return err
	}
	if err := cmd.Start(); err != nil {
		return err
	}
	sess := &acpSession{cmd: cmd, stdin: stdin, pending: map[uint64]chan acpReply{}, agentID: spec.ID, agentName: info.Name, kind: "acp", sessionID: msg.SessionID, closed: make(chan struct{}), send: a.sendAgentMessageFor(msg.SessionID)}
	go sess.readLoop(stdout)
	if err := sess.initialize(cwd); err != nil {
		_ = sess.Close()
		return a.sendAgentError(msg, err)
	}
	a.mu.Lock()
	prevTerm := a.agentSessions[msg.SessionID]
	delete(a.agentSessions, msg.SessionID)
	prevACP := a.acpSessions[msg.SessionID]
	a.acpSessions[msg.SessionID] = sess
	a.mu.Unlock()
	if prevTerm != nil {
		_ = prevTerm.Close()
	}
	if prevACP != nil {
		_ = prevACP.Close()
	}
	return a.send(protocol.Message{Type: protocol.TypeAgentStarted, SessionID: msg.SessionID, AgentID: spec.ID, AgentName: info.Name, AgentKind: "acp"})
}

func (a *Node) sendAgentMessageFor(sessionID string) func(protocol.Message) error {
	return func(m protocol.Message) error {
		if m.Type == protocol.TypeAgentMessage {
			if raw, derr := protocol.DecodeData(m.Data); derr == nil {
				if enc, pub, ok := a.e2eeEncrypt(sessionID, raw); ok {
					m.Data = enc
					m.Encrypted = true
					m.E2EEPub = pub
				}
			}
		}
		return a.send(m)
	}
}

func (s *acpSession) readLoop(r io.Reader) {
	defer s.closeOnce.Do(func() { close(s.closed) })
	scanner := bufio.NewScanner(r)
	scanner.Buffer(make([]byte, 64*1024), 4<<20)
	for scanner.Scan() {
		line := strings.TrimSpace(scanner.Text())
		if line == "" {
			continue
		}
		var msg struct {
			ID     json.RawMessage `json:"id"`
			Method string          `json:"method"`
			Params json.RawMessage `json:"params"`
			Result json.RawMessage `json:"result"`
			Error  json.RawMessage `json:"error"`
		}
		if json.Unmarshal([]byte(line), &msg) != nil {
			continue
		}
		if msg.Method == "session/update" {
			s.handleUpdate(msg.Params)
			continue
		}
		if len(msg.ID) > 0 && msg.Method == "" {
			var id uint64
			if json.Unmarshal(msg.ID, &id) == nil {
				s.mu.Lock()
				ch := s.pending[id]
				s.mu.Unlock()
				if ch != nil {
					select {
					case ch <- acpReply{Result: msg.Result, Error: msg.Error}:
					default:
					}
				}
				continue
			}
		}
		if msg.Method != "" && len(msg.ID) > 0 {
			// Client->agent request (e.g. fs/read_text_file, session/request_permission).
			// This bridge supports text-only chat; answer permission requests with cancel.
			s.mu.Lock()
			id := s.nextID
			s.nextID++
			s.mu.Unlock()
			_ = id
			_ = s.writeJSON(map[string]any{"jsonrpc": "2.0", "id": json.RawMessage(msg.ID), "result": map[string]any{"outcome": map[string]any{"outcome": "cancelled"}}})
		}
	}
	_ = s.send(protocol.Message{Type: protocol.TypeAgentExit, SessionID: s.sessionID, AgentID: s.agentID, AgentName: s.agentName, AgentKind: "acp", Error: "acp process exited"})
}

func (s *acpSession) handleUpdate(raw json.RawMessage) {
	var p struct {
		Update struct {
			SessionUpdate string          `json:"sessionUpdate"`
			MessageID     string          `json:"messageId"`
			Content       json.RawMessage `json:"content"`
			Title         string          `json:"title"`
			Status        string          `json:"status"`
			Used          int             `json:"used"`
			Size          int             `json:"size"`
		} `json:"update"`
	}
	if json.Unmarshal(raw, &p) != nil {
		return
	}
	u := p.Update
	out := map[string]any{"kind": u.SessionUpdate, "messageId": u.MessageID}
	switch u.SessionUpdate {
	case "agent_message_chunk", "agent_thought_chunk":
		var c struct {
			Type string `json:"type"`
			Text string `json:"text"`
		}
		_ = json.Unmarshal(u.Content, &c)
		out["text"] = c.Text
	case "tool_call", "tool_call_update":
		out["title"] = u.Title
		out["status"] = u.Status
	case "usage_update":
		out["used"] = u.Used
		out["size"] = u.Size
	}
	s.emit(out)
}

func (s *acpSession) emit(obj map[string]any) {
	raw, _ := json.Marshal(obj)
	_ = s.send(protocol.Message{Type: protocol.TypeAgentMessage, SessionID: s.sessionID, AgentID: s.agentID, AgentName: s.agentName, AgentKind: "acp", Data: protocol.EncodeData(raw)})
}

func (s *acpSession) writeJSON(v any) error {
	raw, err := json.Marshal(v)
	if err != nil {
		return err
	}
	raw = append(raw, '\n')
	s.mu.Lock()
	_, err = s.stdin.Write(raw)
	s.mu.Unlock()
	return err
}

func (s *acpSession) call(ctx context.Context, method string, params any, out any) error {
	s.mu.Lock()
	id := s.nextID + 1
	s.nextID = id
	ch := make(chan acpReply, 1)
	s.pending[id] = ch
	s.mu.Unlock()
	defer func() { s.mu.Lock(); delete(s.pending, id); s.mu.Unlock() }()
	if err := s.writeJSON(map[string]any{"jsonrpc": "2.0", "id": id, "method": method, "params": params}); err != nil {
		return err
	}
	select {
	case <-ctx.Done():
		return ctx.Err()
	case <-s.closed:
		return errors.New("acp process closed")
	case rep := <-ch:
		if len(rep.Error) > 0 && string(rep.Error) != "null" {
			return fmt.Errorf("acp %s: %s", method, string(rep.Error))
		}
		if out != nil && len(rep.Result) > 0 {
			if err := json.Unmarshal(rep.Result, out); err != nil {
				return err
			}
		}
		return nil
	}
}

func (s *acpSession) initialize(cwd string) error {
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()
	var initRes map[string]any
	if err := s.call(ctx, "initialize", map[string]any{"protocolVersion": 1, "clientCapabilities": map[string]any{"fs": map[string]any{"readTextFile": false, "writeTextFile": false}, "terminal": false}, "clientInfo": map[string]any{"name": "warpmesh", "version": "1.0"}}, &initRes); err != nil {
		return err
	}
	if cwd == "" {
		cwd = "."
	}
	s.cwd = cwd
	return nil
}

func (s *acpSession) ensureSession() error {
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	cwd := s.cwd
	if cwd == "" || cwd == "." {
		cwd, _ = os.UserHomeDir()
	}
	var raw json.RawMessage
	if err := s.call(ctx, "session/new", map[string]any{"cwd": cwd, "mcpServers": []any{}}, &raw); err != nil {
		return err
	}
	var res struct {
		SessionID string `json:"sessionId"`
	}
	_ = json.Unmarshal(raw, &res)
	if res.SessionID == "" {
		return errors.New("acp: empty session id")
	}
	s.acpSID = res.SessionID
	s.cwd = cwd
	s.setSessionState(raw, cwd)
	return nil
}

func (s *acpSession) Prompt(text string) error {
	if s.acpSID == "" {
		if err := s.ensureSession(); err != nil {
			s.emit(map[string]any{"kind": "error", "error": err.Error()})
			return nil
		}
	}
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Minute)
	go func() {
		defer cancel()
		var res struct {
			StopReason string `json:"stopReason"`
		}
		err := s.call(ctx, "session/prompt", map[string]any{"sessionId": s.acpSID, "prompt": []map[string]any{{"type": "text", "text": text}}}, &res)
		if err != nil {
			s.emit(map[string]any{"kind": "error", "error": err.Error()})
			return
		}
		if res.StopReason == "" {
			res.StopReason = "end_turn"
		}
		s.emit(map[string]any{"kind": "done", "stopReason": res.StopReason})
	}()
	return nil
}

func (s *acpSession) Cancel() {
	_ = s.writeJSON(map[string]any{"jsonrpc": "2.0", "method": "session/cancel", "params": map[string]any{"sessionId": s.acpSID}})
}

func (s *acpSession) Close() error {
	var err error
	s.closeOnce.Do(func() {
		close(s.closed)
		_ = s.stdin.Close()
		if s.cmd != nil && s.cmd.Process != nil {
			_ = s.cmd.Process.Kill()
		}
		if s.cmd != nil {
			err = s.cmd.Wait()
		}
	})
	return err
}

// handleAgentPrompt forwards a user prompt to an ACP session. The payload is
// E2EE-protected exactly like terminal/agent input.
func (a *Node) handleAgentPrompt(msg protocol.Message) error {
	a.mu.Lock()
	sess := a.acpSessions[msg.SessionID]
	codex := a.codexSessions[msg.SessionID]
	a.mu.Unlock()
	if sess == nil && codex == nil {
		// Fall back: allow a prompt on a PTY session as a line of input.
		return a.handleAgentInput(msg)
	}
	data := msg.Data
	if msg.Encrypted || msg.E2EEPub != "" {
		plain, err := a.e2eeDecrypt(&msg)
		if err != nil {
			return a.sendAgentError(msg, err)
		}
		data = string(plain)
	}
	if strings.TrimSpace(data) == "" {
		return nil
	}
	if codex != nil {
		codex.Prompt(data)
		return nil
	}
	return sess.Prompt(data)
}

// --- ACP session management / model config -------------------------------

type acpSessionInfo struct {
	SessionID string `json:"sessionId"`
	Cwd       string `json:"cwd"`
}

type acpConfigOption struct {
	ID           string           `json:"id"`
	Name         string           `json:"name"`
	Category     string           `json:"category"`
	Type         string           `json:"type"`
	CurrentValue string           `json:"currentValue"`
	Choices      []map[string]any `json:"choices,omitempty"`
}

func (a *Node) acpSessionFor(sessionID string) *acpSession {
	a.mu.Lock()
	defer a.mu.Unlock()
	return a.acpSessions[sessionID]
}

func (s *acpSession) workspaces(a *Node) []string {
	out := []string{}
	seen := map[string]bool{}
	add := func(v string) {
		v = strings.TrimSpace(v)
		if v != "" && !seen[v] {
			seen[v] = true
			out = append(out, v)
		}
	}
	for _, w := range a.cfg.AgentWorkspaces {
		add(w)
	}
	for _, w := range a.cfg.AllowPaths {
		add(w)
	}
	return out
}

func (s *acpSession) listSessions(ctx context.Context, cwd string) ([]acpSessionInfo, error) {
	params := map[string]any{}
	if cwd != "" {
		params["cwd"] = cwd
	}
	var res struct {
		Sessions []acpSessionInfo `json:"sessions"`
	}
	if err := s.call(ctx, "session/list", params, &res); err != nil {
		return nil, err
	}
	if res.Sessions == nil {
		res.Sessions = []acpSessionInfo{}
	}
	return res.Sessions, nil
}

func parseConfigOptions(raw json.RawMessage) []acpConfigOption {
	var rawOpts []struct {
		ID                                 string `json:"id"`
		Name, Category, Type, CurrentValue string
		Options                            []struct {
			Group   string                                      `json:"group"`
			Name    string                                      `json:"name"`
			Options []struct{ Value, Name, Description string } `json:"options"`
		} `json:"options"`
	}
	_ = json.Unmarshal(raw, &rawOpts)
	out := []acpConfigOption{}
	for _, ro := range rawOpts {
		opt := acpConfigOption{ID: ro.ID, Name: ro.Name, Category: ro.Category, Type: ro.Type, CurrentValue: ro.CurrentValue}
		for _, g := range ro.Options {
			for _, c := range g.Options {
				opt.Choices = append(opt.Choices, map[string]any{"value": c.Value, "name": c.Name, "description": c.Description})
			}
		}
		out = append(out, opt)
	}
	return out
}

func (s *acpSession) setSessionState(raw json.RawMessage, cwd string) {
	var res struct {
		SessionID     string          `json:"sessionId"`
		ConfigOptions json.RawMessage `json:"configOptions"`
	}
	_ = json.Unmarshal(raw, &res)
	if res.SessionID != "" {
		s.acpSID = res.SessionID
	}
	opts := parseConfigOptions(res.ConfigOptions)
	state := map[string]any{"sessionId": s.acpSID, "cwd": cwd, "configOptions": opts}
	rawState, _ := json.Marshal(state)
	_ = s.send(protocol.Message{Type: protocol.TypeAgentSessionState, SessionID: s.sessionID, AgentID: s.agentID, AgentName: s.agentName, AgentKind: "acp", Data: protocol.EncodeData(rawState)})
}

func (a *Node) handleAgentSessions(msg protocol.Message) error {
	s := a.acpSessionFor(msg.SessionID)
	if s == nil {
		return a.sendAgentError(msg, errors.New("ACP 会话尚未启动"))
	}
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	sessions, err := s.listSessions(ctx, msg.Path)
	if err != nil {
		return a.sendAgentError(msg, err)
	}
	payload, _ := json.Marshal(map[string]any{"sessions": sessions, "workspaces": s.workspaces(a), "activeSessionId": s.acpSID})
	return s.send(protocol.Message{Type: protocol.TypeAgentSessionsResult, SessionID: s.sessionID, AgentID: s.agentID, AgentKind: "acp", Data: protocol.EncodeData(payload)})
}

func (a *Node) handleAgentSessionNew(msg protocol.Message) error {
	s := a.acpSessionFor(msg.SessionID)
	if s == nil {
		return a.sendAgentError(msg, errors.New("ACP 会话尚未启动"))
	}
	cwd := msg.Path
	if cwd == "" {
		cwd = defaultAllowedDir(a)
	}
	if cwd != "" && !a.pathAllowed(cwd) {
		return a.sendAgentError(msg, errors.New("工作区不在节点允许目录内"))
	}
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	var raw json.RawMessage
	if err := s.call(ctx, "session/new", map[string]any{"cwd": cwd, "mcpServers": []any{}}, &raw); err != nil {
		return a.sendAgentError(msg, err)
	}
	s.cwd = cwd
	s.setSessionState(raw, cwd)
	return nil
}

func (a *Node) handleAgentSessionResume(msg protocol.Message) error {
	s := a.acpSessionFor(msg.SessionID)
	if s == nil {
		return a.sendAgentError(msg, errors.New("ACP 会话尚未启动"))
	}
	cwd := msg.Path
	if cwd != "" && !a.pathAllowed(cwd) {
		return a.sendAgentError(msg, errors.New("工作区不在节点允许目录内"))
	}
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	var raw json.RawMessage
	if err := s.call(ctx, "session/resume", map[string]any{"sessionId": msg.RemoteSessionID, "cwd": cwd}, &raw); err != nil {
		return a.sendAgentError(msg, err)
	}
	s.cwd = cwd
	var res struct {
		SessionID string `json:"sessionId"`
	}
	_ = json.Unmarshal(raw, &res)
	if res.SessionID == "" {
		s.acpSID = msg.RemoteSessionID
	} else {
		s.acpSID = res.SessionID
	}
	s.setSessionState(raw, cwd)
	return nil
}

func (a *Node) handleAgentSessionClose(msg protocol.Message) error {
	s := a.acpSessionFor(msg.SessionID)
	if s == nil {
		return a.sendAgentError(msg, errors.New("ACP 会话尚未启动"))
	}
	id := msg.RemoteSessionID
	if id == "" {
		id = s.acpSID
	}
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()
	_ = s.call(ctx, "session/close", map[string]any{"sessionId": id}, nil)
	if id == s.acpSID {
		s.acpSID = ""
		s.cwd = ""
	}
	payload, _ := json.Marshal(map[string]any{"closed": id})
	_ = s.send(protocol.Message{Type: protocol.TypeAgentSessionState, SessionID: s.sessionID, AgentID: s.agentID, AgentKind: "acp", Data: protocol.EncodeData(payload)})
	return nil
}

func (a *Node) handleAgentConfigSet(msg protocol.Message) error {
	s := a.acpSessionFor(msg.SessionID)
	if s == nil {
		return a.sendAgentError(msg, errors.New("ACP 会话尚未启动"))
	}
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()
	var raw json.RawMessage
	if err := s.call(ctx, "session/set_config_option", map[string]any{"sessionId": s.acpSID, "configId": msg.ConfigID, "value": msg.ConfigValue}, &raw); err != nil {
		return a.sendAgentError(msg, err)
	}
	s.setSessionState(raw, s.cwd)
	return nil
}
