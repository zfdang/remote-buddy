import Combine
import Foundation

private struct OnboardingReturnConfiguration: Codable {
    let completedVersion: Int
    let step: OnboardingStep
    let voiceTool: OnboardingVoiceTool
    let controlSource: OnboardingControlSource
    let device: String?
    let preferredGesture: VoiceGestureMode?
    let verifiedBinding: VoiceToolUserBinding?
    let voiceKeyMode: VoiceKeyMode
    let tapModeEnabled: Bool
    let selectedRemoteProfileID: UUID?
    let preservedSelectedRemoteProfileID: String?
    let initialRemoteProfileIDs: [UUID]
    let initialRemoteHIDInputModes: [UUID: RemoteHIDInputMode]?
    let bypassInputSourceSwitching: Bool?
    let returnSection: SettingsSection?
    let voiceModeIndex: Int?
    let replacesLastVoiceMode: Bool?
    let activatesSavedVoiceMode: Bool?
}

extension AppSettings {
    var sharedHIDSetupFamily: RemoteProtocolFamily? {
        guard !isOnboardingComplete, onboardingStep == .remote || onboardingStep == .controls else { return nil }
        switch onboardingControlSource {
        case .t1Remote: return .t1Remote
        case .g10sProBT: return .g10sProBT
        default: return nil
        }
    }

    private static let onboardingReturnConfigurationKey = "onboarding.returnConfiguration"
    private static let confirmedOnboardingCandidateProfileIDKey = "onboarding.confirmedCandidateProfileID"

    var confirmedOnboardingCandidateProfileID: UUID? {
        get { defaults.string(forKey: Self.confirmedOnboardingCandidateProfileIDKey).flatMap(UUID.init(uuidString:)) }
        set {
            if let newValue {
                defaults.set(newValue.uuidString, forKey: Self.confirmedOnboardingCandidateProfileIDKey)
            } else {
                defaults.removeObject(forKey: Self.confirmedOnboardingCandidateProfileIDKey)
            }
        }
    }

    private var onboardingReturnConfiguration: OnboardingReturnConfiguration? {
        guard let data = defaults.data(forKey: Self.onboardingReturnConfigurationKey) else { return nil }
        return try? JSONDecoder().decode(OnboardingReturnConfiguration.self, from: data)
    }

    var canDismissOnboarding: Bool {
        guard let configuration = onboardingReturnConfiguration else { return false }
        return configuration.completedVersion >= Self.currentOnboardingVersion
    }

    var replacedVoiceModeOnCompletion: VoiceInputMode? {
        guard !isOnboardingComplete,
              onboardingPurpose != .addDevice,
              let saved = onboardingReturnConfiguration,
              saved.replacesLastVoiceMode == true,
              let index = saved.voiceModeIndex,
              voiceInputModes.entries.indices.contains(index)
        else { return nil }
        return voiceInputModes.entries[index]
    }

    func preserveCompletedOnboarding(
        returnSection: SettingsSection? = nil,
        voiceModeIndex: Int? = nil,
        treatAsNewVoiceMode: Bool = false,
        replacesLastVoiceMode: Bool = false,
        activatesSavedVoiceMode: Bool = false
    ) {
        guard isOnboardingComplete, onboardingReturnConfiguration == nil else { return }
        discardOnboardingVoiceTrial()
        cancelPendingVoiceModeChange?()
        if treatAsNewVoiceMode {
            draftVoiceModeName = ""
        } else {
            let index = voiceModeIndex ?? voiceInputModes.activeIndex
            draftVoiceModeName = voiceInputModes.entries.indices.contains(index) ? voiceInputModes.entries[index].name : ""
        }
        let configuration = OnboardingReturnConfiguration(
            completedVersion: onboardingCompletedVersion,
            step: onboardingStep,
            voiceTool: onboardingVoiceTool,
            controlSource: onboardingControlSource,
            device: onboardingDevice?.rawValue,
            preferredGesture: onboardingPreferredGesture,
            verifiedBinding: verifiedVoiceToolBinding,
            voiceKeyMode: voiceKeyMode,
            tapModeEnabled: voiceTapModeEnabled,
            selectedRemoteProfileID: selectedRemoteProfileID,
            preservedSelectedRemoteProfileID: preservedSelectedRemoteProfileID,
            initialRemoteProfileIDs: remoteDeviceProfiles.map(\.id) +
                preservedUnknownRemoteProfileObjects.compactMap { UUID(uuidString: $0.id) },
            initialRemoteHIDInputModes: Dictionary(
                uniqueKeysWithValues: remoteDeviceProfiles
                    .filter { RemoteCatalog.descriptor(for: $0.model).supportsBluetoothLogKeyRecovery }
                    .map { ($0.id, $0.effectiveHIDInputMode) }
            ),
            bypassInputSourceSwitching: bypassInputSourceSwitching,
            returnSection: returnSection,
            voiceModeIndex: voiceModeIndex,
            replacesLastVoiceMode: replacesLastVoiceMode ? true : nil,
            activatesSavedVoiceMode: activatesSavedVoiceMode ? true : nil
        )
        if let data = try? JSONEncoder().encode(configuration) {
            defaults.set(data, forKey: Self.onboardingReturnConfigurationKey)
        }
    }

