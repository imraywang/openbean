// SPDX-License-Identifier: Apache-2.0

import OpenBeanKit
import OpenBeanLibrary
import OpenBeanVoice
import SwiftUI

// MARK: - Today Tab (Editorial Daily Canvas & Living Timeline)

struct HeartTab: View {
    let model: MobileModel
    @State private var path = NavigationPath()
    @State private var showIntro = false
    @State private var introStep = 0
    @State private var demoApplied = false
    @Namespace private var zoomNamespace

    private var settings: Settings { model.settings }

    var body: some View {
        NavigationStack(path: $path) {
            HeartDayView(model: model, path: $path, zoomNamespace: zoomNamespace)
                .navigationDestination(for: ConversationKey.self) { key in
                    ConversationDetailView(library: model.library, key: key)
                        .navigationTransition(.zoom(sourceID: key, in: zoomNamespace))
                }
                .navigationDestination(for: HeartRoute.self) { r in
                    switch r {
                    case .settings: HeartSettingsView(model: model)
                    }
                }
        }
        .sheet(isPresented: $showIntro) {
            HeartIntroSheet(model: model, step: introStep)
        }
        .onChange(of: settings.heartMode) { _, now in
            Log.write(now ? "打开心力模式" : "关闭心力模式")
            if now { model.library.notes.diary.catchUp() } else { path = NavigationPath() }
        }
        .onAppear { applyDemoArguments() }
    }

    private func applyDemoArguments() {
        guard Flavor.isDemo, !demoApplied else { return }
        demoApplied = true
        let d = UserDefaults.standard
        if d.bool(forKey: "heartOff") { settings.heartMode = false }
        if d.object(forKey: "heartIntro") != nil {
            introStep = d.integer(forKey: "heartIntro")
            showIntro = true
        }
        if let s = d.string(forKey: "heartSync") {
            DemoHeartRun.apply(s, to: model.library.progress)
        }
        switch d.string(forKey: "heartOpen") {
        case "settings": path.append(HeartRoute.settings)
        case "segment":
            if let k = HeartDayView.conversations(model.library, day: model.library.dayBoundary.day(of: Date())).dropFirst().first?.key {
                path.append(k)
            }
        default: break
        }
    }
}

enum HeartRoute: Hashable { case settings }

struct ConversationKey: Hashable {
    var recording: UInt32
    var index: Int
}

struct DayItem: Identifiable {
    var key: ConversationKey
    var recording: Recording
    var conversation: Conversation
    var id: ConversationKey { key }
}

// MARK: - Editorial Day View

struct HeartDayView: View {
    let model: MobileModel
    @Binding var path: NavigationPath
    let zoomNamespace: Namespace.ID

    @State private var picked: Date?
    @State private var todos = DayTodoState()
    @State private var showDatePicker = false
    @State private var dayHaptic = 0
    @Bindable private var router = MobileRouter.shared

    private var library: LibraryStore { model.library }
    private var settings: Settings { model.settings }
    private var device: DeviceController { model.device }
    private var boundary: DayBoundary { library.dayBoundary }
    private var today: Date { boundary.day(of: Date()) }
    private var day: Date { picked.map { min($0, today) } ?? today }
    private var isToday: Bool { day >= today }
    private var heart: Bool { settings.mode.callsDeviceHeartBean }

