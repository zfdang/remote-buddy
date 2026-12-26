import CoreAudio
import CoreFoundation
import Foundation

enum BuddyMicrophoneCustomProperty {
    static let pushPCM: AudioObjectPropertySelector = 0x7262_706d        // 'rbpm'
    static let sessionControl: AudioObjectPropertySelector = 0x7262_6374 // 'rbct'
    static let protocolVersion: Int32 = 1

    enum SessionCommand: Int32 {
        case stop = 0
        case start = 1
        case flush = 2
    }
}

/// Exact 3x polyphase FIR resampler (16 kHz mono Int16 -> 48 kHz mono Int16).
/// Uses a 21-tap Hann-windowed sinc lowpass filter (cutoff ~7.2 kHz @ 48 kHz)
/// split into 3 normalized 7-tap branches for unity DC gain and minimal CPU cost.
struct BuddyMicrophoneResampler {
    private static let factor = 3
    private static let tapsPerPhase = 7
    private static let totalTaps = factor * tapsPerPhase
    private static let historyCount = tapsPerPhase - 1

    private static let phases: [[Double]] = {
        let cutoff = 7_200.0 / 48_000.0 // cycles per sample at 48 kHz
        let center = Double(totalTaps - 1) / 2.0
        var h = [Double](repeating: 0, count: totalTaps)
        for n in 0..<totalTaps {
            let x = Double(n) - center
            let sinc: Double
            if abs(x) < 1e-12 {
                sinc = 2.0 * cutoff
            } else {
                sinc = sin(2.0 * Double.pi * cutoff * x) / (Double.pi * x)
            }
            let window = 0.5 - 0.5 * cos(2.0 * Double.pi * Double(n) / Double(totalTaps - 1))
            h[n] = sinc * window
        }
        var branches = [[Double]](repeating: [Double](repeating: 0, count: tapsPerPhase), count: factor)
        for p in 0..<factor {
            var sum = 0.0
            for k in 0..<tapsPerPhase {
                let coeff = h[p + k * factor]
                branches[p][k] = coeff
                sum += coeff
            }
            if abs(sum) > 1e-12 {
                for k in 0..<tapsPerPhase {
                    branches[p][k] /= sum
                }
            }
        }
        return branches
    }()

    private var history = [Double](repeating: 0, count: historyCount)

    mutating func reset() {
        for index in history.indices {
            history[index] = 0
        }
    }

    mutating func process(_ input: [Int16]) -> Data {
        guard !input.isEmpty else { return Data() }
        let outSampleCount = input.count * Self.factor
        var data = Data(count: outSampleCount * MemoryLayout<Int16>.size)
        data.withUnsafeMutableBytes { rawBuffer in
            guard let outPtr = rawBuffer.bindMemory(to: Int16.self).baseAddress else { return }
            var outIndex = 0
            for sample in input {
                let current = Double(sample)
                // Order oldest->newest across history (6 samples) + current sample (index 6).
                for p in 0..<Self.factor {
                    let coeffs = Self.phases[p]
                    var acc = coeffs[0] * current
                    for k in 0..<Self.historyCount {
                        acc += coeffs[k + 1] * history[Self.historyCount - 1 - k]
                    }
                    let rounded = acc.rounded()
                    let clamped = max(Double(Int16.min), min(Double(Int16.max), rounded))
                    outPtr[outIndex] = Int16(clamped).littleEndian
                    outIndex += 1
                }
                if Self.historyCount > 1 {
                    for index in 0..<(Self.historyCount - 1) {
                        history[index] = history[index + 1]
                    }
                }
                history[Self.historyCount - 1] = current
            }
        }
        return data
    }

    static func silencePCMData(sourceSampleCount: Int) -> Data {
        guard sourceSampleCount > 0 else { return Data() }
        return Data(count: sourceSampleCount * factor * MemoryLayout<Int16>.size)
    }
}

protocol BuddyMicrophoneTransport: Sendable {
    func availableDevices() -> [AudioDeviceInfo]
    func supportsDirectInjection(deviceID: AudioDeviceID) -> Bool
    func repairAudibility(for device: AudioDeviceInfo) -> VirtualAudioDeviceAudibilityRepairResult
    func audibilitySnapshot(for device: AudioDeviceInfo) -> VirtualAudioDeviceAudibilitySnapshot
    func routeDiagnostic() -> String
    func startSession(deviceID: AudioDeviceID) -> OSStatus
    func stopSession(deviceID: AudioDeviceID) -> OSStatus
    func flushSession(deviceID: AudioDeviceID) -> OSStatus
    func pushPCM48kMonoInt16(deviceID: AudioDeviceID, data: Data) -> OSStatus
}

