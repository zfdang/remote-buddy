import CoreAudio
import Foundation
import Testing
@testable import RemoteBuddy

private final class RecordingMockTransport: BuddyMicrophoneTransport, @unchecked Sendable {
    private let lock = NSLock()
    let device: AudioDeviceInfo
    var directSupported = true
    var pushStatus: OSStatus = noErr
    var startCalls = 0
    var stopCalls = 0
    var flushCalls = 0
    var startTokens: [UInt64] = []
    var stopTokens: [UInt64] = []
    var flushTokens: [UInt64] = []
    var pushTokens: [UInt64] = []
    var pushedChunks: [Data] = []
    var mockTelemetry: BuddyMicrophoneTelemetry?

    init(device: AudioDeviceInfo) {
        self.device = device
    }

    func availableDevices() -> [AudioDeviceInfo] { [device] }
    func supportsDirectInjection(deviceID: AudioDeviceID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return directSupported
    }
    func repairAudibility(for device: AudioDeviceInfo) -> VirtualAudioDeviceAudibilityRepairResult { .init() }
    func audibilitySnapshot(for device: AudioDeviceInfo) -> VirtualAudioDeviceAudibilitySnapshot { .init() }
    func routeDiagnostic() -> String { "default_input={none}" }

    func startSession(deviceID: AudioDeviceID, sessionToken: UInt64) -> OSStatus {
        lock.lock()
        startCalls += 1
        startTokens.append(sessionToken)
        lock.unlock()
        return noErr
    }

    func stopSession(deviceID: AudioDeviceID, sessionToken: UInt64) -> OSStatus {
        lock.lock()
        stopCalls += 1
        stopTokens.append(sessionToken)
        lock.unlock()
        return noErr
    }

    func flushSession(deviceID: AudioDeviceID, sessionToken: UInt64) -> OSStatus {
        lock.lock()
        flushCalls += 1
        flushTokens.append(sessionToken)
        lock.unlock()
        return noErr
    }

    func pushPCM16kMonoInt16(deviceID: AudioDeviceID, sessionToken: UInt64, data: Data) -> OSStatus {
        lock.lock()
        let status = pushStatus
        pushTokens.append(sessionToken)
        if status == noErr {
            pushedChunks.append(data)
        }
        lock.unlock()
        return status
    }

    func telemetry(deviceID: AudioDeviceID) -> BuddyMicrophoneTelemetry? {
        lock.lock()
        defer { lock.unlock() }
        return mockTelemetry
    }

    var totalPushedSamples: Int {
        lock.lock()
        defer { lock.unlock() }
        return pushedChunks.reduce(0) { $0 + $1.count / MemoryLayout<Int16>.size }
    }
}

private final class ManualClock: @unchecked Sendable {
    private let lock = NSLock()
    var now: TimeInterval = 10

    func current() -> TimeInterval {
        lock.lock()
        defer { lock.unlock() }
        return now
    }

    func advance(by delta: TimeInterval) {
        lock.lock()
        now += delta
        lock.unlock()
    }
}

private final class ManualFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false

    func set() {
        lock.lock()
        flag = true
        lock.unlock()
    }

    var value: Bool {
        lock.lock()
        defer { lock.unlock() }
        return flag
    }
}

private final class ManualCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    @discardableResult
    func increment() -> Int {
        lock.lock()
        defer { lock.unlock() }
        count += 1
        return count
    }

    var current: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }
}

@Suite("Voice playback capacity")
struct VoicePlaybackCapacityTests {
    @Test func startupCoversTwoLateBatchesWithoutReprimingMidSpeech() {
        var startup = VoicePlaybackStartup()
        let lead = startup.leadSamples(delivery: 1, playback: 0, pending: 0, incoming: 320)
        #expect(lead == 640)
        // A 20 ms first batch plus the lead bridges a second arrival at 55 ms.
        #expect(lead + 320 >= 55 * 16)
        #expect(startup.leadSamples(delivery: 1, playback: 0, pending: 0, incoming: 320) == 0)
        #expect(startup.leadSamples(delivery: 1, playback: 1, pending: 0, incoming: 320) == 640)
        #expect(startup.leadSamples(delivery: 2, playback: 1, pending: 320, incoming: 320) == 320)
        #expect(startup.leadSamples(delivery: 3, playback: 1, pending: 0, incoming: 640) == 320)
        #expect(startup.leadSamples(delivery: 4, playback: 1, pending: 0, incoming: 960) == 0)
        // A pre-roll that already covers the lead must not re-prime on the first live batch.
        #expect(startup.leadSamples(delivery: 4, playback: 1, pending: 0, incoming: 320) == 0)
        #expect(startup.leadSamples(delivery: 5, playback: 1, pending: 0, incoming: 80_000) == 0)
    }