    func uncommittedOnboardingRemoteProfileIDs() -> [UUID] {
        guard let configuration = onboardingReturnConfiguration else { return [] }
        let initialIDs = Set(configuration.initialRemoteProfileIDs)
        return remoteDeviceProfiles.map(\.id).filter { !initialIDs.contains($0) }
    }

    func confirmedTransientOnboardingProfile() -> RemoteDeviceProfile? {
        let uncommittedIDs = Set(uncommittedOnboardingRemoteProfileIDs())
        if let selected = selectedRemoteProfile,
           onboardingControlSource.matchesConfirmedCandidate(selected.model),
           uncommittedIDs.contains(selected.id) {
            return selected
        }
        if let recordedID = confirmedOnboardingCandidateProfileID,
           uncommittedIDs.contains(recordedID),
           let recorded = remoteDeviceProfiles.first(where: { $0.id == recordedID }),
           onboardingControlSource.matchesConfirmedCandidate(recorded.model) {
            return recorded
        }
        return nil
    }

    func recordConfirmedOnboardingCandidateIfEligible(_ profileID: UUID) {
        guard !isOnboardingComplete,
              uncommittedOnboardingRemoteProfileIDs().contains(profileID),
              let profile = remoteDeviceProfiles.first(where: { $0.id == profileID }),
              onboardingControlSource.matchesConfirmedCandidate(profile.model)
        else { return }
        confirmedOnboardingCandidateProfileID = profileID
    }

    func unconfirmedTransientRemoteProfileIDs() -> [UUID] {
        let confirmedID = confirmedTransientOnboardingProfile()?.id
        return uncommittedOnboardingRemoteProfileIDs().filter { $0 != confirmedID }
    }

    func dismissOnboarding() {
        onboardingVoiceTrigger = nil
        guard canDismissOnboarding, let configuration = onboardingReturnConfiguration else { return }
        cancelPendingVoiceModeChange?()
        for profileID in uncommittedOnboardingRemoteProfileIDs() {
            _ = removeRemoteProfile(profileID)
        }
        if let initialModes = configuration.initialRemoteHIDInputModes {
            for index in remoteDeviceProfiles.indices
            where RemoteCatalog.descriptor(for: remoteDeviceProfiles[index].model).supportsBluetoothLogKeyRecovery {
                guard let savedMode = initialModes[remoteDeviceProfiles[index].id] else { continue }
                remoteDeviceProfiles[index].hidInputMode = savedMode == .full ? nil : savedMode
            }
        }
        discardOnboardingVoiceTrial()
        onboardingVoiceTool = configuration.voiceTool
        onboardingControlSource = configuration.controlSource
        onboardingDevice = configuration.device.flatMap(RemoteSetupDevice.init(rawValue:))
        onboardingPreferredGesture = configuration.preferredGesture
        verifiedVoiceToolBinding = configuration.verifiedBinding
        voiceKeyMode = configuration.voiceKeyMode
        voiceTapModeEnabled = configuration.tapModeEnabled
        if let savedBypass = configuration.bypassInputSourceSwitching {
            bypassInputSourceSwitching = savedBypass
        }
        restoreOnboardingSelection(configuration)
        synchronizeOnboardingRemoteWithSelectedProfile()
        completedOnboardingDestination = configuration.returnSection ?? onboardingPurpose.completionDestination
        onboardingPurpose = .initialSetup
        onboardingStep = configuration.step
        confirmedOnboardingCandidateProfileID = nil
        defaults.removeObject(forKey: Self.onboardingReturnConfigurationKey)
        draftVoiceModeName = ""
        onboardingCompletedVersion = configuration.completedVersion
    }

