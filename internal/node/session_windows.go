//go:build windows

package node

import (
	"os"
	"strings"
	"sync"

	"github.com/UserExistsError/conpty"

	"github.com/pcc-258/warpmesh/internal/protocol"
)

// TermSession wraps a Windows ConPTY-backed process.
type TermSession struct {
	cpty       *conpty.ConPty
	mu         sync.Mutex
	closed     bool
	outputType string
	exitType   string
	agentID    string
}

func startTerminalSession(write func(protocol.Message) error, sessionID, shell string, cols, rows int) (*TermSession, error) {
	if shell == "" {
		shell = "cmd.exe"
	}
	return startProcessSession(write, sessionID, ProcessSpec{
		Argv:       []string{shell},
		Cols:       cols,
		Rows:       rows,
		OutputType: protocol.TypeTermOutput,
	})
}

func startProcessSession(write func(protocol.Message) error, sessionID string, spec ProcessSpec) (*TermSession, error) {
	if len(spec.Argv) == 0 || spec.Argv[0] == "" {
		return nil, errEmptyCommand
	}
	cols, rows := spec.Cols, spec.Rows
	if cols <= 0 {
		cols = 80
	}
	if rows <= 0 {
		rows = 24
	}
	env := append([]string(nil), os.Environ()...)
	env = append(env, spec.Env...)
	opts := []conpty.ConPtyOption{
		conpty.ConPtyDimensions(cols, rows),
		conpty.ConPtyEnv(env),
	}
	if spec.Cwd == "" {
		if home, err := os.UserHomeDir(); err == nil {
			spec.Cwd = home
		}
	}
	if spec.Cwd != "" {
		opts = append(opts, conpty.ConPtyWorkDir(spec.Cwd))
	}
	c, err := conpty.Start(windowsCommandLine(spec.Argv), opts...)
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
	session := &TermSession{cpty: c, outputType: outType, exitType: exitType, agentID: spec.AgentID}
	go session.readLoop(write, sessionID)
	return session, nil
}

func (t *TermSession) readLoop(write func(protocol.Message) error, sessionID string) {
	buf := make([]byte, 4096)
	var seq int64
	for {
		n, err := t.cpty.Read(buf)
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

// Input writes terminal input to the ConPTY.
func (t *TermSession) Input(data string) error {
	t.mu.Lock()
	defer t.mu.Unlock()
	if t.closed {
		return nil
	}
	_, err := t.cpty.Write([]byte(data))
	return err
}

// Resize changes the ConPTY window size.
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
	return t.cpty.Resize(cols, rows)
}

// Interrupt writes Ctrl+C to the ConPTY, matching an interactive console.
func (t *TermSession) Interrupt() error {
	t.mu.Lock()
	defer t.mu.Unlock()
	if t.closed {
		return nil
	}
	_, err := t.cpty.Write([]byte{3})
	return err
}

// Close releases the pseudo console and its process.
func (t *TermSession) Close() error {
	t.mu.Lock()
	defer t.mu.Unlock()
	if t.closed {
		return nil
	}
	t.closed = true
	return t.cpty.Close()
}

func windowsCommandLine(argv []string) string {
	parts := make([]string, len(argv))
	for i, arg := range argv {
		parts[i] = escapeWindowsArg(arg)
	}
	return strings.Join(parts, " ")
}

// escapeWindowsArg implements the quoting rules used by the Windows CRT.
func escapeWindowsArg(s string) string {
	if s == "" {
		return `""`
	}
	if !strings.ContainsAny(s, " \t\n\v\"") {
		return s
	}
	var b strings.Builder
	b.WriteByte('"')
	backslashes := 0
	for i := 0; i < len(s); i++ {
		c := s[i]
		if c == '\\' {
			backslashes++
			continue
		}
		if c == '"' {
			b.WriteString(strings.Repeat(`\`, backslashes*2+1))
			b.WriteByte('"')
			backslashes = 0
			continue
		}
		b.WriteString(strings.Repeat(`\`, backslashes))
		backslashes = 0
		b.WriteByte(c)
	}
	b.WriteString(strings.Repeat(`\`, backslashes*2))
	b.WriteByte('"')
	return b.String()
}
