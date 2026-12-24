import CoreGraphics
import Foundation

/// Dispatches a modifier+key custom shortcut at `.cghidEventTap` with a short
/// non-blocking hold between key-down and key-up so HID-level global shortcut
/// listeners (such as Doubao IME) observe the chord reliably without leaving
/// synthetic modifiers stuck in `.hidSystemState`.
final class HIDCompatibleShortcutSession: @unchecked Sendable {
    static let shared = HIDCompatibleShortcutSession()
    static let defaultHoldDuration: TimeInterval = 0.09
    private static let unconfirmedReleaseWindow: TimeInterval = 0.5

    private struct PendingRelease {
        let generation: UInt64
        let operationID: String
        let startedAt: TimeInterval
        let keyCode: CGKeyCode?
        let attemptedModifiers: [ShortcutEventSequence.SelectedModifier]
        let ownedFlags: CGEventFlags
        let source: CGEventSource
        let hardwareFlags: () -> CGEventFlags
        let eventPoster: (CGEvent) -> Bool
        let recoveryScheduler: OperationScheduler
        let logger: (String) -> Void
        var submittedCount: Int
        var scheduledRelease: ScheduledOperation?
    }

    private let lock = NSRecursiveLock()
    private var generation: UInt64 = 0
    private var recoveries: [CGKeyCode: (id: UUID, operation: ScheduledOperation)] = [:]
    private var pendingRelease: PendingRelease?
    private var unconfirmedReleasedModifiers: CGEventFlags = []
    private var lastReleaseUptime: TimeInterval = 0

    var activeOwnedModifiers: CGEventFlags {
        lock.lock()
        defer { lock.unlock() }
        return pendingRelease?.ownedFlags ?? []
    }

    var hasPendingRelease: Bool {
        lock.lock()
        defer { lock.unlock() }
        return pendingRelease != nil
    }

    func flushPendingReleaseIfNeeded(
        uptime: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        lock.lock()
        defer { lock.unlock() }
        flushPendingReleaseLocked(reason: "flushed", uptime: uptime)
    }

    @discardableResult
    func send(
        keyCode: CGKeyCode,
        modifiers requested: CGEventFlags,
        hardwareFlags rawHardwareFlags: @escaping () -> CGEventFlags,
        eventPoster: @escaping (CGEvent) -> Bool = ShortcutEventSequence.postHID,
        holdDuration: TimeInterval = HIDCompatibleShortcutSession.defaultHoldDuration,
        holdScheduler: @escaping OperationScheduler = ScheduledOperation.mainQueue,
        recoveryScheduler: @escaping OperationScheduler = ScheduledOperation.mainQueue,
        uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        logger: @escaping (String) -> Void = { AppLogger.shared.write($0) }
    ) -> Bool {
        dispatch(
            keyCode: keyCode,
            modifiers: requested,
            hardwareFlags: rawHardwareFlags,
            eventPoster: eventPoster,
            holdDuration: holdDuration,
            holdScheduler: holdScheduler,
            recoveryScheduler: recoveryScheduler,
            uptime: uptime,
            logger: logger
        )
    }

    @discardableResult
    func sendStandaloneModifier(
        keyCode: CGKeyCode,
        hardwareFlags rawHardwareFlags: @escaping () -> CGEventFlags,
        eventPoster: @escaping (CGEvent) -> Bool = ShortcutEventSequence.postHID,
        holdDuration: TimeInterval = HIDCompatibleShortcutSession.defaultHoldDuration,
        holdScheduler: @escaping OperationScheduler = ScheduledOperation.mainQueue,
        recoveryScheduler: @escaping OperationScheduler = ScheduledOperation.mainQueue,
        uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        logger: @escaping (String) -> Void = { AppLogger.shared.write($0) }
    ) -> Bool {
        let requested = ShortcutEventSequence.modifierFlags(for: keyCode)
        guard !requested.isEmpty else {
            let operationID = UUID().uuidString
            logger(
                "HID SHORTCUT SEQUENCE operation_id=\(operationID) phase=completed result=failed " +
                    "reason=unsupported_modifier key_code=\(keyCode) submitted_events=0 " +
                    "cleanup_failed=false elapsed_ms=0 user_visible_result=unknown"
            )
            return false
        }
        return dispatch(
            keyCode: nil,
            modifiers: requested,
            hardwareFlags: rawHardwareFlags,
            eventPoster: eventPoster,
            holdDuration: holdDuration,
            holdScheduler: holdScheduler,
            recoveryScheduler: recoveryScheduler,
            uptime: uptime,
            logger: logger
        )
    }

