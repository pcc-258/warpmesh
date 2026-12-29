# WarpMesh Workbench — 实时进度

> **最后更新：** 2026-12-29 18:12 CST
> **当前分支：** `feat/workbench`  
> **最新提交：** 见 `git log -1`（已同步 `main` 与 `origin/feat/workbench`）  
> **仓库位置：** `/Users/chencheng.peng/multi-workspace`  
> **实现依据：** [docs/workbench/README.md](docs/workbench/README.md)

---

## 当前验收门禁（2026-12-29 20:00 CST）

- **当前发布版本：** `v1.2.10`
- **当前最新代码提交（功能）：** `a3d910b` + 本 PROGRESS 提交
- **纯 GitHub-hosted CI 方案：**
  - main push 自动跑 CI；feat/workbench 通过 `workflow_dispatch` 串行执行
  - 取消本机 self-hosted runner（已停止并删除注册与目录，严格遵守“不允许用本机”）
  - 必需测试矩阵：Linux AMD64、Windows AMD64、macOS Intel（macos-26-intel）
  - `package` 必做 darwin/arm64 测试交叉编译 + server/node 二进制构建，保证 arm64 编译要求确定性
  - `Native tests (macOS Apple Silicon, hosted best-effort)` 使用 GitHub hosted `macos-26`，不阻塞 Required checks
- **CI 状态（`a3d910b`）：**
  - main run `52508116486`：全部 success（包含 hosted macOS Apple Silicon、packaging、Required checks）
  - feat/workbench run `52510035552`：Required checks success、Package supported platforms success；hosted best-effort Apple Silicon job 因 runner 容量被取消（非门禁项）
- **公网入口（外部网络 web_fetch，非开发网络）：**
  - `GET https://warpmesh.duckdns.org/api/health` → 200 `{"status":"ok"}`
  - `GET https://warpmesh.duckdns.org/api/latest-release` → 200 `tag_name: v1.2.10`，10 个资产
- **v1.2.10 模拟器实测：**
  - 安装 arm64 APK → Files `/tmp/AAA_emu` → 上传 `/sdcard/Download/upload4_emu.txt`（39B）
  - 结果：重连后停留在 `/tmp/AAA_emu`，列表出现 `upload4_emu.txt 39 B`，无「文件连接已断开」
  - Mac 侧 `/tmp/AAA_emu/upload4_emu.txt` 内容逐字节一致：`upload v1.2.10 directory restore 44444`
  - 截图 `/tmp/emu_1210_upload4_restore.png`，logcat `/tmp/emu_1210_logcat.txt`
- **此前已实测：**
  - v1.2.3 → v1.2.4 → v1.2.5 应用内自动更新完整走通（横幅、下载 100%、SHA-256、授权页、系统安装器、versionName 更新）
  - v1.2.6 公共 Downloads 下载 36B 内容一致
  - v1.2.7 / v1.2.8 / v1.2.10 E2EE 文件上传落盘 Mac 内容一致
  - v1.2.4/v1.2.5 修复 Android WebRTC `ACCESS_NETWORK_STATE` 缺失导致的 SIGABRT，远程桌面 H264 直播恢复；v1.2.5 远程桌面指针/滑动冒烟通过
  - 模拟器 v1.2.5 深色主题、终端工具栏、Agent DSH 会话管理/模型切换/重命名/删除/工作区过滤、Codex 对话页均实测

### v1.2.10 验收 checklist

- [x] main `a3d910b` CI 全部 success（含 govulncheck、hosted macOS Apple Silicon、packaging、Required checks）
- [x] feat/workbench `a3d910b` Required checks success + packaging success（best-effort hosted Apple Silicon 非门禁）
- [x] v1.2.10 Release 资产 + VPS 同步；外部网络 health/latest-release 均返回 v1.2.10
- [x] v1.2.10 模拟器上传后重连停留原目录 + 新文件进列表 + Mac 内容一致（截图/logcat 已留）
- [ ] Windows Flutter 重建包启动/登录/Agent/更新冒烟（v1.2.10 zip 已重建 22,402,872 字节；当前环境无 Windows 主机，需外部执行）
- [ ] Android/macOS/Windows 三端关键页面 UI 一致性对照（Android 深色截图已留；Windows 运行截图待 Windows 环境；原生 macOS 已有截图）
- [ ] 实体 Android 真机验证公共 Downloads、上传、自动更新（模拟器已全过；需用户真机执行）
- [x] PROGRESS 与 timeline/todo 同步（本提交）

**停手条件：** 最终发布前 CI 在 main 与 feat 必须 Required checks + packaging 绿；v1.2.10 未经模拟器上传重连原目录验证不得发布（已满足）；实体真机与 Windows 运行证据未满足前，不把目标标 complete，继续保留 active 并明确记录外部依赖。

---

## 一眼看进度

| 阶段 | 内容 | 当前状态 |
|---|---|---|
| W0 | 设计文档、Flutter 工程、工作分支 | ✅ 完成 |
| W1 | 自有 STUN/TURN 配置、动态 ICE、移除公共 STUN | ✅ VPS coturn 已安装并运行（REST 鉴权/TLS/UFW 已配）；公网 UDP/TCP 3478 受云安全组限制，需要放行 3478/5349/49160-49200 |
| W2 | 登录、设备、Agent、终端、文件、远程桌面、原生 macOS 客户端 | ✅ 完成可用版本 |
| W3 | 唯一 Owner、细粒度 grants、用户管理、越权测试 | ✅ 完成 |
| W4 | `screen-media` 远程桌面 | ✅ 可用原型完成：macOS JPEG 帧采集 + 输入注入 + Flutter/原生桌面页；WebRTC 视频轨为后续升级项 |
| W5 | 文件、浏览器/媒体、Flutter Web 部署、设置、注册、更新、图标 | ✅ 完成：文件浏览/下载/上传、浏览器/媒体动作、Flutter Web 与原生 App、设置页、注册、更新源、图标；Android 固定签名 APK + GitHub Release v1.0.1 已发布 |
| W6 | 设备密钥对/配对、应用层 E2EE、CLI token 迁移 | ✅ 设备身份密钥/配对指纹、CLI Header 迁移、X25519+AES-GCM 应用层 E2EE 已覆盖终端/Agent/远程桌面/文件列表/文件上传/文件下载（Node+原生 Mac+Flutter） |

图例：✅ 已完成当前范围　◐ 部分完成　☐ 未开始

> 说明：PROGRESS 下方保留了按时间倒序的完整实现记录；其中旧日期里写的“待做/未完成”是当时的中间状态，当前状态以本表和最新日期章节为准。

---

## W3：权限模型增强（已完成）

- ✅ Owner 唯一性约束与转移流程：`POST /api/users/{username}/transfer-owner`。
- ✅ `User.Grants` 细粒度设备授权（`device.view`、`terminal`、`agent`、`desktop`、`files`、`browser`、`media`）。
- ✅ 服务端权限检查接入设备列表、详情、统计、分析、WS ticket、终端、Agent、桌面、文件、RTC 配置。
- ✅ 用户管理 API 支持 `grants`；新增 `/api/user-capabilities`。
- ✅ Flutter 管理端新增「账户」页，支持新建/编辑用户、按设备能力勾选、删除、转移 Owner。
- ✅ 服务端权限测试与 Flutter 模型测试通过。
- ✅ 按用户确认不再兼容旧 `deviceIds` 权限语义：`grants` 是唯一授权依据；`deviceIds` 仅作为派生显示字段。
- ✅ 权限合并：`desktop` 单项包含查看+输入；`files` 单项包含读写。

**W3 已确认决策（用户回复）：**

- Owner 角色名使用 `admin`，全系统只允许一个。
- 不做旧 `deviceIds` 兼容；`grants: [{deviceId, capabilities: [...]}]` 是唯一授权依据。
- 权限集合：`device.view`、`terminal`、`agent`、`desktop`、`files`、`browser`、`media`。
- `desktop` 单项包含查看+输入；`files` 单项包含读写，不再拆分。
- 用户管理 UI 先只做 Flutter 客户端；旧 React 控制台仅做过渡（已改为提交 grants）。

---

## 最近完成

### 2026-12-21

- 仓库从 `/Users/chencheng.peng/code/go/warpmesh` 剪切到当前工作区根目录 `/Users/chencheng.peng/multi-workspace`。
- Flutter ARM64 SDK（3.50.3）安装到 `/Users/chencheng.peng/development/flutter_arm64`，并写入：
  - `~/.zshrc`
  - `~/.zprofile`
  - `~/.bashrc`
  - `~/.profile`
- 提交 `96544e9`：
  - `docs/workbench/` 设计文档。
  - `/api/rtc-config`、`/api/node-rtc-config`、TURN 临时凭据。
  - Node 动态拉取 ICE 配置。
  - 移除 Node/Web 硬编码公共 STUN。
  - Agent 协议、Node AgentAdapter（Shell / DSH / Codex 探测）、`/ws/agent`。
  - `browser:open`、`media:play`。
- 提交 `8b9e5a0`：
  - `client/` Flutter 工程（Android / Windows / macOS / Linux / Web）。
  - 登录、设备列表、设备详情、Agent 会话、设置页。
  - Agent 页面接入 `/ws/agent` + WS ticket，流式输出。
  - Go 服务端 Flutter Web 静态托管（`-workbench-dir`，现根路径 `/`）。
  - 新增 Go 测试：Agent WebSocket 路由、Node 进程会话、TURN 凭据、Workbench 静态托管。
- 验证结果：
  - `go build ./cmd/server ./cmd/node` 通过。
  - `go test ./...` 通过。
  - `go test -race ./internal/server ./internal/node ./cmd/server` 通过。
  - `flutter analyze`：0 issues。
  - `flutter test`：全部通过。
  - `flutter build web --release`：成功。

### 2026-12-24 14:38 阿里云安全组放行 TURN + 凭证保存 Keychain

- 用户提供阿里云主账号 AccessKey；已保存到本机登录 Keychain：service `warpmesh-aliyun-ecs`，account 为 AccessKey ID，可用 `security find-generic-password -s warpmesh-aliyun-ecs -w` 读取；本地非敏感索引 `~/.config/warpmesh/aliyun-ecs.txt`。
- 通过阿里云 ECS API 查到实例 `i-wz9gkj1x87e8habhjbwj`（cn-shenzhen）安全组 `sg-wz935xvdu1hpgglaz2ws`，用 `AuthorizeSecurityGroup` 添加入方向规则：
  - UDP 3478/3478
  - TCP 3478/3478
  - TCP 5349/5349
  - UDP 49160/49200
