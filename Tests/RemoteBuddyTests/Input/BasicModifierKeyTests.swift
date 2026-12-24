import CoreGraphics
import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Basic standalone modifier keys and hold duration")
@MainActor
struct BasicModifierKeyTests {
    @Test func basicModifierActionsBelongToBasicKeysAndResolveLocalizedStrings() {
        let defaults = EphemeralUserDefaults()
        let store = LocalizationStore(settings: AppSettings(defaults: defaults))
        let actions: [ButtonAction] = [.leftOption, .rightOption, .leftCommand, .rightCommand, .fnKey]
        let holdKeys = [
            "basic_modifier.hold_duration.title",
            "basic_modifier.hold_duration.default_badge",
            "basic_modifier.hold_duration.value_badge",
            "basic_modifier.hold_duration.custom",
            "basic_modifier.hold_duration.apply",
            "basic_modifier.hold_duration.reset",
            "basic_modifier.hold_duration.range_hint",
            "basic_modifier.hold_duration.help",
        ]

        for action in actions {
            #expect(action.category == .basicKeys)
            #expect(action.isStandaloneBasicModifier)
            #expect(action.requiresNonSecureInput)
            #expect(action.requiresAccessibilityForAction)
        }

        for language in [AppLanguage.english, .simplifiedChinese] {
            store.select(language)
            for action in actions {
                let title = action.displayName(using: store)
                #expect(!title.isEmpty)
                #expect(!title.hasPrefix("action."))
            }
            for key in holdKeys {
                let text = store.text(key)
                #expect(text != key, "Unresolved localization key \(key) in \(language)")
            }
        }
    }

    @Test func rightOptionEmitsExactSideDeviceBitAndExcludesOwnFlagsOnRelease() {
        let session = HIDCompatibleShortcutSession()
        var recorded: [(keyCode: Int64, type: CGEventType, flags: CGEventFlags)] = []
        var scheduledDelay: TimeInterval?
        var releaseCallback: (() -> Void)?
        var observedHardwareFlags: CGEventFlags = []

        let accepted = KeyboardInjector.send(
            .rightOption,
            accessibilityTrusted: { true },
            secureInputEnabled: { false },
            hidShortcutSession: session,
            hidShortcutEventPoster: { event in
                recorded.append((
                    event.getIntegerValueField(.keyboardEventKeycode),
                    event.type,
                    event.flags
                ))
                return true
            },
            hidShortcutHoldScheduler: { delay, callback in
                scheduledDelay = delay
                releaseCallback = callback
                return ScheduledOperation {}
            },
            shortcutHardwareFlags: { observedHardwareFlags }
        )

        #expect(accepted)
        #expect(scheduledDelay == 0.09)
        #expect(session.hasPendingRelease)
        #expect(recorded.count == 1)
        #expect(recorded[0].keyCode == 61)
        #expect(recorded[0].type == .flagsChanged)
        #expect(recorded[0].flags == ShortcutEventSequence.modifierFlags(for: 61))
        #expect(recorded[0].flags.contains(.maskAlternate))
        #expect(recorded[0].flags.contains(CGEventFlags(rawValue: 0x0040)))

        // WindowServer HID state still mirrors our synthetic right Option on release.
        observedHardwareFlags = ShortcutEventSequence.modifierFlags(for: 61)
        releaseCallback?()

        #expect(!session.hasPendingRelease)
        #expect(recorded.count == 2)
        #expect(recorded[1].keyCode == 61)
        #expect(recorded[1].type == .flagsChanged)
        #expect(recorded[1].flags.isEmpty)
    }

    @Test func allFiveBasicModifierKeysEmitExpectedKeyCodesAndFlags() {
        let expected: [(ButtonAction, CGKeyCode, CGEventFlags)] = [
            (.leftOption, 58, ShortcutEventSequence.modifierFlags(for: 58)),
            (.rightOption, 61, ShortcutEventSequence.modifierFlags(for: 61)),
            (.leftCommand, 55, ShortcutEventSequence.modifierFlags(for: 55)),
            (.rightCommand, 54, ShortcutEventSequence.modifierFlags(for: 54)),
            (.fnKey, 63, .maskSecondaryFn),
        ]

        for (action, expectedCode, expectedFlags) in expected {
            let session = HIDCompatibleShortcutSession()
            var recorded: [(keyCode: Int64, type: CGEventType, flags: CGEventFlags)] = []
            let accepted = KeyboardInjector.send(
                action,
                modifierHoldDurationMs: 0,
                accessibilityTrusted: { true },
                secureInputEnabled: { false },
                hidShortcutSession: session,
                hidShortcutEventPoster: { event in
                    recorded.append((
                        event.getIntegerValueField(.keyboardEventKeycode),
                        event.type,
                        event.flags
                    ))
                    return true
                },
                shortcutHardwareFlags: { [] }
            )

            #expect(accepted)
            #expect(!session.hasPendingRelease)
            #expect(recorded.count == 2)
            #expect(recorded[0].keyCode == Int64(expectedCode))
            #expect(recorded[0].type == .flagsChanged)
            #expect(recorded[0].flags == expectedFlags)
            #expect(recorded[1].keyCode == Int64(expectedCode))
            #expect(recorded[1].type == .flagsChanged)
            #expect(recorded[1].flags.isEmpty)
        }
    }

