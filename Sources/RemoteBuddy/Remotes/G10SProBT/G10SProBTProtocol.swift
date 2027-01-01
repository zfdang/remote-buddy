import Foundation

/// Protocol, identity, and HID report definitions for the G10S Pro BT (`G10_REMOTE`,
/// ATVV v1.0 + multi-report BLE HID air-mouse remote sharing VID/PID 620A:0407 with T1-Remote).
enum G10SProBTProtocol {
    static let vendorID: UInt16 = 0x620A
    static let productID: UInt16 = 0x0407
    static let voiceHoldUsage: UInt16 = 0x00AA
    static let voiceSearchConsumerUsage: UInt16 = 0x0221
    static let systemPowerDownUsage: UInt16 = 0x0081

    static let keyboardReportID: UInt32 = 1
    static let consumerReportID: UInt32 = 2
    static let systemControlReportID: UInt32 = 3
    static let mouseReportID: UInt32 = 4
    static let vendorReportID: UInt32 = 0x5A

    private static let mappedKeyboardUsages: [UInt8: UInt16] = [
        0x28: RemoteButton.ok.hidUsage,
        0x4F: RemoteButton.right.hidUsage,
        0x50: RemoteButton.left.hidUsage,
        0x51: RemoteButton.down.hidUsage,
        0x52: RemoteButton.up.hidUsage,
        0x65: RemoteButton.menu.hidUsage,
        0x4B: RemoteButton.pageUp.hidUsage,
        0x4E: RemoteButton.pageDown.hidUsage,
        0x2A: RemoteButton.delete.hidUsage,
    ]

    // BLE broadcast names vary across batches (e.g. G10, G10_REMOTE, G10S Pro BT).
    // Accept any name containing "g10" except Google TV G10 reference remote names.
    static func isCandidateName(_ name: String?) -> Bool {
        guard !GoogleTVG10Protocol.isCandidateName(name),
              let normalized = name?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .lowercased(),
              !normalized.isEmpty
        else { return false }
        return normalized.contains("g10")
    }

    struct MouseReport: Equatable, Sendable {
        let buttons: UInt8
        let deltaX: Int8
        let deltaY: Int8
        let wheel: Int8

        var leftButtonPressed: Bool { (buttons & 0x01) != 0 }
    }

    static func decodeMouseReport(reportID: UInt32, data: Data) -> MouseReport? {
        guard reportID == mouseReportID,
              let payload = stripLeadingReportID(UInt8(mouseReportID), expectedLength: 4, data: data),
              payload.count >= 4
        else { return nil }
        return MouseReport(
            buttons: payload[0],
            deltaX: Int8(bitPattern: payload[1]),
            deltaY: Int8(bitPattern: payload[2]),
            wheel: Int8(bitPattern: payload[3])
        )
    }

    enum HIDReportResult: Equatable {
        case usages(Set<UInt16>, voiceHoldPressed: Bool, voiceSearchPressed: Bool?)
        case ignore(voiceSearchPressed: Bool?)
        case invalid
    }

