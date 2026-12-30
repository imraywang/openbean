// SPDX-License-Identifier: Apache-2.0

import Foundation
import Observation
import OpenBeanLibrary
import OpenBeanVoice
import Security

enum AppPaths {
    static var support: URL {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(Flavor.dataFolder)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    static var models: URL { support.appendingPathComponent("models") }
    static var library: URL {
        let u = support.appendingPathComponent("Library")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    static var glossary: URL { support.appendingPathComponent("glossary.txt") }
    static var log: URL { support.appendingPathComponent("openbean.log") }
    /// 笔记模板（用户可改）；文件不存在或为空时用默认模板
    static var noteTemplate: URL { support.appendingPathComponent("note-template.md") }

    static func readNoteTemplate() -> String {
        let s = (try? String(contentsOf: noteTemplate, encoding: .utf8)) ?? ""
        return s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? NoteTemplate.defaultTemplate : s
    }

    /// 「编辑笔记模板」：第一次打开时写一份带说明的默认模板
    static func ensureNoteTemplate() {
        guard !FileManager.default.fileExists(atPath: noteTemplate.path) else { return }
        try? (NoteTemplate.help + NoteTemplate.defaultTemplate).write(to: noteTemplate, atomically: true, encoding: .utf8)
    }

    static func readGlossary() -> [String] {
        if !FileManager.default.fileExists(atPath: glossary.path) {
            try? """
            # One term per line (names, product names, jargon). OpenBean fixes same-sounding words to these; clean-up prefers them too.
            # A word it keeps mishearing: write the term, an equals sign, then what it hears, separated by commas:
            #   OpenBean = open been, 欧本豆
            # English aliases ignore case, spaces and hyphens and match whole words; Chinese ones must match exactly.

            """.write(to: glossary, atomically: true, encoding: .utf8)
        }
        return ((try? String(contentsOf: glossary, encoding: .utf8)) ?? "")
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
    }
}

/// 简单日志：~/Library/Application Support/openbean/openbean.log
enum Log {
    private static let q = DispatchQueue(label: "openbean.log")
    static func write(_ s: String) {
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(s)\n"
        q.async {
            if let h = try? FileHandle(forWritingTo: AppPaths.log) {
                h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close()
            } else {
                try? line.write(to: AppPaths.log, atomically: true, encoding: .utf8)
            }
        }
    }

    /// 等排队的日志都写完（退出前用）
    static func flush() { q.sync {} }
}

/// 钥匙串里的通用密码（服务名 OpenBean）
enum Keychain {
    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "OpenBean", kSecAttrAccount as String: account]
    }

    static func get(_ account: String) -> String? {
        #if DEMO || DEBUG || os(iOS)
        // 演示版、预览不碰钥匙串（服务名和正式版、开发版相同，读了会弹授权框）
        if Flavor.isFake { return nil }
        #endif
        var q = query(account)
        q[kSecReturnData as String] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func set(_ value: String, for account: String) {
        #if DEMO || DEBUG || os(iOS)
        if Flavor.isFake { return }
        #endif
        SecItemDelete(query(account) as CFDictionary)
        guard !value.isEmpty else { return }
        var q = query(account)
        q[kSecValueData as String] = Data(value.utf8)
        let st = SecItemAdd(q as CFDictionary, nil)
        if st != errSecSuccess { Log.write("钥匙串写入失败 \(account)：\(st)") }
    }
}

/// 应用内界面语言（写入 AppleLanguages，下次启动全端原生生效，避免半中半英状态）
enum AppLanguage: String, CaseIterable, Identifiable {
    case system = "system"
    case zhHans = "zh-Hans"
    case english = "en"

    var id: String { rawValue }

    var displayTitle: String {
        switch self {
        case .system: return String(localized: "Follow System")
        case .zhHans: return "简体中文"
        case .english: return "English"
        }
    }

    static var currentProcessLanguage: AppLanguage {
        let preferred = Bundle.main.preferredLocalizations.first ?? "en"
        return preferred.hasPrefix("zh") ? .zhHans : .english
    }

