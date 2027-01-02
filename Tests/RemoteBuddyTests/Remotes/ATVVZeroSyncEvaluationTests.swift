import Foundation
import Testing
@testable import RemoteBuddy

// G9N9N zeroed-AUDIO_SYNC content evaluation (#642). A classic IMA encoder whose
// reconstruction matches IMAADPCMDecoder drives the production ATVVAudioDecoder under both
// real firmware behaviours: encoders that restart predictor/stepIndex at every 16-frame
// boundary (truthful zero syncs, the #642 unit) and encoders that keep running while still
// sending zeroed syncs (bogus, zfdang/remote-buddy-windows#184). The gated decoder must
// repair the first and leave the second untouched, across arrival timings and ±1 sync
// numbering offsets.

private enum ZeroSyncHarness {
    static let stepTable: [Int] = [
        7, 8, 9, 10, 11, 12, 13, 14, 16, 17, 19, 21, 23, 25, 28, 31,
        34, 37, 41, 45, 50, 55, 60, 66, 73, 80, 88, 97, 107, 118, 130,
        143, 157, 173, 190, 209, 230, 253, 279, 307, 337, 371, 408, 449,
        494, 544, 598, 658, 724, 796, 876, 963, 1060, 1166, 1282, 1411,
        1552, 1707, 1878, 2066, 2272, 2499, 2749, 3024, 3327, 3660, 4026,
        4428, 4871, 5358, 5894, 6484, 7132, 7845, 8630, 9493, 10442,
        11487, 12635, 13899, 15289, 16818, 18500, 20350, 22385, 24623,
        27086, 29794, 32767,
    ]
    static let indexTable = [-1, -1, -1, -1, 2, 4, 6, 8]

    /// Classic IMA ADPCM encoder; its reconstruction mirrors IMAADPCMDecoder exactly.
    final class Encoder {
        var predictor = 0
        var stepIndex = 0
        func reset() {
            predictor = 0
            stepIndex = 0
        }
        func encodeNibble(_ sample: Int) -> UInt8 {
            let step = ZeroSyncHarness.stepTable[stepIndex]
            var diff = sample - predictor
            var code: UInt8 = 0
            if diff < 0 { code = 8; diff = -diff }
            var diffq = step >> 3
            if diff >= step { code |= 4; diff -= step; diffq += step }
            var half = step >> 1
            if diff >= half { code |= 2; diff -= half; diffq += half }
            half >>= 1
            if diff >= half { code |= 1; diffq += half }
            predictor += code & 8 != 0 ? -diffq : diffq
            predictor = min(32_767, max(-32_768, predictor))
            stepIndex = min(88, max(0, stepIndex + ZeroSyncHarness.indexTable[Int(code & 7)]))
            return code
        }
        func encodeFrame(_ samples: ArraySlice<Int>) -> Data {
            var bytes = [UInt8]()
            bytes.reserveCapacity(samples.count / 2)
            var i = samples.startIndex
            while i + 1 < samples.endIndex {
                bytes.append(encodeNibble(samples[i]) << 4 | encodeNibble(samples[i + 1]))
                i += 2
            }
            return Data(bytes)
        }
    }

    /// Continuously voiced speech-like signal with formant weighting and fricative noise so the
    /// step index stays high (≈40–66) at block boundaries, as windows#184 measured.
    static func signal(frames: Int, peak: Double, sampleRate: Double = 16_000, seed: UInt64 = 7) -> [Int] {
        var rng = seed &* 0x9E3779B97F4A7C15 &+ 0x1234567
        var lpNoise = 0.0
        var out = [Int]()
        out.reserveCapacity(frames * 320)
        for n in 0..<(frames * 320) {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            let white = Double(Int64(bitPattern: rng >> 11)) / Double(Int64.max)
            lpNoise = 0.6 * lpNoise + 0.4 * white
            let t = Double(n) / sampleRate
            let env = 0.35 + 0.65 * pow(abs(sin(2 * .pi * 2.7 * t)), 1.5)
            var s = 0.0
            for k in 1...12 {
                let formant = 1.0 + 2.2 * exp(-pow((Double(k) * 120 - 1000) / 500, 2))
                s += formant / Double(k) * sin(2 * .pi * Double(k) * 120 * t + Double(k))
            }
            s = s / 4.0 + 0.28 * white + 0.1 * lpNoise
            out.append(Int(300 + peak * env * s))
        }
        return out
    }

    enum Event { case audio(Data), sync(UInt16) }

