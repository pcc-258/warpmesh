import Foundation
import AppKit
import CryptoKit

@MainActor
final class LocalNodeManager {
    let fm = FileManager.default
    var home: URL { fm.homeDirectoryForCurrentUser }
    var nodeBinary: URL { home.appendingPathComponent(".local/bin/warpmesh-node") }
    var dataDir: URL { home.appendingPathComponent(".local/share/warpmesh-node") }
    var logFile: URL { home.appendingPathComponent("Library/Logs/warpmesh-node.log") }
    var pidFile: URL { dataDir.appendingPathComponent("node.pid") }
    var configFile: URL { dataDir.appendingPathComponent("host-config.json") }
    var inputHelper: URL { home.appendingPathComponent(".local/bin/warpmesh-input") }
    var launchAgentURL: URL { home.appendingPathComponent("Library/LaunchAgents/com.pcc258.warpmesh.node.plist") }

    var autoStartEnabled: Bool { fm.fileExists(atPath: launchAgentURL.path) }

    var e2eeFingerprint: String {
        guard let data = try? Data(contentsOf: dataDir.appendingPathComponent("device-identity.json")),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let pub = obj["agreementPublicKey"] as? String,
              let raw = Data(base64Encoded: pub) else { return "" }
        let digest = SHA256.hash(data: raw)
        let hex = digest.prefix(16).map { String(format: "%02X", $0) }.joined()
        return stride(from: 0, to: hex.count, by: 4).map { i -> String in
            let start = hex.index(hex.startIndex, offsetBy: i)
            let end = hex.index(start, offsetBy: 4)
            return String(hex[start..<end])
        }.joined(separator: "-")
    }

    var captureHelperPath: String {
        let p = home.appendingPathComponent(".local/bin/warpmesh-capture").path
        return fm.isExecutableFile(atPath: p) ? p : "builtin"
    }

    var nodeArguments: [String] {
        let agents = "[{\"id\":\"codex\",\"name\":\"Codex\",\"kind\":\"codex-json\",\"command\":[\"/opt/homebrew/bin/codex\"]},{\"id\":\"dsh\",\"name\":\"DSH\",\"kind\":\"acp\",\"command\":[\"/Applications/DeepSeek Harness.app/Contents/Resources/runtime/cli/bin/dsh\",\"--profile\",\"acp\"]}]"
        return [
            "-server=\(server)", "-data-dir=\(dataDir.path)", "-name=\(name)", "-shell=/bin/zsh",
            "-allow-paths=\(home.path),/tmp", "-ui-port=0", "-auto-vnc=false",
            "-screen-media=true", "-capture-helper=\(captureHelperPath)", "-input-helper=\(inputHelper.path)", "-agents=\(agents)",
        ]
    }