    @Test func customHoldDurationPreemptionAndOppositeSidePhysicalModifier() {
        let session = HIDCompatibleShortcutSession()
        var delays: [TimeInterval] = []
        var callbacks: [() -> Void] = []
        var recorded: [(keyCode: Int64, flags: CGEventFlags)] = []
        let leftOption = ShortcutEventSequence.modifierFlags(for: 58)
        let rightOption = ShortcutEventSequence.modifierFlags(for: 61)

        for durationMs in [150, 120] {
            #expect(KeyboardInjector.send(
                .rightOption,
                modifierHoldDurationMs: durationMs,
                accessibilityTrusted: { true },
                secureInputEnabled: { false },
                hidShortcutSession: session,
                hidShortcutEventPoster: { event in
                    recorded.append((event.getIntegerValueField(.keyboardEventKeycode), event.flags))
                    return true
                },
                hidShortcutHoldScheduler: { delay, callback in
                    delays.append(delay)
                    callbacks.append(callback)
                    return ScheduledOperation {}
                },
                shortcutHardwareFlags: { leftOption }
            ))
        }

        #expect(delays == [0.15, 0.12])
        // First press down, preempted release preserving physical left Option, second press down.
        #expect(recorded.count == 3)
        #expect(recorded[0].flags == leftOption.union(rightOption))
        #expect(recorded[1].flags == leftOption)
        #expect(recorded[2].flags == leftOption.union(rightOption))

        // Stale timer callback for the first press must be ignored.
        callbacks[0]()
        #expect(session.hasPendingRelease)
        #expect(recorded.count == 3)

        // Second timer callback finishes cleanly while preserving left Option.
        callbacks[1]()
        #expect(!session.hasPendingRelease)
        #expect(recorded.count == 4)
        #expect(recorded[3].flags == leftOption)
    }

    @Test func physicallyHeldModifierDoesNotReleaseUserKey() {
        let session = HIDCompatibleShortcutSession()
        let rightOption = ShortcutEventSequence.modifierFlags(for: 61)
        var eventsCount = 0

        let accepted = session.sendStandaloneModifier(
            keyCode: 61,
            hardwareFlags: { rightOption },
            eventPoster: { _ in
                eventsCount += 1
                return true
            }
        )

        #expect(accepted)
        #expect(eventsCount == 0)
        #expect(!session.hasPendingRelease)
    }

    @Test func holdDurationPolicyClampsAndPersistsAcrossTriggersProfilesAndOverrides() throws {
        #expect(BasicModifierHoldPolicy.clamped(-10) == 0)
        #expect(BasicModifierHoldPolicy.clamped(2_500) == 1_000)
        #expect(BasicModifierHoldPolicy.normalizedStored(90) == nil)
        #expect(BasicModifierHoldPolicy.normalizedStored(0) == 0)
        #expect(BasicModifierHoldPolicy.normalizedStored(150) == 150)

        // Legacy JSON without modifierHoldDurationMs decodes cleanly to default 90ms.
        let legacyActionJSON = Data(#"{"action":"rightOption"}"#.utf8)
        let decodedLegacy = try JSONDecoder().decode(ConfiguredButtonAction.self, from: legacyActionJSON)
        #expect(decodedLegacy.action == .rightOption)
        #expect(decodedLegacy.modifierHoldDurationMs == nil)
        #expect(decodedLegacy.effectiveModifierHoldDurationMs == 90)

        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let primaryID = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        let secondaryID = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        settings.selectRemoteProfile(primaryID)

        settings.setBaseBinding(
            ConfiguredButtonAction(action: .rightOption, shortcut: nil, modifierHoldDurationMs: 120),
            for: .netflix,
            trigger: .singleClick,
            profileID: primaryID
        )
        settings.setBaseBinding(
            ConfiguredButtonAction(action: .fnKey, shortcut: nil, modifierHoldDurationMs: 0),
            for: .netflix,
            trigger: .doubleClick,
            profileID: primaryID
        )
        settings.setBaseBinding(
            ConfiguredButtonAction(action: .leftCommand, shortcut: nil, modifierHoldDurationMs: 180),
            for: .netflix,
            trigger: .singleClick,
            profileID: secondaryID
        )
        settings.addApplicationButtonProfile(bundleID: "com.example.App", name: "Example")
        settings.setApplicationScopedAction(
            ConfiguredButtonAction(action: .rightOption, shortcut: nil, modifierHoldDurationMs: 200),
            bundleID: "com.example.App",
            button: .netflix,
            trigger: .singleClick
        )

        let reloaded = AppSettings(defaults: defaults)
        let single = reloaded.configuredAction(for: .netflix, trigger: .singleClick)
        let double = reloaded.configuredAction(for: .netflix, trigger: .doubleClick)
        let background = reloaded.configuredAction(for: .netflix, trigger: .singleClick, profileID: secondaryID)
        let appOverride = reloaded.configuredAction(
            for: .netflix,
            trigger: .singleClick,
            profileID: primaryID,
            applicationScope: .fixed("com.example.App")
        )

        #expect(single.action == .rightOption)
        #expect(single.effectiveModifierHoldDurationMs == 120)
        #expect(double.action == .fnKey)
        #expect(double.effectiveModifierHoldDurationMs == 0)
        #expect(background.action == .leftCommand)
        #expect(background.effectiveModifierHoldDurationMs == 180)
        #expect(appOverride.action == .rightOption)
        #expect(appOverride.effectiveModifierHoldDurationMs == 200)

        // Switching to a non-modifier clears the stored hold duration.
        reloaded.setAction(.escape, for: .netflix)
        #expect(reloaded.buttonModifierHoldDurationsMs[.netflix] == nil)
        #expect(reloaded.configuredAction(for: .netflix, trigger: .singleClick).modifierHoldDurationMs == nil)
    }
}
