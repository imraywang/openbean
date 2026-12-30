// SPDX-License-Identifier: Apache-2.0

import SwiftUI

/// Native iOS 27 `tabViewBottomAccessory` bar.
/// Automatically adapts between `.expanded` (above tab bar) and `.inline` (nested inside minimized tab bar on scroll down).
/// Priority: Live Recording → Active Sync / Upload → Background Audio Playback.
struct BottomAccessoryBar: View {
    let model: MobileModel
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    @State private var hapticToggle = 0

    private var device: DeviceController { model.device }
    private var library: LibraryStore { model.library }
    private var playback: Playback { Playback.shared }
    private var isInline: Bool { placement == .inline }

    static func shouldShow(model: MobileModel) -> Bool {
        // On Today tab, WearableStatusCard already displays live Recording / Syncing / Uploading status;
        // only surface the bottom accessory bar there for active audio playback (no duplicate status noise).
        if MobileRouter.shared.tab == .heart {
            return Playback.shared.id != nil
        }
        if model.device.isReady && model.device.isRecording { return true }
        if isSyncing(model.library) { return true }
        if model.library.uploads.isRunning { return true }
        if Playback.shared.id != nil { return true }
        return false
    }

    private static func isSyncing(_ library: LibraryStore) -> Bool {
        if library.syncRunning || library.wifiRunning { return true }
        switch library.sync {
        case .downloading, .wifi, .listing: return true
        default: return false
        }
    }

    var body: some View {
        Group {
            if MobileRouter.shared.tab == .heart {
                if let id = playback.id { playbackBar(id: id) }
            } else if device.isReady && device.isRecording {
                recordingBar
            } else if Self.isSyncing(library) {
                syncingBar
            } else if library.uploads.isRunning {
                uploadingBar
            } else if let id = playback.id {
                playbackBar(id: id)
            }
        }
        .padding(.horizontal, isInline ? 10 : 14)
        .padding(.vertical, isInline ? 4 : 6)
        .sensoryFeedback(.impact(weight: .medium), trigger: hapticToggle)
    }

    // MARK: - Live Recording

    private var recordingBar: some View {
        HStack(spacing: 10) {
            Button {
                MobileRouter.shared.showBeanSheet = true
            } label: {
                HStack(spacing: 8) {
                    LiveWaveformBars(color: BeanTheme.signal, active: true, height: isInline ? 12 : 14)
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        let elapsed = max(0, ctx.date.timeIntervalSince(device.recordingStartedAt ?? ctx.date))
                        if isInline {
                            Text(verbatim: LibraryStore.clock(elapsed))
                                .font(.subheadline.monospacedDigit().weight(.semibold))
                                .foregroundStyle(BeanTheme.signal)
                        } else {
                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 6) {
                                    Text("Recording")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(BeanTheme.signal)
                                    Text(verbatim: LibraryStore.clock(elapsed))
                                        .font(.subheadline.monospacedDigit().weight(.semibold))
                                        .foregroundStyle(.primary)
                                }
                                Text("Double-tap bean to drop a mark")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                hapticToggle += 1
                Task { await device.stopRecording() }
            } label: {
                Image(systemName: "stop.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(BeanTheme.signal, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Stop recording")
        }
    }

    // MARK: - Syncing

    private var syncingBar: some View {
        Button {
            MobileRouter.shared.showBeanSheet = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: library.wifiRunning ? "wifi" : "arrow.triangle.2.circlepath")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(BeanTheme.slate)
                    .symbolEffect(.rotate.byLayer, options: .repeating, isActive: !library.wifiRunning)
                if isInline {
                    Text(inlineSyncLabel)
                        .font(.subheadline.monospacedDigit().weight(.medium))
                        .lineLimit(1)
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(library.wifiRunning ? "Fast syncing over Wi‑Fi" : "Syncing from case")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(expandedSyncDetail)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if case let .downloading(_, _, _, f, _) = library.sync, !isInline {
                    Text("\(Int(f * 100))%")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(BeanTheme.slate)
                } else if let p = library.wifiProgress, !isInline {
                    Text("\(p.percent)%")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(BeanTheme.accent)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var inlineSyncLabel: String {
        if let p = library.wifiProgress {
            return String(localized: "Wi‑Fi \(p.index + 1)/\(p.count) · \(p.percent)%")
        }
        if case let .downloading(_, done, total, f, _) = library.sync {
            return String(localized: "Syncing \(done + 1)/\(total) · \(Int(f * 100))%")
        }
        return String(localized: "Syncing…")
    }

    private var expandedSyncDetail: String {
        switch library.sync {
        case let .downloading(_, done, total, _, kbps):
            var s = String(localized: "Recording \(done + 1) of \(total)") + String(format: " · %.0f KB/s", kbps)
            if let left = library.syncSecondsLeft { s += " · ~\(DeviceTab.minutes(left))" }
            return s
        case let .wifi(msg): return msg
        default: return String(localized: "Checking your recorder…")
        }
    }

    // MARK: - Uploading

    private var uploadingBar: some View {
        Button {
            MobileRouter.shared.showSettingsSheet = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "arrow.up.circle.fill")
                    .foregroundStyle(BeanTheme.teal)
                if let p = library.uploads.progress.values.first {
                    Text("Uploading audio · \(Int(p * 100))%")
                        .font(.subheadline.monospacedDigit().weight(.medium))
                        .lineLimit(1)
                } else {
                    Text("Uploading audio…")
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Playback

    private func playbackBar(id: UInt32) -> some View {
        HStack(spacing: 10) {
            Button {
                MobileRouter.shared.openRecordingId = id
                MobileRouter.shared.tab = .recordings
            } label: {
                HStack(spacing: 8) {
                    LiveWaveformBars(color: BeanTheme.accent, active: playback.playing, height: 13)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(playback.title.isEmpty ? String(localized: "Recording") : playback.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if !isInline {
                            Text(verbatim: "\(LibraryStore.clock(playback.time)) / \(LibraryStore.clock(playback.duration))")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                hapticToggle += 1
                playback.toggle()
            } label: {
                Image(systemName: playback.playing ? "pause.fill" : "play.fill")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 30, height: 30)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(playback.playing ? "Pause" : "Play")

            if !isInline {
                Button {
                    playback.forget([id])
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss player")
            }
        }
    }
}
