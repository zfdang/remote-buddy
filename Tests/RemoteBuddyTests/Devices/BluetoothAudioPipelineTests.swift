import Foundation
import Testing
@testable import RemoteBuddy

private final class AudioDeliveries: @unchecked Sendable {
    private let lock = NSLock()
    private var actions: [@MainActor @Sendable () -> Void] = []
    func enqueue(_ action: @escaping @MainActor @Sendable () -> Void) { lock.withLock { actions.append(action) } }
    @MainActor func run() {
        let pending = lock.withLock { let result = actions; actions.removeAll(); return result }
        pending.forEach { $0() }
    }
}

@Suite("Background Bluetooth audio ordering") @MainActor
struct BluetoothAudioPipelineTests {
    @Test func queuedStartAndStopKeepConfigurationBusyUntilDelivery() throws {
        let queue = DispatchQueue(label: "test.audio.busy")
        let deliveries = AudioDeliveries()
        let pipeline = BluetoothAudioPipeline(queue: queue, deliver: { deliveries.enqueue($0) })
        let defaults = EphemeralUserDefaults()
        let model = BridgeAppModel(settings: AppSettings(defaults: defaults))
        let bridge = BluetoothRemoteBridge(settings: model.settings, delegate: model, audioPipeline: pipeline)
        model.connections.bridges[UUID()] = bridge
        #expect(!model.isVoiceConfigurationBusy)
        #expect(pipeline.beginStream {})
        pipeline.endStream {}
        queue.sync {}
        #expect(!pipeline.isStreaming)
        #expect(model.isVoiceConfigurationBusy)
        #expect(model.hasActiveVirtualAudioSource)
        #expect(model.canAcceptNewVoiceSession())
        #expect(model.shouldKeepVirtualAudioActive)
        deliveries.run()
        #expect(!pipeline.hasPendingVoiceWork)
        #expect(!model.isVoiceConfigurationBusy)
        #expect(pipeline.beginStream { Issue.record("Cancelled start delivered") })
        pipeline.endStream { Issue.record("Cancelled stop delivered") }
        queue.sync {}
        pipeline.reset()
        #expect(!model.isVoiceConfigurationBusy)
        deliveries.run()
        #expect(!pipeline.hasPendingVoiceWork)
    }

    @Test func partialTailUsesSameDCFilterAndHistoryAsFullFrames() {
        let queue = DispatchQueue(label: "test.audio.dc-tail")
        let deliveries = AudioDeliveries()
        let pipeline = BluetoothAudioPipeline(queue: queue, deliver: { deliveries.enqueue($0) })
        let bytes = Data(repeating: 0, count: 128 + 32)
        for removeDC in [true, false] {
            var frames: [[Int16]] = []
            #expect(pipeline.beginStream {})
            pipeline.synchronize(predictor: 16_000, stepIndex: 0)
            #expect(pipeline.append(bytes, frameSize: 128, gainDB: 0, removeDC: removeDC) {
                frames.append($0)
            })
            pipeline.endStream(frameSize: 128, gainDB: 0, removeDC: removeDC,
                               onDecoded: { frames.append($0) }, onStop: {})
            queue.sync {}
            deliveries.run()