struct CoreAudioBuddyMicrophoneTransport: BuddyMicrophoneTransport {
    func availableDevices() -> [AudioDeviceInfo] {
        CoreAudioDeviceCatalog.virtualMicrophoneDevices()
    }

    func supportsDirectInjection(deviceID: AudioDeviceID) -> Bool {
        guard deviceID != AudioDeviceID(kAudioObjectUnknown), deviceID != 0 else { return false }
        var pushAddr = AudioObjectPropertyAddress(
            mSelector: BuddyMicrophoneCustomProperty.pushPCM,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var ctrlAddr = AudioObjectPropertyAddress(
            mSelector: BuddyMicrophoneCustomProperty.sessionControl,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &pushAddr),
              AudioObjectHasProperty(deviceID, &ctrlAddr)
        else { return false }

        var rawPlist: Unmanaged<CFPropertyList>?
        var size = UInt32(MemoryLayout<Unmanaged<CFPropertyList>?>.size)
        let status = AudioObjectGetPropertyData(deviceID, &ctrlAddr, 0, nil, &size, &rawPlist)
        guard status == noErr, let plist = rawPlist?.takeRetainedValue() else { return false }
        guard CFGetTypeID(plist) == CFNumberGetTypeID() else { return false }
        var version: Int32 = 0
        guard CFNumberGetValue((plist as! CFNumber), .sInt32Type, &version) else { return false }
        return version == BuddyMicrophoneCustomProperty.protocolVersion
    }

    func repairAudibility(for device: AudioDeviceInfo) -> VirtualAudioDeviceAudibilityRepairResult {
        CoreAudioDeviceCatalog.ensureVirtualAudioDeviceAudible(device)
    }

    func audibilitySnapshot(for device: AudioDeviceInfo) -> VirtualAudioDeviceAudibilitySnapshot {
        CoreAudioDeviceCatalog.virtualAudioAudibilitySnapshot(for: device)
    }

    func routeDiagnostic() -> String {
        CoreAudioDeviceCatalog.routeDiagnostic()
    }

    func startSession(deviceID: AudioDeviceID) -> OSStatus {
        sendSessionCommand(.start, deviceID: deviceID)
    }

    func stopSession(deviceID: AudioDeviceID) -> OSStatus {
        sendSessionCommand(.stop, deviceID: deviceID)
    }

    func flushSession(deviceID: AudioDeviceID) -> OSStatus {
        sendSessionCommand(.flush, deviceID: deviceID)
    }

    func pushPCM48kMonoInt16(deviceID: AudioDeviceID, data: Data) -> OSStatus {
        guard deviceID != AudioDeviceID(kAudioObjectUnknown), deviceID != 0 else {
            return kAudioHardwareBadObjectError
        }
        guard !data.isEmpty else { return noErr }
        let cfData = data as CFData
        var plist: CFPropertyList = cfData
        var address = AudioObjectPropertyAddress(
            mSelector: BuddyMicrophoneCustomProperty.pushPCM,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        return withUnsafePointer(to: &plist) { pointer in
            AudioObjectSetPropertyData(
                deviceID,
                &address,
                0,
                nil,
                UInt32(MemoryLayout<CFPropertyList>.size),
                pointer
            )
        }
    }

    private func sendSessionCommand(
        _ command: BuddyMicrophoneCustomProperty.SessionCommand,
        deviceID: AudioDeviceID
    ) -> OSStatus {
        guard deviceID != AudioDeviceID(kAudioObjectUnknown), deviceID != 0 else {
            return kAudioHardwareBadObjectError
        }
        var raw = command.rawValue
        guard let cfNumber = CFNumberCreate(nil, .sInt32Type, &raw) else {
            return kAudioHardwareUnspecifiedError
        }
        var plist: CFPropertyList = cfNumber
        var address = AudioObjectPropertyAddress(
            mSelector: BuddyMicrophoneCustomProperty.sessionControl,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        return withUnsafePointer(to: &plist) { pointer in
            AudioObjectSetPropertyData(
                deviceID,
                &address,
                0,
                nil,
                UInt32(MemoryLayout<CFPropertyList>.size),
                pointer
            )
        }
    }
}
