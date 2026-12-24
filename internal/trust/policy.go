// Package trust implements the configurable security tiers for WarpMesh:
// device-bound control grants, step-up biometric/security-question checks and
// an explainable risk score. Development mode can disable enforcement; once a
// stricter profile is active, downgrades require local break-glass access.
package trust

import (
	"errors"
	"fmt"
	"time"
)

type Profile string

const (
	ProfileDev      Profile = "dev"      // current development default: password login, no enforcement
	ProfileBalanced Profile = "balanced" // device-bound sessions + step-up for sensitive actions
	ProfileHardened Profile = "hardened" // whitelist enforced + fresh biometric + questions on risk + short sessions
)

type WhitelistMode string

const (
	WhitelistOff     WhitelistMode = "off"
	WhitelistMonitor WhitelistMode = "monitor"
	WhitelistEnforce WhitelistMode = "enforce"
)

type ActionClass int

const (
	ActionSafe ActionClass = iota
	ActionConfirm
	ActionSensitive
)

type Settings struct {
	Profile                   Profile       `json:"profile"`
	ControlWhitelist          WhitelistMode `json:"controlWhitelist"`
	RequirePasskey            bool          `json:"requirePasskey"`
	RequireDeviceBoundSession bool          `json:"requireDeviceBoundSession"`
	StepUpConfirm             bool          `json:"stepUpConfirm"`
	StepUpSensitive           bool          `json:"stepUpSensitive"`
	StepUpMaxAgeSeconds       int           `json:"stepUpMaxAgeSeconds"`
	QuestionsForHighRisk      bool          `json:"questionsForHighRisk"`
	QuestionCount             int           `json:"questionCount"`
	RiskExtraThreshold        int           `json:"riskExtraThreshold"`
	RiskDenyThreshold         int           `json:"riskDenyThreshold"`
	ControlSessionTTLSeconds  int           `json:"controlSessionTTLSeconds"`
	DeviceCoolingSeconds      int           `json:"deviceCoolingSeconds"`
	RecoveryCodes             int           `json:"recoveryCodes"`
	AllowRemoteDowngrade      bool          `json:"allowRemoteDowngrade"`
}

func DefaultSettings(profile Profile) Settings {
	switch profile {
	case ProfileHardened:
		return Settings{Profile: ProfileHardened, ControlWhitelist: WhitelistEnforce, RequirePasskey: true, RequireDeviceBoundSession: true,
			StepUpConfirm: true, StepUpSensitive: true, StepUpMaxAgeSeconds: 120, QuestionsForHighRisk: true, QuestionCount: 2,
			RiskExtraThreshold: 35, RiskDenyThreshold: 75, ControlSessionTTLSeconds: 900, DeviceCoolingSeconds: 86400, RecoveryCodes: 10}
	case ProfileBalanced:
		return Settings{Profile: ProfileBalanced, ControlWhitelist: WhitelistMonitor, RequirePasskey: false, RequireDeviceBoundSession: true,
			StepUpConfirm: true, StepUpSensitive: true, StepUpMaxAgeSeconds: 300, QuestionsForHighRisk: true, QuestionCount: 2,
			RiskExtraThreshold: 40, RiskDenyThreshold: 80, ControlSessionTTLSeconds: 3600, DeviceCoolingSeconds: 3600, RecoveryCodes: 10}
	default:
		return Settings{Profile: ProfileDev, ControlWhitelist: WhitelistOff, RiskExtraThreshold: 100, RiskDenyThreshold: 101,
			StepUpMaxAgeSeconds: 0, ControlSessionTTLSeconds: 0, RecoveryCodes: 10, AllowRemoteDowngrade: true}
	}
}

func (s Settings) Validate() error {
	switch s.Profile {
	case ProfileDev, ProfileBalanced, ProfileHardened:
	default:
		return fmt.Errorf("unknown security profile %q", s.Profile)
	}
	switch s.ControlWhitelist {
	case WhitelistOff, WhitelistMonitor, WhitelistEnforce:
	default:
		return fmt.Errorf("invalid whitelist mode %q", s.ControlWhitelist)
	}
	if s.StepUpMaxAgeSeconds < 5 || s.StepUpMaxAgeSeconds > 3600 {
		return errors.New("stepUpMaxAgeSeconds must be 5..3600")
	}
	if s.QuestionCount < 1 || s.QuestionCount > 5 {
		return errors.New("questionCount must be 1..5")
	}
	if s.RiskExtraThreshold < 1 || s.RiskDenyThreshold <= s.RiskExtraThreshold {
		return errors.New("risk thresholds invalid")
	}
	return nil
}

