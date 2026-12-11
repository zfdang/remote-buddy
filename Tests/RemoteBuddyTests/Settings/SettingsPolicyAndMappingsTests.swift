import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Settings pure-logic policies and mappings")
@MainActor
struct SettingsPolicyAndMappingsTests {
    @Test func forgottenRemoteExclusionAndUnforgetLifecycle() {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let btID = UUID()
        let profileID = settings.registerBluetoothRemote(identifier: btID, model: .rc003)
        settings.bindHIDFingerprint("hid-rc003-1", to: profileID)
        settings.completeOnboarding()

        #expect(settings.removeRemoteProfile(profileID, rememberAsForgotten: true))
        #expect(settings.forgottenBluetoothIdentifiers.contains(btID))
        #expect(settings.forgottenHIDFingerprints.contains("hid-rc003-1"))
        #expect(settings.excludedForgottenBluetoothIdentifiers().contains(btID))
        #expect(settings.excludedForgottenHIDFingerprints().contains("hid-rc003-1"))
        #expect(!settings.allowsSetupCandidate(bluetoothIdentifier: btID, model: .rc003))
        #expect(!settings.allowsSetupCandidate(hidFingerprint: "hid-rc003-1", model: .rc003))

        // During active Xiaomi setup, a forgotten RC003 candidate is re-allowed for discovery.
        settings.onboardingCompletedVersion = 0
        settings.setOnboardingControlSource(.xiaomiRemote)
        settings.setOnboardingStep(.remote)
        #expect(settings.allowsSetupCandidate(bluetoothIdentifier: btID, model: .rc003))
        #expect(settings.allowsSetupCandidate(hidFingerprint: "hid-rc003-1", model: .rc003))
        #expect(!settings.excludedForgottenBluetoothIdentifiers().contains(btID))
        #expect(!settings.excludedForgottenHIDFingerprints().contains("hid-rc003-1"))

        // Switching to Chromecast setup keeps the forgotten Xiaomi remote excluded.
        settings.setOnboardingControlSource(.chromecastRemote)
        #expect(!settings.allowsSetupCandidate(bluetoothIdentifier: btID, model: .rc003))
        #expect(settings.excludedForgottenBluetoothIdentifiers().contains(btID))

        // Unforgetting clears both Bluetooth and HID exclusion entries.
        let restored = RemoteDeviceProfile(
            model: .rc003,
            bluetoothIdentifier: btID,
            hidFingerprint: "hid-rc003-1",
            mappings: AppSettings.defaultMappings(for: .rc003)
        )
        settings.unforgetRemotes([restored])
        #expect(!settings.forgottenBluetoothIdentifiers.contains(btID))
        #expect(!settings.forgottenHIDFingerprints.contains("hid-rc003-1"))
    }

    @Test func directPassthroughDisablesSecondaryTriggersAndRejectsUnsupportedButtons() {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let profileID = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
        settings.selectRemoteProfile(profileID)

        settings.setAction(.directPassthrough, for: .up, trigger: .singleClick)
        settings.setAction(.screenshot, for: .up, trigger: .doubleClick)
        settings.setAction(.volumeUp, for: .up, trigger: .longPress)

        #expect(settings.configuredAction(for: .up, trigger: .singleClick).action == .directPassthrough)
        #expect(settings.configuredAction(for: .up, trigger: .doubleClick).action == .disabled)
        #expect(settings.configuredAction(for: .up, trigger: .longPress).action == .disabled)

        // Direct passthrough on a button that does not support it or on a secondary trigger resolves to disabled.
        settings.setAction(.directPassthrough, for: .back, trigger: .singleClick)
        #expect(settings.configuredAction(for: .back, trigger: .singleClick).action == .disabled)
        settings.setAction(.returnKey, for: .ok, trigger: .singleClick)
        settings.setAction(.directPassthrough, for: .ok, trigger: .longPress)
        #expect(settings.configuredAction(for: .ok, trigger: .longPress).action == .disabled)
    }

