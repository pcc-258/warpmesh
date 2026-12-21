# WarpMesh Workbench

Self-hosted personal cross-device workbench: one Flutter UI for Android, Windows, macOS, Linux and the browser, backed by a Go control plane and outbound Go nodes.

## What it does

- **Agents** — list and drive DSH, Codex and Shell sessions on each registered device.
- **Remote desktop** — VNC fallback today; native WebRTC screen media signalling is in place and capture pipeline is next.
- **Files and terminal** — device-scoped file access and PTY/ConPTY terminal.
- **Access control** — single `admin` owner, multiple users, per-device capability grants.
- **Networking** — outbound nodes, server relay, dynamic STUN/TURN configuration.

## Repository layout

- `cmd/server` — Go control plane (HTTPS/WSS, permissions, signalling, relay, SQLite).
- `cmd/node` — Go device node (WSL/PTY, files, agents, WebRTC, updates).
- `internal/server`, `internal/node`, `internal/protocol` — shared Go implementation.
- `client/` — Flutter client (Android / Windows / macOS / Linux / Web).
- `docs/workbench/` — architecture, decisions and implementation plan.
- `PROGRESS.md` — live implementation and deployment progress.
- `client/build/web` — local Flutter Web build output (generated, not committed).

Old React web console, noVNC web UI and `web/` source have been removed. The Flutter Web build is served from the site root by the Go server when `-workbench-dir` is set.

## Quick start

Build server and node:

```bash
make build
```

Run the server with a Flutter Web build directory:

```bash
./bin/warpmesh-server \
  -domain example.com \
  -data-dir ./data \
  -workbench-dir ./client/build/web
```

Enroll a node:

```bash
./bin/warpmesh-node enroll -server https://example.com -code <invite> -name workstation
./bin/warpmesh-node -server https://example.com -data-dir ./data
```

Flutter client:

```bash
cd client
flutter pub get
flutter analyze
flutter test
flutter build web --release
```

Platform targets: Android minSdk 26; Windows 10 1809+/11 amd64 and arm64; macOS 13+ arm64; Linux amd64/arm64; modern browsers.

## Documentation

- [Workbench overview](docs/workbench/README.md)
- [Architecture](docs/workbench/architecture.md)
- [Implementation plan](docs/workbench/implementation-plan.md)
- [Decisions](docs/workbench/decisions.md)
- [Live progress](PROGRESS.md)

## License

Apache 2.0 — see [LICENSE](LICENSE).
