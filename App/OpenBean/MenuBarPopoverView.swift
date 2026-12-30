// SPDX-License-Identifier: Apache-2.0

import OpenBeanLibrary
import SwiftUI

/// Lightweight Scheme 2 × Things 3 quick-control popover shown on left-click of the menu bar icon.
struct MenuBarPopoverView: View {
    let model: AppModel
    let close: () -> Void
    @State private var quickNote = ""
    @State private var savedNoteStamp: String?
    @Environment(\.colorScheme) private var colorScheme

    private var device: DeviceController { model.device }
    private var library: LibraryStore { model.library }
    private var dictation: Dictation { model.dictation }
    private var settings: Settings { model.settings }
    private var finish: MacBeanFinish { MacBeanFinish(color: device.info?.deviceColor) }
    private var glyphMode: MacBeanHardwareGlyph.Mode {
        MacBeanHardwareGlyph.mode(device: device, library: library, dictation: dictation, virtualMic: model.virtualMic)
    }
    private var isRecording: Bool { model.isUserRecording }
    private var isDictating: Bool { dictation.phase == .listening || dictation.phase == .starting }
    private var pendingCount: Int {
        library.recordings.filter { $0.onDevice && !$0.downloaded && !$0.isDictation }.count
    }

    private var cardFill: Color {
        MacBeanTheme.surface.opacity(colorScheme == .dark ? 0.45 : 0.68)
    }

