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
        let back = button("‹ 设备", target: self, action: #selector(backTapped))
        let header = hstack([
            back,
            vstack([label(device.name, size: 24, weight: .bold), label("\(device.os) · \(device.arch) · \(device.version ?? "版本未知")", size: 12, color: WMTheme.muted)], spacing: 3),
            spacer(),
            pill(device.online ? "连接正常" : "离线", color: device.online ? WMTheme.green : WMTheme.muted),
        ], spacing: 12)

        var actions: [NSView] = []
        if device.online, c?.terminal == true {
            actions.append(actionRow("终端", subtitle: "原生终端仿真器，直接输入和复制粘贴", symbol: "terminal", color: WMTheme.cyan) { [weak self] in
                guard let self else { return }
                self.main?.showSession(TerminalViewController(model: self.model, device: self.device, main: self.main!))
            })
        }
        if device.online, c?.agents == true {
            actions.append(actionRow("Agent 工作台", subtitle: "Codex / DSH，原生终端会话", symbol: "sparkles", color: .systemPurple) { [weak self] in
                guard let self else { return }
                self.main?.showSession(AgentViewController(model: self.model, device: self.device, main: self.main!))
            })
        }
        if device.online, c?.screenMedia == true {
            actions.append(actionRow("远程桌面", subtitle: "实时画面与远程输入（原型）", symbol: "display", color: .systemBlue) { [weak self] in
                guard let self else { return }
                self.main?.showSession(ScreenMediaViewController(model: self.model, device: self.device, main: self.main!))
            })
        }
        if device.online, c?.files == true {
            actions.append(actionRow("文件", subtitle: "浏览节点目录并下载文件", symbol: "folder", color: .systemOrange) { [weak self] in
                guard let self else { return }
                self.main?.showSession(FilesViewController(model: self.model, device: self.device, main: self.main!))
            })
        }
        let actionStack = vstack(actions, spacing: 10)
        let info = CardView()
        let infoStack = vstack([
            label("连接信息", size: 14, weight: .semibold),
            infoRow("设备 ID", device.id),
            infoRow("主机名", device.hostname ?? device.name),
            infoRow("服务器", model.serverURL),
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
        layer?.cornerRadius = 14
        layer?.borderColor = NSColor.white.withAlphaComponent(0.07).cgColor
        layer?.borderWidth = 1
        translatesAutoresizingMaskIntoConstraints = false
        let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        icon.contentTintColor = color
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.widthAnchor.constraint(equalToConstant: 22).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 22).isActive = true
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
