// SPDX-License-Identifier: Apache-2.0

import OpenBeanLibrary
import OpenBeanVoice
import Carbon.HIToolbox
import SwiftUI

// 统一原生 macOS Settings 窗口（5 个分页：General / Microphone / Intelligence / Sync & Privacy / Assistants）。
// 老链接 openbean://settings/<名字> 由 SettingsRoute 自动映射到对应分页。

struct SettingsWindowView: View {
    let model: AppModel
    @State private var suppressorTick = 0

    private var tabs: [(SettingsTab, LocalizedStringKey, String)] {
        [
            (.general, "General", "gearshape"),
            (.microphone, "Microphone", "mic"),
            (.intelligence, "Intelligence", "sparkles"),
            (.syncPrivacy, "Sync & Privacy", "arrow.triangle.2.circlepath"),
            (.assistants, "Assistants", "terminal"),
        ]
    }

    var body: some View {
        @Bindable var nav = model.nav
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ForEach(tabs, id: \.0) { tab, title, icon in
                    let active = nav.settingsTab == tab
                    Button {
                        nav.settingsTab = tab
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: icon)
                                .font(.system(size: 18, weight: active ? .semibold : .regular))
                                .frame(height: 22)
                            Text(title)
                                .font(.system(size: 11, weight: active ? .semibold : .regular))
                                .lineLimit(1)
                        }
                        .foregroundStyle(active ? MacBeanTheme.accent : MacBeanTheme.inkSecondary)
                        .frame(minWidth: 74)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(active ? MacBeanTheme.accent.opacity(0.11) : .clear)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .macPointerCursor()
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .background(MacBeanTheme.surface)

            MacHairline()

            Group {
                switch nav.settingsTab {
                case .general:
                    GeneralTabSettings(model: model)
                case .microphone:
                    MicrophoneTabSettings(settings: model.settings, nav: model.nav)
                case .intelligence:
                    IntelligenceTabSettings(model: model)
                case .syncPrivacy:
                    SyncPrivacyTabSettings(model: model)
                case .assistants:
                    AssistantsTabSettings()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .id(nav.settingsTab)
        }
        .frame(minWidth: 560, idealWidth: 680, maxWidth: .infinity,
               minHeight: 460, idealHeight: 640, maxHeight: .infinity)
        .background(SettingsWindowConfigurator(tick: suppressorTick))
        .onChange(of: nav.settingsTab) { _, _ in
            suppressorTick += 1
        }
        .tint(MacBeanTheme.accent)
    }
}

/// Ensures the macOS Settings window stays freely resizable and suppresses heavy system scrollers
/// on nested `Form` scroll views (including when switching tabs).
private struct SettingsWindowConfigurator: NSViewRepresentable {
    var tick: Int = 0
    func makeNSView(context: Context) -> ConfigView { ConfigView() }
    func updateNSView(_ nsView: ConfigView, context: Context) {
        nsView.apply()
        DispatchQueue.main.async { [weak nsView] in
            nsView?.apply()
        }
    }

    final class ConfigView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
            DispatchQueue.main.async { [weak self] in
                self?.apply()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
                self?.apply()
            }
        }

        override func layout() {
            super.layout()
            apply()
        }

        func apply() {
            if let window {
                if !window.styleMask.contains(.resizable) {
                    window.styleMask.insert(.resizable)
                }
                window.minSize = NSSize(width: 560, height: 460)
                if let content = window.contentView {
                    QuietScrollerSuppressor.SuppressorView.suppressTree(content)
                }
            }
        }
    }
}

private struct GeneralTabSettings: View {
    let model: AppModel

