// SPDX-License-Identifier: Apache-2.0

import OpenBeanLibrary
import OpenBeanVoice
import SwiftUI

/// Memories archive: warm editorial day-grouped cards with horizontal filter pills,
/// live upload & transcription badges, iOS 27 zoom transitions, and multi-select cleanup.
struct RecordingsTab: View {
    let library: LibraryStore
    @State private var query = ""
    @State private var source = SourceFilter.all
    @State private var status = StatusFilter.all
    @State private var selectedBeanSerial: String? = nil
    @State private var path = NavigationPath()
    @State private var selecting = false
    @State private var selection = Set<UInt32>()
    @State private var confirmDelete = false
    @State private var confirmDeleteSilent = false
    @State private var showSilentClips = false
    @State private var routed = false
    @State private var filterHaptic = 0
    @Bindable private var router = MobileRouter.shared
    @Namespace private var zoomNamespace

    private var heart: Bool { library.settings.mode.callsDeviceHeartBean }
    private var searching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    private var results: [(recording: Recording, hit: SearchHit?)] {
        library.recordings.compactMap { r in
            guard library.includes(r, in: .all), source.includes(r), library.includes(r, status: status) else { return nil }
            if let sn = selectedBeanSerial, r.deviceSerial?.lowercased() != sn { return nil }
            guard searching else { return (r, nil) }
            guard let hit = library.search(r, query) else { return nil }
            return (r, hit)
        }
    }

    private var totalHoursText: String {
        let secs = results.reduce(0.0) { $0 + $1.recording.duration }
        let units: Set<Duration.UnitsFormatStyle.Unit> = secs >= 3600 ? [.hours, .minutes] : [.minutes]
        let dur = Duration.seconds(max(secs, 0)).formatted(.units(allowed: units, width: .abbreviated))
        return String(localized: "\(results.count) recordings · \(dur)")
    }

