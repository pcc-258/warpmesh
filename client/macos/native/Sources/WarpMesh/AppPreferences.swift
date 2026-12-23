import Foundation

enum AppPreferences {
    static let defaults = UserDefaults.standard

    static var screenFps: Int {
        get {
            let value = defaults.integer(forKey: "wm.screenFps")
            return value == 0 ? 24 : min(max(value, 1), 30)
        }
        set { defaults.set(newValue, forKey: "wm.screenFps") }
    }

    static var screenMaxWidth: Int {
        get {
            let value = defaults.integer(forKey: "wm.screenWidth")
            return value == 0 ? 1440 : value
        }
        set { defaults.set(newValue, forKey: "wm.screenWidth") }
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
