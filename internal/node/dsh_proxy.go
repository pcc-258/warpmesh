package node

import (
	"bytes"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"strings"
	"time"

	"github.com/pcc-258/warpmesh/internal/protocol"
)

type dshProxyRequest struct {
	Method   string              `json:"method"`
	Path     string              `json:"path"`
	RawQuery string              `json:"rawQuery"`
	Headers  map[string][]string `json:"headers"`
	Body     string              `json:"body"`
}

type dshProxyResponse struct {
	Status  int                 `json:"status"`
	Headers map[string][]string `json:"headers"`
	Body    string              `json:"body"`
	Error   string              `json:"error,omitempty"`
}

func (a *Node) handleDshRequest(msg protocol.Message) {
	reply := func(resp dshProxyResponse) {
		raw, _ := json.Marshal(resp)
		_ = a.send(protocol.Message{Type: protocol.TypeDshResponse, SessionID: msg.SessionID, Data: protocol.EncodeData(raw)})
	}
	if a.cfg.DshPort <= 0 {
		reply(dshProxyResponse{Status: http.StatusBadGateway, Error: "DSH proxy is not configured on this node"})
		return
	}
	raw, err := protocol.DecodeData(msg.Data)
	if err != nil {
		reply(dshProxyResponse{Status: http.StatusBadRequest, Error: "invalid proxy request"})
		return
	}
	var req dshProxyRequest
	if err := json.Unmarshal(raw, &req); err != nil {
		reply(dshProxyResponse{Status: http.StatusBadRequest, Error: "invalid proxy request"})
		return
	}
	if req.Method == "" {
		req.Method = http.MethodGet
	}
	if !strings.HasPrefix(req.Path, "/") {
		req.Path = "/" + req.Path
	}
	target := fmt.Sprintf("http://127.0.0.1:%d%s", a.cfg.DshPort, req.Path)
	if req.RawQuery != "" {
		target += "?" + req.RawQuery
	}
	bodyBytes, _ := base64.StdEncoding.DecodeString(req.Body)
	httpReq, err := http.NewRequest(req.Method, target, bytes.NewReader(bodyBytes))
	if err != nil {
		reply(dshProxyResponse{Status: http.StatusBadRequest, Error: err.Error()})
		return
	}
	for k, vals := range req.Headers {
		lk := strings.ToLower(k)
		if lk == "host" || lk == "connection" || lk == "content-length" || lk == "accept-encoding" {
			continue
		}
		for _, v := range vals {
			httpReq.Header.Add(k, v)
		}
	}
	client := &http.Client{Timeout: 20 * time.Second, CheckRedirect: func(_ *http.Request, _ []*http.Request) error { return http.ErrUseLastResponse }}
	resp, err := client.Do(httpReq)
	if err != nil {
		reply(dshProxyResponse{Status: http.StatusBadGateway, Error: "DSH upstream: " + err.Error()})
		return
	}
	defer func() { _ = resp.Body.Close() }()
	respBody, err := io.ReadAll(io.LimitReader(resp.Body, 16<<20))
	if err != nil {
		reply(dshProxyResponse{Status: http.StatusBadGateway, Error: err.Error()})
		return
	}
	reply(dshProxyResponse{Status: resp.StatusCode, Headers: resp.Header, Body: base64.StdEncoding.EncodeToString(respBody)})
}
