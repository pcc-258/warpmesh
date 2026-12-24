# WarpMesh Control Agent + Things Extension Architecture

## 1. Core decision

WarpMesh should not model every controllable object as a computer node. Keep the
existing **Node** as a transport/runtime agent, and add a second, broader plane:

- **Thing** — any controllable entity: PC, router, lock, car, AC, sensor, camera,
  media player or service.
- **Gateway** — a trusted WarpMesh Node (usually a PC on the same LAN as the
  thing, or a small always-on box) that runs one or more **Adapters**.
- **Control Agent** — a separate agent process (on any trusted PC) that reads the
  Thing inventory, plans, asks the user for consent, and sends generic capability
  invocations through the relay to the owning Gateway.
- **Relay Server** — authenticates actors, stores non-secret Thing metadata,
  routes `thing:invoke` to the Gateway, records audit and consent events.

The key rule: **the control plane speaks capabilities, not vendor APIs**. Adding
a new device family means writing one Adapter, registering its Manifest, and
optionally running discovery from a Gateway PC. No server, mobile app, or Agent
prompt change is required.

## 2. Component map

```mermaid
flowchart LR
  U[User] -->|chat| CA[Control Agent]
  CA -->|inventory + invoke| S[Relay Server]
  S -->|thing:invoke over WSS| GW[Gateway Node PC in LAN]
  GW --> A1[Adapter: Matter / MQTT]
  GW --> A2[Adapter: Router / SSH / OpenWrt]
  GW --> A3[Adapter: Vehicle / CAN / Cloud]
  GW --> A4[Adapter: PC egress / Browser]
  A1 --> L[Lock] & AC[AC] & S1[Sensors]
  A2 --> R[Router]
  A3 --> CAR[Car]
  A4 --> NET[Internet via gateway PC network]

  S --> DB[(Thing Registry\nSQLite/JSON\nno secrets)]
  S --> AUD[(Audit + Consent Ledger)]
```

## 3. Entity model

| Entity | Purpose | Stored where |
| --- | --- | --- |
| `Thing` | stable ID, kind, name, room, labels, gateway, capabilities, cached state, online | central registry |
| `Locator` | adapter id, gateway id, address, protocol, secretRef, non-secret config | central registry |
| `Manifest` | adapter id/version, supported kinds, capability schemas, discovery, transports, permissions | adapter + registry cache |
| `CapabilityDescriptor` | capability name, input/output JSON Schema, risk (`safe`/`confirm`/`sensitive`), streaming flag | manifest + Thing |
| `InvokeRequest` | requestId, thingId, capability, args, actor, consentId, timeout | routed, not persisted raw |
| `InvokeResult` | ok, data, error | returned to agent; audit stores hash/summary |
| `Event` | thingId, capability, data, time | gateway stream → agent subscriptions |
| `Consent` | actor, thing, capability, argsHash, expiry, maxUses, scopes | consent ledger |

IDs are stable strings. The default gateway-generated form is
`<adapterId>:<idHint>:<address>`, but any globally unique ID can be supplied.
Secrets never enter the central registry: `Locator.SecretRef` is a pointer into
the gateway's OS keychain/vault or encrypted adapter store.

## 4. Adapter SPI (the extension point)

### 4.1 In-process Go interface

See `internal/things/adapter.go`:

```go
type Adapter interface {
    Manifest() Manifest
    Discover(ctx context.Context, req DiscoverRequest) ([]DiscoveredThing, error)
    Pair(ctx context.Context, req PairRequest) (Locator, map[string]any, error)
    Open(ctx context.Context, loc Locator, thingID ID) (ThingSession, error)
}

type ThingSession interface {
    Descriptor() ThingDescriptor
    Invoke(ctx context.Context, capability string, args map[string]any) (map[string]any, error)
    Snapshot(ctx context.Context) (map[string]any, error)
    Subscribe(ctx context.Context, capability string) (<-chan Event, error)
    Close() error
}
```

### 4.2 Language-independent adapters: stdio JSON-RPC

