import WebRTC
import AppKit
import SwiftTerm

func parseJSONObject(_ text: String) -> [String: Any]? {
    guard let data = text.data(using: .utf8),
          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
    return obj
}

final class ClosureButton: NSButton {
    var handler: (() -> Void)?
    convenience init(title: String, handler: @escaping () -> Void) {
        self.init(title: title, target: nil, action: nil)
        self.handler = handler
        self.target = self
        self.action = #selector(tapped)
        self.bezelStyle = .rounded
        self.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        self.contentTintColor = WMTheme.text
    }
    @objc private func tapped() { handler?() }
}

func makeTerminalToolbar(_ bridge: TerminalBridge, onInterrupt: (() -> Void)? = nil) -> NSView {
    var buttons: [NSView] = []
    buttons.append(ClosureButton(title: "复制") { bridge.copySelection() })
    buttons.append(ClosureButton(title: "粘贴") { bridge.pasteClipboard() })
    if let onInterrupt { buttons.append(ClosureButton(title: "中断") { onInterrupt() }) }
    buttons.append(ClosureButton(title: "Ctrl+C") { bridge.sendCtrlC() })
    buttons.append(ClosureButton(title: "Esc") { bridge.sendText("\u{1b}") })
    buttons.append(ClosureButton(title: "Tab") { bridge.sendText("\t") })
    buttons.append(ClosureButton(title: "↑") { bridge.sendText("\u{1b}[A") })
    buttons.append(ClosureButton(title: "↓") { bridge.sendText("\u{1b}[B") })
    buttons.append(ClosureButton(title: "←") { bridge.sendText("\u{1b}[D") })
    buttons.append(ClosureButton(title: "→") { bridge.sendText("\u{1b}[C") })
    let row = hstack(buttons, spacing: 5)
    let container = CardView()
    container.addSubview(row)
    NSLayoutConstraint.activate([
        row.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 8),
        row.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -8),
        row.topAnchor.constraint(equalTo: container.topAnchor, constant: 6),
        row.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -6),
    ])
    return container
}

func makeSessionHeader(back: @escaping () -> Void, title: String, subtitle: String, statusText: String, connected: Bool) -> NSView {
    let backBtn = ClosureButton(title: "‹ 返回") { back() }
    let status = pill(statusText, color: connected ? WMTheme.green : WMTheme.muted)
    return hstack([backBtn, vstack([label(title, size: 16, weight: .semibold), label(subtitle, size: 11, color: WMTheme.muted)], spacing: 2), spacer(), status], spacing: 10)
}

// MARK: - Terminal

