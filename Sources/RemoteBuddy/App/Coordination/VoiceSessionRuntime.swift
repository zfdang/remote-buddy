import Foundation

/// Main-queue voice state. Ending an owner also discards audio waiting for it.
@MainActor
final class VoiceSessionRuntime {
    var commandAudio = CommandVoiceActivationAudioBuffer()
    var voiceSessionID: UUID?
    var voiceAudioDeliveryGeneration = 0
    var voiceAudioDeliveryDiagnostic = VoiceAudioDeliveryDiagnostic()
    var isActive = false
    var loggedBluetoothVoiceAudioDeviceIdentifier: UUID?
    let pendingStart = BluetoothPendingAudioStart()
    var deferredVoiceStop: BluetoothVoiceStop?
    var stopRequested = false {
        didSet { if !stopRequested { deferredVoiceStop = nil } }
    }
    var pendingKeyRelease: (id: UUID, deviceIdentifier: UUID)?
    var activeDeviceIdentifier: UUID?
    var activeVoiceTarget: ResolvedVoiceTarget?
    var bluetoothVoiceTraceCounter: UInt64 = 0
    var activeBluetoothVoiceTraceID: UInt64?
    var bluetoothVoiceTraceStartedAt: Date?
    var bluetoothVoiceTraceModel: RemoteModel = .unknown
    var bluetoothVoiceDecodedBatchCount = 0
    var bluetoothVoiceDecodedSampleCount = 0
    var bluetoothVoiceHasNonZeroSample = false
    var bluetoothVoiceEnqueueFailureCount = 0
    var bluetoothVoiceTraceRoute = "none"
    var bluetoothVoiceTailDiagnostics = BluetoothVoiceTailDiagnostics()

    func begin(deviceIdentifier: UUID, voiceTarget: ResolvedVoiceTarget? = nil) {
        commandAudio.cancel()
        activeDeviceIdentifier = deviceIdentifier
        if let voiceTarget {
            activeVoiceTarget = voiceTarget
        }
        loggedBluetoothVoiceAudioDeviceIdentifier = nil
        bluetoothVoiceDecodedBatchCount = 0
        bluetoothVoiceDecodedSampleCount = 0
        bluetoothVoiceHasNonZeroSample = false
        isActive = true
    }

    func clearActiveVoiceTarget() {
        activeVoiceTarget = nil
    }

    func end() {
        activeDeviceIdentifier = nil
        loggedBluetoothVoiceAudioDeviceIdentifier = nil
        bluetoothVoiceHasNonZeroSample = false
        isActive = false
        pendingStart.cancel()
        stopRequested = false
        commandAudio.cancel()
    }
}
