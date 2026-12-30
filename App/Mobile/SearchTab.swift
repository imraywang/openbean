// SPDX-License-Identifier: Apache-2.0

import OpenBeanLibrary
import OpenBeanVoice
import SwiftUI

/// Dedicated iOS 27 `Tab(role: .search)` — instant recall across every recording,
/// summary, transcript sentence, marked moment, and person you've met.
struct SearchTab: View {
    let model: MobileModel
    @State private var query = ""
    @State private var quickFilter: StatusFilter? = nil
    @State private var path = NavigationPath()

    private var library: LibraryStore { model.library }
    private var heart: Bool { model.settings.mode.callsDeviceHeartBean }
    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isSearching: Bool { !trimmed.isEmpty || quickFilter != nil }

    private var results: [(recording: Recording, hit: SearchHit?)] {
        library.recordings.compactMap { r in
            guard library.includes(r, in: .all) else { return nil }
            if let f = quickFilter, !library.includes(r, status: f) { return nil }
            if !trimmed.isEmpty {
                guard let hit = library.search(r, trimmed) else { return nil }
                return (r, hit)
            }
            return (r, nil)
        }
    }

    /// Unique people names collected from recent diaries for one-tap recall
    private var recentPeople: [String] {
        var seen = Set<String>()
        var out: [String] = []
        let b = library.dayBoundary
        let today = b.day(of: Date())
        for offset in 0..<14 {
            let d = b.day(today, offsetBy: -offset)
            if let diary = library.notes.diary.day(d)?.diary {
                for p in diary.people where seen.insert(p.name).inserted {
                    out.append(p.name)
                    if out.count >= 12 { return out }
                }
            }
        }
        return out
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if !isSearching {
                        discoveryView
                    } else if results.isEmpty {
                        emptySearchCard
                    } else {
                        resultsView
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 10)
                .padding(.bottom, 36)
            }
            .background(BeanTheme.canvas.ignoresSafeArea())
            .scrollEdgeEffectStyle(.soft, for: .all)
            .navigationTitle("Search")
            .toolbar(path.isEmpty ? .visible : .hidden, for: .tabBar)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Search words, people, moments…"))
            .navigationDestination(for: LibraryRoute.self) { route in
                switch route {
                case let .recording(id): RecordingDetail(library: library, id: id, query: trimmed)
                case .storage: StorageView(library: library)
                case .words: WordListView()
                }
            }
            .task { library.notes.preload(library.recordings.map(\.id)) }
        }
    }

    // MARK: - Discovery (Empty Search State)

    private var discoveryView: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 10) {
                SectionKicker(title: "Quick recall")
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    recallTile(icon: "flag.fill", color: BeanTheme.ochre, title: "Marked moments",
                               count: library.recordings.filter { library.includes($0, status: .marked) }.count) {
                        quickFilter = .marked
                    }
                    recallTile(icon: "checklist", color: BeanTheme.accent, title: "Open to-dos",
                               count: library.recordings.filter { library.includes($0, status: .todos) }.count) {
                        quickFilter = .todos
                    }
                    recallTile(icon: "sparkles", color: BeanTheme.slate, title: "Summarised",
                               count: library.recordings.filter { library.includes($0, status: .summarized) }.count) {
                        quickFilter = .summarized
                    }
                    recallTile(icon: "arrow.up.circle", color: BeanTheme.teal, title: "Upload queue",
                               count: library.recordings.filter { library.includes($0, status: .uploadPending) }.count) {
                        quickFilter = .uploadPending
                    }
                }
            }

            if !recentPeople.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    SectionKicker(title: "People you talked with")
                    FlowLayout(spacing: 8) {
                        ForEach(recentPeople, id: \.self) { person in
                            Button {
                                query = person
                            } label: {
                                Text(verbatim: person)
                                    .font(BeanTheme.meta)
                                    .foregroundStyle(BeanTheme.ink)
                                    .padding(.horizontal, 13)
                                    .padding(.vertical, 7)
                                    .background(BeanTheme.surface, in: Capsule())
                                    .overlay {
                                        Capsule().strokeBorder(BeanTheme.hairline.opacity(0.75), lineWidth: 0.5)
                                    }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            let marked = Array(library.recordings.filter { !$0.isDictation && $0.downloaded && !library.marks($0.id).isEmpty }.prefix(4))
            if !marked.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    SectionKicker(title: "Recently marked")
                    EditorialCard(padding: 0) {
                        VStack(spacing: 0) {
                            ForEach(Array(marked.enumerated()), id: \.element.id) { idx, r in
                                if idx > 0 { BeanHairline(leading: 48) }
                                NavigationLink(value: LibraryRoute.recording(r.id)) {
                                    HStack(spacing: 12) {
                                        Image(systemName: "flag.fill")
                                            .font(.subheadline)
                                            .foregroundStyle(BeanTheme.ochre)
                                            .frame(width: 20)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(library.listTitle(r))
                                                .font(BeanTheme.secondaryBody.weight(.medium))
                                                .foregroundStyle(BeanTheme.ink)
                                                .lineLimit(1)
                                            Text("\(r.start.formatted(date: .abbreviated, time: .shortened)) · \(library.marks(r.id).count) marks")
                                                .font(BeanTheme.meta)
                                                .foregroundStyle(BeanTheme.inkTertiary)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(BeanTheme.inkTertiary)
                                    }
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 13)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
    }

    private func recallTile(icon: String, color: Color, title: LocalizedStringKey, count: Int, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            EditorialCard(padding: 14) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top) {
                        Image(systemName: icon)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(color)
                        Spacer()
                        Text("\(count)")
                            .font(BeanTheme.heroTitle.monospacedDigit())
                            .foregroundStyle(BeanTheme.ink)
                    }
                    Text(title)
                        .font(BeanTheme.secondaryBody.weight(.medium))
                        .foregroundStyle(BeanTheme.inkSecondary)
                        .lineLimit(1)
                }
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - Search Results

    private var resultsView: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let f = quickFilter {
                HStack {
                    HStack(spacing: 6) {
                        Image(systemName: f.icon).imageScale(.small)
                        Text(f.label(heart: heart))
                    }
                    .font(BeanTheme.meta.weight(.semibold))
                    .foregroundStyle(BeanTheme.canvas)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(BeanTheme.ink, in: Capsule())

                    Button("Clear") { quickFilter = nil }
                        .font(BeanTheme.meta.weight(.semibold))
                        .foregroundStyle(BeanTheme.accent)
                    Spacer()
                    Text("\(results.count) results")
                        .font(BeanTheme.meta)
                        .foregroundStyle(BeanTheme.inkSecondary)
                }
            } else {
                SectionKicker(title: "Matches", trailing: "\(results.count)")
            }

            EditorialCard(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(results.enumerated()), id: \.element.recording.id) { idx, entry in
                        if idx > 0 { BeanHairline(leading: 16) }
                        NavigationLink(value: LibraryRoute.recording(entry.recording.id)) {
                            HStack(alignment: .top, spacing: 10) {
                                RecordingRow(library: library, recording: entry.recording, hit: entry.hit, query: trimmed, heart: heart)
                                Spacer(minLength: 4)
                                Image(systemName: "chevron.right")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(BeanTheme.inkTertiary)
                                    .padding(.top, 5)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 14)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var emptySearchCard: some View {
        EditorialCard(padding: 24) {
            VStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.title)
                    .foregroundStyle(BeanTheme.inkTertiary)
                Text("No matching memories")
                    .beanHeroTitle()
                    .foregroundStyle(BeanTheme.ink)
                Text("Try a different word, person's name, or clear the active filter.")
                    .beanSecondaryStyle()
                    .foregroundStyle(BeanTheme.inkSecondary)
                    .multilineTextAlignment(.center)
                if quickFilter != nil {
                    Button("Clear filter") { quickFilter = nil }
                        .buttonStyle(.glass)
                        .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }
}
