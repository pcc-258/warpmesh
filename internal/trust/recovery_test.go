package trust

import (
	"path/filepath"
	"testing"
)

func TestRecoveryCodesSingleUse(t *testing.T) {
	plain, stored, err := GenerateRecoveryCodes(3)
	if err != nil {
		t.Fatal(err)
	}
	if len(plain) != 3 || len(stored) != 3 {
		t.Fatalf("count mismatch")
	}
	if !VerifyRecoveryCode(plain[0], stored[0]) {
		t.Fatal("valid code rejected")
	}
	if VerifyRecoveryCode("AAAA-BBBB-CCCC", stored[0]) {
		t.Fatal("wrong code accepted")
	}
	rf := &RecoveryFile{Codes: stored}
	path := filepath.Join(t.TempDir(), "recovery_codes.json")
	if err := SaveRecoveryFile(path, rf); err != nil {
		t.Fatal(err)
	}
	loaded, err := LoadRecoveryFile(path)
	if err != nil {
		t.Fatal(err)
	}
	ok, err := loaded.Redeem(plain[1])
	if err != nil || !ok {
		t.Fatalf("redeem failed: %v", err)
	}
	if ok, _ := loaded.Redeem(plain[1]); ok {
		t.Fatal("reused code accepted")
	}
	if loaded.UnusedCount() != 2 {
		t.Fatalf("unused=%d", loaded.UnusedCount())
	}
}
