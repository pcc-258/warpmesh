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
    private var chatMode = false
    private var chatBusy = false
    private var chatAssistantOpen = false
    private let agentRow = NSStackView()
    private let statusLabel = label("未连接", size: 11, weight: .semibold, color: WMTheme.muted)
    private let errorLabel = label("", size: 12, color: WMTheme.red)
    private var closeBtn: NSButton!
    private var termBox: NSView!
    private var toolbarView: NSView!
    private var chatBox: NSView!
    private var chatInputBar: NSView!
    private var chatInput: SubmitField!
    private var chatScroll: NSScrollView!
    private var chatTextView: NSTextView!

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

    override func viewDidLoad() {
        super.viewDidLoad()
        let back = ClosureButton(title: "‹ 返回") { [weak self] in guard let self else { return }; self.main?.showDeviceDetail(self.device) }
        let header = hstack([back, vstack([label("\(device.name) · Agent", size: 16, weight: .semibold), label("DSH 对话页面 · Codex 终端会话 · 引擎运行在远端电脑", size: 11, color: WMTheme.muted)], spacing: 2), spacer(), statusLabel], spacing: 10)
        errorLabel.maximumNumberOfLines = 3
        errorLabel.isHidden = true
        agentRow.orientation = .horizontal
        agentRow.spacing = 8
        agentRow.translatesAutoresizingMaskIntoConstraints = false
        closeBtn = ClosureButton(title: "结束会话") { [weak self] in self?.closeAgent() }
        closeBtn.isHidden = true
        let clear = ClosureButton(title: "清屏") { [weak self] in self?.bridge.reset() }
        let agentBar = hstack([agentRow, spacer(), clear, closeBtn], spacing: 8)

        // PTY terminal mode (Codex / compatibility)
        bridge.terminalView.translatesAutoresizingMaskIntoConstraints = false
        termBox = NSView()
        termBox.wantsLayer = true
        termBox.layer?.backgroundColor = NSColor(red: 0.043, green: 0.067, blue: 0.09, alpha: 1).cgColor
        termBox.layer?.cornerRadius = 14
        termBox.layer?.borderColor = NSColor.white.withAlphaComponent(0.08).cgColor
        termBox.layer?.borderWidth = 1
        termBox.translatesAutoresizingMaskIntoConstraints = false
        termBox.addSubview(bridge.terminalView)
        let emptyHint = label("选择一个 Agent 开始会话。DSH 使用对话页面；Codex 使用 PTY 终端。", size: 12, color: WMTheme.muted)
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
        ])
        toolbarView = makeTerminalToolbar(bridge, onInterrupt: { [weak self] in self?.interrupt() })

        // ACP chat mode (DSH)
        chatBox = NSView()
        chatBox.translatesAutoresizingMaskIntoConstraints = false
        chatBox.wantsLayer = true
        chatBox.layer?.backgroundColor = NSColor(red: 0.055, green: 0.07, blue: 0.095, alpha: 1).cgColor
        chatBox.layer?.cornerRadius = 16
        chatBox.layer?.borderWidth = 1
        chatBox.layer?.borderColor = NSColor.white.withAlphaComponent(0.09).cgColor
        chatScroll = NSScrollView()
        chatScroll.drawsBackground = false
        chatScroll.hasVerticalScroller = true
        chatScroll.autohidesScrollers = true
        chatScroll.translatesAutoresizingMaskIntoConstraints = false
        chatTextView = NSTextView()
        chatTextView.isEditable = false
        chatTextView.isSelectable = true
        chatTextView.drawsBackground = false
        chatTextView.textColor = WMTheme.text
        chatTextView.font = NSFont.systemFont(ofSize: 13)
        chatTextView.textContainerInset = NSSize(width: 16, height: 14)
        chatTextView.isVerticallyResizable = true
        chatTextView.isHorizontallyResizable = false
        chatTextView.autoresizingMask = [.width]
        chatTextView.textContainer?.widthTracksTextView = true
        chatScroll.documentView = chatTextView
        chatBox.addSubview(chatScroll)
        NSLayoutConstraint.activate([
            chatScroll.leadingAnchor.constraint(equalTo: chatBox.leadingAnchor),
            chatScroll.trailingAnchor.constraint(equalTo: chatBox.trailingAnchor),
            chatScroll.topAnchor.constraint(equalTo: chatBox.topAnchor),
            chatScroll.bottomAnchor.constraint(equalTo: chatBox.bottomAnchor),
        ])
        chatInput = SubmitField()
        chatInput.placeholderString = "给 DSH 发消息，例如：分析当前项目结构"
        chatInput.font = NSFont.systemFont(ofSize: 13)
        chatInput.translatesAutoresizingMaskIntoConstraints = false
        chatInput.heightAnchor.constraint(equalToConstant: 34).isActive = true
        chatInput.onSubmit = { [weak self] in self?.sendPrompt() }
        let send = ClosureButton(title: "发送") { [weak self] in self?.sendPrompt() }
        chatInputBar = hstack([chatInput, send], spacing: 8)

        let stack = vstack([header, errorLabel, agentBar, termBox, toolbarView, chatBox, chatInputBar], spacing: 8)
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -18),
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -16),
            agentBar.widthAnchor.constraint(equalTo: stack.widthAnchor),
            termBox.widthAnchor.constraint(equalTo: stack.widthAnchor),
            termBox.heightAnchor.constraint(greaterThanOrEqualToConstant: 300),
            toolbarView.widthAnchor.constraint(equalTo: stack.widthAnchor),
            chatBox.widthAnchor.constraint(equalTo: stack.widthAnchor),
            chatBox.heightAnchor.constraint(greaterThanOrEqualToConstant: 300),
            chatInputBar.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        setChatMode(false, hideTerminal: true)
        bridge.onInput = { [weak self] data in
            let text = String(decoding: data, as: UTF8.self)
            guard let self, !self.chatMode else { return }
            var msg: [String: Any] = ["type": "agent:input"]
            if let e = self.e2ee { msg.merge(e.payloadFields(text)) { _, b in b } } else { msg["data"] = text }
            self.client?.sendJSON(msg)
        }
        bridge.onResize = { [weak self] cols, rows in
            guard let self, !self.chatMode else { return }
            var msg: [String: Any] = ["type": "agent:resize", "cols": cols, "rows": rows]
            if let e = self.e2ee { msg["e2eePub"] = e.publicKey }
            self.client?.sendJSON(msg)
        }
    }

    private func setChatMode(_ on: Bool, hideTerminal: Bool = false) {
        chatMode = on
        termBox.isHidden = hideTerminal || on
        toolbarView.isHidden = hideTerminal || on
        chatBox.isHidden = !on
        chatInputBar.isHidden = !on
        chatInput.isEnabled = on && running && !chatBusy
        if !on && !hideTerminal { termBox.isHidden = false; toolbarView.isHidden = false }
    }

    private func appendChat(_ text: String, color: NSColor = WMTheme.text, bold: Bool = false, mono: Bool = false) {
        guard !text.isEmpty else { return }
        let font = mono ? NSFont.monospacedSystemFont(ofSize: 12, weight: bold ? .semibold : .regular) : NSFont.systemFont(ofSize: 13, weight: bold ? .semibold : .regular)
        let attr = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
        DispatchQueue.main.async { [weak self] in
            self?.chatTextView.textStorage?.append(attr)
            self?.chatTextView.scrollToEndOfDocument(nil)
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
                    self.starting = false; self.running = true
                    let kind = (obj["agentKind"] as? String) ?? "pty"
                    if kind == "acp" {
                        self.chatBusy = false; self.chatAssistantOpen = false
                        self.chatTextView.string = ""
                        self.appendChat("● 已连接 \(self.activeAgent?.name ?? "DSH") · 远端 ACP 引擎\n", color: WMTheme.green, bold: true)
                        self.setChatMode(true)
                    } else {
                        self.setChatMode(false)
                    }
                    self.updateStatus()
                case "agent:message":
                    if let data = openSessionData(self.e2ee, obj) { self.handleAgentMessage(data) }
                case "agent:output":
                    if let data = openSessionData(self.e2ee, obj) { self.bridge.feed(data) }
                case "agent:exit":
                    self.running = false; self.starting = false; self.chatBusy = false
                    if self.chatMode { self.appendChat("\n— 会话已结束 —\n", color: WMTheme.muted) } else { self.bridge.feed("\r\n[进程已退出]\r\n") }
                    self.activeAgent = nil
                    self.chatInput.isEnabled = false
                    self.updateStatus()
                case "agent:error":
                    self.starting = false; self.chatBusy = false
                    self.errorLabel.stringValue = (obj["error"] as? String) ?? "Agent 操作失败"
                    self.errorLabel.isHidden = false
                    self.updateStatus()
                default: break
                }
            }
            c.onClosed = { [weak self] _ in
                self?.connected = false; self?.running = false; self?.starting = false; self?.chatBusy = false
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

    private func handleAgentMessage(_ data: Data) {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        let kind = obj["kind"] as? String ?? ""
        switch kind {
        case "agent_message_chunk":
            let chunk = obj["text"] as? String ?? ""
            if !self.chatAssistantOpen { self.appendChat("\nDSH  ", color: WMTheme.cyan, bold: true); self.chatAssistantOpen = true }
            self.appendChat(chunk, color: WMTheme.text)
        case "agent_thought_chunk":
            let chunk = obj["text"] as? String ?? ""
            if !self.chatAssistantOpen { self.appendChat("\n思考  ", color: WMTheme.muted, bold: true) ; self.chatAssistantOpen = true }
            self.appendChat(chunk, color: WMTheme.muted)
        case "tool_call", "tool_call_update":
            let title = obj["title"] as? String ?? "工具调用"
            let status = obj["status"] as? String ?? ""
            self.appendChat("\n[工具] \(title)\(status.isEmpty ? "" : " · \(status)")", color: WMTheme.muted, mono: true)
        case "done":
            self.chatBusy = false; self.chatAssistantOpen = false
            self.appendChat("\n", color: WMTheme.text)
            self.chatInput.isEnabled = self.running
            self.updateStatus()
        case "error":
            self.chatBusy = false; self.chatAssistantOpen = false
            self.appendChat("\n[错误] \(obj["error"] as? String ?? "未知错误")\n", color: WMTheme.red)
            self.chatInput.isEnabled = self.running
        default: break
        }
    }

    private func sendPrompt() {
        guard chatMode, running, !chatBusy, let text = chatInput.stringValue.nilIfBlank else { return }
        chatInput.stringValue = ""
        chatBusy = true
        chatAssistantOpen = false
        appendChat("\n你  ", color: WMTheme.muted, bold: true)
        appendChat(text + "\n", color: WMTheme.text)
        var msg: [String: Any] = ["type": "agent:prompt"]
        if let e = e2ee { msg.merge(e.payloadFields(text)) { _, b in b } } else { msg["data"] = text }
        client?.sendJSON(msg)
        chatInput.isEnabled = false
        updateStatus()
    }

    private func interrupt() {
        guard running else { return }
        client?.sendJSON(["type": "agent:interrupt"])
        if chatMode { chatBusy = false; updateStatus() }
    }

    private func rebuildAgents() {
        agentRow.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for agent in agents {
            let label = agent.available ? "\(agent.name) · \(agent.kind)" : "\(agent.name) · 不可用"
            let b = ClosureButton(title: label) { [weak self] in self?.start(agent) }
            b.isEnabled = agent.available && !running && !starting
            b.contentTintColor = agent.available ? WMTheme.text : WMTheme.muted
            agentRow.addArrangedSubview(b)
        }
        if agents.isEmpty { agentRow.addArrangedSubview(label(connected ? "该节点未配置 Agent CLI" : "正在读取 Agent 列表…", size: 12, color: WMTheme.muted)) }
        updateStatus()
    }

    private func updateStatus() {
        if let agent = activeAgent {
            let mode = agent.kind == "acp" ? "对话" : "终端"
            statusLabel.stringValue = "\(agent.name) · \(mode)\(starting ? " · 启动中" : (running ? (chatBusy ? " · 生成中" : " · 运行中") : " · 已结束"))"
            statusLabel.textColor = running ? WMTheme.green : WMTheme.yellow
        } else {
            statusLabel.stringValue = connected ? "已连接" : "未连接"
            statusLabel.textColor = connected ? WMTheme.green : WMTheme.muted
        }
        closeBtn.isHidden = !(running || starting)
        if let hint = view.viewWithTag(201) { hint.isHidden = activeAgent != nil || chatMode }
        for b in agentRow.arrangedSubviews { if let btn = b as? NSButton { btn.isEnabled = !running && !starting && btn.contentTintColor != WMTheme.muted } }
        chatInput.isEnabled = chatMode && running && !chatBusy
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
        running = false; starting = false; chatBusy = false; activeAgent = nil; chatAssistantOpen = false
        setChatMode(false)
        if let hint = view.viewWithTag(201) { hint.isHidden = false }
        updateStatus()
    }
}