    static func applyToAppleLanguages(_ lang: AppLanguage) {
        guard !Flavor.isFake else { return }
        let defaults = UserDefaults.standard
        switch lang {
        case .system:
            defaults.removeObject(forKey: "AppleLanguages")
        case .zhHans:
            defaults.set(["zh-Hans"], forKey: "AppleLanguages")
        case .english:
            defaults.set(["en"], forKey: "AppleLanguages")
        }
        defaults.synchronize()
    }
}

/// 设置（UserDefaults）
@MainActor @Observable
final class Settings {
    private let d = Flavor.defaults
    /// 应用内界面语言选择（跟随系统 / 简体中文 / English）
    var appLanguage: AppLanguage {
        didSet {
            d.set(appLanguage.rawValue, forKey: "appLanguage")
            AppLanguage.applyToAppleLanguages(appLanguage)
        }
    }
    @ObservationIgnored private let launchAppLanguage: AppLanguage
    @ObservationIgnored private let launchProcessLanguage: AppLanguage
    var languageRestartNeeded: Bool {
        if appLanguage == launchAppLanguage { return false }
        if appLanguage == .system { return true }
        return appLanguage != launchProcessLanguage
    }
    var typeIntoApp: Bool { didSet { d.set(typeIntoApp, forKey: "typeIntoApp") } }
    var polishEnabled: Bool { didSet { d.set(polishEnabled, forKey: "polishEnabled") } }
    var polishEndpoint: String { didSet { d.set(polishEndpoint, forKey: "polishEndpoint") } }
    var polishModel: String { didSet { d.set(polishModel, forKey: "polishModel") } }
    /// 云端润色服务的 Key，存钥匙串，不进 UserDefaults
    var polishAPIKey: String { didSet { Keychain.set(polishAPIKey, for: "polishAPIKey") } }
    /// 长录音分块上限（token；0 = 自动，本机 4k / 云端 24k）
    var llmChunkBudget: Int { didSet { d.set(llmChunkBudget, forKey: "llmChunkBudget") } }
    /// 本机离线语音识别模型（默认 SenseVoice，可切换 FireRedASR2-CTC / Whisper Large-v3-Turbo）
    var localASRModel: LocalASRModel { didSet { d.set(localASRModel.rawValue, forKey: "localASRModel") } }
    /// 整理用哪种后端："onDevice" / "service" / 空（没选过：iOS 上端侧能用就用端侧，否则不整理；Mac 不看它）
    var llmChoiceStored: String { didSet { d.set(llmChoiceStored, forKey: "llmBackend") } }
    /// 选的预置服务（CloudPreset.id）；空 = 没选过
    var cloudProvider: String { didSet { d.set(cloudProvider, forKey: "cloudProvider") } }
    /// 确认过「转写文字会发给云端服务」（第一次从端侧切到云端时问一次）
    var cloudConfirmed: Bool { didSet { d.set(cloudConfirmed, forKey: "cloudConfirmed") } }
    /// 语音识别模型只在 Wi‑Fi 下下载（iOS）
    var modelWifiOnly: Bool { didSet { d.set(modelWifiOnly, forKey: "modelWifiOnly") } }
    /// 转写引擎：本机离线 SenseVoice 或 云端 OpenAI 兼容音频转写 API
    var transcriptionEngine: TranscriptionEngine { didSet { d.set(transcriptionEngine.rawValue, forKey: "transcriptionEngine") } }
    /// 云端音频转写预置服务（CloudASRPreset.id）
    var cloudASRProvider: String { didSet { d.set(cloudASRProvider, forKey: "cloudASRProvider") } }
    /// 云端音频转写接口地址（如 https://api.openai.com/v1/audio/transcriptions）
    var cloudASREndpoint: String { didSet { d.set(cloudASREndpoint, forKey: "cloudASREndpoint") } }
    /// 云端音频转写模型名（如 whisper-1）
    var cloudASRModel: String { didSet { d.set(cloudASRModel, forKey: "cloudASRModel") } }
    /// 云端音频转写 API Key（存钥匙串）
    var cloudASRAPIKey: String { didSet { Keychain.set(cloudASRAPIKey, for: "cloudASRAPIKey") } }
    /// 云端音频转写语言提示（空 = 自动识别，如 zh / en）
    var cloudASRLanguage: String { didSet { d.set(cloudASRLanguage, forKey: "cloudASRLanguage") } }
    /// 同步后自动上传原始音频 + 元数据到自定义服务器 / Webhook
    var webhookUploadEnabled: Bool { didSet { d.set(webhookUploadEnabled, forKey: "webhookUploadEnabled") } }
    /// 自定义上传 / Webhook 地址
    var webhookEndpoint: String { didSet { d.set(webhookEndpoint, forKey: "webhookEndpoint") } }
    /// 自定义上传 Bearer Token（存钥匙串）
    var webhookToken: String { didSet { Keychain.set(webhookToken, for: "webhookToken") } }
    /// 上传 Webhook 时等转写完成一起附上转写结果（关掉则下载完立刻上传音频）
    var webhookIncludeTranscript: Bool { didSet { d.set(webhookIncludeTranscript, forKey: "webhookIncludeTranscript") } }
    /// 音频上传仅在 Wi‑Fi 下进行
    var uploadWifiOnly: Bool { didSet { d.set(uploadWifiOnly, forKey: "uploadWifiOnly") } }
    /// 按硬件按键开始/结束录音时发轻量状态通知（iOS）
    var notifyOnButtonRecord: Bool { didSet { d.set(notifyOnButtonRecord, forKey: "notifyOnButtonRecord") } }
    /// 佩戴外出时蓝牙意外断开超过 3 分钟提醒（防遗忘）
    var notifyOnLeftBehind: Bool { didSet { d.set(notifyOnLeftBehind, forKey: "notifyOnLeftBehind") } }
    /// 录音豆低电量提醒（录音中 ≤20% 或待机 ≤15%）
    var notifyOnLowBattery: Bool { didSet { d.set(notifyOnLowBattery, forKey: "notifyOnLowBattery") } }
    var paragraphGap: Double { didSet { d.set(paragraphGap, forKey: "paragraphGap") } }
    /// 停顿多久算一句结束；重启 App 后生效
    var sentencePause: Double { didSet { d.set(sentencePause, forKey: "sentencePause") } }
    #if os(macOS)
    var hotkey: Hotkey.Preset { didSet { d.set(hotkey.rawValue, forKey: "hotkey"); onHotkeyChange?() } }
    /// 自己录的快捷键（hotkey == .custom 时用）
    var hotkeyCustom: Hotkey.Combo? {
        didSet {
            d.set(hotkeyCustom.flatMap { try? JSONEncoder().encode($0) }, forKey: "hotkeyCustom")
            onHotkeyChange?()
        }
    }
    /// 现在生效的键；没有（关掉了，或选了自定义还没录）返回 nil
    var hotkeyKey: (code: UInt32, mods: UInt32)? {
        hotkey == .custom ? hotkeyCustom.map { ($0.code, $0.mods) } : hotkey.key
    }
    /// 显示用的写法
    var hotkeyLabel: String {
        hotkey == .custom ? (hotkeyCustom?.label ?? String(localized: "None")) : hotkey.label
    }
    /// 始终在 Dock 显示图标（关着时仅打开窗口期间出现在 Dock / 菜单栏，关窗后静默退回右上角状态栏）
    var alwaysShowInDock: Bool { didSet { d.set(alwaysShowInDock, forKey: "alwaysShowInDock"); onDockPolicyChange?() } }
    @ObservationIgnored var onDockPolicyChange: (() -> Void)?
    /// 虚拟麦克风：有 App 使用 OpenBean Microphone 时自动开启录音豆推流
    var virtualMicAutoStart: Bool { didSet { d.set(virtualMicAutoStart, forKey: "virtualMicAutoStart") } }
    /// 虚拟麦克风：停止后自动删除本次新建的临时录音
    var virtualMicAutoDelete: Bool { didSet { d.set(virtualMicAutoDelete, forKey: "virtualMicAutoDelete") } }
    /// 虚拟麦克风：输入增益（1.0...3.0，默认 2.0）
    var virtualMicGain: Double { didSet { d.set(virtualMicGain, forKey: "virtualMicGain") } }
    /// 虚拟麦克风：有其他 App 调用时显示底部轻胶囊
    var virtualMicShowHUD: Bool { didSet { d.set(virtualMicShowHUD, forKey: "virtualMicShowHUD") } }
    /// 录音豆物理按键动作
    var beanButtonAction: BeanButtonAction {
        didSet {
            d.set(beanButtonAction.rawValue, forKey: "beanButtonAction")
            let dictates = (beanButtonAction == .voiceTyping)
            if buttonDictates != dictates { buttonDictates = dictates }
        }
    }
    /// 「触发 Mac 语音快捷键」模式下发送的组合键
    var externalVoiceShortcut: ExternalVoiceShortcut {
        didSet { d.set(externalVoiceShortcut.rawValue, forKey: "externalVoiceShortcut") }
    }
    #endif
    var autoTranscribe: Bool { didSet { d.set(autoTranscribe, forKey: "autoTranscribe") } }
    /// 录音转写显示干净版（去语气词、口吃和重复，见 TranscriptCleaner）；复制、导出、笔记里的转写也跟着它。
    /// 存着的转写、摘要、日记都用原文，不受它影响
    var cleanTranscripts: Bool { didSet { d.set(cleanTranscripts, forKey: "cleanTranscripts") } }
    /// 连上录音豆、或放回充电盒时自动经蓝牙下载新录音
    var autoSync: Bool { didSet { d.set(autoSync, forKey: "autoSync") } }
    var onboardingDone: Bool { didSet { d.set(onboardingDone, forKey: "onboardingDone") } }
    /// 录音豆按键：true = 语音输入；false = 只录音（例如录会议）
    var buttonDictates: Bool { didSet { d.set(buttonDictates, forKey: "buttonDictates") } }
    /// 可以开始说话时提示一声
    var readySound: Bool { didSet { d.set(readySound, forKey: "readySound") } }
    /// 「今天」和日记里一天从几点开始（默认凌晨 4 点：凌晨两点的谈话算前一天）
    var dayStartHour: Int { didSet { d.set(dayStartHour, forKey: "dayStartHour") } }
    /// 在本机保存语音输入记录（语音输入页、「今天」里的语音输入一行靠它）
    var keepHistory: Bool { didSet { d.set(keepHistory, forKey: "keepHistory") } }
    /// 转写完用大模型（润色那个服务）写摘要
    var summarizeRecordings: Bool { didSet { d.set(summarizeRecordings, forKey: "summarizeRecordings") } }
    /// 心力模式总开关。默认关，只有走完心力模式介绍（或之后在心力模式设置里打开）才开；
    /// 0.5 以前开着「每天写一篇日记」的人也一样，只是介绍里会提一句（见 HeartIntro）。
    /// 随模式变的取值都在 `mode`（ModeDefaults）里算，别处不直接判断这个开关
    var heartMode: Bool { didSet { d.set(heartMode, forKey: ModeKeys.heartMode) } }
    /// 心力模式介绍走完或点过「以后再说」：之后不再自动出现（心力模式页关着时还可以再打开）
    var heartIntroSeen: Bool { didSet { d.set(heartIntroSeen, forKey: ModeKeys.heartIntroSeen) } }
    /// 启动时算出的：这次要不要自动出现心力模式介绍、什么时候（启动时 / 首次使用向导之后）
    @ObservationIgnored private(set) var heartIntroAtLaunch: HeartIntro.Decision = .seen
    /// 介绍里几项选择的初始值：现在存着的选择（没改过就是出厂值）
    var heartIntroPrefill: HeartIntro.Prefill {
        HeartIntro.Prefill(deleteFromRecorder: heartDeleteFromRecorder, audioRetention: heartAudioRetention,
                           hadDailyDiary: d.bool(forKey: ModeKeys.legacyDailyDiary))
    }
    /// 现在该不该自动打开介绍（看过了、已经开着就不）
    var heartIntroPending: Bool {
        if case .show = heartIntroAtLaunch { return !heartIntroSeen && !heartMode }
        return false
    }
    /// 心力模式：同时为每条录音写一篇笔记（默认关，只写日记）
    var heartRecordingNotes: Bool { didSet { d.set(heartRecordingNotes, forKey: ModeKeys.heartRecordingNotes) } }
    /// 心力模式：同步并转写完成后，从心力豆删除这条录音
    var heartDeleteFromRecorder: Bool { didSet { d.set(heartDeleteFromRecorder, forKey: ModeKeys.heartDeleteFromRecorder) } }
    /// 心力模式录音的本机音频留多久
    var heartAudioRetention: AudioRetention { didSet { d.set(heartAudioRetention.rawValue, forKey: ModeKeys.heartAudioRetention) } }
    /// 允许 Agent（MCP）读取心力模式录音的原文（MCP 服务每次调用时从偏好设置读）
    var heartAgentTranscripts: Bool { didSet { d.set(heartAgentTranscripts, forKey: ModeKeys.heartAgentTranscripts) } }