    var body: some View {
        @Bindable var settings = model.settings
        Form {
            Section {
                Picker("Language", selection: $settings.appLanguage) {
                    ForEach(AppLanguage.allCases) { lang in
                        Text(lang.displayTitle).tag(lang)
                    }
                }
                if settings.languageRestartNeeded {
                    HStack(spacing: 10) {
                        Text("Restart OpenBean to apply the new language.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Restart now") {
                            Self.relaunchApp()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                }
                DayStartPicker(settings: settings)
                LabeledContent("Memories folder") {
                    Button("Show in Finder") { NSWorkspace.shared.open(AppPaths.library) }
                }
                LabeledContent {
                    Button("Edit word list…") {
                        _ = AppPaths.readGlossary()
                        NSWorkspace.shared.open(AppPaths.glossary)
                    }
                    .buttonStyle(.link)
                } label: {
                    Text("Personal word list")
                    Text("Names, products, and terms OpenBean should always spell accurately.")
                }
            } header: {
                Text("General")
            }

            AboutSection(updater: model.updater, settings: settings)
        }
        .formStyle(.grouped)
        .macQuietFormScroll()
    }

    private static func relaunchApp() {
        let pid = ProcessInfo.processInfo.processIdentifier
        let bundlePath = Bundle.main.bundlePath
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = [
            "-c",
            "for i in $(seq 1 30); do kill -0 \"$1\" 2>/dev/null || break; sleep 0.1; done; open \"$2\"",
            "_",
            "\(pid)",
            bundlePath,
        ]
        try? task.run()
        NSApp.terminate(nil)
    }
}

private struct MicrophoneTabSettings: View {
    @Bindable var settings: Settings
    let nav: Navigator

    var body: some View {
        ScrollViewReader { proxy in
            Form {
                VirtualMicSettingsSection(settings: settings)
                // Legacy built-in voice typing settings disabled.
                // VoiceSettingsSections(settings: settings)
            }
            .formStyle(.grouped)
            .macQuietFormScroll()
            .modifier(ScrollToSettingsAnchor(nav: nav, proxy: proxy))
        }
    }
}

private struct VirtualMicSettingsSection: View {
    @Bindable var settings: Settings

    var body: some View {
        Section {
            Toggle(isOn: $settings.virtualMicAutoDelete) {
                Text("Auto-clean temporary mic clips")
                Text("Removes only temporary files created while streaming to your Mac microphone.")
            }
            // Floating bottom HUD capsule disabled to avoid overlapping external voice apps.
            // Toggle(isOn: $settings.virtualMicShowHUD) {
            //     Text("Show live indicator capsule")
            //     Text("Displays a subtle waveform capsule at the bottom of your screen while an app uses the mic.")
            // }
            LabeledContent("Microphone gain") {
                HStack {
                    Slider(value: $settings.virtualMicGain, in: 1.0...3.0, step: 0.1).frame(width: 180)
                    Text(String(format: "%.1f×", settings.virtualMicGain)).monospacedDigit().frame(width: 44, alignment: .trailing)
                }
            }
        } header: {
            Text("OpenBean Microphone")
        }
    }
}

private struct IntelligenceTabSettings: View {
    let model: AppModel

    var body: some View {
        ScrollViewReader { proxy in
            Form {
                SpeechToTextSection(models: model.models, settings: model.settings)
                    .id(GeneralSettingsGroup.library.rawValue)

                MyVoiceSection(speakers: model.library.speakers)

                AISummariesSection(settings: model.settings, notes: model.library.notes)
                    .id(SettingsAnchor.cleanUp)
            }
            .formStyle(.grouped)
            .macQuietFormScroll()
            .modifier(ScrollToSettingsAnchor(nav: model.nav, proxy: proxy))
        }
    }
}

/// 统一「语音转文字」选择项（合并原来的引擎、模型、云端 API 三层心智）
@MainActor
private enum SpeechMode: Hashable {
    case local(LocalASRModel)
    case cloud

    static func current(for settings: Settings) -> SpeechMode {
        settings.transcriptionEngine == .cloudAPI ? .cloud : .local(settings.localASRModel)
    }

    func apply(to settings: Settings) {
        switch self {
        case let .local(model):
            settings.transcriptionEngine = .onDevice
            settings.localASRModel = model
        case .cloud:
            settings.transcriptionEngine = .cloudAPI
        }
    }
}

private struct SpeechToTextSection: View {
    let models: ModelStore
    @Bindable var settings: Settings
    @State private var confirmRemove = false
    @State private var testingASR = false
    @State private var asrTestResult: String?
    @State private var asrTestOK = false

    private var modeBinding: Binding<SpeechMode> {
        Binding(
            get: { SpeechMode.current(for: settings) },
            set: { asrTestResult = nil; $0.apply(to: settings) }
        )
    }

    private var asrPreset: CloudASRPreset? { CloudASRPreset.with(id: settings.cloudASRProvider) }

    var body: some View {
        Section {
            Picker("Transcription mode", selection: modeBinding) {
                Text("Standard · Fast & offline (240 MB)").tag(SpeechMode.local(.senseVoice))
                Text("High accuracy · Accents & meetings (776 MB)").tag(SpeechMode.local(.fireRedASR2))
                Text("Multilingual · 99 languages (1.04 GB)").tag(SpeechMode.local(.whisperTurbo))
                Divider()
                Text("Cloud transcription API…").tag(SpeechMode.cloud)
            }

            if settings.transcriptionEngine == .onDevice {
                localModelStatusRow(settings.localASRModel)
            } else {
                cloudASRFields
            }

            Toggle(isOn: $settings.autoTranscribe) {
                Text("Transcribe automatically after syncing")
                Text(settings.transcriptionEngine == .onDevice
                     ? "Runs privately on this Mac."
                     : "Sends synced audio to your chosen cloud API.")
            }
            Toggle(isOn: $settings.cleanTranscripts) {
                Text("Hide filler words when reading")
                Text("Removes fillers and repeats while keeping the original transcript intact.")
            }
        } header: {
            Text("Speech to text")
        } footer: {
            Text("Live captions always use lightweight SenseVoice. Larger models apply when transcribing synced recordings.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func localModelStatusRow(_ selected: LocalASRModel) -> some View {
        let modelState = models.state(for: selected)
        VStack(alignment: .leading, spacing: 6) {
            Text(selected.subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                switch modelState {
                case .checking:
                    ProgressView().controlSize(.small)
                    Text("Checking…").font(.caption).foregroundStyle(.secondary)
                case .missing:
                    Label("Not downloaded (\(selected.formattedSize()))", systemImage: "arrow.down.circle")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Download") { Task { await models.download(selected) } }
                        .controlSize(.small)
                case let .downloading(p):
                    ProgressView(value: p) {
                        Text("Downloading \(selected.displayName)… \(Int(p * 100))%")
                            .font(.caption)
                    }
                case .ready:
                    Label {
                        Text("Ready on this Mac").font(.caption)
                    } icon: {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    }
                    if selected != .senseVoice {
                        Spacer()
                        Button("Remove", role: .destructive) { confirmRemove = true }
                            .controlSize(.small)
                            .confirmationDialog("Remove \(selected.displayName)?", isPresented: $confirmRemove) {
                                Button("Remove model", role: .destructive) {
                                    models.remove(selected)
                                    settings.localASRModel = .senseVoice
                                }
                            } message: {
                                Text("Deletes the downloaded files from this Mac and switches back to SenseVoice.")
                            }
                    }
                case let .failed(e):
                    Label("Download failed: \(e)", systemImage: "xmark.octagon")
                        .font(.caption).foregroundStyle(.red).lineLimit(2)
                    Spacer()
                    Button("Retry") { Task { await models.download(selected) } }
                        .controlSize(.small)
                }
            }
        }
    }

    @ViewBuilder
    private var cloudASRFields: some View {
        Picker("Provider", selection: Binding(
            get: { settings.cloudASRProvider },
            set: { asrTestResult = nil; settings.selectCloudASRProvider($0) }
        )) {
            ForEach(CloudASRPreset.all) { preset in
                Text(preset.isCustom ? String(localized: "Custom endpoint") : preset.name).tag(preset.id)
            }
        }
        if let preset = asrPreset, preset.isCustom {
            TextField("Endpoint URL", text: $settings.cloudASREndpoint, prompt: Text("https://…/v1/audio/transcriptions"))
        }
        TextField("Model", text: $settings.cloudASRModel, prompt: Text("whisper-1"))
        SecureField("API key", text: $settings.cloudASRAPIKey)
        TextField("Language (optional)", text: $settings.cloudASRLanguage, prompt: Text("zh / en"))
        HStack(spacing: 8) {
            if testingASR {
                ProgressView().controlSize(.small)
            } else if let asrTestResult {
                Circle().fill(asrTestOK ? MacBeanTheme.sage : MacBeanTheme.signal).frame(width: 8, height: 8)
                Text(asrTestResult).font(.caption).foregroundStyle(asrTestOK ? MacBeanTheme.inkSecondary : MacBeanTheme.signal)
            }
            Spacer()
            Button("Test connection") { Task { await testASR() } }
                .disabled(testingASR)
        }
    }

    private func testASR() async {
        testingASR = true
        defer { testingASR = false }
        guard let url = settings.cloudASRURL else {
            asrTestOK = false
            asrTestResult = String(localized: "Not a valid URL. Start with https://.")
            return
        }
        #if DEMO || DEBUG
        if Flavor.isFake {
            asrTestOK = true
            asrTestResult = String(localized: "Connected.")
            return
        }
        #endif
        if let problem = await AudioUploadClient.testEndpoint(url, apiKey: settings.cloudASRAPIKey, onPhone: false) {
            asrTestOK = false
            asrTestResult = String(localized: "Connection failed: \(String(describing: problem))")
        } else {
            asrTestOK = true
            asrTestResult = String(localized: "Connected.")
        }
    }
}

// MARK: - 本机 LLM 自动探测（Ollama / LM Studio / llama-server）

struct DiscoveredLocalModel: Identifiable, Hashable, Sendable {
    let serverLabel: String
    let endpoint: String
    let model: String
    var id: String { "\(endpoint)|\(model)" }
}

@MainActor
enum LocalLLMScanner {
    static func scan() async -> [DiscoveredLocalModel] {
        #if DEMO || DEBUG
        if Flavor.isFake { return [] }
        #endif
        async let ollama = probeOllama()
        async let lmStudio = probeOpenAI(label: "LM Studio", endpoint: "http://127.0.0.1:1234/v1")
        async let llama = probeOpenAI(label: "llama-server", endpoint: "http://127.0.0.1:8092")
        return await (ollama + lmStudio + llama)
    }

    private static func directSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.connectionProxyDictionary = [kCFNetworkProxiesHTTPEnable as String: 0, kCFNetworkProxiesHTTPSEnable as String: 0]
        cfg.timeoutIntervalForRequest = 1.2
        cfg.timeoutIntervalForResource = 1.5
        return URLSession(configuration: cfg)
    }

    private static func probeOllama() async -> [DiscoveredLocalModel] {
        guard let url = URL(string: "http://127.0.0.1:11434/api/tags") else { return [] }
        let s = directSession()
        defer { s.finishTasksAndInvalidate() }
        guard let (d, r) = try? await s.data(for: URLRequest(url: url)),
              (r as? HTTPURLResponse)?.statusCode == 200,
              let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let list = obj["models"] as? [[String: Any]] else { return [] }
        return list.compactMap { entry in
            guard let name = entry["name"] as? String, !name.isEmpty else { return nil }
            return DiscoveredLocalModel(serverLabel: "Ollama", endpoint: "http://127.0.0.1:11434/v1", model: name)
        }
    }

    private static func probeOpenAI(label: String, endpoint: String) async -> [DiscoveredLocalModel] {
        let base = endpoint.hasSuffix("/v1") ? endpoint : endpoint + "/v1"
        guard let url = URL(string: base + "/models") else { return [] }
        let s = directSession()
        defer { s.finishTasksAndInvalidate() }
        guard let (d, r) = try? await s.data(for: URLRequest(url: url)),
              (r as? HTTPURLResponse)?.statusCode == 200,
              let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return [] }
        let ids = (obj["data"] as? [[String: Any]])?.compactMap { $0["id"] as? String }.filter { !$0.isEmpty } ?? []
        if ids.isEmpty {
            return label == "llama-server" ? [DiscoveredLocalModel(serverLabel: label, endpoint: endpoint, model: "local")] : []
        }
        return ids.map { DiscoveredLocalModel(serverLabel: label, endpoint: endpoint, model: $0) }
    }
}

/// 统一的 Mac AI 引擎选项
@MainActor
enum MacAIEngineChoice: Hashable {
    case onDevice
    case local
    case preset(String)
    case off

    static func current(for settings: Settings) -> MacAIEngineChoice {
        switch settings.llmChoice {
        case .onDevice: return .onDevice
        case .none: return .off
        case .service:
            if let p = CloudPreset.with(id: settings.cloudProvider), !p.isCustom {
                return .preset(p.id)
            }
            if let u = URL(string: settings.polishEndpoint.trimmingCharacters(in: .whitespacesAndNewlines)),
               u.host != nil, LLMService.isLocal(u) {
                return .local
            }
            if settings.cloudProvider == CloudPreset.custom.id {
                return .preset(CloudPreset.custom.id)
            }
            if let u = URL(string: settings.polishEndpoint.trimmingCharacters(in: .whitespacesAndNewlines)),
               let host = u.host?.lowercased(),
               let matched = CloudPreset.all.first(where: { !$0.isCustom && URL(string: $0.endpoint)?.host?.lowercased() == host }) {
                return .preset(matched.id)
            }
            return .preset(CloudPreset.custom.id)
        }
    }

    func apply(to settings: Settings) {
        switch self {
        case .onDevice:
            settings.llmChoiceStored = LLMChoice.onDevice.rawValue
        case .off:
            settings.llmChoiceStored = LLMChoice.none.rawValue
        case .local:
            settings.llmChoiceStored = LLMChoice.service.rawValue
            settings.cloudProvider = CloudPreset.custom.id
            if let u = URL(string: settings.polishEndpoint), LLMService.isLocal(u), u.host != nil {
                return
            }
            settings.polishEndpoint = "http://127.0.0.1:11434/v1"
        case let .preset(id):
            settings.llmChoiceStored = LLMChoice.service.rawValue
            settings.selectProvider(id)
        }
    }
}

private struct AISummariesSection: View {
    @Bindable var settings: Settings
    let notes: NoteService
    @State private var showAdvanced = false
    @State private var checking = false
    @State private var testMessage: String?
    @State private var testOK = false
    @State private var discovered: [DiscoveredLocalModel] = []
    @State private var scanning = false

    private var engineBinding: Binding<MacAIEngineChoice> {
        Binding(
            get: { MacAIEngineChoice.current(for: settings) },
            set: {
                testMessage = nil
                $0.apply(to: settings)
                if $0 == .local { Task { await scanLocal() } }
            }
        )
    }

    private var activeChoice: MacAIEngineChoice { MacAIEngineChoice.current(for: settings) }

    var body: some View {
        Section {
            Picker("AI engine", selection: engineBinding) {
                Text("Apple Intelligence (On-device)").tag(MacAIEngineChoice.onDevice)
                Text("Local model (Ollama / LM Studio)").tag(MacAIEngineChoice.local)
                Divider()
                ForEach(CloudPreset.all.filter { !$0.isCustom }) { preset in
                    Text(preset.name).tag(MacAIEngineChoice.preset(preset.id))
                }
                Text("Custom OpenAI-compatible…").tag(MacAIEngineChoice.preset(CloudPreset.custom.id))
                Divider()
                Text("Off (Copy to AI manually)").tag(MacAIEngineChoice.off)
            }

            engineDetail

            Toggle(isOn: $settings.heartMode) {
                Text("Daily recap in Today")
                Text("Automatically groups each day into conversations, highlights, and to-dos.")
            }
            Toggle(isOn: $settings.summarizeRecordings) {
                Text("Auto-summarize each recording")
                Text("Writes a short title, summary, and action items after transcription.")
            }

            Button {
                withAnimation(.easeOut(duration: 0.16)) {
                    showAdvanced.toggle()
                }
            } label: {
                HStack {
                    Text("Advanced")
                        .foregroundStyle(MacBeanTheme.ink)
                    Spacer()
                    Image(systemName: showAdvanced ? "chevron.down" : "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .macPointerCursor()

            if showAdvanced {
                Picker("Long-recording chunk size", selection: $settings.llmChunkBudget) {
                    Text("Auto").tag(0)
                    Text("Compact (2,000 tokens)").tag(2000)
                    Text("Balanced (4,000 tokens)").tag(4000)
                    Text("Large (8,000 tokens)").tag(8000)
                    Text("Extra large (16,000 tokens)").tag(16000)
                }
                Toggle(isOn: $settings.heartRecordingNotes) {
                    Text("Also save a Markdown note per recording")
                }
                LabeledContent("Notes folder") {
                    HStack(spacing: 8) {
                        Text(settings.notesFolder.isEmpty ? String(localized: "Not chosen") : (settings.notesFolder as NSString).abbreviatingWithTildeInPath)
                            .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        Button("Choose…") { notes.chooseFolder() }
                        Button("Show in Finder") { if let d = notes.notesFolder { NSWorkspace.shared.open(d) } }
                            .disabled(notes.notesFolder == nil)
                    }
                }
                LabeledContent("Daily summary subfolder") {
                    TextField("Diary", text: $settings.diaryFolder, prompt: Text("Diary"))
                        .labelsHidden().frame(maxWidth: 180)
                }
            }
        } header: {
            Text("AI summaries & polishing")
        } footer: {
            Text(settings.llmDisclosure.sentence)
                .font(.caption).foregroundStyle(.secondary)
        }
        .onChange(of: settings.polishEndpoint) { testMessage = nil }
        .onChange(of: settings.polishAPIKey) { testMessage = nil }
        .onChange(of: settings.polishModel) { testMessage = nil }
        .task {
            if activeChoice == .local { await scanLocal() }
        }
    }

    @ViewBuilder
    private var engineDetail: some View {
        switch activeChoice {
        case .onDevice:
            let availability = OnDeviceLLM.availability
            HStack(spacing: 8) {
                Circle()
                    .fill(availability.isAvailable ? MacBeanTheme.sage : MacBeanTheme.ochre)
                    .frame(width: 8, height: 8)
                Text(availability.isAvailable
                     ? String(localized: "Ready on this Mac — no API key needed.")
                     : macOnDeviceUnavailableText(availability))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .off:
            Text("You can still use “Copy for AI” on any recording or day to paste into ChatGPT or any assistant.")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .local:
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(scanning ? String(localized: "Scanning local servers…")
                         : (discovered.isEmpty ? String(localized: "No running Ollama / LM Studio model detected yet.")
                            : String(localized: "Detected on this Mac:")))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Scan") { Task { await scanLocal() } }
                        .controlSize(.small)
                        .disabled(scanning)
                }
                if !discovered.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(discovered) { item in
                                let selected = settings.polishEndpoint == item.endpoint && settings.polishModel == item.model
                                Button {
                                    settings.llmChoiceStored = LLMChoice.service.rawValue
                                    settings.cloudProvider = CloudPreset.custom.id
                                    settings.polishEndpoint = item.endpoint
                                    settings.polishModel = item.model
                                    testMessage = nil
                                } label: {
                                    Text("\(item.serverLabel) · \(item.model)")
                                        .font(.caption.weight(selected ? .semibold : .regular))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 4)
                                        .background(Capsule().fill(selected ? MacBeanTheme.accent.opacity(0.16) : MacBeanTheme.well))
                                        .foregroundStyle(selected ? MacBeanTheme.accent : MacBeanTheme.ink)
                                }
                                .buttonStyle(.plain)
                                .macPointerCursor()
                            }
                        }
                    }
                }
            }
            TextField("Service address", text: $settings.polishEndpoint, prompt: Text("http://127.0.0.1:11434/v1"))
            TextField("Model", text: $settings.polishModel, prompt: Text("qwen3:27b"))
            connectionTestRow
        case let .preset(id):
            if let preset = CloudPreset.with(id: id) {
                if preset.isCustom {
                    TextField("Service address", text: $settings.polishEndpoint, prompt: Text("https://…/v1"))
                }
                SecureField("API key", text: $settings.polishAPIKey,
                            prompt: Text(preset.isCustom ? "Only needed for cloud services" : "Paste your API key"))
                TextField("Model", text: $settings.polishModel,
                          prompt: Text(preset.models.first ?? "model-name"))
                connectionTestRow
            }
        }
    }

