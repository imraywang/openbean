// SPDX-License-Identifier: Apache-2.0

import OpenBeanKit
import OpenBeanLibrary
import SwiftUI
import UIKit

/// Sculpted Hardware & Sync Sheet:
/// Presents the physical Bean & Charging Case with live state, remote Record/Stop,
/// battery gauges, storage meter, BLE/Wi-Fi fast sync, and 03.6x binding key access.
struct BeanSheetView: View {
    let model: MobileModel
    var isPresentedAsSheet = true
    @Environment(\.dismiss) private var dismiss
    @State private var confirmForget = false
    @State private var confirmWifi: Bool?
    @State private var showBinding = false
    @State private var showFindBean = false
    @State private var showBeanSwitcher = false
    @State private var hapticCount = 0
    @Bindable private var router = MobileRouter.shared

    private var device: DeviceController { model.device }
    private var library: LibraryStore { model.library }
    private var heart: Bool { model.settings.mode.callsDeviceHeartBean }
    private var started: Bool { Flavor.defaults.bool(forKey: MobileModel.connectKey) || Flavor.isDemo }
    private var pending: [Recording] { library.pendingDownloads() }

    private var stage: BeanPhysicalStage.Stage {
        if isActivelySyncing { return .dock }
        if device.connectionPaused { return .hero }
        if device.isReady && device.isRecording { return .record }
        if device.isReady && device.isInCase == true { return .dock }
        if device.isReady { return .wear }
        return .hero
    }