    /// 现在生效的、随模式变的取值（界面和业务都从这里读）
    var mode: ModeDefaults {
        ModeDefaults(heartMode: heartMode, autoSyncSetting: autoSync, notesSetting: notesEnabled,
                     heartRecordingNotes: heartRecordingNotes, heartDeleteFromRecorder: heartDeleteFromRecorder,
                     heartAudioRetention: heartAudioRetention, heartAgentTranscripts: heartAgentTranscripts)
    }
    /// 日记笔记放在笔记文件夹的哪个子文件夹；空 = 默认（按 App 语言，「日记」或 Diary）
    var diaryFolder: String { didSet { d.set(diaryFolder, forKey: "diaryFolder") } }
    /// 每条录音在下面这个文件夹里写一份 Markdown 笔记
    var notesEnabled: Bool { didSet { d.set(notesEnabled, forKey: "notesEnabled") } }
    /// 笔记文件夹（如 Obsidian 库里的某个文件夹）；空 = 没选
    var notesFolder: String { didSet { d.set(notesFolder, forKey: "notesFolder") } }
    /// 语音输入结束后，从录音豆删掉 App 为这次语音输入新建的文件
    var deleteDictationAudio: Bool { didSet { d.set(deleteDictationAudio, forKey: "deleteDictationAudio") } }
    @ObservationIgnored var onHotkeyChange: (() -> Void)?

