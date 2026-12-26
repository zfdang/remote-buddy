import Foundation

/// State machine for Chromecast G9N9N physical voice button smart-toggle mode:
/// - Short press & release (`< holdThreshold`, or within the `0x011B` delayed
///   `ATVV STREAM STOP` window `1.0s...1.5s` when no audio frames were decoded) keeps the
///   voice session alive and triggers an ATVV `MIC_OPEN` (`0x0C`) reopen so the user can speak
///   hands-free until the next press.
/// - Long press (`>= holdThreshold`) behaves as standard hold-to-talk and stops on release.
struct G9N9NSmartToggleState: Equatable {
    static let holdThreshold: TimeInterval = 0.7
    // Observed 0x011B compatible firmwares withhold audio on a quick tap and emit
    // ATVV STREAM STOP around 1.28s–1.30s; match 1.0s...1.5s with zero decoded audio.
    static let delayedZeroAudioShortTapRange: ClosedRange<TimeInterval> = 1.0...1.5
    // Give G9N9N firmware (e.g. A3 / fw 26.0) time to tear down audio DMA
    // after ATVV STREAM STOP before issuing a back-to-back host MIC_OPEN.
    static let reopenSettleDelay: TimeInterval = 0.12
    static let reopenTimeout: TimeInterval = 5
    static let maximumHandsFreeDuration: TimeInterval = VoiceAutoStopDuration.fiveMinutes.timeInterval
    /// A3 / 26.5 firmware echoes a zero-length `AUDIO_START` + `AUDIO_STOP` pair right
    /// after the stop that ends a hands-free session. A start inside this window is that
    /// echo, not a new press, and must not reopen the mic or start another tap.
    static let handsFreeStopEchoWindow: TimeInterval = 0.3
    /// A3 / 26.5 firmware can also echo a zero-length `AUDIO_START` + `AUDIO_STOP` pair
    /// 0–33 ms after the initial short-tap release, before host `MIC_OPEN` is sent. Treating
    /// that echo as a second press aborts the session before hands-free even begins.
    static let shortTapStopEchoWindow: TimeInterval = reopenSettleDelay
    /// Safety fallback when an ignored short-tap echo/bounce does not emit a trailing `00 02`.
    static let shortTapEchoStopFallbackDelay: TimeInterval = 0.25
    /// If a Capture-mode hands-free stream stops within this window with no `capture_continuation`
    /// (e.g. a trailing `00 02` from a late button bounce), transparently reopen once.
    static let prematureCaptureStopRecoveryWindow: TimeInterval = 0.25

    static func isHandsFreeStopEcho(lastStopAt: TimeInterval?, now: TimeInterval) -> Bool {
        guard let lastStopAt else { return false }
        let elapsed = now - lastStopAt
        return elapsed >= 0 && elapsed < handsFreeStopEchoWindow
    }

    static func isShortTapStopEcho(lastStopAt: TimeInterval?, now: TimeInterval) -> Bool {
        guard let lastStopAt else { return false }
        let elapsed = now - lastStopAt
        return elapsed >= 0 && elapsed < shortTapStopEchoWindow
    }

    static func remainingReopenSettleDelay(
        lastStreamStopAt: TimeInterval?,
        now: TimeInterval
    ) -> TimeInterval {
        guard let lastStreamStopAt else { return 0 }
        let elapsed = max(0, now - lastStreamStopAt)
        let remaining = reopenSettleDelay - elapsed
        return remaining > 0.000_001 ? remaining : 0
    }

    enum Phase: Equatable {
        case idle
        case physicalPressed(bridgeID: UUID, startedAt: TimeInterval, physicalReleasedAt: TimeInterval?)
        case awaitingReopen(bridgeID: UUID)
        case handsFreeActive(bridgeID: UUID)
        case closing(bridgeID: UUID)
    }

    private(set) var phase: Phase = .idle
    private(set) var generation: UInt64 = 0
    /// Monotonic token for the overall smart-toggle session.
    private(set) var sessionGeneration: UInt64 = 0
    /// Start uptime of a press reported only as `0x08` and opened by the host `MIC_OPEN`.
    /// Such a stream normally has no release, but one that still arrives is timed from here.
    private var onRequestPressStartedAt: TimeInterval?

    var ownerBridgeID: UUID? {
        switch phase {
        case .idle:
            return nil
        case let .physicalPressed(id, _, _),
             let .awaitingReopen(id),
             let .handsFreeActive(id),
             let .closing(id):
            return id
        }
    }

    var isActive: Bool {
        phase != .idle
    }

    var isAwaitingReopen: Bool {
        if case .awaitingReopen = phase { return true }
        return false
    }

    var isAwaitingReopenWithPendingPreparationRelease: Bool {
        if case let .physicalPressed(_, _, releasedAt) = phase {
            return releasedAt != nil
        }
        return false
    }

    mutating func beginPhysicalPress(bridgeID: UUID, at uptime: TimeInterval) {
        sessionGeneration &+= 1
        generation &+= 1
        onRequestPressStartedAt = nil
        phase = .physicalPressed(bridgeID: bridgeID, startedAt: uptime, physicalReleasedAt: nil)
    }

    /// A press reported only as `0x08` has no hold phase: the stream stays open until the host
    /// closes it, so the session is hands-free at once and the next `0x08` is the second press.
    mutating func beginOnRequestPress(bridgeID: UUID, at uptime: TimeInterval) {
        sessionGeneration &+= 1
        generation &+= 1
        onRequestPressStartedAt = uptime
        phase = .handsFreeActive(bridgeID: bridgeID)
    }

