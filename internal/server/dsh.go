package server

import (
	"crypto/rand"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strings"
	"time"

	"github.com/pcc-258/warpmesh/internal/protocol"
)

func (s *Server) handleDshProxy(w http.ResponseWriter, r *http.Request) {
	actor, ok := s.authenticate(r)
	if !ok {
		writeJSON(w, http.StatusUnauthorized, map[string]any{"error": "unauthorized"})
		return
	}
	rest := strings.TrimPrefix(r.URL.Path, "/dsh/")
	parts := strings.SplitN(rest, "/", 2)
	deviceID, err := url.PathUnescape(parts[0])
	if err != nil || deviceID == "" {
		writeJSON(w, http.StatusNotFound, map[string]any{"error": "missing device"})
		return
	}
	if !s.canAccessDevice(actor, deviceID) {
		writeJSON(w, http.StatusForbidden, map[string]any{"error": "device not granted"})
		return
	}
	conn := s.getNode(deviceID)
	if conn == nil {
		writeJSON(w, http.StatusServiceUnavailable, map[string]any{"error": "device offline"})
		return
	}
	upstreamPath := "/"
	if len(parts) == 2 && parts[1] != "" {
		upstreamPath += parts[1]
	}
	body, err := io.ReadAll(io.LimitReader(r.Body, 16<<20))
	if err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "read body"})
		return
	}
	payload, _ := json.Marshal(map[string]any{
		"method":   r.Method,
		"path":     upstreamPath,
		"rawQuery": r.URL.RawQuery,
		"headers":  r.Header,
		"body":     base64.StdEncoding.EncodeToString(body),
	})
	var idBytes [16]byte
	_, _ = rand.Read(idBytes[:])
	id := hex.EncodeToString(idBytes[:])
	wait := make(chan protocol.Message, 1)
	s.dshMu.Lock()
	if s.dshWaiters == nil {
		s.dshWaiters = make(map[string]chan protocol.Message)
	}
	s.dshWaiters[id] = wait
	s.dshMu.Unlock()
	defer func() {
		s.dshMu.Lock()
		delete(s.dshWaiters, id)
		s.dshMu.Unlock()
	}()
	if err := conn.write(protocol.Message{Type: protocol.TypeDshRequest, SessionID: id, Data: protocol.EncodeData(payload)}); err != nil {
		writeJSON(w, http.StatusBadGateway, map[string]any{"error": "send to node failed"})
		return
	}
	select {
	case msg := <-wait:
		raw, err := protocol.DecodeData(msg.Data)
		if err != nil {
			writeJSON(w, http.StatusBadGateway, map[string]any{"error": "invalid node response"})
			return
		}
		var resp struct {
			Status  int                 `json:"status"`
			Headers map[string][]string `json:"headers"`
			Body    string              `json:"body"`
			Error   string              `json:"error"`
		}
		if err := json.Unmarshal(raw, &resp); err != nil {
			writeJSON(w, http.StatusBadGateway, map[string]any{"error": "invalid node response"})
			return
		}
		if resp.Status == 0 {
			resp.Status = http.StatusBadGateway
		}
		for k, vals := range resp.Headers {
			lk := strings.ToLower(k)
			if lk == "content-length" || lk == "transfer-encoding" || lk == "connection" || lk == "content-encoding" ||
				lk == "keep-alive" || lk == "proxy-authenticate" || lk == "proxy-authorization" || lk == "te" || lk == "trailer" || lk == "upgrade" {
				continue
			}
			for _, v := range vals {
				w.Header().Add(k, v)
			}
		}
		w.Header().Set("X-WarpMesh-Proxy", "dsh")
		w.WriteHeader(resp.Status)
		if decoded, derr := base64.StdEncoding.DecodeString(resp.Body); derr == nil {
			_, _ = w.Write(decoded)
		} else if resp.Error != "" {
			_, _ = w.Write([]byte(fmt.Sprintf("DSH proxy error: %s", resp.Error)))
		}
	case <-time.After(25 * time.Second):
		writeJSON(w, http.StatusGatewayTimeout, map[string]any{"error": "DSH proxy timeout"})
	case <-r.Context().Done():
	}
}
