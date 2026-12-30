// SPDX-License-Identifier: Apache-2.0

import OpenBeanKit
import SwiftUI

/// iOS multi-bean manager: lists known paired beans (with capacity/finish & rename)
/// and scans nearby BLE advertisers so the user can switch explicitly without hijacking.
struct BeanSwitcherSheet: View {
    let model: MobileModel
    @Environment(\.dismiss) private var dismiss
    @State private var renaming: KnownBean?
    @State private var renameDraft = ""

    private var device: DeviceController { model.device }

    var body: some View {
        NavigationStack {
            Form {
                if !device.knownBeans.isEmpty {
                    Section("My beans") {
                        ForEach(device.knownBeans) { bean in
                            let isActive = bean.serial == device.activeSerial
                            HStack(spacing: 12) {
                                Button {
                                    device.switchToKnownBean(bean)
                                    dismiss()
                                } label: {
                                    HStack(spacing: 12) {
                                        BeanHardwareGlyph(
                                            mode: isActive && device.isReady ? .wearing : .disconnected,
                                            size: 32,
                                            finish: BeanFinish(color: bean.color)
                                        )
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(bean.displayName)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(BeanTheme.ink)
                                            Text(subtitle(for: bean))
                                                .font(.caption.monospacedDigit())
                                                .foregroundStyle(BeanTheme.inkSecondary)
                                        }
                                        Spacer()
                                        if isActive {
                                            Image(systemName: device.isReady ? "checkmark.circle.fill" : "circle.dotted")
                                                .foregroundStyle(device.isReady ? BeanTheme.accent : BeanTheme.inkTertiary)
                                        }
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                Button {
                                    renameDraft = bean.customName ?? ""
                                    renaming = bean
                                } label: {
                                    Image(systemName: "pencil")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(BeanTheme.inkSecondary)
                                        .frame(width: 28, height: 28)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Rename bean")
                            }
                        }
                    }
                }

                Section {
                    if device.scanningNearby {
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text("Scanning nearby…")
                                .font(.subheadline)
                                .foregroundStyle(BeanTheme.inkSecondary)
                        }
                    } else if device.nearbyBeans.isEmpty {
                        Text("No nearby beans found. Take a bean out of its case or press the case button.")
                            .font(.footnote)
                            .foregroundStyle(BeanTheme.inkSecondary)
                    } else {
                        ForEach(device.nearbyBeans) { nb in
                            let isCurrent = nb.id == device.activePeripheralID
                            Button {
                                device.switchToBean(peripheralID: nb.id)
                                dismiss()
                            } label: {
                                HStack(spacing: 12) {
                                    BeanHardwareGlyph(
                                        mode: isCurrent && device.isReady ? .wearing : .disconnected,
                                        size: 30,
                                        finish: BeanFinish(color: nb.color)
                                    )
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(nb.known?.displayName ?? nb.advertisedName)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(BeanTheme.ink)
                                        Text("\(nb.rssi) dBm" + (nb.known.map { " · #\($0.shortSerial)" } ?? ""))
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(BeanTheme.inkSecondary)
                                    }
                                    Spacer()
                                    if isCurrent && device.isReady {
                                        Text("Connected")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(BeanTheme.accent)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Button {
                        Task { await device.scanNearbyBeans() }
                    } label: {
                        Label("Scan nearby", systemImage: "dot.radiowaves.left.and.right")
                    }
                    .disabled(device.scanningNearby)
                } header: {
                    Text("Nearby beans")
                }
            }
            .scrollContentBackground(.hidden)
            .background(BeanTheme.canvas.ignoresSafeArea())
            .tint(BeanTheme.accent)
            .navigationTitle("Switch bean")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .alert("Rename bean", isPresented: Binding(
                get: { renaming != nil },
                set: { if !$0 { renaming = nil } }
            )) {
                TextField(renaming?.capacityLabel ?? String(localized: "Bean"), text: $renameDraft)
                Button("Cancel", role: .cancel) { renaming = nil }
                Button("Save") {
                    if let b = renaming {
                        device.renameBean(serial: b.serial, to: renameDraft)
                    }
                    renaming = nil
                }
            }
            .task {
                await device.scanNearbyBeans()
            }
        }
        .presentationDragIndicator(.visible)
    }

    private func subtitle(for bean: KnownBean) -> String {
        var parts = ["#\(bean.shortSerial)"]
        if let cap = bean.capacityLabel { parts.append(cap) }
        if let fw = bean.firmware, !fw.isEmpty { parts.append("FW \(fw)") }
        return parts.joined(separator: " · ")
    }
}
