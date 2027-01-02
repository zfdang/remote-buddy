import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Independent remote defaults")
@MainActor
struct RemoteMappingIndependenceTests {
    @Test func backgroundProfilesResolveMissingMediaDefaultsWithoutReplacingSavedActions() throws {
        let values = EphemeralUserDefaults()
        let settings = AppSettings(defaults: values)
        settings.frontmostApplicationBundleIdentifier = { nil }
        let xiaomi = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
        let google = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        settings.selectRemoteProfile(xiaomi)
        let index = try #require(settings.remoteDeviceProfiles.firstIndex { $0.id == google })
        for button in [RemoteButton.youtube, .netflix, .input] {
            settings.remoteDeviceProfiles[index].mappings.buttonBindings.removeValue(forKey: button.rawValue)
        }
        let restored = AppSettings(defaults: values)
        restored.frontmostApplicationBundleIdentifier = { nil }
        #expect(restored.selectedRemoteProfileID == xiaomi)
        #expect(restored.action(for: .youtube, profileID: google) == .previousCommandLeft)
        #expect(restored.action(for: .netflix, profileID: google) == .nextCommandRight)
        #expect(restored.action(for: .input, profileID: google) == .playPause)
        restored.setBaseBinding(.init(action: .escape, shortcut: nil), for: .youtube,
            trigger: .singleClick, profileID: google)
        restored.setBaseBinding(.disabled, for: .input, trigger: .singleClick, profileID: google)
        let reloaded = AppSettings(defaults: values)
        reloaded.frontmostApplicationBundleIdentifier = { nil }
        #expect(reloaded.action(for: .youtube, profileID: google) == .escape)
        #expect(reloaded.action(for: .input, profileID: google) == .disabled)
        reloaded.selectRemoteProfile(google)
        #expect(reloaded.action(for: .netflix) == .nextCommandRight)
        #expect(reloaded.action(for: .youtube) == .escape)
        #expect(reloaded.action(for: .input) == .disabled)
    }

    @Test(arguments: [true, false])
    func identifyingAnUnknownGoogleRemoteFillsDefaultsAndPreservesEdits(selected: Bool) throws {
        let values = EphemeralUserDefaults()
        let settings = AppSettings(defaults: values)
        settings.frontmostApplicationBundleIdentifier = { nil }
        let xiaomi = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
        let google = settings.registerBluetoothRemote(identifier: UUID(), model: .unknown)
        settings.selectRemoteProfile(google)
        settings.setAction(.disabled, for: .input)
        settings.setAction(.showDesktop, for: .home)
        settings.setAction(.commandCopy, for: .ok, trigger: .longPress)
        if !selected { settings.selectRemoteProfile(xiaomi) }

        settings.updateRemoteProfileModel(google, model: .chromecastVoiceRemote)
        #expect(settings.action(for: .ok, profileID: google) == .openShortcutWheel)
        #expect(settings.selectedRemoteProfileID == (selected ? google : xiaomi))
        #expect(settings.action(for: .youtube, profileID: google) == .previousCommandLeft)
        #expect(settings.action(for: .netflix, profileID: google) == .nextCommandRight)
        #expect(settings.action(for: .mute, profileID: google) == .returnKey)
        #expect(settings.configuredAction(for: .mute, trigger: .longPress, profileID: google).action == .commandReturn)
        #expect(settings.action(for: .input, profileID: google) == .disabled)
        #expect(settings.action(for: .home, profileID: google) == .showDesktop)
        #expect(settings.configuredAction(for: .ok, trigger: .longPress, profileID: google).action == .commandCopy)
        #expect(settings.action(for: .home, profileID: xiaomi) == .appSwitcher)
        if selected {
            #expect(settings.buttonBindings[.youtube] == .previousCommandLeft)
            #expect(settings.buttonBindings[.mute] == .returnKey)
        }
        let restored = AppSettings(defaults: values)
        restored.frontmostApplicationBundleIdentifier = { nil }
        #expect(restored.action(for: .youtube, profileID: google) == .previousCommandLeft)
        #expect(restored.action(for: .netflix, profileID: google) == .nextCommandRight)
        #expect(restored.action(for: .input, profileID: google) == .disabled)
        restored.setBaseBinding(.init(action: .escape, shortcut: nil), for: .youtube,
            trigger: .singleClick, profileID: google)
        restored.updateRemoteProfileModel(google, model: .chromecastVoiceRemote)
        #expect(restored.action(for: .youtube, profileID: google) == .escape)
    }