    private func dispatch(
        keyCode: CGKeyCode?,
        modifiers requested: CGEventFlags,
        hardwareFlags rawHardwareFlags: @escaping () -> CGEventFlags,
        eventPoster: @escaping (CGEvent) -> Bool,
        holdDuration: TimeInterval,
        holdScheduler: @escaping OperationScheduler,
        recoveryScheduler: @escaping OperationScheduler,
        uptime: @escaping () -> TimeInterval,
        logger: @escaping (String) -> Void
    ) -> Bool {
        lock.lock()
        defer { lock.unlock() }

        // Complete any in-flight HID shortcut before starting a new one so rapid
        // presses never overlap or leave stale modifiers held.
        flushPendingReleaseLocked(reason: "preempted", uptime: uptime)

        let hardwareFlags = { KeyboardHardwareModifierPolicy.mappedActionFlags(rawHardwareFlags()) }
        let operationID = UUID().uuidString
        let startedAt = uptime()
        let prefix = "HID SHORTCUT SEQUENCE operation_id=\(operationID)"
        let selectedModifiers = ShortcutEventSequence.selectedModifiers(for: requested)
        let standaloneSuffix = keyCode == nil ? " standalone_modifier=true" : ""
        logger(
            "\(prefix) phase=requested\(standaloneSuffix) modifier_count=\(selectedModifiers.count) " +
                "side_specific=\(selectedModifiers.contains { $0.sideSpecific }) " +
                "hold_ms=\(Int((max(0, holdDuration) * 1_000).rounded())) tap=hid"
        )

        guard let source = CGEventSource(stateID: .privateState) else {
            logger(
                "\(prefix) phase=completed result=failed reason=source_unavailable " +
                    "submitted_events=0 cleanup_failed=false elapsed_ms=0 user_visible_result=unknown"
            )
            return false
        }

        let observedAtStart = hardwareFlags()
        let physicalAtStart = filteringReleasedModifiersLocked(
            observed: observedAtStart,
            now: startedAt
        )
        let owned = selectedModifiers.filter { modifier in
            // An earlier failed release can still appear held after the snapshot window.
            if recoveries[modifier.key] != nil { return true }
            if modifier.sideSpecific {
                return !physicalAtStart.contains(modifier.deviceBit)
            }
            return !physicalAtStart.contains(modifier.flag)
        }
        if keyCode == nil && owned.isEmpty {
            logger(
                "\(prefix) phase=completed result=submitted reason=already_held " +
                    "submitted_events=0 cleanup_failed=false elapsed_ms=0 user_visible_result=unknown"
            )
            return true
        }
        let ownedFlags = owned.reduce(into: CGEventFlags()) { flags, modifier in
            flags.formUnion(modifier.flag)
            flags.formUnion(modifier.deviceBit)
        }

        var synthetic: CGEventFlags = []
        var attemptedModifiers: [ShortcutEventSequence.SelectedModifier] = []
        var submitted = 0
        var failureReason: String?

        func emitPress(_ code: CGKeyCode, modifier: Bool) -> Bool {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true) else {
                return false
            }
            if modifier { event.type = .flagsChanged }
            let intrinsicKeyFlags: CGEventFlags = modifier
                ? []
                : event.flags.intersection([.maskSecondaryFn, .maskNumericPad])
            let observed = hardwareFlags()
            let physical = ShortcutEventSequence.hardwareFlags(
                observed,
                excludingOwned: ownedFlags.union(unconfirmedReleasedModifiers)
            )
            event.flags = synthetic.union(physical).union(intrinsicKeyFlags)
            event.setIntegerValueField(.eventSourceUserData, value: KeyboardInjector.syntheticEventMarker)
            let accepted = eventPoster(event)
            logger(
                "\(prefix) phase=event key_code=\(code) edge=down " +
                    "modifier_flags=\(event.flags.rawValue) tap=hid submitted=\(accepted)"
            )
            if accepted { submitted += 1 }
            return accepted
        }

        for modifier in owned {
            // This press takes over cleanup for this key. Keep unrelated retries alive.
            recoveries.removeValue(forKey: modifier.key)?.operation.cancel()
            synthetic.formUnion(modifier.flag)
            synthetic.formUnion(modifier.deviceBit)
            attemptedModifiers.append(modifier)
            if !emitPress(modifier.key, modifier: true) {
                failureReason = "modifier_down_failed"
                break
            }
        }

        var attemptedKeyDown = false
        if failureReason == nil, let keyCode {
            attemptedKeyDown = true
            if !emitPress(keyCode, modifier: false) {
                failureReason = "key_down_failed"
            }
        }

