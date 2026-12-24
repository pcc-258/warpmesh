package main

import (
	"flag"
	"fmt"
	"os"

	"github.com/pcc-258/warpmesh/internal/node"
)

func runRotateE2EEKeyCLI(args []string) {
	fs := flag.NewFlagSet("rotate-e2ee-key", flag.ExitOnError)
	dataDir := fs.String("data-dir", "./data", "node data directory containing device-identity.json")
	_ = fs.Parse(args)
	id, err := node.RotateE2EEKey(*dataDir)
	if err != nil {
		fmt.Fprintf(os.Stderr, "rotate-e2ee-key: %v\n", err)
		os.Exit(1)
	}
	fmt.Printf("E2EE key rotated. New fingerprint: %s\nRestart the node; pinned clients must re-trust this fingerprint.\n", id.E2EEFingerprint())
}
