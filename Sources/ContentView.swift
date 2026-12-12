import SwiftUI

struct MainView: View {
    @State var hwid = ""
    @State var link = ""
    @State var result = "（未求解）"
    @State var logs = "工具已就绪\n1. 填入 HWID（或从剪贴板读取）\n2. 粘贴授权链接\n3. 点「开始解密」\n"
    @State var status: String = "未求解"
    @State var statusColor: Color = .orange
    @State var busy = false
    @State var busyNw = false
    @State var busyBatch = false

    func appendLog(_ s: String) {
        logs += s + "\n"
        if logs.count > 8000 { logs = String(logs.suffix(6000)) }
    }

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 10) {
                        Circle().fill(statusColor).frame(width: 10, height: 10)
                        Text(status).font(.subheadline).foregroundColor(.secondary)
                    }
                    .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color(.secondarySystemBackground)))

                    GroupBox {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("设备 HWID").font(.footnote).bold().foregroundColor(.secondary)
                            TextField("64 位十六进制 HWID", text: $hwid)
                                .textFieldStyle(.roundedBorder).autocorrectionDisabled()
                            HStack(spacing: 10) {
                                Button("自动获取（剪贴板 HWID）") { autoHwid() }.buttonStyle(.bordered)
                                Button("粘贴") { hwid = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? hwid }
                                    .buttonStyle(.bordered)
                            }
                            Text("点「自动获取」扫描本机 Delta 数据（TrollStore 安装可全盘扫描）；找不到时回退剪贴板。")
                                .font(.caption2).foregroundColor(.secondary)
                        }
                    }

                    GroupBox {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("授权链接").font(.footnote).bold().foregroundColor(.secondary)
                            TextField("auth.platorelay.com/a?d=…", text: $link)
                                .textFieldStyle(.roundedBorder).keyboardType(.URL).autocorrectionDisabled()
                            Button("从剪贴板读取链接") {
                                link = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? link
                            }.buttonStyle(.bordered)
                        }
                    }

                    Button {
                        doSolve()
                    } label: {
                        Text(busy ? "解密中…" : "开始解密")
                            .frame(maxWidth: .infinity).padding(.vertical, 6).font(.body.weight(.bold))
                    }
                    .buttonStyle(.borderedProminent).disabled(busy || link.isEmpty || hwid.isEmpty)

                    Button {
                        doSolveNw()
                    } label: {
                        Text(busyNw ? "解密中…" : "免HWID 解卡（仅测试，卡密无效）")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered).disabled(busyNw || link.isEmpty)

                    Button {
                        startBatch()
                    } label: {
                        Text(busyBatch ? "批量中…" : "批量解卡（剪贴板多行链接）")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered).disabled(busyBatch)

                    GroupBox {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("卡密结果").font(.footnote).bold().foregroundColor(.secondary)
                                Spacer()
                                Button("复制") { UIPasteboard.general.string = result }.buttonStyle(.bordered)
                            }
                            Text(result).font(.system(.footnote, design: .monospaced))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }

                    GroupBox {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("运行日志").font(.footnote).bold().foregroundColor(.secondary)
                            Text(logs).font(.system(.caption2, design: .monospaced))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .frame(height: 200, alignment: .bottomLeading)
                        }
                    }
                }
                .padding()
            }
            .navigationTitle("南妄解卡工具")
            .onAppear {
                if RenewScheduler.needsRenew() { renewIfNeeded() }
            }
        }
        .navigationViewStyle(.stack)
    }

    func autoHwid() {
        appendLog("[HWID] 扫描本机 Delta 数据…")
        DispatchQueue.global().async(execute: DispatchWorkItem {
            let found = HwidFinder.findHwid()
            DispatchQueue.main.async {
                if let h = found {
                    hwid = h
                    appendLog("[+] HWID 获取成功: \(h.prefix(16))...")
                    UserDefaults.standard.set(h, forKey: "last_hwid")
                } else {
                    // 回退：剪贴板
                    let t = UIPasteboard.general.string ?? ""
                    if let r = t.range(of: "HWID[^0-9a-fA-F]{0,20}([0-9a-fA-F]{64})", options: .regularExpression) {
                        let hexes = String(t[r]).filter { $0.isHexDigit }
                        hwid = String(hexes.suffix(64))
                        appendLog("[+] HWID 已从剪贴板识别")
                    } else if t.count == 64, t.allSatisfy({ $0.isHexDigit }) {
                        hwid = t
                        appendLog("[+] HWID 已从剪贴板读取")
                    } else {
                        appendLog("[!] 未找到 HWID")
                        appendLog("[!] TrollStore 安装可直接扫描；普通侧载请复制 HWID 后再点")
                    }
                }
            }
        })
    }

    func setStatus(_ s: String, _ c: Color) { status = s; statusColor = c }

    func doSolve() {
        let h = hwid.trimmingCharacters(in: .whitespaces)
        let l = link.trimmingCharacters(in: .whitespaces)
        guard !h.isEmpty else { appendLog("[!] 请先填入 HWID"); return }
        guard !l.isEmpty else { appendLog("[!] 请粘贴授权链接"); return }
        busy = true; setStatus("解密中…", .orange)
        appendLog("=== 开始解密 ===")
        appendLog("HWID 标识: \(String(Solver.identifierFor(h).prefix(16)))...")
        DispatchQueue.global().async(execute: DispatchWorkItem {
            let key = Solver.solveForHwid(h) { s in DispatchQueue.main.async { appendLog(s) } }
            DispatchQueue.main.async {
                busy = false
                if let k = key {
                    result = k
                    setStatus("解密成功", .purple)
                    appendLog("[+] 解密成功")
                    UIPasteboard.general.string = k
                    KeyStore.saveKey(k); KeyStore.appendKeyLog(k)
                    Solver.setLastKey(k)
                    if Solver.MINUTES > 0 { RenewScheduler.setExpiry(minutes: Solver.MINUTES) } else { RenewScheduler.setExpiry(minutes: 24 * 60) }
                    appendLog("[定时] 已安排到期自动续期（回到本 App 触发）")
                } else {
                    setStatus("解密失败", .red)
                    appendLog("[!] 解密失败")
                }
            }
        })
    }

    func doSolveNw() {
        let l = link.trimmingCharacters(in: .whitespaces)
        guard !l.isEmpty else { appendLog("[!] 请先粘贴授权链接（无需 HWID）"); return }
        busyNw = true; setStatus("免HWID 解密中…", .orange)
        appendLog("=== 开始免HWID 解密 ===")
        DispatchQueue.global().async(execute: DispatchWorkItem {
            let key = Solver.solveNoHwid(l) { s in DispatchQueue.main.async { appendLog(s) } }
            DispatchQueue.main.async {
                busyNw = false
                if let k = key {
                    result = k; setStatus("免HWID 解密成功", .purple)
                    appendLog("[+] 免HWID 解密成功")
                    UIPasteboard.general.string = k
                    KeyStore.appendKeyLog(k)
                } else {
                    setStatus("免HWID 解密失败", .red)
                    appendLog("[!] 免HWID 解密失败")
                }
            }
        })
    }

    func startBatch() {
        let raw = UIPasteboard.general.string ?? ""
        guard !raw.isEmpty else { appendLog("[!] 剪贴板为空，请先复制若干条授权链接（每行一条）"); return }
        let links = raw.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.hasPrefix("http") }
        guard !links.isEmpty else { appendLog("[!] 剪贴板里没有以 http 开头的链接"); return }
        busyBatch = true
        appendLog("=== 批量解卡，共 \(links.count) 条 ===")
        DispatchQueue.global().async(execute: DispatchWorkItem {
            var keys: [String] = []
            _ = Solver.solveBatch(links, { s in DispatchQueue.main.async { appendLog(s) } }, finish: { out in keys = out })
            DispatchQueue.main.async {
                busyBatch = false
                appendLog("=== 批量完成，成功 \(keys.count) 条 ===")
                if let k = Solver.getLastKey() {
                    result = k
                    UIPasteboard.general.string = k
                    KeyStore.appendKeyLog(k)
                }
            }
        })
    }

    func renewIfNeeded() {
        guard let key = KeyStore.loadKey(), let h = UserDefaults.standard.string(forKey: "last_hwid") else { return }
        appendLog("[续期] 检测到临近过期，自动续期…")
        DispatchQueue.global().async(execute: DispatchWorkItem {
            let k = Solver.solveForHwid(h) { s in DispatchQueue.main.async { appendLog("[续期] " + s) } }
            DispatchQueue.main.async {
                if let nk = k { KeyStore.saveKey(nk); UIPasteboard.general.string = nk; appendLog("[续期] 完成") }
            }
        })
    }
}
