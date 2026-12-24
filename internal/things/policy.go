package things

import (
	"context"
	"strings"
	"sync"
	"time"
)

// Actor is a caller identity. Control agents, operators and automations are all
// actors; policy rules never trust an actor's self-described capabilities.
type Actor struct {
	ID    string   `json:"id"`
	Roles []string `json:"roles,omitempty"`
}

// Consent is a short-lived, argument-bound grant produced by explicit user
// confirmation. For RiskSensitive it may additionally require local presence or
// a second factor, represented by Scope values such as "presence:home".
type Consent struct {
	ID         string    `json:"id"`
	ActorID    string    `json:"actorId"`
	ThingID    ID        `json:"thingId"`
	Capability string    `json:"capability"`
	ArgsHash   string    `json:"argsHash"`
	ExpiresAt  time.Time `json:"expiresAt"`
	MaxUses    int       `json:"maxUses"`
	Used       int       `json:"used"`
	Scopes     []string  `json:"scopes,omitempty"`
}

// Authorizer decides whether an actor may invoke a capability. A gateway
// implementation can combine this with local policy (e.g. only when phone is on
// home Wi-Fi) before executing physical actions.
type Authorizer interface {
	Authorize(ctx context.Context, actor Actor, thing Thing, capName string, req InvokeRequest) error
}

// Rule is the default policy language: deny by default, allow explicit
// actor/role -> thing/kind -> capability patterns, with risk-driven consent.
type Rule struct {
	Actors         []string `json:"actors,omitempty"` // actor IDs or "*"
	Roles          []string `json:"roles,omitempty"`
	ThingIDs       []string `json:"thingIds,omitempty"` // "*" or exact ID
	Kinds          []Kind   `json:"kinds,omitempty"`
	Capabilities   []string `json:"capabilities,omitempty"` // glob patterns like "lock.*"
	RequireConsent bool     `json:"requireConsent"`
	Scopes         []string `json:"scopes,omitempty"`
}

type ScopedPolicy struct {
	mu       sync.RWMutex
	rules    []Rule
	consents map[string]Consent
}

func NewScopedPolicy(rules []Rule) *ScopedPolicy {
	return &ScopedPolicy{rules: rules, consents: map[string]Consent{}}
}

// GrantConsent records a user-confirmed grant. Production callers obtain it
// from the confirmation UI/API and pass a fresh random ID.
func (p *ScopedPolicy) GrantConsent(c Consent) {
	p.mu.Lock()
	defer p.mu.Unlock()
	p.consents[c.ID] = c
}

func matchAny(patterns []string, value string) bool {
	if len(patterns) == 0 {
		return true
	}
	for _, pat := range patterns {
		if pat == "*" {
			return true
		}
		if strings.HasSuffix(pat, "*") && strings.HasPrefix(value, strings.TrimSuffix(pat, "*")) {
			return true
		}
		if pat == value {
			return true
		}
	}
	return false
}

func actorMatches(rule Rule, actor Actor) bool {
	for _, a := range rule.Actors {
		if a == "*" || a == actor.ID {
			return true
		}
	}
	for _, want := range rule.Roles {
		for _, have := range actor.Roles {
			if want == have {
				return true
			}
		}
	}
	return len(rule.Actors) == 0 && len(rule.Roles) == 0
}

// Authorize enforces risk rules in addition to the caller's rules:
//   - RiskSafe may be allowed directly by an explicit rule.
//   - RiskConfirm always needs a valid consent bound to the exact args hash.
//   - RiskSensitive always needs consent and, when the rule lists scopes, every
//     scope must be present on the consent (e.g. presence:home).
func (p *ScopedPolicy) Authorize(ctx context.Context, actor Actor, thing Thing, capName string, req InvokeRequest) error {
	var capDesc *CapabilityDescriptor
	for i := range thing.Capabilities {
		if thing.Capabilities[i].Name == capName {
			capDesc = &thing.Capabilities[i]
			break
		}
	}
	if capDesc == nil {
		return ErrUnsupported
	}
	p.mu.RLock()
	var matched *Rule
	for i := range p.rules {
		r := p.rules[i]
		if !actorMatches(r, actor) {
			continue
		}
		if !matchAny(r.ThingIDs, string(thing.ID)) && !matchAnyKinds(r.Kinds, thing.Kind) {
			continue
		}
		if !matchAny(r.Capabilities, capName) {
			continue
		}
		cp := r
		matched = &cp
		break
	}
	var consent *Consent
	if c, ok := p.consents[req.ConsentID]; ok {
		cc := c
		consent = &cc
	}
	p.mu.RUnlock()
	if matched == nil {
		// Explicit deny unless a consent rule exists for this exact operation.
		return ErrNotAuthorized
	}
	needsConsent := capDesc.Risk != RiskSafe || matched.RequireConsent
	if needsConsent {
		if consent == nil || consent.ActorID != actor.ID || consent.ThingID != thing.ID ||
			consent.Capability != capName || consent.ArgsHash != ArgsHash(capName, req.Args) ||
			time.Now().After(consent.ExpiresAt) || consent.Used >= consent.MaxUses {
			return ErrNotAuthorized
		}
	}
	if capDesc.Risk == RiskSensitive {
		for _, need := range matched.Scopes {
			found := false
			if consent != nil {
				for _, have := range consent.Scopes {
					if have == need {
						found = true
						break
					}
				}
			}
			if !found {
				return ErrNotAuthorized
			}
		}
	}
	if consent != nil {
		p.mu.Lock()
		if c, ok := p.consents[req.ConsentID]; ok {
			c.Used++
			p.consents[req.ConsentID] = c
		}
		p.mu.Unlock()
	}
	return nil
}

func matchAnyKinds(kinds []Kind, k Kind) bool {
	if len(kinds) == 0 {
		return true
	}
	for _, x := range kinds {
		if x == "*" || x == k {
			return true
		}
	}
	return false
}
