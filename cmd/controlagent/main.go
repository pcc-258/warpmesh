// warpmesh-control is the Control Agent tool surface. It is a separate actor
// from the owner: short-lived token, optional Ed25519 trusted-device signing,
// and no ability to enroll devices or change security settings.
package main

import (
	"bytes"
	"crypto/ed25519"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"strconv"
	"strings"
	"time"
)

type client struct {
	base, token string
	deviceID    string
	deviceKey   ed25519.PrivateKey
	http        *http.Client
}

func envOr(k, d string) string {
	if v := os.Getenv(k); v != "" {
		return v
	}
	return d
}

func main() {
	server := flag.String("server", envOr("WARPMESH_SERVER", "https://warpmesh.duckdns.org"), "relay base URL")
	token := flag.String("token", envOr("WARPMESH_TOKEN", ""), "session or admin token; empty => login with -user/-password")
	user := flag.String("user", envOr("WARPMESH_USER", "admin"), "login username")
	password := flag.String("password", envOr("WARPMESH_PASSWORD", ""), "login password")
	deviceID := flag.String("device", envOr("WARPMESH_DEVICE", ""), "trusted control device id for request signing")
	keyHex := flag.String("device-key-file", envOr("WARPMESH_DEVICE_KEY_FILE", ""), "file containing hex Ed25519 private key")
	flag.Parse()
	args := flag.Args()
	if len(args) == 0 {
		usage()
	}
	c := &client{base: strings.TrimRight(*server, "/"), token: *token, deviceID: *deviceID, http: &http.Client{Timeout: 45 * time.Second}}
	if *keyHex != "" {
		raw, err := os.ReadFile(*keyHex)
		if err != nil {
			fail(err)
		}
		key, err := hex.DecodeString(strings.TrimSpace(string(raw)))
		if err != nil || len(key) != ed25519.PrivateKeySize {
			fail(errors.New("device key file must contain hex Ed25519 private key (64 bytes)"))
		}
		c.deviceKey = ed25519.PrivateKey(key)
	}
	if c.token == "" {
		body, _ := json.Marshal(map[string]string{"username": *user, "password": *password})
		resp, err := c.raw("POST", "/api/login", body, false)
		if err != nil {
			fail(err)
		}
		var out struct {
			Token string `json:"token"`
			Error string `json:"error"`
		}
		_ = json.Unmarshal(resp, &out)
		if out.Token == "" {
			fail(fmt.Errorf("login failed: %s", out.Error))
		}
		c.token = out.Token
	}
	if err := run(c, args); err != nil {
		fail(err)
	}
}

func usage() {
	fmt.Fprintln(os.Stderr, `usage:
  warpmesh-control things list [kind]
  warpmesh-control things invoke <thingId> <capability> [argsJSON]
  warpmesh-control stepup request <thingId> <capability> [argsJSON]
  warpmesh-control stepup approve <stepUpId> <thingId> <capability> [argsJSON] [--method biometric|security_questions] [--questions]
  warpmesh-control security status`)
	os.Exit(2)
}
func fail(err error) { fmt.Fprintln(os.Stderr, "error:", err); os.Exit(1) }

func parseArgs(s string) (map[string]any, error) {
	if s == "" {
		return map[string]any{}, nil
	}
	var m map[string]any
	if err := json.Unmarshal([]byte(s), &m); err != nil {
		return nil, err
	}
	if m == nil {
		m = map[string]any{}
	}
	return m, nil
}