    /// Encodes `frames` frames, restarting the encoder at every 16-frame boundary when
    /// `truthful`. The zeroed AUDIO_SYNC for block start b is emitted after audio frame
    /// b - 1 + lateFrames (lateFrames 0 = the packet before the block's first frame, 1 = one
    /// packet late, …) and carries frame number b + numberOffset.
    static func scenario(
        truthful: Bool,
        frames: Int,
        lateFrames: Int,
        numberOffset: Int,
        samples: [Int],
        withSyncs: Bool = true
    ) -> (events: [Event], frameData: [Data]) {
        let encoder = Encoder()
        var frameData = [Data]()
        for f in 0..<frames {
            if truthful, f % 16 == 0 { encoder.reset() }
            frameData.append(encoder.encodeFrame(samples[(f * 320)..<((f + 1) * 320)]))
        }
        var events = [Event]()
        if withSyncs { events.append(.sync(0)) }
        for f in 0..<frames {
            events.append(.audio(frameData[f]))
            guard withSyncs else { continue }
            let b = f + 1 - lateFrames
            if b > 0, b < frames, b % 16 == 0, f == b - 1 + lateFrames {
                events.append(.sync(UInt16(b + numberOffset)))
            }
        }
        return (events, frameData)
    }

    struct Run {
        var output = [Int16]()
        var decoder: ATVVAudioDecoder
    }

    static func run(_ events: [Event], gate: Bool) -> Run {
        let decoder = ATVVAudioDecoder()
        decoder.beginStream()
        var output = [Int16]()
        for event in events {
            switch event {
            case let .audio(data):
                for chunk in decoder.append(data, frameSize: 160, gainDB: 0, holdLastFrameForZeroSync: gate) {
                    output += chunk
                }
            case let .sync(frame):
                _ = decoder.synchronize(predictor: 0, stepIndex: 0, frameNumber: frame, ignoreContiguousZeroSync: gate)
            }
        }
        if let tail = decoder.flush(frameSize: 160, gainDB: 0) { output += tail }
        return Run(output: output, decoder: decoder)
    }

    /// What a host that follows the real encoder state would produce (no postprocessing).
    static func reference(frameData: [Data], truthful: Bool) -> [Int16] {
        let decoder = IMAADPCMDecoder()
        var out = [Int16]()
        for (i, frame) in frameData.enumerated() {
            if truthful, i % 16 == 0 { decoder.reset() }
            out += decoder.decode(frame)
        }
        return out
    }

    static func errorDB(_ x: [Int16], reference: [Int16]) -> Double {
        let n = min(x.count, reference.count)
        guard n > 0 else { return 0 }
        var sum = 0.0
        for i in 0..<n {
            let e = Double(x[i]) - Double(reference[i])
            sum += e * e
        }
        let rms = (sum / Double(n)).squareRoot()
        return 20 * log10(max(rms, 1) / 32_768)
    }

    static func peak(_ x: [Int16]) -> Int {
        x.reduce(0) { max($0, abs(Int($1))) }
    }
}

struct ATVVZeroSyncEvaluationTests {
    private let frames = 64
    private let syncCount = 3 // block starts 16, 32, 48

    /// The #642 unit: truthful zero syncs must be detected and applied for every near-window
    /// arrival timing and ±1 numbering offset, restoring output close to the encoder-truth
    /// reference (error floor ≈ −29 dB comes from the pipeline's FIR, not from the fix).
    @Test func truthfulZeroSyncIsRepairedAcrossTimingsAndNumberings() throws {
        let samples = ZeroSyncHarness.signal(frames: frames, peak: 24_000)
        let encoded = ZeroSyncHarness.scenario(truthful: true, frames: frames, lateFrames: 0, numberOffset: 0, samples: samples)
        let truth = ZeroSyncHarness.reference(frameData: encoded.frameData, truthful: true)
        for lateFrames in [0, 1] {
            for numberOffset in [-1, 0, 1] {
                let scenario = ZeroSyncHarness.scenario(
                    truthful: true, frames: frames, lateFrames: lateFrames, numberOffset: numberOffset, samples: samples)
                let run = ZeroSyncHarness.run(scenario.events, gate: true)
                let errorDB = ZeroSyncHarness.errorDB(run.output, reference: truth)
                #expect(run.decoder.zeroSyncResetsApplied == syncCount, "late=\(lateFrames) offset=\(numberOffset)")
                #expect(errorDB < -18, "late=\(lateFrames) offset=\(numberOffset) err=\(errorDB)")
                #expect(ZeroSyncHarness.peak(run.output) < 26_000, "late=\(lateFrames) offset=\(numberOffset)")
            }
        }
    }

