package server

import (
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"io"
	"net/http"
	"strconv"
	"strings"
	"time"

	"github.com/pcc-258/warpmesh/internal/things"
	"github.com/pcc-258/warpmesh/internal/trust"
)

const (
	deviceHeader    = "X-WarpMesh-Device"
	timestampHeader = "X-WarpMesh-Timestamp"
	nonceHeader     = "X-WarpMesh-Nonce"
	signatureHeader = "X-WarpMesh-Signature"
)

// consumeDeviceNonce records a single-use nonce for the replay window.
func (s *Server) consumeDeviceNonce(nonce string, now time.Time) bool {
	if nonce == "" || len(nonce) > 128 {
		return false
	}
	s.deviceNonceMu.Lock()
	defer s.deviceNonceMu.Unlock()
	if s.deviceNonces == nil {
		s.deviceNonces = map[string]time.Time{}
	}
	for k, exp := range s.deviceNonces {
		if now.After(exp) {
			delete(s.deviceNonces, k)
		}
	}
	if _, used := s.deviceNonces[nonce]; used {
		return false
	}
	s.deviceNonces[nonce] = now.Add(3 * time.Minute)
	return true
}

// verifyControlRequest enforces the trusted-device signature required outside
// dev profile. Headers are verified over method, path, body hash, timestamp and
// nonce; the body is not trusted until this returns successfully.
func (s *Server) verifyControlRequest(r *http.Request, body []byte, settings trust.Settings) (*trust.ControlDevice, int, error) {
	if settings.Profile == trust.ProfileDev {
		return nil, 0, nil
	}
	deviceID := strings.TrimSpace(r.Header.Get(deviceHeader))
	if deviceID == "" {
		return nil, http.StatusUnauthorized, errors.New("device signature required")
	}
	ts, err := strconv.ParseInt(strings.TrimSpace(r.Header.Get(timestampHeader)), 10, 64)
	if err != nil {
		return nil, http.StatusUnauthorized, errors.New("invalid device timestamp")
	}
	now := time.Now()
	if delta := now.Sub(time.Unix(ts, 0)); delta > 2*time.Minute || delta < -2*time.Minute {
		return nil, http.StatusUnauthorized, errors.New("device timestamp outside allowed window")
	}
	nonce := strings.TrimSpace(r.Header.Get(nonceHeader))
	if !s.consumeDeviceNonce(nonce, now) {
		return nil, http.StatusUnauthorized, errors.New("device nonce missing or replayed")
	}
	rawSig, err := base64.StdEncoding.DecodeString(strings.TrimSpace(r.Header.Get(signatureHeader)))
	if err != nil {
		return nil, http.StatusUnauthorized, errors.New("invalid signature encoding")
	}

	s.securityDevicesMu.Lock()
	s.ensureControlDevicesLocked()
	dev, ok := s.controlDevices[deviceID]
	s.securityDevicesMu.Unlock()
	if !ok {
		return &trust.ControlDevice{ID: deviceID}, http.StatusForbidden, errors.New("unknown control device")
	}
	if dev.Status == trust.DeviceRevoked {
		return &dev, http.StatusForbidden, errors.New("control device revoked")
	}
	pubHex := strings.TrimSpace(dev.PublicKey)
	var pub ed25519.PublicKey
	if b, derr := hex.DecodeString(pubHex); derr == nil && len(b) == ed25519.PublicKeySize {
		pub = ed25519.PublicKey(b)
	} else if b, derr := base64.StdEncoding.DecodeString(pubHex); derr == nil && len(b) == ed25519.PublicKeySize {
		pub = ed25519.PublicKey(b)
	} else {
		return &dev, http.StatusUnauthorized, errors.New("control device public key invalid")
	}
	sum := sha256.Sum256(body)
	canonical := r.Method + "\n" + r.URL.Path + "\n" + hex.EncodeToString(sum[:]) + "\n" + strconv.FormatInt(ts, 10) + "\n" + nonce
	if !ed25519.Verify(pub, []byte(canonical), rawSig) {
		return &dev, http.StatusUnauthorized, errors.New("device signature verification failed")
	}
	return &dev, 0, nil
}

// evaluateControlAction applies trust.Evaluator to a Thing capability call.
// It returns an HTTP status and explainable reasons when the call is blocked.
type deviceRiskState struct {
	seen   map[string]bool
	lastIP string
	times  []time.Time
}

// observeRisk turns request behaviour into explainable risk signals and a score.
func (s *Server) observeRisk(dev *trust.ControlDevice, capability, ip string, now time.Time) (int, []string, bool) {
	if dev == nil {
		return 0, nil, false
	}
	s.riskMu.Lock()
	if s.deviceRisk == nil {
		s.deviceRisk = map[string]*deviceRiskState{}
	}
	st := s.deviceRisk[dev.ID]
	if st == nil {
		st = &deviceRiskState{seen: map[string]bool{}}
		s.deviceRisk[dev.ID] = st
	}
	var signals []trust.RiskSignal
	if !st.seen[capability] {
		signals = append(signals, trust.SignalUnusualCapability)
		st.seen[capability] = true
	}
	if st.lastIP != "" && st.lastIP != ip {
		signals = append(signals, trust.SignalIPChange)
	}
	st.lastIP = ip
	st.times = append(st.times, now)
	cut := now.Add(-time.Minute)
	kept := st.times[:0]
	for _, t := range st.times {
		if t.After(cut) {
			kept = append(kept, t)
		}
	}
	st.times = kept
	if len(st.times) > 60 {
		signals = append(signals, trust.SignalHighRate)
	}
	s.riskMu.Unlock()
	res := trust.ScoreRisk(trust.RiskInput{Signals: signals})
	names := make([]string, 0, len(res.Reasons))
	for _, r := range res.Reasons {
		names = append(names, string(r))
	}
	return res.Score, names, res.HardDeny
}

func (s *Server) evaluateControlAction(dev *trust.ControlDevice, actor, capability string, risk things.Risk, settings trust.Settings, argsHash string, ticket *trust.StepUpTicket, now time.Time, riskScore int) (int, []string, error) {
	if settings.Profile == trust.ProfileDev {
		return 0, nil, nil
	}
	action := trust.ActionSafe
	switch risk {
	case things.RiskConfirm:
		action = trust.ActionConfirm
	case things.RiskSensitive:
		action = trust.ActionSensitive
	}
	var sess trust.Session
	if dev != nil {
		sess = trust.Session{ID: "device:" + dev.ID, Principal: actor, DeviceID: dev.ID, Assurance: trust.AssuranceDeviceBound, Control: true, IssuedAt: now, ExpiresAt: now.Add(time.Duration(settings.ControlSessionTTLSeconds) * time.Second)}
	}
	dec := trust.NewEvaluator(settings).Evaluate(now, sess, dev, action, capability, argsHash, ticket, riskScore)
	if !dec.Allow {
		reasons := append([]string{}, dec.Reasons...)
		if len(dec.Need) > 0 {
			reasons = append(reasons, "need="+strings.Join(dec.Need, ","))
		}
		return http.StatusForbidden, reasons, errors.New("control action requires stronger verification")
	}
	return 0, nil, nil
}

func readAllLimit(r *http.Request, max int64) ([]byte, error) {
	return io.ReadAll(io.LimitReader(r.Body, max))
}
