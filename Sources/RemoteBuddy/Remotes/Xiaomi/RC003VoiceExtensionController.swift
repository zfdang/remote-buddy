import Foundation

@MainActor
final class RC003VoiceExtensionController {
    static let openTimeout: TimeInterval = 5
    static let interval: TimeInterval = 8
    static let maximumDuration: TimeInterval = 120

    let isEnabled: Bool
    weak var bridge: BluetoothRemoteBridge?
    var isActive = false
    var isAwaitingReopen = false
    var generation: UInt64 = 0
    var didReceiveAudio = false
    var extensionTimer: DispatchSourceTimer?
    var openTimer: DispatchSourceTimer?
    var deadlineTimer: DispatchSourceTimer?

    init(isEnabled: Bool) {
        self.isEnabled = isEnabled
    }

    func cancelTimers() {
        extensionTimer?.cancel()
        extensionTimer = nil
        openTimer?.cancel()
        openTimer = nil
        deadlineTimer?.cancel()
        deadlineTimer = nil
    }

    func reset() {
        cancelTimers()
        isActive = false
        isAwaitingReopen = false
        didReceiveAudio = false
        generation &+= 1
        bridge = nil
    }
}