    var body: some View {
        let file = library.notes.diary.day(day)
        let convs = Self.conversations(library, day: day)
        let waiting = untranscribed
        let onDevice = isToday ? library.recordings.filter { $0.onDevice && !$0.downloaded && !$0.isDictation } : []
        let empty = convs.isEmpty && file?.diary == nil && waiting.isEmpty

        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if Flavor.isInAppDemo {
                    HStack(spacing: 10) {
                        Image(systemName: "sparkles")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(BeanTheme.accent)
                        Text("Sample preview — simulated recordings & bean status")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(BeanTheme.ink)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Button("Exit") {
                            DemoSessionHost.shared.setDemoMode(false)
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BeanTheme.accent)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(BeanTheme.accent.opacity(0.10), in: Capsule())
                    .overlay(Capsule().strokeBorder(BeanTheme.accent.opacity(0.28), lineWidth: 0.5))
                }

                editorialHeader(convs: convs)

                weekStrip

                if isToday {
                    WearableStatusCard(model: model)
                }

                if isToday, library.progress.run != nil || library.uploads.hasPendingOrRetryable {
                    HeartSyncSection(model: model, onDevice: onDevice.count)
                }

                if !waiting.isEmpty {
                    waitingTranscriptionCard(waiting)
                }

                if empty {
                    zeroContextEmptyCard
                } else {
                    DiarySections(model: model, day: day, file: file, conversations: convs, todos: $todos)
                    let marks = Self.dayMarks(library, day: day)
                    if !marks.isEmpty {
                        markedMomentsSection(marks)
                    }
                    if !convs.isEmpty {
                        timelineSection(convs)
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 6)
            .padding(.bottom, 36)
        }
        .background(BeanTheme.canvas.ignoresSafeArea())
        .scrollEdgeEffectStyle(.soft, for: .all)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .simultaneousGesture(swipe)
        .refreshable { await model.device.refreshInfo() }
        .sensoryFeedback(.selection, trigger: dayHaptic)
        .task(id: library.notes.diary.key(day)) { todos = TodoFile.read(library.notes.diary.key(day)) }
        .onChange(of: router.todayRequests) { _, _ in picked = nil; path = NavigationPath() }
        .sheet(isPresented: $showDatePicker) {
            NavigationStack {
                DatePicker("Jump to day", selection: Binding(get: { day }, set: { d in
                    let chosen = boundary.day(of: d)
                    picked = chosen >= today ? nil : chosen
                    showDatePicker = false
                }), in: ...today, displayedComponents: .date)
                .datePickerStyle(.graphical)
                .tint(BeanTheme.accent)
                .padding()
                .navigationTitle("Jump to day")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Today") { picked = nil; showDatePicker = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { showDatePicker = false }
                    }
                }
            }
            .presentationDetents([.medium])
        }
        .onAppear {
            let back = UserDefaults.standard.integer(forKey: "heartDaysBack")
            if Flavor.isDemo, picked == nil, back > 0 { picked = boundary.day(today, offsetBy: -back) }
        }
    }

    // MARK: - Editorial Header

    private func editorialHeader(convs: [DayItem]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(BeanTheme.editorialTitle)
                    .tracking(-0.5)
                    .foregroundStyle(BeanTheme.ink)
                Spacer()
                if !isToday {
                    Button("Back to Today") {
                        dayHaptic += 1
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { picked = nil }
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.glass)
                    .controlSize(.small)
                }
            }

            HStack(spacing: 6) {
                Text(verbatim: day.formatted(.dateTime.month().day().weekday(.wide)))
                if !convs.isEmpty {
                    Text(verbatim: "·")
                    Text(verbatim: summaryLine(convs.map(\.conversation)))
                }
            }
            .font(.subheadline)
            .foregroundStyle(BeanTheme.inkSecondary)
        }
        .padding(.horizontal, 2)
    }

    // MARK: - 7-Day Memory Dot Strip (Things 3 borderless date ribbon, Monday-first)

    private var weekStrip: some View {
        let daysWithData = Set(library.recordings.filter { !$0.isDictation }.map { boundary.day(of: $0.start) })
        let weekday = boundary.calendar.component(.weekday, from: day) // 1=Sun, 2=Mon...7=Sat
        let offsetFromMonday = (weekday + 5) % 7
        let monday = boundary.day(day, offsetBy: -offsetFromMonday)
        let weekDays: [Date] = (0..<7).map { boundary.day(monday, offsetBy: $0) }
        return HStack(spacing: 4) {
            ForEach(weekDays, id: \.self) { d in
                let selected = (d == day)
                let isToday = (d == today)
                let isFuture = (d > today)
                let hasMemory = !isFuture && daysWithData.contains(d)
                let dayNumber = Calendar.current.component(.day, from: d)
                Button {
                    dayHaptic += 1
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.84)) {
                        picked = (d >= today) ? nil : d
                    }
                } label: {
                    VStack(spacing: 5) {
                        Text(verbatim: d.formatted(.dateTime.weekday(.narrow)))
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(
                                isFuture ? BeanTheme.inkTertiary.opacity(0.42)
                                : (selected ? Color.white.opacity(0.78) : BeanTheme.inkTertiary)
                            )
                        Text(verbatim: "\(dayNumber)")
                            .font(.subheadline.monospacedDigit().weight(selected || isToday ? .bold : .medium))
                            .foregroundStyle(
                                isFuture ? BeanTheme.inkTertiary.opacity(0.42)
                                : (selected ? Color.white : (isToday ? BeanTheme.accent : BeanTheme.ink))
                            )
                        Circle()
                            .fill(hasMemory ? (selected ? Color.white.opacity(0.88) : BeanTheme.accent) : Color.clear)
                            .frame(width: 3.5, height: 3.5)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background {
                        if selected {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(BeanTheme.accent)
                        } else if isToday {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(BeanTheme.accent.opacity(0.4), lineWidth: 1)
                        }
                    }
                }
                .buttonStyle(.plain)
                .disabled(isFuture)
            }
        }
        .padding(.vertical, 2)
    }

    // MARK: - Toolbar (Living Bean Pill + Calendar + Settings)

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button {
                router.showBeanSheet = true
            } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(toolbarDotColor)
                        .frame(width: 7, height: 7)
                    Text(toolbarBeanLabel)
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(BeanTheme.ink)
                }
                .padding(.horizontal, 4)
            }
            .accessibilityLabel("Open recorder details")
        }

        ToolbarItemGroup(placement: .topBarTrailing) {
            Button { showDatePicker = true } label: {
                Image(systemName: "calendar")
            }
            .accessibilityLabel("Jump to day")

            Button { router.showSettingsSheet = true } label: {
                Image(systemName: "slider.horizontal.3")
            }
            .accessibilityLabel("Settings")
        }
    }

    private var isWifiSyncing: Bool {
        if library.wifiRunning { return true }
        if case .wifi = library.sync { return true }
        return false
    }

    private var toolbarDotColor: Color {
        if device.bindingRequired { return BeanTheme.ochre }
        if isWifiSyncing { return BeanTheme.accent }
        if device.connectionPaused { return BeanTheme.inkTertiary }
        if !device.isReady { return BeanTheme.inkTertiary }
        if device.isRecording { return BeanTheme.signal }
        if device.isInCase == true { return BeanTheme.slate }
        return BeanTheme.sage
    }

    private var toolbarBeanLabel: String {
        if device.bindingRequired { return String(localized: "Key needed") }
        if isWifiSyncing {
            return library.wifiProgress.map { "Wi‑Fi \($0.percent)%" } ?? "Wi‑Fi"
        }
        if device.connectionPaused { return String(localized: "Paused") }
        if !device.isReady { return String(localized: "Bean") }
        if let b = device.battery ?? device.info?.micBattery { return "\(b)%" }
        return String(localized: "Connected")
    }

    // MARK: - Waiting Transcription Banner

    private func waitingTranscriptionCard(_ waiting: [Recording]) -> some View {
        EditorialCard(tint: BeanTheme.ochre, padding: 16) {
            HStack(spacing: 12) {
                Image(systemName: "waveform.badge.ellipsis")
                    .font(.title3)
                    .foregroundStyle(BeanTheme.ochre)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(waiting.count) recordings waiting to transcribe")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(BeanTheme.ink)
                    Text("Tap to turn speech into searchable notes and today's journal.")
                        .font(.caption)
                        .foregroundStyle(BeanTheme.inkSecondary)
                }
                Spacer(minLength: 4)
                if library.transcribing.isEmpty {
                    Button("Transcribe") { transcribe(waiting) }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
        }
    }

    // MARK: - Double-Tap Marked Moments Carousel

    private struct DayMarkItem: Identifiable {
        let id: String
        let recording: Recording
        let offsetSeconds: Double
        let wallTime: Date
        let quote: String?
    }

    private static func dayMarks(_ library: LibraryStore, day: Date) -> [DayMarkItem] {
        let b = library.dayBoundary
        var items: [DayMarkItem] = []
        for r in library.recordings where r.downloaded && !r.isDictation && b.day(of: r.start) == day {
            let marks = library.marks(r.id)
            guard !marks.isEmpty else { continue }
            let segs = library.transcript(r.id)
            let spans = segs.map { ($0.start, $0.end) }
            let shown = library.readingLines(r.id)
            for (idx, m) in marks.enumerated() {
                let quote: String? = MarkPlacement.line(for: m, spans: spans).flatMap { i in
                    if i < shown.count, !shown[i].isEmpty { return shown[i] }
                    return i < segs.count ? segs[i].text : nil
                }
                items.append(DayMarkItem(
                    id: "\(r.id)-\(idx)",
                    recording: r,
                    offsetSeconds: m,
                    wallTime: r.start.addingTimeInterval(m),
                    quote: quote
                ))
            }
        }
        return items.sorted { $0.wallTime < $1.wallTime }
    }

    private func markedMomentsSection(_ marks: [DayMarkItem]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionKicker(title: "Marked moments", trailing: "\(marks.count)")

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(marks) { item in
                        Button {
                            if Playback.hasAudio(item.recording) {
                                let spans = library.transcript(item.recording.id).map { ($0.start, $0.end) }
                                let start = MarkPlacement.playbackStart(for: item.offsetSeconds, spans: spans)
                                Playback.shared.open(item.recording, library: library)
                                Playback.shared.play(from: start)
                            } else {
                                router.openRecordingId = item.recording.id
                                router.tab = .recordings
                            }
                        } label: {
                            EditorialCard(tint: BeanTheme.ochre, padding: 14) {
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack(spacing: 6) {
                                        Image(systemName: "flag.fill")
                                            .font(.caption2)
                                            .foregroundStyle(BeanTheme.ochre)
                                        Text(verbatim: item.wallTime.formatted(date: .omitted, time: .shortened))
                                            .font(.caption.monospacedDigit().weight(.semibold))
                                            .foregroundStyle(BeanTheme.ink)
                                        Spacer()
                                        Image(systemName: "play.fill")
                                            .font(.caption2)
                                            .foregroundStyle(BeanTheme.inkTertiary)
                                    }
                                    Text(item.quote ?? String(localized: "Double-tap mark"))
                                        .font(.caption)
                                        .foregroundStyle(BeanTheme.inkSecondary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                }
                                .frame(width: 210, alignment: .leading)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 2)
            }
            .scrollClipDisabled()
        }
    }

    // MARK: - Chronological Conversations Timeline

    private func timelineSection(_ items: [DayItem]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionKicker(title: "Timeline", trailing: summaryLine(items.map(\.conversation)))

            VStack(spacing: 12) {
                ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                    HStack(alignment: .top, spacing: 12) {
                        // Left timeline rail
                        VStack(spacing: 4) {
                            Text(verbatim: item.conversation.wallStart.formatted(date: .omitted, time: .shortened))
                                .font(.caption2.monospacedDigit().weight(.medium))
                                .foregroundStyle(BeanTheme.inkSecondary)
                                .frame(width: 48, alignment: .trailing)
                            Circle()
                                .fill(BeanTheme.accent.opacity(0.85))
                                .frame(width: 6, height: 6)
                            if idx < items.count - 1 {
                                Rectangle()
                                    .fill(BeanTheme.hairline)
                                    .frame(width: 1)
                                    .frame(maxHeight: .infinity)
                            }
                        }
                        .padding(.top, 14)

                        NavigationLink(value: item.key) {
                            EditorialCard(padding: 16) {
                                ConversationRow(library: library, recording: item.recording, conversation: item.conversation)
                            }
                            .matchedTransitionSource(id: item.key, in: zoomNamespace)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: - Zero-Context Warm Empty State

    private var zeroContextEmptyCard: some View {
        EditorialCard(padding: 22) {
            VStack(alignment: .leading, spacing: 16) {
                Text(isToday ? "Your day hasn't started yet" : "A quiet day")
                    .font(BeanTheme.editorialHeading)
                    .foregroundStyle(BeanTheme.ink)

                if isToday {
                    Text("You don't need to open this app to record. Just wear your bean:")
                        .font(.subheadline)
                        .foregroundStyle(BeanTheme.inkSecondary)

                    VStack(alignment: .leading, spacing: 10) {
                        miniHint(step: "1", text: "Press the button on the bean to capture a thought or conversation.")
                        miniHint(step: "2", text: "Double-tap the top anytime to mark an important moment.")
                        miniHint(step: "3", text: "Drop it back in its case — your story and to-dos appear right here.")
                    }
                } else {
                    Text("No recordings were captured on this day.")
                        .font(.subheadline)
                        .foregroundStyle(BeanTheme.inkSecondary)
                }

                if let prev = previousDayWithRecordings {
                    Button {
                        dayHaptic += 1
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { picked = prev }
                    } label: {
                        Label("Jump to \(prev.formatted(.dateTime.month().day().weekday(.wide)))", systemImage: "arrow.uturn.backward")
                            .font(.subheadline.weight(.medium))
                    }
                    .buttonStyle(.glass)
                    .padding(.top, 2)
                }
            }
        }
    }

    private func miniHint(step: String, text: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(step)
                .font(.caption2.monospacedDigit().weight(.bold))
                .foregroundStyle(BeanTheme.accent)
                .frame(width: 20, height: 20)
                .background(BeanTheme.accent.opacity(0.12), in: Circle())
            Text(text)
                .font(.subheadline)
                .foregroundStyle(BeanTheme.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Helpers

    private var title: String {
        if isToday { return String(localized: "Today") }
        if day == boundary.day(today, offsetBy: -1) { return String(localized: "Yesterday") }
        return day.formatted(.dateTime.month().day())
    }

    private func go(_ offset: Int) {
        let d = boundary.day(day, offsetBy: offset)
        dayHaptic += 1
        withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) { picked = d >= today ? nil : d }
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 30).onEnded { v in
            let dx = v.translation.width, dy = v.translation.height
            guard abs(dx) > 80, abs(dx) > abs(dy) * 2 else { return }
            if dx > 0 { go(-1) } else if !isToday { go(1) }
        }
    }

    static func conversations(_ library: LibraryStore, day: Date) -> [DayItem] {
        _ = library.conversations.revision
        let b = library.dayBoundary
        let interval = b.interval(of: day)
        var out: [DayItem] = []
        for r in library.recordings where r.transcribed && !r.isDictation && r.start < interval.end
            && r.start >= interval.start.addingTimeInterval(-86_400) {
            for c in library.conversations.conversations(r.id) where b.day(of: c.wallStart) == day {
                out.append(DayItem(key: ConversationKey(recording: r.id, index: c.index), recording: r, conversation: c))
            }
        }
        return out.sorted { $0.conversation.wallStart < $1.conversation.wallStart }
    }

    private var untranscribed: [Recording] {
        library.recordings.filter { $0.downloaded && !$0.transcribed && !$0.isDictation && boundary.day(of: $0.start) == day }
    }

    private func transcribe(_ rs: [Recording]) {
        Task { for r in rs.sorted(by: { $0.start < $1.start }) { await library.transcribe(r.id) } }
    }

    private func summaryLine(_ cs: [Conversation]) -> String {
        let secs = cs.reduce(0) { $0 + $1.duration }
        let units: Set<Duration.UnitsFormatStyle.Unit> = secs >= 3600 ? [.hours, .minutes] : [.minutes]
        return String(localized: "\(cs.count) moments · \(Duration.seconds(max(secs, 60)).formatted(.units(allowed: units, width: .abbreviated)))")
    }

    private var previousDayWithRecordings: Date? {
        library.recordings.lazy.filter { !$0.isDictation }.map { boundary.day(of: $0.start) }.filter { $0 < day }.max()
    }
}

// MARK: - Conversation Timeline Card Content

struct ConversationRow: View {
    let library: LibraryStore
    let recording: Recording
    let conversation: Conversation

    var body: some View {
        let s = conversation.summary
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(verbatim: LibraryStore.clock(conversation.duration))
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(BeanTheme.inkSecondary)
                if let n = s?.todos.count, n > 0 {
                    HStack(spacing: 3) {
                        Image(systemName: "checklist").imageScale(.small)
                        Text("\(n)")
                    }
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(BeanTheme.accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(BeanTheme.accent.opacity(0.11), in: Capsule())
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(BeanTheme.inkTertiary)
            }

            Text(verbatim: Self.title(conversation, library: library, recording: recording))
                .font(.headline)
                .foregroundStyle(BeanTheme.ink)
                .lineLimit(2)

            if let lead = s?.summary, !lead.isEmpty {
                Text(lead)
                    .font(.subheadline)
                    .foregroundStyle(BeanTheme.inkSecondary)
                    .lineSpacing(2)
                    .lineLimit(3)
            } else if conversation.kind == "fragment" {
                Text("A quick note")
                    .font(.subheadline)
                    .foregroundStyle(BeanTheme.inkTertiary)
            }
        }
    }

    static func title(_ c: Conversation, library: LibraryStore, recording r: Recording) -> String {
        if let t = c.summary?.title, !t.isEmpty { return t }
        let shown = library.readingLines(r.id)
        if let i = c.spokenLines.first(where: { $0 < shown.count && !shown[$0].isEmpty }) { return shown[i] }
        return String(localized: "Conversation")
    }
}

// MARK: - Demo Sync Run

enum DemoHeartRun {
    @MainActor static func apply(_ name: String, to p: SyncProgress) {
        var r = SyncRun(ids: [1, 2, 3], options: SyncRun.Options(), now: Date().addingTimeInterval(-900))
        for id: UInt32 in [1, 2, 3] { r.recordDownloaded(id) }
        r.downloadEnded()
        switch name {
        case "running":
            r.recordTranscribed(1, ok: true); r.recordTranscribed(2, ok: true)
            r.recordDiary(1, .written)
        default:
            for id: UInt32 in [1, 2, 3] { r.recordTranscribed(id, ok: true); r.recordDiary(id, .written) }
            r.recordCleanUp(1, .deleted); r.recordCleanUp(2, .deleted); r.recordCleanUp(3, .deleted)
            _ = r.markFinishedIfSettled(now: Date().addingTimeInterval(-600))
        }
        p.demoSet(r, expanded: name == "expanded")
    }
}
