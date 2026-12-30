// SPDX-License-Identifier: Apache-2.0

import SwiftUI

/// Native iOS 27 `tabViewBottomAccessory` bar reserved strictly for Live Recording.
/// Automatically adapts between `.expanded` (above tab bar) and `.inline` (nested inside minimized tab bar on scroll down).
struct BottomAccessoryBar: View {
    let model: MobileModel
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    @State private var hapticToggle = 0

    private var device: DeviceController { model.device }
    private var isInline: Bool { placement == .inline }

    static func hasLiveHardwareActivity(model: MobileModel) -> Bool {
        if model.device.isReady && model.device.isRecording { return true }
        if isSyncing(model.library) { return true }
        if model.library.uploads.isRunning { return true }
        return false
    }

    static func shouldShow(model: MobileModel) -> Bool {
        if MobileRouter.shared.detailPlayerCount > 0 { return false }
        return model.device.isReady && model.device.isRecording
    }

    static func isSyncing(_ library: LibraryStore) -> Bool {
        if library.syncRunning || library.wifiRunning { return true }
        switch library.sync {
        case .downloading, .wifi, .listing: return true
        default: return false
        }
    }

    var body: some View {
        Group {
            if device.isReady && device.isRecording {
                recordingBar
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
                MobileRouter.shared.tab = .recorder
            } label: {
                HStack(spacing: 8) {
                    LiveWaveformBars(color: BeanTheme.signal, active: true, height: isInline ? 12 : 14)
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        let elapsed = max(0, ctx.date.timeIntervalSince(device.recordingStartedAt ?? ctx.date))
                        if isInline {
                            Text(verbatim: LibraryStore.clock(elapsed))
                                .font(BeanTheme.meta.weight(.semibold))
                                .foregroundStyle(BeanTheme.signal)
                        } else {
                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 6) {
                                    Text("Recording")
                                        .font(BeanTheme.secondaryBody.weight(.semibold))
                                        .foregroundStyle(BeanTheme.signal)
                                    Text(verbatim: LibraryStore.clock(elapsed))
                                        .font(BeanTheme.secondaryBody.monospacedDigit().weight(.semibold))
                                        .foregroundStyle(.primary)
                                }
                                Text("Double-tap bean to drop a mark")
                                    .font(BeanTheme.meta)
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
}
