import AppKit
import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Onboarding & Mapping Hardening") @MainActor
struct OnboardingAndMappingHardeningTests {
    // MARK: - RB-06: Confirmed transient onboarding remote survives existing-remote activity

    @Test func existingRemoteAutoSelectDuringAddDeviceDoesNotDeleteConfirmedNewRemote() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let existingID = UUID()
        let existingProfile = settings.registerBluetoothRemote(identifier: existingID, model: .rc003)
        settings.selectRemoteProfile(existingProfile)
        settings.completeOnboarding()

        let model = BridgeAppModel(settings: settings, initialAudioDevices: [])
        defer { model.connections.stopAll() }

        SettingsPageBehavior.beginDeviceSetup(settings: settings)
        settings.setOnboardingControlSource(.t1Remote)
        settings.setOnboardingStep(.remote)

        let newID = UUID()
        let newProfile = settings.registerBluetoothRemote(identifier: newID, model: .t1Remote)
        settings.selectRemoteProfile(newProfile)
        settings.setOnboardingStep(.complete)

        // Pressing existing remote A before clicking Finish must not steal selection or drop B.
        model.selectRemoteProfileAutomatically(existingProfile)
        #expect(settings.selectedRemoteProfileID == newProfile)
        #expect(settings.confirmedTransientOnboardingProfile()?.id == newProfile)

