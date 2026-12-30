// SPDX-License-Identifier: Apache-2.0

import OpenBeanKit
import OpenBeanLibrary
import OpenBeanVoice
import SwiftUI

/// iOS 版的总装：和 Mac 版的 AppModel 一样把共用的存储接起来（App/Shared），只是没有语音输入、HUD、快捷键、MCP、自动更新。
/// 演示数据：启动参数 -demo 或环境变量 OPENBEAN_DEMO=1（见 Flavor），不碰蓝牙、不调用大模型
@MainActor
final class MobileModel {
    static var shared = MobileModel()
    /// 演示数据要在建任何存储之前准备好（属性按声明顺序初始化）
    private let demoPrepared: Void = Flavor.isFake ? DemoData.prepare() : ()
    let settings = Settings()
    let device = DeviceController()
    let models = ModelStore()
    lazy var library = LibraryStore(device: device, settings: settings)
    lazy var autoSync = AutoSync(device: device, library: library, settings: settings)
    /// 词表变了就重新应用到已有的转写（iOS 版还没有编辑词表的界面，词表文件在 App 的 Application Support 里）
    lazy var glossaryBackfill = GlossaryBackfill(library: library)
    let background = BackgroundSync()

    /// 用户点过「连接」之后，每次启动都自动连（第一次启动不连：连就会弹蓝牙权限）
    static let connectKey = "connectAtLaunch"
    private var started = false

    func start() {
        guard !started else { return }
        started = true
        Log.write("iOS 版启动 \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] ?? "?") (\(Bundle.main.infoDictionary?["CFBundleVersion"] ?? "?"))\(Flavor.isDemo ? " 演示数据" : "")")
        if Flavor.isDemo {
            models.demoSet(.ready)
            applyDemoScenario()
            demoWifi()
            return
        }
        models.check()
        library.uploads.startMonitoringNetwork()
        if !settings.onboardingDone {
            MobileRouter.shared.showOnboarding = true
        }
        if UserDefaults.standard.bool(forKey: "selftestSummarize") {
            Task { await ModelSelfTest.run() }
            return
        }
        if let file = UserDefaults.standard.string(forKey: "selftestTranscribe") {
            Task { await selfTestTranscribe(file) }
            return
        }
        device.onEvent = { [weak self] e in
            guard let self else { return }
            // 第一次同步还没问过时，放回充电盒也不自己开始同步
            if case .charging = e, !settings.heartMode, !Flavor.defaults.bool(forKey: Self.firstSyncAskedKey) { return }
            autoSync.handle(e)
        }
        library.onListRefreshed = { [weak self] in self?.listRefreshed() }
        device.onConnected = { [weak self] in Task { await self?.library.refreshDeviceList() } }
        device.link.verbose = Flavor.defaults.bool(forKey: LogView.verboseKey)
        if Flavor.defaults.bool(forKey: Self.connectKey) { device.start() }
        glossaryBackfill.start()
        // 「认出我的声音」：补算还没判定过的录音（开着才做）
        library.speakers.models = models
        library.speakers.start()
        IOSHotspotJoiner.cleanUpLeftovers()
        // 已转写的录音补算对话段；开着心力模式时今天和昨天的日记补一遍（没变就不调用大模型）
        library.conversations.backfill()
        library.notes.diary.catchUp()
        // 后台同步：后台下完的录音交给后台处理任务转写、上传、写日记，结果发通知（BackgroundSync.swift）
        background.attach(self)
        LiveActivityManager.shared.attach(self)
        // 语音模型还没下好时（仅本机 SenseVoice 模式），下完的录音先不转写；云端 API 模式直接可转写
        let inBackground = library.deferTranscription
        library.deferTranscription = { [weak self] in
            guard let self else { return false }
            let engineReady = self.settings.transcriptionEngine == .cloudAPI
                ? self.settings.cloudASRURL != nil
                : self.models.state == .ready
            return !engineReady || inBackground()
        }
        models.onReady = { [weak self] in Task { await self?.transcribeBacklog() } }
        if Flavor.defaults.bool(forKey: Self.connectKey), settings.transcriptionEngine == .onDevice {
            downloadSpeechModelIfNeeded()
        }
        // 模型已经在了（或配置了云端转写）、上次留下没转写的：启动时补上
        let canTranscribeNow = settings.transcriptionEngine == .cloudAPI ? settings.cloudASRURL != nil : models.state == .ready
        if canTranscribeNow { Task { [weak self] in await self?.transcribeBacklog() } }
        // 有挂起的上传队列：启动时自动续传
        if library.uploads.hasPendingOrRetryable { library.uploads.scheduleDrain() }
        // 心力模式录音的本机音频保留期：启动时和之后每小时看一遍（同步、转写完也会看）
        Task { [weak self] in
            while !Task.isCancelled {
                self?.library.applyAudioRetention()
                try? await Task.sleep(for: .seconds(3600))
            }
        }
    }

