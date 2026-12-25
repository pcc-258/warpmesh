package node

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"log"
	"net/http"
	"net/url"
	"path/filepath"
	"runtime"
	"strings"
	"time"

	"github.com/pcc-258/warpmesh/internal/protocol"
	"github.com/pcc-258/warpmesh/internal/things"
)

// pcEgressAdapter lets the control agent use this PC's network without a VPN:
// fetch a URL from the gateway PC and return structured page content.
type pcEgressAdapter struct{ deviceID string }

func (pcEgressAdapter) Manifest() things.Manifest {
	return things.Manifest{
		ID: "pc-egress", Name: "PC Egress (HTTP fetch / open URL)", Version: "1.0.0",
		Kinds: []things.Kind{things.KindService}, Runtime: "inprocess",
		Transports: []string{"http"}, Permissions: []string{"internet"},
		Capabilities: []things.CapabilityDescriptor{
			{Name: "pc.fetch_url", Description: "Fetch a URL using this PC's network and return status, final URL, content type and body", Risk: things.RiskSafe,
				InputSchema: map[string]any{"type": "object", "required": []string{"url"}, "properties": map[string]any{"url": map[string]any{"type": "string"}, "maxBytes": map[string]any{"type": "integer", "minimum": 1, "maximum": 1048576}}}},
		},
	}
}

func (pcEgressAdapter) Discover(context.Context, things.DiscoverRequest) ([]things.DiscoveredThing, error) {
	return []things.DiscoveredThing{{Kind: things.KindService, Name: "PC Egress", Protocol: "http", IDHint: "pc-egress"}}, nil
}

func (a pcEgressAdapter) Pair(context.Context, things.PairRequest) (things.Locator, map[string]any, error) {
	return things.Locator{AdapterID: "pc-egress", GatewayID: a.deviceID, Protocol: "http"}, map[string]any{"description": "Control agent web egress via this PC"}, nil
}

func (a pcEgressAdapter) Open(context.Context, things.Locator, things.ID) (things.ThingSession, error) {
	return &pcEgressSession{manifest: a.Manifest()}, nil
}

type pcEgressSession struct{ manifest things.Manifest }

func (s *pcEgressSession) Descriptor() things.ThingDescriptor {
	return things.ThingDescriptor{Model: "pc-egress-v1", Capabilities: s.manifest.Capabilities}
}

func (s *pcEgressSession) Snapshot(context.Context) (map[string]any, error) {
	return map[string]any{"adapter": "pc-egress", "ready": true}, nil
}

func (s *pcEgressSession) Subscribe(context.Context, string) (<-chan things.Event, error) {
	return nil, things.ErrUnsupported
}
func (s *pcEgressSession) Close() error { return nil }