final class TerminalViewController: NSViewController {
    let model: AppModel
    let device: ServerDevice
    weak var main: MainViewController?
    let bridge = TerminalBridge()
    private var client: WebSocketClient?
    private var e2ee: E2EE?
    private var connected = false
    private var connecting = false
    private let statusLabel = label("未连接", size: 11, weight: .semibold, color: WMTheme.muted)
    private let errorLabel = label("", size: 12, color: WMTheme.red)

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
        let back = ClosureButton(title: "‹ 返回") { [weak self] in guard let self else { return }; self.main?.showDeviceDetail(self.device) }
        let header = hstack([back, vstack([label("\(device.name) · 终端", size: 16, weight: .semibold), label("原生终端仿真器 · SwiftTerm", size: 11, color: WMTheme.muted)], spacing: 2), spacer(), statusLabel], spacing: 10)
        errorLabel.maximumNumberOfLines = 3
        errorLabel.isHidden = true
        bridge.terminalView.translatesAutoresizingMaskIntoConstraints = false
        let termBox = NSView()
        termBox.wantsLayer = true
        termBox.layer?.backgroundColor = NSColor(red: 0.043, green: 0.067, blue: 0.09, alpha: 1).cgColor
        termBox.layer?.cornerRadius = 14
        termBox.layer?.borderColor = NSColor.white.withAlphaComponent(0.08).cgColor
        termBox.layer?.borderWidth = 1
        termBox.translatesAutoresizingMaskIntoConstraints = false
        termBox.addSubview(bridge.terminalView)
        NSLayoutConstraint.activate([
            bridge.terminalView.leadingAnchor.constraint(equalTo: termBox.leadingAnchor, constant: 4),
            bridge.terminalView.trailingAnchor.constraint(equalTo: termBox.trailingAnchor, constant: -4),
            bridge.terminalView.topAnchor.constraint(equalTo: termBox.topAnchor, constant: 4),
            bridge.terminalView.bottomAnchor.constraint(equalTo: termBox.bottomAnchor, constant: -4),
            termBox.heightAnchor.constraint(greaterThanOrEqualToConstant: 320),
        ])
        let toolbar = makeTerminalToolbar(bridge)
        let stack = vstack([header, errorLabel, termBox, toolbar], spacing: 8)
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -18),
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -16),
            termBox.widthAnchor.constraint(equalTo: stack.widthAnchor),
            toolbar.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        bridge.onInput = { [weak self] data in
            let text = String(decoding: data, as: UTF8.self)
            guard let self else { return }
            var msg: [String: Any] = ["type": "terminal:input"]
            if let e = self.e2ee { msg.merge(e.payloadFields(text)) { _, b in b } } else { msg["data"] = text }
            self.client?.sendJSON(msg)
        }
        bridge.onResize = { [weak self] cols, rows in
            guard let self else { return }
            var msg: [String: Any] = ["type": "terminal:resize", "cols": cols, "rows": rows]
            if let e = self.e2ee { msg["e2eePub"] = e.publicKey }
            self.client?.sendJSON(msg)
        }
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        if !connected && !connecting { Task { await connect() } }
        bridge.focus()
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        client?.close()
        client = nil
        connected = false
    }

    @MainActor
    private func connect() async {
        connecting = true
        updateStatus("连接中", color: WMTheme.yellow)
        e2ee = device.capabilities?.e2eeKey.flatMap { E2EE(devicePublicKeyBase64: $0) }
        do {
            let c = try await model.api.openWebSocket(device: device.id, kind: "terminal", path: "/ws/terminal", query: ["cols": "100", "rows": "30"])
            client = c
            c.onText = { [weak self] text in
                guard let self, let obj = parseJSONObject(text), let type = obj["type"] as? String else { return }
                switch type {
                case "terminal:output":
                    if let data = openSessionData(self.e2ee, obj) { self.bridge.feed(data) }
                case "terminal:exit":
                    self.connected = false
                    self.bridge.feed("\r\n[终端已退出]\r\n")
                    self.updateStatus("已断开", color: WMTheme.muted)
                case "terminal:error":
                    self.showError((obj["error"] as? String) ?? "终端错误")
                default: break
                }
            }
            c.onClosed = { [weak self] message in
                self?.connected = false
                self?.updateStatus("已断开", color: WMTheme.muted)
                if let message, !message.isEmpty { self?.showError("终端连接已断开") }
            }
            c.connect()
            if let e = e2ee { c.sendJSON(["type": "terminal:resize", "cols": 100, "rows": 30, "e2eePub": e.publicKey]) }
            connected = true
            errorLabel.isHidden = true
            updateStatus("已连接", color: WMTheme.green)
            bridge.focus()
        } catch {
            showError((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            updateStatus("未连接", color: WMTheme.muted)
        }
        connecting = false
    }

    private func updateStatus(_ text: String, color: NSColor) {
        statusLabel.stringValue = text
        statusLabel.textColor = color
    }
    private func showError(_ message: String) {
        errorLabel.stringValue = message
        errorLabel.isHidden = false
    }
}

// MARK: - Agent

final class AgentViewController: NSViewController {
    let model: AppModel
    let device: ServerDevice
    weak var main: MainViewController?
    let bridge = TerminalBridge()
    private var client: WebSocketClient?
    private var e2ee: E2EE?
    private var agents: [AgentInfo] = []
    private var activeAgent: AgentInfo?
    private var running = false
    private var starting = false
    private var connected = false
    private let agentRow = NSStackView()
    private let statusLabel = label("未连接", size: 11, weight: .semibold, color: WMTheme.muted)
    private let errorLabel = label("", size: 12, color: WMTheme.red)
    private var closeBtn: NSButton!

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
        let back = ClosureButton(title: "‹ 返回") { [weak self] in guard let self else { return }; self.main?.showDeviceDetail(self.device) }
        let header = hstack([back, vstack([label("\(device.name) · Agent", size: 16, weight: .semibold), label("Codex / DSH · 原生终端会话", size: 11, color: WMTheme.muted)], spacing: 2), spacer(), statusLabel], spacing: 10)
        errorLabel.maximumNumberOfLines = 3
        errorLabel.isHidden = true
        agentRow.orientation = .horizontal
        agentRow.spacing = 8
        agentRow.translatesAutoresizingMaskIntoConstraints = false
        closeBtn = ClosureButton(title: "结束会话") { [weak self] in self?.closeAgent() }
        closeBtn.isHidden = true
        let clear = ClosureButton(title: "清屏") { [weak self] in self?.bridge.reset() }
        let agentBar = hstack([agentRow, spacer(), clear, closeBtn], spacing: 8)
        bridge.terminalView.translatesAutoresizingMaskIntoConstraints = false
        let termBox = NSView()
        termBox.wantsLayer = true
        termBox.layer?.backgroundColor = NSColor(red: 0.043, green: 0.067, blue: 0.09, alpha: 1).cgColor
        termBox.layer?.cornerRadius = 14
        termBox.layer?.borderColor = NSColor.white.withAlphaComponent(0.08).cgColor
        termBox.layer?.borderWidth = 1
        termBox.translatesAutoresizingMaskIntoConstraints = false
        termBox.addSubview(bridge.terminalView)
        let emptyHint = label("选择上方 Agent 开始会话。\nCodex / DSH 为 PTY CLI；Shell 请在终端页打开。", size: 12, color: WMTheme.muted)
        emptyHint.alignment = .center
        emptyHint.translatesAutoresizingMaskIntoConstraints = false
        termBox.addSubview(emptyHint)
        emptyHint.tag = 201
        NSLayoutConstraint.activate([
            bridge.terminalView.leadingAnchor.constraint(equalTo: termBox.leadingAnchor, constant: 4),
            bridge.terminalView.trailingAnchor.constraint(equalTo: termBox.trailingAnchor, constant: -4),
            bridge.terminalView.topAnchor.constraint(equalTo: termBox.topAnchor, constant: 4),
            bridge.terminalView.bottomAnchor.constraint(equalTo: termBox.bottomAnchor, constant: -4),
            emptyHint.centerXAnchor.constraint(equalTo: termBox.centerXAnchor),
            emptyHint.centerYAnchor.constraint(equalTo: termBox.centerYAnchor),
            termBox.heightAnchor.constraint(greaterThanOrEqualToConstant: 300),
        ])
        let toolbar = makeTerminalToolbar(bridge, onInterrupt: { [weak self] in self?.client?.sendJSON(["type": "agent:interrupt"]) })
        let stack = vstack([header, errorLabel, agentBar, termBox, toolbar], spacing: 8)
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -18),
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -16),
            agentBar.widthAnchor.constraint(equalTo: stack.widthAnchor),
            termBox.widthAnchor.constraint(equalTo: stack.widthAnchor),
            toolbar.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        bridge.onInput = { [weak self] data in
            let text = String(decoding: data, as: UTF8.self)
            guard let self else { return }
            var msg: [String: Any] = ["type": "agent:input"]
            if let e = self.e2ee { msg.merge(e.payloadFields(text)) { _, b in b } } else { msg["data"] = text }
            self.client?.sendJSON(msg)
        }
        bridge.onResize = { [weak self] cols, rows in
            guard let self else { return }
            var msg: [String: Any] = ["type": "agent:resize", "cols": cols, "rows": rows]
            if let e = self.e2ee { msg["e2eePub"] = e.publicKey }
            self.client?.sendJSON(msg)
        }
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        if client == nil { Task { await connect() } }
    }
    override func viewWillDisappear() {
        super.viewWillDisappear()
        client?.close(); client = nil; connected = false
    }

    @MainActor
    private func connect() async {
        e2ee = device.capabilities?.e2eeKey.flatMap { E2EE(devicePublicKeyBase64: $0) }
        do {
            let c = try await model.api.openWebSocket(device: device.id, kind: "agent", path: "/ws/agent")
            client = c
            c.onText = { [weak self] text in
                guard let self, let obj = parseJSONObject(text), let type = obj["type"] as? String else { return }
                switch type {
                case "agent:list:result":
                    if let raw = obj["agents"] as? [[String: Any]] {
                        self.agents = raw.compactMap { item in
                            guard let id = item["id"] as? String else { return nil }
                            return AgentInfo(id: id, name: item["name"] as? String ?? id, kind: item["kind"] as? String ?? "pty", available: item["available"] as? Bool ?? false, hint: item["hint"] as? String)
                        }
                        self.rebuildAgents()
                    }
                case "agent:started":
                    self.starting = false; self.running = true; self.updateStatus()
                case "agent:output":
                    if let data = openSessionData(self.e2ee, obj) { self.bridge.feed(data) }
                case "agent:exit":
                    self.running = false; self.starting = false
                    self.bridge.feed("\r\n[进程已退出]\r\n")
                    self.activeAgent = nil
                    self.updateStatus()
                case "agent:error":
                    self.starting = false
                    self.errorLabel.stringValue = (obj["error"] as? String) ?? "Agent 操作失败"
                    self.errorLabel.isHidden = false
                    self.updateStatus()
                default: break
                }
            }
            c.onClosed = { [weak self] _ in
                self?.connected = false; self?.running = false; self?.starting = false
                self?.updateStatus()
            }
            c.connect()
            connected = true
            updateStatus()
            c.sendJSON(["type": "agent:list", "sessionId": ""])
        } catch {
            errorLabel.stringValue = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            errorLabel.isHidden = false
        }
    }

    private func rebuildAgents() {
        agentRow.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for agent in agents {
            let b = ClosureButton(title: agent.available ? "\(agent.name) · \(agent.kind)" : "\(agent.name) · 不可用") { [weak self] in self?.start(agent) }
            b.isEnabled = agent.available && !running && !starting
            b.contentTintColor = agent.available ? WMTheme.text : WMTheme.muted
            agentRow.addArrangedSubview(b)
        }
        if agents.isEmpty {
            agentRow.addArrangedSubview(label(connected ? "该节点未配置 Agent CLI" : "正在读取 Agent 列表…", size: 12, color: WMTheme.muted))
        }
        updateStatus()
    }

    private func updateStatus() {
        if let agent = activeAgent {
            statusLabel.stringValue = "\(agent.name)\(starting ? " · 启动中" : (running ? " · 运行中" : " · 已结束"))"
            statusLabel.textColor = running ? WMTheme.green : WMTheme.yellow
        } else {
            statusLabel.stringValue = connected ? "已连接" : "未连接"
            statusLabel.textColor = connected ? WMTheme.green : WMTheme.muted
        }
        closeBtn.isHidden = !(running || starting)
        if let hint = view.viewWithTag(201) { hint.isHidden = activeAgent != nil }
        for b in agentRow.arrangedSubviews { if let btn = b as? NSButton { btn.isEnabled = !running && !starting && btn.contentTintColor != WMTheme.muted } }
    }

    private func start(_ agent: AgentInfo) {
        guard let client, agent.available, !running, !starting else { return }
        bridge.reset()
        activeAgent = agent
        starting = true
        errorLabel.isHidden = true
        var startMsg: [String: Any] = ["type": "agent:start", "agentId": agent.id, "path": "", "cols": 110, "rows": 32]
        if let e = e2ee { startMsg["e2eePub"] = e.publicKey }
        client.sendJSON(startMsg)
        updateStatus()
    }
    private func closeAgent() {
        client?.sendJSON(["type": "agent:close"])
        running = false; starting = false; activeAgent = nil
        updateStatus()
    }
}