See `internal/things/stdio_adapter.go`. A Gateway starts any executable and
talks newline-delimited JSON over stdin/stdout. Methods: `manifest`, `discover`,
`pair`, `open`, `invoke`, `snapshot`, `subscribe`, `close`. A Python/Node/Rust
adapter therefore needs no Go code, no server deploy and no mobile release.

Example manifest fragment (AC):

```json
{
  "id": "midea-ac",
  "name": "Midea Air Conditioner",
  "version": "1.2.0",
  "kinds": ["hvac"],
  "discovery": ["matter", "mdns"],
  "transports": ["matter"],
  "permissions": ["lan", "secrets"],
  "capabilities": [
    {"name": "ac.state", "risk": "safe"},
    {"name": "ac.set", "risk": "confirm",
     "inputSchema": {"type": "object",
       "properties": {"mode": {"enum": ["cool", "heat", "fan", "dry"]},
                      "temperature": {"type": "number", "minimum": 16, "maximum": 32}}}},
    {"name": "ac.power", "risk": "confirm"}
  ]
}
```

### 4.3 Discovery and registration modes

1. **Active LAN discovery** — adapter on a Gateway PC runs mDNS/SSDP/MQTT
   discovery, BLE scan, Matter commissioning, router API query. No client is
   installed on the device.
2. **Gateway-mediated control** — router via SSH/HTTP (OpenWrt `ubus`, ASUS
   `asuswrt`, TP-Link), car via vendor cloud or OBD/CAN bridge, lock via
   Matter/Zigbee gateway, AC via Matter/IR/vendor cloud. The device only needs
   to be reachable from the Gateway PC.
3. **Desktop egress / browser** — the Gateway PC's existing node executes a
   `pc.fetch_url` or `pc.open_url` capability, so web access leaves through that
   PC's network. This is a normal adapter using the PC node as transport; it is
   not a VPN and does not share Wi-Fi credentials.
4. **Manual registration** — user supplies address/protocol/credentials; the
   adapter validates reachability, opens a session, snapshots state.

Pairing writes secrets into `SecretStore` and returns only `SecretRef`; the
central registry stores the resulting Thing metadata.

## 5. Capability naming and compatibility

Use lower-case namespaced verbs: `<domain>.<verb>` — `lock.unlock`,
`lock.state`, `ac.set`, `router.wan_status`, `vehicle.charge.start`,
`pc.fetch_url`, `browser.open_url`, `sensor.temperature`.

- Capability names and schemas are versioned by the adapter Manifest.
- New capability = new manifest entry; old control agents ignore unknown names.
- Adapters may return `metadata.model`/`firmware` and richer descriptor at Open.
- Breaking capability changes require a new namespaced capability (e.g.
  `ac.set.v2`), never silent semantic changes under the same name.
- Discovery returns candidates only; registration and pairing are separate to
  preserve explicit user consent.

## 6. Control Agent integration

The Control Agent runs as a normal authenticated actor, never as a privileged
server plugin. Recommended deployment: a dedicated `warpmesh-control` process
or an existing agent (DSH/Codex/etc.) launched on a trusted PC with a scoped
token.

### Tool surface exposed to the agent

```text
things.list(filter) -> inventory with capabilities, state, online
things.discover(gatewayId, adapterId, kind) -> candidates
things.register(gatewayId, adapterId, candidate, config, secretRef) 
things.invoke(thingId, capability, args) -> InvokeResult
things.consent.preview(thingId, capability, args) -> risk + scope request
things.watch(thingId, capability) -> event stream
pc.fetch_url(gatewayId, url) -> web content fetched via that PC's network
```

### Interaction flow

```mermaid
sequenceDiagram
  participant U as User
  participant A as Control Agent
  participant S as Relay
  participant G as Gateway PC
  participant T as Thing
  U->>A: "看看门口锁上没，没锁就锁上"
  A->>S: things.list(kind=lock)
  S-->>A: state locked=false, capability lock.lock(risk=confirm)
  A->>U: "门锁未锁，是否执行 lock.lock？" 
  U->>A: confirm
  A->>S: issue consent(actor, thing, lock.lock, argsHash)
  A->>S: things.invoke(lock.lock, consentId)
  S->>G: thing:invoke
  G->>G: Authorizer.Authorize()
  G->>T: adapter lock.lock()
  T-->>G: ok
  G-->>S: result + fresh snapshot
  S-->>A: InvokeResult + audit
```