    @Test func googleMediaDefaultsPersistCustomizeAndResetIndependently() throws {
        let values = EphemeralUserDefaults()
        let settings = AppSettings(defaults: values)
        settings.frontmostApplicationBundleIdentifier = { nil }
        let google = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        settings.selectRemoteProfile(google)
        #expect(settings.action(for: .youtube) == .previousCommandLeft)
        #expect(settings.action(for: .netflix) == .nextCommandRight)
        #expect(settings.action(for: .input) == .playPause)
        #expect(settings.action(for: .mute) == .returnKey)
        #expect(settings.configuredAction(for: .mute, trigger: .longPress).action == .commandReturn)
        settings.setAction(.showDesktop, for: .youtube)
        settings.setAction(.volumeMute, for: .mute)
        settings.setAction(.disabled, for: .mute, trigger: .longPress)
        let restored = AppSettings(defaults: values)
        restored.frontmostApplicationBundleIdentifier = { nil }
        restored.selectRemoteProfile(google)
        #expect(restored.action(for: .youtube) == .showDesktop)
        #expect(restored.action(for: .mute) == .volumeMute)
        #expect(restored.configuredAction(for: .mute, trigger: .longPress).action == .disabled)
        let second = restored.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        #expect(restored.action(for: .youtube, profileID: second) == .previousCommandLeft)
        #expect(restored.action(for: .mute, profileID: second) == .returnKey)
        #expect(restored.configuredAction(for: .mute, trigger: .longPress, profileID: second).action == .commandReturn)
        restored.resetBindings()
        #expect(restored.action(for: .youtube) == .previousCommandLeft)
        #expect(restored.action(for: .netflix) == .nextCommandRight)
        #expect(restored.action(for: .input) == .playPause)
        #expect(restored.action(for: .mute) == .returnKey)
        #expect(restored.configuredAction(for: .mute, trigger: .longPress).action == .commandReturn)
        #expect(AppSettings.defaultMappings(for: .rc003).parsedButtonBindings[.youtube] == nil)
    }

    @Test func identifyingG9N9NReplacesProvisionalOKLongPressAndKeepsDoubleClick() {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let id = settings.registerBluetoothRemote(identifier: UUID(), model: .unknown)
        settings.selectRemoteProfile(id)
        settings.setAction(.commandCopy, for: .ok, trigger: .doubleClick)
        settings.updateRemoteProfileModel(id, model: .chromecastVoiceRemote)
        #expect(settings.configuredBaseAction(for: .ok, trigger: .longPress).action == .returnKey)
        #expect(settings.configuredBaseAction(for: .ok, trigger: .doubleClick).action == .commandCopy)
    }

    @Test func newDevicesUseModelDefaultsAndKeepCustomizationsSeparate() throws {
        let values = EphemeralUserDefaults()
        let settings = AppSettings(defaults: values)
        settings.frontmostApplicationBundleIdentifier = { nil }
        let xiaomi = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
        settings.selectRemoteProfile(xiaomi)
        settings.setBaseBinding(.init(action: .commandCopy, shortcut: nil), for: .ok,
            trigger: .longPress, profileID: xiaomi)
        settings.setAction(.showDesktop, for: .home)
        let google = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        #expect(settings.configuredAction(for: .ok, trigger: .longPress, profileID: google).action == .returnKey)
        #expect(settings.action(for: .home, profileID: google) == .appSwitcher)
        settings.selectRemoteProfile(google)
        #expect(settings.configuredAction(for: .ok, trigger: .longPress).action == .returnKey)
        settings.setBaseBinding(.init(action: .escape, shortcut: nil), for: .ok,
            trigger: .longPress, profileID: google)
        #expect(settings.configuredAction(for: .ok, trigger: .longPress, profileID: xiaomi).action == .commandCopy)
        let secondGoogle = settings.registerHIDRemote(fingerprint: "second-google", model: .chromecastVoiceRemote)
        let thirdGoogle = try #require(settings.registerHIDRemote(fingerprint: "third-google", model: .chromecastVoiceRemote))
        #expect(secondGoogle != thirdGoogle)
        #expect(settings.configuredAction(for: .ok, trigger: .longPress, profileID: thirdGoogle).action == .returnKey)
        let restored = AppSettings(defaults: values)
        restored.frontmostApplicationBundleIdentifier = { nil }
        #expect(restored.configuredAction(for: .ok, trigger: .longPress, profileID: google).action == .escape)
        #expect(restored.configuredAction(for: .ok, trigger: .longPress, profileID: xiaomi).action == .commandCopy)
        restored.selectRemoteProfile(google)
        restored.resetBindings()
        #expect(restored.configuredAction(for: .ok, trigger: .longPress).action == .returnKey)
        #expect(restored.configuredAction(for: .ok, trigger: .longPress, profileID: xiaomi).action == .commandCopy)
    }

