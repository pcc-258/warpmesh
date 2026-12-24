import AppKit

final class DeviceDetailViewController: NSViewController {
    let model: AppModel
    let device: ServerDevice
    weak var main: MainViewController?

    init(model: AppModel, device: ServerDevice, main: MainViewController) {
        self.model = model
        self.device = device
        self.main = main
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        view = NSView()
        view.wantsLayer = true
        view.layer?.backgroundColor = WMTheme.background.cgColor
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let c = device.capabilities
        let back = ClosureButton(title: "‹ 返回") { [weak self] in self?.main?.showDevices() }
        let headerIcon = IconTile(symbol: "desktopcomputer", color: WMTheme.cyan, size: 44)
        let header = hstack([
            back,
            headerIcon,
            vstack([label(device.name, size: 24, weight: .bold), label("\(device.os) · \(device.arch) · \(device.version ?? "版本未知")", size: 12, color: WMTheme.muted)], spacing: 3),
            spacer(),
            pill(device.online ? "连接正常" : "离线", color: device.online ? WMTheme.green : WMTheme.muted),
        ], spacing: 12)

        var actions: [NSView] = []
        if device.online, c?.terminal == true {
            actions.append(actionRow("终端", subtitle: "原生终端仿真器，直接输入和复制粘贴", symbol: "terminal", color: WMTheme.cyan) { [weak self] in
                guard let self else { return }
                guard DeviceTrust.confirm(device: self.device) else { return }
                self.main?.showSession(TerminalViewController(model: self.model, device: self.device, main: self.main!))
            })
        }
        if device.online, c?.agents == true {
            actions.append(actionRow("Agent 工作台", subtitle: "Codex / DSH，原生终端会话", symbol: "sparkles", color: WMTheme.purple) { [weak self] in
                guard let self else { return }
                guard DeviceTrust.confirm(device: self.device) else { return }
                self.main?.showSession(AgentViewController(model: self.model, device: self.device, main: self.main!))
            })
        }
        if device.online, c?.screenMedia == true {
            actions.append(actionRow("远程桌面", subtitle: "实时画面与远程输入（原型）", symbol: "display", color: WMTheme.blue) { [weak self] in
                guard let self else { return }
                guard DeviceTrust.confirm(device: self.device) else { return }
                self.main?.showSession(ScreenMediaViewController(model: self.model, device: self.device, main: self.main!))
            })
        }
        if device.online, c?.files == true {
            actions.append(actionRow("文件", subtitle: "浏览节点目录、下载与上传文件", symbol: "folder", color: WMTheme.orange) { [weak self] in
                guard let self else { return }
                guard DeviceTrust.confirm(device: self.device) else { return }
                self.main?.showSession(FilesViewController(model: self.model, device: self.device, main: self.main!))
            })
        }
        if device.online, c?.browser == true {
            actions.append(actionRow("打开网页", subtitle: "在节点电脑默认浏览器打开 URL", symbol: "safari", color: WMTheme.blue) { [weak self] in
                self?.promptAction(title: "打开网页", placeholder: "https://example.com", messageType: "browser:open")
            })
        }
        if device.online, c?.media == true {
            actions.append(actionRow("播放媒体", subtitle: "在节点电脑打开媒体文件或 URL", symbol: "play.rectangle", color: WMTheme.green) { [weak self] in
                self?.promptAction(title: "播放媒体", placeholder: "媒体文件路径或 https:// URL", messageType: "media:play")
            })
        }
        let actionStack = vstack(actions, spacing: 10)
        let info = CardView()
        let infoStack = vstack([
            label("连接信息", size: 14, weight: .semibold),
            infoRow("设备 ID", device.id),
            infoRow("主机名", device.hostname ?? device.name),
            infoRow("服务器", model.serverURL),
            infoRow("运行用户", c?.runAs ?? "未知"),
            infoRow("用户目录", c?.home ?? "未知"),
            infoRow("权限边界", c?.privileged == true ? "管理员/root（继承该账户权限）" : "当前登录用户（继承该账户权限）"),
            infoRow("身份指纹", c?.fingerprint ?? "未生成"),
            infoRow("E2EE 指纹", c?.e2eeFingerprint ?? "未生成"),
            infoRow("桌面提示", c?.screenMediaHint ?? c?.desktopHint ?? "无"),
        ], spacing: 7)
        info.addSubview(infoStack)
        NSLayoutConstraint.activate([
            infoStack.leadingAnchor.constraint(equalTo: info.leadingAnchor, constant: 16),
            infoStack.trailingAnchor.constraint(equalTo: info.trailingAnchor, constant: -16),
            infoStack.topAnchor.constraint(equalTo: info.topAnchor, constant: 14),
            infoStack.bottomAnchor.constraint(equalTo: info.bottomAnchor, constant: -14),
        ])
        let stack = vstack([header, label("操作", size: 13, weight: .semibold, color: WMTheme.muted), actionStack, info], spacing: 14)
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 20),
            actionStack.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        for action in actions { action.widthAnchor.constraint(equalTo: actionStack.widthAnchor).isActive = true }
    }

    @objc private func backTapped() { main?.showDevices() }

    private func promptAction(title: String, placeholder: String, messageType: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = "在 \(device.name) 上执行；媒体路径必须在节点允许的目录内。"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 360, height: 26))
        field.placeholderString = placeholder
        alert.accessoryView = field
        alert.addButton(withTitle: "执行")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        Task { @MainActor in
            do {
                let client = try await model.api.openWebSocket(device: device.id, kind: "agent", path: "/ws/agent")
                var resultText = "已发送"
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    var done = false
                    func finish(_ message: String) {
                        if done { return }
                        done = true
                        resultText = message
                        client.close()
                        continuation.resume()
                    }
                    client.onText = { text in
                        guard let obj = parseJSONObject(text), let type = obj["type"] as? String else { return }
                        if type == "rpc:result" {
                            finish((obj["error"] as? String).flatMap { $0.isEmpty ? nil : "失败：\($0)" } ?? "已在节点执行")
                        }
                    }
                    client.onClosed = { _ in finish("连接已关闭") }
                    client.connect()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                        client.sendJSON(["type": messageType, "data": value])
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 6) { finish(resultText) }
                }
                let info = NSAlert()
                info.messageText = title
                info.informativeText = resultText
                info.addButton(withTitle: "好")
                info.runModal()
            } catch {
                let info = NSAlert()
                info.messageText = title
                info.informativeText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                info.addButton(withTitle: "好")
                info.runModal()
            }
        }
    }

    private func infoRow(_ title: String, _ value: String) -> NSView {
        let t = label(title, size: 12, color: WMTheme.muted)
        t.widthAnchor.constraint(equalToConstant: 72).isActive = true
        return hstack([t, selectableLabel(value, size: 12, mono: true), spacer()], spacing: 10)
    }

    private func actionRow(_ title: String, subtitle: String, symbol: String, color: NSColor, action: @escaping () -> Void) -> NSView {
        let row = ActionButtonView(title: title, subtitle: subtitle, symbol: symbol, color: color, action: action)
        return row
    }
}

final class ActionButtonView: NSView {
    let action: () -> Void
    init(title: String, subtitle: String, symbol: String, color: NSColor, action: @escaping () -> Void) {
        self.action = action
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = WMTheme.panel.cgColor
        layer?.cornerRadius = 15
        layer?.borderColor = WMTheme.border.cgColor
        layer?.borderWidth = 1
        translatesAutoresizingMaskIntoConstraints = false
        let icon = IconTile(symbol: symbol, color: color, size: 38)
        let chevron = NSImageView(image: NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil) ?? NSImage())
        chevron.contentTintColor = WMTheme.muted
        let row = hstack([icon, vstack([label(title, size: 14, weight: .semibold), label(subtitle, size: 11, color: WMTheme.muted)], spacing: 2), spacer(), chevron], spacing: 12)
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
        ])
        addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(tapped)))
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func tapped() { action() }
}
