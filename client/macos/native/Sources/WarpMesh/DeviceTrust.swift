import AppKit

/// Trust-on-first-use pinning for each device's X25519 agreement fingerprint.
/// A changed fingerprint is never accepted silently: the user must explicitly
/// confirm the new value (for example after rotating the node's E2EE key).
enum DeviceTrust {
    private static let prefix = "wm.trust.e2ee."

    static func pinned(for deviceID: String) -> String? {
        UserDefaults.standard.string(forKey: prefix + deviceID)
    }

    static func pin(_ fingerprint: String, for deviceID: String) {
        UserDefaults.standard.set(fingerprint, forKey: prefix + deviceID)
    }

    static func confirm(device: ServerDevice) -> Bool {
        guard let fingerprint = device.capabilities?.e2eeFingerprint, !fingerprint.isEmpty else {
            return true // legacy node without E2EE capability
        }
        if pinned(for: device.id) == fingerprint { return true }
        let isRotation = pinned(for: device.id) != nil
        let alert = NSAlert()
        alert.messageText = isRotation ? "设备 E2EE 密钥已变化" : "首次连接：核对设备 E2EE 指纹"
        alert.informativeText = """
        设备：\(device.name)
        E2EE 指纹：
        \(fingerprint)

        请在节点所在电脑的 WarpMesh「本机」页核对相同指纹。只有一致时才信任；不一致可能意味着密钥被替换。
        """
        alert.addButton(withTitle: isRotation ? "确认新指纹并继续" : "指纹一致，信任并继续")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return false }
        pin(fingerprint, for: device.id)
        return true
    }
}
