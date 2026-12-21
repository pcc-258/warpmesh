package node

import (
	"context"
	"crypto/tls"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"net/http"
	"net/url"
	"strings"
	"time"

	"github.com/pion/webrtc/v4"

	"github.com/pcc-258/warpmesh/internal/protocol"
)

// refreshRTCConfig pulls short-lived ICE/TURN credentials from the control
// plane. Existing values stay in place when the server has no RTC endpoint or
// is temporarily unreachable, so an already-working session is not disrupted.
func (a *Node) refreshRTCConfig() {
	base, err := httpBaseURL(a.cfg.ServerURL)
	if err != nil || base == "" {
		return
	}
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	endpoint := strings.TrimRight(base, "/") + "/api/node-rtc-config?device=" + url.QueryEscape(a.cfg.DeviceID)
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, endpoint, nil)
	if err != nil {
		return
	}
	req.Header.Set("Authorization", "Bearer "+a.cfg.Token)
	client := &http.Client{Timeout: 5 * time.Second}
	if a.cfg.Insecure {
		client.Transport = &http.Transport{TLSClientConfig: &tls.Config{InsecureSkipVerify: true}}
	}
	resp, err := client.Do(req)
	if err != nil {
		return
	}
	defer func() { _ = resp.Body.Close() }()
	if resp.StatusCode != http.StatusOK {
		return
	}
	raw, err := io.ReadAll(io.LimitReader(resp.Body, 64*1024))
	if err != nil {
		return
	}
	var cfg protocol.RTCConfig
	if err := json.Unmarshal(raw, &cfg); err != nil {
		log.Printf("[node] rtc config decode: %v", err)
		return
	}
	servers := make([]webrtc.ICEServer, 0, len(cfg.ICEServers))
	for _, entry := range cfg.ICEServers {
		if len(entry.URLs) == 0 {
			continue
		}
		server := webrtc.ICEServer{URLs: append([]string(nil), entry.URLs...)}
		if entry.Username != "" {
			server.Username = entry.Username
			server.Credential = entry.Credential
		}
		servers = append(servers, server)
	}
	a.rtcMu.Lock()
	a.rtcConfig = servers
	a.rtcMu.Unlock()
}

func httpBaseURL(serverURL string) (string, error) {
	u, err := url.Parse(serverURL)
	if err != nil {
		return "", err
	}
	switch u.Scheme {
	case "wss":
		u.Scheme = "https"
	case "ws":
		u.Scheme = "http"
	case "https", "http":
	default:
		return "", fmt.Errorf("unsupported scheme %q", u.Scheme)
	}
	if u.Host == "" {
		return "", fmt.Errorf("missing host")
	}
	return u.Scheme + "://" + u.Host, nil
}