    /// 自检：启动参数 -selftestTranscribe <文件名>（相对 App 的 Documents），没有模型先下载，然后离线转写这个文件，
    /// 结果和耗时写进日志。不连蓝牙，不动录音库。模拟器、真机上验证转写链路用
    private func selfTestTranscribe(_ name: String) async {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let url = name.hasPrefix("/") ? URL(fileURLWithPath: name) : docs.appendingPathComponent(name)
        Log.write("自检：转写 \(url.lastPathComponent)，模型 \(models.state)")
        if models.state != .ready {
            let t0 = Date()
            await models.download()
            Log.write("自检：模型下载 \(models.state)，用了 \(Int(Date().timeIntervalSince(t0))) 秒")
            guard models.state == .ready else { return }
        }
        let modelsDir = AppPaths.models
        let t0 = Date()
        let result = await Task.detached(priority: .userInitiated) {
            Result { try FileTranscriber.transcribe(url: url, models: modelsDir, glossary: GlossaryCorrector(terms: []), progress: { _ in }) }
        }.value
        let secs = Date().timeIntervalSince(t0)
        switch result {
        case let .success(segs):
            let audio = segs.last?.end ?? 0
            Log.write(String(format: "自检：转写完成 %d 句，音频约 %.1f 秒，用了 %.2f 秒：", segs.count, audio, secs)
                      + segs.map(\.text).joined(separator: " / "))
        case let .failure(e):
            Log.write("自检：转写失败（\(String(format: "%.2f", secs)) 秒）：\(e)")
        }
    }

    /// 演示场景：启动参数 -demoState wearing|recording|inCase|syncing|uploading|authRequired|onboarding
    private func applyDemoScenario() {
        let scenario = UserDefaults.standard.string(forKey: "demoState") ?? "wearing"
        switch scenario {
        case "recording":
            device.demoApply(state: .ready, info: DemoData.info(battery: 78, charging: false, caseBattery: 92, recording: true),
                             activity: .idle, recordingAge: 868)
        case "inCase":
            device.demoApply(state: .ready, info: DemoData.info(battery: 84, charging: true, caseBattery: 90, caseCharging: false, recording: false),
                             activity: .idle)
        case "syncing":
            device.demoApply(state: .ready, info: DemoData.info(battery: 65, charging: true, caseBattery: 88, recording: false),
                             activity: .syncing)
            library.demoSet(sync: .downloading(id: 0, done: 1, total: 3, fraction: 0.56, kbps: 38.4), secondsLeft: 18 * 60)
        case "uploading":
            device.demoApply(state: .ready, info: DemoData.info(battery: 88, charging: true, caseBattery: 91, recording: false),
                             activity: .idle)
            settings.webhookUploadEnabled = true
            settings.webhookEndpoint = "https://memory.example.com/openbean/ingest"
            let ids = library.recordings.filter(\.downloaded).prefix(3).map(\.id)
            if ids.count >= 3 {
                library.uploads.demoSeed([
                    UploadQueueItem(recordingId: ids[0], status: .uploading),
                    UploadQueueItem(recordingId: ids[1], status: .uploaded(at: Date().addingTimeInterval(-1200), remoteId: "srv_842")),
                    UploadQueueItem(recordingId: ids[2], status: .failed(error: "Server timed out", attempts: 2, nextRetryAt: Date().addingTimeInterval(60))),
                ], activeProgress: [ids[0]: 0.64])
            }
        case "authRequired":
            device.demoApply(state: .ready, info: DemoData.info(battery: 74, charging: false, caseBattery: 82, recording: false),
                             activity: .idle, bindingRequired: true)
        case "onboarding":
            device.demoApply(state: .idle, info: nil, activity: .idle)
            MobileRouter.shared.showOnboarding = true
        case "beanSheet":
            device.demoApply(state: .ready, info: DemoData.info(battery: 78, charging: false, caseBattery: 92, recording: false),
                             activity: .idle)
            MobileRouter.shared.showBeanSheet = true
        case "whiteHealth":
            device.demoApply(state: .ready, info: DemoData.info(battery: 64, charging: false, caseBattery: 88, recording: false,
                                                                color: 1, autoPowerOff: true, autoPowerOffLevel: 1,
                                                                pickupLED: false, caseLED: true),
                             activity: .idle)
            MobileRouter.shared.showBeanSheet = true
        case "liveListen":
            device.demoApply(state: .ready, info: DemoData.info(battery: 78, charging: false, caseBattery: 92, recording: true),
                             activity: .idle, recordingAge: 245)
            MobileRouter.shared.showLiveListen = true
        case "findBean":
            device.demoApply(state: .ready, info: DemoData.info(battery: 72, charging: false, caseBattery: 85, recording: false, color: 1),
                             activity: .idle)
            MobileRouter.shared.showFindBean = true
        default:
            device.demoApply(state: .ready, info: DemoData.info(battery: 72, charging: false, caseBattery: 85, recording: false),
                             activity: .idle)
        }
        // Keep demo launch arguments -tab recorder / -tab settings / -settingsScreen working smoothly
        if let rawTab = UserDefaults.standard.string(forKey: "tab") {
            if rawTab == "recorder" { MobileRouter.shared.tab = .recorder }
            if rawTab == "settings" { MobileRouter.shared.showSettingsSheet = true }
        }
        if UserDefaults.standard.string(forKey: "settingsScreen") != nil {
            MobileRouter.shared.showSettingsSheet = true
        }
    }

