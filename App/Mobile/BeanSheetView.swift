// SPDX-License-Identifier: Apache-2.0

import OpenBeanKit
import OpenBeanLibrary
import SwiftUI
import UIKit

/// Sculpted Hardware & Sync Hub:
/// Presents the active Bean & Charging Case with instant multi-bean switching,
/// above-the-fold live sync progress, quick Find/Switch/Pause controls, battery & storage rings,
/// browsable on-bean recordings, and collapsible hardware diagnostics.
struct BeanSheetView: View {
    let model: MobileModel
    var isPresentedAsSheet = true
    @Environment(\.dismiss) private var dismiss
    @State private var confirmForget = false
    @State private var showBinding = false
    @State private var showFindBean = false
    @State private var showBeanSwitcher = false
    @State private var showAllOnBean = false
    @State private var showHardwareDetails = false
    @State private var openRecordingID: UInt32?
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

    private var statusDotColor: Color {
        if device.bindingRequired { return BeanTheme.ochre }
        if isActivelySyncing { return BeanTheme.accent }
        if device.connectionPaused { return BeanTheme.inkTertiary }
        if !device.isReady { return BeanTheme.inkTertiary }
        if device.isRecording { return BeanTheme.signal }
        if device.isInCase == true { return BeanTheme.slate }
        return BeanTheme.sage
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    heroHardwareCard
                    if device.bindingRequired { bindingBanner }
                    if case .failed = device.state { failureCard }
                    if let info = device.info {
                        telemetryGrid(info)
                    }
                    if !isActivelySyncing {
                        syncControlsCard
                    }
                    onBeanRecordingsCard
                    if let info = device.info {
                        healthCheckSection(info)
                    }
                    utilitiesCard
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 32)
            }
            .background(BeanTheme.canvas.ignoresSafeArea())
            .scrollEdgeEffectStyle(.soft, for: .all)
            .navigationTitle(device.activeBean.map { Text($0.displayName) } ?? Text(DeviceWord.title(heart: heart)))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if device.knownBeans.count >= 2 {
                    ToolbarItem(placement: .principal) {
                        beanNavSwitcher
                    }
                }
                if isPresentedAsSheet {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                } else {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { router.showSettingsSheet = true } label: {
                            Image(systemName: "slider.horizontal.3")
                        }
                        .accessibilityLabel("Settings")
                    }
                }
            }
            .navigationDestination(isPresented: $showBinding) {
                RecorderBindingView(model: model)
            }
            .navigationDestination(item: $openRecordingID) { rid in
                RecordingDetail(library: library, id: rid)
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
                    Task {
                        if case .downloading = library.sync { await library.switchToWifi() }
                        else { await library.syncViaWifi(ids: pending.map(\.id)) }
                    }
                }
                if let info = device.info, hasHardwareAttention(info) {
                    showHardwareDetails = true
                }
            }
            .onChange(of: router.promptWifiSync) { _, prompt in
                guard prompt else { return }
                router.promptWifiSync = false
                Task {
                    if case .downloading = library.sync { await library.switchToWifi() }
                    else { await library.syncViaWifi(ids: pending.map(\.id)) }
                }
            }
            .refreshable {
                await device.refreshInfo()
                if device.isReady { await library.refreshDeviceList() }
            }
            .sensoryFeedback(.impact(weight: .medium), trigger: hapticCount)
            .confirmationDialog(DeviceWord.pick(heart, "Forget this Heart bean?", "Forget this recorder?"), isPresented: $confirmForget) {
                Button("Forget", role: .destructive) { device.forget() }
            } message: {
                Text(DeviceWord.pick(heart, "OpenBean scans for a Heart bean again next time it connects. Keep it out of its case and near this iPhone.",
                                     "OpenBean scans for a recorder again next time it connects. Keep it out of its case and near this iPhone."))
            }
        }
    }

    // MARK: - Top Nav Bar Multi-Bean Switcher

    private var beanNavSwitcher: some View {
        Menu {
            ForEach(device.knownBeans) { bean in
                let isActive = bean.serial == device.activeSerial
                Button {
                    hapticCount += 1
                    device.switchToKnownBean(bean)
                } label: {
                    Label {
                        Text("\(bean.displayName) (#\(bean.shortSerial))")
                    } icon: {
                        if isActive { Image(systemName: "checkmark") }
                    }
                }
            }
            Divider()
            Button {
                showBeanSwitcher = true
            } label: {
                Label("Manage & scan nearby…", systemImage: "dot.radiowaves.left.and.right")
            }
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(statusDotColor)
                    .frame(width: 7, height: 7)
                Group {
                    if let badge = device.activeBean?.compactBadge {
                        Text(badge)
                    } else {
                        Text(DeviceWord.title(heart: heart))
                    }
                }
                    .font(BeanTheme.secondaryBody.weight(.semibold))
                    .foregroundStyle(BeanTheme.ink)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(BeanTheme.inkSecondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(BeanTheme.well.opacity(0.85), in: Capsule())
        }
    }

    // MARK: - Hero Physical Gallery & Above-the-Fold Controls

    private var heroHardwareCard: some View {
        VStack(spacing: 12) {
            BeanPhysicalStage(stage: stage, finish: BeanFinish(color: device.info?.deviceColor))
                .scaleEffect(0.92)
                .frame(height: 186)

            VStack(spacing: 6) {
                if let bean = device.activeBean {
                    Button {
                        showBeanSwitcher = true
                    } label: {
                        HStack(spacing: 5) {
                            Text(identityPillText(bean))
                                .font(BeanTheme.meta.weight(.semibold))
                                .foregroundStyle(BeanTheme.inkSecondary)
                            if device.knownBeans.count >= 2 {
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(BeanTheme.inkTertiary)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(BeanTheme.well, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                Text(heroHeadline)
                    .beanHeroTitle()
                    .foregroundStyle(BeanTheme.ink)

                if device.isReady && device.isRecording {
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        let elapsed = max(0, ctx.date.timeIntervalSince(device.recordingStartedAt ?? ctx.date))
                        Text(verbatim: LibraryStore.clock(elapsed))
                            .font(BeanTheme.heroTitle.monospacedDigit())
                            .foregroundStyle(BeanTheme.signal)
                    }
                }

                Text(heroSubheadline)
                    .beanSecondaryStyle()
                    .foregroundStyle(BeanTheme.inkSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
            }

            if isActivelySyncing {
                liveSyncProgressCard
                    .padding(.top, 2)
            } else {
                primaryActionButton
                    .padding(.top, 4)
            }

            quickActionStrip
        }
        .frame(maxWidth: .infinity)
    }

    private func identityPillText(_ bean: KnownBean) -> String {
        var parts: [String] = []
        if let cap = bean.capacityLabel { parts.append(cap) }
        parts.append("#\(bean.shortSerial)")
        if let fw = bean.firmware, !fw.isEmpty { parts.append("FW \(fw)") }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var liveSyncProgressCard: some View {
        EditorialCard(padding: 14) {
            if case let .downloading(_, done, total, f, kbps) = library.sync {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Downloading \(done + 1) of \(total)")
                            .font(BeanTheme.secondaryBody.weight(.semibold))
                            .foregroundStyle(BeanTheme.ink)
                        Spacer()
                        Text("\(Int(f * 100))%")
                            .font(BeanTheme.secondaryBody.monospacedDigit().weight(.semibold))
                            .foregroundStyle(BeanTheme.accent)
                    }
                    ProgressView(value: f).tint(BeanTheme.accent)
                    HStack {
                        Text(detailSpeedAndETA(kbps: kbps))
                            .font(BeanTheme.meta)
                            .foregroundStyle(BeanTheme.inkSecondary)
                        Spacer()
                    }
                    if let wifi = library.pendingWifiSeconds,
                       WifiAdvice.suggest(bluetoothSeconds: library.syncSecondsLeft, wifiSeconds: wifi) {
                        Button {
                            hapticCount += 1
                            Task { await library.switchToWifi() }
                        } label: {
                            Label("Switch to Wi‑Fi (~\(DeviceTab.minutes(wifi)))", systemImage: "wifi")
                                .font(BeanTheme.meta.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 4)
                        }
                        .buttonStyle(.glassProminent)
                        .tint(BeanTheme.accent)
                        .controlSize(.small)
                    }
                }
            } else if case let .wifi(msg) = library.sync {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label(msg, systemImage: "wifi")
                            .font(BeanTheme.secondaryBody.weight(.semibold))
                            .foregroundStyle(BeanTheme.ink)
                        Spacer()
                        if let p = library.wifiProgress {
                            Text("\(p.percent)%")
                                .font(BeanTheme.secondaryBody.monospacedDigit().weight(.semibold))
                                .foregroundStyle(BeanTheme.accent)
                        }
                    }
                    if let p = library.wifiProgress {
                        ProgressView(value: Double(p.percent) / 100.0).tint(BeanTheme.accent)
                    } else {
                        ProgressView().tint(BeanTheme.accent)
                    }
                }
            } else {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Checking recordings…")
                        .font(BeanTheme.secondaryBody)
                        .foregroundStyle(BeanTheme.inkSecondary)
                }
            }
        }
    }

    private func detailSpeedAndETA(kbps: Double) -> String {
        var s = String(format: "%.0f KB/s", kbps)
        if let left = library.syncSecondsLeft {
            s += " · ~\(DeviceTab.minutes(left))"
        }
        return s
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
            VStack(spacing: 8) {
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
        } else if device.isReady && device.isInCase != true {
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
        } else if !device.isReady {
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

    // MARK: - Quick Action Strip (Find / Switch / Pause)

    private var quickActionStrip: some View {
        HStack(spacing: 10) {
            quickActionButton(
                title: String(localized: "Find"),
                icon: "dot.radiowaves.left.and.right",
                tint: BeanTheme.ink
            ) {
                showFindBean = true
            }

            quickActionButton(
                title: String(localized: "Switch"),
                icon: "arrow.left.arrow.right",
                badge: device.knownBeans.count >= 2 ? "\(device.knownBeans.count)" : nil,
                tint: BeanTheme.ink
            ) {
                showBeanSwitcher = true
            }

            if started, !Flavor.isDemo {
                let paused = device.connectionPaused
                quickActionButton(
                    title: paused ? String(localized: "Resume") : String(localized: "Pause"),
                    icon: paused ? "play.circle" : "pause.circle",
                    tint: paused ? BeanTheme.accent : BeanTheme.ink,
                    disabled: !paused && isActivelySyncing
                ) {
                    hapticCount += 1
                    if paused { device.resumeConnection() } else { device.pauseConnection() }
                }
            }
        }
    }

    private func quickActionButton(
        title: String,
        icon: String,
        badge: String? = nil,
        tint: Color,
        disabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                HStack(spacing: 4) {
                    Image(systemName: icon)
                        .font(.subheadline.weight(.semibold))
                    if let badge {
                        Text(badge)
                            .font(BeanTheme.meta.weight(.semibold))
                            .foregroundStyle(BeanTheme.accent)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(BeanTheme.accent.opacity(0.12), in: Capsule())
                    }
                }
                Text(title)
                    .font(BeanTheme.meta)
                    .lineLimit(1)
            }
            .foregroundStyle(disabled ? BeanTheme.inkTertiary : tint)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(BeanTheme.surface, in: RoundedRectangle(cornerRadius: BeanTheme.innerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: BeanTheme.innerRadius, style: .continuous)
                    .strokeBorder(BeanTheme.hairline.opacity(0.75), lineWidth: 0.5)
            }
        }
        .buttonStyle(.plain)
        .disabled(disabled)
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
            return String(localized: "Audio transfers safely and transcribes automatically.")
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
                    Text("Firmware binding key needed").font(BeanTheme.secondaryBody.weight(.semibold)).foregroundStyle(BeanTheme.ink)
                    Text("This recorder firmware requires a binding key before recordings can sync.")
                        .font(BeanTheme.meta).foregroundStyle(BeanTheme.inkSecondary)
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
                    .font(BeanTheme.secondaryBody.weight(.semibold))
                    .foregroundStyle(BeanTheme.ochre)
                Text(p.advice).font(BeanTheme.meta).foregroundStyle(BeanTheme.inkSecondary)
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

            EditorialCard(padding: 14) {
                let used = Double(Int(info.totalKB) - Int(info.freeKB))
                let total = Double(max(info.totalKB, 1))
                let frac = min(max(used / total, 0), 1)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("RECORDER STORAGE")
                            .beanKickerStyle().foregroundStyle(BeanTheme.inkSecondary)
                        Spacer()
                        Text("\(bytes(used)) / \(bytes(total))")
                            .font(BeanTheme.meta).foregroundStyle(BeanTheme.inkSecondary)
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
                    .font(BeanTheme.meta)
                    .foregroundStyle(BeanTheme.inkTertiary)
                }
            }
        }
    }

    private func batteryCard(title: String, level: Int?, charging: Bool, subtitle: String?, tint: Color) -> some View {
        EditorialCard(padding: 14) {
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
                    Text(title).font(BeanTheme.meta).foregroundStyle(BeanTheme.inkSecondary)
                    Text(level.map { "\($0)%" } ?? "–")
                        .font(BeanTheme.heroTitle.monospacedDigit())
                        .foregroundStyle(BeanTheme.ink)
                    if let subtitle {
                        Text(subtitle)
                            .font(BeanTheme.meta)
                            .foregroundStyle(BeanTheme.inkTertiary)
                    }
                }
            }
        }
    }

    // MARK: - Sync Controls Card (only when idle & pending or failed)

    @ViewBuilder
    private var syncControlsCard: some View {
        let failedMessage: String? = {
            if case let .failed(why) = library.sync { return why }
            return nil
        }()
        if !pending.isEmpty || failedMessage != nil {
            let wifiAdvised = library.pendingWifiSeconds.map {
                WifiAdvice.suggest(bluetoothSeconds: library.pendingSyncSeconds, wifiSeconds: $0)
            } ?? false
            VStack(alignment: .leading, spacing: 8) {
                SectionKicker(title: "Transfer & sync", trailing: pending.isEmpty ? nil : "\(pending.count)")
                EditorialCard(padding: 16) {
                    VStack(alignment: .leading, spacing: 12) {
                        if let failedMessage {
                            Label(failedMessage, systemImage: "exclamationmark.triangle")
                                .font(BeanTheme.meta)
                                .foregroundStyle(BeanTheme.signal)
                        }
                        if !pending.isEmpty {
                            HStack(spacing: 10) {
                                Button {
                                    hapticCount += 1
                                    Task { await library.syncAll() }
                                } label: {
                                    Label("Bluetooth sync", systemImage: "arrow.triangle.2.circlepath")
                                        .font(.subheadline.weight(.medium))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 4)
                                }
                                .buttonStyle(.glass)
                                .disabled(!device.isReady)

                                if wifiAdvised {
                                    Button {
                                        hapticCount += 1
                                        Task { await library.syncViaWifi(ids: pending.map(\.id)) }
                                    } label: {
                                        Label("Wi‑Fi fast sync", systemImage: "wifi")
                                            .font(.subheadline.weight(.semibold))
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 4)
                                    }
                                    .buttonStyle(.glassProminent)
                                    .tint(BeanTheme.accent)
                                    .disabled(!device.isReady)
                                } else {
                                    Button {
                                        hapticCount += 1
                                        Task { await library.syncViaWifi(ids: pending.map(\.id)) }
                                    } label: {
                                        Label("Wi‑Fi fast sync", systemImage: "wifi")
                                            .font(.subheadline.weight(.medium))
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 4)
                                    }
                                    .buttonStyle(.glass)
                                    .disabled(!device.isReady)
                                }
                            }

                            if let bt = library.pendingSyncSeconds {
                                let wifiText = library.pendingWifiSeconds.map { String(localized: " · ~\(DeviceTab.minutes($0)) over Wi‑Fi") } ?? ""
                                Text("Estimated ~\(DeviceTab.minutes(bt)) over Bluetooth\(wifiText).")
                                    .font(BeanTheme.meta)
                                    .foregroundStyle(BeanTheme.inkSecondary)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - On-Bean Recordings (tappable, collapsible)

    private var onBeanRecordingsCard: some View {
        let onDevice = library.recordings.filter { $0.onDevice && !$0.isDictation && library.belongsToActiveDevice($0) }
        let shown = showAllOnBean ? onDevice : Array(onDevice.prefix(5))
        return VStack(alignment: .leading, spacing: 8) {
            SectionKicker(title: "On recorder", trailing: onDevice.isEmpty ? nil : "\(onDevice.count)")
            EditorialCard(padding: 0) {
                if onDevice.isEmpty {
                    Text("No recordings currently stored on the bean.")
                        .beanSecondaryStyle()
                        .foregroundStyle(BeanTheme.inkSecondary)
                        .padding(16)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(shown.enumerated()), id: \.element.id) { idx, r in
                            if idx > 0 { BeanHairline(leading: 16) }
                            Button {
                                if r.downloaded {
                                    openRecordingID = r.id
                                } else if device.isReady && !isActivelySyncing {
                                    hapticCount += 1
                                    Task { await library.syncAll(ids: [r.id]) }
                                }
                            } label: {
                                HStack(spacing: 10) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(r.downloaded ? library.listTitle(r) : r.start.formatted(date: .abbreviated, time: .shortened))
                                            .font(BeanTheme.secondaryBody.weight(.medium))
                                            .foregroundStyle(BeanTheme.ink)
                                            .lineLimit(1)
                                        Text("\(r.start.formatted(date: .abbreviated, time: .shortened)) · \(LibraryStore.clock(r.duration))")
                                            .font(BeanTheme.meta)
                                            .foregroundStyle(BeanTheme.inkSecondary)
                                    }
                                    Spacer()
                                    if r.downloaded {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(BeanTheme.sage)
                                        Image(systemName: "chevron.right")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(BeanTheme.inkTertiary)
                                    } else {
                                        Image(systemName: "arrow.down.circle")
                                            .foregroundStyle(device.isReady && !isActivelySyncing ? BeanTheme.accent : BeanTheme.inkTertiary)
                                    }
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 12)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }

                        if onDevice.count > 5 {
                            BeanHairline(leading: 16)
                            Button {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                                    showAllOnBean.toggle()
                                }
                            } label: {
                                HStack {
                                    Text(showAllOnBean ? String(localized: "Show less") : String(localized: "Show all \(onDevice.count)"))
                                        .font(BeanTheme.meta.weight(.semibold))
                                        .foregroundStyle(BeanTheme.accent)
                                    Spacer()
                                    Image(systemName: showAllOnBean ? "chevron.up" : "chevron.down")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(BeanTheme.accent)
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 11)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Collapsible Hardware Specs

    private func hasHardwareAttention(_ info: DeviceInfo) -> Bool {
        let shortAutoOff = info.autoPowerOffEnabled == true && (info.autoPowerOffLevel ?? 0) <= 1
        let freeRatio = Double(info.freeKB) / Double(max(info.totalKB, 1))
        let lowStorage = info.totalKB > 0 && freeRatio < 0.15
        return shortAutoOff || lowStorage
    }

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
        let attention = shortAutoOff || lowStorage

        return EditorialCard(padding: 0) {
            VStack(spacing: 0) {
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                        showHardwareDetails.toggle()
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "cpu")
                            .font(.subheadline)
                            .foregroundStyle(attention ? BeanTheme.ochre : BeanTheme.inkSecondary)
                            .frame(width: 22)
                        Text("Hardware details")
                            .font(BeanTheme.secondaryBody.weight(.medium))
                            .foregroundStyle(BeanTheme.ink)
                        if attention {
                            Circle()
                                .fill(BeanTheme.ochre)
                                .frame(width: 6, height: 6)
                        }
                        Spacer()
                        Image(systemName: showHardwareDetails ? "chevron.up" : "chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(BeanTheme.inkTertiary)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 13)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if showHardwareDetails {
                    Divider().padding(.leading, 48)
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
                            .font(BeanTheme.meta)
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
                .font(BeanTheme.secondaryBody)
                .foregroundStyle(BeanTheme.ink)
            Spacer()
            Text(value)
                .font(BeanTheme.meta)
                .foregroundStyle(tint == BeanTheme.inkSecondary ? BeanTheme.inkSecondary : tint)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    // MARK: - Advanced & Diagnostics

    private var utilitiesCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionKicker(title: "Advanced & diagnostics")
            EditorialCard(padding: 0) {
                VStack(spacing: 0) {
                    Button { showBinding = true } label: {
                        HStack {
                            Label("Firmware binding key", systemImage: "key")
                                .foregroundStyle(BeanTheme.ink)
                            Spacer()
                            if device.bindingRequired {
                                Text("Required").font(BeanTheme.meta.weight(.semibold)).foregroundStyle(BeanTheme.ochre)
                            } else if BindingCredentials.exists() {
                                Text("Installed").font(BeanTheme.meta).foregroundStyle(BeanTheme.inkSecondary)
                            }
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(BeanTheme.inkTertiary)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 13)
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
                        .padding(.vertical, 13)
                    }
                    .buttonStyle(.plain)

                    if started, !Flavor.isDemo {
                        Divider().padding(.leading, 48)
                        Button(role: .destructive) { confirmForget = true } label: {
                            HStack {
                                Label("Forget this recorder", systemImage: "trash")
                                    .foregroundStyle(BeanTheme.signal)
                                Spacer()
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

    private func bytes(_ kb: Double) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(kb * 1024), countStyle: .file)
    }
}
