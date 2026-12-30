// SPDX-License-Identifier: Apache-2.0

import Foundation
import Observation
import OpenBeanKit
#if os(iOS)
import UIKit
#endif

/// 保持和录音豆的连接：启动时连上，断了自动重连；把设备事件转给听写；
/// 仲裁谁在用连接（听写和同步录音都要独占传输通道，听写优先）。
@MainActor @Observable
final class DeviceController {
    enum State: Equatable {
        case idle, searching, connecting, ready
        case failed(String)
    }

    enum Activity: Equatable {
        case idle, dictating, syncing, virtualMic
    }

    private(set) var state: State = .idle
    private(set) var info: DeviceInfo?
    private(set) var battery: Int?
    private(set) var caseBattery: Int?
    private(set) var isInCase: Bool?
    private(set) var caseCharging: Bool?
    /// 录音豆当前是否在录音（按键 1A/06、18/82 或设备信息 01/01 实时更新）
    private(set) var isRecording = false
    /// 本次录音开始时刻（界面计时器用）
    private(set) var recordingStartedAt: Date?
    /// 当前正在录的文件号
    private(set) var activeRecordingFileId: UInt32?
    /// 固件 03.5x / 03.6x 的绑定密钥认证结果（04.82 为 nil）
    private(set) var authResult: RecorderBinding.AuthResult?
    /// 设备拒绝了文件列表（0xFF / 0xFE）：需要绑定或导入密钥
    var bindingRequired = false
    /// Display name shown in the UI — hides vendor advertising names so the device is always presented calmly as "Bean" / "录音豆".
    static func cleanDisplayName(_ advertised: String?) -> String {
        let trimmed = advertised?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty || trimmed.lowercased().contains("soundcore") {
            return String(localized: "Bean")
        }
        return trimmed
    }

    private(set) var deviceName = DeviceController.cleanDisplayName(nil)
    private(set) var activity: Activity = .idle
    /// 最近一次连接失败的原因（state 为 .failed 时有意义），界面据此说人话
    private(set) var problem: ConnectionProblem?
    /// 听写要用连接时置位，正在进行的同步看到后尽快让出
    private(set) var syncShouldYield = false
    /// 旁听语音输入结束后故意断开、正在重连（让录音豆停止外发实时流，见 RelinkPolicy）。
    /// 这期间界面照旧显示已连接、连接仍算「语音输入占着」（activity == .dictating），同步、刷新列表都不会插进来；
    /// 新的语音输入请求等重连完成（Dictation.waitingForLink）
    private(set) var relinking = false
    /// 故意断开时登记：这个时刻之前收到的一次断开回调是我们自己断的，不当成掉线
    @ObservationIgnored private var intentionalDropUntil: Date?
    @ObservationIgnored private var intentionalDropSeen = false
    #if os(iOS)
    /// 用到才建（建 Link 就会初始化 CoreBluetooth、弹蓝牙权限）。带状态恢复标识：App 被系统结束后，
    /// 录音豆有事件（放回盒子、进入范围）时系统在后台把 App 拉起来
    @ObservationIgnored lazy var link = Link(restoreIdentifier: ConnectPlan.restoreIdentifier)
    #elseif DEMO || DEBUG
    /// 演示版、预览从不连接：用到才建（建 Link 就会初始化 CoreBluetooth、弹蓝牙权限）
    @ObservationIgnored lazy var link = Link()
    #else
    let link = Link()
    #endif
    private(set) var session: D3200Session?
    /// 设备事件（主线程）
    var onEvent: (DeviceEvent) -> Void = { _ in }
    /// 刚连上（每次连上都会调用）
    var onConnected: () -> Void = {}
    /// 轮询发现设备从「正在录音」切换回「未在录音」（补漏 1A/0A 通知丢包）
    var onRecordingEndedViaPoll: () -> Void = {}
    /// 定时空闲巡检或唤醒探测成功后顺手核对设备文件列表
    var onPeriodicIdleCheck: () -> Void = {}
    /// 佩戴外出期间意外断开（防遗忘守卫）
    var onUnexpectedDisconnectWhileWearing: (() -> Void)?
    /// 最近一次连接或失联时间（用于 Find My 雷达页显示）
    private(set) var lastSeenAt: Date?
    private var loop: Task<Void, Never>?
    private var poller: Task<Void, Never>?
    /// 连续读取设备信息失败次数：用于识别睡眠/蓝牙假死（无 didDisconnect 回调）并主动重连
    private var consecutiveInfoFailures = 0
    /// 电量日志：上次写进日志的档位和充电状态，只在变化时再写
    private var loggedLevels: (recorder: Int?, chargingCase: Int?) = (nil, nil)
    private var loggedCharging: (recorder: Bool, chargingCase: Bool)?

    private static let pausedKey = "connectionPaused"
    private static let activeSerialKey = "activeBeanSerial"
    private(set) var connectionPaused: Bool = Flavor.defaults.bool(forKey: "connectionPaused")
    private let lastDeviceFile = AppPaths.support.appendingPathComponent("last-device.txt")
    private let beansFile = AppPaths.support.appendingPathComponent("beans.json")
    private(set) var knownBeans: [KnownBean] = []
    private(set) var activeSerial: String?
    private(set) var activePeripheralID: UUID?
    private(set) var nearbyBeans: [NearbyBean] = []
    private(set) var scanningNearby = false
    @ObservationIgnored private var lastLoggedInfoHex = ""
    @ObservationIgnored private var activeDiscoveredMac: String?
    @ObservationIgnored private var directTimedOutUUID: UUID?
    @ObservationIgnored private var skipNextDirect = false