// SafeSettings returns the effective settings with bounds applied.
func SafeSettings(s Settings) Settings {
	if s.Profile == "" {
		s.Profile = ProfileDev
	}
	if s.StepUpMaxAgeSeconds <= 0 {
		s.StepUpMaxAgeSeconds = 120
	}
	if s.QuestionCount <= 0 {
		s.QuestionCount = 2
	}
	if s.ControlSessionTTLSeconds <= 0 {
		s.ControlSessionTTLSeconds = 900
	}
	if s.RiskExtraThreshold <= 0 {
		s.RiskExtraThreshold = 35
	}
	if s.RiskDenyThreshold <= s.RiskExtraThreshold {
		s.RiskDenyThreshold = s.RiskExtraThreshold + 40
	}
	return s
}

// CanChangeProfile enforces a monotonic safety ratchet: a stricter profile may
// be enabled from an authenticated session, but lowering a hardened/balanced
// profile is only allowed through local break-glass access (or explicit opt-in
// in dev). This prevents a stolen web session from simply disabling security.
func CanChangeProfile(current, next Profile, viaLocal bool) error {
	if current == next {
		return nil
	}
	if viaLocal {
		return nil
	}
	if current == ProfileDev {
		return nil
	}
	if next == ProfileDev || current == ProfileHardened {
		return fmt.Errorf("downgrade %s -> %s requires local break-glass access", current, next)
	}
	// balanced -> hardened is a hardening move.
	return nil
}

type DeviceStatus string

const (
	DevicePending DeviceStatus = "pending"
	DeviceTrusted DeviceStatus = "trusted"
	DeviceRevoked DeviceStatus = "revoked"
)

// ControlDevice is a whitelisted phone/laptop credential. PublicKey is a
// hardware-backed signing key (Secure Enclave / Android Keystore); the server
// never sees the private half. Attestation is optional but recommended.
type ControlDevice struct {
	ID           string       `json:"id"`
	Name         string       `json:"name"`
	Platform     string       `json:"platform"`
	PublicKey    string       `json:"publicKey"`
	Status       DeviceStatus `json:"status"`
	Scopes       []string     `json:"scopes,omitempty"` // owner-control, approver, read-only
	Attested     bool         `json:"attested"`
	EnrolledBy   string       `json:"enrolledBy,omitempty"`
	EnrolledAt   time.Time    `json:"enrolledAt"`
	CoolingUntil time.Time    `json:"coolingUntil,omitempty"`
	RevokedAt    *time.Time   `json:"revokedAt,omitempty"`
	LastSeen     time.Time    `json:"lastSeen,omitempty"`
}

func (d ControlDevice) Trusted(now time.Time, cooling bool) bool {
	if d.Status != DeviceTrusted || d.PublicKey == "" {
		return false
	}
	if cooling && now.Before(d.CoolingUntil) {
		return false
	}
	return true
}

func (d ControlDevice) HasScope(scope string) bool {
	for _, s := range d.Scopes {
		if s == scope || s == "*" {
			return true
		}
	}
	return false
}

type Assurance int

const (
	AssuranceAnonymous Assurance = iota
	AssurancePassword
	AssuranceDeviceBound // passkey / signed device session
	AssuranceFreshStepUp // biometric or questions just verified
)

type Session struct {
	ID         string    `json:"id"`
	Principal  string    `json:"principal"`
	DeviceID   string    `json:"deviceId,omitempty"`
	Assurance  Assurance `json:"assurance"`
	Control    bool      `json:"control"`
	IssuedAt   time.Time `json:"issuedAt"`
	ExpiresAt  time.Time `json:"expiresAt"`
	LastStepUp time.Time `json:"lastStepUp,omitempty"`
}

type StepUpMethod string

const (
	StepUpBiometric StepUpMethod = "biometric"
	StepUpQuestions StepUpMethod = "security_questions"
	StepUpRecovery  StepUpMethod = "recovery_code"
)

