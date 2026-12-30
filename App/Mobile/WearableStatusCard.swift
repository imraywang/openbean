// SPDX-License-Identifier: Apache-2.0

import OpenBeanKit
import OpenBeanLibrary
import SwiftUI

/// Tactile hardware presence card on Today:
/// Displays the physical Bean glyph in its real-time state with restrained Braun-inspired telemetry
/// and one-tap primary action (Record / Stop / Sync / Switch to Wi-Fi / Set up key).
struct WearableStatusCard: View {
    let model: MobileModel
    var onTapCard: (() -> Void)? = nil
    var onOpenBinding: (() -> Void)? = nil
    @State private var confirmWifiSwitch = false
    @State private var hapticCount = 0

    private var device: DeviceController { model.device }
    private var library: LibraryStore { model.library }
    private var uploads: UploadService { model.library.uploads }
    private var heart: Bool { model.settings.mode.callsDeviceHeartBean }
    private var started: Bool { Flavor.defaults.bool(forKey: MobileModel.connectKey) || Flavor.isDemo }
    private var pendingOnDevice: Int { library.pendingDownloads().count }

    private var isActivelySyncing: Bool {
        if library.syncRunning || library.wifiRunning { return true }
        switch library.sync {
        case .downloading, .wifi, .listing: return true
        default: return false
        }
    }

    private var glyphMode: BeanHardwareGlyph.Mode {
        if device.bindingRequired { return .attention }
        if isActivelySyncing { return .syncing }
        if device.connectionPaused { return .disconnected }
        if !started || device.state == .idle { return .disconnected }
        if !device.isReady { return .searching }
        if device.isRecording { return .recording }
        if device.isInCase == true { return .inCase }
        return .wearing
    }

    private var cardTint: Color? {
        if device.bindingRequired { return BeanTheme.ochre }
        if device.isReady && device.isRecording { return BeanTheme.signal }
        return nil
    }

    var body: some View {
        EditorialCard(tint: cardTint, padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                topRow
                progressContent
                footerStrip
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: BeanTheme.cardRadius, style: .continuous))
        .onTapGesture {
            if let onTapCard { onTapCard() } else { MobileRouter.shared.showBeanSheet = true }
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: hapticCount)
        .alert("Sync over Wi‑Fi?", isPresented: $confirmWifiSwitch) {
            Button("Switch to Wi‑Fi") { Task { await library.switchToWifi() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(DeviceTab.wifiExplanation(seconds: library.pendingWifiSeconds ?? SyncPolicy.wifiOverhead, heart: heart))
        }
    }

    // MARK: - Top Row

    @ViewBuilder
    private var topRow: some View {
        HStack(spacing: 10) {
            BeanHardwareGlyph(mode: glyphMode, size: 42, finish: BeanFinish(color: device.info?.deviceColor))

            VStack(alignment: .leading, spacing: 3) {
                titleLine
                Text(subtitleText)
                    .font(.caption)
                    .foregroundStyle(BeanTheme.inkSecondary)
                    .lineLimit(2)
            }
            .layoutPriority(1)

            Spacer(minLength: 4)

            trailingControl
        }
    }

    @ViewBuilder
    private var titleLine: some View {
        if device.bindingRequired {
            Text("Binding key required")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(BeanTheme.ink)
        } else if device.isReady && device.isRecording {
            HStack(spacing: 6) {
                Text("Recording")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(BeanTheme.signal)
                    .lineLimit(1)
                    .fixedSize()
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    let elapsed = max(0, ctx.date.timeIntervalSince(device.recordingStartedAt ?? ctx.date))
                    Text(verbatim: LibraryStore.clock(elapsed))
                        .font(.subheadline.monospacedDigit().weight(.semibold))
                        .foregroundStyle(BeanTheme.ink)
                        .lineLimit(1)
                        .fixedSize()
                }
                LiveWaveformBars(color: BeanTheme.signal, active: true, height: 11)
            }
        } else if isActivelySyncing {
            Text(library.wifiRunning ? "Fast syncing over Wi‑Fi" : "Syncing from case")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(BeanTheme.ink)
        } else if uploads.isRunning || !library.transcribing.isEmpty {
            Text(uploads.isRunning ? "Uploading audio" : "Processing recordings")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(BeanTheme.ink)
        } else if device.connectionPaused {
            Text("Connection paused")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(BeanTheme.ink)
        } else if !started || device.state == .idle {
            Text("Connect your recorder")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(BeanTheme.ink)
        } else if !device.isReady {
            Text(device.state == .searching ? String(localized: "Looking for your bean…") : (device.problem?.title ?? String(localized: "Connecting…")))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(BeanTheme.ink)
        } else if device.isInCase == true {
            Text(pendingOnDevice > 0 ? String(localized: "In case · \(pendingOnDevice) to sync") : String(localized: "In case · All caught up"))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(BeanTheme.ink)
        } else {
            Text("Connected · Ready")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(BeanTheme.ink)
        }
    }