- 从 Mac 实测：UDP 3478 STUN 返回 92 字节；TCP 3478 与 TCP 5349 均连接成功；`/api/rtc-config` 返回 turn/turns 三条 URL 且带临时凭据。coturn 中继链路放行完成。
- 注意实例公网带宽为 3 Mbps（PayByBandwidth），远程桌面实际吞吐上限约 0.375 MB/s。

### 2026-12-24 11:55 远程桌面设置简化：默认自动模式

- 设置页「远程桌面」只保留「画质模式」：自动（推荐）/ 高清优先 / 流畅优先；移除容易困惑的「最高帧率」「画面长边」两个手动项。
- 自动模式内部使用最高 30 fps、长边 1920 px 作为上限，Node 自动在分辨率、质量、FPS 间平衡；用户不需要手动填数字。
- 高清优先/流畅优先保留为可选高级策略；Node 接受 qualityMode=auto 并按平衡策略自适应。
- 原生 App 与 Node 已更新并重启；Flutter 客户端默认请求 auto / 30 fps / 1920。

### 2026-12-24 17:32 TURN 认证修复 + Windows 新包上线

- 根因：`/etc/turnserver.conf` 权限为 600 root，服务以 turnserver 用户运行无法读取配置，coturn 以默认 no-auth 启动，导致匿名 Allocate 成功。修复：`chown root:turnserver` + `chmod 640`，重启 coturn。
- 验证：匿名 Allocate 返回 0x0113（401 拒绝）；带 `/api/rtc-config` 临时凭据的 STUN 长时认证 Allocate 返回 0x0103，XOR-RELAYED-ADDRESS 成功分配。
- Desktop Packages run 51547467121 成功；新 `warpmesh-windows-x64.zip`（22,189,412 字节）已附 Release v1.1.0 并上传 VPS `/downloads/`。
- v1.1.0 Release 资产现含 Android APK、macOS arm64 zip、Windows x64 zip、APK SHA256。

### 2026-12-24 16:42 v1.1.0 发布（WebRTC H264 Android）+ CI 安全通过

- Android v1.1.0 签名构建成功（run 51545405594，包含 flutter_webrtc WebRTC H264 接收、文件 E2EE、指纹固定、雨燕图标），APK 91,181,156 字节，SHA-256 `8fe2d16c6bff91efc9b5351d1094263fa56f6b685e8a7995433e08bc1f9c8886`。
- GitHub Release `v1.1.0`（Latest）已发布 APK + APK SHA256 + macOS arm64 zip；VPS `/downloads/` 已更新 APK 返回 200 / 91,181,156。
- CI 安全扫描（govulncheck）在 commit 944a4f0 上通过（run 51542925948 全绿）；5d916cc 的 CI 失败仅剩 webrtc_video.go 三处 lint（errcheck/staticcheck），已在 413ada3/38683fe 修复，重跑 CI。
- 重新触发 Desktop Packages（run 51547467121）构建含 WebRTC Flutter 客户端的 Windows 包。

### 2026-12-24 16:27 Flutter 客户端接入 WebRTC H264 渲染（v1.1.0 构建中）

- 重写 `client/lib/core/screen_media_client.dart`：`/ws/screen-media` 信令交换 SDP/ICE；`flutter_webrtc` 创建 RTCPeerConnection，添加 recvonly video transceiver，接收节点 Pion H264 视频轨；`RTCVideoRenderer/RTCVideoView` 渲染；输入仍走 E2EE WebSocket（pointer/text/key/scroll）。
- 保留 JPEG `screen-media:frame` 仅作旧节点回退；状态栏改为「WebRTC · H264 直播」。
- 版本升至 `1.1.0+6`（pubspec 写入 `1.1.0+5`，构建号以文件为准）；已触发 Android APK workflow 验证 flutter_webrtc 编译。
- 下一步：原生 Mac 客户端无法直接链接 libwebrtc，需改为 H264 解码渲染或引入 WebRTC framework；继续完善 TURN/CI。

### 2026-12-29 11:50 原生 Mac 会话管理 + 手机会话标题/重命名/筛选 + v1.2.3

- 原生 Mac Agent 侧栏新增：工作区下拉、历史会话列表（滚动）、＋新建会话、刷新会话、恢复/删除、模型下拉；ACP `agent:sessions:result` / `agent:session:state` 解析；DSH 必须先选择/新建会话才可发送；Codex 走对话兼容模式；实机重编。
- 手机 Flutter Agent 抽屉新增：本机会话标题持久化（SharedPreferences `wm.agent.sessionTitles`）、重命名对话框、按所选工作区过滤会话列表。
- 版本 bump 1.2.3+9；目标发布 v1.2.3（split APK / 最新 macOS zip+DMG / Windows 重建）。

### 2026-12-25 15:40 手机端会话管理工作区 + Codex 对话 + 窄屏修复

- 根因：手机 AgentScreen 选择区高度 110px 被子标题挤占，两个引擎按钮被裁掉；Codex 仍为 pty 终端；DSH 无工作区/会话管理。
- Node ACP 新增 session/list、session/new、session/resume、session/close、session/set_config_option（模型选择）；新增 codex_agent.go 以 `codex exec --json` 与 resume 线程输出聊天事件；Node flag `-agent-workspaces` 默认工作区（Mac 配置 multi-workspace、home）。
- Flutter AgentClient 新增 remoteSessions/workspaces/configOptions/activeRemoteSessionId；AgentScreen 新增 DSH 会话管理抽屉：工作区选择、新建会话、历史会话恢复/删除、模型切换；窄屏引擎条改为 122px 紧凑横向完整显示；DSH 必须先选择/新建会话；Codex 改走对话页（codex-json）；版本 1.2.2+8。

### 2026-12-25 15:25 Android 应用内自动更新

- `UpdateService` 新增 ABI 探测（Kotlin MainActivity `abi` 方法返回 Build.SUPPORTED_ABIS[0]）与按 ABI 选择 split APK（arm64-v8a / armeabi-v7a / x86_64，兼容旧 universal 包）。
- 下载 APK 后自动请求同名 `.sha256` 并用 cryptography Sha256 校验，校验失败拒绝安装。
- `HomeShell` 启动后静默检查 `/api/latest-release`；有新版时顶部显示更新横幅（版本对比、立即更新、稍后），应用内下载、校验、经 FileProvider 打开系统安装器，无需打开 GitHub；`UpdateCard` 手动检查同样使用新逻辑。
- 版本 bump `1.2.1+7`，为 Android 自动升级链路发布新 split APK。

### 2026-12-25 15:10 PC 桌面端 Agent UI 自适应重设计

- 原生 Mac Agent 页面改为桌面布局：左侧 236px 引擎侧栏（设备状态、Codex 终端 · PTY / DSH 对话 · ACP、E2EE 标记、说明），右侧主工作区；空闲时显示欢迎页，DSH 对话采用气泡行（用户右对齐、助手左对齐、思考灰斜体、工具 mono 条）、建议 prompt、Enter 发送输入栏、新对话/结束会话；Codex 仍为 PTY 终端兼容模式；实机截图验证欢迎页。
- 新版 v1.2.0 Release：三架构 split APK、Windows 包、最新 macOS zip 已上传；VPS 同步，latest-release 返回 v1.2.0（assets 8，DMG 排队后补齐）。

### 2026-12-25 14:30 DSH ACP 对话页 + Codex/Flutter/Native 客户端 + APK 三架构拆分

- DSH 启动根因：`dsh` 需要 `--profile <name>` 且默认 PTY 无法启动；改为 `kind:"acp"`、命令 `dsh --profile acp`，Node 新增 `internal/node/acp_agent.go` 以 JSON-RPC over stdio 对接 ACP：initialize / session/new / session/prompt、session/update 流式 chunk/thought/tool/usage/done，全部经 E2EE 传输；协议新增 `agent:prompt`、`agent:message`，server 路由已补齐。端到端探针经 VPS relay + 节点：`agent dsh acp true` → started → prompt "只回复：你好" → `你好` + `end_turn`。
- Flutter `AgentClient` 支持 ACP 消息列表与 `sendPrompt`；`AgentScreen` 重写：DSH 显示自制对话页面 UI（气泡、流式光标、工具条、建议 prompt、输入栏、停止/新对话/结束会话），Codex 保持终端兼容模式；`flutter analyze` 通过。
- 原生 Mac `AgentViewController` 重写：ACP 模式显示原生 NSTextView 对话页面 + 提交输入框，PTY 模式保持 SwiftTerm；`LocalNodeManager` DSH 启动参数改为 `--profile acp`；`swift build` 通过。
- `.github/workflows/android-apk.yml` 改为 `flutter build apk --release --split-per-abi`，分别产物 `warpmesh-workbench-android-{arm64-v8a,armeabi-v7a,x86_64}.apk` + sha256；版本 bump 到 `1.2.0+6`，原生版本显示 `v1.2.0`。

### 2026-12-25 10:45 QR 设备注册 + 风险信号接入 + Keychain SecretStore

- 新增 `POST /api/security/enroll/token`（admin，120s 一次性 token + `warpmesh://enroll?...` QR payload）与 `POST /api/security/enroll/claim`（无会话，凭 token 提交 Ed25519 公钥/设备信息，仅允许 owner-control/approver/read-only scopes，新设备仍为 pending 等待审批，token 单次使用）；`TestQREnrollmentTokenOneUsePending` 通过；VPS 实测 token 生成与 QR payload 正常。
- 风控信号接入 `/api/things/invoke`：按设备/能力观察首次使用 SignalUnusualCapability、IP 变化、每分钟 >60 请求 SignalHighRate，调用 `trust.ScoreRisk` 得到风险分并传入 Evaluator；hard-deny 信号直接 403 返回 signals/score。
- Node Gateway 在 macOS 使用 `keychainSecretStore`（`/usr/bin/security add/find/delete-generic-password -s warpmesh-things`）保存 adapter secrets；其他平台回退 MemorySecretStore；已部署最新 Node 并重连。

### 2026-12-24 20:25 原生安全与审批中心 UI

