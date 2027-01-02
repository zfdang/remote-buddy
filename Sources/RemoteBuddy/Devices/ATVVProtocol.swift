import Foundation

enum ATVVFrameFormat: String, Equatable, Sendable {
    case rawADPCM = "raw_adpcm"
    case inBandSixByteHeader = "in_band_6b"
}

enum ATVVProtocol {
    static let serviceUUID = "AB5E0001-5A21-4F05-BC7D-AF01F617B664"
    static let transmitUUID = "AB5E0002-5A21-4F05-BC7D-AF01F617B664"
    static let audioUUID = "AB5E0003-5A21-4F05-BC7D-AF01F617B664"
    static let controlUUID = "AB5E0004-5A21-4F05-BC7D-AF01F617B664"

    static let getCapabilitiesV10 = Data([0x0A, 0x01, 0x00, 0x00, 0x03, 0x03])
    static let inBandHeaderFrameSize = 134
    static let inBandHeaderLength = 6
    /// G9N9N `A3 / 26.5` ignores Playback-mode `0C 00` but answers Capture-mode `0C 01`
    /// within ~70 ms (#370). `0x0110 / 26.2` answers `0C 00` in ~26 ms; the long delay keeps
    /// a slow link from receiving a second `MIC_OPEN`, which restarts an opening stream.
    static let captureModeOpenFallbackDelay: TimeInterval = 1.0
    /// A reason-`0x03` `AUDIO_START` this soon after the `0C 01` fallback answers it rather
    /// than reporting a physical press. Early `A3 / 26.5` samples answered in 40–70 ms, but
    /// community logs (windows#122) show delays up to ~1.5 s; a window that is too short makes
    /// the host abandon the stream while the remote enters hands-free (stuck white light).
    /// 1.5 s still sits well below the reopen and session timeouts. Physical stop is reported
    /// as `0x00` / `0x08` and the request timestamp is cleared on answer, so this does not
    /// turn a real second press into an answer.
    static let hostOpenAnswerWindow: TimeInterval = 1.5
    /// v1.0 stream id for streams opened by `MIC_OPEN` (spec 4.4, `MIC_CLOSE` / `MIC_EXTEND`).
    static let hostOpenedStreamID: UInt8 = 0x00

    enum MicrophoneMode: UInt8 {
        case playback = 0x00
        case capture = 0x01
    }

    static func inboundControlDiagnostic(_ bytes: [UInt8]) -> String? {
        guard let opcode = bytes.first, opcode != 0x0A else { return nil }
        let header = "opcode=\(String(format: "0x%02X", opcode)) bytes=\(bytes.count)"
        let knownLayout = switch opcode {
        case 0x00, 0x04, 0x0C: (1...4).contains(bytes.count)
        case 0x08: bytes.count == 1
        case 0x0B: (7...10).contains(bytes.count)
        default: false
        }
        guard knownLayout else { return "\(header) payload=unclassified" }
        let payload = bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
        return "\(header) payload=\(payload)"
    }

    static func supportsAudio(sampleRate: Double) -> Bool {
        sampleRate == 16_000 || sampleRate == 8_000
    }

    static func supportsFrameSize(_ size: Int) -> Bool { (1...512).contains(size) }

    static func microphoneOpen(version: UInt16, codec: UInt8, mode: MicrophoneMode = .playback) -> Data {
        if version >= 0x0100 {
            return Data([0x0C, mode.rawValue])
        }
        return Data([0x0C, 0x00, codec])
    }

    static func microphoneClose(version: UInt16, sessionID: UInt8) -> Data {
        if version >= 0x0100 {
            return Data([0x0D, sessionID])
        }
        return Data([0x0D])
    }

    static func microphoneExtend(version: UInt16, sessionID: UInt8) -> Data? {
        guard version >= 0x0100 else { return nil }
        return Data([0x0E, sessionID])
    }

