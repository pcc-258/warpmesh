package node

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/ecdh"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"errors"

	"github.com/pcc-258/warpmesh/internal/protocol"
)

// App-layer payload encryption for relayed terminal/agent/screen sessions.
// A client generates an ephemeral X25519 key per WebSocket session, derives
// the AES-256-GCM key from X25519(client ephemeral, node static agreement key)
// and sends its ephemeral public key in e2eePub. The relay only sees ciphertext
// envelopes, nonces and public keys. Plaintext messages from older clients are
// still accepted for backward compatibility.
func hkdfSHA256(secret, salt, info []byte, length int) []byte {
	extract := hmac.New(sha256.New, salt)
	extract.Write(secret)
	prk := extract.Sum(nil)
	var out, prev []byte
	var counter byte = 1
	for len(out) < length {
		mac := hmac.New(sha256.New, prk)
		mac.Write(prev)
		mac.Write(info)
		mac.Write([]byte{counter})
		prev = mac.Sum(nil)
		out = append(out, prev...)
		counter++
	}
	return out[:length]
}

func (a *Node) deriveSessionKey(sessionID, peerPubB64 string) ([]byte, error) {
	if sessionID == "" || peerPubB64 == "" {
		return nil, errors.New("missing e2ee session or public key")
	}
	privRaw, err := base64.StdEncoding.DecodeString(a.identity.AgreementPrivateKey)
	if err != nil || len(privRaw) != 32 {
		return nil, errors.New("node e2ee key unavailable")
	}
	peerRaw, err := base64.StdEncoding.DecodeString(peerPubB64)
	if err != nil || len(peerRaw) != 32 {
		return nil, errors.New("invalid client e2ee public key")
	}
	curve := ecdh.X25519()
	priv, err := curve.NewPrivateKey(privRaw)
	if err != nil {
		return nil, err
	}
	peer, err := curve.NewPublicKey(peerRaw)
	if err != nil {
		return nil, err
	}
	shared, err := priv.ECDH(peer)
	if err != nil {
		return nil, err
	}
	key := hkdfSHA256(shared, []byte("warpmesh-e2ee-v1"), []byte("warpmesh-payload-aes256gcm"), 32)
	a.e2eeMu.Lock()
	a.e2eeKeys[sessionID] = key
	a.e2eeMu.Unlock()
	return key, nil
}

func (a *Node) e2eeSessionKey(sessionID string) []byte {
	a.e2eeMu.Lock()
	defer a.e2eeMu.Unlock()
	return append([]byte(nil), a.e2eeKeys[sessionID]...)
}

func (a *Node) e2eeRemember(sessionID string, msg protocol.Message) []byte {
	if msg.E2EEPub != "" {
		if key, err := a.deriveSessionKey(sessionID, msg.E2EEPub); err == nil {
			return key
		}
	}
	return a.e2eeSessionKey(sessionID)
}

func (a *Node) e2eeDecrypt(msg *protocol.Message) ([]byte, error) {
	if !msg.Encrypted {
		return protocol.DecodeData(msg.Data)
	}
	key := a.e2eeRemember(msg.SessionID, *msg)
	if len(key) != 32 {
		return nil, errors.New("e2ee key unavailable")
	}
	raw, err := base64.StdEncoding.DecodeString(msg.Data)
	if err != nil || len(raw) < 12+16 {
		return nil, errors.New("invalid e2ee envelope")
	}
	block, err := aes.NewCipher(key)
	if err != nil {
		return nil, err
	}
	gcm, err := cipher.NewGCM(block)
	if err != nil {
		return nil, err
	}
	plain, err := gcm.Open(nil, raw[:12], raw[12:], nil)
	if err != nil {
		return nil, errors.New("e2ee authentication failed")
	}
	return plain, nil
}

// e2eeEncrypt returns a base64(nonce||ciphertext+tag) envelope and the node's
// static agreement public key when a session key exists.
func (a *Node) e2eeEncrypt(sessionID string, plaintext []byte) (string, string, bool) {
	key := a.e2eeSessionKey(sessionID)
	if len(key) != 32 || a.identity.AgreementPublicKey == "" {
		return "", "", false
	}
	block, err := aes.NewCipher(key)
	if err != nil {
		return "", "", false
	}
	gcm, err := cipher.NewGCM(block)
	if err != nil {
		return "", "", false
	}
	nonce := make([]byte, gcm.NonceSize())
	if _, err := rand.Read(nonce); err != nil {
		return "", "", false
	}
	sealed := gcm.Seal(nonce, nonce, plaintext, nil)
	return base64.StdEncoding.EncodeToString(sealed), a.identity.AgreementPublicKey, true
}

func (a *Node) e2eeForget(sessionID string) {
	a.e2eeMu.Lock()
	delete(a.e2eeKeys, sessionID)
	a.e2eeMu.Unlock()
}