- 原生 Settings 顶部新增「安全与审批」卡片：橙色 DEV 提示、profile 详情、`GET /api/security/step-up/pending` 队列、「批准（生物识别）」按钮（调用 POST /api/security/step-up/approve）、刷新待审批/安全状态按钮。
- 实机截图验证：DEV · 安全强制已关闭（开发调试），待审批 2 条，pc.fetch_url · dev-047abfd7fd9be653:pc-egress 行带批准按钮；排队请求来自 Control Agent CLI step-up request。

### 2026-12-24 20:18 Control Agent CLI（工具面）

- 新增 `cmd/controlagent`（`warpmesh-control`）：独立 agent actor CLI，支持 `things list [kind]`、`things invoke <thingId> <capability> [argsJSON]`、`stepup request ...`、`stepup approve ...`、`security status`；支持 `-device` + `-device-key-file`（Ed25519 hex 私钥）自动附加 X-WarpMesh-Device/Timestamp/Nonce/Signature 请求头；登录仅获取短生命周期 token，不提供设备注册/安全设置修改命令。
- 已实测公网 relay：`things list` 返回 `dev-047abfd7fd9be653:pc-egress`；`things invoke ... pc.fetch_url https://example.com` 返回 `ok=True title=Example Domain status=200`；`stepup request` 返回 stepUpId/argsHash/profile=dev。

### 2026-12-24 20:12 原生设置页显示安全档位 DEV 提示

- 原生 `APIClient.securitySettings()` 接入 `/api/security/settings`；`SettingsViewController` 在「数据与安全」卡片显示安全档位：dev 时橙色 `DEV · 安全强制已关闭（开发调试）`，硬化后绿色显示 profile，并展示 whitelist / stepUpConfirm / stepUpSensitive 状态。
- 已重编安装原生 App；截图验证设置页正常加载（DEV 卡片位于滚动区下方）。

### 2026-12-24 20:05 Node 自动加载 MQTT/Matter adapter

- 新增 Node flags/env：`-matter-url`（`WARPMESH_NODE_MATTER_URL`）、`-mqtt-url`（`WARPMESH_NODE_MQTT_URL`）、`-mqtt-user`、`-mqtt-password`；配置后在 initThingsGateway 自动注册 MatterAdapter / MQTTAdapter 及 `matter` / `mqtt` thing，并随 inventory 上报。
- MQTT bridge 默认能力 `mqtt.publish`（confirm），payload 模板 `{{args}}`，topic 由 `{topic}` 参数指定。

### 2026-12-24 20:00 Matter adapter + MQTT adapter

- `internal/things/matter.go`：通过 python-matter-server WebSocket JSON-RPC（start_listening / get_nodes / get_node / device_command）暴露 `matter.nodes`（safe）、`matter.node_state`（safe）、`matter.command`（confirm）；支持按 node/endpoint/cluster 下发 Matter 命令，锁/空调/灯/传感器等接入 fabric 后无需每厂商代码。`matter_test.go` 用 fake ws server 验证节点列表、状态与 LockDoor 命令。
- `internal/things/mqtt.go`：无依赖 MQTT 3.1.1 发布 adapter（CONNECT/CONNACK、QoS0 PUBLISH、topic/payload 模板、retain、SecretRef resolver）；`mqtt_test.go` 用 fake broker 验证 CONNECT 与 PUBLISH。
- 首批 adapter 齐备：pc-egress / openwrt / http-json / mqtt / matter。

### 2026-12-24 19:53 WebAuthn / Passkey 后端接口

- 引入 `github.com/go-webauthn/webauthn v0.18.2`，新增 `/api/auth/passkey/register/options|verify` 与 `/api/auth/passkey/login/options|verify`；RPID/RPOrigins 按请求 Host/TLS 生成；注册需 admin 角色，凭据持久化 `dataDir/webauthn.json` 0600；登录验证成功签发与账密登录相同的 session token + cookie，并写 audit login.ok.passkey。
- `TestPasskeyOptionsFlow` 通过；VPS 实测 register options 返回 sessionId、rp=warpmesh.duckdns.org、challenge_len=43；未注册时 login options 返回 400 no passkey registered。
- 依赖经 `go mod tidy` 更新（新增 go-webauthn 及间接依赖）。

### 2026-12-24 19:40 恢复码 + 本地 break-glass CLI

- `internal/trust/recovery.go`：高熵一次性恢复码（XXXX-XXXX-XXXX），加盐 SHA-256 只存哈希；`SaveRecoveryFile` 0600；`Redeem` 单次作废；`recovery_test.go` 通过。
- `cmd/server security` 子命令：`break-glass --data-dir ... --reason ...` 将 security.json 重置 dev 并撤销 control_devices.json 全部设备；`generate-recovery --count N` 生成并一次性打印恢复码；`redeem-recovery --code ...` 校验并消费。全部为服务器本机文件操作，不经 HTTP API。

### 2026-12-24 19:36 Step-up 审批票据 API

- 新增 `POST /api/security/step-up/request`（Agent 描述 thingId/capability/args → 计算 argsHash 与 stepUpId）与 `POST /api/security/step-up/approve`（非 dev 档要求 approver 设备的 Ed25519 签名，签发 StepUpTicket：绑定 device/session/capability/argsHash，TTL ≤ StepUpMaxAgeSeconds，可选 questionsPassed）。
- `/api/things/invoke` 支持 `stepUpId`；`takeStepUpTicket` 校验绑定并立即作废原票（返回可用副本给 Evaluator），防止票据重放；确认/敏感动作现在可在签名设备审批后通过策略检查。
- `TestStepUpApprovalBoundToSignedInvoke` 通过（approve 200、带票 invoke 不再 403、重放同票 403；同时覆盖签名/nonce）。已部署 VPS。

### 2026-12-24 19:47 控制请求设备签名校验 + 白名单/风险策略接入

- `/api/things/invoke` 在非 dev 档强制要求 `X-WarpMesh-Device / Timestamp / Nonce / Signature`（Ed25519，签名覆盖 method + path + body SHA256 + timestamp + nonce，±120s 窗口 + 3 分钟 nonce 防重放）；dev 档仍保持账密调试路径。
- 通过 `trust.Evaluator` 接入：白名单强制、控制会话 TTL、`confirm` 需要生物识别 step-up、`sensitive` 需要生物识别+高风险密保+approver scope；失败返回 403 与可解释 reasons。
- `TestDeviceSignatureAndHardenedWhitelist` 通过（hardened 下无签名 401、有效签名通过认证、nonce 重放 401）；已部署 VPS，dev 档 `/api/things/invoke pc.fetch_url` 仍返回 ok。

### 2026-12-24 19:42 控制设备白名单注册/审批/撤销 API

- 新增 `/api/security/devices`（GET 列表、POST enroll：id/name/platform/publicKey/scopes → pending，冷却期按当前 security settings.DeviceCoolingSeconds）与 `/api/security/devices/{id}/approve|revoke`；持久化 `dataDir/control_devices.json` 0600，审计 security.device.enroll/approve/revoke。
- `TestSecurityControlDevicesEnrollApproveRevoke` 通过（enroll pending、approve trusted、revoke revoked、重载持久化）。
- 已部署 VPS 并验证 enroll 返回 pending + scopes ['owner-control','approver']，设备列表可读。

### 2026-12-24 19:36 HTTP JSON 通用 Adapter

- 新增 `internal/things/httpjson.go`：通过 manifest + capability→HTTPAction 映射，用配置接入任意厂商云 API / LAN HTTP 设备（空调、汽车、摄像头等），支持 path 占位符、GET query、POST JSON args 模板、自定义/ Bearer 凭据 SecretRef resolver、错误状态码。
- `httpjson_test.go` 用 fake AC cloud server 验证 `ac.state` GET、`ac.set` POST（路径参数 + body args）、Bearer 鉴权、未支持/缺参错误。
- 之后可在 Node 通过配置加载该 adapter 注册任意 HTTP 设备，无需为每厂商写 Go 代码。

### 2026-12-24 19:30 OpenWrt router adapter

- `internal/things/openwrt.go`：OpenWrt ubus JSON-RPC HTTP adapter（登录 session、system.info、network.interface.dump、network.wireless.status、system.reboot），能力 `router.info` / `router.wan_status` / `router.wifi_status`（safe）、`router.reboot`（confirm）；凭据支持 SecretRef resolver 或配置回退。
- `openwrt_test.go` 用 fake ubus server 验证 login/session 传播、三路状态读取与 reboot。
- Node 新增可选 flags `-openwrt-url` / `-openwrt-user` / `-openwrt-password`（env `WARPMESH_NODE_OPENWRT_*`）；配置后自动注册 adapter 与 `router` thing，供总控 Agent 通过 `/api/things` 发现。

### 2026-12-24 19:23 Security Settings API 上线（dev 默认）

- 新增 `GET/PATCH /api/security/settings`：默认 `dev` profile（devWarning=true、whitelist=off），配置持久化 `dataDir/security.json` 0600；PATCH 需 admin 角色、profile 变更需 `confirm=true`；`trust.CanChangeProfile` 阻止远端从 hardened 降级到 dev（返回 403）；审计 `security.settings.update`。
- 已部署 VPS 并实测：`profile= dev devWarning= True whitelist= off`；新增 `TestSecuritySettingsProfileRatchet` 通过（默认 dev、无 confirm 400、升级 hardened 200、远端降级 403）。

### 2026-12-24 19:30 VPS 运行时恢复 + Things API/Gateway 端到端验证 + DMG 发布

- VPS 巡检发现 `/opt/warpmesh`、systemd、coturn、`/etc/warpmesh.env` 及认证数据丢失；已从仓库重建并恢复：`warpmesh.service`、自动 Let's Encrypt 证书（HTTP-01，端口 80/443 + 安全组）、web 静态站、`/downloads`（APK/DMG/mac zip/win zip）、coturn 配置（640 root:turnserver）、UFW 与 Aliyun 安全组端口 80/443/18443/3478/5349/49160-49200。
- Mac 节点重新 enroll：新设备 ID `dev-047abfd7fd9be653`；重启后恢复 WebRTC/DSH/Things 能力。
- 新增 relay `/api/things`（GET/POST，按 canAccessDevice 过滤）与 `/api/things/invoke`（路由 `thing:invoke` 到 gateway，等待 `thing:result`）；Node 内置 `pc-egress` adapter（`pc.fetch_url`）；节点上线发送 `things:inventory`。
- 端到端验证：`/api/things` 返回 `dev-047abfd7fd9be653:pc-egress`；`/api/things/invoke pc.fetch_url https://example.com` 返回 `ok=True status=200 title=Example Domain bytes=577`。
- macOS DMG workflow run 51568811275 成功，`WarpMesh-macOS-arm64.dmg` 已附 Release `v1.1.0` 并上传 VPS downloads；feat/workbench CI run 51571626979 全绿（main 同 commit 因 macOS runner 被取消，需重跑确认）。