func (c *client) raw(method, path string, body []byte, signed bool) ([]byte, error) {
	req, err := http.NewRequest(method, c.base+path, bytes.NewReader(body))
	if err != nil {
		return nil, err
	}
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	if c.token != "" {
		req.Header.Set("Authorization", "Bearer "+c.token)
	}
	if signed && c.deviceKey != nil && c.deviceID != "" {
		now := time.Now().Unix()
		var nb [16]byte
		_, _ = rand.Read(nb[:])
		nonce := hex.EncodeToString(nb[:])
		sum := sha256.Sum256(body)
		canonical := method + "\n" + req.URL.Path + "\n" + hex.EncodeToString(sum[:]) + "\n" + strconv.FormatInt(now, 10) + "\n" + nonce
		req.Header.Set("X-WarpMesh-Device", c.deviceID)
		req.Header.Set("X-WarpMesh-Timestamp", strconv.FormatInt(now, 10))
		req.Header.Set("X-WarpMesh-Nonce", nonce)
		req.Header.Set("X-WarpMesh-Signature", base64.StdEncoding.EncodeToString(ed25519.Sign(c.deviceKey, []byte(canonical))))
	}
	resp, err := c.http.Do(req)
	if err != nil {
		return nil, err
	}
	defer func() { _ = resp.Body.Close() }()
	raw, _ := io.ReadAll(io.LimitReader(resp.Body, 8<<20))
	if resp.StatusCode >= 400 {
		return raw, fmt.Errorf("HTTP %d: %s", resp.StatusCode, strings.TrimSpace(string(raw)))
	}
	return raw, nil
}

func (c *client) json(method, path string, payload any, signed bool) ([]byte, error) {
	var body []byte
	if payload != nil {
		body, _ = json.Marshal(payload)
	}
	return c.raw(method, path, body, signed)
}

func run(c *client, args []string) error {
	switch args[0] {
	case "security":
		if len(args) < 2 || args[1] != "status" {
			usage()
		}
		raw, err := c.json("GET", "/api/security/settings", nil, false)
		if err != nil {
			return err
		}
		return pretty(raw)
	case "things":
		if len(args) < 2 {
			usage()
		}
		switch args[1] {
		case "list":
			q := ""
			if len(args) > 2 {
				q = "?kind=" + url.QueryEscape(args[2])
			}
			raw, err := c.json("GET", "/api/things"+q, nil, false)
			if err != nil {
				return err
			}
			return pretty(raw)
		case "invoke":
			if len(args) < 4 {
				usage()
			}
			a, err := parseArgs(strings.Join(args[4:], " "))
			if err != nil {
				return err
			}
			raw, err := c.json("POST", "/api/things/invoke", map[string]any{"thingId": args[2], "capability": args[3], "args": a}, true)
			if len(raw) > 0 {
				_ = pretty(raw)
			}
			return err
		default:
			usage()
		}
	case "stepup":
		if len(args) < 3 {
			usage()
		}
		switch args[1] {
		case "request":
			if len(args) < 4 {
				usage()
			}
			a, err := parseArgs(strings.Join(args[4:], " "))
			if err != nil {
				return err
			}
			raw, err := c.json("POST", "/api/security/step-up/request", map[string]any{"thingId": args[2], "capability": args[3], "args": a}, false)
			if err != nil {
				return err
			}
			return pretty(raw)
		case "approve":
			if len(args) < 5 {
				usage()
			}
			a, err := parseArgs(strings.Join(args[5:], " "))
			if err != nil {
				return err
			}
			method := "biometric"
			questions := false
			for _, x := range args[5:] {
				if x == "--questions" {
					questions = true
				}
				if strings.HasPrefix(x, "--method=") {
					method = strings.TrimPrefix(x, "--method=")
				}
			}
			// Strip flag-like tokens from JSON args if present.
			if len(args) > 5 {
				if parsed, e := parseArgs(args[5]); e == nil {
					a = parsed
				}
			}
			raw, err := c.json("POST", "/api/security/step-up/approve", map[string]any{"stepUpId": args[2], "thingId": args[3], "capability": args[4], "args": a, "method": method, "questionsPassed": questions}, true)
			if err != nil {
				return err
			}
			return pretty(raw)
		default:
			usage()
		}
	}
	return fmt.Errorf("unknown command %q", args[0])
}

func pretty(raw []byte) error {
	var v any
	if json.Unmarshal(raw, &v) != nil {
		fmt.Println(string(raw))
		return nil
	}
	out, _ := json.MarshalIndent(v, "", "  ")
	fmt.Println(string(out))
	return nil
}
