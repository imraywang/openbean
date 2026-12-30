// SPDX-License-Identifier: Apache-2.0

import OpenBeanLibrary
import OpenBeanVoice
import SwiftUI
import UIKit

/// 一条录音：信息、摘要卡片、重点标记、按段落的转写（点句子从那里播，正在播的那句标亮并跟着滚动），底部是播放器
struct RecordingDetail: View {
    private enum PendingAIAction { case summarize, polish }

    let library: LibraryStore
    let id: UInt32
    /// 从搜索点进来：转写里标出这个词，并滚到第一处
    var query = ""

    @State private var renaming = false
    @State private var newTitle = ""
    @State private var confirmDelete = false
    @State private var follow = true
    @State private var scrolledToHit = false
    @State private var showPolished = false
    @State private var showingAISetup = false
    @State private var pendingAIAction: PendingAIAction?
    @State private var editingSpeaker: Int?
    @State private var speakerDraft = ""
    @State private var copiedBanner: String?
    @Environment(\.dismiss) private var dismiss

    private var playback: Playback { Playback.shared }
    private var recording: Recording? { library.recordings.first { $0.id == id && !$0.isDictation } }
    private var heart: Bool { library.settings.mode.callsDeviceHeartBean }

    var body: some View {
        if let r = recording {
            content(r)
        } else {
            ContentUnavailableView("Recording deleted", systemImage: "trash", description: Text("This recording is no longer on this iPhone."))
        }
    }