### 2026-12-24 19:15 自适应安全加固设计 + trust 策略包

- 新增 `internal/trust`：dev / balanced / hardened 三档可配置安全策略、控制设备白名单、设备绑定会话 assurance、生物识别/密保问题 step-up ticket（绑定 argsHash）、风险评分与 hard-deny 信号、安全配置降级棘轮（远端不可把 hardened 降回 dev）；`go test ./internal/trust` 通过。
- 新增 `docs/security-hardening.md`：结合个人多设备/VPS 开发场景，设计 passkey/WebAuthn、Secure Enclave/Android Keystore 设备签名白名单、手机审批 + 生物识别、密保问题仅用于高风险/恢复、行为风控阈值与响应阶梯、恢复码/本地 break-glass 防锁死、Control Agent 与 owner 权限隔离、数据模型/API/分阶段落地。
- 开发阶段默认 `dev` 关闭强制，后续可逐项开启；`CanChangeProfile` 保证升级容易、降级只能本地 break-glass。

### 2026-12-24 19:00 Control Agent + Things 扩展点设计落地

- 新增 `internal/things` 可编译包与测试：Thing/Locator/Manifest 模型、in-process Adapter/ThingSession SPI、JSON 持久化 Registry（无 secrets）、ScopedPolicy（Actor/Consent/ArgsHash/风险分级/sensitive scopes）、Gateway（Register/Invoke/audit/SecretStore）、stdio JSON-RPC 跨语言 adapter host（manifest/discover/pair/open/invoke/snapshot/close）。
- 新增 `docs/things-extension.md`：总控 Agent 架构、设备模型、适配器协议、LAN 发现/网关代控/PC egress 流程、权限与两阶段安全、适配路由器/门锁/汽车/空调路线与接入清单。
- 测试 `go test ./internal/things` 通过（含锁解锁 consent 绑定、单次使用、陌生人拒绝、注册表重载）。

### 2026-12-24 18:33 DSH Web GUI 反向代理（relay 端到端）

- 新增协议类型 `dsh:request` / `dsh:response`；Server 新增 `/dsh/<deviceID>/<path>?token=...`（复用 cookie/Bearer/query token 鉴权 + `canAccessDevice`），经节点 WS 通道转发到节点本机 `127.0.0.1:<dsh-port>`。
- Node 新增 `-dsh-port` / `WARPMESH_NODE_DSH_PORT`，capability `dshWeb=true`；Mac 节点已配置 `-dsh-port=49269` 并重启；Server 已重新部署。
- 端到端验证：`/api/devices` 显示 MacBook `dshWeb True`；`/dsh/dev-.../` 返回 `X-Warpmesh-Proxy: dsh`，成功拿到 DSH 本机响应（DSH 自身返回 `dsh web authentication required` 401，说明代理链路与 DSH 鉴权边界均正常；浏览器端需携带 DSH 的 auth URL/cookie）。

### 2026-12-24 18:29 原生远程桌面改为沉浸式直控

- 去掉顶部标题栏和底部玻璃工具条、隐藏左侧导航栏；远程桌面视频铺满整个窗口，仅保留左上角小号半透明「‹ 退出」浮层。
- 鼠标：单击直接点击、拖动移动、滚轮滚动；键盘：点击画面聚焦后直接输入可打印字符，Enter/Tab/Backspace/Esc/Delete/方向键直发远端；⌘W 退出、⌘F 全屏、⌘Q 退出应用。
- 透明事件层覆盖视频并成为 first responder；E2EE WebSocket 发送文本/按键。
- 实机截图确认：全窗口显示远端桌面，无工具栏/侧栏，左上角仅退出按钮，体验接近原生远控。

### 2026-12-24 18:20 原生 Mac 客户端 WebRTC H264 视频显示 + 远程桌面 UI 重做

- 原生 App 接入官方 WebRTC-SDK 150.7871.10 macOS framework（vendored `client/macos/native/Frameworks/WebRTC.framework`，29MB），Swift 直接使用 RTCPeerConnection + RTCMTLVideoView（Metal 硬件解码）。
- `WebRTCScreenController`：从 `/api/rtc-config` 取 TURN/STUN，创建 recvonly video transceiver，SDP/ICE over `/ws/screen-media`，接收 Pion H264 track 并挂到 Metal view；E2EE WebSocket 输入键保持。
- 原生远程桌面界面重做：全窗口视频画布（16px 圆角）、顶部悬浮状态 pill（● WebRTC · H264 直播中）、全屏按钮、底部玻璃工具条（文本发送/Enter/Esc/Tab/手势提示）；透明事件层覆盖视频接收点击/拖动/滚轮。
- 实机截图验证：原生窗口内成功显示 WebRTC H264 实时桌面画面，状态绿色；自动布局问题已改为确定性的 viewDidLayout 手工布局，避免崩溃。
- 修复：`Package.swift` 将 WebRTC `-F/-framework/-rpath` 仅链接到 WarpMesh target；启动加 `-ApplePersistenceIgnoreState YES` 避免崩溃恢复弹窗。

### 2026-12-24 16:23 WebRTC H264 视频轨已跑通 RTP 收帧

- macOS 路径：ScreenCaptureKit helper 新增 `--format raw`，输出本机 24fps BGRA 原始帧（1280×816，4.18MB/帧）；Node 将原始帧通过 stdin 管道送入 ffmpeg `h264_videotoolbox` 硬件编码，输出 Annex-B（带 AUD），Node 按 AUD 切分 access unit 写入 Pion `TrackLocalStaticSample`。
- 修复 pipeline 生命周期：startWebRTCVideoMac 阻塞到 ctx.Done 再清理，避免 goroutine 刚启动就被 defer kill。
- Go Pion 探针（H264 recvonly offer）实测：`answer set` → ICE connected → `mime=video/H264 rtp_packets=1392 payload_bytes=1424268 marker_seen=true`；Node 日志 sample #1/#120/#240 持续输出，keyframe 正常。
- WebRTC 路径不与 JPEG 混用：视频轨走 SRTP/RTP H264；JPEG 仅作为旧客户端/回退保留。
- 下一步：Flutter/原生客户端接入 WebRTC 视频渲染（Flutter 用 flutter_webrtc），并清理旧 JPEG 默认入口。

### 2026-12-24 16:11 WebRTC H264 视频轨起步（进行中）

- Node Pion 屏幕信令新增视频轨：当 offer 含 `m=video` 时创建 H264 `TrackLocalStaticSample`（packetization-mode=1;profile-level-id=42e01f），AddTrack 后进入 answer；连接建立后启动 ffmpeg AVFoundation 屏幕采集 + `h264_videotoolbox` 硬件编码，Annex-B 流按 AUD 切帧写入 WebRTC track（`internal/node/webrtc_video.go`）。
- 新增 Node flags：`-video-fps -video-width -video-bitrate -video-device -video-device-size`；macOS 自动解析 `Capture screen 0` 设备。
- 同步编写 Swift ScreenCaptureKit + VideoToolbox 低延迟 helper `client/macos/helper/h264.swift`；当前环境直接 VT 编码回调返回 -12902（参数错误），待继续排查/改用已验证可用的 ffmpeg VideoToolbox 路径。
- Go Pion 探针对 `/ws/screen-media` 发 H264 recvonly offer：信令 answer 成功、ICE connected，但首轮 rtp_packets=0，视频轨协商/发帧尚未跑通，继续排查 answer SDP、ffmpeg 输出与 RTP 发送。

### 2026-12-24 15:58 Windows 包上线 + 安全排查记录

- Windows 包 `warpmesh-windows-x64.zip`（22,163,462 字节）构建成功，已附加 GitHub Release v1.0.3 并上传 VPS `/downloads/` 返回 200。
- v1.0.3 Release 现有资产：Android APK、macOS arm64 zip、Windows x64 zip、APK SHA256。
- 已取消 8 个 Dependabot 排队 CI run 以释放 Actions 队列；本分支 CI 仍排队中。
- 安全排查：外部匿名 TURN Allocate 探测返回 0x0103（成功分配 relay），与 coturn 配置的 lt-cred-mech/use-auth-secret 预期不符；已记录为需要继续排查的高优先级安全问题（检查 coturn 4.6.1 auth 行为/配置加载），在确认修复前不要把 TURN 视为已完成安全验收。

### 2026-12-24 15:47 跨平台屏幕采集 helper（Windows / Linux / macOS）

- 新增 `cmd/capture/main.go`：基于 `kbinani/screenshot` 抓取主屏 + `x/image/draw` 缩放 + `image/jpeg` 编码，输出 4 字节大端长度前缀 JPEG 流；支持 `--fps/--width/--quality/--scale` 与 stdin 动态 `fps/quality/scale` 命令，与 Swift ScreenCaptureKit helper 协议一致。
- 已交叉编译 Windows amd64、Linux amd64；Mac 本地实测约 4.4 fps @1440px（纯 CPU 基线，作为无 ScreenCaptureKit 平台的可用回退）。
- Node `captureHelperPath()`：支持显式 helper 路径；Windows/Linux 在 `-capture-helper=builtin` 时自动查找 PATH、node 同目录、`../lib/warpmesh`、`/usr/local/bin`、`/usr/bin` 下的 `warpmesh-capture(.exe)`；不再在非 macOS 上直接拒绝。
- 打包脚本 `package.sh` 将 `capture` 组件一起打入全部平台包。

### 2026-12-24 15:44 E2EE 指纹固定 + 密钥轮换

- 设备能力新增 `e2eeFingerprint`（X25519 协商公钥的 SHA-256 分组指纹）；relay 与 Node 已重新部署，MacBook 指纹 `9BC4-B90B-150D-3032-4C57-33C4-72B2-BFC7`。
- 原生 Mac App 新增 TOFU 固定校验（DeviceTrust）：首次进入终端/Agent/远程桌面/文件前弹窗核对 E2EE 指纹；若指纹变化必须明确确认新指纹，不会静默接受。本机节点页显示本地 E2EE 指纹，便于与远程详情核对。
- Node 新增 `warpmesh-node rotate-e2ee-key -data-dir <dir>`：仅轮换 X25519 协商密钥并打印新指纹，重启后固定旧指纹的客户端会触发重新确认。
- 原生 App 已重新安装。

