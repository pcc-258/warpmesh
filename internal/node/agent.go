package node

import (
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"

	"github.com/pcc-258/warpmesh/internal/protocol"
)

func defaultAgentSpecs() []AgentSpec {
	specs := make([]AgentSpec, 0, 2)
	for _, id := range []string{"dsh", "codex"} {
		name := strings.ToUpper(id[:1]) + id[1:]
		spec := AgentSpec{ID: id, Name: name, Kind: "pty", Command: []string{id}}
		specs = append(specs, spec)
	}
	return specs
}

func (a *Node) agentInfos() []protocol.AgentInfo {
	out := make([]protocol.AgentInfo, 0, len(a.cfg.Agents))
	for _, spec := range a.cfg.Agents {
		info := protocol.AgentInfo{ID: spec.ID, Name: spec.Name, Kind: spec.Kind, Available: true}
		if info.Name == "" {
			info.Name = spec.ID
		}
		if info.Kind == "" {
			info.Kind = "pty"
		}
		if len(spec.Command) == 0 || strings.TrimSpace(spec.Command[0]) == "" {
			info.Available = false
			info.Hint = "no command configured"
		} else if _, err := exec.LookPath(spec.Command[0]); err != nil {
			info.Available = false
			info.Hint = "executable not found in PATH"
		}
		out = append(out, info)
	}
	return out
}

func (a *Node) agentSpec(id string) (AgentSpec, bool) {
	for _, spec := range a.cfg.Agents {
		if spec.ID == id {
			return spec, true
		}
	}
	return AgentSpec{}, false
}

func (a *Node) sendAgentError(msg protocol.Message, err error) error {
	return a.send(protocol.Message{
		Type:      protocol.TypeAgentError,
		SessionID: msg.SessionID,
		AgentID:   msg.AgentID,
		Error:     err.Error(),
	})
}

func (a *Node) handleAgentList(msg protocol.Message) error {
	if msg.SessionID == "" {
		return errors.New("agent:list requires a session id")
	}
	return a.send(protocol.Message{
		Type:      protocol.TypeAgentListResult,
		SessionID: msg.SessionID,
		Agents:    a.agentInfos(),
	})
}

func (a *Node) handleAgentStart(msg protocol.Message) error {
	if msg.AgentID == "" {
		return a.sendAgentError(msg, errors.New("agent id is required"))
	}
	spec, ok := a.agentSpec(msg.AgentID)
	if !ok {
		return a.sendAgentError(msg, fmt.Errorf("unknown agent %q", msg.AgentID))
	}
	info := protocol.AgentInfo{}
	for _, candidate := range a.agentInfos() {
		if candidate.ID == msg.AgentID {
			info = candidate
			break
		}
	}
	if !info.Available {
		return a.sendAgentError(msg, fmt.Errorf("agent %q is not available: %s", msg.AgentID, info.Hint))
	}
	cwd := spec.Cwd
	if msg.Path != "" {
		cwd = msg.Path
	}
	if cwd == "" && spec.Kind == "acp" {
		if len(a.cfg.AllowPaths) > 0 {
			cwd = a.cfg.AllowPaths[0]
		} else if home, herr := os.UserHomeDir(); herr == nil {
			cwd = home
		}
	}
	if cwd != "" {
		if !a.pathAllowed(cwd) {
			return a.sendAgentError(msg, errors.New("working directory is outside the allowed directories"))
		}
		abs, err := filepath.Abs(cwd)
		if err != nil {
			return a.sendAgentError(msg, err)
		}
		cwd = abs
	}
	spec.Kind = strings.TrimSpace(spec.Kind)
	if spec.Kind == "" {
		spec.Kind = "pty"
	}
	if spec.Kind == "acp" {
		a.e2eeRemember(msg.SessionID, msg)
		return a.startACPAgent(msg, spec, info, cwd)
	}
	if spec.Kind == "codex-json" {
		return a.startCodexChat(msg, spec, info, cwd)
	}
	if spec.Kind != "pty" {
		return a.sendAgentError(msg, fmt.Errorf("agent kind %q is not implemented", spec.Kind))
	}
	a.e2eeRemember(msg.SessionID, msg)
	session, err := startProcessSession(func(m protocol.Message) error {
		if m.Type == protocol.TypeAgentOutput {
			if raw, derr := protocol.DecodeData(m.Data); derr == nil {
				if enc, pub, ok := a.e2eeEncrypt(msg.SessionID, raw); ok {
					m.Data = enc
					m.Encrypted = true
					m.E2EEPub = pub
				}
			}
		}
		return a.send(m)
	}, msg.SessionID, ProcessSpec{
		Argv:       append([]string(nil), spec.Command...),
		Cwd:        cwd,
		Cols:       msg.Cols,
		Rows:       msg.Rows,
		OutputType: protocol.TypeAgentOutput,
		AgentID:    spec.ID,
	})
	if err != nil {
		return a.sendAgentError(msg, err)
	}
	a.mu.Lock()
	previous := a.agentSessions[msg.SessionID]
	a.agentSessions[msg.SessionID] = session
	a.mu.Unlock()
	if previous != nil {
		_ = previous.Close()
	}
	return a.send(protocol.Message{
		Type:      protocol.TypeAgentStarted,
		SessionID: msg.SessionID,
		AgentID:   spec.ID,
		AgentName: info.Name,
		AgentKind: spec.Kind,
	})
}

func (a *Node) agentSession(sessionID string) *TermSession {
	a.mu.Lock()
	defer a.mu.Unlock()
	return a.agentSessions[sessionID]
}

func (a *Node) handleAgentInput(msg protocol.Message) error {
	session := a.agentSession(msg.SessionID)
	if session == nil {
		return a.sendAgentError(msg, errors.New("agent session is not running"))
	}
	data := msg.Data
	if msg.Encrypted || msg.E2EEPub != "" {
		plain, derr := a.e2eeDecrypt(&msg)
		if derr != nil {
			return a.sendAgentError(msg, derr)
		}
		data = string(plain)
	}
	return session.Input(data)
}

func (a *Node) handleAgentResize(msg protocol.Message) error {
	a.e2eeRemember(msg.SessionID, msg)
	if session := a.agentSession(msg.SessionID); session != nil {
		return session.Resize(msg.Cols, msg.Rows)
	}
	return nil
}

func (a *Node) handleAgentInterrupt(msg protocol.Message) error {
	a.mu.Lock()
	acp := a.acpSessions[msg.SessionID]
	codex := a.codexSessions[msg.SessionID]
	a.mu.Unlock()
	if acp != nil {
		acp.Cancel()
		return nil
	}
	if codex != nil {
		codex.Cancel()
		return nil
	}
	session := a.agentSession(msg.SessionID)
	if session == nil {
		return a.sendAgentError(msg, errors.New("agent session is not running"))
	}
	return session.Interrupt()
}

func (a *Node) handleAgentClose(msg protocol.Message) error {
	a.mu.Lock()
	session := a.agentSessions[msg.SessionID]
	delete(a.agentSessions, msg.SessionID)
	acp := a.acpSessions[msg.SessionID]
	delete(a.acpSessions, msg.SessionID)
	codex := a.codexSessions[msg.SessionID]
	delete(a.codexSessions, msg.SessionID)
	a.mu.Unlock()
	a.e2eeForget(msg.SessionID)
	if acp != nil {
		return acp.Close()
	}
	if codex != nil {
		codex.Close()
		return nil
	}
	if session != nil {
		return session.Close()
	}
	return nil
}