    /// 大模型服务地址的默认值：不再预设不存在的本地端口，留空由端侧模型或自动探测/预设接管
    static let defaultEndpoint = ""

    /// 「语音输入后删设备文件」的默认值（只改这一处）
    static let deleteDictationAudioDefault = true

    init() {
        // 要在注册默认值之前：注册后就分不清 heartMode 是「没设置过」还是「设成了关」。
        // 心力模式开关本身不在这里改：旧的「每日日记」不再自动打开心力模式，只让介绍出现
        let intro = HeartIntro.run(d)
        switch intro {
        case .alreadyOn: Log.write("心力模式已经开着：保持开，不再介绍")
        case let .show(when, p): Log.write("心力模式介绍：\(when == .atLaunch ? "启动时" : "首次使用向导之后")出现\(p.hadDailyDiary ? "（以前开着每日日记）" : "")")
        case .seen: break
        }
        d.register(defaults: ModeDefaults.registeredDefaults)
        // 24/7 全天候个人记录设备：首次安装默认直接进入全天候自动同步与「今天」模式
        d.register(defaults: [ModeKeys.heartMode: true, ModeKeys.heartIntroSeen: true])
        d.register(defaults: ["typeIntoApp": true, "polishEnabled": false,
                              "polishEndpoint": Self.defaultEndpoint, "polishModel": "local",
                              "llmChunkBudget": 0,
                              "localASRModel": LocalASRModel.senseVoice.rawValue,
                              "llmBackend": "", "cloudProvider": "", "cloudConfirmed": false, "modelWifiOnly": true,
                              "transcriptionEngine": TranscriptionEngine.onDevice.rawValue,
                              "cloudASRProvider": "", "cloudASREndpoint": "", "cloudASRModel": "", "cloudASRLanguage": "",
                              "webhookUploadEnabled": false, "webhookEndpoint": "", "webhookIncludeTranscript": true,
                              "uploadWifiOnly": false, "notifyOnButtonRecord": true,
                              "notifyOnLeftBehind": true, "notifyOnLowBattery": true,
                              "paragraphGap": 2.5, "sentencePause": 0.8,
                              "autoTranscribe": true, "cleanTranscripts": true,
                              "onboardingDone": false, "buttonDictates": false, "readySound": true,
                              "keepHistory": true, "autoSync": true, "summarizeRecordings": false,
                              "notesEnabled": false, "notesFolder": "", "dayStartHour": 4,
                              "diaryFolder": "",
                              "deleteDictationAudio": Self.deleteDictationAudioDefault])
        #if os(macOS)
        d.register(defaults: [
            "hotkey": Hotkey.Preset.optionSpace.rawValue,
            "alwaysShowInDock": false,
            "virtualMicAutoStart": true,
            "virtualMicAutoDelete": true,
            "virtualMicGain": 2.0,
            "virtualMicShowHUD": false,
            "externalVoiceShortcut": ExternalVoiceShortcut.optionSpace.rawValue,
        ])
        #endif
        let storedLang = d.string(forKey: "appLanguage").flatMap(AppLanguage.init(rawValue:))
        let resolvedLang: AppLanguage = {
            if let storedLang { return storedLang }
            if let bid = Bundle.main.bundleIdentifier,
               let domain = UserDefaults.standard.persistentDomain(forName: bid),
               let langs = domain["AppleLanguages"] as? [String],
               let first = langs.first {
                return first.hasPrefix("zh") ? .zhHans : .english
            }
            return .system
        }()
        appLanguage = resolvedLang
        launchAppLanguage = resolvedLang
        launchProcessLanguage = AppLanguage.currentProcessLanguage
        typeIntoApp = d.bool(forKey: "typeIntoApp")
        polishEnabled = d.bool(forKey: "polishEnabled")
        polishEndpoint = d.string(forKey: "polishEndpoint") ?? ""
        polishModel = d.string(forKey: "polishModel") ?? "local"
        polishAPIKey = Keychain.get("polishAPIKey") ?? ""
        llmChunkBudget = d.integer(forKey: "llmChunkBudget")
        localASRModel = LocalASRModel(rawValue: d.string(forKey: "localASRModel") ?? "") ?? .senseVoice
        llmChoiceStored = d.string(forKey: "llmBackend") ?? ""
        cloudProvider = d.string(forKey: "cloudProvider") ?? ""
        cloudConfirmed = d.bool(forKey: "cloudConfirmed")
        modelWifiOnly = d.bool(forKey: "modelWifiOnly")
        transcriptionEngine = TranscriptionEngine(rawValue: d.string(forKey: "transcriptionEngine") ?? "") ?? .onDevice
        cloudASRProvider = d.string(forKey: "cloudASRProvider") ?? ""
        cloudASREndpoint = d.string(forKey: "cloudASREndpoint") ?? ""
        cloudASRModel = d.string(forKey: "cloudASRModel") ?? ""
        cloudASRAPIKey = Keychain.get("cloudASRAPIKey") ?? ""
        cloudASRLanguage = d.string(forKey: "cloudASRLanguage") ?? ""
        webhookUploadEnabled = d.bool(forKey: "webhookUploadEnabled")
        webhookEndpoint = d.string(forKey: "webhookEndpoint") ?? ""
        webhookToken = Keychain.get("webhookToken") ?? ""
        webhookIncludeTranscript = d.bool(forKey: "webhookIncludeTranscript")
        uploadWifiOnly = d.bool(forKey: "uploadWifiOnly")
        notifyOnButtonRecord = d.bool(forKey: "notifyOnButtonRecord")
        notifyOnLeftBehind = d.bool(forKey: "notifyOnLeftBehind")
        notifyOnLowBattery = d.bool(forKey: "notifyOnLowBattery")
        paragraphGap = d.double(forKey: "paragraphGap")
        sentencePause = d.double(forKey: "sentencePause")
        #if os(macOS)
        hotkey = Hotkey.Preset(rawValue: d.string(forKey: "hotkey") ?? "") ?? .optionSpace
        hotkeyCustom = d.data(forKey: "hotkeyCustom").flatMap { try? JSONDecoder().decode(Hotkey.Combo.self, from: $0) }
        alwaysShowInDock = d.bool(forKey: "alwaysShowInDock")
        virtualMicAutoStart = d.bool(forKey: "virtualMicAutoStart")
        virtualMicAutoDelete = d.bool(forKey: "virtualMicAutoDelete")
        virtualMicGain = min(3.0, max(1.0, d.double(forKey: "virtualMicGain")))
        virtualMicShowHUD = d.bool(forKey: "virtualMicShowHUD")
        externalVoiceShortcut = ExternalVoiceShortcut(rawValue: d.string(forKey: "externalVoiceShortcut") ?? "") ?? .optionSpace
        if d.string(forKey: "beanButtonAction") != BeanButtonAction.recordOnly.rawValue {
            // Migrate legacy .voiceTyping / .macShortcut values to .recordOnly.
            d.set(BeanButtonAction.recordOnly.rawValue, forKey: "beanButtonAction")
        }
        beanButtonAction = .recordOnly
        #endif
        autoTranscribe = d.bool(forKey: "autoTranscribe")
        cleanTranscripts = d.bool(forKey: "cleanTranscripts")
        autoSync = d.bool(forKey: "autoSync")
        onboardingDone = d.bool(forKey: "onboardingDone")
        buttonDictates = d.bool(forKey: "buttonDictates")
        #if os(macOS)
        buttonDictates = false
        #endif
        readySound = d.bool(forKey: "readySound")
        keepHistory = d.bool(forKey: "keepHistory")
        dayStartHour = d.integer(forKey: "dayStartHour")
        summarizeRecordings = d.bool(forKey: "summarizeRecordings")
        notesEnabled = d.bool(forKey: "notesEnabled")
        let m = ModeDefaults(defaults: d)
        heartMode = m.heartMode
        heartIntroSeen = d.bool(forKey: ModeKeys.heartIntroSeen)
        heartIntroAtLaunch = intro
        heartRecordingNotes = m.heartRecordingNotes
        heartDeleteFromRecorder = m.heartDeleteFromRecorder
        heartAudioRetention = m.heartAudioRetention
        heartAgentTranscripts = m.heartAgentTranscripts
        diaryFolder = d.string(forKey: "diaryFolder") ?? ""
        notesFolder = d.string(forKey: "notesFolder") ?? ""
        deleteDictationAudio = d.bool(forKey: "deleteDictationAudio")
    }

