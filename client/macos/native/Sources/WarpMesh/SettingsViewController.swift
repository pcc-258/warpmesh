import AppKit

final class SettingsViewController: NSViewController {
    let model: AppModel
    weak var main: MainViewController?
    private let updateLabel = label("", size: 12, color: WMTheme.muted)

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
        let card = CardView()
        let logout = button("退出登录", target: self, action: #selector(logoutTapped))
        let avatar = AvatarView(text: model.username, size: 38)
        let stack = vstack([
            hstack([avatar, vstack([label("账户与连接", size: 14, weight: .semibold), label("原生 macOS 客户端", size: 11, color: WMTheme.muted)], spacing: 2)], spacing: 10),
            infoRow("服务器", model.serverURL),
            infoRow("用户名", model.username),
            infoRow("角色", model.role == "admin" ? "Owner" : "Operator"),
            logout,
        ], spacing: 8)
        card.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 14),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -14),
            card.widthAnchor.constraint(equalToConstant: 600),
        ])
        let check = button("检查更新", target: self, action: #selector(checkUpdate))
        let open = button("打开 GitHub Releases", target: self, action: #selector(openReleases))
        let infoCard = CardView()
        let infoStack = vstack([
            label("软件信息", size: 14, weight: .semibold),
            label("WarpMesh 原生 macOS 客户端 v1.0.0 · 无 WebView · 会话令牌保存于本地受保护文件（0600）", size: 12, color: WMTheme.muted),
            hstack([check, open], spacing: 8),
            updateLabel,
        ], spacing: 9)
        infoCard.addSubview(infoStack)
        NSLayoutConstraint.activate([
            infoStack.leadingAnchor.constraint(equalTo: infoCard.leadingAnchor, constant: 16),
            infoStack.trailingAnchor.constraint(equalTo: infoCard.trailingAnchor, constant: -16),
            infoStack.topAnchor.constraint(equalTo: infoCard.topAnchor, constant: 14),
            infoStack.bottomAnchor.constraint(equalTo: infoCard.bottomAnchor, constant: -14),
            infoCard.widthAnchor.constraint(equalToConstant: 600),
        ])
        let rootStack = vstack([label("设置", size: 26, weight: .bold), card, infoCard], spacing: 14)
        view.addSubview(rootStack)
        NSLayoutConstraint.activate([
            rootStack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 26),
            rootStack.topAnchor.constraint(equalTo: view.topAnchor, constant: 22),
        ])
    }

    private func infoRow(_ title: String, _ value: String) -> NSView {
        let t = label(title, size: 12, color: WMTheme.muted)
        t.widthAnchor.constraint(equalToConstant: 72).isActive = true
        return hstack([t, selectableLabel(value, size: 12, mono: true), spacer()], spacing: 10)
    }

    @objc private func logoutTapped() { model.logout() }
    @objc private func openReleases() {
        if let url = URL(string: "https://github.com/pcc-258/warpmesh/releases/latest") { NSWorkspace.shared.open(url) }
    }
    @objc private func checkUpdate() {
        updateLabel.stringValue = "正在检查…"
        Task {
            do {
                let msg = try await model.api.latestReleaseInfo()
                updateLabel.stringValue = msg
            } catch {
                updateLabel.stringValue = (error as? LocalizedError)?.errorDescription ?? "检查更新失败"
            }
        }
    }
}
