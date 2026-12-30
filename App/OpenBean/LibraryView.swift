// SPDX-License-Identifier: Apache-2.0

import AVFoundation
import OpenBeanVoice
import Observation
import OpenBeanLibrary
import SwiftUI

// MARK: - 录音列表：按日期分组（录音库页的中间一栏）

struct RecordingList: View {
    @Bindable var library: LibraryStore
    let nav: Navigator
    @Binding var selection: UInt32?
    @Binding var query: String
    @State private var confirmDelete: Recording?
    @State private var deleteError: String?
    @State private var showSilentClips = false
    @State private var hoveredId: UInt32?
    @State private var mouseMonitor: Any?
    @FocusState private var listFocused: Bool
    @FocusState private var filterFocused: Bool

    private var allMatched: [Recording] { library.visible.filter { library.matches($0, query: query) } }
    private var shouldFoldSilent: Bool { query.isEmpty && library.filter == .all }
    private var items: [Recording] {
        shouldFoldSilent ? allMatched.filter { !library.isAccidentalBlank($0) } : allMatched
    }
    private var silentClips: [Recording] {
        shouldFoldSilent ? allMatched.filter { library.isAccidentalBlank($0) } : []
    }
    private var visibleFilterChips: [LibraryStore.Filter] {
        LibraryStore.Filter.chipOrder.filter { f in
            switch f {
            case .all, .todos, .marked:
                return true
            case .onRecorder, .untranscribed:
                return library.count(f) > 0 || library.filter == f
            }
        }
    }
    /// 心力模式开着：设备叫「心力豆」
    private var heart: Bool { library.settings.mode.callsDeviceHeartBean }

