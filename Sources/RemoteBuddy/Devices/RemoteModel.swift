import Foundation

enum RemoteModel: String, Codable, CaseIterable, Identifiable {
    case rc001
    case rc003
    /// Google Chromecast Voice Remote G9N9N, handled by the public ATVV/HID adapters.
    case chromecastVoiceRemote = "chromecast_voice_remote"
    /// Google TV Streamer Voice Remote GY3LE.
    case googleStreamerVoiceRemote = "google_streamer_voice_remote"
    /// T1-Remote air-mouse & mini-keyboard ATVV remote.
    case t1Remote = "t1_remote"
    /// G10S Pro BT air-mouse ATVV remote (`G10_REMOTE`, shares VID/PID 620A:0407 with T1-Remote).
    case g10sProBT = "g10s_pro_bt"
    /// Onn Voice Remote (`TV BLE Remote`, Simontek NB1.0.0, VID/PID 1D5A:C081).
    case onnVoiceRemote = "onn_voice_remote"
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

    var isG10SProBT: Bool {
        RemoteCatalog.descriptor(for: self).protocolFamily == .g10sProBT
    }

    var isOnnVoiceRemote: Bool {
        RemoteCatalog.descriptor(for: self).protocolFamily == .onnVoiceRemote
    }

    /// Remotes that stream microphone audio over public BLE ATVV rather than a hardware Fn key.
    var isATVVRemote: Bool {
        let family = RemoteCatalog.descriptor(for: self).protocolFamily
        return family == .googleATVV || family == .t1Remote || family == .g10sProBT || family == .onnVoiceRemote
    }

    /// The `RemoteHIDKeyMapper` native `UserKeyMapping` family required by this model,
    /// or `nil` when the remote does not use system-level `UserKeyMapping` overrides.
    var hidMappingFamily: RemoteHIDMappingFamily? {
        switch self {
        case .rc001, .rc003, .unknown:
            return .xiaomi
        case .t1Remote, .g10sProBT:
            return .t1Remote
        case .chromecastVoiceRemote, .googleStreamerVoiceRemote, .onnVoiceRemote:
            return nil
        }
    }

    /// 按 DIS 型号串识别型号。规则集中在 `RemoteCatalog`。
    static func identified(by modelNumber: String) -> RemoteModel? {
        RemoteCatalog.model(matchingDISModelNumber: modelNumber)
    }
}
