// SPDX-License-Identifier: Apache-2.0

import OpenBeanKit
import OpenBeanLibrary
import OpenBeanVoice
import SwiftUI
import UIKit

// MARK: - Today Tab (Editorial Daily Canvas & Living Timeline)

struct HeartTab: View {
    let model: MobileModel
    @State private var path = NavigationPath()
    @State private var showIntro = false
    @State private var introStep = 0
    @State private var demoApplied = false

    private var settings: Settings { model.settings }

    var body: some View {
        NavigationStack(path: $path) {
            HeartDayView(model: model, path: $path)
                .navigationDestination(for: ConversationKey.self) { key in
                    ConversationDetailView(library: model.library, key: key)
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
        let onDevice = isToday ? library.pendingDownloads() : []
        let liveInAccessory = BottomAccessoryBar.hasLiveHardwareActivity(model: model)
        let hasFailedSyncRun = library.progress.run.map {
            $0.isFinished && $0.steps.contains(where: { $0.state == .failed })
        } ?? false
        let empty = convs.isEmpty && file?.diary == nil && waiting.isEmpty

        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if Flavor.isInAppDemo {
                    HStack(spacing: 10) {
                        Image(systemName: "sparkles")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(BeanTheme.accent)
                        Text("Sample preview — simulated recordings & bean status")
                            .font(BeanTheme.meta)
                            .foregroundStyle(BeanTheme.ink)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Button("Exit") {
                            DemoSessionHost.shared.setDemoMode(false)
                        }
                        .font(BeanTheme.meta.weight(.semibold))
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
                    if !liveInAccessory || device.bindingRequired {
                        WearableStatusCard(model: model)
                    }
                }

                if isToday && !liveInAccessory && (library.uploads.failedCount > 0 || hasFailedSyncRun) {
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
        .toolbar(path.isEmpty ? .visible : .hidden, for: .tabBar)
        .simultaneousGesture(swipe)
        .refreshable {
            await model.device.refreshInfo()
            if model.device.isReady { await model.library.refreshDeviceList() }
        }
        .sensoryFeedback(.selection, trigger: dayHaptic)
        .task(id: library.notes.diary.key(day)) { todos = TodoFile.read(library.notes.diary.key(day)) }
        .onChange(of: router.todayRequests) { _, _ in picked = nil; path = NavigationPath() }
        .sheet(isPresented: $showDatePicker) {
            let mondayCalendar: Calendar = {
                var cal = boundary.calendar
                cal.firstWeekday = 2
                return cal
            }()
            let memoryDays: Set<CalendarDayKey> = Set(
                library.recordings
                    .filter { !$0.isDictation }
                    .map { CalendarDayKey(date: boundary.day(of: $0.start), calendar: mondayCalendar) }
            )
            NavigationStack {
                VStack(spacing: 10) {
                    EditorialCard(padding: 6) {
                        MemoryCalendarView(
                            selectedDay: day,
                            today: today,
                            calendar: mondayCalendar,
                            memoryDays: memoryDays
                        ) { d in
                            let chosen = boundary.calendar.startOfDay(for: d)
                            dayHaptic += 1
                            picked = chosen >= today ? nil : chosen
                            showDatePicker = false
                        }
                        .frame(maxWidth: .infinity)
                        .fixedSize(horizontal: false, vertical: true)
                    }

                    HStack(spacing: 6) {
                        Circle()
                            .fill(BeanTheme.accent)
                            .frame(width: 5.5, height: 5.5)
                        Text("Days with recordings")
                            .font(BeanTheme.meta)
                            .foregroundStyle(BeanTheme.inkSecondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 6)

                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .background(BeanTheme.canvas.ignoresSafeArea())
                .navigationTitle("Jump to day")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Today") {
                            dayHaptic += 1
                            picked = nil
                            showDatePicker = false
                        }
                        .foregroundStyle(isToday ? BeanTheme.inkTertiary : BeanTheme.accent)
                        .disabled(isToday)
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            showDatePicker = false
                        } label: {
                            Image(systemName: "xmark")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(BeanTheme.inkSecondary)
                        }
                        .accessibilityLabel("Close")
                    }
                }
            }
            .presentationDetents([.height(620), .large])
            .presentationDragIndicator(.visible)
            .presentationBackground(BeanTheme.canvas)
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
                    .beanPageTitle()
                    .foregroundStyle(BeanTheme.ink)
                Spacer()
                if !isToday {
                    Button("Back to Today") {
                        dayHaptic += 1
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { picked = nil }
                    }
                    .font(BeanTheme.meta.weight(.semibold))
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
            .font(BeanTheme.meta)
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
                            .font(BeanTheme.sectionKicker)
                            .foregroundStyle(
                                isFuture ? BeanTheme.inkTertiary.opacity(0.42)
                                : (selected ? Color.white.opacity(0.78) : BeanTheme.inkTertiary)
                            )
                        Text(verbatim: "\(dayNumber)")
                            .font(BeanTheme.secondaryBody.monospacedDigit().weight(selected || isToday ? .bold : .medium))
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
        if BottomAccessoryBar.isSyncing(library) || library.uploads.isRunning {
            ToolbarItem(placement: .topBarLeading) {
                SyncToolbarPill(model: model)
            }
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

    // MARK: - Waiting Transcription Banner

    private func waitingTranscriptionCard(_ waiting: [Recording]) -> some View {
        EditorialCard(tint: BeanTheme.ochre, padding: 16) {
            HStack(spacing: 12) {
                Image(systemName: "waveform.badge.ellipsis")
                    .font(.title3)
                    .foregroundStyle(BeanTheme.ochre)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(waiting.count) recordings waiting to transcribe")
                        .font(BeanTheme.secondaryBody.weight(.semibold))
                        .foregroundStyle(BeanTheme.ink)
                    Text("Tap to turn speech into searchable notes and today's journal.")
                        .font(BeanTheme.meta)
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
                                            .font(BeanTheme.meta.weight(.semibold))
                                            .foregroundStyle(BeanTheme.ink)
                                        Spacer()
                                        Image(systemName: "play.fill")
                                            .font(.caption2)
                                            .foregroundStyle(BeanTheme.inkTertiary)
                                    }
                                    Text(item.quote ?? String(localized: "Double-tap mark"))
                                        .font(BeanTheme.meta)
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
                                .font(BeanTheme.meta)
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
                    .beanHeroTitle()
                    .foregroundStyle(BeanTheme.ink)

                if isToday {
                    Text("You don't need to open this app to record. Just wear your bean:")
                        .beanSecondaryStyle()
                        .foregroundStyle(BeanTheme.inkSecondary)

                    VStack(alignment: .leading, spacing: 10) {
                        miniHint(step: "1", text: "Press the button on the bean to capture a thought or conversation.")
                        miniHint(step: "2", text: "Double-tap the top anytime to mark an important moment.")
                        miniHint(step: "3", text: "Drop it back in its case — your story and to-dos appear right here.")
                    }
                } else {
                    Text("No recordings were captured on this day.")
                        .beanSecondaryStyle()
                        .foregroundStyle(BeanTheme.inkSecondary)
                }

                if let prev = previousDayWithRecordings {
                    Button {
                        dayHaptic += 1
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { picked = prev }
                    } label: {
                        Label("Jump to \(prev.formatted(.dateTime.month().day().weekday(.wide)))", systemImage: "arrow.uturn.backward")
                            .font(BeanTheme.secondaryBody.weight(.medium))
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
                .font(BeanTheme.meta.weight(.semibold))
                .foregroundStyle(BeanTheme.accent)
                .frame(width: 20, height: 20)
                .background(BeanTheme.accent.opacity(0.12), in: Circle())
            Text(text)
                .beanSecondaryStyle()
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
                    .font(BeanTheme.meta)
                    .foregroundStyle(BeanTheme.inkSecondary)
                if let n = s?.todos.count, n > 0 {
                    HStack(spacing: 3) {
                        Image(systemName: "checklist").imageScale(.small)
                        Text("\(n)")
                    }
                    .font(BeanTheme.meta.weight(.semibold))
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
                .font(BeanTheme.cardTitle)
                .foregroundStyle(BeanTheme.ink)
                .lineLimit(2)

            if let lead = s?.summary, !lead.isEmpty {
                Text(lead)
                    .beanSecondaryStyle()
                    .foregroundStyle(BeanTheme.inkSecondary)
                    .lineLimit(3)
            } else if conversation.kind == "fragment" {
                Text("A quick note")
                    .beanSecondaryStyle()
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

// MARK: - Native UICalendarView with Memory Dots

private struct CalendarDayKey: Hashable {
    let year: Int
    let month: Int
    let day: Int

    init(date: Date, calendar: Calendar) {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        self.year = c.year ?? 0
        self.month = c.month ?? 0
        self.day = c.day ?? 0
    }

    init?(components c: DateComponents) {
        guard let y = c.year, let m = c.month, let d = c.day else { return nil }
        self.year = y
        self.month = m
        self.day = d
    }

    var dateComponents: DateComponents {
        DateComponents(year: year, month: month, day: day)
    }
}

private struct MemoryCalendarView: UIViewRepresentable {
    let selectedDay: Date
    let today: Date
    let calendar: Calendar
    let memoryDays: Set<CalendarDayKey>
    let onSelect: (Date) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(calendar: calendar, today: today, memoryDays: memoryDays, onSelect: onSelect)
    }

    func makeUIView(context: Context) -> UICalendarView {
        let view = UICalendarView()
        view.calendar = calendar
        view.locale = .autoupdatingCurrent
        view.fontDesign = .default
        view.tintColor = UIColor(BeanTheme.accent)
        view.backgroundColor = .clear
        let endOfToday = calendar.date(bySettingHour: 23, minute: 59, second: 59, of: today) ?? today
        view.availableDateRange = DateInterval(start: .distantPast, end: endOfToday)
        view.wantsDateDecorations = true
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.delegate = context.coordinator

        let selection = UICalendarSelectionSingleDate(delegate: context.coordinator)
        let comps = calendar.dateComponents([.era, .year, .month, .day], from: selectedDay)
        selection.setSelected(comps, animated: false)
        view.selectionBehavior = selection
        view.visibleDateComponents = calendar.dateComponents([.era, .year, .month], from: selectedDay)
        return view
    }

    func updateUIView(_ view: UICalendarView, context: Context) {
        let oldMemoryDays = context.coordinator.memoryDays
        context.coordinator.calendar = calendar
        context.coordinator.today = today
        context.coordinator.memoryDays = memoryDays
        context.coordinator.onSelect = onSelect

        let endOfToday = calendar.date(bySettingHour: 23, minute: 59, second: 59, of: today) ?? today
        view.tintColor = UIColor(BeanTheme.accent)
        view.availableDateRange = DateInterval(start: .distantPast, end: endOfToday)

        if let selection = view.selectionBehavior as? UICalendarSelectionSingleDate {
            let target = calendar.dateComponents([.era, .year, .month, .day], from: selectedDay)
            if selection.selectedDate?.year != target.year
                || selection.selectedDate?.month != target.month
                || selection.selectedDate?.day != target.day {
                selection.setSelected(target, animated: false)
            }
        }

        if oldMemoryDays != memoryDays {
            let changed = oldMemoryDays.symmetricDifference(memoryDays).map(\.dateComponents)
            view.reloadDecorations(forDateComponents: changed, animated: false)
        }
    }

    final class Coordinator: NSObject, UICalendarViewDelegate, UICalendarSelectionSingleDateDelegate {
        var calendar: Calendar
        var today: Date
        var memoryDays: Set<CalendarDayKey>
        var onSelect: (Date) -> Void

        init(calendar: Calendar, today: Date, memoryDays: Set<CalendarDayKey>, onSelect: @escaping (Date) -> Void) {
            self.calendar = calendar
            self.today = today
            self.memoryDays = memoryDays
            self.onSelect = onSelect
        }

        func calendarView(_ calendarView: UICalendarView, decorationFor dateComponents: DateComponents) -> UICalendarView.Decoration? {
            guard let key = CalendarDayKey(components: dateComponents), memoryDays.contains(key) else {
                return nil
            }
            return .default(color: UIColor(BeanTheme.accent), size: .small)
        }

        func dateSelection(_ selection: UICalendarSelectionSingleDate, canSelectDate dateComponents: DateComponents?) -> Bool {
            guard let dc = dateComponents, let date = calendar.date(from: dc) else { return false }
            return calendar.startOfDay(for: date) <= calendar.startOfDay(for: today)
        }

        func dateSelection(_ selection: UICalendarSelectionSingleDate, didSelectDate dateComponents: DateComponents?) {
            guard let dc = dateComponents, let date = calendar.date(from: dc) else { return }
            onSelect(date)
        }
    }
}
