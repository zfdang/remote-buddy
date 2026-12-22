import Foundation
import Testing
@testable import RemoteBuddy

@MainActor
struct G10SProBTVoiceTests {
    @MainActor private final class Fixture {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let clock = ControlledTestScheduler()
        let model: BridgeAppModel
        let profileID: UUID
        let bridge: BluetoothRemoteBridge
        var commands: [Data] = []

        init() {
            settings.onboardingCompletedVersion = AppSettings.currentOnboardingVersion
            let identifier = UUID()
            profileID = settings.registerBluetoothRemote(identifier: identifier, model: .g10sProBT)
            settings.bindHIDFingerprint("bound", to: profileID)
            model = BridgeAppModel(settings: settings, initialAudioDevices: [])
            bridge = BluetoothRemoteBridge(
                settings: settings, delegate: model, targetIdentifier: identifier,
                enabledFamilies: .allSupported, scheduleMicrophoneClose: clock.voiceSchedule
            )
            bridge.delegate = nil
            bridge.audioStallTimeout = nil
            bridge.testingControlWriteHandler = { [weak self] data in
                self?.commands.append(data)
                return true
            }
            bridge.simulateG10SReadyStateForTesting { [clock] in Double(clock.now) / 1_000 }
            model.connections.bridges[identifier] = bridge
        }
    }

    @Test func unansweredOpenTimesOutRejectsLateAudioAndAllowsRetry() {
        let fixture = Fixture()
        defer { fixture.bridge.stop() }
        fixture.bridge.handleHIDVoiceSearchFallback()
        fixture.clock.advance(to: 150)
        #expect(fixture.bridge.isMicrophoneOpen)
        fixture.clock.advance(to: 1_700)
        #expect(!fixture.bridge.isMicrophoneOpen)
        #expect(fixture.bridge.hostMicrophoneOpenSentAt == nil)
        #expect(fixture.commands == [Data([0x0C, 0]), Data([0x0D, 0])])
        fixture.bridge.simulateControlPacketForTesting(Data([4, 3, 2, 6]))
        fixture.bridge.handleAudio(Data(repeating: 0, count: 128))
        #expect(!fixture.bridge.streaming)
        fixture.bridge.handleHIDVoiceSearchFallback()
        fixture.clock.advance(to: 1_900)
        #expect(fixture.commands.last == Data([0x0C, 0]))
        #expect(fixture.bridge.isMicrophoneOpen)
    }

    @Test func firstAudioOrControlCancelsOpenTimeout() {
        for implicitStart in [false, true] {
            let fixture = Fixture()
            defer { fixture.bridge.stop() }
            #expect(fixture.bridge.requestMicrophoneOpen())
            if implicitStart {
                fixture.bridge.handleAudio(Data(repeating: 0, count: 128))
            } else {
                fixture.bridge.simulateControlPacketForTesting(Data([4, 3, 2, 6]))
            }
            fixture.clock.advance(to: 2_000)
            #expect(fixture.bridge.streaming)
            #expect(fixture.commands == [Data([0x0C, 0])])
        }
    }

    @Test func hostOpenReplyDoesNotConsumeQuickSecondHIDPress() {
        for interaction in [UInt8(0x03), 0x00, nil] {
            let fixture = Fixture()
            defer { fixture.bridge.stop() }
            fixture.bridge.handleHIDVoiceSearchFallback()
            fixture.clock.advance(to: 150)
            #expect(fixture.commands == [Data([0x0C, 0])])
            if let interaction {
                fixture.bridge.simulateControlPacketForTesting(Data([4, interaction, 2, 5]))
            } else {
                fixture.bridge.handleAudio(Data(repeating: 0, count: 128))
            }
            #expect(fixture.bridge.streaming)
            fixture.clock.advance(to: 180)
            fixture.bridge.handleHIDVoiceSearchFallback()
            fixture.clock.advance(to: 310)
            let closeID: UInt8 = interaction == 0x03 ? 5 : 0
            #expect(fixture.commands == [Data([0x0C, 0]), Data([0x0D, closeID])])
        }
    }

    @Test func controlBeforeHIDDoesNotCloseTheNewStream() {
        let fixture = Fixture()
        defer { fixture.bridge.stop() }
        fixture.bridge.simulateControlPacketForTesting(Data([4, 3, 2, 5]))
        fixture.clock.advance(to: 30)
        fixture.bridge.handleHIDVoiceSearchFallback()
        fixture.clock.advance(to: 200)
        #expect(fixture.commands.isEmpty)
        #expect(fixture.bridge.streaming)
        fixture.bridge.handleHIDVoiceSearchFallback()
        fixture.clock.advance(to: 350)
        #expect(fixture.commands == [Data([0x0D, 5])])
    }

    @Test func audioBeforeControlDoesNotCountAsTwoPresses() {
        let fixture = Fixture()
        defer { fixture.bridge.stop() }
        fixture.bridge.handleHIDVoiceSearchFallback()
        fixture.bridge.handleAudio(Data(repeating: 0, count: 128))
        fixture.clock.advance(to: 20)
        fixture.bridge.simulateControlPacketForTesting(Data([4, 3, 2, 5]))
        fixture.clock.advance(to: 200)
        #expect(fixture.commands.isEmpty)
        #expect(fixture.bridge.activeStreamSessionID == 5)
    }

    @Test func voiceSearchRequiresMatchingProfileAndFingerprint() {
        let fixture = Fixture()
        defer { fixture.bridge.stop() }
        let hidOnly = fixture.settings.registerHIDRemote(fingerprint: "other", model: .g10sProBT)
        func press(_ id: UUID?, _ fingerprint: String) {
            let monitor = fixture.model.makeHIDMonitor(
                profileID: id, targetFingerprint: id == nil ? nil : fingerprint, runtimePermissions: { true }
            )
            monitor.connectSimulatedDevice(fingerprint: fingerprint, profileID: id, isSeized: false)
            monitor.currentReportFamily = .g10sProBT
            monitor.handleSimulatedReport(reportID: 2, data: Data([2, 0x21, 2]), source: "device")
        }
        press(nil, "unbound")
        press(hidOnly, "other")
        press(fixture.profileID, "other")
        fixture.clock.advance(to: 150)
        #expect(fixture.commands.isEmpty)
        press(fixture.profileID, "bound")
        fixture.clock.advance(to: 300)
        #expect(fixture.commands == [Data([0x0C, 0])])
    }
}
