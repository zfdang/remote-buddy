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
    var pushedChunks: [Data] = []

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

    func startSession(deviceID: AudioDeviceID) -> OSStatus {
        lock.lock()
        startCalls += 1
        lock.unlock()
        return noErr
    }

    func stopSession(deviceID: AudioDeviceID) -> OSStatus {
        lock.lock()
        stopCalls += 1
        lock.unlock()
        return noErr
    }

    func flushSession(deviceID: AudioDeviceID) -> OSStatus {
        lock.lock()
        flushCalls += 1
        lock.unlock()
        return noErr
    }

    func pushPCM48kMonoInt16(deviceID: AudioDeviceID, data: Data) -> OSStatus {
        lock.lock()
        let status = pushStatus
        if status == noErr {
            pushedChunks.append(data)
        }
        lock.unlock()
        return status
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

    @Test func resamplerPreservesLengthSilenceDCAndClamps() {
        #expect(BuddyMicrophoneResampler.silencePCMData(sourceSampleCount: 0).isEmpty)
        #expect(BuddyMicrophoneResampler.silencePCMData(sourceSampleCount: -1).isEmpty)
        let silence = BuddyMicrophoneResampler.silencePCMData(sourceSampleCount: 320)
        #expect(silence.count == 320 * 3 * MemoryLayout<Int16>.size)
        #expect(silence.allSatisfy { $0 == 0 })

        var resampler = BuddyMicrophoneResampler()
        let dc = Array(repeating: Int16(12_345), count: 64)
        let output = resampler.process(dc)
        #expect(output.count == dc.count * 3 * MemoryLayout<Int16>.size)
        let samples = output.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)).map(Int16.init(littleEndian:)) }
        // After the 7-sample FIR warm-up, every output sample must match DC within 1 LSB.
        for sample in samples.dropFirst(24) {
            #expect(abs(Int(sample) - 12_345) <= 1)
        }

        resampler.reset()
        let zeroed = resampler.process([0])
        let zeroSamples = zeroed.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)).map(Int16.init(littleEndian:)) }
        #expect(zeroSamples == [0, 0, 0])

        let extreme = resampler.process(Array(repeating: Int16.max, count: 16))
        let extremeSamples = extreme.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)).map(Int16.init(littleEndian:)) }
        #expect(extremeSamples.count == 48)
        // Windowed sinc filters can have bounded negative ringing during a full-scale step transient,
        // but must never wrap negative near Int16.min or overshoot after settling.
        #expect(extremeSamples.allSatisfy { $0 > -4_000 && $0 <= Int16.max })
        #expect(extremeSamples.dropFirst(24).allSatisfy { abs(Int($0) - Int(Int16.max)) <= 1 })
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
        // First pump pushes 2 chunks (320 lead + 320 lead = 640 source samples = 1920 @ 48k).
        #expect(transport.totalPushedSamples == 640 * 3)

        var drainOutcome: VirtualAudioDrainOutcome?
        output.endSessionAfterDraining(source: "test", maximumDelay: nil) { outcome in
            drainOutcome = outcome
        }

        // Advance through the remaining 320-sample voice chunk and completion window.
        clock.advance(by: 0.045)
        queue.sync { output.pumpPacerOnEngineQueue() }
        #expect(transport.totalPushedSamples == 960 * 3)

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
}
