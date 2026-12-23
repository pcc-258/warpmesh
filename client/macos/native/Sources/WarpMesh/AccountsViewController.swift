import AppKit

struct NativeGrant {
    let deviceId: String
    let capabilities: [String]
}

struct NativeUser {
    let username: String
    let role: String
    let grants: [NativeGrant]
    let expiresAt: String?
}

final class AccountsViewController: NSViewController {
    let model: AppModel
    weak var main: MainViewController?
    private let rowsStack = NSStackView()
    private let statusLabel = label("正在加载账户…", size: 12, color: WMTheme.muted)
    private var users: [NativeUser] = []
    private let capDefs: [(String, String)] = [
        ("device.view", "查看"), ("terminal", "终端"), ("agent", "Agent"), ("desktop", "桌面"),
        ("files", "文件"), ("browser", "网页"), ("media", "媒体"),
    ]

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
        doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true
        doc.topAnchor.constraint(equalTo: scroll.contentView.topAnchor).isActive = true
        let title = label("账户", size: 28, weight: .bold)
        let subtitle = label("管理登录账户、角色与每台设备的细粒度权限（Owner 唯一）。", size: 12.5, color: WMTheme.muted)
        let add = primaryButton("＋  新建账户", target: self, action: #selector(addAccount))
        let header = hstack([vstack([title, subtitle], spacing: 3), spacer(), add], spacing: 12)
        rowsStack.orientation = .vertical
        rowsStack.alignment = .leading
        rowsStack.spacing = 12
        rowsStack.translatesAutoresizingMaskIntoConstraints = false
        let stack = vstack([header, statusLabel, rowsStack], spacing: 14)
        doc.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: doc.leadingAnchor, constant: 28),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: doc.trailingAnchor, constant: -28),
            stack.topAnchor.constraint(equalTo: doc.topAnchor, constant: 22),
            stack.bottomAnchor.constraint(equalTo: doc.bottomAnchor, constant: -30),
            stack.widthAnchor.constraint(equalToConstant: 820),
            doc.heightAnchor.constraint(greaterThanOrEqualTo: view.heightAnchor),
        ])
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        reload()
    }

    private func reload() {
        guard model.role == "admin" else {
            statusLabel.stringValue = "当前账户是 Operator，只有 Owner（admin）可以管理账户。"
            return
        }
        Task { @MainActor in
            do {
                let raw = try await model.api.users()
                self.users = raw.map { item in
                    let u = item["username"] as? String ?? ""
                    let role = item["role"] as? String ?? "operator"
                    let expiry = item["expiresAt"] as? String
                    let grants = (item["grants"] as? [[String: Any]] ?? []).map { g in
                        NativeGrant(deviceId: g["deviceId"] as? String ?? "", capabilities: g["capabilities"] as? [String] ?? [])
                    }
                    return NativeUser(username: u, role: role, grants: grants, expiresAt: expiry)
                }
                self.model.username = self.model.username
                await model.refresh()
                self.render()
            } catch {
                self.statusLabel.stringValue = (error as? LocalizedError)?.errorDescription ?? "加载账户失败"
            }
        }
    }

    private func render() {
        statusLabel.stringValue = "共 \(users.count) 个账户 · \(users.filter { $0.role == "admin" }.count) 个 Owner"
        for v in rowsStack.arrangedSubviews { rowsStack.removeArrangedSubview(v); v.removeFromSuperview() }
        let deviceNames = Dictionary(uniqueKeysWithValues: model.devices.map { ($0.id, $0.name) })
        for user in users {
            let row = CardView(radius: 15)
            row.translatesAutoresizingMaskIntoConstraints = false
            let avatar = AvatarView(text: user.username, size: 38)
            let rolePill = pill(user.role == "admin" ? "Owner" : "Operator", color: user.role == "admin" ? WMTheme.cyan : WMTheme.purple)
            let title = hstack([label(user.username, size: 15, weight: .semibold), rolePill], spacing: 8)
            let summaryParts = user.grants.map { grant -> String in
                let name = grant.deviceId == "*" ? "全部设备" : (deviceNames[grant.deviceId] ?? grant.deviceId)
                let caps = grant.capabilities.contains("*") ? "全部权限" : (grant.capabilities.isEmpty ? "无权限" : grant.capabilities.joined(separator: "/"))
                return "\(name): \(caps)"
            }
            let summaryText = summaryParts.isEmpty ? "未分配设备权限" : summaryParts.joined(separator: " · ")
            let summary = label(summaryText, size: 11, color: WMTheme.muted)
            summary.lineBreakMode = .byTruncatingTail
            summary.maximumNumberOfLines = 2
            let edit = ClosureButton(title: "编辑权限") { [weak self] in self?.presentEditor(existing: user) }
            var buttons: [NSView] = [edit]
            if user.role != "admin" {
                buttons.append(ClosureButton(title: "转移 Owner") { [weak self] in self?.confirmTransfer(user.username) })
                buttons.append(ClosureButton(title: "删除") { [weak self] in self?.confirmDelete(user.username) })
            }
            buttons.append(spacer())
            let left = vstack([title, summary], spacing: 3)
            let line = hstack([avatar, left, spacer()], spacing: 12)
            let actions = hstack(buttons, spacing: 8)
            let content = vstack([line, actions], spacing: 10)
            row.addSubview(content)
            NSLayoutConstraint.activate([
                content.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 16),
                content.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -16),
                content.topAnchor.constraint(equalTo: row.topAnchor, constant: 13),
                content.bottomAnchor.constraint(equalTo: row.bottomAnchor, constant: -13),
                row.widthAnchor.constraint(equalToConstant: 790),
            ])
            rowsStack.addArrangedSubview(row)
        }
        if users.isEmpty && model.role == "admin" { statusLabel.stringValue = "暂无账户" }
    }

    @objc private func addAccount() { presentEditor(existing: nil) }

    private func confirmDelete(_ username: String) {
        let a = NSAlert()
        a.messageText = "删除账户 \(username)？"
        a.informativeText = "该账户的会话会立即失效，此操作不可撤销。"
        a.addButton(withTitle: "删除")
        a.addButton(withTitle: "取消")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        Task { @MainActor in
            do { try await model.api.deleteUser(username); reload() }
            catch { statusLabel.stringValue = (error as? LocalizedError)?.errorDescription ?? "删除失败" }
        }
    }

    private func confirmTransfer(_ username: String) {
        let a = NSAlert()
        a.messageText = "把 Owner 转移给 \(username)？"
        a.informativeText = "原 Owner 将变为 Operator，当前登录会话可能失去管理权限。"
        a.addButton(withTitle: "转移")
        a.addButton(withTitle: "取消")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        Task { @MainActor in
            do { try await model.api.transferOwner(username); reload() }
            catch { statusLabel.stringValue = (error as? LocalizedError)?.errorDescription ?? "转移失败" }
        }
    }

    private func presentEditor(existing: NativeUser?) {
        let editor = AccountEditorWindow(model: model, existing: existing, devices: model.devices, capDefs: capDefs) { [weak self] in self?.reload() }
        editor.show()
    }
}