    /// G9N9N units running 26.x firmware (VID 18D1 / PID 9450, PnP version 0x0110) emit periodic
    /// AUDIO_SYNC (0x0A) packets every 16 frames with contiguous frame numbers but a zeroed
    /// predictor and stepIndex (0, 0) on a continuous 16 kHz / 160-byte raw ADPCM stream
    /// (zfdang/remote-buddy-windows#184, #642). Two behaviours exist behind the same identity:
    /// some units keep encoding continuously and the zeroed sync is bogus (applying it resets
    /// stepIndex every 320 ms and causes volume drops or full-scale output), while others really
    /// restart the encoder state at each 16-frame boundary and the zeroed sync is the only way to
    /// stay aligned (discarding it produces the same full-scale output). Matched streams
    /// therefore neither apply nor discard those syncs blindly: `ATVVAudioDecoder` evaluates the
    /// frame they describe and resets only when the kept-state decode has run away. The DIS
    /// model number is not an admission condition: the behavior was first seen on `A0 / 26.2`,
    /// then on a non-A0 revision also running 26.2, and some units do not expose the string at
    /// all, so the gate matches identity, firmware major 26 and stream shape for every revision.
    static func shouldIgnoreContiguousZeroAudioSync(
        deviceInformation: RemoteDeviceInformation,
        capabilities: ATVVCapabilities? = nil
    ) -> Bool {
        guard let identity = deviceInformation.identity,
              identity.vendorID == 0x18D1,
              identity.productID == 0x9450,
              deviceInformation.hidVersion == 0x0110,
              let firmware = deviceInformation.firmwareRevision?.trimmingCharacters(in: .whitespacesAndNewlines),
              firmware.hasPrefix("26."),
              let resolvedCapabilities = capabilities ?? deviceInformation.capabilities
        else {
            return false
        }
        return resolvedCapabilities.frameFormat == .rawADPCM &&
            resolvedCapabilities.sampleRate == 16_000 &&
            resolvedCapabilities.frameSize == 160
    }
}

struct ATVVCapabilities: Equatable {
    let version: UInt16
    let codecs: UInt8
    let interaction: UInt8
    let frameSize: Int
    let selectedCodec: UInt8
    let sampleRate: Double

    var frameFormat: ATVVFrameFormat {
        frameSize == ATVVProtocol.inBandHeaderFrameSize ? .inBandSixByteHeader : .rawADPCM
    }

    static func parse(_ data: Data, allowingLegacyLayout: Bool = true) -> ATVVCapabilities? {
        let bytes = Array(data)
        guard bytes.count >= 7, bytes[0] == 0x0B else { return nil }

        let version = UInt16(bytes[1]) << 8 | UInt16(bytes[2])
        var codecs: UInt8
        var interaction: UInt8

        if version >= 0x0100 {
            codecs = bytes[3]
            interaction = bytes[4]
            if allowingLegacyLayout, codecs == 0, bytes.count >= 9, bytes[4] & 0x03 != 0 {
                codecs = bytes[4]
                interaction = 0x03
            }
        } else {
            guard bytes.count >= 9 else { return nil }
            codecs = bytes[4]
            interaction = 0
        }

        let frameSize = Int(bytes[5]) << 8 | Int(bytes[6])
        let selectedCodec: UInt8 = codecs & 0x02 != 0 ? 0x02 : (codecs & 0x01 != 0 ? 0x01 : 0x00)
        let sampleRate: Double = selectedCodec == 0x02 ? 16_000 : (selectedCodec == 0x01 ? 8_000 : 0)
        return ATVVCapabilities(
            version: version,
            codecs: codecs,
            interaction: interaction,
            frameSize: frameSize == 0 ? 120 : frameSize,
            selectedCodec: selectedCodec,
            sampleRate: sampleRate
        )
    }
}

