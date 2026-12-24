package things

import (
	"bufio"
	"context"
	"crypto/tls"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/url"
	"strings"
	"sync"
	"time"
)

// MQTTAction maps a capability to an MQTT publish. QoS 0 is used deliberately:
// command adapters should be idempotent and state is confirmed by a separate
// state-read or event subscription.
type MQTTAction struct {
	Topic           string `json:"topic"`
	PayloadTemplate string `json:"payloadTemplate,omitempty"` // JSON with {arg} placeholders; empty => args JSON
	Retain          bool   `json:"retain,omitempty"`
}

// MQTTAdapter is a dependency-free MQTT 3.1.1 publisher for home automation
// brokers (Zigbee2MQTT, Tasmota, ESPHome, Home Assistant MQTT). It keeps a
// minimal persistent TCP/TLS connection per session and publishes commands.
type MQTTAdapter struct {
	ID            string                           `json:"id"`
	Name          string                           `json:"name"`
	Version       string                           `json:"version"`
	Kinds         []Kind                           `json:"kinds"`
	Capabilities  []CapabilityDescriptor           `json:"capabilities"`
	BrokerURL     string                           `json:"brokerUrl"`
	ClientID      string                           `json:"clientId,omitempty"`
	Username      string                           `json:"username,omitempty"`
	Password      string                           `json:"password,omitempty"`
	SecretRef     string                           `json:"secretRef,omitempty"` // password secret resolver
	ResolveSecret func(ref string) (string, error) `json:"-"`
	Actions       map[string]MQTTAction            `json:"actions"`
}

func (a MQTTAdapter) Manifest() Manifest {
	v := a.Version
	if v == "" {
		v = "1.0.0"
	}
	id := a.ID
	if id == "" {
		id = "mqtt"
	}
	name := a.Name
	if name == "" {
		name = "MQTT Publisher"
	}
	return Manifest{ID: id, Name: name, Version: v, Kinds: a.Kinds, Capabilities: a.Capabilities, Runtime: "inprocess", Transports: []string{"mqtt"}, Permissions: []string{"lan", "secrets"}, Discovery: []string{"manual"}}
}

func (a MQTTAdapter) Discover(context.Context, DiscoverRequest) ([]DiscoveredThing, error) {
	return nil, nil
}

func (a MQTTAdapter) Pair(context.Context, PairRequest) (Locator, map[string]any, error) {
	if strings.TrimSpace(a.BrokerURL) == "" {
		return Locator{}, nil, errors.New("mqtt: brokerUrl is required")
	}
	return Locator{AdapterID: a.ID, Protocol: "mqtt", Address: a.BrokerURL, SecretRef: a.SecretRef}, map[string]any{"vendor": "mqtt"}, nil
}

func (a MQTTAdapter) Open(context.Context, Locator, ID) (ThingSession, error) {
	if strings.TrimSpace(a.BrokerURL) == "" {
		return nil, errors.New("mqtt: brokerUrl is required")
	}
	password := a.Password
	if a.SecretRef != "" && a.ResolveSecret != nil {
		if v, err := a.ResolveSecret(a.SecretRef); err == nil {
			password = v
		}
	}
	return &mqttSession{adapter: a, password: password}, nil
}

type mqttSession struct {
	adapter  MQTTAdapter
	password string
	mu       sync.Mutex
	conn     net.Conn
	reader   *bufio.Reader
	packetID uint16
}

func (s *mqttSession) Descriptor() ThingDescriptor {
	return ThingDescriptor{Model: "mqtt-v3.1.1", Capabilities: s.adapter.Capabilities}
}
func (s *mqttSession) Subscribe(context.Context, string) (<-chan Event, error) {
	return nil, ErrUnsupported
}
func (s *mqttSession) Snapshot(context.Context) (map[string]any, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	return map[string]any{"adapter": "mqtt", "connected": s.conn != nil}, nil
}
func (s *mqttSession) Close() error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.conn != nil {
		err := s.conn.Close()
		s.conn = nil
		return err
	}
	return nil
}