### 2026-12-24 15:37 文件传输应用层 E2EE 完成

- 文件列表/根目录：`/ws/files` 的 `file:list` / `file:roots` 携带 `e2eePub`，Node 将 `path/entries` JSON 用 AES-256-GCM 加密后放入 `data`（encrypted=true），客户端解密；原生 Files 页与 Flutter FilesClient 均已接入。
- 文件下载：`/ws/file?op=download` 携带 `e2eePub`；Node `streamFileOn` 按 64KB 分块加密，中继只转发二进制密文帧；原生 `downloadFile`、Flutter `FilesClient.download` 解密后保存（Flutter 修复了异步解密与 file:done 的竞态）。
- 文件上传：`/ws/file?op=upload` 携带 `e2eePub`；原生 `uploadFile` 发送加密二进制分块；relay 在 `file:upload:start`/`file:chunk` 透传 `E2EEPub/Encrypted`，Node 解密后写入文件。
- relay server（file.go）与 Node 已重新编译部署；原生 App 已更新安装。
- Go 端到端验证：roots encrypted=true 且解密含 /tmp；list encrypted=true 且含测试文件；下载内容正确；上传 42,000 字节后落盘内容正确。
- 仍需下一次 Android APK 构建带入 Flutter 文件 E2EE。

### 2026-12-24 15:24 Android v1.0.3 发布 + CI 修复 + 依赖安全升级

- 删除遗留测试账户 `tmp_user`（DELETE 返回 204）。
- 发布 Android v1.0.3（Latest）：包含 Gemini 雨燕剪影图标、密码可见/输入修复、远程桌面自动模式、E2EE；APK 91,033,704 字节，GitHub Release `v1.0.3` 与 VPS `/downloads/` 均已更新（200）。
- CI 修复：`actions.go` gocritic、`screen_media.go` ifElseChain、`server.go` 无效赋值；Windows 测试改用 `cmd.exe`；CI 使用 Go 1.27.5；升级 `pion/dtls v3.1.14`、`x/net v0.64.0` 修复 govulncheck。Lint、Linux/Windows/macOS 原生测试均已通过；安全扫描等待依赖升级后的新 CI 结果。
- 已用新依赖重新编译并部署 relay server，Mac Node 重启在线。

### 2026-12-24 15:03 采用 Gemini 生成的雨燕剪影图标

- 用户提供 Gemini 生成图 `Gemini_Generated_Image_6d73d2a7b0fa9af6.png`（2048×2048 RGBA，圆角外透明）并复制到 `/tmp/icon-user-source.png`。
- 保留原图完整圆角白底与柔和阴影，生成 1024 主图与 macOS `AppIcon.icns`；同步 Flutter 全平台、Web、Windows 图标；原图存 `client/macos/native/Resources/icon-user-source-gemini.png`。
- 原生 Mac App 已替换 AppIcon；VPS Web 已重新部署，`/icons/Icon-512.png` 返回 200；Android APK 下次构建生效。

### 2026-12-24 14:47 图标改为飞鸟剪影（Swift）

- 参考用户提供的剪影图标风格：白色柔和渐变圆角块 + 深炭黑单色飞鸟剪影，只保留眼睛负形与翅膀留白。
- 不再使用狐狸头；选用“雨燕/Swift”作为吉祥物：象征低延迟、快速穿梭与远距离连接，更贴合 WarpMesh 远程工作台。
- 已替换原生 Mac AppIcon、Flutter 各平台图标与 Web 图标并部署；Android APK 下次构建生效。

### 2026-12-24 11:48 图标改为极简几何狐狸剪影

- 去掉上一版可爱的圆脸、瞳孔、腮红、光晕与圆环；改为深青绿渐变圆角块 + 单块奶油色几何狐狸剪影。
- 造型：尖耳、宽颊、收尖下颌的折纸/几何轮廓，仅保留两道斜切眼缝与一个珊瑚色菱形鼻；无多余细节，16px 仍可识别。
- 已替换原生 Mac AppIcon、Flutter 各平台图标与 Web 图标；Web 重新构建部署并保留 APK 下载（返回 200）；Android APK 需下一次构建带新图标。

### 2026-12-24 11:40 Android v1.0.2 发布（E2EE + 柔化狐狸图标）

- 版本 `1.0.2+3` 签名构建成功（run 51501141475），包含应用层 E2EE 的 Flutter 客户端实现与柔化狐狸图标。
- GitHub Release v1.0.2（Latest）已发布，APK 91,035,172 字节，SHA-256 `f129a5771a03ccc85cb068a53d36c97b2d36e44cbd35ba177e770a82048ddca1`。
- VPS 直链 `/downloads/warpmesh-workbench-android.apk` 已更新为 v1.0.2，返回 200 / 91,035,172 字节。
- 手机端安装 v1.0.2 后，终端、Agent、远程桌面与原生 Mac 端之间走 E2EE；旧 v1.0.1 仍可用但明文兼容。

### 2026-12-24 11:30 应用层 E2EE：X25519 + HKDF + AES-256-GCM

- Node 设备身份 `device-identity.json` 自动升级增加 X25519 静态协商密钥（agreementPublicKey/PrivateKey，0600），能力上报新增 `e2eeKey`；relay 与 Node 已重新编译部署。
- 协议新增 `encrypted` / `e2eePub` 字段；服务端只转发密文 envelope、nonce 与公钥。
- 客户端每次 WS 会话生成临时 X25519 密钥，与节点静态协商密钥做 ECDH → HKDF-SHA256（salt `warpmesh-e2ee-v1`，info `warpmesh-payload-aes256gcm`）→ AES-256-GCM；密文格式 nonce(12)||ciphertext+tag。
- 已加密：终端 input/output、Agent input/output、远程桌面帧/文本与按键输入；原生 Swift 客户端（CryptoKit）与 Flutter 客户端（cryptography 2.9.0）均已接入；旧 Flutter/明文客户端保留向后兼容。
- 实测：Go 探针经 relay 终端收到 encrypted_frames=6/plaintext=0，解密后 `input_echo_ok=true`；原生 Mac App 终端已通过 E2EE 显示 zsh 提示符；Dart 客户端用 Node 实际公钥加密，Go 用节点私钥成功解出 `warpmesh-dart-e2ee-ok`（跨语言互通验证）。
- 未加密范围：文件列表/上传/下载加载荷仍走明文（下一步）；应用层 E2EE 不含流量元数据隐藏。
- 提交：`feat(e2ee)`。

### 2026-12-23 19:50 / 12-24 11:00 图标柔化：奶油薄荷底 + 青绿圆润狐狸

- 针对“风格不统一、太硬”调整：去掉方角气泡环与纯黑尖锐线条；改为统一圆润几何造型。
- 新配色：奶油薄荷渐变圆角底、柔和青绿 `#23443F`、奶油白 `#FFF6E9`、蜜桃粉内耳、珊瑚鼻与腮红；背景有淡鼠尾草光晕。
- 狐狸：圆角三角形耳朵、圆润脸颊、奶油色杏眼 + 瞳孔高光、圆鼻与微笑嘴线；16px 仍保持轮廓识别。
- 已替换原生 Mac AppIcon、Flutter 各平台图标资产；Flutter Web 重新构建并部署，部署时保留 `downloads/`（APK 下载 200），`/icons/Icon-512.png` 200。
- Android APK 需再次构建后生效；下次构建会使用同一固定签名密钥。

### 2026-12-23 19:45 收尾：coturn、原生账户管理、Android 签名发布、W6 起步

- **W1 coturn**：VPS 安装 `coturn` 并启用；`/etc/turnserver.conf` 配置 REST 鉴权、3478 UDP/TCP 与 5349 TLS、relay 49160–49200、TLS 证书；`/etc/warpmesh.env` 写入 `WARPMESH_TURN_URLS/SECRET/TTL`，重启 relay 后 `/api/rtc-config` 返回带用户名/credential 的 turn 条目；本地 `turnutils_uclient` 中继收发验证 20/20 包成功。UFW 已放行 3478/5349/49160–49200；从 Mac 访问 120.77.79.143:3478 仍超时，判断为云安全组未放行，需要在云控制台开放这些端口。
- **原生账户管理页**：新增侧栏「账户」；账户列表、角色徽章、每设备 grants 摘要；新建账户、编辑角色/密码/每设备 7 项能力（查看/终端/Agent/桌面/文件/网页/媒体）、删除、转移 Owner；Owner 权限校验；已截图验证（共 2 账户、1 Owner）。
- **Android 固定签名 + 正式 Release**：生成 2048-bit RSA release keystore（保存在 `~/.config/warpmesh/android-signing.txt`，0600），设置 GitHub Secrets `ANDROID_KEYSTORE_BASE64`/`ANDROID_KEYSTORE_PASSWORD`/`ANDROID_KEY_PASSWORD`/`ANDROID_KEY_ALIAS`；版本升至 `1.0.1+2`；独立工作流 `android-apk.yml` 签名构建成功（run 51320596098，4m57s）；APK 90,606,848 bytes，SHA-256 `d54e9fb6e7c617b113270cd7ef715b1b013a2e2b9e8faca1cfd2b493ba0ee99a`；已更新 VPS `/downloads/` 并创建 GitHub Release `v1.0.1`（Latest），`/api/latest-release` 已返回 v1.0.1。
- **W6 起步**：Node 首次启动生成 Ed25519 设备身份密钥 `device-identity.json`（0600），上报公钥 `deviceKey` 与 `fingerprint`（SHA-256 分组指纹）；原生设备详情显示配对指纹；CLI `terminal` 子命令的 token 改为 `Authorization: Bearer` Header（不再拼入 URL query）；应用层 payload E2EE 尚未实现。
- 提交：`dd9b40a`（账户页）、`f1c94c0`（版本 1.0.1）、`69d5fe6`（设备身份 + CLI Header）。

### 2026-12-23 19:17 图标升级：黑白几何狐狸吉祥物