    /// A sync two packets late can no longer reach its frame; the evaluation still catches the
    /// runaway from the next frame on, so output must improve over the unrepaired baseline
    /// (≈ −5 dB error) without ever fully matching the reference.
    @Test func truthfulZeroSyncTwoPacketsLateIsPartiallyRepaired() throws {
        let samples = ZeroSyncHarness.signal(frames: frames, peak: 24_000)
        let scenario = ZeroSyncHarness.scenario(truthful: true, frames: frames, lateFrames: 2, numberOffset: 0, samples: samples)
        let truth = ZeroSyncHarness.reference(frameData: scenario.frameData, truthful: true)
        let run = ZeroSyncHarness.run(scenario.events, gate: true)
        let errorDB = ZeroSyncHarness.errorDB(run.output, reference: truth)
        #expect(run.decoder.zeroSyncResetsApplied >= 1)
        #expect(errorDB < -8, "err=\(errorDB)")
    }

    /// windows#184 unit: bogus zeroed syncs over a continuous encoder must never cause a reset,
    /// whatever the timing or numbering; output stays identical to a plain continuous decode.
    @Test func bogusZeroSyncNeverResetsAndDecodesCleanly() throws {
        let samples = ZeroSyncHarness.signal(frames: frames, peak: 24_000)
        let encoded = ZeroSyncHarness.scenario(truthful: false, frames: frames, lateFrames: 0, numberOffset: 0, samples: samples)
        let truth = ZeroSyncHarness.reference(frameData: encoded.frameData, truthful: false)
        for lateFrames in [0, 1] {
            for numberOffset in [-1, 0, 1] {
                let scenario = ZeroSyncHarness.scenario(
                    truthful: false, frames: frames, lateFrames: lateFrames, numberOffset: numberOffset, samples: samples)
                let run = ZeroSyncHarness.run(scenario.events, gate: true)
                let errorDB = ZeroSyncHarness.errorDB(run.output, reference: truth)
                #expect(run.decoder.zeroSyncResetsApplied == 0, "late=\(lateFrames) offset=\(numberOffset)")
                #expect(errorDB < -25, "late=\(lateFrames) offset=\(numberOffset) err=\(errorDB)")
            }
        }
    }

    /// A zero sync that refers to a frame already delivered (≥3 packets late) is stale: the
    /// gated decoder discards it silently and the output stays bit-identical to a stream with
    /// no syncs at all.
    @Test func unrecoverableStaleZeroSyncLeavesOutputUnchanged() throws {
        let samples = ZeroSyncHarness.signal(frames: frames, peak: 24_000)
        let withSyncs = ZeroSyncHarness.scenario(truthful: true, frames: frames, lateFrames: 4, numberOffset: 0, samples: samples)
        let withoutSyncs = ZeroSyncHarness.scenario(
            truthful: true, frames: frames, lateFrames: 0, numberOffset: 0, samples: samples, withSyncs: false)
        let gated = ZeroSyncHarness.run(withSyncs.events, gate: true)
        let baseline = ZeroSyncHarness.run(withoutSyncs.events, gate: true)
        #expect(gated.output == baseline.output)
        #expect(gated.decoder.zeroSyncEvaluations == 0)
        #expect(gated.decoder.zeroSyncResetsApplied == 0)
    }

    /// The gated hold delivers each frame one append late (so late syncs can still act on it),
    /// keeps pendingByteCount honest, and flush releases the last frame with no sample loss.
    @Test func gatedHoldDefersDeliveryByOneFrameAndFlushReleasesIt() {
        let decoder = ATVVAudioDecoder()
        decoder.beginStream()
        let frame = Data(repeating: 0x55, count: 160)
        #expect(decoder.append(frame, frameSize: 160, gainDB: 0, holdLastFrameForZeroSync: true).isEmpty)
        #expect(decoder.pendingByteCount == 160)
        let second = decoder.append(frame, frameSize: 160, gainDB: 0, holdLastFrameForZeroSync: true)
        #expect(second.count == 1)
        #expect(second[0].count == 320)
        #expect(decoder.pendingByteCount == 160)
        let ungated = ATVVAudioDecoder()
        ungated.beginStream()
        #expect(ungated.append(frame, frameSize: 160, gainDB: 0, holdLastFrameForZeroSync: false).count == 1)
        let tail = decoder.flush(frameSize: 160, gainDB: 0)
        #expect(tail?.count == 320)
        #expect(decoder.pendingByteCount == 0)
    }

    /// Without the gate the decoder keeps its legacy behaviour: zeroed syncs apply at the next
    /// boundary and no content evaluation ever runs.
    @Test func ungatedStreamNeverEvaluatesZeroSyncs() {
        let samples = ZeroSyncHarness.signal(frames: 20, peak: 24_000)
        let scenario = ZeroSyncHarness.scenario(truthful: true, frames: 20, lateFrames: 0, numberOffset: 0, samples: samples)
        let run = ZeroSyncHarness.run(scenario.events, gate: false)
        #expect(run.decoder.zeroSyncEvaluations == 0)
        #expect(run.decoder.hasPendingZeroSyncEvaluation == false)
    }
}
