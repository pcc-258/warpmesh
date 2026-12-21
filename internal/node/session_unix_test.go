//go:build !windows

package node

import (
	"strings"
	"testing"
	"time"

	"github.com/pcc-258/warpmesh/internal/protocol"
)

func TestStartProcessSessionStreamsAgentOutput(t *testing.T) {
	messages := make(chan protocol.Message, 64)
	write := func(msg protocol.Message) error {
		messages <- msg
		return nil
	}
	session, err := startProcessSession(write, "sid-1", ProcessSpec{
		Argv:       []string{"/bin/sh", "-c", "printf hello-agent"},
		Cols:       80,
		Rows:       24,
		OutputType: protocol.TypeAgentOutput,
		AgentID:    "shell",
	})
	if err != nil {
		t.Fatalf("start process: %v", err)
	}
	t.Cleanup(func() { _ = session.Close() })

	var output strings.Builder
	deadline := time.After(5 * time.Second)
	for {
		select {
		case msg := <-messages:
			if msg.SessionID != "sid-1" || msg.AgentID != "shell" {
				t.Fatalf("unexpected message metadata: %+v", msg)
			}
			if msg.Type == protocol.TypeAgentOutput {
				raw, err := protocol.DecodeData(msg.Data)
				if err != nil {
					t.Fatalf("decode output: %v", err)
				}
				output.Write(raw)
				continue
			}
			if msg.Type == protocol.TypeAgentExit {
				if !strings.Contains(output.String(), "hello-agent") {
					t.Fatalf("output = %q, want hello-agent", output.String())
				}
				return
			}
		case <-deadline:
			t.Fatalf("timed out waiting for agent exit; output=%q", output.String())
		}
	}
}
