package node

import (
	"errors"
	"net/url"
	"os/exec"
	"runtime"
	"strings"

	"github.com/pcc-258/warpmesh/internal/protocol"
)

const maxActionURLBytes = 4096

func validateActionURL(raw string) (string, error) {
	raw = strings.TrimSpace(raw)
	if raw == "" || len(raw) > maxActionURLBytes {
		return "", errors.New("url is empty or too long")
	}
	for _, r := range raw {
		if r < 0x20 || r == 0x7f {
			return "", errors.New("url contains control characters")
		}
	}
	u, err := url.Parse(raw)
	if err != nil {
		return "", errors.New("invalid url")
	}
	if u.Scheme != "http" && u.Scheme != "https" {
		return "", errors.New("only http and https urls are accepted")
	}
	if u.Host == "" {
		return "", errors.New("url host is required")
	}
	return u.String(), nil
}

func launchExternal(target string) error {
	var cmd *exec.Cmd
	switch runtime.GOOS {
	case "darwin":
		cmd = exec.Command("open", target)
	case "windows":
		cmd = exec.Command("rundll32.exe", "url.dll,FileProtocolHandler", target)
	default:
		cmd = exec.Command("xdg-open", target)
	}
	return cmd.Start()
}

func (a *Node) handleBrowserOpen(msg protocol.Message) error {
	target, err := validateActionURL(msg.Data)
	if err != nil {
		return a.send(protocol.Message{Type: protocol.TypeRPCResult, SessionID: msg.SessionID, Service: msg.Type, Error: err.Error()})
	}
	if err := launchExternal(target); err != nil {
		return a.send(protocol.Message{Type: protocol.TypeRPCResult, SessionID: msg.SessionID, Service: msg.Type, Error: err.Error()})
	}
	return a.send(protocol.Message{Type: protocol.TypeRPCResult, SessionID: msg.SessionID, Service: msg.Type, Data: "started"})
}

func (a *Node) handleMediaPlay(msg protocol.Message) error {
	target := strings.TrimSpace(msg.Data)
	if strings.HasPrefix(target, "http://") || strings.HasPrefix(target, "https://") {
		validated, err := validateActionURL(target)
		if err != nil {
			return a.send(protocol.Message{Type: protocol.TypeRPCResult, SessionID: msg.SessionID, Service: msg.Type, Error: err.Error()})
		}
		target = validated
	} else {
		if !a.pathAllowed(target) {
			return a.send(protocol.Message{Type: protocol.TypeRPCResult, SessionID: msg.SessionID, Service: msg.Type, Error: "media path is outside the allowed directories"})
		}
	}
	if err := launchExternal(target); err != nil {
		return a.send(protocol.Message{Type: protocol.TypeRPCResult, SessionID: msg.SessionID, Service: msg.Type, Error: err.Error()})
	}
	return a.send(protocol.Message{Type: protocol.TypeRPCResult, SessionID: msg.SessionID, Service: msg.Type, Data: "started"})
}
