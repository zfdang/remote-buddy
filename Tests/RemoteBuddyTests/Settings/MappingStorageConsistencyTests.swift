import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Mapping storage consistency") @MainActor
struct MappingStorageConsistencyTests {
    @Test func uiEditsAcrossProfilesAndReloadKeepEffectiveMappings() throws {
        let values = EphemeralUserDefaults()
        let settings = AppSettings(defaults: values)
        let first = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
        let second = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
        settings.selectRemoteProfile(first)
        for trigger in ButtonTrigger.allCases {
            settings.setBaseBinding(.init(action: .commandCopy, shortcut: nil), for: .right, trigger: trigger, profileID: first)
            settings.setBaseBinding(.init(action: .escape, shortcut: nil), for: .left, trigger: trigger, profileID: first)
        }
        #expect(settings.buttonBindings[.right] == .commandCopy)
        settings.selectRemoteProfile(second)
        settings.setBaseBinding(.init(action: .commandPaste, shortcut: nil), for: .right, trigger: .singleClick, profileID: second)
        let restored = AppSettings(defaults: values)
        for trigger in ButtonTrigger.allCases {
            #expect(restored.configuredAction(for: .right, trigger: trigger, profileID: first, applicationScope: .disabled).action == .commandCopy)
            #expect(restored.configuredAction(for: .left, trigger: trigger, profileID: first, applicationScope: .disabled).action == .escape)
        }
        restored.selectRemoteProfile(first)
        restored.resetBindings()
        #expect(restored.action(for: .right, profileID: second, applicationScope: .disabled) == .commandPaste)
        #expect(restored.action(for: .right) == .arrowRight)
        let final = AppSettings(defaults: values)
        #expect(final.action(for: .right) == .arrowRight)
        #expect(final.action(for: .right, profileID: second, applicationScope: .disabled) == .commandPaste)
    }

    @Test(arguments: ButtonTrigger.allCases)
    func backgroundDeviceWritesPersistWithoutChangingSelectedDevice(trigger: ButtonTrigger) throws {
        let values = EphemeralUserDefaults()
        let settings = AppSettings(defaults: values)
        let selected = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
        let background = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
        settings.selectRemoteProfile(selected)
        let selectedBefore = settings.configuredAction(for: .right, trigger: trigger)
        let configured = ConfiguredButtonAction(
            action: .openCustomApplication,
            shortcut: nil,
            applicationProfileID: UUID()
        )
        let configuredShortcut = ConfiguredButtonAction(
            action: .customShortcut,
            shortcut: CustomKeyboardShortcut(keyCode: 9, modifierFlags: [.control], keyLabel: "V")
        )
        settings.setBaseBinding(configured, for: .right, trigger: trigger, profileID: background)
        settings.setBaseBinding(configuredShortcut, for: .left, trigger: trigger, profileID: background)
        #expect(settings.selectedRemoteProfileID == selected)
        #expect(settings.configuredAction(for: .right, trigger: trigger) == selectedBefore)
        #expect(settings.configuredAction(for: .right, trigger: trigger, profileID: background, applicationScope: .disabled) == configured)
        #expect(settings.configuredAction(for: .left, trigger: trigger, profileID: background, applicationScope: .disabled) == configuredShortcut)
        let restored = AppSettings(defaults: values)
        #expect(restored.selectedRemoteProfileID == selected)
        #expect(restored.configuredAction(for: .right, trigger: trigger) == selectedBefore)
        #expect(restored.configuredAction(for: .right, trigger: trigger, profileID: background, applicationScope: .disabled) == configured)
        #expect(restored.configuredAction(for: .left, trigger: trigger, profileID: background, applicationScope: .disabled) == configuredShortcut)
        restored.selectRemoteProfile(background)
        #expect(restored.configuredAction(for: .right, trigger: trigger) == configured)
        #expect(restored.configuredAction(for: .left, trigger: trigger) == configuredShortcut)
        restored.setBaseBinding(.disabled, for: .right, trigger: trigger, profileID: background)
        let cleared = AppSettings(defaults: values)
        #expect(cleared.configuredAction(for: .right, trigger: trigger) == .disabled)
        #expect(cleared.configuredAction(for: .right, trigger: trigger, profileID: selected, applicationScope: .disabled) == selectedBefore)
    }

