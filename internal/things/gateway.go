package things

import (
	"context"
	"fmt"
	"sync"
	"time"
)

// SecretStore is implemented by the gateway's OS keychain/vault. Values are
// written during Pair and read only by the adapter; the registry sees SecretRef.
type SecretStore interface {
	Put(ref string, value string) error
	Get(ref string) (string, error)
	Delete(ref string) error
}

type MemorySecretStore struct {
	mu sync.RWMutex
	m  map[string]string
}

func NewMemorySecretStore() *MemorySecretStore { return &MemorySecretStore{m: map[string]string{}} }
func (s *MemorySecretStore) Put(ref, value string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.m[key(ref)] = value
	return nil
}
func (s *MemorySecretStore) Get(ref string) (string, error) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	return s.m[ref], nil
}
func (s *MemorySecretStore) Delete(ref string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	delete(s.m, ref)
	return nil
}
func key(ref string) string { return ref }

// AuditFunc receives one immutable audit record per state-changing invocation.
type AuditFunc func(actor, action string, thing ID, capability string, ok bool, detail string)

// Gateway runs on a PC node. It owns adapters, adapter sessions and secrets for
// all things reachable from that PC's network. The relay never dials a thing
// directly; it sends one generic invoke request to the gateway.
type Gateway struct {
	ID       string
	Registry *Registry
	Policy   Authorizer
	Secrets  SecretStore
	Audit    AuditFunc

	mu       sync.Mutex
	adapters map[string]Adapter
	sessions map[ID]ThingSession
	things   map[ID]Thing
}

func NewGateway(id string, reg *Registry, pol Authorizer, secrets SecretStore) *Gateway {
	return &Gateway{ID: id, Registry: reg, Policy: pol, Secrets: secrets,
		adapters: map[string]Adapter{}, sessions: map[ID]ThingSession{}, things: map[ID]Thing{}}
}

func (g *Gateway) RegisterAdapter(a Adapter) error {
	m := a.Manifest()
	if err := ValidateManifest(m); err != nil {
		return err
	}
	g.mu.Lock()
	g.adapters[m.ID] = a
	g.mu.Unlock()
	return nil
}

func (g *Gateway) Discover(ctx context.Context, adapterID string, req DiscoverRequest) ([]DiscoveredThing, error) {
	g.mu.Lock()
	a := g.adapters[adapterID]
	g.mu.Unlock()
	if a == nil {
		return nil, ErrAdapterMissing
	}
	return a.Discover(ctx, req)
}

// Register creates a binding for a discovered (or manually described) thing,
// opens its live session, takes an initial snapshot and publishes it.
func (g *Gateway) Register(ctx context.Context, a Adapter, thing Thing, pair PairRequest) (Thing, error) {
	m := a.Manifest()
	if thing.ID == "" {
		thing.ID = ID(m.ID + ":" + pair.Discovered.IDHint + ":" + pair.Discovered.Address)
	}
	if thing.Kind == "" {
		thing.Kind = pair.Discovered.Kind
	}
	if thing.Kind == "" && len(m.Kinds) > 0 {
		thing.Kind = m.Kinds[0]
	}
	thing.AdapterID = m.ID
	thing.GatewayID = g.ID
	if len(thing.Capabilities) == 0 {
		thing.Capabilities = m.Capabilities
	}
	loc, meta, err := a.Pair(ctx, pair)
	if err != nil {
		return Thing{}, err
	}
	thing.Locator = loc
	if thing.Metadata == nil {
		thing.Metadata = map[string]any{}
	}
	for k, v := range meta {
		thing.Metadata[k] = v
	}
	sess, err := a.Open(ctx, loc, thing.ID)
	if err != nil {
		return Thing{}, err
	}
	snap, _ := sess.Snapshot(ctx)
	thing.State = snap
	thing.Online = true
	thing.LastSeen = time.Now().UTC()
	if desc := sess.Descriptor(); len(desc.Capabilities) > 0 {
		thing.Capabilities = desc.Capabilities
	}
	g.mu.Lock()
	g.sessions[thing.ID] = sess
	g.things[thing.ID] = thing
	g.mu.Unlock()
	if g.Registry != nil {
		if err := g.Registry.Upsert(thing); err != nil {
			return Thing{}, err
		}
	}
	return thing, nil
}

// Invoke is the only entry point used by the control agent. Authorization is
// checked before any adapter I/O; audit is written for every non-safe call.
func (g *Gateway) Invoke(ctx context.Context, actor Actor, req InvokeRequest) InvokeResult {
	res := InvokeResult{RequestID: req.RequestID, ThingID: req.ThingID, Capability: req.Capability}
	g.mu.Lock()
	sess := g.sessions[req.ThingID]
	g.mu.Unlock()
	if sess == nil {
		res.Error = ErrNotFound.Error()
		return res
	}
	var t Thing
	if g.Registry != nil {
		t, _ = g.Registry.Get(req.ThingID)
	}
	if t.ID == "" {
		g.mu.Lock()
		t = g.things[req.ThingID]
		g.mu.Unlock()
	}
	if g.Policy != nil {
		if err := g.Policy.Authorize(ctx, actor, t, req.Capability, req); err != nil {
			res.Error = err.Error()
			if g.Audit != nil {
				g.Audit(actor.ID, "thing.invoke", req.ThingID, req.Capability, false, err.Error())
			}
			return res
		}
	}
	if req.TimeoutMS <= 0 {
		req.TimeoutMS = 15000
	}
	cctx, cancel := context.WithTimeout(ctx, time.Duration(req.TimeoutMS)*time.Millisecond)
	defer cancel()
	data, err := sess.Invoke(cctx, req.Capability, req.Args)
	if err != nil {
		res.Error = err.Error()
		if g.Audit != nil {
			g.Audit(actor.ID, "thing.invoke", req.ThingID, req.Capability, false, err.Error())
		}
		return res
	}
	res.OK = true
	res.Data = data
	if g.Audit != nil {
		g.Audit(actor.ID, "thing.invoke", req.ThingID, req.Capability, true, fmt.Sprintf("args=%s", ArgsHash(req.Capability, req.Args)))
	}
	if snap, serr := sess.Snapshot(cctx); serr == nil && g.Registry != nil {
		_ = g.Registry.UpdateState(req.ThingID, snap, true)
	}
	return res
}

func (g *Gateway) Close() {
	g.mu.Lock()
	defer g.mu.Unlock()
	for id, s := range g.sessions {
		_ = s.Close()
		delete(g.sessions, id)
	}
}
