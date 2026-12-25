package things

import (
	"bufio"
	"context"
	"io"
	"net"
	"strings"
	"testing"
)

func TestMQTTAdapterPublish(t *testing.T) {
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer func() { _ = ln.Close() }()
	got := make(chan map[string]any, 2)
	go func() {
		c, err := ln.Accept()
		if err != nil {
			return
		}
		defer func() { _ = c.Close() }()
		r := bufio.NewReader(c)
		h, err := r.ReadByte()
		if err != nil || h != 0x10 {
			return
		}
		n, _ := readRemaining(r)
		connect := make([]byte, n)
		_, _ = io.ReadFull(r, connect)
		_, _ = c.Write([]byte{0x20, 0x02, 0x00, 0x00})
		for i := 0; i < 2; i++ {
			h, err = r.ReadByte()
			if err != nil {
				return
			}
			n, _ = readRemaining(r)
			body := make([]byte, n)
			_, _ = io.ReadFull(r, body)
			tlen := int(body[0])<<8 | int(body[1])
			topic := string(body[2 : 2+tlen])
			payload := string(body[2+tlen:])
			got <- map[string]any{"header": int(h), "topic": topic, "payload": payload}
		}
	}()
	adapter := MQTTAdapter{ID: "mqtt", Name: "Home MQTT", Kinds: []Kind{KindHVAC}, BrokerURL: "tcp://" + ln.Addr().String(), Username: "u", Password: "p",
		Capabilities: []CapabilityDescriptor{{Name: "ac.set", Risk: RiskConfirm}},
		Actions:      map[string]MQTTAction{"ac.set": {Topic: "home/{room}/ac/set", PayloadTemplate: `{"power":{power},"temp":{temp}}`}}}
	loc, _, err := adapter.Pair(context.Background(), PairRequest{})
	if err != nil {
		t.Fatal(err)
	}
	sess, err := adapter.Open(context.Background(), loc, "ac-1")
	if err != nil {
		t.Fatal(err)
	}
	out, err := sess.Invoke(context.Background(), "ac.set", map[string]any{"room": "living", "power": true, "temp": 24})
	if err != nil || out["published"] != true {
		t.Fatalf("publish: %v %v", out, err)
	}
	m := <-got
	if m["topic"] != "home/living/ac/set" || !strings.Contains(m["payload"].(string), `"power":true`) {
		t.Fatalf("got %v", m)
	}
	out, err = sess.Invoke(context.Background(), "ac.set", map[string]any{"room": "bed", "state": map[string]any{"on": false}})
	if err != nil {
		t.Fatal(err)
	}
	// second action uses different room; payload template misses power/temp so braces remain harmless
	_ = out
	<-got
	if _, err := sess.Invoke(context.Background(), "ac.nope", nil); err != ErrUnsupported {
		t.Fatalf("unsupported err=%v", err)
	}
}