    @Test func mixedSetterPathsReadTheLatestSavedValue() throws {
        let values = EphemeralUserDefaults()
        let settings = AppSettings(defaults: values)
        let profile = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
        settings.selectRemoteProfile(profile)
        settings.setBaseBinding(.init(action: .commandCopy, shortcut: nil), for: .right, trigger: .singleClick, profileID: profile)
        settings.setAction(.commandPaste, for: .right)
        #expect(settings.buttonBindings[.right] == .commandPaste)
        #expect(settings.action(for: .right) == .commandPaste)
        #expect(AppSettings(defaults: values).action(for: .right) == .commandPaste)
    }

    @Test(arguments: ButtonTrigger.allCases)
    func shortcutSequenceKeepsBothStepsAndDelayAcrossReloadAndDropsThemWhenSwitching(trigger: ButtonTrigger) throws {
        let values = EphemeralUserDefaults()
        let settings = AppSettings(defaults: values)
        let profile = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
        settings.selectRemoteProfile(profile)
        let first = CustomKeyboardShortcut(keyCode: 2, modifierFlags: [.control, .command], keyLabel: "D")
        let second = StandaloneKeyboardModifier.function.shortcut
        settings.setBaseBinding(
            .init(action: .customShortcutSequence, shortcut: first, secondaryShortcut: second,
                  secondaryShortcutDelayMs: 50, shortcutDeliveryMode: .hidCompatible),
            for: .right, trigger: trigger, profileID: profile
        )
        let restored = AppSettings(defaults: values)
        let configured = restored.configuredAction(for: .right, trigger: trigger)
        #expect(configured.action == .customShortcutSequence)
        #expect(configured.shortcut == first)
        #expect(configured.secondaryShortcut == second)
        #expect(configured.secondaryShortcutDelayMs == 50)
        #expect(configured.effectiveSecondaryShortcutDelayMs == 50)
        #expect(configured.shortcutDeliveryMode == nil)
        #expect(configured.normalizedForAction() == configured)
        // Application overrides compare the second step and inter-step delay too.
        let bundleID = "com.example.sequence"
        restored.setApplicationScopedAction(
            .init(action: .customShortcutSequence, shortcut: first, secondaryShortcut: nil, secondaryShortcutDelayMs: 50),
            bundleID: bundleID, button: .right, trigger: trigger
        )
        #expect(restored.isApplicationOverride(bundleID: bundleID, button: .right, trigger: trigger))
        #expect(restored.applicationScopedAction(bundleID: bundleID, button: .right, trigger: trigger).secondaryShortcut == nil)
        #expect(restored.configuredAction(for: .right, trigger: trigger).secondaryShortcut == second)
        restored.setApplicationScopedAction(
            .init(action: .customShortcutSequence, shortcut: first, secondaryShortcut: second, secondaryShortcutDelayMs: 120),
            bundleID: bundleID, button: .right, trigger: trigger
        )
        #expect(restored.isApplicationOverride(bundleID: bundleID, button: .right, trigger: trigger))
        #expect(restored.applicationScopedAction(bundleID: bundleID, button: .right, trigger: trigger).effectiveSecondaryShortcutDelayMs == 120)
        restored.setApplicationScopedAction(
            .init(action: .customShortcutSequence, shortcut: first, secondaryShortcut: second, secondaryShortcutDelayMs: 50),
            bundleID: bundleID, button: .right, trigger: trigger
        )
        #expect(!restored.isApplicationOverride(bundleID: bundleID, button: .right, trigger: trigger))
        // Copy base mappings preserves secondary shortcut and delay.
        let targetProfile = restored.registerBluetoothRemote(identifier: UUID(), model: .rc003)
        restored.copyBaseButtonMappings(from: profile, to: targetProfile)
        let copied = restored.configuredAction(for: .right, trigger: trigger, profileID: targetProfile, applicationScope: .disabled)
        #expect(copied.action == .customShortcutSequence)
        #expect(copied.shortcut == first)
        #expect(copied.secondaryShortcut == second)
        #expect(copied.effectiveSecondaryShortcutDelayMs == 50)
        // Switching to another action drops the stale second step and delay.
        restored.setBaseBinding(.init(action: .escape, shortcut: nil, secondaryShortcut: second, secondaryShortcutDelayMs: 50),
                                for: .right, trigger: trigger, profileID: profile)
        let switched = AppSettings(defaults: values).configuredAction(for: .right, trigger: trigger)
        #expect(switched.action == .escape)
        #expect(switched.shortcut == nil)
        #expect(switched.secondaryShortcut == nil)
        #expect(switched.secondaryShortcutDelayMs == nil)
        #expect(switched.effectiveSecondaryShortcutDelayMs == 0)
    }

