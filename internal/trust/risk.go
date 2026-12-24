package trust

// RiskSignal is one explainable event fed to the risk engine. Signals are
// stored as enums, not free text, so thresholds remain auditable.
type RiskSignal string

const (
	SignalNewDevice            RiskSignal = "new_device"
	SignalIPChange             RiskSignal = "ip_change"
	SignalGeoVelocity          RiskSignal = "geo_velocity"
	SignalFailedAttempts       RiskSignal = "failed_attempts"
	SignalUnusualHour          RiskSignal = "unusual_hour"
	SignalUnusualCapability    RiskSignal = "unusual_capability"
	SignalUnusualThing         RiskSignal = "unusual_thing"
	SignalHighRate             RiskSignal = "high_rate"
	SignalProxyOrVPS           RiskSignal = "proxy_or_vps"
	SignalConcurrentSessions   RiskSignal = "concurrent_sessions"
	SignalTokenReplay          RiskSignal = "token_replay"
	SignalSignatureInvalid     RiskSignal = "signature_invalid"
	SignalRevokedKey           RiskSignal = "revoked_key"
	SignalRemoteDowngrade      RiskSignal = "remote_downgrade"
	SignalDeviceNotWhitelisted RiskSignal = "device_not_whitelisted"
	SignalRecoveryUsed         RiskSignal = "recovery_used"
)

var signalWeight = map[RiskSignal]int{
	SignalNewDevice: 25, SignalIPChange: 12, SignalGeoVelocity: 35, SignalFailedAttempts: 8,
	SignalUnusualHour: 8, SignalUnusualCapability: 18, SignalUnusualThing: 12, SignalHighRate: 18,
	SignalProxyOrVPS: 15, SignalConcurrentSessions: 10, SignalRecoveryUsed: 20,
}

var hardDenySignals = map[RiskSignal]bool{
	SignalTokenReplay: true, SignalSignatureInvalid: true, SignalRevokedKey: true,
	SignalRemoteDowngrade: true, SignalDeviceNotWhitelisted: true,
}

type RiskInput struct {
	Signals        []RiskSignal
	FailedAttempts int
}

type RiskResult struct {
	Score    int          `json:"score"`
	HardDeny bool         `json:"hardDeny"`
	Reasons  []RiskSignal `json:"reasons,omitempty"`
}

// ScoreRisk turns signals into a 0..100 score. It is intentionally transparent;
// the server can replace/augment weights later without changing callers.
func ScoreRisk(in RiskInput) RiskResult {
	res := RiskResult{}
	seen := map[RiskSignal]bool{}
	for _, sig := range in.Signals {
		if seen[sig] {
			continue
		}
		seen[sig] = true
		if hardDenySignals[sig] {
			res.HardDeny = true
			res.Reasons = append(res.Reasons, sig)
			continue
		}
		if w := signalWeight[sig]; w > 0 {
			res.Score += w
			res.Reasons = append(res.Reasons, sig)
		}
	}
	if in.FailedAttempts > 0 {
		res.Score += min(in.FailedAttempts, 10) * 3
	}
	if res.Score > 100 {
		res.Score = 100
	}
	return res
}