extension String {
    var nilIfBlank: String? { let t = trimmingCharacters(in: .whitespacesAndNewlines); return t.isEmpty ? nil : t }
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
    var onKey: ((NSEvent) -> Void)?
    var dragging = false

    override var acceptsFirstResponder: Bool { true }

    private func norm(_ event: NSEvent) -> (Double, Double) {
        let p = convert(event.locationInWindow, from: nil)
        let w = max(bounds.width, 1)
        let h = max(bounds.height, 1)
        return (min(max(Double(p.x / w), 0), 1), min(max(Double((h - p.y) / h), 0), 1))
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let p = norm(event)
        onPointer?(p.0, p.1, "click")
    }
    override func keyDown(with event: NSEvent) {
        if let onKey { onKey(event) } else { super.keyDown(with: event) }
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
    private var exitButton: NSButton?
    private let errorLabel = label("", size: 12, color: WMTheme.red)
    private var frames = 0

    init(model: AppModel, device: ServerDevice, main: MainViewController) {
        self.model = model; self.device = device; self.main = main
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        view = NSView()
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.black.cgColor
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        mediaBox.wantsLayer = true
        mediaBox.layer?.backgroundColor = NSColor.black.cgColor
        mediaBox.layer?.masksToBounds = true
        view.addSubview(mediaBox)
        rtcView.wantsLayer = true
        mediaBox.addSubview(rtcView)
        imageView.wantsLayer = true
        imageView.layer?.backgroundColor = NSColor.clear.cgColor
        imageView.imageScaling = .scaleAxesIndependently
        imageView.onPointer = { [weak self] x, y, mode in
            self?.client?.sendJSON(["type": "input:pointer", "x": x, "y": y, "button": mode == "click" ? 1 : 0, "data": mode])
        }
        imageView.onScroll = { [weak self] dx, dy in
            self?.client?.sendJSON(["type": "input:scroll", "deltaX": dx, "deltaY": dy])
        }
        imageView.onKey = { [weak self] event in self?.handleKey(event) }
        mediaBox.addSubview(imageView)
        let ex = ClosureButton(title: "‹ 退出") { [weak self] in self?.exitSession() }
        ex.wantsLayer = true
        ex.layer?.backgroundColor = NSColor(calibratedWhite: 0.05, alpha: 0.72).cgColor
        ex.layer?.cornerRadius = 9
        ex.layer?.borderWidth = 1
        ex.layer?.borderColor = NSColor(calibratedWhite: 1, alpha: 0.16).cgColor
        ex.contentTintColor = NSColor.white
        ex.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        view.addSubview(ex)
        exitButton = ex
        errorLabel.maximumNumberOfLines = 2
        errorLabel.isHidden = true
        errorLabel.wantsLayer = true
        errorLabel.layer?.backgroundColor = NSColor(calibratedWhite: 0.05, alpha: 0.78).cgColor
        errorLabel.layer?.cornerRadius = 8
        errorLabel.alignment = .center
        view.addSubview(errorLabel)
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        let b = view.bounds
        guard b.width > 0, b.height > 0 else { return }
        mediaBox.frame = b
        rtcView.frame = mediaBox.bounds
        imageView.frame = mediaBox.bounds
        exitButton?.frame = NSRect(x: 14, y: b.height - 42, width: 84, height: 30)
        errorLabel.frame = NSRect(x: 24, y: 18, width: min(520, b.width - 48), height: 28)
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        main?.setImmersive(true)
    }
    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(imageView)
        if client == nil { Task { await connect() } }
    }
    override func viewWillDisappear() {
        super.viewWillDisappear()
        main?.setImmersive(false)
        client?.sendJSON(["type": "screen-media:stop"])
        client?.close(); client = nil
        webrtc?.close(); webrtc = nil
    }