    private func pressTiming(for bridgeID: UUID) -> (startedAt: TimeInterval, releasedAt: TimeInterval?)? {
        switch phase {
        case let .physicalPressed(id, startedAt, releasedAt):
            return id == bridgeID ? (startedAt, releasedAt) : nil
        case let .handsFreeActive(id):
            guard id == bridgeID, let onRequestPressStartedAt else { return nil }
            return (onRequestPressStartedAt, nil)
        case .idle, .awaitingReopen, .closing:
            return nil
        }
    }

    private func isShortTapRelease(
        startedAt: TimeInterval,
        releaseTime: TimeInterval,
        hasReceivedAudio: Bool,
        allowsDelayedZeroAudioShortTap: Bool
    ) -> Bool {
        let elapsed = releaseTime - startedAt
        if elapsed < Self.holdThreshold {
            return true
        }
        guard allowsDelayedZeroAudioShortTap, !hasReceivedAudio else { return false }
        return Self.delayedZeroAudioShortTapRange.contains(elapsed)
    }

    mutating func recordShortReleaseDuringPreparation(
        bridgeID: UUID,
        stopReason: BluetoothVoiceStopReason?,
        localCloseRequested: Bool,
        hasReceivedAudio: Bool,
        allowsDelayedZeroAudioShortTap: Bool = false,
        at uptime: TimeInterval
    ) -> Bool {
        guard let press = pressTiming(for: bridgeID),
              stopReason == .remoteNotification,
              !localCloseRequested
        else { return false }
        let releaseTime = press.releasedAt ?? uptime
        guard isShortTapRelease(
            startedAt: press.startedAt,
            releaseTime: releaseTime,
            hasReceivedAudio: hasReceivedAudio,
            allowsDelayedZeroAudioShortTap: allowsDelayedZeroAudioShortTap
        ) else { return false }
        onRequestPressStartedAt = nil
        phase = .physicalPressed(bridgeID: bridgeID, startedAt: press.startedAt, physicalReleasedAt: releaseTime)
        return true
    }

    func shouldReopenOnPhysicalStop(
        bridgeID: UUID,
        stopReason: BluetoothVoiceStopReason?,
        localCloseRequested: Bool,
        hasReceivedAudio: Bool,
        allowsDelayedZeroAudioShortTap: Bool = false,
        at uptime: TimeInterval
    ) -> Bool {
        guard let press = pressTiming(for: bridgeID),
              stopReason == .remoteNotification,
              !localCloseRequested
        else { return false }
        let releaseTime = press.releasedAt ?? uptime
        return isShortTapRelease(
            startedAt: press.startedAt,
            releaseTime: releaseTime,
            hasReceivedAudio: hasReceivedAudio,
            allowsDelayedZeroAudioShortTap: allowsDelayedZeroAudioShortTap
        )
    }

    @discardableResult
    mutating func enterAwaitingReopen(bridgeID: UUID) -> UInt64 {
        generation &+= 1
        onRequestPressStartedAt = nil
        phase = .awaitingReopen(bridgeID: bridgeID)
        return generation
    }

    @discardableResult
    mutating func enterHandsFreeActive(bridgeID: UUID) -> UInt64? {
        guard case .awaitingReopen(bridgeID) = phase else { return nil }
        generation &+= 1
        onRequestPressStartedAt = nil
        phase = .handsFreeActive(bridgeID: bridgeID)
        return generation
    }

    func shouldStopOnRemoteOpenRequest(bridgeID: UUID) -> Bool {
        switch phase {
        case let .physicalPressed(id, _, releasedAt):
            return id == bridgeID && releasedAt != nil
        case let .awaitingReopen(id),
             let .handsFreeActive(id),
             let .closing(id):
            return id == bridgeID
        case .idle:
            return false
        }
    }

    func shouldStopOnRemoteAudioStart(
        bridgeID: UUID,
        interaction: UInt8?,
        activeSessionID: UInt8?,
        incomingSessionID: UInt8?
    ) -> Bool {
        switch phase {
        case let .closing(id):
            return id == bridgeID
        case let .handsFreeActive(id):
            guard id == bridgeID else { return false }
            if interaction == 0x03 { return true }
            if let incomingSessionID, incomingSessionID != activeSessionID { return true }
            return false
        case let .awaitingReopen(id):
            guard id == bridgeID else { return false }
            return interaction == 0x03
        case let .physicalPressed(id, _, releasedAt):
            return id == bridgeID && releasedAt != nil && interaction == 0x03
        case .idle:
            return false
        }
    }

    @discardableResult
    mutating func enterClosing(bridgeID: UUID) -> UInt64? {
        switch phase {
        case let .physicalPressed(id, _, releasedAt) where releasedAt != nil:
            guard id == bridgeID else { return nil }
            generation &+= 1
            onRequestPressStartedAt = nil
            phase = .closing(bridgeID: bridgeID)
            return generation
        case let .awaitingReopen(id), let .handsFreeActive(id):
            guard id == bridgeID else { return nil }
            generation &+= 1
            onRequestPressStartedAt = nil
            phase = .closing(bridgeID: bridgeID)
            return generation
        case let .closing(id):
            return id == bridgeID ? generation : nil
        case .idle, .physicalPressed:
            return nil
        }
    }

    mutating func reset() {
        sessionGeneration &+= 1
        generation &+= 1
        onRequestPressStartedAt = nil
        phase = .idle
    }
}