    private func content(_ r: Recording) -> some View {
        let segs = r.transcribed ? library.transcript(r.id) : []
        // 每句显示的文字（干净版或原文，跟着设置）；下标和 segs 一一对应
        let shown = r.transcribed ? library.readingLines(r.id) : []
        let marks = r.downloaded ? library.marks(r.id) : []
        let fieldNotes = library.fieldNotes(r.id)
        let active = playback.id == r.id
        let current = active && (playback.playing || playback.time > 0) ? Self.segment(at: playback.time, in: segs) : nil
        let sections = TranscriptLayout(segs, conversations: r.transcribed ? library.conversations.conversations(r.id) : [])
        return ScrollViewReader { proxy in
            List {
                header(r)
                SummaryCard(library: library, recording: r)
                if !fieldNotes.isEmpty { fieldNotesSection(r, notes: fieldNotes) }
                if !marks.isEmpty { marksSection(r, marks: marks, segs: segs, shown: shown) }
                transcriptSection(r, segs: segs, shown: shown, sections: sections, marks: marks, current: current)
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(BeanTheme.canvas.ignoresSafeArea())
            .scrollEdgeEffectStyle(.soft, for: .all)
            .environment(\.openURL, OpenURLAction { url in handle(url, segs: segs) })
            .onChange(of: current.flatMap { sections.paragraph(containing: $0) }) { _, p in
                guard follow, playback.playing, let p else { return }
                withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(ParagraphID(index: p), anchor: .center) }
            }
            .task(id: r.id) {
                scrollToHit(segs: segs, sections: sections, proxy: proxy)
            }
            .safeAreaInset(edge: .bottom) {
                if Playback.hasAudio(r) {
                    PlayerBar(recording: r, marks: marks, follow: $follow)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 4)
                }
            }
        }
        .navigationTitle(library.listTitle(r))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar(r) }
        .toolbar(.hidden, for: .tabBar)
        .onAppear {
            MobileRouter.shared.detailPlayerCount += 1
            if Playback.hasAudio(r) { playback.open(r, library: library) }
            demoPlay(r)
        }
        .onDisappear {
            MobileRouter.shared.detailPlayerCount = max(0, MobileRouter.shared.detailPlayerCount - 1)
            if playback.id == r.id && !playback.playing && playback.time == 0 {
                playback.forget([r.id])
            }
        }
        .alert("Rename recording", isPresented: $renaming) {
            TextField("Title", text: $newTitle)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                let t = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                library.rename(r.id, to: t)
                if let r = recording { playback.retitle(r) }
            }
        } message: {
            Text("Leave it empty to show the date and time.")
        }
        .confirmationDialog("Delete this recording from this iPhone?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                playback.forget([r.id])
                library.deleteLocal(r.id)
                dismiss()
            }
        } message: {
            Text(DeleteText.message([r], heart: heart))
        }
        .sheet(isPresented: $showingAISetup) {
            MobileQuickAISetupSheet(
                settings: library.settings,
                onConfigured: {
                    switch pendingAIAction {
                    case .polish:
                        library.notes.polish(r.id)
                        showPolished = true
                    case .summarize:
                        library.notes.summarize(r.id)
                    case nil:
                        break
                    }
                    pendingAIAction = nil
                },
                onCopyForAI: {
                    UIPasteboard.general.string = library.markdown(r.id)
                    copiedBanner = String(localized: "Copied for AI")
                }
            )
        }
        .alert("Rename speaker", isPresented: Binding(
            get: { editingSpeaker != nil },
            set: { if !$0 { editingSpeaker = nil } }
        )) {
            TextField(
                editingSpeaker == 0 ? String(localized: "Me") : String(localized: "Speaker \(editingSpeaker ?? 1)"),
                text: $speakerDraft
            )
            Button("Cancel", role: .cancel) { editingSpeaker = nil }
            Button("Save") {
                if let sp = editingSpeaker {
                    library.setSpeakerName(r.id, speaker: sp, name: speakerDraft)
                }
                editingSpeaker = nil
            }
        }
    }

    // MARK: 头部

    private func header(_ r: Recording) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text(library.listTitle(r)).beanHeroTitle().foregroundStyle(BeanTheme.ink)
                    .accessibilityAddTraits(.isHeader)
                Text("\(r.start.formatted(date: .complete, time: .shortened)) · \(LibraryStore.clock(r.duration))")
                    .font(BeanTheme.meta).foregroundStyle(.secondary)
                FlowLayout(spacing: 6) {
                    SourceBadge(source: r.recordingSource)
                    if let badge = library.device.beanBadge(for: r.deviceSerial) {
                        Chip(text: Text(badge), icon: "mic")
                    }
                    StatusBadge(library: library, recording: r, heart: heart)
                    UploadBadge(uploads: library.uploads, id: r.id)
                    if r.audioRemoved { Chip(text: Text("Transcript only"), icon: "waveform.slash") }
                }
            }
            .padding(.vertical, 4)
            if case let .failed(err, _, _) = library.uploads.status(for: r.id) {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Upload failed: \(err)", systemImage: "exclamationmark.icloud.fill")
                        .beanSecondaryStyle().foregroundStyle(.orange)
                    Button("Retry upload") { library.uploads.retry(r.id) }
                }
            }
            if r.audioRemoved, let at = r.audioDeletedAt {
                Label {
                    Text("Audio removed on \(at.formatted(date: .abbreviated, time: .omitted)) under Heart mode's audio retention. The transcript and summary are kept.")
                } icon: {
                    Image(systemName: "waveform.slash")
                }
                .beanSecondaryStyle().foregroundStyle(.secondary)
            }
            if !r.downloaded {
                let belongs = library.belongsToActiveDevice(r)
                let badge = library.device.beanBadge(for: r.deviceSerial)
                Label(
                    belongs
                        ? (heart ? String(localized: "This recording is still on your Heart bean.")
                                 : String(localized: "This recording is still on your recorder."))
                        : String(localized: "Switch to \(badge ?? String(localized: "its recorder")) to download this recording."),
                    systemImage: "arrow.down.circle"
                )
                    .foregroundStyle(.secondary)
                Button("Download over Bluetooth") { Task { await library.syncAll(ids: [r.id]) } }
                    .disabled(Flavor.isFake || !library.recorderIdle || !belongs)
                Text("About \(SyncStatusText.minutes(library.downloadSeconds(r))) over Bluetooth.")
                    .font(BeanTheme.meta).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: 现场笔记

    private func fieldNotesSection(_ r: Recording, notes: [FieldNote]) -> some View {
        Section {
            ForEach(notes) { note in
                Button {
                    if Playback.hasAudio(r) {
                        playback.open(r, library: library)
                        playback.play(from: max(note.offsetSeconds - 2, 0))
                    }
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: "note.text").foregroundStyle(BeanTheme.slate)
                        Text(LibraryStore.clock(note.offsetSeconds))
                            .font(BeanTheme.meta)
                            .foregroundStyle(.secondary)
                        Text(note.text)
                            .beanSecondaryStyle()
                            .foregroundStyle(.primary)
                            .lineLimit(3)
                    }
                }
                .disabled(!Playback.hasAudio(r))
            }
        } header: {
            Text("Field notes")
        } footer: {
            Text("Notes jotted down during live captions. Tap one to play from just before it.")
        }
    }

    // MARK: 重点标记

    private func marksSection(_ r: Recording, marks: [Double], segs: [TranscriptSegment], shown: [String]) -> some View {
        Section {
            ForEach(marks, id: \.self) { m in
                Button {
                    if Playback.hasAudio(r) {
                        let start = MarkPlacement.playbackStart(for: m, spans: segs.map { ($0.start, $0.end) })
                        playback.open(r, library: library)
                        playback.play(from: start)
                    }
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: "flag.fill").foregroundStyle(.orange)
                        Text(LibraryStore.clock(m)).font(BeanTheme.meta).foregroundStyle(.secondary)
                        if let i = MarkPlacement.line(for: m, spans: segs.map { ($0.start, $0.end) }) {
                            // 干净版里这句空了（整句是语气词）就显示原文
                            Text(i < shown.count && !shown[i].isEmpty ? shown[i] : segs[i].text)
                                .beanSecondaryStyle()
                                .lineLimit(2)
                                .foregroundStyle(.primary)
                        }
                    }
                }
                .disabled(!Playback.hasAudio(r))
            }
        } header: {
            Text("Marks")
        } footer: {
            Text(DeviceWord.pick(heart, "Moments you marked on the Heart bean while recording. Tap one to play from a few seconds before it.",
                                 "Moments you marked on the recorder while recording. Tap one to play from a few seconds before it."))
        }
    }

    // MARK: 转写

    @ViewBuilder
    private func transcriptSection(_ r: Recording, segs: [TranscriptSegment], shown: [String], sections: TranscriptLayout,
                                   marks: [Double], current: Int?) -> some View {
        let polished = library.notes.polished(r.id)
        let polishing = library.notes.polishing[r.id]
        let polishError = library.notes.polishErrors[r.id]
        let hasSpeakers = segs.contains { $0.speaker != nil }
        let isDiarizing = library.speakers.diarizing.contains(r.id)
        Section {
            if let p = library.transcribing[r.id] {
                ProgressView(value: p) { Text("Transcribing on this iPhone…") }
            } else if r.transcribed {
                if segs.isEmpty {
                    Text("No speech found.").foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        if polished != nil {
                            Picker("", selection: $showPolished) {
                                Text("Transcript").tag(false)
                                Text("Polished").tag(true)
                            }
                            .pickerStyle(.segmented)
                        }
                        if let p = polishing {
                            ProgressView(value: max(p, 0.05)) {
                                Label("Polishing draft…", systemImage: "sparkles")
                                    .font(BeanTheme.meta)
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    if !showPolished {
                                        TranscriptStylePicker(settings: library.settings)
                                    }
                                    Button {
                                        triggerPolish(r)
                                    } label: {
                                        HStack(spacing: 5) {
                                            Image(systemName: "sparkles")
                                            Text(polished == nil ? "Polish draft" : "Re-polish")
                                        }
                                        .font(BeanTheme.meta)
                                        .foregroundStyle(BeanTheme.accent)
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 6.5)
                                        .background(BeanTheme.accent.opacity(0.11), in: Capsule())
                                        .fixedSize()
                                    }
                                    .buttonStyle(.plain)
                                    if !hasSpeakers && !r.audioRemoved && r.downloaded {
                                        if isDiarizing {
                                            HStack(spacing: 6) {
                                                ProgressView().controlSize(.small)
                                                Text("Identifying speakers…")
                                                    .font(BeanTheme.meta)
                                                    .foregroundStyle(.secondary)
                                            }
                                            .fixedSize()
                                        } else {
                                            Button {
                                                Task { await library.speakers.diarizeRecording(r.id) }
                                            } label: {
                                                HStack(spacing: 5) {
                                                    Image(systemName: "person.2.wave.2")
                                                    Text("Identify speakers")
                                                }
                                                .font(BeanTheme.meta)
                                                .foregroundStyle(BeanTheme.ink)
                                                .padding(.horizontal, 11)
                                                .padding(.vertical, 6.5)
                                                .background(BeanTheme.well, in: Capsule())
                                                .fixedSize()
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                            }
                        }
                        if let copiedBanner {
                            Label(copiedBanner, systemImage: "checkmark")
                                .font(BeanTheme.meta)
                                .foregroundStyle(BeanTheme.sage)
                        }
                        if let polishError {
                            Label(polishError, systemImage: "exclamationmark.triangle")
                                .font(BeanTheme.meta)
                                .foregroundStyle(BeanTheme.ochre)
                        }
                    }
                    .padding(.vertical, 2)
                    .listRowSeparator(.hidden)
                }
                if showPolished, let polished {
                    VStack(alignment: .leading, spacing: 12) {
                        Text((try? AttributedString(markdown: polished.text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(polished.text))
                            .beanReadingStyle()
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        HStack {
                            Text("Polished with \(polished.model) · Original transcript & timestamps are unchanged.")
                                .font(BeanTheme.meta)
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 8)
                            Button {
                                UIPasteboard.general.string = polished.text
                                copiedBanner = String(localized: "Copied polished draft")
                            } label: {
                                Label("Copy polished draft", systemImage: "doc.on.doc")
                                    .font(BeanTheme.meta)
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    .padding(.vertical, 4)
                } else {
                    let byLine = MarkPlacement.byLine(marks, spans: segs.map { ($0.start, $0.end) })
                    ForEach(Array(sections.paragraphs.enumerated()), id: \.offset) { k, range in
                        let pMarks = byLine.filter { range.contains($0.key) }
                        let texts = Array(shown[range])
                        let turnSpeaker = hasSpeakers ? segs[range].compactMap(\.speaker).first : nil
                        let prevTurnSpeaker = (hasSpeakers && k > 0) ? segs[sections.paragraphs[k - 1]].compactMap(\.speaker).last : nil
                        // 干净版里整段都是语气词（又没有标记、没有小标题）时不显示这段
                        if sections.heading(before: k) != nil || !pMarks.isEmpty || texts.contains(where: { !$0.isEmpty }) {
                            VStack(alignment: .leading, spacing: 8) {
                                if let c = sections.heading(before: k) { ConversationTitle(conversation: c) }
                                if let sp = turnSpeaker, sp != prevTurnSpeaker {
                                    MobileSpeakerChip(recordingID: r.id, speaker: sp, library: library) {
                                        speakerDraft = library.speakerNames(r.id)[sp] ?? ""
                                        editingSpeaker = sp
                                    }
                                }
                                if !pMarks.isEmpty || texts.contains(where: { !$0.isEmpty }) {
                                    ParagraphText(segments: Array(segs[range]), texts: texts, first: range.lowerBound,
                                                  current: current.flatMap { range.contains($0) ? $0 : nil },
                                                  marks: pMarks, query: query,
                                                  wearer: library.speakers.showsMarks && !hasSpeakers)
                                        .equatable()
                                }
                            }
                            .id(ParagraphID(index: k))
                        }
                    }
                }
            } else if r.downloaded, !r.audioRemoved {
                Text("Not transcribed yet.").foregroundStyle(.secondary)
                Button("Transcribe now") { transcribe(r) }
            } else if r.audioRemoved {
                Text("No transcript, and the audio was removed.").foregroundStyle(.secondary)
            } else {
                Text("Sync the recording to transcribe it.").foregroundStyle(.secondary)
            }
        } header: {
            Text(showPolished && polished != nil ? "Polished" : "Transcript")
        } footer: {
            if !showPolished, r.transcribed, !segs.isEmpty, Playback.hasAudio(r) { Text("Tap a sentence to play from there.") }
        }
    }

    private func triggerPolish(_ r: Recording) {
        if library.notes.backend == nil {
            pendingAIAction = .polish
            showingAISetup = true
        } else {
            library.notes.polish(r.id)
            showPolished = true
        }
    }

    private func transcribe(_ r: Recording) {
        if Flavor.isFake { DemoLibrary.fakeTranscribe(r.id, library: library); return }
        Task { await library.transcribe(r.id) }
    }

    /// 点了转写里的链接：openbean-seek://<句子下标>，openbean-mark://<百分之一秒>
    private func handle(_ url: URL, segs: [TranscriptSegment]) -> OpenURLAction.Result {
        guard let r = recording, Playback.hasAudio(r) else { return .handled }
        playback.open(r, library: library)
        if url.scheme == "openbean-seek", let i = Int(url.host() ?? ""), segs.indices.contains(i) {
            follow = true
            playback.play(from: segs[i].start)
        } else if url.scheme == "openbean-mark", let c = Int(url.host() ?? "") {
            let start = MarkPlacement.playbackStart(for: Double(c) / 100, spans: segs.map { ($0.start, $0.end) })
            playback.play(from: start)
        }
        return .handled
    }

    private func scrollToHit(segs: [TranscriptSegment], sections: TranscriptLayout, proxy: ScrollViewProxy) {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !scrolledToHit, !q.isEmpty,
              let i = segs.firstIndex(where: { LibraryStore.sentence($0.text, contains: q) }),
              let p = sections.paragraph(containing: i) else { return }
        scrolledToHit = true
        follow = false
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            withAnimation { proxy.scrollTo(ParagraphID(index: p), anchor: .center) }
        }
    }

    /// 时间 t 落在哪一句（最后一句开始时间不晚于 t 的）
    static func segment(at t: Double, in segs: [TranscriptSegment]) -> Int? {
        var lo = 0, hi = segs.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if segs[mid].start <= t + 0.05 { lo = mid + 1 } else { hi = mid }
        }
        return lo == 0 ? nil : lo - 1
    }

    // MARK: 工具栏

    @ToolbarContentBuilder
    private func toolbar(_ r: Recording) -> some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button("Rename", systemImage: "pencil") {
                    newTitle = r.title ?? ""
                    renaming = true
                }
                if library.notes.canSummarize(r) {
                    Button(library.notes.summary(r.id) == nil ? "Summarise" : "Summarise again", systemImage: "sparkles") {
                        if library.notes.backend == nil {
                            pendingAIAction = .summarize
                            showingAISetup = true
                        } else {
                            library.notes.summarize(r.id)
                        }
                    }
                    .disabled(library.notes.summarizing[r.id] != nil)
                }
                if r.transcribed, !library.transcript(r.id).isEmpty {
                    let hasPolished = library.notes.polished(r.id) != nil
                    Button(hasPolished ? "Re-polish" : "Polish draft", systemImage: "text.badge.star") {
                        triggerPolish(r)
                    }
                    .disabled(library.notes.polishing[r.id] != nil)
                }
                if r.downloaded, !r.audioRemoved, r.transcribed {
                    Button("Identify speakers", systemImage: "person.2.wave.2") {
                        Task { await library.speakers.diarizeRecording(r.id) }
                    }
                    .disabled(library.speakers.diarizing.contains(r.id))
                    Button("Transcribe again", systemImage: "text.bubble") { transcribe(r) }
                        .disabled(library.transcribing[r.id] != nil)
                }
                if r.transcribed {
                    Button("Copy for AI", systemImage: "doc.on.doc") {
                        UIPasteboard.general.string = library.markdown(r.id)
                        copiedBanner = String(localized: "Copied for AI")
                    }
                }
                if r.downloaded, !r.audioRemoved, library.settings.webhookURL != nil {
                    let uploaded = library.uploads.status(for: r.id)?.isDone == true
                    Button(uploaded ? "Upload again" : "Upload to server", systemImage: "arrow.up.circle") {
                        library.uploads.retry(r.id)
                    }
                }
                Section("Share") {
                    let name = library.exportName(r)
                    ShareLink(item: MarkdownExport(name: name, text: library.markdown(r.id)),
                              preview: SharePreview(Text(verbatim: "\(name).md"))) {
                        Label("Transcript (Markdown)", systemImage: "doc.richtext")
                    }
                    .disabled(!r.transcribed)
                    ShareLink(item: PlainTextExport(name: name, text: library.plainText(r.id)),
                              preview: SharePreview(Text(verbatim: "\(name).txt"))) {
                        Label("Transcript (plain text)", systemImage: "doc.plaintext")
                    }
                    .disabled(!r.transcribed)
                    if Playback.hasAudio(r) {
                        ShareLink(item: AudioExport(name: name, url: library.audioURL(r.id)),
                                  preview: SharePreview(Text(verbatim: "\(name).ogg"))) {
                            Label("Audio (Ogg Opus)", systemImage: "waveform")
                        }
                    }
                }
                Section {
                    Button("Delete from this iPhone", systemImage: "trash", role: .destructive) { confirmDelete = true }
                }
            } label: {
                Label("More", systemImage: "ellipsis")
            }
        }
    }

    /// 演示数据截图用：启动参数 -playAt <秒> 让详情页一打开就在那里播
    private func demoPlay(_ r: Recording) {
        guard Flavor.isFake, Playback.hasAudio(r), !playback.playing,
              let t = UserDefaults.standard.string(forKey: "playAt").flatMap(Double.init) else { return }
        if let rate = UserDefaults.standard.string(forKey: "playRate").flatMap(Float.init) { playback.rate = rate }
        playback.play(from: t)
    }
}

