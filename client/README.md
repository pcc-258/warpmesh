# WarpMesh Workbench Client

Flutter 客户端，一套代码覆盖 Android、Windows、macOS、Linux 与 Web。

## 目标平台

- Android：minSdk 26（Android 8.0），arm64-v8a。
- Windows：Windows 10 1809+ / Windows 11，amd64 与 arm64。
- macOS：macOS 13+，仅 Apple Silicon（arm64）。
- Linux 桌面：Ubuntu 22.04+，amd64 / arm64。
- Web：由 Go 控制面托管或独立静态部署，用于无桌面 VPS 访问。

## 本地开发

需要 Flutter 3.50+（Dart 3.14+）。本机 SDK 位于：

```bash
export PATH="/Users/chencheng.peng/development/flutter_arm64/bin:$PATH"
```

安装依赖、静态检查与测试：

```bash
cd client
flutter pub get
flutter analyze
flutter test
```

运行桌面端：

```bash
flutter run -d macos
flutter run -d windows
flutter run -d linux
```

Web 构建：

```bash
flutter build web --release
```

产物位于 `client/build/web`，后续由 Go 控制面托管。

## 当前功能

- 登录与服务地址配置（会话 token 存于系统安全存储）。
- 设备列表、在线状态、能力标签、搜索与刷新。
- 设备详情：能力、连接信息、Web 控制台入口。
- Agent 会话：`/ws/agent` + WS ticket，列出节点上的 Shell / DSH / Codex 适配器并流式交互。
- 设置：主题模式、账户、服务器信息。
- 远程桌面当前通过 Web 控制台回退；原生 `screen-media` WebRTC 视频页在下一阶段接入。

## 目录

```text
lib/
  core/        API、模型、会话存储、应用状态、Agent WebSocket 客户端
  screens/     登录、设备列表、设备详情、Agent、设置
  theme/       Material 3 浅色/深色主题
  widgets/     通用 UI 组件
  main.dart    应用入口与路由状态
test/          模型与登录页测试
```
