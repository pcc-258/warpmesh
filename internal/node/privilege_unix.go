//go:build !windows

package node

import "os"

func isPrivileged() bool { return os.Geteuid() == 0 }
