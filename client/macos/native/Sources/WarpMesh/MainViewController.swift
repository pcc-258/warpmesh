import AppKit

final class MainViewController: NSViewController {
    let model: AppModel
    private let content = NSView()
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
        let sidebar = NSView()
        sidebar.wantsLayer = true
        sidebar.layer?.backgroundColor = WMTheme.panel.cgColor
        sidebar.translatesAutoresizingMaskIntoConstraints = false
        content.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(sidebar)
        view.addSubview(content)
        NSLayoutConstraint.activate([
            sidebar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            sidebar.topAnchor.constraint(equalTo: view.topAnchor),
            sidebar.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            sidebar.widthAnchor.constraint(equalToConstant: 220),
            content.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            content.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            content.topAnchor.constraint(equalTo: view.topAnchor),
            content.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            content.widthAnchor.constraint(greaterThanOrEqualToConstant: 1060),
            content.heightAnchor.constraint(greaterThanOrEqualToConstant: 780),
        ])

        let brandIcon = NSImageView(image: NSImage(systemSymbolName: "antenna.radiowaves.left.and.right", accessibilityDescription: nil) ?? NSImage())
        brandIcon.contentTintColor = WMTheme.cyan
        brandIcon.translatesAutoresizingMaskIntoConstraints = false
        brandIcon.widthAnchor.constraint(equalToConstant: 24).isActive = true
        brandIcon.heightAnchor.constraint(equalToConstant: 24).isActive = true
        let brandRow = hstack([brandIcon, label("WarpMesh", size: 17, weight: .bold)], spacing: 8)
        brandRow.edgeInsets = NSEdgeInsets(top: 0, left: 16, bottom: 0, right: 16)

        let devicesBtn = navButton("设备", symbol: "desktopcomputer", action: #selector(showDevices))
        let localBtn = navButton("本机", symbol: "laptopcomputer", action: #selector(showLocal))
        let settingsBtn = navButton("设置", symbol: "gearshape", action: #selector(showSettings))
        navButtons = ["devices": devicesBtn, "local": localBtn, "settings": settingsBtn]
        let navStack = vstack([devicesBtn, localBtn, settingsBtn], spacing: 4)

        let account = label("\(model.username.isEmpty ? "未登录" : model.username)\n\(model.role == "admin" ? "Owner" : "Operator") · \(model.serverHost)", size: 11, color: WMTheme.muted)
        account.maximumNumberOfLines = 2
        let accountStack = vstack([account], spacing: 0)

        let sideStack = vstack([brandRow, navStack], spacing: 18)
        sidebar.addSubview(sideStack)
        sidebar.addSubview(accountStack)
        accountStack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            sideStack.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor),
            sideStack.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            sideStack.topAnchor.constraint(equalTo: sidebar.topAnchor, constant: 18),
            accountStack.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 16),
            accountStack.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -16),
            accountStack.bottomAnchor.constraint(equalTo: sidebar.bottomAnchor, constant: -16),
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
        b.widthAnchor.constraint(equalToConstant: 188).isActive = true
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
    @objc func showSettings() {
        setContent(SettingsViewController(model: model, main: self), nav: "settings")
    }
    func showDeviceDetail(_ device: ServerDevice) {
        setContent(DeviceDetailViewController(model: model, device: device, main: self))
    }
    func showSession(_ controller: NSViewController) {
        setContent(controller)
    }
}
