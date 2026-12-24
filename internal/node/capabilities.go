package node

import (
	"fmt"
	"net"
	"runtime"
	"time"

	"github.com/pcc-258/warpmesh/internal/protocol"
)

func (a *Node) capabilities() *protocol.DeviceCapabilities {
	runAs, home, privileged := currentUserContext()
	c := &protocol.DeviceCapabilities{
		RunAs:           runAs,
		Home:            home,
		Privileged:      privileged,
		DeviceKey:       a.identity.PublicKey,
		Fingerprint:     a.identity.Fingerprint,
		E2EEKey:         a.identity.AgreementPublicKey,
		E2EEFingerprint: a.identity.E2EEFingerprint(),
		Terminal:        true,
		Files:           true,
		Agents:          len(a.cfg.Agents) > 0,
		Browser:         true,
		Media:           true,
		DshWeb:          a.cfg.DshPort > 0,
		ThingsGateway:   a.things != nil,
		ScreenMedia:     a.cfg.ScreenMedia && (a.cfg.CaptureHelper != "" || a.captureHelperPath() != ""),
		ScreenMediaHint: screenMediaHint(a.cfg.ScreenMedia, a.cfg.CaptureHelper),
	}
	if len(a.cfg.Agents) > 0 {
		c.AgentsHint = fmt.Sprintf("%d agent adapters configured", len(a.cfg.Agents))
	}
	conn, err := net.DialTimeout("tcp", fmt.Sprintf("127.0.0.1:%d", a.cfg.VNCPort), 500*time.Millisecond)
	if err == nil {
		_ = conn.Close()
		c.Desktop = true
		c.DesktopHint = "VNC service is reachable. Screen access still depends on the desktop session and system permissions."
		return c
	}
	switch runtime.GOOS {
	case "darwin":
		c.DesktopHint = "Enable Screen Sharing in System Settings > General > Sharing, then check screen access permissions."
	case "windows":
		c.DesktopHint = "Install and start TightVNC Server. Allow local connections to the configured VNC port."
	default:
		c.DesktopHint = "Start x11vnc in your X11 session, or use the WarpMesh desktop container for a virtual desktop. Wayland may need an X11 session."
	}
	return c
}

func screenMediaHint(enabled bool, helper string) string {
	if !enabled || helper == "" {
		return "Native screen media is disabled; enable -screen-media and configure -capture-helper."
	}
	return "Native screen media is enabled; clients can request frames and send input over /ws/screen-media."
}
