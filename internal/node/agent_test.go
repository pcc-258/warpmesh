package node

import (
	"testing"
)

func TestDefaultAgentSpecsIncludeShellAndCliAgents(t *testing.T) {
	specs := defaultAgentSpecs("/bin/sh")
	ids := make(map[string]AgentSpec, len(specs))
	for _, spec := range specs {
		ids[spec.ID] = spec
	}
	for _, id := range []string{"shell", "dsh", "codex"} {
		if _, ok := ids[id]; !ok {
			t.Fatalf("missing agent %q in %+v", id, specs)
		}
	}
	if len(ids["shell"].Command) == 0 || ids["shell"].Command[0] != "/bin/sh" {
		t.Fatalf("shell command = %v", ids["shell"].Command)
	}
}

func TestAgentInfosReportsAvailability(t *testing.T) {
	a := &Node{cfg: Config{Agents: []AgentSpec{
		{ID: "available", Name: "Available", Kind: "pty", Command: []string{"/bin/sh"}},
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
