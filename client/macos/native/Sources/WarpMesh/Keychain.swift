import Foundation

// Session token storage. A 0600 file in Application Support avoids macOS
// Keychain ACL prompts across ad-hoc development rebuilds; release builds can
// swap this for a signed Keychain identity without changing call sites.
enum Keychain {
    static let service = "com.pcc258.warpmesh.native"
    static let account = "session-token"

    static var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("WarpMesh", isDirectory: true).appendingPathComponent("session-token")
    }

    static func save(_ value: String) {
        let fm = FileManager.default
        let dir = fileURL.deletingLastPathComponent()
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let data = Data(value.utf8)
        try? data.write(to: fileURL, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    static func load() -> String? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    }

    static func delete() {
        try? FileManager.default.removeItem(at: fileURL)
    }
}