    private func restoreOnboardingSelection(_ configuration: OnboardingReturnConfiguration) {
        // The live selection can be a fallback for a model this version cannot load.
        let savedID = configuration.preservedSelectedRemoteProfileID ?? configuration.selectedRemoteProfileID?.uuidString
        if let savedID, preservedUnknownRemoteProfileObjects.contains(where: { $0.id == savedID.lowercased() }) {
            withPreservedSelectedProfilePersistence {
                if let fallback = configuration.selectedRemoteProfileID { selectRemoteProfile(fallback) }
            }
            preservedSelectedRemoteProfileID = savedID
            defaults.set(savedID, forKey: Keys.selectedRemoteProfileID)
        } else if let savedID, let id = UUID(uuidString: savedID) {
            selectRemoteProfile(id)
        }
    }

    func setOnboardingStep(_ step: OnboardingStep) {
        guard !isOnboardingComplete, onboardingStep != step else { return }
        // A lost prerequisite may require repair outside the shortened flow.
        if !onboardingPurpose.steps.contains(step) {
            onboardingPurpose = .initialSetup
        }
        onboardingStep = step
    }

    func recordFirstUseEvent(
        _ kind: FirstUseEventKind,
        step: OnboardingStep,
        failureReason: FirstUseFailureReason? = nil,
        voiceAttemptID: Int? = nil,
        voiceResult: FirstUseVoiceAttemptResult? = nil,
        at date: Date = Date()
    ) {
        if kind == .entered || firstUseStepStartedAt == nil || firstUseStepStartedStep != step {
            firstUseStepStartedAt = date
            firstUseStepStartedStep = step
        }
        let stepStartedAt = firstUseStepStartedAt ?? date
        let event = FirstUseEvent(
            timestamp: date,
            kind: kind,
            step: step,
            elapsedMilliseconds: max(0, Int(date.timeIntervalSince(stepStartedAt) * 1_000)),
            failureReason: failureReason,
            voiceAttemptID: voiceAttemptID,
            voiceResult: voiceResult
        )
        if kind == .blocked,
           defaults.string(forKey: Keys.firstUseLastSignature) == event.deduplicationSignature {
            return
        }
        var events = firstUseEvents
        events.append(event)
        if events.count > 100 {
            events.removeFirst(events.count - 100)
        }
        if let data = try? JSONEncoder().encode(events) {
            defaults.set(data, forKey: Keys.firstUseEvents)
        }
        defaults.set(event.deduplicationSignature, forKey: Keys.firstUseLastSignature)

        AppLogger.shared.write(event.runtimeLogMessage)
    }

    var firstUseEvents: [FirstUseEvent] {
        // Deliberately not reported through corruptedSettingKeys: a computed getter can run
        // many times and would append duplicates, and onboarding local diagnostics is not user
        // configuration that deserves a configuration-loss warning. It still logs and backs
        // up the unreadable bytes, then cleans the corrupted key so the loss stays recoverable
        // without repeatedly re-triggering decode failures on subsequent reads.
        guard let data = defaults.data(forKey: Keys.firstUseEvents) else { return [] }
        do {
            return try JSONDecoder().decode([FirstUseEvent].self, from: data)
        } catch {
            defaults.set(data, forKey: "\(Keys.firstUseEvents).corrupt")
            defaults.removeObject(forKey: Keys.firstUseEvents)
            AppLogger.shared.write(
                "SETTINGS decode_failed key=\(Keys.firstUseEvents) bytes=\(data.count) error=\(error)"
            )
            return []
        }
    }

    func setOnboardingVoiceTool(_ voiceTool: OnboardingVoiceTool) {
        guard onboardingVoiceTool != voiceTool else { return }
        discardOnboardingVoiceTrial()
        onboardingVoiceTool = voiceTool
        bypassInputSourceSwitching = false
        onboardingPreferredGesture = nil
        stagedVoiceToolBinding = nil
    }

    func setOnboardingPreferredGesture(_ gesture: VoiceGestureMode?) {
        guard onboardingPreferredGesture != gesture else { return }
        discardOnboardingVoiceTrial()
        onboardingPreferredGesture = gesture
        stagedVoiceToolBinding = nil
    }

    func selectOnboardingDevice(_ device: RemoteSetupDevice) {
        setOnboardingControlSource(device.onboardingSource ?? .unselected)
        onboardingDevice = device
    }

    // Integration setup skips device selection, so derive its source from the
    // current profile instead of reusing a previous wizard's selection.
    func synchronizeOnboardingRemoteWithSelectedProfile() {
        let source = selectedRemoteProfile.flatMap {
            RemoteCatalog.descriptor(for: $0.model).controlSource
        } ?? .unselected
        setOnboardingControlSource(source)
    }

