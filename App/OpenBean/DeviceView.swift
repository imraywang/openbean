// SPDX-License-Identifier: Apache-2.0

import OpenBeanKit
import SwiftUI

/// D3200 Hardware Studio (Scheme 2 × Things 3):
/// Borderless real studio hardware hero, dual battery rings, storage + remaining hours estimate,
/// 24/7 health diagnostics (`01/01` 5-byte config), Find My Bean radar, Live Captions, and Binding Key setup.
struct DeviceView: View {
    let device: DeviceController
    let dictation: Dictation
    let library: LibraryStore
    let settings: Settings
    var liveListen: LiveListenController? = nil
    var virtualMic: VirtualMicController? = nil

    @State private var confirmForget = false
    @State private var showFindBean = false
    @State private var showBinding = false
    @State private var showBeanSwitcher = false

    private var heart: Bool { settings.mode.callsDeviceHeartBean }
    private var finish: MacBeanFinish { MacBeanFinish(color: device.info?.deviceColor) }
    private var glyphMode: MacBeanHardwareGlyph.Mode {
        MacBeanHardwareGlyph.mode(device: device, library: library, dictation: dictation, virtualMic: virtualMic)
    }
    private var isRecording: Bool {
        let virtualMicOnly = virtualMic?.isActive == true && virtualMic?.listeningIn == false
        return (device.isRecording || device.info?.recording == true) && !virtualMicOnly
    }

