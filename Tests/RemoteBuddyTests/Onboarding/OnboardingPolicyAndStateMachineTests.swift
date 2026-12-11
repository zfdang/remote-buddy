import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Onboarding pure-logic policies and state machine")
@MainActor
struct OnboardingPolicyAndStateMachineTests {
    @Test func secureInputWarningPolicyRequiresDelayAndActiveRemoteStep() {
        #expect(OnboardingSecureInputPolicy.shouldMonitor(step: .remote, source: .xiaomiRemote))
        #expect(OnboardingSecureInputPolicy.shouldMonitor(step: .controls, source: .chromecastRemote))
        #expect(!OnboardingSecureInputPolicy.shouldMonitor(step: .voiceTest, source: .xiaomiRemote))
        #expect(!OnboardingSecureInputPolicy.shouldMonitor(step: .remote, source: .unselected))

        #expect(!OnboardingSecureInputPolicy.shouldShowWarning(
            step: .remote,
            source: .xiaomiRemote,
            remoteConnected: true,
            remoteButtonObserved: false,
            secureInputActive: true,
            waitStartedAtUptime: 10,
            nowUptime: 12.9
        ))
        #expect(OnboardingSecureInputPolicy.shouldShowWarning(
            step: .remote,
            source: .xiaomiRemote,
            remoteConnected: true,
            remoteButtonObserved: false,
            secureInputActive: true,
            waitStartedAtUptime: 10,
            nowUptime: 13.0
        ))
        #expect(!OnboardingSecureInputPolicy.shouldShowWarning(
            step: .remote,
            source: .xiaomiRemote,
            remoteConnected: true,
            remoteButtonObserved: true,
            secureInputActive: true,
            waitStartedAtUptime: 10,
            nowUptime: 20.0
        ))
        #expect(!OnboardingSecureInputPolicy.shouldShowWarning(
            step: .remote,
            source: .xiaomiRemote,
            remoteConnected: false,
            remoteButtonObserved: false,
            secureInputActive: true,
            waitStartedAtUptime: 10,
            nowUptime: 20.0
        ))
    }

    @Test func permissionPollingPolicyReturnsExpectedCadence() {
        #expect(OnboardingPermissionPollingPolicy.interval(
            step: .permissions,
            source: .xiaomiRemote,
            permissionsReady: false
        ) == 1)
        #expect(OnboardingPermissionPollingPolicy.interval(
            step: .voiceTool,
            source: .xiaomiRemote,
            permissionsReady: true
        ) == 5)
        #expect(OnboardingPermissionPollingPolicy.interval(
            step: .remote,
            source: .chromecastRemote,
            permissionsReady: true
        ) == 5)
        #expect(OnboardingPermissionPollingPolicy.interval(
            step: .voiceTrigger,
            source: .xiaomiRemote,
            permissionsReady: true
        ) == nil)
        #expect(OnboardingPermissionPollingPolicy.interval(
            step: .complete,
            source: .xiaomiRemote,
            permissionsReady: false
        ) == nil)
    }

    @Test func chromecastOnboardingDetectionAndLogCardVisibility() {
        #expect(ChromecastOnboardingDetection.evaluate(
            step: .remote,
            buttons: [.up, .down],
            singleKeyObserved: false
        ) == .awaitSingleKey(buttons: [.up, .down]))
        #expect(ChromecastOnboardingDetection.evaluate(
            step: .remote,
            buttons: [.ok],
            singleKeyObserved: false
        ) == .recordSingleKey(buttons: [.ok]))
        #expect(ChromecastOnboardingDetection.evaluate(
            step: .controls,
            buttons: [.up, .down],
            singleKeyObserved: false
        ) == .controlsObserved(buttons: [.up, .down]))

        #expect(ChromecastOnboardingDetection.shouldShowBluetoothLogRecoveryCard(
            step: .remote,
            source: .chromecastRemote,
            singleKeyObserved: false
        ))
        #expect(ChromecastOnboardingDetection.shouldShowBluetoothLogRecoveryCard(
            step: .remote,
            source: .googleStreamerRemote,
            singleKeyObserved: false
        ))
        #expect(!ChromecastOnboardingDetection.shouldShowBluetoothLogRecoveryCard(
            step: .remote,
            source: .chromecastRemote,
            singleKeyObserved: true
        ))
        #expect(!ChromecastOnboardingDetection.shouldShowBluetoothLogRecoveryCard(
            step: .remote,
            source: .xiaomiRemote,
            singleKeyObserved: false
        ))
    }

    @Test func onboardingFlowPolicyPermissionAndContinuationGates() {
        var ready = OnboardingCapabilities(
            systemFunctionKeyAvailable: true,
            bluetoothGranted: true,
            inputMonitoringGranted: true,
            accessibilityGranted: true,
            postEventAccessGranted: true,
            remoteConnected: true,
            remoteButtonObserved: true,
            microphoneDriverInstalled: true,
            audioReady: true,
            audioOutputSelected: true,
            voiceSessionStarted: true,
            voiceSamplesReceived: true,
            voiceSessionEnded: true,
            transcriptionAppeared: true,
            manualTranscriptInputObserved: false,
            nonTextResponseConfirmed: false,
            testedRemoteButtonCount: 3
        )

        #expect(OnboardingFlowPolicy.canContinue(from: .permissions, voiceTool: .macosDictation, capabilities: ready))
        #expect(OnboardingFlowPolicy.canContinue(from: .remote, voiceTool: .macosDictation, capabilities: ready))
        #expect(OnboardingFlowPolicy.canContinue(from: .voiceTest, voiceTool: .macosDictation, capabilities: ready))
        #expect(OnboardingFlowPolicy.canContinue(from: .controls, voiceTool: .macosDictation, capabilities: ready))

        // Manual typing invalidates voice test continuation.
        ready.manualTranscriptInputObserved = true
        #expect(!OnboardingFlowPolicy.canContinue(from: .voiceTest, voiceTool: .macosDictation, capabilities: ready))
        ready.manualTranscriptInputObserved = false

        // Missing post-event permission blocks voice test continuation.
        ready.postEventAccessGranted = false
        #expect(!OnboardingFlowPolicy.canContinue(from: .voiceTest, voiceTool: .macosDictation, capabilities: ready))
        #expect(OnboardingFlowPolicy.missingSetupPermission(capabilities: ready) == .postEventAccessRestricted)
        ready.postEventAccessGranted = true

        // Fewer than 3 tested buttons blocks controls continuation.
        ready.testedRemoteButtonCount = 2
        #expect(!OnboardingFlowPolicy.canContinue(from: .controls, voiceTool: .macosDictation, capabilities: ready))

        // Launch policy starts runtime once complete or on steps that require runtime.
        #expect(OnboardingLaunchPolicy.shouldStartRuntime(isComplete: true, step: .permissions))
        #expect(OnboardingLaunchPolicy.shouldShowMainWindow(
            isComplete: true,
            completedUpdate: true,
            openMainWindowAtLaunch: false
        ))
        #expect(!OnboardingLaunchPolicy.shouldShowMainWindow(
            isComplete: true,
            completedUpdate: false,
            openMainWindowAtLaunch: false
        ))
    }

    @Test func dismissOnboardingRestoresPreviousProfilesAndHIDInputMode() {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let existingID = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        settings.selectRemoteProfile(existingID)
        settings.setOnboardingVoiceTool(.macosDictation)
        settings.setOnboardingControlSource(.chromecastRemote)
        settings.completeOnboarding()

        #expect(settings.isOnboardingComplete)
        #expect(settings.hidInputMode(for: existingID) == .full)

        SettingsPageBehavior.beginDeviceSetup(settings: settings)
        #expect(!settings.isOnboardingComplete)
        #expect(settings.canDismissOnboarding)
        #expect(settings.onboardingPurpose == .addDevice)

        // Mutate existing profile's HID mode and add a transient remote during add-device flow.
        settings.setHIDInputMode(.bluetoothLogRecovery, for: existingID)
        #expect(settings.hidInputMode(for: existingID) == .bluetoothLogRecovery)
        let transientID = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
        #expect(settings.remoteDeviceProfiles.contains(where: { $0.id == transientID }))

        // Dismissing rolls back both the transient remote and the modified HID input mode.
        settings.dismissOnboarding()
        #expect(settings.isOnboardingComplete)
        #expect(!settings.remoteDeviceProfiles.contains(where: { $0.id == transientID }))
        #expect(settings.hidInputMode(for: existingID) == .full)
        #expect(settings.selectedRemoteProfileID == existingID)
        #expect(settings.completedOnboardingDestination == .connection)
    }
}
