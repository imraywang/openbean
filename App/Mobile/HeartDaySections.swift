// SPDX-License-Identifier: Apache-2.0

import OpenBeanKit
import OpenBeanLibrary
import SwiftUI
import UIKit

// MARK: - Editorial Pipeline Banner (Sync → Transcribe → Segment → Diary → Upload)

struct HeartSyncSection: View {
    let model: MobileModel
    let onDevice: Int

    private var progress: SyncProgress { model.library.progress }
    private var library: LibraryStore { model.library }

    var body: some View {
        let uploads = library.uploads
        if let run = progress.run, !progress.dismissed {
            EditorialCard(padding: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    Button {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { progress.expanded.toggle() }
                    } label: {
                        collapsed(run)
                    }
                    .buttonStyle(.plain)

                    if progress.expanded {
                        Divider()
                        VStack(spacing: 12) {
                            ForEach(MobileSyncSteps.rows(run), id: \.step) { row in
                                StepRow(row: row, detail: detail(row, run))
                            }
                            if uploads.isConfigured || uploads.hasPendingOrRetryable {
                                uploadStatusRow
                            }
                            if run.progress(.diary).note == .llmUnreachable {
                                Label("The LLM service isn't reachable, so the diary was skipped. It's written once the service is back.",
                                      systemImage: "exclamationmark.triangle")
                                    .font(.caption)
                                    .foregroundStyle(BeanTheme.ochre)
                            }
                        }
                    }
                }
            }
        } else if uploads.hasPendingOrRetryable {
            EditorialCard(padding: 16) {
                uploadStatusRow
            }
        }
    }

    @ViewBuilder
    private var uploadStatusRow: some View {
        let uploads = library.uploads
        HStack(alignment: .top, spacing: 12) {
            Group {
                if uploads.isRunning {
                    ProgressView().controlSize(.small)
                } else if uploads.failedCount > 0 {
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(BeanTheme.ochre)
                } else if uploads.pendingCount > 0 {
                    Image(systemName: "arrow.up.circle").foregroundStyle(BeanTheme.teal)
                } else {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(BeanTheme.sage)
                }
            }
            .frame(width: 22, height: 22)

            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text("Upload to server").font(.subheadline.weight(.medium)).foregroundStyle(BeanTheme.ink)
                    Spacer()
                    if let p = uploads.progress.values.first {
                        Text("\(Int(p * 100))%").font(.caption.monospacedDigit()).foregroundStyle(BeanTheme.inkSecondary)
                    } else if uploads.failedCount > 0 {
                        Text("\(uploads.failedCount) failed").font(.caption).foregroundStyle(BeanTheme.ochre)
                    } else if uploads.pendingCount > 0 {
                        Text("\(uploads.pendingCount) queued").font(.caption).foregroundStyle(BeanTheme.inkSecondary)
                    } else {
                        Text("Up to date").font(.caption).foregroundStyle(BeanTheme.inkSecondary)
                    }
                }
                if let block = uploads.networkBlockReason, uploads.pendingCount > 0 {
                    Text(block == .offline ? "Waiting for internet connection." : "Waiting for Wi‑Fi.")
                        .font(.caption2).foregroundStyle(BeanTheme.inkSecondary)
                }
                if uploads.failedCount > 0 {
                    Button("Retry failed uploads") { uploads.retryAllFailed() }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BeanTheme.accent)
                }
            }
        }
    }

    private func collapsed(_ run: SyncRun) -> some View {
        let failed = run.steps.contains { $0.state == .failed }
        return HStack(spacing: 10) {
            if run.isFinished {
                Image(systemName: failed ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(failed ? BeanTheme.ochre : BeanTheme.sage)
                Text(verbatim: SyncRunText.collapsed(run))
                    .font(.subheadline)
                    .foregroundStyle(BeanTheme.ink)
                    .lineLimit(2)
            } else {
                ProgressView().controlSize(.small)
                if let cur = MobileSyncSteps.current(run) {
                    Text(verbatim: Self.title(cur.step) + " · " + Self.status(cur))
                        .font(.subheadline)
                        .foregroundStyle(BeanTheme.ink)
                }
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.down")
                .font(.caption.weight(.semibold))
                .foregroundStyle(BeanTheme.inkTertiary)
                .rotationEffect(.degrees(progress.expanded ? 180 : 0))
        }
        .contentShape(Rectangle())
    }

    private func detail(_ row: MobileSyncRow, _ run: SyncRun) -> String? {
        switch row.step {
        case .sync:
            if case let .downloading(_, done, total, f, kbps) = library.sync {
                var s = String(localized: "Downloading \(done + 1) of \(total)") + String(format: " · %d%% · %.1f KB/s", Int(f * 100), kbps)
                if let left = library.syncSecondsLeft { s += " · " + String(localized: "about \(DeviceTab.minutes(left)) left") }
                return s
            }
            if case let .wifi(msg) = library.sync { return msg }
            if run.progress(.cleanUp).note == .deviceBusy { return SyncRunText.status(run.progress(.cleanUp)) }
            return SyncRunText.cleanUpSummary(run)
        case .transcribe:
            if let p = library.transcribing.values.first { return String(localized: "Transcribing \(Int(p * 100))%") }
            if row.progress.state == .running, !library.syncRunning {
                return String(localized: "Runs in the background when iOS allows it, or when you open OpenBean.")
            }
            return nil
        case .segment:
            return row.progress.state == .done ? String(localized: "Split by pauses, on this iPhone") : nil
        case .diary:
            return nil
        }
    }

    static func status(_ row: MobileSyncRow) -> String {
        if row.step == .segment, row.progress.state == .done { return String(localized: "\(row.progress.done) split") }
        return SyncRunText.status(row.progress)
    }

    static func title(_ s: MobileSyncStep) -> String {
        switch s {
        case .sync: return String(localized: "Sync")
        case .transcribe: return String(localized: "Transcribe")
        case .segment: return String(localized: "Split into conversations")
        case .diary: return String(localized: "Write diary")
        }
    }
}

private struct StepRow: View {
    let row: MobileSyncRow
    let detail: String?

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            icon.frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: HeartSyncSection.title(row.step))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(BeanTheme.ink)
                    Spacer()
                    Text(verbatim: HeartSyncSection.status(row))
                        .font(.caption)
                        .foregroundStyle(tint)
                        .monospacedDigit()
                        .multilineTextAlignment(.trailing)
                }
                if let detail {
                    Text(verbatim: detail).font(.caption2).foregroundStyle(BeanTheme.inkSecondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var tint: Color {
        switch row.progress.state {
        case .failed: return BeanTheme.signal
        case .skipped where row.progress.note == .llmUnreachable: return BeanTheme.ochre
        default: return BeanTheme.inkSecondary
        }
    }

    @ViewBuilder private var icon: some View {
        switch row.progress.state {
        case .waiting: Image(systemName: "circle.dashed").foregroundStyle(BeanTheme.inkTertiary)
        case .running:
            if row.progress.note == .deviceBusy { Image(systemName: "pause.circle").foregroundStyle(BeanTheme.inkSecondary) }
            else { ProgressView().controlSize(.small) }
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(BeanTheme.sage)
        case .skipped:
            Image(systemName: "minus.circle").foregroundStyle(row.progress.note == .llmUnreachable ? BeanTheme.ochre : BeanTheme.inkTertiary)
        case .failed: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(BeanTheme.signal)
        }
    }
}

// MARK: - Editorial Diary Sections (Serif Prose, Interactive To-dos, Clickable Highlights & Decisions, People)

struct DiarySections: View {
    let model: MobileModel
    let day: Date
    let file: DayFile?
    let conversations: [DayItem]
    @Binding var todos: DayTodoState
    @State private var todoHaptic = 0
    @State private var showingAISetup = false
    @State private var copiedDayForAI = false

    private var diaryService: DiaryService { model.library.notes.diary }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            if let file, let d = file.diary {
                let byRef = Dictionary(file.conversations.map { ($0.ref, $0) }, uniquingKeysWith: { a, _ in a })

                // Quiet Daily Journal (pure sans-serif prose, generous breathing room — no vertical bar)
                if let o = d.overview, !o.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        SectionKicker(title: "Daily journal")
                        EditorialCard(padding: 20) {
                            Text(o)
                                .font(BeanTheme.editorialBody)
                                .foregroundStyle(BeanTheme.ink)
                                .lineSpacing(6.5)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }

                // Actionable To-dos right below the narrative (what matters next!)
                todoSections(d.todos)

                // Highlights (clickable jump into source conversation)
                if !d.highlights.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        SectionKicker(title: "Highlights", trailing: "\(d.highlights.count)")
                        EditorialCard(padding: 0) {
                            VStack(spacing: 0) {
                                ForEach(Array(d.highlights.enumerated()), id: \.offset) { idx, item in
                                    if idx > 0 { BeanHairline(leading: 35) }
                                    diaryLinkRow(item: item, dotColor: BeanTheme.ochre, byRef: byRef, showSpeaker: true)
                                }
                            }
                        }
                    }
                }

                // Decisions (clickable jump into source conversation)
                if !d.decisions.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        SectionKicker(title: "Decided", trailing: "\(d.decisions.count)")
                        EditorialCard(padding: 0) {
                            VStack(spacing: 0) {
                                ForEach(Array(d.decisions.enumerated()), id: \.offset) { idx, item in
                                    if idx > 0 { BeanHairline(leading: 35) }
                                    diaryLinkRow(item: item, dotColor: BeanTheme.sage, byRef: byRef, showSpeaker: false)
                                }
                            }
                        }
                    }
                }

                // People mentioned — floating pills directly on warm canvas (zero box-in-box)
                if !d.people.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionKicker(title: "People mentioned")
                        FlowLayout(spacing: 8) {
                            ForEach(Array(d.people.enumerated()), id: \.offset) { _, p in
                                let t = p.refs.compactMap { byRef[$0].map(Self.time) }.first
                                HStack(spacing: 5) {
                                    Text(verbatim: p.name)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(BeanTheme.ink)
                                    if let t {
                                        Text(verbatim: t)
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(BeanTheme.inkTertiary)
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6.5)
                                .background(BeanTheme.surface, in: Capsule())
                                .overlay {
                                    Capsule().strokeBorder(BeanTheme.hairline.opacity(0.75), lineWidth: 0.5)
                                }
                            }
                        }
                    }
                }
            } else if model.settings.mode.writesDiary {
                VStack(alignment: .leading, spacing: 8) {
                    SectionKicker(title: "Daily journal")
                    EditorialCard(padding: 18) {
                        if diaryService.working.contains(diaryService.key(day)) {
                            HStack(spacing: 10) {
                                ProgressView().controlSize(.small)
                                Text("Writing the diary for this day…")
                                    .font(.subheadline)
                                    .foregroundStyle(BeanTheme.inkSecondary)
                            }
                        } else if file?.status == .brief {
                            Text("Too little was said on this day for a full journal; your captured moments are listed below.")
                                .font(.subheadline)
                                .foregroundStyle(BeanTheme.inkSecondary)
                        } else if model.library.notes.backend == nil, !conversations.isEmpty {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Connect an AI model to generate your daily review.")
                                        .font(.subheadline)
                                        .foregroundStyle(BeanTheme.inkSecondary)
                                    if copiedDayForAI {
                                        Label("Copied for AI", systemImage: "checkmark")
                                            .font(.caption)
                                            .foregroundStyle(BeanTheme.sage)
                                    }
                                }
                                Spacer(minLength: 8)
                                Button("Set up AI") {
                                    showingAISetup = true
                                }
                                .buttonStyle(.glass)
                                .controlSize(.small)
                            }
                        } else if let p = diaryService.problem(day) {
                            VStack(alignment: .leading, spacing: 10) {
                                Label(Self.problemText(p), systemImage: "exclamationmark.triangle")
                                    .font(.subheadline)
                                    .foregroundStyle(BeanTheme.ochre)
                                Button(p.kind == .unreachable ? "Write the diary for this day" : "Try again now") {
                                    if model.library.notes.backend == nil {
                                        showingAISetup = true
                                    } else {
                                        diaryService.requestDay(day)
                                    }
                                }
                                .buttonStyle(.glass)
                                .controlSize(.small)
                            }
                        } else if !conversations.isEmpty {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("No diary written yet for this day.")
                                        .font(.subheadline)
                                        .foregroundStyle(BeanTheme.inkSecondary)
                                    if copiedDayForAI {
                                        Label("Copied for AI", systemImage: "checkmark")
                                            .font(.caption)
                                            .foregroundStyle(BeanTheme.sage)
                                    }
                                }
                                Spacer()
                                Button("Write diary") {
                                    if model.library.notes.backend == nil {
                                        showingAISetup = true
                                    } else {
                                        diaryService.requestDay(day)
                                    }
                                }
                                .buttonStyle(.glass)
                                .controlSize(.small)
                            }
                        }
                    }
                }
                todoSections(Self.segmentTodos(conversations))
            }
        }
        .sensoryFeedback(.selection, trigger: todoHaptic)
        .sheet(isPresented: $showingAISetup) {
            MobileQuickAISetupSheet(
                settings: model.settings,
                onConfigured: { diaryService.requestDay(day) },
                onCopyForAI: { copyDayMarkdownForAI() }
            )
        }
    }

    private func copyDayMarkdownForAI() {
        var sections: [String] = ["# \(day.formatted(date: .complete, time: .omitted))"]
        var seen = Set<UInt32>()
        for item in conversations where seen.insert(item.recording.id).inserted {
            sections.append(model.library.markdown(item.recording.id))
        }
        UIPasteboard.general.string = sections.joined(separator: "\n\n---\n\n")
        copiedDayForAI = true
    }

    static func problemText(_ p: DiaryService.DayProblem) -> String {
        let why = p.reason == "truncated" ? String(localized: "the model's reply was cut off")
            : p.reason == "refused" ? String(localized: "the model declined to summarise this text")
            : String(localized: "the model's reply couldn't be used")
        switch p.kind {
        case .unreachable:
            return String(localized: "The diary wasn't written: the model service couldn't be reached. It will be tried again after the next sync.")
        case let .retrying(at):
            return String(localized: "The diary wasn't written: \(why). Trying again automatically after \(at.formatted(date: .omitted, time: .shortened)).")
        case .gaveUp:
            return String(localized: "The diary wasn't written: \(why), \(p.failures) times. OpenBean won't try again on its own until this day's recordings change.")
        }
    }

    @ViewBuilder private func todoSections(_ items: [DiaryItem]) -> some View {
        let mine = model.library.speakers.showsMarks ? items.filter { $0.mine == true } : []
        if mine.isEmpty {
            todoSection(items, title: "To-dos", all: items)
        } else {
            todoSection(mine, title: "My to-dos", all: items)
            todoSection(items.filter { $0.mine != true }, title: "Other people's to-dos", all: items)
        }
    }

    @ViewBuilder private func todoSection(_ items: [DiaryItem], title: LocalizedStringKey, all: [DiaryItem]) -> some View {
        if !items.isEmpty {
            let current = all.map(\.text)
            let done = items.map(\.text).filter(todos.isDone).count
            VStack(alignment: .leading, spacing: 8) {
                SectionKicker(title: title, trailing: "\(done) / \(items.count)")
                EditorialCard(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(Array(items.enumerated()), id: \.offset) { idx, t in
                            if idx > 0 { BeanHairline(leading: 48) }
                            let on = todos.isDone(t.text)
                            Button {
                                todoHaptic += 1
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
                                    todos = todos.setting(t.text, done: !on, current: current)
                                }
                                TodoFile.write(todos, diaryService.key(day))
                            } label: {
                                HStack(alignment: .top, spacing: 12) {
                                    // Things 3 signature rounded-square checkbox
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                                            .fill(on ? BeanTheme.accent : Color.clear)
                                            .frame(width: 20, height: 20)
                                        RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                                            .strokeBorder(on ? BeanTheme.accent : BeanTheme.inkTertiary.opacity(0.6), lineWidth: 1.5)
                                            .frame(width: 20, height: 20)
                                        if on {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 11, weight: .bold))
                                                .foregroundStyle(.white)
                                                .transition(.scale.combined(with: .opacity))
                                        }
                                    }
                                    .padding(.top, 1)

                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(t.text)
                                            .font(.subheadline)
                                            .strikethrough(on)
                                            .foregroundStyle(on ? BeanTheme.inkTertiary : BeanTheme.ink)
                                            .fixedSize(horizontal: false, vertical: true)
                                        if let owner = t.owner, !owner.isEmpty {
                                            Text(verbatim: owner)
                                                .font(.caption2)
                                                .foregroundStyle(BeanTheme.inkTertiary)
                                        }
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 13)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(on ? [.isSelected] : [])
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func diaryLinkRow(item: DiaryItem, dotColor: Color,
                                           byRef: [ConversationRef: DayConversation], showSpeaker: Bool) -> some View {
        let rowBody = HStack(alignment: .top, spacing: 12) {
            Circle()
                .fill(dotColor)
                .frame(width: 7, height: 7)
                .padding(.top, 7)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.text)
                    .font(.subheadline)
                    .foregroundStyle(BeanTheme.ink)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    if showSpeaker, model.library.speakers.showsMarks, let mine = item.mine {
                        Text(mine ? "said by you" : "said by others")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(BeanTheme.inkSecondary)
                    }
                    let t = item.refs.compactMap { byRef[$0].map(Self.time) }
                    if !t.isEmpty {
                        Text(verbatim: t.joined(separator: " · "))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(BeanTheme.inkTertiary)
                    }
                }
            }
            Spacer(minLength: 4)
            if let ref = item.refs.first, conversations.contains(where: { $0.key.recording == ref.recording && $0.key.index == ref.index }) {
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(BeanTheme.inkTertiary)
                    .padding(.top, 5)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .contentShape(Rectangle())

        if let ref = item.refs.first, conversations.contains(where: { $0.key.recording == ref.recording && $0.key.index == ref.index }) {
            NavigationLink(value: ConversationKey(recording: ref.recording, index: ref.index)) {
                rowBody
            }
            .buttonStyle(.plain)
        } else {
            rowBody
        }
    }

    static func segmentTodos(_ items: [DayItem]) -> [DiaryItem] {
        var seen = Set<String>()
        return items.flatMap { item in
            let s = item.conversation.summary
            return (s?.todos ?? []).enumerated().filter { seen.insert($0.element).inserted }.map {
                DiaryItem(text: $0.element, refs: [ConversationRef(recording: item.key.recording, index: item.key.index)],
                          mine: s?.isMine($0.offset))
            }
        }
    }

    private static func time(_ c: DayConversation) -> String {
        (c.wallApprox ? "~" : "") + c.wallStart.formatted(date: .omitted, time: .shortened)
    }
}

// MARK: - Day Todo State Persistence

enum TodoFile {
    static func url(_ key: String) -> URL {
        DayFile.folder(library: AppPaths.library, date: key).appendingPathComponent(DayTodoState.fileName)
    }

    static func read(_ key: String) -> DayTodoState {
        guard let d = try? Data(contentsOf: url(key)), let s = try? JSONDecoder().decode(DayTodoState.self, from: d) else { return DayTodoState() }
        return s
    }

    static func write(_ s: DayTodoState, _ key: String) {
        let u = url(key)
        do {
            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(s).write(to: u, options: .atomic)
        } catch {
            Log.write("存待办勾选失败 \(key)：\(error)")
        }
    }
}