    @Test func shortcutSequenceEncodingOmitsSecondStepAndZeroDelay() throws {
        let second = StandaloneKeyboardModifier.function.shortcut
        let mappings = RemoteDeviceMappings(
            buttonBindings: [.ok: .customShortcutSequence, .left: .customShortcutSequence, .right: .customShortcut],
            buttonShortcuts: [
                .ok: CustomKeyboardShortcut(keyCode: 2, modifierFlags: [.control, .command], keyLabel: "D"),
                .left: CustomKeyboardShortcut(keyCode: 2, modifierFlags: [.control, .command], keyLabel: "D"),
                .right: CustomKeyboardShortcut(keyCode: 8, modifierFlags: .command, keyLabel: "C"),
            ],
            buttonSecondaryShortcuts: [.ok: second, .left: second, .right: second],
            buttonSecondaryShortcutDelaysMs: [.ok: 9_999, .left: 0, .right: 50],
            secondaryButtonBindings: [:]
        )
        let data = try JSONEncoder().encode(mappings)
        let decoded = try JSONDecoder().decode(RemoteDeviceMappings.self, from: data)
        #expect(decoded.parsedButtonSecondaryShortcuts == [.ok: second, .left: second])
        #expect(decoded.buttonSecondaryShortcuts?["ok"] == second)
        #expect(decoded.parsedButtonSecondaryShortcutDelaysMs == [.ok: ShortcutSequenceDelayPolicy.maximumDelayMs])
        #expect(decoded.buttonSecondaryShortcutDelaysMs?["left"] == nil)
        #expect(decoded.buttonSecondaryShortcutDelaysMs?["right"] == nil)
        let json = try #require(String(data: data, encoding: .utf8))
        #expect(json.contains("\"buttonSecondaryShortcuts\""))
        #expect(json.contains("\"buttonSecondaryShortcutDelaysMs\""))
    }
}

@Suite("Power mapping persistence")
@MainActor
struct PowerMappingPersistenceTests {
    @Test @MainActor func powerMappingRemainsFreelyEditableAndResettable() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)

        settings.setAction(.commandReturn, for: .power, trigger: .singleClick)
        let reloaded = AppSettings(defaults: defaults)
        #expect(reloaded.action(for: .power) == .commandReturn)

        settings.setAction(.escape, for: .power, trigger: .singleClick)
        #expect(settings.action(for: .power) == .escape)

        settings.resetBindings()
        #expect(settings.action(for: .power) == AppSettings.defaultBindings[.power])
    }
}

@Suite("Profile binding reset isolation")
@MainActor
struct ProfileBindingResetIsolationTests {
    @Test func resetBindingsPersistsCompleteSelectedProfileAndKeepsOtherDevices() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let first = settings.registerBluetoothRemote(identifier: UUID())
        let second = settings.registerBluetoothRemote(identifier: UUID())
        settings.selectRemoteProfile(second)
        settings.setAction(.commandCopy, for: .left)
        settings.selectRemoteProfile(first)
        settings.setBaseBinding(.init(action: .commandCopy, shortcut: nil),
            for: .left, trigger: .singleClick, profileID: first)
        settings.resetBindings()
        let restored = AppSettings(defaults: defaults)
        #expect(restored.configuredBaseAction(for: .left, trigger: .singleClick, profileID: first, applicationScope: .disabled).action == .arrowLeft)
        restored.selectRemoteProfile(second)
        #expect(restored.configuredAction(for: .left, trigger: .singleClick).action == .commandCopy)
    }
}
