import Foundation

enum BuddyMicrophoneDevicePolicy {
    /// User-facing input-only virtual microphone UID.
    static let deviceUID = "BuddyMic2ch_UID"
    static let deviceName = "Remote Buddy Mic"

    static func isBuddyMicrophoneUID(_ uid: String) -> Bool {
        uid == deviceUID
    }

    static func device(in devices: [AudioDeviceInfo]) -> AudioDeviceInfo? {
        // A display name can be shared by unrelated devices; only the driver UID proves identity.
        devices.first { $0.uid == deviceUID }
    }

    static func resolveOutputDevice(for requestedUID: String, in devices: [AudioDeviceInfo]) -> AudioDeviceInfo? {
        if isBuddyMicrophoneUID(requestedUID) {
            return device(in: devices)
        }
        return devices.first { $0.uid == requestedUID }
    }

    static func displayName(for device: AudioDeviceInfo) -> String {
        device.uid == deviceUID ? deviceName : device.name
    }

    static func status(in devices: [AudioDeviceInfo]) -> LocalizedMessage {
        if let device = device(in: devices) {
            return LocalizedMessage("audio.compatibility.device_detected", arguments: [displayName(for: device)])
        }
        return LocalizedMessage("audio.compatibility.device_not_detected", arguments: [deviceName])
    }
}
