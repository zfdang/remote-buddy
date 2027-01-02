import AppKit
@preconcurrency import ApplicationServices
import CoreGraphics
import Darwin
import Foundation
import os

enum KeyboardInjector {
    typealias ApplicationOpener = @Sendable (
        URL,
        PresetApplication,
        @escaping @Sendable (pid_t?, Error?) -> Void
    ) -> Void
    typealias CustomApplicationOpener = @Sendable (
        URL,
        CustomApplicationProfile,
        @escaping @Sendable (pid_t?, Error?) -> Void
    ) -> Void
    typealias KeyPoster = (CGKeyCode, CGEventFlags) -> Void
    typealias KeyStatePoster = (CGKeyCode, Bool, CGEventFlags) -> Bool
    typealias PassthroughKeyStatePoster = (CGKeyCode, Bool, CGEventFlags, Bool) -> Bool
    typealias ScrollPoster = (Int32, Bool) -> Void
    typealias SystemKeyPoster = (Int32) -> Void
    typealias SequenceDelayScheduler = (TimeInterval, @escaping @Sendable () -> Void) -> Void

    enum ShortcutSequenceOutcome: Equatable, Sendable {
        case succeeded
        case failed
        case blockedBySecureInput
        case permissionDenied
        case superseded
    }

    private final class SequenceStepClosure: @unchecked Sendable {
        let run: () -> Void
        init(_ run: @escaping () -> Void) { self.run = run }
    }

    private static let shortcutSequenceGate = ApplicationFocusRequestGate()
    private static let transientAppSwitcher = AppSwitcherSession()

    static func cancelPendingShortcutSequence(
        gate: ApplicationFocusRequestGate? = nil,
        ownerID: UUID? = nil
    ) {
        _ = (gate ?? shortcutSequenceGate).cancel(ownerID: ownerID)
    }

    struct AccessibilityTextCandidate: Equatable {
        let subrole: String
        let roleDescription: String
        let protectedContent: Bool
        let role: String
        let identifier: String
        let title: String
        let description: String
        let help: String
        let placeholder: String
        let context: String
        let ancestorRoles: [String]
        let frame: CGRect?
        let enabled: Bool
        let focused: Bool
        let selectedContext: Bool
        let editable: Bool
        let hasWorkBuddyComposerControls: Bool
        let hasComposerControls: Bool

        init(
            role: String,
            subrole: String = "",
            roleDescription: String = "",
            protectedContent: Bool = false,
            identifier: String,
            title: String,
            description: String,
            help: String,
            placeholder: String,
            context: String,
            ancestorRoles: [String] = [],
            frame: CGRect?,
            enabled: Bool,
            focused: Bool = false,
            selectedContext: Bool = false,
            editable: Bool = true,
            hasWorkBuddyComposerControls: Bool = false,
            hasComposerControls: Bool = false
        ) {
            self.subrole = subrole
            self.roleDescription = roleDescription
            self.protectedContent = protectedContent
            self.role = role
            self.identifier = identifier
            self.title = title
            self.description = description
            self.help = help
            self.placeholder = placeholder
            self.context = context
            self.ancestorRoles = ancestorRoles
            self.frame = frame
            self.enabled = enabled
            self.focused = focused
            self.selectedContext = selectedContext
            self.editable = editable
            self.hasWorkBuddyComposerControls = hasWorkBuddyComposerControls
            self.hasComposerControls = hasComposerControls
        }
    }

    static let syntheticEventMarker: Int64 = 0x5849_414F
    static let orderedVoiceEventMarker: Int64 = 0x5849_4156

