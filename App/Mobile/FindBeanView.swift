// SPDX-License-Identifier: Apache-2.0

import OpenBeanKit
import OpenBeanLibrary
import SwiftUI

/// Concentric RSSI proximity radar for locating the Bean nearby (`CBPeripheral.readRSSI()` + `10/A2` Find My Mode).
struct FindBeanView: View {
    let model: MobileModel
    @Environment(\.dismiss) private var dismiss

    @State private var rssi: Int?
    @State private var smoothedStrength: Double = 0
    @State private var findMyMode = false
    @State private var togglingFindMy = false
    @State private var findMyFeedback: String?
    @State private var pulse = false
    @State private var hapticCount = 0
    @State private var demoStep = 0

    private var device: DeviceController { model.device }
    private var band: ProximityBand { ProximityBand(rssi: rssi) }
    private var finish: BeanFinish { BeanFinish(color: device.info?.deviceColor) }

    private var radarTint: Color {
        switch band {
        case .withinArm: return BeanTheme.sage
        case .nearby: return BeanTheme.accent
        case .acrossRoom: return BeanTheme.ochre
        case .distant, .unknown: return BeanTheme.slate
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    radarStage
                    statusCopy
                    controlsCard
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
            .background(BeanTheme.canvas.ignoresSafeArea())
            .navigationTitle("Find my bean")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sensoryFeedback(.impact(weight: .light), trigger: hapticCount)
            .task { await pollRSSILoop() }
            .onAppear {
                withAnimation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true)) {
                    pulse = true
                }
            }
        }
    }

    private var radarStage: some View {
        ZStack {
            ForEach(0..<4, id: \.self) { i in
                let base: CGFloat = 96 + CGFloat(i) * 50
                let ringAlpha = max(0.06, (0.28 - Double(i) * 0.06) * max(0.35, smoothedStrength))
                Circle()
                    .strokeBorder(radarTint.opacity(pulse ? ringAlpha : ringAlpha * 0.55), lineWidth: i == 0 ? 1.8 : 1.2)
                    .frame(width: base, height: base)
                    .scaleEffect(pulse ? 1.04 : 0.96)
            }

            Circle()
                .fill(
                    RadialGradient(
                        colors: [radarTint.opacity(0.24 * max(0.25, smoothedStrength)), radarTint.opacity(0)],
                        center: .center,
                        startRadius: 12,
                        endRadius: 130
                    )
                )
                .frame(width: 260, height: 260)

            BeanHardwareGlyph(
                mode: device.isReady || Flavor.isDemo ? .wearing : .searching,
                size: 74,
                finish: finish
            )
            .scaleEffect(0.95 + smoothedStrength * 0.12)
            .animation(.spring(response: 0.45, dampingFraction: 0.78), value: smoothedStrength)
        }
        .frame(height: 270)
    }

    private var statusCopy: some View {
        VStack(spacing: 6) {
            Text(headlineText)
                .beanPageTitle()
                .foregroundStyle(BeanTheme.ink)
                .multilineTextAlignment(.center)

            Text(detailText)
                .beanSecondaryStyle()
                .foregroundStyle(BeanTheme.inkSecondary)
                .multilineTextAlignment(.center)

            HStack(spacing: 12) {
                if let rssi {
                    Text(verbatim: "\(rssi) dBm")
                        .font(BeanTheme.meta)
                        .foregroundStyle(radarTint)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(radarTint.opacity(0.12), in: Capsule())
                }
                if let seen = device.lastSeenAt {
                    Text("Last seen \(seen.formatted(date: .omitted, time: .shortened))")
                        .font(BeanTheme.meta)
                        .foregroundStyle(BeanTheme.inkTertiary)
                }
            }
            .padding(.top, 4)
        }
        .padding(.horizontal, 12)
    }

    private var controlsCard: some View {
        EditorialCard(padding: 0) {
            VStack(spacing: 0) {
                Toggle(isOn: Binding(
                    get: { findMyMode },
                    set: { next in Task { await setFindMy(next) } }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Find My mode")
                            .font(BeanTheme.secondaryBody.weight(.semibold))
                            .foregroundStyle(BeanTheme.ink)
                        Text("Keeps the bean broadcasting in low-power locate mode.")
                            .font(BeanTheme.meta)
                            .foregroundStyle(BeanTheme.inkSecondary)
                    }
                }
                .tint(BeanTheme.accent)
                .disabled(togglingFindMy || (!device.isReady && !Flavor.isDemo))
                .padding(.horizontal, 16)
                .padding(.vertical, 14)

                if let msg = findMyFeedback {
                    Divider().padding(.leading, 16)
                    Text(msg)
                        .font(BeanTheme.meta)
                        .foregroundStyle(BeanTheme.inkSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                }
            }
        }
    }

    private var headlineText: String {
        if !device.isReady && !Flavor.isDemo { return String(localized: "Out of range") }
        switch band {
        case .withinArm: return String(localized: "Right next to you")
        case .nearby: return String(localized: "Getting closer")
        case .acrossRoom: return String(localized: "In the same room")
        case .distant: return String(localized: "Weak signal nearby")
        case .unknown: return String(localized: "Listening for signal…")
        }
    }

    private var detailText: String {
        if !device.isReady && !Flavor.isDemo {
            return String(localized: "Walk around slowly — Bluetooth reconnects automatically as soon as you're near.")
        }
        switch band {
        case .withinArm: return String(localized: "Check your collar, pocket, or desk within arm's reach.")
        case .nearby: return String(localized: "Signal is strong. Look around your immediate area.")
        case .acrossRoom: return String(localized: "Move slowly to see if the ring strengthens.")
        case .distant: return String(localized: "Likely behind a wall or in another bag.")
        case .unknown: return String(localized: "Hold still for a moment while we measure signal strength.")
        }
    }

    private func pollRSSILoop() async {
        while !Task.isCancelled {
            let next: Int?
            if Flavor.isDemo {
                let samples = [-76, -71, -66, -61, -56, -51, -48]
                next = samples[demoStep % samples.count]
                demoStep += 1
            } else {
                next = await device.link.readRSSI()
            }
            if let next {
                let previous = ProximityBand(rssi: rssi)
                rssi = next
                smoothedStrength = ProximityBand.strength(rssi: next)
                if ProximityBand(rssi: next) != previous, previous != .unknown {
                    hapticCount += 1
                }
            }
            try? await Task.sleep(for: .milliseconds(1200))
        }
    }

    private func setFindMy(_ enabled: Bool) async {
        togglingFindMy = true
        defer { togglingFindMy = false }
        if Flavor.isDemo {
            findMyMode = enabled
            findMyFeedback = enabled
                ? String(localized: "Find My beacon enabled on your bean.")
                : String(localized: "Find My beacon turned off.")
            return
        }
        guard let session = device.session else {
            findMyFeedback = String(localized: "Connect to your bean first.")
            return
        }
        do {
            let ok = try await session.setFindMy(enabled)
            if ok {
                findMyMode = enabled
                findMyFeedback = enabled
                    ? String(localized: "Find My beacon enabled on your bean.")
                    : String(localized: "Find My beacon turned off.")
            } else {
                findMyFeedback = String(localized: "Your firmware didn't confirm this command.")
            }
        } catch {
            findMyFeedback = String(localized: "Couldn't update Find My mode: \(error.localizedDescription)")
        }
    }
}