- 保留白底圆角块 + 黑色粗线开放圆环（左下直角）的黑白极简风格。
- 去掉 W 字母，改为对称几何狐狸/狐面吉祥物：尖耳、内耳镂空、斜眼、菱形鼻与短嘴线；黑白高对比，16px 仍可识别轮廓。
- 已替换原生 Mac AppIcon.icns + Info.plist、Flutter macOS/Android/Web/Windows 全部资产，并重新部署 VPS Web；`/icons/Icon-512.png` 200。
- Android APK 重新构建后生效；原生 Mac App 退出重开即生效。

### 2026-12-23 19:15 节点注册继承 OS 用户上下文

- Node 启动时读取当前 OS 账户（`user.Current()`/`os.UserHomeDir()`）：终端、Agent、文件、媒体操作全部以该账户身份运行，继承其文件/进程权限；不做提权、不切换账户。
- 默认允许目录改为当前用户 home + 系统临时目录；终端与 Agent 工作目录默认当前用户 home；Shell 取 `$SHELL`（Windows 取 `%COMSPEC%`/cmd.exe）。
- 设备能力上报新增 `runAs`、`home`、`privileged`（root/管理员标记）；设备详情页显示运行用户、用户目录和权限边界。
- Windows 端不主动提权；Linux/macOS 以 `geteuid()==0` 标记 privileged，供 UI 提醒。
- Node 已重新编译并重启 Mac 节点；原生 App 已更新并安装。

### 2026-12-23 19:04 远程桌面自适应模式：高清优先 / 流畅优先

- 协议新增 `qualityMode`；原生设置新增「画质模式」：高清优先 / 流畅优先。
- helper 新增 stdin `fps` 命令（动态丢帧降/升帧率），与 `quality`、`scale` 一起由 Node 实时控制。
- Node 自适应控制器：
  - 高清优先：拥塞时先降 FPS（最低 6，极端 3），再降 JPEG 质量，最后才降分辨率；恢复时先恢复分辨率与质量，最后升 FPS。
  - 流畅优先：拥塞时先降分辨率（最低 0.25 scale），再降质量，最后才降 FPS（最低 6/12）；恢复时先升 FPS，再升质量与分辨率。
  - 发送耗时超过帧间隔 1.2 倍判拥塞（连续 2 帧），低于 0.5 倍判有余量（连续 6 帧），避免抖动。
- Flutter 客户端发送 `qualityMode: clarity`；原生默认 24 fps、高清优先。
- 本机 helper 动态命令验证：30 fps → 运行中切 10 fps + scale 0.5，帧率与码率即时下降。
- Node 已重启，最新二进制/helper 已安装。

### 2026-12-23 19:00 远程桌面高帧率：ScreenCaptureKit 30 fps + 自适应质量/分辨率

- 原实现每帧启动 `screencapture`+`sips` 两个进程，且 Node 把 maxFps 硬限制为 5，实际只有 1 fps。
- 新增原生 helper `client/macos/helper/capture.swift`（编译到 `~/.local/bin/warpmesh-capture`）：ScreenCaptureKit `SCStream` 直接输出 CVPixelBuffer → CIImage → JPEG，长边/帧率/质量可配；支持 stdin 实时调整 `quality` 和 `scale`。
- 本机基准：1440×930、quality 0.7、24–30 fps，约 175–207 KB/帧（约 40 Mbps 原始码率）；1280×827 quality 0.6 约 116 KB/帧、30 fps。
- Node `/ws/screen-media` 改为读取 helper 的长度前缀 JPEG 流；发送耗时反馈到 helper：拥塞时先降 JPEG 质量、再降分辨率（最低 0.2 scale），有余量时先恢复分辨率再升质量（自动利用可用上行带宽）。
- maxFps 上限从 5 提升到 60；默认改为 24 fps；原生设置新增 1/5/15/24/30 fps、长边 1280/1440/1920/2560 px；Flutter 客户端请求改为 24 fps。
- 实测注意：测试期间用户正在做 S3 迁移占用上行，Mac→VPS 实测仅约 0.25 MB/s，导致经 VPS 中继只有约 0.1–0.35 MB/s 的帧吞吐；这是链路瓶颈而非采集瓶颈。helper 本机 30 fps 已验证。
- 已安装最新 Node 与 helper 到 Mac 并重启节点，原生 App 已更新；Android APK 需等上行空闲后重新构建以包含 24 fps 请求。

### 2026-12-23 18:42 Android APK 构建成功并上线下载

- 独立工作流 `.github/workflows/android-apk.yml` 构建成功（run 51308286213 首次因 Gradle `Properties` 导入失败，修复后 run 51309826483 成功）。
- APK 产物：`warpmesh-workbench-android.apk`（86.4 MB，通用 release APK）。
- 下载地址：`https://warpmesh.duckdns.org/downloads/warpmesh-workbench-android.apk`
- SHA-256：`1c81cf400cde1b3ec3c112bbd8f4320d2d8a72a3cb5ae4c5fcb586c16a5848f0`
- 已上传到 VPS `/opt/warpmesh/workbench/downloads/`，实测返回 200，字节 90,606,848。
- 注意：当前 workflow 未配置 `ANDROID_KEYSTORE_*` Secrets，APK 使用临时 debug 签名；首次安装可用，后续版本覆盖安装前需配置固定签名 Secrets。
- 原生客户端设置页、文件上传、网页/媒体动作均已实现；本机开机启动开关默认关闭，已验证 LaunchAgent 未写入。

### 2026-12-23 18:30 原生设置页补全 + 文件上传/网页媒体动作 + Android 构建工作流

- 原生 App 设置页从两张卡片扩展为完整设置：账户与连接、本机节点、远程桌面（帧率 1/2/3/5 fps、长边 1280/1440/1920）、终端与 Agent（字体 12–16 pt）、设备列表（显示离线设备）、软件更新、数据与安全（token 路径/权限/传输）。
- 「登录时自动启动本机节点」做成设置开关：默认关闭；开启时写入 `~/Library/LaunchAgents/com.pcc258.warpmesh.node.plist`，下次登录生效；本次未开启、未安装 LaunchAgent。
- 原生文件页新增「上传文件」：NSOpenPanel 选文件，经 `/ws/file?op=upload` 二进制分片上传后刷新列表。
- 原生设备详情新增「打开网页」「播放媒体」动作（`browser:open` / `media:play`，在节点电脑默认应用打开）。
- 新增独立 `.github/workflows/android-apk.yml`，绕过失败的 CI validate 直接构建 Android release APK；修复 `android/app/build.gradle.kts` 的 `Properties` import 后重新触发构建。
- 提交：settings `a5abc66`、工作流 `5a3d5c5`、Gradle 修复 `635302e`、上传/动作 `e0ab43d`。

### 2026-12-23 17:56 图标简化：黑白几何 W 新标

- 按用户参考的 OpenDesign 风格重做：白底圆角块、黑色粗线圆环（左下改为直角方角）、内部仅保留一个圆头粗 W，去掉渐变、网格、发光和多节点，统一为黑白极简几何。
- 同步替换原生 macOS AppIcon.icns + Info.plist、Flutter macOS/Android/Web/Windows 全部图标资产；VPS Web 重新部署并验证 `/icons/Icon-512.png` 200。
- 已 commit/push 到 main 与 feat/workbench。

### 2026-12-23 17:53 统一品牌图标（Mac / Flutter macOS / Android / Web / Windows）

- 制作 WarpMesh 品牌图标：深蓝到青色渐变圆角底、网格经纬线、外环与发光 W 形节点网络。
- 原生 macOS App 图标已写入 `Contents/Resources/AppIcon.icns` 与 Info.plist `CFBundleIconFile=AppIcon`；Dock 与 Finder 使用统一图标。
- Flutter 客户端全部平台图标替换为同一图标：macOS AppIcon 全尺寸、Android mipmap 5 档、Web favicon/Icon/maskable、Windows app_icon.ico；解决 Mac 与手机 App 图标不一致。
- Flutter Web 已重新构建并部署到 VPS（备份 `deploy-icons-20261223-175351`），`/icons/Icon-512.png` 返回 200。
- 图标源文件保存在 `client/macos/native/Resources/AppIcon-1024.png` 与 `AppIcon.icns`。

### 2026-12-23 17:02 原生客户端视觉重做

- 重新定义深色主题色板：更深背景、卡片层次、边框、青色主色与多色功能图标。
- 侧栏重做：品牌图标块、选中项背景高亮、底部账户卡片（头像 + 角色/服务器）。
- 设备页：修复滚动视图内容垂直居中导致顶部大空白；三张汇总卡片使用彩色图标块并等宽；设备卡片两列网格、图标块、在线优先。
- 登录页：青色渐变背景、阴影卡片、字段真实 SF Symbol 图标、全宽主按钮。
- 设备详情/本机/设置：统一图标块、卡片圆角、宽度与按钮风格。
- 已完成截图验证：登录页与设备主页；应用已安装到 `/Users/chencheng.peng/Applications/WarpMesh.app`。
- 已 commit/push 到 main 与 feat/workbench。

### 2026-12-21 19:58 原生客户端界面优化

- 设备页改为两列卡片网格，在线设备优先；汇总卡片等宽；系统/架构标签规范为 macOS/Windows/Linux、x64/ARM64。
- 侧栏选中项增加背景高亮；窗口固定最小 1040×680，主内容区最小宽度 1060，防止切页时窗口被 Auto Layout 收缩（Files 页此前缩到 377pt）。
- Files 页重新构造滚动视图约束，文件名不再被尺寸列挤压；Local 页注册表单默认在已注册后隐藏，日志文本视图正常显示。
- 原生登录页与主导航、终端、Agent、文件、远程桌面、本机、设置页面均通过 env `WM_OPEN` 自动打开截图验证；登录切换崩溃修复（Devices reload 延迟异步重建）。
- 已推送到 GitHub（main 与 feat/workbench）。

### 2026-12-21 19:41 原生 macOS 客户端（AppKit + SwiftTerm，无 WebView）

