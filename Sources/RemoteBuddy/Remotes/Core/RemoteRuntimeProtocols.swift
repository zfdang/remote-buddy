import Foundation

enum RemoteProtocolFamily: String, CaseIterable, Codable, Hashable, Sendable {
    case xiaomi
    case googleATVV = "google_atvv"
    case t1Remote = "t1_remote"
    case g10sProBT = "g10s_pro_bt"
    case onnVoiceRemote = "onn_voice_remote"

    static let allSupported: Set<Self> = [.xiaomi, .googleATVV, .t1Remote, .g10sProBT, .onnVoiceRemote]
    static let xiaomiOnly: Set<Self> = [.xiaomi]
}

extension Set where Element == RemoteProtocolFamily {
    static var allSupported: Self { RemoteProtocolFamily.allSupported }
    static var xiaomiOnly: Self { RemoteProtocolFamily.xiaomiOnly }
}

struct RemoteBluetoothAdmissionRule: Sendable {
    let family: RemoteProtocolFamily
    let defaultRecognizedName: String
    let matchesCandidateName: @Sendable (String?) -> Bool
}

enum RemoteHIDDecodedReport {
    case mapped(HIDRemoteMonitor.ParsedHIDReport, voiceHoldChanged: Bool?)
    case ignored(logMessage: String?)
    case invalid
}

@MainActor
protocol RemoteHIDProtocolAdapter: AnyObject {
    var family: RemoteProtocolFamily { get }
    var allowsDeviceSeizure: Bool { get }
    func shouldLogRawReport(reportID: UInt32, descriptor: Data?) -> Bool
    func decodeReport(
        reportID: UInt32,
        data: Data,
        descriptor: Data?,
        origin: HIDReportOrigin,
        source: String,
        model: RemoteModel?,
        googleIndexedReportsIncludeID: Bool,
        now: TimeInterval
    ) -> RemoteHIDDecodedReport
    func resetTransientState()
    func resetState()
}

struct RemoteHIDOriginalMappings: Codable, Sendable {
    let voice: HIDUsageMapping?
    let power: HIDUsageMapping?
    let family: RemoteHIDMappingFamily?
    let t1Search: HIDUsageMapping?
    let t1Hold: HIDUsageMapping?
    let t1Power: HIDUsageMapping?
    let failedRestoreAttempts: Int?

    init(
        voice: HIDUsageMapping? = nil,
        power: HIDUsageMapping? = nil,
        family: RemoteHIDMappingFamily? = nil,
        t1Search: HIDUsageMapping? = nil,
        t1Hold: HIDUsageMapping? = nil,
        t1Power: HIDUsageMapping? = nil,
        failedRestoreAttempts: Int? = nil
    ) {
        self.voice = voice
        self.power = power
        self.family = family
        self.t1Search = t1Search
        self.t1Hold = t1Hold
        self.t1Power = t1Power
        self.failedRestoreAttempts = failedRestoreAttempts
    }

    func withFailedRestoreAttempts(_ count: Int) -> RemoteHIDOriginalMappings {
        RemoteHIDOriginalMappings(
            voice: voice,
            power: power,
            family: family,
            t1Search: t1Search,
            t1Hold: t1Hold,
            t1Power: t1Power,
            failedRestoreAttempts: count
        )
    }
}

struct RemoteHIDKeyMappingSpec: Sendable {
    let family: RemoteHIDMappingFamily
    let standardIdentities: Set<RemoteHIDIdentity>
    let managedSourceUsages: Set<UInt64>
    let requiresCompleteMapping: Bool
    let extractOriginal: @Sendable ([HIDUsageMapping]) -> RemoteHIDOriginalMappings
    let desiredMappings: @Sendable (
        _ current: [HIDUsageMapping],
        _ suppressPowerKey: Bool,
        _ neutralizeVoiceKey: Bool,
        _ original: RemoteHIDOriginalMappings?
    ) -> [HIDUsageMapping]
    let restoredMappings: @Sendable (
        _ current: [HIDUsageMapping],
        _ original: RemoteHIDOriginalMappings
    ) -> [HIDUsageMapping]
    let matchesApplied: @Sendable (
        _ mappings: [HIDUsageMapping],
        _ suppressPowerKey: Bool,
        _ neutralizeVoiceKey: Bool
    ) -> Bool
}
