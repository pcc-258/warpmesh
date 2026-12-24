package trust

import (
	"testing"
	"time"
)

func TestDevProfileAllowsLegacyDebug(t *testing.T) {
	ev := NewEvaluator(DefaultSettings(ProfileDev))
	now := time.Now()
	d := ev.Evaluate(now, Session{}, nil, ActionSensitive, "lock.unlock", "hash", nil, 99)
	if !d.Allow {
		t.Fatalf("dev profile must allow debug: %+v", d)
	}
}

func TestHardenedRequiresWhitelistBiometricAndQuestions(t *testing.T) {
	ev := NewEvaluator(DefaultSettings(ProfileHardened))
	now := time.Now()
	s := Session{ID: "s1", DeviceID: "d1", Assurance: AssuranceDeviceBound, Control: true, IssuedAt: now, ExpiresAt: now.Add(time.Hour)}
	untrusted := ev.Evaluate(now, s, &ControlDevice{ID: "d1", Status: DevicePending}, ActionConfirm, "lock.lock", "h", nil, 10)
	if untrusted.Allow {
		t.Fatal("pending device must be denied")
	}
	dev := &ControlDevice{ID: "d1", Status: DeviceTrusted, PublicKey: "pk", Scopes: []string{"owner-control", "approver"}}
	need := ev.Evaluate(now, s, dev, ActionConfirm, "lock.lock", "h", nil, 10)
	if need.Allow || len(need.Need) == 0 {
		t.Fatalf("expected step-up requirement: %+v", need)
	}
	ticket := &StepUpTicket{ID: "t1", SessionID: "s1", DeviceID: "d1", Method: StepUpBiometric, Capability: "lock.lock", ArgsHash: "h", IssuedAt: now, ExpiresAt: now.Add(2 * time.Minute)}
	ok := ev.Evaluate(now, s, dev, ActionConfirm, "lock.lock", "h", ticket, 10)
	if !ok.Allow {
		t.Fatalf("fresh biometric ticket should pass: %+v", ok)
	}
	badHash := ev.Evaluate(now, s, dev, ActionConfirm, "lock.lock", "different", ticket, 10)
	if badHash.Allow {
		t.Fatal("ticket must be bound to args hash")
	}
	high := ev.Evaluate(now, s, dev, ActionSensitive, "lock.unlock", "h", ticket, 45)
	if high.Allow {
		t.Fatalf("elevated risk sensitive action must need questions: %+v", high)
	}
}

func TestRiskScoreAndHardDeny(t *testing.T) {
	r := ScoreRisk(RiskInput{Signals: []RiskSignal{SignalNewDevice, SignalGeoVelocity, SignalProxyOrVPS, SignalFailedAttempts}, FailedAttempts: 3})
	if r.Score <= 30 || r.HardDeny {
		t.Fatalf("unexpected risk: %+v", r)
	}
	r2 := ScoreRisk(RiskInput{Signals: []RiskSignal{SignalTokenReplay}})
	if !r2.HardDeny {
		t.Fatal("token replay must hard deny")
	}
}

func TestProfileDowngradeRatchet(t *testing.T) {
	if err := CanChangeProfile(ProfileDev, ProfileHardened, false); err != nil {
		t.Fatalf("upgrade from dev should work: %v", err)
	}
	if err := CanChangeProfile(ProfileHardened, ProfileDev, false); err == nil {
		t.Fatal("remote downgrade from hardened must fail")
	}
	if err := CanChangeProfile(ProfileHardened, ProfileDev, true); err != nil {
		t.Fatalf("local break-glass downgrade should work: %v", err)
	}
	if err := CanChangeProfile(ProfileBalanced, ProfileDev, false); err == nil {
		t.Fatal("balanced remote downgrade must fail")
	}
}