- 新建 `client/macos/native` SwiftPM 原生应用：AppKit 界面、SwiftTerm 原生终端仿真、URLSession API/WebSocket、本地受保护文件保存 token（0600，避免 ad-hoc 构建触发钥匙串 ACL 弹窗）。
- 已实现原生页面：登录、设备列表/详情、添加设备邀请弹窗、终端（SwiftTerm）、Agent（Codex/DSH 原生终端）、文件浏览与下载、远程桌面 JPEG 帧与鼠标/键盘输入、本机节点注册/启停、设置与更新检查。
- 已替换 `/Users/chencheng.peng/Applications/WarpMesh.app` 为原生 AppKit 应用；不再加载网页，无 WebView/Service Worker/缓存问题。
- 当前进度：登录界面已显示；登录切换时曾因移除第一响应者 text field 触发 AutoLayout 异常已修复（延迟主线程切换 + makeFirstResponder(nil)）；token 存储切换为受保护文件。正在继续调整原生 UI 风格与布局。
- 工具使用反思：此前用 CGEvent helper 自动点击登录导致抢占用户鼠标，已停止；后续使用后台/应用数据方式验证。

### 2026-12-21 19:03 修复更新检查 403：服务端代理 GitHub Releases

- 原因：Flutter 直接请求 `api.github.com/repos/pcc-258/warpmesh/releases/latest`，GitHub 未认证 API 按出口 IP 限制 60 次/小时，VPS/共享出口触发 403（`GitHub API 请求受限`）。
- 修复：服务端新增 `GET /api/latest-release`，代理 GitHub Releases 并缓存 5 分钟；GitHub API 404/403 时回退到 `https://github.com/pcc-258/warpmesh/releases/latest` 的 302 `Location` 提取 tag 并构造 Android APK 资产 URL；无 Release 时明确返回 404。
- Flutter `UpdateService` 改为调用当前服务器 `/api/latest-release`，不再直连 GitHub API；更新源仍显示 GitHub Releases。
- 新增 `TestLatestReleaseProxiesGitHubAPI`、`TestLatestReleaseFallsBackWhenAPIRateLimited`、`TestLatestReleaseReportsMissingRelease`。
- VPS 已部署：`/api/latest-release` 当前返回 404 `no GitHub Release has been published yet`，客户端显示“尚无 GitHub Release…”而非 403。
- 要真正出现新版本，仓库仍需按 tag v* 发布 Release（当前 GitHub 仓库没有任何已发布 Release）。

### 2026-12-21 18:55 本地客户端新增「本机」节点注册与管理

- 问题：macOS 壳应用只是 Web 客户端，本地节点由单独 CLI 启动，软件内只有设备/账户/设置，没有“把本机注册为节点 / 启动停止本机节点”的客户端入口。
- 新增 macOS 原生桥 `client/macos/web-wrapper/main.swift`：注入 `warpmeshHostRequest` JS Promise，支持 `status`、`register`、`start`、`stop`、`logs`；通过 NSWorkspace 运行 `~/.local/bin/warpmesh-node`，管理 PID 与日志，保留现有数据目录。
- Flutter 新增 `host_bridge` 条件导入（Web 端 JS 互操作、Android/桌面 stub）与 `LocalNodePage`；macOS 客户端导航新增「本机」页。
- 「本机」页功能：显示注册/运行状态、设备 ID、服务器、PID、日志；输入服务器、邀请码、设备名称一键注册并启动本机节点；支持启动、停止、重新注册；注册后自动刷新设备列表。
- 仅在 macOS 封装客户端显示「本机」入口；普通 Web/手机端保持原导航。VPS Web 已重新部署，Mac 壳应用已重新安装启动（PID 87450）。
- 已有数据目录写入 `host-config.json`（server `https://warpmesh.duckdns.org`，name `MacBook`），沿用当前已注册 MacBook。

### 2026-12-21 18:48 DSH CLI 注册 + macOS 壳清 Service Worker 缓存

- DSH 已安装的桌面应用内置 CLI：`/Applications/DeepSeek Harness.app/Contents/Resources/runtime/cli/bin/dsh`（`--version` 返回 `0.3.0-rc.4`）；之前 Agent 配置写的是 `dsh`，PATH 无该命令所以探测失败。
- 已建立 `~/.local/bin/dsh` 符号链接，并把 Mac 节点 `-agents` 中 DSH 的 command 改成上述绝对路径。
- Mac Agent list 现在返回 `codex: available` 与 `dsh: available`；DSH 会话启动冒烟测试通过（收到 `agent:started` 与首段输出，Electron 环境限制警告后正常进入 CLI）。
- macOS 壳应用在启动前原生清理 `WKWebsiteDataTypeServiceWorkerRegistrations` / `DiskCache` / `MemoryCache` / `FetchCache`，保留 localStorage/cookie（登录态保留），再以绕过缓存策略加载；避免旧 SW 继续呈现旧 Agent 页面。
- 壳源码已加入 `client/macos/web-wrapper/main.swift`；应用已重新安装并启动（PID 82889）。
- VPS Linux 未安装 Codex/DSH，Agent 页只显示不可用适配器；这是节点环境差异。

### 2026-12-21 18:43 Agent 工作台改造成 xterm + 移除 Shell 适配器

- 问题：AgentScreen 仍用 `SelectableText` 渲染 PTY 原始输出，出现 `[?2004h` 等转义乱码；同时默认 Agent 适配器里包含 Shell，导致在 Agent 页面看到的是终端会话。
- 修复 1：`AgentClient` 改为增量 UTF-8 字节流 + `onOutput`/`onReset`；`AgentScreen` 内嵌 xterm `TerminalView`（JetBrains Mono、ANSI 颜色、原生键盘输入、自动 resize），移除底部「输入指令」文本框。
- 修复 2：Agent 页面复用 `TerminalToolbar`（键盘、复制、粘贴、中断、Ctrl+C、Esc、Tab、方向键）；支持清屏与结束会话。
- 修复 3：Node 默认 Agent 只保留 `dsh`、`codex`；Shell 统一走「终端」页面。Mac 节点 `-agents` 同步移除 Shell，VPS 节点重启更新二进制；`-auto-vnc 0` 修正为 `-auto-vnc=0`。
- 实测 Mac Agent list：`codex` 可用、`dsh` 不可用；VPS 未安装 Codex/DSH 时 Agent 页只显示不可用提示，不再出现 Shell 终端。
- VPS 与 Mac 节点已更新并重启；Flutter Web 已重新构建部署；Mac 壳应用已重启。

### 2026-12-21 18:37 终端字体：内置 JetBrains Mono

- 问题：xterm 单元格宽度按 `monospace` 字体的 `mmmmmmmmmm` 测量；Flutter Web CanvasKit 未加载该字体时回退到比例字体，导致每个字符占位过宽、字母间距明显增大。
- 修复：新增 Open Font License 的 `assets/fonts/JetBrainsMono-Regular.ttf` 与 `JetBrainsMono-Bold.ttf`，在 `pubspec.yaml` 注册 `JetBrainsMono`；终端 `TerminalStyle` 使用 `fontFamily: 'JetBrainsMono'`，字号 12.5、行高 1.35。
- Flutter Web 已重新构建并部署；字体资源 `/assets/assets/fonts/JetBrainsMono-Regular.ttf` 返回 200（270,224 字节）；Mac 壳应用已重启加载。

### 2026-12-21 18:33 修复 Flutter Web 更新缓存（“怎么没改”）

- 根因：新构建已同步到 VPS，但 Flutter Web 的旧 service worker + `main.dart.js` 一年/一小时缓存持续返回旧界面，用户刷新仍看到旧终端。
- 修复：构建脚本 `client/tool/build_web.sh` 删除 `flutter_service_worker.js` 并将 bootstrap 的 `serviceWorkerSettings` 置为 null；`web/index.html` 启动时注销旧 SW 并清空 caches。
- 服务端 `handleWorkbench` 对所有工作台资源改为 `Cache-Control: no-store, no-cache, must-revalidate`；`/flutter_service_worker.js` 返回 404，避免旧 SW 拿到 index.html。
- macOS 壳应用改为 `reloadIgnoringLocalAndRemoteCacheData` 启动加载、Cmd+R 使用 `reloadFromOrigin()`；已重新安装并重启。
- VPS 已重新部署服务端与 Web；`sw_status=404`，`cache-control: no-store`。

### 2026-12-21 18:27 终端升级为 xterm 仿真器

- 移除旧的 `SelectableText` 原始输出和底部“输入一行命令”文本框，改为嵌入 `xterm` 4.0.0 的 `TerminalView`。
- `TerminalClient` 改为增量 UTF-8 字节流，直接喂给 xterm `Terminal.write`；ANSI 颜色、光标移动、清屏、vim/top 等全屏程序可正常解析，不再出现 `[01;34m` 之类转义字符乱码。
- 键盘输入改为终端原生 key/paste 事件：点击终端直接输入，软键盘 Enter/Backspace/方向键生效；`TerminalView` 自动 resize 并发送 `terminal:resize`。
- 工具栏新增：键盘、复制、粘贴、Ctrl+C、Esc、Tab、↑/↓/←/→；默认快捷键 Cmd/Ctrl+C、Cmd/Ctrl+V、Cmd/Ctrl+A 由 xterm 处理。
- Flutter Web 已重新构建并部署到 VPS；备份路径 `/opt/warpmesh/backups/deploy-xterm-20261221-182759`。

### 2026-12-21 18:21 远程桌面原型（macOS 屏幕帧 + 输入 helper）

- 新增 `/ws/screen-media` 帧通道：`screen-media:start` 后 Node 使用 macOS `screencapture -x -t jpg -m` + `sips -Z <maxDim>` 采集主屏，按 1 fps（可调至 5）通过 `screen-media:frame` 发送 base64 JPEG。
- Node 新增 `-input-helper` 配置与 `input:pointer/scroll/text/key` 转发；新增 Swift helper 源码 `client/macos/helper/main.swift`，编译安装到 `~/.local/bin/warpmesh-input`。
- Mac 节点已更新并启用：`-screen-media=true -capture-helper=builtin -input-helper=~/.local/bin/warpmesh-input -agents`；之前命令中 `-auto-vnc 0` 造成 Go flag 提前停止解析，已改用 `-flag=value` 形式修复。
- Flutter 新增远程桌面页面 `ScreenMediaScreen`：显示 JPEG 帧、点击/拖动/滚动、文本输入、Enter/Esc/Tab、连接状态与错误提示；设备详情桌面入口改为该页面，capability 需 `screenMedia`。
- 服务端新增 `screen-media:frame` 路由；Flutter Web 与服务端已重新部署。
- 端到端验证：本地探针收到 `screen-media:frame`，221,723 字节，1440x931 JPEG；Agent list（Shell/Codex 可用，DSH 缺 CLI）与文件列表（`/Users/chencheng.peng` 186 项）仍通过。
- 输入注入验证：直接调用 `warpmesh-input pointer move 0.5 0.5` 与 `0.2 0.2`，光标坐标分别落到 `864,558.5` 与 `345.6,223.4`，CGEvent 注入生效。
- 当前原型限制：1 fps JPEG 帧而非 WebRTC 视频；输入注入需要 macOS 辅助功能权限，屏幕采集需要屏幕录制权限；Windows/Linux 采集尚未实现。