    private var connectionTestRow: some View {
        HStack(spacing: 8) {
            if checking {
                ProgressView().controlSize(.small)
            } else if let testMessage {
                Circle().fill(testOK ? MacBeanTheme.sage : MacBeanTheme.ochre).frame(width: 8, height: 8)
                Text(testMessage).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer()
            Button("Test connection") { Task { await check() } }
                .disabled(checking)
        }
    }

    private func scanLocal() async {
        scanning = true
        discovered = await LocalLLMScanner.scan()
        scanning = false
    }

    private func check() async {
        #if DEMO || DEBUG
        if Flavor.isFake {
            testOK = true
            testMessage = String(localized: "Connected")
            return
        }
        #endif
        guard let svc = settings.llmService else {
            testOK = false
            testMessage = String(localized: "Enter a valid server address first.")
            return
        }
        checking = true
        let problem = await LLMConnectionTest.run(svc, onPhone: false)
        checking = false
        if let problem {
            testOK = false
            testMessage = llmProblemText(problem)
        } else {
            testOK = true
            testMessage = String(localized: "Connected")
        }
    }
}

func macOnDeviceUnavailableText(_ a: OnDeviceAvailability) -> String {
    switch a {
    case .available: return String(localized: "Ready on this Mac — no API key needed.")
    case .appleIntelligenceOff: return String(localized: "Turn on Apple Intelligence in System Settings to use the on-device model.")
    case .modelNotReady: return String(localized: "Apple Intelligence is still preparing the on-device model.")
    case .deviceNotEligible: return String(localized: "This Mac doesn't support Apple Intelligence. Choose a local or cloud model.")
    case .unsupportedOS: return String(localized: "Requires macOS 26 or later. Choose a local or cloud model.")
    }
}

func llmProblemText(_ p: LLMConnectionProblem) -> String {
    switch p {
    case .invalidAddress: return String(localized: "Invalid server address.")
    case .pointsToThisDevice: return String(localized: "Server address points to this device.")
    case .needsHTTPS: return String(localized: "Public addresses must use https://.")
    case .badKey: return String(localized: "The API key was rejected.")
    case .noCredit: return String(localized: "API account has insufficient credit.")
    case .rateLimited: return String(localized: "Too many requests. Try again shortly.")
    case let .modelNotFound(suggestions):
        if suggestions.isEmpty { return String(localized: "Model not found on server.") }
        return String(localized: "Model not found. Try: \(suggestions.joined(separator: ", "))")
    case .offline: return String(localized: "No internet connection.")
    case .localNetwork: return String(localized: "Local server is unreachable.")
    case .cannotFindHost: return String(localized: "Could not find host.")
    case .cannotConnect: return String(localized: "Could not connect to server.")
    case .timedOut: return String(localized: "Connection timed out.")
    case .secureConnection: return String(localized: "Secure connection failed.")
    case let .server(code): return String(localized: "Server error (HTTP \(code)).")
    case let .unexpected(code): return String(localized: "Unexpected response (HTTP \(code)).")
    case let .other(msg): return msg
    }
}

private struct SyncPrivacyTabSettings: View {
    let model: AppModel

