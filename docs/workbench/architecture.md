# WarpMesh Workbench 架构

## 1. 组件

```text
                         ┌──────────────────────────────────────┐
                         │ VPS (Linux, headless)                │
                         │                                      │
                         │  warpmesh-server (Go)                 │
                         │   ├── HTTPS/WSS :443                  │
                         │   ├── REST API / 用户 / 设备 / 审计    │
                         │   ├── WebRTC 信令转发                  │
                         │   ├── Agent 会话路由                   │
                         │   ├── /api/rtc-config                  │
                         │   ├── Flutter Web UI                  │
                         │   └── SQLite                          │
                         │                                      │
                         │  coturn (后续部署)                     │
                         │   ├── STUN :3478                      │
                         │   ├── TURN UDP/TCP :3478              │
                         │   ├── TURN TLS :5349                  │
                         │   └── relay UDP 49160-49260           │
                         └───────────────▲──────────────────────┘
                                         │
              ┌──────────────────────────┼──────────────────────────┐
              │                          │                          │
   ┌──────────┴─────────┐      ┌─────────┴──────────┐    ┌──────────┴─────────┐
   │ Flutter Client     │      │ wb-node (Go)       │    │ wb-node (Go)       │
   │ Android/Windows/   │      │ macOS/Windows/     │    │ Linux VPS / 工作站 │
   │ macOS/Linux/Web    │      │ Linux              │    │                    │
   │                     │      │                     │    │                    │
   │ ├── 设备列表        │      │ ├── 控制面 WSS      │    │ ├── Agent/shell    │
   │ ├── Agent 会话      │      │ ├── AgentAdapter    │    │ ├── 文件           │
   │ ├── 远程桌面        │      │ ├── 屏幕采集/编码   │    │ ├── 浏览器/媒体   │
   │ ├── 文件/媒体       │      │ ├── 输入注入        │    │ └── Web UI 托管    │
   │ └── 设置            │      │ └── 本地 VNC 回退   │    │                    │
   └──────────┬─────────┘      └─────────┬──────────┘    └──────────┬─────────┘
              │                          │                          │
              └──────── WebRTC ICE / DTLS / SRTP / SCTP ───────────┘
                   直连（LAN / 打洞） 或 TURN 中继
```

### 角色

- **Owner**：唯一管理员，拥有全部权限；不允许删除或降级最后一个 Owner。
- **User**：由 Owner 创建；按设备和服务授权。
- **Device / Node**：被管理设备，使用设备 token 出站连接。
- **Client**：用户使用的 Flutter App 或 Flutter Web；通过用户 session 和 WS ticket 访问服务端。

## 2. 权限模型

权限维度：`用户 × 设备 × 服务 × 动作`。

| 服务 | 动作 |
|---|---|
| 设备 | 查看列表、查看详情、管理设备（仅 Owner） |
| 终端 | 打开终端、输入、调整窗口 |
| Agent | 列出适配器、创建会话、发送 prompt、中断、关闭、审批 |
| 远程桌面 | 查看、控制输入、切换显示器、音频 |
| 文件 | 列表、下载、上传、删除、重命名、创建目录 |
| 媒体/浏览器 | 打开 URL、播放媒体、媒体控制 |
| 系统 | 启动应用、锁屏/电源（后续） |

实现上使用 `users.grants` 保存 `{deviceId, capabilities[]}`，作为唯一授权依据；`deviceIds` 仅由 grants 派生，用于旧控制台显示，不参与鉴权。有效能力：`device.view`、`terminal`、`agent`、`desktop`、`files`、`browser`、`media`。桌面权限不拆分查看/输入：能够查看即可输入；文件权限不拆分读写：拥有 `files` 即可进行文件操作。任何新 WebSocket 都必须走 `authorizeWS`，并绑定 actor、device、kind 与所需能力。Node 本地 MCP 与本地 UI 的权限不能绕过服务端授权。Owner 只能有一个，通过 `POST /api/users/{username}/transfer-owner` 转移；Owner 角色名保持 `admin`。

## 3. 协议

### 3.1 基础信封

保留现有 JSON over WebSocket `protocol.Message`，新增字段和类型向后兼容。后续可添加二进制帧，但 v1 继续使用 JSON + base64。

新增消息族（按实施进度增加）：

| 类型 | 方向 | 用途 |
|---|---|---|
| `rtc:config` | 服务端配置/HTTP | STUN/TURN 临时 ICE 配置 |
| `agent:list` / `agent:list:result` | 客户端 ↔ Node | 列出 Agent 适配器 |
| `agent:start` / `agent:started` | 客户端 → Node | 启动 Agent 会话 |
| `agent:input` / `agent:output` | 双向 | prompt / 输出流 |
| `agent:resize` | 客户端 → Node | PTY 尺寸 |
| `agent:interrupt` | 客户端 → Node | 中断当前任务 |
| `agent:close` / `agent:exit` / `agent:error` | 双向 | 会话生命周期 |
| `browser:open` / `media:play` / `rpc:result` | 客户端 → Node | 打开 URL / 播放媒体 |
| `screen-media:offer` / `answer` / `ice` | 双向 | 原生屏幕 WebRTC 信令（`/ws/screen-media`） |
| `screen-media:start` / `stop` / `error` | 双向 | 媒体桌面会话控制 |
| `input:pointer` / `input:key` / `input:text` / `input:scroll` | 客户端 → Node | 远程输入 |

### 3.2 Agent 会话

首版 AgentAdapter 以 PTY 为基线：