    @Test func burstAndDriftCannotExceedHalfASecond() {
        #expect(VoicePlaybackQueueCapacity.admits(pending: 0, incoming: 8_000))
        #expect(!VoicePlaybackQueueCapacity.admits(pending: 8_000, incoming: 1))
        #expect(!VoicePlaybackQueueCapacity.admits(pending: 0, incoming: Int.max))
        #expect(!VoicePlaybackQueueCapacity.admits(pending: Int.max, incoming: 320))
        #expect(!VoicePlaybackQueueCapacity.admits(pending: 0, incoming: 0))
        #expect(VoicePlaybackQueueCapacity.admits(pending: 7_680, incoming: 320))
        #expect(!VoicePlaybackQueueCapacity.admits(pending: 7_681, incoming: 320))
        // Playback makes room again without tearing down the engine/session.
        #expect(VoicePlaybackQueueCapacity.admits(pending: 7_360, incoming: 320))
    }
    @Test func preRollHasASeparateBoundWithoutExpandingTheLiveQueue() {
        #expect(VoicePlaybackQueueCapacity.admits(pending: 0, incoming: 80_000, isPreRoll: true))
        #expect(!VoicePlaybackQueueCapacity.admits(pending: 0, incoming: 80_001, isPreRoll: true))
        #expect(VoicePlaybackQueueCapacity.admits(pending: 80_000, incoming: 8_000, pendingPreRoll: 80_000))
        #expect(!VoicePlaybackQueueCapacity.admits(pending: 88_000, incoming: 1, pendingPreRoll: 80_000))
        #expect(!VoicePlaybackQueueCapacity.admits(pending: 80_000, incoming: 1, pendingPreRoll: 80_000, isPreRoll: true))
        #expect(VoicePlaybackQueueCapacity.admits(pending: 87_680, incoming: 320, pendingPreRoll: 80_000))
        #expect(!VoicePlaybackQueueCapacity.admits(pending: 0, incoming: Int.max, isPreRoll: true))
    }

