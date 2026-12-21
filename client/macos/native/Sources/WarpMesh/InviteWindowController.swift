import AppKit

final class InviteWindowController: NSWindowController {
    let model: AppModel
    private let nameField = field(placeholder: "设备名称")
    private let platformPopup = NSPopUpButton()
    private let errorLabel = label("", size: 12, color: WMTheme.red)
    private let codeLabel = selectableLabel("", size: 14, color: WMTheme.cyan, mono: true)
    private let commandView = NSTextView()
    private let generateButton = NSButton(title: "生成邀请码", target: nil, action: nil)
    private var invite: InviteInfo?
    let platforms = ["darwin-arm64", "darwin-amd64", "windows-amd64", "windows-arm64", "linux-amd64", "linux-arm64"]

    init(model: AppModel) {
        self.model = model
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 660, height: 480), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "添加设备"
        window.appearance = NSAppearance(named: .darkAqua)
        window.center()
        super.init(window: window)
        build()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func build() {
        guard let content = window?.contentView else { return }
        content.wantsLayer = true
        content.layer?.backgroundColor = WMTheme.background.cgColor
        nameField.stringValue = "MacBook"
        platformPopup.addItems(withTitles: platforms)
        errorLabel.isHidden = true
        codeLabel.isHidden = true
        generateButton.target = self
        generateButton.action = #selector(generate)
        generateButton.contentTintColor = WMTheme.cyan
        commandView.isEditable = false
        commandView.isSelectable = true
        commandView.drawsBackground = true
        commandView.backgroundColor = WMTheme.panelAlt
        commandView.textColor = WMTheme.text
        commandView.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        commandView.isHidden = true
        commandView.translatesAutoresizingMaskIntoConstraints = false
        commandView.heightAnchor.constraint(equalToConstant: 170).isActive = true
        let copyBtn = button("复制命令", target: self, action: #selector(copyCommands))
        copyBtn.isHidden = true
        copyBtn.tag = 101
        let stack = vstack([
            label("添加设备", size: 18, weight: .bold),
            label("设备名称", size: 12, color: WMTheme.muted),
            nameField,
            label("目标平台", size: 12, color: WMTheme.muted),
            platformPopup,
            errorLabel,
            generateButton,
            codeLabel,
            label("在目标设备执行：", size: 12, color: WMTheme.muted),
            commandView,
            copyBtn,
        ], spacing: 8)
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 22),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -22),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 18),
            nameField.widthAnchor.constraint(equalTo: stack.widthAnchor),
            platformPopup.widthAnchor.constraint(equalTo: stack.widthAnchor),
            commandView.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
    }

    private var commands: String {
        guard let invite else { return "" }
        let server = model.serverURL
        let platform = platforms[max(0, platformPopup.indexOfSelectedItem)]
        let base = "\(server)/api/enroll/download/\(platform)?code=\(invite.code)"
        let name = nameField.stringValue.replacingOccurrences(of: "\"", with: "\\\"")
        if platform.hasPrefix("windows") {
            return "Invoke-WebRequest \"\(base)\" -OutFile warpmesh-node.exe\n.\\warpmesh-node.exe enroll -server \(server) -code \(invite.code) -name \"\(name)\" -data-dir .\\warpmesh-data\n.\\warpmesh-node.exe -server \(server) -data-dir .\\warpmesh-data -name \"\(name)\""
        }
        return "curl -fsSL \"\(base)\" -o warpmesh-node\nchmod +x warpmesh-node\n./warpmesh-node enroll -server \(server) -code \(invite.code) -name \"\(name)\" -data-dir ./warpmesh-data\n./warpmesh-node -server \(server) -data-dir ./warpmesh-data -name \"\(name)\""
    }

    @objc private func generate() {
        let name = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        generateButton.isEnabled = false
        Task {
            do {
                let inv = try await model.api.createInvite(name: name)
                self.invite = inv
                self.codeLabel.stringValue = "邀请码：\(inv.code)"
                self.codeLabel.isHidden = false
                self.commandView.string = self.commands
                self.commandView.isHidden = false
                if let copyBtn = self.window?.contentView?.viewWithTag(101) { copyBtn.isHidden = false }
                self.generateButton.isHidden = true
                self.errorLabel.isHidden = true
            } catch {
                self.errorLabel.stringValue = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                self.errorLabel.isHidden = false
                self.generateButton.isEnabled = true
            }
        }
    }

    @objc private func copyCommands() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(commands, forType: .string)
    }
}