    @Test func urlPhraseNormalizationAndProfileGainBounds() {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let profileID = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
        settings.selectRemoteProfile(profileID)

        settings.setAction(.openURL, for: .menu, trigger: .singleClick)
        settings.setURLString("  https://example.com/docs  ", for: .menu, trigger: .singleClick)
        #expect(settings.urlString(for: .menu) == "https://example.com/docs")

        // Switching away from .textSnippet clears the stale phrase text.
        settings.buttonPhraseTexts[.back] = "quick reply"
        settings.setAction(.textSnippet, for: .back)
        #expect(settings.phraseText(for: .back) == "quick reply")
        settings.setAction(.escape, for: .back)
        #expect(settings.phraseText(for: .back) == nil)

        // Gain updates accept [0, 24] and reject out-of-range or non-finite values.
        settings.setGainDB(16, for: profileID)
        #expect(settings.gainDB(for: profileID) == 16)
        settings.setGainDB(-1, for: profileID)
        settings.setGainDB(25, for: profileID)
        settings.setGainDB(.nan, for: profileID)
        settings.setGainDB(.infinity, for: profileID)
        #expect(settings.gainDB(for: profileID) == 16)
    }

    @Test func settingsPresentationPoliciesAndBatteryVisibility() {
        #expect(SettingsPageBehavior.permissionAction(for: .bluetooth, isGranted: false) ==
            .openSystemSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth"))
        #expect(SettingsPageBehavior.permissionAction(for: .inputMonitoring, isGranted: false) == .request)
        #expect(SettingsPageBehavior.permissionAction(for: .inputMonitoring, isGranted: true) ==
            .openSystemSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"))
        #expect(SettingsPageBehavior.permissionAction(for: .accessibility, isGranted: false) == .request)
        #expect(SettingsPageBehavior.permissionAction(for: .accessibility, isGranted: true) ==
            .openSystemSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"))

        #expect(SettingsPageBehavior.showsUpdateBadge(for: .about, hasUnseenUpdate: true))
        #expect(!SettingsPageBehavior.showsUpdateBadge(for: .general, hasUnseenUpdate: true))
        #expect(!SettingsPageBehavior.showsUpdateBadge(for: .about, hasUnseenUpdate: false))
        #expect(SettingsPageBehavior.marksUpdateAsSeen(whenSelecting: .about))
        #expect(!SettingsPageBehavior.marksUpdateAsSeen(whenSelecting: .mapping))

        #expect(MappingActionFilter.visibleCases(for: .up, trigger: .singleClick).first == .directPassthrough)
        #expect(!MappingActionFilter.visibleCases(for: .up, trigger: .doubleClick).contains(.directPassthrough))
        #expect(!MappingActionFilter.visibleCases(for: .back, trigger: .singleClick).contains(.directPassthrough))

        #expect(!SettingsPermissionPollingPolicy.needsPolling(
            bluetoothGranted: true,
            inputMonitoringGranted: true,
            accessibilityGranted: true,
            postEventAccessGranted: true,
            hasRuntimeIssue: false
        ))
        #expect(SettingsPermissionPollingPolicy.needsPolling(
            bluetoothGranted: true,
            inputMonitoringGranted: true,
            accessibilityGranted: true,
            postEventAccessGranted: true,
            hasRuntimeIssue: true
        ))
        #expect(SettingsPermissionPollingPolicy.needsPolling(
            bluetoothGranted: true,
            inputMonitoringGranted: false,
            accessibilityGranted: true,
            postEventAccessGranted: true,
            hasRuntimeIssue: false
        ))

        // Battery visibility respects model descriptor policy.
        #expect(RemoteBatteryPresentationPolicy.shouldShowBattery(model: .rc003, level: 50, powerState: .onBattery))
        #expect(!RemoteBatteryPresentationPolicy.shouldShowBattery(model: .chromecastVoiceRemote, level: nil, powerState: .onBattery))
    }

    @Test func corruptedFirstUseEventsAreBackedUpAndClearedWithoutCrashing() {
        let defaults = EphemeralUserDefaults()
        let corrupted = Data("{not valid json".utf8)
        defaults.set(corrupted, forKey: AppSettings.Keys.firstUseEvents)
        let settings = AppSettings(defaults: defaults)

        #expect(settings.firstUseEvents.isEmpty)
        #expect(defaults.data(forKey: "\(AppSettings.Keys.firstUseEvents).corrupt") == corrupted)
        #expect(defaults.data(forKey: AppSettings.Keys.firstUseEvents) == nil)
    }
}