    var body: some View {
        @Bindable var settings = model.settings
        Form {
            Section {
                Toggle(isOn: settings.mode.autoSyncLocked ? .constant(true) : $settings.autoSync) {
                    Text("Sync automatically")
                    Text("Transfers new recordings when your bean connects or returns to its case.")
                }
                .disabled(settings.mode.autoSyncLocked)

                // Legacy built-in voice typing clip cleanup disabled (virtual mic cleanup lives in Microphone settings).
                // Toggle(isOn: $settings.deleteDictationAudio) {
                //     Text("Auto-delete voice typing clips from bean")
                //     Text("Only temporary clips created for voice typing are removed.")
                // }

                Toggle(isOn: $settings.heartDeleteFromRecorder) {
                    Text("Remove synced recordings from bean")
                    Text("Only deleted after the copy on this Mac is verified complete.")
                }
            } header: {
                Text("Bean sync")
            }

            Section {
                Picker(selection: $settings.heartAudioRetention) {
                    Text("Delete after transcription").tag(AudioRetention.afterTranscription)
                    Text("7 days").tag(AudioRetention.sevenDays)
                    Text("Keep").tag(AudioRetention.forever)
                } label: {
                    Text("Keep audio on this Mac")
                    Text("Transcripts and summaries are always kept.")
                }
                .onChange(of: settings.heartAudioRetention) { _, r in
                    Log.write("本机音频保留改为 \(r.rawValue)")
                    model.library.applyAudioRetention()
                }

                Toggle(isOn: $settings.heartAgentTranscripts) {
                    Text("Allow AI assistants to read full transcripts")
                    Text("When off, assistants only receive summaries and daily highlights.")
                }
            } header: {
                Text("Privacy")
            }

            WebhookUploadSection(settings: settings, uploads: model.uploads)
        }
        .formStyle(.grouped)
        .macQuietFormScroll()
    }
}

private struct AssistantsTabSettings: View {
    var body: some View {
        Form {
            AgentSettingsSection()
                .id(GeneralSettingsGroup.agents.rawValue)
        }
        .formStyle(.grouped)
        .macQuietFormScroll()
    }
}

// MARK: - 兼容旧引用

struct VoiceTypingSettings: View {
    @Bindable var settings: Settings
    let nav: Navigator