struct ParagraphID: Hashable { let index: Int }

/// 段落和对话段小标题：对话段对得上转写就按段分节（和 Mac 版的 TranscriptSections 同样的规则）
struct TranscriptLayout {
    let paragraphs: [Range<Int>]
    private let starts: [Int: Conversation]

    init(_ segs: [TranscriptSegment], conversations: [Conversation]) {
        let valid = conversations.count > 1
            && conversations.first?.from == 0 && conversations.last?.to == segs.count
            && zip(conversations, conversations.dropFirst()).allSatisfy { $0.to == $1.from && $0.from < $0.to }
        guard valid else {
            paragraphs = TranscriptParagraphs.group(segs)
            starts = [:]
            return
        }
        var paras: [Range<Int>] = [], starts: [Int: Conversation] = [:]
        for c in conversations {
            starts[paras.count] = c
            paras += TranscriptParagraphs.group(Array(segs[c.from..<c.to])).map { ($0.lowerBound + c.from)..<($0.upperBound + c.from) }
        }
        paragraphs = paras
        self.starts = starts
    }

    func heading(before paragraph: Int) -> Conversation? { starts[paragraph] }

    func paragraph(containing segment: Int) -> Int? {
        var lo = 0, hi = paragraphs.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if paragraphs[mid].upperBound <= segment { lo = mid + 1 } else { hi = mid }
        }
        return lo < paragraphs.count && paragraphs[lo].contains(segment) ? lo : nil
    }
}