    init() {
        if let d = try? Data(contentsOf: beansFile),
           let list = try? JSONDecoder().decode([KnownBean].self, from: d) {
            knownBeans = list.sorted { $0.lastSeen > $1.lastSeen }
        }
        if let saved = (try? String(contentsOf: lastDeviceFile, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           let uuid = UUID(uuidString: saved) {
            activePeripheralID = uuid
        }
        if let savedSerial = Flavor.defaults.string(forKey: Self.activeSerialKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !savedSerial.isEmpty,
           let match = knownBean(serial: savedSerial) {
            activeSerial = match.serial
            if knownBeans.count >= 2 || (match.customName?.isEmpty == false) {
                deviceName = match.displayName
            }
        } else if let uuid = activePeripheralID,
                  let match = knownBeans.first(where: { $0.peripheralID == uuid.uuidString }) {
            activeSerial = match.serial
            if knownBeans.count >= 2 || (match.customName?.isEmpty == false) {
                deviceName = match.displayName
            }
        }
    }

    var activeBean: KnownBean? {
        knownBean(serial: info?.serial.isEmpty == false ? info?.serial : activeSerial)
    }

    func knownBean(serial: String?) -> KnownBean? {
        guard let serial = serial?.lowercased(), !serial.isEmpty else { return nil }
        return knownBeans.first { $0.serial == serial }
    }

    /// Short origin badge shown on recordings only when the user has 2+ paired beans.
    func beanBadge(for serial: String?) -> String? {
        guard knownBeans.count >= 2, let serial = serial?.lowercased(), !serial.isEmpty else { return nil }
        return knownBean(serial: serial)?.compactBadge ?? "#\(String(serial.suffix(4)).uppercased())"
    }

    private func saveKnownBeans() {
        do {
            try FileManager.default.createDirectory(at: beansFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            let d = try JSONEncoder().encode(knownBeans)
            try d.write(to: beansFile, options: .atomic)
        } catch {
            Log.write("保存录音豆列表失败：\(error)")
        }
    }

    private func upsertBeanIdentity(_ i: DeviceInfo, peripheralID: UUID?, bleMac: String?, makeActive: Bool) {
        let sn = i.serial.lowercased()
        guard !sn.isEmpty else { return }
        let normalizedMac = bleMac?.trimmingCharacters(in: .whitespacesAndNewlines)
        let macToStore = (normalizedMac?.isEmpty == false) ? normalizedMac : nil
        if let idx = knownBeans.firstIndex(where: { $0.serial == sn }) {
            if let pid = peripheralID { knownBeans[idx].peripheralID = pid.uuidString }
            if let macToStore { knownBeans[idx].bleMac = macToStore }
            if let c = i.deviceColor { knownBeans[idx].colorRaw = c.rawValue }
            if i.totalKB > 0 { knownBeans[idx].totalKB = i.totalKB }
            if !i.firmware.isEmpty { knownBeans[idx].firmware = i.firmware }
            if makeActive { knownBeans[idx].lastSeen = Date() }
        } else {
            knownBeans.append(KnownBean(
                serial: sn,
                peripheralID: peripheralID?.uuidString,
                bleMac: macToStore,
                customName: nil,
                colorRaw: i.deviceColor?.rawValue,
                totalKB: i.totalKB > 0 ? i.totalKB : nil,
                firmware: i.firmware.isEmpty ? nil : i.firmware,
                lastSeen: Date()
            ))
        }
        if makeActive {
            knownBeans.sort { $0.lastSeen > $1.lastSeen }
            activeSerial = sn
            Flavor.defaults.set(sn, forKey: Self.activeSerialKey)
            if let bean = knownBean(serial: sn) {
                if knownBeans.count >= 2 || (bean.customName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false) {
                    deviceName = bean.displayName
                } else {
                    deviceName = Self.cleanDisplayName(nil)
                }
            }
        }
        saveKnownBeans()
    }

    private func registerConnectedBean(_ i: DeviceInfo, peripheralID: UUID?) {
        upsertBeanIdentity(i, peripheralID: peripheralID, bleMac: activeDiscoveredMac, makeActive: true)
    }

    func renameBean(serial: String, to name: String) {
        let sn = serial.lowercased()
        guard let idx = knownBeans.firstIndex(where: { $0.serial == sn }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        knownBeans[idx].customName = trimmed.isEmpty ? nil : trimmed
        if activeSerial == sn {
            let bean = knownBeans[idx]
            deviceName = (knownBeans.count >= 2 || bean.customName != nil) ? bean.displayName : Self.cleanDisplayName(nil)
        }
        saveKnownBeans()
    }

    private func logRawDeviceInfo(_ i: DeviceInfo) {
        guard !i.rawHex.isEmpty, i.rawHex != lastLoggedInfoHex else { return }
        lastLoggedInfoHex = i.rawHex
        Log.write("01/01 raw=\(i.rawHex) connectStatus=\(i.connectStatus) micBat=\(i.micBattery ?? -1) micChg=\(i.rawChargingByte) caseBat=\(i.caseBattery ?? -1) caseChg=\(i.caseCharging ? 1 : 0) sn=\(i.serial) totalKB=\(i.totalKB)")
    }

    func scanNearbyBeans(seconds: Double = 4) async {
        guard !scanningNearby else { return }
        scanningNearby = true
        defer { scanningNearby = false }
        try? await link.waitPoweredOn()
        let found = await link.scan(seconds: seconds, services: nil)
        nearbyBeans = found.filter(\.serviceMatch).map { d in
            let known = knownBeans.first { b in
                b.peripheralID == d.peripheral.identifier.uuidString ||
                (d.mac != nil && b.bleMac?.caseInsensitiveCompare(d.mac!) == .orderedSame)
            }
            return NearbyBean(
                id: d.peripheral.identifier,
                advertisedName: Self.cleanDisplayName(d.name),
                rssi: d.rssi,
                color: d.color,
                mac: d.mac,
                bound: d.bound,
                known: known
            )
        }
    }

    func switchToKnownBean(_ bean: KnownBean) {
        let sn = bean.serial.lowercased()
        Log.write("切换目标录音豆 → \(bean.displayName)（\(sn)）")
        activeSerial = sn
        Flavor.defaults.set(sn, forKey: Self.activeSerialKey)
        deviceName = bean.displayName
        activeDiscoveredMac = bean.bleMac
        directTimedOutUUID = nil
        if let idStr = bean.peripheralID, let uuid = UUID(uuidString: idStr) {
            activePeripheralID = uuid
            try? uuid.uuidString.write(to: lastDeviceFile, atomically: true, encoding: .utf8)
            skipNextDirect = false
        } else {
            activePeripheralID = nil
            try? FileManager.default.removeItem(at: lastDeviceFile)
            skipNextDirect = true
        }
        resetAndReconnectForSwitch()
    }

    func switchToBean(peripheralID: UUID) {
        Log.write("切换目标录音豆 → \(peripheralID.uuidString)")
        try? peripheralID.uuidString.write(to: lastDeviceFile, atomically: true, encoding: .utf8)
        let nearby = nearbyBeans.first { $0.id == peripheralID }
        let matchedKnown = nearby?.known ?? knownBeans.first { b in
            b.peripheralID == peripheralID.uuidString ||
            (nearby?.mac != nil && b.bleMac?.caseInsensitiveCompare(nearby!.mac!) == .orderedSame)
        }
        activePeripheralID = peripheralID
        activeDiscoveredMac = nearby?.mac ?? matchedKnown?.bleMac
        directTimedOutUUID = nil
        skipNextDirect = false
        if let match = matchedKnown {
            activeSerial = match.serial
            Flavor.defaults.set(match.serial, forKey: Self.activeSerialKey)
            deviceName = match.displayName
        } else {
            activeSerial = nil
            Flavor.defaults.removeObject(forKey: Self.activeSerialKey)
            deviceName = nearby?.advertisedName ?? Self.cleanDisplayName(nil)
        }
        resetAndReconnectForSwitch()
    }

    private func resetAndReconnectForSwitch() {
        if connectionPaused {
            connectionPaused = false
            Flavor.defaults.set(false, forKey: Self.pausedKey)
        }
        intentionalDropUntil = Date().addingTimeInterval(3)
        poller?.cancel()
        poller = nil
        loop?.cancel()
        loop = nil
        session = nil
        info = nil
        battery = nil
        caseBattery = nil
        isInCase = nil
        caseCharging = nil
        isRecording = false
        recordingStartedAt = nil
        activeRecordingFileId = nil
        activity = .idle
        problem = nil
        bindingRequired = false
        lastLoggedInfoHex = ""
        #if os(iOS)
        awaitingInfiniteDirect = false
        attempt = 0
        link.cancelConnect()
        #else
        link.dropConnection()
        #endif
        link.disconnect()
        state = .connecting
        loop = Task {
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled, !connectionPaused, !holdReconnect else { return }
            await connectLoop()
        }
    }

    #if DEMO || DEBUG || os(iOS)
    var isReady: Bool { state == .ready && (session != nil || Flavor.isFake || relinking) }
    #else
    /// 故意重连的几秒里也算可用：快捷键、菜单照常能按，语音输入会等连接回来
    var isReady: Bool { state == .ready && (session != nil || relinking) }
    #endif

    func start() {
        link.sync {
            link.onDisconnect = { [weak self] in
                Task { @MainActor in self?.lostConnection() }
            }
            #if os(iOS)
            link.logHandler = { Log.write("BLE：\($0)") }
            #endif
        }
        if connectionPaused {
            state = .idle
            Log.write("蓝牙连接已暂停，跳过自动连接")
            return
        }
        guard loop == nil else { return }
        loop = Task { await connectLoop() }
    }

    /// 暂停蓝牙连接并停止自动重连，方便把录音豆交给另一台设备使用（本地录音库、转写、MCP 等照常可用）
    func pauseConnection() {
        guard !connectionPaused else { return }
        connectionPaused = true
        Flavor.defaults.set(true, forKey: Self.pausedKey)
        Log.write("用户暂停蓝牙连接（可交给其他设备使用）")
        intentionalDropUntil = Date().addingTimeInterval(3)
        poller?.cancel()
        poller = nil
        loop?.cancel()
        loop = nil
        session = nil
        isRecording = false
        recordingStartedAt = nil
        activeRecordingFileId = nil
        activity = .idle
        problem = nil
        state = .idle
        #if os(iOS)
        link.cancelConnect()
        #endif
        link.disconnect()
    }

    /// 恢复蓝牙连接与自动重连
    func resumeConnection() {
        guard connectionPaused else { return }
        connectionPaused = false
        Flavor.defaults.set(false, forKey: Self.pausedKey)
        Log.write("用户恢复蓝牙连接")
        link.sync {
            link.onDisconnect = { [weak self] in
                Task { @MainActor in self?.lostConnection() }
            }
            #if os(iOS)
            link.logHandler = { Log.write("BLE：\($0)") }
            #endif
        }
        problem = nil
        state = .searching
        loop?.cancel()
        loop = Task { await connectLoop() }
    }

    /// 主动重新搜索并连接（清掉可能卡死的挂起连接，从第 0 次前台策略重新开始）
    func reconnectNow() {
        guard !connectionPaused, !holdReconnect, !isReady else { return }
        Log.write("主动重新搜索并连接录音豆")
        #if os(iOS)
        if attempt > 0 || directTimedOutUUID != nil {
            skipNextDirect = true
        }
        #endif
        loop?.cancel()
        loop = nil
        #if os(iOS)
        awaitingInfiniteDirect = false
        attempt = 0
        link.cancelConnect()
        #else
        link.dropConnection()
        #endif
        problem = nil
        state = .searching
        loop = Task {
            // 给 CoreBluetooth 一点时间处理 cancelPeripheralConnection，避免残留 .connecting 状态
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled, !connectionPaused, !holdReconnect else { return }
            await connectLoop()
        }
    }

    /// 忘掉这台设备：下次重新扫描
    func forget() {
        #if DEMO || DEBUG || os(iOS)
        if Flavor.isFake { return }
        #endif
        activeSerial = nil
        Flavor.defaults.removeObject(forKey: Self.activeSerialKey)
        activeDiscoveredMac = nil
        directTimedOutUUID = nil
        skipNextDirect = false
        try? FileManager.default.removeItem(at: lastDeviceFile)
        #if os(iOS)
        // iOS 的直连可以不超时：先叫停挂着的那个，连接循环接着就会改为扫描
        link.cancelConnect()
        #endif
        link.disconnect()
    }

    private func lostConnection() {
        if connectionPaused {
            session = nil
            isRecording = false
            recordingStartedAt = nil
            activeRecordingFileId = nil
            activity = .idle
            state = .idle
            loop?.cancel()
            loop = nil
            return
        }
        if let until = intentionalDropUntil, Date() < until {
            // 旁听结束后我们自己断的：不算掉线，重连由 relinkToStopStream 自己做
            intentionalDropUntil = nil
            intentionalDropSeen = true
            Log.write("连接已断开（故意的，旁听结束后让录音豆停止外发）")
            return
        }
        if relinking {
            // 故意重连的过程中又断了：由 relinkToStopStream 的重试接着处理
            Log.write("旁听后重连时连接断开")
            session = nil
            return
        }
        Log.write(holdReconnect ? "连接断开（Wi‑Fi 传输中，先不重连）" : "连接断开，准备重连")
        let hadSession = (session != nil)
        let wasOutOfCase = (isInCase == false) && ((battery ?? 0) < 100 || isRecording)
        if hadSession {
            lastSeenAt = Date()
            Log.write("battery event=disconnect recorder=\(Self.field(battery))")
        }
        session = nil
        isRecording = false
        recordingStartedAt = nil
        activeRecordingFileId = nil
        state = .searching
        activity = .idle
        loop?.cancel()
        if holdReconnect { loop = nil; return }
        if hadSession && wasOutOfCase && !relinking {
            onUnexpectedDisconnectWhileWearing?()
        }
        loop = Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            await connectLoop()
        }
    }

    /// Wi‑Fi 传输期间先不重连蓝牙（iOS）：录音豆开热点后蓝牙会断，这时连回去会重新握手、换会话密钥，
    /// 真机上看到的结果是热点加入不了。传输收尾后调 `resumeReconnect()`。Mac 不用这个开关。
    private(set) var holdReconnect = false

    func pauseReconnect() {
        holdReconnect = true
    }

    func resumeReconnect() {
        guard holdReconnect else { return }
        holdReconnect = false
        guard !connectionPaused, session == nil, loop == nil else { return }
        Log.write("Wi‑Fi 传输结束，重连蓝牙")
        loop = Task { await connectLoop() }
    }

    private func connectLoop() async {
        var delay: UInt64 = 2
        #if os(iOS)
        attempt = 0
        #endif
        while !Task.isCancelled {
            do {
                // 蓝牙状态偶尔迟迟不回报，也要一直重试，不能放弃
                try await link.waitPoweredOn()
                try await connectOnce()
                Log.write("已连接录音豆")
                return
            } catch {
                state = .failed("\(error)")
                problem = ConnectionProblem(error)
                Log.write("连接失败（\(delay) 秒后重试）：\(error)")
                #if os(iOS)
                attempt += 1
                #endif
                try? await Task.sleep(nanoseconds: delay * 1_000_000_000)
                delay = min(delay * 2, 30)
            }
        }
    }

    /// 连接和握手的每一步：iOS 版写进日志（「设置 → 日志」），第一次真机验证靠它看卡在哪一步；Mac 版不写
    private func step(_ s: @autoclosure () -> String) {
        #if os(iOS)
        Log.write("连接：\(s())")
        #endif
    }

    private func connectAndVerifyFromScan(matches: [Discovered], savedUUID: UUID?, quiet: Bool) async throws -> (D3200Session, DeviceInfo) {
        let targetBean: KnownBean? = knownBean(serial: activeSerial)
            ?? savedUUID.flatMap { id in knownBeans.first { $0.peripheralID == id.uuidString } }

        // Build prioritized candidates: exact UUID → exact bleMac → remaining (RSSI desc, excluding other known beans' bleMac)
        var ordered: [Discovered] = []
        var seenIDs = Set<UUID>()
        func appendUnique(_ d: Discovered) {
            if seenIDs.insert(d.peripheral.identifier).inserted { ordered.append(d) }
        }
        if let savedUUID, let exact = matches.first(where: { $0.peripheral.identifier == savedUUID }) {
            appendUnique(exact)
        }
        if let targetMac = targetBean?.bleMac, !targetMac.isEmpty {
            for d in matches where d.mac?.caseInsensitiveCompare(targetMac) == .orderedSame {
                appendUnique(d)
            }
        }
        let otherKnownMacs: Set<String> = Set(
            knownBeans.compactMap { b -> String? in
                guard let targetBean, b.serial != targetBean.serial else { return nil }
                return b.bleMac?.lowercased()
            }
        )
        for d in matches {
            if targetBean != nil && knownBeans.count >= 2,
               let mac = d.mac?.lowercased(),
               otherKnownMacs.contains(mac) {
                continue
            }
            appendUnique(d)
        }

        if targetBean == nil || knownBeans.count <= 1 {
            guard let d = ordered.first else {
                throw LinkError.missing(String(localized: "recorder. Take it out of the case or press the case button to wake it."))
            }
            if !quiet { state = .connecting }
            activePeripheralID = d.peripheral.identifier
            activeDiscoveredMac = d.mac
            step("连接 \(d.name)（\(d.peripheral.identifier.uuidString)，mac=\(d.mac ?? "?")）")
            try await link.connect(d.peripheral)
            step("GATT 连上，通知已打开")
            if !d.name.isEmpty { deviceName = Self.cleanDisplayName(d.name) }
            try? d.peripheral.identifier.uuidString.write(to: lastDeviceFile, atomically: true, encoding: .utf8)
            directTimedOutUUID = nil
            let s = D3200Session(link: link)
            step("读设备信息")
            guard let i = try await s.deviceInfo() else {
                link.dropConnection()
                throw LinkError.missing(String(localized: "recorder. Take it out of the case or press the case button to wake it."))
            }
            return (s, i)
        }

        guard let target = targetBean else {
            throw LinkError.missing(String(localized: "your selected bean. Use Switch bean if you want to connect to another nearby recorder."))
        }
        let targetSerial = target.serial.lowercased()
        for d in ordered {
            if !quiet { state = .connecting }
            activePeripheralID = d.peripheral.identifier
            activeDiscoveredMac = d.mac
            step("连接 \(d.name)（\(d.peripheral.identifier.uuidString)，mac=\(d.mac ?? "?")）")
            do {
                try await link.connect(d.peripheral)
            } catch {
                step("连接候选失败（\(d.peripheral.identifier.uuidString)）：\(error)")
                link.dropConnection()
                continue
            }
            let s = D3200Session(link: link)
            let readInfo: DeviceInfo?
            do {
                readInfo = try await s.deviceInfo()
            } catch {
                step("读取候选设备信息失败（\(d.peripheral.identifier.uuidString)）：\(error)")
                link.dropConnection()
                continue
            }
            guard let i = readInfo else {
                link.dropConnection()
                continue
            }
            if i.serial.lowercased() == targetSerial {
                step("GATT 连上，已确认目标录音豆（\(i.serial)）")
                try? d.peripheral.identifier.uuidString.write(to: lastDeviceFile, atomically: true, encoding: .utf8)
                directTimedOutUUID = nil
                return (s, i)
            }
            upsertBeanIdentity(i, peripheralID: d.peripheral.identifier, bleMac: d.mac, makeActive: false)
            step("探测到另一颗录音豆（\(i.serial)），已更新地址并继续寻找目标（\(target.serial)）")
            link.dropConnection()
        }
        throw LinkError.missing(String(localized: "your selected bean. Use Switch bean if you want to connect to another nearby recorder."))
    }

    #if os(iOS)
    /// 这一轮连接循环里第几次尝试（决定 iOS 的直连限不限时，见 ConnectPlan）
    @ObservationIgnored private var attempt = 0
    /// 当前正在跑后台无限期直连（timeout == nil）：App 切回前台时应打断并改为前台直连+扫描
    @ObservationIgnored private var awaitingInfiniteDirect = false

    /// App 回到前台时调用：如果冷启动或后台阶段挂着无限期直连且仍未连上，立刻切回前台限时直连（超时自动降级全扫描）
    func upgradeToForegroundConnectIfWaiting() {
        guard awaitingInfiniteDirect, !isReady, !connectionPaused, !holdReconnect else { return }
        Log.write("回到前台：打断后台无限期直连，改为前台直连与扫描")
        reconnectNow()
    }

    /// iOS 版的连接：按 ConnectPlan 来。认识的设备挂一个（后台、或前台第一次之后）不超时的 connect，辅助扫描只扫录音豆的服务；
    /// 系统恢复时交还的设备优先。若通过扫描并校验序列号连上，返回 `(D3200Session, DeviceInfo)` 避免重复读 01/01。
    private func connectOnceIOS(quiet: Bool) async throws -> (D3200Session, DeviceInfo)? {
        let background = UIApplication.shared.applicationState == .background
        let restored = link.takeRestored().first
        let saved = (try? String(contentsOf: lastDeviceFile, encoding: .utf8))
            .flatMap { UUID(uuidString: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        let bypassDeadDirect = (saved != nil && restored == nil && (saved == directTimedOutUUID || skipNextDirect))
        if bypassDeadDirect { skipNextDirect = false }
        var target = bypassDeadDirect ? nil : (restored ?? saved.flatMap { link.retrieve($0) })
        let plan = ConnectPlan.iOS(knownDevice: target != nil, background: background, attempt: attempt)
        step("开始（上次的设备：\(saved?.uuidString ?? "无")\(restored != nil ? "，系统恢复了 \(restored!.identifier.uuidString) 状态 \(restored!.state.rawValue)" : "")，"
             + "\(background ? "后台" : "前台")，第 \(attempt + 1) 次\(bypassDeadDirect ? "，跳过失效直连直接扫描" : "")）：\(plan)")
        if case let .direct(timeout, scanAssist, fallbackScan) = plan, let p = target {
            if !quiet { state = timeout == nil ? .searching : .connecting }
            activePeripheralID = p.identifier
            activeDiscoveredMac = nil
            let t0 = Date()
            awaitingInfiniteDirect = (timeout == nil)
            defer { awaitingInfiniteDirect = false }
            do {
                try await link.connect(p, timeout: timeout, scanAssist: scanAssist, scanServices: background ? [UUIDs.service] : nil)
                directTimedOutUUID = nil
                skipNextDirect = false
                Log.write(String(format: "直连成功，用了 %.1f 秒", Date().timeIntervalSince(t0)))
            } catch {
                guard fallbackScan else { throw error }
                directTimedOutUUID = saved
                Log.write("直连失败：\(error)，改为扫描")
                target = nil
            }
        } else {
            target = nil
        }
        if target == nil {
            let seconds: Double, servicesOnly: Bool
            if case let .scan(s, only) = plan { seconds = s; servicesOnly = only } else { seconds = 6; servicesOnly = background }
            step("扫描 \(Int(seconds)) 秒\(servicesOnly ? "（只扫录音豆的服务）" : "")")
            let found = await link.scan(seconds: seconds, services: servicesOnly ? [UUIDs.service] : nil)
            let matches = found.filter(\.serviceMatch)
            step("扫描到 \(found.count) 个：" + found.map { "\($0.name.isEmpty ? "?" : $0.name) rssi=\($0.rssi) mac=\($0.mac ?? "?") 服务\($0.serviceMatch ? "匹配" : "不匹配")\($0.bound.map { $0 ? " 已绑定" : " 未绑定" } ?? "")" }.joined(separator: "；"))
            return try await connectAndVerifyFromScan(matches: matches, savedUUID: saved, quiet: quiet)
        }
        return nil
    }
    #endif

    /// `quiet`：故意重连时不改 state（界面不闪「正在搜索」）、不调用 onConnected（重连完再调用）
    private func connectOnce(quiet: Bool = false) async throws {
        var preloaded: (D3200Session, DeviceInfo)?
        #if os(iOS)
        if !quiet { state = .searching }
        preloaded = try await connectOnceIOS(quiet: quiet)
        #else
        if !quiet { state = .searching }
        step("开始（上次的设备：\((try? String(contentsOf: lastDeviceFile, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "无")）")
        let savedMac = (try? String(contentsOf: lastDeviceFile, encoding: .utf8))
            .flatMap { UUID(uuidString: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        var target = savedMac.flatMap { link.retrieve($0) }
        if let p = target {
            if !quiet { state = .connecting }
            activePeripheralID = p.identifier
            activeDiscoveredMac = nil
            Log.write("按上次的设备直连")
            let t0 = Date()
            do {
                try await link.connect(p, timeout: 8, scanAssist: true)
                Log.write(String(format: "直连成功，用了 %.1f 秒", Date().timeIntervalSince(t0)))
            } catch {
                Log.write("直连失败：\(error)，改为扫描")
                target = nil
            }
        }
        if target == nil {
            step("扫描 6 秒")
            let found = await link.scan(seconds: 6)
            let matches = found.filter(\.serviceMatch)
            step("扫描到 \(found.count) 个：" + found.map { "\($0.name.isEmpty ? "?" : $0.name) rssi=\($0.rssi) mac=\($0.mac ?? "?") 服务\($0.serviceMatch ? "匹配" : "不匹配")\($0.bound.map { $0 ? " 已绑定" : " 未绑定" } ?? "")" }.joined(separator: "；"))
            preloaded = try await connectAndVerifyFromScan(matches: matches, savedUUID: savedMac, quiet: quiet)
        }
        #endif
        let s: D3200Session
        if let (existingSession, existingInfo) = preloaded {
            s = existingSession
            info = existingInfo
        } else {
            s = D3200Session(link: link)
            step("读设备信息")
            info = try await s.deviceInfo()
        }
        consecutiveInfoFailures = 0
        step(info.map { "设备信息：固件 \($0.firmware) 电量 \(Self.field($0.micBattery)) 在录音 \(Self.field($0.recording))" } ?? "设备信息：没读到")
        applyInfo(info)
        if let i = info {
            logRawDeviceInfo(i)
            registerConnectedBean(i, peripheralID: activePeripheralID)
            loggedLevels = (i.micBattery, i.caseBattery)
            loggedCharging = (i.micCharging, i.caseCharging)
            Log.write("battery event=connect recorder=\(Self.field(i.micBattery)) case=\(Self.field(i.caseBattery)) "
                      + "charging=\(Self.field(i.micCharging)) caseCharging=\(Self.field(i.caseCharging))"
                      + (quiet ? " intentional=1" : ""))
        }
        step("握手")
        #if os(iOS)
        // 系统在后台连上、交还的连接，MTU 可能还是默认的（写入上限 20 字节）。真机上这样的连接握手每次都报
        // 「ECDH 共享密钥对不上」（2026-11-17：连续 5 小时，上限 20；上限 509 的那次一次就成）。
        // 先等一会儿协商；握手还是不成就放掉这条连接，下一次重试从头连，而不是在同一条连接上一直试
        let limit = await link.waitForWriteLimit()
        do {
            try await s.handshake()
        } catch {
            Log.write("握手没成功（写入上限 \(limit.map(String.init) ?? "?") 字节）：放掉这条连接，下次从头连")
            link.dropConnection()
            throw error
        }
        #else
        try await s.handshake()
        #endif
        authResult = s.authResult
        if let r = s.authResult {
            Log.write("绑定密钥认证 0B/8B：\(r)")
            bindingRequired = (r == .rejected || r == .noKeyOnDevice)
        } else {
            bindingRequired = false
        }
        step("握手完成，校时")
        try? await s.syncTime()
        step("就绪")
        s.observeEvents { [weak self] e in
            Task { @MainActor in self?.handle(e) }
        }
        session = s
        state = .ready
        startPolling()
        if !quiet { onConnected() }
    }

    // MARK: 旁听之后断开重连

    /// 旁听结束：断开蓝牙让录音豆停止外发实时流，马上重连（不发任何录音命令）。重试几次（每次直连，失败就扫描），
    /// 都不行就交给常规重连循环。全程 activity 保持 .dictating，结束时放回 .idle。
    /// 重连时 connectOnce 会重新读设备信息（还在不在录、电量）、握手、校时。返回重连成功没有
    @discardableResult
    func relinkToStopStream() async -> Bool {
        guard RelinkPolicy.shouldRelink(requestedStream: true, connected: session != nil && link.isConnected) else {
            Log.write("旁听结束：连接已经断了，不用再断开")
            endDictation()
            return false
        }
        let t0 = Date()
        relinking = true
        activity = .dictating
        defer { relinking = false }
        poller?.cancel()
        loop?.cancel()
        Log.write("battery event=disconnect intentional=1 reason=listen-in recorder=\(Self.field(battery))")
        intentionalDropSeen = false
        intentionalDropUntil = Date().addingTimeInterval(RelinkPolicy.disconnectWait + 7)
        session = nil
        link.disconnect()
        // 等断开回调（在 lostConnection 里被认成故意的）；等不到也往下走
        while !intentionalDropSeen, Date().timeIntervalSince(t0) < RelinkPolicy.disconnectWait {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        if !intentionalDropSeen { Log.write("故意断开后 \(Int(RelinkPolicy.disconnectWait)) 秒没等到断开回调，照样重连") }
        var failures = 0
        while true {
            do {
                try await link.waitPoweredOn()
                try await connectOnce(quiet: true)
                Log.write(String(format: "旁听后重连成功，用了 %.1f 秒（第 %d 次）；录音中=%@ 电量=%@",
                                 Date().timeIntervalSince(t0), failures + 1, Self.field(info?.recording), Self.field(battery)))
                break
            } catch {
                failures += 1
                switch RelinkPolicy.next(afterFailures: failures) {
                case let .retry(after):
                    Log.write("旁听后重连失败（第 \(failures) 次）：\(error)，\(after) 秒后再试")
                    try? await Task.sleep(nanoseconds: UInt64(after * 1_000_000_000))
                case .handOver:
                    Log.write("旁听后重连失败 \(failures) 次：\(error)，交给常规重连")
                    intentionalDropUntil = nil
                    session = nil
                    state = .searching
                    activity = .idle
                    syncShouldYield = false
                    relinking = false
                    loop = Task { await connectLoop() }
                    return false
                }
            }
        }
        intentionalDropUntil = nil
        activity = .idle
        syncShouldYield = false
        relinking = false
        // 常规连上时做的事（刷新设备文件列表 → 自动同步自己判断要不要下载；录音豆还在录就不下）。
        // 有语音输入在等连接时先不刷：让它先用连接
        if !dictationWaiting { onConnected() }
        return true
    }

    /// 有语音输入请求在等重连（Dictation 设置）
    @ObservationIgnored var dictationWaiting = false

    /// 等故意重连结束；返回连接能不能用。没在重连时立刻返回
    func waitForLink(timeout: Double = RelinkPolicy.waitForLink) async -> Bool {
        let t0 = Date()
        while relinking, Date().timeIntervalSince(t0) < timeout {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return !relinking && session != nil && state == .ready
    }

    /// 设备上最新的录音文件号：录音开始事件（1A/06）和读到的文件列表都会更新。旁听时放进实时请求（设备不看它，见 PROTOCOL §11）
    var newestFileId: UInt32?

    private func applyInfo(_ i: DeviceInfo?) {
        guard let i else { return }
        lastSeenAt = Date()
        battery = i.micBattery
        caseBattery = i.caseBattery
        isInCase = i.micCharging
        caseCharging = i.caseCharging
        if let rec = i.recording {
            if rec && !isRecording {
                recordingStartedAt = Date()
            } else if !rec {
                recordingStartedAt = nil
                activeRecordingFileId = nil
            }
            isRecording = rec
        }
    }

    private func handle(_ e: DeviceEvent) {
        lastSeenAt = Date()
        switch e {
        case let .recordingStarted(id):
            newestFileId = max(newestFileId ?? 0, id)
            isRecording = true
            activeRecordingFileId = id
            recordingStartedAt = Date()
            isInCase = false
            info?.recording = true
            info?.micCharging = false
        case .recordingStopped:
            isRecording = false
            recordingStartedAt = nil
            activeRecordingFileId = nil
            info?.recording = false
        case let .battery(r, c):
            battery = r
            if let c { caseBattery = c; info?.caseBattery = c }
            if let r { info?.micBattery = r }
            noteLevels(recorder: r, chargingCase: c)
        case let .charging(r, c):
            isInCase = r
            caseCharging = c
            info?.micCharging = r
            info?.caseCharging = c
            if r {
                isRecording = false
                recordingStartedAt = nil
                activeRecordingFileId = nil
                info?.recording = false
            }
            noteCharging(recorder: r, chargingCase: c)
        }
        onEvent(e)
    }

    private func startPolling() {
        poller?.cancel()
        poller = Task {
            var minutes = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                if activity == .idle {
                    let ok = await refreshInfo(reconnectAfterFailures: 2)
                    if !ok { continue }
                }
                minutes += 1
                // 每 5 分钟在空闲且未录音时静默核对一次设备文件列表，防止离线录音或停录通知丢包导致漏同步
                if minutes % 5 == 0, isReady, activity == .idle, !isRecording, !holdReconnect {
                    onPeriodicIdleCheck()
                }
                // 每 10 分钟写一行心跳：仅在近期探测成功时记录，避免蓝牙假死期间写入过期缓存电量
                if minutes % 10 == 0, isReady, consecutiveInfoFailures == 0 {
                    Log.write("battery event=tick recorder=\(Self.field(battery)) case=\(Self.field(loggedLevels.chargingCase)) "
                              + "charging=\(Self.field(loggedCharging?.recorder)) caseCharging=\(Self.field(loggedCharging?.chargingCase))")
                }
            }
        }
    }

    @discardableResult
    func refreshInfo(reconnectAfterFailures threshold: Int = 2) async -> Bool {
        guard let s = session, activity == .idle else { return false }
        do {
            if let i = try await s.deviceInfo() {
                consecutiveInfoFailures = 0
                let wasRecording = isRecording
                info = i
                logRawDeviceInfo(i)
                registerConnectedBean(i, peripheralID: activePeripheralID)
                applyInfo(i)
                if let rec = i.recording, wasRecording && !rec {
                    Log.write("轮询发现录音已结束，触发文件列表刷新")
                    onRecordingEndedViaPoll()
                }
                noteLevels(recorder: i.micBattery, chargingCase: i.caseBattery)
                noteCharging(recorder: i.micCharging, chargingCase: i.caseCharging)
                return true
            }
            return false
        } catch {
            consecutiveInfoFailures += 1
            Log.write("读取设备信息失败（第 \(consecutiveInfoFailures) 次）：\(error)")
            let isDisconnected: Bool = {
                if case LinkError.disconnected = error { return true }
                return !link.isConnected
            }()
            if isDisconnected || consecutiveInfoFailures >= max(threshold, 1) {
                forceReconnect(reason: isDisconnected ? "底层蓝牙已断开" : "连续 \(consecutiveInfoFailures) 次轮询超时（疑似蓝牙假死）")
            }
            return false
        }
    }

    /// 系统唤醒后主动探测蓝牙链路健康度：通则顺手核对新录音，假死或已断则立即重连
    func probeAfterWake() async {
        #if DEMO || DEBUG || os(iOS)
        if Flavor.isFake { return }
        #endif
        guard !relinking, !holdReconnect else { return }
        if state == .ready, session != nil {
            guard activity == .idle else { return }
            let ok = await refreshInfo(reconnectAfterFailures: 1)
            if ok && !isRecording {
                onPeriodicIdleCheck()
            }
        } else if state != .connecting && state != .searching {
            Log.write("系统唤醒后设备未连接，立即触发重连")
            loop?.cancel()
            loop = Task { await connectLoop() }
        }
    }

    /// 主动断开疑似假死的蓝牙连接并重启连接循环
    func forceReconnect(reason: String) {
        #if DEMO || DEBUG || os(iOS)
        if Flavor.isFake { return }
        #endif
        guard !relinking, !holdReconnect else { return }
        Log.write("主动断开重连（\(reason)）")
        poller?.cancel()
        loop?.cancel()
        session = nil
        isRecording = false
        recordingStartedAt = nil
        activeRecordingFileId = nil
        state = .searching
        activity = .idle
        consecutiveInfoFailures = 0
        intentionalDropUntil = Date().addingTimeInterval(4)
        link.disconnect()
        loop = Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            await connectLoop()
        }
    }

    // MARK: 电量日志

    /// 日志里的取值：未知写 ?，开关写 1/0
    static func field(_ v: Int?) -> String { v.map(String.init) ?? "?" }
    static func field(_ v: Bool?) -> String { v.map { $0 ? "1" : "0" } ?? "?" }

    /// 录音豆或盒子的电量档位变了才写；某一项没报（nil）就沿用上次的值
    private func noteLevels(recorder: Int?, chargingCase: Int?) {
        let r = recorder ?? loggedLevels.recorder, c = chargingCase ?? loggedLevels.chargingCase
        guard r != loggedLevels.recorder || c != loggedLevels.chargingCase else { return }
        loggedLevels = (r, c)
        Log.write("battery event=level recorder=\(Self.field(r)) case=\(Self.field(c))")
    }

    /// 充电标志变了才写：charging=1 表示录音豆放进了充电盒，caseCharging=1 表示盒子接着电源
    private func noteCharging(recorder: Bool, chargingCase: Bool) {
        if let l = loggedCharging, l.recorder == recorder, l.chargingCase == chargingCase { return }
        loggedCharging = (recorder, chargingCase)
        Log.write("battery event=charging charging=\(Self.field(recorder)) caseCharging=\(Self.field(chargingCase)) "
                  + "recorder=\(Self.field(battery))")
    }

    #if DEMO || DEBUG || os(iOS)
    /// 演示版、预览：直接摆出一种连接状态
    func demoApply(state: State, info: DeviceInfo?, activity: Activity, problem: ConnectionProblem? = nil,
                   bindingRequired: Bool = false, recordingAge: TimeInterval? = nil) {
        self.state = state
        self.problem = problem
        self.info = info
        self.bindingRequired = bindingRequired
        applyInfo(info)
        if let age = recordingAge, info?.recording == true {
            recordingStartedAt = Date().addingTimeInterval(-age)
        }
        self.activity = activity
    }
    #endif

    // MARK: 固件 03.5x / 03.6x 绑定与认证

    /// 在当前连接上发起绑定（0B/87 → 等待用户按充电盒按键 → 0B/88），保存密钥并立刻认证
    func bindRecorder(overwrite: Bool = false) async throws -> BindingCredentials {
        guard let s = session else { throw LinkError.disconnected }
        let creds = try await s.bind()
        try creds.save(overwrite: overwrite)
        let res = await s.authenticateIfConfigured(credentials: creds)
        authResult = res
        bindingRequired = (res != .ok)
        Log.write("已绑定录音豆并保存密钥，认证结果：\(res.map(\.description) ?? "无")")
        if res == .ok { onConnected() }
        return creds
    }

    /// 用已导入的绑定密钥在当前连接上重新认证
    func reauthenticate(credentials: BindingCredentials? = BindingCredentials.load()) async -> RecorderBinding.AuthResult? {
        guard let s = session else { return nil }
        let res = await s.authenticateIfConfigured(credentials: credentials)
        authResult = res
        bindingRequired = (res == .rejected || res == .noKeyOnDevice)
        if res == .ok { onConnected() }
        return res
    }

    // MARK: 连接仲裁

    /// 听写开始：同步要让出连接
    func beginDictation() async {
        if activity == .syncing {
            syncShouldYield = true
            Log.write("听写开始，暂停同步")
            for _ in 0..<40 where activity == .syncing { try? await Task.sleep(nanoseconds: 100_000_000) }
        }
        activity = .dictating
    }

    func endDictation() {
        activity = .idle
        syncShouldYield = false
    }

    /// 虚拟麦克风开始：同步要让出连接，正在听写时返回 false
    func claimVirtualMic() async -> Bool {
        if activity == .dictating { return false }
        if activity == .syncing {
            syncShouldYield = true
            Log.write("虚拟麦克风启动，暂停同步")
            for _ in 0..<40 where activity == .syncing { try? await Task.sleep(nanoseconds: 100_000_000) }
        }
        guard activity == .idle || activity == .virtualMic else { return false }
        activity = .virtualMic
        return true
    }

    func releaseVirtualMic() {
        if activity == .virtualMic {
            activity = .idle
            syncShouldYield = false
        }
    }

    /// 同步开始；正在听写时返回 false
    func beginSync() -> Bool {
        guard isReady, activity == .idle else { return false }
        activity = .syncing
        syncShouldYield = false
        return true
    }

    func endSync() {
        if activity == .syncing { activity = .idle }
    }

    func startRecording() async {
        #if DEMO || DEBUG || os(iOS)
        if Flavor.isFake {
            isRecording = true
            recordingStartedAt = Date()
            isInCase = false
            info?.recording = true
            info?.micCharging = false
            return
        }
        #endif
        do {
            try await session?.startRecording()
            isRecording = true
            recordingStartedAt = Date()
            isInCase = false
            info?.recording = true
        } catch {
            Log.write("开始录音失败：\(error)")
        }
    }

    /// 设备页「停止录音」：先暂停再结束（真机测过的顺序），录音豆收尾成一个独立文件，下次开始不会续写
    func stopRecording() async {
        #if DEMO || DEBUG || os(iOS)
        if Flavor.isFake {
            isRecording = false
            recordingStartedAt = nil
            activeRecordingFileId = nil
            info?.recording = false
            return
        }
        #endif
        guard let s = session else { return }
        do { try await s.pauseRecording() } catch { Log.write("暂停录音失败：\(error)"); return }
        do {
            let id = try await s.stopRecording()
            isRecording = false
            recordingStartedAt = nil
            activeRecordingFileId = nil
            info?.recording = false
            Log.write("已结束录音" + (id.map { "（1A/0A file=\($0)）" } ?? "（没等到 1A/0A）"))
        } catch {
            Log.write("结束录音失败：\(error)")
        }
    }
}

/// 连接失败的原因，给人看的说法和下一步。只是把 Link 抛出的错误归类，不影响连接流程；原始错误照旧写日志
enum ConnectionProblem: Equatable {
    case bluetoothOff, noPermission, notFound, lost, other

    init(_ error: Error) {
        switch error as? LinkError {
        // 这两句是 Link.stateName 的开头
        case let .bluetooth(s)?: self = s.hasPrefix("没有蓝牙权限") ? .noPermission : s.hasPrefix("蓝牙已关闭") ? .bluetoothOff : .other
        // 「GATT 服务」「写特征」是连上了但不像录音豆
        case let .missing(s)?: self = s.hasPrefix("GATT") || s.hasPrefix("写特征") ? .other : .notFound
        case .timeout?, .disconnected?: self = .lost
        case nil: self = .other
        }
    }

    var title: String {
        switch self {
        case .bluetoothOff: return String(localized: "Bluetooth is off")
        case .noPermission: return String(localized: "OpenBean isn't allowed to use Bluetooth")
        case .notFound: return String(localized: "Can't find your recorder")
        case .lost: return String(localized: "The connection dropped")
        case .other: return String(localized: "Couldn't connect to the recorder")
        }
    }

    var advice: String {
        #if os(iOS)
        switch self {
        case .bluetoothOff: return String(localized: "Turn on Bluetooth in Control Center or Settings. OpenBean connects as soon as it's on.")
        case .noPermission: return String(localized: "Allow Bluetooth for OpenBean in Settings → OpenBean.")
        case .notFound: return String(localized: "Take the recorder out of its case, or press the button on the case to wake it. OpenBean keeps looking.")
        case .lost: return String(localized: "Keep the recorder near this iPhone. OpenBean reconnects by itself, also in the background.")
        case .other: return String(localized: "OpenBean keeps trying. If it doesn't connect in a minute, put the recorder back in its case and take it out again.")
        }
        #else
        switch self {
        case .bluetoothOff: return String(localized: "Turn on Bluetooth in Control Center or System Settings. OpenBean connects as soon as it's on.")
        case .noPermission: return String(localized: "Turn on OpenBean in System Settings → Privacy & Security → Bluetooth.")
        case .notFound: return String(localized: "Take the recorder out of its case, or press the button on the case to wake it. OpenBean keeps looking.")
        case .lost: return String(localized: "Keep the recorder near this Mac. OpenBean reconnects by itself.")
        case .other: return String(localized: "OpenBean keeps trying. If it doesn't connect in a minute, put the recorder back in its case and take it out again.")
        }
        #endif
    }

    var symbol: String {
        switch self {
        case .bluetoothOff, .noPermission: return "antenna.radiowaves.left.and.right.slash"
        case .notFound: return "magnifyingglass"
        case .lost, .other: return "exclamationmark.triangle"
        }
    }

    /// 能帮上忙的系统设置页
    var settings: (label: String, url: URL)? {
        #if os(iOS)
        // iOS 只能打开本 App 的设置页（蓝牙权限在那里）；蓝牙总开关在控制中心，没有能直接打开的地址
        switch self {
        case .noPermission: return (String(localized: "Open Settings"), URL(string: UIApplication.openSettingsURLString)!)
        default: return nil
        }
        #else
        switch self {
        case .bluetoothOff:
            return (String(localized: "Open Bluetooth Settings"), URL(string: "x-apple.systempreferences:com.apple.Bluetooth-Settings.extension")!)
        case .noPermission:
            return (String(localized: "Open Privacy Settings"), URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth")!)
        default: return nil
        }
        #endif
    }
}