    /// 截图用：启动参数 -demoSync bluetooth（蓝牙同步要很久，出现「改用 Wi‑Fi」提示）| wifi（Wi‑Fi 下载中）| firstSync（第一次同步的询问，带 Wi‑Fi 选项）
    private func demoWifi() {
        switch UserDefaults.standard.string(forKey: "demoSync") {
        case "bluetooth":
            library.demoSet(sync: .downloading(id: 0, done: 0, total: 4, fraction: 0.18, kbps: 35.6), secondsLeft: 2.6 * 3600)
        case "wifi":
            library.demoSet(sync: .wifi(WifiPlatform.text(.downloading(index: 1, count: 4, percent: 42), heart: settings.mode.callsDeviceHeartBean)))
        case "firstSync":
            MobileRouter.shared.firstSync = FirstSyncOffer(count: 6, audioSeconds: 9.5 * 3600, bluetoothSeconds: 2.6 * 3600, wifiSeconds: 4 * 60)
        default:
            break
        }
    }

    /// 录音豆页的「连接」：开始连接循环（之后每次启动自动连）
    func connect() {
        Flavor.defaults.set(true, forKey: Self.connectKey)
        guard !Flavor.isDemo else {
            device.demoApply(state: .ready, info: DemoData.info(battery: 76, charging: false, caseBattery: 88, recording: false), activity: .idle)
            return
        }
        if device.connectionPaused {
            device.resumeConnection()
        } else {
            device.start()
        }
        if settings.transcriptionEngine == .onDevice {
            downloadSpeechModelIfNeeded()
        }
    }

    // MARK: 语音模型和积下的转写

    /// 连上录音豆就要用到语音模型：没有就自己开始下载（遵守「仅 Wi‑Fi 下载」；失败了在设置 → 语音识别里能看到并重试）
    func downloadSpeechModelIfNeeded() {
        guard models.state == .missing else { return }
        Log.write("语音模型还没下载，开始下载\(settings.modelWifiOnly ? "（仅 Wi‑Fi）" : "")")
        Task { [weak self] in
            guard let self else { return }
            await models.download(wifiOnly: settings.modelWifiOnly)
            if models.state != .ready { Log.write("语音模型下载没成功：\(models.state)") }
        }
    }

