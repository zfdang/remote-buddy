import Foundation
import SwiftUI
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

    @Test @MainActor func returningFromCommonPhrasesPreservesSelectedMappingRemote() {
        #expect(!SettingsPageBehavior.shouldSelectDefaultMappingRemote(transitioningFrom: .commonPhrases, to: .mapping))
        #expect(SettingsPageBehavior.shouldSelectDefaultMappingRemote(transitioningFrom: .general, to: .mapping))
        #expect(SettingsPageBehavior.shouldSelectDefaultMappingRemote(transitioningFrom: .connection, to: .mapping))

        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let xiaomiID = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
        let chromecastID = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        settings.selectRemoteProfile(chromecastID)
        let model = BridgeAppModel(settings: settings, initialAudioDevices: [])
        model.connectedRemoteProfileIDs = [xiaomiID, chromecastID]

        if SettingsPageBehavior.shouldSelectDefaultMappingRemote(transitioningFrom: .commonPhrases, to: .mapping) {
            model.selectDefaultMappingRemoteIfAvailable()
        }
        #expect(settings.selectedRemoteProfileID == chromecastID)

        if SettingsPageBehavior.shouldSelectDefaultMappingRemote(transitioningFrom: .general, to: .mapping) {
            model.selectDefaultMappingRemoteIfAvailable()
        }
        #expect(settings.selectedRemoteProfileID == xiaomiID)
    }

    @Test func overrideFillContrastMeetsWCAGAAThresholdsInBothColorSchemes() {
        func linearize(_ channel: Double) -> Double {
            channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        func luminance(_ rgb: (Double, Double, Double)) -> Double {
            0.2126 * linearize(rgb.0) + 0.7152 * linearize(rgb.1) + 0.0722 * linearize(rgb.2)
        }
        func contrastRatio(_ bg: (Double, Double, Double), alpha: Double) -> Double {
            let fg = (
                alpha + (1 - alpha) * bg.0,
                alpha + (1 - alpha) * bg.1,
                alpha + (1 - alpha) * bg.2
            )
            let l1 = luminance(fg)
            let l2 = luminance(bg)
            return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
        }

        for scheme in [ColorScheme.light, .dark] {
            let rgb = AppTheme.overrideFillRGB(for: scheme)
            let actionContrast = contrastRatio(rgb, alpha: 1.0)
            let triggerContrast = contrastRatio(rgb, alpha: 0.92)
            #expect(actionContrast >= 4.5, "Override action text contrast too low for \(scheme): \(actionContrast)")
            #expect(triggerContrast >= 4.5, "Override trigger text contrast too low for \(scheme): \(triggerContrast)")
        }
    }

    @Test func applicationIntegrationBannerPrioritizesNewRuntimeEventsOverOldSuccessNotice() {
        var state = ApplicationIntegrationBannerState()
        state.showNotice(.savedAccessibility("WeChat"))
        #expect(state.visibleBanner(runtimeStatus: nil) == .notice(.savedAccessibility("WeChat")))

        // A subsequent runtime timeout/error supersedes the older save-success notice and clears it.
        state.receiveRuntimeStatus(.focusTimedOut)
        #expect(state.visibleBanner(runtimeStatus: .focusTimedOut) == .runtimeStatus(.focusTimedOut))
        state.dismissVisible(runtimeStatus: .focusTimedOut)
        #expect(state.visibleBanner(runtimeStatus: .focusTimedOut) == nil)

        // Same when a non-error runtime update supersedes a save-success notice.
        state.showNotice(.savedCoordinate("CustomApp"))
        state.receiveRuntimeStatus(.ready)
        #expect(state.visibleBanner(runtimeStatus: .ready) == .runtimeStatus(.ready))
        state.dismissVisible(runtimeStatus: .ready)
        #expect(state.visibleBanner(runtimeStatus: .ready) == nil)

        // Warnings like unavailable/cancelled also override un-dismissed save-success notices.
        state.showNotice(.savedAccessibility("ChatGPT"))
        state.receiveRuntimeStatus(.unavailable)
        #expect(state.visibleBanner(runtimeStatus: .unavailable) == .runtimeStatus(.unavailable))
        state.receiveRuntimeStatus(.cancelled(.actionFailed))
        #expect(state.visibleBanner(runtimeStatus: .cancelled(.actionFailed)) == .runtimeStatus(.cancelled(.actionFailed)))

        // A new user action notice (warning or success) displays over an existing older runtime status,
        // and dismissing a warning notice falls back to a still-active un-dismissed runtime status.
        state = ApplicationIntegrationBannerState()
        state.receiveRuntimeStatus(.ready)
        #expect(state.visibleBanner(runtimeStatus: .ready) == .runtimeStatus(.ready))
        state.showNotice(.timedOut("Antigravity"))
        #expect(state.visibleBanner(runtimeStatus: .ready) == .notice(.timedOut("Antigravity")))
        state.dismissVisible(runtimeStatus: .ready)
        #expect(state.visibleBanner(runtimeStatus: .ready) == .runtimeStatus(.ready))

        // Dismissing a runtime status hides it until a new status change arrives.
        state.dismissVisible(runtimeStatus: .ready)
        #expect(state.visibleBanner(runtimeStatus: .ready) == nil)
        state.receiveRuntimeStatus(.unavailable)
        #expect(state.visibleBanner(runtimeStatus: .unavailable) == .runtimeStatus(.unavailable))
    }

    @Test func switchingSettingsSectionDismissesUpdateCompletionToast() {
        #expect(!SettingsPageBehavior.shouldDismissUpdateCompletionToast(transitioningFrom: .general, to: .general))
        #expect(SettingsPageBehavior.shouldDismissUpdateCompletionToast(transitioningFrom: .general, to: .mapping))
        #expect(SettingsPageBehavior.shouldDismissUpdateCompletionToast(transitioningFrom: .mapping, to: .commonPhrases))
        #expect(SettingsPageBehavior.shouldDismissUpdateCompletionToast(transitioningFrom: .general, to: .about))
    }
}