// StepUpTicket is issued only after the device-local biometric prompt or the
// security-question verifier succeeds. It is bound to the exact action hash.
type StepUpTicket struct {
	ID              string       `json:"id"`
	SessionID       string       `json:"sessionId"`
	DeviceID        string       `json:"deviceId"`
	Method          StepUpMethod `json:"method"`
	Capability      string       `json:"capability"`
	ArgsHash        string       `json:"argsHash"`
	IssuedAt        time.Time    `json:"issuedAt"`
	ExpiresAt       time.Time    `json:"expiresAt"`
	Used            bool         `json:"used"`
	QuestionsPassed bool         `json:"questionsPassed,omitempty"`
}

type Decision struct {
	Allow   bool     `json:"allow"`
	Reasons []string `json:"reasons,omitempty"`
	Need    []string `json:"need,omitempty"` // biometric, security_questions, trusted_device, reauth
}

// Evaluator composes settings, device trust, action risk and the risk score.
// It is deliberately deterministic so decisions are explainable and testable.
type Evaluator struct {
	Settings Settings
}

func NewEvaluator(s Settings) Evaluator { return Evaluator{Settings: SafeSettings(s)} }

func (e Evaluator) Evaluate(now time.Time, s Session, d *ControlDevice, action ActionClass, capability, argsHash string, ticket *StepUpTicket, riskScore int) Decision {
	if e.Settings.Profile == ProfileDev {
		return Decision{Allow: true, Reasons: []string{"dev profile: enforcement disabled"}}
	}
	var dec Decision
	deny := func(format string, args ...any) Decision {
		dec.Allow = false
		dec.Reasons = append(dec.Reasons, fmt.Sprintf(format, args...))
		return dec
	}
	if riskScore >= e.Settings.RiskDenyThreshold {
		return deny("risk score %d exceeds deny threshold %d", riskScore, e.Settings.RiskDenyThreshold)
	}
	if s.ExpiresAt.Before(now) {
		return deny("session expired")
	}
	if e.Settings.RequireDeviceBoundSession && s.Assurance < AssuranceDeviceBound {
		dec.Need = append(dec.Need, "reauth")
		dec.Reasons = append(dec.Reasons, "session is not device-bound")
	}
	if e.Settings.ControlWhitelist == WhitelistEnforce {
		if d == nil || !d.Trusted(now, e.Settings.DeviceCoolingSeconds > 0) {
			return deny("device is not on the control whitelist")
		}
		if !d.HasScope("owner-control") {
			return deny("device lacks owner-control scope")
		}
	}
	if s.Control && e.Settings.ControlSessionTTLSeconds > 0 {
		if now.Sub(s.IssuedAt) > time.Duration(e.Settings.ControlSessionTTLSeconds)*time.Second {
			return deny("control grant expired")
		}
	}
	needsBiometric := (action == ActionConfirm && e.Settings.StepUpConfirm) || (action == ActionSensitive && e.Settings.StepUpSensitive)
	validTicket := ticket != nil && !ticket.Used && ticket.SessionID == s.ID && ticket.DeviceID == s.DeviceID &&
		ticket.Capability == capability && ticket.ArgsHash == argsHash && now.Before(ticket.ExpiresAt) &&
		now.Sub(ticket.IssuedAt) <= time.Duration(e.Settings.StepUpMaxAgeSeconds)*time.Second
	if needsBiometric && (!validTicket || ticket.Method != StepUpBiometric) {
		dec.Need = append(dec.Need, "biometric")
		dec.Reasons = append(dec.Reasons, "fresh device biometric confirmation required")
	}
	if action == ActionSensitive && e.Settings.QuestionsForHighRisk && riskScore >= e.Settings.RiskExtraThreshold {
		if ticket == nil || !ticket.QuestionsPassed {
			dec.Need = append(dec.Need, "security_questions")
			dec.Reasons = append(dec.Reasons, "elevated risk requires security questions")
		}
	}
	if action == ActionSensitive && e.Settings.ControlWhitelist == WhitelistEnforce && (d == nil || !d.HasScope("approver")) {
		dec.Need = append(dec.Need, "trusted_device")
		dec.Reasons = append(dec.Reasons, "sensitive action must be approved from a whitelisted approver device")
	}
	dec.Allow = len(dec.Need) == 0
	return dec
}