    /// 模型到位后：把已经下到本机、还没转写的录音一条一条转写（短的先来）
    private func transcribeBacklog() async {
        guard settings.autoTranscribe else { return }
        let fm = FileManager.default
        let ids = library.recordings
            .filter { $0.downloaded && !$0.transcribed && fm.fileExists(atPath: library.audioURL($0.id).path) }
            .sorted { $0.durationMs < $1.durationMs }.map(\.id)
        guard !ids.isEmpty else { return }
        Log.write("语音模型已就绪，补转写 \(ids.count) 条")
        for id in ids where library.recordings.first(where: { $0.id == id })?.transcribed == false {
            await library.transcribe(id)
        }
    }

    // MARK: 第一次同步先问

    /// 第一次读到录音豆上有没下载的录音：先问，不自己开始（可能是几小时的量）。问过之后照常自动同步
    static let firstSyncAskedKey = "firstSyncAsked"

    private func listRefreshed() {
        if !Flavor.defaults.bool(forKey: Self.firstSyncAskedKey), !settings.heartMode {
            let pending = library.pendingDownloads()
            guard !pending.isEmpty else { return }
            if MobileRouter.shared.firstSync == nil {
                let seconds = pending.reduce(0.0) { $0 + Double($1.durationMs) / 1000 }
                let offer = FirstSyncOffer(count: pending.count, audioSeconds: seconds,
                                           bluetoothSeconds: library.pendingSyncSeconds ?? 0, wifiSeconds: library.pendingWifiSeconds ?? 0)
                Log.write("第一次同步：录音豆上有 \(pending.count) 条、\(Int(seconds)) 秒，先问用户"
                          + "（预计蓝牙 \(Int(offer.bluetoothSeconds)) 秒、Wi‑Fi \(Int(offer.wifiSeconds)) 秒\(offer.offersWifi ? "，提供 Wi‑Fi" : "")）")
                MobileRouter.shared.firstSync = offer
            }
            return
        }
        autoSync.listRefreshed()
        if device.isInCase == true {
            background.maybeOfferWifiSync()
        }
    }

    /// 用户对「第一次同步」的回答。同步：以后照常自动同步；先不：关掉自动同步（设置里能再打开，录音豆页能手动同步）。
    /// 用 Wi‑Fi：这一批经 Wi‑Fi 下（App 在前台），以后照常经蓝牙自动同步；Wi‑Fi 没下完的由蓝牙接着下
    func answerFirstSync(syncNow: Bool, wifi: Bool = false) {
        Flavor.defaults.set(true, forKey: Self.firstSyncAskedKey)
        MobileRouter.shared.firstSync = nil
        Log.write("第一次同步：用户选了\(wifi ? "用 Wi‑Fi 同步" : syncNow ? "现在同步" : "先不同步，自动同步关掉")")
        guard !Flavor.isDemo else { return }
        if wifi {
            let ids = library.pendingDownloads().map(\.id)
            Task { await library.syncViaWifi(ids: ids) }
        } else if syncNow { autoSync.listRefreshed() } else { settings.autoSync = false }
    }
}

/// 第一次连上时录音豆上积着的录音（问用户要不要全部同步）
struct FirstSyncOffer: Equatable {
    let count: Int
    let audioSeconds: Double
    /// 经蓝牙 / Wi‑Fi 传完大约要多久（LibraryStore.pendingSyncSeconds / pendingWifiSeconds：记住的蓝牙速度、Wi‑Fi 实测速度加固定开销）
    let bluetoothSeconds: Double
    let wifiSeconds: Double
    /// 量大（蓝牙要 10 分钟以上、Wi‑Fi 至少快一倍）时多给一个「用 Wi‑Fi 同步」
    var offersWifi: Bool { WifiAdvice.suggest(bluetoothSeconds: bluetoothSeconds, wifiSeconds: wifiSeconds) }
    var audioText: String { Duration.seconds(audioSeconds).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated)) }
    var bluetoothText: String { DeviceTab.minutes(bluetoothSeconds) }
    var wifiText: String { DeviceTab.minutes(wifiSeconds) }
}

@MainActor @Observable
final class DemoSessionHost {
    static let shared = DemoSessionHost()
    var epoch = 0