    /// Valid URL for cloud ASR transcription when `.cloudAPI` is active.
    var cloudASRURL: URL? {
        let t = cloudASREndpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, let u = URL(string: t), u.scheme != nil, u.host != nil else { return nil }
        return u
    }

    /// Valid URL for custom audio webhook upload when enabled.
    var webhookURL: URL? {
        let t = webhookEndpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, let u = URL(string: t), u.scheme != nil, u.host != nil else { return nil }
        return u
    }

    /// Switch cloud ASR preset while preserving previously entered key/model per preset.
    func selectCloudASRProvider(_ id: String) {
        guard let p = CloudASRPreset.with(id: id) else { return }
        let old = cloudASRProvider
        if !old.isEmpty {
            Keychain.set(cloudASRAPIKey, for: "cloudASRKey." + old)
            d.set(cloudASRModel, forKey: "cloudASRModel." + old)
            if CloudASRPreset.with(id: old)?.isCustom == true { d.set(cloudASREndpoint, forKey: "cloudASREndpoint.custom") }
        }
        cloudASRProvider = id
        cloudASREndpoint = p.isCustom ? (d.string(forKey: "cloudASREndpoint.custom") ?? "") : p.endpoint
        cloudASRModel = d.string(forKey: "cloudASRModel." + id) ?? p.models.first ?? ""
        cloudASRAPIKey = Keychain.get("cloudASRKey." + id) ?? ""
    }
}

/// 开发版（bin/build-app 编出来的「OpenBean Dev」）和正式版是两个 App：应用标识、数据目录、链接前缀都分开，
/// 可以装在同一台机器上互不影响。开发版不自动更新，免得被正式包覆盖。
enum Flavor {
    static let isDev = Bundle.main.bundleIdentifier?.hasSuffix(".dev") ?? false
    #if os(iOS)
    /// In-app sample preview mode switch (for App Review & testers without hardware).
    static let demoModeKey = "inAppDemoMode"
    static var launchedWithDemoArg: Bool {
        ProcessInfo.processInfo.arguments.contains("-demo")
            || ProcessInfo.processInfo.environment["OPENBEAN_DEMO"] == "1"
    }
    static var isInAppDemo: Bool { UserDefaults.standard.bool(forKey: demoModeKey) }
    /// iOS 版的演示数据：启动参数 -demo、环境变量 OPENBEAN_DEMO=1 或用户开启示例体验模式
    static var isDemo: Bool { launchedWithDemoArg || isInAppDemo }
    static let isPreview = ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] != nil
    static let schemes: Set<String> = ["openbean"]
    static var dataFolder: String { isDemo ? DemoState.dataFolder : isPreview ? "openbean-preview" : "openbean" }
    #elseif DEMO
    /// 演示版（OPENBEAN_FLAVOR=demo bin/build-app，编译条件 DEMO）：假数据、不碰蓝牙，截界面用，见 Demo.swift
    static let isDemo = true
    static let isPreview = false
    static let schemes: Set<String> = ["openbean-demo"]
    static let dataFolder = DemoState.dataFolder
    #else
    static let isDemo = false
    #if DEBUG
    /// Xcode 预览（Previews.swift）：和演示版用同一套假数据（数据目录 openbean-preview），不碰蓝牙和钥匙串
    static let isPreview = ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] != nil
    #else
    static let isPreview = false
    #endif
    /// 这个 App 认的链接前缀。开发版也认 openbean://，这样已有的笔记链接和快捷指令照常能用
    static let schemes: Set<String> = isDev ? ["openbean-dev", "openbean"] : ["openbean"]
    static let dataFolder = isPreview ? "openbean-preview" : isDev ? "openbean-dev" : "openbean"
    #endif
    /// 用假数据（演示版、Xcode 预览）
    static var isFake: Bool { isDemo || isPreview }
    /// 设置存在哪：预览和 Debug 版同一个应用标识（dev.openbean.app），不能写进正式版的设置
    #if os(iOS)
    /// iOS 版演示数据和正式数据在同一个 App 里：演示时设置写进单独的一份，不覆盖真实设置
    static var defaults: UserDefaults { isFake ? UserDefaults(suiteName: "com.upthos.openbean.demo") ?? .standard : .standard }
    #else
    static let defaults: UserDefaults = isPreview ? UserDefaults(suiteName: "dev.openbean.preview") ?? .standard : .standard
    #endif
    /// 开发版、演示版、预览不自动更新
    static var updates: Bool { !isDev && !isFake }
    /// 菜单栏图标旁的小标记：开发版 D，演示版 DEMO
    static var badge: String? { isDemo ? "DEMO" : isDev ? "D" : nil }
}

