import Foundation
import CryptoKit
import CommonCryptoShim

// MARK: - Log typealias
public typealias SolverLog = (String) -> Void
public func NoLog(_ s: String) {}

// MARK: - StepResult
public struct StepResult {
    public var ok = false
    public var key = ""
    public var url = ""
    public var error = ""
    public var service = 0
}

public struct HttpResult { public var code = 0; public var body = "" }

public final class Solver {
    public static let API_BASES = ["https://api.platoboost.net", "https://api.platorelay.com"]
    static let INVALID_MARKERS = ["invalid ticket","does not exist","invalid payload","expired","not found","invalid session"]
    static let FALLBACK_SERVICES = [3,6,8,7,5,2,1]
    public static var MINUTES = 0
    static let UA = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_3_2 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.3.1 Mobile/15E148 Safari/604.1"

    // MARK: crypto
    static func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }

    public static func sha256Hex(_ s: String) -> String {
        let d = Data(s.utf8)
        return hex(SHA256.hash(data: d).withUnsafeBytes { Data($0) })
    }

    static func aesCtrHex(_ plain: String, _ key: String, _ iv: String) throws -> String {
        let k = Array(key.utf8), i = Array(iv.utf8), p = Array(plain.utf8)
        var cryptor: CCCryptorRef?
        var created = CCCryptorCreateWithMode(
            CCOperation(kCCEncrypt), CCMode(kCCModeCTR), CCAlgorithm(kCCAlgorithmAES),
            CCPadding(ccNoPadding), i, k, k.count, nil, 0, 0, 0, &cryptor)
        guard created == kCCSuccess, let ref = cryptor else { throw NSError(domain: "aes", code: Int(created)) }
        defer { CCCryptorRelease(ref) }
        var out = Data(count: p.count + 16)
        var moved = 0
        let upd = out.withUnsafeMutableBytes { ob in
            p.withUnsafeBufferPointer { pb in
                CCCryptorUpdate(ref, pb.baseAddress, p.count, ob.baseAddress, ob.count, &moved)
            }
        }
        guard upd == kCCSuccess else { throw NSError(domain: "aes", code: Int(upd)) }
        var fin = 0
        _ = out.withUnsafeMutableBytes { (ob: UnsafeMutableRawBufferPointer) in
            if let base = ob.baseAddress {
                CCCryptorFinal(ref, base + moved, ob.count - moved, &fin)
            }
        }
        return hex(out.prefix(moved))
    }

    static func b64UrlDecode(_ s0: String) -> String {
        var s = s0.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let pad = (4 - s.count % 4) % 4
        if pad > 0 { s += String(repeating: "=", count: pad) }
        guard let d = Data(base64Encoded: s) else { return "" }
        return String(data: d, encoding: .utf8) ?? ""
    }

    // MARK: helpers
    public static func identifierFor(_ s: String) -> String { sha256Hex(s.trimmingCharacters(in: .whitespaces).lowercased()) }
    public static func identifierNw() -> String { identifierFor("guest-network-\(Int(Date().timeIntervalSince1970*1000))") }

    static func quote(_ s: String) -> String {
        var cs = CharacterSet.alphanumerics
        cs.insert(charactersIn: "-._~")
        return s.addingPercentEncoding(withAllowedCharacters: cs) ?? s
    }

    public static func extractTicket(_ s: String?) -> String? {
        guard let s = s, let r = s.range(of: "d=") else { return nil }
        var t = String(s[r.upperBound...])
        for c in ["&#", "&", "#", " "] { if let p = t.range(of: c) { t = String(t[..<p.lowerBound]) } }
        return t.isEmpty ? nil : t
    }

    static func queryParam(_ url: String, _ name: String) -> String? {
        guard let qi = url.firstIndex(of: "?") else { return nil }
        for pair in url[url.index(after: qi)...].split(separator: "&") {
            let kv = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            if kv.count == 2 && String(kv[0]) == name { return String(kv[1]) }
        }
        return nil
    }

    static func decodeCallbackUrl(_ url: String) -> String? {
        guard let r = queryParam(url, "r"), !r.isEmpty else { return nil }
        let dec = b64UrlDecode(r)
        return dec.hasPrefix("http") ? dec : nil
    }

    static func metaPlain() -> String {
        let meta: [String: Any] = ["screen":"390x844","ua":UA,"time":Int64(Date().timeIntervalSince1970*1000)]
        let obj: [String: Any] = ["browserInfo":[meta]]
        if let d = try? JSONSerialization.data(withJSONObject: obj),
           let s = String(data: d, encoding: .utf8) { return s }
        return "{}"
    }

    static func streamPlain() -> String {
        let ev: [String: Any] = ["event":0,"data":["time":Int64(Date().timeIntervalSince1970*1000)]]
        if let d = try? JSONSerialization.data(withJSONObject: ["events":[ev]]),
           let s = String(data: d, encoding: .utf8) { return s }
        return "{}"
    }

    // MARK: http
    public static func httpRaw(_ method: String, _ urlStr: String, _ body: String?, _ headers: [String:String]? = nil) -> HttpResult {
        guard let url = URL(string: urlStr) else { return HttpResult(code: 0, body: "bad-url") }
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.httpMethod = method
        req.setValue(UA, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        req.setValue("platoboost webclient", forHTTPHeaderField: "x-client-name")
        req.setValue("9.0.0", forHTTPHeaderField: "x-client-version")
        headers?.forEach { req.setValue($1, forHTTPHeaderField: $0) }
        if let b = body { req.httpBody = Data(b.utf8) }
        let sem = DispatchSemaphore(value: 0)
        var res = HttpResult()
        URLSession.shared.dataTask(with: req) { data, resp, _ in
            res.code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            res.body = String(data: data ?? Data(), encoding: .utf8) ?? ""
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + 30)
        return res
    }

    public static func httpNw(_ hwid: String, _ method: String, _ urlStr: String, _ body: String?, headers: [String:String]? = nil) -> HttpResult {
        var h: [String:String] = [:]
        if !hwid.isEmpty { h["x-hwid"] = hwid }
        if let e = headers { h.merge(e) { _, n in n } }
        return httpRaw(method, urlStr, body, h)
    }

    static func getJson(_ url: String) -> String { httpRaw("GET", url, nil).body }

    static func tryParse(_ s: String) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? [String: Any]
    }

    // MARK: step
    static func stepHttp(_ ticket: String, _ service: Int) -> StepResult {
        var r = StepResult(); r.service = service
        do {
            guard ticket.count >= 0x21 else { r.error = "short-ticket"; return r }
            let i1 = String(Array(ticket)[0..<0x10]), i2 = String(Array(ticket)[0x10..<0x20])
            let s1 = String(Array(ticket)[1..<0x11]), s2 = String(Array(ticket)[0x11..<0x21])
            let meta = try aesCtrHex(metaPlain(), i1, i2)
            let stream = try aesCtrHex(streamPlain(), s1, s2)
            let payload: [String: Any] = ["captcha": NSNull(), "meta": meta, "stream": stream, "resolved": true]
            let data = try JSONSerialization.data(withJSONObject: payload)
            let resp = httpRaw("PUT", "https://auth.platorelay.com/api/session/step?ticket=\(quote(ticket))&service=\(service)", String(data: data, encoding: .utf8))
            guard let j = tryParse(resp.body) else { r.error = "non-json"; return r }
            if let d = j["data"] as? [String: Any] {
                r.key = d["key"] as? String ?? ""
                r.url = d["url"] as? String ?? ""
            }
            if let ok = j["success"] as? Bool, ok {
                r.ok = true
            } else if !r.key.isEmpty {
                r.ok = true
            } else {
                r.error = (j["message"] as? String) ?? (j["error"] as? String) ?? "step-failed"
            }
        } catch { r.error = error.localizedDescription }
        return r
    }

    static func doStepWithRetry(_ ticket: String, _ service: Int, _ log: @escaping SolverLog) -> StepResult? {
        for attempt in 0..<3 {
            let r = stepHttp(ticket, service)
            if r.ok { return r }
            for s in FALLBACK_SERVICES where s != service {
                let r2 = stepHttp(ticket, s)
                if r2.ok { return r2 }
            }
            log("[\(attempt)] step 失败，600ms 后重试…")
            Thread.sleep(forTimeInterval: 0.6)
        }
        var r = StepResult(); r.error = "step-failed"
        return r
    }

    // MARK: key check
    public static func checkKey(_ ticket: String) -> String? {
        let body = getJson("https://auth.platorelay.com/api/session/status?ticket=\(quote(ticket))")
        guard let j = tryParse(body), let d = j["data"] as? [String: Any] else { return nil }
        MINUTES = d["minutesLeft"] as? Int ?? 0
        let k = d["key"] as? String ?? ""
        if k.isEmpty || k == "KEY_NOT_FOUND" { return nil }
        return k
    }

    public static func whitelistValid(_ identifier: String, _ key: String) -> Bool {
        let body = getJson("\(API_BASES[0])/public/whitelist/6?identifier=\(quote(identifier))&key=\(quote(key))")
        guard let j = tryParse(body) else { return false }
        if let v = j["valid"] { return (v as? Bool) ?? false }
        return j["data"] != nil && !(j["data"] is NSNull)
    }

    static func pollForKey(_ ticket: String, _ log: @escaping SolverLog) -> String? {
        for _ in 0..<20 {
            if let k = checkKey(ticket), !k.isEmpty { log("    [+] 轮询到卡密"); return k }
            Thread.sleep(forTimeInterval: 0.4)
        }
        log("轮询超时")
        return nil
    }

    // MARK: chain
    static func solveChain(_ ticket0: String, _ log: @escaping SolverLog) -> String? {
        var ticket = ticket0
        for round in 0..<3 {
            if let k = checkKey(ticket), !k.isEmpty { log("[+] 直接命中卡密"); return k }
            log("[\(round)] 查询元数据...")
            let body = httpRaw("GET", "https://auth.platorelay.com/api/session/metadata?ticket=\(quote(ticket))", nil).body
            guard let j = tryParse(body) else { log("metadata 非 JSON"); continue }
            let errText = ((j["error"] as? String) ?? "") + " " + ((j["message"] as? String) ?? "")
            if INVALID_MARKERS.contains(where: { errText.lowercased().contains($0) }) { log("链接无效或已过期"); return nil }
            var service = 3
            if let d = j["data"] as? [String: Any] {
                if let p = d["activeRevenueProfile"] as? [String: Any] { service = p["service"] as? Int ?? 3 }
                else { service = d["service"] as? Int ?? 3 }
            }
            log("[\(round)] 执行 step (service=\(service))...")
            if let r = doStepWithRetry(ticket, service, log), r.ok, !r.key.isEmpty {
                log("[+] 通过 step 获取卡密")
                return r.key
            }
            if let k = pollForKey(ticket, log), !k.isEmpty { return k }
            guard let j2 = tryParse(body), let d = j2["data"] as? [String: Any],
                  let url = d["url"] as? String, !url.isEmpty, url != "about:blank",
                  let cb = decodeCallbackUrl(url), cb.hasPrefix("http"),
                  let next = extractTicket(cb), next.count >= 0x21, next != ticket else { continue }
            log("    → 跟随回调链接继续...")
            ticket = next
        }
        log("求解失败（多轮未生成卡密）")
        return nil
    }

    // MARK: public entry points
    public static func solveForHwid(_ hwid: String, _ log: @escaping SolverLog) -> String? {
        do {
            let identifier = identifierFor(hwid)
            log("HWID → \(String(identifier.prefix(16)))...")
            log("[1/3] 发起授权请求 (/public/start)")
            let payload = "{\"service\":6,\"identifier\":\"\(identifier)\"}"
            let body = httpRaw("POST", "\(API_BASES[0])/public/start", payload).body
            guard let j = tryParse(body) else { log("start 响应非 JSON"); return nil }
            if let s = j["success"] as? Bool, !s { log("start 返回 success=false"); return nil }
            guard let d = j["data"] as? [String: Any] else { log("start 响应无 data"); return nil }
            var ticket = d["url"] as? String ?? ""
            if !ticket.isEmpty { ticket = extractTicket(ticket) ?? "" }
            if ticket.isEmpty { ticket = d["d"] as? String ?? "" }
            guard ticket.count >= 0x21 else { log("start 响应无有效 d 参数"); return nil }
            log("[2/3] 解链 \(String(ticket.prefix(24)))...")
            guard let key = solveChain(ticket, log), !key.isEmpty else { log("求解链路未生成卡密"); return nil }
            log("[3/3] 白名单校验")
            guard whitelistValid(identifier, key) else { log("白名单校验失败"); return nil }
            log("[+] 卡密有效")
            return key
        } catch { log("错误: \(error.localizedDescription)"); return nil }
    }

    public static func solveFromLink(_ link: String, _ log: @escaping SolverLog) -> String? {
        guard let t = extractTicket(link), t.count >= 0x21 else { log("链接里没有有效的门票（d 参数）"); return nil }
        log("提取 ticket: \(String(t.prefix(24)))...")
        return solveChain(t, log)
    }

    public static func solveNoHwid(_ link: String, _ log: @escaping SolverLog) -> String? {
        let t0 = extractTicket(link.trimmingCharacters(in: .whitespaces))
        if let k = t0.flatMap(checkKey), !k.isEmpty { log("[+] 节点已发卡"); return k }
        log("[1/3] 发起授权请求（免 HWID）")
        let payload = "{\"service\":6,\"identifier\":\"\(identifierNw())\"}"
        let body = httpNw("", "POST", "\(API_BASES[0])/public/start", payload).body
        guard let j = tryParse(body) else { log("start 响应非 JSON"); return nil }
        guard let d = j["data"] as? [String: Any] else { log("start 响应无 data（服务端限流或超时，稍后重试）"); return nil }
        var ticket = d["url"] as? String ?? ""
        if !ticket.isEmpty { ticket = extractTicket(ticket) ?? "" }
        guard ticket.count >= 0x21 else { log("start 响应无有效 d 参数"); return nil }
        log("[2/3] 解链（不抢着退出）")
        guard let key = solveChain(ticket, log), !key.isEmpty else {
            log("解链未生成卡密（连链超时或链接无效，稍后重试）"); return nil
        }
        log("[3/3] 无需 HWID，无需白名单校验")
        log("[+] 卡密已就绪")
        return key
    }

    // MARK: batch
    static var BATCH_LOG: SolverLog?
    static var LAST_KEY: String?
    public static func getLastKey() -> String? { LAST_KEY }
    public static func setLastKey(_ k: String) { LAST_KEY = k }
    public static func batchLog() -> SolverLog? { BATCH_LOG }

    @discardableResult
    public static func solveBatch(_ links: [String], _ log: @escaping SolverLog, finish: (([String]) -> Void)? = nil) -> Int {
        BATCH_LOG = log; LAST_KEY = nil
        let n = links.count
        guard n > 0 else { return 0 }
        var outKeys: [String] = []
        let g = DispatchGroup()
        let q = DispatchQueue(label: "batch")
        for (i, link) in links.enumerated() {
            if i % 3 == 0 && i > 0 { Thread.sleep(forTimeInterval: 0.4) }
            g.enter()
            DispatchQueue.global().async {
                var key: String?
                for attempt in 0..<2 {
                    key = solveNoHwid(link, log)
                    if key != nil && !(key ?? "").isEmpty { break }
                    if attempt < 1 {
                        log("  [重试] 第 \(i+1) 条")
                        Thread.sleep(forTimeInterval: 3.0)
                    }
                }
                if let k = key, !k.isEmpty {
                    q.sync { outKeys.append(k) }
                    setLastKey(k)
                    log("[+] 第 \(i+1) 条已出卡")
                } else {
                    log("[!] 第 \(i+1) 条未出卡")
                }
                g.leave()
            }
        }
        g.wait()
        finish?(outKeys)
        return outKeys.count
    }
}
