package node

import (
	"fmt"
	"os/exec"
	"strings"
)

// keychainSecretStore keeps adapter secrets in the macOS login keychain, not in
// the central registry, node data directory or logs. Other platforms fall back
// to the in-memory store until a platform vault implementation is wired.
type keychainSecretStore struct{ service string }

func (s keychainSecretStore) Put(ref, value string) error {
	cmd := exec.Command("/usr/bin/security", "add-generic-password", "-U", "-s", s.service, "-a", ref, "-w", value)
	if out, err := cmd.CombinedOutput(); err != nil {
		return fmt.Errorf("keychain put %s: %w: %s", ref, err, strings.TrimSpace(string(out)))
	}
	return nil
}

func (s keychainSecretStore) Get(ref string) (string, error) {
	cmd := exec.Command("/usr/bin/security", "find-generic-password", "-s", s.service, "-a", ref, "-w")
	out, err := cmd.Output()
	if err != nil {
		return "", fmt.Errorf("keychain get %s: %w", ref, err)
	}
	return strings.TrimSpace(string(out)), nil
}

func (s keychainSecretStore) Delete(ref string) error {
	cmd := exec.Command("/usr/bin/security", "delete-generic-password", "-s", s.service, "-a", ref)
	if out, err := cmd.CombinedOutput(); err != nil {
		return fmt.Errorf("keychain delete %s: %w: %s", ref, err, strings.TrimSpace(string(out)))
	}
	return nil
}