    @Test func preDeviceBindingsDoNotOverrideNewDeviceDefaults() throws {
        let values = EphemeralUserDefaults()
        let settings = AppSettings(defaults: values)
        settings.frontmostApplicationBundleIdentifier = { nil }
        settings.setBaseBinding(.init(action: .commandCopy, shortcut: nil), for: .ok,
            trigger: .longPress, profileID: nil)
        let device = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        #expect(settings.configuredAction(for: .ok, trigger: .longPress, profileID: device).action == .returnKey)
        settings.selectRemoteProfile(device)
        #expect(settings.configuredAction(for: .ok, trigger: .longPress).action == .returnKey)
        #expect(AppSettings.defaultMappings(for: .chromecastVoiceRemote).parsedButtonBindings.count == 14)
        #expect(AppSettings.defaultMappings(for: .t1Remote).parsedButtonBindings.count == 7)
        #expect(AppSettings.defaultMappings(for: .rc003).parsedButtonBindings.count == 12)
    }

    @Test func copyingApplicationProfileOverwritesOnlyTargetAppOnSameModelRemote() throws {
        let values = EphemeralUserDefaults()
        let settings = AppSettings(defaults: values)
        let officeID = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        let homeID = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        let otherModelID = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)

        let appBundleID = "com.example.editor"
        let untouchedBundleID = "com.example.browser"

        // Configure office remote: base OK=copy, app override OK=paste, doubleClick=enter.
        settings.selectRemoteProfile(officeID)
        settings.setBaseBinding(.init(action: .commandCopy, shortcut: nil), for: .ok, trigger: .singleClick, profileID: officeID)
        settings.addApplicationButtonProfile(bundleID: appBundleID, name: "Editor")
        settings.setApplicationScopedAction(.init(action: .commandPaste, shortcut: nil), bundleID: appBundleID, button: .ok, trigger: .singleClick)
        settings.setApplicationScopedAction(.init(action: .returnKey, shortcut: nil), bundleID: appBundleID, button: .ok, trigger: .doubleClick)

        // Configure home remote with an existing override for the same app and another untouched app.
        settings.selectRemoteProfile(homeID)
        settings.addApplicationButtonProfile(bundleID: appBundleID, name: "Old Editor")
        settings.setApplicationScopedAction(.init(action: .escape, shortcut: nil), bundleID: appBundleID, button: .ok, trigger: .singleClick)
        settings.addApplicationButtonProfile(bundleID: untouchedBundleID, name: "Browser")
        settings.setApplicationScopedAction(.init(action: .commandSave, shortcut: nil), bundleID: untouchedBundleID, button: .ok, trigger: .singleClick)
        settings.setBaseBinding(.init(action: .space, shortcut: nil), for: .ok, trigger: .singleClick, profileID: homeID)

        // Reject invalid copies: different model, same remote, unknown model, missing app, missing profile.
        let unknownA = settings.registerBluetoothRemote(identifier: UUID(), model: .unknown)
        let unknownB = settings.registerBluetoothRemote(identifier: UUID(), model: .unknown)
        settings.selectRemoteProfile(unknownA)
        settings.addApplicationButtonProfile(bundleID: appBundleID, name: "Editor")
        #expect(!settings.copyApplicationButtonProfile(bundleID: appBundleID, from: unknownA, to: unknownB))
        #expect(!settings.copyApplicationButtonProfile(bundleID: appBundleID, from: officeID, to: otherModelID))
        #expect(!settings.copyApplicationButtonProfile(bundleID: appBundleID, from: officeID, to: officeID))
        #expect(!settings.copyApplicationButtonProfile(bundleID: "com.example.missing", from: officeID, to: homeID))
        #expect(!settings.copyApplicationButtonProfile(bundleID: appBundleID, from: officeID, to: UUID()))