        if let failureReason {
            let cleanupFailed = releaseEventsLocked(
                operationID: operationID,
                keyCode: keyCode,
                includeKeyUp: attemptedKeyDown,
                attemptedModifiers: attemptedModifiers,
                ownedFlags: ownedFlags,
                source: source,
                hardwareFlags: hardwareFlags,
                eventPoster: eventPoster,
                recoveryScheduler: recoveryScheduler,
                logger: logger,
                submitted: &submitted
            )
            if !ownedFlags.isEmpty {
                unconfirmedReleasedModifiers.formUnion(ownedFlags)
                unconfirmedReleasedModifiers.formIntersection(hardwareFlags())
                lastReleaseUptime = uptime()
            }
            let elapsed = Int(max(0, uptime() - startedAt) * 1_000)
            logger(
                "\(prefix) phase=completed result=failed reason=\(failureReason) " +
                    "submitted_events=\(submitted) cleanup_failed=\(cleanupFailed) " +
                    "elapsed_ms=\(elapsed) user_visible_result=unknown"
            )
            return false
        }

        generation &+= 1
        let activeGeneration = generation
        let delay = max(0, holdDuration)
        var pending = PendingRelease(
            generation: activeGeneration,
            operationID: operationID,
            startedAt: startedAt,
            keyCode: keyCode,
            attemptedModifiers: attemptedModifiers,
            ownedFlags: ownedFlags,
            source: source,
            hardwareFlags: hardwareFlags,
            eventPoster: eventPoster,
            recoveryScheduler: recoveryScheduler,
            logger: logger,
            submittedCount: submitted,
            scheduledRelease: nil
        )
        pendingRelease = pending

        if delay == 0 {
            flushPendingReleaseLocked(reason: "none", uptime: uptime)
            return true
        }

