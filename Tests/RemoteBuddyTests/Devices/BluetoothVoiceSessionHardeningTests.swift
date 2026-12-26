import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Bluetooth voice session hardening")
@MainActor
struct BluetoothVoiceSessionHardeningTests {
    private final class Delegate: BluetoothRemoteBridgeDelegate {
        var reasons: [BluetoothVoiceStopReason?] = []
        func bluetoothBridge(_ bridge: BluetoothRemoteBridge, didChange state: BluetoothBridgeState) {}
        func bluetoothBridgeDidStartVoice(_ bridge: BluetoothRemoteBridge) {}
        func bluetoothBridgeDidStopVoice(_ bridge: BluetoothRemoteBridge, stop: BluetoothVoiceStop) {
            reasons.append(stop.reason)
        }
        func bluetoothBridge(_ bridge: BluetoothRemoteBridge, didDecode samples: [Int16]) {}
        func bluetoothBridge(_ bridge: BluetoothRemoteBridge, didUpdateBatteryLevel level: Int?) {}
        func bluetoothBridge(_ bridge: BluetoothRemoteBridge, didIdentifyRemoteModel model: RemoteModel) {}
        func bluetoothBridge(_ bridge: BluetoothRemoteBridge, didUpdatePowerState state: RemotePowerState?) {}
        func bluetoothBridgeDeviceNameDidChange(_ bridge: BluetoothRemoteBridge) {}
    }