    var body: some View {
        MicrophoneTabSettings(settings: settings, nav: nav)
    }
}

/// 触发、输出、停顿（已停用：OpenBean 仅作为虚拟麦克风输入源）
/*
private struct VoiceSettingsSections: View {
    @Bindable var settings: Settings
    @State private var trusted = Typist.trusted
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        Section("Trigger") {
            Picker("Bean button", selection: $settings.beanButtonAction) {
                ForEach(BeanButtonAction.allCases) { action in
                    Text(action.label).tag(action)
                }
            }
            if settings.beanButtonAction == .macShortcut {
                Picker("Mac shortcut to press", selection: $settings.externalVoiceShortcut) {
                    ForEach(ExternalVoiceShortcut.allCases) { sc in
                        Text(verbatim: sc.label).tag(sc)
                    }
                }
            }
            Picker("Keyboard shortcut", selection: $settings.hotkey) {
                ForEach(Hotkey.Preset.allCases) { Text($0.label).tag($0) }
            }
            if settings.hotkey == .custom { ShortcutRecorder(settings: settings) }
            Toggle(isOn: $settings.readySound) {
                Text("Play a subtle ready chime")
                Text("Sounds softly when OpenBean begins listening.")
            }
        }

        Section("Output") {
            Toggle(isOn: $settings.typeIntoApp) {
                Text("Type into the active app")
                Text("Needs Accessibility permission. When off, the text is copied to the clipboard.")
            }
            if settings.typeIntoApp {
                HStack(spacing: 8) {
                    Circle().fill(trusted ? Color.green : .orange).frame(width: 8, height: 8)
                    Text(trusted ? "Accessibility permission granted" : "Needs Accessibility permission")
                        .foregroundStyle(trusted ? .secondary : .primary)
                    Spacer()
                    Button("Open System Settings") { Typist.requestTrust(); Typist.openAccessibilitySettings() }
                        .buttonStyle(.link)
                }
            }
            Toggle(isOn: $settings.keepHistory) {
                Text("Keep voice typing history on this Mac")
                Text("Shown on the Voice typing page and in Today")
            }
        }
        .onReceive(tick) { _ in trusted = Typist.trusted }

        Section {
            SliderRow(title: "End a phrase after a pause of", value: $settings.sentencePause, range: 0.4...1.5)
            SliderRow(title: "New paragraph after a pause of", value: $settings.paragraphGap, range: 1.0...5.0)
            PauseTimeline(phrase: settings.sentencePause, paragraph: settings.paragraphGap)
        } header: {
            Text("Pauses and layout")
        } footer: {
            Text("A too-short phrase pause chops sentences and hurts accuracy. Restart OpenBean after changing it.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
*/

/// 停顿时间轴：多久定稿、哪段算逗号、哪段算句号、多久换段
private struct PauseTimeline: View {
    let phrase: Double
    let paragraph: Double

