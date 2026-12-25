import Foundation

@MainActor
final class G9N9NSmartToggleController {
    var state = G9N9NSmartToggleState()
    weak var bridge: BluetoothRemoteBridge?
    var reopenDelayTimer: ScheduledOperation?
    var reopenTimer: ScheduledOperation?
    var deadlineTimer: ScheduledOperation?
    var silenceNoticeTimer: DispatchSourceTimer?
    var clientStoppedDebounceTimer: ScheduledOperation?
    var suppressNextTapStopOnClose = false
    /// True once the companion virtual microphone input (`Remote Buddy Mic`) has been
    /// observed actively running during this session (e.g. a dictation tool opened it).
    var observedVirtualMicClientActive = false
    /// Uptime when `Remote Buddy Mic` transitioned from running (`true`) to stopped (`false`),
    /// cleared whenever it resumes (`true`), so stop-tap suppression uses the same 250 ms
    /// blip tolerance as the debounce timer.
    var virtualMicClientStoppedAt: TimeInterval?
    /// Owner and uptime of the hands-free session most recently ended by a remote stop.
    var lastHandsFreeStop: (bridgeID: UUID, at: TimeInterval)?
    /// Uptime when the current hands-free segment became active.
    var handsFreeEnteredAt: TimeInterval?
    /// Bounded retry count for recovering from a premature Capture-mode stop right after reopen.
    var prematureStopRecoveryCount = 0

    var isActive: Bool { state.isActive }
    var isAwaitingReopen: Bool { state.isAwaitingReopen }
    var ownerBridgeID: UUID? { state.ownerBridgeID }
    var phase: G9N9NSmartToggleState.Phase { state.phase }
    var generation: UInt64 { state.generation }
    var sessionGeneration: UInt64 { state.sessionGeneration }

    func cancelSegmentTimers() {
        reopenDelayTimer?.cancel()
        reopenDelayTimer = nil
        reopenTimer?.cancel()
        reopenTimer = nil
    }

    func cancelTimers() {
        cancelSegmentTimers()
        deadlineTimer?.cancel()
        deadlineTimer = nil
        silenceNoticeTimer?.cancel()
        silenceNoticeTimer = nil
        clientStoppedDebounceTimer?.cancel()
        clientStoppedDebounceTimer = nil
    }

    func reset() {
        cancelTimers()
        suppressNextTapStopOnClose = false
        observedVirtualMicClientActive = false
        virtualMicClientStoppedAt = nil
        handsFreeEnteredAt = nil
        prematureStopRecoveryCount = 0
        bridge = nil
        state.reset()
    }
}