final class IMAADPCMDecoder {
    private static let stepTable = [
        7, 8, 9, 10, 11, 12, 13, 14, 16, 17, 19, 21, 23, 25, 28, 31,
        34, 37, 41, 45, 50, 55, 60, 66, 73, 80, 88, 97, 107, 118, 130,
        143, 157, 173, 190, 209, 230, 253, 279, 307, 337, 371, 408, 449,
        494, 544, 598, 658, 724, 796, 876, 963, 1060, 1166, 1282, 1411,
        1552, 1707, 1878, 2066, 2272, 2499, 2749, 3024, 3327, 3660, 4026,
        4428, 4871, 5358, 5894, 6484, 7132, 7845, 8630, 9493, 10442,
        11487, 12635, 13899, 15289, 16818, 18500, 20350, 22385, 24623,
        27086, 29794, 32767,
    ]
    private static let indexTable = [-1, -1, -1, -1, 2, 4, 6, 8]

    private(set) var predictor = 0
    private(set) var stepIndex = 0

    // Supported remotes (RC001/RC003/G9N9N/T1-Remote) encode high-nibble-first ADPCM.

    func reset(predictor: Int = 0, stepIndex: Int = 0) {
        self.predictor = min(32_767, max(-32_768, predictor))
        self.stepIndex = min(88, max(0, stepIndex))
    }

    func decode(_ data: Data) -> [Int16] {
        var samples: [Int16] = []
        samples.reserveCapacity(data.count * 2)
        for byte in data {
            samples.append(decodeNibble(Int(byte >> 4)))
            samples.append(decodeNibble(Int(byte & 0x0F)))
        }
        return samples
    }

    private func decodeNibble(_ nibble: Int) -> Int16 {
        let step = Self.stepTable[stepIndex]
        var difference = step >> 3
        if nibble & 1 != 0 { difference += step >> 2 }
        if nibble & 2 != 0 { difference += step >> 1 }
        if nibble & 4 != 0 { difference += step }

        predictor += nibble & 8 != 0 ? -difference : difference
        predictor = min(32_767, max(-32_768, predictor))
        stepIndex += Self.indexTable[nibble & 7]
        stepIndex = min(88, max(0, stepIndex))
        return Int16(predictor)
    }
}

final class PCMPostprocessor {
    private var previous: Int?
    private var preceding: Int?
    private var dcPrevInput: Double = 0
    private var dcPrevOutput: Double = 0

    func reset() {
        previous = nil
        preceding = nil
        dcPrevInput = 0
        dcPrevOutput = 0
    }

    // Causal binomial FIR, with one-sample delay. History crosses BLE frame boundaries.
    // Optional 1st-order DC blocker (R=0.99, ~26 Hz at 16 kHz) removes sustained ADPCM
    // predictor drift on remotes that emit startup DC spikes without AUDIO_SYNC (e.g. G10S Pro BT, Google TV G10).
    func process(_ input: [Int16], gainDB: Double, removeDC: Bool = false) -> [Int16] {
        let finiteGainDB = gainDB.isFinite ? gainDB : 0
        let gain = pow(10.0, min(24.0, max(-24.0, finiteGainDB)) / 20.0)
        return input.map { sample in
            let value = Int(sample)
            let last = previous ?? value
            let beforeLast = preceding ?? last
            let filtered = (beforeLast + 2 * last + value) >> 2
            preceding = last
            previous = value
            let conditioned: Double
            if removeDC {
                let x = Double(filtered)
                let y = x - dcPrevInput + 0.99 * dcPrevOutput
                dcPrevInput = x
                dcPrevOutput = y
                conditioned = y
            } else {
                conditioned = Double(filtered)
            }
            let scaled = Int((conditioned * gain).rounded())
            return Int16(min(32_767, max(-32_768, scaled)))
        }
    }
}

/// A control sync arriving during a partial frame takes effect at the next boundary.
final class ATVVAudioDecoder {
    func resetPeripheral() {
        reset()
    }

    private(set) var isStreaming = false

    @discardableResult
    func beginStream() -> Bool {
        guard !isStreaming else { return false }
        reset()
        isStreaming = true
        return true
    }

