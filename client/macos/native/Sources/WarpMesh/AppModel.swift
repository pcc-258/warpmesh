import Foundation
import AppKit

final class AppModel {
    var loggedIn = false
    var serverURL = ""
    var username = ""
    var role = ""
    var devices: [ServerDevice] = []
    var error = ""
    var busy = false
    var refreshing = false

    let api = APIClient()
    static let changedNotification = Notification.Name("WarpMeshModelChanged")

    private func changed() { NotificationCenter.default.post(name: AppModel.changedNotification, object: self) }

    init() {
        let defaults = UserDefaults.standard
        serverURL = defaults.string(forKey: "wm.server") ?? "https://warpmesh.duckdns.org"
        username = defaults.string(forKey: "wm.username") ?? ""
        role = defaults.string(forKey: "wm.role") ?? ""
        if let token = Keychain.load(), !token.isEmpty {
            let server = serverURL
            api.baseURL = APIClient.normalizeServer(server)
            api.token = token
            loggedIn = true
            changed()
            Task { await refresh() }
        }
    }

    var serverHost: String {
        guard let u = URL(string: serverURL), let host = u.host else { return serverURL }
        if let port = u.port { return "\(host):\(port)" }
        return host
    }

    var onlineCount: Int { devices.filter(\.online).count }

    func login(server: String, username: String, password: String) async {
        if busy { return }
        busy = true
        error = ""
        changed()
        defer { busy = false; changed() }
        do {
            let normalized = APIClient.normalizeServer(server)
            let result = try await api.login(server: normalized, username: username.trimmingCharacters(in: .whitespacesAndNewlines), password: password)
            serverURL = normalized
            self.username = result.username
            role = result.role
            api.token = result.token
            Keychain.save(result.token)
            let defaults = UserDefaults.standard
            defaults.set(normalized, forKey: "wm.server")
            defaults.set(result.username, forKey: "wm.username")
            defaults.set(result.role, forKey: "wm.role")
            loggedIn = true
            changed()
            await refresh()
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            if error is URLError { self.error = "连接服务器失败，请检查地址与网络" }
            changed()
        }
    }

    func refresh() async {
        guard !refreshing, loggedIn else { return }
        refreshing = true
        changed()
        defer { refreshing = false; changed() }
        do {
            devices = try await api.devices()
            error = ""
            changed()
        } catch let e as APIError {
            if e.status == 401 { logout() } else { error = e.message; changed() }
        } catch {
            self.error = "刷新设备失败，请检查网络"
            changed()
        }
    }

    func logout() {
        let token = api.token
        Task.detached { [api] in
            _ = token
            await api.logout()
        }
        Keychain.delete()
        api.token = nil
        loggedIn = false
        devices = []
        UserDefaults.standard.removeObject(forKey: "wm.username")
        UserDefaults.standard.removeObject(forKey: "wm.role")
        username = ""
        role = ""
        changed()
    }
}
