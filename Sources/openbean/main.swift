// SPDX-License-Identifier: Apache-2.0

import AVFoundation
import CoreBluetooth
import OpenBeanKit
import Foundation

let usage = """
用法：openbean <命令> [选项]

  scan [--all]            扫描附近的录音豆（--all 顺带列出其他有名字的蓝牙设备）
  info                    连接并读取设备信息（只读）
  list                    设备信息 + 录音文件列表（只读）
  bind                    固件 03.5x / 03.6x：把「没绑定」的录音豆绑到这台 Mac，换一把绑定密钥，
                          存到 ~/Library/Application Support/openbean/d3200-auth.json（只有本人可读）。
                          发出后要按一下充电盒按钮确认。之后每次连接都自动用它认证（0B/8B）。
                          注意：先在官方 App 解绑（soundcore App 里叫 Unlink，会清空录音豆里的录音）；以后再绑回官方 App，这把密钥就作废。
  pull [id|latest|shortest|longest] [--max 秒] [--marks] [--offset N] [--resume-test]
                          ECDH 握手后经 BLE 拉一个文件，解密并封装成 .ogg（默认 shortest）。
                          真机实验用（都只读）：
                            --marks        打印每个 1A/12 包、flags 不为 0 的单元，和一行标记摘要
                            --offset N     1A/07 请求里的 offset 填 N（设备认不认、单位是什么未实测）
                            --resume-test  断点续传实验：完整拉一遍做基准 → 再拉到一半停 →
                                           按线上字节 / 解密字节 / 毫秒 / 片数各续传一次，逐片和基准比对。
                                           结果另存为 resume-test-<id>.txt
  wifi [id|longest|...] [--max 秒]
                          经 Wi‑Fi 热点通道拉文件：让设备开热点 → Mac 临时加入 → WebSocket 拉取
                          → 关热点 → Mac 重连原来的网络。期间 Mac 断网
  watch [秒数] [--handshake] [--time] [--list]
                          只连接和监听，不发控制命令，打印设备主动发来的所有帧（默认 90 秒）。
                          排查用：连上后先做一次加密握手（--handshake）、对时（--time）、读文件列表（--list）
  live [秒数] [--pause-only] [--then TT/II[:载荷]] [--hold 秒] [--delete-new --yes] [--marks]
                          让录音豆开始录音，实时拉流若干秒（默认 15），然后暂停、再结束录音（18/82 00，收尾文件）。
                          排查用：
                            --pause-only  只暂停不结束（文件还开着，下次开始会续写）
                            --then        停下之后再发一条命令，例如 --then 1A/11:01；载荷是十六进制
                            --hold        发 --then 之前和之后各观察多少秒（默认 20），期间打印收到的帧
                            --delete-new  最后删掉这次新出现的那一个文件（不需要本机副本；要带 --yes）
                            --marks       同 pull：实时流里的 1A/12 和 flags；另外打印实时流期间收到的所有非 1A/08 帧
  listen [秒数] [--stops TT/II[:载荷],…]
                          旁听实验：录音豆已在录音时，对正在录的文件开实时流若干秒（默认 20），不发开始 / 暂停 / 结束。
                          之后依次看：停止接收后设备是否还在发；--stops 里的命令能否让它停；请求一个旧文件能否顶掉；
                          关一下通知订阅能否让它停；断开重连 3 次的耗时，以及重连后能否再接进去
  delete <id> --yes [--local 路径 | --dev]
                          ⚠️ 删除录音豆上的一个录音（1A/10，删了不能恢复）。
                          只有本机副本存在、且解码时长和设备上的一致时才删；默认核对 App 录音库里的
                          Library/<id>/audio.ogg，也可以用 --local 指定（例如 pull 出来的 .ogg）；
                          --dev 改为核对开发版 OpenBean Dev 的录音库（Application Support/openbean-dev）。
                          录音豆正在录音时不删；删完回读列表确认

选项：
  --id <UUID>             指定 CoreBluetooth 设备标识（默认用上次连接的那台，或扫描信号最强的）
  -v                      打印每条收发的帧

不会发送：绑定/解绑、恢复出厂、OTA。删除文件只有 delete 和 live --delete-new 会发，且都必须带 --yes。
"""