    var body: some View {
        ScrollViewReader { proxy in
            MacQuietScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    heroStage

                    if device.bindingRequired {
                        bindingCard
                    }

                    if case .failed = device.state {
                        errorCard
                    }

                    if library.sync != .idle {
                        MacPaperCard(padding: 16) {
                            SyncStatus(device: device, library: library)
                        }
                    }

                    if let i = device.info {
                        powerAndStorageCard(i)
                        healthAndAboutCard(i)
                    }

                    syncAndCleanupCard
                }
                .frame(maxWidth: 720, alignment: .leading)
                .padding(.horizontal, 36)
                .padding(.vertical, 26)
                .padding(.bottom, GlobalMiniPlayerBar.isVisible(for: AppModel.shared) ? 76 : 20)
                .frame(maxWidth: .infinity)
            }
            .background(MacBeanTheme.canvas)
            .tint(MacBeanTheme.accent)
            .modifier(ScrollToSettingsAnchor(nav: AppModel.shared.nav, proxy: proxy))
        }
        .sheet(isPresented: $showFindBean) {
            MacFindBeanSheet(device: device)
        }
        .sheet(isPresented: $showBinding) {
            MacBindingSheet(device: device)
        }
        .sheet(isPresented: $showBeanSwitcher) {
            MacBeanSwitcherSheet(device: device)
        }
        .task { await device.refreshInfo() }
        .confirmationDialog("Forget this bean?", isPresented: $confirmForget) {
            Button("Forget", role: .destructive) { device.forget() }
        } message: {
            Text("OpenBean disconnects and searches again. Nothing on your bean changes.")
        }
    }

    // MARK: - Hero Hardware Stage

    private var heroStage: some View {
        VStack(spacing: 14) {
            HStack(alignment: .center, spacing: 24) {
                MacBeanHardwareGlyph(mode: glyphMode, size: 112, finish: finish)

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        MacStatusPill(text: stateLabel, tint: stateTint, pulsing: isRecording)
                        if device.info?.deviceColor == .black || device.info?.deviceColor == .white {
                            Text(finish.label)
                                .font(.caption)
                                .foregroundStyle(MacBeanTheme.inkTertiary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(MacBeanTheme.well))
                        }
                        if let cap = device.activeBean?.capacityLabel {
                            Text(cap)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(MacBeanTheme.inkTertiary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(MacBeanTheme.well))
                        }
                    }

                    Text(device.deviceName)
                        .font(MacBeanTheme.pageTitle)
                        .foregroundStyle(MacBeanTheme.ink)

                    Text(stateText)
                        .font(.callout)
                        .foregroundStyle(MacBeanTheme.inkSecondary)

                    HStack(spacing: 8) {
                        Button {
                            showFindBean = true
                        } label: {
                            Label("Find my bean", systemImage: "dot.radiowaves.left.and.right")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.regular)
                        .macPointerCursor()

                        Button {
                            Task {
                                let ok = await device.refreshInfo(reconnectAfterFailures: 1)
                                if ok && !device.isRecording {
                                    await library.refreshDeviceList()
                                }
                            }
                        } label: {
                            Label("Refresh", systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.regular)
                        .disabled(!device.isReady || device.activity != .idle)
                        .macPointerCursor()

                        if device.connectionPaused {
                            Button {
                                device.resumeConnection()
                            } label: {
                                Label("Resume connection", systemImage: "play.fill")
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.regular)
                            .macPointerCursor()
                        } else {
                            Button {
                                device.pauseConnection()
                            } label: {
                                Label("Pause connection", systemImage: "pause.fill")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.regular)
                            .disabled(device.activity == .syncing)
                            .macPointerCursor()
                        }

                        Button {
                            showBeanSwitcher = true
                        } label: {
                            Label("Switch bean…", systemImage: "arrow.left.arrow.right")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.regular)
                        .macPointerCursor()

                        if isRecording {
                            Button {
                                AppModel.shared.nav.section = .record
                            } label: {
                                Label("Open Record", systemImage: "arrow.up.right.square")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.regular)
                            .macPointerCursor()
                        }
                    }
                    .padding(.top, 4)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.vertical, 6)
    }

    // MARK: - Binding & Error Cards

    private var bindingCard: some View {
        MacPaperCard(tint: MacBeanTheme.ochre, padding: 16) {
            HStack(spacing: 12) {
                Image(systemName: "key.fill")
                    .font(.title3)
                    .foregroundStyle(MacBeanTheme.ochre)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Binding key required")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(MacBeanTheme.ink)
                    Text("This firmware needs a binding key to authenticate and sync recordings.")
                        .font(.caption)
                        .foregroundStyle(MacBeanTheme.inkSecondary)
                }
                Spacer()
                Button("Set up key…") { showBinding = true }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        }
    }

    private var errorCard: some View {
        let p = device.problem ?? .other
        return MacPaperCard(tint: MacBeanTheme.ochre, padding: 16) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: p.symbol)
                    .font(.title3)
                    .foregroundStyle(MacBeanTheme.ochre)
                VStack(alignment: .leading, spacing: 3) {
                    Text(p.title)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(MacBeanTheme.ink)
                    Text(p.advice)
                        .font(.caption)
                        .foregroundStyle(MacBeanTheme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if let s = p.settings {
                    Button(s.label) { NSWorkspace.shared.open(s.url) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
        }
    }

    // MARK: - Power & Storage

    private func powerAndStorageCard(_ i: DeviceInfo) -> some View {
        let used = Double(Int(i.totalKB) - Int(i.freeKB))
        let total = Double(max(i.totalKB, 1))
        let fraction = max(0, min(1, used / total))
        // D3200 Opus 64 kbps ≈ 8 KB/s ≈ 28,800 KB/hour
        let freeHours = Double(i.freeKB) / 28_800.0

        return MacPaperCard(padding: 18) {
            VStack(alignment: .leading, spacing: 16) {
                MacSectionKicker(title: "Power & storage")

                HStack(spacing: 36) {
                    MacBatteryRing(
                        title: String(localized: "Bean"),
                        percent: device.battery ?? i.micBattery,
                        charging: i.micCharging,
                        size: 56
                    )
                    MacBatteryRing(
                        title: String(localized: "Charging case"),
                        percent: i.caseBattery,
                        charging: i.isCaseActivelyCharging,
                        size: 56
                    )
                    Spacer()
                }

                MacHairline()

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("\(bytes(used)) of \(bytes(total)) used")
                            .font(.callout.monospacedDigit())
                            .foregroundStyle(MacBeanTheme.ink)
                        Spacer()
                        Text(String(format: String(localized: "~%.0f hours left"), max(0, freeHours)))
                            .font(.caption.monospacedDigit().weight(.medium))
                            .foregroundStyle(fraction > 0.85 ? MacBeanTheme.signal : MacBeanTheme.inkSecondary)
                    }
                    ProgressView(value: fraction)
                        .tint(fraction > 0.85 ? MacBeanTheme.signal : MacBeanTheme.accent)
                }
            }
        }
    }

    // MARK: - 24/7 Health & Hardware Details

    private func healthAndAboutCard(_ i: DeviceInfo) -> some View {
        MacPaperCard(padding: 18) {
            VStack(alignment: .leading, spacing: 12) {
                MacSectionKicker(title: "Health & hardware")

                if let autoOff = i.autoPowerOffEnabled {
                    HStack(spacing: 10) {
                        Image(systemName: autoOff ? "exclamationmark.triangle.fill" : "checkmark.shield.fill")
                            .foregroundStyle(autoOff ? MacBeanTheme.ochre : MacBeanTheme.sage)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(autoOff ? "Auto power-off is on" : "Always-on ready")
                                .font(.callout.weight(.medium))
                                .foregroundStyle(MacBeanTheme.ink)
                            Text(autoOff
                                 ? "The bean may turn itself off while idle. Turn off auto power-off in the vendor app for reliable 24/7 capture."
                                 : "Auto power-off is disabled for dependable all-day recording.")
                                .font(.caption)
                                .foregroundStyle(MacBeanTheme.inkSecondary)
                        }
                    }
                    MacHairline()
                }

                if let pickup = i.pickupIndicatorOn {
                    infoRow("Pickup LED", value: pickup ? String(localized: "On") : String(localized: "Off"))
                    MacHairline()
                }
                if let caseLED = i.caseIndicatorOn {
                    infoRow("Case LED", value: caseLED ? String(localized: "On") : String(localized: "Off"))
                    MacHairline()
                }
                infoRow("Firmware", value: i.firmware.isEmpty ? "—" : i.firmware)
                MacHairline()
                infoRow("Case firmware", value: i.caseFirmware.isEmpty ? "—" : i.caseFirmware)
                MacHairline()
                infoRow("Wi‑Fi firmware", value: i.wifiFirmware.isEmpty ? "—" : i.wifiFirmware)
                MacHairline()
                infoRow("Serial number", value: i.serial.isEmpty ? "—" : i.serial)
                MacHairline()

                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Pairing key")
                            .font(.callout)
                            .foregroundStyle(MacBeanTheme.ink)
                        Text(BindingCredentials.exists() ? "Configured for this bean" : "Not required on current firmware")
                            .font(.caption)
                            .foregroundStyle(MacBeanTheme.inkSecondary)
                    }
                    Spacer()
                    Button("Manage…") { showBinding = true }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .macPointerCursor()
                }
            }
        }
    }

    private func infoRow(_ label: LocalizedStringKey, value: String) -> some View {
        HStack {
            Text(label)
                .font(.callout)
                .foregroundStyle(MacBeanTheme.inkSecondary)
            Spacer()
            Text(verbatim: value)
                .font(.callout.monospacedDigit())
                .foregroundStyle(MacBeanTheme.ink)
                .textSelection(.enabled)
        }
    }

    // MARK: - Sync & Cleanup Card

    private var syncAndCleanupCard: some View {
        MacPaperCard(padding: 18) {
            VStack(alignment: .leading, spacing: 14) {
                MacSectionKicker(title: "Sync & cleanup")
                RecorderSettingsSectionsInline(settings: settings)
                    .id(SettingsAnchor.recorderSync)

                MacHairline()

                HStack(alignment: .top, spacing: 12) {
                    Text("OpenBean never unbinds, resets, or modifies your bean’s firmware. Recordings are removed only after the copy on this Mac is verified.")
                        .font(.caption)
                        .foregroundStyle(MacBeanTheme.inkTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Forget this bean…", role: .destructive) {
                        confirmForget = true
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .foregroundStyle(MacBeanTheme.signal)
                }
            }
        }
    }

    // MARK: - Labels

    private var stateLabel: String {
        if device.bindingRequired { return String(localized: "Binding needed") }
        if device.connectionPaused { return String(localized: "Paused") }
        if isRecording { return String(localized: "Recording") }
        switch device.state {
        case .ready:
            switch device.activity {
            case .dictating: return String(localized: "Voice typing")
            case .syncing: return String(localized: "Syncing")
            case .idle, .virtualMic: return device.isInCase == true ? String(localized: "In case") : String(localized: "Connected")
            }
        case .connecting: return String(localized: "Connecting…")
        case .idle, .searching: return String(localized: "Searching…")
        case .failed: return String(localized: "Disconnected")
        }
    }

    private var stateTint: Color {
        if device.bindingRequired { return MacBeanTheme.ochre }
        if device.connectionPaused { return MacBeanTheme.inkTertiary }
        if isRecording { return MacBeanTheme.signal }
        switch device.state {
        case .ready:
            switch device.activity {
            case .dictating, .syncing: return MacBeanTheme.accent
            case .idle, .virtualMic: return device.isInCase == true ? MacBeanTheme.slate : MacBeanTheme.sage
            }
        case .connecting, .idle, .searching: return MacBeanTheme.ochre
        case .failed: return MacBeanTheme.inkTertiary
        }
    }

    private var stateText: String {
        if device.connectionPaused {
            return String(localized: "Bluetooth connection is paused so another device can use your bean.")
        }
        switch device.state {
        case .ready:
            if isRecording { return String(localized: "Capturing audio directly on the bean.") }
            switch device.activity {
            case .dictating: return String(localized: "Streaming microphone to Voice typing.")
            case .syncing: return String(localized: "Downloading new recordings to this Mac.")
            case .idle, .virtualMic: return device.isInCase == true
                ? String(localized: "Docked and charging in its case.")
                : String(localized: "Ready for all-day recording.")
            }
        case .connecting: return String(localized: "Connecting over Bluetooth…")
        case .idle, .searching:
            return String(localized: "Take the bean out of its case to connect.")
        case .failed:
            return String(localized: "Not connected · OpenBean keeps trying automatically.")
        }
    }

    private func bytes(_ kb: Double) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(kb * 1024), countStyle: .file)
    }
}