        // Copy from office -> home.
        #expect(settings.copyApplicationButtonProfile(bundleID: appBundleID, from: officeID, to: homeID))

        let reloaded = AppSettings(defaults: values)
        // Home app override is overwritten with office's config.
        let copiedProfile = try #require(reloaded.applicationButtonProfiles(for: homeID)[appBundleID])
        #expect(copiedProfile.name == "Editor")
        #expect(copiedProfile.action(for: .ok, trigger: .singleClick)?.action == .commandPaste)
        #expect(copiedProfile.action(for: .ok, trigger: .doubleClick)?.action == .returnKey)
        // Home's untouched app and base mapping are preserved.
        #expect(reloaded.applicationButtonProfiles(for: homeID)[untouchedBundleID]?.action(for: .ok, trigger: .singleClick)?.action == .commandSave)
        #expect(reloaded.configuredAction(for: .ok, trigger: .singleClick, profileID: homeID, applicationScope: .disabled).action == .space)
        // Office remains untouched.
        #expect(reloaded.configuredAction(for: .ok, trigger: .singleClick, profileID: officeID, applicationScope: .disabled).action == .commandCopy)
    }

    @Test func copyingBaseMappingsOverwritesTargetDefaultsAndPreservesAppOverrides() throws {
        let values = EphemeralUserDefaults()
        let settings = AppSettings(defaults: values)
        let officeID = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
        let homeID = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
        let otherModelID = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)

        let shortcut = CustomKeyboardShortcut(keyCode: 40, modifierFlags: .command, keyLabel: "K")
        settings.selectRemoteProfile(officeID)
        settings.setBaseBinding(.init(action: .commandCopy, shortcut: nil), for: .ok, trigger: .singleClick, profileID: officeID)
        settings.setBaseBinding(
            .init(action: .customShortcut, shortcut: shortcut, shortcutDeliveryMode: .hidCompatible),
            for: .back,
            trigger: .singleClick,
            profileID: officeID
        )
        settings.setBaseBinding(.init(action: .escape, shortcut: nil), for: .ok, trigger: .longPress, profileID: officeID)

        settings.selectRemoteProfile(homeID)
        let appBundleID = "com.example.notes"
        settings.addApplicationButtonProfile(bundleID: appBundleID, name: "Notes")
        // Matches office's new base binding -> should be pruned after copy.
        settings.setApplicationScopedAction(.init(action: .commandCopy, shortcut: nil), bundleID: appBundleID, button: .ok, trigger: .singleClick)
        // Differs from office's new base binding -> should be preserved.
        settings.setApplicationScopedAction(.init(action: .returnKey, shortcut: nil), bundleID: appBundleID, button: .ok, trigger: .doubleClick)

        // Reject different-model, unknown-model, or self copy.
        let unknownA = settings.registerBluetoothRemote(identifier: UUID(), model: .unknown)
        let unknownB = settings.registerBluetoothRemote(identifier: UUID(), model: .unknown)
        #expect(!settings.copyBaseButtonMappings(from: unknownA, to: unknownB))
        #expect(!settings.copyBaseButtonMappings(from: officeID, to: otherModelID))
        #expect(!settings.copyBaseButtonMappings(from: officeID, to: officeID))

        settings.selectRemoteProfile(officeID)
        #expect(settings.copyBaseButtonMappings(from: officeID, to: homeID))

        let reloaded = AppSettings(defaults: values)
        #expect(reloaded.configuredAction(for: .ok, trigger: .singleClick, profileID: homeID, applicationScope: .disabled).action == .commandCopy)
        let copiedBack = reloaded.configuredAction(for: .back, trigger: .singleClick, profileID: homeID, applicationScope: .disabled)
        #expect(copiedBack.action == .customShortcut)
        #expect(copiedBack.shortcut == shortcut)
        #expect(copiedBack.shortcutDeliveryMode == .hidCompatible)
        #expect(reloaded.configuredAction(for: .ok, trigger: .longPress, profileID: homeID, applicationScope: .disabled).action == .escape)

        let homeNotes = try #require(reloaded.applicationButtonProfiles(for: homeID)[appBundleID])
        #expect(homeNotes.action(for: .ok, trigger: .singleClick) == nil)
        #expect(homeNotes.action(for: .ok, trigger: .doubleClick)?.action == .returnKey)
    }

    @Test func copyingBaseMappingsToSelectedRemoteUpdatesLiveBindings() throws {
        let values = EphemeralUserDefaults()
        let settings = AppSettings(defaults: values)
        let officeID = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
        let homeID = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)

        let shortcut = CustomKeyboardShortcut(keyCode: 40, modifierFlags: .command, keyLabel: "K")
        settings.selectRemoteProfile(officeID)
        settings.setBaseBinding(.init(action: .commandCopy, shortcut: nil), for: .ok, trigger: .singleClick, profileID: officeID)
        settings.setBaseBinding(
            .init(action: .customShortcut, shortcut: shortcut, shortcutDeliveryMode: .hidCompatible),
            for: .back,
            trigger: .singleClick,
            profileID: officeID
        )
        settings.setBaseBinding(.init(action: .escape, shortcut: nil), for: .ok, trigger: .longPress, profileID: officeID)

        // Select the target remote so copyBaseButtonMappings exercises the live selected-profile branch.
        settings.selectRemoteProfile(homeID)
        let appBundleID = "com.example.notes"
        settings.addApplicationButtonProfile(bundleID: appBundleID, name: "Notes")
        settings.setApplicationScopedAction(.init(action: .commandCopy, shortcut: nil), bundleID: appBundleID, button: .ok, trigger: .singleClick)
        settings.setApplicationScopedAction(.init(action: .returnKey, shortcut: nil), bundleID: appBundleID, button: .ok, trigger: .doubleClick)

        #expect(settings.copyBaseButtonMappings(from: officeID, to: homeID))

        // Live @Published bindings on the selected remote update immediately.
        #expect(settings.buttonBindings[.ok] == .commandCopy)
        #expect(settings.buttonBindings[.back] == .customShortcut)
        #expect(settings.buttonShortcuts[.back] == shortcut)
        #expect(settings.buttonShortcutDeliveryModes[.back] == .hidCompatible)
        #expect(settings.configuredAction(for: .ok, trigger: .longPress).action == .escape)
        #expect(settings.applicationButtonProfiles[appBundleID]?.action(for: .ok, trigger: .singleClick) == nil)
        #expect(settings.applicationButtonProfiles[appBundleID]?.action(for: .ok, trigger: .doubleClick)?.action == .returnKey)

        // Changes also persist across reload.
        let reloaded = AppSettings(defaults: values)
        #expect(reloaded.configuredAction(for: .ok, trigger: .singleClick, profileID: homeID, applicationScope: .disabled).action == .commandCopy)
        #expect(reloaded.configuredAction(for: .back, trigger: .singleClick, profileID: homeID, applicationScope: .disabled).shortcut == shortcut)
        #expect(reloaded.configuredAction(for: .ok, trigger: .longPress, profileID: homeID, applicationScope: .disabled).action == .escape)
    }

    @Test func copyMappingLocalizationKeysResolveInBothLanguages() {
        let defaults = EphemeralUserDefaults()
        let localization = LocalizationStore(settings: AppSettings(defaults: defaults))
        let keys = [
            "button_mapping.copy.action",
            "button_mapping.copy.confirm.action",
            "button_mapping.copy.confirm.default_title",
            "button_mapping.copy.confirm.default_message",
            "button_mapping.copy.confirm.app_title",
            "button_mapping.copy.confirm.app_message",
            "button_mapping.copy.success.default",
            "button_mapping.copy.success.app",
            "button_mapping.copy.failure",
        ]
        for key in keys {
            localization.select(.english)
            let en = localization.text(key)
            localization.select(.simplifiedChinese)
            let zh = localization.text(key)
            #expect(en != key)
            #expect(zh != key)
            #expect(en != zh)
        }
    }
}
