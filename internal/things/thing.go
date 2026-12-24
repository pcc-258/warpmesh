// Package things defines the vendor-neutral device registry and adapter SPI for
// WarpMesh. A Thing is any remotely controlled entity: a PC, router, lock, car,
// air conditioner, sensor, media player or service. Adapters run on a gateway
// node (a PC on the same LAN or near the thing) and translate one capability
// model into vendor protocols.
package things

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"time"
)

// ID identifies a registered thing. IDs are stable within the control plane.
type ID string

// Kind is the coarse class used for UI grouping and policy defaults.
type Kind string

const (
	KindComputer Kind = "computer"
	KindRouter   Kind = "router"
	KindLock     Kind = "lock"
	KindVehicle  Kind = "vehicle"
	KindHVAC     Kind = "hvac"
	KindSensor   Kind = "sensor"
	KindMedia    Kind = "media"
	KindService  Kind = "service"
	KindGeneric  Kind = "generic"
)

// Risk describes how dangerous invoking a capability is. The control agent
// MUST obtain a matching consent before calling confirm or sensitive actions.
type Risk string

const (
	RiskSafe      Risk = "safe"      // read state or harmless convenience action
	RiskConfirm   Risk = "confirm"   // state-changing action; user confirmation required
	RiskSensitive Risk = "sensitive" // physical security/safety; explicit consent + policy check
)

// CapabilityDescriptor is the contract the control agent sees. Input and output
// are JSON Schema objects so any adapter language can implement them.
type CapabilityDescriptor struct {
	Name         string         `json:"name"`
	Description  string         `json:"description,omitempty"`
	InputSchema  map[string]any `json:"inputSchema,omitempty"`
	OutputSchema map[string]any `json:"outputSchema,omitempty"`
	Risk         Risk           `json:"risk"`
	Streaming    bool           `json:"streaming,omitempty"`
}

// Manifest is the static declaration every adapter publishes. Version is the
// adapter version, not the vendor firmware version.
type Manifest struct {
	ID           string                 `json:"id"`
	Name         string                 `json:"name"`
	Version      string                 `json:"version"`
	Kinds        []Kind                 `json:"kinds"`
	Capabilities []CapabilityDescriptor `json:"capabilities"`
	ConfigSchema map[string]any         `json:"configSchema,omitempty"`
	Discovery    []string               `json:"discovery,omitempty"`   // mdns, ssdp, mqtt, ble, manual, ...
	Transports   []string               `json:"transports,omitempty"`  // http, mqtt, matter, zigbee, ssh, can, ...
	Permissions  []string               `json:"permissions,omitempty"` // lan, internet, bluetooth, serial, secrets
	Runtime      string                 `json:"runtime,omitempty"`     // inprocess, stdio, socket
}

// Locator describes how a gateway reaches a thing without exposing secrets in
// the central registry. Credentials live in the gateway's secret store and are
// referenced by SecretRef only.
type Locator struct {
	AdapterID string         `json:"adapterId"`
	GatewayID string         `json:"gatewayId"`
	Address   string         `json:"address,omitempty"`   // e.g. 192.168.1.20, tls://..., vin:...
	Protocol  string         `json:"protocol,omitempty"`  // matter, mqtt, hmac, https, ssh, obd
	SecretRef string         `json:"secretRef,omitempty"` // keychain/vault key, never a secret
	Config    map[string]any `json:"config,omitempty"`    // non-secret adapter config
}

// Thing is the registry record. State is the last snapshot pushed by the
// gateway; it is a cache, never the source of truth for safety decisions.
type Thing struct {
	ID           ID                     `json:"id"`
	Kind         Kind                   `json:"kind"`
	Name         string                 `json:"name"`
	AdapterID    string                 `json:"adapterId"`
	GatewayID    string                 `json:"gatewayId"`
	Locator      Locator                `json:"locator"`
	Labels       map[string]string      `json:"labels,omitempty"`
	Room         string                 `json:"room,omitempty"`
	Capabilities []CapabilityDescriptor `json:"capabilities,omitempty"`
	State        map[string]any         `json:"state,omitempty"`
	Online       bool                   `json:"online"`
	LastSeen     time.Time              `json:"lastSeen,omitempty"`
	CreatedAt    time.Time              `json:"createdAt"`
	UpdatedAt    time.Time              `json:"updatedAt"`
	Metadata     map[string]any         `json:"metadata,omitempty"`
}

// InvokeRequest is the single control-plane RPC for every capability. Args and
// Result are JSON objects so new adapters never need a server code change.
type InvokeRequest struct {
	RequestID  string         `json:"requestId"`
	ThingID    ID             `json:"thingId"`
	Capability string         `json:"capability"`
	Args       map[string]any `json:"args,omitempty"`
	Actor      string         `json:"actor,omitempty"`
	ConsentID  string         `json:"consentId,omitempty"`
	StepUpID   string         `json:"stepUpId,omitempty"`
	TimeoutMS  int            `json:"timeoutMs,omitempty"`
}

// InvokeResult is returned to the control agent. Err is non-empty for adapter
// or policy failures; Data is adapter-defined and validated by the client.
type InvokeResult struct {
	RequestID  string         `json:"requestId"`
	ThingID    ID             `json:"thingId"`
	Capability string         `json:"capability"`
	OK         bool           `json:"ok"`
	Data       map[string]any `json:"data,omitempty"`
	Error      string         `json:"error,omitempty"`
}

// Event is a capability stream item (motion, battery, doorbell, vehicle state).
type Event struct {
	ThingID    ID             `json:"thingId"`
	Capability string         `json:"capability"`
	Data       map[string]any `json:"data,omitempty"`
	At         time.Time      `json:"at"`
}

// ArgsHash binds a consent grant to the exact arguments it approved. It is a
// canonical JSON hash; adapters must not mutate Args after the policy check.
func ArgsHash(capability string, args map[string]any) string {
	canonical, _ := json.Marshal(map[string]any{"capability": capability, "args": args})
	sum := sha256.Sum256(canonical)
	return hex.EncodeToString(sum[:])
}

var (
	ErrNotFound       = errors.New("thing not found")
	ErrNotAuthorized  = errors.New("thing action not authorized")
	ErrAdapterMissing = errors.New("adapter not registered")
	ErrGatewayOffline = errors.New("gateway offline")
	ErrUnsupported    = errors.New("capability not supported")
)

// ValidateManifest rejects adapters that would expose an unusable contract.
func ValidateManifest(m Manifest) error {
	if m.ID == "" || m.Name == "" || m.Version == "" {
		return errors.New("manifest requires id, name and version")
	}
	if len(m.Kinds) == 0 {
		return errors.New("manifest requires at least one kind")
	}
	seen := map[string]bool{}
	for _, c := range m.Capabilities {
		if c.Name == "" {
			return fmt.Errorf("adapter %s has an unnamed capability", m.ID)
		}
		if seen[c.Name] {
			return fmt.Errorf("adapter %s declares capability %s twice", m.ID, c.Name)
		}
		seen[c.Name] = true
		switch c.Risk {
		case RiskSafe, RiskConfirm, RiskSensitive:
		default:
			return fmt.Errorf("capability %s has invalid risk %q", c.Name, c.Risk)
		}
	}
	return nil
}
