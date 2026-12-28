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

    @State private var confirmForget = false
    @State private var showFindBean = false
    @State private var showLiveListen = false
    @State private var showBinding = false

    private var heart: Bool { settings.mode.callsDeviceHeartBean }
    private var finish: MacBeanFinish { MacBeanFinish(color: device.info?.deviceColor) }
    private var glyphMode: MacBeanHardwareGlyph.Mode {
        MacBeanHardwareGlyph.mode(device: device, library: library, dictation: dictation)
    }
    private var isRecording: Bool { device.isRecording || device.info?.recording == true }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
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
                .frame(maxWidth: .infinity)
            }
            .background(MacBeanTheme.canvas)
            .scrollEdgeEffectStyle(.soft, for: .top)
            .tint(MacBeanTheme.accent)
            .modifier(ScrollToSettingsAnchor(nav: AppModel.shared.nav, proxy: proxy))
        }
        .sheet(isPresented: $showFindBean) {
            MacFindBeanSheet(device: device)
        }
        .sheet(isPresented: $showLiveListen) {
            MacLiveListenSheet(model: AppModel.shared)
        }
        .sheet(isPresented: $showBinding) {
            MacBindingSheet(device: device)
        }
        .task { await device.refreshInfo() }
        .confirmationDialog(DeviceWord.pick(heart, "Forget this Heart bean?", "Forget this recorder?"), isPresented: $confirmForget) {
            Button("Forget", role: .destructive) { device.forget() }
        } message: {
            if heart {
                Text("OpenBean disconnects and searches again. Nothing on the Heart bean changes.")
            } else {
                Text("OpenBean disconnects and searches again. Nothing on the recorder changes.")
            }
        }
    }

    // MARK: - Hero Hardware Stage

    private var heroStage: some View {
        VStack(spacing: 14) {
            HStack(alignment: .center, spacing: 24) {
                MacBeanHardwareGlyph(mode: glyphMode, size: 120, finish: finish)

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        MacStatusPill(text: stateLabel, tint: stateTint, pulsing: isRecording)
                        if device.info?.deviceColor != nil {
                            Text(finish.label)
                                .font(.caption)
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

                    GlassEffectContainer(spacing: 8) {
                        HStack(spacing: 8) {
                            if isRecording {
                                Button {
                                    Task { await device.stopRecording(); await device.refreshInfo() }
                                } label: {
                                    Label("Stop recording", systemImage: "stop.fill")
                                }
                                .buttonStyle(.glassProminent)
                                .tint(MacBeanTheme.signal)
                                .disabled(!device.isReady)

                                Button {
                                    showLiveListen = true
                                } label: {
                                    Label("Live captions", systemImage: "captions.bubble")
                                }
                                .buttonStyle(.glass)
                            } else {
                                Button {
                                    dictation.ignoreNextStart = true
                                    Task { await device.startRecording(); await device.refreshInfo() }
                                } label: {
                                    Label("Start recording", systemImage: "record.circle")
                                }
                                .buttonStyle(.glassProminent)
                                .tint(MacBeanTheme.signal)
                                .disabled(!device.isReady)
                            }

                            Button {
                                showFindBean = true
                            } label: {
                                Label("Find my bean", systemImage: "dot.radiowaves.left.and.right")
                            }
                            .buttonStyle(.glass)

                            Button {
                                Task {
                                    let ok = await device.refreshInfo(reconnectAfterFailures: 1)
                                    if ok && !device.isRecording {
                                        await library.refreshDeviceList()
                                    }
                                }
                            } label: {
                                Image(systemName: "arrow.clockwise")
                            }
                            .buttonStyle(.glass)
                            .disabled(!device.isReady || device.activity != .idle)
                            .help("Refresh")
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
                        title: heart ? String(localized: "Heart bean") : String(localized: "Recorder"),
                        percent: device.battery ?? i.micBattery,
                        charging: i.micCharging,
                        size: 56
                    )
                    MacBatteryRing(
                        title: String(localized: "Charging case"),
                        percent: i.caseBattery,
                        charging: i.caseCharging,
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
                        Text("Firmware binding key")
                            .font(.callout)
                            .foregroundStyle(MacBeanTheme.ink)
                        Text(BindingCredentials.exists() ? "Installed for 03.5x / 03.6x firmware" : "Not needed on 04.82 firmware")
                            .font(.caption)
                            .foregroundStyle(MacBeanTheme.inkSecondary)
                    }
                    Spacer()
                    Button("Manage key…") { showBinding = true }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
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
                    Text(heart
                         ? "OpenBean never pairs, unbinds, resets or updates the Heart bean. Recordings are deleted only when you ask or automation is enabled, after verifying the local copy."
                         : "OpenBean never pairs, unbinds, resets or updates the recorder. Recordings are deleted only when you ask, after verifying the local copy.")
                        .font(.caption)
                        .foregroundStyle(MacBeanTheme.inkTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button(DeviceWord.pick(heart, "Forget this Heart bean…", "Forget this recorder…"), role: .destructive) {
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
        if isRecording { return String(localized: "Recording") }
        switch device.state {
        case .ready:
            switch device.activity {
            case .dictating: return String(localized: "Voice typing")
            case .syncing: return String(localized: "Syncing")
            case .idle: return device.isInCase == true ? String(localized: "In case") : String(localized: "Connected")
            }
        case .connecting: return String(localized: "Connecting…")
        case .idle, .searching: return String(localized: "Searching…")
        case .failed: return String(localized: "Disconnected")
        }
    }

    private var stateTint: Color {
        if device.bindingRequired { return MacBeanTheme.ochre }
        if isRecording { return MacBeanTheme.signal }
        switch device.state {
        case .ready:
            switch device.activity {
            case .dictating, .syncing: return MacBeanTheme.accent
            case .idle: return device.isInCase == true ? MacBeanTheme.slate : MacBeanTheme.sage
            }
        case .connecting, .idle, .searching: return MacBeanTheme.ochre
        case .failed: return MacBeanTheme.inkTertiary
        }
    }

    private var stateText: String {
        switch device.state {
        case .ready:
            if isRecording { return String(localized: "Capturing audio directly on the bean.") }
            switch device.activity {
            case .dictating: return String(localized: "Streaming microphone to Voice typing.")
            case .syncing: return String(localized: "Downloading new recordings to this Mac.")
            case .idle: return device.isInCase == true
                ? String(localized: "Docked and charging in its case.")
                : String(localized: "Ready for voice typing or all-day recording.")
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
private struct RecorderSettingsSectionsInline: View {
    @Bindable var settings: Settings

    var body: some View {
        let heart = settings.mode.callsDeviceHeartBean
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
                    Text(heart ? "Delete voice-typing audio from the Heart bean" : "Delete voice-typing audio from the recorder")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(MacBeanTheme.ink)
                    Text("Only files created for voice typing are deleted.")
                        .font(.caption)
                        .foregroundStyle(MacBeanTheme.inkSecondary)
                }
            }
            .tint(MacBeanTheme.accent)
        }
    }
}
