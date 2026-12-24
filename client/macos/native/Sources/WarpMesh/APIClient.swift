import Foundation

final class APIClient {
    var baseURL: String = ""
    var token: String?

    private let session: URLSession
    private let decoder = JSONDecoder()

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: config)
    }

    static func normalizeServer(_ input: String) -> String {
        var value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { return "" }
        if !value.contains("://") { value = "https://" + value }
        while value.hasSuffix("/") { value.removeLast() }
        return value
    }

    private func url(_ path: String, query: [String: String] = [:]) throws -> URL {
        guard var comps = URLComponents(string: baseURL + path) else {
            throw APIError(message: "服务器地址无效", status: 0)
        }
        if !query.isEmpty {
            comps.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        guard let result = comps.url else {
            throw APIError(message: "服务器地址无效", status: 0)
        }
        return result
    }

    private func request(_ method: String, _ path: String, query: [String: String] = [:], body: [String: Any]? = nil, auth: Bool = true) async throws -> Data {
        var req = URLRequest(url: try url(path, query: query))
        req.httpMethod = method
        req.cachePolicy = .reloadIgnoringLocalCacheData
        if let body {
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if auth, let token, !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw APIError(message: "服务器响应无效", status: 0)
        }
        guard (200..<300).contains(http.statusCode) else {
            var message = "请求失败（\(http.statusCode)）"
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let err = obj["error"] as? String, !err.isEmpty {
                message = err
            }
            throw APIError(message: message, status: http.statusCode)
        }
        return data
    }

    func login(server: String, username: String, password: String) async throws -> LoginResult {
        baseURL = Self.normalizeServer(server)
        token = nil
        let data = try await request("POST", "/api/login", body: ["username": username, "password": password], auth: false)
        return try decoder.decode(LoginResult.self, from: data)
    }

    func logout() async {
        _ = try? await request("POST", "/api/logout")
    }

    func devices() async throws -> [ServerDevice] {
        let data = try await request("GET", "/api/devices")
        return try decoder.decode([ServerDevice].self, from: data)
    }

    func wsTicket(device: String, kind: String) async throws -> WSTicket {
        let data = try await request("POST", "/api/ws-ticket", query: ["device": device, "kind": kind], body: [:])
        return try decoder.decode(WSTicket.self, from: data)
    }

    func securitySettings() async throws -> [String: Any] {
        let data = try await request("GET", "/api/security/settings")
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    func stepUpPending() async throws -> [[String: Any]] {
        let data = try await request("GET", "/api/security/step-up/pending")
        let obj = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        return obj["requests"] as? [[String: Any]] ?? []
    }

    func approveStepUp(_ payload: [String: Any]) async throws -> [String: Any] {
        let data = try await request("POST", "/api/security/step-up/approve", body: payload)
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    func rtcConfig(device: String) async throws -> [String: Any] {
        let data = try await request("GET", "/api/rtc-config", query: ["device": device])
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    func createInvite(name: String) async throws -> InviteInfo {
        let data = try await request("POST", "/api/invites", body: ["name": name])
        return try decoder.decode(InviteInfo.self, from: data)
    }

    func latestReleaseInfo() async throws -> String {
        let data = try await request("GET", "/api/latest-release", auth: false)
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let tag = obj["tag_name"] as? String {
                return "最新版本：\(tag)\n\(obj["body"] as? String ?? "")"
            }
            if let err = obj["error"] as? String { return err }
        }
        return "已获取更新信息"
    }

    func createUser(username: String, password: String, role: String, grants: [[String: Any]]) async throws {
        _ = try await request("POST", "/api/users", body: ["username": username, "password": password, "role": role, "grants": grants])
    }

    func users() async throws -> [[String: Any]] {
        let data = try await request("GET", "/api/users")
        return (try JSONSerialization.jsonObject(with: data) as? [[String: Any]]) ?? []
    }

    func updateUser(_ username: String, password: String?, role: String, grants: [[String: Any]]) async throws {
        var body: [String: Any] = ["role": role, "grants": grants]
        if let password, !password.isEmpty { body["password"] = password }
        _ = try await request("PATCH", "/api/users/\(username)", body: body)
    }

    func deleteUser(_ username: String) async throws {
        _ = try await request("DELETE", "/api/users/\(username)")
    }

    func transferOwner(_ username: String) async throws {
        _ = try await request("POST", "/api/users/\(username)/transfer-owner", body: [:])
    }
}