    private var subtitleText: String {
        if device.bindingRequired {
            return String(localized: "This firmware needs a binding key before recordings can sync.")
        }
        if device.isReady && device.isRecording {
            return String(localized: "Double-tap the bean to mark a key moment.")
        }
        if isActivelySyncing {
            switch library.sync {
            case let .downloading(_, done, total, f, kbps):
                var s = String(localized: "\(done + 1) of \(total) · \(Int(f * 100))%") + String(format: " · %.0f KB/s", kbps)
                if let left = library.syncSecondsLeft { s += " · ~\(DeviceTab.minutes(left))" }
                return s
            case let .wifi(msg): return msg
            default: return String(localized: "Checking recordings…")
            }
        }
        if uploads.isRunning, let p = uploads.progress.values.first {
            return String(localized: "Uploading audio · \(Int(p * 100))%")
        }
        if let p = library.transcribing.values.first {
            let mode = model.settings.transcriptionEngine == .cloudAPI ? String(localized: "Cloud") : String(localized: "On-device")
            return String(localized: "\(mode) transcription · \(Int(p * 100))%")
        }
        if device.connectionPaused {
            return String(localized: "Paused so another device can connect.")
        }
        if !started || device.state == .idle {
            return String(localized: "Take it out of its case to start 24/7 capture.")
        }
        if !device.isReady {
            return device.problem?.advice ?? String(localized: "Take it out of its case or keep it near this iPhone.")
        }
        if device.isInCase == true {
            return pendingOnDevice > 0
                ? String(localized: "Syncing automatically over Bluetooth.")
                : String(localized: "Take out & clip on whenever you're ready.")
        }
        return String(localized: "Press the bean button anytime to record.")
    }