    let decoder = IMAADPCMDecoder()
    private var accumulator = FrameAccumulator()
    private let postprocessor = PCMPostprocessor()
    private var pendingSync: (predictor: Int, stepIndex: Int)?
    private var framesBeforeSync = 0
    private var decodedFrameIndex: UInt16 = 0
    private var sawNonZeroSyncFrame = false
    private var hasDecodedFrame = false
    private(set) var ignoredContiguousZeroSyncCount = 0
    // Gated streams hold the newest rawADPCM frame for one append so a zero AUDIO_SYNC that
    // arrives after its frame's audio packet can still be evaluated against the frame it
    // describes (#642).
    private var holdingFramesForZeroSync = false
    private var heldFrame: Data?
    /// A zero sync waiting for its discriminator verdict. The target frame is ambiguous when the
    /// remote numbers syncs ±1 off the frame index or the packet arrives a frame late, so the
    /// evaluation tests up to three held frames and resets on the first railed kept-state decode.
    private struct PendingZeroSyncEvaluation {
        var frameNumber: UInt16
        var keepsRemaining: Int
    }
    private var pendingZeroSyncEvaluation: PendingZeroSyncEvaluation?
    private(set) var zeroSyncEvaluations = 0
    private(set) var zeroSyncResetsApplied = 0
    struct ZeroSyncEvaluation {
        let sequence: Int
        let frameNumber: UInt16
        let keptNearFullScalePercent: Double
        let resetNearFullScalePercent: Double
        let appliedReset: Bool
    }
    private(set) var lastZeroSyncEvaluation: ZeroSyncEvaluation?
    private var lastUpsampleInput: Int?
    var pendingByteCount: Int { accumulator.pending.count + (heldFrame?.count ?? 0) }
    var hasPendingZeroSyncEvaluation: Bool { pendingZeroSyncEvaluation != nil }

    @discardableResult
    func synchronize(
        predictor: Int,
        stepIndex: Int,
        frameNumber: UInt16? = nil,
        ignoreContiguousZeroSync: Bool = false
    ) -> Bool {
        let delay = (accumulator.pending.isEmpty ? 0 : 1) + (heldFrame != nil ? 1 : 0)
        if ignoreContiguousZeroSync, let frameNumber, frameNumber != 0 || sawNonZeroSyncFrame {
            sawNonZeroSyncFrame = true
            let delta = Int(Int16(bitPattern: frameNumber &- decodedFrameIndex))
            if predictor == 0 && stepIndex == 0 {
                if holdingFramesForZeroSync, hasDecodedFrame, delta >= -2, delta <= 16 {
                    // The target frame is ambiguous when the remote numbers syncs ±1 off the
                    // frame index or the packet is a frame or two late; arm an evaluation that
                    // tests upcoming held frames instead of applying or discarding blindly.
                    pendingZeroSyncEvaluation = PendingZeroSyncEvaluation(frameNumber: frameNumber, keepsRemaining: 3)
                    return false
                }
                if delta < 0 && (delta >= -16 || hasDecodedFrame) {
                    // Stale zero AudioSync for an already-delivered frame; discard instead of
                    // resetting decoder state.
                    return false
                }
                if delta >= 0 && delta <= 16 && hasDecodedFrame {
                    ignoredContiguousZeroSyncCount += 1
                    return false
                }
            }
            if delta > 16 {
                pendingSync = (predictor, stepIndex)
                framesBeforeSync = delay
                decodedFrameIndex = frameNumber &- UInt16(delay)
                pendingZeroSyncEvaluation = nil
                return true
            }
        }

        pendingSync = (predictor, stepIndex)
        framesBeforeSync = delay
        if !(predictor == 0 && stepIndex == 0) { pendingZeroSyncEvaluation = nil }
        return true
    }

