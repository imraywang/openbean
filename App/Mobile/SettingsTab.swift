// SPDX-License-Identifier: Apache-2.0

import OpenBeanVoice
import SwiftUI
import UIKit

/// 设置首页，分五组：整理用的模型 / 语音识别模型 / 自动摘要与日记 / 一天从几点开始 / 关于与日志。
/// 别的页面（心力模式、录音库）要加入口时，加在标了「入口」的位置，各占一行
struct MobileSettingsTab: View {
    let model: MobileModel
    var isPresentedAsSheet = false
    @Environment(\.dismiss) private var dismiss
    @State private var path: [SettingsRoute] = SettingsRoute.initial
    @State private var availability = OnDeviceLLM.availability
    @State private var showQuickAISetup = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        @Bindable var settings = model.settings
        NavigationStack(path: $path) {
            Form {
                // 1. 音频处理与自动上传（本机 SenseVoice / 云端转写 API / 自定义服务器上传）
                Section {
                    NavigationLink(value: SettingsRoute.upload) {
                        LabeledContent("Processing & upload", value: processingSummary)
                    }
                    NavigationLink(value: SettingsRoute.speech) {
                        LabeledContent("SenseVoice model", value: speechSummary)
                    }
                } header: {
                    Text("Audio processing & upload")
                } footer: {
                    Text(processingFooter)
                }

                // 2. 整理用的模型（日记与摘要）
                Section {
                    NavigationLink(value: SettingsRoute.model) {
                        LabeledContent("Model", value: modelSummary)
                    }
                    if settings.llmBackend == nil {
                        Button {
                            showQuickAISetup = true
                        } label: {
                            Label("Quick setup AI", systemImage: "sparkles")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(BeanTheme.accent)
                        }
                    }
                    if settings.llmChoice == .none {
                        Label(availability.isAvailable ? String(localized: "Choose a model to turn on summaries.")
                              : OnDeviceText.unavailable(availability), systemImage: "exclamationmark.triangle")
                            .font(.footnote).foregroundStyle(.orange)
                    }
                } header: {
                    Text("Model for summaries")
                } footer: {
                    Text(settings.llmDisclosure.sentence)
                }

                // 3. 24/7 全天候记录与自动同步
                Section {
                    NavigationLink { HeartSettingsView(model: model) } label: {
                        Label("24/7 capture & Heart mode", systemImage: "heart.text.square")
                    }
                    Toggle("Notify when bean button starts/stops recording", isOn: $settings.notifyOnButtonRecord)
                        .tint(BeanTheme.accent)
                    Toggle("Left-behind alert (3 min disconnect)", isOn: $settings.notifyOnLeftBehind)
                        .tint(BeanTheme.accent)
                    Toggle("Low battery alert", isOn: $settings.notifyOnLowBattery)
                        .tint(BeanTheme.accent)
                    Toggle("Transcribe after syncing", isOn: $settings.autoTranscribe)
                        .tint(BeanTheme.accent)
                    Toggle("Summarise after transcribing", isOn: Binding(
                        get: { settings.summarizeRecordings && settings.llmBackend != nil },
                        set: { settings.summarizeRecordings = $0 }))
                        .tint(BeanTheme.accent)
                        .disabled(settings.llmBackend == nil)
                    Toggle("Sync automatically", isOn: $settings.autoSync)
                        .tint(BeanTheme.accent)
                } header: {
                    Text("All-day capture & sync")
                } footer: {
                    if settings.llmBackend == nil {
                        Text("Summaries and the diary need a model. Choose one under Model for summaries.")
                    } else {
                        Text("Tip: Assign “Toggle Bean Recording” to your iPhone Action Button or call it with Siri & Shortcuts.")
                    }
                }

                // 4. 转写与词表
                Section {
                    Toggle("Clean up filler words in transcripts", isOn: $settings.cleanTranscripts)
                        .tint(BeanTheme.accent)
                    NavigationLink { WordListView() } label: {
                        Label("Personal word list", systemImage: "character.book.closed")
                    }
                    NavigationLink { StorageView(library: model.library) } label: {
                        Label("Storage", systemImage: "internaldrive")
                    }
                } header: {
                    Text("Transcripts & storage")
                } footer: {
                    Text("Hides filler words, stutters and repeats when you read, copy or share a transcript. The original text is kept; switch between Clean and Original above a transcript.")
                }

                // 5. 通用与一天从几点开始
                Section {
                    Picker(selection: $settings.appLanguage) {
                        ForEach(AppLanguage.allCases) { lang in
                            Text(lang.displayTitle).tag(lang)
                        }
                    } label: {
                        Label("Language", systemImage: "globe")
                    }
                    if settings.languageRestartNeeded {
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.clockwise.circle.fill")
                                .foregroundStyle(BeanTheme.accent)
                            Text("Reopen OpenBean to apply the new language.")
                                .font(BeanTheme.meta)
                                .foregroundStyle(BeanTheme.inkSecondary)
                        }
                    }
                    Stepper(value: $settings.dayStartHour, in: 0...8) {
                        LabeledContent("A day starts at", value: hourText(settings.dayStartHour))
                    }
                } header: {
                    Text("General")
                } footer: {
                    Text("Recordings before this hour count toward the previous day, in Today and in the diary.")
                }

                // 6. 硬件与诊断
                Section {
                    NavigationLink(value: SettingsRoute.binding) {
                        Label("Firmware binding key", systemImage: "key")
                    }
                    Button {
                        MobileRouter.shared.showOnboarding = true
                    } label: {
                        Label("24/7 setup guide", systemImage: "sparkles.rectangle.stack")
                    }
                    if !Flavor.launchedWithDemoArg {
                        Toggle("Sample preview mode", isOn: Binding(
                            get: { Flavor.isInAppDemo },
                            set: { enabled in
                                DemoSessionHost.shared.setDemoMode(enabled)
                                if isPresentedAsSheet { dismiss() }
                            }
                        ))
                        .tint(BeanTheme.accent)
                    }
                    NavigationLink("Log", value: SettingsRoute.log)
                    LabeledContent("Version", value: "\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") (\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""))")
                } header: {
                    Text("Hardware & diagnostics")
                } footer: {
                    Text("OpenBean is open source. Audio stays on this iPhone unless you configure cloud transcription or server upload.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(BeanTheme.canvas.ignoresSafeArea())
            .tint(BeanTheme.accent)
            .scrollEdgeEffectStyle(.soft, for: .all)
            .navigationTitle("Settings")
            .toolbar {
                if isPresentedAsSheet {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
            }
            .navigationDestination(for: SettingsRoute.self) { r in
                switch r {
                case .model: ModelChoiceView(model: model, confirmOnAppear: SettingsRoute.confirmProvider)
                case .speech: SpeechModelView(model: model)
                case .upload: UploadSettingsView(model: model)
                case .binding: RecorderBindingView(model: model)
                case .log: LogView()
                }
            }
            .onAppear { availability = OnDeviceLLM.availability }
            .onChange(of: phase) { _, p in if p == .active { availability = OnDeviceLLM.availability } }
            .sheet(isPresented: $showQuickAISetup) {
                MobileQuickAISetupSheet(settings: model.settings, onConfigured: {
                    model.library.notes.diary.catchUp()
                })
            }
        }
    }

    private var processingSummary: String {
        let s = model.settings
        let engine = s.transcriptionEngine == .cloudAPI ? String(localized: "Cloud API") : String(localized: "On-device")
        if s.webhookUploadEnabled, s.webhookURL != nil {
            return engine + " + " + String(localized: "Upload")
        }
        return engine
    }

    private var processingFooter: String {
        let s = model.settings
        if s.transcriptionEngine == .cloudAPI {
            return String(localized: "Synced audio is uploaded to your configured cloud transcription API.")
        }
        if s.webhookUploadEnabled, s.webhookURL != nil {
            return String(localized: "Speech recognition runs on this iPhone, and synced audio is automatically uploaded to your server.")
        }
        return String(localized: "Speech recognition runs offline on this iPhone using SenseVoice.")
    }

    private var modelSummary: String {
        let s = model.settings
        switch s.llmChoice {
        case .onDevice: return String(localized: "Apple on-device")
        case .service:
            if s.cloudProvider.isEmpty { return String(localized: "Service not chosen") }
            return LLMChoiceRule.serviceName(provider: s.cloudProvider, endpoint: s.polishEndpoint) ?? String(localized: "Custom address")
        case .none: return String(localized: "Not set up")
        }
    }

    private var speechSummary: String {
        switch model.models.state {
        case .checking: return String(localized: "Checking…")
        case .ready: return String(localized: "Ready")
        case .missing: return String(localized: "Not downloaded")
        case let .downloading(p): return String(localized: "Downloading… \(Int(p * 100))%")
        case .failed: return String(localized: "Download failed")
        }
    }

    private func hourText(_ h: Int) -> String {
        Calendar.current.date(bySettingHour: h, minute: 0, second: 0, of: .now)?.formatted(date: .omitted, time: .shortened) ?? "\(h):00"
    }
}

/// 设置里的子页面
enum SettingsRoute: Hashable {
    case model, speech, upload, binding, log