// MARK: - Files

func downloadFile(api: APIClient, deviceID: String, path: String, e2ee: E2EE? = nil) async throws -> Data {
    var q = ["op": "download", "path": path]
    if let e2ee { q["e2eePub"] = e2ee.publicKey }
    let client = try await api.openWebSocket(device: deviceID, kind: "files", path: "/ws/file", query: q)
    return try await withCheckedThrowingContinuation { continuation in
        var buffer = Data()
        var finished = false
        client.onBinary = { chunk in
            if let e2ee {
                if let plain = e2ee.decrypt(data: chunk) { buffer.append(plain) }
            } else {
                buffer.append(chunk)
            }
        }
        client.onText = { text in
            guard !finished, let obj = parseJSONObject(text), let type = obj["type"] as? String else { return }
            if type == "file:done" {
                finished = true; client.close(); continuation.resume(returning: buffer)
            } else if type == "file:error" {
                finished = true; client.close(); continuation.resume(throwing: APIError(message: obj["error"] as? String ?? "文件下载失败", status: 0))
            }
        }
        client.onClosed = { message in
            if !finished {
                finished = true
                if buffer.isEmpty { continuation.resume(throwing: APIError(message: message ?? "文件下载连接已断开", status: 0)) }
                else { continuation.resume(returning: buffer) }
            }
        }
        client.connect()
    }
}

