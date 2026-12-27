import CoreAudio
import CoreFoundation
import Foundation

enum BuddyMicrophoneCustomProperty {
    static let pushPCM: AudioObjectPropertySelector = 0x7262_706d        // 'rbpm'
    static let sessionControl: AudioObjectPropertySelector = 0x7262_6374 // 'rbct'
    static let telemetry: AudioObjectPropertySelector = 0x7262_746d      // 'rbtm'
    static let protocolVersion: Int32 = 2

    enum SessionCommand: UInt32 {
        case stop = 0
        case start = 1
        case flush = 2
    }
}

struct BuddyMicrophoneTelemetry: Equatable, Sendable {
    let sessionToken: UInt64
    let acceptedFrames: UInt64
    let consumedFrames: UInt64
    let droppedFrames: UInt64
    let unheardFrames: UInt64
    let sessionActive: Bool
    let readerActive: Bool

    var queuedFrames: UInt64 {
        acceptedFrames >= consumedFrames ? acceptedFrames - consumedFrames : 0
    }

    var diagnosticFields: String {
        "driver_token=\(sessionToken) driver_accepted=\(acceptedFrames) " +
            "driver_consumed=\(consumedFrames) driver_queued=\(queuedFrames) " +
            "driver_dropped=\(droppedFrames) driver_unheard=\(unheardFrames) " +
            "driver_active=\(sessionActive) driver_reader=\(readerActive)"
    }
}

/// Encodes 16 kHz mono Int16 PCM directly for the fixed 16 kHz virtual microphone driver.
enum BuddyMicrophonePCMPayload {
    static func encode(samples: [Int16]) -> Data {
        guard !samples.isEmpty else { return Data() }
        var data = Data(count: samples.count * MemoryLayout<Int16>.size)
        data.withUnsafeMutableBytes { rawBuffer in
            guard let outPtr = rawBuffer.bindMemory(to: Int16.self).baseAddress else { return }
            for index in samples.indices {
                outPtr[index] = samples[index].littleEndian
            }
        }
        return data
    }

    static func silence(frameCount: Int) -> Data {
        guard frameCount > 0 else { return Data() }
        return Data(count: frameCount * MemoryLayout<Int16>.size)
    }
}

protocol BuddyMicrophoneTransport: Sendable {
    func availableDevices() -> [AudioDeviceInfo]
    func supportsDirectInjection(deviceID: AudioDeviceID) -> Bool
    func repairAudibility(for device: AudioDeviceInfo) -> VirtualAudioDeviceAudibilityRepairResult
    func audibilitySnapshot(for device: AudioDeviceInfo) -> VirtualAudioDeviceAudibilitySnapshot
    func routeDiagnostic() -> String
    func startSession(deviceID: AudioDeviceID, sessionToken: UInt64) -> OSStatus
    func stopSession(deviceID: AudioDeviceID, sessionToken: UInt64) -> OSStatus
    func flushSession(deviceID: AudioDeviceID, sessionToken: UInt64) -> OSStatus
    func pushPCM16kMonoInt16(deviceID: AudioDeviceID, sessionToken: UInt64, data: Data) -> OSStatus
    func telemetry(deviceID: AudioDeviceID) -> BuddyMicrophoneTelemetry?
}

extension BuddyMicrophoneTransport {
    func telemetry(deviceID: AudioDeviceID) -> BuddyMicrophoneTelemetry? { nil }
}

struct CoreAudioBuddyMicrophoneTransport: BuddyMicrophoneTransport {
    private static let sessionControlPacketSize = 16
    private static let telemetryPacketSize = 48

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
        var telemetryAddr = AudioObjectPropertyAddress(
            mSelector: BuddyMicrophoneCustomProperty.telemetry,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &pushAddr),
              AudioObjectHasProperty(deviceID, &ctrlAddr),
              AudioObjectHasProperty(deviceID, &telemetryAddr)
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

