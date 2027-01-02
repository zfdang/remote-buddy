import Foundation
import Testing
@testable import RemoteBuddy

@Suite("ATVV protocol")
struct ATVVProtocolTests {
    @Test func controlDiagnosticsKeepKnownPayloadsAndExcludeUnknownBytesOrSamples() {
        #expect(ATVVProtocol.inboundControlDiagnostic([0x04, 0x01, 0x02, 0x03])?.contains("payload=04 01 02 03") == true)
        #expect(ATVVProtocol.inboundControlDiagnostic([0x08])?.contains("payload=08") == true)
        #expect(ATVVProtocol.inboundControlDiagnostic([0x04, 0x01, 0x02, 0x03, 0xDE, 0xAD]) ==
            "opcode=0x04 bytes=6 payload=unclassified")
        #expect(ATVVProtocol.inboundControlDiagnostic([0x08, 0xDE, 0xAD]) ==
            "opcode=0x08 bytes=3 payload=unclassified")
        #expect(ATVVProtocol.inboundControlDiagnostic([0xFF, 0xDE, 0xAD]) ==
            "opcode=0xFF bytes=3 payload=unclassified")
        #expect(ATVVProtocol.inboundControlDiagnostic([0x0A, 0, 0, 42, 0xDE, 0xAD, 6]) == nil)
        // A3 / 26.5 CAPS_RESP is 10 bytes (#370).
        #expect(ATVVProtocol.inboundControlDiagnostic([0x0B, 0x01, 0x00, 0x02, 0x03, 0x00, 0xF0, 0x01, 0x00, 0x1A]) ==
            "opcode=0x0B bytes=10 payload=0B 01 00 02 03 00 F0 01 00 1A")
    }

    @Test func invalidFrameSizesCannotStartOrAccumulateAudio() {
        for size in [513, 65_535] {
            let bytes: [UInt8] = [0x0B, 1, 0, 2, 3, UInt8(size >> 8), UInt8(size & 255)]
            #expect(ATVVCapabilities.parse(Data(bytes)).map { ATVVProtocol.supportsFrameSize($0.frameSize) } == false)
            var accumulator = FrameAccumulator()
            #expect(accumulator.append(Data(repeating: 1, count: 4_000), frameSize: size).isEmpty)
            #expect(accumulator.pending.isEmpty)
        }
        for size in [0, 1, 512] {
            let bytes: [UInt8] = [0x0B, 1, 0, 2, 3, UInt8(size >> 8), UInt8(size & 255)]
            #expect(ATVVCapabilities.parse(Data(bytes))?.frameSize == (size == 0 ? 120 : size))
        }
    }

    @Test func parsesVersionOneCapabilities() {
        let data = Data([0x0B, 0x01, 0x00, 0x02, 0x03, 0x00, 0x78])
        let capabilities = ATVVCapabilities.parse(data)

        #expect(capabilities?.version == 0x0100)
        #expect(capabilities?.selectedCodec == 0x02)
        #expect(capabilities?.sampleRate == 16_000)
        #expect(capabilities?.frameSize == 120)
    }

    @Test func acceptsLegacyCodecLayoutAdvertisedAsVersionOne() {
        let data = Data([0x0B, 0x01, 0x00, 0x00, 0x02, 0x00, 0x78, 0x00, 0x00])
        let capabilities = ATVVCapabilities.parse(data)

        #expect(capabilities?.selectedCodec == 0x02)
        #expect(capabilities?.interaction == 0x03)
    }

    @Test func rejectsMalformedCapabilities() {
        #expect(ATVVCapabilities.parse(Data()) == nil)
        #expect(ATVVCapabilities.parse(Data([0x0B, 0x01])) == nil)
        #expect(ATVVCapabilities.parse(Data([0x00, 0x01, 0x00, 0x02, 3, 0, 120])) == nil)
    }

    @Test func versionSpecificMicrophoneCommands() {
        #expect(ATVVProtocol.microphoneOpen(version: 0x0100, codec: 0x02) == Data([0x0C, 0x00]))
        #expect(ATVVProtocol.microphoneOpen(version: 0x0100, codec: 0x02, mode: .capture) == Data([0x0C, 0x01]))
        #expect(ATVVProtocol.microphoneOpen(version: 0x0001, codec: 0x02) == Data([0x0C, 0x00, 0x02]))
        #expect(ATVVProtocol.microphoneClose(version: 0x0100, sessionID: 7) == Data([0x0D, 0x07]))
        #expect(ATVVProtocol.microphoneClose(version: 0x0001, sessionID: 7) == Data([0x0D]))
        #expect(ATVVProtocol.microphoneExtend(version: 0x0100, sessionID: 7) == Data([0x0E, 0x07]))
        #expect(ATVVProtocol.microphoneExtend(version: 0x0001, sessionID: 7) == nil)
    }

    @Test func audioRateGateAccepts16kHzAnd8kHzOnly() {
        #expect(ATVVProtocol.supportsAudio(sampleRate: 16_000))
        #expect(ATVVProtocol.supportsAudio(sampleRate: 8_000))
        #expect(!ATVVProtocol.supportsAudio(sampleRate: 44_100))
        #expect(!ATVVProtocol.supportsAudio(sampleRate: 0))
    }

    @Test func decoderUsesHighNibbleBeforeLowNibble() {
        let decoder = IMAADPCMDecoder()
        #expect(decoder.decode(Data([0x11])) == [1, 2])

        decoder.reset()
        #expect(decoder.decode(Data([0x7F])) == [11, -19])
    }

    @Test func decoderClampsState() {
        let decoder = IMAADPCMDecoder()
        decoder.reset(predictor: 100_000, stepIndex: 1_000)
        #expect(decoder.predictor == 32_767)
        #expect(decoder.stepIndex == 88)
    }

    @Test func postprocessorAppliesSmoothingAndClampedGain() {
        let unchanged = PCMPostprocessor().process([0, 1000, 0], gainDB: 0)
        #expect(unchanged == [0, 250, 500])

        let clipped = PCMPostprocessor().process([20_000], gainDB: 24)
        #expect(clipped == [Int16.max])
        #expect(PCMPostprocessor().process([20_000], gainDB: .infinity) == [20_000])
    }

    @Test func smoothingIsIndependentOfFrameBoundariesAndResetClearsHistory() {
        let signal: [Int16] = (0..<960).map { Int16(($0 * 997) % 60000 - 30000) }
        let reference = PCMPostprocessor().process(signal, gainDB: 3)
        let processor = PCMPostprocessor()
        var chunks: [Int16] = []
        for offset in stride(from: 0, to: signal.count, by: 240) {
            chunks += processor.process(Array(signal[offset..<(offset + 240)]), gainDB: 3)
        }
        #expect(chunks == reference)
        processor.reset()
        #expect(processor.process(signal, gainDB: 3) == reference)
    }

    @Test func syncDuringPartialFramePreservesBytesAndAppliesAtNextFrame() {
        let pipeline = ATVVAudioDecoder()
        let reference = IMAADPCMDecoder()
        let smoothing = PCMPostprocessor()
        let first = Data(repeating: 0x11, count: 120)
        let second = Data(repeating: 0x22, count: 120)
        #expect(pipeline.append(first.prefix(40), frameSize: 120, gainDB: 0).isEmpty)
        pipeline.synchronize(predictor: 1000, stepIndex: 10)
        #expect(pipeline.pendingByteCount == 40)
        let expectedFirst = smoothing.process(reference.decode(first), gainDB: 0)
        reference.reset(predictor: 1000, stepIndex: 10)
        let expectedSecond = smoothing.process(reference.decode(second), gainDB: 0)
        let actual = pipeline.append(first.dropFirst(40) + second, frameSize: 120, gainDB: 0)
        #expect(actual == [expectedFirst, expectedSecond])
        #expect(pipeline.pendingByteCount == 0)
        pipeline.reset()
        pipeline.synchronize(predictor: 1000, stepIndex: 10)
        reference.reset(predictor: 1000, stepIndex: 10)
        #expect(pipeline.append(first, frameSize: 120, gainDB: 0) == [PCMPostprocessor().process(reference.decode(first), gainDB: 0)])
    }

    @Test func contiguousZeroAudioSyncGateMatchesG9N9NFirmware26xRaw16k160ForEveryRevision() {
        let raw16k160 = ATVVCapabilities.parse(Data([0x0B, 0x01, 0x00, 0x02, 0x03, 0x00, 0xA0]))!
        let raw16k120 = ATVVCapabilities.parse(Data([0x0B, 0x01, 0x00, 0x02, 0x03, 0x00, 0x78]))!
        let raw8k160 = ATVVCapabilities.parse(Data([0x0B, 0x01, 0x00, 0x01, 0x03, 0x00, 0xA0]))!
        let inBand134 = ATVVCapabilities.parse(Data([0x0B, 0x01, 0x00, 0x02, 0x03, 0x00, 0x86]))!

        var a0 = RemoteDeviceInformation(
            modelNumber: "A0",
            firmwareRevision: "26.2",
            identity: RemoteHIDIdentity(vendorID: 0x18D1, productID: 0x9450),
            hidVersion: 0x0110,
            capabilities: raw16k160
        )
        #expect(ATVVProtocol.shouldIgnoreContiguousZeroAudioSync(deviceInformation: a0))

        var trimmed = a0
        trimmed.modelNumber = " a0 "
        trimmed.firmwareRevision = " 26.2 "
        trimmed.capabilities = nil
        #expect(ATVVProtocol.shouldIgnoreContiguousZeroAudioSync(deviceInformation: trimmed, capabilities: raw16k160))

        // Non-A0 revisions on 26.x hit the same gate; the DIS model string may even be absent (#642).
        var nonA0 = a0
        nonA0.modelNumber = "B1"
        #expect(ATVVProtocol.shouldIgnoreContiguousZeroAudioSync(deviceInformation: nonA0))

        var unknownRevision = a0
        unknownRevision.modelNumber = nil
        #expect(ATVVProtocol.shouldIgnoreContiguousZeroAudioSync(deviceInformation: unknownRevision))

        var a3 = a0
        a3.modelNumber = "A3"
        a3.firmwareRevision = "26.5"
        #expect(ATVVProtocol.shouldIgnoreContiguousZeroAudioSync(deviceInformation: a3))

        var olderFirmware = a0
        olderFirmware.firmwareRevision = "25.4"
        #expect(!ATVVProtocol.shouldIgnoreContiguousZeroAudioSync(deviceInformation: olderFirmware))

        var newerFirmware = a0
        newerFirmware.firmwareRevision = "27.0"
        #expect(!ATVVProtocol.shouldIgnoreContiguousZeroAudioSync(deviceInformation: newerFirmware))

        var wrongHIDVersion = a0
        wrongHIDVersion.hidVersion = 0x011B
        #expect(!ATVVProtocol.shouldIgnoreContiguousZeroAudioSync(deviceInformation: wrongHIDVersion))

        var gy3le = a0
        gy3le.identity = RemoteHIDIdentity(vendorID: 0x18D1, productID: 0x9451)
        #expect(!ATVVProtocol.shouldIgnoreContiguousZeroAudioSync(deviceInformation: gy3le))

        a0.capabilities = raw16k120
        #expect(!ATVVProtocol.shouldIgnoreContiguousZeroAudioSync(deviceInformation: a0))

        a0.capabilities = raw8k160
        #expect(!ATVVProtocol.shouldIgnoreContiguousZeroAudioSync(deviceInformation: a0))

        a0.capabilities = inBand134
        #expect(!ATVVProtocol.shouldIgnoreContiguousZeroAudioSync(deviceInformation: a0))

        a0.capabilities = nil
        #expect(!ATVVProtocol.shouldIgnoreContiguousZeroAudioSync(deviceInformation: a0))
    }

    @Test func g9n9nA0Firmware262IgnoresContiguousZeroSyncWhilePreservingStartNonZeroAndJumpSync() {
        let pipeline = ATVVAudioDecoder()
        let continuous = IMAADPCMDecoder()
        let smoothing = PCMPostprocessor()
        let climbFrame = Data(repeating: 0x77, count: 160)
        // Repeating [0x48, 0x84, 0x08] has zero net stepIndex drift (+1, +1, -2 per 3 bytes),
        // so a continuous decoder stays at high stepIndex while a reset-to-zero decoder stays near 0.
        let probeCycle: [UInt8] = [0x48, 0x84, 0x08]
        let probeFrame = Data((0..<160).map { probeCycle[$0 % probeCycle.count] })

        // Frame 0 zero sync at stream start must still apply.
        #expect(pipeline.synchronize(predictor: 0, stepIndex: 0, frameNumber: 0, ignoreContiguousZeroSync: true))
        #expect(pipeline.ignoredContiguousZeroSyncCount == 0)

        for _ in 0..<16 {
            let actual = pipeline.append(climbFrame, frameSize: 160, gainDB: 0)
            let expected = smoothing.process(continuous.decode(climbFrame), gainDB: 0)
            #expect(actual == [expected])
        }
        #expect(pipeline.decoder.stepIndex > 0)

        // Contiguous zero sync at frame 16 (delta == 0) must be ignored so ADPCM state stays continuous.
        #expect(!pipeline.synchronize(predictor: 0, stepIndex: 0, frameNumber: 16, ignoreContiguousZeroSync: true))
        #expect(pipeline.ignoredContiguousZeroSyncCount == 1)

        let frame16Actual = pipeline.append(probeFrame, frameSize: 160, gainDB: 0)
        let frame16Expected = smoothing.process(continuous.decode(probeFrame), gainDB: 0)
        let freshReset = IMAADPCMDecoder()
        let resetRawPCM = freshReset.decode(probeFrame)
        #expect(frame16Actual == [frame16Expected])
        #expect(pipeline.decoder.predictor == continuous.predictor)
        #expect(pipeline.decoder.stepIndex == continuous.stepIndex)
        #expect(pipeline.decoder.stepIndex != freshReset.stepIndex)

        // Mid-frame arrival at frame 31 (partial frame + frameNumber 32, delta == 1) must also be ignored.
        for _ in 17..<31 {
            _ = pipeline.append(climbFrame, frameSize: 160, gainDB: 0)
            _ = smoothing.process(continuous.decode(climbFrame), gainDB: 0)
        }
        #expect(pipeline.append(probeFrame.prefix(80), frameSize: 160, gainDB: 0).isEmpty)
        #expect(!pipeline.synchronize(predictor: 0, stepIndex: 0, frameNumber: 32, ignoreContiguousZeroSync: true))
        #expect(pipeline.ignoredContiguousZeroSyncCount == 2)
        let frame31Actual = pipeline.append(probeFrame.dropFirst(80), frameSize: 160, gainDB: 0)
        let frame31Expected = smoothing.process(continuous.decode(probeFrame), gainDB: 0)
        #expect(frame31Actual == [frame31Expected])

        // Non-zero sync at frame 32 must still apply.
        #expect(pipeline.synchronize(predictor: 1234, stepIndex: 24, frameNumber: 32, ignoreContiguousZeroSync: true))
        continuous.reset(predictor: 1234, stepIndex: 24)
        let frame32Actual = pipeline.append(probeFrame, frameSize: 160, gainDB: 0)
        let frame32Expected = smoothing.process(continuous.decode(probeFrame), gainDB: 0)
        #expect(frame32Actual == [frame32Expected])

        // Large non-contiguous frame jump (delta > 16) must still apply even when (0, 0).
        #expect(pipeline.synchronize(predictor: 0, stepIndex: 0, frameNumber: 80, ignoreContiguousZeroSync: true))
        continuous.reset(predictor: 0, stepIndex: 0)
        let jumpActual = pipeline.append(probeFrame, frameSize: 160, gainDB: 0)
        let jumpExpected = smoothing.process(continuous.decode(probeFrame), gainDB: 0)
        #expect(jumpActual == [jumpExpected])
        #expect(pipeline.decoder.predictor == freshReset.predictor)
        #expect(pipeline.decoder.stepIndex == freshReset.stepIndex)

        // Unaffected hardware (ignoreContiguousZeroSync: false) keeps existing zero-sync reset behavior.
        let standard = ATVVAudioDecoder()
        let standardSmoothing = PCMPostprocessor()
        let standardContinuous = IMAADPCMDecoder()
        for _ in 0..<16 {
            _ = standard.append(climbFrame, frameSize: 160, gainDB: 0)
            _ = standardSmoothing.process(standardContinuous.decode(climbFrame), gainDB: 0)
        }
        #expect(standard.decoder.stepIndex > 0)
        #expect(standard.synchronize(predictor: 0, stepIndex: 0, frameNumber: 16, ignoreContiguousZeroSync: false))
        #expect(standard.ignoredContiguousZeroSyncCount == 0)
        let standardFrame16 = standard.append(probeFrame, frameSize: 160, gainDB: 0)
        let expectedResetFrame16 = standardSmoothing.process(resetRawPCM, gainDB: 0)
        #expect(standardFrame16 == [expectedResetFrame16])
        #expect(standard.decoder.predictor == freshReset.predictor)
        #expect(standard.decoder.stepIndex == freshReset.stepIndex)
        #expect(standard.decoder.stepIndex != standardContinuous.stepIndex)
    }

    @Test func unaffectedHardwareKeepsLegacySyncBehaviorAcrossFrameNumbersAndPartialFrames() {
        let climbFrame = Data(repeating: 0x77, count: 160)
        let probeCycle: [UInt8] = [0x48, 0x84, 0x08]
        let probeFrame = Data((0..<160).map { probeCycle[$0 % probeCycle.count] })

        let expectedSynced = IMAADPCMDecoder()
        expectedSynced.reset(predictor: 1234, stepIndex: 24)
        _ = expectedSynced.decode(probeFrame)

        // When ignoreContiguousZeroSync is false, valid syncs at delta = -1, 0, +1 must all apply
        // on the immediately following frame instead of being dropped or delayed by frameNumber.
        for frameNumber: UInt16 in [15, 16, 17] {
            let pipeline = ATVVAudioDecoder()
            for _ in 0..<16 {
                _ = pipeline.append(climbFrame, frameSize: 160, gainDB: 0)
            }
            #expect(pipeline.synchronize(
                predictor: 1234,
                stepIndex: 24,
                frameNumber: frameNumber,
                ignoreContiguousZeroSync: false
            ))
            #expect(pipeline.ignoredContiguousZeroSyncCount == 0)
            _ = pipeline.append(probeFrame, frameSize: 160, gainDB: 0)
            #expect(pipeline.decoder.predictor == expectedSynced.predictor)
            #expect(pipeline.decoder.stepIndex == expectedSynced.stepIndex)
        }

        // Mid-frame arrival with ignoreContiguousZeroSync: false must still defer by 1 frame
        // regardless of frameNumber (including delta = -1 and delta = +2).
        for frameNumber: UInt16 in [15, 16, 18] {
            let pipeline = ATVVAudioDecoder()
            let continuous = IMAADPCMDecoder()
            for _ in 0..<16 {
                _ = pipeline.append(climbFrame, frameSize: 160, gainDB: 0)
                _ = continuous.decode(climbFrame)
            }
            #expect(pipeline.append(probeFrame.prefix(80), frameSize: 160, gainDB: 0).isEmpty)
            #expect(pipeline.synchronize(
                predictor: 1234,
                stepIndex: 24,
                frameNumber: frameNumber,
                ignoreContiguousZeroSync: false
            ))
            // Completing the partial frame keeps the pre-sync state.
            _ = pipeline.append(probeFrame.dropFirst(80), frameSize: 160, gainDB: 0)
            _ = continuous.decode(probeFrame)
            #expect(pipeline.decoder.predictor == continuous.predictor)
            #expect(pipeline.decoder.stepIndex == continuous.stepIndex)

            // The very next complete frame applies the deferred sync.
            _ = pipeline.append(probeFrame, frameSize: 160, gainDB: 0)
            #expect(pipeline.decoder.predictor == expectedSynced.predictor)
            #expect(pipeline.decoder.stepIndex == expectedSynced.stepIndex)
        }
    }

    @Test func g9n9nA0Firmware262RealignsFrameCounterAfterLargeForwardJumpAndResumesIgnoringContiguousZeroSync() {
        let pipeline = ATVVAudioDecoder()
        let climbFrame = Data(repeating: 0x77, count: 160)
        let probeCycle: [UInt8] = [0x48, 0x84, 0x08]
        let probeFrame = Data((0..<160).map { probeCycle[$0 % probeCycle.count] })

        let resetProbe = IMAADPCMDecoder()
        _ = resetProbe.decode(probeFrame)

        let climbedProbe = IMAADPCMDecoder()
        for _ in 0..<15 {
            _ = climbedProbe.decode(climbFrame)
        }
        _ = climbedProbe.decode(probeFrame)
        #expect(climbedProbe.stepIndex != resetProbe.stepIndex)

        // 1. Decode 16 frames (0..15) and ignore contiguous zero sync at frame 16.
        for _ in 0..<16 {
            _ = pipeline.append(climbFrame, frameSize: 160, gainDB: 0)
        }
        #expect(!pipeline.synchronize(predictor: 0, stepIndex: 0, frameNumber: 16, ignoreContiguousZeroSync: true))
        #expect(pipeline.ignoredContiguousZeroSyncCount == 1)

        // Decode 16 more frames (16..31), so local decodedFrameIndex is 32.
        for _ in 0..<16 {
            _ = pipeline.append(climbFrame, frameSize: 160, gainDB: 0)
        }

        // 2. Large forward frame jump to 64 (delta = +32 > 16) must apply and realign local counter to 64.
        #expect(pipeline.synchronize(predictor: 0, stepIndex: 0, frameNumber: 64, ignoreContiguousZeroSync: true))
        _ = pipeline.append(probeFrame, frameSize: 160, gainDB: 0)
        #expect(pipeline.decoder.predictor == resetProbe.predictor)
        #expect(pipeline.decoder.stepIndex == resetProbe.stepIndex)

        // 3. Recover 16-frame cadence: 15 more frames reach frame 80; contiguous zero sync at 80 must be ignored.
        for _ in 0..<15 {
            _ = pipeline.append(climbFrame, frameSize: 160, gainDB: 0)
        }
        #expect(!pipeline.synchronize(predictor: 0, stepIndex: 0, frameNumber: 80, ignoreContiguousZeroSync: true))
        #expect(pipeline.ignoredContiguousZeroSyncCount == 2)
        _ = pipeline.append(probeFrame, frameSize: 160, gainDB: 0)
        #expect(pipeline.decoder.stepIndex == climbedProbe.stepIndex)

        // 4. Another 16-frame cadence cycle: 15 more frames reach frame 96; zero sync at 96 must also be ignored.
        for _ in 0..<15 {
            _ = pipeline.append(climbFrame, frameSize: 160, gainDB: 0)
        }
        #expect(!pipeline.synchronize(predictor: 0, stepIndex: 0, frameNumber: 96, ignoreContiguousZeroSync: true))
        #expect(pipeline.ignoredContiguousZeroSyncCount == 3)
        _ = pipeline.append(probeFrame, frameSize: 160, gainDB: 0)
        #expect(pipeline.decoder.stepIndex == climbedProbe.stepIndex)

        // 5. Large forward jump arriving mid-frame (80 pending bytes) must defer sync to frame 144
        //    and realign counter so frame 160 is contiguous and ignored.
        for _ in 0..<15 {
            _ = pipeline.append(climbFrame, frameSize: 160, gainDB: 0)
        }
        #expect(pipeline.append(probeFrame.prefix(80), frameSize: 160, gainDB: 0).isEmpty)
        #expect(pipeline.synchronize(predictor: 0, stepIndex: 0, frameNumber: 144, ignoreContiguousZeroSync: true))
        _ = pipeline.append(probeFrame.dropFirst(80), frameSize: 160, gainDB: 0)
        #expect(pipeline.decoder.stepIndex == climbedProbe.stepIndex)
        _ = pipeline.append(probeFrame, frameSize: 160, gainDB: 0)
        #expect(pipeline.decoder.stepIndex == resetProbe.stepIndex)

        for _ in 0..<15 {
            _ = pipeline.append(climbFrame, frameSize: 160, gainDB: 0)
        }
        #expect(!pipeline.synchronize(predictor: 0, stepIndex: 0, frameNumber: 160, ignoreContiguousZeroSync: true))
        #expect(pipeline.ignoredContiguousZeroSyncCount == 4)
        _ = pipeline.append(probeFrame, frameSize: 160, gainDB: 0)
        #expect(pipeline.decoder.stepIndex == climbedProbe.stepIndex)

        // 6. A severely late zero sync (delta < -16) must neither reset decoder state nor roll back the frame counter.
        #expect(!pipeline.synchronize(predictor: 0, stepIndex: 0, frameNumber: 16, ignoreContiguousZeroSync: true))
        _ = pipeline.append(probeFrame, frameSize: 160, gainDB: 0)
        #expect(pipeline.decoder.stepIndex == climbedProbe.stepIndex)
        for _ in 0..<14 {
            _ = pipeline.append(climbFrame, frameSize: 160, gainDB: 0)
        }
        #expect(!pipeline.synchronize(predictor: 0, stepIndex: 0, frameNumber: 176, ignoreContiguousZeroSync: true))
        #expect(pipeline.ignoredContiguousZeroSyncCount == 5)
    }

    @Test func g9n9nA0Firmware262PreservesLegacyNonZeroSyncTimingAcrossFrameNumbersAndPartialFrames() {
        let climbFrame = Data(repeating: 0x77, count: 160)
        let probeCycle: [UInt8] = [0x48, 0x84, 0x08]
        let probeFrame = Data((0..<160).map { probeCycle[$0 % probeCycle.count] })

        let expectedSynced = IMAADPCMDecoder()
        expectedSynced.reset(predictor: 1234, stepIndex: 24)
        _ = expectedSynced.decode(probeFrame)

        // Non-zero syncs on G9N9N A0 / 26.2 keep macOS's boundary timing for delta = -1, 0, +1.
        for frameNumber: UInt16 in [15, 16, 17] {
            let pipeline = ATVVAudioDecoder()
            for _ in 0..<16 {
                _ = pipeline.append(climbFrame, frameSize: 160, gainDB: 0)
            }
            #expect(pipeline.synchronize(
                predictor: 1234,
                stepIndex: 24,
                frameNumber: frameNumber,
                ignoreContiguousZeroSync: true
            ))
            #expect(pipeline.ignoredContiguousZeroSyncCount == 0)
            _ = pipeline.append(probeFrame, frameSize: 160, gainDB: 0)
            #expect(pipeline.decoder.predictor == expectedSynced.predictor)
            #expect(pipeline.decoder.stepIndex == expectedSynced.stepIndex)
        }

        // Mid-frame non-zero syncs on G9N9N A0 / 26.2 defer by 1 frame for delta = -1, 0, +1.
        for frameNumber: UInt16 in [15, 16, 17] {
            let pipeline = ATVVAudioDecoder()
            let continuous = IMAADPCMDecoder()
            for _ in 0..<16 {
                _ = pipeline.append(climbFrame, frameSize: 160, gainDB: 0)
                _ = continuous.decode(climbFrame)
            }
            #expect(pipeline.append(probeFrame.prefix(80), frameSize: 160, gainDB: 0).isEmpty)
            #expect(pipeline.synchronize(
                predictor: 1234,
                stepIndex: 24,
                frameNumber: frameNumber,
                ignoreContiguousZeroSync: true
            ))
            _ = pipeline.append(probeFrame.dropFirst(80), frameSize: 160, gainDB: 0)
            _ = continuous.decode(probeFrame)
            #expect(pipeline.decoder.predictor == continuous.predictor)
            #expect(pipeline.decoder.stepIndex == continuous.stepIndex)

            _ = pipeline.append(probeFrame, frameSize: 160, gainDB: 0)
            #expect(pipeline.decoder.predictor == expectedSynced.predictor)
            #expect(pipeline.decoder.stepIndex == expectedSynced.stepIndex)
        }

        // Non-zero sync on a large forward jump still realigns the local counter for subsequent zero syncs.
        let pipeline = ATVVAudioDecoder()
        for _ in 0..<32 {
            _ = pipeline.append(climbFrame, frameSize: 160, gainDB: 0)
        }
        #expect(pipeline.synchronize(
            predictor: 1234,
            stepIndex: 24,
            frameNumber: 64,
            ignoreContiguousZeroSync: true
        ))
        _ = pipeline.append(probeFrame, frameSize: 160, gainDB: 0)
        #expect(pipeline.decoder.stepIndex == expectedSynced.stepIndex)
        for _ in 0..<15 {
            _ = pipeline.append(climbFrame, frameSize: 160, gainDB: 0)
        }
        #expect(!pipeline.synchronize(predictor: 0, stepIndex: 0, frameNumber: 80, ignoreContiguousZeroSync: true))
        #expect(pipeline.ignoredContiguousZeroSyncCount == 1)
    }

    @Test func frameAccumulatorPreservesPartialData() {
        var accumulator = FrameAccumulator()
        #expect(accumulator.append(Data([1, 2]), frameSize: 3).isEmpty)
        #expect(accumulator.pending == Data([1, 2]))

        let frames = accumulator.append(Data([3, 4, 5, 6, 7]), frameSize: 3)
        #expect(frames == [Data([1, 2, 3]), Data([4, 5, 6])])
        #expect(accumulator.pending == Data([7]))
    }

    @Test func frameAccumulatorHandlesRepeatedSlicedPacketsAndRebasesOutput() {
        let bytes = (0..<1003).map { UInt8($0 % 256) }
        let storage = Data([0xFF]) + Data(bytes)
        var accumulator = FrameAccumulator()
        var frames: [Data] = []
        for offset in stride(from: 0, to: bytes.count, by: 7) {
            let end = min(offset + 7, bytes.count)
            frames += accumulator.append(storage[(offset + 1)..<(end + 1)], frameSize: 120)
            #expect(accumulator.pending.startIndex == 0)
            #expect(accumulator.pending.count < 120)
        }
        #expect(frames.count == 8)
        #expect(frames.allSatisfy { $0.startIndex == 0 && $0.count == 120 })
        #expect(frames.reduce(into: Data()) { $0.append($1) } == Data(bytes.prefix(960)))
        #expect(accumulator.pending == Data(bytes.suffix(43)))

        // Invalid sizes must not ingest bytes or disturb a partial frame.
        #expect(accumulator.append(Data([0xFF]), frameSize: 0).isEmpty)
        #expect(accumulator.append(Data([0xFF]), frameSize: -1).isEmpty)
        #expect(accumulator.pending == Data(bytes.suffix(43)))
        accumulator.reset()
        #expect(accumulator.pending.isEmpty)
        #expect(accumulator.append(Data([1, 2, 3]), frameSize: 3) == [Data([1, 2, 3])])
        #expect(accumulator.pending.isEmpty)
        #expect(accumulator.pending.startIndex == 0)
    }

    @Test func commandVoiceJourneyFlushesPreRollBeforeRemainingAudioAndClearsOnStop() {
        var buffer = CommandVoiceActivationAudioBuffer(maximumSampleCount: 4)
        var routedSamples: [Int16] = []
        var events: [String] = []

        // STREAM_START → early AUDIO while the Command DOWN is pending.
        events.append("stream_start")
        buffer.begin()
        let bufferedEarlyAudio = buffer.appendIfWaiting([1, 2])
        events.append("early_audio_buffered")
        #expect(bufferedEarlyAudio)
        #expect(routedSamples.isEmpty)

        // Confirmed DOWN → session start → flush pre-roll → remaining AUDIO routes directly.
        events.append("command_down_confirmed")
        events.append("session_started")
        routedSamples.append(contentsOf: buffer.drain())
        events.append("pre_roll_routed")
        let bufferedRemainingAudio = buffer.appendIfWaiting([3, 4])
        #expect(!bufferedRemainingAudio)
        routedSamples.append(contentsOf: [3, 4])
        events.append("remaining_audio_routed")

        // STREAM_STOP leaves no buffered audio for a later session.
        buffer.cancel()
        events.append("stream_stop")
        #expect(routedSamples == [1, 2, 3, 4])
        #expect(buffer.drain().isEmpty)
        #expect(events == [
            "stream_start",
            "early_audio_buffered",
            "command_down_confirmed",
            "session_started",
            "pre_roll_routed",
            "remaining_audio_routed",
            "stream_stop"
        ])
    }

    @Test func commandActivationPreRollEnforcesCapacityAndCancellation() {
        var buffer = CommandVoiceActivationAudioBuffer(maximumSampleCount: 4)

        buffer.begin()
        let acceptedFirst = buffer.appendIfWaiting([1, 2])
        let acceptedSecond = buffer.appendIfWaiting([3, 4, 5])
        #expect(acceptedFirst)
        #expect(acceptedSecond)
        #expect(buffer.drain() == [2, 3, 4, 5])

        buffer.begin()
        let acceptedCancelled = buffer.appendIfWaiting([7, 8])
        #expect(acceptedCancelled)
        buffer.cancel()
        #expect(buffer.drain().isEmpty)
    }
}

