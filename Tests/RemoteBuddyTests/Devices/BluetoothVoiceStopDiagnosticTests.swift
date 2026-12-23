import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Bluetooth voice stop diagnostics")
@MainActor
struct BluetoothVoiceStopDiagnosticTests {
    private final class Delegate: BluetoothRemoteBridgeDelegate {
        var reasons: [BluetoothVoiceStopReason?] = []
        func bluetoothBridge(_ bridge: BluetoothRemoteBridge, didChange state: BluetoothBridgeState) {}
        func bluetoothBridgeDidStartVoice(_ bridge: BluetoothRemoteBridge) {}
        func bluetoothBridgeDidStopVoice(_ bridge: BluetoothRemoteBridge, stop: BluetoothVoiceStop) {
            stops.append(stop)
            reasons.append(stop.reason)
        }
        var stops: [BluetoothVoiceStop] = []
        func bluetoothBridge(_ bridge: BluetoothRemoteBridge, didDecode samples: [Int16]) {}
        func bluetoothBridge(_ bridge: BluetoothRemoteBridge, didUpdateBatteryLevel level: Int?) {}
        func bluetoothBridge(_ bridge: BluetoothRemoteBridge, didIdentifyRemoteModel model: RemoteModel) {}
        func bluetoothBridge(_ bridge: BluetoothRemoteBridge, didUpdatePowerState state: RemotePowerState?) {}
        func bluetoothBridgeDeviceNameDidChange(_ bridge: BluetoothRemoteBridge) {}
    }