    func setDemoMode(_ enabled: Bool) {
        guard !Flavor.launchedWithDemoArg else { return }
        guard UserDefaults.standard.bool(forKey: Flavor.demoModeKey) != enabled else { return }
        MobileModel.shared.device.pauseReconnect()
        UserDefaults.standard.set(enabled, forKey: Flavor.demoModeKey)
        let next = MobileModel()
        MobileModel.shared = next
        next.start()
        MobileRouter.shared.showOnboarding = false
        MobileRouter.shared.tab = .heart
        epoch += 1
    }
}

@main
struct OpenBeanMobileApp: App {
    @Environment(\.scenePhase) private var phase
    @UIApplicationDelegateAdaptor(MobileAppDelegate.self) private var delegate
    @State private var host = DemoSessionHost.shared

    var body: some Scene {
        WindowGroup {
            let model = MobileModel.shared
            RootView(model: model)
                .id(host.epoch)
                .onAppear { model.start() }
        }
        .onChange(of: phase) { _, p in MobileModel.shared.background.phaseChanged(p, model: MobileModel.shared) }
    }
}

struct RootView: View {
    let model: MobileModel
    @Bindable private var router = MobileRouter.shared

    /// 截图用：启动参数 -tab heart|recordings|search
    static var initialTab: MobileTab {
        UserDefaults.standard.string(forKey: "tab").flatMap(MobileTab.init(rawValue:)) ?? .heart
    }

    var body: some View {
        TabView(selection: $router.tab) {
            Tab("Today", systemImage: "sun.horizon.fill", value: MobileTab.heart) {
                HeartTab(model: model)
            }
            Tab("Memories", systemImage: "waveform", value: MobileTab.recordings) {
                RecordingsTab(library: model.library)
            }
            Tab("Bean", systemImage: "smallcircle.filled.circle", value: MobileTab.recorder) {
                DeviceTab(model: model)
            }
            Tab(value: MobileTab.search, role: .search) {
                SearchTab(model: model)
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .modifier(LiveBottomAccessoryModifier(model: model))
        .tint(BeanTheme.accent)
        .sheet(isPresented: $router.showBeanSheet) {
            BeanSheetView(model: model, isPresentedAsSheet: true)
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $router.showSettingsSheet) {
            MobileSettingsTab(model: model, isPresentedAsSheet: true)
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $router.showLiveListen) {
            LiveListenView(model: model)
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $router.showFindBean) {
            FindBeanView(model: model)
                .presentationDragIndicator(.visible)
        }
        .fullScreenCover(isPresented: $router.showOnboarding) {
            OnboardingView(model: model)
        }
        .alert("Sync the recordings on your recorder?", isPresented: Binding(get: { router.firstSync != nil }, set: { _ in }),
               presenting: router.firstSync) { offer in
            if offer.offersWifi {
                Button("Sync over Wi‑Fi") { model.answerFirstSync(syncNow: true, wifi: true) }
                Button("Sync over Bluetooth") { model.answerFirstSync(syncNow: true) }
            } else {
                Button("Sync now") { model.answerFirstSync(syncNow: true) }
            }
            Button("Not now", role: .cancel) { model.answerFirstSync(syncNow: false) }
        } message: { offer in
            if offer.offersWifi {
                Text("There are \(offer.count) recordings (\(offer.audioText)) on it. Over Bluetooth this takes about \(offer.bluetoothText) and continues in the background. Over Wi‑Fi it takes about \(offer.wifiText): your iPhone joins the recorder's own Wi‑Fi meanwhile (iOS asks once), and OpenBean needs to stay open. If you choose Not now, automatic sync is turned off; you can turn it on in Settings or sync from the recorder page.")
            } else {
                Text("There are \(offer.count) recordings (\(offer.audioText)) on it. Over Bluetooth this takes about \(offer.bluetoothText) and continues in the background. If you choose Not now, automatic sync is turned off; you can turn it on in Settings or sync from the recorder page.")
            }
        }
    }
}

enum MobileTab: String, Hashable {
    case heart, recordings, recorder, search
}

private struct LiveBottomAccessoryModifier: ViewModifier {
    let model: MobileModel

    func body(content: Content) -> some View {
        if #available(iOS 26.1, *) {
            content.tabViewBottomAccessory(isEnabled: BottomAccessoryBar.shouldShow(model: model)) {
                BottomAccessoryBar(model: model)
            }
        } else {
            content
        }
    }
}