@Suite("Bluetooth voice tail diagnostics")
struct BluetoothVoiceTailDiagnosticsTests {
    @Test func keepsOnlyTheLatestThreeHundredMillisecondsWithoutAudioContentLogging() {
        var diagnostics = BluetoothVoiceTailDiagnostics()
        diagnostics.append(Array(repeating: 1, count: 4_000), at: 10)
        diagnostics.append(Array(repeating: 2, count: 2_000), at: 10.25)

        let snapshot = diagnostics.snapshot(at: 10.30)

        #expect(snapshot.sampleCount == 4_800)
        #expect(snapshot.durationMilliseconds == 300)
        #expect(snapshot.nonZeroSampleCount == 4_800)
        #expect(snapshot.peak == 2)
        #expect(snapshot.rms == 1)
        #expect(snapshot.finalWindowSampleCount == 1_600)
        #expect(snapshot.finalWindowDurationMilliseconds == 100)
        #expect(snapshot.finalWindowNonZeroSampleCount == 1_600)
        #expect(snapshot.finalWindowPeak == 2)
        #expect(snapshot.finalWindowRMS == 2)
        #expect(snapshot.lastAudioAgeMilliseconds == 50)
    }

    @Test func distinguishesTheFinalHundredMillisecondsFromEarlierTailSignal() {
        var diagnostics = BluetoothVoiceTailDiagnostics()
        diagnostics.append(Array(repeating: 10, count: 3_200), at: 10)
        diagnostics.append(Array(repeating: 0, count: 1_600), at: 10.20)

        let snapshot = diagnostics.snapshot(at: 10.30)

        #expect(snapshot.peak == 10)
        #expect(snapshot.nonZeroSampleCount == 3_200)
        #expect(snapshot.finalWindowSampleCount == 1_600)
        #expect(snapshot.finalWindowNonZeroSampleCount == 0)
        #expect(snapshot.finalWindowPeak == 0)
        #expect(snapshot.finalWindowRMS == 0)
    }

