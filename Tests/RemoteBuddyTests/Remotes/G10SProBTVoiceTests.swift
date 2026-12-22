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
        #expect(fixture.bridge.g10VoiceSearchFallbackWorkItem == nil)
        press(fixture.profileID, "bound")
        #expect(fixture.bridge.g10VoiceSearchFallbackWorkItem != nil)
    }
}
