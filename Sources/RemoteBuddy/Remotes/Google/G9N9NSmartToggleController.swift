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
    /// Whether the voice tool's own process is recording, from any microphone. `nil` when
    /// `VoiceToolRecordingMonitor` is not in use or has not reported in this session.
    var voiceToolIsRecording: Bool?
    /// The round is closing because the voice tool stopped or never started, not because of a
    /// key press, so a press that arrives meanwhile asks for a new round.
    var isClosingAfterVoiceToolStopped = false
    /// Open the microphone again once the remote has confirmed the close.
    var restartsAfterClose = false
    /// A key press that arrived before the voice tool confirmed its start.
    var pressAwaitingVoiceTool: ScheduledOperation?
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
        pressAwaitingVoiceTool?.cancel()
        pressAwaitingVoiceTool = nil
    }

    /// Forgets what the voice tool did in the round that just ended.
    func resetVoiceToolState() {
        suppressNextTapStopOnClose = false
        observedVirtualMicClientActive = false
        virtualMicClientStoppedAt = nil
        voiceToolIsRecording = nil
        isClosingAfterVoiceToolStopped = false
        restartsAfterClose = false
    }

    func reset() {
        cancelTimers()
        resetVoiceToolState()
        handsFreeEnteredAt = nil
        prematureStopRecoveryCount = 0
        bridge = nil
        state.reset()
    }
}