func uploadFile(api: APIClient, deviceID: String, directory: String, name: String, data: Data, e2ee: E2EE? = nil) async throws -> Void {
    var query = ["op": "upload", "name": name, "path": directory, "size": String(data.count)]
    if let e2ee { query["e2eePub"] = e2ee.publicKey }
    let client = try await api.openWebSocket(device: deviceID, kind: "files", path: "/ws/file", query: query)
    return try await withCheckedThrowingContinuation { continuation in
        var finished = false
        client.onText = { text in
            guard !finished, let obj = parseJSONObject(text), let type = obj["type"] as? String else { return }
            if type == "file:done" || type == "file:upload:done" {
                finished = true
                client.close()
                continuation.resume()
            } else if type == "file:error" {
                finished = true
                client.close()
                continuation.resume(throwing: APIError(message: obj["error"] as? String ?? "文件上传失败", status: 0))
            }
        }
        client.onClosed = { message in
            if !finished {
                finished = true
                continuation.resume(throwing: APIError(message: message ?? "文件上传连接已断开", status: 0))
            }
        }
        client.connect()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 150_000_000)
            var offset = 0
            let chunkSize = 64 * 1024
            while offset < data.count {
                let end = min(offset + chunkSize, data.count)
                let chunk = data.subdata(in: offset..<end)
                if let e2ee {
                    if let enc = e2ee.encryptData(chunk) { client.sendBinary(enc) }
                } else {
                    client.sendBinary(chunk)
                }
                offset = end
                try? await Task.sleep(nanoseconds: 4_000_000)
            }
            client.sendJSON(["type": "file:upload:done"])
        }
    }
}

final class FilesViewController: NSViewController {
    let model: AppModel
    let device: ServerDevice
    weak var main: MainViewController?
    private var client: WebSocketClient?
    private var e2ee: E2EE?
    private var roots: [FileEntry] = []
    private var entries: [FileEntry] = []
    private var currentPath = ""
    private let pathLabel = selectableLabel("正在读取目录…", size: 12, mono: true)
    private let rootsRow = NSStackView()
    private let listStack = NSStackView()
    private let errorLabel = label("", size: 12, color: WMTheme.red)
    private let noticeLabel = label("", size: 12, color: WMTheme.green)
    private var upBtn: NSButton!