    private func exitSession() {
        main?.showDeviceDetail(device)
    }

    private func handleKey(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let chars = (event.charactersIgnoringModifiers ?? "").lowercased()
        if flags.contains(.command) {
            if chars == "w" { exitSession(); return }
            if chars == "f" { view.window?.toggleFullScreen(nil); return }
            if chars == "q" { NSApp.terminate(nil); return }
            return
        }
        if flags.contains(.control) || flags.contains(.option) { return }
        switch event.keyCode {
        case 36, 76: sendScreenKey("enter"); return
        case 48: sendScreenKey("tab"); return
        case 51: sendScreenKey("backspace"); return
        case 53: sendScreenKey("escape"); return
        case 117: sendScreenKey("delete"); return
        case 123: sendScreenKey("left"); return
        case 124: sendScreenKey("right"); return
        case 125: sendScreenKey("down"); return
        case 126: sendScreenKey("up"); return
        default: break
        }
        if let text = event.characters, !text.isEmpty { sendText(text) }
    }

    private func showError(_ text: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.errorLabel.stringValue = "  " + text + "  "
            self.errorLabel.isHidden = false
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
                    if let data = openSessionData(self.e2ee, obj), let img = NSImage(data: data) {
                        self.imageView.image = img
                        self.frames += 1
                    }
                case "screen-media:error":
                    self.showError((obj["error"] as? String) ?? "远程桌面错误")
                default: break
                }
            }
            c.onClosed = { [weak self] _ in
                self?.showError("远程桌面连接已断开")
                self?.webrtc?.close()
            }
            c.connect()
            let controller = WebRTCScreenController(renderView: rtcView)
            webrtc = controller
            controller.onSendSignal = { [weak c] payload in c?.sendJSON(payload) }
            controller.onState = { [weak self] (text: String, live: Bool) in
                if live { self?.errorLabel.isHidden = true }
                _ = text
            }
            controller.onError = { [weak self] msg in self?.showError(msg) }
            controller.start(iceServers: rawServers)
            if let e = e2ee {
                var msg: [String: Any] = ["type": "input:text"]
                msg.merge(e.payloadFields("")) { _, b in b }
                c.sendJSON(msg)
            }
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

    private func sendText(_ text: String) {
        guard !text.isEmpty else { return }
        if let e = e2ee {
            var msg: [String: Any] = ["type": "input:text"]
            msg.merge(e.payloadFields(text)) { _, b in b }
            client?.sendJSON(msg)
        } else {
            client?.sendJSON(["type": "input:text", "data": text])
        }
    }
}