- Node 配置 `agents` 列表：`id`、`name`、`kind`、`command`（argv，不经 shell）、可选工作目录。
- 默认提供 `shell`；检测系统中是否存在 `dsh`、`codex` 可执行文件并暴露为可用适配器。
- 每个 `/ws/agent?device=<id>` 连接对应一个 Agent 会话；客户端先发 `agent:list` 再发 `agent:start`。
- PTY 输出按 `agent:output` 流式返回，带递增 `seq`；服务端只做路由和审计。
- 后续可加入 `jsonl` / `jsonrpc` adapter，将 DSH/Codex 的结构化事件映射为统一事件（tool call、approval、artifact）。
- 服务端断开时 Node 关闭会话；客户端重连重新建立。后续再加 replay buffer 与断线续传。

### 3.3 远程桌面媒体

主路径为 WebRTC 视频轨，而不是 RFB：

1. Node 平台 helper 采集屏幕并编码：
   - macOS：ScreenCaptureKit + VideoToolbox；输入 CGEvent。
   - Windows：DXGI Desktop Duplication / Windows.Graphics.Capture + Media Foundation；输入 SendInput。
   - Linux：X11/PipeWire + VAAPI/OpenH264；输入 XTest/uinput。
2. helper 通过本地 IPC 把编码帧交给 Go Node；Go Node 使用 Pion `TrackLocalStaticSample` / `TrackLocalStaticRTP` 发送。
3. 客户端用 `flutter_webrtc` 接收视频，触摸/键鼠事件通过 DataChannel 或 WSS 发回 Node。
4. 旧 VNC/noVNC 路径保留为回退；Node capability 同时报告 `desktop`（VNC）和 `screenMedia`（原生媒体）。

### 3.4 ICE / TURN / 打洞

- `/api/rtc-config`（用户 session 认证）和 `/api/node-rtc-config`（设备 token 认证）返回 STUN/TURN 配置；TURN 使用 coturn REST 临时凭据（`timestamp:deviceID` + HMAC-SHA1）。
- Node 在连接控制面时拉取 ICE 配置并缓存；浏览器/Flutter 客户端在建立 WebRTC 前拉取。
- 删除公共 STUN 默认值：`internal/node/node.go` 与 `web/src/App.tsx` 不再硬编码 Google/小米/Bilibili STUN。
- 路径优先级：LAN host candidate → 公网 srflx 打洞 → TURN relay → 现有 WSS 应用层中继（仅作最后后备）。
- VPS 当前 `443/tcp` 已由服务端监听；TURN TLS 使用 `5349/tcp`，TURN UDP/TCP `3478`，relay `49160-49260/udp`。后续可评估独立 IP 的 `443/tcp` TURN。

### 3.5 文件、媒体与 Web

- 复用现有文件 WebSocket 与 Node 文件根目录检查；后续增加断点续传、SHA-256 与上传大小限制。
- 浏览器/媒体：Node 新增 `browser.open`、`media.play` RPC；媒体播放可在远端桌面中观看/收听，文件下载走现有文件通道。
- Web UI：Flutter Web 构建产物由 Go 服务端根路径 `/` 托管（`-workbench-dir` 指向构建目录；`/workbench/` 301 重定向到 `/`；旧 React 控制台已移除）；无桌面 VPS 通过浏览器访问。
- 剪贴板：v1 不实现，协议和 UI 入口预留。

## 4. 数据与配置

### 4.1 服务端

新增设置（均可配置，不写死）：

- STUN URL 列表。
- TURN URL 列表、共享密钥、凭据 TTL。
- 默认中继/直连偏好（用于调试）。
- Web UI 托管目录。

### 4.2 Node

新增设置：

- `agents` 列表。
- ICE 配置来源（服务端拉取）。
- 服务运行模式（常驻/开机启动/手动）、VNC 回退开关、采集能力开关。
- 远程桌面 helper 路径与质量上限。

### 4.3 安全

当前已有：TLS/WSS、bcrypt 账户密码、设备 token 哈希、WS ticket、Origin 检查、审计、文件根目录限制。

必须保持并增强：

- 不把 token 放在 URL query；Node CLI 的终端连接改为 Authorization 头。
- 不依赖公共 STUN；TURN 使用短时凭据。
- 所有权限判定在服务端；审计 Agent 会话、远程输入、浏览器/媒体调用。
- Node 密钥/token 文件权限 0600；桌面端/移动端使用系统安全存储保存登录 token。
- 后续 E2EE（按威胁模型启用）：Node 生成设备密钥对并在注册时提交公钥；客户端通过 QR/SAS 或 Owner 确认；终端/Agent/文件载荷使用 Noise/应用层 AEAD；WebRTC 指纹绑定到认证 transcript。TURN/服务器中继只看到密文。

## 5. 部署基线（本机 VPS 实测）

- 主机：`120.77.79.143`，Ubuntu 26.04.1 LTS，`x86_64`，2 vCPU，约 1.7 GiB RAM，32 GB 可用磁盘。
- 当前以 `/opt/warpmesh/warpmesh-server -tls-cert ... -tls-key ...` 运行，占用 `443/tcp`；没有启用的 coturn/Caddy/nginx/docker。
- 因此 TURN 先使用 `3478` 与 `5349`，不抢占 443；服务端继续直接监听 443。
- 本仓库改动先在本地分支开发、测试，不直接覆盖 VPS 运行中的二进制；部署按单独阶段执行并保留备份。

## 6. 参考与复用

- Pion WebRTC（Go Node）：ICE、DTLS、DataChannel、RTP。
- flutter_webrtc（Flutter 客户端）：原生 libwebrtc / 浏览器 WebRTC。
- coturn：STUN/TURN。
- noVNC：旧 VNC 回退与 Web 兼容。
- 远程桌面/输入思路参考 RustDesk、Sunshine、Moonlight 的采集、编码、输入注入与多显示器处理。
- 现有 WarpMesh 控制面、账户、设备授权、审计、文件、PTY、更新实现。
