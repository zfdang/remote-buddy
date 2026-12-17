import Combine
import Foundation

/// Bluetooth connection, per-remote telemetry, and BTLE logging state observed by
/// device status cards, onboarding, and menu bar presentation without invalidating
/// unrelated `BridgeAppModel` observers.
@MainActor
final class DeviceConnectionPresentation: ObservableObject {
    @Published var connectionStatus = LocalizedMessage("bluetooth.status.initializing")
    @Published var isConnected = false
    @Published var connectedRemoteProfileIDs = Set<UUID>()
    @Published var remoteConnectionStates: [UUID: RemoteConnectionDisplayState] = [:]
    @Published var remoteBatteryLevels: [UUID: Int] = [:]
    @Published var remotePowerStates: [UUID: RemotePowerState] = [:]
    @Published var remoteSystemDeviceNames: [UUID: String] = [:]
    @Published var remoteDeviceInformation: [UUID: RemoteDeviceInformation] = [:]
    @Published var bluetoothLoggingProfileStatus: BluetoothLoggingProfileStatus = .unknown
    @Published var btleServerLogRedactedObserved = false
    @Published var vendorGATTButtonObservedProfileIDs = Set<UUID>()
}

/// Virtual microphone device inventory and audio output readiness observed by
/// audio routing controls without invalidating unrelated `BridgeAppModel` observers.
@MainActor
final class AudioPresentation: ObservableObject {
    @Published var audioStatus = LocalizedMessage("audio.output.none_selected")
    @Published var buddyMicrophoneStatus = LocalizedMessage("audio.compatibility.checking")
    @Published var audioDevices: [AudioDeviceInfo] = []
    @Published var isAudioOutputReady = false {
        didSet {
            if isAudioOutputReady {
                isAudioOutputVerified = true
            }
        }
    }
    /// The last configuration of the selected output succeeded. Idle release stops
    /// the engine but keeps this result; a failed configuration or stop clears it.
    @Published var isAudioOutputVerified = false
}
