// SPDX-License-Identifier: Apache-2.0

import OpenBeanKit
import OpenBeanLibrary
import OpenBeanVoice
import SwiftUI

/// Zero-context, hardware-first onboarding crafted around the 24/7 physical loop:
/// 1) Calm promise with sculpted Bean & Case illustration
/// 2) Interactive 3-gesture physical walkthrough (Take out & wear → Press once to record → Drop in case)
/// 3) Direct Bluetooth pairing (with zero-friction skip)
/// 4) Plain-language privacy & processing choice (On-device vs Cloud / Personal server)
struct OnboardingView: View {
    let model: MobileModel
    @Environment(\.dismiss) private var dismiss
    @State private var step = 0
    @State private var activeGesture = 0
    @State private var deleteFromRecorder: Bool
    @State private var retention: AudioRetention
    @State private var engine: TranscriptionEngine
    @State private var enableWebhook: Bool
    @State private var webhookEndpoint: String
    @State private var hapticStep = 0

    private static let totalSteps = 4

    init(model: MobileModel, initialStep: Int = 0) {
        self.model = model
        _step = State(initialValue: min(max(initialStep, 0), Self.totalSteps - 1))
        _deleteFromRecorder = State(initialValue: model.settings.heartDeleteFromRecorder)
        _retention = State(initialValue: model.settings.heartAudioRetention)
        _engine = State(initialValue: model.settings.transcriptionEngine)
        _enableWebhook = State(initialValue: model.settings.webhookUploadEnabled)
        _webhookEndpoint = State(initialValue: model.settings.webhookEndpoint)
    }

    private var stageForCurrentStep: BeanPhysicalStage.Stage {
        switch step {
        case 0: return .hero
        case 1:
            switch activeGesture {
            case 0: return .wear
            case 1: return .record
            default: return .dock
            }
        case 2:
            return model.device.isReady ? .wear : .hero
        default:
            return .dock
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                TabView(selection: $step) {
                    page { welcomePage }.tag(0)
                    page { gesturesPage }.tag(1)
                    page { connectPage }.tag(2)
                    page { processingPage }.tag(3)
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
            }
            .background(BeanTheme.canvas.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) { footerBar }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if step > 0 {
                        Button {
                            hapticStep += 1
                            withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { step -= 1 }
                        } label: {
                            Image(systemName: "chevron.left")
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Skip") { finish(connectNow: false) }
                        .font(.subheadline)
                        .foregroundStyle(BeanTheme.inkSecondary)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .sensoryFeedback(.selection, trigger: hapticStep)
        }
        .interactiveDismissDisabled()
    }

    private func page<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        ScrollView {
            content()
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.horizontal, 24)
                .padding(.top, 8)
                .padding(.bottom, 120)
        }
        .scrollIndicators(.hidden)
    }

    private var footerBar: some View {
        VStack(spacing: 14) {
            // Minimalist step progress dots
            HStack(spacing: 8) {
                ForEach(0..<Self.totalSteps, id: \.self) { i in
                    Capsule()
                        .fill(i == step ? BeanTheme.accent : BeanTheme.hairline)
                        .frame(width: i == step ? 22 : 7, height: 7)
                        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: step)
                }
            }

            if step < Self.totalSteps - 1 {
                Button {
                    hapticStep += 1
                    withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) { step += 1 }
                } label: {
                    Text(step == 0 ? "Get started" : "Continue")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.glassProminent)
                .tint(BeanTheme.accent)

                if step == 0, !Flavor.isDemo {
                    Button {
                        DemoSessionHost.shared.setDemoMode(true)
                        dismiss()
                    } label: {
                        Text("Explore with sample data")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(BeanTheme.accent)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 2)
                }
            } else {
                Button {
                    hapticStep += 1
                    finish(connectNow: true)
                } label: {
                    Text("Begin capturing your day")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.glassProminent)
                .tint(BeanTheme.accent)
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 12)
        .padding(.bottom, 14)
        .background(
            LinearGradient(
                colors: [BeanTheme.canvas.opacity(0), BeanTheme.canvas.opacity(0.92), BeanTheme.canvas],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        )
    }

    // MARK: - Step 0: Pure Promise

    private var welcomePage: some View {
        VStack(spacing: 26) {
            BeanPhysicalStage(stage: .hero)
                .frame(maxWidth: .infinity)
                .padding(.top, 20)

            VStack(spacing: 12) {
                Text("OPENBEAN")
                    .font(BeanTheme.sectionKicker)
                    .tracking(2.4)
                    .foregroundStyle(BeanTheme.accent)

                Text("Your quiet second memory.")
                    .font(.system(size: 32, weight: .bold))
                    .tracking(-0.4)
                    .foregroundStyle(BeanTheme.ink)
                    .multilineTextAlignment(.center)

                Text("Clip on your recorder and live your day. Press once when something matters — drop it back in the case and your diary, moments, and to-dos write themselves.")
                    .font(.body)
                    .foregroundStyle(BeanTheme.inkSecondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(4)
                    .padding(.horizontal, 6)
            }
            .frame(maxWidth: .infinity)

            // Quiet trust strip
            HStack(spacing: 18) {
                trustPill(icon: "lock.shield", text: "Private by default")
                trustPill(icon: "moon.stars", text: "Works in pocket")
            }
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity)
    }

    private func trustPill(icon: String, text: LocalizedStringKey) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.caption).foregroundStyle(BeanTheme.inkSecondary)
            Text(text).font(.caption.weight(.medium)).foregroundStyle(BeanTheme.inkSecondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(BeanTheme.well, in: Capsule())
    }

