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

// MARK: - Desktop chat bubbles

final class AgentBubbleRow: NSView {
    let role: String
    let kind: String
    let bubble = NSView()
    let textLabel = NSTextField(wrappingLabelWithString: "")
    var rawText: String

    init(role: String, text: String, kind: String = "text") {
        self.role = role; self.kind = kind; self.rawText = text
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        bubble.translatesAutoresizingMaskIntoConstraints = false
        bubble.wantsLayer = true
        bubble.layer?.cornerRadius = role == "user" ? 16 : 13
        let isUser = role == "user"
        let isTool = role == "tool"
        let isSystem = role == "system"
        let bg: NSColor
        if isUser { bg = NSColor(red: 0.12, green: 0.54, blue: 0.55, alpha: 1) }
        else if isTool { bg = NSColor(red: 0.12, green: 0.15, blue: 0.19, alpha: 1) }
        else if isSystem { bg = NSColor(red: 0.10, green: 0.12, blue: 0.15, alpha: 1) }
        else if kind == "thought" { bg = NSColor(red: 0.085, green: 0.10, blue: 0.13, alpha: 1) }
        else { bg = NSColor(red: 0.10, green: 0.125, blue: 0.16, alpha: 1) }
        bubble.layer?.backgroundColor = bg.cgColor
        bubble.layer?.borderWidth = isUser ? 0 : 1
        bubble.layer?.borderColor = NSColor.white.withAlphaComponent(0.08).cgColor
        addSubview(bubble)
        textLabel.translatesAutoresizingMaskIntoConstraints = false
        textLabel.maximumNumberOfLines = 0
        textLabel.isSelectable = true
        textLabel.drawsBackground = false
        textLabel.isBordered = false
        textLabel.lineBreakMode = .byWordWrapping
        textLabel.font = isTool ? NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular) : NSFont.systemFont(ofSize: 13.5)
        textLabel.textColor = isUser ? .white : (kind == "thought" ? WMTheme.muted : WMTheme.text)
        bubble.addSubview(textLabel)
        var constraints: [NSLayoutConstraint] = [
            textLabel.leadingAnchor.constraint(equalTo: bubble.leadingAnchor, constant: 13),
            textLabel.trailingAnchor.constraint(equalTo: bubble.trailingAnchor, constant: -13),
            textLabel.topAnchor.constraint(equalTo: bubble.topAnchor, constant: 9),
            textLabel.bottomAnchor.constraint(equalTo: bubble.bottomAnchor, constant: -9),
            bubble.topAnchor.constraint(equalTo: topAnchor),
            bubble.bottomAnchor.constraint(equalTo: bottomAnchor),
        ]
        if isUser {
            constraints += [bubble.trailingAnchor.constraint(equalTo: trailingAnchor), bubble.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 120), bubble.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, multiplier: 0.78)]
        } else if isSystem {
            constraints += [bubble.centerXAnchor.constraint(equalTo: centerXAnchor), bubble.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, multiplier: 0.8)]
        } else {
            constraints += [bubble.leadingAnchor.constraint(equalTo: leadingAnchor, constant: isTool ? 30 : 0), bubble.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -100), bubble.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, multiplier: 0.82)]
        }
        NSLayoutConstraint.activate(constraints)
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }

    func setText(_ value: String) { rawText = value; refresh() }
    private func refresh() {
        let isUser = role == "user"
        let isTool = role == "tool"
        let isSystem = role == "system"
        var body = rawText
        if kind == "thought" { body = "思考 · " + rawText }
        if isTool { body = "⚙ " + rawText }
        let display = NSMutableAttributedString(string: body, attributes: [.font: textLabel.font as Any, .foregroundColor: textLabel.textColor as Any])
        if isSystem { display.addAttribute(.font, value: NSFont.systemFont(ofSize: 11, weight: .medium), range: NSRange(location: 0, length: display.length)) }
        if kind == "thought" { display.addAttribute(.font, value: NSFont.systemFont(ofSize: 12.5), range: NSRange(location: 0, length: display.length)) }
        textLabel.attributedStringValue = display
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
    private let agentStack = NSStackView()
    private let statusLabel = label("未连接", size: 11, weight: .semibold, color: WMTheme.muted)
    private let errorLabel = label("", size: 12, color: WMTheme.red)
    private let sidebarDeviceLabel = label("", size: 12, color: WMTheme.muted)
    private var workspacePopup: NSPopUpButton!
    private var modelPopup: NSPopUpButton!
    private var sessionStack: NSStackView!
    private var sessionScroll: NSScrollView!
    private var newSessionBtn: NSButton!
    private var refreshSessionsBtn: NSButton!
    private var remoteSessions: [(id: String, cwd: String)] = []
    private var workspaces: [String] = []
    private var selectedWorkspace: String = ""
    private var activeRemoteSessionId: String?
    private var activeWorkspace: String?
    private var configOptions: [[String: Any]] = []
    private var closeBtn: NSButton!
    private var newChatBtn: NSButton!
    private var termBox: NSView!
    private var toolbarView: NSView!
    private var chatBox: NSView!
    private var chatInputBar: NSView!
    private var chatInput: SubmitField!
    private var chatScroll: NSScrollView!
    private var chatDoc: NSView!
    private var chatStack: NSStackView!
    private var chatEmpty: NSView!
    private var welcomeBox: NSView!
    private var currentAssistantRow: AgentBubbleRow?
    private var currentThoughtRow: AgentBubbleRow?
    private var currentToolRow: AgentBubbleRow?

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
        buildSidebar()
        buildMain()
        setChatMode(false)
        wireTerminalBridge()
    }

    private func buildSidebar() {
        let side = NSView()
        side.wantsLayer = true
        side.layer?.backgroundColor = NSColor(red: 0.055, green: 0.072, blue: 0.095, alpha: 1).cgColor
        side.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(side)
        let top = hstack([label("⌘", size: 17, weight: .bold, color: WMTheme.cyan), vstack([label("WarpMesh Agent", size: 14, weight: .bold), label("桌面工作台 · 远端引擎", size: 10, color: WMTheme.muted)], spacing: 1)], spacing: 8)
        let agentTitle = hstack([label("AGENT 引擎", size: 10, weight: .semibold, color: WMTheme.muted), spacer(), label("E2EE", size: 9, weight: .semibold, color: WMTheme.green)], spacing: 4)
        agentStack.orientation = .vertical
        agentStack.alignment = .leading
        agentStack.spacing = 6
        agentStack.translatesAutoresizingMaskIntoConstraints = false
        workspacePopup = NSPopUpButton(); workspacePopup.translatesAutoresizingMaskIntoConstraints = false; workspacePopup.target = self; workspacePopup.action = #selector(workspaceChanged(_:))
        modelPopup = NSPopUpButton(); modelPopup.translatesAutoresizingMaskIntoConstraints = false; modelPopup.target = self; modelPopup.action = #selector(modelChanged(_:))
        newSessionBtn = ClosureButton(title: "＋ 新建会话") { [weak self] in self?.createSession() }
        refreshSessionsBtn = ClosureButton(title: "刷新会话") { [weak self] in self?.refreshSessions() }
        sessionStack = NSStackView()
        sessionStack.orientation = .vertical
        sessionStack.alignment = .leading
        sessionStack.spacing = 5
        sessionStack.translatesAutoresizingMaskIntoConstraints = true
        sessionScroll = NSScrollView()
        sessionScroll.drawsBackground = false
        sessionScroll.hasVerticalScroller = true
        sessionScroll.autohidesScrollers = true
        sessionScroll.translatesAutoresizingMaskIntoConstraints = false
        sessionScroll.documentView = sessionStack
        let sessionTitle = hstack([label("DSH 工作区与会话", size: 10, weight: .semibold, color: WMTheme.muted), spacer()], spacing: 4)
        let hint = label("DSH 支持多工作区、历史会话恢复与模型切换。\nCodex 使用对话兼容模式。\n引擎与密钥都留在本机节点。", size: 10.5, color: WMTheme.muted)
        hint.maximumNumberOfLines = 3
        let stack = vstack([top, label(device.name, size: 12, weight: .semibold), sidebarDeviceLabel, vstack([agentTitle, agentStack], spacing: 6), sessionTitle, workspacePopup, hstack([newSessionBtn, refreshSessionsBtn], spacing: 6), sessionScroll, label("模型", size: 10, weight: .semibold, color: WMTheme.muted), modelPopup, hint], spacing: 8)
        side.addSubview(stack)
        NSLayoutConstraint.activate([
            side.leadingAnchor.constraint(equalTo: view.leadingAnchor), side.topAnchor.constraint(equalTo: view.topAnchor), side.bottomAnchor.constraint(equalTo: view.bottomAnchor), side.widthAnchor.constraint(equalToConstant: 246),
            stack.leadingAnchor.constraint(equalTo: side.leadingAnchor, constant: 14), stack.trailingAnchor.constraint(equalTo: side.trailingAnchor, constant: -14), stack.topAnchor.constraint(equalTo: side.topAnchor, constant: 16), stack.bottomAnchor.constraint(equalTo: side.bottomAnchor, constant: -14), stack.widthAnchor.constraint(equalToConstant: 218),
            workspacePopup.widthAnchor.constraint(equalToConstant: 218), modelPopup.widthAnchor.constraint(equalToConstant: 218),
            sessionScroll.widthAnchor.constraint(equalToConstant: 218), sessionScroll.heightAnchor.constraint(equalToConstant: 230),
        ])
        sidebarDeviceLabel.stringValue = device.online ? "● 设备在线" : "○ 设备离线"
    }

    @objc private func workspaceChanged(_ sender: NSPopUpButton) {
        let idx = sender.indexOfSelectedItem
        guard idx >= 0 && idx < workspaces.count else { return }
        selectedWorkspace = workspaces[idx]
        rebuildSessionRows()
    }

    @objc private func modelChanged(_ sender: NSPopUpButton) {
        guard let client, let model = currentModelOption(), let choices = model["choices"] as? [[String: Any]], sender.indexOfSelectedItem >= 0, sender.indexOfSelectedItem < choices.count else { return }
        guard let value = choices[sender.indexOfSelectedItem]["value"] as? String else { return }
        client.sendJSON(["type": "agent:config:set", "configId": "model", "configValue": value])
    }

    private func currentModelOption() -> [String: Any]? {
        return configOptions.first { ($0["id"] as? String) == "model" }
    }

    private func baseName(_ path: String) -> String {
        return path.split(separator: "/").last.map(String.init) ?? path
    }

    private func rebuildWorkspaceMenu() {
        workspacePopup.removeAllItems()
        for ws in workspaces { workspacePopup.addItem(withTitle: baseName(ws)) }
        if let idx = workspaces.firstIndex(of: selectedWorkspace) { workspacePopup.selectItem(at: idx) }
        workspacePopup.isEnabled = !workspaces.isEmpty
    }

    private func rebuildModelMenu() {
        modelPopup.removeAllItems()
        guard let model = currentModelOption(), let choices = model["choices"] as? [[String: Any]] else { modelPopup.addItem(withTitle: "模型（选择会话后可用）"); modelPopup.isEnabled = false; return }
        for c in choices { modelPopup.addItem(withTitle: (c["name"] as? String) ?? (c["value"] as? String) ?? "模型") }
        if let cur = model["currentValue"] as? String, let idx = choices.firstIndex(where: { ($0["value"] as? String) == cur }) { modelPopup.selectItem(at: idx) }
        modelPopup.isEnabled = activeRemoteSessionId != nil
    }

    private func rebuildSessionRows() {
        sessionStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let filtered = remoteSessions.filter { selectedWorkspace.isEmpty || $0.cwd == selectedWorkspace }
        if filtered.isEmpty {
            let empty = label(selectedWorkspace.isEmpty ? "连接后显示历史会话" : "该工作区暂无历史会话", size: 10.5, color: WMTheme.muted)
            sessionStack.addArrangedSubview(empty)
        }
        for sess in filtered {
            let short = sess.id.count > 12 ? String(sess.id.suffix(10)) : sess.id
            let open = ClosureButton(title: "\(baseName(sess.cwd)) · \(short)") { [weak self] in self?.resumeSession(sess.id, cwd: sess.cwd) }
            open.contentTintColor = sess.id == activeRemoteSessionId ? WMTheme.cyan : WMTheme.text
            let del = ClosureButton(title: "×") { [weak self] in self?.deleteSession(sess.id) }
            let row = hstack([open, del], spacing: 4)
            row.translatesAutoresizingMaskIntoConstraints = false
            sessionStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalToConstant: 204).isActive = true
        }
        sessionStack.frame = NSRect(x: 0, y: 0, width: 204, height: max(20, sessionStack.fittingSize.height))
        sessionScroll.reflectScrolledClipView(sessionScroll.contentView)
    }

    private func createSession() {
        guard let client, !selectedWorkspace.isEmpty else { return }
        client.sendJSON(["type": "agent:session:new", "path": selectedWorkspace])
    }
    private func refreshSessions() {
        guard let client, activeAgent?.kind == "acp" else { return }
        var msg: [String: Any] = ["type": "agent:sessions"]
        if !selectedWorkspace.isEmpty { msg["path"] = selectedWorkspace }
        client.sendJSON(msg)
    }
    private func resumeSession(_ id: String, cwd: String) {
        guard let client, !id.isEmpty else { return }
        client.sendJSON(["type": "agent:session:resume", "remoteSessionId": id, "path": cwd])
    }
    private func deleteSession(_ id: String) {
        guard let client, !id.isEmpty else { return }
        client.sendJSON(["type": "agent:session:close", "remoteSessionId": id])
    }

    private func decodeControl(_ obj: [String: Any]) -> [String: Any]? {
        guard let raw = obj["data"] as? String, let data = Data(base64Encoded: raw), let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return parsed
    }

    private func applySessionList(_ obj: [String: Any]) {
        guard let payload = decodeControl(obj) else { return }
        remoteSessions = []
        if let raw = payload["sessions"] as? [[String: Any]] {
            for s in raw {
                if let id = s["sessionId"] as? String, let cwd = s["cwd"] as? String { remoteSessions.append((id: id, cwd: cwd)) }
            }
        }
        workspaces = (payload["workspaces"] as? [String]) ?? []
        if let active = payload["activeSessionId"] as? String, !active.isEmpty { activeRemoteSessionId = active }
        if selectedWorkspace.isEmpty { selectedWorkspace = activeWorkspace ?? workspaces.first ?? "" }
        workspaces = workspaces.filter { !$0.isEmpty }
        if workspaces.isEmpty { workspaces = [""] }
        rebuildWorkspaceMenu(); rebuildModelMenu(); rebuildSessionRows()
    }

    private func applySessionState(_ obj: [String: Any]) {
        guard let payload = decodeControl(obj) else { return }
        if let closed = payload["closed"] as? String {
            remoteSessions.removeAll { $0.id == closed }
            if activeRemoteSessionId == closed { activeRemoteSessionId = nil; activeWorkspace = nil; configOptions = [] }
            rebuildSessionRows(); rebuildModelMenu(); updateStatus(); return
        }
        guard let sid = payload["sessionId"] as? String, !sid.isEmpty else { return }
        let isNew = sid != activeRemoteSessionId
        activeRemoteSessionId = sid
        activeWorkspace = payload["cwd"] as? String
        if let ws = activeWorkspace, !ws.isEmpty { selectedWorkspace = ws; if !workspaces.contains(ws) { workspaces.append(ws); rebuildWorkspaceMenu() } }
        configOptions = (payload["configOptions"] as? [[String: Any]]) ?? []
        if !remoteSessions.contains(where: { $0.id == sid }) {
            remoteSessions.append((id: sid, cwd: activeWorkspace ?? selectedWorkspace))
        }
        if isNew {
            clearChat()
            _ = addRow(role: "system", text: "会话已就绪 · 工作区 \(baseName(activeWorkspace ?? selectedWorkspace))")
            chatBusy = false
            currentAssistantRow = nil; currentThoughtRow = nil; currentToolRow = nil
        }
        rebuildModelMenu(); rebuildSessionRows()
        chatInput.isEnabled = chatMode && running && !chatBusy
        updateStatus()
    }

    private func buildMain() {
        let mainView = NSView()
        mainView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(mainView)
        NSLayoutConstraint.activate([
            mainView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 246), mainView.trailingAnchor.constraint(equalTo: view.trailingAnchor), mainView.topAnchor.constraint(equalTo: view.topAnchor), mainView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        let back = ClosureButton(title: "‹ 返回") { [weak self] in guard let self else { return }; self.main?.showDeviceDetail(self.device) }
        let avatar = NSView(); avatar.wantsLayer = true; avatar.layer?.backgroundColor = WMTheme.cyan.withAlphaComponent(0.16).cgColor; avatar.layer?.cornerRadius = 12; avatar.translatesAutoresizingMaskIntoConstraints = false; avatar.widthAnchor.constraint(equalToConstant: 36).isActive = true; avatar.heightAnchor.constraint(equalToConstant: 36).isActive = true
        let glyph = NSTextField(labelWithString: "✦"); glyph.font = NSFont.systemFont(ofSize: 18); glyph.textColor = WMTheme.cyan; glyph.translatesAutoresizingMaskIntoConstraints = false; avatar.addSubview(glyph); NSLayoutConstraint.activate([glyph.centerXAnchor.constraint(equalTo: avatar.centerXAnchor), glyph.centerYAnchor.constraint(equalTo: avatar.centerYAnchor)])
        let header = hstack([back, avatar, vstack([label("\(device.name) · Agent", size: 16, weight: .bold), label("桌面工作台 · DSH 对话 / Codex 终端", size: 11, color: WMTheme.muted)], spacing: 2), spacer(), statusLabel], spacing: 10)
        errorLabel.maximumNumberOfLines = 3
        errorLabel.isHidden = true
        closeBtn = ClosureButton(title: "结束会话") { [weak self] in self?.closeAgent() }
        closeBtn.isHidden = true
        newChatBtn = ClosureButton(title: "＋ 新对话") { [weak self] in self?.newConversation() }
        newChatBtn.isHidden = true

        bridge.terminalView.translatesAutoresizingMaskIntoConstraints = false
        termBox = NSView()
        termBox.wantsLayer = true
        termBox.layer?.backgroundColor = NSColor(red: 0.043, green: 0.067, blue: 0.09, alpha: 1).cgColor
        termBox.layer?.cornerRadius = 14
        termBox.layer?.borderColor = NSColor.white.withAlphaComponent(0.08).cgColor
        termBox.layer?.borderWidth = 1
        termBox.translatesAutoresizingMaskIntoConstraints = false
        termBox.addSubview(bridge.terminalView)
        let emptyHint = label("Codex 使用 PTY 终端兼容模式。", size: 12, color: WMTheme.muted)
        emptyHint.alignment = .center
        emptyHint.translatesAutoresizingMaskIntoConstraints = false
        termBox.addSubview(emptyHint); emptyHint.tag = 201
        NSLayoutConstraint.activate([
            bridge.terminalView.leadingAnchor.constraint(equalTo: termBox.leadingAnchor, constant: 4), bridge.terminalView.trailingAnchor.constraint(equalTo: termBox.trailingAnchor, constant: -4), bridge.terminalView.topAnchor.constraint(equalTo: termBox.topAnchor, constant: 4), bridge.terminalView.bottomAnchor.constraint(equalTo: termBox.bottomAnchor, constant: -4),
            emptyHint.centerXAnchor.constraint(equalTo: termBox.centerXAnchor), emptyHint.centerYAnchor.constraint(equalTo: termBox.centerYAnchor),
        ])
        toolbarView = makeTerminalToolbar(bridge, onInterrupt: { [weak self] in self?.interrupt() })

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
        chatBox.addSubview(chatScroll)
        chatDoc = NSView()
        chatDoc.translatesAutoresizingMaskIntoConstraints = false
        chatScroll.documentView = chatDoc
        chatStack = NSStackView()
        chatStack.orientation = .vertical
        chatStack.alignment = .leading
        chatStack.spacing = 10
        chatStack.translatesAutoresizingMaskIntoConstraints = false
        chatDoc.addSubview(chatStack)
        NSLayoutConstraint.activate([
            chatScroll.leadingAnchor.constraint(equalTo: chatBox.leadingAnchor), chatScroll.trailingAnchor.constraint(equalTo: chatBox.trailingAnchor), chatScroll.topAnchor.constraint(equalTo: chatBox.topAnchor), chatScroll.bottomAnchor.constraint(equalTo: chatBox.bottomAnchor),
            chatDoc.widthAnchor.constraint(equalTo: chatScroll.contentView.widthAnchor), chatDoc.topAnchor.constraint(equalTo: chatScroll.contentView.topAnchor), chatDoc.heightAnchor.constraint(greaterThanOrEqualTo: chatScroll.contentView.heightAnchor),
            chatStack.leadingAnchor.constraint(equalTo: chatDoc.leadingAnchor, constant: 18), chatStack.trailingAnchor.constraint(equalTo: chatDoc.trailingAnchor, constant: -18), chatStack.topAnchor.constraint(equalTo: chatDoc.topAnchor, constant: 16), chatStack.bottomAnchor.constraint(equalTo: chatDoc.bottomAnchor, constant: -16),
        ])
        // Empty state card with desktop suggestion buttons
        chatEmpty = NSView(); chatEmpty.translatesAutoresizingMaskIntoConstraints = false
        let heroIcon = label("✦", size: 30, color: WMTheme.cyan)
        let heroTitle = label("和远端 DSH 开始一段对话", size: 20, weight: .bold)
        let heroText = label("引擎运行在 \(device.name) 上，手机与桌面端只负责展示和输入。\n每个 prompt 与回复都经节点端 E2EE 通道加密。", size: 12, color: WMTheme.muted)
        heroText.alignment = .center
        let s1 = ClosureButton(title: "分析当前项目结构") { [weak self] in self?.sendPrompt("分析当前项目结构") }
        let s2 = ClosureButton(title: "检查最近的代码改动") { [weak self] in self?.sendPrompt("检查最近的代码改动，并指出潜在问题") }
        let s3 = ClosureButton(title: "帮我排查一个报错") { [weak self] in self?.sendPrompt("帮我排查当前项目里的一个报错，先给出排查步骤") }
        let suggestions = hstack([s1, s2, s3], spacing: 8)
        let hero = vstack([heroIcon, heroTitle, heroText, suggestions], spacing: 10)
        hero.alignment = .centerX
        chatEmpty.addSubview(hero); hero.translatesAutoresizingMaskIntoConstraints = false
        chatBox.addSubview(chatEmpty)
        NSLayoutConstraint.activate([
            chatEmpty.centerXAnchor.constraint(equalTo: chatBox.centerXAnchor), chatEmpty.centerYAnchor.constraint(equalTo: chatBox.centerYAnchor), chatEmpty.leadingAnchor.constraint(greaterThanOrEqualTo: chatBox.leadingAnchor, constant: 24), chatEmpty.trailingAnchor.constraint(lessThanOrEqualTo: chatBox.trailingAnchor, constant: -24),
            hero.leadingAnchor.constraint(equalTo: chatEmpty.leadingAnchor), hero.trailingAnchor.constraint(equalTo: chatEmpty.trailingAnchor), hero.topAnchor.constraint(equalTo: chatEmpty.topAnchor), hero.bottomAnchor.constraint(equalTo: chatEmpty.bottomAnchor),
        ])

        welcomeBox = NSView()
        welcomeBox.translatesAutoresizingMaskIntoConstraints = false
        let wIcon = label("✦", size: 30, color: WMTheme.cyan)
        let wTitle = label("选择一个 Agent 引擎开始", size: 21, weight: .bold)
        let wText = label("DSH · 对话页面（ACP 结构化协议）\nCodex · 终端会话（PTY 兼容模式）\n引擎运行在 \(device.name)，输入与输出均走节点 E2EE 通道。", size: 12.5, color: WMTheme.muted)
        wText.alignment = .center
        wText.maximumNumberOfLines = 4
        let wStack = vstack([wIcon, wTitle, wText], spacing: 10)
        wStack.alignment = .centerX
        welcomeBox.addSubview(wStack); wStack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            wStack.centerXAnchor.constraint(equalTo: welcomeBox.centerXAnchor), wStack.centerYAnchor.constraint(equalTo: welcomeBox.centerYAnchor),
            wStack.leadingAnchor.constraint(greaterThanOrEqualTo: welcomeBox.leadingAnchor, constant: 24), wStack.trailingAnchor.constraint(lessThanOrEqualTo: welcomeBox.trailingAnchor, constant: -24),
        ])

        chatInput = SubmitField()
        chatInput.placeholderString = "给 DSH 发消息…  Enter 发送 / Shift+Enter 换行"
        chatInput.font = NSFont.systemFont(ofSize: 13.5)
        chatInput.translatesAutoresizingMaskIntoConstraints = false
        chatInput.heightAnchor.constraint(equalToConstant: 38).isActive = true
        chatInput.onSubmit = { [weak self] in self?.sendPrompt() }
        let send = ClosureButton(title: "发送 ↑") { [weak self] in self?.sendPrompt() }
        chatInputBar = hstack([chatInput, send, closeBtn], spacing: 8)

        let stack = vstack([header, errorLabel, welcomeBox, termBox, toolbarView, chatBox, newChatBtn, chatInputBar], spacing: 10)
        mainView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: mainView.leadingAnchor, constant: 20), stack.trailingAnchor.constraint(equalTo: mainView.trailingAnchor, constant: -20), stack.topAnchor.constraint(equalTo: mainView.topAnchor, constant: 16), stack.bottomAnchor.constraint(equalTo: mainView.bottomAnchor, constant: -18),
            welcomeBox.widthAnchor.constraint(equalTo: stack.widthAnchor), welcomeBox.heightAnchor.constraint(greaterThanOrEqualToConstant: 280),
            termBox.widthAnchor.constraint(equalTo: stack.widthAnchor), termBox.heightAnchor.constraint(greaterThanOrEqualToConstant: 280), toolbarView.widthAnchor.constraint(equalTo: stack.widthAnchor), chatBox.widthAnchor.constraint(equalTo: stack.widthAnchor), chatBox.heightAnchor.constraint(greaterThanOrEqualToConstant: 280), chatInputBar.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
    }

    private func wireTerminalBridge() {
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
        let idle = activeAgent == nil && !on
        welcomeBox.isHidden = !idle
        termBox.isHidden = idle || on
        toolbarView.isHidden = idle || on
        chatBox.isHidden = idle || !on
        chatInputBar.isHidden = idle || !on
        newChatBtn.isHidden = idle || !on
        chatInput.isEnabled = on && running && !chatBusy
        closeBtn.isHidden = !(running || starting)
    }

    private func clearChat() {
        for v in chatStack.arrangedSubviews { chatStack.removeArrangedSubview(v); v.removeFromSuperview() }
        currentAssistantRow = nil; currentThoughtRow = nil; currentToolRow = nil
        chatEmpty.isHidden = false
    }

    private func addRow(role: String, text: String, kind: String = "text") -> AgentBubbleRow {
        let row = AgentBubbleRow(role: role, text: text, kind: kind)
        chatStack.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: chatStack.widthAnchor).isActive = true
        chatEmpty.isHidden = true
        layoutChat()
        return row
    }

    private func layoutChat() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.view.layoutSubtreeIfNeeded()
            let height = self.chatDoc.frame.height
            let visible = self.chatScroll.contentView.bounds.height
            let y = max(0, height - visible)
            self.chatScroll.contentView.scroll(to: NSPoint(x: 0, y: y))
            self.chatScroll.reflectScrolledClipView(self.chatScroll.contentView)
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
                    if kind == "acp" || kind == "codex-json" {
                        self.chatBusy = false
                        self.activeRemoteSessionId = nil; self.activeWorkspace = nil
                        self.configOptions = []
                        self.clearChat()
                        self.setChatMode(true)
                        if kind == "acp" {
                            _ = self.addRow(role: "system", text: "选择工作区，新建或恢复一个 DSH 会话")
                            self.chatInput.isEnabled = false
                            c.sendJSON(["type": "agent:sessions", "sessionId": ""])
                        } else {
                            _ = self.addRow(role: "system", text: "已连接 \(self.activeAgent?.name ?? "Codex") · 对话模式")
                            self.chatInput.isEnabled = true
                        }
                        self.rebuildModelMenu(); self.rebuildSessionRows()
                    } else { self.setChatMode(false) }
                    self.updateStatus()
                case "agent:sessions:result":
                    self.applySessionList(obj)
                case "agent:session:state":
                    self.applySessionState(obj)
                case "agent:message":
                    if let data = openSessionData(self.e2ee, obj) { self.handleAgentMessage(data) }
                case "agent:output":
                    if let data = openSessionData(self.e2ee, obj) { self.bridge.feed(data) }
                case "agent:exit":
                    self.running = false; self.starting = false; self.chatBusy = false
                    self.activeRemoteSessionId = nil; self.activeWorkspace = nil; self.configOptions = []
                    if self.chatMode { _ = self.addRow(role: "system", text: "会话已结束") } else { self.bridge.feed("\r\n[进程已退出]\r\n") }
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
            c.connect(); connected = true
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
            if currentAssistantRow == nil { currentAssistantRow = addRow(role: "assistant", text: "", kind: "text") }
            currentAssistantRow?.setText((currentAssistantRow?.rawText ?? "") + chunk); layoutChat()
        case "agent_thought_chunk":
            let chunk = obj["text"] as? String ?? ""
            if currentThoughtRow == nil { currentThoughtRow = addRow(role: "assistant", text: "", kind: "thought") }
            currentThoughtRow?.setText((currentThoughtRow?.rawText ?? "") + chunk); layoutChat()
        case "tool_call", "tool_call_update":
            let title = obj["title"] as? String ?? "工具调用"; let status = obj["status"] as? String ?? ""
            let text = title + (status.isEmpty ? "" : " · \(status)")
            if currentToolRow != nil && currentToolRow?.rawText == text { break }
            if currentToolRow == nil || status == "completed" { currentToolRow = addRow(role: "tool", text: text, kind: "tool") } else { currentToolRow?.setText(text) }
            layoutChat()
        case "done":
            chatBusy = false; currentAssistantRow = nil; currentThoughtRow = nil; currentToolRow = nil
            chatInput.isEnabled = running
            updateStatus()
        case "error":
            chatBusy = false; currentAssistantRow = nil; currentThoughtRow = nil; currentToolRow = nil
            _ = addRow(role: "system", text: obj["error"] as? String ?? "Agent 返回错误")
            chatInput.isEnabled = running
        default: break
        }
    }

    private func sendPrompt(_ preset: String = "") {
        guard chatMode, running, !chatBusy else { return }
        if activeAgent?.kind == "acp" && activeRemoteSessionId == nil { return }
        let text: String
        if !preset.isEmpty { text = preset } else { guard let v = chatInput.stringValue.nilIfBlank else { return }; text = v; chatInput.stringValue = "" }
        chatBusy = true
        currentAssistantRow = nil; currentThoughtRow = nil; currentToolRow = nil
        _ = addRow(role: "user", text: text)
        var msg: [String: Any] = ["type": "agent:prompt"]
        if let e = e2ee { msg.merge(e.payloadFields(text)) { _, b in b } } else { msg["data"] = text }
        client?.sendJSON(msg)
        chatInput.isEnabled = false
        updateStatus()
    }

    private func newConversation() {
        guard chatMode, let agent = activeAgent else { return }
        closeAgent()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.start(agent) }
    }

    private func interrupt() {
        guard running else { return }
        client?.sendJSON(["type": "agent:interrupt"])
        if chatMode { chatBusy = false; updateStatus() }
    }

    private func rebuildAgents() {
        agentStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for agent in agents {
            let kindText = agent.kind == "acp" ? "对话 · ACP" : (agent.kind == "codex-json" ? "对话 · Codex" : "终端 · PTY")
            let b = ClosureButton(title: agent.available ? "\(agent.name)  ·  \(kindText)" : "\(agent.name) · 不可用") { [weak self] in self?.start(agent) }
            b.isEnabled = agent.available && !running && !starting
            b.contentTintColor = agent.available ? WMTheme.text : WMTheme.muted
            agentStack.addArrangedSubview(b)
        }
        if agents.isEmpty { agentStack.addArrangedSubview(label(connected ? "该节点未配置 Agent CLI" : "正在读取 Agent 列表…", size: 11, color: WMTheme.muted)) }
        updateStatus()
    }

    private func updateStatus() {
        if let agent = activeAgent {
            let mode = (agent.kind == "acp" || agent.kind == "codex-json") ? "对话" : "终端"
            statusLabel.stringValue = "\(agent.name) · \(mode)\(starting ? " · 启动中" : (running ? (chatBusy ? " · 生成中" : " · 运行中") : " · 已结束"))"
            statusLabel.textColor = running ? WMTheme.green : WMTheme.yellow
        } else {
            statusLabel.stringValue = connected ? "已连接" : "未连接"
            statusLabel.textColor = connected ? WMTheme.green : WMTheme.muted
        }
        closeBtn.isHidden = !(running || starting)
        newChatBtn.isHidden = !(chatMode && running)
        if let hint = view.viewWithTag(201) { hint.isHidden = activeAgent != nil || chatMode }
        for b in agentStack.arrangedSubviews { if let btn = b as? NSButton { btn.isEnabled = !running && !starting && btn.contentTintColor != WMTheme.muted } }
        chatInput.isEnabled = chatMode && running && !chatBusy
    }

    private func start(_ agent: AgentInfo) {
        guard let client, agent.available, !running, !starting else { return }
        bridge.reset(); activeAgent = agent; starting = true; errorLabel.isHidden = true
        welcomeBox.isHidden = true
        var startMsg: [String: Any] = ["type": "agent:start", "agentId": agent.id, "path": "", "cols": 110, "rows": 32]
        if let e = e2ee { startMsg["e2eePub"] = e.publicKey }
        client.sendJSON(startMsg); updateStatus()
    }

    private func closeAgent() {
        client?.sendJSON(["type": "agent:close"])
        running = false; starting = false; chatBusy = false; activeAgent = nil
        activeRemoteSessionId = nil; activeWorkspace = nil; configOptions = []; remoteSessions = []
        clearChat(); rebuildModelMenu(); rebuildSessionRows(); setChatMode(false)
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