final class AccountEditorWindow: NSObject {
    let model: AppModel
    let existing: NativeUser?
    let devices: [ServerDevice]
    let capDefs: [(String, String)]
    let onSaved: () -> Void
    let window: NSWindow
    let nameField = field(placeholder: "username")
    let passField = field(placeholder: "密码（编辑时留空表示不修改）", secure: true)
    let rolePopup = NSPopUpButton()
    let errorLabel = label("", size: 12, color: WMTheme.red)
    var checks: [(ServerDevice, [(String, NSButton)])] = []

    init(model: AppModel, existing: NativeUser?, devices: [ServerDevice], capDefs: [(String, String)], onSaved: @escaping () -> Void) {
        self.model = model; self.existing = existing; self.devices = devices; self.capDefs = capDefs; self.onSaved = onSaved
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 520), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = existing == nil ? "新建账户" : "编辑账户 · \(existing?.username ?? "")"
        window.isReleasedWhenClosed = false
        super.init()
        build()
    }

    func show() {
        guard let parent = NSApp.keyWindow else { window.center(); window.makeKeyAndOrderFront(nil); return }
        window.center()
        NSApp.runModal(for: window)
    }

    private func build() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 640, height: 520))
        root.wantsLayer = true
        root.layer?.backgroundColor = WMTheme.background.cgColor
        window.contentView = root
        rolePopup.addItems(withTitles: ["Operator", "Owner (admin)"])
        rolePopup.selectItem(at: existing?.role == "admin" ? 1 : 0)
        nameField.stringValue = existing?.username ?? ""
        nameField.isEnabled = existing == nil
        let form = vstack([
            label("用户名", size: 12, weight: .semibold, color: WMTheme.muted), nameField,
            label("密码", size: 12, weight: .semibold, color: WMTheme.muted), passField,
            label("角色", size: 12, weight: .semibold, color: WMTheme.muted), rolePopup,
            label("设备权限", size: 12, weight: .semibold, color: WMTheme.muted),
        ], spacing: 5)
        let permStack = NSStackView()
        permStack.orientation = .vertical
        permStack.alignment = .leading
        permStack.spacing = 7
        for device in devices {
            let row = NSStackView()
            row.orientation = .horizontal
            row.spacing = 7
            let name = label(device.name, size: 11.5, weight: .medium)
            name.widthAnchor.constraint(equalToConstant: 120).isActive = true
            row.addArrangedSubview(name)
            let existingGrant = existing?.grants.first(where: { $0.deviceId == device.id || $0.deviceId == "*" })
            var rowChecks: [(String, NSButton)] = []
            for (cap, title) in capDefs {
                let b = NSButton(checkboxWithTitle: title, target: nil, action: nil)
                b.controlSize = .small
                b.font = NSFont.systemFont(ofSize: 10.5)
                b.contentTintColor = WMTheme.text
                let on = existingGrant?.capabilities.contains("*") == true || existingGrant?.capabilities.contains(cap) == true
                b.state = on ? .on : .off
                row.addArrangedSubview(b)
                rowChecks.append((cap, b))
            }
            checks.append((device, rowChecks))
            permStack.addArrangedSubview(row)
        }
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        let doc = NSView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = doc
        doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true
        doc.topAnchor.constraint(equalTo: scroll.contentView.topAnchor).isActive = true
        permStack.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(permStack)
        NSLayoutConstraint.activate([
            permStack.leadingAnchor.constraint(equalTo: doc.leadingAnchor, constant: 4),
            permStack.trailingAnchor.constraint(lessThanOrEqualTo: doc.trailingAnchor, constant: -4),
            permStack.topAnchor.constraint(equalTo: doc.topAnchor, constant: 4),
            permStack.bottomAnchor.constraint(equalTo: doc.bottomAnchor, constant: -6),
            doc.heightAnchor.constraint(greaterThanOrEqualTo: scroll.contentView.heightAnchor),
        ])
        let saveBtn = primaryButton("保存", target: self, action: #selector(save))
        let cancelBtn = ClosureButton(title: "取消") { [weak self] in self?.cancel() }
        let actions = hstack([spacer(), cancelBtn, saveBtn], spacing: 8)
        let stack = vstack([form, scroll, errorLabel, actions], spacing: 8)
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 18),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16),
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 170),
            nameField.heightAnchor.constraint(equalToConstant: 26),
            passField.heightAnchor.constraint(equalToConstant: 26),
        ])
    }

    @objc private func cancel() {
        NSApp.stopModal()
        window.orderOut(nil)
    }

    @objc private func save() {
        let username = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let password = passField.stringValue
        let role = rolePopup.indexOfSelectedItem == 1 ? "admin" : "operator"
        guard !username.isEmpty else { errorLabel.stringValue = "请输入用户名"; return }
        if existing == nil && password.isEmpty { errorLabel.stringValue = "新账户必须设置密码"; return }
        var grants: [[String: Any]] = []
        for (device, rowChecks) in checks {
            let caps = rowChecks.filter { $0.1.state == .on }.map { $0.0 }
            if !caps.isEmpty { grants.append(["deviceId": device.id, "capabilities": caps]) }
        }
        errorLabel.stringValue = ""
        Task { @MainActor in
            do {
                if let existing {
                    try await model.api.updateUser(existing.username, password: password.isEmpty ? nil : password, role: role, grants: grants)
                } else {
                    try await model.api.createUser(username: username, password: password, role: role, grants: grants)
                }
                NSApp.stopModal()
                window.orderOut(nil)
                onSaved()
                await model.refresh()
            } catch {
                errorLabel.stringValue = (error as? LocalizedError)?.errorDescription ?? "保存失败"
            }
        }
    }
}
