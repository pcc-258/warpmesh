# WarpMesh Workbench — development notes

- **Go** is the control-plane and node implementation. Keep `go test ./...` and `go test -race ./...` green.
- **Flutter** (`client/`) is the only UI. There is no separate React web console anymore; do not recreate `web/`.
- Flutter SDK for this machine is ARM64 at `/Users/chencheng.peng/development/flutter_arm64/bin` (also added to shell profiles).
- The Go server serves the built Flutter Web client from `/` using `-workbench-dir`; `/workbench/` redirects to `/`.
- Permissions: `grants` is the sole authorization source. The role `admin` is the single Owner. Capabilities: `device.view`, `terminal`, `agent`, `desktop`, `files`, `browser`, `media`. Do not split desktop view/input or files read/write.
- Run `flutter analyze`, `flutter test`, and `flutter build web --release` after Flutter changes.
- Update `PROGRESS.md` when milestones or deployment state change.
- Do not commit `client/build/` or `.dart_tool/`; they are generated and ignored.