    static func isSyntheticEvent(_ event: CGEvent) -> Bool {
        let marker = event.getIntegerValueField(.eventSourceUserData)
        return isSyntheticEventMarker(marker)
    }
    static func isSyntheticEventMarker(_ marker: Int64) -> Bool {
        marker == syntheticEventMarker || marker == orderedVoiceEventMarker
    }
    static let contextualMenuKeyCode: CGKeyCode = 110
    static let leftCommandKeyCode: CGKeyCode = 55
    /// Undocumented framework-specific attributes used for common phrase
    /// insertion. Automatic voice integrations never set these attributes.
    /// Web content shells only build the accessibility tree once an assistive
    /// client announces itself, so the composer scan finds an empty shell until
    /// one of these attributes is set. `AXManualAccessibility` is the Chromium
    /// and Electron convention and is tried first, because the
    /// `AXEnhancedUserInterface` attribute is known to distort windows
    /// and animations on some Electron versions. Shells that are not Chromium
    /// based answer `attributeUnsupported` for the first attribute and only
    /// respond to the fallback attribute, so it is used as a fallback for exactly
    /// those apps.
    static let manualAccessibilityAttribute = "AXManualAccessibility"
    static let enhancedUserInterfaceAttribute = "AXEnhancedUserInterface"
    /// One scroll action moves the conversation by this many lines; the 100ms
    /// repeat interval turns a held D-pad key into a steady scroll.
    static let scrollLineCount: Int32 = 3
    static let focusQueue = DispatchQueue(
        label: "RemoteBuddy.application-focus",
        qos: .userInitiated
    )
    static let accessibilityChildAttributes = [
        "AXChildrenInNavigationOrder",
        kAXVisibleChildrenAttribute,
        kAXContentsAttribute,
        kAXChildrenAttribute,
    ]
    static let maximumAccessibilityTraversalCount = 5_000

    static var isAccessibilityTrusted: Bool {
        AXIsProcessTrusted()
    }

    static var isPostEventAccessGranted: Bool {
        CGPreflightPostEventAccess()
    }

    @discardableResult
    static func setVoiceKeyPressed(
        _ mode: VoiceKeyMode,
        isPressed: Bool,
        accessibilityTrusted: () -> Bool = { AccessibilityRevocationGuard.isAccessibilityTrustedUncached() },
        keyStatePoster: @escaping KeyStatePoster = postVoiceKeyState,
        secureInputEnabled: () -> Bool = SecureInputMonitor.isEnabled,
        shortcutSession: HeldVoiceShortcut = .shared,
        shortcutOwner: VoiceShortcutOwner? = nil,
        shortcutKeyStatePoster: @escaping KeyStatePoster = postVoiceShortcutState,
        shortcutHardwareFlags: @escaping () -> CGEventFlags = KeyboardHardwareModifierPolicy.currentForVoiceShortcut
    ) -> Bool {
        guard !isPressed || !secureInputEnabled() else { return false }
        guard accessibilityTrusted() else { return false }
        if isPressed {
            cancelPendingShortcutSequence()
            HIDCompatibleShortcutSession.shared.flushPendingReleaseIfNeeded()
            cancelPostVoicePhantomModifierSweep()
            _ = clearPhantomHIDModifiersIfNeeded()
        }
        if case let .shortcut(shortcut) = mode {
            return shortcutSession.setPressed(isPressed, shortcut: shortcut, owner: shortcutOwner, post: shortcutKeyStatePoster,
                hardwareFlags: shortcutHardwareFlags)
        }
        let flags = isPressed ? mode.eventFlags : []
        return keyStatePoster(
            mode.keyCode,
            isPressed,
            flags
        )
    }