/// Inline sync & cleanup switches styled for the Hardware Studio card.
private struct VirtualMicSettingsInline: View {
    @Bindable var settings: Settings

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: $settings.virtualMicAutoStart) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Auto-start when an app uses the mic")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(MacBeanTheme.ink)
                    Text("Starts streaming when another app opens OpenBean Microphone and stops after a short pause.")
                        .font(.caption)
                        .foregroundStyle(MacBeanTheme.inkSecondary)
                }
            }
            .tint(MacBeanTheme.accent)

            MacHairline()

            Toggle(isOn: $settings.virtualMicAutoDelete) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Auto-clean temporary mic recordings")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(MacBeanTheme.ink)
                    Text("Deletes only temporary files created by OpenBean when streaming the microphone.")
                        .font(.caption)
                        .foregroundStyle(MacBeanTheme.inkSecondary)
                }
            }
            .tint(MacBeanTheme.accent)

            MacHairline()

            HStack {
                Text("Microphone gain")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(MacBeanTheme.ink)
                Slider(value: $settings.virtualMicGain, in: 1.0...3.0, step: 0.1)
                    .tint(MacBeanTheme.accent)
                Text(String(format: "%.1f×", settings.virtualMicGain))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(MacBeanTheme.inkSecondary)
                    .frame(width: 34, alignment: .trailing)
            }
        }
    }
}