    var body: some View {
        VStack(spacing: 0) {
            inlineFilterBar
            filterStrip
            MacHairline()
            ScrollViewReader { proxy in
                MacQuietScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(sections.enumerated()), id: \.element.title) { sIdx, section in
                            Text(section.title)
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(MacBeanTheme.inkTertiary)
                                .padding(.horizontal, 14)
                                .padding(.top, sIdx == 0 ? 12 : 16)
                                .padding(.bottom, 6)

                            ForEach(Array(section.items.enumerated()), id: \.element.id) { idx, r in
                                let isSelected = selection == r.id
                                let isHovered = hoveredId == r.id
                                let nextSelected = idx + 1 < section.items.count && selection == section.items[idx + 1].id
                                let nextHovered = idx + 1 < section.items.count && hoveredId == section.items[idx + 1].id

                                VStack(spacing: 0) {
                                    RecordingRow(
                                        recording: r,
                                        snippet: library.snippet(r.id),
                                        transcribing: library.transcribing[r.id],
                                        markCount: library.marks(r.id).count,
                                        uploadStatus: library.uploads.status(for: r.id),
                                        heart: heart,
                                        selected: isSelected,
                                        hovered: isHovered,
                                        flashed: nav.flash == r.id
                                    )
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        selection = r.id
                                        listFocused = true
                                    }
                                    .onHover { inside in
                                        if inside { hoveredId = r.id }
                                        else if hoveredId == r.id { hoveredId = nil }
                                    }
                                    .contextMenu {
                                        RecordingMenu(recording: r, library: library) { confirmDelete = r }
                                    }

                                    if idx + 1 < section.items.count {
                                        MacHairline(leading: 14, trailing: 14)
                                            .opacity((isSelected || isHovered || nextSelected || nextHovered) ? 0 : 1)
                                    }
                                }
                                .padding(.horizontal, 8)
                                .id(r.id)
                            }
                        }

                        if !silentClips.isEmpty {
                            DisclosureGroup(isExpanded: $showSilentClips) {
                                VStack(spacing: 0) {
                                    ForEach(silentClips) { r in
                                        let isSelected = selection == r.id
                                        let isHovered = hoveredId == r.id
                                        RecordingRow(
                                            recording: r,
                                            snippet: library.snippet(r.id),
                                            transcribing: library.transcribing[r.id],
                                            markCount: 0,
                                            uploadStatus: library.uploads.status(for: r.id),
                                            heart: heart,
                                            selected: isSelected,
                                            hovered: isHovered
                                        )
                                        .opacity(0.78)
                                        .contentShape(Rectangle())
                                        .onTapGesture {
                                            selection = r.id
                                            listFocused = true
                                        }
                                        .onHover { inside in
                                            if inside { hoveredId = r.id }
                                            else if hoveredId == r.id { hoveredId = nil }
                                        }
                                        .contextMenu {
                                            RecordingMenu(recording: r, library: library) { confirmDelete = r }
                                        }
                                        .id(r.id)
                                    }
                                }
                                .padding(.top, 4)
                            } label: {
                                Text("\(silentClips.count) short silent clips")
                                    .font(.caption)
                                    .foregroundStyle(MacBeanTheme.inkTertiary)
                            }
                            .padding(.horizontal, 14)
                            .padding(.top, 14)
                        }
                    }
                    .padding(.bottom, 12)
                }
                .focusable()
                .focusEffectDisabled()
                .focused($listFocused)
                .onKeyPress(.downArrow) { moveSelection(by: 1, proxy: proxy); return .handled }
                .onKeyPress(.upArrow) { moveSelection(by: -1, proxy: proxy); return .handled }
                .onAppear { if let id = selection { proxy.scrollTo(id, anchor: .center) } }
            }
            .background(MacBeanTheme.canvas)
            .confirmationDialog("Delete this recording from your bean?",
                                isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }),
                                presenting: confirmDelete) { r in
                Button("Delete from bean", role: .destructive) {
                    Task { deleteError = await library.deleteFromRecorder([r.id]) }
                }
            } message: { _ in
                Text("This cannot be undone. The copy on this Mac is kept.")
            }
            .alert("Couldn’t delete from your bean", isPresented: Binding(
                get: { deleteError != nil }, set: { if !$0 { deleteError = nil } }
            )) {
                Button("OK") { deleteError = nil }
            } message: {
                Text(deleteError ?? "")
            }
            .overlay {
                if items.isEmpty {
                    if !query.isEmpty {
                        ContentUnavailableView.search(text: query)
                    } else {
                        ContentUnavailableView {
                            Label(emptyTitle, systemImage: library.filter.icon)
                        } description: {
                            Text(emptyDetail)
                        }
                    }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !items.isEmpty {
                    VStack(spacing: 0) {
                        MacHairline()
                        Text(footer)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(MacBeanTheme.inkTertiary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                    }
                    .background(MacBeanTheme.canvas)
                }
            }
        } // VStack
        .background(MacBeanTheme.canvas)
        .onChange(of: filterFocused) { _, focused in
            if focused {
                installClickOutsideMonitor()
            } else {
                removeClickOutsideMonitor()
            }
        }
        .onDisappear {
            removeClickOutsideMonitor()
        }
    }

    private func installClickOutsideMonitor() {
        guard mouseMonitor == nil else { return }
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            guard let window = NSApp.keyWindow,
                  let textView = window.firstResponder as? NSTextView else {
                return event
            }
            let targetView: NSView = (textView.delegate as? NSTextField) ?? textView
            let frameInWindow = targetView.convert(targetView.bounds, to: nil)
            if !frameInWindow.insetBy(dx: -24, dy: -6).contains(event.locationInWindow) {
                window.makeFirstResponder(nil)
                filterFocused = false
            }
            return event
        }
    }

    private func removeClickOutsideMonitor() {
        if let monitor = mouseMonitor {
            NSEvent.removeMonitor(monitor)
            mouseMonitor = nil
        }
    }

    private var inlineFilterBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "line.3.horizontal.decrease")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(filterFocused ? MacBeanTheme.accent : MacBeanTheme.inkTertiary)

            TextField("Filter memories…", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .foregroundStyle(MacBeanTheme.ink)
                .focused($filterFocused)
                .onExitCommand {
                    if !query.isEmpty {
                        query = ""
                    } else {
                        filterFocused = false
                        NSApp.keyWindow?.makeFirstResponder(nil)
                    }
                }

            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(MacBeanTheme.inkTertiary)
                }
                .buttonStyle(.plain)
                .macPointerCursor()
                .help("Clear")
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(MacBeanTheme.well.opacity(filterFocused ? 0.9 : 0.72))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(filterFocused ? MacBeanTheme.accent.opacity(0.55) : MacBeanTheme.hairline.opacity(0.5), lineWidth: filterFocused ? 1 : 0.5)
        )
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 2)
        .background(MacBeanTheme.canvas)
    }

    private func moveSelection(by delta: Int, proxy: ScrollViewProxy) {
        let ordered = showSilentClips ? (items + silentClips) : items
        guard !ordered.isEmpty else { return }
        let currentIndex = ordered.firstIndex { $0.id == selection } ?? -1
        let nextIndex: Int
        if currentIndex == -1 {
            nextIndex = delta > 0 ? 0 : ordered.count - 1
        } else {
            nextIndex = min(max(0, currentIndex + delta), ordered.count - 1)
        }
        let targetId = ordered[nextIndex].id
        selection = targetId
        withAnimation(.easeOut(duration: 0.14)) {
            proxy.scrollTo(targetId, anchor: .center)
        }
    }

    /// Horizontal capsule filter strip at the top of Memories (replacing cluttered sidebar sub-items).
    private var filterStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                ForEach(visibleFilterChips) { f in
                    let active = library.filter == f
                    let count = f == .all ? 0 : library.count(f)
                    Button {
                        library.filter = f
                    } label: {
                        HStack(spacing: 4) {
                            Text(f.chipLabel(heart: heart))
                                .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                                .lineLimit(1)
                            if count > 0 {
                                Text("\(count)")
                                    .font(.system(size: 10.5).monospacedDigit())
                                    .foregroundStyle(active ? .white.opacity(0.86) : MacBeanTheme.inkTertiary)
                            }
                        }
                        .foregroundStyle(active ? .white : MacBeanTheme.inkSecondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4.5)
                        .background(Capsule().fill(active ? MacBeanTheme.accent : MacBeanTheme.well))
                    }
                    .buttonStyle(.plain)
                    .macPointerCursor()
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .animation(.easeOut(duration: 0.14), value: library.filter)
        }
        .background(MacBeanTheme.canvas)
    }

    private var footer: String {
        let secs = items.reduce(0) { $0 + $1.duration }
        let units: Set<Duration.UnitsFormatStyle.Unit> = secs >= 3600 ? [.hours, .minutes] : [.minutes]
        let total = Duration.seconds(secs).formatted(.units(allowed: units, width: .abbreviated))
        return String(localized: "\(items.count) recordings · \(total)")
    }

    private var emptyTitle: LocalizedStringKey {
        switch library.filter {
        case .all: return "No memories"
        case .onRecorder: return "Everything is synced"
        case .untranscribed: return "Everything is transcribed"
        case .todos: return "No to-dos"
        case .marked: return "No marked moments"
        }
    }

    private var emptyDetail: LocalizedStringKey {
        switch library.filter {
        case .all: return "Sync downloads recordings from your bean."
        case .onRecorder: return "No recordings are waiting on your bean."
        case .untranscribed: return "Every recording on this Mac has a transcript."
        case .todos: return "Action items from summaries appear here."
        case .marked: return "Double-tap your bean while recording to mark key moments."
        }
    }

    /// 今天 / 昨天 / 本周 / 按月。和「今天」页同一个分天函数（一天从凌晨 4 点算）：凌晨 1 点的录音算前一天
    private var sections: [(title: String, items: [Recording])] {
        var cal = Calendar.current
        cal.firstWeekday = 2 // Monday-first week
        let b = library.dayBoundary
        let today = b.day(of: Date()), yesterday = b.day(today, offsetBy: -1)
        var order: [String] = []
        var groups: [String: [Recording]] = [:]
        for r in items {
            let day = b.day(of: r.start)
            let key: String
            if day == today { key = String(localized: "Today") }
            else if day == yesterday { key = String(localized: "Yesterday") }
            else if cal.isDate(day, equalTo: today, toGranularity: .weekOfYear) { key = String(localized: "This week") }
            else { key = day.formatted(.dateTime.year().month(.wide)) }
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(r)
        }
        return order.map { ($0, groups[$0]!) }
    }
}