    func setOnboardingControlSource(_ source: OnboardingControlSource) {
        onboardingDevice = RemoteSetupDevice.device(for: source)
        guard onboardingControlSource != source else { return }
        onboardingControlSource = source
        if let recordedID = confirmedOnboardingCandidateProfileID,
           let profile = remoteDeviceProfiles.first(where: { $0.id == recordedID }),
           !source.matchesConfirmedCandidate(profile.model) {
            confirmedOnboardingCandidateProfileID = nil
        }
        discardOnboardingVoiceTrial()
    }


    func beginOnboardingVoiceTrial(_ plan: OnboardingVoicePairingPlan) {
        cancelPendingVoiceModeChange?()
        onboardingVoiceTrigger = VoiceTriggerConfiguration(voiceKeyMode: plan.binding.shortcut,
            voiceTapModeEnabled: plan.tapModeEnabled)
        var trialBinding = plan.binding
        trialBinding.validationState = .staged
        trialBinding.verifiedAt = nil
        trialBinding.verifiedToolVersion = nil
        stagedVoiceToolBinding = trialBinding
        if let data = try? JSONEncoder().encode(trialBinding) {
            defaults.set(data, forKey: Keys.onboardingStagedVoiceBinding)
        }
        AppLogger.shared.write(
            "ONBOARDING BINDING staged tool=\(plan.binding.tool.rawValue) " +
                "control_source=\(plan.controlSource.rawValue) " +
                "gesture=\(plan.binding.gestureMode.rawValue) " +
                "shortcut=\(plan.binding.shortcut.rawValue) " +
                "tap_mode=\(plan.tapModeEnabled) " +
                "binding_source=\(plan.binding.source.rawValue)"
        )
    }

    func verifyOnboardingVoiceBinding(at date: Date = Date()) {
        guard let stagedVoiceToolBinding else { return }
        let previousTool = verifiedVoiceToolBinding?.tool ?? onboardingVoiceTool
        let verified = stagedVoiceToolBinding.verified(at: date)
        cancelPendingVoiceModeChange?()
        voiceKeyMode = verified.shortcut
        voiceTapModeEnabled = verified.gestureMode == .toggle
        onboardingVoiceTrigger = nil
        verifiedVoiceToolBinding = verified
        if verified.tool != previousTool || verified.tool.preferredInputSourceID == nil {
            bypassInputSourceSwitching = false
        }
        self.stagedVoiceToolBinding = nil
        defaults.removeObject(forKey: Keys.onboardingStagedVoiceBinding)
        AppLogger.shared.write(
            "ONBOARDING BINDING verified tool=\(verified.tool.rawValue) " +
                "gesture=\(verified.gestureMode.rawValue) " +
                "shortcut=\(verified.shortcut.rawValue) " +
                "binding_source=\(verified.source.rawValue)"
        )
    }

    func discardOnboardingVoiceTrial(log: (String) -> Void = { AppLogger.shared.write($0) }) {
        let hadStagedBinding = stagedVoiceToolBinding != nil ||
            defaults.object(forKey: Keys.onboardingStagedVoiceBinding) != nil
        stagedVoiceToolBinding = nil
        defaults.removeObject(forKey: Keys.onboardingStagedVoiceBinding)
        guard hadStagedBinding else { return }
        log("ONBOARDING BINDING discarded reason=trial_not_verified")
    }

    func selectOnboardingVoiceTrigger(_ mode: VoiceKeyMode) {
        guard mode != selectedVoiceTrigger.voiceKeyMode else { return }
        discardOnboardingVoiceTrial()
        onboardingVoiceTrigger = VoiceTriggerConfiguration(voiceKeyMode: mode,
            voiceTapModeEnabled: selectedVoiceTrigger.voiceTapModeEnabled)
        onboardingPreferredGesture = nil
    }

    func selectOnboardingTapMode(_ enabled: Bool) {
        discardOnboardingVoiceTrial()
        onboardingVoiceTrigger = VoiceTriggerConfiguration(voiceKeyMode: selectedVoiceTrigger.voiceKeyMode,
            voiceTapModeEnabled: enabled)
        onboardingPreferredGesture = nil
    }