            let reference = ATVVAudioDecoder()
            reference.beginStream()
            reference.synchronize(predictor: 16_000, stepIndex: 0)
            let continuous = reference.append(bytes, frameSize: bytes.count, frameFormat: .rawADPCM,
                                              gainDB: 0, removeDC: removeDC)
            #expect(frames.map(\.count) == [256, 64])
            #expect(frames.flatMap { $0 } == continuous.first)
        }
    }

    @Test func normalStopDrainsPriorFramesBeforeNextStart() {
        let queue = DispatchQueue(label: "test.audio.order")
        let deliveries = AudioDeliveries()
        let pipeline = BluetoothAudioPipeline(queue: queue, deliver: { deliveries.enqueue($0) })
        var events: [String] = []
        var audio: [[Int16]] = []
        let bytes = Data(repeating: 0x37, count: 120)
        for _ in 0..<2 {
            #expect(pipeline.beginStream { events.append("start") })
            #expect(!pipeline.beginStream { Issue.record("Duplicate start") })
            #expect(pipeline.append(bytes, frameSize: 120, gainDB: 0) { samples in
                events.append("audio"); audio.append(samples)
            })
            pipeline.endStream { events.append("stop") }
        }
        queue.sync {} // only worker computation completes; main delivery remains queued
        #expect(events.isEmpty)
        deliveries.run()
        #expect(events == ["start", "audio", "stop", "start", "audio", "stop"])
        let reference = ATVVAudioDecoder().append(bytes, frameSize: 120, gainDB: 0)
        #expect(audio == reference + reference)
    }

    @Test func connectionResetRejectsAlreadyComputedOldResults() {
        let queue = DispatchQueue(label: "test.audio.cancel")
        let deliveries = AudioDeliveries()
        let pipeline = BluetoothAudioPipeline(queue: queue, deliver: { deliveries.enqueue($0) })
        let bytes = Data([0x12, 0x34, 0x56])
        #expect(pipeline.beginStream { Issue.record("Old start delivered") })
        #expect(pipeline.append(bytes, frameSize: 3, gainDB: 0) { _ in Issue.record("Old audio delivered") })
        queue.sync {}
        pipeline.reset(peripheral: true)
        var results: [[Int16]] = []
        #expect(pipeline.beginStream {})
        #expect(pipeline.append(bytes, frameSize: 3, gainDB: 0) { results.append($0) })
        queue.sync {}
        deliveries.run()
        #expect(results == ATVVAudioDecoder().append(bytes, frameSize: 3, gainDB: 0))
    }

    @Test func backlogIncludesResultsAwaitingMainDeliveryAndResetReclaimsBudget() {
        let queue = DispatchQueue(label: "test.audio.bound")
        let deliveries = AudioDeliveries()
        let pipeline = BluetoothAudioPipeline(queue: queue, maximumPendingBytes: 120, deliver: { deliveries.enqueue($0) })
        let bytes = Data(repeating: 0x11, count: 120)
        #expect(pipeline.beginStream {})
        #expect(pipeline.append(bytes, frameSize: 120, gainDB: 0) { _ in })
        queue.sync {}
        #expect(!pipeline.append(bytes, frameSize: 120, gainDB: 0) { _ in })
        deliveries.run()
        #expect(pipeline.append(bytes, frameSize: 120, gainDB: 0) { _ in })
        pipeline.reset()
        #expect(pipeline.beginStream {})
        #expect(pipeline.append(bytes, frameSize: 120, gainDB: 0) { _ in })
        queue.sync {}
        deliveries.run()
    }

    @Test func staleDeliveryCannotReturnCapacityReservedByTheNewConnection() {
        let queue = DispatchQueue(label: "test.audio.backlog.generation")
        let deliveries = AudioDeliveries()
        let pipeline = BluetoothAudioPipeline(queue: queue, maximumPendingBytes: 120, deliver: deliveries.enqueue)
        let bytes = Data(repeating: 0x11, count: 120)
        #expect(pipeline.beginStream {})
        #expect(pipeline.append(bytes, frameSize: 120, gainDB: 0) { _ in Issue.record("Stale audio delivered") })
        queue.sync {}

        pipeline.reset()
        let workerGate = DispatchSemaphore(value: 0)
        queue.async { workerGate.wait() }
        #expect(pipeline.beginStream {})
        #expect(pipeline.append(bytes, frameSize: 120, gainDB: 0) { _ in })
        deliveries.run()
        #expect(!pipeline.append(bytes, frameSize: 120, gainDB: 0) { _ in })
        workerGate.signal()
        queue.sync {}
        deliveries.run()
        #expect(pipeline.append(bytes, frameSize: 120, gainDB: 0) { _ in })
        queue.sync {}
        deliveries.run()
    }

    @Test func endStreamFlushesResidualPartialFrame() {
        let queue = DispatchQueue(label: "test.audio.tail")
        let deliveries = AudioDeliveries()
        let pipeline = BluetoothAudioPipeline(queue: queue, deliver: { deliveries.enqueue($0) })
        var decodedSamples: [[Int16]] = []
        var stopped = false
        // Send 50 bytes (less than 120 bytes frameSize)
        let bytes = Data(repeating: 0x55, count: 50)
        #expect(pipeline.beginStream {})
        #expect(pipeline.append(bytes, frameSize: 120, gainDB: 0) { decodedSamples.append($0) })
        queue.sync {}
        #expect(pipeline.pendingByteCount == 50)
        pipeline.endStream(frameSize: 120, gainDB: 0, onDecoded: { samples in
            decodedSamples.append(samples)
        }, onStop: {
            stopped = true
        })
        queue.sync {}
        deliveries.run()
        #expect(stopped)
        #expect(decodedSamples.count == 1)
        #expect(decodedSamples.first?.count == 100) // 50 bytes decoded without zero-padding distortion
        #expect(pipeline.pendingByteCount == 0)

        // Second endStream invocation is a no-op and does not decode residual audio again
        var secondStop = false
        pipeline.endStream(frameSize: 120, gainDB: 0, onDecoded: { _ in
            #expect(Bool(false), "Second endStream should not yield decoded samples")
        }, onStop: {
            secondStop = true
        })
        queue.sync {}
        deliveries.run()
        #expect(!secondStop)
    }

    @Test func tailFramePartialDecodingProducesBoundedNonSaturatingSamples() {
        let queue = DispatchQueue(label: "test.audio.tail.saturation")
        let deliveries = AudioDeliveries()
        let pipeline = BluetoothAudioPipeline(queue: queue, deliver: { deliveries.enqueue($0) })
        var decodedSamples: [[Int16]] = []

        // Feed arbitrary partial frame with extreme nibbles
        let pattern = Data([0xFF, 0x00, 0xAA, 0x55, 0x77, 0x88, 0x11, 0xEE, 0x44, 0x99])
        #expect(pipeline.beginStream {})
        #expect(pipeline.append(pattern, frameSize: 120, gainDB: 12) { decodedSamples.append($0) })
        queue.sync {}
        #expect(pipeline.pendingByteCount == pattern.count)

        pipeline.endStream(frameSize: 120, gainDB: 12, onDecoded: { samples in
            decodedSamples.append(samples)
        }, onStop: {})
        queue.sync {}
        deliveries.run()

        #expect(decodedSamples.count == 1)
        guard let samples = decodedSamples.first else {
            Issue.record("Expected tail samples")
            return
        }
        #expect(samples.count == pattern.count * 2)
        let reference = ATVVAudioDecoder().append(pattern, frameSize: pattern.count, gainDB: 12).flatMap { $0 }
        #expect(samples == reference)
        let peak = samples.map { abs(Int32($0)) }.max() ?? 0
        #expect(peak > 0)
        #expect(peak < Int32(Int16.max))
    }

    @Test func g9n9nA0Firmware262ControlAudioSyncPreservesContinuousAudioWhileUnaffectedHardwareResets() throws {
        let raw16k160 = try #require(ATVVCapabilities.parse(Data([0x0B, 0x01, 0x00, 0x02, 0x03, 0x00, 0xA0])))
        let climbFrame = Data(repeating: 0x77, count: 160)
        let probeCycle: [UInt8] = [0x48, 0x84, 0x08]
        let probeFrame = Data((0..<160).map { probeCycle[$0 % probeCycle.count] })
        let zeroSyncFrame16 = Data([0x0A, 0x02, 0x00, 0x10, 0x00, 0x00, 0x00])

        let continuousRef = ATVVAudioDecoder()
        let resetRef = ATVVAudioDecoder()
        for _ in 0..<16 {
            _ = continuousRef.append(climbFrame, frameSize: 160, gainDB: 0)
            _ = resetRef.append(climbFrame, frameSize: 160, gainDB: 0)
        }
        _ = resetRef.synchronize(predictor: 0, stepIndex: 0, frameNumber: 16, ignoreContiguousZeroSync: false)
        let expectedContinuousFrame16 = try #require(continuousRef.append(probeFrame, frameSize: 160, gainDB: 0).first)
        let expectedResetFrame16 = try #require(resetRef.append(probeFrame, frameSize: 160, gainDB: 0).first)
        #expect(expectedContinuousFrame16 != expectedResetFrame16)

        func runThroughBridge(deviceInformation: RemoteDeviceInformation) -> [Int16]? {
            let queue = DispatchQueue(label: "test.audio.zero-sync")
            let deliveries = AudioDeliveries()
            let pipeline = BluetoothAudioPipeline(queue: queue, deliver: { deliveries.enqueue($0) })
            let defaults = EphemeralUserDefaults()
            let model = BridgeAppModel(settings: AppSettings(defaults: defaults))
            let bridge = BluetoothRemoteBridge(settings: model.settings, delegate: model, audioPipeline: pipeline)
            bridge.lifecycle = .ready(1)
            bridge.capabilities = raw16k160
            bridge.capabilitiesConfirmed = true
            bridge.deviceInformation = deviceInformation

            var decodedFrames: [[Int16]] = []
            #expect(pipeline.beginStream {})
            for _ in 0..<16 {
                #expect(pipeline.append(climbFrame, frameSize: 160, gainDB: 0) { decodedFrames.append($0) })
            }
            bridge.handleControl(zeroSyncFrame16)
            #expect(pipeline.append(probeFrame, frameSize: 160, gainDB: 0) { decodedFrames.append($0) })
            queue.sync {}
            deliveries.run()
            return decodedFrames.last
        }

        let a0Info = RemoteDeviceInformation(
            modelNumber: "A0",
            firmwareRevision: "26.2",
            identity: RemoteHIDIdentity(vendorID: 0x18D1, productID: 0x9450),
            hidVersion: 0x0110,
            capabilities: raw16k160
        )
        #expect(runThroughBridge(deviceInformation: a0Info) == expectedContinuousFrame16)

        let a3Info = RemoteDeviceInformation(
            modelNumber: "A3",
            firmwareRevision: "26.5",
            identity: RemoteHIDIdentity(vendorID: 0x18D1, productID: 0x9450),
            hidVersion: 0x011B,
            capabilities: raw16k160
        )
        #expect(runThroughBridge(deviceInformation: a3Info) == expectedResetFrame16)
    }
}
