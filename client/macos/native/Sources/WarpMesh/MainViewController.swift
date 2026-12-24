import AppKit

final class MainViewController: NSViewController {
    let model: AppModel
    private let content = NSView()
    private let sidebar = NSView()
    private var sidebarWidth: NSLayoutConstraint?
    private var current: NSViewController?
    private var navButtons: [String: NSButton] = [:]

    init(model: AppModel) {
        self.model = model
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let root = NSView()
        root.wantsLayer = true
        root.layer?.backgroundColor = WMTheme.background.cgColor
        view = root
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        sidebar.wantsLayer = true
        sidebar.layer?.backgroundColor = WMTheme.sidebar.cgColor
        sidebar.translatesAutoresizingMaskIntoConstraints = false
        content.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(sidebar)
        view.addSubview(content)
        let sw = sidebar.widthAnchor.constraint(equalToConstant: 232)
        sidebarWidth = sw
        NSLayoutConstraint.activate([
            sidebar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            sidebar.topAnchor.constraint(equalTo: view.topAnchor),
            sidebar.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            sw,
            content.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            content.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            content.topAnchor.constraint(equalTo: view.topAnchor),
            content.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            content.widthAnchor.constraint(greaterThanOrEqualToConstant: 1060),
            content.heightAnchor.constraint(greaterThanOrEqualToConstant: 780),
        ])

        let brandIcon = IconTile(symbol: "antenna.radiowaves.left.and.right", color: WMTheme.cyan, size: 36)
        let brandRow = hstack([brandIcon, label("WarpMesh", size: 18, weight: .bold)], spacing: 10)

        let devicesBtn = navButton("设备", symbol: "desktopcomputer", action: #selector(showDevices))
        let localBtn = navButton("本机", symbol: "laptopcomputer", action: #selector(showLocal))
        let accountsBtn = navButton("账户", symbol: "person.2", action: #selector(showAccounts))
        let settingsBtn = navButton("设置", symbol: "gearshape", action: #selector(showSettings))
        navButtons = ["devices": devicesBtn, "local": localBtn, "accounts": accountsBtn, "settings": settingsBtn]
        let navStack = vstack([devicesBtn, localBtn, accountsBtn, settingsBtn], spacing: 5)

        let accountCard = CardView(radius: 13)
        accountCard.layer?.backgroundColor = WMTheme.panel.withAlphaComponent(0.7).cgColor
        let avatar = AvatarView(text: model.username.isEmpty ? "?" : model.username, size: 32)
        let accountName = label(model.username.isEmpty ? "未登录" : model.username, size: 12.5, weight: .semibold)
        let accountMeta = label("\(model.role == "admin" ? "Owner" : "Operator") · \(model.serverHost)", size: 10.5, color: WMTheme.muted)
        accountMeta.lineBreakMode = .byTruncatingTail
        accountMeta.maximumNumberOfLines = 1
        let accountStack = hstack([avatar, vstack([accountName, accountMeta], spacing: 2)], spacing: 9)
        accountCard.addSubview(accountStack)
        NSLayoutConstraint.activate([
            accountStack.leadingAnchor.constraint(equalTo: accountCard.leadingAnchor, constant: 10),
            accountStack.trailingAnchor.constraint(equalTo: accountCard.trailingAnchor, constant: -10),
            accountStack.topAnchor.constraint(equalTo: accountCard.topAnchor, constant: 8),
            accountStack.bottomAnchor.constraint(equalTo: accountCard.bottomAnchor, constant: -8),
        ])

        let sideStack = vstack([brandRow, navStack], spacing: 20)
        sideStack.edgeInsets = NSEdgeInsets(top: 0, left: 14, bottom: 0, right: 0)
        sidebar.addSubview(sideStack)
        sidebar.addSubview(accountCard)
        accountCard.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            sideStack.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor),
            sideStack.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            sideStack.topAnchor.constraint(equalTo: sidebar.topAnchor, constant: 20),
            accountCard.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 14),
            accountCard.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -14),
            accountCard.bottomAnchor.constraint(equalTo: sidebar.bottomAnchor, constant: -14),
        ])
        showDevices()
        if let target = ProcessInfo.processInfo.environment["WM_OPEN"] {
            Task { @MainActor in await openDebugScreen(target) }
        }
    }

    @MainActor
    private func openDebugScreen(_ target: String) async {
        for _ in 0..<20 {
            if let device = model.devices.first(where: { $0.online && ($0.capabilities?.terminal == true) }) { break }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        switch target {
        case "local": showLocal()
        case "accounts": showAccounts()
        case "settings": showSettings()
        case "detail":
            if let device = model.devices.first(where: { $0.online }) { showDeviceDetail(device) }
        case "terminal":
            if let device = model.devices.first(where: { $0.online && ($0.capabilities?.terminal == true) }) {
                showSession(TerminalViewController(model: model, device: device, main: self))
            }
        case "agent":
            if let device = model.devices.first(where: { $0.name.contains("Mac") && ($0.capabilities?.agents == true) }) {
                showSession(AgentViewController(model: model, device: device, main: self))
            }
        case "files":
            if let device = model.devices.first(where: { $0.online && ($0.capabilities?.files == true) }) {
                showSession(FilesViewController(model: model, device: device, main: self))
            }
        case "screen":
            if let device = model.devices.first(where: { $0.name.contains("Mac") && ($0.capabilities?.screenMedia == true) }) {
                showSession(ScreenMediaViewController(model: model, device: device, main: self))
            }
        default: break
        }
    }

    private func navButton(_ title: String, symbol: String, action: Selector) -> NSButton {
        let b = NSButton(title: "  \(title)", target: self, action: action)
        b.bezelStyle = .recessed
        b.isBordered = false
        b.alignment = .left
        b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        b.imagePosition = .imageLeading
        b.contentTintColor = WMTheme.text
        b.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        b.wantsLayer = true
        b.layer?.cornerRadius = 9
        b.translatesAutoresizingMaskIntoConstraints = false
        b.heightAnchor.constraint(equalToConstant: 36).isActive = true
        b.widthAnchor.constraint(equalToConstant: 196).isActive = true
        return b
    }

    private func selectNav(_ key: String) {
        for (k, b) in navButtons {
            let selected = k == key
            b.contentTintColor = selected ? WMTheme.cyan : WMTheme.text
            b.layer?.backgroundColor = selected ? WMTheme.cyan.withAlphaComponent(0.13).cgColor : NSColor.clear.cgColor
        }
    }

    func setContent(_ controller: NSViewController, nav: String? = nil) {
        let savedFrame = view.window?.frame
        current?.view.removeFromSuperview()
        current?.removeFromParent()
        addChild(controller)
        controller.view.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(controller.view)
        NSLayoutConstraint.activate([
            controller.view.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            controller.view.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            controller.view.topAnchor.constraint(equalTo: content.topAnchor),
            controller.view.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        current = controller
        if let nav { selectNav(nav) }
        if let savedFrame {
            DispatchQueue.main.async { [weak self] in
                self?.view.window?.setFrame(savedFrame, display: true)
            }
        }
    }

    @objc func showDevices() {
        setContent(DevicesViewController(model: model, main: self), nav: "devices")
    }
    @objc func showLocal() {
        setContent(LocalNodeViewController(model: model, main: self), nav: "local")
    }
    @objc func showAccounts() {
        setContent(AccountsViewController(model: model, main: self), nav: "accounts")
    }
    @objc func showSettings() {
        setContent(SettingsViewController(model: model, main: self), nav: "settings")
    }
    func showDeviceDetail(_ device: ServerDevice) {
        setContent(DeviceDetailViewController(model: model, device: device, main: self))
    }
    func showSession(_ controller: NSViewController) {
        setContent(controller)
    }

    /// Hide the sidebar for full-window remote desktop sessions.
    func setImmersive(_ on: Bool) {
        sidebar.isHidden = on
        sidebarWidth?.constant = on ? 0 : 232
        view.layoutSubtreeIfNeeded()
    }
}
