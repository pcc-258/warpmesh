package server

import (
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/gorilla/websocket"

	"github.com/pcc-258/warpmesh/internal/protocol"
)

func TestScreenMediaSignallingRelay(t *testing.T) {
	srv, err := NewServer(Config{AdminToken: "admin-token", DataDir: t.TempDir()})
	if err != nil {
		t.Fatal(err)
	}
	defer func() { _ = srv.Close() }()
	ts := httptest.NewServer(srv.Handler())
	defer ts.Close()
	baseWS := "ws" + strings.TrimPrefix(ts.URL, "http")

	key := newTestKey(t, srv)
	nodeWS, _, err := websocket.DefaultDialer.Dial(baseWS+"/ws/node?token="+key.Token, nil)
	if err != nil {
		t.Fatal(err)
	}
	defer func() { _ = nodeWS.Close() }()
	if err := nodeWS.WriteJSON(protocol.Message{Type: protocol.TypeHello, DeviceID: key.DeviceID, Name: "screen box", OS: "darwin", Arch: "arm64"}); err != nil {
		t.Fatal(err)
	}
	waitForNode(t, srv, key.DeviceID)

	clientWS, _, err := websocket.DefaultDialer.Dial(baseWS+"/ws/screen-media?token=admin-token&device="+key.DeviceID, nil)
	if err != nil {
		t.Fatal(err)
	}
	defer func() { _ = clientWS.Close() }()

	if err := clientWS.WriteJSON(protocol.Message{Type: protocol.TypeScreenMediaOffer, Data: "b2ZmZXI="}); err != nil {
		t.Fatal(err)
	}
	offer := readNodeMessage(t, nodeWS)
	if offer.Type != protocol.TypeScreenMediaOffer || offer.SessionID == "" {
		t.Fatalf("unexpected screen-media offer: %+v", offer)
	}
	if err := nodeWS.WriteJSON(protocol.Message{Type: protocol.TypeScreenMediaAnswer, SessionID: offer.SessionID, Data: "YW5zd2Vy"}); err != nil {
		t.Fatal(err)
	}
	var answer protocol.Message
	if err := clientWS.ReadJSON(&answer); err != nil {
		t.Fatal(err)
	}
	if answer.Type != protocol.TypeScreenMediaAnswer || answer.Data != "YW5zd2Vy" {
		t.Fatalf("unexpected screen-media answer: %+v", answer)
	}
	if err := nodeWS.WriteJSON(protocol.Message{Type: protocol.TypeScreenMediaICE, SessionID: offer.SessionID, Data: "Y2FuZA=="}); err != nil {
		t.Fatal(err)
	}
	var ice protocol.Message
	if err := clientWS.ReadJSON(&ice); err != nil {
		t.Fatal(err)
	}
	if ice.Type != protocol.TypeScreenMediaICE || ice.Data != "Y2FuZA==" {
		t.Fatalf("unexpected screen-media candidate: %+v", ice)
	}

	if err := clientWS.WriteJSON(protocol.Message{Type: protocol.TypeInputPointer, X: 0.5, Y: 0.25, DisplayID: "d1"}); err != nil {
		t.Fatal(err)
	}
	input := readNodeMessage(t, nodeWS)
	if input.Type != protocol.TypeInputPointer || input.SessionID != offer.SessionID || input.DisplayID != "d1" || input.X != 0.5 {
		t.Fatalf("unexpected screen-media input: %+v", input)
	}
}