        let operation = holdScheduler(delay) { [weak self] in
            self?.completeScheduledRelease(generation: activeGeneration, uptime: uptime)
        }
        if pendingRelease?.generation == activeGeneration {
            pending.scheduledRelease = operation
            pendingRelease = pending
        } else {
            operation.cancel()
        }
        return true
    }

    private func completeScheduledRelease(
        generation expectedGeneration: UInt64,
        uptime: () -> TimeInterval
    ) {
        lock.lock()
        defer { lock.unlock() }
        guard pendingRelease?.generation == expectedGeneration else { return }
        flushPendingReleaseLocked(reason: "none", uptime: uptime)
    }

    private func flushPendingReleaseLocked(
        reason completionReason: String,
        uptime: () -> TimeInterval
    ) {
        guard let pending = pendingRelease else { return }
        pendingRelease = nil
        pending.scheduledRelease?.cancel()

        var submitted = pending.submittedCount
        let cleanupFailed = releaseEventsLocked(
            operationID: pending.operationID,
            keyCode: pending.keyCode,
            includeKeyUp: pending.keyCode != nil,
            attemptedModifiers: pending.attemptedModifiers,
            ownedFlags: pending.ownedFlags,
            source: pending.source,
            hardwareFlags: pending.hardwareFlags,
            eventPoster: pending.eventPoster,
            recoveryScheduler: pending.recoveryScheduler,
            logger: pending.logger,
            submitted: &submitted
        )

        if !pending.ownedFlags.isEmpty {
            // A clean snapshot confirms release immediately. A later physical press
            // of the same key must not be mistaken for our previous chord.
            unconfirmedReleasedModifiers.formUnion(pending.ownedFlags)
            unconfirmedReleasedModifiers.formIntersection(pending.hardwareFlags())
            lastReleaseUptime = uptime()
        }

        let elapsed = Int(max(0, uptime() - pending.startedAt) * 1_000)
        let prefix = "HID SHORTCUT SEQUENCE operation_id=\(pending.operationID)"
        let result = cleanupFailed ? "failed" : "submitted"
        let reason = cleanupFailed ? "release_failed" : completionReason
        pending.logger(
            "\(prefix) phase=completed result=\(result) reason=\(reason) " +
                "submitted_events=\(submitted) cleanup_failed=\(cleanupFailed) " +
                "elapsed_ms=\(elapsed) user_visible_result=unknown"
        )
    }

    private func releaseEventsLocked(
        operationID: String,
        keyCode: CGKeyCode?,
        includeKeyUp: Bool,
        attemptedModifiers: [ShortcutEventSequence.SelectedModifier],
        ownedFlags: CGEventFlags,
        source: CGEventSource,
        hardwareFlags: @escaping () -> CGEventFlags,
        eventPoster: @escaping (CGEvent) -> Bool,
        recoveryScheduler: @escaping OperationScheduler,
        logger: @escaping (String) -> Void,
        submitted: inout Int
    ) -> Bool {
        let prefix = "HID SHORTCUT SEQUENCE operation_id=\(operationID)"
        var synthetic = attemptedModifiers.reduce(into: CGEventFlags()) { flags, modifier in
            flags.formUnion(modifier.flag)
            flags.formUnion(modifier.deviceBit)
        }
        var cleanupFailed = false

        func emitRelease(_ code: CGKeyCode, modifier: Bool) -> Bool {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false) else {
                return false
            }
            if modifier { event.type = .flagsChanged }
            let intrinsicKeyFlags: CGEventFlags = modifier
                ? []
                : event.flags.intersection([.maskSecondaryFn, .maskNumericPad])
            let physical = ShortcutEventSequence.hardwareFlags(
                hardwareFlags(),
                excludingOwned: ownedFlags.union(unconfirmedReleasedModifiers)
            )
            event.flags = synthetic.union(physical).union(intrinsicKeyFlags)
            event.setIntegerValueField(.eventSourceUserData, value: KeyboardInjector.syntheticEventMarker)
            let accepted = eventPoster(event)
            logger(
                "\(prefix) phase=event key_code=\(code) edge=up " +
                    "modifier_flags=\(event.flags.rawValue) tap=hid submitted=\(accepted)"
            )
            if accepted { submitted += 1 }
            return accepted
        }

        if includeKeyUp, let keyCode {
            if !emitRelease(keyCode, modifier: false) {
                if !emitRelease(keyCode, modifier: false) {
                    cleanupFailed = true
                }
            }
        }

        for modifier in attemptedModifiers.reversed() {
            synthetic.subtract(modifier.flag)
            synthetic.subtract(modifier.deviceBit)
            if !emitRelease(modifier.key, modifier: true) {
                if !emitRelease(modifier.key, modifier: true) {
                    cleanupFailed = true
                    scheduleModifierRelease(
                        modifier,
                        ownedFlags: ownedFlags,
                        source: source,
                        hardwareFlags: hardwareFlags,
                        eventPoster: eventPoster,
                        logger: logger,
                        schedule: recoveryScheduler
                    )
                }
            }
        }

        return cleanupFailed
    }

    func filteringReleasedModifiers(_ observed: CGEventFlags) -> CGEventFlags {
        lock.lock()
        defer { lock.unlock() }
        return filteringReleasedModifiersLocked(observed: observed, now: ProcessInfo.processInfo.systemUptime)
    }

    private func filteringReleasedModifiersLocked(
        observed: CGEventFlags,
        now: TimeInterval
    ) -> CGEventFlags {
        guard !unconfirmedReleasedModifiers.isEmpty else { return observed }
        if now - lastReleaseUptime > Self.unconfirmedReleaseWindow {
            unconfirmedReleasedModifiers = []
            return observed
        }
        let stillPresent = observed.intersection(unconfirmedReleasedModifiers)
        if stillPresent.isEmpty {
            unconfirmedReleasedModifiers = []
            return observed
        }
        unconfirmedReleasedModifiers = stillPresent
        return ShortcutEventSequence.hardwareFlags(
            observed,
            excludingOwned: unconfirmedReleasedModifiers
        )
    }

    private func scheduleModifierRelease(
        _ modifier: ShortcutEventSequence.SelectedModifier,
        ownedFlags: CGEventFlags,
        source: CGEventSource,
        hardwareFlags: @escaping () -> CGEventFlags,
        eventPoster: @escaping (CGEvent) -> Bool,
        logger: @escaping (String) -> Void,
        schedule: @escaping OperationScheduler,
        attempt: Int = 0
    ) {
        guard attempt < 8 else {
            logger("HID SHORTCUT RECOVERY result=exhausted attempts=8")
            return
        }
        let id = UUID()
        let operation = schedule(min(1, 0.05 * pow(2, Double(attempt)))) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            defer { self.lock.unlock() }
            guard self.recoveries[modifier.key]?.id == id else { return }
            self.recoveries.removeValue(forKey: modifier.key)
            let active = self.pendingRelease?.ownedFlags ?? []
            let physical = ShortcutEventSequence.hardwareFlags(
                self.filteringReleasedModifiers(hardwareFlags()),
                excludingOwned: ownedFlags
            ).union(active)
            if let event = CGEvent(keyboardEventSource: source, virtualKey: modifier.key, keyDown: false) {
                event.type = .flagsChanged
                event.flags = physical
                event.setIntegerValueField(.eventSourceUserData, value: KeyboardInjector.syntheticEventMarker)
                if eventPoster(event) { return }
            }
            self.scheduleModifierRelease(
                modifier,
                ownedFlags: ownedFlags,
                source: source,
                hardwareFlags: hardwareFlags,
                eventPoster: eventPoster,
                logger: logger,
                schedule: schedule,
                attempt: attempt + 1
            )
        }
        recoveries[modifier.key] = (id, operation)
    }
}