    @Test(arguments: [BluetoothVoiceStopReason.remoteNotification, .remoteMicrophoneRefused,
        .localStop, .bridgeStopped, .systemSuspended, .closeUnacknowledged, .closeRetryExhausted])
    func reportsTheObservedStopWithoutClaimingAPhysicalRelease(reason: BluetoothVoiceStopReason) async {
        let defaults = EphemeralUserDefaults()
        let clock = ControlledTestScheduler()
        let delegate = Delegate()
        let queue = DispatchQueue(label: "voice-stop-diagnostics")
        var logs: [String] = []
        let bridge = BluetoothRemoteBridge(settings: AppSettings(defaults: defaults), delegate: delegate,
            enabledFamilies: .allSupported, audioPipeline: BluetoothAudioPipeline(queue: queue),
            voiceDiagnosticLogger: { logs.append($0) }, scheduleMicrophoneClose: clock.voiceSchedule)
        defer { bridge.stop() }
        bridge.testingControlWriteHandler = { _ in reason != .closeRetryExhausted }
        bridge.simulateT1ReadyStateForTesting(nowUptime: { Double(clock.now) / 1_000 })
        func flush() async {
            await withCheckedContinuation { continuation in
                queue.async { DispatchQueue.main.async { continuation.resume() } }
            }
        }
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x01]))
        await flush()
        switch reason {
        case .remoteNotification: bridge.simulateControlPacketForTesting(Data([0x00]))
        case .remoteMicrophoneRefused: bridge.simulateControlPacketForTesting(Data([0x0C]))
        case .localStop: bridge.simulateLocalStopStreamingForTesting()
        case .bridgeStopped: bridge.stop()
        case .systemSuspended: bridge.suspendVoiceTransferState()
        case .closeUnacknowledged, .closeRetryExhausted:
            _ = bridge.requestMicrophoneClose()
            clock.advance(to: 5_000)
        default: Issue.record("Unhandled test stop reason")
        }
        await flush()
        #expect(delegate.reasons == [reason])
        #expect(logs.count == 1)
        #expect(logs.first?.contains("reason=\(reason.rawValue)") == true)
        #expect(logs.first?.contains("close_requested=\(reason == .bridgeStopped || reason == .closeUnacknowledged || reason == .closeRetryExhausted)") == true)
        bridge.stop()
        #expect(logs.count == 1)
    }

    @Test func drainingAnOldStreamDoesNotSetTheNewStreamsStopReason() async {
        let defaults = EphemeralUserDefaults()
        let delegate = Delegate()
        let clock = ControlledTestScheduler()
        let queue = DispatchQueue(label: "voice-stop-overlap")
        var logs: [String] = []
        let bridge = BluetoothRemoteBridge(settings: AppSettings(defaults: defaults), delegate: delegate,
            enabledFamilies: .allSupported, audioPipeline: BluetoothAudioPipeline(queue: queue),
            voiceDiagnosticLogger: { logs.append($0) },
            scheduleMicrophoneClose: clock.voiceSchedule)
        defer { bridge.stop() }
        bridge.testingControlWriteHandler = { _ in true }
        bridge.simulateT1ReadyStateForTesting()

        // Hold the old stream's completion until a new stream has already begun.
        queue.suspend()
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x01]))
        bridge.simulateLocalStopStreamingForTesting()
        #expect(bridge.lastVoiceStopReason == .localStop)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x02]))
        #expect(bridge.lastVoiceStopReason == nil)
        queue.resume()
        await withCheckedContinuation { continuation in
            queue.async { DispatchQueue.main.async { continuation.resume() } }
        }

        #expect(bridge.lastVoiceStopReason == nil)
        #expect(logs.count == 1)
        bridge.simulateControlPacketForTesting(Data([0x00]))
        await withCheckedContinuation { continuation in
            queue.async { DispatchQueue.main.async { continuation.resume() } }
        }
        #expect(bridge.lastVoiceStopReason == .remoteNotification)
        #expect(logs.count == 2)
        #expect(logs[0].contains("session=1 reason=local_stop"))
        #expect(logs[1].contains("session=2 reason=remote_notification"))
    }

    @Test func rejectedStartPacketLeavesNegotiatedCapabilitiesIntact() {
        let delegate = Delegate()
        let bridge = BluetoothRemoteBridge(settings: AppSettings(defaults: EphemeralUserDefaults()),
            delegate: delegate, enabledFamilies: .allSupported)
        defer { bridge.stop() }
        bridge.simulateT1ReadyStateForTesting()
        let previous = bridge.capabilities
        bridge.simulateControlPacketForTesting(Data([0x04, 0x7F, 0x99, 0x01]))
        #expect(bridge.capabilities.selectedCodec == previous.selectedCodec)
        #expect(bridge.capabilities.interaction == previous.interaction)
        #expect(bridge.capabilities.sampleRate == previous.sampleRate)
    }

    @Test func rejectUnsupportedAudioResetsVoiceState() async {
        let defaults = EphemeralUserDefaults()
        let delegate = Delegate()
        let clock = ControlledTestScheduler()
        let queue = DispatchQueue(label: "voice-stop-reject")
        let bridge = BluetoothRemoteBridge(settings: AppSettings(defaults: defaults), delegate: delegate,
            enabledFamilies: .allSupported, audioPipeline: BluetoothAudioPipeline(queue: queue),
            scheduleMicrophoneClose: clock.voiceSchedule)
        defer { bridge.stop() }
        bridge.simulateT1ReadyStateForTesting()
        func flush() async {
            await withCheckedContinuation { continuation in
                queue.async { DispatchQueue.main.async { continuation.resume() } }
            }
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x01]))
        await flush()
        #expect(bridge.hasPendingVoiceWork)
        bridge.rejectUnsupportedAudio(LocalizedMessage("test_unsupported"))
        await flush()
        #expect(delegate.reasons == [.unsupportedAudio])
        #expect(!bridge.hasPendingVoiceWork)
    }

    @Test func failInitializationResetsVoiceState() async {
        let defaults = EphemeralUserDefaults()
        let delegate = Delegate()
        let clock = ControlledTestScheduler()
        let queue = DispatchQueue(label: "voice-stop-fail")
        let bridge = BluetoothRemoteBridge(settings: AppSettings(defaults: defaults), delegate: delegate,
            enabledFamilies: .allSupported, audioPipeline: BluetoothAudioPipeline(queue: queue),
            scheduleMicrophoneClose: clock.voiceSchedule)
        defer { bridge.stop() }
        bridge.simulateT1ReadyStateForTesting()
        func flush() async {
            await withCheckedContinuation { continuation in
                queue.async { DispatchQueue.main.async { continuation.resume() } }
            }
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x02]))
        await flush()
        #expect(bridge.hasPendingVoiceWork)
        bridge.failInitialization(LocalizedMessage("test_failed"))
        await flush()
        #expect(delegate.reasons == [.initializationFailed])
        #expect(!bridge.hasPendingVoiceWork)
    }

    @Test func microphoneRefusedErrorSchedulesReconnectInsteadOfStallingInReadyLifecycle() {
        let defaults = EphemeralUserDefaults()
        let delegate = Delegate()
        var scheduledDelays: [TimeInterval] = []
        let bridge = BluetoothRemoteBridge(
            settings: AppSettings(defaults: defaults),
            delegate: delegate,
            enabledFamilies: .allSupported,
            scheduleReconnect: { delay, _ in scheduledDelays.append(delay) }
        )
        defer { bridge.stop() }
        bridge.simulateChromecastReadyStateForTesting()
        #expect(bridge.isLifecycleReadyForTesting)
        #expect(bridge.allowsCachedTargetRetrievalForTesting)

        bridge.simulateControlPacketForTesting(Data([0x0C]))

        #expect(bridge.state == .failed(LocalizedMessage("google.remote.microphone_refused")))
        #expect(!bridge.isLifecycleReadyForTesting)
        #expect(scheduledDelays.count == 1)
        #expect(!bridge.allowsCachedTargetRetrievalForTesting)
        #expect(bridge.cachedTargetFailureCountForTesting == 0)
    }

    @Test func replacedSessionKeepsStopContextAcrossQueuedCallbacks() async {
        let delegate = Delegate()
        let queue = DispatchQueue(label: "voice-stop-replaced")
        let bridge = BluetoothRemoteBridge(settings: AppSettings(defaults: EphemeralUserDefaults()),
            delegate: delegate, targetIdentifier: UUID(), audioPipeline: BluetoothAudioPipeline(queue: queue),
            scheduleMicrophoneClose: ControlledTestScheduler().voiceSchedule)
        defer { bridge.stop() }
        bridge.simulateChromecastReadyStateForTesting(nowUptime: { 42 })
        bridge.simulateControlPacketForTesting(Data([4, 3, 2, 1]))
        bridge.simulateControlPacketForTesting(Data([4, 3, 2, 2]))
        await withCheckedContinuation { continuation in
            queue.async { DispatchQueue.main.async { continuation.resume() } }
        }
        #expect(delegate.reasons == [.sessionReplaced])
        #expect(delegate.stops.first?.at == 42)
        #expect(delegate.stops.first?.sessionID == 1)
        #expect(bridge.lastVoiceStopReason == nil)
        #expect(bridge.streaming)
    }

    @Test func hostResponsePreservesImplicitPhysicalStart() {
        let delegate = Delegate()
        let clock = ControlledTestScheduler()
        let bridge = BluetoothRemoteBridge(settings: AppSettings(defaults: EphemeralUserDefaults()),
            delegate: delegate, targetIdentifier: UUID(), scheduleMicrophoneClose: clock.voiceSchedule)
        defer { bridge.stop() }
        bridge.simulateChromecastReadyStateForTesting(nowUptime: { Double(clock.now) / 1000 })
        bridge.capabilities = ATVVCapabilities(version: 0x0100, codecs: 2, interaction: 3,
            frameSize: 120, selectedCodec: 2, sampleRate: 16_000)
        bridge.simulateControlPacketForTesting(Data([4, 0, 2, 1]))
        #expect(bridge.capabilities.interaction == 3)
        bridge.simulateControlPacketForTesting(Data([0]))
        clock.advance(to: 10_000)
        bridge.simulateAudioPacketForTesting(Data([0]))
        #expect(bridge.streaming)
        #expect(bridge.lastVoiceStartIsPhysicalPress)
    }

    @Test func recordsAudioNotificationCountsAndMaxGapTimestampOnDisconnectAndStop() async throws {
        let delegate = Delegate()
        let clock = ControlledTestScheduler()
        let queue = DispatchQueue(label: "voice-stop-audio-gap")
        let bridge = BluetoothRemoteBridge(
            settings: AppSettings(defaults: EphemeralUserDefaults()),
            delegate: delegate,
            targetIdentifier: UUID(),
            enabledFamilies: .allSupported,
            audioPipeline: BluetoothAudioPipeline(queue: queue),
            scheduleMicrophoneClose: clock.voiceSchedule
        )
        defer { bridge.stop() }
        let baseDate = Date(timeIntervalSince1970: 1_797_954_180.000) // 2026-12-22T15:43:00.000Z
        bridge.simulateChromecastReadyStateForTesting(nowUptime: { Double(clock.now) / 1_000 })
        bridge.nowDate = { baseDate.addingTimeInterval(Double(clock.now) / 1_000) }
        func flush() async {
            await withCheckedContinuation { continuation in
                queue.async { DispatchQueue.main.async { continuation.resume() } }
            }
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x05]))
        await flush()

        clock.advance(to: 50)
        bridge.simulateAudioPacketForTesting(Data(repeating: 0x11, count: 20))
        clock.advance(to: 80) // +30ms
        bridge.simulateAudioPacketForTesting(Data(repeating: 0x22, count: 20))
        clock.advance(to: 1_520) // +1440ms (max gap)
        bridge.simulateAudioPacketForTesting(Data(repeating: 0x33, count: 40))
        clock.advance(to: 1_550) // +30ms
        bridge.simulateAudioPacketForTesting(Data(repeating: 0x44, count: 20))

        bridge.resetSession(reason: .disconnected)
        await flush()

        let firstStop = try #require(delegate.stops.first)
        #expect(firstStop.reason == .disconnected)
        #expect(firstStop.audioPacketCount == 4)
        #expect(firstStop.audioByteCount == 100)
        #expect(firstStop.maxAudioGapMilliseconds == 1_440)
        #expect(firstStop.maxAudioGapAt.map(AppLogger.utcTimestamp) == "2026-12-22T15:43:01.520Z")
        let firstSummary = BridgeAppModel.atvvStreamSummaryLog(
            traceID: 4,
            model: .chromecastVoiceRemote,
            stop: firstStop,
            durationMilliseconds: 4_337,
            batches: 63,
            samples: 30_720,
            enqueueFailures: 0,
            route: "virtual_audio",
            pendingBuffers: 5,
            flush: false,
            audioReady: true,
            audioState: "ok"
        )
        #expect(firstSummary.contains(
            "audio_packets=4 audio_bytes=100 max_audio_gap_ms=1440 max_audio_gap_at=2026-12-22T15:43:01.520Z"
        ))

        // Next session starts with fresh counters and reports nil max gap when < 2 packets arrive.
        clock.advance(to: 2_000)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x06]))
        await flush()
        clock.advance(to: 2_020)
        bridge.simulateAudioPacketForTesting(Data(repeating: 0x55, count: 16))
        bridge.suspendVoiceTransferState()
        await flush()

        #expect(delegate.stops.count == 2)
        let secondStop = delegate.stops[1]
        #expect(secondStop.reason == .systemSuspended)
        #expect(secondStop.sessionID == 6)
        #expect(secondStop.audioPacketCount == 1)
        #expect(secondStop.audioByteCount == 16)
        #expect(secondStop.maxAudioGapMilliseconds == nil)
        #expect(secondStop.maxAudioGapAt == nil)
        let secondSummary = BridgeAppModel.atvvStreamSummaryLog(
            traceID: 5,
            model: .chromecastVoiceRemote,
            stop: secondStop,
            durationMilliseconds: 20,
            batches: 0,
            samples: 0,
            enqueueFailures: 0,
            route: "none",
            pendingBuffers: 0,
            flush: false,
            audioReady: true,
            audioState: "ok"
        )
        #expect(secondSummary.contains(
            "audio_packets=1 audio_bytes=16 max_audio_gap_ms=none max_audio_gap_at=none"
        ))
    }
}