    // Setting only: writes a per-user LaunchAgent; takes effect on next login.
    // It is never enabled unless the user turns the settings switch on.
    func setAutoStart(_ enabled: Bool) -> Bool {
        if enabled {
            guard registered else { error = "本机尚未注册，无法设置自动启动"; return false }
            let dir = launchAgentURL.deletingLastPathComponent()
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let args = [nodeBinary.path] + nodeArguments
            let plist: [String: Any] = [
                "Label": "com.pcc258.warpmesh.node",
                "ProgramArguments": args,
                "RunAtLoad": true,
                "KeepAlive": false,
                "StandardOutPath": logFile.path,
                "StandardErrorPath": logFile.path,
                "WorkingDirectory": home.path,
            ]
            guard let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0),
                  (try? data.write(to: launchAgentURL, options: .atomic)) != nil else {
                error = "写入 LaunchAgent 失败"
                return false
            }
            return true
        } else {
            try? fm.removeItem(at: launchAgentURL)
            return true
        }
    }

    var registered = false
    var running = false
    var pid: Int32 = 0
    var deviceID = ""
    var server = "https://warpmesh.duckdns.org"
    var name = "MacBook"
    var binaryExists = false
    var log = ""
    var error = ""
    var notice = ""

    init() { refresh() }

    func refresh() {
        if let data = try? Data(contentsOf: configFile),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            server = obj["server"] as? String ?? server
            name = obj["name"] as? String ?? name
        }
        deviceID = (try? String(contentsOf: dataDir.appendingPathComponent("device-id"), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let token = (try? String(contentsOf: dataDir.appendingPathComponent("token"), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        registered = !deviceID.isEmpty && !token.isEmpty
        binaryExists = fm.isExecutableFile(atPath: nodeBinary.path)
        pid = (try? String(contentsOf: pidFile, encoding: .utf8)).flatMap { Int32($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 0
        running = processRunning(pid)
        if let data = try? Data(contentsOf: logFile) {
            let limited = data.count > 12000 ? data.suffix(12000) : data
            let text = String(data: limited, encoding: .utf8) ?? ""
            log = text.split(separator: "\n", omittingEmptySubsequences: false).suffix(50).joined(separator: "\n")
        }
    }

    private func processRunning(_ pid: Int32) -> Bool {
        if pid <= 0 { return false }
        if kill(pid, 0) == 0 { return true }
        return errno == EPERM
    }

    private func writeConfig() {
        try? fm.createDirectory(at: dataDir, withIntermediateDirectories: true)
        let obj: [String: Any] = ["server": server, "name": name]
        if let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: configFile, options: .atomic)
        }
    }

    func register(code: String) -> Bool {
        error = ""
        notice = ""
        if !fm.isExecutableFile(atPath: nodeBinary.path) { error = "缺少节点程序：\(nodeBinary.path)"; return false }
        if running { stop() }
        let normalized = APIClient.normalizeServer(server)
        server = normalized
        let task = Process()
        task.executableURL = nodeBinary
        task.arguments = ["enroll", "-server", normalized, "-code", code, "-name", name, "-data-dir", dataDir.path]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = pipe
        do { try task.run() } catch { self.error = "enroll 启动失败：\(error.localizedDescription)"; return false }
        task.waitUntilExit()
        let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        if task.terminationStatus != 0 {
            self.error = output.split(separator: "\n").suffix(5).joined(separator: "\n").nilIfEmpty ?? "enroll 失败"
            return false
        }
        writeConfig()
        refresh()
        let ok = start()
        if ok {
            refresh()
            notice = "本机注册成功，节点已启动"
            return true
        } else {
            error = "注册成功，但节点启动失败：\(error)"
            return false
        }
    }

    @discardableResult
    func start() -> Bool {
        error = ""
        if running { return true }
        if !registered { error = "本机尚未注册"; return false }
        if !fm.isExecutableFile(atPath: nodeBinary.path) { error = "缺少节点程序"; return false }
        try? fm.createDirectory(at: dataDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: logFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !fm.fileExists(atPath: logFile.path) { fm.createFile(atPath: logFile.path, contents: nil) }
        let task = Process()
        task.executableURL = nodeBinary
        task.currentDirectoryURL = home
        task.arguments = nodeArguments
        do {
            let handle = try FileHandle(forWritingTo: logFile)
            try handle.seekToEnd()
            task.standardOutput = handle
            task.standardError = handle
            try task.run()
        } catch {
            self.error = "节点启动失败：\(error.localizedDescription)"
            return false
        }
        try? String(task.processIdentifier).write(to: pidFile, atomically: true, encoding: .utf8)
        refresh()
        return true
    }

    @discardableResult
    func stop() -> Bool {
        error = ""
        if pid > 0, processRunning(pid) {
            kill(pid, SIGTERM)
            for _ in 0..<20 {
                usleep(100000)
                if !processRunning(pid) { break }
            }
            if processRunning(pid) { kill(pid, SIGKILL) }
        }
        try? fm.removeItem(at: pidFile)
        refresh()
        notice = "本机节点已停止"
        return true
    }
}