        model.completeOnboardingSetup()
        #expect(Set(settings.remoteDeviceProfiles.map(\.id)) == [existingProfile, newProfile])
    }

    @Test func confirmedCandidateRecordRetainsNewRemoteEvenIfSelectionMovesToExistingRemote() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let existingProfile = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
        settings.selectRemoteProfile(existingProfile)
        settings.completeOnboarding()

        SettingsPageBehavior.beginDeviceSetup(settings: settings)
        settings.setOnboardingControlSource(.t1Remote)
        settings.setOnboardingStep(.remote)

        let candidateB = settings.registerBluetoothRemote(identifier: UUID(), model: .t1Remote)
        settings.selectRemoteProfile(candidateB)
        // Simulate selection moving back to existing A before completing.
        settings.selectRemoteProfile(existingProfile)
        #expect(settings.confirmedTransientOnboardingProfile()?.id == candidateB)

        settings.completeOnboarding()
        #expect(Set(settings.remoteDeviceProfiles.map(\.id)) == [existingProfile, candidateB])
        #expect(settings.confirmedOnboardingCandidateProfileID == nil)
    }

    @Test func dismissingOrChangingSourceClearsConfirmedTransientCandidate() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let existingProfile = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
        settings.selectRemoteProfile(existingProfile)
        settings.completeOnboarding()

        SettingsPageBehavior.beginDeviceSetup(settings: settings)
        settings.setOnboardingControlSource(.t1Remote)
        settings.setOnboardingStep(.remote)

        let candidateB = settings.registerBluetoothRemote(identifier: UUID(), model: .t1Remote)
        settings.selectRemoteProfile(candidateB)
        #expect(settings.confirmedOnboardingCandidateProfileID == candidateB)

        // Switching to a different control source clears the incompatible candidate record.
        settings.setOnboardingControlSource(.xiaomiRemote)
        #expect(settings.confirmedOnboardingCandidateProfileID == nil)

        settings.dismissOnboarding()
        #expect(settings.remoteDeviceProfiles.map(\.id) == [existingProfile])
        #expect(settings.confirmedOnboardingCandidateProfileID == nil)
    }

    // MARK: - RB-07 & RB-09: Browser Power inheritance & GY3LE Star close-tab preset

    @Test func browserPowerInheritsGlobalMappingAndRespectsExplicitOverride() throws {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let g9n9nID = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        settings.selectRemoteProfile(g9n9nID)

        for bundleID in [PresetApplication.safari.bundleIdentifier, PresetApplication.chrome.bundleIdentifier] {
            settings.frontmostApplicationBundleIdentifier = { bundleID }
            // Initial resolution inherits device defaults (.deleteBackward + .repeatSingleClick).
            #expect(settings.configuredAction(for: .power, trigger: .singleClick, profileID: g9n9nID).action == .deleteBackward)
            #expect(settings.configuredAction(for: .power, trigger: .longPress, profileID: g9n9nID).action == .repeatSingleClick)
            // No redundant explicit override stored on .power.
            #expect(settings.applicationButtonProfiles[bundleID]?.action(for: .power, trigger: .singleClick) == nil)
            #expect(settings.applicationButtonProfiles[bundleID]?.action(for: .power, trigger: .longPress) == nil)
        }

        // Updating global .power propagates to Safari & Chrome.
        settings.setAction(.commandCopy, for: .power)
        for bundleID in [PresetApplication.safari.bundleIdentifier, PresetApplication.chrome.bundleIdentifier] {
            settings.frontmostApplicationBundleIdentifier = { bundleID }
            #expect(settings.configuredAction(for: .power, trigger: .singleClick, profileID: g9n9nID).action == .commandCopy)
        }

        // Explicit per-app override still takes precedence in Safari only.
        settings.setApplicationScopedAction(
            ConfiguredButtonAction(action: .commandPaste, shortcut: nil),
            bundleID: PresetApplication.safari.bundleIdentifier,
            button: .power,
            trigger: .singleClick
        )
        settings.frontmostApplicationBundleIdentifier = { PresetApplication.safari.bundleIdentifier }
        #expect(settings.configuredAction(for: .power, trigger: .singleClick, profileID: g9n9nID).action == .commandPaste)
        settings.frontmostApplicationBundleIdentifier = { PresetApplication.chrome.bundleIdentifier }
        #expect(settings.configuredAction(for: .power, trigger: .singleClick, profileID: g9n9nID).action == .commandCopy)
    }

    @Test func gy3leBrowserPresetBindsCloseTabToStarWithoutPhantomInput() throws {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let gy3leID = settings.registerBluetoothRemote(identifier: UUID(), model: .googleStreamerVoiceRemote)
        settings.selectRemoteProfile(gy3leID)

        for bundleID in [PresetApplication.safari.bundleIdentifier, PresetApplication.chrome.bundleIdentifier] {
            settings.frontmostApplicationBundleIdentifier = { bundleID }
            #expect(settings.configuredAction(for: .star, trigger: .singleClick, profileID: gy3leID).action == .playPause)
            #expect(settings.configuredAction(for: .star, trigger: .longPress, profileID: gy3leID).action == .disabled)
            #expect(settings.configuredAction(for: .ok, trigger: .singleClick, profileID: gy3leID).action == .directPassthrough)
            #expect(settings.configuredAction(for: .youtube, trigger: .singleClick, profileID: gy3leID).action == .previousTab)
            #expect(settings.configuredAction(for: .youtube, trigger: .longPress, profileID: gy3leID).action == .commandRefresh)
            #expect(settings.configuredAction(for: .netflix, trigger: .singleClick, profileID: gy3leID).action == .nextTab)
            #expect(settings.configuredAction(for: .netflix, trigger: .longPress, profileID: gy3leID).action == .commandClose)
            #expect(settings.applicationButtonProfiles[bundleID]?.action(for: .input, trigger: .longPress) == nil)
        }
    }

    // MARK: - RB-13: Button mapping editing requires a remote profile and preserves model defaults

    @Test func buttonMappingEditingRequiresAtLeastOneRemoteAndNewRemotesKeepModelPresets() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        #expect(settings.remoteDeviceProfiles.isEmpty)
        #expect(!SettingsPageBehavior.canEditButtonMappings(remoteProfiles: settings.remoteDeviceProfiles))

        // Verify empty-state copy resolves in both languages.
        let localization = LocalizationStore(settings: settings)
        for language in [AppLanguage.english, .simplifiedChinese] {
            localization.select(language)
            for key in ["button_mapping.empty.title", "button_mapping.empty.detail"] {
                let text = localization.text(key)
                #expect(!text.isEmpty && text != key)
            }
        }

        // Pre-device standalone edits must not overwrite a newly registered remote's defaults or Safari presets.
        settings.addApplicationButtonProfile(bundleID: PresetApplication.safari.bundleIdentifier, name: "Safari")
        settings.setApplicationScopedAction(
            ConfiguredButtonAction(action: .commandCopy, shortcut: nil),
            bundleID: PresetApplication.safari.bundleIdentifier,
            button: .ok,
            trigger: .singleClick
        )

        let firstProfileID = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        settings.selectRemoteProfile(firstProfileID)
        #expect(SettingsPageBehavior.canEditButtonMappings(remoteProfiles: settings.remoteDeviceProfiles))

        settings.frontmostApplicationBundleIdentifier = { PresetApplication.safari.bundleIdentifier }
        #expect(settings.configuredAction(for: .up, trigger: .singleClick, profileID: firstProfileID).action == .scrollUp)
        #expect(settings.configuredAction(for: .ok, trigger: .singleClick, profileID: firstProfileID).action == .directPassthrough)
        #expect(settings.configuredAction(for: .ok, trigger: .longPress, profileID: firstProfileID).action == .disabled)
        #expect(settings.configuredAction(for: .youtube, trigger: .singleClick, profileID: firstProfileID).action == .previousTab)
        #expect(settings.configuredAction(for: .youtube, trigger: .longPress, profileID: firstProfileID).action == .commandRefresh)
        #expect(settings.configuredAction(for: .netflix, trigger: .singleClick, profileID: firstProfileID).action == .nextTab)
        #expect(settings.configuredAction(for: .netflix, trigger: .longPress, profileID: firstProfileID).action == .commandClose)
        #expect(settings.configuredAction(for: .input, trigger: .longPress, profileID: firstProfileID).action == .disabled)
        settings.frontmostApplicationBundleIdentifier = { "com.apple.Notes" }
        #expect(settings.configuredAction(for: .ok, trigger: .longPress, profileID: firstProfileID).action == .commandReturn)
    }

    // MARK: - RB-16: Late transcript recovery policy

    @Test func lateTranscriptRecoveryPolicyHandlesOnTimeLateManualRetryAndExpiredCases() {
        // 1. On-time (2.9s, still awaitingTranscript).
        #expect(FirstUseVoiceAttemptPolicy.canRecoverLateTranscript(
            phase: .awaitingTranscript,
            previousResult: .none,
            voiceSessionEnded: true,
            samplesReceived: true,
            manualInputObserved: false,
            transcriptionAppeared: true,
            audioDeliveryResult: .deliveredToSelectedDevice,
            elapsedSinceWaitStartSeconds: 2.9
        ))

        // 2. Late transcript (3.1s, already timed out as externalToolNoCommit within 15s window).
        #expect(FirstUseVoiceAttemptPolicy.canRecoverLateTranscript(
            phase: .failed,
            previousResult: .externalToolNoCommit,
            voiceSessionEnded: true,
            samplesReceived: true,
            manualInputObserved: false,
            transcriptionAppeared: true,
            audioDeliveryResult: .deliveredToSelectedDevice,
            elapsedSinceWaitStartSeconds: 3.1
        ))

        // 3. Manual typing must never recover a failed attempt.
        #expect(!FirstUseVoiceAttemptPolicy.canRecoverLateTranscript(
            phase: .failed,
            previousResult: .externalToolNoCommit,
            voiceSessionEnded: true,
            samplesReceived: true,
            manualInputObserved: true,
            transcriptionAppeared: true,
            audioDeliveryResult: .deliveredToSelectedDevice,
            elapsedSinceWaitStartSeconds: 3.1
        ))
        #expect(!FirstUseVoiceAttemptPolicy.canRecoverLateTranscript(
            phase: .failed,
            previousResult: .manualInput,
            voiceSessionEnded: true,
            samplesReceived: true,
            manualInputObserved: false,
            transcriptionAppeared: true,
            audioDeliveryResult: .deliveredToSelectedDevice,
            elapsedSinceWaitStartSeconds: 3.1
        ))

        // 4. Hard failures (noSamples / audioDeliveryFailed) must not recover.
        #expect(!FirstUseVoiceAttemptPolicy.canRecoverLateTranscript(
            phase: .failed,
            previousResult: .audioDeliveryFailed,
            voiceSessionEnded: true,
            samplesReceived: true,
            manualInputObserved: false,
            transcriptionAppeared: true,
            audioDeliveryResult: .deliveredToSelectedDevice,
            elapsedSinceWaitStartSeconds: 3.1
        ))

        // 5. Retry already in progress (voiceSessionEnded == false / phase == .recording).
        #expect(!FirstUseVoiceAttemptPolicy.canRecoverLateTranscript(
            phase: .recording,
            previousResult: .none,
            voiceSessionEnded: false,
            samplesReceived: false,
            manualInputObserved: false,
            transcriptionAppeared: true,
            audioDeliveryResult: .deliveredToSelectedDevice,
            elapsedSinceWaitStartSeconds: 0.5
        ))

        // 6. Beyond the bounded recovery window.
        #expect(!FirstUseVoiceAttemptPolicy.canRecoverLateTranscript(
            phase: .failed,
            previousResult: .externalToolNoCommit,
            voiceSessionEnded: true,
            samplesReceived: true,
            manualInputObserved: false,
            transcriptionAppeared: true,
            audioDeliveryResult: .deliveredToSelectedDevice,
            elapsedSinceWaitStartSeconds: FirstUseVoiceAttemptPolicy.lateTranscriptRecoveryWindowSeconds + 1
        ))
    }
}
