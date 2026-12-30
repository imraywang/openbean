// SPDX-License-Identifier: Apache-2.0

import OpenBeanLibrary
import SwiftUI

/// On-demand Live Captions & Field Notes sheet (`1A/07 realtime = 1`).
/// Preview-only live stream: closing disconnects & relinks silently without interrupting the Bean's recording.
struct LiveListenView: View {
    let model: MobileModel
    @Environment(\.dismiss) private var dismiss
    @State private var controller = LiveListenController()
    @State private var draftNote = ""
    @State private var hapticCount = 0

    private var device: DeviceController { model.device }
    private var library: LibraryStore { model.library }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                headerBanner
                Divider().overlay(BeanTheme.hairline)

                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            if case let .unavailable(msg) = controller.status {
                                EditorialCard(tint: BeanTheme.ochre, padding: 16) {
                                    Label(msg, systemImage: "exclamationmark.triangle")
                                        .beanSecondaryStyle()
                                        .foregroundStyle(BeanTheme.ink)
                                }
                            }

                            if !controller.savedNotes.isEmpty {
                                savedNotesStrip
                            }

                            captionsFeed
                            Color.clear.frame(height: 1).id("bottom")
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 16)
                    }
                    .onChange(of: controller.livePartial) { _, _ in
                        withAnimation(.easeOut(duration: 0.2)) {
                            proxy.scrollTo("bottom", anchor: .bottom)
                        }
                    }
                    .onChange(of: controller.transcriptLines.count) { _, _ in
                        withAnimation(.easeOut(duration: 0.2)) {
                            proxy.scrollTo("bottom", anchor: .bottom)
                        }
                    }
                }

                Divider().overlay(BeanTheme.hairline)
                noteComposer
            }
            .background(BeanTheme.canvas.ignoresSafeArea())
            .navigationTitle("Live captions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        Task {
                            await controller.stop(device: device)
                            dismiss()
                        }
                    }
                }
            }
            .sensoryFeedback(.impact(weight: .light), trigger: hapticCount)
            .task {
                await controller.start(device: device, library: library)
            }
            .onDisappear {
                Task { await controller.stop(device: device) }
            }
        }
    }

    private var headerBanner: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Circle()
                    .fill(BeanTheme.signal)
                    .frame(width: 9, height: 9)
                    .shadow(color: BeanTheme.signal.opacity(0.6), radius: 5)

                Text("LIVE PREVIEW")
                    .beanKickerStyle()
                    .foregroundStyle(BeanTheme.signal)

                Spacer()

                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    let elapsed = max(0, ctx.date.timeIntervalSince(controller.startedAt ?? ctx.date))
                    Text(verbatim: LibraryStore.clock(elapsed))
                        .font(BeanTheme.meta.weight(.semibold))
                        .foregroundStyle(BeanTheme.ink)
                }

                LiveWaveformBars(color: BeanTheme.signal, active: controller.status == .listening, height: 14)
            }

            Text("Preview only — full recording stays safe on your bean.")
                .font(BeanTheme.meta)
                .foregroundStyle(BeanTheme.inkSecondary)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(BeanTheme.surface)
    }

    private var savedNotesStrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionKicker(title: "Field notes", trailing: "\(controller.savedNotes.count)")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(controller.savedNotes) { note in
                        HStack(spacing: 6) {
                            Text(verbatim: LibraryStore.clock(note.offsetSeconds))
                                .font(BeanTheme.meta.weight(.semibold))
                                .foregroundStyle(BeanTheme.ochre)
                            Text(note.text)
                                .font(BeanTheme.meta)
                                .foregroundStyle(BeanTheme.ink)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(BeanTheme.surface, in: Capsule())
                        .overlay {
                            Capsule().strokeBorder(BeanTheme.hairline, lineWidth: 0.75)
                        }
                    }
                }
            }
            .scrollClipDisabled()
        }
    }

    private var captionsFeed: some View {
        VStack(alignment: .leading, spacing: 14) {
            if controller.transcriptLines.isEmpty && controller.livePartial.isEmpty && controller.status == .listening {
                Text("Listening for speech from your bean…")
                    .beanReadingStyle()
                    .foregroundStyle(BeanTheme.inkTertiary)
                    .padding(.top, 16)
            }

            ForEach(Array(controller.transcriptLines.enumerated()), id: \.offset) { _, line in
                Text(line)
                    .beanReadingStyle()
                    .foregroundStyle(BeanTheme.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if !controller.livePartial.isEmpty {
                Text(controller.livePartial)
                    .beanReadingStyle()
                    .foregroundStyle(BeanTheme.inkSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.vertical, 4)
    }

    private var noteComposer: some View {
        HStack(spacing: 10) {
            TextField("Jot a quick field note…", text: $draftNote)
                .textFieldStyle(.plain)
                .font(BeanTheme.secondaryBody)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(BeanTheme.surface, in: Capsule())
                .overlay {
                    Capsule().strokeBorder(BeanTheme.hairline, lineWidth: 0.75)
                }
                .onSubmit { submitNote() }

            Button(action: submitNote) {
                Image(systemName: "arrow.up")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(BeanTheme.canvas)
                    .frame(width: 36, height: 36)
                    .background(draftNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? BeanTheme.inkTertiary : BeanTheme.accent, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(draftNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(BeanTheme.canvas)
    }

    private func submitNote() {
        let text = draftNote.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        hapticCount += 1
        controller.addNote(text: text, library: library)
        draftNote = ""
    }
}
