# WarpMesh Workbench 实施计划

## 原则

- 增量改造现有 WarpMesh；不重写控制面、认证、Node 注册、文件、PTY、审计。
- 每个阶段都必须保持 `go test ./...` 通过。
- 先打通纵向切片，再扩展平台采集。安全默认值从一开始落实。
- PWA/Flutter Web 先提供可用人工入口；原生客户端与远程桌面随后接入同一协议。

## 阶段

### W0 设计落地与工作分支

- [x] 创建 `docs/workbench/` 实现依据。
- [x] 在 `feat/workbench` 分支开发。
- [x] 初始化 Flutter 客户端工程（`client/`），覆盖 Android/Windows/macOS/Linux/Web。
- 验收：文档、平台矩阵、决策记录齐全；现有 Go 测试保持通过。

### W1 自有 STUN/TURN 与动态 ICE

- [x] `server.Config` 增加 STUN/TURN 配置与 TTL。
- [x] `GET /api/rtc-config`（用户认证）与 `GET /api/node-rtc-config`（设备认证）返回临时 ICE 配置。
- [x] `cmd/server` 增加命令行/环境变量参数。
- [x] Node 连接时拉取 ICE 配置并缓存；`iceServers()` 使用动态配置。
- [x] 删除 Node 与 Web 中公共 STUN 默认值。
- [ ] 部署文档补充 coturn 配置与端口（服务器与 Flutter Web 已部署，coturn 待部署）。
- 验收：强制中继可连通；抓包看到 TURN/SRTP 密文；无第三方 STUN 请求。

### W2 Agent 网关（首个核心纵向切片）

- [x] 协议新增 `agent:*` 消息与 `AgentInfo`。
- [x] Node 泛化进程会话（Unix PTY / Windows ConPTY），支持 argv/cwd/env。
- [x] Node 内置 `shell` 适配器，并探测 `dsh`、`codex`。
- [x] Node 处理 `agent:list/start/input/resize/interrupt/close`。
- [x] 服务端新增 `/ws/agent`、WS ticket kind `agent`、路由与审计。
- [x] Flutter 客户端新增登录、设备列表、设备详情、Agent 会话页面、设置页。
- 验收：手机/桌面客户端可在 Mac、Windows、Linux VPS 上启动 shell/dsh/codex（若安装），输入输出流式回传，关闭会话后进程退出。

### W3 权限模型增强

- [x] Owner 唯一性约束与转移流程。
- [x] 设备授权扩展为服务/动作级。
- [x] 管理端用户编辑 UI 支持细粒度授权。
- [x] 服务端测试覆盖越权访问。
- 验收：普通用户按授权访问指定设备指定能力；Owner 拥有全部能力。

### W4 远程桌面媒体

- [x] `screen-media` 协议与 capability 配置（`-screen-media`、`-capture-helper`）。
- [ ] Go Node 接入平台采集 helper 与 Pion 视频轨（Pion 信令与 DataChannel 骨架已完成）。
- [ ] 输入通道与坐标映射（输入协议与 DataChannel 骨架已完成，平台注入器待接入）。
- [ ] Flutter 客户端 `RTCVideoRenderer` 渲染与触摸/键鼠控制。
- [ ] VNC/noVNC 回退保留。
- 验收：macOS 与 Windows 720p15 可用；中继模式码率受限；输入可用；VNC 仍可手动切换。

### W5 文件、浏览器、媒体与 Web

- [ ] 文件下载/上传在 Flutter 客户端接入。
- [ ] `browser.open` / `media.play`。
- [x] Go 服务端支持 `-workbench-dir` 在根路径 `/` 托管 Flutter Web（静态资源与 SPA 回退；`/workbench/` 重定向到 `/`）。
- [x] Flutter Web 实际构建并部署到 VPS（`https://warpmesh.duckdns.org/`）。
- [ ] 设置页：常驻/开机启动、VNC 回退、中继偏好、剪贴板预留。
- 验收：无桌面 VPS 通过浏览器使用 Agent、文件、终端；媒体可在目标机播放并远程查看。

### W6 安全增强

- [ ] CLI token 从 URL query 迁移到 Header。
- [ ] 设备密钥对与 QR/SAS 配对（按威胁模型）。
- [ ] 应用层 E2EE / Noise 载荷加密。
- [ ] 登录 token 安全存储、会话撤销、审计完善。
- 验收：缺权限访问被拒绝；中继抓包无业务明文；撤销后旧会话断开。

## 测试矩阵

| 类别 | 用例 |
|---|---|
| Go 单元 | 协议编解码、ICE 凭据、权限、Agent 会话生命周期 |
| Go race | `go test -race ./...` |
| WebRTC | LAN 直连、公网直连、强制 TURN、网络切换 |
| Agent | shell、dsh、codex；输入、中断、关闭、断线 |
| 安全 | 错 token、过期 ticket、越权设备、过期 TURN 凭据、路径穿越 |
| 平台 | Windows amd64/arm64、macOS arm64、Linux amd64/arm64、Android 真机、Flutter Web |

## 当前进度

- W0 文档与 Flutter 客户端工程已完成。
- W1 后端与 Web 动态 ICE 配置已完成；W2 的协议、Node/Server Agent 会话后端、Flutter 登录/设备/Agent UI 已完成。
- Go 侧新增 `/ws/agent` 路由测试、Node 进程会话测试、Flutter Web 静态托管测试与 TURN 凭据测试；Go 测试保持通过。
- W3 已完成：唯一 Owner（`admin`）、`grants` 细粒度授权（`device.view/terminal/agent/desktop/files/browser/media`）、`/api/user-capabilities`、`POST /api/users/{username}/transfer-owner`、Flutter「账户」页与测试。
- 用户已确认：权限不拆 view/input；不保留旧 `deviceIds` 兼容；先用第一版原型跑起来。
- 下一步：W4 `screen-media` 采集 helper 与 Pion 视频轨、Flutter 媒体桌面视图；继续 W5 文件页/VPS 部署。