    /// Discriminates a truthful zero sync from a bogus one by decoding the candidate frame two
    /// ways: a truthful sync (the remote's encoder restarted its state at the block boundary)
    /// clamps the kept-state decode near full scale while the (0, 0) reset decode stays in
    /// range; a bogus one decodes fine either way (zfdang/remote-buddy-windows#184, #642).
    /// The asymmetric thresholds guard genuinely hot speech against false resets.
    func zeroSyncVerdict(for frame: Data) -> Bool {
        zeroSyncEvaluations += 1
        let kept = IMAADPCMDecoder()
        kept.reset(predictor: decoder.predictor, stepIndex: decoder.stepIndex)
        let keptPCM = kept.decode(frame)
        let resetPCM = IMAADPCMDecoder().decode(frame)
        let keptNear = Self.nearFullScaleFraction(keptPCM)
        let resetNear = Self.nearFullScaleFraction(resetPCM)
        let applied = keptNear >= 0.10 && resetNear < 0.025
        lastZeroSyncEvaluation = ZeroSyncEvaluation(
            sequence: zeroSyncEvaluations,
            frameNumber: pendingZeroSyncEvaluation?.frameNumber ?? decodedFrameIndex,
            keptNearFullScalePercent: keptNear * 100,
            resetNearFullScalePercent: resetNear * 100,
            appliedReset: applied
        )
        if applied {
            zeroSyncResetsApplied += 1
            decoder.reset()
        }
        return applied
    }

    private static func nearFullScaleFraction(_ samples: [Int16]) -> Double {
        guard !samples.isEmpty else { return 0 }
        let railed = samples.reduce(0) { $0 + (abs(Int($1)) >= 30_000 ? 1 : 0) }
        return Double(railed) / Double(samples.count)
    }

    func reset() {
        isStreaming = false
        accumulator.reset()
        pendingSync = nil
        framesBeforeSync = 0
        decodedFrameIndex = 0
        sawNonZeroSyncFrame = false
        hasDecodedFrame = false
        ignoredContiguousZeroSyncCount = 0
        holdingFramesForZeroSync = false
        heldFrame = nil
        pendingZeroSyncEvaluation = nil
        zeroSyncEvaluations = 0
        zeroSyncResetsApplied = 0
        lastZeroSyncEvaluation = nil
        lastUpsampleInput = nil
        decoder.reset()
        postprocessor.reset()
    }

    func append(
        _ data: Data,
        frameSize: Int,
        sampleRate: Double = 16_000,
        frameFormat: ATVVFrameFormat? = nil,
        gainDB: Double,
        removeDC: Bool = false,
        holdLastFrameForZeroSync: Bool = false
    ) -> [[Int16]] {
        let resolvedFormat = frameFormat
            ?? (frameSize == ATVVProtocol.inBandHeaderFrameSize ? .inBandSixByteHeader : .rawADPCM)
        var frames = accumulator.append(data, frameSize: frameSize)
        guard holdLastFrameForZeroSync, resolvedFormat == .rawADPCM else {
            return frames.compactMap { decodeFrame($0, format: resolvedFormat, sampleRate: sampleRate, gainDB: gainDB, removeDC: removeDC) }
        }
        holdingFramesForZeroSync = true
        var output: [[Int16]] = []
        // Decode the frame held from the previous append first so sample order is preserved.
        if let held = heldFrame {
            heldFrame = nil
            if let decoded = decodeHeldFrame(held, sampleRate: sampleRate, gainDB: gainDB, removeDC: removeDC) {
                output.append(decoded)
            }
        }
        // Hold the newest frame back one append so a zero AUDIO_SYNC that follows its packet
        // can still act on the frame it describes (+20 ms latency on gated devices).
        if let newest = frames.popLast() {
            for frame in frames {
                if let decoded = decodeFrame(frame, format: resolvedFormat, sampleRate: sampleRate, gainDB: gainDB, removeDC: removeDC) {
                    output.append(decoded)
                }
            }
            heldFrame = newest
        }
        return output
    }

    /// Decodes a held frame, running the armed zero-sync evaluation first so the decision
    /// resets decoder state before the frame itself is decoded.
    private func decodeHeldFrame(
        _ frame: Data,
        sampleRate: Double,
        gainDB: Double,
        removeDC: Bool
    ) -> [Int16]? {
        if var parked = pendingZeroSyncEvaluation {
            let applied = zeroSyncVerdict(for: frame)
            if applied {
                pendingZeroSyncEvaluation = nil
            } else {
                parked.keepsRemaining -= 1
                pendingZeroSyncEvaluation = parked.keepsRemaining > 0 ? parked : nil
            }
        }
        return decodeFrame(frame, format: .rawADPCM, sampleRate: sampleRate, gainDB: gainDB, removeDC: removeDC)
    }