    private var isActivelySyncing: Bool {
        if library.syncRunning || library.wifiRunning { return true }
        switch library.sync {
        case .downloading, .wifi, .listing: return true
        default: return false
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    heroHardwareCard
                    if device.bindingRequired { bindingBanner }
                    if case .failed = device.state { failureCard }
                    if let info = device.info {
                        telemetryGrid(info)
                        healthCheckSection(info)
                    }
                    syncControlsCard
                    onBeanRecordingsCard
                    utilitiesCard
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
            .background(BeanTheme.canvas.ignoresSafeArea())
            .scrollEdgeEffectStyle(.soft, for: .all)
            .navigationTitle(DeviceWord.title(heart: heart))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if isPresentedAsSheet {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
            }
            .navigationDestination(isPresented: $showBinding) {
                RecorderBindingView(model: model)
            }
            .sheet(isPresented: $showFindBean) {
                FindBeanView(model: model)
                    .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $showBeanSwitcher) {
                BeanSwitcherSheet(model: model)
            }
            .onAppear {
                if router.promptWifiSync {
                    router.promptWifiSync = false
                    confirmWifi = false
                }
            }
            .refreshable { await device.refreshInfo() }
            .sensoryFeedback(.impact(weight: .medium), trigger: hapticCount)
            .alert("Sync over Wi‑Fi?", isPresented: Binding(get: { confirmWifi != nil }, set: { if !$0 { confirmWifi = nil } }),
                   presenting: confirmWifi) { switching in
                Button(switching ? "Switch to Wi‑Fi" : "Sync over Wi‑Fi") {
                    Task {
                        if switching { await library.switchToWifi() }
                        else { await library.syncViaWifi(ids: pending.map(\.id)) }
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text(DeviceTab.wifiExplanation(seconds: library.pendingWifiSeconds ?? SyncPolicy.wifiOverhead, heart: heart))
            }
            .confirmationDialog(DeviceWord.pick(heart, "Forget this Heart bean?", "Forget this recorder?"), isPresented: $confirmForget) {
                Button("Forget", role: .destructive) { device.forget() }
            } message: {
                Text(DeviceWord.pick(heart, "OpenBean scans for a Heart bean again next time it connects. Keep it out of its case and near this iPhone.",
                                     "OpenBean scans for a recorder again next time it connects. Keep it out of its case and near this iPhone."))
            }
        }
    }

    // MARK: - Borderless Hero Physical Gallery (AirPods / HomePod spirit)

    private var heroHardwareCard: some View {
        VStack(spacing: 14) {
            BeanPhysicalStage(stage: stage, finish: BeanFinish(color: device.info?.deviceColor))

            VStack(spacing: 5) {
                if let bean = device.activeBean,
                   device.knownBeans.count >= 2 || (bean.customName?.isEmpty == false) {
                    Text("\(bean.displayName) · #\(bean.shortSerial)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BeanTheme.inkSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 3)
                        .background(BeanTheme.well, in: Capsule())
                }
                Text(heroHeadline)
                    .font(.system(size: 24, weight: .bold))
                    .tracking(-0.3)
                    .foregroundStyle(BeanTheme.ink)
                if device.isReady && device.isRecording {
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        let elapsed = max(0, ctx.date.timeIntervalSince(device.recordingStartedAt ?? ctx.date))
                        Text(verbatim: LibraryStore.clock(elapsed))
                            .font(.title2.monospacedDigit().weight(.semibold))
                            .foregroundStyle(BeanTheme.signal)
                    }
                }
                Text(heroSubheadline)
                    .font(.subheadline)
                    .foregroundStyle(BeanTheme.inkSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
            }

            // Primary hardware action button (iOS 27 Glass Prominent)
            primaryActionButton
                .padding(.top, 6)
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 6)
    }

    @ViewBuilder
    private var primaryActionButton: some View {
        if device.connectionPaused {
            Button {
                hapticCount += 1
                device.resumeConnection()
            } label: {
                Label("Resume connection", systemImage: "play.fill")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.glassProminent)
            .tint(BeanTheme.accent)
        } else if !started || device.state == .idle {
            Button {
                hapticCount += 1
                model.connect()
            } label: {
                Label("Connect your bean", systemImage: "dot.radiowaves.left.and.right")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.glassProminent)
            .tint(BeanTheme.accent)
        } else if device.isReady && device.isRecording {
            VStack(spacing: 10) {
                Button {
                    hapticCount += 1
                    Task { await device.stopRecording() }
                } label: {
                    Label("Stop recording", systemImage: "stop.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.glassProminent)
                .tint(BeanTheme.signal)

                Button {
                    if isPresentedAsSheet { dismiss() }
                    MobileRouter.shared.showLiveListen = true
                } label: {
                    Label("Live captions & field notes", systemImage: "captions.bubble")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.glass)
            }
        } else if device.isReady && !isActivelySyncing {
            HStack(spacing: 10) {
                if device.isInCase != true {
                    Button {
                        hapticCount += 1
                        Task { await device.startRecording() }
                    } label: {
                        Label("Start recording", systemImage: "record.circle")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(BeanTheme.signal)
                }
                if !pending.isEmpty {
                    Button {
                        hapticCount += 1
                        Task { await library.syncAll() }
                    } label: {
                        Label("Sync now", systemImage: "arrow.triangle.2.circlepath")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.glass)
                }
            }
        } else if !device.isReady && !isActivelySyncing {
            Button {
                hapticCount += 1
                device.reconnectNow()
            } label: {
                Label("Scan again", systemImage: "arrow.clockwise")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.glass)
        }
    }

    private var heroHeadline: String {
        if isActivelySyncing { return library.wifiRunning ? String(localized: "Fast syncing over Wi‑Fi") : String(localized: "Syncing from case") }
        if device.connectionPaused { return String(localized: "Connection paused") }
        if !started || device.state == .idle { return String(localized: "Ready to pair") }
        if !device.isReady {
            return device.state == .connecting ? String(localized: "Connecting…") : String(localized: "Looking for your bean…")
        }
        if device.isRecording { return String(localized: "Recording now") }
        if device.isInCase == true { return String(localized: "Resting in charging case") }
        return String(localized: "Connected · Ready to capture")
    }

    private var heroSubheadline: String {
        if isActivelySyncing {
            if case let .wifi(msg) = library.sync { return msg }
            return String(localized: "Audio is transferring safely and will be transcribed automatically.")
        }
        if device.connectionPaused {
            return String(localized: "Bluetooth is paused so your Mac or another device can use this bean.")
        }
        if !started || device.state == .idle {
            return String(localized: "Take your bean out of the case and keep it nearby.")
        }
        if !device.isReady {
            return String(localized: "Take it out of the case or press the case button to wake Bluetooth.")
        }
        if device.isRecording {
            return String(localized: "Double-tap the top of the bean anytime to bookmark a key moment.")
        }
        if device.isInCase == true {
            return pending.isEmpty
                ? String(localized: "Everything is synced. Pick it up whenever your day starts.")
                : String(localized: "\(pending.count) recordings are ready to sync.")
        }
        return String(localized: "Press the physical button on the bean anytime to start recording.")
    }

    // MARK: - Binding Alert Banner

    private var bindingBanner: some View {
        EditorialCard(tint: BeanTheme.ochre, padding: 16) {
            HStack(spacing: 12) {
                Image(systemName: "key.fill")
                    .font(.title3)
                    .foregroundStyle(BeanTheme.ochre)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Firmware binding key needed").font(.subheadline.weight(.semibold)).foregroundStyle(BeanTheme.ink)
                    Text("This recorder firmware requires a binding key before recordings can sync.")
                        .font(.caption).foregroundStyle(BeanTheme.inkSecondary)
                }
                Spacer(minLength: 4)
                Button("Set up") { showBinding = true }
                    .buttonStyle(.glassProminent)
                    .tint(BeanTheme.ochre)
                    .controlSize(.small)
            }
        }
    }

    // MARK: - Failure Card

    private var failureCard: some View {
        let p = device.problem ?? .other
        return EditorialCard(tint: BeanTheme.ochre, padding: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Label(p.title, systemImage: p.symbol)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(BeanTheme.ochre)
                Text(p.advice).font(.caption).foregroundStyle(BeanTheme.inkSecondary)
                if let s = p.settings {
                    Button(s.label) { UIApplication.shared.open(s.url) }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                }
            }
        }
    }

    // MARK: - Telemetry Grid (Battery Rings + Storage)

    private func telemetryGrid(_ info: DeviceInfo) -> some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                let caseLevel = device.caseBattery ?? info.caseBattery
                let caseIsCharging = (device.isInCase ?? info.micCharging) && (device.caseCharging ?? info.caseCharging)
                let caseSub: String? = caseIsCharging
                    ? String(localized: "Charging")
                    : caseLevel.map { String(localized: "~\(Int(round(Double($0) / 100.0 * 24))) h reserve") }
                batteryCard(
                    title: String(localized: "Bean"),
                    level: device.battery ?? info.micBattery,
                    charging: device.isInCase ?? info.micCharging,
                    subtitle: BatteryHealthPolicy.estimatedRecordingHours(batteryPercent: device.battery ?? info.micBattery)
                        .map { String(localized: "~\(String(format: "%.1f", $0)) h rec") },
                    tint: BeanTheme.sage
                )
                batteryCard(
                    title: String(localized: "Charging case"),
                    level: caseLevel,
                    charging: caseIsCharging,
                    subtitle: caseSub,
                    tint: BeanTheme.slate
                )
            }

            EditorialCard(padding: 16) {
                let used = Double(Int(info.totalKB) - Int(info.freeKB))
                let total = Double(max(info.totalKB, 1))
                let frac = min(max(used / total, 0), 1)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("RECORDER STORAGE")
                            .font(BeanTheme.sectionKicker).tracking(0.8).foregroundStyle(BeanTheme.inkSecondary)
                        Spacer()
                        Text("\(bytes(used)) / \(bytes(total))")
                            .font(.caption.monospacedDigit()).foregroundStyle(BeanTheme.inkSecondary)
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(BeanTheme.well)
                            Capsule().fill(frac > 0.85 ? BeanTheme.signal : BeanTheme.slate)
                                .frame(width: max(8, geo.size.width * frac))
                        }
                    }
                    .frame(height: 7)
                    HStack(spacing: 12) {
                        Text("Firmware \(info.firmware)")
                        Text("·")
                        Text("Case \(info.caseFirmware)")
                        if !info.wifiFirmware.isEmpty {
                            Text("·")
                            Text("Wi‑Fi \(info.wifiFirmware)")
                        }
                    }
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(BeanTheme.inkTertiary)
                }
            }
        }
    }

    private func batteryCard(title: String, level: Int?, charging: Bool, subtitle: String?, tint: Color) -> some View {
        EditorialCard(padding: 16) {
            HStack(spacing: 12) {
                ZStack {
                    Circle().stroke(BeanTheme.well, lineWidth: 5)
                    Circle()
                        .trim(from: 0, to: CGFloat(level ?? 0) / 100.0)
                        .stroke((level ?? 100) <= 20 ? BeanTheme.signal : tint, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    if charging {
                        Image(systemName: "bolt.fill")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(tint)
                    }
                }
                .frame(width: 36, height: 36)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.caption).foregroundStyle(BeanTheme.inkSecondary)
                    Text(level.map { "\($0)%" } ?? "–")
                        .font(.headline.monospacedDigit())
                        .foregroundStyle(BeanTheme.ink)
                    if let subtitle {
                        Text(subtitle)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(BeanTheme.inkTertiary)
                    }
                }
            }
        }
    }

    // MARK: - 24/7 Health & Hardware Check

    private func healthCheckSection(_ info: DeviceInfo) -> some View {
        let colorLabel: String = {
            switch info.deviceColor {
            case .white: return String(localized: "Pearl White")
            case .black: return String(localized: "Obsidian Black")
            case .other(let v): return String(localized: "Edition #\(v)")
            case nil: return String(localized: "Unknown")
            }
        }()
        let shortAutoOff = info.autoPowerOffEnabled == true && (info.autoPowerOffLevel ?? 0) <= 1
        let freeRatio = Double(info.freeKB) / Double(max(info.totalKB, 1))
        let lowStorage = info.totalKB > 0 && freeRatio < 0.15

        return VStack(alignment: .leading, spacing: 8) {
            SectionKicker(title: "24/7 health & hardware")
            EditorialCard(padding: 0) {
                VStack(spacing: 0) {
                    healthRow(icon: "circle.lefthalf.filled", title: String(localized: "Finish"), value: colorLabel, tint: BeanTheme.inkSecondary)
                    Divider().padding(.leading, 48)
                    healthRow(
                        icon: "power.circle",
                        title: String(localized: "Auto power-off"),
                        value: info.autoPowerOffEnabled == false
                            ? String(localized: "Off")
                            : (shortAutoOff ? String(localized: "Short timer") : String(localized: "Level \(info.autoPowerOffLevel ?? 0)")),
                        tint: shortAutoOff ? BeanTheme.ochre : BeanTheme.sage
                    )
                    if shortAutoOff {
                        Text("Tip: Extend auto power-off in the vendor app so idle wearing won’t disconnect.")
                            .font(.caption2)
                            .foregroundStyle(BeanTheme.ochre)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16)
                            .padding(.bottom, 10)
                    }
                    Divider().padding(.leading, 48)
                    healthRow(
                        icon: "light.beacon.max",
                        title: String(localized: "Pickup LED"),
                        value: info.pickupIndicatorOn == nil ? "–" : (info.pickupIndicatorOn == true ? String(localized: "On") : String(localized: "Off (stealth)")),
                        tint: info.pickupIndicatorOn == false ? BeanTheme.slate : BeanTheme.inkSecondary
                    )
                    Divider().padding(.leading, 48)
                    healthRow(
                        icon: "case.fill",
                        title: String(localized: "Case LED"),
                        value: info.caseIndicatorOn == nil ? "–" : (info.caseIndicatorOn == true ? String(localized: "On") : String(localized: "Off")),
                        tint: BeanTheme.inkSecondary
                    )
                    if lowStorage {
                        Divider().padding(.leading, 48)
                        healthRow(
                            icon: "exclamationmark.triangle.fill",
                            title: String(localized: "Storage"),
                            value: String(localized: "Low (\(Int(freeRatio * 100))% free)"),
                            tint: BeanTheme.signal
                        )
                    }
                }
            }
        }
    }

    private func healthRow(icon: String, title: String, value: String, tint: Color) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.subheadline)
                .foregroundStyle(tint)
                .frame(width: 22)
            Text(title)
                .font(.subheadline)
                .foregroundStyle(BeanTheme.ink)
            Spacer()
            Text(value)
                .font(.caption.weight(.medium))
                .foregroundStyle(tint == BeanTheme.inkSecondary ? BeanTheme.inkSecondary : tint)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    // MARK: - Sync Controls Card

    private var syncControlsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionKicker(title: "Transfer & sync")
            EditorialCard(padding: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    if case let .downloading(_, done, total, f, kbps) = library.sync {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Downloading \(done + 1) of \(total)")
                                    .font(.subheadline.weight(.semibold))
                                Spacer()
                                Text(String(format: "%.0f KB/s", kbps))
                                    .font(.caption.monospacedDigit()).foregroundStyle(BeanTheme.inkSecondary)
                            }
                            ProgressView(value: f).tint(BeanTheme.slate)
                            if let wifi = library.pendingWifiSeconds,
                               WifiAdvice.suggest(bluetoothSeconds: library.syncSecondsLeft, wifiSeconds: wifi) {
                                Button { confirmWifi = true } label: {
                                    Label("Switch to Wi‑Fi (~\(DeviceTab.minutes(wifi)))", systemImage: "wifi")
                                        .font(.caption.weight(.semibold))
                                }
                                .buttonStyle(.glass)
                                .controlSize(.small)
                            }
                        }
                    } else if case let .wifi(msg) = library.sync {
                        VStack(alignment: .leading, spacing: 6) {
                            Label(msg, systemImage: "wifi").font(.subheadline.weight(.medium))
                            if let p = library.wifiProgress {
                                ProgressView(value: Double(p.percent) / 100.0).tint(BeanTheme.accent)
                            } else {
                                ProgressView().tint(BeanTheme.accent)
                            }
                        }
                    } else if case let .failed(why) = library.sync {
                        Label(why, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(BeanTheme.signal)
                    }

                    HStack(spacing: 10) {
                        Button {
                            Task { await library.syncAll() }
                        } label: {
                            Label("Bluetooth", systemImage: "arrow.triangle.2.circlepath")
                                .font(.subheadline.weight(.medium))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glass)
                        .disabled(!device.isReady || isActivelySyncing || pending.isEmpty)

                        Button {
                            confirmWifi = false
                        } label: {
                            Label("Fast Wi‑Fi", systemImage: "wifi")
                                .font(.subheadline.weight(.medium))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glass)
                        .disabled(!device.isReady || isActivelySyncing || pending.isEmpty)
                    }

                    if let bt = library.pendingSyncSeconds, !pending.isEmpty {
                        let wifiText = library.pendingWifiSeconds.map { String(localized: " · ~\(DeviceTab.minutes($0)) over Wi‑Fi") } ?? ""
                        Text("Estimated ~\(DeviceTab.minutes(bt)) over Bluetooth\(wifiText).")
                            .font(.caption)
                            .foregroundStyle(BeanTheme.inkSecondary)
                    } else {
                        Text("Sync starts automatically whenever you place the bean back in its charging case.")
                            .font(.caption)
                            .foregroundStyle(BeanTheme.inkSecondary)
                    }
                }
            }
        }
    }

    // MARK: - On-Bean Recordings

    private var onBeanRecordingsCard: some View {
        let onDevice = library.recordings.filter { $0.onDevice && !$0.isDictation && library.belongsToActiveDevice($0) }
        return VStack(alignment: .leading, spacing: 8) {
            SectionKicker(title: "On recorder", trailing: onDevice.isEmpty ? nil : "\(onDevice.count)")
            EditorialCard(padding: 16) {
                if onDevice.isEmpty {
                    Text("No recordings currently stored on the bean.")
                        .font(.subheadline)
                        .foregroundStyle(BeanTheme.inkSecondary)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(onDevice.prefix(8).enumerated()), id: \.element.id) { idx, r in
                            if idx > 0 { Divider().padding(.vertical, 10) }
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(r.start.formatted(date: .abbreviated, time: .shortened))
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(BeanTheme.ink)
                                    Text(LibraryStore.clock(r.duration))
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(BeanTheme.inkSecondary)
                                }
                                Spacer()
                                Image(systemName: r.downloaded ? "checkmark.circle.fill" : "arrow.down.circle")
                                    .foregroundStyle(r.downloaded ? BeanTheme.sage : BeanTheme.inkTertiary)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Utilities

    private var utilitiesCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionKicker(title: "Hardware tools")
            EditorialCard(padding: 0) {
                VStack(spacing: 0) {
                    Button { showFindBean = true } label: {
                        HStack {
                            Label("Find my bean", systemImage: "dot.radiowaves.left.and.right")
                                .foregroundStyle(BeanTheme.ink)
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(BeanTheme.inkTertiary)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Divider().padding(.leading, 48)

                    Button { showBeanSwitcher = true } label: {
                        HStack {
                            Label("Switch bean", systemImage: "arrow.left.arrow.right")
                                .foregroundStyle(BeanTheme.ink)
                            Spacer()
                            if device.knownBeans.count >= 2 {
                                Text("\(device.knownBeans.count)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(BeanTheme.inkSecondary)
                            }
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(BeanTheme.inkTertiary)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Divider().padding(.leading, 48)

                    Button { showBinding = true } label: {
                        HStack {
                            Label("Firmware binding key", systemImage: "key")
                                .foregroundStyle(BeanTheme.ink)
                            Spacer()
                            if device.bindingRequired {
                                Text("Required").font(.caption.weight(.semibold)).foregroundStyle(BeanTheme.ochre)
                            } else if BindingCredentials.exists() {
                                Text("Installed").font(.caption).foregroundStyle(BeanTheme.inkSecondary)
                            }
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(BeanTheme.inkTertiary)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Divider().padding(.leading, 48)

                    NavigationLink { LogView() } label: {
                        HStack {
                            Label("Connection log", systemImage: "doc.text.magnifyingglass")
                                .foregroundStyle(BeanTheme.ink)
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(BeanTheme.inkTertiary)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                    }
                    .buttonStyle(.plain)

                    if started, !Flavor.isDemo {
                        Divider().padding(.leading, 48)
                        Button {
                            hapticCount += 1
                            if device.connectionPaused {
                                device.resumeConnection()
                            } else {
                                device.pauseConnection()
                            }
                        } label: {
                            HStack {
                                Label(
                                    device.connectionPaused ? "Resume connection" : "Pause connection",
                                    systemImage: device.connectionPaused ? "play.circle" : "pause.circle"
                                )
                                .foregroundStyle(device.connectionPaused ? BeanTheme.accent : BeanTheme.ink)
                                Spacer()
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 14)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!device.connectionPaused && isActivelySyncing)

                        Divider().padding(.leading, 48)
                        Button(role: .destructive) { confirmForget = true } label: {
                            HStack {
                                Label("Forget this recorder", systemImage: "trash")
                                    .foregroundStyle(BeanTheme.signal)
                                Spacer()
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

    private func bytes(_ kb: Double) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(kb * 1024), countStyle: .file)
    }
}
