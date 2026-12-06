import Foundation

@MainActor
final class G9N9NSmartToggleController {
    var state = G9N9NSmartToggleState()
    weak var bridge: BluetoothRemoteBridge?
    var reopenTimer: DispatchSourceTimer?
    var deadlineTimer: DispatchSourceTimer?
    var silenceNoticeTimer: DispatchSourceTimer?

    var isActive: Bool { state.isActive }
    var isAwaitingReopen: Bool { state.isAwaitingReopen }
    var ownerBridgeID: UUID? { state.ownerBridgeID }
    var phase: G9N9NSmartToggleState.Phase { state.phase }
    var generation: UInt64 { state.generation }

    func cancelTimers() {
        reopenTimer?.cancel()
        reopenTimer = nil
        deadlineTimer?.cancel()
        deadlineTimer = nil
        silenceNoticeTimer?.cancel()
        silenceNoticeTimer = nil
    }

    func reset() {
        cancelTimers()
        bridge = nil
        state.reset()
    }
}
