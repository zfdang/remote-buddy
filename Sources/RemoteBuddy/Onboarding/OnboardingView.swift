import AppKit
import Combine
import CoreBluetooth
import SwiftUI

struct OnboardingView: View {
    private struct PermissionRefreshContext: Equatable {
        let step: OnboardingStep
        let source: OnboardingControlSource
        let permissionsReady: Bool
    }

    @ObservedObject var model: BridgeAppModel
    @ObservedObject var devicePresentation: DeviceConnectionPresentation
    @ObservedObject var audioPresentation: AudioPresentation
    @ObservedObject var settings: AppSettings
    @EnvironmentObject var localization: LocalizationStore
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.colorSchemeContrast) var colorSchemeContrast
    let allowsHardwareMonitoring: Bool
    let systemFunctionKeyAvailableOverride: Bool?
    let voiceToolAvailabilityOverride: [OnboardingVoiceTool: OnboardingVoiceToolAvailability]?
    let remoteInputDiagnosticOverride: FirstUseRemoteInputDiagnostic?
    let interactionProbe: OnboardingInteractionProbe?
    let permissionOverrides: SystemPermissionOverrides?

    @AccessibilityFocusState var focusedStepTitle: OnboardingStep?

    @State var bluetoothAuthorization: CBManagerAuthorization
    @State var inputMonitoringGranted: Bool
    @State var accessibilityGranted: Bool
    @State var postEventAccessGranted: Bool
    @State var observedRemoteButtons = Set<RemoteButton>()
    @State var remoteInputDiagnostic = FirstUseRemoteInputDiagnostic()
    @State var requestedRemoteConnectionRecovery = false
    @State var testedControlButtons = Set<RemoteButton>()
    @State var chromecastSingleKeyObserved = false
    @State var chromecastBluetoothLogCardExpanded = false
    @State var observedRemoteProfileID: UUID?
    @State var hidBindingProfile: RemoteDeviceProfile?
    @State var aliasEditingProfile: RemoteDeviceProfile?
    @State var isEditingVoiceModeName = false
    @State var voiceSessionStarted = false
    @State var voiceSamplesReceived = false
    @State var voiceSessionEnded = false
    @State var transcript = ""
    @State var transcriptCommitRequest = 0
    @State var lastVoiceTranscriptCandidate = ""
    @State var manualTranscriptInputObserved = false
    @State var nonTextVoiceToolConfirmed = false
    @State var lastRecordedFailure: FirstUseFailureReason?
    @State var voiceToolAvailability: [OnboardingVoiceTool: OnboardingVoiceToolAvailability] = [:]
    @State var voiceToolRuntimeState: [OnboardingVoiceTool: OnboardingVoiceToolRuntimeState] = [:]
    @State var systemFunctionKeyUsage = OnboardingSystemFunctionKeyUsage.current
    @State var selectedInputMethodGuideStep: Int?
    @State var viewedInputMethodGuideSteps = Set<Int>()
    @State var transcriptFocusRequest = 0
    @State var transcriptEditorMounted = false
    @State var transcriptWindowKey = false
    @State var transcriptFirstResponder = false
    @State var voiceAttempt = FirstUseVoiceAttemptDiagnostic()
    @State var voiceAttemptStartedAtUptime: TimeInterval?
    @State var voiceTranscriptWaitStartedAtUptime: TimeInterval?
    @State var activeFocusLossStartedAtUptime: TimeInterval?
    @State var voiceTranscriptDeadlineToken = UUID()
    @State var voiceTestTasks: [ScheduledOperation] = []
    @State var suppressConnectedPhysicalRemoteAutoRouteOnce = false
    @State var secureInputRecovery: OnboardingSecureInputRecoveryRequest?
    @State var secureInputActive: Bool?
    @State var secureInputWaitStartedAtUptime: TimeInterval?
    @State var lastLoggedSecureInputState: Bool?
    @State var diagnosticCopySucceeded: Bool?
    @State var buttonHelpExpanded = false
    @State var microphonePreparationInProgress = false
    @State var isPermissionRelaunchConfirmationPresented = false
    @State var hasRequestedPostEventPermission = false

    init(
        model: BridgeAppModel,
        allowsHardwareMonitoring: Bool = true,
        systemFunctionKeyAvailableOverride: Bool? = nil,
        voiceToolAvailabilityOverride: [OnboardingVoiceTool: OnboardingVoiceToolAvailability]? = nil,
        initialInputMethodGuideStep: Int? = nil,
        remoteInputDiagnosticOverride: FirstUseRemoteInputDiagnostic? = nil,
        interactionProbe: OnboardingInteractionProbe? = nil,
        permissionOverrides: SystemPermissionOverrides? = nil
    ) {
        self.model = model
        devicePresentation = model.devicePresentation
        audioPresentation = model.audioPresentation
        settings = model.settings
        self.allowsHardwareMonitoring = allowsHardwareMonitoring
        self.systemFunctionKeyAvailableOverride = systemFunctionKeyAvailableOverride
        self.voiceToolAvailabilityOverride = voiceToolAvailabilityOverride
        self.remoteInputDiagnosticOverride = remoteInputDiagnosticOverride
        self.interactionProbe = interactionProbe
        self.permissionOverrides = permissionOverrides
        _voiceToolAvailability = State(
            initialValue: voiceToolAvailabilityOverride ?? Self.detectVoiceToolAvailability()
        )
        _selectedInputMethodGuideStep = State(initialValue: initialInputMethodGuideStep)
        _bluetoothAuthorization = State(initialValue: permissionOverrides?.bluetooth ?? CBManager.authorization)
        _inputMonitoringGranted = State(initialValue: permissionOverrides?.inputMonitoring ?? HIDRemoteMonitor.isInputMonitoringGranted)
        _accessibilityGranted = State(initialValue: permissionOverrides?.accessibility ?? KeyboardInjector.isAccessibilityTrusted)
        _postEventAccessGranted = State(
            initialValue: permissionOverrides?.postEventAccess ?? KeyboardInjector.isPostEventAccessGranted
        )
        _observedRemoteProfileID = State(initialValue: model.settings.selectedRemoteProfileID)
    }

    private var lifecycleContent: some View {
        AdaptiveSettingsViewport(minimumSize: SettingsWindowLayout.onboardingMinimumCanvasSize, axes: .horizontal) {
            onboardingCanvas
        }
    }

    private var onboardingCanvas: some View {
        VStack(spacing: 0) {
            phaseHeader
            GeometryReader { proxy in
                HStack(spacing: 0) {
                    leftPane
                        .frame(width: max(520, proxy.size.width * 0.53))
                    rightPane
                }
            }
        }
        .background(Color(nsColor: .windowBackgroundColor).ignoresSafeArea())
        .environment(\.locale, localization.locale)
        .sheet(item: $hidBindingProfile) { profile in
            RemoteHIDBindingPicker(model: model, profile: profile)
                .environmentObject(localization)
        }
        .sheet(item: $aliasEditingProfile) { profile in
            AliasEditorSheet(
                subject: .remote, alias: profile.customName,
                defaultName: onboardingRemoteDefaultName(for: profile)
            ) { alias in
                settings.updateRemoteProfileCustomName(profile.id, name: alias)
            }
            .environmentObject(localization)
        }
        .sheet(isPresented: $isEditingVoiceModeName) {
            let defaultName = VoiceInputMode.defaultName(
                tool: settings.onboardingVoiceTool,
                shortcut: settings.voiceKeyMode,
                using: localization
            )
            AliasEditorSheet(
                subject: .voiceMode, alias: settings.draftVoiceModeName, defaultName: defaultName
            ) { settings.draftVoiceModeName = $0 ?? "" }
            .environmentObject(localization)
        }
        .onAppear {
            refreshPermissionStates(restartHelperIfDenied: true)
            refreshVoiceToolAvailability()
            prepareForStep(settings.onboardingStep)
            refreshSecureInputState()
        }
        .task(id: PermissionRefreshContext(step: settings.onboardingStep,
            source: settings.onboardingControlSource, permissionsReady: OnboardingFlowPolicy.missingSetupPermission(
                capabilities: capabilities) == nil)) { @MainActor in
            while !Task.isCancelled {
                let step = settings.onboardingStep
                let permissionsReady = OnboardingFlowPolicy.missingSetupPermission(capabilities: capabilities) == nil
                guard let interval = OnboardingPermissionPollingPolicy.interval(step: step,
                    source: settings.onboardingControlSource, permissionsReady: permissionsReady) else { return }
                do { try await Task.sleep(for: .seconds(interval)) }
                catch { return }
                guard !Task.isCancelled, settings.onboardingStep == step else { return }
                refreshPermissionStates(restartHelperIfDenied: false)
                refreshSecureInputState()
                if step == .voiceTool { refreshSystemFunctionKeyUsage() }
            }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)
            .merge(with: NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification))) { _ in
                guard settings.onboardingStep == .voiceTest else { return }
                refreshSelectedVoiceToolRuntimeState()
            }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshPermissionStates(restartHelperIfDenied: true)
            switch settings.onboardingStep {
            case .voiceTool:
                refreshVoiceToolAvailability()
                refreshSystemFunctionKeyUsage()
            case .voiceTest:
                requestTranscriptFocus()
            case .remoteAvailability:
                routeConnectedPhysicalRemoteIfNeeded()
            case .remote:
                prepareSelectedControlConnection()
                if settings.g9n9nBluetoothLogRecoveryEnabled {
                    model.refreshBluetoothLoggingProfileStatus()
                }
            case .voiceTrigger:
                break
            case .complete:
                prepareSelectedControlConnection()
                model.refreshAudioDevices()
            default:
                break
            }
        }
        .onReceive(devicePresentation.$isConnected.removeDuplicates()) { isConnected in
            guard isConnected else { return }
            routeConnectedPhysicalRemoteIfNeeded()
        }
        .confirmationDialog(
            localization.text("permission.desync.restart_confirm.title"),
            isPresented: $isPermissionRelaunchConfirmationPresented
        ) {
            Button(localization.text("permission.desync.action.restart"), role: .destructive) {
                _ = model.relaunchApplication()
            }
            Button(localization.text("common.action.cancel"), role: .cancel) {}
        } message: {
            Text(localization.text("permission.desync.restart_confirm.message"))
        }
    }

    private var remoteObservedContent: some View {
        lifecycleContent
        .onReceive(model.remoteInput.$lastObservedRemoteButtonReport.compactMap { $0 }) { observation in
            handleObservedRemoteReport(observation)
            interactionProbe?.lastHandledRemoteReport = observation
        }
        .onChange(of: settings.selectedRemoteProfileID) { _, _ in
            resetRemoteInputProofIfSelectedProfileChanged()
        }
        .onReceive(model.remoteInput.$activeRemoteButtons) { buttons in
            handleObservedRemoteButtons(buttons)
        }
        .onReceive(model.remoteInput.$lastRemoteButtonPress.compactMap { $0 }) { button in
            handleObservedRemoteButtonPress(button)
        }
        .onReceive(model.$isStreaming) { isStreaming in
            guard selectedControlAcceptsVoice(model.activeVoiceSource) else { return }
            switch settings.onboardingStep {
            case .remote where isStreaming:
                recordRemoteVoiceButtonPress()
            case .voiceTest:
                if isStreaming {
                    beginVoiceAttempt(triggerPath: model.activeVoiceSource?.rawValue ?? "unknown")
                } else if voiceSessionStarted {
                    endVoiceAttempt()
                }
            default:
                break
            }
        }
        .onReceive(model.remoteInput.$hasReceivedCurrentVoiceSamples.removeDuplicates()) { hasReceivedSamples in
            guard settings.onboardingStep == .voiceTest,
                  hasReceivedSamples,
                  selectedControlAcceptsVoice(model.activeVoiceSource) else { return }
            voiceSamplesReceived = true
            voiceAttempt.audioDelivery = model.voiceAudioDeliveryDiagnosticSnapshot()
            if voiceAttempt.firstSampleLatencyMilliseconds == nil,
               let voiceAttemptStartedAtUptime {
                voiceAttempt.firstSampleLatencyMilliseconds = elapsedMilliseconds(
                    sinceUptime: voiceAttemptStartedAtUptime
                )
            }
        }
    }

    private var toolObservedContent: some View {
        remoteObservedContent
        .onDisappear { cancelVoiceTestTasks() }
        .task(id: settings.onboardingStep) { @MainActor in
            let step = settings.onboardingStep
            // Voice testing owns the transcript editor focus instead.
            guard step != .voiceTest else { focusedStepTitle = nil; return }
            await Task.yield()
            guard !Task.isCancelled, settings.onboardingStep == step else { return }
            focusedStepTitle = step
        }
        .task(id: secureInputRecovery) { @MainActor in
            guard let request = secureInputRecovery else { return }
            await completeSecureInputRecovery(request)
        }
        .onChange(of: settings.onboardingControlSource) { _, _ in secureInputRecovery = nil }
        .onDisappear { secureInputRecovery = nil }
        .onChange(of: settings.onboardingStep) { _, step in
            secureInputRecovery = nil
            cancelVoiceTestTasks()
            prepareForStep(step)
        }
        .onChange(of: settings.onboardingVoiceTrigger) { _, _ in
            selectedInputMethodGuideStep = nil
            viewedInputMethodGuideSteps.removeAll()
        }
        .onChange(of: settings.onboardingVoiceTool) { _, _ in
            nonTextVoiceToolConfirmed = false
            refreshSelectedVoiceToolRuntimeState()
        }
    }

    var body: some View {
        toolObservedContent
        .onChange(of: transcript) { _, updatedText in
            captureVoiceTranscriptCandidate(updatedText)
        }
        .onChange(of: nonTextVoiceToolConfirmed) { _, confirmed in
            applyNonTextVoiceConfirmationChange(confirmed)
        }
        .onChange(of: transcriptionAppeared) { _, appeared in
            handleTranscriptionAppeared(appeared)
        }
        .onChange(of: failureReason) { _, failure in
            recordFailureTransition(failure)
        }
    }

}
