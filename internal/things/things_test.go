package things

import (
	"context"
	"path/filepath"
	"testing"
	"time"
)

type fakeLockAdapter struct{}

func (fakeLockAdapter) Manifest() Manifest {
	return Manifest{ID: "fake-lock", Name: "Fake Lock", Version: "1.0.0", Kinds: []Kind{KindLock},
		Capabilities: []CapabilityDescriptor{
			{Name: "lock.state", Risk: RiskSafe},
			{Name: "lock.unlock", Risk: RiskSensitive, InputSchema: map[string]any{"type": "object"}},
		}}
}

func (fakeLockAdapter) Discover(context.Context, DiscoverRequest) ([]DiscoveredThing, error) {
	return []DiscoveredThing{{Kind: KindLock, Name: "Front Door", Address: "192.168.1.50", Protocol: "matter", IDHint: "serial-001"}}, nil
}

func (fakeLockAdapter) Pair(_ context.Context, req PairRequest) (Locator, map[string]any, error) {
	return Locator{AdapterID: "fake-lock", GatewayID: "gw-1", Address: req.Discovered.Address, Protocol: req.Discovered.Protocol, SecretRef: "locks/front-door"}, map[string]any{"model": "FakeLock 1"}, nil
}

func (fakeLockAdapter) Open(_ context.Context, loc Locator, id ID) (ThingSession, error) {
	return &fakeLockSession{desc: ThingDescriptor{Model: "FakeLock 1", Capabilities: fakeLockAdapter{}.Manifest().Capabilities}}, nil
}

type fakeLockSession struct {
	desc   ThingDescriptor
	locked bool
}

func (s *fakeLockSession) Descriptor() ThingDescriptor { return s.desc }
func (s *fakeLockSession) Invoke(_ context.Context, capability string, args map[string]any) (map[string]any, error) {
	switch capability {
	case "lock.state":
		return map[string]any{"locked": s.locked}, nil
	case "lock.unlock":
		s.locked = false
		return map[string]any{"locked": false}, nil
	}
	return nil, ErrUnsupported
}
func (s *fakeLockSession) Snapshot(context.Context) (map[string]any, error) {
	return map[string]any{"locked": s.locked}, nil
}
func (s *fakeLockSession) Subscribe(context.Context, string) (<-chan Event, error) {
	return nil, ErrUnsupported
}
func (s *fakeLockSession) Close() error { return nil }

func TestGatewayConsentBoundInvoke(t *testing.T) {
	ctx := context.Background()
	dir := t.TempDir()
	reg, err := NewRegistry(filepath.Join(dir, "things.json"))
	if err != nil {
		t.Fatal(err)
	}
	policy := NewScopedPolicy([]Rule{{Roles: []string{"control-agent"}, Kinds: []Kind{KindLock}, Capabilities: []string{"lock.*"}, Scopes: []string{"presence:home"}}})
	gw := NewGateway("gw-1", reg, policy, NewMemorySecretStore())
	adapter := fakeLockAdapter{}
	if err := gw.RegisterAdapter(adapter); err != nil {
		t.Fatal(err)
	}
	discovered, err := gw.Discover(ctx, "fake-lock", DiscoverRequest{})
	if err != nil || len(discovered) != 1 {
		t.Fatalf("discover: %v %v", discovered, err)
	}
	thing, err := gw.Register(ctx, adapter, Thing{Name: "Front Door", Room: "entry"}, PairRequest{Discovered: discovered[0], Config: map[string]any{"pin": "1234"}})
	if err != nil {
		t.Fatal(err)
	}
	if !thing.Online || thing.Locator.SecretRef == "" {
		t.Fatalf("bad registered thing: %+v", thing)
	}
	actor := Actor{ID: "agent-1", Roles: []string{"control-agent"}}

	if res := gw.Invoke(ctx, actor, InvokeRequest{RequestID: "r1", ThingID: thing.ID, Capability: "lock.state"}); !res.OK || res.Error != "" {
		t.Fatalf("safe read should pass: %+v", res)
	}
	unlockReq := InvokeRequest{RequestID: "r2", ThingID: thing.ID, Capability: "lock.unlock", Args: map[string]any{"force": false}}
	if res := gw.Invoke(ctx, actor, unlockReq); res.OK {
		t.Fatalf("unlock without consent must be denied: %+v", res)
	}
	consent := Consent{ID: "c1", ActorID: actor.ID, ThingID: thing.ID, Capability: "lock.unlock",
		ArgsHash: ArgsHash("lock.unlock", unlockReq.Args), ExpiresAt: time.Now().Add(time.Minute), MaxUses: 1, Scopes: []string{"presence:home"}}
	policy.GrantConsent(consent)
	unlockReq.ConsentID = "c1"
	if res := gw.Invoke(ctx, actor, unlockReq); !res.OK {
		t.Fatalf("unlock with valid consent should pass: %+v", res)
	}
	if res := gw.Invoke(ctx, actor, unlockReq); res.OK {
		t.Fatalf("consent must be single use: %+v", res)
	}

	reloaded, err := NewRegistry(filepath.Join(dir, "things.json"))
	if err != nil {
		t.Fatal(err)
	}
	got, ok := reloaded.Get(thing.ID)
	if !ok || got.Name != "Front Door" || got.State["locked"] != false {
		t.Fatalf("registry reload mismatch: %+v ok=%v", got, ok)
	}
}

func TestScopedPolicyDeniesUnmatchedActor(t *testing.T) {
	ctx := context.Background()
	policy := NewScopedPolicy([]Rule{{Actors: []string{"agent-1"}, Kinds: []Kind{KindLock}, Capabilities: []string{"lock.*"}}})
	thing := Thing{ID: "t1", Kind: KindLock, Capabilities: fakeLockAdapter{}.Manifest().Capabilities}
	if err := policy.Authorize(ctx, Actor{ID: "stranger"}, thing, "lock.state", InvokeRequest{}); err == nil {
		t.Fatal("stranger must be denied")
	}
	if err := policy.Authorize(ctx, Actor{ID: "agent-1"}, thing, "lock.state", InvokeRequest{}); err != nil {
		t.Fatalf("allowed actor denied: %v", err)
	}
}