/// 没有标题的录音怎么称呼（列表、概览共用）：今天只写时间；昨天写「昨天」加时间（列表里组标题已经写了就只写时间）；
/// 一周内写星期几加时间；今年写月日加时间；更早的才带年份
enum RelativeDate {
    static func name(_ d: Date, grouped: Bool = false, now: Date = Date()) -> String {
        var cal = Calendar.current
        cal.firstWeekday = 2 // Monday-first week
        let time = d.formatted(date: .omitted, time: .shortened)
        if cal.isDateInToday(d) { return time }
        if cal.isDateInYesterday(d) { return grouped ? time : String(localized: "Yesterday \(time)") }
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: d), to: cal.startOfDay(for: now)).day ?? 99
        if days < 7 { return d.formatted(.dateTime.weekday(.abbreviated).hour().minute()) }
        if cal.isDate(d, equalTo: now, toGranularity: .year) { return d.formatted(.dateTime.month().day().hour().minute()) }
        return d.formatted(date: .abbreviated, time: .shortened)
    }
}

struct RecordingRow: View {
    let recording: Recording
    let snippet: String?
    let transcribing: Double?
    var markCount = 0
    var uploadStatus: UploadTaskStatus? = nil
    /// 心力模式开着：设备叫「心力豆」
    var heart = false
    var selected = false
    var hovered = false
    var flashed = false

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(selected ? MacBeanTheme.accent : MacBeanTheme.ink)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 12.5))
                    .foregroundStyle(selected ? MacBeanTheme.ink.opacity(0.78) : MacBeanTheme.inkSecondary)
                    .lineLimit(snippet == nil ? 1 : 2)
            }
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: 4) {
                Text(LibraryStore.clock(recording.duration))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(selected ? MacBeanTheme.accent.opacity(0.85) : MacBeanTheme.inkTertiary)
                HStack(spacing: 4) {
                    if markCount > 0 {
                        Image(systemName: "flag.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(MacBeanTheme.ochre)
                            .help("\(markCount) marked moments")
                    }
                    if let badge = AppModel.shared.device.beanBadge(for: recording.deviceSerial) {
                        Text(badge)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(MacBeanTheme.inkSecondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(MacBeanTheme.well))
                    }
                    if let uploadStatus {
                        uploadIcon(uploadStatus)
                    }
                    status
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(
                    flashed
                    ? MacBeanTheme.accent.opacity(0.28)
                    : (selected ? MacBeanTheme.accent.opacity(0.12) : (hovered ? MacBeanTheme.well.opacity(0.65) : .clear))
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(selected ? MacBeanTheme.accent.opacity(0.35) : .clear, lineWidth: 0.6)
        )
        .macPointerCursor()
    }

    @ViewBuilder private func uploadIcon(_ st: UploadTaskStatus) -> some View {
        switch st {
        case .pending, .uploading:
            Image(systemName: "icloud.and.arrow.up").font(.system(size: 11)).foregroundStyle(MacBeanTheme.accent)
        case .uploaded:
            Image(systemName: "checkmark.icloud").font(.system(size: 11)).foregroundStyle(MacBeanTheme.teal)
        case .failed:
            Image(systemName: "exclamationmark.icloud").font(.system(size: 11)).foregroundStyle(MacBeanTheme.signal)
        }
    }

    private var title: String {
        if let t = recording.title, !t.isEmpty { return t }
        return RelativeDate.name(recording.start, grouped: true)
    }

    private var subtitle: String {
        if let snippet { return snippet }
        if transcribing != nil { return String(localized: "Transcribing…") }
        if !recording.downloaded { return String(localized: "On your bean") }
        if !recording.transcribed { return String(localized: "Not transcribed") }
        return String(localized: "No speech")
    }

    @ViewBuilder private var status: some View {
        if let p = transcribing {
            ProgressView(value: p).progressViewStyle(.circular).controlSize(.mini).tint(MacBeanTheme.accent)
        } else if !recording.downloaded {
            Image(systemName: "arrow.down.circle").font(.system(size: 11)).foregroundStyle(MacBeanTheme.accent)
                .help("On your bean")
        } else if recording.isDictation {
            Image(systemName: "keyboard").font(.system(size: 11)).foregroundStyle(MacBeanTheme.inkTertiary)
                .help("Dictation clip")
        }
    }
}

struct RecordingMenu: View {
    let recording: Recording
    let library: LibraryStore
    /// 「从录音豆删除…」：由列表弹确认框
    var deleteFromRecorder: (() -> Void)?
    var body: some View {
        if recording.onDevice && !recording.downloaded {
            Button("Download") { Task { await library.syncAll(ids: [recording.id]) } }
        }
        if recording.downloaded {
            Button("Copy for AI") {
                ContextExporter.copy(ContextExporter.exportRecording(recording, library: library))
            }
            Divider()
            Button(recording.transcribed ? "Transcribe again" : "Transcribe") { Task { await library.transcribe(recording.id) } }
                .disabled(recording.audioRemoved)
            if library.notes.canSummarize(recording) {
                Button(library.notes.summary(recording.id) != nil ? "Summarise again" : "Summarise") { library.notes.summarize(recording.id) }
                    .disabled(library.notes.summarizing[recording.id] != nil)
            }
            if library.settings.webhookURL != nil && !recording.audioRemoved {
                let isFailed = library.uploads.status(for: recording.id)?.isFailed == true
                Button(isFailed ? "Retry upload" : "Upload now") {
                    library.uploads.enqueueIfEnabled(recording.id, force: true)
                }
            }
            Button("Show in Finder") { library.showInFinder(recording) }
            Divider()
            Button("Delete local copy", role: .destructive) { library.deleteLocal(recording.id) }
        }
        if let deleteFromRecorder, library.mayDeleteFromRecorder(recording) {
            Button("Delete from bean…", role: .destructive) { deleteFromRecorder() }
                .disabled(!library.recorderIdle)
        }
    }
}

// MARK: - 详情

struct RecordingDetail: View {
    let recording: Recording
    let library: LibraryStore
    let device: DeviceController
    var globalPlayer: GlobalPlayerController? = nil
    @State private var title = ""
    @State private var localPlayer = PlayerModel()
    @State private var confirmWifi = false
    @State private var saveNote = false
    @State private var editingTitle = false
    @State private var copiedAI = false
    @State private var showPolished = false
    @State private var copiedPolished = false
    @State private var showingAISetup = false
    @State private var pendingAIAction: PendingAIAction?
    @FocusState private var titleFocused: Bool

    private enum PendingAIAction { case polish, summarize }
    /// 保留兼容性
    private var heart: Bool { library.settings.mode.callsDeviceHeartBean }
    private var player: PlayerModel { globalPlayer?.player ?? localPlayer }
    private var isPlayerCurrent: Bool { globalPlayer == nil || globalPlayer?.isLoaded(recording.id) == true }

    var body: some View {
            Group {
                if recording.downloaded {
                    document
                } else {
                    VStack(alignment: .leading, spacing: 16) {
                        header
                        MacHairline()
                        notDownloaded
                        Spacer()
                    }
                    .frame(maxWidth: 700, alignment: .leading)
                    .padding(.horizontal, 36).padding(.top, 24)
                    .frame(maxWidth: .infinity)
                }
            }
            .background(MacBeanTheme.canvas)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear {
            title = recording.title ?? ""
            if recording.downloaded && !recording.audioRemoved {
                if globalPlayer == nil {
                    localPlayer.load(library.audioURL(recording.id))
                }
            } else if let gp = globalPlayer, !gp.player.playing {
                gp.dismiss()
            }
            #if DEMO || DEBUG
            if Flavor.isFake && globalPlayer == nil {
                localPlayer.demoDuration(recording.duration)
                if let t = DemoState.shared.playAt { localPlayer.demoPlaying(at: t) }
            }
            #endif
        }
        .task(id: recording.downloaded) { await library.loadPeaks(recording.id) }
        .onChange(of: recording.downloaded) { _, now in
            if now && !recording.audioRemoved, globalPlayer == nil {
                localPlayer.load(library.audioURL(recording.id))
            }
        }
        .onDisappear {
            if globalPlayer == nil { localPlayer.stop() }
        }
        // 摘要可能给录音起了标题：没在编辑时跟着更新，免得把它改回空
        .onChange(of: recording.title) { _, t in if !editingTitle { title = t ?? "" } }
        .modifier(SaveNoteModifier(recording: recording, notes: library.notes, request: $saveNote))
        .confirmationDialog("Download over Wi‑Fi?", isPresented: $confirmWifi) {
            Button("Download over Wi‑Fi") { Task { await library.syncViaWifi(ids: [recording.id]) } }
        } message: {
            Text("Your Mac joins your bean’s own Wi‑Fi and is offline for about a minute, then reconnects to your usual network.")
        }
    }

    /// 按文档排：标题、摘要导语、待办、要点、全文（按停顿并成段落；有多段对话时按段分节）；播放条浮在底部
    private var document: some View {
        let segs = library.transcript(recording.id)
        // 每句显示的文字（干净版或原文，跟着设置）；下标和 segs 一一对应
        let shown = library.readingLines(recording.id)
        let sections = TranscriptSections(segs, conversations: library.conversations.conversations(recording.id))
        let paras = sections.paragraphs
        // 重点标记归到句子上（先敲后说：落在两句之间的归后一句）
        let marks = MarkPlacement.byLine(library.marks(recording.id), spans: segs.map { ($0.start, $0.end) })
        let current = (isPlayerCurrent && player.playing) ? segs.firstIndex { player.time >= $0.start && player.time < $0.end + 0.3 } : nil
        return ScrollViewReader { proxy in
            MacQuietScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    header
                    if let gp = globalPlayer, recording.downloaded && !recording.audioRemoved {
                        inlinePlaybackCard(gp)
                    }
                    SummaryCard(recording: recording, notes: library.notes)
                    FieldNotesCard(recording: recording, library: library) { offset in
                        if let gp = globalPlayer {
                            gp.play(recording: recording, from: offset, library: library)
                        } else {
                            localPlayer.play(from: offset)
                        }
                    }
                    transcript(segs, shown: shown, sections: sections, marks: marks, current: current)
                }
                .frame(maxWidth: 700, alignment: .leading)
                .padding(.horizontal, 36).padding(.top, 24)
                .padding(.bottom, globalPlayer?.isActive == true ? 92 : 100)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: current) { _, i in
                guard let i, let p = paras.firstIndex(where: { $0.contains(i) }) else { return }
                withAnimation { proxy.scrollTo(p, anchor: .center) }
            }
        }
        .environment(\.openURL, OpenURLAction { url in
            let seekTo: Double?
            if url.scheme == "openbean-seek", let i = Int(url.host ?? ""), segs.indices.contains(i) {
                seekTo = segs[i].start
            } else if url.scheme == "openbean-mark", let c = Int(url.host ?? "") {
                seekTo = MarkPlacement.playbackStart(for: Double(c) / 100, spans: segs.map { ($0.start, $0.end) })
            } else {
                seekTo = nil
            }
            if let seekTo {
                if let gp = globalPlayer {
                    gp.play(recording: recording, from: seekTo, library: library)
                } else {
                    localPlayer.play(from: seekTo)
                }
            }
            return .handled
        })
        .sheet(isPresented: $showingAISetup) {
            QuickAISetupSheet(
                settings: library.settings,
                onConfigured: {
                    switch pendingAIAction {
                    case .polish:
                        library.notes.polish(recording.id)
                        showPolished = true
                    case .summarize:
                        library.notes.summarize(recording.id)
                    case nil:
                        break
                    }
                    pendingAIAction = nil
                },
                onCopyForAI: {
                    let md = library.markdown(recording.id)
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(md, forType: .string)
                }
            )
        }
        .overlay(alignment: .bottom) {
            if recording.audioRemoved {
                Label("Audio removed to save space. Transcript is kept.", systemImage: "waveform.slash")
                    .font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 28)
                    .padding(.horizontal, 18).padding(.vertical, 8)
                    .glassEffect(.regular.tint(MacBeanTheme.surface.opacity(0.92)), in: .capsule)
                    .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
                    .frame(maxWidth: 700)
                    .padding(.horizontal, 36).padding(.bottom, 16)
            } else if globalPlayer == nil {
                PlayerStrip(player: localPlayer, peaks: library.peaks(recording.id))
                    .padding(.leading, 8).padding(.trailing, 18).padding(.vertical, 8)
                    .glassEffect(.regular.tint(MacBeanTheme.surface.opacity(0.92)), in: .capsule)
                    .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
                    .frame(maxWidth: 700)
                    .padding(.horizontal, 36).padding(.bottom, 16)
            }
        }
    }

    private func inlinePlaybackCard(_ gp: GlobalPlayerController) -> some View {
        let p = gp.player
        let loaded = gp.isLoaded(recording.id)
        let playing = gp.isPlaying(recording.id)
        let progress = loaded && p.duration > 0 ? p.time / p.duration : 0

        return MacPaperCard(padding: 12) {
            HStack(spacing: 12) {
                Button {
                    gp.play(recording: recording, from: nil, library: library)
                } label: {
                    Image(systemName: playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(MacBeanTheme.accent))
                }
                .buttonStyle(.plain)
                .macPointerCursor()
                .help(playing ? "Pause" : "Play")

                WaveScrubber(peaks: library.peaks(recording.id) ?? [], progress: progress) { f in
                    gp.load(recording, library: library, autoplay: false)
                    p.seek(f * p.duration)
                }
                .frame(height: 34)
                .macPointerCursor()

                Text(loaded
                     ? "\(LibraryStore.clock(p.time)) / \(LibraryStore.clock(p.duration))"
                     : LibraryStore.clock(recording.duration))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(MacBeanTheme.inkSecondary)
                    .frame(minWidth: 74, alignment: .trailing)

                Button { gp.cycleRate() } label: {
                    Text(verbatim: gp.rateLabel)
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(MacBeanTheme.ink)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(MacBeanTheme.well))
                }
                .buttonStyle(.plain)
                .macPointerCursor()
                .help("Playback speed")
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(meta).font(.callout).foregroundStyle(.secondary)
            if editingTitle {
                TextField("Title", text: $title, prompt: Text(recording.displayTitle))
                    .textFieldStyle(.plain)
                    .font(.system(size: 26, weight: .bold))
                    .focused($titleFocused)
                    .onSubmit { commitTitle() }
                    .onExitCommand { title = recording.title ?? ""; editingTitle = false }
                    .onChange(of: titleFocused) { _, f in if !f && editingTitle { commitTitle() } }
            } else {
                // 平时是文字：双击、回车或右键「重命名」才变成输入框
                Text(recording.displayTitle)
                    .font(.system(size: 26, weight: .bold))
                    .fixedSize(horizontal: false, vertical: true)
                    .onTapGesture(count: 2) { startEditing() }
                    .contextMenu { Button("Rename") { startEditing() } }
                    .help("Double-click to rename")
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityAction(named: Text("Rename")) { startEditing() }
            }
            if recording.downloaded {
                actionRow
                    .padding(.top, 6)
            }
        }
        .background {
            Button("Rename") { startEditing() }
                .keyboardShortcut(.return, modifiers: [])
                .disabled(editingTitle)
                .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
        }
    }

    /// 「2026年11月13日 星期五 上午10:00 · 58:06 · 已转写」
    private var meta: String {
        // 没有自定义标题时，大标题已经是日期和时间，这里只补星期
        let when = recording.title?.isEmpty == false
            ? recording.start.formatted(date: .complete, time: .shortened)
            : recording.start.formatted(.dateTime.weekday(.wide))
        var parts = [when, LibraryStore.clock(recording.duration)]
        if let badge = library.device.beanBadge(for: recording.deviceSerial) { parts.append(badge) }
        if library.transcribing[recording.id] != nil { parts.append(String(localized: "Transcribing…")) }
        else if !recording.downloaded { parts.append(String(localized: "On your bean")) }
        else if !recording.transcribed { parts.append(String(localized: "Not transcribed")) }
        if let st = library.uploads.status(for: recording.id) {
            switch st {
            case .pending, .uploading: parts.append(String(localized: "Uploading…"))
            case .uploaded: parts.append(String(localized: "Uploaded"))
            case .failed: parts.append(String(localized: "Upload failed"))
            }
        }
        return parts.joined(separator: " · ")
    }

    private func startEditing() {
        title = recording.title ?? ""
        editingTitle = true
        DispatchQueue.main.async { titleFocused = true }
    }

    private func commitTitle() {
        library.rename(recording.id, to: title)
        editingTitle = false
    }

    private var actionRow: some View {
        HStack(spacing: 8) {
            if recording.transcribed && !recording.isDictation {
                SummariseButton(recording: recording, notes: library.notes)
                    .font(.caption.weight(.medium))
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .macPointerCursor()
            }

            if let p = library.transcribing[recording.id] {
                ProgressView(value: p) { Text("Transcribing…").font(.caption) }
                    .frame(width: 130)
            } else if !recording.transcribed && !recording.audioRemoved {
                Button { Task { await library.transcribe(recording.id) } } label: {
                    Label("Transcribe", systemImage: "text.bubble")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .macPointerCursor()
            }

            Button {
                ContextExporter.copy(ContextExporter.exportRecording(recording, library: library))
                withAnimation { copiedAI = true }
                Task {
                    try? await Task.sleep(for: .seconds(1.8))
                    withAnimation { copiedAI = false }
                }
            } label: {
                Label(copiedAI ? "Copied" : "Copy for AI", systemImage: copiedAI ? "checkmark" : "doc.on.doc")
                    .font(.caption.weight(.medium))
            }
            .buttonStyle(.bordered)
            .tint(copiedAI ? MacBeanTheme.sage : MacBeanTheme.accent)
            .controlSize(.small)
            .macPointerCursor()
            .help("Copy summary, notes, and transcript for AI")

            Menu {
                Button("Copy transcript") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(library.readingLines(recording.id).filter { !$0.isEmpty }.joined(separator: "\n"),
                                                   forType: .string)
                }.disabled(!recording.transcribed)
                Divider()
                Button("Export transcript as Markdown…") { library.exportMarkdown(recording.id) }.disabled(!recording.transcribed)
                Button("Export audio (Ogg Opus)…") { library.exportAudio(recording.id) }.disabled(recording.audioRemoved)
                Button("Save note to folder") { saveNote = true }.disabled(!library.notes.canSummarize(recording))
                if library.settings.webhookURL != nil && !recording.audioRemoved {
                    Divider()
                    let isFailed = library.uploads.status(for: recording.id)?.isFailed == true
                    Button(isFailed ? "Retry upload" : "Upload now") {
                        library.uploads.enqueueIfEnabled(recording.id, force: true)
                    }
                }
            } label: {
                Label("Share", systemImage: "square.and.arrow.up")
                    .font(.caption.weight(.medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .fixedSize()
            .macPointerCursor()
            .help("Share or export")

            Menu {
                if recording.transcribed && !recording.audioRemoved {
                    Button { Task { await library.transcribe(recording.id) } } label: {
                        Label("Transcribe again (\(library.settings.transcriptionEngine == .cloudAPI ? String(localized: "Cloud") : library.settings.localASRModel.displayName))",
                              systemImage: "text.bubble")
                    }
                    Button {
                        AppModel.shared.openSettings(.voiceTyping(cleanUp: false))
                        AppModel.shared.nav.settingsTab = .intelligence
                    } label: {
                        Label("Switch recognition model…", systemImage: "waveform.badge.magnifyingglass")
                    }
                    Button { Task { await library.speakers.diarizeRecording(recording.id) } } label: {
                        Label("Identify speakers", systemImage: "person.2.wave.2")
                    }
                    .disabled(library.speakers.diarizing.contains(recording.id))
                    Divider()
                }
                Button { startEditing() } label: {
                    Label("Rename", systemImage: "pencil")
                }
                Button { library.showInFinder(recording) } label: {
                    Label("Show in Finder", systemImage: "folder")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.caption.weight(.semibold))
                    .frame(width: 14, height: 14)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .menuIndicator(.hidden)
            .fixedSize()
            .macPointerCursor()
            .help("More")

            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private func transcript(_ segs: [TranscriptSegment], shown: [String], sections: TranscriptSections,
                                         marks: [Int: [Double]], current: Int?) -> some View {
        let paras = sections.paragraphs
        if segs.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                if library.transcribing[recording.id] != nil {
                    Text("Transcribing on this Mac…").foregroundStyle(.secondary)
                } else {
                    Text(recording.transcribed ? "No speech found." : "Not transcribed yet.").foregroundStyle(.secondary)
                    if !recording.transcribed {
                        Button("Transcribe now") { Task { await library.transcribe(recording.id) } }
                    }
                }
            }
        } else {
            let polished = library.notes.polished(recording.id)
            let polishProgress = library.notes.polishing[recording.id]
            let polishError = library.notes.polishErrors[recording.id]
            let hasSpeakers = segs.contains { $0.speaker != nil }
            let diarizingNow = library.speakers.diarizing.contains(recording.id)

            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    if polished != nil {
                        Picker("View", selection: $showPolished) {
                            Text("Transcript").tag(false)
                            Text("Polished").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                    } else {
                        Text("Transcript").font(.headline)
                    }
                    if diarizingNow {
                        HStack(spacing: 5) {
                            ProgressView().controlSize(.small)
                            Text("Identifying speakers…").font(.caption).foregroundStyle(.secondary)
                        }
                    } else if !hasSpeakers && !recording.audioRemoved {
                        Button {
                            Task { await library.speakers.diarizeRecording(recording.id) }
                        } label: {
                            Label("Identify speakers", systemImage: "person.2.wave.2")
                                .font(.caption.weight(.medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .macPointerCursor()
                    }
                    Spacer()
                    if let polishProgress {
                        HStack(spacing: 6) {
                            ProgressView(value: polishProgress)
                                .frame(width: 72)
                                .controlSize(.small)
                            Text("\(Int(polishProgress * 100))%")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    } else if let polished, showPolished {
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(polished.text, forType: .string)
                            copiedPolished = true
                            Task {
                                try? await Task.sleep(nanoseconds: 1_500_000_000)
                                copiedPolished = false
                            }
                        } label: {
                            Label(copiedPolished ? "Copied" : "Copy", systemImage: copiedPolished ? "checkmark" : "doc.on.doc")
                                .font(.caption.weight(.medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .macPointerCursor()

                        Button {
                            if library.notes.backend == nil {
                                pendingAIAction = .polish
                                showingAISetup = true
                            } else {
                                library.notes.polish(recording.id)
                            }
                        } label: {
                            Label("Re-polish", systemImage: "sparkles")
                                .font(.caption.weight(.medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .macPointerCursor()
                    } else {
                        Button {
                            if library.notes.backend == nil {
                                pendingAIAction = .polish
                                showingAISetup = true
                            } else {
                                library.notes.polish(recording.id)
                                showPolished = true
                            }
                        } label: {
                            Label(polished == nil ? "Polish draft" : "Polished", systemImage: "sparkles")
                                .font(.caption.weight(.medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .macPointerCursor()
                        .disabled(!library.notes.canSummarize(recording))
                    }
                    if !showPolished || polished == nil {
                        TranscriptStylePicker(settings: library.settings)
                    }
                }

                if let polishError {
                    Label(polishError, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }

                if showPolished, let polished {
                    VStack(alignment: .leading, spacing: 10) {
                        Text((try? AttributedString(markdown: polished.text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(polished.text))
                            .font(.system(size: 15))
                            .lineSpacing(6)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text("Polished with \(polished.model) · Original transcript & timestamps are unchanged.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(16)
                    .background(RoundedRectangle(cornerRadius: MacBeanTheme.cardRadius, style: .continuous).fill(MacBeanTheme.surface))
                    .overlay(RoundedRectangle(cornerRadius: MacBeanTheme.cardRadius, style: .continuous).strokeBorder(MacBeanTheme.hairline, lineWidth: 1))
                } else {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(paras.indices, id: \.self) { p in
                            let r = paras[p]
                            let pMarks = marks.filter { r.contains($0.key) }
                            let turnSpeaker = hasSpeakers ? segs[r].compactMap(\.speaker).first : nil
                            let prevTurnSpeaker = (hasSpeakers && p > 0) ? segs[paras[p - 1]].compactMap(\.speaker).last : nil
                            VStack(alignment: .leading, spacing: 10) {
                                // 一段对话的第一个段落前放这段的小标题（只有一段对话时没有）
                                if let c = sections.heading(before: p) {
                                    ConversationHeading(conversation: c).padding(.top, p == 0 ? 0 : 12)
                                }
                                if let sp = turnSpeaker, sp != prevTurnSpeaker {
                                    SpeakerTurnChip(recordingID: recording.id, speaker: sp, library: library)
                                        .padding(.leading, 60)
                                }
                                // 干净版里整段都是语气词（又没有标记）时不显示这段
                                if !pMarks.isEmpty || shown[r].contains(where: { !$0.isEmpty }) {
                                    TranscriptParagraph(segments: Array(segs[r]), texts: Array(shown[r]), first: r.lowerBound,
                                                        current: current.flatMap { r.contains($0) ? $0 : nil },
                                                        marks: pMarks, heart: heart,
                                                        wearer: library.speakers.showsMarks && !hasSpeakers)
                                        .equatable()
                                }
                            }
                            .id(p)
                        }
                    }
                }
            }
        }
    }

    private var notDownloaded: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("This recording is still on your bean.", systemImage: "arrow.down.circle")
                .font(.headline)
            HStack(spacing: 10) {
                Button("Download over Bluetooth") { Task { await library.syncAll(ids: [recording.id]) } }
                    .buttonStyle(.borderedProminent)
                    .disabled(!device.isReady || device.activity != .idle)
                // 和侧栏、概览的「蓝牙约需 N 分钟」同一套算法和说法
                Text("About \(SyncStatus.phrase(library.downloadSeconds(recording))) over Bluetooth").font(.caption).foregroundStyle(.secondary)
            }
            if recording.duration > 600 {
                Button("Download over Wi‑Fi (faster)…") { confirmWifi = true }
                    .disabled(!device.isReady || device.activity != .idle)
            }
        }
    }
}

/// 全文怎么分：只有一段对话（或还没切段）时就是按停顿并成的段落；有多段时先按对话段分节，节内再并段落，
/// 段落不跨节。段的句子范围和转写对不上时（转写刚变、段还没重算）当作没有段
struct TranscriptSections {
    let paragraphs: [Range<Int>]
    /// 段落下标 → 从这个段落开始的对话段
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
            paras += TranscriptParagraphs.group(Array(segs[c.lines])).map { ($0.lowerBound + c.from)..<($0.upperBound + c.from) }
        }
        paragraphs = paras
        self.starts = starts
    }

    func heading(before paragraph: Int) -> Conversation? { starts[paragraph] }
}

/// 全文里一段对话的小标题：段摘要的标题（还没有时只有时间）、起止时刻和时长
struct ConversationHeading: View {
    let conversation: Conversation

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let t = conversation.summary?.title, !t.isEmpty {
                Text(t).font(.title3.weight(.semibold))
                Text(detail).font(.callout).foregroundStyle(.secondary)
            } else {
                Text(conversation.clockRange).font(.title3.weight(.semibold).monospacedDigit())
                Text(LibraryStore.clock(conversation.duration)).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var detail: String { "\(conversation.clockRange) · \(LibraryStore.clock(conversation.duration))" }
}

/// 转写的一段：左边是这段第一句的时间，右边是连在一起的句子。每句是一个链接，点了从那句播放；正在播的那句标亮
struct TranscriptParagraph: View, Equatable {
    let segments: [TranscriptSegment]
    /// 每句显示的文字（干净版或原文）；空的句子不显示（它的标记照样显示）
    let texts: [String]
    /// segments[0] 在整份转写里的下标
    let first: Int
    let current: Int?
    /// 重点标记：整份转写里的句子下标 → 落在这句的标记（秒）。这句前面放一个 ⚑，点了从标记处播放
    var marks: [Int: [Double]] = [:]
    /// 心力模式开着：设备叫「心力豆」
    var heart = false
    /// 「认出我的声音」开着：佩戴者说的句子前面放一个小圆点（WearerMark）
    var wearer = false

    static func == (a: Self, b: Self) -> Bool {
        a.first == b.first && a.current == b.current && a.segments == b.segments && a.texts == b.texts && a.marks == b.marks
            && a.heart == b.heart
            && a.wearer == b.wearer
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(LibraryStore.clock(segments.first?.start ?? 0))
                .font(.caption.monospacedDigit()).foregroundStyle(.tertiary)
                .frame(width: 46, alignment: .trailing)
                .accessibilityHidden(true)
            Text(attributed)
                .font(.system(size: 15))
                .lineSpacing(5)
                .tint(.primary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .help(marks.isEmpty ? Text("Click a sentence to play from there")
              : Text("Click a sentence to play from there. ⚑ marks a moment you double-tapped on your bean."))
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
                flag.foregroundColor = MacBeanTheme.ochre
                out += flag
            }
            guard !text.isEmpty else { continue }
            previous = text
            if wearer, seg.isWearer == true { out += WearerMark.prefix }
            // 显示用 text（过了词表的，读的时候按设置去掉语气词），不用 raw
            var piece = AttributedString(text)
            piece.link = URL(string: "openbean-seek://\(first + k)")
            if first + k == current {
                piece.foregroundColor = MacBeanTheme.accent
                piece.backgroundColor = MacBeanTheme.accent.opacity(0.14)
            }
            out += piece
        }
        return out
    }
}

/// 说话人标签胶囊：点击可弹出小卡片重命名该录音中的这位说话人
private struct SpeakerTurnChip: View {
    let recordingID: UInt32
    let speaker: Int
    let library: LibraryStore
    @State private var editing = false
    @State private var draft = ""

    private var tint: Color {
        switch speaker {
        case 0: return MacBeanTheme.accent
        case 1: return MacBeanTheme.sage
        case 2: return MacBeanTheme.ochre
        default: return MacBeanTheme.slate
        }
    }

    var body: some View {
        let label = library.speakerLabel(recordingID, speaker: speaker)
        Button {
            draft = library.speakerNames(recordingID)[speaker] ?? ""
            editing = true
        } label: {
            HStack(spacing: 5) {
                Circle().fill(tint).frame(width: 6, height: 6)
                Text(label).font(.caption.weight(.semibold)).foregroundStyle(tint)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(tint.opacity(0.12)))
        }
        .buttonStyle(.plain)
        .macPointerCursor()
        .help("Click to rename this speaker")
        .popover(isPresented: $editing, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Rename speaker").font(.headline)
                TextField(library.speakerLabel(recordingID, speaker: speaker), text: $draft,
                          prompt: Text(speaker == 0 ? String(localized: "Me") : String(localized: "Speaker \(speaker)")))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 190)
                    .onSubmit { save() }
                HStack {
                    Spacer()
                    Button("Cancel") { editing = false }
                    Button("Save") { save() }
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(14)
        }
    }

    private func save() {
        library.setSpeakerName(recordingID, speaker: speaker, name: draft)
        editing = false
    }
}

/// 详情页右侧没选中录音时
struct LibraryHome: View {
    let device: DeviceController
    let settings: Settings
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "waveform.circle").font(.system(size: 44)).foregroundStyle(.tertiary)
            Text("Select a recording").font(.title3.weight(.semibold))
            VStack(alignment: .leading, spacing: 8) {
                Label("Press your bean’s button to start recording", systemImage: "record.circle")
                Label("Select OpenBean Microphone in any voice app to use your bean as a Mac mic", systemImage: "waveform.and.mic")
                Label("Sync brings recordings to this Mac and transcribes them", systemImage: "arrow.triangle.2.circlepath")
            }
            .font(.callout).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - 播放

/// 播放条：播放键 + 波形（已播放部分着色，点哪里跳到哪里）+ 时间
struct PlayerStrip: View {
    @Bindable var player: PlayerModel
    let peaks: [Float]?

    var body: some View {
        HStack(spacing: 12) {
            Button { player.toggle() } label: {
                Image(systemName: player.playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(MacBeanTheme.accent))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.space, modifiers: [])
            .help("Play / Pause (Space)")

            WaveScrubber(peaks: peaks ?? [], progress: player.duration > 0 ? player.time / player.duration : 0) { f in
                player.seek(f * player.duration)
            }
            .frame(height: 40)

            Text("\(LibraryStore.clock(player.time)) / \(LibraryStore.clock(player.duration))")
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                .frame(minWidth: 84, alignment: .trailing)
        }
    }
}

struct WaveScrubber: View {
    let peaks: [Float]
    let progress: Double
    let seek: (Double) -> Void

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let n = max(Int(w / 3), 1)
            let bins = resample(n)
            ZStack(alignment: .leading) {
                bars(bins, w: w, h: h).foregroundStyle(MacBeanTheme.inkTertiary.opacity(0.32))
                bars(bins, w: w, h: h).foregroundStyle(MacBeanTheme.accent)
                    .mask(alignment: .leading) { Rectangle().frame(width: w * progress) }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in seek(min(max(v.location.x / w, 0), 1)) })
        }
    }

    private func bars(_ bins: [Float], w: CGFloat, h: CGFloat) -> some View {
        Canvas { ctx, size in
            let step = size.width / CGFloat(max(bins.count, 1))
            for (i, v) in bins.enumerated() {
                let bh = max(2, CGFloat(v) * size.height)
                let r = CGRect(x: CGFloat(i) * step, y: (size.height - bh) / 2, width: max(step - 1, 1), height: bh)
                ctx.fill(Path(roundedRect: r, cornerRadius: 1), with: .foreground)
            }
        }
    }

    private func resample(_ n: Int) -> [Float] {
        guard !peaks.isEmpty else { return Array(repeating: 0.08, count: n) }
        return (0..<n).map { i in
            let a = i * peaks.count / n, b = max(a + 1, (i + 1) * peaks.count / n)
            return peaks[a..<min(b, peaks.count)].max() ?? 0
        }
    }
}