    var body: some View {
        let comma = 0.3
        let period = max(paragraph - phrase - comma, 0.2)
        let tail = 0.8
        GeometryReader { geo in
            let total = phrase + comma + period + tail
            let w = geo.size.width / total
            HStack(spacing: 0) {
                segment(Text("\(phrase, specifier: "%.1f") s · phrase"), width: phrase * w, color: MacBeanTheme.slate.opacity(0.55))
                segment(Text("comma"), width: comma * w, color: MacBeanTheme.accent.opacity(0.55))
                segment(Text("full stop"), width: period * w, color: MacBeanTheme.accent.opacity(0.78))
                segment(Text("\(paragraph, specifier: "%.1f") s · new paragraph"), width: tail * w, color: MacBeanTheme.accent, emphasis: true)
            }
        }
        .frame(height: 30)
        .accessibilityElement(children: .combine)
    }

    private func segment(_ label: Text, width: CGFloat, color: Color, emphasis: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Rectangle().fill(color).frame(height: 3)
            label.font(.caption2).foregroundStyle(emphasis ? Color.accentColor : .secondary)
                .lineLimit(1).fixedSize()
        }
        .frame(width: width, alignment: .leading)
    }
}

struct SliderRow: View {
    let title: LocalizedStringKey
    @Binding var value: Double
    let range: ClosedRange<Double>
    var body: some View {
        LabeledContent(title) {
            HStack {
                Slider(value: $value, in: range, step: 0.1).frame(width: 180)
                Text("\(value, specifier: "%.1f") s").monospacedDigit().frame(width: 44, alignment: .trailing)
            }
        }
    }
}

// MARK: - 润色（语音输入页；心力模式的日记和段摘要也用这里设的大模型服务）

// CleanUpSettingsSections removed: unified into AISummariesSection above.

// MARK: - 录音豆页里的设置（同步、从设备删除）

struct RecorderSettingsSections: View {
    @Bindable var settings: Settings