    @discardableResult
    static func send(
        _ action: ButtonAction,
        shortcut: CustomKeyboardShortcut? = nil,
        secondaryShortcut: CustomKeyboardShortcut? = nil,
        secondaryShortcutDelayMs: Int = ShortcutSequenceDelayPolicy.defaultDelayMs,
        shortcutDeliveryMode: ShortcutDeliveryMode = .standard,
        applicationProfile: CustomApplicationProfile? = nil,
        applicationURL: (String) -> URL? = defaultPresetApplicationURL,
        applicationOpener: ApplicationOpener = { openApplication(at: $0, application: $1, completion: $2) },
        applicationOpenCompletion: @escaping @Sendable (Bool) -> Void = { _ in },
        customApplicationURL: (CustomApplicationProfile) -> URL? = resolveCustomApplicationURL,
        customApplicationOpener: CustomApplicationOpener = {
            openCustomApplication(at: $0, application: $1, completion: $2)
        },
        urlString: String? = nil,
        urlOpener: (URL) -> Bool = { NSWorkspace.shared.open($0) },
        accessibilityTrusted: @escaping () -> Bool = { AccessibilityRevocationGuard.isAccessibilityTrustedUncached() },
        secureInputEnabled: @escaping () -> Bool = SecureInputMonitor.isEnabled,
        keyPoster: @escaping KeyPoster = { postKey(code: $0, flags: $1) },
        keyStatePoster: @escaping KeyStatePoster = postKeyState,
        modifierReleaseRecovery: StandaloneModifierReleaseRecovery = .shared,
        appSwitcherSession: AppSwitcherSession? = nil,
        scrollPoster: ScrollPoster = { postScrollWheel(lines: $0, atPointer: $1) },
        systemKeyPoster: SystemKeyPoster = postSystemKey,
        shortcutEventPoster: @escaping (CGEvent) -> Bool = ShortcutEventSequence.post,
        hidShortcutSession: HIDCompatibleShortcutSession = .shared,
        hidShortcutEventPoster: @escaping (CGEvent) -> Bool = ShortcutEventSequence.postHID,
        shortcutHardwareFlags rawShortcutFlags: @escaping () -> CGEventFlags = KeyboardHardwareModifierPolicy.currentForMappedAction,
        sequenceCompletion: @escaping @Sendable (ShortcutSequenceOutcome) -> Void = { _ in },
        sequenceDelayScheduler: SequenceDelayScheduler = { delay, work in
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        },
        sequenceGate: ApplicationFocusRequestGate? = nil,
        sequenceOwnerID: UUID? = nil
    ) -> Bool {
        if action != .customShortcutSequence {
            cancelPendingShortcutSequence(gate: sequenceGate)
        }
        guard action != .disabled else { return true }
        let usesHIDDelivery = action == .customShortcut && shortcutDeliveryMode == .hidCompatible
            && shortcut?.supportsHIDCompatibleDelivery == true
        // HID-to-HID preemption is serialized and logged inside the session.
        if !usesHIDDelivery {
            hidShortcutSession.flushPendingReleaseIfNeeded()
        }
        let shortcutHardwareFlags = { hidShortcutSession.filteringReleasedModifiers(rawShortcutFlags()) }
        if action != .appSwitcher, transientAppSwitcher.isActive {
            guard transientAppSwitcher.confirm(restoreMinimizedWindows: false) else { return false }
        }
        guard !action.requiresNonSecureInput || !secureInputEnabled() else {
            AppLogger.shared.write("BUTTON ACTION blocked reason=secure_input action=\(action.rawValue)")
            return false
        }
        if action.isAppInternal {
            AppLogger.shared.write("INTERNAL ACTION ignored_by_keyboard action=\(action.rawValue)")
            return true
        }
        if let application = action.presetApplication {
            return open(
                application,
                applicationURL: applicationURL,
                applicationOpener: applicationOpener,
                completion: applicationOpenCompletion
            )
        }
        if action == .openCustomApplication {
            guard let applicationProfile else {
                AppLogger.shared.write("APP ACTION custom unavailable reason=profile_missing")
                return false
            }
            return open(
                applicationProfile,
                applicationURL: customApplicationURL,
                applicationOpener: customApplicationOpener,
                completion: applicationOpenCompletion
            )
        }
        if action == .openURL {
            guard let url = CustomActionURLPolicy.validatedURL(from: urlString) else {
                AppLogger.shared.write("URL ACTION ignored reason=invalid_or_missing")
                return false
            }
            let opened = urlOpener(url)
            AppLogger.shared.write("URL ACTION open scheme=\(url.scheme ?? "unknown") success=\(opened)")
            return opened
        }
        if action == .customShortcut, shortcut == nil {
            AppLogger.shared.write("SHORTCUT ACTION ignored reason=not_configured")
            return true
        }
        if action == .customShortcutSequence {
            guard shortcut != nil else {
                AppLogger.shared.write("SHORTCUT SEQUENCE ignored reason=first_not_configured")
                return false
            }
            guard secondaryShortcut != nil else {
                AppLogger.shared.write("SHORTCUT SEQUENCE ignored reason=second_not_configured")
                return false
            }
        }
        guard accessibilityTrusted() else { return false }
        if action != .appSwitcher {
            _ = clearPhantomHIDModifiersIfNeeded()
        }

        switch action {
        case .disabled, .repeatSingleClick:
            return true
        case .escape:
            keyPoster(53, [])
        case .returnKey:
            keyPoster(36, [])
        case .space:
            keyPoster(49, [])
        case .tab:
            keyPoster(48, [])
        case .commandReturn:
            return ShortcutEventSequence.send(keyCode: 36, modifiers: .maskCommand,
                hardwareFlags: shortcutHardwareFlags, eventPoster: shortcutEventPoster)
        case .shiftReturn:
            return ShortcutEventSequence.send(keyCode: 36, modifiers: .maskShift,
                hardwareFlags: shortcutHardwareFlags, eventPoster: shortcutEventPoster)
        case .commandCopy:
            return ShortcutEventSequence.send(keyCode: 8, modifiers: .maskCommand,
                hardwareFlags: shortcutHardwareFlags, eventPoster: shortcutEventPoster)
        case .commandPaste:
            return ShortcutEventSequence.send(keyCode: 9, modifiers: .maskCommand,
                hardwareFlags: shortcutHardwareFlags, eventPoster: shortcutEventPoster)
        case .commandMinimize:
            return ShortcutEventSequence.send(keyCode: 46, modifiers: .maskCommand,
                hardwareFlags: shortcutHardwareFlags, eventPoster: shortcutEventPoster)
        case .commandClose:
            return ShortcutEventSequence.send(keyCode: 13, modifiers: .maskCommand,
                hardwareFlags: shortcutHardwareFlags, eventPoster: shortcutEventPoster)
        case .commandQuit:
            return ShortcutEventSequence.send(keyCode: 12, modifiers: .maskCommand,
                hardwareFlags: shortcutHardwareFlags, eventPoster: shortcutEventPoster)
        case .commandCut:
            return ShortcutEventSequence.send(keyCode: 7, modifiers: .maskCommand,
                hardwareFlags: shortcutHardwareFlags, eventPoster: shortcutEventPoster)
        case .commandSelectAll:
            return ShortcutEventSequence.send(keyCode: 0, modifiers: .maskCommand,
                hardwareFlags: shortcutHardwareFlags, eventPoster: shortcutEventPoster)
        case .commandUndo:
            return ShortcutEventSequence.send(keyCode: 6, modifiers: .maskCommand,
                hardwareFlags: shortcutHardwareFlags, eventPoster: shortcutEventPoster)
        case .commandRedo:
            return ShortcutEventSequence.send(keyCode: 6, modifiers: [.maskCommand, .maskShift],
                hardwareFlags: shortcutHardwareFlags, eventPoster: shortcutEventPoster)
        case .commandFind:
            return ShortcutEventSequence.send(keyCode: 3, modifiers: .maskCommand,
                hardwareFlags: shortcutHardwareFlags, eventPoster: shortcutEventPoster)
        case .commandSave:
            return ShortcutEventSequence.send(keyCode: 1, modifiers: .maskCommand,
                hardwareFlags: shortcutHardwareFlags, eventPoster: shortcutEventPoster)
        case .commandRefresh:
            return ShortcutEventSequence.send(keyCode: 15, modifiers: .maskCommand,
                hardwareFlags: shortcutHardwareFlags, eventPoster: shortcutEventPoster)
        case .nextTab:
            return ShortcutEventSequence.send(keyCode: 48, modifiers: .maskControl,
                hardwareFlags: shortcutHardwareFlags, eventPoster: shortcutEventPoster)
        case .previousTab:
            return ShortcutEventSequence.send(keyCode: 48, modifiers: [.maskControl, .maskShift],
                hardwareFlags: shortcutHardwareFlags, eventPoster: shortcutEventPoster)
        case .commandDelete:
            return ShortcutEventSequence.send(keyCode: 51, modifiers: .maskCommand,
                hardwareFlags: shortcutHardwareFlags, eventPoster: shortcutEventPoster)
        case .arrowUp:
            keyPoster(126, [])
        case .arrowDown:
            keyPoster(125, [])
        case .arrowLeft:
            keyPoster(123, [])
        case .arrowRight:
            keyPoster(124, [])
        case .scrollUp, .scrollUpAtPointer:
            scrollPoster(scrollLineCount, action == .scrollUpAtPointer)
        case .scrollDown, .scrollDownAtPointer:
            scrollPoster(-scrollLineCount, action == .scrollDownAtPointer)
        case .deleteBackward:
            keyPoster(51, [])
        case .missionControl:
            return ShortcutEventSequence.send(keyCode: 126, modifiers: .maskControl,
                hardwareFlags: shortcutHardwareFlags, eventPoster: shortcutEventPoster)
        case .showDesktop:
            return ShortcutEventSequence.send(keyCode: 103, modifiers: .maskSecondaryFn,
                hardwareFlags: shortcutHardwareFlags, eventPoster: shortcutEventPoster)
        case .notificationCenter:
            return ShortcutEventSequence.send(keyCode: 45, modifiers: .maskSecondaryFn,
                hardwareFlags: shortcutHardwareFlags, eventPoster: shortcutEventPoster)
        case .spotlight:
            return ShortcutEventSequence.send(keyCode: 49, modifiers: .maskCommand,
                hardwareFlags: shortcutHardwareFlags, eventPoster: shortcutEventPoster)
        case .spaceLeft:
            return ShortcutEventSequence.send(keyCode: 123, modifiers: .maskControl,
                hardwareFlags: shortcutHardwareFlags, eventPoster: shortcutEventPoster)
        case .spaceRight:
            return ShortcutEventSequence.send(keyCode: 124, modifiers: .maskControl,
                hardwareFlags: shortcutHardwareFlags, eventPoster: shortcutEventPoster)
        case .lockScreen:
            return ShortcutEventSequence.send(keyCode: 12, modifiers: [.maskControl, .maskCommand],
                hardwareFlags: shortcutHardwareFlags, eventPoster: shortcutEventPoster)
        case .screenshot:
            return ShortcutEventSequence.send(keyCode: 23, modifiers: [.maskCommand, .maskShift],
                hardwareFlags: shortcutHardwareFlags, eventPoster: shortcutEventPoster)
        case .contextMenu:
            keyPoster(contextualMenuKeyCode, [])
        case .appSwitcher:
            return (appSwitcherSession ?? transientAppSwitcher).triggerTemporarily()
        case .volumeUp:
            systemKeyPoster(0)
        case .volumeDown:
            systemKeyPoster(1)
        case .volumeMute:
            systemKeyPoster(7)
        case .brightnessUp:
            systemKeyPoster(2)
        case .brightnessDown:
            systemKeyPoster(3)
        case .playPause:
            systemKeyPoster(16)
        case .previousCommandLeft:
            systemKeyPoster(18)
        case .nextCommandRight:
            systemKeyPoster(17)
        case .customShortcutSequence:
            // Both steps use standard event delivery so the first shortcut is fully
            // released before the second one starts.
            guard let firstShortcut = shortcut, let secondShortcut = secondaryShortcut else { return false }
            let activeGate = sequenceGate ?? shortcutSequenceGate
            let generation = activeGate.begin(ownerID: sequenceOwnerID)
            let delayMs = ShortcutSequenceDelayPolicy.clamped(secondaryShortcutDelayMs)
            let firstSuccess = sendCustomShortcutStep(
                firstShortcut,
                usesHIDDelivery: false,
                sequenceStep: 1,
                keyPoster: keyPoster,
                keyStatePoster: keyStatePoster,
                modifierReleaseRecovery: modifierReleaseRecovery,
                shortcutEventPoster: shortcutEventPoster,
                hidShortcutSession: hidShortcutSession,
                hidShortcutEventPoster: hidShortcutEventPoster,
                shortcutHardwareFlags: shortcutHardwareFlags,
                rawShortcutFlags: rawShortcutFlags
            )
            guard firstSuccess else {
                AppLogger.shared.write("SHORTCUT SEQUENCE failed step=1 delay_ms=\(delayMs)")
                return false
            }
            if delayMs == 0 {
                let secondSuccess = sendCustomShortcutStep(
                    secondShortcut,
                    usesHIDDelivery: false,
                    sequenceStep: 2,
                    keyPoster: keyPoster,
                    keyStatePoster: keyStatePoster,
                    modifierReleaseRecovery: modifierReleaseRecovery,
                    shortcutEventPoster: shortcutEventPoster,
                    hidShortcutSession: hidShortcutSession,
                    hidShortcutEventPoster: hidShortcutEventPoster,
                    shortcutHardwareFlags: shortcutHardwareFlags,
                    rawShortcutFlags: rawShortcutFlags
                )
                AppLogger.shared.write(
                    "SHORTCUT SEQUENCE completed delay_ms=0 step1_success=true step2_success=\(secondSuccess)"
                )
                return secondSuccess
            }
            AppLogger.shared.write("SHORTCUT SEQUENCE scheduled step=2 delay_ms=\(delayMs)")
            let step2 = SequenceStepClosure {
                guard activeGate.isCurrent(generation) else {
                    AppLogger.shared.write("SHORTCUT SEQUENCE superseded step=2 delay_ms=\(delayMs)")
                    sequenceCompletion(.superseded)
                    return
                }
                guard !secureInputEnabled() else {
                    AppLogger.shared.write("SHORTCUT SEQUENCE aborted step=2 reason=secure_input delay_ms=\(delayMs)")
                    sequenceCompletion(.blockedBySecureInput)
                    return
                }
                guard accessibilityTrusted() else {
                    AppLogger.shared.write("SHORTCUT SEQUENCE aborted step=2 reason=accessibility_revoked delay_ms=\(delayMs)")
                    sequenceCompletion(.permissionDenied)
                    return
                }
                let secondSuccess = sendCustomShortcutStep(
                    secondShortcut,
                    usesHIDDelivery: false,
                    sequenceStep: 2,
                    keyPoster: keyPoster,
                    keyStatePoster: keyStatePoster,
                    modifierReleaseRecovery: modifierReleaseRecovery,
                    shortcutEventPoster: shortcutEventPoster,
                    hidShortcutSession: hidShortcutSession,
                    hidShortcutEventPoster: hidShortcutEventPoster,
                    shortcutHardwareFlags: shortcutHardwareFlags,
                    rawShortcutFlags: rawShortcutFlags
                )
                AppLogger.shared.write(
                    "SHORTCUT SEQUENCE completed delay_ms=\(delayMs) step1_success=true step2_success=\(secondSuccess)"
                )
                sequenceCompletion(secondSuccess ? .succeeded : .failed)
            }
            sequenceDelayScheduler(TimeInterval(delayMs) / 1000.0) {
                step2.run()
            }
            return true
        case .customShortcut:
            if let shortcut {
                return sendCustomShortcutStep(
                    shortcut,
                    usesHIDDelivery: usesHIDDelivery,
                    keyPoster: keyPoster,
                    keyStatePoster: keyStatePoster,
                    modifierReleaseRecovery: modifierReleaseRecovery,
                    shortcutEventPoster: shortcutEventPoster,
                    hidShortcutSession: hidShortcutSession,
                    hidShortcutEventPoster: hidShortcutEventPoster,
                    shortcutHardwareFlags: shortcutHardwareFlags,
                    rawShortcutFlags: rawShortcutFlags
                )
            }
        case let action where action.changesVoiceMode:
            return false
        case .openCustomApplication, .openURL, .openShortcutWheel, .openCommonPhrases, .textSnippet, .directPassthrough:
            break
        default:
            // Preset applications are handled before this switch via action.presetApplication.
            break
        }
        return true
    }

