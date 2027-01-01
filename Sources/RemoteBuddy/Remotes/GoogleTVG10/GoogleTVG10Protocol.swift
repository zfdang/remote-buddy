import Foundation

/// Protocol, identity, and HID report definitions for the Google TV G10 Reference Remote
/// (Ohsung Electronics / TW Electronics reference design, BLE advertised name `B21`,
/// VID/PID `0957:0006`, firmware `1836_HRM2302_230728X`, ATVV v1.0 with 8 kHz IMA-ADPCM
/// and 20-byte raw ADPCM frames).
enum GoogleTVG10Protocol {
    static let vendorID: UInt16 = 0x0957
    static let productID: UInt16 = 0x0006

    static let consumerReportID: UInt32 = 1
    static let keyboardReportID: UInt32 = 2
    static let mouseReportID: UInt32 = 3
    static let vendorReportID: UInt32 = 4

    /// Firmware `1836_HRM2302_230728X` sends Volume+ (`0x0080`) and Volume- (`0x0081`) as
    /// 3-byte Consumer payloads on Report ID 2 (whose 159-byte descriptor declares 6-byte
    /// Keyboard reports), causing macOS `BTLEServer` to drop them before IOHID.
    static let bluetoothLogVolumeUpPayload = Data([0x80, 0x00, 0x00])
    static let bluetoothLogVolumeDownPayload = Data([0x81, 0x00, 0x00])
    static let bluetoothLogVolumeReleasePayload = Data([0x00, 0x00, 0x00])

    private static let consumerButtonUsages: [UInt16: UInt16] = [
        0x0030: RemoteButton.power.hidUsage,
        0x01BB: RemoteButton.input.hidUsage,
        0x022A: RemoteButton.bookmark.hidUsage,
        0x0096: RemoteButton.settings.hidUsage,
        0x0041: RemoteButton.ok.hidUsage,
        0x0042: RemoteButton.up.hidUsage,
        0x0043: RemoteButton.down.hidUsage,
        0x0044: RemoteButton.left.hidUsage,
        0x0045: RemoteButton.right.hidUsage,
        0x0224: RemoteButton.back.hidUsage,
        0x0223: RemoteButton.home.hidUsage,
        0x008D: RemoteButton.tv.hidUsage,
        0x0080: RemoteButton.volumeUp.hidUsage,
        0x00E9: RemoteButton.volumeUp.hidUsage,
        0x0081: RemoteButton.volumeDown.hidUsage,
        0x00EA: RemoteButton.volumeDown.hidUsage,
        0x00E2: RemoteButton.mute.hidUsage,
        0x009C: RemoteButton.channelUp.hidUsage,
        0x009D: RemoteButton.channelDown.hidUsage,
        0x0077: RemoteButton.youtube.hidUsage,
        0x0078: RemoteButton.netflix.hidUsage,
        0x0079: RemoteButton.primeVideo.hidUsage,
        0x007A: RemoteButton.googlePlay.hidUsage,
    ]

    // Keep strictly disjoint from G10S Pro BT (`G10_REMOTE` / `G10S Pro BT`).
    private static let candidateNames: Set<String> = [
        "b21",
        "google tv g10",
        "google g10",
        "google g10 remote",
        "google tv g10 remote",
        "onn voice remote",
        "onn google tv",
        "onn 4k remote",
        "onn remote",
    ]

