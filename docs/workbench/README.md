# WarpMesh Workbench — 实现依据

本目录是 WarpMesh 上个人跨设备工作台的**实现依据**。后续代码、接口、测试和部署都以这里的文档为准。

## 1. 产品目标

在一台设备（Android 手机、Windows、macOS 或 Linux 桌面）上，通过统一客户端：

1. 查看并操作所有已注册设备上运行的 Agent（优先 DSH、Codex，以及通用 shell/PTY）。
2. 查看远程桌面；需要时接管鼠标键盘。
3. 在目标设备上打开网页、播放媒体。
4. 浏览、上传、下载远程文件。
5. 通过 Web UI 在任何浏览器中使用同样的核心能力，用于默认无桌面的 Linux VPS。

所有流量使用 TLS/WSS 到控制面，WebRTC 使用 DTLS/SRTP，中继使用 TURN；后续在不信任 VPS 的威胁模型下叠加应用层端到端加密。

## 2. 已锁定决策

| 编号 | 决策 |
|---|---|
| D-001 | 服务端与 Node 使用 Go；Node 侧 WebRTC 使用 `pion/webrtc/v4`。 |
| D-002 | 客户端使用 Flutter，同一代码库覆盖 Android、Windows、macOS、Linux 和 Web。 |
| D-003 | 远程桌面主路径使用 WebRTC 视频轨；客户端通过 `flutter_webrtc` 接入。Node 侧不引入 libwebrtc 绑定。 |
| D-004 | 支持平台：Android（minSdk 26 / Android 8.0 起）、Windows 10 1809+ 与 Windows 11（amd64 / arm64）、macOS 13+（仅 Apple Silicon / arm64）、Linux 桌面（amd64 / arm64，Ubuntu 22.04+ 基线）、Flutter Web（VPS 无桌面访问）。 |
| D-005 | 手机只做控制端，不作为被控 Host；后续按需要增加。 |
| D-006 | Linux VPS 只做 headless 角色：控制面、Node、Agent、shell、文件、浏览器/媒体启动指令；不提供 VPS 桌面采集。Web UI 是 VPS 的主要人工入口。 |
| D-007 | 远程桌面可查看并控制；文件下载、上传、媒体播放均在范围内。 |
| D-008 | 权限模型：唯一 Owner（admin）可管理全部；可创建多个用户，按设备和服务授予细粒度权限。 |
| D-009 | v1 不做剪贴板同步；协议与 UI 预留入口，设置项默认关闭。 |
| D-010 | Node 的启动方式可配置：常驻服务、开机启动、或按需手动启动；VNC 旧路径作为可配置的回退能力。 |
| D-011 | 自用优先，不先做商店分发、自动更新签名、遥测等发布工程；保留现有 OTA 能力。 |
| D-012 | 复用成熟组件：`pion/webrtc`、`flutter_webrtc`、`coturn`、noVNC（回退）；远程桌面/输入实现参考 RustDesk、Sunshine、Moonlight 等开源项目的成熟做法。 |
| D-013 | 安全优先：自有 STUN/TURN，移除公共 STUN 默认值；会话最小权限、审计、设备撤销、密钥安全存储；按威胁模型逐步加应用层 E2EE。 |

### 关于 “Flutter + Go” 和 libwebrtc

- **Go 是服务端与 Node 的主技术栈。** 控制面、设备注册、权限、审计、文件、Agent 会话、WebRTC 信令与媒体 RTP 发送都在 Go 中完成。Node 的 WebRTC 使用 **Pion**，不是 libwebrtc。
- **Flutter 是客户端技术栈。** Flutter 本身不实现 WebRTC 媒体管线；`flutter_webrtc` 在 Android/macOS/Windows/Linux 上封装原生 libwebrtc，在 Web 上使用浏览器 WebRTC。
- 因此“是否推荐 libwebrtc”的准确答案是：**只在客户端通过 `flutter_webrtc` 间接使用 libwebrtc；Node 继续用 Go + Pion。** 两者通过标准 WebRTC 互通，不改变 Go 主技术栈，也不需要 Go 的 libwebrtc CGO 绑定。

## 3. 平台与打包

| 平台 | 架构 | 最低版本 | 说明 |
|---|---|---|---|
| Android | arm64-v8a（可选 x86_64 用于模拟器） | minSdk 26 | Flutter 默认 ABI 分包；不再追求老版本兼容 |
| Windows | amd64、arm64 | Windows 10 1809 / Windows 11 | Flutter Windows 桌面；按架构分别构建 |
| macOS | arm64 | macOS 13 | 只做 Apple Silicon；Intel 不构建 |
| Linux 桌面 | amd64、arm64 | Ubuntu 22.04+ / glibc 2.35+ | Flutter Linux 桌面；用于 Linux 工作站 |
| Web | 浏览器 | 现代 Chromium/Firefox/Safari | Flutter Web 构建后由 Go 服务端托管，用于 VPS 访问 |

跨平台打包的主要成本在原生依赖和 CI 构建矩阵，不在业务代码；`flutter_webrtc` 的桌面插件需要各架构的原生动态库，按架构产出即可。

## 4. 现有仓库资产

当前仓库 `cmd/server`、`internal/server`、`cmd/node`、`internal/node`、`internal/protocol`、`web` 已有：

- 控制面：账户/角色、设备密钥、邀请码、设备授权、审计、连接统计、SQLite、certmagic TLS。
- Node：出站 WSS、PTY/ConPTY、文件管理、VNC 桥接、WebRTC DataChannel 直连、服务器中继、本地 UI/MCP、自动更新。
- Web 控制台：React 管理台、终端、noVNC、文件管理。

保留现有控制面与 Node，不推翻重写。新功能以**增量协议与模块**接入；旧终端/文件/VNC/转发接口保持可用，减少回归。

## 5. 文档索引

- [实时进度 PROGRESS.md](../../PROGRESS.md)：当前阶段、已完成、下一步与非阻塞问题。
- [architecture.md](architecture.md)：组件、协议、Agent、远程桌面、TURN、安全模型。
- [implementation-plan.md](implementation-plan.md)：阶段、任务、验收与测试矩阵。
- [decisions.md](decisions.md)：决策记录与后续待定项。

## 6. 开发约束

- Go：`go test ./...` 与 `go test -race ./...` 保持通过；协议修改向后兼容。
- Flutter：客户端不直接持有 Node 设备 token；使用用户登录 session 与 `/api/ws-ticket`。
- 权限检查在服务端完成；Node 本地能力不能绕过服务端授权。
- 所有新增远程能力必须有服务端审计事件。
- 默认值安全：不连接第三方 STUN，不默认开放匿名访问，不把凭据写进 URL。