    func startSession(deviceID: AudioDeviceID, sessionToken: UInt64) -> OSStatus {
        sendSessionCommand(.start, deviceID: deviceID, sessionToken: sessionToken)
    }

    func stopSession(deviceID: AudioDeviceID, sessionToken: UInt64) -> OSStatus {
        sendSessionCommand(.stop, deviceID: deviceID, sessionToken: sessionToken)
    }

    func flushSession(deviceID: AudioDeviceID, sessionToken: UInt64) -> OSStatus {
        sendSessionCommand(.flush, deviceID: deviceID, sessionToken: sessionToken)
    }

    func pushPCM16kMonoInt16(deviceID: AudioDeviceID, sessionToken: UInt64, data: Data) -> OSStatus {
        guard deviceID != AudioDeviceID(kAudioObjectUnknown), deviceID != 0 else {
            return kAudioHardwareBadObjectError
        }
        guard sessionToken != 0 else {
            return kAudioHardwareIllegalOperationError
        }
        var packet = Data(capacity: MemoryLayout<UInt64>.size + data.count)
        var tokenLE = sessionToken.littleEndian
        withUnsafeBytes(of: &tokenLE) { packet.append(contentsOf: $0) }
        packet.append(data)
        let cfData = packet as CFData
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

    func telemetry(deviceID: AudioDeviceID) -> BuddyMicrophoneTelemetry? {
        guard deviceID != AudioDeviceID(kAudioObjectUnknown), deviceID != 0 else { return nil }
        var address = AudioObjectPropertyAddress(
            mSelector: BuddyMicrophoneCustomProperty.telemetry,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &address) else { return nil }
        var rawPlist: Unmanaged<CFPropertyList>?
        var size = UInt32(MemoryLayout<Unmanaged<CFPropertyList>?>.size)
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &rawPlist) == noErr,
              let plist = rawPlist?.takeRetainedValue(),
              CFGetTypeID(plist) == CFDataGetTypeID()
        else { return nil }
        let data = plist as! CFData as Data
        guard data.count == Self.telemetryPacketSize else { return nil }
        return data.withUnsafeBytes { raw in
            func readUInt64(_ offset: Int) -> UInt64 {
                raw.loadUnaligned(fromByteOffset: offset, as: UInt64.self).littleEndian
            }
            func readUInt32(_ offset: Int) -> UInt32 {
                raw.loadUnaligned(fromByteOffset: offset, as: UInt32.self).littleEndian
            }
            let flags = readUInt32(40)
            return BuddyMicrophoneTelemetry(
                sessionToken: readUInt64(0),
                acceptedFrames: readUInt64(8),
                consumedFrames: readUInt64(16),
                droppedFrames: readUInt64(24),
                unheardFrames: readUInt64(32),
                sessionActive: (flags & 1) != 0,
                readerActive: (flags & 2) != 0
            )
        }
    }

    private func sendSessionCommand(
        _ command: BuddyMicrophoneCustomProperty.SessionCommand,
        deviceID: AudioDeviceID,
        sessionToken: UInt64
    ) -> OSStatus {
        guard deviceID != AudioDeviceID(kAudioObjectUnknown), deviceID != 0 else {
            return kAudioHardwareBadObjectError
        }
        guard sessionToken != 0 else {
            return kAudioHardwareIllegalOperationError
        }
        var packet = Data(capacity: Self.sessionControlPacketSize)
        var cmdLE = command.rawValue.littleEndian
        var reservedLE: UInt32 = 0
        var tokenLE = sessionToken.littleEndian
        withUnsafeBytes(of: &cmdLE) { packet.append(contentsOf: $0) }
        withUnsafeBytes(of: &reservedLE) { packet.append(contentsOf: $0) }
        withUnsafeBytes(of: &tokenLE) { packet.append(contentsOf: $0) }
        let cfData = packet as CFData
        var plist: CFPropertyList = cfData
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