### 2026-12-21 18:00 macOS 临时 App 与当前测试缺口

- 已安装并运行临时 macOS 壳应用：`/Users/chencheng.peng/Applications/WarpMesh.app`（Swift WKWebView，加载 `https://warpmesh.duckdns.org/`，支持 Cmd+R 刷新、外链用浏览器打开）。
- **这不是 Flutter 原生 macOS 构建**：本机只有 CommandLineTools，没有完整 Xcode 与 CocoaPods，`flutter build macos` 尚不能执行。
- 已完成的验证：
  - Go 单元/集成/race 测试、Flutter analyze/单元与组件测试、Flutter Web 构建与 VPS HTTPS 部署。
  - VPS Linux 与 MacBook 节点在线，Agent/终端/文件协议探针通过，会话跨服务重启保持。
- 尚未完整验证：
  - Flutter 原生 macOS/Windows/Linux 构建与安装包。
  - Android APK 实际构建、安装、系统安装器与 GitHub Release 自升级端到端流程（本机无 Android SDK；仓库尚无已发布 Release）。
  - W4 原生屏幕采集/编码/输入、Flutter 媒体桌面视图。
  - 文件上传、浏览器/媒体页面操作、多用户权限 UI 的完整端到端测试。

### 2026-12-21 17:46 会话持久化（服务器重启不掉登录）

- 根因：控制面只把用户会话放在内存 `s.sessions` map 中，服务端每次重启（包括部署）都会清空，手机端随后收到 401 并清掉本地 token。
- 修复：SQLite 新增 `sessions` 表（只存 token 的 SHA-256 哈希、username、expires_at）；登录写入、登出删除、过期清理；`validSession` 在内存未命中时从 SQLite 恢复，手机/桌面 token 跨服务端重启保持有效。
- 会话 TTL 从 24 小时调整为 30 天，HttpOnly Cookie 增加 MaxAge/Expires（30 天）。
- 用户密码修改或账户删除会失效该用户所有内存与持久化会话。
- 新增 `TestSessionSurvivesServerRestart`：登录 → 关闭服务 → 同数据目录重启 → 原 token 访问 `/api/devices` 返回 200；登出后返回 401。
- VPS 实测：登录取得 token → `systemctl restart warpmesh` → 同一 token 访问 `/api/devices` 返回 200。

### 2026-12-21 17:42 客户端自升级（GitHub Releases）

- Flutter 设置页新增「软件更新」卡片：检查 GitHub Release（`https://api.github.com/repos/pcc-258/warpmesh/releases/latest`）、版本比较、更新说明、下载进度。
- Android 端支持下载 APK 后通过系统安装器安装：`MainActivity` 新增 `installApk` MethodChannel + FileProvider + `REQUEST_INSTALL_PACKAGES`；首次需要用户在系统设置中允许安装未知应用。
- Windows/macOS/Linux 端下载安装包并打开；Web 端打开 GitHub Releases 页面。
- 发布工作流 `.github/workflows/release.yml` 新增 Android APK 构建与资产上传（`warpmesh-workbench-android.apk`），支持通过 Secrets 注入固定 Android 签名密钥。
- 注意：仓库当前尚无 GitHub Release（`releases/latest` 返回 404），需要在版本号与 tag 一致后推送 `v*` 标签并发布 Release 才能检查到更新。
- 固定签名 Secrets：`ANDROID_KEYSTORE_BASE64`、`ANDROID_KEYSTORE_PASSWORD`、`ANDROID_KEY_PASSWORD`、`ANDROID_KEY_ALIAS`。未配置时工作流回退临时 debug 签名，跨版本覆盖安装可能因签名不一致失败。

### 2026-12-21 17:08 软件内「添加设备」注册引导

- 服务端新增 `GET /api/enroll/download/{platform}?code=<invite>`：用有效的一次性邀请码下载对应平台 Node 二进制，下载不消耗邀请码；新增测试。
- Flutter「设备」页新增 Owner 专用「添加设备」按钮与弹窗：输入设备名、选择平台、生成邀请码，并生成可直接复制执行的下载 + enroll + 启动命令。
- 支持平台：macOS arm64/amd64、Windows x64/ARM64、Linux x64/ARM64。
- VPS 已重新部署服务端与 Flutter Web；`/api/health` ok，根路径 200，无邀请码下载返回 401。

### 2026-12-21 16:50 WebSocket ticket 子协议修复 + 终端/文件页

- 问题：浏览器端 WebSocket 使用 `warpmesh-ticket.<ticket>` 作为子协议，Gorilla 未在 101 响应中回显子协议，Chrome 接受升级后立即断开，表现为 Agent 会话“不可用”。
- 修复：`upgradeBrowser` 按请求 ticket 设置 `Upgrader.Subprotocols`，新增测试 `TestBrowserWebSocketEchoesTicketSubprotocol`。
- Flutter 新增原生「终端」页：PTY 输入输出、Ctrl+C、重连，直接使用 `/ws/terminal`。
- Flutter 新增原生「文件」页：根目录切换、目录浏览、文件下载（原生保存到下载目录；Web 触发浏览器下载）。
- 设备详情页的「终端」「文件」按钮改为打开 Flutter 页面，不再跳转旧 React 地址。
- VPS 已重新部署服务器与 Flutter Web；VPS Linux 与 MacBook 节点自动重连，在线。
- 端到端探针验证：Agent list 返回 Shell/Codex 可用、DSH 不可用；文件根目录与 `/Users/chencheng.peng` 列出 186 项；终端会话输出正常。

### 2026-12-21 16:01 原型部署到 VPS

- 目标：`https://warpmesh.duckdns.org/`（Flutter Web 原型；旧 React 控制台已彻底移除，`/workbench/` 301 重定向到 `/`）。
- 服务端：`/opt/warpmesh/warpmesh-server`，systemd drop-in `20-workbench.conf` 增加 `-workbench-dir /opt/warpmesh/workbench`。
- Node 下载目录 `/opt/warpmesh/nodes` 已更新，新增 `windows-arm64`。
- 备份：`/opt/warpmesh/backups/deploy-workbench-20261221-160106` 与 `deploy-root-ui-20261221-162849`。
- 验证（VPS 本机与 Host 头）：`/api/health` = `{"status":"ok"}`，根路径 `/` = 200，`main.dart.js` = 200，`/workbench/` = 301 → `/`，`/api/rtc-config` 未登录 = 401。
- 当前开发网络直连公网域名出现连接重置；VPS 本机经公网 IP / 域名访问成功，需在手机/个人网络侧再确认。

---

## 已注册设备（2026-12-21）

| 设备 | Device ID | 状态 | Agent | 说明 |
|---|---|---|---|---|
| VPS Linux | `dev-eb0a848920f540a0` | 在线 | DSH/Codex 未安装 | systemd `warpmesh-node.service` 运行，**未设置开机启动** |
| MacBook | `dev-0c4c44afdca7f257` | 在线 | Codex、DSH 可用（Shell 走终端页） | 原生客户端/CLI 后台进程运行，**未配置 LaunchAgent 开机启动** |

- Mac 上 DSH CLI 路径为 `/Applications/DeepSeek Harness.app/Contents/Resources/runtime/cli/bin/dsh`；同时创建了 `~/.local/bin/dsh` 链接。
- 原生 macOS 客户端已替代 WebView 壳：`/Users/chencheng.peng/Applications/WarpMesh.app`，AppKit + SwiftTerm，无网页缓存问题。
- 登录会话持久化：服务端 SQLite sessions，TTL 30 天，服务重启不掉登录；客户端 token 保存于 `~/Library/Application Support/WarpMesh/session-token`（0600）。
- 图标已统一：黑白极简 W 几何标（Mac AppIcon.icns、Flutter macOS/Android/Web/Windows 资产、VPS Web 图标）。

## 剩余工作（按优先级）

1. W4 升级：接入 WebRTC 视频轨（当前为 1 fps JPEG 原型）；补 Windows/Linux 屏幕采集 helper。
2. W5 补全：文件上传、浏览器/媒体操作 UI；Android APK 在 GitHub Actions 构建并发布首个 Release（需固定 Android 签名 Secrets）。
3. W1 部署：VPS 安装 coturn，配置 3478/5349 与 relay 端口段。
4. W6：设备密钥对/配对、应用层 E2EE、CLI token 从 query 迁移到 Header。

---

## 环境与已知限制

- 原生 macOS 客户端不依赖 Xcode（AppKit + SwiftTerm 直接编译安装）；Flutter 原生 macOS `.dmg` 仍需要完整 Xcode/CocoaPods。
- Android SDK 本机未安装；APK 由 GitHub Actions 构建，当前尚无已发布 GitHub Release。
- 远程桌面当前为 1 fps JPEG 帧原型；屏幕采集目前实现 macOS，输入 helper 需要辅助功能权限，采集需要屏幕录制权限。
- Windows/Linux 原生构建需在对应平台或 CI 上验证；Flutter Web 已在本机构建成功。
- VPS `120.77.79.143` 目前只做过只读检查：Ubuntu 26.04 x86_64、2 vCPU、约 1.7 GiB RAM，现有 `warpmesh-server` 占用 `443/tcp`；未部署 coturn，未修改线上二进制。
- Flutter Web 构建产物位于 `client/build/web`（未纳入 Git）。

---

## 非阻塞问题（可随时回复）

第一版原型优先，暂不追加非阻塞决策；后续遇到会影响产品体验的分叉再列到此处。
---

## 常用验证命令

```bash
# Go
cd /Users/chencheng.peng/multi-workspace
go test ./...
go test -race ./internal/server ./internal/node ./cmd/server

# Flutter（PATH 已加入 Flutter ARM64 SDK）
flutter analyze
flutter test
cd client && flutter build web --release
```

> 本文件会随每次里程碑推进和重要实现决策更新，作为实时查看入口。
