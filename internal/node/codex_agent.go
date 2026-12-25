package node

import (
	"bufio"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os/exec"
	"strings"
	"sync"

	"github.com/pcc-258/warpmesh/internal/protocol"
)

// codexChatSession runs `codex exec --json` for each prompt and resumes the
// captured thread on later prompts. The event stream is normalized into the
// same agent:message envelopes as the ACP adapter so clients render a chat page
// instead of a terminal.
type codexChatSession struct {
	a         *Node
	sessionID string
	agentID   string
	agentName string
	cwd       string
	bin       string
	mu        sync.Mutex
	threadID  string
	current   *exec.Cmd
	closed    bool
	send      func(protocol.Message) error
}

func (a *Node) startCodexChat(msg protocol.Message, spec AgentSpec, info protocol.AgentInfo, cwd string) error {
	bin := ""
	if len(spec.Command) > 0 {
		bin = spec.Command[0]
	}
	if bin == "" {
		return a.sendAgentError(msg, errors.New("codex: command is required"))
	}
	if cwd == "" {
		cwd = defaultAllowedDir(a)
	}
	a.e2eeRemember(msg.SessionID, msg)
	sess := &codexChatSession{a: a, sessionID: msg.SessionID, agentID: spec.ID, agentName: info.Name, cwd: cwd, bin: bin, send: a.sendAgentMessageFor(msg.SessionID)}
	a.mu.Lock()
	prev := a.codexSessions[msg.SessionID]
	a.codexSessions[msg.SessionID] = sess
	a.mu.Unlock()
	if prev != nil {
		prev.Close()
	}
	return a.send(protocol.Message{Type: protocol.TypeAgentStarted, SessionID: msg.SessionID, AgentID: spec.ID, AgentName: info.Name, AgentKind: "codex-json"})
}

func (s *codexChatSession) emit(obj map[string]any) {
	raw, _ := json.Marshal(obj)
	_ = s.send(protocol.Message{Type: protocol.TypeAgentMessage, SessionID: s.sessionID, AgentID: s.agentID, AgentName: s.agentName, AgentKind: "codex-json", Data: protocol.EncodeData(raw)})
}

func (s *codexChatSession) Prompt(text string) {
	s.mu.Lock()
	if s.closed {
		s.mu.Unlock()
		return
	}
	if s.current != nil {
		s.mu.Unlock()
		s.emit(map[string]any{"kind": "error", "error": "codex 正在处理上一条消息"})
		return
	}
	argv := []string{s.bin, "exec", "--json", "--skip-git-repo-check"}
	if s.threadID != "" {
		argv = []string{s.bin, "exec", "resume", "--json", "--skip-git-repo-check", s.threadID}
	}
	cmd := exec.Command(argv[0], argv[1:]...)
	if s.cwd != "" {
		cmd.Dir = s.cwd
	}
	stdin, err := cmd.StdinPipe()
	if err != nil {
		s.mu.Unlock()
		s.emit(map[string]any{"kind": "error", "error": err.Error()})
		return
	}
	stdout, err := cmd.StdoutPipe()
	if err != nil {
		s.mu.Unlock()
		s.emit(map[string]any{"kind": "error", "error": err.Error()})
		return
	}
	var stderr strings.Builder
	cmd.Stderr = &stderr
	if err := cmd.Start(); err != nil {
		s.mu.Unlock()
		s.emit(map[string]any{"kind": "error", "error": err.Error()})
		return
	}
	s.current = cmd
	s.mu.Unlock()
	go func() {
		_, _ = io.WriteString(stdin, text+"\n")
		_ = stdin.Close()
		scanner := bufio.NewScanner(stdout)
		scanner.Buffer(make([]byte, 64*1024), 4<<20)
		doneSent := false
		for scanner.Scan() {
			line := strings.TrimSpace(scanner.Text())
			if line == "" || line[0] != '{' {
				continue
			}
			var ev map[string]any
			if json.Unmarshal([]byte(line), &ev) != nil {
				continue
			}
			typ, _ := ev["type"].(string)
			switch typ {
			case "thread.started":
				if id, ok := ev["thread_id"].(string); ok && id != "" {
					s.mu.Lock()
					s.threadID = id
					s.mu.Unlock()
				}
			case "item.completed":
				item, _ := ev["item"].(map[string]any)
				if item == nil {
					continue
				}
				it, _ := item["type"].(string)
				switch it {
				case "agent_message":
					if tx, _ := item["text"].(string); tx != "" {
						s.emit(map[string]any{"kind": "agent_message_chunk", "text": tx})
					}
				case "reasoning":
					if tx, _ := item["text"].(string); tx != "" {
						s.emit(map[string]any{"kind": "agent_thought_chunk", "text": tx})
					}
				case "command_execution":
					command, _ := item["command"].(string)
					status, _ := item["status"].(string)
					s.emit(map[string]any{"kind": "tool_call", "title": command, "status": status})
				}
			case "turn.failed", "error":
				msg := "codex turn failed"
				if errObj, ok := ev["error"].(map[string]any); ok {
					if m, ok := errObj["message"].(string); ok {
						msg = m
					}
				} else if m, ok := ev["message"].(string); ok {
					msg = m
				}
				s.emit(map[string]any{"kind": "error", "error": msg})
				doneSent = true
			case "turn.completed":
				s.emit(map[string]any{"kind": "done", "stopReason": "end_turn"})
				doneSent = true
			}
		}
		werr := cmd.Wait()
		s.mu.Lock()
		s.current = nil
		closed := s.closed
		s.mu.Unlock()
		if !doneSent && !closed {
			if werr != nil {
				s.emit(map[string]any{"kind": "error", "error": fmt.Sprintf("codex exited: %v %s", werr, strings.TrimSpace(stderr.String()))})
			} else {
				s.emit(map[string]any{"kind": "done", "stopReason": "end_turn"})
			}
		}
	}()
}

func (s *codexChatSession) Cancel() {
	s.mu.Lock()
	cmd := s.current
	s.mu.Unlock()
	if cmd != nil && cmd.Process != nil {
		_ = cmd.Process.Kill()
	}
}

func (s *codexChatSession) Close() {
	s.mu.Lock()
	s.closed = true
	cmd := s.current
	s.mu.Unlock()
	if cmd != nil && cmd.Process != nil {
		_ = cmd.Process.Kill()
	}
}

func defaultAllowedDir(a *Node) string {
	if len(a.cfg.AllowPaths) > 0 {
		return a.cfg.AllowPaths[0]
	}
	return ""
}
