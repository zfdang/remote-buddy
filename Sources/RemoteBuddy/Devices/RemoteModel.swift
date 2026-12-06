import Foundation

enum RemoteModel: String, Codable, CaseIterable, Identifiable {
    case rc001
    case rc003
    case appleSiriRemoteA2854 = "apple_siri_remote_a2854"
    case appleSiriRemoteA2540 = "apple_siri_remote_a2540"
    /// Google Chromecast Voice Remote G9N9N, handled by the public ATVV/HID adapters.
    case chromecastVoiceRemote = "chromecast_voice_remote"
    /// Google TV Streamer Voice Remote GY3LE.
    case googleStreamerVoiceRemote = "google_streamer_voice_remote"
    /// T1-Remote air-mouse & mini-keyboard ATVV remote.
    case t1Remote = "t1_remote"
    case unknown

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let value = try container.decode(String.self)
        if let model = Self(rawValue: value) {
            self = model
        } else {
            throw DecodingError.dataCorruptedError(
                in: container, debugDescription: "Unsupported remote model"
            )
        }
    }

    var id: String { rawValue }

    var localizationKey: String {
        RemoteCatalog.descriptor(for: self).localizationKey
    }

    var stableHardwareModelID: String? {
        RemoteCatalog.descriptor(for: self).stableHardwareModelID
    }

    var isAppleSiriRemote: Bool {
        RemoteCatalog.descriptor(for: self).controlSource == .siriRemote
    }

    /// Google Chromecast G9N9N layout and Consumer Control report family.
    var isChromecastRemote: Bool {
        self == .chromecastVoiceRemote
    }

    /// Google TV Streamer Voice Remote (GY3LE).
    var isGoogleStreamerRemote: Bool {
        self == .googleStreamerVoiceRemote
    }

    /// Google ATVV remote family (Chromecast G9N9N and Google TV Streamer GY3LE).
    var isGoogleRemote: Bool {
        RemoteCatalog.descriptor(for: self).protocolFamily == .googleATVV
    }

    var isT1Remote: Bool {
        RemoteCatalog.descriptor(for: self).protocolFamily == .t1Remote
    }

    /// Remotes that stream microphone audio over public BLE ATVV rather than a hardware Fn key.
    var isATVVRemote: Bool {
        let family = RemoteCatalog.descriptor(for: self).protocolFamily
        return family == .googleATVV || family == .t1Remote
    }

    /// 按 DIS 型号串识别型号。规则集中在 `RemoteCatalog`。
    static func identified(by modelNumber: String) -> RemoteModel? {
        RemoteCatalog.model(matchingDISModelNumber: modelNumber)
    }
}
