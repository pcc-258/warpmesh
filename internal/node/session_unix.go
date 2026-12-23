//go:build !windows

package node

import (
	"os"
	"os/exec"
	"sync"
	"syscall"

	"github.com/creack/pty"

	"github.com/pcc-258/warpmesh/internal/protocol"
)

// TermSession wraps a PTY-backed process.
type TermSession struct {
	cmd        *exec.Cmd
	pty        *os.File
	mu         sync.Mutex
	closed     bool
	outputType string
	exitType   string
	agentID    string
}

func startTerminalSession(write func(protocol.Message) error, sessionID, shell string, cols, rows int) (*TermSession, error) {
	return startProcessSession(write, sessionID, ProcessSpec{
		Argv:       []string{shell},
		Cols:       cols,
		Rows:       rows,
		OutputType: protocol.TypeTermOutput,
	})
}

// startProcessSession starts argv directly without a shell, using a PTY so
// interactive agents behave like a terminal.
func startProcessSession(write func(protocol.Message) error, sessionID string, spec ProcessSpec) (*TermSession, error) {
	if len(spec.Argv) == 0 || spec.Argv[0] == "" {
		return nil, errEmptyCommand
	}
	cmd := exec.Command(spec.Argv[0], spec.Argv[1:]...)
	if spec.Cwd == "" {
		// Inherit the launching OS user's home as the starting directory.
		if home, err := os.UserHomeDir(); err == nil {
			spec.Cwd = home
		}
	}
	if spec.Cwd != "" {
		cmd.Dir = spec.Cwd
	}
	env := append([]string(nil), os.Environ()...)
	env = append(env, "TERM=xterm-256color")
	env = append(env, spec.Env...)
	cmd.Env = env
	cols, rows := spec.Cols, spec.Rows
	if cols <= 0 {
		cols = 80
	}
	if rows <= 0 {
		rows = 24
	}
	f, err := pty.StartWithSize(cmd, &pty.Winsize{Rows: uint16(rows), Cols: uint16(cols)})
	if err != nil {
		return nil, err
	}
	outType := spec.OutputType
	if outType == "" {
		outType = protocol.TypeTermOutput
	}
	exitType := protocol.TypeTermExit
	if outType == protocol.TypeAgentOutput {
		exitType = protocol.TypeAgentExit
	}
	session := &TermSession{cmd: cmd, pty: f, outputType: outType, exitType: exitType, agentID: spec.AgentID}
	go session.readLoop(write, sessionID)
	return session, nil
}

func (t *TermSession) readLoop(write func(protocol.Message) error, sessionID string) {
	buf := make([]byte, 4096)
	var seq int64
	for {
		n, err := t.pty.Read(buf)
		if n > 0 {
			seq++
			_ = write(protocol.Message{
				Type:      t.outputType,
				SessionID: sessionID,
				AgentID:   t.agentID,
				Seq:       seq,
				Data:      protocol.EncodeData(buf[:n]),
			})
		}
		if err != nil {
			_ = write(protocol.Message{Type: t.exitType, SessionID: sessionID, AgentID: t.agentID, Code: 0})
			_ = t.Close()
			return
		}
	}
}

// Input writes terminal input to the PTY.
func (t *TermSession) Input(data string) error {
	t.mu.Lock()
	defer t.mu.Unlock()
	if t.closed {
		return nil
	}
	_, err := t.pty.Write([]byte(data))
	return err
}

// Resize changes the PTY window size.
func (t *TermSession) Resize(cols, rows int) error {
	t.mu.Lock()
	defer t.mu.Unlock()
	if t.closed {
		return nil
	}
	if cols <= 0 {
		cols = 80
	}
	if rows <= 0 {
		rows = 24
	}
	return pty.Setsize(t.pty, &pty.Winsize{Rows: uint16(rows), Cols: uint16(cols)})
}

// Interrupt delivers SIGINT to the process group.
func (t *TermSession) Interrupt() error {
	t.mu.Lock()
	defer t.mu.Unlock()
	if t.closed || t.cmd.Process == nil {
		return nil
	}
	return t.cmd.Process.Signal(syscall.SIGINT)
}

// Close kills the process and closes the PTY.
func (t *TermSession) Close() error {
	t.mu.Lock()
	defer t.mu.Unlock()
	if t.closed {
		return nil
	}
	t.closed = true
	if t.cmd.Process != nil {
		_ = t.cmd.Process.Kill()
	}
	return t.pty.Close()
}
