import AppKit
import WebKit

final class AppDelegate: NSObject, NSApplicationDelegate, WKNavigationDelegate, WKScriptMessageHandler {
    var window: NSWindow!
    var webView: WKWebView!
    let fm = FileManager.default
    var home: URL { fm.homeDirectoryForCurrentUser }
    var nodeBinary: URL { home.appendingPathComponent(".local/bin/warpmesh-node") }
    var dataDir: URL { home.appendingPathComponent(".local/share/warpmesh-node") }
    var logFile: URL { home.appendingPathComponent("Library/Logs/warpmesh-node.log") }
    var pidFile: URL { dataDir.appendingPathComponent("node.pid") }
    var configFile: URL { dataDir.appendingPathComponent("host-config.json") }
    var inputHelper: URL { home.appendingPathComponent(".local/bin/warpmesh-input") }
    var keepHandles: [FileHandle] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        config.userContentController.add(self, name: "warpmeshHost")
        let bridgeScript = """
        window.__warpmeshHostAvailable = true;
        window.__warpmeshHostCallbacks = {};
        window.__warpmeshHostSeq = 0;
        window.warpmeshHostRequest = function(action, payload) {
          return new Promise(function(resolve) {
            var id = ++window.__warpmeshHostSeq;
            window.__warpmeshHostCallbacks[id] = resolve;
            window.webkit.messageHandlers.warpmeshHost.postMessage({id: id, action: action, payload: payload || ""});
          });
        };
        window.__warpmeshHostResolve = function(id, json) {
          var cb = window.__warpmeshHostCallbacks[id];
          if (cb) { delete window.__warpmeshHostCallbacks[id]; cb(json); }
        };
        try {
          var origConsoleError = console.error;
          console.error = function() {
            try {
              window.webkit.messageHandlers.warpmeshHost.postMessage({id: 0, action: "jserror", payload: Array.prototype.map.call(arguments, String).join(" ")});
            } catch (e) {}
            return origConsoleError.apply(console, arguments);
          };
          window.addEventListener("error", function(e) {
            try { window.webkit.messageHandlers.warpmeshHost.postMessage({id: 0, action: "jserror", payload: "window.error: " + e.message + " @ " + e.filename + ":" + e.lineno}); } catch (e2) {}
          });
          window.addEventListener("unhandledrejection", function(e) {
            try { window.webkit.messageHandlers.warpmeshHost.postMessage({id: 0, action: "jserror", payload: "unhandledrejection: " + String(e.reason)}); } catch (e2) {}
          });
        } catch (e) {}
        """
        config.userContentController.addUserScript(WKUserScript(source: bridgeScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))

        webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.setValue(false, forKey: "drawsBackground")

        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 860),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "WarpMesh"
        window.center()
        window.contentView = webView
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        clearLegacyWebCache {
            self.loadHome()
        }
        buildMenu()
    }

    func clearLegacyWebCache(_ completion: @escaping () -> Void) {
        let types = Set([
            WKWebsiteDataTypeServiceWorkerRegistrations,
            WKWebsiteDataTypeDiskCache,
            WKWebsiteDataTypeMemoryCache,
            WKWebsiteDataTypeFetchCache,
        ])
        WKWebsiteDataStore.default().removeData(ofTypes: types, modifiedSince: .distantPast) {
            DispatchQueue.main.async { completion() }
        }
    }

    func loadHome() {
        if let url = URL(string: "https://warpmesh.duckdns.org/") {
            webView.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 30))
        }
    }

    func buildMenu() {
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Reload", action: #selector(reloadPage), keyEquivalent: "r")
        appMenu.addItem(withTitle: "Home", action: #selector(goHome), keyEquivalent: "h")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit WarpMesh", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        let editItem = NSMenuItem()
        mainMenu.addItem(editItem)
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        NSApp.mainMenu = mainMenu
    }

    @objc func reloadPage() { webView.reloadFromOrigin() }
    @objc func goHome() { loadHome() }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else { decisionHandler(.allow); return }
        if let host = url.host, host == "warpmesh.duckdns.org" {
            decisionHandler(.allow)
            return
        }
        if url.scheme == "https" || url.scheme == "http" {
            NSWorkspace.shared.open(url)
        }
        decisionHandler(.cancel)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    // MARK: - Message bridge

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "warpmeshHost",
              let body = message.body as? [String: Any],
              let action = body["action"] as? String else { return }
        let callID = body["id"] ?? 0
        let payload = body["payload"] as? String ?? ""
        DispatchQueue.global(qos: .userInitiated).async {
            var result: [String: Any]
            switch action {
            case "status":
                result = self.hostStatus()
            case "logs":
                result = ["ok": true, "log": self.tailLog(80)]
            case "start":
                result = self.startLocalNodeFromConfig()
            case "stop":
                result = self.stopLocalNode()
            case "register":
                result = self.registerLocalNode(payload: payload)
            case "jserror":
                NSLog("WarpMesh JS error: %@", payload)
                result = ["ok": true]
            default:
                result = ["ok": false, "error": "unknown host action: \(action)"]
            }
            DispatchQueue.main.async {
                self.resolveCall(callID, result)
            }
        }
    }

    func resolveCall(_ callID: Any, _ result: [String: Any]) {
        guard JSONSerialization.isValidJSONObject(result),
              let data = try? JSONSerialization.data(withJSONObject: result),
              let json = String(data: data, encoding: .utf8) else { return }
        let idText: String
        if let intID = callID as? Int {
            idText = String(intID)
        } else if let numID = callID as? NSNumber {
            idText = numID.stringValue
        } else {
            idText = "0"
        }
        let script = "window.__warpmeshHostResolve(\(idText), \(json));"
        if Thread.isMainThread {
            webView.evaluateJavaScript(script, completionHandler: nil)
        } else {
            DispatchQueue.main.async {
                self.webView.evaluateJavaScript(script, completionHandler: nil)
            }
        }
    }

    // MARK: - Local node management

    func readConfig() -> [String: Any] {
        guard let data = try? Data(contentsOf: configFile),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        return obj
    }

    func writeConfig(server: String, name: String) {
        try? fm.createDirectory(at: dataDir, withIntermediateDirectories: true)
        let obj: [String: Any] = ["server": server, "name": name]
        if let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: configFile, options: .atomic)
        }
    }

    func readPID() -> Int32? {
        guard let raw = try? String(contentsOf: pidFile, encoding: .utf8),
              let pid = Int32(raw.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        return pid
    }

    func processRunning(_ pid: Int32) -> Bool {
        if pid <= 0 { return false }
        if kill(pid, 0) == 0 { return true }
        return errno == EPERM
    }

    func nodeRunning() -> Bool {
        guard let pid = readPID() else { return false }
        return processRunning(pid)
    }

    func registered() -> Bool {
        let idURL = dataDir.appendingPathComponent("device-id")
        let tokenURL = dataDir.appendingPathComponent("token")
        let idText = (try? String(contentsOf: idURL, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let tokenText = (try? String(contentsOf: tokenURL, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return !idText.isEmpty && !tokenText.isEmpty
    }

    func tailLog(_ maxLines: Int) -> String {
        guard let data = try? Data(contentsOf: logFile) else { return "" }
        let limited = data.count > 12000 ? data.suffix(12000) : data
        guard let text = String(data: limited, encoding: .utf8) else { return "" }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        return lines.suffix(maxLines).joined(separator: "\n")
    }

    func hostStatus() -> [String: Any] {
        let cfg = readConfig()
        let deviceID = (try? String(contentsOf: dataDir.appendingPathComponent("device-id"), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let server = cfg["server"] as? String ?? "https://warpmesh.duckdns.org"
        let name = cfg["name"] as? String ?? "MacBook"
        let pid = readPID()
        let running = pid.map { processRunning($0) } ?? false
        return [
            "ok": true,
            "registered": registered(),
            "running": running,
            "pid": pid.map { Int($0) } ?? 0,
            "deviceId": deviceID,
            "server": server,
            "name": name,
            "binaryExists": fm.isExecutableFile(atPath: nodeBinary.path),
            "log": tailLog(80),
        ]
    }

    func registerLocalNode(payload: String) -> [String: Any] {
        guard let data = payload.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let server = obj["server"] as? String,
              let code = obj["code"] as? String,
              let name = obj["name"] as? String,
              !server.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return ["ok": false, "error": "server, invite code, and device name are required"]
        }
        if !fm.isExecutableFile(atPath: nodeBinary.path) {
            return ["ok": false, "error": "warpmesh-node binary is missing at \(nodeBinary.path)"]
        }
        stopLocalNodeIfRunningForReregister()
        try? fm.createDirectory(at: dataDir, withIntermediateDirectories: true)
        let task = Process()
        task.executableURL = nodeBinary
        task.arguments = [
            "enroll",
            "-server", server,
            "-code", code,
            "-name", name,
            "-data-dir", dataDir.path,
        ]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = pipe
        do {
            try task.run()
        } catch {
            return ["ok": false, "error": "enroll launch failed: \(error.localizedDescription)"]
        }
        task.waitUntilExit()
        let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        if task.terminationStatus != 0 {
            let lines = output.split(separator: "\n").suffix(6).joined(separator: "\n")
            return ["ok": false, "error": lines.isEmpty ? "enroll failed" : lines]
        }
        writeConfig(server: server, name: name)
        var startResult = startLocalNode(server: server, name: name)
        startResult["registered"] = registered()
        startResult["enrollOutput"] = "enrollment succeeded"
        return startResult
    }

    func stopLocalNodeIfRunningForReregister() {
        if nodeRunning() {
            _ = stopLocalNode()
            usleep(300000)
        }
    }

    func startLocalNodeFromConfig() -> [String: Any] {
        let cfg = readConfig()
        let server = cfg["server"] as? String ?? "https://warpmesh.duckdns.org"
        let name = cfg["name"] as? String ?? "MacBook"
        return startLocalNode(server: server, name: name)
    }

    func startLocalNode(server: String, name: String) -> [String: Any] {
        if nodeRunning() {
            return hostStatus()
        }
        if !fm.isExecutableFile(atPath: nodeBinary.path) {
            return ["ok": false, "error": "warpmesh-node binary is missing at \(nodeBinary.path)"]
        }
        if !registered() {
            return ["ok": false, "error": "this Mac is not registered yet"]
        }
        try? fm.createDirectory(at: dataDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: logFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !fm.fileExists(atPath: logFile.path) {
            fm.createFile(atPath: logFile.path, contents: nil)
        }
        let agents = "[{\"id\":\"codex\",\"name\":\"Codex\",\"kind\":\"pty\",\"command\":[\"/opt/homebrew/bin/codex\"]},{\"id\":\"dsh\",\"name\":\"DSH\",\"kind\":\"pty\",\"command\":[\"/Applications/DeepSeek Harness.app/Contents/Resources/runtime/cli/bin/dsh\"]}]"
        let task = Process()
        task.executableURL = nodeBinary
        task.currentDirectoryURL = home
        task.arguments = [
            "-server=\(server)",
            "-data-dir=\(dataDir.path)",
            "-name=\(name)",
            "-shell=/bin/zsh",
            "-allow-paths=\(home.path),/tmp",
            "-ui-port=0",
            "-auto-vnc=false",
            "-screen-media=true",
            "-capture-helper=builtin",
            "-input-helper=\(inputHelper.path)",
            "-agents=\(agents)",
        ]
        do {
            let handle = try FileHandle(forWritingTo: logFile)
            try handle.seekToEnd()
            keepHandles.append(handle)
            task.standardOutput = handle
            task.standardError = handle
            try task.run()
        } catch {
            return ["ok": false, "error": "node launch failed: \(error.localizedDescription)"]
        }
        try? String(task.processIdentifier).write(to: pidFile, atomically: true, encoding: .utf8)
        usleep(500000)
        var status = hostStatus()
        status["started"] = true
        return status
    }

    func stopLocalNode() -> [String: Any] {
        guard let pid = readPID(), processRunning(pid) else {
            try? fm.removeItem(at: pidFile)
            var status = hostStatus()
            status["stopped"] = true
            return status
        }
        kill(pid, SIGTERM)
        for _ in 0..<20 {
            usleep(100000)
            if !processRunning(pid) { break }
        }
        if processRunning(pid) {
            kill(pid, SIGKILL)
        }
        try? fm.removeItem(at: pidFile)
        var status = hostStatus()
        status["stopped"] = true
        return status
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
