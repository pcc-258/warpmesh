import AppKit

final class SettingsViewController: NSViewController {
    let model: AppModel
    weak var main: MainViewController?
    private let manager = LocalNodeManager()
    private let updateLabel = label("", size: 12, color: WMTheme.muted)
    private let statusLabel = label("", size: 12, color: WMTheme.muted)
    private let noteLabel = label("", size: 12, color: WMTheme.green)
    private var autoStartSwitch: NSSwitch!
    private var offlineSwitch: NSSwitch!
    private var fpsPopup: NSPopUpButton!
    private var modePopup: NSPopUpButton!
    private var widthPopup: NSPopUpButton!
    private var fontPopup: NSPopUpButton!
    private let securityProfileLabel = label("读取中…", size: 12, weight: .semibold, color: WMTheme.muted)
    private let securityDetailLabel = label("", size: 11, color: WMTheme.muted)
    private let pendingStatusLabel = label("", size: 11, color: WMTheme.muted)
    private let pendingStack = vstack([], spacing: 6)

    init(model: AppModel, main: MainViewController) {
        self.model = model
        self.main = main
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let root = NSView()
        root.wantsLayer = true
        root.layer?.backgroundColor = WMTheme.background.cgColor
        view = root
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: root.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        let doc = NSView()
        doc.wantsLayer = true
        doc.layer?.backgroundColor = WMTheme.background.cgColor
        doc.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = doc
        self.doc = doc
        doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true
        doc.topAnchor.constraint(equalTo: scroll.contentView.topAnchor).isActive = true
    }
    private var doc: NSView!

    override func viewDidLoad() {
        super.viewDidLoad()
        manager.refresh()
        build()
        Task {
            await loadSecurityStatus()
            await loadPendingApprovals()
        }
    }

    private func loadPendingApprovals() async {
        do {
            let pending = try await model.api.stepUpPending()
            await MainActor.run {
                for v in self.pendingStack.arrangedSubviews { self.pendingStack.removeArrangedSubview(v); v.removeFromSuperview() }
                self.pendingStatusLabel.stringValue = pending.isEmpty ? "当前没有待审批动作" : "待审批：\(pending.count) 条"
                self.pendingStatusLabel.textColor = pending.isEmpty ? WMTheme.muted : WMTheme.orange
                for req in pending {
                    let cap = req["capability"] as? String ?? "?"
                    let thing = req["thingId"] as? String ?? "?"
                    let title = label("\(cap) · \(thing)", size: 11.5, weight: .medium, mono: true)
                    title.lineBreakMode = .byTruncatingMiddle
                    let ok = ClosureButton(title: "批准（生物识别）") { [weak self] in
                        guard let self else { return }
                        Task {
                            do {
                                _ = try await self.model.api.approveStepUp([
                                    "stepUpId": req["stepUpId"] ?? "",
                                    "thingId": thing,
                                    "capability": cap,
                                    "args": req["args"] ?? [String: Any](),
                                    "method": "biometric",
                                    "questionsPassed": true,
                                ])
                                await self.loadPendingApprovals()
                            } catch {
                                await MainActor.run { self.pendingStatusLabel.stringValue = "批准失败：\(error.localizedDescription)" }
                            }
                        }
                    }
                    let row = hstack([title, spacer(), ok], spacing: 8)
                    self.pendingStack.addArrangedSubview(row)
                }
            }
        } catch {
            await MainActor.run {
                self.pendingStatusLabel.stringValue = "读取审批队列失败：\(error.localizedDescription)"
            }
        }
    }

    private func loadSecurityStatus() async {
        do {
            let obj = try await model.api.securitySettings()
            let settings = obj["settings"] as? [String: Any] ?? [:]
            let profile = settings["profile"] as? String ?? "dev"
            let whitelist = settings["controlWhitelist"] as? String ?? "off"
            let dev = obj["devWarning"] as? Bool ?? (profile == "dev")
            await MainActor.run {
                self.securityProfileLabel.stringValue = dev ? "DEV · 安全强制已关闭（开发调试）" : "\(profile.uppercased()) · 安全加固已启用"
                self.securityProfileLabel.textColor = dev ? WMTheme.orange : WMTheme.green
                self.securityDetailLabel.stringValue = "控制设备白名单：\(whitelist) · confirm step-up：\(settings["stepUpConfirm"] as? Bool ?? false ? "开" : "关") · 敏感 step-up：\(settings["stepUpSensitive"] as? Bool ?? false ? "开" : "关")"
            }
        } catch {
            await MainActor.run { self.securityProfileLabel.stringValue = "安全状态读取失败" }
        }
    }