var args = Array(CommandLine.arguments.dropFirst())
let verbose = args.contains("-v")
args.removeAll { $0 == "-v" }
let explicitId: UUID? = {
    guard let i = args.firstIndex(of: "--id"), i + 1 < args.count else { return nil }
    defer { args.removeSubrange(i...(i + 1)) }
    return UUID(uuidString: args[i + 1])
}()
let outPath: String? = {
    guard let i = args.firstIndex(of: "--out"), i + 1 < args.count else { return nil }
    defer { args.removeSubrange(i...(i + 1)) }
    return args[i + 1]
}()
let maxSeconds: Double? = {
    guard let i = args.firstIndex(of: "--max"), i + 1 < args.count else { return nil }
    defer { args.removeSubrange(i...(i + 1)) }
    return Double(args[i + 1])
}()
let showAll = args.contains("--all")
args.removeAll { $0 == "--all" }
let localPath: String? = {
    guard let i = args.firstIndex(of: "--local"), i + 1 < args.count else { return nil }
    defer { args.removeSubrange(i...(i + 1)) }
    return args[i + 1]
}()
/// 取出一个开关（并从参数里去掉）
func flag(_ name: String) -> Bool {
    defer { args.removeAll { $0 == name } }
    return args.contains(name)
}
/// 取出一个带值的选项（并从参数里去掉）
func option(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    defer { args.removeSubrange(i...(i + 1)) }
    return args[i + 1]
}
/// delete 默认核对正式版 App 的录音库；--dev 改用开发版（OpenBean Dev）的
let devLibrary = flag("--dev")
// watch / live 的排查选项
let withHandshake = flag("--handshake"), withTime = flag("--time"), withList = flag("--list")
let pauseOnly = flag("--pause-only"), deleteNew = flag("--delete-new")
let thenArg = option("--then")
let holdSeconds = option("--hold").flatMap(Double.init) ?? 20
// 真机实验：重点标记、断点续传
let showMarks = flag("--marks"), resumeTestMode = flag("--resume-test")
let pullOffset = option("--offset").flatMap { UInt32($0) }
let confirmed = args.contains("--yes")
args.removeAll { $0 == "--yes" }
guard let command = args.first else { print(usage); exit(0) }

let outDir = URL(fileURLWithPath: outPath ?? FileManager.default.currentDirectoryPath)
try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
let stateDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("openbean")
try? FileManager.default.createDirectory(at: stateDir, withIntermediateDirectories: true)
let lastDeviceFile = stateDir.appendingPathComponent("last-device.txt")
/// App 的录音库（delete 在这里找本机副本）
let appLibrary = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent(devLibrary ? "openbean-dev" : "openbean").appendingPathComponent("Library")

func say(_ s: String) { print(s); fflush(stdout) }
func fmtDate(_ d: Date?) -> String {
    guard let d else { return "-" }
    let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss"; return f.string(from: d)
}
func fmtDur(_ s: Double) -> String {
    let t = Int(s.rounded())
    return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
}

let link = Link()
link.verbose = verbose
var cachedSession: D3200Session?
func session() -> D3200Session {
    if let s = cachedSession { return s }
    let s = D3200Session(link: link)
    cachedSession = s
    return s
}

