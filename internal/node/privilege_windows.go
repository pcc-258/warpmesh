//go:build windows

package node

// Windows elevation is per-process; a non-elevated node inherits the normal
// user's token. We report false here and the server still shows RunAs/Home.
func isPrivileged() bool { return false }