    @Test func tailRingPreservesLatestSignalAndFinalWindowAcrossManyWraps() {
        var diagnostics = BluetoothVoiceTailDiagnostics()
        var allSamples: [Int16] = []
        for batch in 0..<250 {
            let samples = Array(repeating: Int16(batch - 125), count: 241)
            allSamples += samples
            diagnostics.append(samples, at: Double(batch))
        }
        var expected = VoiceAudioSignalMetrics()
        expected.append(Array(allSamples.suffix(4800)))
        var final = VoiceAudioSignalMetrics()
        final.append(Array(allSamples.suffix(1600)))
        let result = diagnostics.snapshot(at: 250)
        #expect(result.sampleCount == 4800)
        #expect(result.nonZeroSampleCount == expected.nonZeroSampleCount)
        #expect(result.peak == expected.peak)
        #expect(result.rms == expected.rms)
        #expect(result.finalWindowRMS == final.rms)
        #expect(result.finalWindowPeak == final.peak)
        #expect(result.lastAudioAgeMilliseconds == 1000)
    }

    @Test func resetRemovesPriorSessionSignalAndTiming() {
        var diagnostics = BluetoothVoiceTailDiagnostics()
        diagnostics.append([1, 2, 3], at: 10)
        diagnostics.reset()

        let snapshot = diagnostics.snapshot(at: 20)

        #expect(snapshot.sampleCount == 0)
        #expect(snapshot.durationMilliseconds == 0)
        #expect(snapshot.finalWindowSampleCount == 0)
        #expect(snapshot.finalWindowDurationMilliseconds == 0)
        #expect(snapshot.lastAudioAgeMilliseconds == nil)
    }
}
