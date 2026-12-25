package things

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/gorilla/websocket"
)

func TestMatterAdapterMatterServer(t *testing.T) {
	up := websocket.Upgrader{CheckOrigin: func(*http.Request) bool { return true }}
	var gotCommand map[string]any
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		c, err := up.Upgrade(w, r, nil)
		if err != nil {
			return
		}
		defer func() { _ = c.Close() }()
		for {
			_, data, err := c.ReadMessage()
			if err != nil {
				return
			}
			var msg struct {
				MessageID string         `json:"message_id"`
				Command   string         `json:"command"`
				Args      map[string]any `json:"args"`
			}
			_ = json.Unmarshal(data, &msg)
			var result any = map[string]any{}
			switch msg.Command {
			case "start_listening", "get_nodes":
				result = []map[string]any{{"node_id": 7, "name": "Front Lock"}}
			case "get_node":
				result = map[string]any{"node_id": 7, "name": "Front Lock", "state": map[string]any{"locked": true}}
			case "device_command":
				gotCommand = msg.Args
				result = map[string]any{"status": "sent"}
			}
			_ = c.WriteJSON(map[string]any{"message_id": msg.MessageID, "result": result})
		}
	}))
	defer srv.Close()
	url := "ws" + strings.TrimPrefix(srv.URL, "http")
	adapter := MatterAdapter{ServerURL: url}
	loc, _, err := adapter.Pair(context.Background(), PairRequest{})
	if err != nil {
		t.Fatal(err)
	}
	sess, err := adapter.Open(context.Background(), loc, "matter-1")
	if err != nil {
		t.Fatal(err)
	}
	defer func() { _ = sess.Close() }()
	out, err := sess.Invoke(context.Background(), "matter.nodes", nil)
	if err != nil {
		t.Fatal(err)
	}
	if nodes, ok := out["nodes"].([]any); !ok || len(nodes) != 1 {
		t.Fatalf("nodes=%v", out)
	}
	out, err = sess.Invoke(context.Background(), "matter.node_state", map[string]any{"node_id": float64(7)})
	if err != nil || out["node"] == nil {
		t.Fatalf("state=%v err=%v", out, err)
	}
	_, err = sess.Invoke(context.Background(), "matter.command", map[string]any{"node_id": float64(7), "endpoint_id": float64(1), "cluster_id": float64(6), "command_name": "LockDoor", "payload": map[string]any{"PINCode": "1234"}})
	if err != nil {
		t.Fatal(err)
	}
	if gotCommand["command_name"] != "LockDoor" || gotCommand["node_id"] != float64(7) {
		t.Fatalf("command=%v", gotCommand)
	}
	if _, err := sess.Invoke(context.Background(), "matter.command", map[string]any{"node_id": float64(7)}); err == nil {
		t.Fatal("missing args accepted")
	}
	if _, err := sess.Invoke(context.Background(), "matter.nope", nil); err != ErrUnsupported {
		t.Fatalf("unsupported err=%v", err)
	}
}
