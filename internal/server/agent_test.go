package server

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/gorilla/websocket"

	"github.com/pcc-258/warpmesh/internal/protocol"
)

func TestAgentWebSocketRelay(t *testing.T) {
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
	if err := nodeWS.WriteJSON(protocol.Message{Type: protocol.TypeHello, DeviceID: key.DeviceID, Name: "agent box", OS: "linux", Arch: "amd64"}); err != nil {
		t.Fatal(err)
	}
	waitForNode(t, srv, key.DeviceID)

	clientWS, _, err := websocket.DefaultDialer.Dial(baseWS+"/ws/agent?token=admin-token&device="+key.DeviceID, nil)
	if err != nil {
		t.Fatal(err)
	}
	defer func() { _ = clientWS.Close() }()

	if err := clientWS.WriteJSON(protocol.Message{Type: protocol.TypeAgentList}); err != nil {
		t.Fatal(err)
	}
	listReq := readNodeMessage(t, nodeWS)
	if listReq.Type != protocol.TypeAgentList || listReq.SessionID == "" {
		t.Fatalf("unexpected agent list request: %+v", listReq)
	}
	if err := nodeWS.WriteJSON(protocol.Message{
		Type:      protocol.TypeAgentListResult,
		SessionID: listReq.SessionID,
		Agents:    []protocol.AgentInfo{{ID: "shell", Name: "Shell", Kind: "pty", Available: true}},
	}); err != nil {
		t.Fatal(err)
	}
	var listResult protocol.Message
	if err := clientWS.ReadJSON(&listResult); err != nil {
		t.Fatal(err)
	}
	if listResult.Type != protocol.TypeAgentListResult || len(listResult.Agents) != 1 || listResult.Agents[0].ID != "shell" {
		t.Fatalf("unexpected agent list result: %+v", listResult)
	}

	if err := clientWS.WriteJSON(protocol.Message{Type: protocol.TypeAgentStart, AgentID: "shell", Cols: 100, Rows: 30}); err != nil {
		t.Fatal(err)
	}
	start := readNodeMessage(t, nodeWS)
	if start.Type != protocol.TypeAgentStart || start.SessionID != listReq.SessionID || start.AgentID != "shell" || start.Cols != 100 {
		t.Fatalf("unexpected agent start: %+v", start)
	}
	if err := nodeWS.WriteJSON(protocol.Message{
		Type:      protocol.TypeAgentOutput,
		SessionID: start.SessionID,
		AgentID:   "shell",
		Seq:       1,
		Data:      protocol.EncodeData([]byte("ready\n")),
	}); err != nil {
		t.Fatal(err)
	}
	var output protocol.Message
	if err := clientWS.ReadJSON(&output); err != nil {
		t.Fatal(err)
	}
	raw, _ := protocol.DecodeData(output.Data)
	if output.Type != protocol.TypeAgentOutput || string(raw) != "ready\n" || output.AgentID != "shell" {
		t.Fatalf("unexpected agent output: %+v raw=%q", output, raw)
	}

	if err := clientWS.WriteJSON(protocol.Message{Type: protocol.TypeAgentInput, Data: "ls\n"}); err != nil {
		t.Fatal(err)
	}
	input := readNodeMessage(t, nodeWS)
	if input.Type != protocol.TypeAgentInput || input.SessionID != start.SessionID || input.Data != "ls\n" {
		t.Fatalf("unexpected agent input: %+v", input)
	}
}

func TestBrowserWebSocketEchoesTicketSubprotocol(t *testing.T) {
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
	if err := nodeWS.WriteJSON(protocol.Message{Type: protocol.TypeHello, DeviceID: key.DeviceID, Name: "subprotocol box", OS: "linux", Arch: "amd64"}); err != nil {
		t.Fatal(err)
	}
	waitForNode(t, srv, key.DeviceID)

	req, _ := http.NewRequest(http.MethodPost, ts.URL+"/api/ws-ticket?device="+key.DeviceID+"&kind=agent", nil)
	req.Header.Set("Authorization", "Bearer admin-token")
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer func() { _ = resp.Body.Close() }()
	var issued struct {
		Ticket   string `json:"ticket"`
		Protocol string `json:"protocol"`
	}
	if err := json.NewDecoder(resp.Body).Decode(&issued); err != nil {
		t.Fatal(err)
	}
	ws, _, err := websocket.DefaultDialer.Dial(baseWS+"/ws/agent?device="+key.DeviceID, http.Header{"Sec-WebSocket-Protocol": []string{issued.Protocol}})
	if err != nil {
		t.Fatal(err)
	}
	defer func() { _ = ws.Close() }()
	if got := ws.Subprotocol(); got != issued.Protocol {
		t.Fatalf("selected subprotocol = %q, want %q", got, issued.Protocol)
	}
}