func (s *pcEgressSession) Invoke(ctx context.Context, capability string, args map[string]any) (map[string]any, error) {
	if capability != "pc.fetch_url" {
		return nil, things.ErrUnsupported
	}
	rawURL, _ := args["url"].(string)
	rawURL = strings.TrimSpace(rawURL)
	if rawURL == "" {
		return nil, errors.New("url is required")
	}
	u, err := url.Parse(rawURL)
	if err != nil || (u.Scheme != "http" && u.Scheme != "https") || u.Host == "" {
		return nil, errors.New("url must be http or https")
	}
	maxBytes := int64(256 << 10)
	if v, ok := args["maxBytes"].(float64); ok && v > 0 {
		maxBytes = int64(v)
	}
	if maxBytes > 1<<20 {
		maxBytes = 1 << 20
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, rawURL, nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("User-Agent", "WarpMesh-Control-Agent/1.0")
	client := &http.Client{Timeout: 20 * time.Second}
	resp, err := client.Do(req)
	if err != nil {
		return nil, err
	}
	defer func() { _ = resp.Body.Close() }()
	body, err := io.ReadAll(io.LimitReader(resp.Body, maxBytes+1))
	if err != nil {
		return nil, err
	}
	truncated := false
	if int64(len(body)) > maxBytes {
		body = body[:maxBytes]
		truncated = true
	}
	out := map[string]any{"status": resp.StatusCode, "contentType": resp.Header.Get("Content-Type"), "finalUrl": resp.Request.URL.String(), "bytes": len(body), "truncated": truncated, "title": extractHTMLTitle(body), "body": string(body)}
	return out, nil
}

func extractHTMLTitle(body []byte) string {
	lower := strings.ToLower(string(body))
	i := strings.Index(lower, "<title")
	if i < 0 {
		return ""
	}
	j := strings.Index(lower[i:], ">")
	if j < 0 {
		return ""
	}
	k := strings.Index(lower[i+j:], "</title>")
	if k < 0 {
		return ""
	}
	return strings.TrimSpace(string(body[i+j+1 : i+j+k]))
}

func (a *Node) initThingsGateway() {
	path := ""
	if a.cfg.DataDir != "" {
		path = filepath.Join(a.cfg.DataDir, "things.json")
	}
	reg, err := things.NewRegistry(path)
	if err != nil {
		log.Printf("[things] registry: %v", err)
		reg, _ = things.NewRegistry("")
	}
	policy := things.NewScopedPolicy([]things.Rule{{Actors: []string{"*"}, Kinds: []things.Kind{things.KindService, things.KindGeneric, "*"}, Capabilities: []string{"pc.*", "router.*", "hvac.*", "lock.*", "vehicle.*", "browser.*"}}})
	var secrets things.SecretStore = things.NewMemorySecretStore()
	if runtime.GOOS == "darwin" {
		secrets = keychainSecretStore{service: "warpmesh-things"}
	}
	gw := things.NewGateway(a.cfg.DeviceID, reg, policy, secrets)
	adapter := pcEgressAdapter{deviceID: a.cfg.DeviceID}
	if err := gw.RegisterAdapter(adapter); err != nil {
		log.Printf("[things] adapter: %v", err)
		return
	}
	id := things.ID(a.cfg.DeviceID + ":pc-egress")
	thing := things.Thing{ID: id, Kind: things.KindService, Name: "PC Egress · " + a.cfg.Name}
	if _, err := gw.Register(context.Background(), adapter, thing, things.PairRequest{Discovered: things.DiscoveredThing{Kind: things.KindService, Name: thing.Name, Protocol: "http", IDHint: "pc-egress"}}); err != nil {
		log.Printf("[things] register pc-egress: %v", err)
		return
	}
	if a.cfg.OpenWRTURL != "" {
		owrt := things.OpenWRTAdapter{GatewayID: a.cfg.DeviceID}
		if err := gw.RegisterAdapter(owrt); err != nil {
			log.Printf("[things] openwrt adapter: %v", err)
		} else {
			rid := things.ID(a.cfg.DeviceID + ":openwrt")
			_, rerr := gw.Register(context.Background(), owrt, things.Thing{ID: rid, Kind: things.KindRouter, Name: "OpenWrt Router"},
				things.PairRequest{Discovered: things.DiscoveredThing{Kind: things.KindRouter, Name: "OpenWrt Router", Address: a.cfg.OpenWRTURL, Protocol: "ubus"}, Config: map[string]any{"username": a.cfg.OpenWRTUser, "password": a.cfg.OpenWRTPassword}})
			if rerr != nil {
				log.Printf("[things] register openwrt: %v", rerr)
			}
		}
	}
	if a.cfg.MatterURL != "" {
		matter := things.MatterAdapter{ServerURL: a.cfg.MatterURL}
		if err := gw.RegisterAdapter(matter); err != nil {
			log.Printf("[things] matter adapter: %v", err)
		} else {
			mid := things.ID(a.cfg.DeviceID + ":matter")
			_, merr := gw.Register(context.Background(), matter, things.Thing{ID: mid, Kind: things.KindGeneric, Name: "Matter Fabric"},
				things.PairRequest{Discovered: things.DiscoveredThing{Kind: things.KindGeneric, Name: "Matter Fabric", Address: a.cfg.MatterURL, Protocol: "matter-ws"}})
			if merr != nil {
				log.Printf("[things] register matter: %v", merr)
			}
		}
	}
	if a.cfg.MQTTURL != "" {
		mqtt := things.MQTTAdapter{ID: "mqtt", Name: "Home MQTT", Kinds: []things.Kind{things.KindGeneric, things.KindHVAC, things.KindSensor}, BrokerURL: a.cfg.MQTTURL, Username: a.cfg.MQTTUser, Password: a.cfg.MQTTPassword,
			Capabilities: []things.CapabilityDescriptor{{Name: "mqtt.publish", Description: "Publish a QoS0 MQTT message to topic with payload", Risk: things.RiskConfirm}},
			Actions:      map[string]things.MQTTAction{"mqtt.publish": {Topic: "{topic}", PayloadTemplate: "{{args}}"}}}
		if err := gw.RegisterAdapter(mqtt); err != nil {
			log.Printf("[things] mqtt adapter: %v", err)
		} else {
			mid := things.ID(a.cfg.DeviceID + ":mqtt")
			_, merr := gw.Register(context.Background(), mqtt, things.Thing{ID: mid, Kind: things.KindGeneric, Name: "MQTT Bridge"},
				things.PairRequest{Discovered: things.DiscoveredThing{Kind: things.KindGeneric, Name: "MQTT Bridge", Address: a.cfg.MQTTURL, Protocol: "mqtt"}})
			if merr != nil {
				log.Printf("[things] register mqtt: %v", merr)
			}
		}
	}
	a.things = gw
}

func (a *Node) sendThingsInventory() {
	if a.things == nil || a.things.Registry == nil {
		return
	}
	list := a.things.Registry.List(things.Filter{})
	raw, _ := json.Marshal(map[string]any{"things": list})
	_ = a.send(protocol.Message{Type: protocol.TypeThingsInventory, Data: protocol.EncodeData(raw)})
}

func (a *Node) handleThingInvoke(msg protocol.Message) {
	var req things.InvokeRequest
	raw, err := protocol.DecodeData(msg.Data)
	if err != nil {
		log.Printf("[things] invoke decode: %v", err)
		return
	}
	if err := json.Unmarshal(raw, &req); err != nil {
		log.Printf("[things] invoke json: %v", err)
		return
	}
	if a.things == nil {
		res := things.InvokeResult{RequestID: req.RequestID, ThingID: req.ThingID, Capability: req.Capability, Error: "things gateway unavailable"}
		b, _ := json.Marshal(res)
		_ = a.send(protocol.Message{Type: protocol.TypeThingResult, SessionID: msg.SessionID, Data: protocol.EncodeData(b)})
		return
	}
	actor := things.Actor{ID: req.Actor, Roles: []string{"control-agent"}}
	res := a.things.Invoke(context.Background(), actor, req)
	if res.RequestID == "" {
		res.RequestID = req.RequestID
	}
	b, _ := json.Marshal(res)
	log.Printf("[things] invoke %s %s ok=%v err=%s", req.ThingID, req.Capability, res.OK, res.Error)
	_ = a.send(protocol.Message{Type: protocol.TypeThingResult, SessionID: msg.SessionID, Data: protocol.EncodeData(b)})
}