    @Test func consumingPreRollMakesRoomForLiveSpeechWithoutDroppingIt() {
        var pending = 80_000
        var preRoll = 80_000
        let reserved = 80_000
        for _ in 0..<10 {
            #expect(VoicePlaybackQueueCapacity.admits(pending: pending, incoming: 8_000,
                pendingPreRoll: preRoll, preRollBudget: reserved))
            pending += 8_000
            // One pre-roll chunk finishes every half second. Live arrivals must
            // retain the same room even though pending-preRoll remains unchanged.
            pending -= 8_000
            preRoll = max(0, preRoll - 8_000)
        }
        #expect(preRoll == 0)
        #expect(VoicePlaybackQueueCapacity.admits(pending: pending, incoming: 8_000,
            preRollBudget: reserved))
        #expect(!VoicePlaybackQueueCapacity.admits(pending: 88_000, incoming: 1, preRollBudget: reserved))
    }

    @Test(arguments: [12_000, 32_000, 80_000]) func preRollChunksPreserveEverySampleInOrder(count: Int) {
        let samples = (0..<count).map { Int16($0 % 32_767) }
        let chunks = VoicePlaybackQueueCapacity.chunks(samples)
        #expect(chunks.allSatisfy { !$0.isEmpty && $0.count <= 320 })
        #expect(chunks.flatMap { $0 } == samples)
    }

    @Test(arguments: [12_480, 12_720, 80_000])
    func preRollPlaybackCallbackLatencyDoesNotRejectLiveSpeech(count: Int) {
        // Reproduce the observed ~0.78-s startup backlog, 15-ms live packets,
        // and a 60-ms delay before dataPlayedBack reports reusable capacity.
        // With half-second chunks this rejects four consecutive live packets.
        let latency = 960
        var pending = count
        var preRoll = count
        var playbackEnd = 0
        var completions: [(at: Int, samples: Int, preRoll: Bool)] = []
        for chunk in VoicePlaybackQueueCapacity.chunks(Array(repeating: Int16(0), count: count)) {
            playbackEnd += chunk.count
            completions.append((playbackEnd + latency, chunk.count, true))
        }
        var rejected = 0
        var receivedLive = 0
        var scheduledLive = 0
        for arrival in stride(from: 240, through: count + 32_000, by: 240) {
            for completed in completions where completed.at <= arrival {
                pending -= completed.samples
                if completed.preRoll { preRoll -= completed.samples }
            }
            completions.removeAll { $0.at <= arrival }
            receivedLive += 240
            guard VoicePlaybackQueueCapacity.admits(pending: pending, incoming: 240,
                pendingPreRoll: preRoll, preRollBudget: count) else {
                rejected += 1
                continue
            }
            pending += 240
            scheduledLive += 240
            playbackEnd = max(playbackEnd, arrival) + 240
            completions.append((playbackEnd + latency, 240, false))
            #expect(pending <= VoicePlaybackQueueCapacity.maximumSamples + count)
        }
        #expect(rejected == 0)
        #expect(scheduledLive == receivedLive)
        #expect(pending == completions.reduce(0) { $0 + $1.samples })
    }

    @Test func pendingAudioStartBufferPreservesInitialPCMAcrossRetryWindowAndReportsOverflow() {
        let pending = BluetoothPendingAudioStart()
        let deviceID = UUID()
        _ = pending.begin(for: deviceID)

        // Simulate 2.6 seconds of 16 kHz audio across two start attempts (41,728 samples).
        let firstAttempt = (0..<21_000).map { Int16($0 % 30_000) }
        let retryAttempt = (21_000..<41_728).map { Int16($0 % 30_000) }

        let r1 = pending.appendPreservingOrder(firstAttempt)
        let r2 = pending.appendPreservingOrder(retryAttempt)
        #expect(r1 == (accepted: true, overflowSamples: 0))
        #expect(r2 == (accepted: true, overflowSamples: 0))
        #expect(pending.drain() == firstAttempt + retryAttempt)

        // Verify overflow reports exact excess without silently dropping leading audio.
        _ = pending.begin(for: deviceID)
        let exact = Array(repeating: Int16(7), count: BluetoothPendingAudioStart.startupBufferSampleCount)
        #expect(pending.appendPreservingOrder(exact) == (accepted: true, overflowSamples: 0))
        #expect(pending.appendPreservingOrder([1, 2, 3]) == (accepted: true, overflowSamples: 3))
    }

    @Test func pcmPayloadEncodesLittleEndianInt16AndSilenceDirectly() {
        #expect(BuddyMicrophonePCMPayload.encode(samples: []).isEmpty)
        #expect(BuddyMicrophonePCMPayload.silence(frameCount: 0).isEmpty)
        #expect(BuddyMicrophonePCMPayload.silence(frameCount: -1).isEmpty)
        let silence = BuddyMicrophonePCMPayload.silence(frameCount: 320)
        #expect(silence.count == 320 * MemoryLayout<Int16>.size)
        #expect(silence.allSatisfy { $0 == 0 })

        let input: [Int16] = [0, 1, -1, 12_345, -12_345, Int16.max, Int16.min]
        let encoded = BuddyMicrophonePCMPayload.encode(samples: input)
        #expect(encoded.count == input.count * MemoryLayout<Int16>.size)
        let decoded = encoded.withUnsafeBytes {
            Array($0.bindMemory(to: Int16.self)).map(Int16.init(littleEndian:))
        }
        #expect(decoded == input)
    }

    @Test func directTransportRejectsUnsupportedDriverAndCompletesPacedDrain() async {
        let device = AudioDeviceInfo(
            id: 42,
            uid: BuddyMicrophoneDevicePolicy.deviceUID,
            name: BuddyMicrophoneDevicePolicy.deviceName
        )
        let transport = RecordingMockTransport(device: device)
        let clock = ManualClock()
        let queue = DispatchQueue(label: "test.audio.output.direct-transport")
        let output = VirtualAudioOutput(
            logger: { _ in },
            uptime: { clock.current() },
            engineQueue: queue,
            transport: transport
        )

        transport.directSupported = false
        let rejected = await withCheckedContinuation { continuation in
            output.configureAsync(deviceUID: device.uid) { continuation.resume(returning: $0) }
        }
        #expect(!rejected)
        #expect(transport.startCalls == 0)

        transport.directSupported = true
        let ready = await withCheckedContinuation { continuation in
            output.configureAsync(deviceUID: device.uid) { continuation.resume(returning: $0) }
        }
        #expect(ready)
        #expect(transport.startCalls == 1)

        #expect(output.enqueue(samples: Array(repeating: 1000, count: 320), deliveryGeneration: 1))
        queue.sync {}
        // First pump pushes 2 chunks (320 lead + 320 lead = 640 source samples @ 16k).
        #expect(transport.totalPushedSamples == 640)

        var drainOutcome: VirtualAudioDrainOutcome?
        output.endSessionAfterDraining(source: "test", maximumDelay: nil) { outcome in
            drainOutcome = outcome
        }

        // Advance through the remaining 320-sample voice chunk and completion window.
        clock.advance(by: 0.045)
        queue.sync { output.pumpPacerOnEngineQueue() }
        #expect(transport.totalPushedSamples == 960)

        clock.advance(by: 0.040)
        queue.sync { output.pumpPacerOnEngineQueue() }
        #expect(drainOutcome == .normal)
        #expect(output.pendingPlaybackDuration == 0)

        output.flushPlayer()
        queue.sync {}
        #expect(transport.flushCalls == 1)

        transport.pushStatus = kAudioHardwareUnspecifiedError
        let configChanged = ManualFlag()
        output.onConfigurationChange = { configChanged.set() }
        #expect(output.enqueue(samples: Array(repeating: 500, count: 320), deliveryGeneration: 2))
        queue.sync {}
        #expect(configChanged.value)
        #expect(!output.isReadyForVoicePlayback)
        #expect(transport.stopCalls == 1)
    }

    @Test func pacerLeadAheadCapIgnoresFloatingPointRoundingAtNonZeroUptimes() async {
        let device = AudioDeviceInfo(
            id: 42,
            uid: BuddyMicrophoneDevicePolicy.deviceUID,
            name: BuddyMicrophoneDevicePolicy.deviceName
        )
        for startingUptime in [10.0, 100.0, 100_000.0] {
            let transport = RecordingMockTransport(device: device)
            let clock = ManualClock()
            clock.now = startingUptime
            let queue = DispatchQueue(label: "test.audio.output.pacer-epsilon.\(startingUptime)")
            let output = VirtualAudioOutput(
                logger: { _ in },
                uptime: { clock.current() },
                engineQueue: queue,
                transport: transport
            )
            let ready = await withCheckedContinuation { continuation in
                output.configureAsync(deviceUID: device.uid) { continuation.resume(returning: $0) }
            }
            #expect(ready)

            #expect(output.enqueue(samples: Array(repeating: 1000, count: 320), deliveryGeneration: 1))
            queue.sync {}
            #expect(transport.totalPushedSamples == 640)

            // Simulate pacer timer ticks firing before the clock advances.
            queue.sync { output.pumpPacerOnEngineQueue() }
            #expect(transport.totalPushedSamples == 640)
            queue.sync { output.pumpPacerOnEngineQueue() }
            #expect(transport.totalPushedSamples == 640)

            clock.advance(by: 0.020)
            queue.sync { output.pumpPacerOnEngineQueue() }
            #expect(transport.totalPushedSamples == 960)

            output.flushPlayer()
            queue.sync {}
        }
    }

    @Test func lateStartMustNotStopNewSession() async {
        final class LateSuccessTransport: BuddyMicrophoneTransport, @unchecked Sendable {
            let device: AudioDeviceInfo
            private let gate: DispatchSemaphore
            private let attempts = ManualCounter()
            let stopped = DispatchSemaphore(value: 0)

            init(device: AudioDeviceInfo, gate: DispatchSemaphore) {
                self.device = device
                self.gate = gate
            }

            func availableDevices() -> [AudioDeviceInfo] { [device] }
            func supportsDirectInjection(deviceID: AudioDeviceID) -> Bool { true }
            func repairAudibility(for device: AudioDeviceInfo) -> VirtualAudioDeviceAudibilityRepairResult { .init() }
            func audibilitySnapshot(for device: AudioDeviceInfo) -> VirtualAudioDeviceAudibilitySnapshot { .init() }
            func routeDiagnostic() -> String { "default_input={none}" }

            func startSession(deviceID: AudioDeviceID, sessionToken: UInt64) -> OSStatus {
                if attempts.increment() == 1 {
                    _ = gate.wait(timeout: .now() + 5)
                }
                return noErr
            }

            func stopSession(deviceID: AudioDeviceID, sessionToken: UInt64) -> OSStatus {
                stopped.signal()
                return noErr
            }

            func flushSession(deviceID: AudioDeviceID, sessionToken: UInt64) -> OSStatus { noErr }
            func pushPCM16kMonoInt16(deviceID: AudioDeviceID, sessionToken: UInt64, data: Data) -> OSStatus { noErr }
            var attemptCount: Int { attempts.current }
            func didStop() -> Bool { stopped.wait(timeout: .now() + 0.3) == .success }
        }

        let device = AudioDeviceInfo(
            id: 99,
            uid: BuddyMicrophoneDevicePolicy.deviceUID,
            name: BuddyMicrophoneDevicePolicy.deviceName
        )
        let gate = DispatchSemaphore(value: 0)
        let transport = LateSuccessTransport(device: device, gate: gate)
        let output = VirtualAudioOutput(
            logger: { _ in },
            engineStartCoordinator: AudioEngineStartCoordinator(timeout: 0.12),
            transport: transport
        )
        let ok = await withCheckedContinuation { continuation in
            output.configureAsync(deviceUID: device.uid) { continuation.resume(returning: $0) }
        }
        #expect(ok)
        #expect(transport.attemptCount == 2)
        gate.signal()
        #expect(!transport.didStop(), "late cleanup must not stop the accepted retry session")
        #expect(output.isReadyForVoicePlayback)
    }

    @Test func lastWriteMustNotDrainImmediatelyAfterStalledHALWrite() async {
        final class StallingWriteTransport: BuddyMicrophoneTransport, @unchecked Sendable {
            let device: AudioDeviceInfo
            let writes = ManualCounter()
            let clock: ManualClock

            init(device: AudioDeviceInfo, clock: ManualClock) {
                self.device = device
                self.clock = clock
            }

            func availableDevices() -> [AudioDeviceInfo] { [device] }
            func supportsDirectInjection(deviceID: AudioDeviceID) -> Bool { true }
            func repairAudibility(for device: AudioDeviceInfo) -> VirtualAudioDeviceAudibilityRepairResult { .init() }
            func audibilitySnapshot(for device: AudioDeviceInfo) -> VirtualAudioDeviceAudibilitySnapshot { .init() }
            func routeDiagnostic() -> String { "default_input={none}" }
            func startSession(deviceID: AudioDeviceID, sessionToken: UInt64) -> OSStatus { noErr }
            func stopSession(deviceID: AudioDeviceID, sessionToken: UInt64) -> OSStatus { noErr }
            func flushSession(deviceID: AudioDeviceID, sessionToken: UInt64) -> OSStatus { noErr }
            func pushPCM16kMonoInt16(deviceID: AudioDeviceID, sessionToken: UInt64, data: Data) -> OSStatus {
                if writes.increment() == 3 {
                    // Simulate an 80 ms synchronous HAL stall before the final 20 ms block is accepted.
                    clock.advance(by: 0.080)
                }
                return noErr
            }
        }

        let device = AudioDeviceInfo(
            id: 99,
            uid: BuddyMicrophoneDevicePolicy.deviceUID,
            name: BuddyMicrophoneDevicePolicy.deviceName
        )
        let clock = ManualClock()
        let transport = StallingWriteTransport(device: device, clock: clock)
        let queue = DispatchQueue(label: "test.audio.pacing.stall")
        let output = VirtualAudioOutput(
            logger: { _ in },
            uptime: { clock.current() },
            engineQueue: queue,
            transport: transport
        )
        let ok = await withCheckedContinuation { continuation in
            output.configureAsync(deviceUID: device.uid) { continuation.resume(returning: $0) }
        }
        #expect(ok)
        #expect(output.enqueue(samples: Array(repeating: 500, count: 960), deliveryGeneration: 1))
        queue.sync {}
        #expect(transport.writes.current == 2)
        let completions = ManualCounter()
        output.endSessionAfterDraining(source: "test", maximumDelay: nil) { _ in completions.increment() }
        clock.advance(by: 0.025)
        queue.sync {
            output.pumpPacerOnEngineQueue() // last 20 ms accepted at t+105 ms
            output.pumpPacerOnEngineQueue() // still at t+105 ms
        }
        #expect(transport.writes.current == 3)
        #expect(output.pendingPlaybackDuration > 0)
        #expect(completions.current == 0)
        clock.advance(by: 0.025)
        queue.sync { output.pumpPacerOnEngineQueue() }
        #expect(completions.current == 1)
    }

    @Test func pendingPlaybackDurationIncludesStartupLeadWithoutChangingVoiceCounters() {
        let queue = DispatchQueue(label: "test.audio.output.startup-lead")
        queue.suspend()
        var output: VirtualAudioOutput? = VirtualAudioOutput(logger: { _ in }, engineQueue: queue)
        defer {
            output = nil
            queue.resume()
            queue.sync {}
        }
        guard let output else { return }

        let device = AudioDeviceInfo(
            id: 1,
            uid: "buddy-mic-output",
            name: "BuddyMic Output"
        )
        output.simulateReadyForTesting(device: device)

        let accepted = output.enqueue(samples: Array(repeating: 100, count: 320), deliveryGeneration: 1)
        #expect(accepted)
        #expect(output.pendingPlaybackDuration == Double(320 + 640) / 16_000)

        let snapshot = output.diagnosticSnapshot()
        #expect(snapshot.pendingBuffers == 1)
        #expect(snapshot.pendingSamples == 320)
        #expect(snapshot.counters.scheduledSamples == 320)

        output.scheduledStartupLeadDidFinish(sampleCount: 640, generation: output.playbackGeneration)
        #expect(output.pendingPlaybackDuration == Double(320) / 16_000)

        output.scheduledVoiceBufferDidFinish(
            sampleCount: 320,
            generation: output.playbackGeneration,
            deliveryGeneration: 1
        )
        #expect(output.pendingPlaybackDuration == 0)

        let secondAccepted = output.enqueue(samples: Array(repeating: 100, count: 320), deliveryGeneration: 2)
        #expect(secondAccepted)
        #expect(output.pendingPlaybackDuration == Double(320 + 640) / 16_000)

        output.flushPlayer()
        #expect(output.pendingPlaybackDuration == 0)
    }

    @Test func driverTelemetryRefreshesWhenBuffersDrainWithoutDrainWaiterAndAfterFlush() async {
        let device = AudioDeviceInfo(
            id: 42,
            uid: BuddyMicrophoneDevicePolicy.deviceUID,
            name: BuddyMicrophoneDevicePolicy.deviceName
        )
        let transport = RecordingMockTransport(device: device)
        transport.mockTelemetry = BuddyMicrophoneTelemetry(
            sessionToken: 1,
            acceptedFrames: 0,
            consumedFrames: 0,
            droppedFrames: 0,
            unheardFrames: 0,
            sessionActive: true,
            readerActive: false
        )
        let clock = ManualClock()
        let queue = DispatchQueue(label: "test.audio.output.telemetry-refresh")
        let output = VirtualAudioOutput(
            logger: { _ in },
            uptime: { clock.current() },
            engineQueue: queue,
            transport: transport
        )

        let ready = await withCheckedContinuation { continuation in
            output.configureAsync(deviceUID: device.uid) { continuation.resume(returning: $0) }
        }
        #expect(ready)
        #expect(output.diagnosticSnapshot().driverTelemetry?.unheardFrames == 0)

        #expect(output.enqueue(samples: Array(repeating: 1000, count: 320), deliveryGeneration: 1))
        queue.sync {}
        transport.mockTelemetry = BuddyMicrophoneTelemetry(
            sessionToken: 1,
            acceptedFrames: 0,
            consumedFrames: 0,
            droppedFrames: 0,
            unheardFrames: 960,
            sessionActive: true,
            readerActive: false
        )

        // Drain completes before any endSessionAfterDraining waiter is attached.
        clock.advance(by: 0.045)
        queue.sync { output.pumpPacerOnEngineQueue() }
        clock.advance(by: 0.040)
        queue.sync { output.pumpPacerOnEngineQueue() }

        #expect(output.pendingPlaybackDuration == 0)
        #expect(output.diagnosticSnapshot().driverTelemetry?.unheardFrames == 960)

        // Flushing the session resets counters in the driver and refreshes cached telemetry.
        transport.mockTelemetry = BuddyMicrophoneTelemetry(
            sessionToken: 1,
            acceptedFrames: 0,
            consumedFrames: 0,
            droppedFrames: 0,
            unheardFrames: 0,
            sessionActive: true,
            readerActive: true
        )
        output.flushPlayer()
        queue.sync {}
        #expect(output.diagnosticSnapshot().driverTelemetry?.unheardFrames == 0)
        #expect(output.diagnosticSnapshot().driverTelemetry?.readerActive == true)
    }

    @Test func driverTailDrainWaitsOnlyWhileActiveReaderHasQueuedFramesAndRespectsTimeout() async {
        let device = AudioDeviceInfo(
            id: 42,
            uid: BuddyMicrophoneDevicePolicy.deviceUID,
            name: BuddyMicrophoneDevicePolicy.deviceName
        )
        let transport = RecordingMockTransport(device: device)
        let clock = ManualClock()
        let queue = DispatchQueue(label: "test.audio.output.driver-tail-drain")
        var logs: [String] = []
        let logLock = NSLock()
        let output = VirtualAudioOutput(
            logger: { message in
                logLock.lock()
                logs.append(message)
                logLock.unlock()
            },
            uptime: { clock.current() },
            engineQueue: queue,
            transport: transport
        )

        let ready = await withCheckedContinuation { continuation in
            output.configureAsync(deviceUID: device.uid) { continuation.resume(returning: $0) }
        }
        #expect(ready)

        // 1. Active reader with 256 queued frames delays drain completion until consumedFrames catches up.
        transport.mockTelemetry = BuddyMicrophoneTelemetry(
            sessionToken: 1,
            acceptedFrames: 960,
            consumedFrames: 704,
            droppedFrames: 0,
            unheardFrames: 0,
            sessionActive: true,
            readerActive: true
        )
        #expect(output.enqueue(samples: Array(repeating: 1000, count: 320), deliveryGeneration: 1))
        queue.sync {}
        let firstDone = ManualCounter()
        output.endSessionAfterDraining(source: "test-queued", maximumDelay: nil) { _ in firstDone.increment() }
        clock.advance(by: 0.045)
        queue.sync { output.pumpPacerOnEngineQueue() }
        clock.advance(by: 0.040)
        queue.sync { output.pumpPacerOnEngineQueue() }
        #expect(output.pendingPlaybackDuration == 0)
        #expect(firstDone.current == 0)

        transport.mockTelemetry = BuddyMicrophoneTelemetry(
            sessionToken: 1,
            acceptedFrames: 960,
            consumedFrames: 960,
            droppedFrames: 0,
            unheardFrames: 0,
            sessionActive: true,
            readerActive: true
        )
        clock.advance(by: 0.020)
        queue.sync { output.pumpPacerOnEngineQueue() }
        #expect(firstDone.current == 1)

        // 2. Inactive reader (no input client) completes immediately with zero extra wait.
        transport.mockTelemetry = BuddyMicrophoneTelemetry(
            sessionToken: 1,
            acceptedFrames: 0,
            consumedFrames: 0,
            droppedFrames: 0,
            unheardFrames: 960,
            sessionActive: true,
            readerActive: false
        )
        #expect(output.enqueue(samples: Array(repeating: 1000, count: 320), deliveryGeneration: 2))
        queue.sync {}
        let secondDone = ManualCounter()
        output.endSessionAfterDraining(source: "test-no-reader", maximumDelay: nil) { _ in secondDone.increment() }
        clock.advance(by: 0.045)
        queue.sync { output.pumpPacerOnEngineQueue() }
        clock.advance(by: 0.040)
        queue.sync { output.pumpPacerOnEngineQueue() }
        #expect(secondDone.current == 1)

        // 3. Stalled reader hits maxDriverDrainWaitSeconds and completes instead of hanging.
        transport.mockTelemetry = BuddyMicrophoneTelemetry(
            sessionToken: 1,
            acceptedFrames: 960,
            consumedFrames: 704,
            droppedFrames: 0,
            unheardFrames: 0,
            sessionActive: true,
            readerActive: true
        )
        #expect(output.enqueue(samples: Array(repeating: 1000, count: 320), deliveryGeneration: 3))
        queue.sync {}
        let thirdDone = ManualCounter()
        output.endSessionAfterDraining(source: "test-stalled", maximumDelay: nil) { _ in thirdDone.increment() }
        clock.advance(by: 0.045)
        queue.sync { output.pumpPacerOnEngineQueue() }
        clock.advance(by: 0.040)
        queue.sync { output.pumpPacerOnEngineQueue() }
        #expect(thirdDone.current == 0)
        clock.advance(by: VirtualAudioOutput.maxDriverDrainWaitSeconds + 0.010)
        queue.sync { output.pumpPacerOnEngineQueue() }
        #expect(thirdDone.current == 1)

        logLock.lock()
        let capturedLogs = logs
        logLock.unlock()
        #expect(capturedLogs.contains { $0.contains("AUDIO DRAIN") && $0.contains("driver_queued=0") })
        #expect(capturedLogs.contains { $0.contains("AUDIO DRAIN") && $0.contains("driver_drain_timeout") })
    }

    @Test func trailingSilenceDelaysDrainAndPushesZeroFramesWithoutChangingVoiceCounters() async {
        let device = AudioDeviceInfo(
            id: 42,
            uid: BuddyMicrophoneDevicePolicy.deviceUID,
            name: BuddyMicrophoneDevicePolicy.deviceName
        )
        let transport = RecordingMockTransport(device: device)
        let clock = ManualClock()
        let queue = DispatchQueue(label: "test.audio.output.trailing-silence")
        var logs: [String] = []
        let logLock = NSLock()
        let output = VirtualAudioOutput(
            logger: { message in
                logLock.lock()
                logs.append(message)
                logLock.unlock()
            },
            uptime: { clock.current() },
            engineQueue: queue,
            transport: transport
        )

        let ready = await withCheckedContinuation { continuation in
            output.configureAsync(deviceUID: device.uid) { continuation.resume(returning: $0) }
        }
        #expect(ready)

        // 1. Voice chunk still in flight when drain starts with trailing silence.
        #expect(output.enqueue(samples: Array(repeating: 1000, count: 320), deliveryGeneration: 1))
        queue.sync {}
        let firstDone = ManualCounter()
        output.endSessionAfterDraining(
            source: "voice_hold",
            maximumDelay: nil,
            trailingSilenceDuration: VirtualAudioOutput.voiceStopTrailingSilenceDuration
        ) { _ in
            firstDone.increment()
        }
        queue.sync {}

        // After voice chunk (640 lead + 320 voice = 60 ms) finishes, trailing silence keeps drain open.
        clock.advance(by: 0.045)
        queue.sync { output.pumpPacerOnEngineQueue() }
        clock.advance(by: 0.040)
        queue.sync { output.pumpPacerOnEngineQueue() }
        #expect(firstDone.current == 0)
        #expect(output.diagnosticSnapshot(deliveryGeneration: 1).pendingSamples == 0)
        #expect(output.diagnosticSnapshot(deliveryGeneration: 1).counters.playedSamples == 320)

        // Step the 20 ms pacer through the 160 ms trailing silence window.
        for _ in 0..<12 {
            clock.advance(by: 0.020)
            queue.sync { output.pumpPacerOnEngineQueue() }
        }
        #expect(firstDone.current == 1)
        #expect(output.pendingPlaybackDuration == 0)
        let expectedTrailingSamples = Int((VirtualAudioOutput.voiceStopTrailingSilenceDuration * 16_000).rounded())
        #expect(transport.totalPushedSamples == 640 + 320 + expectedTrailingSamples)
        let snapshot1 = output.diagnosticSnapshot(deliveryGeneration: 1)
        #expect(snapshot1.counters.scheduledSamples == 320)
        #expect(snapshot1.counters.playedSamples == 320)
        #expect(snapshot1.counters.interruptedSamples == 0)

        // Verify the final trailing chunks pushed to the driver are pure silence.
        let trailingChunks = transport.pushedChunks.suffix(expectedTrailingSamples / 320)
        #expect(trailingChunks.allSatisfy { chunk in chunk.allSatisfy { $0 == 0 } })

        // 2. Voice buffers already drained before stop arrives: trailing silence still delays completion.
        let pushedBeforeSecond = transport.totalPushedSamples
        let secondDone = ManualCounter()
        output.endSessionAfterDraining(
            source: "voice_tap",
            maximumDelay: nil,
            trailingSilenceDuration: VirtualAudioOutput.voiceStopTrailingSilenceDuration
        ) { _ in
            secondDone.increment()
        }
        queue.sync {}
        #expect(secondDone.current == 0)
        for _ in 0..<12 {
            clock.advance(by: 0.020)
            queue.sync { output.pumpPacerOnEngineQueue() }
        }
        #expect(secondDone.current == 1)
        #expect(transport.totalPushedSamples == pushedBeforeSecond + expectedTrailingSamples)

        logLock.lock()
        let capturedLogs = logs
        logLock.unlock()
        #expect(capturedLogs.contains { $0.contains("AUDIO DRAIN") && $0.contains("trailing_silence_ms=160") })
    }
}