private struct RecorderSettingsSectionsInline: View {
    @Bindable var settings: Settings

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: settings.mode.autoSyncLocked ? .constant(true) : $settings.autoSync) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Sync new recordings automatically")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(MacBeanTheme.ink)
                    Text(settings.mode.autoSyncLocked
                         ? "Always on in daily record mode"
                         : "Over Bluetooth when the bean connects or returns to its case")
                        .font(.caption)
                        .foregroundStyle(MacBeanTheme.inkSecondary)
                }
            }
            .tint(MacBeanTheme.accent)
            .disabled(settings.mode.autoSyncLocked)

            MacHairline()

            Toggle(isOn: $settings.deleteDictationAudio) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Auto-delete voice typing clips")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(MacBeanTheme.ink)
                    Text("Only temporary clips created for voice typing are removed.")
                        .font(.caption)
                        .foregroundStyle(MacBeanTheme.inkSecondary)
                }
            }
            .tint(MacBeanTheme.accent)
        }
    }
}

private struct MacBeanSwitcherSheet: View {
    let device: DeviceController
    @Environment(\.dismiss) private var dismiss
    @State private var renaming: KnownBean?
    @State private var renameDraft = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Switch bean").font(.title3.weight(.semibold))
                Spacer()
                Button {
                    Task { await device.scanNearbyBeans() }
                } label: {
                    Label("Scan nearby", systemImage: "arrow.clockwise")
                }
                .disabled(device.scanningNearby)
                .controlSize(.small)
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }

            if !device.knownBeans.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("My beans").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(device.knownBeans) { bean in
                        let isActive = bean.serial == device.activeSerial
                        HStack(spacing: 10) {
                            Button {
                                device.switchToKnownBean(bean)
                                dismiss()
                            } label: {
                                HStack(spacing: 10) {
                                    MacBeanHardwareGlyph(
                                        mode: isActive && device.isReady ? .wearing : .disconnected,
                                        size: 32,
                                        finish: MacBeanFinish(color: bean.color)
                                    )
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(bean.displayName).font(.callout.weight(.semibold)).foregroundStyle(MacBeanTheme.ink)
                                        Text("#\(bean.shortSerial)" + (bean.firmware.map { " · FW \($0)" } ?? ""))
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if isActive {
                                        Image(systemName: device.isReady ? "checkmark.circle.fill" : "circle.dotted")
                                            .foregroundStyle(device.isReady ? MacBeanTheme.accent : .secondary)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .macPointerCursor()

                            Button {
                                renameDraft = bean.customName ?? ""
                                renaming = bean
                            } label: {
                                Image(systemName: "pencil").font(.caption).foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help("Rename bean")
                            .macPointerCursor()
                        }
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(MacBeanTheme.surface))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(MacBeanTheme.hairline, lineWidth: 0.75))
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Nearby beans").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                if device.scanningNearby {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Scanning nearby…").font(.caption).foregroundStyle(.secondary)
                    }
                } else if device.nearbyBeans.isEmpty {
                    Text("No nearby beans found. Take a bean out of its case or press the case button.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(device.nearbyBeans) { nb in
                        Button {
                            device.switchToBean(peripheralID: nb.id)
                            dismiss()
                        } label: {
                            HStack(spacing: 10) {
                                MacBeanHardwareGlyph(
                                    mode: nb.id == device.activePeripheralID && device.isReady ? .wearing : .disconnected,
                                    size: 28,
                                    finish: MacBeanFinish(color: nb.color)
                                )
                                Text(nb.known?.displayName ?? nb.advertisedName).font(.callout)
                                Spacer()
                                Text("\(nb.rssi) dBm").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                            }
                            .padding(8)
                            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(MacBeanTheme.well.opacity(0.6)))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .macPointerCursor()
                    }
                }
            }
        }
        .padding(20)
        .frame(width: 400)
        .alert("Rename bean", isPresented: Binding(
            get: { renaming != nil },
            set: { if !$0 { renaming = nil } }
        )) {
            TextField(renaming?.capacityLabel ?? String(localized: "Bean"), text: $renameDraft)
            Button("Cancel", role: .cancel) { renaming = nil }
            Button("Save") {
                if let b = renaming { device.renameBean(serial: b.serial, to: renameDraft) }
                renaming = nil
            }
        }
        .task {
            await device.scanNearbyBeans()
        }
    }
}
