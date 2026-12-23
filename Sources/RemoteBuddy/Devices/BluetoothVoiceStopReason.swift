import Foundation

/// Describes the observed transport event, not whether the user physically released Voice.
enum BluetoothVoiceStopReason: String {
    case remoteNotification = "remote_notification"
    case remoteMicrophoneRefused = "remote_microphone_refused"
    case localStop = "local_stop"
    case bridgeStopped = "bridge_stopped"
    case peripheralReset = "peripheral_reset"
    case disconnected
    case systemSuspended = "system_suspended"
    case bluetoothPoweredOff = "bluetooth_powered_off"
    case bluetoothResetting = "bluetooth_resetting"
    case centralReleased = "central_released"
    case writeResponseFailure = "write_response_failure"
    case flowControlTimeout = "flow_control_timeout"
    case closeUnacknowledged = "close_unacknowledged"
    case closeRetryExhausted = "close_retry_exhausted"
    case unsupportedCodec = "unsupported_codec"
    case sessionReplaced = "session_replaced"
    case decodeBacklog = "decode_backlog"
    case unsupportedAudio = "unsupported_audio"
    case initializationFailed = "initialization_failed"
    case audioStallTimeout = "audio_stall_timeout"
}

struct BluetoothAudioNotificationDiagnostics: Equatable, Sendable {
    private(set) var packetCount = 0
    private(set) var byteCount = 0
    private(set) var maxGapMilliseconds: Int?
    /// UTC arrival timestamp of the trailing packet that ended the maximum inter-packet gap
    /// (the gap spans `[maxGapAt - maxGapMilliseconds, maxGapAt]`).
    private(set) var maxGapAt: Date?
    private var lastPacketUptime: TimeInterval?

    mutating func reset() {
        packetCount = 0
        byteCount = 0
        maxGapMilliseconds = nil
        maxGapAt = nil
        lastPacketUptime = nil
    }

    mutating func recordPacket(byteCount: Int, at uptime: TimeInterval, date: Date) {
        packetCount += 1
        self.byteCount += byteCount
        if let previousUptime = lastPacketUptime {
            let gapMilliseconds = max(0, Int(((uptime - previousUptime) * 1_000).rounded()))
            if maxGapMilliseconds.map({ gapMilliseconds > $0 }) ?? true {
                maxGapMilliseconds = gapMilliseconds
                maxGapAt = date
            }
        }
        lastPacketUptime = uptime
    }
}

/// A queued decoder callback can arrive after the next transport session starts.
struct BluetoothVoiceStop: Sendable {
    let reason: BluetoothVoiceStopReason?
    let at: TimeInterval
    let sessionID: UInt8
    let localCloseRequested: Bool
    let audioPacketCount: Int
    let audioByteCount: Int
    let maxAudioGapMilliseconds: Int?
    /// UTC arrival timestamp of the packet that ended the maximum inter-packet gap.
    let maxAudioGapAt: Date?

    @MainActor init(_ bridge: BluetoothRemoteBridge) {
        reason = bridge.lastVoiceStopReason
        at = bridge.lastVoiceStopAt ?? bridge.nowUptime()
        sessionID = bridge.activeStreamSessionID ?? bridge.sessionID
        localCloseRequested = bridge.localMicrophoneCloseRequested
        audioPacketCount = bridge.streamAudioDiagnostics.packetCount
        audioByteCount = bridge.streamAudioDiagnostics.byteCount
        maxAudioGapMilliseconds = bridge.streamAudioDiagnostics.maxGapMilliseconds
        maxAudioGapAt = bridge.streamAudioDiagnostics.maxGapAt
    }
}