    /// 截图用：启动参数 -settingsScreen model|speech|upload|binding|confirm（confirm：打开模型页并弹出外发确认，服务用 -confirmProvider，默认 DeepSeek）
    static var initial: [SettingsRoute] {
        switch UserDefaults.standard.string(forKey: "settingsScreen") {
        case "model", "confirm": return [.model]
        case "speech": return [.speech]
        case "upload": return [.upload]
        case "binding": return [.binding]
        default: return []
        }
    }

    static var confirmProvider: String? {
        UserDefaults.standard.string(forKey: "settingsScreen") == "confirm"
            ? (UserDefaults.standard.string(forKey: "confirmProvider") ?? CloudPreset.deepseek.id) : nil
    }
}

/// App 内的日志（AppPaths.log 的最后一段）：连接、握手、同步、转写每一步都在这里。能复制全文
struct LogView: View {
    static let verboseKey = "bleVerbose"
    @State private var text = ""
    @State private var copied = false
    @AppStorage(LogView.verboseKey, store: Flavor.defaults) private var verbose = false

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                Text(text.isEmpty ? String(localized: "The log is empty.") : text)
                    .font(.caption2.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                Color.clear.frame(height: 1).id("end")
            }
            .onAppear { reload(); proxy.scrollTo("end") }
            .refreshable { reload() }
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button(copied ? "Copied" : "Copy") {
                        Log.flush()
                        UIPasteboard.general.string = (try? String(contentsOf: AppPaths.log, encoding: .utf8)) ?? text
                        copied = true
                    }
                    Menu {
                        Toggle("Log every Bluetooth packet", isOn: $verbose)
                            .tint(BeanTheme.accent)
                        Button("Reload") { reload(); proxy.scrollTo("end") }
                    } label: { Image(systemName: "ellipsis.circle") }
                }
            }
        }
        .navigationTitle("Log")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: verbose) { _, v in
            MobileModel.shared.device.link.verbose = v
            Log.write("详细蓝牙日志：\(v ? "开" : "关")")
        }
    }

    /// 只显示最后 200 KB（整个文件可能很大）；复制时复制全文
    private func reload() {
        Log.flush()
        guard let h = try? FileHandle(forReadingFrom: AppPaths.log) else { text = ""; return }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        let keep: UInt64 = 200_000
        try? h.seek(toOffset: size > keep ? size - keep : 0)
        text = String(decoding: h.readDataToEndOfFile(), as: UTF8.self)
        copied = false
    }
}