func (s *mqttSession) connectLocked(ctx context.Context) error {
	if s.conn != nil {
		return nil
	}
	u, err := url.Parse(s.adapter.BrokerURL)
	if err != nil {
		return err
	}
	host := u.Host
	if !strings.Contains(host, ":") {
		host += ":1883"
	}
	dialer := &net.Dialer{Timeout: 10 * time.Second}
	var conn net.Conn
	dl := func(network, address string) (net.Conn, error) { return dialer.DialContext(ctx, network, address) }
	switch u.Scheme {
	case "tcp", "mqtt":
		conn, err = dl("tcp", host)
	case "tls", "mqtts":
		conn, err = tls.DialWithDialer(dialer, "tcp", host, &tls.Config{ServerName: u.Hostname(), MinVersion: tls.VersionTLS12})
	case "ws", "wss":
		return errors.New("mqtt: websocket transport is not supported yet; use tcp:// or tls://")
	default:
		return fmt.Errorf("mqtt: unsupported broker scheme %q", u.Scheme)
	}
	if err != nil {
		return err
	}
	clientID := s.adapter.ClientID
	if clientID == "" {
		clientID = "warpmesh-gateway"
	}
	flags := byte(0x02) // clean session
	if s.adapter.Username != "" {
		flags |= 0x80
	}
	if s.adapter.Username != "" && s.password != "" {
		flags |= 0x40
	}
	var payload []byte
	payload = appendMQTTString(payload, clientID)
	if s.adapter.Username != "" {
		payload = appendMQTTString(payload, s.adapter.Username)
	}
	if s.adapter.Username != "" && s.password != "" {
		payload = appendMQTTString(payload, s.password)
	}
	var vh []byte
	vh = appendMQTTString(vh, "MQTT")
	vh = append(vh, 4, flags, 0, 30)
	packet := append([]byte{0x10}, encodeRemaining(len(vh)+len(payload))...)
	packet = append(packet, vh...)
	packet = append(packet, payload...)
	if _, err := conn.Write(packet); err != nil {
		_ = conn.Close()
		return err
	}
	_ = conn.SetReadDeadline(time.Now().Add(10 * time.Second))
	br := bufio.NewReader(conn)
	hdr, err := br.ReadByte()
	if err != nil {
		_ = conn.Close()
		return err
	}
	if hdr != 0x20 {
		_ = conn.Close()
		return fmt.Errorf("mqtt: unexpected CONNACK header 0x%02x", hdr)
	}
	rem, err := readRemaining(br)
	if err != nil {
		_ = conn.Close()
		return err
	}
	ack := make([]byte, rem)
	if _, err := io.ReadFull(br, ack); err != nil {
		_ = conn.Close()
		return err
	}
	if len(ack) < 2 || ack[1] != 0 {
		_ = conn.Close()
		return fmt.Errorf("mqtt: broker refused connection (code %d)", func() int {
			if len(ack) > 1 {
				return int(ack[1])
			}
			return -1
		}())
	}
	_ = conn.SetReadDeadline(time.Time{})
	s.conn = conn
	s.reader = br
	return nil
}

func (s *mqttSession) Invoke(ctx context.Context, capability string, args map[string]any) (map[string]any, error) {
	action, ok := s.adapter.Actions[capability]
	if !ok {
		return nil, ErrUnsupported
	}
	topic := action.Topic
	for k, v := range args {
		topic = strings.ReplaceAll(topic, "{"+k+"}", fmt.Sprint(v))
	}
	if strings.TrimSpace(topic) == "" {
		return nil, errors.New("mqtt: empty publish topic")
	}
	payload := action.PayloadTemplate
	if strings.TrimSpace(payload) == "" || strings.TrimSpace(payload) == "{{args}}" {
		raw, _ := json.Marshal(args)
		payload = string(raw)
	} else {
		for k, v := range args {
			var vs string
			if str, ok := v.(string); ok {
				vs = str
			} else {
				raw, _ := json.Marshal(v)
				vs = string(raw)
			}
			payload = strings.ReplaceAll(payload, "{"+k+"}", vs)
		}
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if err := s.connectLocked(ctx); err != nil {
		return nil, err
	}
	var body []byte
	body = appendMQTTString(body, topic)
	body = append(body, []byte(payload)...)
	header := byte(0x30)
	if action.Retain {
		header |= 0x01
	}
	packet := append([]byte{header}, encodeRemaining(len(body))...)
	packet = append(packet, body...)
	_ = s.conn.SetWriteDeadline(time.Now().Add(10 * time.Second))
	if _, err := s.conn.Write(packet); err != nil {
		_ = s.conn.Close()
		s.conn = nil
		s.reader = nil
		return nil, err
	}
	return map[string]any{"published": true, "topic": topic, "bytes": len(payload), "retain": action.Retain}, nil
}

func appendMQTTString(dst []byte, s string) []byte {
	dst = append(dst, byte(len(s)>>8), byte(len(s)))
	return append(dst, s...)
}

func encodeRemaining(n int) []byte {
	var out []byte
	for {
		b := byte(n % 128)
		n /= 128
		if n > 0 {
			b |= 0x80
		}
		out = append(out, b)
		if n == 0 {
			return out
		}
	}
}

func readRemaining(r *bufio.Reader) (int, error) {
	mult := 1
	value := 0
	for i := 0; i < 4; i++ {
		b, err := r.ReadByte()
		if err != nil {
			return 0, err
		}
		value += int(b&0x7f) * mult
		if b&0x80 == 0 {
			return value, nil
		}
		mult *= 128
	}
	return 0, errors.New("mqtt: malformed remaining length")
}
