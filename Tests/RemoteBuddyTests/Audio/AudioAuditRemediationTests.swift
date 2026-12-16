import CoreAudio
import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Audio audit remediation")
@MainActor
struct AudioAuditRemediationTests {
    private func makeModel() -> BridgeAppModel {
        let values = EphemeralUserDefaults()
        return BridgeAppModel(settings: AppSettings(defaults: values))
    }

    @Test func systemSleepCancelsInFlightStartupPreparation() async {
        let model = makeModel()
        model.started = true
        model.audio.startupGeneration = 1
        model.audio.startupPending = true
        defer {
            model.audio.invalidatePendingWork()
            model.started = false
        }

        // System sleep must invalidate startupGeneration and clear startupPending
        // so a late HAL enumeration callback cannot reopen audio.
        model.handleSystemAudioLifecycle(.systemWillSleep)
        #expect(model.audio.startupPending == false)
        #expect(model.audio.startupGeneration == 2)

        var configureCalled = false
        model.prepareAudioStartup(
            generation: 1,
            devices: [],
            configureOutput: { _, done in
                configureCalled = true
                done(true)
            }
        )
        #expect(configureCalled == false)
    }

    @Test func inactiveSessionBlocksStartupConfigurationBeforeConfiguringHAL() async {
        let model = makeModel()
        model.started = true
        model.audio.startupGeneration = 3
        model.audio.startupPending = true
        defer {
            model.audio.invalidatePendingWork()
            model.started = false
        }

        _ = model.audio.suspensionState.apply(.sessionDidResignActive)
        var configureCalled = false
        model.prepareAudioStartup(
            generation: 3,
            devices: [],
            configureOutput: { _, done in
                configureCalled = true
                done(true)
            }
        )
        #expect(configureCalled == false)
        #expect(model.audio.startupPending == false)
    }

    @Test func audibilityRepairVerificationRejectsPartialOrUnverifiedRecovery() {
        var result = VirtualAudioDeviceAudibilityRepairResult(
            applicable: true,
            before: VirtualAudioDeviceAudibilitySnapshot(
                output: VirtualAudioDeviceLevelObservation(mute: true, volume: 0.05),
                input: VirtualAudioDeviceLevelObservation(mute: false, volume: 0.8)
            ),
            after: VirtualAudioDeviceAudibilitySnapshot(
                output: VirtualAudioDeviceLevelObservation(mute: nil, volume: 0.8),
                input: VirtualAudioDeviceLevelObservation(mute: false, volume: 0.8)
            ),
            unmuteAttempted: true,
            volumeRestoreAttempted: true,
            writeFailed: false
        )
        #expect(result.isReady == false)

        result.after.output = VirtualAudioDeviceLevelObservation(mute: false, volume: nil)
        #expect(result.isReady == false)

        result.after.output = VirtualAudioDeviceLevelObservation(mute: false, volume: 0.05)
        #expect(result.isReady == false)

        result.after.output = VirtualAudioDeviceLevelObservation(mute: false, volume: 0.5)
        #expect(result.isReady == true)

        result.before.input = VirtualAudioDeviceLevelObservation(mute: true, volume: 0.0)
        result.after.input = VirtualAudioDeviceLevelObservation(mute: false, volume: nil)
        #expect(result.isReady == false)

        result.after.input = VirtualAudioDeviceLevelObservation(mute: false, volume: 0.6)
        #expect(result.isReady == true)
    }

    @Test func rapidRepressDuringPendingVoiceStartClearsStopRequestedAndDropsStaleAudio() {
        let model = makeModel()
        let deviceID = UUID()
        let bridge = BluetoothRemoteBridge(settings: model.settings, delegate: model, targetIdentifier: deviceID)
        model.started = true
        model.voiceSession.begin(deviceIdentifier: deviceID)
        let originalOperationID = model.voiceSession.pendingStart.begin(for: deviceID)
        _ = model.voiceSession.pendingStart.appendPreservingOrder([100, 200, 300, 400])
        model.voiceSession.stopRequested = true
        defer {
            model.voiceSession.pendingStart.cancel()
            model.voiceSession.end()
            model.voiceSession.stopRequested = false
            model.started = false
        }

        model.bluetoothBridgeDidStartVoice(bridge)

        #expect(model.voiceSession.stopRequested == false)
        #expect(model.voiceSession.pendingStart.identifier == deviceID)
        #expect(model.voiceSession.pendingStart.operationID == originalOperationID)
        #expect(model.voiceSession.pendingStart.audio.isWaiting == true)
        #expect(model.voiceSession.pendingStart.audio.bufferedSampleCount == 0)

        model.bluetoothBridge(bridge, didDecode: [500, 600, 700])
        #expect(model.voiceSession.pendingStart.audio.bufferedSampleCount == 3)
        #expect(model.voiceSession.pendingStart.drain() == [500, 600, 700])
    }

    @Test func inputDeviceRefreshGenerationInvalidatedOnInvalidatePendingWork() {
        let runtime = AudioRuntime()
        let before = runtime.inputDeviceRefreshGeneration
        runtime.invalidatePendingWork()
        #expect(runtime.inputDeviceRefreshGeneration == before &+ 1)
    }
}