func connectDevice() async throws {
    try await link.waitPoweredOn()
    let saved = (try? String(contentsOf: lastDeviceFile, encoding: .utf8)).flatMap { UUID(uuidString: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    if let id = explicitId ?? saved, let p = link.retrieve(id) {
        say("连接 \(p.name ?? "设备") \(id)（\(explicitId != nil ? "指定" : "上次连过")）…")
        do { try await link.connect(p, timeout: 15); return } catch {
            say("  直连失败：\(error)，改为扫描")
        }
    }
    say("扫描 6 秒…")
    let devices = await link.scan(seconds: 6).filter(\.serviceMatch)
    guard let d = devices.first else {
        throw LinkError.missing("录音豆。把录音豆从充电盒拿出来或按一下盒子按钮唤醒，并确认手机上的飞书没连着它")
    }
    say("连接 \(d.name.isEmpty ? "(无名)" : d.name) mac=\(d.mac ?? "?") rssi=\(d.rssi) 已绑定=\(d.bound.map { $0 ? "是" : "否" } ?? "?")…")
    try await link.connect(d.peripheral)
    try? d.peripheral.identifier.uuidString.write(to: lastDeviceFile, atomically: true, encoding: .utf8)
}


// MARK: - Wi‑Fi 辅助（networksetup）

@discardableResult
func sh(_ path: String, _ args: [String]) -> (Int32, String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = pipe
    guard (try? p.run()) != nil else { return (-1, "无法运行 \(path)") }
    p.waitUntilExit()
    return (p.terminationStatus, String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
}

func wifiInterface() -> String {
    let out = sh("/usr/sbin/networksetup", ["-listallhardwareports"]).1.components(separatedBy: "\n")
    for (i, line) in out.enumerated() where line.contains("Wi-Fi") && i + 1 < out.count {
        if let dev = out[i + 1].components(separatedBy: "Device: ").last?.trimmingCharacters(in: .whitespaces), !dev.isEmpty { return dev }
    }
    return "en1"
}

func interfaceIP(_ ifc: String) -> String? {
    let ip = sh("/usr/sbin/ipconfig", ["getifaddr", ifc]).1.trimmingCharacters(in: .whitespacesAndNewlines)
    return ip.isEmpty ? nil : ip
}

func sameSubnet(_ a: String, _ b: String) -> Bool {
    Array(a.split(separator: ".").prefix(3)) == Array(b.split(separator: ".").prefix(3))
}

func joinSoftAP(ifc: String, ssid: String, password: String, deviceIP: String) async throws {
    for attempt in 1...4 {
        let (_, out) = sh("/usr/sbin/networksetup", ["-setairportnetwork", ifc, ssid, password])
        let msg = out.trimmingCharacters(in: .whitespacesAndNewlines)
        say("  加入 \(ssid)（第 \(attempt) 次）\(msg.isEmpty ? "" : "：" + msg)")
        for _ in 0..<20 {
            if let ip = interfaceIP(ifc), sameSubnet(ip, deviceIP) { say("  已加入，本机 IP \(ip)"); return }
            try await Task.sleep(nanoseconds: 1_000_000_000)
        }
    }
    throw LinkError.timeout("加入设备热点 \(ssid)")
}

func restoreWifi(ifc: String, ssid: String, deviceIP: String) async {
    say("恢复网络：从首选列表删除 \(ssid)，关开 Wi‑Fi 让系统自动重连…")
    let (code, out) = sh("/usr/sbin/networksetup", ["-removepreferredwirelessnetwork", ifc, ssid])
    if code != 0 || out.lowercased().contains("error") { say("  删除首选网络没成功（不影响）：\(out.trimmingCharacters(in: .whitespacesAndNewlines))") }
    sh("/usr/sbin/networksetup", ["-setairportpower", ifc, "off"])
    try? await Task.sleep(nanoseconds: 2_000_000_000)
    sh("/usr/sbin/networksetup", ["-setairportpower", ifc, "on"])
    for _ in 0..<45 {
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        if let ip = interfaceIP(ifc), !sameSubnet(ip, deviceIP), !ip.hasPrefix("169.254") { say("  已重连，本机 IP \(ip)"); return }
    }
    say("  45 秒内没重连上，请手动在菜单栏选回原来的 Wi‑Fi")
}

/// 解析 --then 的 TT/II[:十六进制载荷]，例如 1A/11:01、18/82:00
func parseFrame(_ s: String) throws -> [UInt8] {
    let bad = LinkError.missing("--then 的格式：TT/II[:十六进制载荷]，例如 1A/11:01")
    let parts = s.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
    let ti = parts[0].split(separator: "/").map { UInt8($0, radix: 16) }
    guard parts.count <= 2, ti.count == 2, let type = ti[0], let id = ti[1] else { throw bad }
    let h = Array(parts.count > 1 ? parts[1] : "")
    guard h.count % 2 == 0 else { throw bad }
    let payload = try stride(from: 0, to: h.count, by: 2).map { i -> UInt8 in
        guard let b = UInt8(String(h[i...i + 1]), radix: 16) else { throw bad }
        return b
    }
    return Frame.encode(type: type, id: id, payload: payload)
}

/// --marks：传输期间收到的所有非 1A/08 帧都打一行（时间从现在算起），看按键时有没有别的帧
func watchNonSlicePackets() {
    let t0 = Date()
    link.sync {
        link.onEvent = { p in
            guard !(Rx.isTransport(p) && p.id == Rx.fileSlice) else { return }
            say(String(format: "  [%7.2f s] %02X/%02X st=%02X len=%d  %@", Date().timeIntervalSince(t0), p.type, p.id, p.status,
                       p.raw.count, p.raw.prefix(40).hex + (p.raw.count > 40 ? " …" : "")))
        }
    }
}

func save(_ t: Transfer, tag: String) {
    let base = outDir.appendingPathComponent("\(t.fileId)\(tag)")
    let rawURL = base.appendingPathExtension("opus.raw")
    let oggURL = base.appendingPathExtension("ogg")
    if verbose { try? Data(t.audio).write(to: rawURL) }
    try? Data(OggOpus.mux(frames: OggOpus.frames(from: t.audio))).write(to: oggURL)

    say("""

    传输结果
      分片        \(t.slices) 片，seq \(t.firstSeq.map(String.init) ?? "-") … \(t.lastSeq.map(String.init) ?? "-")，缺 \(t.missingSeqs) 片
      结束包      \(t.gotDone ? "收到 1A0A" : "没收到")
      文件头      \(t.head.map { "size=\($0.size) err=\($0.errorCode)" } ?? "没收到 1A07 文件头")
      解密        \(t.decrypted ? "已解密" : "未解密") \(t.decryptError ?? "")
      音频        \(t.audio.count) 字节 ≈ \(fmtDur(Double(t.audio.count) / 160 * 0.02))，耗时 \(String(format: "%.1f", t.seconds)) 秒（\(String(format: "%.1f", Double(t.audio.count) / 1024 / max(t.seconds, 0.1))) KB/s）
      TOC 一致率  \(String(format: "%.0f%%", t.tocConsistency * 100))（主 TOC 0x\(t.dominantTOC.map { String(format: "%02X", $0) } ?? "--")；解密正确时应接近 100%）
      输出        \(oggURL.path)
    """)

    // -v 时用 ffmpeg 真解一遍，确认是能播的 Opus
    guard verbose, FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/ffmpeg") else { return }
    let wavURL = base.appendingPathExtension("wav")
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/ffmpeg")
    task.arguments = ["-v", "error", "-y", "-i", oggURL.path, "-ac", "1", "-ar", "16000", wavURL.path]
    let errPipe = Pipe()
    task.standardError = errPipe
    if (try? task.run()) != nil {
        task.waitUntilExit()
        let errs = String(decoding: errPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .split(separator: "\n")
        let wavSize = (try? FileManager.default.attributesOfItem(atPath: wavURL.path)[.size] as? Int) ?? 0
        say("  ffmpeg 解码  退出码 \(task.terminationStatus)，错误 \(errs.count) 行，WAV \(wavSize / 1024) KB ≈ \(fmtDur(Double(max(0, wavSize - 44)) / 32000))")
        errs.prefix(3).forEach { say("    \($0)") }
    }
}

do {
    switch command {
    case "scan":
        try await link.waitPoweredOn()
        say("扫描 8 秒…")
        let list = await link.scan(seconds: 8, all: showAll)
        if list.isEmpty { say("没发现录音豆") }
        for d in list {
            say(String(format: "%@ %4d dBm  %@  mac=%@ 已绑定=%@  %@",
                       d.serviceMatch ? "★" : " ", d.rssi, d.peripheral.identifier.uuidString,
                       d.mac ?? "-", d.bound.map { $0 ? "是" : "否" } ?? "-", d.name.isEmpty ? "(无名)" : d.name))
            if verbose, !d.manufacturer.isEmpty { say("      mfr \(d.manufacturer.hex)") }
        }

    case "info", "list":
        try await connectDevice()
        if let info = try await session().deviceInfo() { say("\n" + info.description) }
        if command == "list" {
            // list 不握手，认证要单独做（固件 03.5x / 03.6x 不认证只回 FF）
            if let r = await session().authenticateIfConfigured() { say("绑定密钥认证 0B/8B：\(r)") }
            let files = try await session().listFiles()
            say("\n录音 \(files.count) 条（fileId / 开始时间 / 时长 / 解密后大小）")
            for f in files {
                say(String(format: "  %10u  %@  %@  %7.1f KB", f.id, fmtDate(f.startDate), fmtDur(f.durationSeconds), Double(f.audioBytes) / 1024))
            }
        }

    case "bind":
        guard BindingCredentials.load() == nil else {
            throw LinkError.missing("空位：\(BindingCredentials.defaultURL.path) 已经有一把密钥，不覆盖")
        }
        try await connectDevice()
        if let info = try await session().deviceInfo() { say("\n" + info.description + "\n") }
        say("发送绑定请求（0B/87）。现在按一下充电盒的按钮确认，最多等 60 秒…")
        let creds = try await session().bind()
        try creds.save()
        say("已绑定，密钥存到 \(BindingCredentials.defaultURL.path)")
        if let r = await session().authenticateIfConfigured(credentials: creds) { say("认证 0B/8B：\(r)") }
        let files = try await session().listFiles()
        say("录音 \(files.count) 条")

    case "pull":
        try await connectDevice()
        let s = session()
        if let info = try await s.deviceInfo() { say("\n" + info.description + "\n") }
        say("ECDH 握手…")
        try await s.handshake()
        say("  会话密钥已建立")
        let files = try await s.listFiles().filter { $0.durationMs > 0 }
        let which = args.dropFirst().first ?? "shortest"
        let file: RecordingFile?
        switch which {
        case "latest": file = files.first
        case "longest": file = files.max { $0.durationMs < $1.durationMs }
        case "shortest": file = files.min { $0.durationMs < $1.durationMs }
        default: file = files.first { String($0.id) == which }
        }
        guard let file else { throw LinkError.missing("文件 \(which)（共 \(files.count) 条）") }
        say("拉取 \(file.id)（\(fmtDate(file.startDate))，\(fmtDur(file.durationSeconds))，约 \(file.wireBytes / 1024) KB）…")
        final class Throttle: @unchecked Sendable { var last = Date.distantPast }
        let throttle = Throttle()
        let printer: (Int, Int, Double) async -> Void = { got, expected, elapsed in
            guard Date().timeIntervalSince(throttle.last) > 2 else { return }
            throttle.last = Date()
            let pct = expected > 0 ? Double(got) / Double(expected) * 100 : 0
            say(String(format: "  %5.1f%%  %d / %d KB  %.1f KB/s", pct, got / 1024, expected / 1024, Double(got) / 1024 / max(elapsed, 0.1)))
        }
        if resumeTestMode {
            let lines = try await resumeTest(session: s, file: file, say: say, progress: printer)
            let url = outDir.appendingPathComponent("resume-test-\(file.id).txt")
            try? (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
            say("\n结果已存到 \(url.path)")
            break
        }
        if showMarks { watchNonSlicePackets() }
        let t = try await s.pull(file, offset: pullOffset ?? 0, maxSeconds: maxSeconds,
                                 diagnostics: showMarks || pullOffset != nil ? TransferDiagnostics() : nil, progress: printer)
        link.sync { link.onEvent = nil }
        save(t, tag: pullOffset.map { "-offset\($0)" } ?? "")
        if let o = pullOffset {
            say("  offset      请求 \(o)；文件头 \(t.heads.count) 个：" + t.heads.map { "fileId=\($0.fileId) size=\($0.size) err=\($0.errorCode)" }.joined(separator: "；"))
        }
        if showMarks { markReport(t).forEach(say) }

    case "wifi":
        try await connectDevice()
        let s = session()
        if let info = try await s.deviceInfo() { say("\n" + info.description + "\n") }
        say("ECDH 握手…")
        try await s.handshake()
        say("  会话密钥已建立")
        let files = try await s.listFiles().filter { $0.durationMs > 0 }
        let which = args.dropFirst().first ?? "longest"
        let file: RecordingFile?
        switch which {
        case "latest": file = files.first
        case "longest": file = files.max { $0.durationMs < $1.durationMs }
        case "shortest": file = files.min { $0.durationMs < $1.durationMs }
        default: file = files.first { String($0.id) == which }
        }
        guard let file else { throw LinkError.missing("文件 \(which)") }

        let ifc = wifiInterface()
        let ssid = "WiFi-d3200spike"
        let password = "1762900000000"
        say("让设备开热点 \(ssid)…")
        let ack = try await link.request(Cmd.openSoftAP(ssid: ssid, password: password), timeout: 45,
                                         label: "热点地址（1A05）") { $0.type == 0x1A && $0.id == 0x05 }
        say("  回包 \(ack.raw.hex)")
        guard let ep = SoftAPEndpoint(frame: ack.raw) else { throw LinkError.missing("热点地址（设备拒绝或回包异常）") }
        say("  设备热点地址 \(ep)，等 10 秒让热点起来…")
        try await Task.sleep(nanoseconds: 10_000_000_000)

        var transfer: Transfer?
        var failure: Error?
        do {
            try await joinSoftAP(ifc: ifc, ssid: ssid, password: password, deviceIP: ep.ip)
            let w = WifiExport(endpoint: ep, crypto: s.crypto)
            w.log = { say("  · \($0)") }
            try await w.connect()
            say("拉取 \(file.id)（\(fmtDur(file.durationSeconds))，约 \(file.wireBytes / 1024) KB）…")
            var lastPrint = Date.distantPast
            transfer = try await w.pull(file, maxSeconds: maxSeconds) { got, expected, elapsed in
                guard Date().timeIntervalSince(lastPrint) > 2 else { return }
                lastPrint = Date()
                let pct = expected > 0 ? Double(got) / Double(expected) * 100 : 0
                say(String(format: "  %5.1f%%  %d / %d KB  %.1f KB/s", pct, got / 1024, expected / 1024, Double(got) / 1024 / max(elapsed, 0.1)))
            }
            say("  WebSocket 共收 \(w.rxBytes / 1024) KB")
            await w.close()
        } catch {
            failure = error
        }
        try? link.send(Cmd.closeSoftAP())
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        await restoreWifi(ifc: ifc, ssid: ssid, deviceIP: ep.ip)
        if let failure { throw failure }
        if let transfer { save(transfer, tag: "-wifi") }

    case "decode":
        // 调试：用系统 Opus 解码一个 .opus.raw，写成 48 kHz WAV
        guard let path = args.dropFirst().first else { throw LinkError.missing("参数：.opus.raw 路径") }
        let raw = Array(try Data(contentsOf: URL(fileURLWithPath: path)))
        let dec = try OpusDecoder()
        let outURL = URL(fileURLWithPath: path + ".sys.wav")
        let file = try AVAudioFile(forWriting: outURL, settings: dec.outputFormat.settings)
        var frames = 0, samples = 0
        let t0 = Date()
        for start in stride(from: 0, to: raw.count - 159, by: 160) {
            let pcm = try dec.decode(Array(raw[start..<start + 160]))
            try file.write(from: pcm)
            frames += 1; samples += Int(pcm.frameLength)
        }
        say("解了 \(frames) 帧，\(samples) 个采样（每帧 \(frames > 0 ? samples / frames : 0)），耗时 \(String(format: "%.0f", Date().timeIntervalSince(t0) * 1000)) ms → \(outURL.path)")

    case "watch":
        // --handshake / --time / --list：连上后多做一步，用来排查是哪一步改变了录音豆的状态（比如指示灯）
        let secs = Double(args.dropFirst().first ?? "90") ?? 90
        try await connectDevice()
        let s = session()
        let startInfo = try await s.deviceInfo()
        if let info = startInfo { say("\n" + info.description + "\n") }
        if withHandshake { try await s.handshake(); say("已做加密握手（2E/01）") }
        if withTime { try await s.syncTime(); say("已对时（01/A6）") }
        if withList { let n = try await s.listFiles().count; say("已读文件列表（1B/0E），\(n) 条") }
        let t0 = Date()
        link.onPacket = { p in
            let t = String(format: "%6.2f s", Date().timeIntervalSince(t0))
            let raw = p.raw.count > 40 ? p.raw.prefix(40).hex + " …" : p.raw.hex
            say("\(t)  \(String(format: "%02X/%02X", p.type, p.id)) st=\(String(format: "%02X", p.status)) len=\(p.raw.count)  \(raw)")
        }
        say("监听 \(Int(secs)) 秒，现在可以按录音豆或充电盒上的按钮…")
        try await Task.sleep(nanoseconds: UInt64(secs * 1e9))
        link.sync { link.onPacket = nil }
        if let info = try await s.deviceInfo() {
            say("\n结束时 录音中=\(info.recording.map { $0 ? "是" : "否" } ?? "?")")
            if info.recording == true, startInfo?.recording == false {
                // 监听期间按键开始的测试录音：暂停再结束（真机测过的顺序），录音豆把这段收尾成一个文件
                try? await s.pauseRecording()
                _ = try? await s.stopRecording()
                say("（测试中开始的录音已结束）")
            } else if info.recording == true {
                say("（开始监听前就在录的录音，不动它）")
            }
        }

    case "live":
        // 排查选项见用法：--pause-only / --then / --hold / --delete-new
        let thenFrame = try thenArg.map(parseFrame)
        if deleteNew, !confirmed { throw LinkError.missing("--delete-new 会删除录音豆上的文件，要同时带 --yes") }
        let secs = Double(args.dropFirst().first ?? "15") ?? 15
        try await connectDevice()
        let s = session()
        if let info = try await s.deviceInfo() { say("\n" + info.description + "\n") }
        let before = Set(try await s.listFiles().map(\.id))
        say("开始前设备上 \(before.count) 条")
        say("ECDH 握手…")
        try await s.handshake()
        say("  会话密钥已建立\n同步时间…")
        try await s.syncTime()
        say("开始录音并实时拉流 \(Int(secs)) 秒，对着录音豆说话…")
        if showMarks { watchNonSlicePackets() }
        let t = try await s.live(seconds: secs, finish: !pauseOnly, diagnostics: showMarks ? TransferDiagnostics() : nil) { got, elapsed in
            say(String(format: "  %4.0fs  收到 %6.1f KB ≈ %4.1f 秒音频", elapsed, Double(got) / 1024, Double(got) / 160 * 0.02))
        }
        link.sync { link.onEvent = nil }
        save(t, tag: "-live")
        if showMarks { markReport(t).forEach(say) }
        if thenFrame != nil || deleteNew {
            let t0 = Date()
            link.onPacket = { p in
                say(String(format: "%6.2f s  %02X/%02X st=%02X len=%d  %@", Date().timeIntervalSince(t0), p.type, p.id, p.status, p.raw.count, p.raw.prefix(40).hex))
            }
            say("\n已\(pauseOnly ? "暂停" : "结束录音")。观察 \(Int(holdSeconds)) 秒（看灯）…")
            try await Task.sleep(nanoseconds: UInt64(holdSeconds * 1e9))
            if let f = thenFrame {
                say(">>> 发送 \(f.hex)。再观察 \(Int(holdSeconds)) 秒（看灯有没有变）…")
                try link.send(f)
                try await Task.sleep(nanoseconds: UInt64(holdSeconds * 1e9))
            }
            link.sync { link.onPacket = nil }
            let info = try await s.deviceInfo()
            say("录音中=\(info?.recording.map { $0 ? "是" : "否" } ?? "?")")
            let after = try await s.listFiles()
            let fresh = after.filter { !before.contains($0.id) }
            say("现在设备上 \(after.count) 条；这次新出现：" + fresh.map { "\($0.id)（\(String(format: "%.1f", $0.durationSeconds)) 秒）" }.joined(separator: "，"))
            if deleteNew {
                if fresh.count == 1, let f = fresh.first {
                    do {
                        let left = try await s.deleteFile(id: f.id) { _ in }
                        say("已删除测试文件 \(f.id)，设备上还有 \(left.count) 条")
                    } catch { say("测试文件 \(f.id) 没删掉：\(error)") }
                } else { say("新出现的文件不是正好一个，不删") }
            }
        }

    case "listen":
        // 旁听实验：录音豆已经在录音（按键开始的）时，对正在录的文件开实时流，不发开始 / 暂停 / 结束。
        let secs = Double(args.dropFirst().first ?? "20") ?? 20
        try await connectDevice()
        let s = session()
        let info = try await s.deviceInfo()
        if let info { say("\n" + info.description + "\n") }
        guard info?.recording == true else { say("录音豆没在录音，什么都没发。先按录音豆按键开始录音再跑。"); link.disconnect(); exit(1) }
        let files = try await s.listFiles()
        guard let cur = files.max(by: { $0.id < $1.id }) else { throw LinkError.missing("文件列表为空") }
        say("列表里最新的文件 \(cur.id)（\(fmtDate(cur.startDate))，列表时长 \(String(format: "%.1f", cur.durationSeconds)) 秒），当它是正在录的那条")
        say("ECDH 握手…")
        try await s.handshake()
        let t0 = Date()
        let stream = try s.startRealtime(fileId: cur.id) { _, _ in }
        say("已请求实时流（1A/07 realtime=1），旁听 \(Int(secs)) 秒，对着录音豆说话…")
        while Date().timeIntervalSince(t0) < secs {
            try await Task.sleep(nanoseconds: 2_000_000_000)
            say(String(format: "  %4.0fs  收到 %6.1f KB ≈ %4.1f 秒音频", Date().timeIntervalSince(t0), Double(stream.bytes) / 1024, Double(stream.bytes) / 160 * 0.02))
        }
        guard let t = stream.stop() else { throw LinkError.missing("实时流结果") }
        say("\n旁听结果：\(t.slices) 片，seq \(t.firstSeq.map(String.init) ?? "-") … \(t.lastSeq.map(String.init) ?? "-")，缺 \(t.missingSeqs) 片，文件头 " + t.heads.map { "size=\($0.size) err=\($0.errorCode)" }.joined(separator: "；"))
        if let f = t.firstSeq, let a = t.arrivals.first {
            say(String(format: "  第一片 seq %u ≈ 录音第 %.1f 秒，请求后 %.2f 秒到；首片到达时录音已进行约 %.1f 秒（按文件 id 是开始时刻算）", f, Double(f) * 0.02, a.at.timeIntervalSince(t0), a.at.timeIntervalSince1970 - Double(cur.id)))
        }
        save(t, tag: "-listen")
        // 停止接收后设备还发不发；再发 1A/11:01（停止蓝牙传输）看能不能让它停
        func count(_ label: String, _ n: Double) async throws -> Int {
            final class C: @unchecked Sendable { var n = 0; var other: [String] = [] }
            let c = C()
            link.onPacket = { p in
                if p.type == 0x1A && p.id == 0x08 { c.n += 1 } else { c.other.append(String(format: "%02X/%02X st=%02X %@", p.type, p.id, p.status, p.raw.prefix(24).hex)) }
            }
            try await Task.sleep(nanoseconds: UInt64(n * 1e9))
            let r = link.sync { () -> (Int, [String]) in link.onPacket = nil; return (c.n, c.other) }
            say("\(label)：\(Int(n)) 秒内又收到 1A/08 包 \(r.0) 个" + (r.1.isEmpty ? "" : "；其他帧：" + r.1.joined(separator: " | ")))
            return r.0
        }
        _ = try await count("停止接收后（没发任何命令）", 5)
        if let stops = option("--stops") {
            for cnd in stops.split(separator: ",").map(String.init) {
                say(">>> 发送 \(cnd)")
                try link.send(try parseFrame(cnd))
                try await Task.sleep(nanoseconds: 1_000_000_000)
                _ = try await count("  发 \(cnd) 之后", 5)
            }
        }
        // 1. 用另一个请求顶掉：请求一个最短的旧文件的普通传输
        if let small = files.filter({ $0.durationSeconds > 0 }).min(by: { $0.durationSeconds < $1.durationSeconds }) {
            say(">>> 顶掉：请求旧文件 \(small.id)（\(String(format: "%.1f", small.durationSeconds)) 秒）的普通传输")
            try link.send(Cmd.transferFile(id: small.id, realtime: false))
            _ = try await count("  请求后", 6)
            let n = try await count("  再过", 4)
            say(n == 0 ? "  ✓ 顶掉之后外发停了" : "  ✗ 还在发")
            if n == 0, let i = try await s.deviceInfo(), i.recording == true {
                let t1 = Date()
                let again = try s.startRealtime(fileId: cur.id) { _, _ in }
                try await Task.sleep(nanoseconds: 4_000_000_000)
                if let a = again.stop() { say("  再次旁听 4 秒：\(a.slices) 片，seq \(a.firstSeq.map(String.init) ?? "-") … \(a.lastSeq.map(String.init) ?? "-")，首片在请求后 " + (a.arrivals.first.map { String(format: "%.2f 秒", $0.at.timeIntervalSince(t1)) } ?? "?")) }
            }
        }
        // 2. 关掉通知订阅 3 秒再打开（不断开连接）
        if try await count("关订阅之前", 2) > 0 {
            say(">>> 关通知订阅 3 秒再打开")
            link.setNotify(false)
            try await Task.sleep(nanoseconds: 3_000_000_000)
            link.setNotify(true)
            try await Task.sleep(nanoseconds: 1_000_000_000)
            let n = try await count("  重新订阅后", 4)
            say(n == 0 ? "  ✓ 关一下订阅外发就停了" : "  ✗ 重新订阅后又接着发")
            if let i = try await s.deviceInfo() { say("  录音中=\(i.recording == true ? "是" : "否")") }
        }
        // 3. 断开重连，量耗时
        for round in 1...3 {
            let t1 = Date()
            link.disconnect()
            try await Task.sleep(nanoseconds: 500_000_000)
            do {
                try await connectDevice()
                let tc = Date().timeIntervalSince(t1)
                let i = try await session().deviceInfo()
                say(String(format: "重连 %d：断开到连上 %.2f 秒，到读回状态 %.2f 秒，录音中=%@", round, tc, Date().timeIntervalSince(t1), i?.recording == true ? "是" : "否"))
                _ = try await count("  重连后", 3)
            } catch { say("重连 \(round) 失败：\(error)"); break }
        }
        // 重连后再接进去一次（下一次语音输入要走的全程）
        do {
            let t1 = Date()
            let s2 = session()
            try await s2.handshake()
            let again = try s2.startRealtime(fileId: cur.id) { _, _ in }
            try await Task.sleep(nanoseconds: 4_000_000_000)
            if let a = again.stop() { say("重连后再旁听 4 秒：\(a.slices) 片，seq \(a.firstSeq.map(String.init) ?? "-") … \(a.lastSeq.map(String.init) ?? "-")，缺 \(a.missingSeqs)，握手开始到首片 " + (a.arrivals.first.map { String(format: "%.2f 秒", $0.at.timeIntervalSince(t1)) } ?? "?")) }
            link.disconnect(); try await Task.sleep(nanoseconds: 500_000_000); try await connectDevice()
        } catch { say("重连后再旁听失败：\(error)") }
        let end = try await s.deviceInfo()
        say("结束时 录音中=\(end?.recording.map { $0 ? "是" : "否" } ?? "?")（应该还是「是」；这次没发开始 / 暂停 / 结束）")

    case "delete":
        guard let arg = args.dropFirst().first, let id = UInt32(arg) else { throw LinkError.missing("参数：要删除的录音 id（数字）") }
        let local = localPath.map { URL(fileURLWithPath: $0) }
            ?? appLibrary.appendingPathComponent(String(id)).appendingPathComponent("audio.ogg")
        say("核对本机副本 \(local.path)…")
        let localSeconds = LocalAudio.decodedSeconds(local)
        say("  " + (localSeconds.map { "解码时长 \(fmtDur($0))（\(String(format: "%.2f", $0)) 秒）" } ?? "不存在或无法解码"))
        guard localSeconds != nil else { throw DeleteError.refused(.localAudioMissing) }
        guard confirmed else {
            say("\n没有带 --yes，什么都没发。删除不能恢复；确认要删时再加 --yes。")
            exit(1)
        }
        try await connectDevice()
        say("删除 \(id)…")
        let after = try await session().deleteFile(id: id) { file in
            say("  设备上：\(fmtDate(file.startDate))，\(fmtDur(file.durationSeconds))（\(String(format: "%.2f", file.durationSeconds)) 秒）")
            if let r = DeletePolicy.check(onRecorder: true, downloaded: true, localSeconds: localSeconds,
                                          expectedSeconds: file.durationSeconds, recorderRecording: false, busy: false) {
                throw DeleteError.refused(r)
            }
            say("  核对通过，发送 \(Cmd.deleteFile(id: id).hex)")
        }
        say("已删除 \(id)，回读列表确认：录音豆上还有 \(after.count) 条")

    default:
        print(usage)
    }
    link.disconnect()
    exit(0)
} catch {
    say("\n✗ \(error)")
    link.disconnect()
    exit(1)
}