    // MARK: - Step 1: Interactive 3-Gesture Physical Story

    private var gesturesPage: some View {
        VStack(alignment: .leading, spacing: 20) {
            BeanPhysicalStage(stage: stageForCurrentStep)
                .frame(maxWidth: .infinity)

            VStack(alignment: .leading, spacing: 6) {
                Text("Three effortless gestures")
                    .font(.system(.title, weight: .bold))
                    .foregroundStyle(BeanTheme.ink)
                Text("Tap each step to see how your recorder works with OpenBean — no phone needed.")
                    .font(.subheadline)
                    .foregroundStyle(BeanTheme.inkSecondary)
            }

            VStack(spacing: 10) {
                gestureCard(
                    index: 0,
                    kicker: "STEP 1",
                    title: "Take it out & clip it on",
                    detail: "Lift the bean from its case. OpenBean stays quietly connected in the background all day.",
                    tint: BeanTheme.sage
                )
                gestureCard(
                    index: 1,
                    kicker: "STEP 2",
                    title: "Press once to record",
                    detail: "Capture a meeting, idea, or conversation with one press. Double-tap the top to mark a key moment.",
                    tint: BeanTheme.signal
                )
                gestureCard(
                    index: 2,
                    kicker: "STEP 3",
                    title: "Drop it back in the case",
                    detail: "As soon as it rests in the case, recordings sync to iPhone, upload or transcribe, and turn into today's diary.",
                    tint: BeanTheme.slate
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func gestureCard(index: Int, kicker: String, title: LocalizedStringKey, detail: LocalizedStringKey, tint: Color) -> some View {
        let selected = activeGesture == index
        return Button {
            hapticStep += 1
            withAnimation(.spring(response: 0.45, dampingFraction: 0.8)) {
                activeGesture = index
            }
        } label: {
            HStack(alignment: .top, spacing: 14) {
                Circle()
                    .fill(selected ? tint : BeanTheme.well)
                    .frame(width: 10, height: 10)
                    .padding(.top, 6)
                VStack(alignment: .leading, spacing: 3) {
                    Text(kicker)
                        .font(.caption2.weight(.semibold))
                        .tracking(0.8)
                        .foregroundStyle(selected ? tint : BeanTheme.inkTertiary)
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(BeanTheme.ink)
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(BeanTheme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(selected ? BeanTheme.surface : BeanTheme.well.opacity(0.55))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(selected ? tint.opacity(0.45) : Color.clear, lineWidth: 1.2)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Step 2: Connect Bean

    private var connectPage: some View {
        let device = model.device
        return VStack(spacing: 22) {
            BeanPhysicalStage(stage: device.isReady ? .wear : .hero)
                .frame(maxWidth: .infinity)

            VStack(spacing: 8) {
                Text(device.isReady ? "Your bean is connected" : "Pair your recorder")
                    .font(.system(.title, weight: .bold))
                    .foregroundStyle(BeanTheme.ink)
                Text("Take your bean out of its charging case and hold it near this iPhone. OpenBean connects directly over Bluetooth.")
                    .font(.subheadline)
                    .foregroundStyle(BeanTheme.inkSecondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
            }

            EditorialCard(tint: device.isReady ? BeanTheme.sage : nil, padding: 18) {
                VStack(spacing: 14) {
                    HStack(spacing: 12) {
                        BeanHardwareGlyph(mode: device.isReady ? .wearing : (device.state == .searching ? .searching : .disconnected), size: 36)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(device.deviceName).font(.headline).foregroundStyle(BeanTheme.ink)
                            Text(connectStatusText).font(.subheadline).foregroundStyle(BeanTheme.inkSecondary)
                        }
                        Spacer()
                        if device.isReady {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.title2)
                                .foregroundStyle(BeanTheme.sage)
                        } else if device.state == .searching || device.state == .connecting {
                            ProgressView()
                        }
                    }

                    if let info = device.info {
                        Divider()
                        HStack(spacing: 16) {
                            Label("\(device.battery ?? info.micBattery ?? 0)%", systemImage: "battery.75percent")
                            if let cb = device.caseBattery ?? info.caseBattery {
                                Label("Case \(cb)%", systemImage: "case")
                            }
                            if !info.firmware.isEmpty {
                                Label("FW \(info.firmware)", systemImage: "cpu")
                            }
                        }
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(BeanTheme.inkSecondary)
                    }

                    if !device.isReady {
                        Button {
                            hapticStep += 1
                            model.connect()
                        } label: {
                            Label("Find my recorder", systemImage: "dot.radiowaves.left.and.right")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                        }
                        .buttonStyle(.glass)
                    }
                }
            }

            Text("Don't have it on you right now? Tap Continue — you can connect anytime from the top of Today.")
                .font(.caption)
                .foregroundStyle(BeanTheme.inkTertiary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }

    private var connectStatusText: String {
        switch model.device.state {
        case .idle: return String(localized: "Tap below to find it over Bluetooth")
        case .searching: return String(localized: "Searching nearby…")
        case .connecting: return String(localized: "Connecting…")
        case .ready: return String(localized: "Connected and ready")
        case let .failed(why): return why
        }
    }

    // MARK: - Step 3: Processing & Upload (Plain Language)

    private var processingPage: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Where should your audio go?")
                    .font(.system(.title, weight: .bold))
                    .foregroundStyle(BeanTheme.ink)
                Text("Once your bean syncs in its case, OpenBean turns voice into readable notes and a daily diary. You can change this anytime.")
                    .font(.subheadline)
                    .foregroundStyle(BeanTheme.inkSecondary)
                    .lineSpacing(3)
            }
            .padding(.top, 12)

            VStack(spacing: 12) {
                choiceCard(
                    selected: engine == .onDevice,
                    icon: "iphone",
                    badge: String(localized: "Recommended"),
                    title: "Keep everything on this iPhone",
                    detail: "Transcribes privately offline with SenseVoice. Audio never leaves your phone."
                ) {
                    hapticStep += 1
                    engine = .onDevice
                }

                choiceCard(
                    selected: engine == .cloudAPI,
                    icon: "cloud",
                    badge: nil,
                    title: "Transcribe via Cloud API",
                    detail: "Automatically uploads audio to OpenAI Whisper, Groq, SiliconFlow, or your own endpoint."
                ) {
                    hapticStep += 1
                    engine = .cloudAPI
                }
            }

            EditorialCard(padding: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    Toggle(isOn: $enableWebhook) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Also upload audio to my server").font(.subheadline.weight(.semibold)).foregroundStyle(BeanTheme.ink)
                            Text("Automatically send each synced recording + metadata to your own webhook.")
                                .font(.caption).foregroundStyle(BeanTheme.inkSecondary)
                        }
                    }
                    .tint(BeanTheme.accent)

                    if enableWebhook {
                        TextField("https://my-server.example.com/openbean/upload", text: $webhookEndpoint)
                            .textContentType(.URL)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(11)
                            .background(BeanTheme.well, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }

                    Divider()

                    Toggle(isOn: $deleteFromRecorder) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Auto-clear bean after sync").font(.subheadline.weight(.semibold)).foregroundStyle(BeanTheme.ink)
                            Text("Frees storage on the recorder once safely synced and processed.")
                                .font(.caption).foregroundStyle(BeanTheme.inkSecondary)
                        }
                    }
                    .tint(BeanTheme.accent)
                }
            }

            Label("Keep Bluetooth on and leave OpenBean open in the app switcher so iOS can wake it whenever the bean returns to its case.",
                  systemImage: "bell.badge")
                .font(.caption)
                .foregroundStyle(BeanTheme.inkSecondary)
                .padding(.horizontal, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func choiceCard(selected: Bool, icon: String, badge: String?, title: LocalizedStringKey,
                            detail: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: icon)
                    .font(.title3)
                    .foregroundStyle(selected ? BeanTheme.accent : BeanTheme.inkSecondary)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(title).font(.headline).foregroundStyle(BeanTheme.ink)
                        if let badge {
                            Text(badge)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(BeanTheme.accent)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(BeanTheme.accent.opacity(0.12), in: Capsule())
                        }
                    }
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(BeanTheme.inkSecondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 4)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(selected ? BeanTheme.accent : BeanTheme.hairline)
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(selected ? BeanTheme.surface : BeanTheme.well.opacity(0.55))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(selected ? BeanTheme.accent : BeanTheme.hairline, lineWidth: selected ? 1.5 : 0.75)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Finish

    private func finish(connectNow: Bool) {
        let s = model.settings
        s.heartMode = true
        s.heartIntroSeen = true
        s.autoSync = true
        s.autoTranscribe = true
        s.heartDeleteFromRecorder = deleteFromRecorder
        s.heartAudioRetention = retention
        s.transcriptionEngine = engine
        s.webhookUploadEnabled = enableWebhook && !webhookEndpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if enableWebhook {
            s.webhookEndpoint = webhookEndpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        s.onboardingDone = true
        Flavor.defaults.set(true, forKey: MobileModel.firstSyncAskedKey)
        Log.write("24/7 引导完成（转写=\(engine.rawValue)，自定义上传=\(s.webhookUploadEnabled)，删设备=\(deleteFromRecorder)，保留=\(retention.rawValue)）")
        Notifier.requestPermission()
        if connectNow {
            model.connect()
        } else if engine == .onDevice {
            model.downloadSpeechModelIfNeeded()
        }
        dismiss()
    }
}
