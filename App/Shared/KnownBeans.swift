// SPDX-License-Identifier: Apache-2.0

import Foundation
import OpenBeanKit

/// Persistent profile for a paired wearable recorder ("Bean") keyed by hardware serial number.
struct KnownBean: Codable, Identifiable, Equatable, Hashable, Sendable {
    var serial: String
    var id: String { serial }
    var peripheralID: String?
    var bleMac: String? = nil
    var customName: String?
    var colorRaw: UInt8?
    var totalKB: UInt32?
    var firmware: String?
    var lastSeen: Date

    var shortSerial: String {
        String(serial.suffix(4)).uppercased()
    }

    var capacityLabel: String? {
        totalKB.flatMap(DeviceInfo.capacityLabel(totalKB:))
    }

    var finishLabel: String? {
        switch colorRaw.map(DeviceColor.init(raw:)) {
        case .white: return String(localized: "Pearl White")
        case .black: return String(localized: "Obsidian Black")
        default: return nil
        }
    }

    var color: DeviceColor? {
        colorRaw.map(DeviceColor.init(raw:))
    }

    var displayName: String {
        if let custom = customName?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            return custom
        }
        let parts = [capacityLabel, finishLabel].compactMap { $0 }
        if !parts.isEmpty {
            return parts.joined(separator: " · ")
        }
        return String(localized: "Bean #\(shortSerial)")
    }

    var compactBadge: String {
        if let custom = customName?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            return custom
        }
        return capacityLabel ?? "#\(shortSerial)"
    }
}

/// A live BLE advertisement discovered while scanning for nearby beans.
struct NearbyBean: Identifiable, Equatable {
    let id: UUID
    let advertisedName: String
    let rssi: Int
    let color: DeviceColor?
    let mac: String?
    let bound: Bool?
    let known: KnownBean?
}