For "打开某网站获取信息" the Agent resolves a PC gateway and calls
`pc.fetch_url` (or `browser.open_url` if interactive), which runs on that PC and
uses its network. The result is returned as structured content plus final URL.
For anything with physical effect, the Agent first calls
`things.consent.preview`, shows risk, target, exact args, and only then requests
consent.

### Prompt/agent contract

The Control Agent system prompt should state:

1. Always call `things.list` before planning; never assume a device exists.
2. Never invent capability names; use only inventory descriptors.
3. For `risk=confirm` or `risk=sensitive`, ask the user in natural language with
   concrete target and arguments; wait for explicit confirmation.
4. Never include secrets in chat, logs, registry or arguments; use SecretRef.
5. After an action, report fresh state and whether the adapter confirmed it.
6. If a gateway is offline, explain which PC cannot be reached; do not route
   through another gateway unless the user approves.

## 7. Security and safety model

- **Deny by default policy.** `ScopedPolicy` rules map actors/roles to
  things/kinds/capabilities. No matching rule → `ErrNotAuthorized`.
- **Argument-bound consent.** Consent contains `ArgsHash`; changing args after
  approval invalidates it. `MaxUses` + expiry prevent replay.
- **Risk tiers.** `safe` = read/convenience; `confirm` = state change requires
  consent; `sensitive` = physical security/safety requires consent plus scopes
  such as `presence:home` or `second-factor`.
- **Gateway-local enforcement.** Physical constraints (e.g. unlock only when
  owner's phone is on home Wi-Fi) are checked by the gateway/adapter, not only
  by the central policy. Central policy cannot override a local denial.
- **Two-phase sensitive operations.** Lock/vehicle actions may use
  `prepare → confirm → execute` with short expiry; adapters must be idempotent
  where possible.
- **Secrets isolation.** Registry stores `SecretRef`; gateway stores values in
  OS keychain/vault; logs redact args except hashes; audit records actor,
  action, thing, capability, result, args hash.
- **Adapter sandbox.** Stdio adapters run as gateway user with minimal env and
  explicit permissions declared in Manifest; no raw shell strings from agent
  args—adapters validate JSON Schema before calling vendor SDKs.
- **Audit ledger.** Every invoke, denied attempt, registration, unregister and
  consent issuance is append-only and visible to the owner.

## 8. Repository extension points and rollout

Existing code added in this change:

- `internal/things/thing.go` — Thing, Locator, Manifest, Capability, Invoke,
  Event, validation.
- `internal/things/adapter.go` — Adapter + ThingSession SPI.
- `internal/things/policy.go` — Actor, Consent, ScopedPolicy.
- `internal/things/registry.go` — JSON-persisted non-secret registry.
- `internal/things/gateway.go` — Gateway runtime, Register/Invoke, audit hook,
  SecretStore.
- `internal/things/stdio_adapter.go` — JSON-RPC subprocess adapter host.
- `internal/things/things_test.go` — consent-bound lock flow and registry reload.

Next wiring steps:

1. Relay: add `/api/things` inventory CRUD + `thing:invoke` routing over the
   existing node WebSocket; add `things` capability to node status.
2. Gateway node: add `-things-config` file listing adapter commands/binaries;
   run `things.Gateway` alongside node; bind secret store to macOS Keychain /
   Linux Secret Service / Windows Credential Manager.
3. Adapters: start with `pc.egress` (fetch/open URL via gateway PC), `http-json`
   (vendor cloud API), `mqtt` (home automation), `matter` (locks/AC/lights),
   `openwrt` (router), then vehicle adapter.
4. Control Agent: expose the tool surface above to DSH/Codex with an actor token;
   add consent UI in native/mobile clients showing risk + exact args + scope.
5. Add per-adapter integration tests and a fake gateway in the web UI.