    @Test func streamStopWatchdogRearmsWhenSessionIDChanges() async {
        let clock = ControlledTestScheduler()
        let delegate = Delegate()
        let queue = DispatchQueue(label: "voice-hardening-watchdog")
        let bridge = BluetoothRemoteBridge(
            settings: AppSettings(defaults: EphemeralUserDefaults()),
            delegate: delegate,
            targetIdentifier: UUID(),
            enabledFamilies: .allSupported,
            audioPipeline: BluetoothAudioPipeline(queue: queue),
            scheduleMicrophoneClose: clock.voiceSchedule
        )
        defer { bridge.stop() }
        bridge.audioStallTimeout = nil
        bridge.testingControlWriteHandler = { _ in true }
        bridge.simulateChromecastReadyStateForTesting(nowUptime: { Double(clock.now) / 1_000 })

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x01]))
        #expect(bridge.requestMicrophoneClose())
        #expect(bridge.streamStopWatchdogSessionID == 1)

        // Session ID advances while the previous watchdog is still armed.
        bridge.sessionID = 2
        bridge.scheduleStreamStopWatchdog(for: 2)
        #expect(bridge.streamStopWatchdogSessionID == 2)

        clock.advance(to: 5_000)
        await withCheckedContinuation { continuation in
            queue.async { DispatchQueue.main.async { continuation.resume() } }
        }
        #expect(!bridge.streaming)
        #expect(delegate.reasons == [.closeUnacknowledged])
    }

    @Test func startStreamingWhileSuspendedForceClosesAndSuppressesLateAudio() {
        let clock = ControlledTestScheduler()
        let delegate = Delegate()
        var commands: [Data] = []
        let bridge = BluetoothRemoteBridge(
            settings: AppSettings(defaults: EphemeralUserDefaults()),
            delegate: delegate,
            targetIdentifier: UUID(),
            enabledFamilies: .allSupported,
            scheduleMicrophoneClose: clock.voiceSchedule
        )
        defer { bridge.stop() }
        bridge.audioStallTimeout = nil
        bridge.testingControlWriteHandler = { data in
            commands.append(data)
            return true
        }
        bridge.simulateChromecastReadyStateForTesting(nowUptime: { Double(clock.now) / 1_000 })
        bridge.setSystemSuspended(true, reason: "test_suspend")

        // Remote pushes AUDIO_START while host is suspended and idle (microphoneOpened == false).
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x04]))
        #expect(!bridge.streaming)
        #expect(commands == [Data([0x0D, 0x04])])
        #expect(bridge.suspendedRejectedStreamActive)

        // Subsequent audio must stay suppressed after resume even past the 2-second cancelled-open window.
        clock.advance(to: 2_400)
        bridge.setSystemSuspended(false, reason: "test_resume")
        bridge.simulateAudioPacketForTesting(Data(repeating: 0x11, count: 120))
        #expect(!bridge.streaming)

        // A new explicit AUDIO_START after resume clears suppression and starts normally.
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x05]))
        #expect(bridge.streaming)
        #expect(!bridge.suspendedRejectedStreamActive)
    }

    @Test func implicitAudioStartPreservesHostOpenedStreamFlag() {
        let clock = ControlledTestScheduler()
        let delegate = Delegate()
        var commands: [Data] = []
        let bridge = BluetoothRemoteBridge(
            settings: AppSettings(defaults: EphemeralUserDefaults()),
            delegate: delegate,
            targetIdentifier: UUID(),
            enabledFamilies: .allSupported,
            scheduleMicrophoneClose: clock.voiceSchedule
        )
        defer { bridge.stop() }
        bridge.audioStallTimeout = nil
        bridge.testingControlWriteHandler = { data in
            commands.append(data)
            return true
        }
        bridge.simulateChromecastReadyStateForTesting(nowUptime: { Double(clock.now) / 1_000 })
        bridge.sessionID = 7

        #expect(bridge.requestMicrophoneOpen())
        #expect(bridge.hostMicrophoneOpenSentAt != nil)

        // Audio arrives before AUDIO_START; hostOpenedStream must be preserved so MIC_CLOSE uses 0x00.
        clock.advance(to: 20)
        bridge.simulateAudioPacketForTesting(Data(repeating: 0x01, count: 120))
        #expect(bridge.streaming)
        #expect(bridge.hostOpenedStream)
        #expect(bridge.awaitingImplicitAudioStartConfirmation)

        // Late AUDIO_START for the same stream fills in sessionID without overwriting hostOpenedStream.
        clock.advance(to: 40)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x08]))
        #expect(bridge.sessionID == 8)
        #expect(bridge.activeStreamSessionID == 8)
        #expect(bridge.hostOpenedStream)
        #expect(!bridge.awaitingImplicitAudioStartConfirmation)

        #expect(bridge.requestMicrophoneClose())
        #expect(commands == [
            ATVVProtocol.microphoneOpen(version: bridge.capabilities.version, codec: bridge.capabilities.selectedCodec, mode: .playback),
            Data([0x0D, ATVVProtocol.hostOpenedStreamID]),
        ])
    }

    @Test func closeBeforeLateAudioStartStillHonorsStreamStopWatchdog() async {
        let clock = ControlledTestScheduler()
        let delegate = Delegate()
        let queue = DispatchQueue(label: "voice-hardening-late-close-watchdog")
        var commands: [Data] = []
        let bridge = BluetoothRemoteBridge(
            settings: AppSettings(defaults: EphemeralUserDefaults()),
            delegate: delegate,
            targetIdentifier: UUID(),
            enabledFamilies: .allSupported,
            audioPipeline: BluetoothAudioPipeline(queue: queue),
            scheduleMicrophoneClose: clock.voiceSchedule
        )
        defer { bridge.stop() }
        bridge.audioStallTimeout = nil
        bridge.testingControlWriteHandler = { data in
            commands.append(data)
            return true
        }
        bridge.simulateChromecastReadyStateForTesting(nowUptime: { Double(clock.now) / 1_000 })
        bridge.sessionID = 7

        #expect(bridge.requestMicrophoneOpen())
        clock.advance(to: 20)
        bridge.simulateAudioPacketForTesting(Data(repeating: 0x01, count: 120))
        #expect(bridge.streaming)

        // Close is requested before the late AUDIO_START arrives.
        clock.advance(to: 30)
        #expect(bridge.requestMicrophoneClose())
        #expect(bridge.streamStopWatchdogSessionID == 7)

        // Late AUDIO_START arrives with new sessionID = 8; watchdog session identity must stay synchronized.
        clock.advance(to: 40)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x08]))
        #expect(bridge.sessionID == 8)
        #expect(bridge.streamStopWatchdogSessionID == 8)

        // Remote never replies with STOP; watchdog must still tear down the stream by 7s.
        clock.advance(to: 7_000)
        await withCheckedContinuation { continuation in
            queue.async { DispatchQueue.main.async { continuation.resume() } }
        }
        #expect(!bridge.streaming)
        #expect(delegate.reasons == [.closeUnacknowledged])
    }

    @Test func manualResetCancelsPendingG10VoiceSearchFallback() {
        let clock = ControlledTestScheduler()
        let delegate = Delegate()
        var commands: [Data] = []
        let bridge = BluetoothRemoteBridge(
            settings: AppSettings(defaults: EphemeralUserDefaults()),
            delegate: delegate,
            targetIdentifier: UUID(),
            enabledFamilies: .allSupported,
            scheduleMicrophoneClose: clock.voiceSchedule
        )
        defer { bridge.stop() }
        bridge.audioStallTimeout = nil
        bridge.testingControlWriteHandler = { data in
            commands.append(data)
            return true
        }
        bridge.simulateG10SReadyStateForTesting(nowUptime: { Double(clock.now) / 1_000 })

        bridge.handleHIDVoiceSearchFallback()
        #expect(bridge.g10VoiceSearchFallback != nil)
        bridge.closeMicrophoneForManualReset()
        #expect(bridge.g10VoiceSearchFallback == nil)

        clock.advance(to: 500)
        #expect(commands.isEmpty)
        #expect(!bridge.isMicrophoneOpen)
    }

    @Test func unidentifiedBridgeStateChangeDoesNotAbortOtherRemotesVoiceSession() {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        settings.onboardingCompletedVersion = AppSettings.currentOnboardingVersion
        let model = BridgeAppModel(settings: settings, initialAudioDevices: [])

        let activeDeviceID = UUID()
        model.voiceSession.begin(deviceIdentifier: activeDeviceID, voiceTarget: nil)
        #expect(model.voiceSession.isActive)
        #expect(model.smartToggle.ownerBridgeID == nil)

        let discoveryBridge = BluetoothRemoteBridge(
            settings: settings,
            delegate: model,
            targetIdentifier: nil,
            enabledFamilies: .allSupported
        )
        defer { discoveryBridge.stop() }
        #expect(discoveryBridge.deviceIdentifier == nil)

        model.bluetoothBridge(discoveryBridge, didChange: .scanning)
        #expect(model.voiceSession.isActive)
        #expect(model.voiceSession.activeDeviceIdentifier == activeDeviceID)
    }

    @Test func g10sImplicitAudioStartStillClosesOnFastSecondPressPast120ms() {
        let clock = ControlledTestScheduler()
        let delegate = Delegate()
        var commands: [Data] = []
        let bridge = BluetoothRemoteBridge(
            settings: AppSettings(defaults: EphemeralUserDefaults()),
            delegate: delegate,
            targetIdentifier: UUID(),
            enabledFamilies: .allSupported,
            scheduleMicrophoneClose: clock.voiceSchedule
        )
        defer { bridge.stop() }
        bridge.audioStallTimeout = nil
        bridge.testingControlWriteHandler = { data in
            commands.append(data)
            return true
        }
        bridge.simulateG10SReadyStateForTesting(nowUptime: { Double(clock.now) / 1_000 })

        #expect(bridge.requestMicrophoneOpen())
        clock.advance(to: 20)
        bridge.simulateAudioPacketForTesting(Data(repeating: 0x01, count: 120))
        #expect(bridge.streaming)
        #expect(bridge.awaitingImplicitAudioStartConfirmation)

        // Past G10S's 120ms window (not Capture Mode): a 0x03 AUDIO_START must still be treated
        // as a second physical press and close the stream rather than confirming implicit start.
        clock.advance(to: 270)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x09]))
        #expect(commands.last == Data([0x0D, 0x09]))
    }
}
