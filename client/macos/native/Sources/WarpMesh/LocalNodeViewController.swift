import AppKit

final class LocalNodeViewController: NSViewController {
    let model: AppModel
    weak var main: MainViewController?
    let manager = LocalNodeManager()
    private let serverField = field(placeholder: "https://warpmesh.duckdns.org")
    private let codeField = field(placeholder: "inv-...")
    private let nameField = field(placeholder: "MacBook")
    private let statusLabel = label("", size: 12, color: WMTheme.muted)
    private let deviceIDLabel = selectableLabel("", size: 11, mono: true)
    private let e2eeLabel = selectableLabel("", size: 10.5, mono: true)
    private let noticeLabel = label("", size: 12, color: WMTheme.green)
    private let errorLabel = label("", size: 12, color: WMTheme.red)
    private let logView = NSTextView()
    private var startBtn: NSButton!
    private var stopBtn: NSButton!
    private var formBox: NSView!
    private var statusPill = NSView()
    private var showRegisterForm = false

    init(model: AppModel, main: MainViewController) {
        self.model = model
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
        serverField.stringValue = manager.server
        nameField.stringValue = manager.name
        let refreshButton = iconButton("arrow.clockwise", target: self, action: #selector(refreshTapped))
        let header = hstack([vstack([label("本机", size: 26, weight: .bold), label("把当前 Mac 注册为节点，并由原生客户端启动、停止和管理。", size: 12, color: WMTheme.muted)], spacing: 3), spacer(), refreshButton], spacing: 8)

        let statusCard = CardView()
        statusLabel.maximumNumberOfLines = 2
        errorLabel.maximumNumberOfLines = 3
        startBtn = button("启动本机节点", target: self, action: #selector(startTapped), primary: true)
        stopBtn = button("停止本机节点", target: self, action: #selector(stopTapped))
        let reregisterBtn = button("重新注册", target: self, action: #selector(reregisterTapped))
        let statusIcon = IconTile(symbol: "laptopcomputer", color: WMTheme.cyan, size: 42)
        let statusStack = vstack([
            hstack([statusIcon, vstack([label("这台 Mac", size: 15, weight: .semibold), label("本机节点", size: 11, color: WMTheme.muted)], spacing: 2), spacer(), statusPill], spacing: 10),
            statusLabel,
            deviceIDLabel,
            e2eeLabel,
            label("服务器  \(manager.server)    ·    名称  \(manager.name)", size: 11, color: WMTheme.muted),
            noticeLabel,
            errorLabel,
            hstack([startBtn, stopBtn, reregisterBtn, spacer()], spacing: 8),
        ], spacing: 8)
        statusCard.addSubview(statusStack)
        NSLayoutConstraint.activate([
            statusStack.leadingAnchor.constraint(equalTo: statusCard.leadingAnchor, constant: 16),
            statusStack.trailingAnchor.constraint(equalTo: statusCard.trailingAnchor, constant: -16),
            statusStack.topAnchor.constraint(equalTo: statusCard.topAnchor, constant: 14),
            statusStack.bottomAnchor.constraint(equalTo: statusCard.bottomAnchor, constant: -14),
            statusCard.widthAnchor.constraint(equalToConstant: 620),
        ])

        let card = CardView()
        let registerBtn = button("注册并启动本机节点", target: self, action: #selector(registerTapped), primary: true)
        let formStack = vstack([
            label("注册这台 Mac", size: 14, weight: .semibold),
            label("邀请码在「设备」页「添加设备」生成。注册后客户端会自动启动本机节点。", size: 12, color: WMTheme.muted),
            label("服务器地址", size: 11, color: WMTheme.muted), serverField,
            label("邀请码", size: 11, color: WMTheme.muted), codeField,
            label("设备名称", size: 11, color: WMTheme.muted), nameField,
            hstack([spacer(), registerBtn], spacing: 8),
        ], spacing: 6)
        card.addSubview(formStack)
        NSLayoutConstraint.activate([
            formStack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            formStack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),
            formStack.topAnchor.constraint(equalTo: card.topAnchor, constant: 14),
            formStack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -14),
            card.widthAnchor.constraint(equalToConstant: 620),
            serverField.widthAnchor.constraint(equalTo: formStack.widthAnchor),
            codeField.widthAnchor.constraint(equalTo: formStack.widthAnchor),
            nameField.widthAnchor.constraint(equalTo: formStack.widthAnchor),
        ])
        formBox = card

        logView.isEditable = false
        logView.isSelectable = true
        logView.drawsBackground = true
        logView.backgroundColor = NSColor(red: 0.043, green: 0.067, blue: 0.09, alpha: 1)
        logView.textColor = WMTheme.text
        logView.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        logView.translatesAutoresizingMaskIntoConstraints = false
        logView.frame = NSRect(x: 0, y: 0, width: 560, height: 190)
        logView.isVerticallyResizable = true
        logView.isHorizontallyResizable = false
        logView.autoresizingMask = [.width]
        logView.textContainer?.widthTracksTextView = true
        logView.textContainer?.containerSize = NSSize(width: 560, height: CGFloat.greatestFiniteMagnitude)
        let logScroll = NSScrollView()
        logScroll.documentView = logView
        logScroll.drawsBackground = false
        logScroll.hasVerticalScroller = true
        logScroll.translatesAutoresizingMaskIntoConstraints = false
        logScroll.heightAnchor.constraint(equalToConstant: 190).isActive = true
        logScroll.widthAnchor.constraint(equalToConstant: 620).isActive = true

        let stack = vstack([header, statusCard, formBox, label("节点日志", size: 12, weight: .semibold, color: WMTheme.muted), logScroll], spacing: 14)
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 22),
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(reloadLocal), name: AppModel.changedNotification, object: nil)
        reloadLocal()
    }

    @objc private func reloadLocal() {
        manager.refresh()
        statusLabel.stringValue = !manager.registered ? "尚未注册为 WarpMesh 节点" : (manager.running ? "已注册，节点运行中" : "已注册，节点已停止")
        deviceIDLabel.stringValue = manager.deviceID.isEmpty ? "" : "设备 ID  \(manager.deviceID)"
        let fp = manager.e2eeFingerprint
        e2eeLabel.stringValue = fp.isEmpty ? "" : "E2EE 指纹  \(fp)"
        e2eeLabel.textColor = WMTheme.muted
        let pillColor: NSColor = manager.running ? WMTheme.green : (manager.registered ? WMTheme.yellow : WMTheme.muted)
        let statusText = !manager.registered ? "未注册" : (manager.running ? "运行中" : "已停止")
        statusPill.subviews.forEach { $0.removeFromSuperview() }
        statusPill.wantsLayer = true
        statusPill.layer?.backgroundColor = pillColor.withAlphaComponent(0.15).cgColor
        statusPill.layer?.cornerRadius = 10
        let pl = label(statusText, size: 11, weight: .semibold, color: pillColor)
        pl.translatesAutoresizingMaskIntoConstraints = false
        statusPill.addSubview(pl)
        NSLayoutConstraint.activate([
            pl.leadingAnchor.constraint(equalTo: statusPill.leadingAnchor, constant: 8),
            pl.trailingAnchor.constraint(equalTo: statusPill.trailingAnchor, constant: -8),
            pl.topAnchor.constraint(equalTo: statusPill.topAnchor, constant: 3),
            pl.bottomAnchor.constraint(equalTo: statusPill.bottomAnchor, constant: -3),
        ])
        startBtn.isHidden = !(manager.registered && !manager.running)
        stopBtn.isHidden = !(manager.registered && manager.running)
        formBox.isHidden = manager.registered && !showRegisterForm
        noticeLabel.stringValue = manager.notice
        noticeLabel.isHidden = manager.notice.isEmpty
        errorLabel.stringValue = manager.error
        errorLabel.isHidden = manager.error.isEmpty
        logView.string = manager.log
        serverField.stringValue = manager.server
        nameField.stringValue = manager.name
    }

    @objc private func refreshTapped() { reloadLocal() }
    @objc private func registerTapped() {
        manager.server = serverField.stringValue
        manager.name = nameField.stringValue
        let code = codeField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !code.isEmpty else { manager.error = "请输入邀请码"; reloadLocal(); return }
        manager.error = ""
        if manager.register(code: code) {
            codeField.stringValue = ""
            showRegisterForm = false
            Task { await model.refresh() }
        }
        reloadLocal()
    }
    @objc private func startTapped() { _ = manager.start(); reloadLocal(); Task { await model.refresh() } }
    @objc private func stopTapped() { _ = manager.stop(); reloadLocal(); Task { await model.refresh() } }
    @objc private func reregisterTapped() {
        manager.notice = ""
        codeField.stringValue = ""
        showRegisterForm = true
        reloadLocal()
    }
}