    var body: some View {
        let heart = settings.mode.callsDeviceHeartBean
        Section {
            // 心力模式下固定自动同步：开关锁住、显示为开（关掉心力模式后回到用户自己的选择）
            Toggle(isOn: settings.mode.autoSyncLocked ? .constant(true) : $settings.autoSync) {
                Text("Sync new recordings automatically")
                if settings.mode.autoSyncLocked {
                    Text("Always on in Heart mode")
                } else {
                    Text("Over Bluetooth, when the recorder connects or goes back in its case")
                }
            }
            .disabled(settings.mode.autoSyncLocked)
        } header: {
            Text("Sync")
        } footer: {
            Text("Large recordings can be fetched over the recorder's own Wi‑Fi: OpenBean offers it in the toolbar while a long sync is running.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .id(SettingsAnchor.recorderSync)

        Section("Deleting from the device") {
            Toggle(isOn: $settings.deleteDictationAudio) {
                if heart {
                    Text("Delete voice-typing audio from the Heart bean")
                } else {
                    Text("Delete voice-typing audio from the recorder")
                }
                Text("Only files OpenBean created for voice typing are deleted. Deleted audio can't be recovered.")
            }
            if heart {
                // 心力模式的「同步后从心力豆删除」在心力模式页的设置里
                LabeledContent {
                    Button("Heart mode settings…") { AppModel.shared.nav.open(.heart) }
                } label: {
                    Text(settings.heartDeleteFromRecorder ? "Recordings are deleted from the Heart bean after they're synced"
                                                          : "Recordings stay on the Heart bean after they're synced")
                    Text("Set in Heart mode.")
                }
            }
        }
    }
}

// MARK: - 设置页（侧栏底部）：录音库和笔记、Agent、语音模型、更新和关于

// MARK: - 兼容旧引用：GeneralSettingsPage

struct GeneralSettingsPage: View {
    let model: AppModel

    var body: some View {
        SettingsWindowView(model: model)
    }
}

/// 转写引擎（本机 vs 云端）与 Webhook 自动上传拆分为清晰的两个独立 Section
private struct CloudASRSection: View {
    @Bindable var settings: Settings
    @State private var testingASR = false
    @State private var asrTestResult: String?
    @State private var asrTestOK = false

    private var asrPreset: CloudASRPreset? { CloudASRPreset.with(id: settings.cloudASRProvider) }

    var body: some View {
        Section {
            Picker("Engine", selection: $settings.transcriptionEngine) {
                Text("On-device (Private)").tag(TranscriptionEngine.onDevice)
                Text("Cloud transcription").tag(TranscriptionEngine.cloudAPI)
            }
            if settings.transcriptionEngine == .cloudAPI {
                Picker("Provider", selection: Binding(
                    get: { settings.cloudASRProvider },
                    set: { asrTestResult = nil; settings.selectCloudASRProvider($0) }
                )) {
                    ForEach(CloudASRPreset.all) { preset in
                        Text(preset.isCustom ? String(localized: "Custom endpoint") : preset.name).tag(preset.id)
                    }
                }
                if let preset = asrPreset, preset.isCustom {
                    TextField("Endpoint URL", text: $settings.cloudASREndpoint, prompt: Text("https://…/v1/audio/transcriptions"))
                }
                TextField("Model", text: $settings.cloudASRModel, prompt: Text("whisper-1"))
                SecureField("API key", text: $settings.cloudASRAPIKey)
                TextField("Language (optional)", text: $settings.cloudASRLanguage, prompt: Text("zh / en"))
                HStack(spacing: 8) {
                    if testingASR {
                        ProgressView().controlSize(.small)
                    } else if let asrTestResult {
                        Circle().fill(asrTestOK ? MacBeanTheme.sage : MacBeanTheme.signal).frame(width: 8, height: 8)
                        Text(asrTestResult).font(.caption).foregroundStyle(asrTestOK ? MacBeanTheme.inkSecondary : MacBeanTheme.signal)
                    }
                    Spacer()
                    Button("Test connection") { Task { await testASR() } }
                        .disabled(testingASR)
                }
            }
        } header: {
            Text("Speech engine")
        } footer: {
            Text("On-device recognition works completely offline. Cloud API keys are kept securely in Keychain.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func testASR() async {
        testingASR = true
        defer { testingASR = false }
        guard let url = settings.cloudASRURL else {
            asrTestOK = false
            asrTestResult = String(localized: "Not a valid URL. Start with https://.")
            return
        }
        #if DEMO || DEBUG
        if Flavor.isFake {
            asrTestOK = true
            asrTestResult = String(localized: "Connected.")
            return
        }
        #endif
        if let problem = await AudioUploadClient.testEndpoint(url, apiKey: settings.cloudASRAPIKey, onPhone: false) {
            asrTestOK = false
            asrTestResult = String(localized: "Connection failed: \(String(describing: problem))")
        } else {
            asrTestOK = true
            asrTestResult = String(localized: "Connected.")
        }
    }
}

private struct WebhookUploadSection: View {
    @Bindable var settings: Settings
    let uploads: UploadService
    @State private var testingWebhook = false
    @State private var webhookTestResult: String?
    @State private var webhookTestOK = false

    var body: some View {
        Section {
            Toggle(isOn: $settings.webhookUploadEnabled) {
                Text("Auto-upload synced recordings")
                Text("Sends audio and metadata to your personal server or webhook.")
            }
            if settings.webhookUploadEnabled {
                TextField("Webhook URL", text: $settings.webhookEndpoint, prompt: Text("https://my-server.example.com/upload"))
                SecureField("Bearer token (optional)", text: $settings.webhookToken)
                Toggle("Wait for transcript before uploading", isOn: $settings.webhookIncludeTranscript)
                HStack(spacing: 8) {
                    if testingWebhook {
                        ProgressView().controlSize(.small)
                    } else if let webhookTestResult {
                        Circle().fill(webhookTestOK ? MacBeanTheme.sage : MacBeanTheme.signal).frame(width: 8, height: 8)
                        Text(webhookTestResult).font(.caption).foregroundStyle(webhookTestOK ? MacBeanTheme.inkSecondary : MacBeanTheme.signal)
                    }
                    Spacer()
                    Button("Test endpoint") { Task { await testWebhook() } }
                        .disabled(testingWebhook)
                }
            }
            if uploads.uploadedCount > 0 || uploads.pendingCount > 0 || uploads.failedCount > 0 {
                HStack(spacing: 14) {
                    Text("Uploaded: \(uploads.uploadedCount)").monospacedDigit()
                    Text("Queued: \(uploads.pendingCount)").monospacedDigit()
                    if uploads.failedCount > 0 {
                        Text("Failed: \(uploads.failedCount)").monospacedDigit().foregroundStyle(MacBeanTheme.signal)
                    }
                    Spacer()
                    if uploads.failedCount > 0 {
                        Button("Retry failed") { uploads.retryAllFailed() }
                            .controlSize(.small)
                    } else if uploads.pendingCount > 0 {
                        Button("Upload now") { uploads.scheduleDrain() }
                            .controlSize(.small)
                            .disabled(uploads.isRunning)
                    }
                }
                .font(.caption)
                .foregroundStyle(MacBeanTheme.inkSecondary)
            }
        } header: {
            Text("Personal server / Webhook")
        } footer: {
            Text("Local audio is always kept until upload completes.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func testWebhook() async {
        testingWebhook = true
        defer { testingWebhook = false }
        guard let url = settings.webhookURL else {
            webhookTestOK = false
            webhookTestResult = String(localized: "Not a valid URL. Start with https://.")
            return
        }
        #if DEMO || DEBUG
        if Flavor.isFake {
            webhookTestOK = true
            webhookTestResult = String(localized: "Server is reachable.")
            return
        }
        #endif
        if let problem = await AudioUploadClient.testEndpoint(url, apiKey: settings.webhookToken, onPhone: false) {
            webhookTestOK = false
            webhookTestResult = String(localized: "Connection failed: \(String(describing: problem))")
        } else {
            webhookTestOK = true
            webhookTestResult = String(localized: "Server is reachable.")
        }
    }
}

/// 版本、更新、源代码、日志
private struct AboutSection: View {
    @Bindable var updater: Updater
    @Bindable var settings: Settings

    private var version: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let short = info["CFBundleShortVersionString"] as? String ?? ""
        let build = info["CFBundleVersion"] as? String ?? ""
        return build.isEmpty ? short : "\(short) (\(build))"
    }

    var body: some View {
        Section("OpenBean") {
            LabeledContent("Version") {
                HStack {
                    Text(version).textSelection(.enabled)
                    Button("Check now") { updater.check() }
                        .disabled(!updater.canCheck)
                }
            }
            Toggle("Automatically check for updates", isOn: $updater.automaticallyChecks)
                .disabled(!Flavor.updates)
            Toggle(isOn: $settings.alwaysShowInDock) {
                Text("Always show in Dock")
                Text("When off, OpenBean appears in the Dock and menu bar only while its window is open, and stays quietly in the status bar when closed.")
            }
            HStack(spacing: 16) {
                Link("Source code and protocol notes", destination: URL(string: "https://github.com/imraywang/openbean")!)
                Button("Open log") { NSWorkspace.shared.open(AppPaths.log) }
                    .buttonStyle(.link)
            }
            // 菜单栏图标左键直接打开主窗口，菜单要右键才出来：这里也放一个退出，不知道右键的人也能退出
            LabeledContent {
                Button("Quit OpenBean") { NSApp.terminate(nil) }
            } label: {
                Text("OpenBean keeps running in the menu bar after you close this window. Right-click its icon for the menu.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}

struct ModelStatusRow: View {
    let models: ModelStore
    var body: some View {
        HStack {
            switch models.state {
            case .checking:
                ProgressView().controlSize(.small); Text("Checking…")
            case .missing:
                Label("Not downloaded (about 240 MB)", systemImage: "arrow.down.circle")
                Spacer()
                Button("Download") { Task { await models.download() } }
            case let .downloading(p):
                ProgressView(value: p) { Text("Downloading speech models… \(Int(p * 100))%") }
            case .ready:
                // 「正常」统一画法：绿色的图标，文字照常
                Label {
                    Text("SenseVoice and voice activity models are ready")
                } icon: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                }
            case let .failed(e):
                Label("Download failed: \(e)", systemImage: "xmark.octagon").foregroundStyle(.red)
                Spacer()
                Button("Retry") { Task { await models.download() } }
            }
        }
    }
}

private struct LocalASRModelPicker: View {
    let models: ModelStore
    @Bindable var settings: Settings
    @State private var confirmRemove = false

    private var selected: LocalASRModel { settings.localASRModel }
    private var modelState: ModelStore.State { models.state(for: selected) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Recognition model", selection: $settings.localASRModel) {
                ForEach(LocalASRModel.allCases) { m in
                    Text("\(m.displayName) (\(m.formattedSize()))").tag(m)
                }
            }
            Text(selected.subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
            if selected != .senseVoice {
                HStack(spacing: 10) {
                    switch modelState {
                    case .checking:
                        ProgressView().controlSize(.small)
                        Text("Checking…").font(.caption).foregroundStyle(.secondary)
                    case .missing:
                        Label("Not downloaded (\(selected.formattedSize()))", systemImage: "arrow.down.circle")
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("Download") { Task { await models.download(selected) } }
                            .controlSize(.small)
                    case let .downloading(p):
                        ProgressView(value: p) {
                            Text("Downloading \(selected.displayName)… \(Int(p * 100))%")
                                .font(.caption)
                        }
                    case .ready:
                        Label {
                            Text("Ready on this Mac")
                                .font(.caption)
                        } icon: {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        }
                        Spacer()
                        Button("Remove", role: .destructive) { confirmRemove = true }
                            .controlSize(.small)
                            .confirmationDialog("Remove \(selected.displayName)?", isPresented: $confirmRemove) {
                                Button("Remove model", role: .destructive) {
                                    models.remove(selected)
                                    settings.localASRModel = .senseVoice
                                }
                            } message: {
                                Text("Deletes the downloaded files from this Mac and switches back to SenseVoice.")
                            }
                    case let .failed(e):
                        Label("Download failed: \(e)", systemImage: "xmark.octagon")
                            .font(.caption).foregroundStyle(.red).lineLimit(2)
                        Spacer()
                        Button("Retry") { Task { await models.download(selected) } }
                            .controlSize(.small)
                    }
                }
            }
        }
    }
}

/// 录一个自定义快捷键：点按钮后按下组合键；Esc 取消。录的时候先停掉现有快捷键，免得它被触发
struct ShortcutRecorder: View {
    @Bindable var settings: Settings
    @State private var recording = false
    @State private var monitor: Any?
    @State private var hint: String?

    var body: some View {
        LabeledContent {
            HStack(spacing: 8) {
                if let hint { Text(hint).font(.caption).foregroundStyle(.secondary) }
                Button(recording ? String(localized: "Press the shortcut…")
                                 : (settings.hotkeyCustom?.label ?? String(localized: "Record shortcut"))) {
                    recording ? stop() : start()
                }
            }
        } label: {
            Text("Custom shortcut")
            Text("Click, then press the keys. Use ⌘, ⌥ or ⌃ with a key, or an F key on its own. Esc cancels.")
        }
        .onDisappear { stop() }
    }

    private func start() {
        recording = true
        hint = nil
        Hotkey.shared.register(nil)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if Int(e.keyCode) == kVK_Escape { stop(); return nil }
            guard let combo = Hotkey.Combo(event: e) else {
                hint = String(localized: "Add ⌘, ⌥ or ⌃")
                return nil
            }
            // 先试着注册：被系统或别的 App 占用就不保存
            if Hotkey.shared.register((combo.code, combo.mods)) {
                settings.hotkeyCustom = combo
                stop()
            } else {
                hint = String(localized: "\(combo.label) is taken by another app")
            }
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard recording else { return }
        recording = false
        Hotkey.shared.register(settings.hotkeyKey)
    }
}