    init(model: AppModel, device: ServerDevice, main: MainViewController) {
        self.model = model; self.device = device; self.main = main
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    private var doc: NSView!
    private var scrollView: NSScrollView!

    override func loadView() {
        let root = NSView()
        root.wantsLayer = true
        root.layer?.backgroundColor = WMTheme.background.cgColor
        root.widthAnchor.constraint(greaterThanOrEqualToConstant: 760).isActive = true
        root.heightAnchor.constraint(greaterThanOrEqualToConstant: 520).isActive = true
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
        scrollView = scroll
        let doc = NSView()
        doc.wantsLayer = true
        doc.layer?.backgroundColor = WMTheme.background.cgColor
        doc.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = doc
        self.doc = doc
        doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true
        doc.topAnchor.constraint(equalTo: scroll.contentView.topAnchor).isActive = true
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let back = ClosureButton(title: "‹ 返回") { [weak self] in guard let self else { return }; self.main?.showDeviceDetail(self.device) }
        let header = hstack([back, vstack([label("\(device.name) · 文件", size: 16, weight: .semibold), label("浏览节点目录并下载文件", size: 11, color: WMTheme.muted)], spacing: 2), spacer()], spacing: 10)
        errorLabel.maximumNumberOfLines = 2
        errorLabel.isHidden = true
        noticeLabel.isHidden = true
        rootsRow.orientation = .horizontal; rootsRow.spacing = 6
        rootsRow.translatesAutoresizingMaskIntoConstraints = false
        upBtn = ClosureButton(title: "上一级") { [weak self] in self?.goUp() }
        let refresh = ClosureButton(title: "刷新") { [weak self] in guard let self, !self.currentPath.isEmpty else { return }; self.list(self.currentPath) }
        let uploadButton = ClosureButton(title: "上传文件") { [weak self] in self?.chooseUpload() }
        let nav = hstack([rootsRow, spacer(), uploadButton, upBtn, refresh], spacing: 6)
        let pathCard = CardView()
        pathCard.addSubview(pathLabel)
        NSLayoutConstraint.activate([
            pathLabel.leadingAnchor.constraint(equalTo: pathCard.leadingAnchor, constant: 12),
            pathLabel.trailingAnchor.constraint(equalTo: pathCard.trailingAnchor, constant: -12),
            pathLabel.topAnchor.constraint(equalTo: pathCard.topAnchor, constant: 9),
            pathLabel.bottomAnchor.constraint(equalTo: pathCard.bottomAnchor, constant: -9),
        ])
        listStack.orientation = .vertical
        listStack.alignment = .leading
        listStack.spacing = 6
        listStack.translatesAutoresizingMaskIntoConstraints = false
        let stack = vstack([header, errorLabel, noticeLabel, nav, pathCard, listStack], spacing: 10)
        doc.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: doc.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: doc.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: doc.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: doc.bottomAnchor, constant: -24),
            nav.widthAnchor.constraint(equalTo: stack.widthAnchor),
            pathCard.widthAnchor.constraint(equalTo: stack.widthAnchor),
            listStack.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        if client == nil { Task { await connect() } }
    }
    override func viewWillDisappear() {
        super.viewWillDisappear()
        client?.close(); client = nil
    }

    private func connect() async {
        e2ee = device.capabilities?.e2eeKey.flatMap { E2EE(devicePublicKeyBase64: $0) }
        do {
            let c = try await model.api.openWebSocket(device: device.id, kind: "files", path: "/ws/files")
            client = c
            c.onText = { [weak self] text in
                guard let self, var obj = parseJSONObject(text), let type = obj["type"] as? String else { return }
                if (obj["encrypted"] as? Bool) == true, let raw = obj["data"] as? String,
                   let plain = self.e2ee?.decrypt(base64: raw),
                   let decoded = try? JSONSerialization.jsonObject(with: plain) as? [String: Any] {
                    obj = decoded
                }
                switch type {
                case "file:roots:result":
                    self.roots = Self.decode(obj["entries"])
                    self.rebuildRoots()
                    if let first = self.roots.first { self.list(first.path) }
                case "file:list:result":
                    self.entries = Self.decode(obj["entries"])
                    self.currentPath = (obj["path"] as? String) ?? self.currentPath
                    self.rebuildEntries()
                    self.errorLabel.isHidden = true
                case "file:error":
                    self.errorLabel.stringValue = (obj["error"] as? String) ?? "文件操作失败"
                    self.errorLabel.isHidden = false
                default: break
                }
            }
            c.onClosed = { [weak self] _ in self?.errorLabel.stringValue = "文件连接已断开"; self?.errorLabel.isHidden = false }
            c.connect()
            var rootsMsg: [String: Any] = ["type": "file:roots"]
            if let e = e2ee { rootsMsg["e2eePub"] = e.publicKey }
            c.sendJSON(rootsMsg)
        } catch {
            errorLabel.stringValue = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            errorLabel.isHidden = false
        }
    }

