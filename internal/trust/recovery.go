package trust

import (
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/base32"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"strings"
	"time"
)

// RecoveryCode is a single-use offline recovery factor. Only a salted SHA-256
// hash is persisted; the plaintext code is shown once at generation time.
// High-entropy random codes do not need a slow password KDF; still, these are
// for recovery only and never replace biometric device approval.
type RecoveryCode struct {
	ID        string     `json:"id"`
	Salt      string     `json:"salt"`
	Hash      string     `json:"hash"`
	CreatedAt time.Time  `json:"createdAt"`
	UsedAt    *time.Time `json:"usedAt,omitempty"`
}

type RecoveryFile struct {
	Codes []RecoveryCode `json:"codes"`
}

func GenerateRecoveryCodes(count int) ([]string, []RecoveryCode, error) {
	if count < 1 || count > 50 {
		return nil, nil, errors.New("count must be 1..50")
	}
	plain := make([]string, 0, count)
	stored := make([]RecoveryCode, 0, count)
	for i := 0; i < count; i++ {
		var raw [15]byte
		if _, err := rand.Read(raw[:]); err != nil {
			return nil, nil, err
		}
		enc := base32.StdEncoding.WithPadding(base32.NoPadding).EncodeToString(raw[:])
		code := enc[0:4] + "-" + enc[4:8] + "-" + enc[8:12]
		plain = append(plain, code)
		var salt [16]byte
		if _, err := rand.Read(salt[:]); err != nil {
			return nil, nil, err
		}
		sum := recoveryHash(code, salt[:])
		stored = append(stored, RecoveryCode{ID: fmt.Sprintf("rc-%d-%d", time.Now().UnixNano(), i), Salt: hex.EncodeToString(salt[:]), Hash: hex.EncodeToString(sum), CreatedAt: time.Now().UTC()})
	}
	return plain, stored, nil
}

func normalizeRecoveryCode(code string) string {
	code = strings.ToUpper(strings.TrimSpace(code))
	code = strings.ReplaceAll(code, "-", "")
	code = strings.ReplaceAll(code, " ", "")
	return code
}

func recoveryHash(code string, salt []byte) []byte {
	norm := normalizeRecoveryCode(code)
	h := sha256.New()
	h.Write(salt)
	h.Write([]byte("warpmesh-recovery-v1:"))
	h.Write([]byte(norm))
	return h.Sum(nil)
}

func VerifyRecoveryCode(code string, rc RecoveryCode) bool {
	salt, err := hex.DecodeString(rc.Salt)
	if err != nil {
		return false
	}
	want, err := hex.DecodeString(rc.Hash)
	if err != nil {
		return false
	}
	return subtle.ConstantTimeCompare(recoveryHash(code, salt), want) == 1
}

func LoadRecoveryFile(path string) (*RecoveryFile, error) {
	rf := &RecoveryFile{}
	raw, err := os.ReadFile(path)
	if err != nil {
		if os.IsNotExist(err) {
			return rf, nil
		}
		return nil, err
	}
	if len(raw) == 0 {
		return rf, nil
	}
	if err := json.Unmarshal(raw, rf); err != nil {
		return nil, err
	}
	return rf, nil
}

func SaveRecoveryFile(path string, rf *RecoveryFile) error {
	raw, err := json.MarshalIndent(rf, "", "  ")
	if err != nil {
		return err
	}
	if err := os.WriteFile(path, raw, 0o600); err != nil {
		return err
	}
	return os.Chmod(path, 0o600)
}

// RedeemRecoveryCode burns one matching unused code.
func (rf *RecoveryFile) Redeem(code string) (bool, error) {
	for i := range rf.Codes {
		if rf.Codes[i].UsedAt != nil {
			continue
		}
		if VerifyRecoveryCode(code, rf.Codes[i]) {
			now := time.Now().UTC()
			rf.Codes[i].UsedAt = &now
			return true, nil
		}
	}
	return false, errors.New("recovery code not found or already used")
}

func (rf *RecoveryFile) UnusedCount() int {
	n := 0
	for _, c := range rf.Codes {
		if c.UsedAt == nil {
			n++
		}
	}
	return n
}
