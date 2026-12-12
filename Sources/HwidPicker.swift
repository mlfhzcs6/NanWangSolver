import UIKit
import UniformTypeIdentifiers

/// 非越狱侧载版的 HWID 获取：
/// 首次用文件选择器选一次 Delta 的 HWID 文件（.license / delta_key / Crashes 的 txt），
/// 路径记下来后，以后每次点「自动获取」就直接重读该文件 —— 等同 Android APK 的 SAF 授权方案。
enum HwidPicker {
    static let pathKey = "hwid_file_path"

    static var savedPath: String? {
        UserDefaults.standard.string(forKey: pathKey)
    }

    static func makePicker() -> UIDocumentPickerViewController {
        var types: [UTType] = []
        if let data = UTType.data { types.append(data) }        // 任意文件（.license 无扩展名）
        return UIDocumentPickerViewController(forContentTypes: types, asCopy: true)
    }

    /// 从选择的 URL 读取并提取 HWID；成功则记住路径
    @discardableResult
    static func handlePicked(url: URL) -> String? {
        let secured = url.startAccessingSecurityScopedResource()
        defer { if secured { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1),
              let h = HwidFinder.extractHwid(text) else { return nil }
        // asCopy:true 拷进了本 App tmp，可以直接持久保存一份
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let cache = dir.appendingPathComponent("hwid_source.txt")
        try? data.write(to: cache)
        UserDefaults.standard.set(cache.path, forKey: pathKey)
        return h
    }

    /// 点「自动获取」时：先读缓存的文件，再扫沙盒，最后剪贴板
    static func autoGet() -> String? {
        // 1) 缓存文件
        if let p = savedPath, let data = try? Data(contentsOf: URL(fileURLWithPath: p)),
           let t = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1),
           let h = HwidFinder.extractHwid(t) { return h }
        // 2) 沙盒扫描（TrollStore 才有效，普通侧载大概率空）
        if let h = HwidFinder.findHwid() { return h }
        // 3) 剪贴板
        let t = UIPasteboard.general.string ?? ""
        if t.count == 64, t.allSatisfy({ $0.isHexDigit }) { return t }
        if let r = t.range(of: "HWID[^0-9a-fA-F]{0,20}([0-9a-fA-F]{64})", options: .regularExpression) {
            return String(String(t[r]).filter { $0.isHexDigit }.suffix(64))
        }
        return nil
    }
}