    private var cardStroke: Color {
        MacBeanTheme.hairline.opacity(colorScheme == .dark ? 0.65 : 0.75)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerSection
            if device.bindingRequired {
                bindingNotice
            }
            if isRecording {
                activeRecordingStrip
                quickFieldNoteRow
            }
            if shouldShowSyncStrip {
                syncStrip
            }
            todaySnapshotRow
            MacHairline()
            footerBar
        }
        .padding(14)
        .frame(width: 312)
        .tint(MacBeanTheme.accent)
    }

    // MARK: - Inline Field Note (during active recording)

    private var quickFieldNoteRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "note.text.badge.plus")
                    .font(.caption)
                    .foregroundStyle(MacBeanTheme.accent)
                TextField("Add a field note…", text: $quickNote)
                    .textFieldStyle(.plain)
                    .font(.caption)
                    .onSubmit { submitQuickNote() }
                Button {
                    submitQuickNote()
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(quickNote.trimmingCharacters(in: .whitespaces).isEmpty ? MacBeanTheme.inkTertiary : MacBeanTheme.accent)
                }
                .buttonStyle(.plain)
                .disabled(quickNote.trimmingCharacters(in: .whitespaces).isEmpty || device.activeRecordingFileId == nil)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(cardFill))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(cardStroke, lineWidth: 0.5))

            if let stamp = savedNoteStamp {
                Text("Saved at \(stamp)")
                    .font(.caption2)
                    .foregroundStyle(MacBeanTheme.sage)
                    .padding(.leading, 4)
            }
        }
    }

    private func submitQuickNote() {
        let text = quickNote.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let fileId = device.activeRecordingFileId else { return }
        let elapsed = device.recordingStartedAt.map { max(0, Date().timeIntervalSince($0)) } ?? 0
        library.addFieldNote(fileId, offset: elapsed, text: text)
        quickNote = ""
        let stamp = LibraryStore.clock(elapsed)
        savedNoteStamp = stamp
        Task {
            try? await Task.sleep(for: .seconds(2))
            if savedNoteStamp == stamp { savedNoteStamp = nil }
        }
    }

    // MARK: - Header

    private var headerSection: some View {
        Button {
            close()
            model.nav.section = .recorder
            model.openMain?()
        } label: {
            HStack(spacing: 12) {
                MacBeanHardwareGlyph(mode: glyphMode, size: 46, finish: finish)

                VStack(alignment: .leading, spacing: 4) {
                    Text(device.deviceName)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(MacBeanTheme.ink)
                        .lineLimit(1)

                    MacStatusPill(text: statusLabel, tint: statusTint, pulsing: isRecording || isDictating)

                    HStack(spacing: 10) {
                        if let b = device.battery {
                            Label("\(b)%", systemImage: device.info?.micCharging == true ? "battery.100percent.bolt" : batterySymbol(b))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(b <= 20 ? MacBeanTheme.signal : MacBeanTheme.inkSecondary)
                        }
                        if let cb = device.caseBattery ?? device.info?.caseBattery {
                            Label("\(cb)%", systemImage: device.info?.isCaseActivelyCharging == true ? "bolt.fill" : "shippingbox")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(MacBeanTheme.inkTertiary)
                        }
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(MacBeanTheme.inkTertiary)
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(cardFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(cardStroke, lineWidth: 0.5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .macPointerCursor()
    }

    private var bindingNotice: some View {
        Button {
            close()
            model.nav.section = .recorder
            model.openMain?()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "key.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(MacBeanTheme.ochre)
                Text("Binding key required to sync")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(MacBeanTheme.ink)
                Spacer()
                Text("Set up")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(MacBeanTheme.ochre)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(MacBeanTheme.ochre.opacity(0.12))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(MacBeanTheme.ochre.opacity(0.32), lineWidth: 0.5)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Active Recording Strip

    private var activeRecordingStrip: some View {
        Button {
            Task {
                await device.stopRecording()
                await device.refreshInfo()
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "stop.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                Text("Stop recording")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Spacer()
                if let since = device.recordingStartedAt {
                    TimelineView(.periodic(from: since, by: 1)) { ctx in
                        Text(LibraryStore.clock(max(0, ctx.date.timeIntervalSince(since))))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.white.opacity(0.88))
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(MacBeanTheme.signal)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(MacBeanTheme.signal, lineWidth: 0.5)
            )
        }
        .buttonStyle(.plain)
        .disabled(!device.isReady)
        .opacity(device.isReady ? 1 : 0.5)
        .macPointerCursor()
    }

    // MARK: - Sync Strip

    private var shouldShowSyncStrip: Bool {
        if library.sync != .idle { return true }
        return pendingCount > 0
    }

    @ViewBuilder
    private var syncStrip: some View {
        HStack(spacing: 10) {
            switch library.sync {
            case let .downloading(_, done, total, f, _):
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Syncing \(done + 1) of \(total)")
                            .font(.caption.weight(.medium).monospacedDigit())
                            .foregroundStyle(MacBeanTheme.ink)
                        Spacer()
                        if let left = library.syncSecondsLeft {
                            Text(SyncStatus.phrase(left))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(MacBeanTheme.inkSecondary)
                        }
                    }
                    ProgressView(value: f)
                        .tint(MacBeanTheme.accent)
                        .controlSize(.small)
                }
            case .listing:
                ProgressView().controlSize(.small)
                Text("Checking the recorder…")
                    .font(.caption)
                    .foregroundStyle(MacBeanTheme.inkSecondary)
                Spacer()
            case let .wifi(msg):
                Image(systemName: "wifi").foregroundStyle(MacBeanTheme.accent)
                Text(msg).font(.caption).foregroundStyle(MacBeanTheme.inkSecondary).lineLimit(1)
                Spacer()
            case .paused:
                Image(systemName: "pause.circle").foregroundStyle(MacBeanTheme.ochre)
                Text("Sync paused for dictation").font(.caption).foregroundStyle(MacBeanTheme.inkSecondary)
                Spacer()
            case let .failed(e):
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(MacBeanTheme.signal)
                Text(e).font(.caption).foregroundStyle(MacBeanTheme.signal).lineLimit(1)
                Spacer()
                Button("Retry") { Task { await library.syncAll() } }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.plain)
                    .foregroundStyle(MacBeanTheme.accent)
            case .idle:
                Image(systemName: "arrow.down.circle.fill").foregroundStyle(MacBeanTheme.accent)
                Text("\(pendingCount) new recordings ready")
                    .font(.caption.weight(.medium).monospacedDigit())
                    .foregroundStyle(MacBeanTheme.ink)
                Spacer()
                Button("Sync") { Task { await library.syncAll() } }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(!device.isReady || device.activity != .idle)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(cardFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(cardStroke, lineWidth: 0.5)
        )
    }

    // MARK: - Today Snapshot

    private var todaySnapshotRow: some View {
        let boundary = DayBoundary(startHour: settings.dayStartHour)
        let today = boundary.day(of: Date())
        let digest = DayDigest(day: today, boundary: boundary, library: library, log: model.log)
        let todos = TodayTodos.items(digest, library: library)
        let openTodos = todos.filter { !library.notes.isDone($0.recording.id, $0.text) }.count

        return Button {
            close()
            model.nav.goHome(settings.mode)
            model.openMain?()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "sun.max.fill")
                    .font(.callout)
                    .foregroundStyle(MacBeanTheme.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Today")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(MacBeanTheme.ink)
                    Text("\(digest.recordings.count) recordings · \(openTodos) open to-dos")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(MacBeanTheme.inkSecondary)
                }
                Spacer()
                if model.uploads.pendingCount > 0 {
                    Label("\(model.uploads.pendingCount)", systemImage: "icloud.and.arrow.up")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(MacBeanTheme.teal)
                }
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(MacBeanTheme.inkTertiary)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(cardFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(cardStroke, lineWidth: 0.5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .macPointerCursor()
    }

    // MARK: - Footer

    private var footerBar: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    close()
                    model.nav.goHome(settings.mode)
                    model.openMain?()
                } label: {
                    Text("Open OpenBean")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.regular)
                .macPointerCursor()

                Button {
                    close()
                    model.openSettings(.general(.top))
                } label: {
                    Image(systemName: "gearshape")
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.glass)
                .macPointerCursor()
                .help("Settings (⌘,)")

                Button {
                    if device.connectionPaused {
                        device.resumeConnection()
                    } else {
                        device.pauseConnection()
                    }
                } label: {
                    Image(systemName: device.connectionPaused ? "play.fill" : "pause.fill")
                        .foregroundStyle(device.connectionPaused ? MacBeanTheme.accent : MacBeanTheme.ink)
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.glass)
                .macPointerCursor()
                .disabled(!device.connectionPaused && device.activity == .syncing)
                .help(device.connectionPaused ? "Resume bean connection" : "Pause bean connection (hand off to another device)")

                Button {
                    NSApp.terminate(nil)
                } label: {
                    Image(systemName: "power")
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.glass)
                .macPointerCursor()
                .help("Quit OpenBean (⌘Q)")
            }
        }
    }

    // MARK: - Helpers

    private var statusLabel: String {
        if device.bindingRequired { return String(localized: "Binding needed") }
        if device.connectionPaused { return String(localized: "Paused") }
        if isRecording { return String(localized: "Recording") }
        if isDictating { return String(localized: "Voice typing") }
        switch device.state {
        case .ready:
            if device.activity == .syncing { return String(localized: "Syncing") }
            if device.isInCase == true { return String(localized: "In case") }
            return String(localized: "Ready")
        case .connecting: return String(localized: "Connecting…")
        case .idle, .searching: return String(localized: "Searching…")
        case .failed: return String(localized: "Disconnected")
        }
    }

    private var statusTint: Color {
        if device.bindingRequired { return MacBeanTheme.ochre }
        if device.connectionPaused { return MacBeanTheme.inkTertiary }
        if isRecording { return MacBeanTheme.signal }
        if isDictating { return MacBeanTheme.accent }
        switch device.state {
        case .ready:
            if device.activity == .syncing { return MacBeanTheme.accent }
            if device.isInCase == true { return MacBeanTheme.slate }
            return MacBeanTheme.sage
        case .connecting, .idle, .searching: return MacBeanTheme.ochre
        case .failed: return MacBeanTheme.inkTertiary
        }
    }

    private func batterySymbol(_ pct: Int) -> String {
        if pct >= 75 { return "battery.100percent" }
        if pct >= 50 { return "battery.75percent" }
        if pct >= 25 { return "battery.50percent" }
        return "battery.25percent"
    }
}