    func completeOnboarding() {
        cancelPendingVoiceModeChange?()
        let saved = onboardingReturnConfiguration
        let previousTool = saved?.voiceTool
        let isDeviceSetup = onboardingPurpose == .addDevice
        completedOnboardingDestination = onboardingReturnConfiguration?.returnSection
            ?? onboardingPurpose.completionDestination
        finalizeTransientOnboardingRemotes()
        confirmedOnboardingCandidateProfileID = nil
        defaults.removeObject(forKey: Self.onboardingReturnConfigurationKey)
        // Only the confirmed candidate may claim a preserved profile's hardware.
        if !preservedUnknownRemoteProfileObjects.isEmpty { saveRemoteDeviceProfiles() }
        recordFirstUseEvent(.completed, step: .complete)
        onboardingStep = .complete
        if onboardingVoiceTool.preferredInputSourceID == nil ||
            (saved?.voiceModeIndex == nil && previousTool != nil && previousTool != onboardingVoiceTool) {
            bypassInputSourceSwitching = false
        }
        if !isDeviceSetup {
            let targetIndex = saved?.voiceModeIndex ?? voiceInputModes.activeIndex
            let didSave = saveVerifiedVoiceMode(at: targetIndex)
            if didSave, saved?.activatesSavedVoiceMode == true {
                voiceInputModes.select(targetIndex)
            }
            if let active = voiceInputModes.active { applyVoiceInputMode(active) }
        }
        draftVoiceModeName = ""
        onboardingCompletedVersion = Self.currentOnboardingVersion
    }

    func skipOnboarding() {
        guard !isOnboardingComplete, !canDismissOnboarding else { return }
        cancelPendingVoiceModeChange?()
        let skippedStep = onboardingStep
        discardOnboardingVoiceTrial()
        onboardingVoiceTrigger = nil
        if let verified = verifiedVoiceToolBinding {
            onboardingVoiceTool = verified.tool
            onboardingPreferredGesture = verified.gestureMode
            voiceKeyMode = verified.shortcut
            voiceTapModeEnabled = verified.gestureMode == .toggle
            if verified.tool.preferredInputSourceID == nil {
                bypassInputSourceSwitching = false
            }
        } else {
            onboardingVoiceTool = .unselected
            bypassInputSourceSwitching = false
            onboardingPreferredGesture = nil
        }
        finalizeTransientOnboardingRemotes()
        confirmedOnboardingCandidateProfileID = nil
        synchronizeOnboardingRemoteWithSelectedProfile()
        saveVerifiedVoiceMode(at: voiceInputModes.activeIndex)
        completedOnboardingDestination = .general
        onboardingPurpose = .initialSetup
        onboardingStep = .complete
        draftVoiceModeName = ""
        onboardingCompletedVersion = Self.currentOnboardingVersion
        recordFirstUseEvent(.skipped, step: skippedStep)
    }

    private func finalizeTransientOnboardingRemotes() {
        for profileID in unconfirmedTransientRemoteProfileIDs() {
            _ = removeRemoteProfile(profileID)
        }
    }

    func restartOnboarding() {
        cancelPendingVoiceModeChange?()
        onboardingVoiceTrigger = nil
        confirmedOnboardingCandidateProfileID = nil
        let voiceModeTarget = voiceInputModes.fullWizardSaveTarget
        preserveCompletedOnboarding(
            voiceModeIndex: voiceModeTarget.index,
            treatAsNewVoiceMode: true,
            replacesLastVoiceMode: voiceModeTarget.replacesLast,
            activatesSavedVoiceMode: true
        )
        draftVoiceModeName = ""
        onboardingPurpose = .initialSetup
        discardOnboardingVoiceTrial()
        verifiedVoiceToolBinding = nil
        defaults.removeObject(forKey: Keys.firstUseEvents)
        onboardingVoiceTool = .unselected
        bypassInputSourceSwitching = false
        onboardingControlSource = .unselected
        onboardingDevice = nil
        onboardingPreferredGesture = nil
        onboardingStep = .permissions
        onboardingCompletedVersion = 0
        firstUseStepStartedAt = nil
        firstUseStepStartedStep = nil
        defaults.removeObject(forKey: Keys.firstUseLastSignature)
    }

    static func discardInterruptedOnboardingTrial(in defaults: UserDefaults) {
        // A staged trigger is only used while resuming the explicit voice test.
        // The committed trigger is never overwritten by a trial.
        guard defaults.integer(forKey: Keys.onboardingCompletedVersion) < currentOnboardingVersion,
              defaults.string(forKey: Keys.onboardingStep) == OnboardingStep.voiceTest.rawValue else {
            defaults.removeObject(forKey: Keys.onboardingStagedVoiceBinding)
            return
        }
    }
}