    private static func decode(_ raw: Any?) -> [FileEntry] {
        guard let list = raw as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            guard let name = item["name"] as? String, let path = item["path"] as? String else { return nil }
            return FileEntry(name: name, path: path, isDir: item["isDir"] as? Bool ?? false, size: (item["size"] as? NSNumber)?.int64Value ?? 0, modTime: item["modTime"] as? String)
        }
    }

    private func rebuildRoots() {
        rootsRow.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for root in roots {
            let b = ClosureButton(title: root.name) { [weak self] in self?.list(root.path) }
            b.bezelStyle = .inline
            rootsRow.addArrangedSubview(b)
        }
    }

    private func rebuildEntries() {
        pathLabel.stringValue = currentPath.isEmpty ? "正在读取目录…" : currentPath
        upBtn.isEnabled = parentPath() != nil
        listStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if entries.isEmpty {
            listStack.addArrangedSubview(label("目录为空", size: 12, color: WMTheme.muted))
            return
        }
        for entry in entries {
            let icon = NSImageView(image: NSImage(systemSymbolName: entry.isDir ? "folder.fill" : "doc", accessibilityDescription: nil) ?? NSImage())
            icon.contentTintColor = entry.isDir ? WMTheme.yellow : WMTheme.muted
            icon.translatesAutoresizingMaskIntoConstraints = false
            icon.widthAnchor.constraint(equalToConstant: 16).isActive = true
            icon.heightAnchor.constraint(equalToConstant: 16).isActive = true
            let name = label(entry.name, size: 12, weight: .medium)
            name.lineBreakMode = .byTruncatingMiddle
            name.setContentCompressionResistancePriority(.required, for: .horizontal)
            let detail = label(entry.isDir ? "" : formatBytes(entry.size), size: 10, color: WMTheme.muted)
            var rowViews: [NSView] = [icon, name, detail, spacer()]
            if !entry.isDir {
                let dl = ClosureButton(title: "下载") { [weak self] in self?.download(entry) }
                rowViews.append(dl)
            } else {
                let open = ClosureButton(title: "打开") { [weak self] in self?.list(entry.path) }
                rowViews.append(open)
            }
            let row = hstack(rowViews, spacing: 8)
            listStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: listStack.widthAnchor).isActive = true
        }
    }

    private func list(_ path: String) {
        currentPath = path
        pathLabel.stringValue = path
        var msg: [String: Any] = ["type": "file:list", "path": path]
        if let e = e2ee { msg["e2eePub"] = e.publicKey }
        client?.sendJSON(msg)
    }

    private func parentPath() -> String? {
        var p = currentPath
        while p.count > 1 && (p.hasSuffix("/") || p.hasSuffix("\\")) { p.removeLast() }
        guard let idx = p.lastIndex(where: { $0 == "/" || $0 == "\\" }) else { return nil }
        if idx == p.startIndex { return nil }
        return String(p[..<idx])
    }
    private func goUp() { if let p = parentPath() { list(p) } }

    private func chooseUpload() {
        guard !currentPath.isEmpty else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let name = url.lastPathComponent
        noticeLabel.isHidden = true
        Task { @MainActor in
            do {
                let data = try Data(contentsOf: url)
                try await uploadFile(api: model.api, deviceID: device.id, directory: currentPath, name: name, data: data, e2ee: e2ee)
                noticeLabel.stringValue = "已上传：\(name)（\(formatBytes(Int64(data.count)))）"
                noticeLabel.isHidden = false
                list(currentPath)
            } catch {
                errorLabel.stringValue = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                errorLabel.isHidden = false
            }
        }
    }

    private func download(_ entry: FileEntry) {
        noticeLabel.isHidden = true
        Task { @MainActor in
            do {
                let data = try await downloadFile(api: model.api, deviceID: device.id, path: entry.path, e2ee: e2ee)
                let panel = NSSavePanel()
                panel.nameFieldStringValue = entry.name
                if panel.runModal() == .OK, let url = panel.url {
                    try data.write(to: url, options: .atomic)
                    noticeLabel.stringValue = "已保存到：\(url.path)"
                    noticeLabel.isHidden = false
                }
            } catch {
                errorLabel.stringValue = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                errorLabel.isHidden = false
            }
        }
    }

    private func formatBytes(_ bytes: Int64) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        if bytes < 1024 * 1024 { return String(format: "%.1f KB", Double(bytes) / 1024) }
        return String(format: "%.1f MB", Double(bytes) / (1024 * 1024))
    }
}

// MARK: - Screen Media

final class RemoteImageView: NSImageView {
    var onPointer: ((Double, Double, String) -> Void)?
    var onScroll: ((Double, Double) -> Void)?
    var dragging = false

    override var acceptsFirstResponder: Bool { true }

    private func norm(_ event: NSEvent) -> (Double, Double) {
        let p = convert(event.locationInWindow, from: nil)
        let w = max(bounds.width, 1)
        let h = max(bounds.height, 1)
        return (min(max(Double(p.x / w), 0), 1), min(max(Double((h - p.y) / h), 0), 1))
    }

    override func mouseDown(with event: NSEvent) {
        let p = norm(event)
        onPointer?(p.0, p.1, "click")
    }
    override func mouseDragged(with event: NSEvent) {
        let p = norm(event)
        onPointer?(p.0, p.1, "move")
    }
    override func scrollWheel(with event: NSEvent) {
        onScroll?(Double(event.scrollingDeltaX) / 20, Double(event.scrollingDeltaY) / 20)
    }
}

final class ScreenMediaViewController: NSViewController {
    private var e2ee: E2EE?
    let model: AppModel
    let device: ServerDevice
    weak var main: MainViewController?
    private var client: WebSocketClient?
    private var webrtc: WebRTCScreenController?
    private let imageView = RemoteImageView()
    private let rtcView = RTCMTLVideoView(frame: .zero)
    private let mediaBox = NSView()
    private let statusLabel = label("未连接", size: 11, weight: .semibold, color: WMTheme.muted)
    private let errorLabel = label("", size: 12, color: WMTheme.red)
    private let textField = SubmitField()
    private var frames = 0
    private weak var headerView: NSView?
    private weak var bottomBar: NSView?

    init(model: AppModel, device: ServerDevice, main: MainViewController) {
        self.model = model; self.device = device; self.main = main
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        view = NSView()
        view.wantsLayer = true
        view.layer?.backgroundColor = WMTheme.background.cgColor
    }