    static func decodeHIDReportForMonitor(reportID: UInt32, data: Data) -> HIDReportResult {
        switch reportID {
        case keyboardReportID:
            guard let payload = stripLeadingReportID(UInt8(keyboardReportID), expectedLength: 8, data: data),
                  payload.count >= 8
            else {
                return .invalid
            }
            var usages: Set<UInt16> = []
            var voiceHoldPressed = false
            for byte in payload[2..<8] where byte != 0 {
                if byte == UInt8(voiceHoldUsage) {
                    voiceHoldPressed = true
                } else if let mappedUsage = mappedKeyboardUsages[byte] {
                    usages.insert(mappedUsage)
                }
            }
            return .usages(usages, voiceHoldPressed: voiceHoldPressed, voiceSearchPressed: nil)

        case consumerReportID:
            guard let payload = stripLeadingReportID(UInt8(consumerReportID), expectedLength: 2, data: data),
                  payload.count >= 2
            else {
                return .invalid
            }
            let usage = UInt16(payload[0]) | (UInt16(payload[1]) << 8)
            switch usage {
            case 0x0000:
                return .usages([], voiceHoldPressed: false, voiceSearchPressed: false)
            case 0x0224:
                return .usages([RemoteButton.back.hidUsage], voiceHoldPressed: false, voiceSearchPressed: false)
            case 0x0223:
                return .usages([RemoteButton.home.hidUsage], voiceHoldPressed: false, voiceSearchPressed: false)
            case 0x00E2:
                return .usages([RemoteButton.mute.hidUsage], voiceHoldPressed: false, voiceSearchPressed: false)
            case 0x00E9:
                return .usages([RemoteButton.volumeUp.hidUsage], voiceHoldPressed: false, voiceSearchPressed: false)
            case 0x00EA:
                return .usages([RemoteButton.volumeDown.hidUsage], voiceHoldPressed: false, voiceSearchPressed: false)
            case 0x00CD:
                return .usages([RemoteButton.playPause.hidUsage], voiceHoldPressed: false, voiceSearchPressed: false)
            case voiceSearchConsumerUsage:
                // Voice search replaces any previously held Report 2 Consumer usage even
                // without an intervening zero report; other report groups remain untouched.
                return .usages([], voiceHoldPressed: false, voiceSearchPressed: true)
            default:
                return .ignore(voiceSearchPressed: false)
            }

        case systemControlReportID:
            guard let payload = stripLeadingReportID(UInt8(systemControlReportID), expectedLength: 1, data: data),
                  payload.count >= 1
            else {
                return .invalid
            }
            let usages: Set<UInt16> = (payload[0] & 0x01) != 0 ? [RemoteButton.power.hidUsage] : []
            return .usages(usages, voiceHoldPressed: false, voiceSearchPressed: nil)

        case mouseReportID, vendorReportID:
            return .ignore(voiceSearchPressed: nil)

        default:
            return .invalid
        }
    }

    static func usages(reportID: UInt32, data: Data) -> Set<UInt16>? {
        switch decodeHIDReportForMonitor(reportID: reportID, data: data) {
        case let .usages(usages, _, _):
            return usages
        case .ignore, .invalid:
            return nil
        }
    }

    private static func stripLeadingReportID(
        _ expectedID: UInt8,
        expectedLength: Int,
        data: Data
    ) -> [UInt8]? {
        if data.count == expectedLength + 1, data.first == expectedID {
            return Array(data.dropFirst())
        }
        if data.count == expectedLength {
            return Array(data)
        }
        return nil
    }
}

/// Validates that a connected G10S Pro BT peripheral completed both ATVV audio capability
/// negotiation (16 kHz IMA-ADPCM) and compatible PnP identity admission.
struct G10SProBTReadiness {
    private var capabilitiesAccepted = false
    private var matchedIdentity = false

    var identityConfirmed: Bool { matchedIdentity }

    mutating func acceptCapabilities(_ capabilities: ATVVCapabilities) -> Bool {
        guard capabilities.codecs & 0x02 != 0 else { return false }
        capabilitiesAccepted = true
        return true
    }

    mutating func acceptIdentity(
        _ identity: RemoteHIDIdentity,
        allowCustomIdentity: Bool = false
    ) -> Bool {
        let accepted = identity == .g10sProBT ||
            (allowCustomIdentity &&
                identity.vendorID != 0 &&
                !Self.foreignVendorIDs.contains(identity.vendorID))
        guard accepted else { return false }
        matchedIdentity = true
        return true
    }

    static func shouldAllowCustomIdentity(
        isTargetedPeripheral: Bool,
        savedModelIsG10SProBT: Bool,
        savedCustomIdentity: RemoteHIDIdentity?,
        reportedIdentity: RemoteHIDIdentity
    ) -> Bool {
        guard isTargetedPeripheral, savedModelIsG10SProBT else { return false }
        return savedCustomIdentity == nil || savedCustomIdentity == reportedIdentity
    }

    private static let foreignVendorIDs: Set<UInt16> = [
        RemoteHIDIdentity.xiaomi.vendorID,
        RemoteHIDIdentity.chromecast.vendorID,
        0x05AC,
        0x004C,
    ]

    var isReady: Bool { capabilitiesAccepted && matchedIdentity }
}