struct ConversationTitle: View {
    let conversation: Conversation
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let t = conversation.summary?.title, !t.isEmpty {
                Text(t).font(BeanTheme.cardTitle)
            }
            Text("\(conversation.clockRange) · \(LibraryStore.clock(conversation.duration))")
                .font(BeanTheme.meta).foregroundStyle(.secondary)
        }
        .padding(.top, 4)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// 一段转写：前面是这段第一句的时间，后面是连在一起的句子。每句是一个链接，点了从那句播；正在播的那句标亮
struct ParagraphText: View, Equatable {
    let segments: [TranscriptSegment]
    /// 每句显示的文字（干净版或原文）；空的句子不显示（它的标记照样显示）
    let texts: [String]
    let first: Int
    let current: Int?
    let marks: [Int: [Double]]
    let query: String
    /// 「认出我的声音」开着：佩戴者说的句子前面放一个小圆点（WearerMark）
    var wearer = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(LibraryStore.clock(segments.first?.start ?? 0))
                .font(BeanTheme.meta).foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            Text(attributed)
                .beanReadingStyle()
                .tint(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var attributed: AttributedString {
        var out = AttributedString()
        var previous: String?
        for (k, seg) in segments.enumerated() {
            let text = k < texts.count ? texts[k] : seg.text
            let flags = marks[first + k] ?? []
            // 干净版里空了的句子不显示（落在它上面的标记照样显示）
            if text.isEmpty && flags.isEmpty { continue }
            if let p = previous, !text.isEmpty { out += AttributedString(TranscriptParagraphs.joiner(after: p, before: text)) }
            for m in flags {
                var flag = AttributedString("⚑\u{2009}")
                flag.link = URL(string: "openbean-mark://\(Int((m * 100).rounded()))")
                flag.foregroundColor = .orange
                out += flag
            }
            guard !text.isEmpty else { continue }
            previous = text
            if wearer, seg.isWearer == true { out += WearerMark.prefix }
            var piece = Highlight.text(text, query)
            piece.link = URL(string: "openbean-seek://\(first + k)")
            if first + k == current {
                piece.foregroundColor = .accentColor
                piece.backgroundColor = Color.accentColor.opacity(0.16)
            }
            out += piece
        }
        return out
    }
}

/// 详情页底部的播放器（玻璃底板）：进度条（上面标着重点标记）、时间、倍速、后退 15 秒、播放 / 暂停、前进 15 秒
struct PlayerBar: View {
    let recording: Recording
    let marks: [Double]
    @Binding var follow: Bool
    @State private var scrub: Double?
    @Environment(\.dynamicTypeSize) private var typeSize

