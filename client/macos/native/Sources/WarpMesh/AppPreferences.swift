import Foundation

enum AppPreferences {
    static let defaults = UserDefaults.standard

    static var screenFps: Int {
        get {
            let value = defaults.integer(forKey: "wm.screenFps")
            return value == 0 ? 30 : min(max(value, 1), 30)
        }
        set { defaults.set(newValue, forKey: "wm.screenFps") }
    }

    static var screenMaxWidth: Int {
        get {
            let value = defaults.integer(forKey: "wm.screenWidth")
            return value == 0 ? 1920 : value
        }
        set { defaults.set(newValue, forKey: "wm.screenWidth") }
    }

    static var qualityMode: String {
        get {
            let stored = defaults.string(forKey: "wm.qualityMode")
            return (stored == "clarity" || stored == "fluency") ? stored! : "auto"
        }
        set { defaults.set(["clarity", "fluency"].contains(newValue) ? newValue : "auto", forKey: "wm.qualityMode") }
    }

    static var terminalFontSize: Double {
        get {
            let value = defaults.double(forKey: "wm.terminalFontSize")
            return value == 0 ? 13 : value
        }
        set { defaults.set(newValue, forKey: "wm.terminalFontSize") }
    }

    static var showOfflineDevices: Bool {
        get {
            if defaults.object(forKey: "wm.showOfflineDevices") == nil { return true }
            return defaults.bool(forKey: "wm.showOfflineDevices")
        }
        set { defaults.set(newValue, forKey: "wm.showOfflineDevices") }
    }
}
