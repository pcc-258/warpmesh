package server

import (
	"errors"
	"sort"
	"strings"
)

// Fine-grained device capabilities assigned through User.Grants.
const (
	CapDeviceView = "device.view"
	CapTerminal   = "terminal"
	CapAgent      = "agent"
	CapDesktop    = "desktop"
	CapFiles      = "files"
	CapBrowser    = "browser"
	CapMedia      = "media"
	CapAll        = "*"
)

var allCapabilities = []string{
	CapDeviceView, CapTerminal, CapAgent, CapDesktop,
	CapFiles, CapBrowser, CapMedia,
}

// DeviceGrant assigns capabilities on one device (or "*" for every device).
type DeviceGrant struct {
	DeviceID     string   `json:"deviceId"`
	Capabilities []string `json:"capabilities"`
}

// AllCapabilities returns a copy of the capability catalog for API discovery.
func AllCapabilities() []string {
	return append([]string(nil), allCapabilities...)
}

func validCapability(capability string) bool {
	if capability == CapAll {
		return true
	}
	for _, candidate := range allCapabilities {
		if candidate == capability {
			return true
		}
	}
	return false
}

func normalizeCapabilities(capabilities []string) ([]string, error) {
	seen := make(map[string]bool, len(capabilities))
	out := make([]string, 0, len(capabilities))
	for _, raw := range capabilities {
		capability := strings.TrimSpace(raw)
		if capability == "" {
			continue
		}
		if !validCapability(capability) {
			return nil, errors.New("unknown capability: " + capability)
		}
		if seen[capability] {
			continue
		}
		seen[capability] = true
		out = append(out, capability)
	}
	sort.Strings(out)
	if out == nil {
		out = []string{}
	}
	return out, nil
}

// normalizeGrants validates and canonicalizes grants. It keeps an explicit
// empty grant so an administrator can deny access to a device while retaining
// a legacy deviceIds entry.
func normalizeGrants(grants []DeviceGrant) ([]DeviceGrant, error) {
	merged := make(map[string]map[string]bool)
	order := make([]string, 0)
	for _, grant := range grants {
		deviceID := strings.TrimSpace(grant.DeviceID)
		if deviceID == "" {
			return nil, errors.New("grant deviceId is required")
		}
		caps, err := normalizeCapabilities(grant.Capabilities)
		if err != nil {
			return nil, err
		}
		if _, exists := merged[deviceID]; !exists {
			merged[deviceID] = make(map[string]bool)
			order = append(order, deviceID)
		}
		for _, capability := range caps {
			merged[deviceID][capability] = true
		}
	}
	sort.Strings(order)
	out := make([]DeviceGrant, 0, len(order))
	for _, deviceID := range order {
		caps := make([]string, 0, len(merged[deviceID]))
		for capability := range merged[deviceID] {
			caps = append(caps, capability)
		}
		sort.Strings(caps)
		out = append(out, DeviceGrant{DeviceID: deviceID, Capabilities: caps})
	}
	if out == nil {
		out = []DeviceGrant{}
	}
	return out, nil
}

// HasCapability reports whether the user may perform capability on deviceID.
// Grants are authoritative; the derived DeviceIDs list is display metadata
// only and never grants access by itself.
func (u User) HasCapability(deviceID, capability string) bool {
	if u.Role == "admin" {
		return true
	}
	for _, grant := range u.Grants {
		if grant.DeviceID != deviceID && grant.DeviceID != "*" {
			continue
		}
		for _, granted := range grant.Capabilities {
			if granted == CapAll || granted == capability {
				return true
			}
		}
	}
	return false
}

// HasAnyAccess reports whether the user can see or use the device at all.
func (u User) HasAnyAccess(deviceID string) bool {
	if u.Role == "admin" {
		return true
	}
	for _, grant := range u.Grants {
		if grant.DeviceID != deviceID && grant.DeviceID != "*" {
			continue
		}
		if len(grant.Capabilities) > 0 {
			return true
		}
	}
	return false
}

func (u User) CapabilitySet(deviceID string) []string {
	out := make([]string, 0, len(allCapabilities))
	for _, capability := range allCapabilities {
		if u.HasCapability(deviceID, capability) {
			out = append(out, capability)
		}
	}
	return out
}
