import Foundation

/// Protocol, identity, and HID report definitions for the Onn Voice Remote
/// (BLE advertised name `TV BLE Remote`, Simontek `NB1.0.0`, VID/PID `1D5A:C081`,
/// ATVV v0.4 with 8 kHz IMA-ADPCM and 134-byte in-band-header frames).
enum OnnVoiceRemoteProtocol {
    static let vendorID: UInt16 = 0x1D5A
    static let productID: UInt16 = 0xC081
    static let voiceSearchConsumerUsage: UInt16 = 0x0221

    static let consumerReportID: UInt32 = 1
    static let keyboardReportID: UInt32 = 2
    static let mouseReportID: UInt32 = 3
    static let vendorReportID: UInt32 = 4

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
        0x0079: RemoteButton.disneyPlus.hidUsage,
        0x007A: RemoteButton.hboMax.hidUsage,
    ]

    private static let candidateNames: Set<String> = [
        "tv ble remote",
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

    enum HIDReportResult: Equatable {
        case usages(Set<UInt16>, voiceSearchPressed: Bool?)
        case ignore(voiceSearchPressed: Bool?)
        case invalid
    }

    static func decodeHIDReportForMonitor(reportID: UInt32, data: Data) -> HIDReportResult {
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
                return .usages([], voiceSearchPressed: false)
            }
            if usage == voiceSearchConsumerUsage {
                // Voice search replaces any held Consumer usage even without an intervening zero report.
                return .usages([], voiceSearchPressed: true)
            }
            if let mappedUsage = consumerButtonUsages[usage] {
                return .usages([mappedUsage], voiceSearchPressed: false)
            }
            return .ignore(voiceSearchPressed: false)

        case keyboardReportID, mouseReportID, vendorReportID:
            return .ignore(voiceSearchPressed: nil)

        default:
            return .invalid
        }
    }

    static func usages(reportID: UInt32, data: Data) -> Set<UInt16>? {
        switch decodeHIDReportForMonitor(reportID: reportID, data: data) {
        case let .usages(usages, _):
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

/// Validates that a connected Onn Voice Remote completed both ATVV audio capability
/// negotiation (8/16 kHz IMA-ADPCM with supported frame size) and PnP identity admission.
struct OnnVoiceRemoteReadiness {
    private var capabilitiesAccepted = false
    private var matchedIdentity = false

    var identityConfirmed: Bool { matchedIdentity }

    mutating func acceptCapabilities(_ capabilities: ATVVCapabilities) -> Bool {
        guard capabilities.codecs & 0x03 != 0,
              ATVVProtocol.supportsFrameSize(capabilities.frameSize)
        else { return false }
        capabilitiesAccepted = true
        return true
    }

    enum Admission: Equatable {
        case accepted, wrongIdentity, unsupportedAudio
    }

    mutating func acceptIdentity(_ identity: RemoteHIDIdentity?, confirmedCapabilities: ATVVCapabilities?) -> Admission {
        guard identity == .onnVoiceRemote else { return .wrongIdentity }
        // A renamed remote may first be recognized by PnP after GET_CAPS_RESP.
        if let confirmedCapabilities, !acceptCapabilities(confirmedCapabilities) {
            return .unsupportedAudio
        }
        matchedIdentity = true
        return .accepted
    }

    var isReady: Bool { capabilitiesAccepted && matchedIdentity }
}