#if os(macOS)
/// What happens when the user presses the physical button on the bean.
enum BeanButtonAction: String, CaseIterable, Identifiable {
    case recordOnly
    case voiceTyping // Kept for decoding legacy UserDefaults values; migrated to .recordOnly on macOS.
    case macShortcut

    /// Actions exposed in the macOS UI (physical bean button is strictly for recording).
    static let activeCases: [BeanButtonAction] = [.recordOnly]

    var id: String { rawValue }

    var label: String {
        switch self {
        case .recordOnly: return String(localized: "Record only")
        case .voiceTyping: return String(localized: "Voice typing")
        case .macShortcut: return String(localized: "Mac shortcut")
        }
    }

    var detail: String {
        switch self {
        case .recordOnly: return String(localized: "Captures audio directly to your bean and syncs it later.")
        case .voiceTyping: return String(localized: "Dictates straight into the active app using on-device speech recognition.")
        case .macShortcut: return String(localized: "Opens OpenBean Microphone and presses your voice app’s shortcut.")
        }
    }
}

/// Global keyboard shortcut pressed to wake an external voice app (Doubao, WeType, macOS Dictation).
enum ExternalVoiceShortcut: String, CaseIterable, Identifiable {
    case optionSpace
    case controlSpace
    case commandShiftSpace
    case leftOptionCommand
    case fnKey

    var id: String { rawValue }

    var label: String {
        switch self {
        case .optionSpace: return "⌥ Space"
        case .controlSpace: return "⌃ Space"
        case .commandShiftSpace: return "⇧⌘ Space"
        case .leftOptionCommand: return "Left ⌥ + Left ⌘"
        case .fnKey: return "Globe / fn"
        }
    }
}
#endif
