import Foundation

struct DeviceCapabilities: Decodable, Hashable {
    let terminal: Bool
    let files: Bool
    let desktop: Bool
    let agents: Bool
    let screenMedia: Bool
    let browser: Bool
    let media: Bool
    let desktopHint: String?
    let agentsHint: String?
    let screenMediaHint: String?
    let runAs: String?
    let home: String?
    let privileged: Bool
    let deviceKey: String?
    let fingerprint: String?
    let e2eeKey: String?
    let e2eeFingerprint: String?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        terminal = try c.decodeIfPresent(Bool.self, forKey: .terminal) ?? false
        files = try c.decodeIfPresent(Bool.self, forKey: .files) ?? false
        desktop = try c.decodeIfPresent(Bool.self, forKey: .desktop) ?? false
        agents = try c.decodeIfPresent(Bool.self, forKey: .agents) ?? false
        screenMedia = try c.decodeIfPresent(Bool.self, forKey: .screenMedia) ?? false
        browser = try c.decodeIfPresent(Bool.self, forKey: .browser) ?? false
        media = try c.decodeIfPresent(Bool.self, forKey: .media) ?? false
        desktopHint = try c.decodeIfPresent(String.self, forKey: .desktopHint)
        agentsHint = try c.decodeIfPresent(String.self, forKey: .agentsHint)
        screenMediaHint = try c.decodeIfPresent(String.self, forKey: .screenMediaHint)
        runAs = try c.decodeIfPresent(String.self, forKey: .runAs)
        home = try c.decodeIfPresent(String.self, forKey: .home)
        privileged = try c.decodeIfPresent(Bool.self, forKey: .privileged) ?? false
        deviceKey = try c.decodeIfPresent(String.self, forKey: .deviceKey)
        fingerprint = try c.decodeIfPresent(String.self, forKey: .fingerprint)
        e2eeKey = try c.decodeIfPresent(String.self, forKey: .e2eeKey)
        e2eeFingerprint = try c.decodeIfPresent(String.self, forKey: .e2eeFingerprint)
    }

    enum CodingKeys: String, CodingKey {
        case terminal, files, desktop, agents, screenMedia, browser, media
        case desktopHint, agentsHint, screenMediaHint
        case runAs, home, privileged, deviceKey, fingerprint, e2eeKey, e2eeFingerprint
    }
}

struct ServerDevice: Decodable, Identifiable, Hashable {
    let id: String
    let name: String
    let hostname: String?
    let os: String
    let arch: String
    let online: Bool
    let version: String?
    let capabilities: DeviceCapabilities?
}

struct LoginResult: Decodable {
    let token: String
    let username: String
    let role: String
}

struct WSTicket: Decodable {
    let ticket: String
    let protocolName: String
    let expiresIn: Int?

    enum CodingKeys: String, CodingKey {
        case ticket
        case protocolName = "protocol"
        case expiresIn
    }
}

struct InviteInfo: Decodable {
    let code: String
    let name: String
}

struct AgentInfo: Decodable, Identifiable, Hashable {
    let id: String
    let name: String
    let kind: String
    let available: Bool
    let hint: String?
}

struct FileEntry: Decodable, Identifiable, Hashable {
    let name: String
    let path: String
    let isDir: Bool
    let size: Int64
    let modTime: String?

    var id: String { path }
}

struct APIError: Error, LocalizedError {
    let message: String
    let status: Int

    var errorDescription: String? { message }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
