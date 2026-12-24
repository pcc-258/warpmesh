package main

import (
	"flag"
	"fmt"
	"os"
	"path/filepath"
	"time"

	"github.com/pcc-258/warpmesh/internal/trust"
)

// runSecurityCLI implements local-only operator commands. They manipulate the
// server's persisted settings directly and must be run on the server host with
// filesystem/root access; no HTTP API exposes these operations.
func runSecurityCLI(args []string) {
	if len(args) == 0 {
		fmt.Fprintln(os.Stderr, "usage: warpmesh-server security <break-glass|generate-recovery|redeem-recovery> --data-dir <dir>")
		os.Exit(2)
	}
	switch args[0] {
	case "break-glass":
		fs := flag.NewFlagSet("break-glass", flag.ExitOnError)
		dataDir := fs.String("data-dir", "/opt/warpmesh/data", "server data directory")
		reason := fs.String("reason", "", "reason recorded in output")
		_ = fs.Parse(args[1:])
		dir := *dataDir
		settings := trust.DefaultSettings(trust.ProfileDev)
		raw, _ := jsonMarshalIndent(settings)
		if err := os.MkdirAll(dir, 0o700); err != nil {
			fmt.Fprintln(os.Stderr, err)
			os.Exit(1)
		}
		if err := os.WriteFile(filepath.Join(dir, "security.json"), raw, 0o600); err != nil {
			fmt.Fprintln(os.Stderr, err)
			os.Exit(1)
		}
		revoked := revokeAllDevices(filepath.Join(dir, "control_devices.json"))
		fmt.Printf("local break-glass applied: profile=dev revoked_devices=%d reason=%q; restart warpmesh.service to drop active sessions\n", revoked, *reason)
	case "generate-recovery":
		fs := flag.NewFlagSet("generate-recovery", flag.ExitOnError)
		dataDir := fs.String("data-dir", "/opt/warpmesh/data", "server data directory")
		count := fs.Int("count", 10, "number of codes")
		_ = fs.Parse(args[1:])
		plain, stored, err := trust.GenerateRecoveryCodes(*count)
		if err != nil {
			fmt.Fprintln(os.Stderr, err)
			os.Exit(1)
		}
		path := filepath.Join(*dataDir, "recovery_codes.json")
		if err := os.MkdirAll(*dataDir, 0o700); err != nil {
			fmt.Fprintln(os.Stderr, err)
			os.Exit(1)
		}
		if err := trust.SaveRecoveryFile(path, &trust.RecoveryFile{Codes: stored}); err != nil {
			fmt.Fprintln(os.Stderr, err)
			os.Exit(1)
		}
		fmt.Println("recovery codes (shown once; store offline):")
		for _, c := range plain {
			fmt.Println(" ", c)
		}
	case "redeem-recovery":
		fs := flag.NewFlagSet("redeem-recovery", flag.ExitOnError)
		dataDir := fs.String("data-dir", "/opt/warpmesh/data", "server data directory")
		code := fs.String("code", "", "recovery code")
		_ = fs.Parse(args[1:])
		if *code == "" {
			fmt.Fprintln(os.Stderr, "--code is required")
			os.Exit(2)
		}
		path := filepath.Join(*dataDir, "recovery_codes.json")
		rf, err := trust.LoadRecoveryFile(path)
		if err != nil {
			fmt.Fprintln(os.Stderr, err)
			os.Exit(1)
		}
		ok, err := rf.Redeem(*code)
		if err != nil || !ok {
			fmt.Fprintln(os.Stderr, err)
			os.Exit(1)
		}
		if err := trust.SaveRecoveryFile(path, rf); err != nil {
			fmt.Fprintln(os.Stderr, err)
			os.Exit(1)
		}
		fmt.Printf("recovery code accepted; unused_remaining=%d\n", rf.UnusedCount())
	default:
		fmt.Fprintln(os.Stderr, "unknown security command")
		os.Exit(2)
	}
}

func revokeAllDevices(path string) int {
	raw, err := os.ReadFile(path)
	if err != nil {
		return 0
	}
	var devices map[string]map[string]any
	if jsonUnmarshal(raw, &devices) != nil {
		return 0
	}
	now := time.Now().UTC().Format(time.RFC3339)
	n := 0
	for _, d := range devices {
		d["status"] = "revoked"
		d["revokedAt"] = now
		n++
	}
	if out, err := jsonMarshalIndent(devices); err == nil {
		_ = os.WriteFile(path, out, 0o600)
	}
	return n
}