    var body: some View {
        let allResults = results
        let shouldFoldSilent = status == .all && !searching
        let silentItems = shouldFoldSilent ? allResults.filter { library.isAccidentalBlank($0.recording) } : []
        let shownResults = shouldFoldSilent && !showSilentClips
            ? allResults.filter { !library.isAccidentalBlank($0.recording) }
            : allResults
        let hits = Dictionary(uniqueKeysWithValues: shownResults.compactMap { e in e.hit.map { (e.recording.id, $0) } })
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    editorialHeader
                    if library.device.knownBeans.count >= 2 {
                        beanFilterStrip
                    }
                    filterStrip
                    if shownResults.isEmpty && silentItems.isEmpty {
                        emptyCard
                    } else {
                        let sections = library.daySections(shownResults.map(\.recording))
                        ForEach(sections, id: \.day) { section in
                            VStack(alignment: .leading, spacing: 8) {
                                SectionKicker(title: LocalizedStringKey(library.dayTitle(section.day)), trailing: "\(section.items.count)")
                                EditorialCard(padding: 0) {
                                    VStack(spacing: 0) {
                                        ForEach(Array(section.items.enumerated()), id: \.element.id) { idx, r in
                                            if idx > 0 { BeanHairline(leading: selecting ? 48 : 16) }
                                            recordingRowItem(r, hit: hits[r.id])
                                        }
                                    }
                                }
                            }
                        }

                        if shouldFoldSilent && !silentItems.isEmpty {
                            silentClipsFooter(silentItems.map(\.recording))
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 6)
                .padding(.bottom, 36)
            }
            .background(BeanTheme.canvas.ignoresSafeArea())
            .scrollEdgeEffectStyle(.soft, for: .all)
            .refreshable { await refresh() }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar(shownResults.map(\.recording.id)) }
            .navigationDestination(for: LibraryRoute.self) { route in
                switch route {
                case let .recording(id):
                    RecordingDetail(library: library, id: id, query: query)
                        .navigationTransition(.zoom(sourceID: id, in: zoomNamespace))
                case .storage: StorageView(library: library)
                case .words: WordListView()
                }
            }
            .confirmationDialog(deleteTitle, isPresented: $confirmDelete, titleVisibility: .visible) {
                Button(deleteButton, role: .destructive) { deleteSelected() }
            } message: {
                Text(DeleteText.message(library.recordings.filter { selection.contains($0.id) }, heart: heart))
            }
            .confirmationDialog(
                String(localized: "Delete \(silentItems.count) silent clips from this iPhone?"),
                isPresented: $confirmDeleteSilent,
                titleVisibility: .visible
            ) {
                Button(String(localized: "Delete silent clips"), role: .destructive) {
                    let ids = Set(silentItems.map(\.recording.id))
                    Playback.shared.forget(ids)
                    for id in ids { library.deleteLocal(id) }
                    showSilentClips = false
                }
            } message: {
                Text("Short empty recordings with no transcript or marks will be removed from this iPhone.")
            }
            .sensoryFeedback(.selection, trigger: filterHaptic)
            .onChange(of: confirmDelete) { _, shown in
                if !shown, !selecting { selection = [] }
            }
            .task {
                library.notes.preload(library.recordings.map(\.id))
                demoRoute()
                if let id = router.openRecordingId {
                    router.openRecordingId = nil
                    path.append(LibraryRoute.recording(id))
                }
            }
            .onChange(of: router.openRecordingId) { _, id in
                guard let id else { return }
                router.openRecordingId = nil
                path.append(LibraryRoute.recording(id))
            }
        }
    }

    // MARK: - Editorial Header & Filter Pills

    private var editorialHeader: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Memories")
                .font(BeanTheme.editorialTitle)
                .tracking(-0.5)
                .foregroundStyle(BeanTheme.ink)
            Text(verbatim: totalHoursText)
                .font(.subheadline)
                .foregroundStyle(BeanTheme.inkSecondary)
        }
        .padding(.horizontal, 2)
    }

    private var beanFilterStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                beanFilterPill(title: String(localized: "All beans"), active: selectedBeanSerial == nil) {
                    selectedBeanSerial = nil
                }
                ForEach(library.device.knownBeans) { bean in
                    let sn = bean.serial.lowercased()
                    beanFilterPill(title: bean.displayName, active: selectedBeanSerial == sn) {
                        selectedBeanSerial = sn
                    }
                }
            }
            .padding(.horizontal, 2)
        }
        .scrollClipDisabled()
    }

    private func beanFilterPill(title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button {
            filterHaptic += 1
            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { action() }
        } label: {
            Text(title)
                .font(.caption.weight(active ? .semibold : .medium))
                .foregroundStyle(active ? Color.white : BeanTheme.inkSecondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6.5)
                .background(active ? BeanTheme.accent : BeanTheme.surface, in: Capsule())
                .overlay {
                    if !active {
                        Capsule().strokeBorder(BeanTheme.hairline.opacity(0.75), lineWidth: 0.5)
                    }
                }
        }
        .buttonStyle(.plain)
    }

    private var filterStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(StatusFilter.allCases) { f in
                    let active = (status == f)
                    Button {
                        filterHaptic += 1
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { status = f }
                    } label: {
                        HStack(spacing: 5) {
                            if f != .all {
                                Image(systemName: f.icon).imageScale(.small)
                            }
                            Text(f.label(heart: heart))
                        }
                        .font(.caption.weight(active ? .semibold : .medium))
                        .foregroundStyle(active ? BeanTheme.canvas : BeanTheme.inkSecondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6.5)
                        .background(active ? BeanTheme.ink : BeanTheme.surface, in: Capsule())
                        .overlay {
                            if !active {
                                Capsule().strokeBorder(BeanTheme.hairline.opacity(0.75), lineWidth: 0.5)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 2)
        }
        .scrollClipDisabled()
    }

    // MARK: - Unified Paper List Row (Things 3)

    @ViewBuilder
    private func recordingRowItem(_ r: Recording, hit: SearchHit?) -> some View {
        let isSelected = selection.contains(r.id)
        if selecting {
            Button {
                if isSelected { selection.remove(r.id) } else { selection.insert(r.id) }
            } label: {
                HStack(alignment: .top, spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                            .fill(isSelected ? BeanTheme.accent : Color.clear)
                            .frame(width: 20, height: 20)
                        RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                            .strokeBorder(isSelected ? BeanTheme.accent : BeanTheme.inkTertiary.opacity(0.6), lineWidth: 1.5)
                            .frame(width: 20, height: 20)
                        if isSelected {
                            Image(systemName: "checkmark")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.white)
                        }
                    }
                    .padding(.top, 2)
                    RecordingRow(library: library, recording: r, hit: hit, query: query, heart: heart)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .background(isSelected ? BeanTheme.accent.opacity(0.06) : Color.clear)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            NavigationLink(value: LibraryRoute.recording(r.id)) {
                HStack(alignment: .top, spacing: 10) {
                    RecordingRow(library: library, recording: r, hit: hit, query: query, heart: heart)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(BeanTheme.inkTertiary)
                        .padding(.top, 5)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .contentShape(Rectangle())
                .matchedTransitionSource(id: r.id, in: zoomNamespace)
            }
            .buttonStyle(.plain)
            .contextMenu {
                if library.settings.webhookURL != nil, r.downloaded, !r.audioRemoved {
                    Button("Upload to server", systemImage: "arrow.up.circle") {
                        library.uploads.retry(r.id)
                    }
                }
                Button("Delete from this iPhone", systemImage: "trash", role: .destructive) {
                    selection = [r.id]
                    confirmDelete = true
                }
            }
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private func toolbar(_ ids: [UInt32]) -> some ToolbarContent {
        if selecting {
            ToolbarItem(placement: .topBarLeading) {
                Button(selection.count == ids.count && !ids.isEmpty ? "Deselect all" : "Select all") {
                    selection = selection.count == ids.count ? [] : Set(ids)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Delete (\(selection.count))", role: .destructive) { confirmDelete = true }
                    .foregroundStyle(BeanTheme.signal)
                    .disabled(selection.isEmpty)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { withAnimation { selecting = false; selection = [] } }
            }
        } else {
            ToolbarItem(placement: .topBarLeading) {
                MobileBeanToolbarPill(model: MobileModel.shared)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Select", systemImage: "checkmark.circle") { withAnimation { selecting = true } }
                        .disabled(ids.isEmpty)
                    Divider()
                    NavigationLink(value: LibraryRoute.storage) { Label("Storage", systemImage: "internaldrive") }
                    NavigationLink(value: LibraryRoute.words) { Label("Personal word list", systemImage: "character.book.closed") }
                } label: {
                    Label("More", systemImage: "ellipsis")
                }
            }
        }
    }

    private func silentClipsFooter(_ items: [Recording]) -> some View {
        HStack(spacing: 10) {
            Button {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                    showSilentClips.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: showSilentClips ? "chevron.up" : "waveform.slash")
                        .imageScale(.small)
                    Text(showSilentClips
                         ? String(localized: "Hide \(items.count) silent clips")
                         : String(localized: "\(items.count) silent clips hidden"))
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(BeanTheme.inkSecondary)
                .padding(.horizontal, 13)
                .padding(.vertical, 8)
                .background(BeanTheme.well, in: Capsule())
            }
            .buttonStyle(.plain)

            Spacer()

            Button(role: .destructive) {
                confirmDeleteSilent = true
            } label: {
                Text("Delete all")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(BeanTheme.signal)
            }
            .buttonStyle(.plain)
        }
        .padding(.top, 4)
        .padding(.horizontal, 2)
    }

    private var emptyCard: some View {
        EditorialCard(padding: 24) {
            VStack(spacing: 10) {
                Image(systemName: status == .all ? "waveform" : status.icon)
                    .font(.title)
                    .foregroundStyle(BeanTheme.inkTertiary)
                Text(status == .all ? "No recordings yet" : "Nothing matches this filter")
                    .font(BeanTheme.editorialHeading)
                    .foregroundStyle(BeanTheme.ink)
                Text(status == .all
                     ? "Recordings synced from your bean will appear here automatically."
                     : "Try switching back to All recordings.")
                    .font(.subheadline)
                    .foregroundStyle(BeanTheme.inkSecondary)
                    .multilineTextAlignment(.center)
                if status != .all || selectedBeanSerial != nil {
                    Button("Show all recordings") {
                        status = .all
                        selectedBeanSerial = nil
                    }
                    .buttonStyle(.glass)
                    .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var deleteTitle: String {
        selection.count == 1 ? String(localized: "Delete this recording from this iPhone?")
                             : String(localized: "Delete \(selection.count) recordings from this iPhone?")
    }

    private var deleteButton: String {
        selection.count == 1 ? String(localized: "Delete") : String(localized: "Delete \(selection.count)")
    }

    private func deleteSelected() {
        let ids = selection
        Playback.shared.forget(ids)
        for id in ids { library.deleteLocal(id) }
        selection = []
        withAnimation { selecting = false }
    }

    private func refresh() async {
        library.notes.preload(library.recordings.map(\.id))
        if !Flavor.isFake { await library.refreshDeviceList() }
    }

    private func demoRoute() {
        guard Flavor.isFake, !routed else { return }
        routed = true
        DemoLibrary.prepare(library)
        guard let route = UserDefaults.standard.string(forKey: "library") else { return }
        let all = library.recordings.filter { library.includes($0, in: .all) }
        switch route {
        case "select", "delete":
            selecting = true
            selection = Set(all.filter(\.downloaded).prefix(3).map(\.id))
            if route == "delete" { confirmDelete = true }
        case "storage": path.append(LibraryRoute.storage)
        case "words": path.append(LibraryRoute.words)
        case let s where s.hasPrefix("search:"): query = String(s.dropFirst(7))
        case let s where s.hasPrefix("filter:"): status = StatusFilter(rawValue: String(s.dropFirst(7))) ?? .all
        case let s where s.hasPrefix("title:"):
            if let r = all.first(where: { library.listTitle($0).hasPrefix(s.dropFirst(6)) }) { path.append(LibraryRoute.recording(r.id)) }
        case let s where s.hasPrefix("open:"):
            let rest = s.dropFirst(5).split(separator: ":")
            if let n = rest.first.flatMap({ Int($0) }), n < all.count {
                if rest.count > 1 { query = String(rest[1]) }
                path.append(LibraryRoute.recording(all[n].id))
            }
        default: break
        }
    }
}

enum LibraryRoute: Hashable {
    case recording(UInt32)
    case storage
    case words
}

enum DeleteText {
    static func message(_ rs: [Recording], heart: Bool) -> String {
        var lines: [String] = []
        let onDevice = rs.filter { $0.onDevice && $0.downloaded }.count
        let noAudio = rs.filter(\.audioRemoved).count
        if rs.count == 1, let r = rs.first {
            if r.audioRemoved {
                lines.append(String(localized: "Its audio was already removed under Heart mode's audio retention; this deletes the transcript, summary and to-dos left on this iPhone."))
            } else {
                lines.append(String(localized: "This deletes the audio, transcript, summary and to-dos on this iPhone."))
            }
        } else {
            lines.append(String(localized: "This deletes their audio, transcripts, summaries and to-dos on this iPhone."))
            if noAudio > 0 { lines.append(String(localized: "\(noAudio) of them only have a transcript left: their audio was removed under Heart mode's audio retention.")) }
        }
        if onDevice > 0 {
            lines.append(heart ? String(localized: "Recordings still on the Heart bean stay there and download again on the next sync.")
                               : String(localized: "Recordings still on the recorder stay there and download again on the next sync."))
        }
        lines.append(String(localized: "This cannot be undone."))
        return lines.joined(separator: " ")
    }
}

struct RecordingRow: View {
    let library: LibraryStore
    let recording: Recording
    var hit: SearchHit?
    var query = ""
    let heart: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    private var playing: Bool { Playback.shared.id == recording.id && Playback.shared.playing }
    private var searching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if playing {
                    LiveWaveformBars(color: BeanTheme.accent, active: true, height: 12)
                }
                Text(searching ? Highlight.text(library.listTitle(recording), query) : AttributedString(library.listTitle(recording)))
                    .font(.headline)
                    .foregroundStyle(BeanTheme.ink)
                    .lineLimit(typeSize.isAccessibilitySize ? 4 : 2)
            }

            meta

            if let hit, let text = hit.text {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if let t = hit.start {
                        Text(LibraryStore.clock(t))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(BeanTheme.inkTertiary)
                    }
                    Text(Highlight.text(Highlight.excerpt(text, around: query), query))
                        .font(.subheadline)
                        .foregroundStyle(BeanTheme.inkSecondary)
                        .lineLimit(3)
                }
                if hit.count > 1 {
                    Text("\(hit.count) matches")
                        .font(.caption2)
                        .foregroundStyle(BeanTheme.inkTertiary)
                }
            } else if !searching, let s = library.notes.cachedSummary(recording.id)?.summary {
                Text(s)
                    .font(.subheadline)
                    .foregroundStyle(BeanTheme.inkSecondary)
                    .lineSpacing(2)
                    .lineLimit(typeSize.isAccessibilitySize ? 5 : 2)
            } else if !searching, let s = library.snippet(recording.id) {
                Text(s)
                    .font(.subheadline)
                    .foregroundStyle(BeanTheme.inkSecondary)
                    .lineLimit(typeSize.isAccessibilitySize ? 5 : 2)
            }
        }
    }

    private var meta: some View {
        let marks = recording.downloaded ? library.marks(recording.id).count : 0
        let todos = library.notes.openTodos(recording.id).count
        let showActionable = isActionableStatus || isActionableUpload
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                if recording.title?.isEmpty == false || library.notes.cachedSummary(recording.id) != nil {
                    Text(recording.start.formatted(date: .omitted, time: .shortened))
                    Text(verbatim: "·")
                }
                Text(LibraryStore.clock(recording.duration))
                if marks > 0 {
                    Text(verbatim: "·")
                    Image(systemName: "flag.fill").imageScale(.small)
                    Text("\(marks)")
                }
                if todos > 0 {
                    Text(verbatim: "·")
                    Image(systemName: "checkmark.square").imageScale(.small)
                    Text("\(todos)")
                }
                if recording.audioRemoved {
                    Text(verbatim: "·")
                    Image(systemName: "waveform.slash").imageScale(.small)
                }
                if let badge = library.device.beanBadge(for: recording.deviceSerial) {
                    Text(verbatim: "·")
                    Text(badge)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(BeanTheme.inkSecondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(BeanTheme.well, in: Capsule())
                }
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(BeanTheme.inkTertiary)

            if showActionable {
                HStack(spacing: 6) {
                    if isActionableStatus {
                        StatusBadge(library: library, recording: recording, heart: heart)
                    }
                    if isActionableUpload {
                        UploadBadge(uploads: library.uploads, id: recording.id)
                    }
                }
            }
        }
    }

    private var isActionableStatus: Bool {
        switch library.status(recording) {
        case .onRecorder, .transcribing, .waiting: return true
        case .transcribed, .summarized: return false
        }
    }

    private var isActionableUpload: Bool {
        switch library.uploads.status(for: recording.id) {
        case .pending, .uploading, .failed: return true
        case .uploaded, nil: return false
        }
    }
}

struct Chip: View {
    let text: Text
    let icon: String
    var color: Color = BeanTheme.inkSecondary
    var body: some View {
        HStack(spacing: 3.5) {
            Image(systemName: icon).imageScale(.small)
            text
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(color)
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .background(color.opacity(0.12), in: .capsule)
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        return CGSize(width: rows.map(\.width).max() ?? 0, height: rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for i in row.items {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: .unspecified)
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row { var items: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = [], row = Row()
        for (i, v) in subviews.enumerated() {
            let size = v.sizeThatFits(.unspecified)
            guard size.width > 0 else { continue }
            if !row.items.isEmpty, row.width + spacing + size.width > width { rows.append(row); row = Row() }
            row.width += (row.items.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.items.append(i)
        }
        if !row.items.isEmpty { rows.append(row) }
        return rows
    }
}

struct SourceBadge: View {
    let source: RecordingSource
    var body: some View {
        EmptyView()
    }
}

struct StatusBadge: View {
    let library: LibraryStore
    let recording: Recording
    let heart: Bool

    var body: some View {
        switch library.status(recording) {
        case .onRecorder:
            Chip(text: Text(DeviceWord.pick(heart, "On Heart bean", "On recorder")), icon: "arrow.down.circle", color: BeanTheme.slate)
        case let .transcribing(p):
            Chip(text: Text("Transcribing \(Int(p * 100))%"), icon: "waveform.badge.ellipsis", color: BeanTheme.accent)
        case .waiting:
            Chip(text: Text("Waiting for transcript"), icon: "text.bubble", color: BeanTheme.ochre)
        case .transcribed:
            EmptyView()
        case .summarized:
            Chip(text: Text("Summarised"), icon: "sparkles", color: BeanTheme.inkSecondary)
        }
    }
}

struct UploadBadge: View {
    let uploads: UploadService
    let id: UInt32

    var body: some View {
        if let st = uploads.status(for: id) {
            switch st {
            case .pending:
                Chip(text: Text("Queued upload"), icon: "arrow.up.circle", color: BeanTheme.teal)
            case .uploading:
                let pct = Int((uploads.progress[id] ?? 0) * 100)
                Chip(text: Text("Uploading \(pct)%"), icon: "arrow.up.circle.fill", color: BeanTheme.teal)
            case .uploaded:
                Chip(text: Text("Uploaded"), icon: "checkmark.icloud.fill", color: BeanTheme.teal)
            case .failed:
                Chip(text: Text("Upload failed"), icon: "exclamationmark.icloud.fill", color: BeanTheme.ochre)
            }
        }
    }
}
