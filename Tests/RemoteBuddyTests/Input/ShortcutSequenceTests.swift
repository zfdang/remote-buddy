import AppKit
import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Shortcut modifier ownership")
@MainActor
struct ShortcutSequenceTests {
    private struct Posted {
        let code: UInt16
        let type: CGEventType
        let flags: CGEventFlags
        let marker: Int64
        init(_ event: CGEvent) {
            code = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
            type = event.type
            flags = event.flags
            marker = event.getIntegerValueField(.eventSourceUserData)
        }
    }

    @Test func shortcutDoesNotFeedSyntheticOptionBackIntoHardwareState() {
        var hardware: CGEventFlags = []
        var session: CGEventFlags = []
        var posted: [Posted] = []
        let requested: CGEventFlags = [.maskAlternate, .maskCommand,
            CGEventFlags(rawValue: 0x0020), CGEventFlags(rawValue: 0x0008)]
        #expect(ShortcutEventSequence.send(keyCode: 123, modifiers: requested,
            hardwareFlags: { hardware }, eventPoster: { event in
                ShortcutEventSequence.post(event, eventPoster: { location, submitted in
                    // Model HID-stage state being visible to the next hardware read.
                    if location == .cghidEventTap { hardware = submitted.flags }
                    session = submitted.flags
                    posted.append(Posted(submitted))
                })
            }, logger: { _ in }))
        #expect(posted.map(\.code) == [58, 55, 123, 123, 55, 58])
        #expect(hardware.intersection([.maskAlternate, .maskCommand]).isEmpty)
        #expect(session.intersection([.maskAlternate, .maskCommand]).isEmpty)
    }

    @Test(arguments: [ButtonAction.commandReturn, .shiftReturn, .commandCopy, .commandPaste,
        .commandRefresh, .commandMinimize, .commandClose, .commandQuit, .commandCut, .commandSelectAll, .commandUndo,
        .commandRedo, .commandFind, .commandSave, .commandDelete, .showDesktop,
        .missionControl, .notificationCenter, .spotlight, .spaceLeft, .spaceRight,
        .lockScreen, .screenshot])
    func builtInShortcutsUseModifierEdgesAndPropagateSubmissionFailure(action: ButtonAction) {
        var posted: [Posted] = []
        #expect(KeyboardInjector.send(action, accessibilityTrusted: { true }, secureInputEnabled: { false },
            shortcutEventPoster: { posted.append(Posted($0)); return true }, shortcutHardwareFlags: { [] }))
        #expect(posted.first?.type == .flagsChanged)
        #expect(posted.last?.type == .flagsChanged)
        #expect(posted.last?.flags.isEmpty == true)
        #expect(posted.filter { $0.type == .keyDown }.count == 1)
        #expect(posted.filter { $0.type == .keyUp }.count == 1)
        #expect(!KeyboardInjector.send(action, accessibilityTrusted: { true }, secureInputEnabled: { false },
            shortcutEventPoster: { _ in false }, shortcutHardwareFlags: { [] }))
    }

    @Test func everyBuiltInShortcutUsesItsConfiguredKeyDespiteNativeHomeFn() {
        let shortcuts: [(ButtonAction, UInt16, CGEventFlags)] = [
            (.commandReturn, 36, .maskCommand), (.shiftReturn, 36, .maskShift),
            (.commandCopy, 8, .maskCommand), (.commandPaste, 9, .maskCommand),
            (.commandMinimize, 46, .maskCommand),
            (.commandClose, 13, .maskCommand), (.commandQuit, 12, .maskCommand),
            (.commandCut, 7, .maskCommand), (.commandSelectAll, 0, .maskCommand),
            (.commandUndo, 6, .maskCommand), (.commandRedo, 6, [.maskCommand, .maskShift]),
            (.commandFind, 3, .maskCommand), (.commandSave, 1, .maskCommand),
            (.commandRefresh, 15, .maskCommand),
            (.commandDelete, 51, .maskCommand), (.showDesktop, 103, .maskSecondaryFn),
            (.missionControl, 126, [.maskControl, .maskSecondaryFn, .maskNumericPad]),
            (.notificationCenter, 45, .maskSecondaryFn),
            (.spotlight, 49, .maskCommand),
            (.spaceLeft, 123, [.maskControl, .maskSecondaryFn, .maskNumericPad]),
            (.spaceRight, 124, [.maskControl, .maskSecondaryFn, .maskNumericPad]),
            (.lockScreen, 12, [.maskControl, .maskCommand]),
            (.screenshot, 23, [.maskCommand, .maskShift]),
        ]
        for (action, code, flags) in shortcuts {
            var posted: [Posted] = []
            #expect(KeyboardInjector.send(action, accessibilityTrusted: { true }, secureInputEnabled: { false },
                shortcutEventPoster: { posted.append(Posted($0)); return true },
                shortcutHardwareFlags: { CGEventFlags(rawValue: 0x800100) }))
            let keys = posted.filter { $0.type == .keyDown || $0.type == .keyUp }
            #expect(keys.count == 2)
            #expect(keys.allSatisfy { $0.code == code && $0.flags.intersection(
                [.maskCommand, .maskControl, .maskAlternate, .maskShift, .maskSecondaryFn, .maskNumericPad]
            ) == flags })
            #expect(posted.last?.flags.contains(.maskSecondaryFn) == false)
        }
    }

    private static let commandControlD = CustomKeyboardShortcut(
        keyCode: 2, modifierFlags: [.control, .command], keyLabel: "D"
    )
    private static let standaloneFn = StandaloneKeyboardModifier.function.shortcut

    @Test func sequenceReleasesFirstShortcutBeforeSendingSecond() {
        var posted: [Posted] = []
        var keyStates: [(code: CGKeyCode, pressed: Bool, flags: CGEventFlags)] = []
        #expect(KeyboardInjector.send(
            .customShortcutSequence,
            shortcut: Self.commandControlD,
            secondaryShortcut: Self.standaloneFn,
            accessibilityTrusted: { true },
            secureInputEnabled: { false },
            keyStatePoster: { code, pressed, flags in
                keyStates.append((code, pressed, flags))
                return true
            },
            shortcutEventPoster: { posted.append(Posted($0)); return true },
            shortcutHardwareFlags: { [] }
        ))
        #expect(posted.map(\.code) == [59, 55, 2, 2, 55, 59])
        #expect(posted[2].type == .keyDown && posted[2].flags.contains([.maskCommand, .maskControl]))
        #expect(posted[3].type == .keyUp && posted[3].flags.contains([.maskCommand, .maskControl]))
        #expect(posted[4...5].allSatisfy { $0.type == .flagsChanged && !$0.flags.contains(.maskCommand) })
        #expect(!posted[5].flags.contains(.maskControl))
        #expect(keyStates.map(\.code) == [63, 63])
        #expect(keyStates.map(\.pressed) == [true, false])
        #expect(keyStates[0].flags.contains(.maskSecondaryFn))
        #expect(!keyStates[0].flags.contains([.maskCommand, .maskControl]))
        #expect(keyStates[1].flags.isEmpty)
    }

    @Test func sequenceDoesNotSendSecondShortcutWhenFirstFails() {
        var posted: [Posted] = []
        var keyStates: [CGKeyCode] = []
        #expect(!KeyboardInjector.send(
            .customShortcutSequence,
            shortcut: Self.commandControlD,
            secondaryShortcut: Self.standaloneFn,
            accessibilityTrusted: { true },
            secureInputEnabled: { false },
            keyStatePoster: { code, _, _ in
                keyStates.append(code)
                return true
            },
            shortcutEventPoster: { event in
                posted.append(Posted(event))
                return event.type != .keyDown
            },
            shortcutHardwareFlags: { [] }
        ))
        #expect(posted.contains { $0.code == 2 && $0.type == .keyUp })
        #expect(!keyStates.contains(63))
    }

    @Test func sequenceRequiresBothStepsBeforePostingAnything() {
        var posted: [Posted] = []
        #expect(!KeyboardInjector.send(.customShortcutSequence, shortcut: nil, secondaryShortcut: Self.standaloneFn,
            accessibilityTrusted: { true }, secureInputEnabled: { false },
            shortcutEventPoster: { posted.append(Posted($0)); return true }, shortcutHardwareFlags: { [] }))
        #expect(!KeyboardInjector.send(.customShortcutSequence, shortcut: Self.commandControlD,
            accessibilityTrusted: { true }, secureInputEnabled: { false },
            shortcutEventPoster: { posted.append(Posted($0)); return true }, shortcutHardwareFlags: { [] }))
        #expect(posted.isEmpty)
    }

    private final class SendableOutcomeRecorder: @unchecked Sendable {
        var values: [KeyboardInjector.ShortcutSequenceOutcome] = []
        func append(_ value: KeyboardInjector.ShortcutSequenceOutcome) { values.append(value) }
    }

    @Test func sequenceChecksAccessibilityOnceForZeroDelaySequence() {
        var trustChecks = 0
        var keyStates: [(code: CGKeyCode, pressed: Bool)] = []
        let sent = KeyboardInjector.send(
            .customShortcutSequence,
            shortcut: StandaloneKeyboardModifier.leftCommand.shortcut,
            secondaryShortcut: Self.standaloneFn,
            secondaryShortcutDelayMs: 0,
            accessibilityTrusted: { trustChecks += 1; return true },
            secureInputEnabled: { false },
            keyStatePoster: { code, pressed, _ in
                keyStates.append((code, pressed))
                return true
            },
            shortcutHardwareFlags: { [] },
            sequenceGate: ApplicationFocusRequestGate()
        )
        #expect(sent)
        #expect(trustChecks == 1)
        #expect(keyStates.map(\.code) == [55, 55, 63, 63])
        #expect(keyStates.map(\.pressed) == [true, false, true, false])
    }

    @Test func sequenceWithPositiveDelaySchedulesSecondStepAndReportsCompletion() {
        var keyStates: [(code: CGKeyCode, pressed: Bool)] = []
        var scheduledDelays: [TimeInterval] = []
        var scheduledBlocks: [() -> Void] = []
        let completionResults = SendableOutcomeRecorder()
        let sent = KeyboardInjector.send(
            .customShortcutSequence,
            shortcut: StandaloneKeyboardModifier.leftCommand.shortcut,
            secondaryShortcut: Self.standaloneFn,
            secondaryShortcutDelayMs: 50,
            accessibilityTrusted: { true },
            secureInputEnabled: { false },
            keyStatePoster: { code, pressed, _ in
                keyStates.append((code, pressed))
                return true
            },
            shortcutHardwareFlags: { [] },
            sequenceCompletion: { completionResults.append($0) },
            sequenceDelayScheduler: { delay, work in
                scheduledDelays.append(delay)
                scheduledBlocks.append(work)
            },
            sequenceGate: ApplicationFocusRequestGate()
        )
        #expect(sent)
        #expect(keyStates.map(\.code) == [55, 55])
        #expect(keyStates.map(\.pressed) == [true, false])
        #expect(scheduledDelays == [0.05])
        #expect(completionResults.values.isEmpty)

        scheduledBlocks.first?()
        #expect(keyStates.map(\.code) == [55, 55, 63, 63])
        #expect(keyStates.map(\.pressed) == [true, false, true, false])
        #expect(completionResults.values == [.succeeded])
    }

    @Test func sequenceWithPositiveDelayAbortsSecondStepWhenSecureInputOrAccessibilityChanges() {
        var secureInput = false
        var trusted = true
        var keyStates: [CGKeyCode] = []
        var scheduledBlocks: [() -> Void] = []
        let completionResults = SendableOutcomeRecorder()

        let sentBeforeSecureInput = KeyboardInjector.send(
            .customShortcutSequence,
            shortcut: StandaloneKeyboardModifier.leftCommand.shortcut,
            secondaryShortcut: Self.standaloneFn,
            secondaryShortcutDelayMs: 20,
            accessibilityTrusted: { trusted },
            secureInputEnabled: { secureInput },
            keyStatePoster: { code, _, _ in keyStates.append(code); return true },
            shortcutHardwareFlags: { [] },
            sequenceCompletion: { completionResults.append($0) },
            sequenceDelayScheduler: { _, work in scheduledBlocks.append(work) },
            sequenceGate: ApplicationFocusRequestGate()
        )
        #expect(sentBeforeSecureInput)
        #expect(keyStates == [55, 55])
        secureInput = true
        scheduledBlocks.removeFirst()()
        #expect(keyStates == [55, 55])
        #expect(completionResults.values == [.blockedBySecureInput])

        secureInput = false
        keyStates.removeAll()
        let sentBeforeTrustLoss = KeyboardInjector.send(
            .customShortcutSequence,
            shortcut: StandaloneKeyboardModifier.leftCommand.shortcut,
            secondaryShortcut: Self.standaloneFn,
            secondaryShortcutDelayMs: 20,
            accessibilityTrusted: { trusted },
            secureInputEnabled: { secureInput },
            keyStatePoster: { code, _, _ in keyStates.append(code); return true },
            shortcutHardwareFlags: { [] },
            sequenceCompletion: { completionResults.append($0) },
            sequenceDelayScheduler: { _, work in scheduledBlocks.append(work) },
            sequenceGate: ApplicationFocusRequestGate()
        )
        #expect(sentBeforeTrustLoss)
        #expect(keyStates == [55, 55])
        trusted = false
        scheduledBlocks.removeFirst()()
        #expect(keyStates == [55, 55])
        #expect(completionResults.values == [.blockedBySecureInput, .permissionDenied])
    }

    @Test func sequenceSupersedesPendingSecondStepWhenRetriggered() {
        let gate = ApplicationFocusRequestGate()
        var keyStates: [CGKeyCode] = []
        var scheduledBlocks: [() -> Void] = []
        let completionResults = SendableOutcomeRecorder()

        let firstSent = KeyboardInjector.send(
            .customShortcutSequence,
            shortcut: StandaloneKeyboardModifier.leftCommand.shortcut,
            secondaryShortcut: Self.standaloneFn,
            secondaryShortcutDelayMs: 200,
            accessibilityTrusted: { true },
            secureInputEnabled: { false },
            keyStatePoster: { code, _, _ in keyStates.append(code); return true },
            shortcutHardwareFlags: { [] },
            sequenceCompletion: { completionResults.append($0) },
            sequenceDelayScheduler: { _, work in scheduledBlocks.append(work) },
            sequenceGate: gate
        )
        let secondSent = KeyboardInjector.send(
            .customShortcutSequence,
            shortcut: StandaloneKeyboardModifier.leftCommand.shortcut,
            secondaryShortcut: Self.standaloneFn,
            secondaryShortcutDelayMs: 200,
            accessibilityTrusted: { true },
            secureInputEnabled: { false },
            keyStatePoster: { code, _, _ in keyStates.append(code); return true },
            shortcutHardwareFlags: { [] },
            sequenceCompletion: { completionResults.append($0) },
            sequenceDelayScheduler: { _, work in scheduledBlocks.append(work) },
            sequenceGate: gate
        )
        #expect(firstSent && secondSent)
        #expect(scheduledBlocks.count == 2)
        #expect(keyStates == [55, 55, 55, 55])

        // First scheduled Step 2 is superseded and does not post Fn.
        scheduledBlocks[0]()
        #expect(keyStates == [55, 55, 55, 55])
        #expect(completionResults.values == [.superseded])

        // Latest scheduled Step 2 runs normally.
        scheduledBlocks[1]()
        #expect(keyStates == [55, 55, 55, 55, 63, 63])
        #expect(completionResults.values == [.superseded, .succeeded])
    }

    @Test func sequenceCancelsPendingSecondStepOnOtherActionDisabledOrExplicitCancel() {
        let gate = ApplicationFocusRequestGate()
        var keyStates: [CGKeyCode] = []
        var scheduledBlocks: [() -> Void] = []
        let completionResults = SendableOutcomeRecorder()

        func triggerSequence() {
            let sent = KeyboardInjector.send(
                .customShortcutSequence,
                shortcut: StandaloneKeyboardModifier.leftCommand.shortcut,
                secondaryShortcut: Self.standaloneFn,
                secondaryShortcutDelayMs: 500,
                accessibilityTrusted: { true },
                secureInputEnabled: { false },
                keyStatePoster: { code, _, _ in keyStates.append(code); return true },
                shortcutHardwareFlags: { [] },
                sequenceCompletion: { completionResults.append($0) },
                sequenceDelayScheduler: { _, work in scheduledBlocks.append(work) },
                sequenceGate: gate
            )
            #expect(sent)
        }

        // Another action cancels pending step 2.
        triggerSequence()
        let sentEscape = KeyboardInjector.send(
            .escape,
            accessibilityTrusted: { true },
            secureInputEnabled: { false },
            keyPoster: { _, _ in },
            sequenceGate: gate
        )
        #expect(sentEscape)
        scheduledBlocks.removeFirst()()
        #expect(!keyStates.contains(63))

        // Disabled action also cancels pending step 2.
        triggerSequence()
        #expect(KeyboardInjector.send(.disabled, sequenceGate: gate))
        scheduledBlocks.removeFirst()()
        #expect(!keyStates.contains(63))

        // Explicit cancel hook (used by HID button dispatch / cancelPendingButtonActions) cancels pending step 2.
        triggerSequence()
        KeyboardInjector.cancelPendingShortcutSequence(gate: gate)
        scheduledBlocks.removeFirst()()
        #expect(!keyStates.contains(63))
        #expect(completionResults.values == [.superseded, .superseded, .superseded])
    }

    @Test func sequenceAbortsPendingSecondStepWhenFrontmostApplicationChanges() {
        let gate = ApplicationFocusRequestGate()
        var currentPID: pid_t? = 1001
        var keyStates: [CGKeyCode] = []
        var scheduledBlocks: [() -> Void] = []
        let completionResults = SendableOutcomeRecorder()

        let sent = KeyboardInjector.send(
            .customShortcutSequence,
            shortcut: StandaloneKeyboardModifier.leftCommand.shortcut,
            secondaryShortcut: Self.standaloneFn,
            secondaryShortcutDelayMs: 500,
            accessibilityTrusted: { true },
            secureInputEnabled: { false },
            keyStatePoster: { code, _, _ in keyStates.append(code); return true },
            shortcutHardwareFlags: { [] },
            sequenceCompletion: { completionResults.append($0) },
            sequenceDelayScheduler: { _, work in scheduledBlocks.append(work) },
            sequenceGate: gate,
            frontmostApplicationPID: { currentPID }
        )
        #expect(sent)
        #expect(keyStates == [55, 55])

        currentPID = 2002
        scheduledBlocks.removeFirst()()
        #expect(keyStates == [55, 55])
        #expect(completionResults.values == [.superseded])
    }

    @Test func sequenceWithPositiveDelayDoesNotScheduleSecondStepWhenFirstFails() {
        var scheduledCount = 0
        let completionResults = SendableOutcomeRecorder()
        let sent = KeyboardInjector.send(
            .customShortcutSequence,
            shortcut: StandaloneKeyboardModifier.leftCommand.shortcut,
            secondaryShortcut: Self.standaloneFn,
            secondaryShortcutDelayMs: 50,
            accessibilityTrusted: { true },
            secureInputEnabled: { false },
            keyStatePoster: { _, pressed, _ in !pressed },
            shortcutHardwareFlags: { [] },
            sequenceCompletion: { completionResults.append($0) },
            sequenceDelayScheduler: { _, _ in scheduledCount += 1 },
            sequenceGate: ApplicationFocusRequestGate()
        )
        #expect(!sent)
        #expect(scheduledCount == 0)
        #expect(completionResults.values.isEmpty)
    }

    @Test func sequenceIgnoresHIDCompatibleDeliveryMode() {
        var posted: [Posted] = []
        var hidPosted: [CGEvent] = []
        #expect(KeyboardInjector.send(
            .customShortcutSequence,
            shortcut: Self.commandControlD,
            secondaryShortcut: Self.standaloneFn,
            shortcutDeliveryMode: .hidCompatible,
            accessibilityTrusted: { true },
            secureInputEnabled: { false },
            keyStatePoster: { _, _, _ in true },
            shortcutEventPoster: { posted.append(Posted($0)); return true },
            hidShortcutEventPoster: { hidPosted.append($0); return true },
            shortcutHardwareFlags: { [] }
        ))
        #expect(posted.map(\.code) == [59, 55, 2, 2, 55, 59])
        #expect(hidPosted.isEmpty)
    }

    @Test func standaloneModifierRetriesFailedReleaseWithoutAnotherPress() {
        var downs: [Bool] = []
        let submitted = KeyboardInjector.send(.customShortcut, shortcut: StandaloneKeyboardModifier.leftCommand.shortcut,
            accessibilityTrusted: { true }, secureInputEnabled: { false }, keyStatePoster: { _, down, _ in
                downs.append(down)
                return downs.count != 2
            })
        #expect(submitted)
        #expect(downs == [true, false, false])
    }

    @Test func plainKeyUsesMarkedDownAndUpWithoutModifiers() {
        var posted: [Posted] = []
        #expect(ShortcutEventSequence.send(keyCode: 0, modifiers: [], hardwareFlags: { [] },
            eventPoster: { posted.append(Posted($0)); return true }, logger: { _ in }))
        #expect(posted.map(\.code) == [0, 0])
        #expect(posted.map(\.type) == [.keyDown, .keyUp])
        #expect(posted.allSatisfy { $0.flags.isEmpty && $0.marker == KeyboardInjector.syntheticEventMarker })
    }

    @Test func combinationReleasesOwnedModifiersInReverseOrder() {
        var posted: [Posted] = []
        #expect(ShortcutEventSequence.send(keyCode: 8, modifiers: [.maskCommand, .maskShift],
            hardwareFlags: { [] }, eventPoster: { posted.append(Posted($0)); return true }, logger: { _ in }))
        #expect(posted.map(\.code) == [56, 55, 8, 8, 55, 56])
        #expect(posted.map(\.type) == [.flagsChanged, .flagsChanged, .keyDown, .keyUp, .flagsChanged, .flagsChanged])
        #expect(posted[2].flags.contains([.maskCommand, .maskShift]))
        #expect(!posted[4].flags.contains(.maskCommand) && posted[4].flags.contains(.maskShift))
        #expect(posted[5].flags.isEmpty)
        #expect(posted.allSatisfy { $0.marker == KeyboardInjector.syntheticEventMarker })
    }

    @Test func physicallyHeldCommandIsNeverReleasedBySyntheticShortcut() {
        var posted: [Posted] = []
        #expect(ShortcutEventSequence.send(keyCode: 8, modifiers: .maskCommand,
            hardwareFlags: { .maskCommand }, eventPoster: { posted.append(Posted($0)); return true }, logger: { _ in }))
        #expect(posted.map(\.code) == [8, 8])
        #expect(posted.allSatisfy { $0.flags.contains(.maskCommand) })
    }

    @Test func rightCommandRequestPreservesPhysicallyHeldLeftCommand() {
        var posted: [Posted] = []
        let left = CGEventFlags(rawValue: 0x0008)
        let right = CGEventFlags(rawValue: 0x0010)
        #expect(ShortcutEventSequence.send(keyCode: 8, modifiers: [.maskCommand, right],
            hardwareFlags: { [.maskCommand, left] },
            eventPoster: { posted.append(Posted($0)); return true }, logger: { _ in }))
        #expect(posted.map(\.code) == [54, 8, 8, 54])
        #expect(posted[0].flags.contains([.maskCommand, left, right]))
        #expect(posted[3].flags.contains([.maskCommand, left]))
        #expect(!posted[3].flags.contains(right))
    }

    @Test func failedKeyDownStillAttemptsKeyUpAndModifierCleanup() {
        var posted: [Posted] = []
        #expect(!ShortcutEventSequence.send(keyCode: 8, modifiers: .maskCommand,
            hardwareFlags: { [] }, eventPoster: { event in
                posted.append(Posted(event))
                return !(event.type == .keyDown && event.getIntegerValueField(.keyboardEventKeycode) == 8)
            }, logger: { _ in }))
        #expect(posted.map(\.code) == [55, 8, 8, 55])
        #expect(posted[2].type == .keyUp)
        #expect(posted.last?.flags.isEmpty == true)
    }

    @Test func failedModifierPressSkipsMainKeyButAttemptsRelease() {
        var posted: [Posted] = []
        #expect(!ShortcutEventSequence.send(keyCode: 8, modifiers: .maskCommand,
            hardwareFlags: { [] }, eventPoster: { event in
                posted.append(Posted(event))
                return !event.flags.contains(.maskCommand)
            }, logger: { _ in }))
        #expect(posted.map(\.code) == [55, 55])
        #expect(posted.last?.flags.isEmpty == true)
    }

    @Test func physicalModifierPressedMidTransactionSurvivesCleanup() {
        var physical: CGEventFlags = []
        var posted: [Posted] = []
        #expect(ShortcutEventSequence.send(keyCode: 8, modifiers: .maskCommand,
            hardwareFlags: { physical }, eventPoster: { event in
                posted.append(Posted(event))
                if event.type == .keyDown { physical = [.maskShift, CGEventFlags(rawValue: 0x0002)] }
                return true
            }, logger: { _ in }))
        #expect(posted.map(\.code) == [55, 8, 8, 55])
        #expect(posted.last?.flags.contains(.maskShift) == true)
        #expect(posted.last?.flags.contains(.maskCommand) == false)
    }
    @Test(arguments: [CGEventFlags.maskControl, .maskAlternate, .maskShift, .maskCommand, .maskSecondaryFn])
    func everyModifierFamilyIsPressedAndReleased(flag: CGEventFlags) {
        let keys: [CGEventFlags.RawValue: UInt16] = [CGEventFlags.maskControl.rawValue: 59,
            CGEventFlags.maskAlternate.rawValue: 58, CGEventFlags.maskShift.rawValue: 56,
            CGEventFlags.maskCommand.rawValue: 55, CGEventFlags.maskSecondaryFn.rawValue: 63]
        var posted: [Posted] = []
        #expect(ShortcutEventSequence.send(keyCode: 8, modifiers: flag, hardwareFlags: { [] },
            eventPoster: { posted.append(Posted($0)); return true }, logger: { _ in }))
        #expect(posted.count == 4)
        #expect(posted.first?.code == keys[flag.rawValue])
        #expect(posted.first?.type == .flagsChanged)
        #expect(posted[1].type == .keyDown && posted[2].type == .keyUp)
        #expect(posted[1].flags.contains(flag))
        #expect(posted.last?.code == keys[flag.rawValue])
        #expect(posted.last?.flags.isEmpty == true)
    }

    @Test func failedReleaseRetriesOnceButDoesNotReportSuccess() {
        var releases = 0
        var posted: [Posted] = []
        #expect(!ShortcutEventSequence.send(keyCode: 8, modifiers: .maskCommand,
            hardwareFlags: { [] }, eventPoster: { event in
                posted.append(Posted(event))
                if event.type == .keyUp {
                    releases += 1
                    return releases > 1
                }
                return true
            }, logger: { _ in }))
        #expect(releases == 2)
        #expect(posted.map(\.code) == [55, 8, 8, 8, 55])
        #expect(posted.last?.flags.isEmpty == true)
    }

    @Test func repeatedReleaseFailureHasFiniteCleanupAndDiagnostic() {
        var posted: [Posted] = []
        var logs: [String] = []
        #expect(!ShortcutEventSequence.send(keyCode: 8, modifiers: .maskCommand,
            hardwareFlags: { [] }, eventPoster: { event in
                posted.append(Posted(event))
                return event.type != .keyUp && !event.flags.isEmpty
            }, logger: { logs.append($0) }))
        #expect(posted.map(\.code) == [55, 8, 8, 8, 55, 55])
        #expect(logs.last?.contains("cleanup_failed=true") == true)
    }

    @Test @MainActor func recoveryDefersForPhysicalPressAndOnlyReleasesFailedModifier() {
        let clock = ControlledTestScheduler()
        var physical: CGEventFlags = []
        var posted: [Posted] = []
        var allowRelease = false
        #expect(!ShortcutEventSequence.send(keyCode: 8, modifiers: .maskCommand,
            hardwareFlags: { physical }, eventPoster: { event in
                posted.append(Posted(event))
                return event.type != .flagsChanged || event.flags.contains(.maskCommand) || allowRelease
            }, logger: { _ in }, recoveryScheduler: clock.voiceSchedule))
        #expect(posted.map(\.code) == [55, 8, 8, 55, 55])
        physical = [.maskCommand, CGEventFlags(rawValue: 0x0008)]
        clock.runNext()
        #expect(posted.count == 5)
        physical = [.maskShift, CGEventFlags(rawValue: 0x0004)]
        allowRelease = true
        clock.runAll()
        #expect(posted.count == 6)
        #expect(posted.last?.type == .flagsChanged)
        #expect(posted.last?.code == 55)
        #expect(posted.last?.flags == physical)
        #expect(clock.activeCount == 0)
    }

    @Test @MainActor func permanentlyFailedCleanupStopsAfterEightAsyncAttempts() {
        let clock = ControlledTestScheduler()
        var releases = 0
        #expect(!ShortcutEventSequence.send(keyCode: 8, modifiers: .maskCommand,
            hardwareFlags: { [] }, eventPoster: { event in
                if event.type == .flagsChanged && event.flags.isEmpty { releases += 1; return false }
                return true
            }, logger: { _ in }, recoveryScheduler: clock.voiceSchedule))
        clock.runAll()
        #expect(releases == 10)
        #expect(clock.activeCount == 0)
    }

    @Test func arrowShortcutPreservesIntrinsicFnAndNumpadWithoutSyntheticFnKey() {
        let customArrow = CustomKeyboardShortcut(
            keyCode: 123,
            modifierFlags: [.control, .function],
            keyLabel: "←"
        )
        #expect(!customArrow.modifierFlags.contains(.function))
        let cases: [(ButtonAction, CustomKeyboardShortcut?, UInt16)] = [
            (.spaceLeft, nil, 123),
            (.spaceRight, nil, 124),
            (.missionControl, nil, 126),
            (.customShortcut, customArrow, 123),
        ]
        let relevantFlags: CGEventFlags = [
            .maskControl, .maskCommand, .maskAlternate, .maskShift, .maskSecondaryFn, .maskNumericPad,
        ]
        for (action, shortcut, expectedArrowCode) in cases {
            var posted: [Posted] = []
            #expect(KeyboardInjector.send(
                action,
                shortcut: shortcut,
                accessibilityTrusted: { true },
                secureInputEnabled: { false },
                shortcutEventPoster: { posted.append(Posted($0)); return true },
                shortcutHardwareFlags: { [] }
            ))
            #expect(posted.map(\.code) == [59, expectedArrowCode, expectedArrowCode, 59])
            #expect(posted.map(\.type) == [.flagsChanged, .keyDown, .keyUp, .flagsChanged])
            #expect(!posted[0].flags.contains(.maskSecondaryFn))
            #expect(!posted[0].flags.contains(.maskNumericPad))
            #expect(posted[1].flags.intersection(relevantFlags) == [.maskControl, .maskSecondaryFn, .maskNumericPad])
            #expect(posted[2].flags.intersection(relevantFlags) == [.maskControl, .maskSecondaryFn, .maskNumericPad])
            #expect(posted[3].flags.intersection(relevantFlags).isEmpty)
        }
    }

    @Test func ordinaryShortcutExcludesFnAndNumpadDespitePollutedHardwareFlags() {
        let pollutedFlags = CGEventFlags(rawValue: 0xA00100)
        let cases: [(CGKeyCode, CGEventFlags)] = [
            (48, .maskControl), // Ctrl+Tab
            (8, .maskCommand),  // Cmd+C
        ]
        for (keyCode, modifier) in cases {
            var posted: [Posted] = []
            #expect(ShortcutEventSequence.send(
                keyCode: keyCode,
                modifiers: modifier,
                hardwareFlags: { pollutedFlags },
                eventPoster: { posted.append(Posted($0)); return true },
                logger: { _ in }
            ))
            let keyEvents = posted.filter { $0.type == .keyDown || $0.type == .keyUp }
            #expect(keyEvents.count == 2)
            #expect(keyEvents.allSatisfy {
                $0.flags.contains(modifier) &&
                    !$0.flags.contains(.maskSecondaryFn) &&
                    !$0.flags.contains(.maskNumericPad)
            })
        }
    }

    @Test func functionKeyShortcutPreservesIntrinsicFnWithoutNumpad() {
        var posted: [Posted] = []
        #expect(ShortcutEventSequence.send(
            keyCode: 103, // F11
            modifiers: .maskControl,
            hardwareFlags: { [] },
            eventPoster: { posted.append(Posted($0)); return true },
            logger: { _ in }
        ))
        #expect(posted.map(\.code) == [59, 103, 103, 59])
        #expect(posted.map(\.type) == [.flagsChanged, .keyDown, .keyUp, .flagsChanged])
        #expect(!posted[0].flags.contains(.maskSecondaryFn))
        #expect(!posted[0].flags.contains(.maskNumericPad))
        #expect(posted[1].flags.contains([.maskControl, .maskSecondaryFn]))
        #expect(!posted[1].flags.contains(.maskNumericPad))
        #expect(posted[2].flags.contains([.maskControl, .maskSecondaryFn]))
        #expect(!posted[2].flags.contains(.maskNumericPad))
        #expect(posted[3].flags.isEmpty)
    }

}

@Suite("Shortcut capture coordinator lifetime")
@MainActor
struct ShortcutCaptureCoordinatorLifetimeTests {
    @Test @MainActor func sharedCaptureUsesLatestCallbackAndDoesNotRetainCoordinator() {
        var oldCalls = 0
        var newCalls = 0
        var coordinator: ShortcutCaptureView.Coordinator? = .init(
            onCapture: { _ in oldCalls += 1 }, onFailure: { _ in })
        weak let observed = coordinator
        let callback = coordinator!.captureHandler()
        coordinator!.onCapture = { _ in newCalls += 1 }
        let shortcut = CustomKeyboardShortcut(keyCode: 8, modifierFlags: .command, keyLabel: "C")
        callback(shortcut)
        #expect(oldCalls == 0)
        #expect(newCalls == 1)
        coordinator = nil
        #expect(observed == nil)
        callback(shortcut)
        #expect(newCalls == 1)
    }
}