    private static func sendCustomShortcutStep(
        _ shortcut: CustomKeyboardShortcut,
        usesHIDDelivery: Bool,
        sequenceStep: Int? = nil,
        keyPoster: KeyPoster,
        keyStatePoster: @escaping KeyStatePoster,
        modifierReleaseRecovery: StandaloneModifierReleaseRecovery,
        shortcutEventPoster: @escaping (CGEvent) -> Bool,
        hidShortcutSession: HIDCompatibleShortcutSession,
        hidShortcutEventPoster: @escaping (CGEvent) -> Bool,
        shortcutHardwareFlags: @escaping () -> CGEventFlags,
        rawShortcutFlags: @escaping () -> CGEventFlags
    ) -> Bool {
        let logPrefix = sequenceStep.map { "SHORTCUT SEQUENCE step=\($0)" } ?? "SHORTCUT ACTION"
        let eventFlags = shortcut.cgEventFlags
        if shortcut.standaloneModifier != nil {
            guard modifierReleaseRecovery.permitsPress(CGKeyCode(shortcut.keyCode)) else { return false }
            let pressed = keyStatePoster(
                CGKeyCode(shortcut.keyCode),
                true,
                eventFlags
            )
            var released = keyStatePoster(CGKeyCode(shortcut.keyCode), false, [])
            if !released {
                released = keyStatePoster(CGKeyCode(shortcut.keyCode), false, [])
                if !released {
                    AppLogger.shared.write("\(logPrefix) cleanup_failed standalone=true recovery=scheduled")
                    modifierReleaseRecovery.recover(CGKeyCode(shortcut.keyCode), post: keyStatePoster)
                }
            }
            let submitted = pressed && released
            AppLogger.shared.write(
                "\(logPrefix) submitted key_code=\(shortcut.keyCode) " +
                    "modifier_flags=\(eventFlags.rawValue) standalone=true " +
                    "success=\(submitted)"
            )
            return submitted
        }
        if !eventFlags.isEmpty {
            if usesHIDDelivery {
                return hidShortcutSession.send(
                    keyCode: CGKeyCode(shortcut.keyCode),
                    modifiers: eventFlags,
                    hardwareFlags: rawShortcutFlags,
                    eventPoster: hidShortcutEventPoster
                )
            }
            return ShortcutEventSequence.send(
                keyCode: CGKeyCode(shortcut.keyCode),
                modifiers: eventFlags,
                hardwareFlags: shortcutHardwareFlags,
                eventPoster: shortcutEventPoster
            )
        }
        keyPoster(CGKeyCode(shortcut.keyCode), eventFlags)
        AppLogger.shared.write(
            "\(logPrefix) submitted key_code=\(shortcut.keyCode) " +
                "modifier_flags=\(eventFlags.rawValue) standalone=false"
        )
        return true
    }
}

final class ApplicationFocusRequestGate: Sendable {
    private struct State {
        var latestRequestID: UInt64 = 0
        var activeOwnerID: UUID?
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    func begin(ownerID: UUID? = nil) -> UInt64 {
        state.withLock { current in
            current.latestRequestID &+= 1
            current.activeOwnerID = ownerID
            return current.latestRequestID
        }
    }

    @discardableResult
    func cancel(ownerID: UUID? = nil) -> Bool {
        state.withLock { current in
            if let ownerID, current.activeOwnerID != ownerID {
                return false
            }
            current.latestRequestID &+= 1
            current.activeOwnerID = nil
            return true
        }
    }

    func isCurrent(_ requestID: UInt64) -> Bool {
        state.withLock { $0.latestRequestID == requestID }
    }
}
