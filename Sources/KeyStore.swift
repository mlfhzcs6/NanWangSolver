import Foundation
import Security

/// iOS 端等价于 Android 的 DeltaStore：
/// - 卡密存 Keychain + Documents/cardkeys.txt（对应 cardkeys.txt 日志）
/// - HWID 手动填或从剪贴板读（iOS 沙盒读不到 Roblox/Delta 目录）
enum KeyStore {
    static let service = "com.nanwang.keysolver"

    static func saveKey(_ key: String) {
        let data = Data(key.utf8)
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "delta_key",
        ]
        SecItemDelete(q as CFDictionary)
        var add = q
        add[kSecValueData as String] = data
        SecItemAdd(add as CFDictionary, nil)
    }

    static func loadKey() -> String? {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "delta_key",
            kSecReturnData as String: true,
        ]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
              let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func appendKeyLog(_ key: String) {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let f = dir.appendingPathComponent("cardkeys.txt")
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let line = df.string(from: Date()) + "  " + key + "\n"
        if let h = try? String(contentsOf: f, encoding: .utf8) {
            try? (h + line).write(to: f, atomically: true, encoding: .utf8)
        } else {
            try? line.write(to: f, atomically: true, encoding: .utf8)
        }
    }
}

/// 等价于 Android 的 Scheduler：记录过期时间，前台自动续期
enum RenewScheduler {
    static let defaults = UserDefaults.standard
    static func setExpiry(minutes: Int) {
        let at = Date().addingTimeInterval(TimeInterval(minutes) * 60)
        defaults.set(at.timeIntervalSince1970, forKey: "expiry_at")
    }
    static func expiryDate() -> Date? {
        let t = defaults.double(forKey: "expiry_at")
        return t > 0 ? Date(timeIntervalSince1970: t) : nil
    }
    static func needsRenew() -> Bool {
        guard let d = expiryDate() else { return false }
        return d.addingTimeInterval(-5 * 60) <= Date() // 提前 5 分钟
    }
}
