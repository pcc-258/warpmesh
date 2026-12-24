package node

import (
	"runtime"
	"testing"
)

func TestDefaultAgentSpecsIncludeCliAgentsOnly(t *testing.T) {
	specs := defaultAgentSpecs()
	ids := make(map[string]AgentSpec, len(specs))
	for _, spec := range specs {
		ids[spec.ID] = spec
	}
	for _, id := range []string{"dsh", "codex"} {
		if _, ok := ids[id]; !ok {
			t.Fatalf("missing agent %q in %+v", id, specs)
		}
	}
	if _, ok := ids["shell"]; ok {
		t.Fatal("shell belongs to the terminal page, not the agent workspace")
	}
}

func TestAgentInfosReportsAvailability(t *testing.T) {
	availableCommand := "/bin/sh"
	if runtime.GOOS == "windows" {
		availableCommand = "cmd.exe"
	}
	a := &Node{cfg: Config{Agents: []AgentSpec{
		{ID: "available", Name: "Available", Kind: "pty", Command: []string{availableCommand}},
		{ID: "missing", Name: "Missing", Kind: "pty", Command: []string{"warpmesh-agent-that-does-not-exist"}},
	}}}
	infos := a.agentInfos()
	if len(infos) != 2 {
		t.Fatalf("infos = %d, want 2", len(infos))
	}
	if !infos[0].Available {
		t.Fatalf("expected /bin/sh to be available: %+v", infos[0])
	}
	if infos[1].Available || infos[1].Hint == "" {
		t.Fatalf("expected missing executable to be unavailable with hint: %+v", infos[1])
	}
}

func TestValidateActionURL(t *testing.T) {
	if _, err := validateActionURL("https://example.test/path?q=1"); err != nil {
		t.Fatalf("valid URL rejected: %v", err)
	}
	for _, raw := range []string{"", "file:///etc/passwd", "javascript:alert(1)", "https://example.test/\nnext", "//example.test"} {
		if _, err := validateActionURL(raw); err == nil {
			t.Fatalf("invalid URL accepted: %q", raw)
		}
	}
}