    static func isCandidateName(_ name: String?) -> Bool {
        guard let normalized = name?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .lowercased()
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " "),
              !normalized.isEmpty
        else { return false }
        let collapsed = normalized.split(separator: " ").joined(separator: " ")
        return candidateNames.contains(collapsed)
    }

    static func isValidBluetoothLogVolumeReport(_ report: BTLEServerReportLog.Report) -> Bool {
        guard report.reportID == keyboardReportID else { return false }
        return report.data == bluetoothLogVolumeUpPayload ||
            report.data == bluetoothLogVolumeDownPayload ||
            report.data == bluetoothLogVolumeReleasePayload
    }

    static func decodeBluetoothLogVolumeReport(reportID: UInt32, data: Data) -> Set<UInt16>? {
        guard reportID == keyboardReportID else { return nil }
        if data == bluetoothLogVolumeUpPayload {
            return [RemoteButton.volumeUp.hidUsage]
        }
        if data == bluetoothLogVolumeDownPayload {
            return [RemoteButton.volumeDown.hidUsage]
        }
        if data == bluetoothLogVolumeReleasePayload {
            return []
        }
        return nil
    }

    enum HIDReportResult: Equatable {
        case usages(Set<UInt16>)
        case ignore
        case invalid
    }

    static func decodeHIDReportForMonitor(
        reportID: UInt32,
        data: Data,
        origin: HIDReportOrigin = .iohid
    ) -> HIDReportResult {
        if origin == .btleServerLog {
            // Only recover the dropped 3-byte Report ID 2 volume payloads from BTLEServer logs;
            // Report ID 1 already arrives natively via IOHID and must never double-fire.
            if let usages = decodeBluetoothLogVolumeReport(reportID: reportID, data: data) {
                return .usages(usages)
            }
            return .ignore
        }

        switch reportID {
        case consumerReportID:
            // Descriptor defines Report 1 as 16-bit Consumer Usage + 8-bit button field (3 bytes payload,
            // optionally prefixed with the 0x01 report ID).
            guard let payload = stripLeadingReportID(UInt8(consumerReportID), expectedLength: 3, data: data),
                  payload.count >= 2
            else {
                return .invalid
            }
            let usage = UInt16(payload[0]) | (UInt16(payload[1]) << 8)
            if usage == 0x0000 {
                return .usages([])
            }
            if let mappedUsage = consumerButtonUsages[usage] {
                return .usages([mappedUsage])
            }
            return .ignore

        case keyboardReportID, mouseReportID, vendorReportID:
            return .ignore

        default:
            return .invalid
        }
    }

    static func usages(
        reportID: UInt32,
        data: Data,
        origin: HIDReportOrigin = .iohid
    ) -> Set<UInt16>? {
        switch decodeHIDReportForMonitor(reportID: reportID, data: data, origin: origin) {
        case let .usages(usages):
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
        // Accept compact 2-byte Consumer payloads without the trailing 8-bit pad/button byte.
        if expectedLength == 3, data.count == 2 {
            return Array(data)
        }
        return nil
    }
}

/// Validates that a connected Google TV G10 Reference Remote completed both ATVV v1.0
/// capability negotiation (8/16 kHz IMA-ADPCM with supported frame size) and PnP identity admission.
struct GoogleTVG10Readiness {
    private var capabilitiesAccepted = false
    private var matchedIdentity = false

    var identityConfirmed: Bool { matchedIdentity }

    mutating func acceptCapabilities(_ capabilities: ATVVCapabilities) -> Bool {
        guard capabilities.version >= 0x0100,
              capabilities.codecs & 0x03 != 0,
              ATVVProtocol.supportsFrameSize(capabilities.frameSize)
        else { return false }
        capabilitiesAccepted = true
        return true
    }

    enum Admission: Equatable {
        case accepted, wrongIdentity, unsupportedAudio
    }

    mutating func acceptIdentity(_ identity: RemoteHIDIdentity?, confirmedCapabilities: ATVVCapabilities?) -> Admission {
        guard identity == .googleTVG10 else { return .wrongIdentity }
        // A renamed remote may first be recognized by PnP after GET_CAPS_RESP.
        if let confirmedCapabilities, !acceptCapabilities(confirmedCapabilities) {
            return .unsupportedAudio
        }
        matchedIdentity = true
        return .accepted
    }

    var isReady: Bool { capabilitiesAccepted && matchedIdentity }
}
