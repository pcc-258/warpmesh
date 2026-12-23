import AppKit

final class LoginViewController: NSViewController {
    let model: AppModel
    private let serverField = field(placeholder: "https://warpmesh.duckdns.org")
    private let userField = field(placeholder: "admin")
    private let passField = field(placeholder: "输入账户密码", secure: true)
    private let errorLabel = label("", size: 12, color: WMTheme.red)
    private let spinner = NSProgressIndicator()
    private var loginButton: NSButton!
    private let gradient = CAGradientLayer()

    init(model: AppModel) {
        self.model = model
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        view = NSView()
        view.wantsLayer = true
        view.layer?.backgroundColor = WMTheme.background.cgColor
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        gradient.frame = view.bounds
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        gradient.colors = [WMTheme.cyan.withAlphaComponent(0.10).cgColor, WMTheme.background.cgColor, WMTheme.background.cgColor]
        gradient.startPoint = CGPoint(x: 0.1, y: 1.0)
        gradient.endPoint = CGPoint(x: 0.9, y: 0.0)
        view.layer?.insertSublayer(gradient, at: 0)
        serverField.stringValue = model.serverURL
        userField.stringValue = model.username
        NotificationCenter.default.addObserver(self, selector: #selector(modelChanged), name: AppModel.changedNotification, object: nil)

        let card = CardView(radius: 18, shadow: true)
        card.layer?.backgroundColor = WMTheme.panel.cgColor

        let title = label("WarpMesh", size: 28, weight: .bold)
        let subtitle = label("你的设备，一个原生工作台", size: 20, weight: .semibold)
        let desc = label("登录后管理节点，直接打开终端、Agent、文件与远程桌面。", size: 12, color: WMTheme.muted)

        errorLabel.maximumNumberOfLines = 3
        errorLabel.isHidden = true

        loginButton = button("进入工作台", target: self, action: #selector(loginTapped), primary: true)
        loginButton.bezelColor = WMTheme.cyan
        loginButton.contentTintColor = NSColor.black.withAlphaComponent(0.88)
        loginButton.translatesAutoresizingMaskIntoConstraints = false
        loginButton.heightAnchor.constraint(equalToConstant: 34).isActive = true
        loginButton.widthAnchor.constraint(equalToConstant: 360).isActive = true
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        spinner.translatesAutoresizingMaskIntoConstraints = false

        let cardStack = vstack([
            fieldBlock("服务器地址", icon: "server.rack", control: serverField),
            fieldBlock("用户名", icon: "person", control: userField),
            fieldBlock("密码", icon: "lock", control: passField),
            errorLabel,
            hstack([spinner, loginButton], spacing: 8),
        ], spacing: 12)
        card.addSubview(cardStack)
        NSLayoutConstraint.activate([
            cardStack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 22),
            cardStack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -22),
            cardStack.topAnchor.constraint(equalTo: card.topAnchor, constant: 22),
            cardStack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -22),
            card.widthAnchor.constraint(equalToConstant: 440),
        ])

        let header = vstack([title, subtitle, desc], spacing: 6, alignment: .centerX)
        let rootStack = vstack([header, card, label("原生 macOS 客户端 · 会话令牌保存在本地受保护文件", size: 11, color: WMTheme.muted)], spacing: 18, alignment: .centerX)
        view.addSubview(rootStack)
        NSLayoutConstraint.activate([
            rootStack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            rootStack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            rootStack.widthAnchor.constraint(equalToConstant: 440),
            serverField.widthAnchor.constraint(equalToConstant: 390),
            userField.widthAnchor.constraint(equalToConstant: 390),
            passField.widthAnchor.constraint(equalToConstant: 390),
        ])
    }

    private func fieldBlock(_ title: String, icon: String, control: NSTextField) -> NSView {
        let iv = NSImageView(image: NSImage(systemSymbolName: icon, accessibilityDescription: nil) ?? NSImage())
        iv.contentTintColor = WMTheme.muted
        iv.translatesAutoresizingMaskIntoConstraints = false
        iv.widthAnchor.constraint(equalToConstant: 14).isActive = true
        iv.heightAnchor.constraint(equalToConstant: 14).isActive = true
        let header = hstack([iv, label(title, size: 12, weight: .semibold, color: WMTheme.muted)], spacing: 6)
        control.translatesAutoresizingMaskIntoConstraints = false
        return vstack([header, control], spacing: 6)
    }

    @objc private func modelChanged() {
        if model.busy {
            spinner.startAnimation(nil)
            loginButton.isEnabled = false
            loginButton.title = "正在登录…"
        } else {
            spinner.stopAnimation(nil)
            loginButton.title = "进入工作台"
            loginButton.isEnabled = true
        }
        if !model.error.isEmpty {
            errorLabel.stringValue = model.error
            errorLabel.isHidden = false
        } else {
            errorLabel.isHidden = true
        }
    }

    @objc private func loginTapped() {
        let server = serverField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let user = userField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let pass = passField.stringValue
        guard !server.isEmpty, !user.isEmpty, !pass.isEmpty else {
            errorLabel.stringValue = "请填写服务器地址、用户名和密码"
            errorLabel.isHidden = false
            return
        }
        Task { @MainActor in
            await model.login(server: server, username: user, password: pass)
        }
    }
}
