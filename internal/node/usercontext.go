package node

import (
	"os"
	"os/user"
)

// currentUserContext describes the OS account that launched this node. All
// terminal, agent and file operations run as this account and inherit its
// filesystem and process permissions; we never elevate or switch accounts.
func currentUserContext() (runAs, home string, privileged bool) {
	if u, err := user.Current(); err == nil {
		runAs = u.Username
		home = u.HomeDir
	}
	if v := os.Getenv("USER"); v != "" && v != "root" && runAs == "" {
		runAs = v
	}
	if v := os.Getenv("USERNAME"); v != "" && runAs == "" {
		runAs = v
	}
	if h, err := os.UserHomeDir(); err == nil && h != "" {
		home = h
	}
	return runAs, home, isPrivileged()
}