    func flush(
        frameSize: Int,
        sampleRate: Double = 16_000,
        frameFormat: ATVVFrameFormat? = nil,
        gainDB: Double,
        removeDC: Bool = false
    ) -> [Int16]? {
        let resolvedFormat = frameFormat
            ?? (frameSize == ATVVProtocol.inBandHeaderFrameSize ? .inBandSixByteHeader : .rawADPCM)
        var tail: [Int16]? = nil
        if let held = heldFrame {
            heldFrame = nil
            tail = decodeHeldFrame(held, sampleRate: sampleRate, gainDB: gainDB, removeDC: removeDC)
        }
        if let frame = accumulator.flush(frameSize: frameSize) {
            let decoded = decodeFrame(frame, format: resolvedFormat, sampleRate: sampleRate, gainDB: gainDB, removeDC: removeDC)
            switch (tail, decoded) {
            case let (existing?, new?): tail = existing + new
            case let (nil, new?): tail = new
            default: break
            }
        }
        return tail
    }

    private func decodeFrame(
        _ frame: Data,
        format: ATVVFrameFormat,
        sampleRate: Double,
        gainDB: Double,
        removeDC: Bool
    ) -> [Int16]? {
        let rawPCM: [Int16]
        switch format {
        case .inBandSixByteHeader:
            guard frame.count > ATVVProtocol.inBandHeaderLength else { return nil }
            let start = frame.startIndex
            let predictorBits = UInt16(frame[start + 3]) << 8 | UInt16(frame[start + 4])
            let predictor = Int(Int16(bitPattern: predictorBits))
            let stepIndex = Int(frame[start + 5])
            decoder.reset(predictor: predictor, stepIndex: stepIndex)
            rawPCM = decoder.decode(frame.dropFirst(ATVVProtocol.inBandHeaderLength))
        case .rawADPCM:
            if let sync = pendingSync, framesBeforeSync == 0 {
                decoder.reset(predictor: sync.predictor, stepIndex: sync.stepIndex)
                pendingSync = nil
            }
            if framesBeforeSync > 0 { framesBeforeSync -= 1 }
            rawPCM = decoder.decode(frame)
        }
        decodedFrameIndex &+= 1
        hasDecodedFrame = true
        let pcm = sampleRate == 8_000 ? upsample8kTo16k(rawPCM) : rawPCM
        return postprocessor.process(pcm, gainDB: gainDB, removeDC: removeDC)
    }

    private func upsample8kTo16k(_ samples: [Int16]) -> [Int16] {
        guard !samples.isEmpty else { return [] }
        var output: [Int16] = []
        output.reserveCapacity(samples.count * 2)
        for sample in samples {
            let current = Int(sample)
            let midpoint = lastUpsampleInput.map { ($0 + current) / 2 } ?? current
            output.append(Int16(midpoint))
            output.append(sample)
            lastUpsampleInput = current
        }
        return output
    }
}

struct FrameAccumulator {
    private(set) var pending = Data()

    mutating func append(_ data: Data, frameSize: Int) -> [Data] {
        guard ATVVProtocol.supportsFrameSize(frameSize) else { return [] }
        pending.append(data)
        guard pending.count >= frameSize else { return [] }
        var frames: [Data] = []
        var offset = pending.startIndex
        while pending.endIndex - offset >= frameSize {
            let end = offset + frameSize
            frames.append(pending.subdata(in: offset..<end))
            offset = end
        }
        // Copy only after consuming frames, rebasing the remainder without an
        // intermediate Array or retaining the consumed batch's storage.
        pending = offset == pending.endIndex ? Data() : pending.subdata(in: offset..<pending.endIndex)
        return frames
    }

    mutating func flush(frameSize: Int) -> Data? {
        guard !pending.isEmpty else { return nil }
        guard ATVVProtocol.supportsFrameSize(frameSize) else {
            pending = Data()
            return nil
        }
        let frame = pending
        pending = Data()
        return frame
    }

    mutating func reset() {
        pending = Data()
    }
}