    private func build() {
        let title = label("设置", size: 28, weight: .bold)
        let subtitle = label("账户、本机节点、远程桌面、终端、更新与安全选项。", size: 12.5, color: WMTheme.muted)

        // Account
        let avatar = AvatarView(text: model.username, size: 42)
        let accountHeader = hstack([
            avatar,
            vstack([label(model.username, size: 16, weight: .semibold), label(model.role == "admin" ? "Owner · 本机管理员" : "Operator", size: 11, color: WMTheme.muted)], spacing: 3),
            spacer(),
            ClosureButton(title: "退出登录") { [weak self] in self?.model.logout() },
        ], spacing: 12)
        let accountCard = card("账户与连接", [
            accountHeader,
            infoRow("服务器", model.serverURL),
            infoRow("用户名", model.username),
            infoRow("角色", model.role == "admin" ? "Owner" : "Operator"),
            infoRow("权限模型", "单 Owner + 每设备能力 grants"),
            hstack([ClosureButton(title: "刷新设备") { [weak self] in Task { await self?.model.refresh() } }, ClosureButton(title: "打开本机节点页") { [weak self] in self?.main?.showLocal() }, spacer()], spacing: 8),
        ])

        let approvalCard = card("安全与审批", [
            securityProfileLabel,
            securityDetailLabel,
            pendingStatusLabel,
            pendingStack,
            hstack([ClosureButton(title: "刷新待审批") { [weak self] in Task { await self?.loadPendingApprovals() } }, ClosureButton(title: "刷新安全状态") { [weak self] in Task { await self?.loadSecurityStatus() } }, spacer()], spacing: 8),
        ])

        // Local node + autostart setting (default off)
        statusLabel.stringValue = manager.registered ? (manager.running ? "本机节点已注册并运行中" : "本机节点已注册，当前已停止") : "本机尚未注册为节点"
        noteLabel.stringValue = ""
        autoStartSwitch = NSSwitch()
        autoStartSwitch.state = manager.autoStartEnabled ? .on : .off
        autoStartSwitch.target = self
        autoStartSwitch.action = #selector(autoStartChanged(_:))
        autoStartSwitch.isEnabled = manager.registered
        let autoRow = hstack([
            vstack([label("登录时自动启动本机节点", size: 13, weight: .medium), label("默认关闭。开启后写入 ~/Library/LaunchAgents/com.pcc258.warpmesh.node.plist，下次登录生效；本次不会自动开启。", size: 11, color: WMTheme.muted)], spacing: 3),
            spacer(), autoStartSwitch,
        ], spacing: 12)
        let localCard = card("本机节点", [
            statusLabel,
            infoRow("设备 ID", manager.deviceID.isEmpty ? "未注册" : manager.deviceID),
            infoRow("LaunchAgent", manager.autoStartEnabled ? "已配置（下次登录生效）" : "未配置"),
            autoRow,
            noteLabel,
        ])

        // Remote desktop
        modePopup = NSPopUpButton()
        modePopup.addItems(withTitles: ["自动（推荐）", "高清优先", "流畅优先"])
        let modeIndex = AppPreferences.qualityMode == "fluency" ? 2 : (AppPreferences.qualityMode == "clarity" ? 1 : 0)
        modePopup.selectItem(at: modeIndex)
        modePopup.target = self; modePopup.action = #selector(modeChanged(_:))
        fpsPopup = NSPopUpButton()
        let fpsValues = [1, 5, 15, 24, 30]
        fpsPopup.addItems(withTitles: fpsValues.map { "\($0) fps" })
        fpsPopup.selectItem(at: fpsValues.firstIndex(of: AppPreferences.screenFps) ?? 3)
        fpsPopup.target = self; fpsPopup.action = #selector(fpsChanged(_:))
        widthPopup = NSPopUpButton()
        widthPopup.addItems(withTitles: ["1280 px", "1440 px", "1920 px", "2560 px"])
        let widthValues = [1280, 1440, 1920, 2560]
        widthPopup.selectItem(at: widthValues.firstIndex(of: AppPreferences.screenMaxWidth) ?? 1)
        widthPopup.target = self; widthPopup.action = #selector(widthChanged(_:))
        let remoteCard = card("远程桌面", [
            settingRow("画质模式", "自动：在清晰度、分辨率与帧率之间自动平衡；也可手动选高清优先或流畅优先", modePopup),
            label("远程桌面输入需要 macOS 辅助功能权限；屏幕采集需要屏幕录制权限。", size: 11, color: WMTheme.muted),
        ])

        // Terminal
        fontPopup = NSPopUpButton()
        fontPopup.addItems(withTitles: ["12 pt", "13 pt", "14 pt", "15 pt", "16 pt"])
        let sizes: [Double] = [12, 13, 14, 15, 16]
        fontPopup.selectItem(at: sizes.firstIndex(where: { abs($0 - AppPreferences.terminalFontSize) < 0.1 }) ?? 1)
        fontPopup.target = self; fontPopup.action = #selector(fontChanged(_:))
        let terminalCard = card("终端与 Agent", [
            settingRow("终端字体大小", "应用于终端、Codex 与 DSH 原生终端会话", fontPopup),
            label("Shell 使用「终端」页；Codex / DSH 使用「Agent 工作台」的 PTY 终端会话。", size: 11, color: WMTheme.muted),
        ])

        // Device list
        offlineSwitch = NSSwitch()
        offlineSwitch.state = AppPreferences.showOfflineDevices ? .on : .off
        offlineSwitch.target = self; offlineSwitch.action = #selector(offlineChanged(_:))
        let devicesCard = card("设备列表", [
            hstack([vstack([label("显示离线设备", size: 13, weight: .medium), label("关闭后只在设备页显示在线节点。", size: 11, color: WMTheme.muted)], spacing: 3), spacer(), offlineSwitch], spacing: 12),
        ])

        // Software update
        let check = ClosureButton(title: "检查更新") { [weak self] in self?.checkUpdate() }
        let open = ClosureButton(title: "打开 GitHub Releases") { [weak self] in self?.openReleases() }
        let infoCard = card("软件更新", [
            infoRow("当前版本", "v1.0.0（原生 AppKit 客户端）"),
            infoRow("更新源", "GitHub Releases · pcc-258/warpmesh"),
            hstack([check, open, spacer()], spacing: 8),
            updateLabel,
            label("更新由服务端 /api/latest-release 代理 GitHub，避免 API 限流；仓库发布 Release 后即可检查到新版本。", size: 11, color: WMTheme.muted),
        ])

        // Data and security
        let tokenPath = Keychain.fileURL.path
        let reveal = ClosureButton(title: "在 Finder 中显示") { [weak self] in
            NSWorkspace.shared.activateFileViewerSelecting([Keychain.fileURL])
        }
        let securityCard = card("数据与安全", [
            infoRow("会话令牌", tokenPath),
            infoRow("文件权限", "0600 · 仅当前用户可读"),
            infoRow("传输", "HTTPS / WSS 中继；WebSocket 一次性 ticket 子协议"),
            hstack([reveal, spacer()], spacing: 8),
        ])

        let stack = vstack([label("设置", size: 28, weight: .bold), subtitle, accountCard, approvalCard, localCard, remoteCard, terminalCard, devicesCard, infoCard, securityCard], spacing: 14)
        doc.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: doc.leadingAnchor, constant: 28),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: doc.trailingAnchor, constant: -28),
            stack.topAnchor.constraint(equalTo: doc.topAnchor, constant: 22),
            stack.bottomAnchor.constraint(equalTo: doc.bottomAnchor, constant: -30),
            stack.widthAnchor.constraint(equalToConstant: 700),
            doc.heightAnchor.constraint(greaterThanOrEqualTo: view.heightAnchor),
        ])
    }

    private func card(_ title: String, _ content: [NSView]) -> NSView {
        let c = CardView(radius: 16)
        let stack = vstack([label(title, size: 14, weight: .semibold)] + content, spacing: 10)
        c.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: c.leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: c.trailingAnchor, constant: -18),
            stack.topAnchor.constraint(equalTo: c.topAnchor, constant: 14),
            stack.bottomAnchor.constraint(equalTo: c.bottomAnchor, constant: -14),
            c.widthAnchor.constraint(equalToConstant: 700),
        ])
        return c
    }

    private func infoRow(_ title: String, _ value: String) -> NSView {
        let t = label(title, size: 12, color: WMTheme.muted)
        t.widthAnchor.constraint(equalToConstant: 92).isActive = true
        let v = selectableLabel(value, size: 12, mono: true)
        v.lineBreakMode = .byTruncatingMiddle
        v.maximumNumberOfLines = 1
        return hstack([t, v, spacer()], spacing: 10)
    }

    private func settingRow(_ title: String, _ subtitle: String, _ control: NSView) -> NSView {
        let left = vstack([label(title, size: 13, weight: .medium), label(subtitle, size: 11, color: WMTheme.muted)], spacing: 3)
        control.translatesAutoresizingMaskIntoConstraints = false
        control.widthAnchor.constraint(equalToConstant: 130).isActive = true
        return hstack([left, spacer(), control], spacing: 12)
    }

    @objc private func autoStartChanged(_ sender: NSSwitch) {
        let want = sender.state == .on
        _ = manager.setAutoStart(want)
        manager.refresh()
        sender.state = manager.autoStartEnabled ? .on : .off
        if !manager.error.isEmpty {
            noteLabel.stringValue = manager.error
            noteLabel.textColor = WMTheme.red
        } else {
            noteLabel.stringValue = want ? "已写入 LaunchAgent；下次登录自动启动本机节点。" : "已关闭自动启动并移除 LaunchAgent。"
            noteLabel.textColor = want ? WMTheme.yellow : WMTheme.muted
        }
        statusLabel.stringValue = manager.registered ? (manager.running ? "本机节点已注册并运行中" : "本机节点已注册，当前已停止") : "本机尚未注册为节点"
    }

    @objc private func modeChanged(_ sender: NSPopUpButton) {
        AppPreferences.qualityMode = sender.indexOfSelectedItem == 2 ? "fluency" : (sender.indexOfSelectedItem == 1 ? "clarity" : "auto")
    }

    @objc private func fpsChanged(_ sender: NSPopUpButton) {
        let values = [1, 5, 15, 24, 30]
        AppPreferences.screenFps = values[max(0, min(4, sender.indexOfSelectedItem))]
    }

    @objc private func widthChanged(_ sender: NSPopUpButton) {
        let values = [1280, 1440, 1920, 2560]
        AppPreferences.screenMaxWidth = values[max(0, min(3, sender.indexOfSelectedItem))]
    }

    @objc private func fontChanged(_ sender: NSPopUpButton) {
        let values: [Double] = [12, 13, 14, 15, 16]
        AppPreferences.terminalFontSize = values[max(0, min(4, sender.indexOfSelectedItem))]
    }

    @objc private func offlineChanged(_ sender: NSSwitch) {
        AppPreferences.showOfflineDevices = sender.state == .on
    }

    private func openReleases() {
        if let url = URL(string: "https://github.com/pcc-258/warpmesh/releases/latest") { NSWorkspace.shared.open(url) }
    }

    private func checkUpdate() {
        updateLabel.stringValue = "正在检查…"
        Task {
            do {
                let msg = try await model.api.latestReleaseInfo()
                updateLabel.stringValue = msg
            } catch {
                updateLabel.stringValue = (error as? LocalizedError)?.errorDescription ?? "检查更新失败"
            }
        }
    }
}
