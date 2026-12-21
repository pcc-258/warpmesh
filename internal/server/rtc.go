package server

import (
	"crypto/hmac"
	"crypto/sha1" //nolint:gosec // coturn REST auth is defined over HMAC-SHA1.
	"encoding/base64"
	"net/http"
	"strings"
	"time"

	"github.com/pcc-258/warpmesh/internal/protocol"
)

const defaultTURNTTL = 10 * time.Minute

// handleRTCConfig returns ICE servers for an authenticated operator session.
// TURN credentials are minted for a short TTL and bound to the requested
// device when supplied.
func (s *Server) handleRTCConfig(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeJSON(w, http.StatusMethodNotAllowed, map[string]any{"error": "method not allowed"})
		return
	}
	actor, ok := s.authenticate(r)
	if !ok {
		writeJSON(w, http.StatusUnauthorized, map[string]any{"error": "unauthorized"})
		return
	}
	identity := actor
	if deviceID := strings.TrimSpace(r.URL.Query().Get("device")); deviceID != "" {
		if !s.canAccessDevice(actor, deviceID) {
			writeJSON(w, http.StatusForbidden, map[string]any{"error": "device not granted"})
			return
		}
		identity = deviceID
	}
	writeJSON(w, http.StatusOK, s.rtcConfigFor(identity, time.Now()))
}

// handleNodeRTCConfig returns ICE servers to a node authenticated with its
// device token. It is intentionally separate from the browser endpoint so a
// node never receives an operator session credential and vice versa.
func (s *Server) handleNodeRTCConfig(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeJSON(w, http.StatusMethodNotAllowed, map[string]any{"error": "method not allowed"})
		return
	}
	deviceID := strings.TrimSpace(r.URL.Query().Get("device"))
	if deviceID == "" {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "missing device"})
		return
	}
	if !s.authorizeNode(deviceID, bearerToken(r)) {
		writeJSON(w, http.StatusUnauthorized, map[string]any{"error": "invalid device credential"})
		return
	}
	writeJSON(w, http.StatusOK, s.rtcConfigFor(deviceID, time.Now()))
}

// rtcConfigFor builds the WebRTC ICE configuration. TURN credentials follow
// the coturn REST convention: username is "<expiryUnix>:<identity>" and the
// password is base64(HMAC-SHA1(secret, username)).
func (s *Server) rtcConfigFor(identity string, now time.Time) protocol.RTCConfig {
	cfg := protocol.RTCConfig{ICEServers: make([]protocol.ICEServer, 0, 2)}
	if len(s.cfg.STUNURLs) > 0 {
		cfg.ICEServers = append(cfg.ICEServers, protocol.ICEServer{URLs: append([]string(nil), s.cfg.STUNURLs...)})
	}
	ttl := s.cfg.TURNTTL
	if ttl <= 0 {
		ttl = defaultTURNTTL
	}
	if len(s.cfg.TURNURLs) > 0 {
		entry := protocol.ICEServer{URLs: append([]string(nil), s.cfg.TURNURLs...)}
		if s.cfg.TURNSecret != "" {
			user := turnUsername(identity, now.Add(ttl))
			entry.Username = user
			entry.Credential = turnCredential(s.cfg.TURNSecret, user)
		}
		cfg.ICEServers = append(cfg.ICEServers, entry)
	}
	cfg.TTL = int(ttl.Seconds())
	return cfg
}

func turnUsername(identity string, expiry time.Time) string {
	identity = strings.Map(func(r rune) rune {
		switch {
		case r >= 'a' && r <= 'z', r >= 'A' && r <= 'Z', r >= '0' && r <= '9', r == '-', r == '_', r == '.':
			return r
		default:
			return '_'
		}
	}, identity)
	if identity == "" {
		identity = "device"
	}
	return strconvFormatInt(expiry.Unix()) + ":" + identity
}

func turnCredential(secret, username string) string {
	mac := hmac.New(sha1.New, []byte(secret))
	_, _ = mac.Write([]byte(username))
	return base64.StdEncoding.EncodeToString(mac.Sum(nil))
}

// strconvFormatInt keeps rtc.go free of a strconv import only for one call.
func strconvFormatInt(v int64) string {
	if v == 0 {
		return "0"
	}
	neg := v < 0
	if neg {
		v = -v
	}
	var buf [20]byte
	i := len(buf)
	for v > 0 {
		i--
		buf[i] = byte('0' + v%10)
		v /= 10
	}
	if neg {
		i--
		buf[i] = '-'
	}
	return string(buf[i:])
}
