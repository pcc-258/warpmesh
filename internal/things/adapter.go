package things

import "context"

// Adapter is the in-process SPI. Language-agnostic adapters implement the same
// contract over the stdio JSON-RPC host (see stdio_adapter.go).
type Adapter interface {
	Manifest() Manifest
	// Discover returns candidate things on the gateway's local network or via
	// the adapter's cloud API. It must not pair or change device state.
	Discover(ctx context.Context, req DiscoverRequest) ([]DiscoveredThing, error)
	// Pair turns a discovered candidate into a durable binding. Secret material
	// is written to the gateway secret store; the returned Locator only holds
	// SecretRef.
	Pair(ctx context.Context, req PairRequest) (Locator, map[string]any, error)
	// Open creates a live session for a registered thing. The gateway closes it
	// on removal, policy revocation or idle timeout.
	Open(ctx context.Context, loc Locator, thingID ID) (ThingSession, error)
}

// ThingSession is the live control surface for one registered thing.
type ThingSession interface {
	Descriptor() ThingDescriptor
	Invoke(ctx context.Context, capability string, args map[string]any) (map[string]any, error)
	Snapshot(ctx context.Context) (map[string]any, error)
	Subscribe(ctx context.Context, capability string) (<-chan Event, error)
	Close() error
}

// ThingDescriptor is what an adapter reports after opening a live session; it
// may extend the static manifest (firmware version, model, available features).
type ThingDescriptor struct {
	Model        string                 `json:"model,omitempty"`
	Firmware     string                 `json:"firmware,omitempty"`
	Capabilities []CapabilityDescriptor `json:"capabilities,omitempty"`
	Metadata     map[string]any         `json:"metadata,omitempty"`
}

type DiscoverRequest struct {
	Kind      Kind           `json:"kind,omitempty"`
	Config    map[string]any `json:"config,omitempty"`
	TimeoutMS int            `json:"timeoutMs,omitempty"`
}

type DiscoveredThing struct {
	Kind     Kind           `json:"kind"`
	Name     string         `json:"name"`
	Address  string         `json:"address,omitempty"`
	Protocol string         `json:"protocol,omitempty"`
	IDHint   string         `json:"idHint,omitempty"` // serial/MAC/VIN; never a secret
	Metadata map[string]any `json:"metadata,omitempty"`
}

type PairRequest struct {
	ThingID      ID                `json:"thingId,omitempty"`
	Discovered   DiscoveredThing   `json:"discovered"`
	Config       map[string]any    `json:"config,omitempty"`
	SecretValues map[string]string `json:"-"` // handed to gateway secret store, never persisted in registry
}
