import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Connected product admission")
struct ConnectedAdmissionTests {
    @Test(arguments: ["Chromecast", "Chromecast Remote", "chromecast_remote", "chromecast 遥控器", "G9N9N"])
    func googleCandidatePassesBothStages(name: String) {
        let identifier = UUID()
        #expect(VoiceRemoteAdmission.decide(identifier: identifier, targetIdentifier: identifier,
            advertisesVoiceService: true, name: name, advertisedName: nil, enabledFamilies: .allSupported).isAdopted)
        #expect(!VoiceRemoteAdmission.rejectsConnectedProduct(name: name, enabledFamilies: .allSupported))
        #expect(!VoiceRemoteAdmission.decide(identifier: identifier, targetIdentifier: UUID(),
            advertisesVoiceService: true, name: name, advertisedName: nil, enabledFamilies: .allSupported).isAdopted)
    }

    @Test(arguments: ["Remote G10", "g10", "remoteg10"])
    func g10CandidatesPassWhenEnabledAndRemainRejectedInXiaomiOnlyMode(name: String) {
        let identifier = UUID()
        #expect(!VoiceRemoteAdmission.rejectsConnectedProduct(name: name, enabledFamilies: .allSupported))
        #expect(VoiceRemoteAdmission.decide(identifier: identifier, targetIdentifier: nil,
            advertisesVoiceService: true, name: name, advertisedName: nil, enabledFamilies: .allSupported).isAdopted)
        #expect(!VoiceRemoteAdmission.decide(identifier: identifier, targetIdentifier: UUID(),
            advertisesVoiceService: true, name: name, advertisedName: nil, enabledFamilies: .allSupported).isAdopted)
        #expect(VoiceRemoteAdmission.rejectsConnectedProduct(name: name, enabledFamilies: .xiaomiOnly))
    }

    @Test func xiaomiOnlyModeStillRejectsChromecast() {
        #expect(VoiceRemoteAdmission.rejectsConnectedProduct(name: "Chromecast", enabledFamilies: .xiaomiOnly))
    }

    @Test func xiaomiMiBotIsRecognizedWithoutASavedIdentity() {
        let identifier = UUID()
        #expect(VoiceRemoteAdmission.decide(identifier: identifier, targetIdentifier: nil,
            advertisesVoiceService: true, name: "Mi bot", advertisedName: nil) == .adoptRecognizedName("mi bot"))
        #expect(VoiceRemoteAdmission.decide(identifier: identifier, targetIdentifier: nil,
            advertisesVoiceService: true, name: "Mi bot Pro", advertisedName: nil) == .rejectUnrecognizedName("Mi bot Pro"))
    }

    @Test func xiaomiRc001SystemCachedNameIsRecognizedWithoutSavedIdentity() {
        // #629：RC001（固件 2671 / 硬件 V2.0）在系统已连接路径只拿到缓存名「小米蓝牙遥控器」，
        // advertisedName 为空。必须被识别，否则 BLE 语音链路永远建不起来，按键却能经 HID 工作。
        let identifier = UUID()
        #expect(VoiceRemoteAdmission.decide(identifier: identifier, targetIdentifier: nil,
            advertisesVoiceService: true, name: "小米蓝牙遥控器", advertisedName: nil)
            == .adoptRecognizedName("小米蓝牙遥控器"))
        #expect(VoiceRemoteAdmission.decide(identifier: identifier, targetIdentifier: nil,
            advertisesVoiceService: false, name: "小米蓝牙遥控器", advertisedName: nil)
            == .adoptRecognizedName("小米蓝牙遥控器"))
        #expect(VoiceRemoteAdmission.decide(identifier: identifier, targetIdentifier: nil,
            advertisesVoiceService: true, name: "小米蓝牙遥控器", advertisedName: "小米蓝牙遥控器")
            == .adoptRecognizedName("小米蓝牙遥控器"))
    }

    @Test func resolvedNameFallsBackFromBlankAdvertisedNameToPeripheralName() {
        #expect(VoiceRemoteAdmission.resolvedName(advertisedName: "  Chromecast  ", peripheralName: "MI RC") == "Chromecast")
        #expect(VoiceRemoteAdmission.resolvedName(advertisedName: nil, peripheralName: "  T1-Remote ") == "T1-Remote")
        #expect(VoiceRemoteAdmission.resolvedName(advertisedName: "", peripheralName: "Chromecast") == "Chromecast")
        #expect(VoiceRemoteAdmission.resolvedName(advertisedName: " \n\t ", peripheralName: "MI RC") == "MI RC")
        #expect(VoiceRemoteAdmission.resolvedName(advertisedName: "  ", peripheralName: nil) == nil)
    }
}
