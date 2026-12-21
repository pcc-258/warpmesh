# 决策记录

| ID | 决策 | 状态 |
|---|---|---|
| ADR-001 | 服务端与 Node 保持 Go；Node WebRTC 使用 Pion；不引入 Go 侧 libwebrtc | 已锁定 |
| ADR-002 | 客户端使用 Flutter 一套代码覆盖 Android/Windows/macOS/Linux/Web | 已锁定 |
| ADR-003 | 客户端通过 `flutter_webrtc` 使用原生 libwebrtc（移动/桌面）或浏览器 WebRTC（Web） | 已锁定 |
| ADR-004 | 平台范围：Android minSdk 26；Windows 10 1809+/11 amd64+arm64；macOS 13+ arm64；Linux 桌面 amd64/arm64；Linux VPS 通过 Web | 已锁定 |
| ADR-005 | 手机只作为控制端，不作为 Host | 已锁定（按需再评估） |
| ADR-006 | 远程桌面主路径改为原生采集 + WebRTC 视频轨；VNC/noVNC 保留为回退 | 已锁定 |
| ADR-007 | TURN 使用 coturn；服务端下发短时凭据；现有 WSS 中继保留为最后后备 | 已锁定 |
| ADR-008 | v1 不做剪贴板同步；UI/协议预留，设置默认关闭 | 已锁定 |
| ADR-009 | Node 运行方式、开机启动、VNC 回退、采集质量均可配置 | 已锁定 |
| ADR-010 | 唯一 Owner（角色名 `admin`）+ 多用户按设备/能力授权；不兼容旧 `deviceIds` 权限语义 | 已锁定 |
| ADR-016 | 权限不拆分查看/输入：`desktop` 单项即可查看并输入；`files` 单项覆盖读写，不拆 `files.read` / `files.write` | 已锁定（2026-12-21 用户确认） |
| ADR-011 | 自用优先，暂不投入商店发布/签名/遥测 | 已锁定 |
| ADR-012 | 安全默认值：自有 STUN/TURN、无公共 STUN、最小权限、服务端审计 | 已锁定 |
| ADR-013 | E2EE 分阶段：先 TLS/DTLS/TURN，后续按 VPS 威胁模型加设备密钥/Noise | 待威胁模型确认，默认做基础版 |
| ADR-014 | 保留 React Web 控制台作为过渡；Flutter Web 后续接入并最终统一 | 待 W5 实施 |
| ADR-015 | 远程桌面编码优先 H.264/VP8，后续 VP9/AV1；具体编码按平台硬件能力协商 | 待 W4 实测 |

## 待确认但已按默认推进

- 威胁模型是否把 VPS 入侵视为主要威胁：默认先完成传输层与权限加固，再进入 E2EE。
- Windows UAC 安全桌面是否能被远程控制：默认只覆盖普通用户桌面，UAC 安全桌面作为后续签名 Helper 需求。
- macOS 锁屏/登录界面：默认只覆盖已登录桌面会话，需系统权限引导。
- Linux 桌面支持优先级低于 macOS/Windows，但协议与构建目标保留。