    private var playback: Playback { Playback.shared }
    private var active: Bool { playback.id == recording.id }

    var body: some View {
        let duration = max(active ? playback.duration : recording.duration, 0.1)
        VStack(spacing: 4) {
            TimelineView(.animation(paused: !active || !playback.playing || scrub != nil)) { _ in
                let time = scrub ?? (active ? playback.liveTime : 0)
                VStack(spacing: 4) {
                    Slider(value: Binding(get: { time }, set: { scrub = $0 }), in: 0...duration) { editing in
                        if !editing, let s = scrub { playback.seek(s); scrub = nil }
                    }
                    .accessibilityLabel("Position")
                    .accessibilityValue(Text("\(LibraryStore.clock(time)) of \(LibraryStore.clock(duration))"))
                    .overlay {
                        MarkTicks(marks: marks, duration: duration)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                    HStack {
                        Text(LibraryStore.clock(time))
                        Spacer()
                        Text("-" + LibraryStore.clock(max(duration - time, 0)))
                    }
                    .font(BeanTheme.meta)
                    .foregroundStyle(.secondary)
                }
            }
            controls
        }
        .padding(.horizontal, 18)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .glassEffect(.regular, in: .rect(cornerRadius: 24))
    }

    private var controls: some View {
        HStack {
            Menu {
                Picker("Speed", selection: Binding(get: { playback.rate }, set: { playback.rate = $0 })) {
                    ForEach(Playback.rates, id: \.self) { Text(Self.rateText($0)).tag($0) }
                }
            } label: {
                Text(Self.rateText(playback.rate))
                    .font(BeanTheme.meta.weight(.semibold))
                    .frame(minWidth: 40, minHeight: 40)
            }
            .accessibilityLabel("Playback speed")
            .accessibilityValue(Self.rateText(playback.rate))
            Spacer()
            Button { playback.skip(by: -Playback.skip) } label: {
                Image(systemName: "gobackward.15").font(.title3).frame(minWidth: 40, minHeight: 40)
            }
            .accessibilityLabel("Back 15 seconds")
            Spacer()
            Button { playback.toggle() } label: {
                Image(systemName: active && playback.playing ? "pause.fill" : "play.fill")
                    .font(.title2.weight(.semibold)).frame(minWidth: 46, minHeight: 46)
                    .contentTransition(.symbolEffect(.replace))
            }
            .accessibilityLabel(active && playback.playing ? "Pause" : "Play")
            Spacer()
            Button { playback.skip(by: Playback.skip) } label: {
                Image(systemName: "goforward.15").font(.title3).frame(minWidth: 40, minHeight: 40)
            }
            .accessibilityLabel("Forward 15 seconds")
            Spacer()
            Button { follow.toggle() } label: {
                Image(systemName: follow ? "text.line.first.and.arrowtriangle.forward" : "text.alignleft")
                    .font(.body.weight(.medium))
                    .foregroundStyle(follow ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    .frame(minWidth: 40, minHeight: 40)
            }
            .accessibilityLabel(follow ? "Stop following playback" : "Follow playback in the transcript")
        }
        .buttonStyle(.plain)
        .foregroundStyle(.tint)
        .disabled(!active)
    }

    static func rateText(_ r: Float) -> String {
        r == r.rounded() ? "\(Int(r))×" : String(format: "%g×", r)
    }
}

/// 进度条上的重点标记：橙色小竖线
struct MarkTicks: View {
    let marks: [Double]
    let duration: Double
    var body: some View {
        GeometryReader { g in
            // Slider 两头各有约半个滑块宽的空白
            let inset: CGFloat = 12, w = max(g.size.width - inset * 2, 1)
            ForEach(marks, id: \.self) { m in
                Capsule().fill(.orange)
                    .frame(width: 3, height: 14)
                    .position(x: inset + w * CGFloat(min(m / duration, 1)), y: g.size.height / 2 - 11)
            }
        }
    }
}

/// 「大约 N 分钟」（Mac 版的 SyncStatus.phrase 在 Mac 目标里）
enum SyncStatusText {
    static func minutes(_ s: Double) -> String {
        let m = max(Int((s / 60).rounded()), 1)
        return m < 60 ? String(localized: "\(m) min") : String(localized: "\(m / 60) h \(m % 60) min")
    }
}
