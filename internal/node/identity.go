package node

import (
	"crypto/ecdh"
	"crypto/ed25519"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
)

// DeviceIdentity is the node's long-lived pairing key. The private half never
// leaves the node's data directory; the fingerprint can be compared out of
// band to confirm the node before trusting it for app-layer encryption.
type DeviceIdentity struct {
	PublicKey           string `json:"publicKey"`
	PrivateKey          string `json:"privateKey"`
	Fingerprint         string `json:"fingerprint"`
	AgreementPublicKey  string `json:"agreementPublicKey,omitempty"`
	AgreementPrivateKey string `json:"agreementPrivateKey,omitempty"`
}

func loadOrCreateDeviceIdentity(dataDir string) (DeviceIdentity, error) {
	if strings.TrimSpace(dataDir) == "" {
		return generateDeviceIdentity()
	}
	path := filepath.Join(dataDir, "device-identity.json")
	if raw, err := os.ReadFile(path); err == nil {
		var id DeviceIdentity
		if json.Unmarshal(raw, &id) == nil && id.PublicKey != "" && id.PrivateKey != "" {
			changed := false
			if id.Fingerprint == "" {
				pub, _ := base64.RawStdEncoding.DecodeString(id.PublicKey)
				id.Fingerprint = identityFingerprint(pub)
				changed = true
			}
			if id.AgreementPublicKey == "" || id.AgreementPrivateKey == "" {
				if err := fillAgreementKey(&id); err != nil {
					return DeviceIdentity{}, err
				}
				changed = true
			}
			if changed {
				if raw, err := json.MarshalIndent(id, "", "  "); err == nil {
					_ = os.WriteFile(path, raw, 0o600)
				}
			}
			return id, nil
		}
	}
	id, err := generateDeviceIdentity()
	if err != nil {
		return DeviceIdentity{}, err
	}
	raw, _ := json.MarshalIndent(id, "", "  ")
	if err := os.MkdirAll(dataDir, 0o700); err != nil {
		return DeviceIdentity{}, err
	}
	if err := os.WriteFile(path, raw, 0o600); err != nil {
		return DeviceIdentity{}, err
	}
	return id, nil
}

func generateDeviceIdentity() (DeviceIdentity, error) {
	pub, priv, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		return DeviceIdentity{}, err
	}
	id := DeviceIdentity{
		PublicKey:   base64.RawStdEncoding.EncodeToString(pub),
		PrivateKey:  base64.RawStdEncoding.EncodeToString(priv),
		Fingerprint: identityFingerprint(pub),
	}
	if err := fillAgreementKey(&id); err != nil {
		return DeviceIdentity{}, err
	}
	return id, nil
}

func fillAgreementKey(id *DeviceIdentity) error {
	priv, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		return err
	}
	id.AgreementPrivateKey = base64.StdEncoding.EncodeToString(priv.Bytes())
	id.AgreementPublicKey = base64.StdEncoding.EncodeToString(priv.PublicKey().Bytes())
	return nil
}

func identityFingerprint(pub []byte) string {
	sum := sha256.Sum256(pub)
	hexed := strings.ToUpper(hex.EncodeToString(sum[:16]))
	// 8 groups of 4 characters, e.g. 3F2A-9C11-...
	var b strings.Builder
	for i := 0; i < len(hexed); i += 4 {
		if i > 0 {
			b.WriteByte('-')
		}
		b.WriteString(hexed[i : i+4])
	}
	return b.String()
}
