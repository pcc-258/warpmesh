package things

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"sync"
	"time"
)

// Filter selects a subset of registered things for an agent's inventory view.
type Filter struct {
	Kind      Kind
	GatewayID string
	Room      string
	Label     map[string]string
	Online    *bool
}

// Registry is the control-plane inventory. It stores non-secret metadata only;
// adapters remain the source of truth for live state and credentials.
type Registry struct {
	mu     sync.RWMutex
	things map[ID]Thing
	path   string
}

func NewRegistry(path string) (*Registry, error) {
	r := &Registry{things: map[ID]Thing{}, path: path}
	if path != "" {
		raw, err := os.ReadFile(path)
		if err == nil && len(raw) > 0 {
			if err := json.Unmarshal(raw, &r.things); err != nil {
				return nil, fmt.Errorf("load things registry: %w", err)
			}
		} else if err != nil && !os.IsNotExist(err) {
			return nil, err
		}
	}
	return r, nil
}

func (r *Registry) Upsert(t Thing) error {
	if t.ID == "" {
		return fmt.Errorf("thing id required")
	}
	now := time.Now().UTC()
	r.mu.Lock()
	if old, ok := r.things[t.ID]; ok {
		if t.CreatedAt.IsZero() {
			t.CreatedAt = old.CreatedAt
		}
		t.State = old.State
		if len(t.Capabilities) == 0 {
			t.Capabilities = old.Capabilities
		}
	}
	if t.CreatedAt.IsZero() {
		t.CreatedAt = now
	}
	t.UpdatedAt = now
	r.things[t.ID] = t
	r.mu.Unlock()
	return r.save()
}

func (r *Registry) Get(id ID) (Thing, bool) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	t, ok := r.things[id]
	return t, ok
}

func (r *Registry) List(f Filter) []Thing {
	r.mu.RLock()
	defer r.mu.RUnlock()
	out := make([]Thing, 0, len(r.things))
	for _, t := range r.things {
		if f.Kind != "" && t.Kind != f.Kind {
			continue
		}
		if f.GatewayID != "" && t.GatewayID != f.GatewayID {
			continue
		}
		if f.Room != "" && t.Room != f.Room {
			continue
		}
		if f.Online != nil && t.Online != *f.Online {
			continue
		}
		match := true
		for k, v := range f.Label {
			if t.Labels[k] != v {
				match = false
				break
			}
		}
		if match {
			out = append(out, t)
		}
	}
	sort.Slice(out, func(i, j int) bool { return string(out[i].ID) < string(out[j].ID) })
	return out
}

func (r *Registry) UpdateState(id ID, state map[string]any, online bool) error {
	r.mu.Lock()
	t, ok := r.things[id]
	if !ok {
		r.mu.Unlock()
		return ErrNotFound
	}
	t.State = state
	t.Online = online
	t.LastSeen = time.Now().UTC()
	t.UpdatedAt = t.LastSeen
	r.things[id] = t
	r.mu.Unlock()
	return r.save()
}

func (r *Registry) Delete(id ID) error {
	r.mu.Lock()
	if _, ok := r.things[id]; !ok {
		r.mu.Unlock()
		return ErrNotFound
	}
	delete(r.things, id)
	r.mu.Unlock()
	return r.save()
}

func (r *Registry) save() error {
	if r.path == "" {
		return nil
	}
	r.mu.RLock()
	raw, err := json.MarshalIndent(r.things, "", "  ")
	r.mu.RUnlock()
	if err != nil {
		return err
	}
	if err := os.MkdirAll(filepath.Dir(r.path), 0o700); err != nil {
		return err
	}
	tmp := r.path + ".tmp"
	if err := os.WriteFile(tmp, raw, 0o600); err != nil {
		return err
	}
	return os.Rename(tmp, r.path)
}
