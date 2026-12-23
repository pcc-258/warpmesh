import AppKit

final class DevicesViewController: NSViewController {
    let model: AppModel
    weak var main: MainViewController?
    private let listStack = vstack([], spacing: 12)
    private let errorLabel = label("", size: 12, color: WMTheme.red)
    private var countOnline = label("", size: 19, weight: .bold)
    private var countTotal = label("", size: 19, weight: .bold)
    private var countAgents = label("", size: 19, weight: .bold)
    private var spinner = NSProgressIndicator()
    private var inviteWindow: InviteWindowController?

    init(model: AppModel, main: MainViewController) {
        self.model = model
        self.main = main
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let doc = NSView()
        doc.wantsLayer = true
        doc.layer?.backgroundColor = WMTheme.background.cgColor
        doc.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = doc
        view = scroll
        self.backgroundDoc = doc
    }
    private var backgroundDoc: NSView!

    override func viewDidLoad() {
        super.viewDidLoad()
        NotificationCenter.default.addObserver(self, selector: #selector(reload), name: AppModel.changedNotification, object: nil)
        build()
        reload()
    }

    private func build() {
        let title = label("设备", size: 28, weight: .bold)
        let subtitle = label("管理你的所有节点，进入 Agent、桌面与文件。", size: 13, color: WMTheme.muted)
        let titleStack = vstack([title, subtitle], spacing: 4)
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        let refreshBtn = iconButton("arrow.clockwise", target: self, action: #selector(refreshTapped))
        let addBtn = primaryButton("＋  添加设备", target: self, action: #selector(addTapped))
        let header = hstack([titleStack, spacer(), spinner, refreshBtn, addBtn], spacing: 8)

        errorLabel.maximumNumberOfLines = 2
        errorLabel.isHidden = true

        let cards = hstack([
            summary("在线设备", valueLabel: countOnline, icon: "wifi"),
            summary("设备总数", valueLabel: countTotal, icon: "square.stack.3d.up"),
            summary("Agent 节点", valueLabel: countAgents, icon: "sparkles"),
        ], spacing: 12)

        let contentStack = vstack([header, errorLabel, cards, listStack], spacing: 14)
        backgroundDoc.addSubview(contentStack)
        NSLayoutConstraint.activate([
            contentStack.leadingAnchor.constraint(equalTo: backgroundDoc.leadingAnchor, constant: 24),
            contentStack.trailingAnchor.constraint(equalTo: backgroundDoc.trailingAnchor, constant: -24),
            contentStack.topAnchor.constraint(equalTo: backgroundDoc.topAnchor, constant: 22),
            contentStack.bottomAnchor.constraint(equalTo: backgroundDoc.bottomAnchor, constant: -30),
            backgroundDoc.widthAnchor.constraint(equalTo: view.widthAnchor),
            backgroundDoc.heightAnchor.constraint(greaterThanOrEqualTo: view.heightAnchor),
        ])
        if let a = countOnline.superview, let b = countTotal.superview, let c = countAgents.superview {
            a.widthAnchor.constraint(equalTo: b.widthAnchor).isActive = true
            b.widthAnchor.constraint(equalTo: c.widthAnchor).isActive = true
            cards.distribution = .fillEqually
        }
    }

    private func summary(_ title: String, valueLabel: NSTextField, icon: String) -> NSView {
        let card = CardView(radius: 15)
        let iconView = IconTile(symbol: icon, color: WMTheme.cyan, size: 38)
        valueLabel.font = NSFont.systemFont(ofSize: 21, weight: .bold)
        let stack = hstack([iconView, vstack([label(title, size: 11, weight: .medium, color: WMTheme.muted), valueLabel], spacing: 1)], spacing: 11)
        card.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 13),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -13),
        ])
        return card
    }

    @objc private func reload() {
        DispatchQueue.main.async { [weak self] in self?.applyReload() }
    }

    private func applyReload() {
        if model.refreshing { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        errorLabel.stringValue = model.error
        errorLabel.isHidden = model.error.isEmpty
        countOnline.stringValue = "\(model.onlineCount)"
        countTotal.stringValue = "\(model.devices.count)"
        countAgents.stringValue = "\(model.devices.filter { $0.capabilities?.agents == true }.count)"
        for view in listStack.arrangedSubviews {
            listStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        if model.devices.isEmpty {
            let empty = vstack([label("还没有设备", size: 15, weight: .semibold), label("点击「添加设备」生成邀请码；或在「本机」页注册这台 Mac。", size: 12, color: WMTheme.muted)], spacing: 6, alignment: .centerX)
            listStack.addArrangedSubview(empty)
            empty.widthAnchor.constraint(equalTo: listStack.widthAnchor).isActive = true
            return
        }
        let visibleDevices = AppPreferences.showOfflineDevices ? model.devices : model.devices.filter { $0.online }
        let sorted = visibleDevices.sorted { a, b in
            if a.online != b.online { return a.online && !b.online }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
        var index = 0
        while index < sorted.count {
            let leftDevice = sorted[index]
            let rightDevice = index + 1 < sorted.count ? sorted[index + 1] : nil
            let leftCard = makeCard(leftDevice)
            let row = hstack([leftCard], spacing: 12)
            row.distribution = .fillEqually
            row.alignment = .top
            if let rightDevice {
                let rightCard = makeCard(rightDevice)
                row.addArrangedSubview(rightCard)
                leftCard.heightAnchor.constraint(equalTo: rightCard.heightAnchor).isActive = true
            } else {
                let placeholder = NSView()
                placeholder.translatesAutoresizingMaskIntoConstraints = false
                row.addArrangedSubview(placeholder)
            }
            listStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: listStack.widthAnchor).isActive = true
            index += 2
        }
    }

    private func makeCard(_ device: ServerDevice) -> DeviceCardButton {
        let card = DeviceCardButton(device: device)
        card.action = { [weak self] in self?.main?.showDeviceDetail(device) }
        return card
    }

    @objc private func refreshTapped() {
        Task { await model.refresh() }
    }

    @objc private func addTapped() {
        let wc = InviteWindowController(model: model)
        inviteWindow = wc
        wc.showWindow(nil)
    }
}

final class DeviceCardButton: NSView {
    let device: ServerDevice
    var action: (() -> Void)?

    init(device: ServerDevice) {
        self.device = device
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = WMTheme.panel.cgColor
        layer?.cornerRadius = 16
        layer?.borderColor = WMTheme.border.cgColor
        layer?.borderWidth = 1
        translatesAutoresizingMaskIntoConstraints = false
        build()
        addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(clicked)))
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func clicked() { action?() }

    private func build() {
        let icon = IconTile(symbol: device.os.lowercased().contains("darwin") ? "laptopcomputer" : "server.rack", color: device.online ? WMTheme.cyan : WMTheme.muted, size: 42)
        let titleLabel = label(device.name, size: 15, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        let nameRow = hstack([titleLabel, pill(device.online ? "在线" : "离线", color: device.online ? WMTheme.green : WMTheme.muted)], spacing: 8)
        let osName: String = {
            switch device.os.lowercased() {
            case "darwin": return "macOS"
            case "windows": return "Windows"
            case "linux": return "Linux"
            default: return device.os.capitalized
            }
        }()
        let archName: String = {
            switch device.arch.lowercased() {
            case "amd64": return "x64"
            case "arm64": return "ARM64"
            default: return device.arch.uppercased()
            }
        }()
        let version = (device.version ?? "").nilIfEmpty.map { $0.hasPrefix("v") ? $0 : "v\($0)" } ?? "版本未知"
        let info = label("\(osName) · \(archName) · \(version)", size: 11, color: WMTheme.muted)
        info.lineBreakMode = .byTruncatingTail
        info.maximumNumberOfLines = 1
        var capViews: [NSView] = []
        if let c = device.capabilities {
            if c.terminal { capViews.append(pill("终端", color: WMTheme.cyan)) }
            if c.agents { capViews.append(pill("Agent", color: WMTheme.cyan)) }
            if c.screenMedia { capViews.append(pill("原生桌面", color: WMTheme.cyan)) }
            if c.files { capViews.append(pill("文件", color: WMTheme.cyan)) }
        }
        if capViews.isEmpty { capViews.append(label("等待节点上报能力", size: 11, color: WMTheme.muted)) }
        let capsRow = hstack(capViews, spacing: 6)
        let center = vstack([nameRow, info, capsRow], spacing: 5)
        let chevron = NSImageView(image: NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil) ?? NSImage())
        chevron.contentTintColor = WMTheme.muted.withAlphaComponent(0.7)
        let row = hstack([icon, center, spacer(), chevron], spacing: 13)
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14),
        ])
    }
}
