import Foundation

/// 在本机文件系统里扫描 Roblox / Delta 的 HWID。
/// - TrollStore 安装：有全盘权限，直接扫 /var/containers/Data/Application
/// - 普通侧载：沙盒内只能扫自己的容器（找不到，走剪贴板回退）
enum HwidFinder {
    static let reStrict = try! NSRegularExpression(pattern: #"^\s*HWID\s*[:=]\s*["']?([0-9a-fA-F]{64})["']?\s*$"#, options: [.anchorsMatchLines, .caseInsensitive])
    static let reLoose = try! NSRegularExpression(pattern: #"HWID[^0-9a-fA-F]{0,20}([0-9a-fA-F]{64})"#, options: [.caseInsensitive])

    static func extractHwid(_ text: String) -> String? {
        let ns = text as NSString
        if let m = reStrict.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) {
            return ns.substring(with: m.range(at: 1))
        }
        if let m = reLoose.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) {
            return ns.substring(with: m.range(at: 1))
        }
        return nil
    }

    static func findHwid() -> String? {
        let fm = FileManager.default
        var roots: [String] = [
            "/var/containers/Data/Application",       // TrollStore 全盘扫描入口
            "/var/mobile/Containers/Data/Application",
            "/private/var/containers/Bundle/Application",
        ]
        // 沙盒回退：扫自己 Documents
        roots.append(fm.urls(for: .documentDirectory, in: .userDomainMask)[0].path)

        for root in roots {
            guard fm.fileExists(atPath: root) else { continue }
            if let found = scanRoot(root, depth: 0) { return found }
        }
        return nil
    }

    private static func scanRoot(_ path: String, depth: Int) -> String? {
        guard depth < 6 else { return nil }
        let fm = FileManager.default
        let name = (path as NSString).lastPathComponent
        // 命中 Delta 数据目录特征
        let isDeltaDir = name == "Delta" || path.contains("gloop/external/Delta")
        if isDeltaDir {
            // 优先 Crashes/*.txt
            let crashes = path + "/Crashes"
            if let files = try? fm.contentsOfDirectory(atPath: crashes) {
                for f in files where f.hasSuffix(".txt") {
                    if let t = try? String(contentsOfFile: crashes + "/" + f, encoding: .utf8),
                       let h = extractHwid(t) { return h }
                }
            }
            // 再 .license / delta_key
            for rel in ["Internals/Cache/.license", "Internals/Settings/delta_key"] {
                let p = path + "/" + rel
                if let t = try? String(contentsOfFile: p, encoding: .utf8),
                   let h = extractHwid(t) { return h }
                if fm.fileExists(atPath: p) {
                    let d = fm.contents(atPath: p)
                    if let d = d, let t = String(data: d, encoding: .utf8),
                       let h = extractHwid(t) { return h }
                }
            }
        }
        guard let children = try? fm.contentsOfDirectory(atPath: path) else { return nil }
        // 粗剪枝：优先带 Roblox/gloop/Delta 字样的目录
        let prioritized = children.sorted { a, b in
            let score = { (n: String) -> Int in
                ["Roblox", "gloop", "Delta"].contains(where: { n.localizedCaseInsensitiveContains($0) }) ? 0 : 1
            }
            return score(a) < score(b)
        }
        for c in prioritized {
            let full = path + "/" + c
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: full, isDirectory: &isDir), isDir.boolValue else {
                // 单文件也查一下 HWID（小文件）
                if let attrs = try? fm.attributesOfItem(atPath: full),
                   let size = attrs[.size] as? Int, size < 65536,
                   let t = try? String(contentsOfFile: full, encoding: .utf8),
                   let h = extractHwid(t) { return h }
                continue
            }
            if let h = scanRoot(full, depth: depth + 1) { return h }
        }
        return nil
    }
}