    private func styleGlass(_ v: NSView, radius: CGFloat) {
        v.wantsLayer = true
        v.layer?.backgroundColor = NSColor(calibratedWhite: 0.07, alpha: 0.92).cgColor
        v.layer?.cornerRadius = radius
        v.layer?.borderWidth = 1
        v.layer?.borderColor = NSColor(calibratedWhite: 1, alpha: 0.12).cgColor
        v.translatesAutoresizingMaskIntoConstraints = false
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let back = ClosureButton(title: "‹ 设备") { [weak self] in guard let self else { return }; self.main?.showDeviceDetail(self.device) }
        let titleLabel = label(device.name, size: 16, weight: .semibold, color: WMTheme.text)
        let subtitle = label("远程桌面 · WebRTC H.264 硬件编码", size: 11, color: WMTheme.muted)
        statusLabel.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        let statusPill = NSView()
        styleGlass(statusPill, radius: 11)
        statusPill.addSubview(statusLabel)
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            statusLabel.leadingAnchor.constraint(equalTo: statusPill.leadingAnchor, constant: 10),
            statusLabel.trailingAnchor.constraint(equalTo: statusPill.trailingAnchor, constant: -10),
            statusLabel.topAnchor.constraint(equalTo: statusPill.topAnchor, constant: 4),
            statusLabel.bottomAnchor.constraint(equalTo: statusPill.bottomAnchor, constant: -4),
        ])
        let fullButton = ClosureButton(title: "⤢ 全屏") { [weak self] in self?.view.window?.toggleFullScreen(nil) }
        let header = hstack([back, vstack([titleLabel, subtitle], spacing: 1), spacer(), statusPill, fullButton], spacing: 10)
        headerView = header
        header.translatesAutoresizingMaskIntoConstraints = true
        view.addSubview(header)

        errorLabel.maximumNumberOfLines = 2
        errorLabel.isHidden = true
        errorLabel.translatesAutoresizingMaskIntoConstraints = true
        view.addSubview(errorLabel)

        mediaBox.translatesAutoresizingMaskIntoConstraints = true
        mediaBox.wantsLayer = true
        mediaBox.layer?.backgroundColor = NSColor.black.cgColor
        mediaBox.layer?.cornerRadius = 16
        mediaBox.layer?.masksToBounds = true
        mediaBox.layer?.borderWidth = 1
        mediaBox.layer?.borderColor = NSColor(calibratedWhite: 1, alpha: 0.08).cgColor
        view.addSubview(mediaBox)

        rtcView.translatesAutoresizingMaskIntoConstraints = false
        mediaBox.addSubview(rtcView)

        // Transparent event overlay stays above the video to receive pointer/scroll input.
        imageView.wantsLayer = true
        imageView.layer?.backgroundColor = NSColor.clear.cgColor
        imageView.imageScaling = .scaleAxesIndependently
        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.isHidden = false
        imageView.onPointer = { [weak self] x, y, mode in
            self?.client?.sendJSON(["type": "input:pointer", "x": x, "y": y, "button": mode == "click" ? 1 : 0, "data": mode])
        }
        imageView.onScroll = { [weak self] dx, dy in
            self?.client?.sendJSON(["type": "input:scroll", "deltaX": dx, "deltaY": dy])
        }
        mediaBox.addSubview(imageView)
        NSLayoutConstraint.activate([
            rtcView.leadingAnchor.constraint(equalTo: mediaBox.leadingAnchor),
            rtcView.trailingAnchor.constraint(equalTo: mediaBox.trailingAnchor),
            rtcView.topAnchor.constraint(equalTo: mediaBox.topAnchor),
            rtcView.bottomAnchor.constraint(equalTo: mediaBox.bottomAnchor),
            imageView.leadingAnchor.constraint(equalTo: mediaBox.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: mediaBox.trailingAnchor),
            imageView.topAnchor.constraint(equalTo: mediaBox.topAnchor),
            imageView.bottomAnchor.constraint(equalTo: mediaBox.bottomAnchor),
        ])

        let bar = NSView()
        bar.wantsLayer = true
        bar.layer?.backgroundColor = NSColor(calibratedWhite: 0.07, alpha: 0.94).cgColor
        bar.layer?.cornerRadius = 14
        bar.layer?.borderWidth = 1
        bar.layer?.borderColor = NSColor(calibratedWhite: 1, alpha: 0.14).cgColor
        bottomBar = bar
        bar.translatesAutoresizingMaskIntoConstraints = true
        view.addSubview(bar)

        textField.placeholderString = "向远端发送文本…"
        textField.font = NSFont.systemFont(ofSize: 13)
        textField.translatesAutoresizingMaskIntoConstraints = false
        textField.heightAnchor.constraint(equalToConstant: 32).isActive = true
        textField.widthAnchor.constraint(equalToConstant: 260).isActive = true
        textField.onSubmit = { [weak self] in self?.sendText() }
        let sendBtn = ClosureButton(title: "发送") { [weak self] in self?.sendText() }
        let sep1 = NSView()
        sep1.wantsLayer = true
        sep1.layer?.backgroundColor = NSColor(calibratedWhite: 1, alpha: 0.12).cgColor
        sep1.translatesAutoresizingMaskIntoConstraints = false
        sep1.widthAnchor.constraint(equalToConstant: 1).isActive = true
        sep1.heightAnchor.constraint(equalToConstant: 22).isActive = true
        let enter = ClosureButton(title: "Enter") { [weak self] in self?.sendScreenKey("enter") }
        let esc = ClosureButton(title: "Esc") { [weak self] in self?.sendScreenKey("escape") }
        let tab = ClosureButton(title: "Tab") { [weak self] in self?.sendScreenKey("tab") }
        let hints = label("拖动移动 · 单击点击 · 滚轮滚动", size: 10.5, color: WMTheme.muted)
        let barStack = hstack([textField, sendBtn, sep1, enter, esc, tab, spacer(), hints], spacing: 7)
        barStack.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(barStack)
        NSLayoutConstraint.activate([
            barStack.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 10),
            barStack.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -12),
            barStack.topAnchor.constraint(equalTo: bar.topAnchor, constant: 8),
            barStack.bottomAnchor.constraint(equalTo: bar.bottomAnchor, constant: -8),
            bar.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            bar.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -18),
        ])

    }

    override func viewDidLayout() {
        super.viewDidLayout()
        let w = view.bounds.width
        let h = view.bounds.height
        guard w > 0, h > 0 else { return }
        headerView?.frame = NSRect(x: 18, y: h - 58, width: w - 36, height: 42)
        errorLabel.frame = NSRect(x: 18, y: h - 82, width: w - 36, height: 18)
        mediaBox.frame = NSRect(x: 14, y: 14, width: w - 28, height: max(200, h - 70))
        rtcView.frame = mediaBox.bounds
        imageView.frame = mediaBox.bounds
        if let bar = bottomBar {
            let bw = min(760, w - 72)
            bar.frame = NSRect(x: (w - bw) / 2, y: 24, width: bw, height: 48)
        }
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        if client == nil { Task { await connect() } }
    }
    override func viewWillDisappear() {
        super.viewWillDisappear()
        client?.sendJSON(["type": "screen-media:stop"])
        client?.close(); client = nil
        webrtc?.close(); webrtc = nil
    }

    private func showError(_ text: String) {
        DispatchQueue.main.async { [weak self] in
            self?.errorLabel.stringValue = text
            self?.errorLabel.isHidden = false
        }
    }

    private func connect() async {
        e2ee = device.capabilities?.e2eeKey.flatMap { E2EE(devicePublicKeyBase64: $0) }
        do {
            let c = try await model.api.openWebSocket(device: device.id, kind: "screen-media", path: "/ws/screen-media")
            client = c
            let rtcConfig = (try? await model.api.rtcConfig(device: device.id)) ?? [:]
            let rawServers = rtcConfig["iceServers"] as? [[String: Any]] ?? []
            c.onText = { [weak self] text in
                guard let self, let obj = parseJSONObject(text), let type = obj["type"] as? String else { return }
                switch type {
                case "screen-media:answer":
                    if let data = obj["data"] as? String { self.webrtc?.handleAnswer(base64: data) }
                case "screen-media:ice":
                    if let data = obj["data"] as? String { self.webrtc?.handleIce(base64: data) }
                case "screen-media:frame":
                    // Legacy JPEG fallback from older nodes.
                    if let data = openSessionData(self.e2ee, obj), let img = NSImage(data: data) {
                        self.imageView.image = img
                        self.imageView.isHidden = false
                        self.frames += 1
                        self.statusLabel.stringValue = "旧节点 JPEG 回退 · \(self.frames) 帧"
                        self.errorLabel.isHidden = true
                    }
                case "screen-media:error":
                    self.showError((obj["error"] as? String) ?? "远程桌面错误")
                default: break
                }
            }
            c.onClosed = { [weak self] _ in
                self?.statusLabel.stringValue = "已断开"
                self?.statusLabel.textColor = WMTheme.muted
                self?.webrtc?.close()
            }
            c.connect()
            let controller = WebRTCScreenController(renderView: rtcView)
            webrtc = controller
            controller.onSendSignal = { [weak c] payload in c?.sendJSON(payload) }
            controller.onState = { [weak self] (text: String, live: Bool) in
                self?.statusLabel.stringValue = "● " + text
                self?.statusLabel.textColor = live ? WMTheme.green : WMTheme.muted
                if live { self?.errorLabel.isHidden = true; self?.imageView.isHidden = true }
            }
            controller.onError = { [weak self] msg in self?.showError(msg) }
            controller.start(iceServers: rawServers)
            if let e = e2ee {
                var msg: [String: Any] = ["type": "input:text"]
                msg.merge(e.payloadFields("")) { _, b in b }
                c.sendJSON(msg)
            }
            statusLabel.stringValue = "● 正在协商 WebRTC H264…"
            statusLabel.textColor = WMTheme.muted
            errorLabel.isHidden = true
        } catch {
            showError((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }

    private func sendScreenKey(_ key: String) {
        if let e = e2ee {
            var msg: [String: Any] = ["type": "input:key"]
            msg.merge(e.payloadFields(key)) { _, b in b }
            client?.sendJSON(msg)
        } else {
            client?.sendJSON(["type": "input:key", "data": key])
        }
    }

    private func sendText() {
        let t = textField.stringValue
        if !t.isEmpty {
            if let e = e2ee {
                var msg: [String: Any] = ["type": "input:text"]
                msg.merge(e.payloadFields(t)) { _, b in b }
                client?.sendJSON(msg)
            } else {
                client?.sendJSON(["type": "input:text", "data": t])
            }
            textField.stringValue = ""
        }
    }
}