    @ViewBuilder
    private var trailingControl: some View {
        if device.bindingRequired {
            Button("Set up") {
                if let onOpenBinding { onOpenBinding() } else { MobileRouter.shared.showBeanSheet = true }
            }
            .buttonStyle(.glassProminent)
            .tint(BeanTheme.ochre)
            .controlSize(.small)
        } else if device.isReady && device.isRecording {
            Button {
                hapticCount += 1
                Task { await device.stopRecording() }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "stop.fill")
                    Text("Stop")
                }
                .font(.caption.weight(.semibold))
            }
            .buttonStyle(.glassProminent)
            .tint(BeanTheme.signal)
            .controlSize(.small)
        } else if isActivelySyncing || uploads.isRunning || !library.transcribing.isEmpty {
            ProgressView()
                .controlSize(.small)
        } else if device.connectionPaused {
            Button("Resume") {
                hapticCount += 1
                device.resumeConnection()
            }
            .buttonStyle(.glassProminent)
            .tint(BeanTheme.accent)
            .controlSize(.small)
        } else if !started || device.state == .idle {
            Button("Connect") {
                hapticCount += 1
                model.connect()
            }
            .buttonStyle(.glassProminent)
            .tint(BeanTheme.accent)
            .controlSize(.small)
        } else if !device.isReady {
            if device.state == .searching || device.state == .connecting {
                ProgressView().controlSize(.small)
            }
        } else if device.isInCase == true {
            if pendingOnDevice > 0 {
                Button("Sync") {
                    hapticCount += 1
                    Task { await library.syncAll() }
                }
                .buttonStyle(.glass)
                .controlSize(.small)
            } else {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(BeanTheme.inkTertiary)
            }
        } else {
            Button {
                hapticCount += 1
                Task { await device.startRecording() }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "record.circle")
                    Text("Record")
                }
                .font(.caption.weight(.semibold))
            }
            .buttonStyle(.glassProminent)
            .tint(BeanTheme.signal)
            .controlSize(.small)
        }
    }

    // MARK: - Progress Bar

    @ViewBuilder
    private var progressContent: some View {
        if case let .downloading(_, _, _, fraction, _) = library.sync {
            VStack(alignment: .leading, spacing: 8) {
                ProgressView(value: fraction)
                    .tint(BeanTheme.slate)
                if let wifi = library.pendingWifiSeconds,
                   WifiAdvice.suggest(bluetoothSeconds: library.syncSecondsLeft, wifiSeconds: wifi) {
                    HStack {
                        Text("Faster over Wi‑Fi (~\(DeviceTab.minutes(wifi)))")
                            .font(.caption)
                            .foregroundStyle(BeanTheme.inkSecondary)
                        Spacer()
                        Button { confirmWifiSwitch = true } label: {
                            Label("Switch to Wi‑Fi", systemImage: "wifi")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.glass)
                        .controlSize(.mini)
                    }
                }
            }
        } else if case .wifi = library.sync {
            if let p = library.wifiProgress {
                ProgressView(value: Double(p.percent) / 100.0).tint(BeanTheme.accent)
            } else {
                ProgressView().tint(BeanTheme.accent)
            }
        } else if let p = uploads.progress.values.first {
            ProgressView(value: p).tint(BeanTheme.teal)
        } else if let p = library.transcribing.values.first {
            ProgressView(value: p).tint(BeanTheme.accent)
        }
    }

    // MARK: - Quiet Single-Line Telemetry Strip (Things 3 precision)

    @ViewBuilder
    private var footerStrip: some View {
        let parts = telemetryParts
        if !parts.isEmpty || uploads.failedCount > 0 {
            BeanHairline(leading: 0)
            HStack(spacing: 8) {
                if !parts.isEmpty {
                    Text(verbatim: parts.joined(separator: "  ·  "))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(hasLowBattery ? BeanTheme.signal : BeanTheme.inkSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if uploads.failedCount > 0 {
                    Button { uploads.retryAllFailed() } label: {
                        Text(String(localized: "\(uploads.failedCount) failed · Retry"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(BeanTheme.ochre)
                    }
                    .buttonStyle(.plain)
                } else if device.isReady && device.isRecording {
                    Button {
                        MobileRouter.shared.showLiveListen = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "captions.bubble")
                                .imageScale(.small)
                            Text("Live captions")
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BeanTheme.accent)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var hasLowBattery: Bool {
        if let b = device.battery ?? device.info?.micBattery, b <= 20 { return true }
        return false
    }

    private var telemetryParts: [String] {
        var items: [String] = []
        if let b = device.battery ?? device.info?.micBattery {
            items.append(String(localized: "Bean \(b)%"))
        }
        if let cb = device.caseBattery ?? device.info?.caseBattery {
            items.append(String(localized: "Case \(cb)%"))
        }
        if pendingOnDevice > 0, !isActivelySyncing {
            items.append(String(localized: "\(pendingOnDevice) on bean"))
        }
        if uploads.pendingCount > 0 {
            items.append(String(localized: "\(uploads.pendingCount) uploading"))
        }
        return items
    }
}

/// Shared live hardware status pill for navigation toolbars (Today & Memories).
struct MobileBeanToolbarPill: View {
    let model: MobileModel
    @Bindable private var router = MobileRouter.shared

    private var device: DeviceController { model.device }
    private var library: LibraryStore { model.library }

    private var isWifiSyncing: Bool {
        if library.wifiRunning { return true }
        if case .wifi = library.sync { return true }
        return false
    }

    private var dotColor: Color {
        if device.bindingRequired { return BeanTheme.ochre }
        if isWifiSyncing { return BeanTheme.accent }
        if device.connectionPaused { return BeanTheme.inkTertiary }
        if !device.isReady { return BeanTheme.inkTertiary }
        if device.isRecording { return BeanTheme.signal }
        if device.isInCase == true { return BeanTheme.slate }
        return BeanTheme.sage
    }

    private var label: String {
        if device.bindingRequired { return String(localized: "Key needed") }
        if isWifiSyncing {
            return library.wifiProgress.map { "Wi‑Fi \($0.percent)%" } ?? "Wi‑Fi"
        }
        if device.connectionPaused { return String(localized: "Paused") }
        if !device.isReady { return String(localized: "Bean") }
        let activeBadge: String? = device.knownBeans.count >= 2
            ? device.activeSerial.flatMap { device.knownBean(serial: $0)?.compactBadge }
            : nil
        if let b = device.battery ?? device.info?.micBattery {
            if let badge = activeBadge { return "\(badge) · \(b)%" }
            return "\(b)%"
        }
        return activeBadge ?? String(localized: "Connected")
    }

    var body: some View {
        Button {
            router.showBeanSheet = true
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 7, height: 7)
                Text(label)
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(BeanTheme.ink)
                    .lineLimit(1)
            }
            .padding(.horizontal, 4)
        }
        .accessibilityLabel("Open recorder details")
    }
}
