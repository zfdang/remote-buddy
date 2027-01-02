import AppKit
import AVFoundation
import Combine
import CoreAudio
import CoreBluetooth
import Foundation

extension BridgeAppModel {
    func performExternalConfiguredAction(
        _ configured: ConfiguredButtonAction,
        presetApplicationURL: @escaping (String) -> URL? = KeyboardInjector.defaultPresetApplicationURL,
        presetApplicationOpener: @escaping KeyboardInjector.ApplicationOpener = {
            KeyboardInjector.openApplication(at: $0, application: $1, completion: $2)
        },
        customApplicationURL: @escaping (CustomApplicationProfile) -> URL? = {
            KeyboardInjector.resolveCustomApplicationURL($0)
        },
        customApplicationOpener: @escaping KeyboardInjector.CustomApplicationOpener = {
            KeyboardInjector.openCustomApplication(at: $0, application: $1, completion: $2)
        },
        accessibilityTrusted: @escaping () -> Bool = { KeyboardInjector.isAccessibilityTrusted },
        secureInputEnabled: @escaping () -> Bool = SecureInputMonitor.isEnabled,
        sender: ((
            ConfiguredButtonAction,
            CustomApplicationProfile?
        ) -> Bool)? = nil,
        directPhraseInserter: ((
            String,
            @escaping @MainActor @Sendable (String) -> Void
        ) -> Bool)? = nil,
        keyStatePoster: @escaping KeyboardInjector.KeyStatePoster = KeyboardInjector.postKeyState,
        sequenceDelayScheduler: @escaping KeyboardInjector.SequenceDelayScheduler = { delay, work in
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        },
        sequenceGate: ApplicationFocusRequestGate? = nil,
        sequenceOwnerID: UUID? = nil
    ) -> Bool {
        let operationID = UUID().uuidString
        let startedAt = DispatchTime.now().uptimeNanoseconds
        let applicationProfile = settings.customApplicationProfile(
            id: configured.applicationProfileID
        )
        let localization = LocalizationStore(settings: settings)
        let actionName = configured.feedbackDisplayName(
            using: localization,
            customApplicationName: applicationProfile?.displayName
        )
        let feedbackStrings = ActionFeedbackStrings(localization: localization)
        let retryHandler: @MainActor @Sendable () -> Void = { [weak self] in
            _ = self?.performExternalConfiguredAction(
                configured,
                presetApplicationURL: presetApplicationURL,
                presetApplicationOpener: presetApplicationOpener,
                customApplicationURL: customApplicationURL,
                customApplicationOpener: customApplicationOpener,
                accessibilityTrusted: accessibilityTrusted,
                secureInputEnabled: secureInputEnabled,
                sender: sender,
                directPhraseInserter: directPhraseInserter,
                keyStatePoster: keyStatePoster,
                sequenceDelayScheduler: sequenceDelayScheduler,
                sequenceGate: sequenceGate,
                sequenceOwnerID: sequenceOwnerID
            )
        }
        let canOpenApp = configured.action.presetApplication != nil
            || configured.action == .openCustomApplication
        let failureHandlers: @MainActor @Sendable () -> ActionFeedbackActionHandlers = {
            var handlers = ActionFeedbackActionHandlers(retry: retryHandler)
            if canOpenApp {
                handlers.openApplication = retryHandler
            }
            return handlers
        }
        let isAsyncAppLaunch = sender == nil && canOpenApp
        let isAsyncTextSnippet = sender == nil && configured.action == .textSnippet
        let isAsyncShortcutSequence = sender == nil
            && configured.action == .customShortcutSequence
            && configured.effectiveSecondaryShortcutDelayMs > 0
        let isAsyncFeedback = isAsyncAppLaunch || isAsyncTextSnippet || isAsyncShortcutSequence
        let feedbackGate = ActionFeedbackCompletionGate()
        let presentsSuccess = !settings.hideAllActionFeedback
            && !settings.hideSuccessActionFeedback
            && configured.showsActionSuccessFeedback
        let presentsFailure = !settings.hideAllActionFeedback
        let record: @MainActor @Sendable (
            ActionFeedbackResult,
            ActionFeedbackActionHandlers?,
            String?
        ) -> Void = {
            [weak self] result, extraHandlers, detailOverride in
            guard let self, feedbackGate.take() else { return }
            let now = DispatchTime.now().uptimeNanoseconds
            let elapsedMs = Int((now >= startedAt ? now - startedAt : 0) / 1_000_000)
            let handlers = extraHandlers ?? ActionFeedbackActionHandlers(retry: retryHandler)
            let event = ActionFeedbackEvent(
                operationID: operationID,
                actionID: configured.action.rawValue,
                actionName: actionName,
                result: result,
                elapsedMilliseconds: elapsedMs,
                presentsSuccess: presentsSuccess,
                presentsFailure: presentsFailure,
                detailOverride: detailOverride
            )
            self.actionFeedbackCenter.record(event, strings: feedbackStrings, handlers: handlers)
        }

        guard !audio.suspensionState.isSuspended else {
            record(.failure(.notStarted), nil, nil)
            return false
        }
        if configured.action == .selectVoiceMode {
            guard settings.isOnboardingComplete, let index = configured.voiceModeIndex,
                  settings.voiceInputModes.entries.indices.contains(index) else {
                record(.failure(.configurationUnavailable), nil, localization.text("voice_mode.missing"))
                return false
            }
            switchVoiceInputMode(to: index, operationID: operationID)
            return true
        }
        if configured.action == .cycleVoiceInputMode {
            let modes = settings.voiceInputModes
            guard settings.isOnboardingComplete, modes.entries.count > 1 else {
                record(.failure(.configurationUnavailable), nil, localization.text("voice_mode.need_more"))
                return false
            }
            let current = pendingVoiceModeChange?.index ?? modes.activeIndex
            switchVoiceInputMode(to: (current + 1) % modes.entries.count, operationID: operationID)
            return true
        }
        if let presetApp = configured.action.presetApplication, sender == nil {
            guard KeyboardInjector.resolvePresetApplicationURL(
                presetApp,
                applicationURL: presetApplicationURL
            ) != nil else {
                record(.failure(.targetMissing), nil, nil)
                return false
            }
        }
        if configured.action == .openCustomApplication {
            guard let profile = applicationProfile,
                customApplicationURL(profile) != nil
            else {
                record(.failure(.targetMissing), nil, nil)
                return false
            }
        }
        if configured.action == .openURL {
            guard CustomActionURLPolicy.validatedURL(from: configured.urlString) != nil else {
                record(.failure(.configurationUnavailable), nil, nil)
                return false
            }
        }
        if configured.action == .textSnippet {
            guard DirectPhrasePolicy.validatedText(from: configured.phraseText) != nil else {
                record(.failure(.configurationUnavailable), nil, nil)
                return false
            }
        }
        if configured.action == .customShortcut || configured.action == .customShortcutSequence,
           configured.shortcut == nil {
            record(.failure(.configurationUnavailable), nil, nil)
            return false
        }
        if configured.action == .customShortcutSequence, configured.secondaryShortcut == nil {
            record(.failure(.configurationUnavailable), nil, nil)
            return false
        }
        if configured.action.requiresNonSecureInput, secureInputEnabled() {
            record(.failure(.shortcutNotDelivered), nil, nil)
            return false
        }
        if configured.action.requiresAccessibilityForAction, !accessibilityTrusted() {
            record(.failure(.permissionDenied), nil, nil)
            return false
        }
        // Every configured `.appSwitcher` action (physical buttons, shortcut wheel,
        // in-app triggers) shares the same held HID switcher session instead of a
        // one-shot Command+Tab shortcut.
        if sender == nil, configured.action == .appSwitcher {
            let submitted = appSwitcherCoordinator.trigger(
                source: "configured_action",
                owner: sequenceOwnerID
            )
            record(submitted ? .success : .failure(.executionFailed), nil, nil)
            return submitted
        }

        func dispatchCompletion(
            _ body: @escaping @MainActor @Sendable (Bool) -> Void
        ) -> @Sendable (Bool) -> Void {
            { succeeded in
                if Thread.isMainThread {
                    MainActor.assumeIsolated { body(succeeded) }
                } else {
                    DispatchQueue.main.async { body(succeeded) }
                }
            }
        }
        let launchCompletion = dispatchCompletion { succeeded in
            if isAsyncAppLaunch {
                record(
                    succeeded ? .success : .failure(.executionFailed),
                    succeeded ? nil : failureHandlers(),
                    nil
                )
            }
        }
        let sequenceCompletion: @Sendable (KeyboardInjector.ShortcutSequenceOutcome) -> Void = { outcome in
            let handle: @MainActor @Sendable () -> Void = {
                guard isAsyncShortcutSequence else { return }
                switch outcome {
                case .succeeded:
                    record(.success, nil, nil)
                case .blockedBySecureInput:
                    record(.failure(.shortcutNotDelivered), failureHandlers(), nil)
                case .permissionDenied:
                    record(.failure(.permissionDenied), failureHandlers(), nil)
                case .superseded:
                    record(.cancelled, nil, nil)
                case .failed:
                    record(.failure(.executionFailed), failureHandlers(), nil)
                }
            }
            if Thread.isMainThread {
                MainActor.assumeIsolated { handle() }
            } else {
                DispatchQueue.main.async { handle() }
            }
        }
        let handled: Bool
        if let sender {
            handled = sender(configured, applicationProfile)
        } else if configured.action == .textSnippet,
                  let phraseText = DirectPhrasePolicy.validatedText(from: configured.phraseText) {
            let phraseCompletion: @MainActor @Sendable (String) -> Void = { key in
                switch key {
                case "common_phrases.inserted", "common_phrases.paste_submitted":
                    record(.success, nil, nil)
                case "common_phrases.error.cancelled":
                    record(.cancelled, nil, nil)
                case "common_phrases.error.accessibility_required":
                    record(.failure(.permissionDenied), nil, nil)
                case "common_phrases.error.target_changed":
                    record(.failure(.targetUnavailable), nil, localization.text(key))
                default:
                    record(.failure(.executionFailed), nil, localization.text(key))
                }
            }
            handled = directPhraseInserter?(phraseText, phraseCompletion)
                ?? self.commonPhrases.insertDirectText(phraseText, completion: phraseCompletion)
            if !handled {
                record(
                    .failure(.targetUnavailable),
                    nil,
                    localization.text("common_phrases.error.target_changed")
                )
                return false
            }
        } else {
            handled = KeyboardInjector.send(
                configured.action,
                shortcut: configured.shortcut,
                secondaryShortcut: configured.secondaryShortcut,
                secondaryShortcutDelayMs: configured.effectiveSecondaryShortcutDelayMs,
                shortcutDeliveryMode: configured.effectiveShortcutDeliveryMode,
                applicationProfile: applicationProfile,
                applicationURL: presetApplicationURL,
                applicationOpener: presetApplicationOpener,
                applicationOpenCompletion: launchCompletion,
                customApplicationURL: customApplicationURL,
                customApplicationOpener: customApplicationOpener,
                urlString: configured.urlString,
                urlOpener: actionURLOpener,
                accessibilityTrusted: accessibilityTrusted,
                secureInputEnabled: secureInputEnabled,
                keyStatePoster: keyStatePoster,
                sequenceCompletion: sequenceCompletion,
                sequenceDelayScheduler: sequenceDelayScheduler,
                sequenceGate: sequenceGate,
                sequenceOwnerID: sequenceOwnerID
            )
        }
        if !handled {
            record(.failure(.executionFailed), failureHandlers(), nil)
        } else if !isAsyncFeedback {
            record(.success, nil, nil)
        }
        return handled
    }

    func handleVoiceInputDestinationState(_ state: VoiceInputDestinationState) {
        let usesTapMode = voiceTapSession.activeTarget?.usesTapMode
            ?? voiceSession.activeVoiceTarget?.usesTapMode
            ?? settings.effectiveVoiceTapModeEnabled
        guard usesTapMode else { return }
        switch state {
        case .ready:
            voiceShortcutStatus = LocalizedMessage("voice_button.status.input_ready")
        case .cancelled:
            voiceShortcutStatus = LocalizedMessage("voice_button.status.input_unavailable")
        }
    }

    static func commonPhraseHIDSource(_ profileID: UUID?) -> String {
        "hid:\(profileID?.uuidString ?? "unassigned")"
    }

    static func commonPhraseProfileID(fromSource source: String) -> UUID? {
        guard source.hasPrefix("hid:") else { return nil }
        return UUID(uuidString: String(source.dropFirst(4)))
    }

    /// A remote's voice key can only close its own phrase panel.
    static func commonPhraseVoiceKeySource(profile: RemoteDeviceProfile?) -> String? {
        guard let profile else { return nil }
        return commonPhraseHIDSource(profile.id)
    }

    static func commonPhraseModel(forSource source: String, settings: AppSettings) -> RemoteModel? {
        commonPhraseProfileID(fromSource: source)
            .flatMap { id in settings.remoteDeviceProfiles.first { $0.id == id }?.model }
            ?? settings.selectedRemoteProfile?.model
    }

    func cancelPendingCommonPhraseButtonActions() {
        hidMonitors.values.forEach { $0.cancelPendingButtonActions() }
        btleLogMonitors.values.forEach { $0.cancelPendingButtonActions() }
        vendorGATTMonitors.values.forEach { $0.cancelPendingButtonActions() }
        discoveryHIDMonitor?.cancelPendingButtonActions()
    }

    @discardableResult
    func performInternalAction(
        _ action: ButtonAction,
        source: String = "host_action",
        ownerID: UUID? = nil
    ) -> Bool {
        guard action.isAppInternal, !audio.suspensionState.isSuspended, Thread.isMainThread else {
            return false
        }
        return MainActor.assumeIsolated {
            switch action {
            case .openShortcutWheel:
                let localization = LocalizationStore(settings: settings)
                guard let id = Self.commonPhraseProfileID(fromSource: source),
                      let profile = settings.remoteDeviceProfiles.first(where: { $0.id == id }) else { return false }
                let actions = profile.wheelActions
                let labels = settings.wheelLabels(for: actions, using: localization)
                return commonPhrases.openWheel(source: source, model: profile.model,
                                               localization: localization, labels: labels) { [weak self] button in
                    guard let self, let configured = actions[button], ShortcutWheel.allows(configured.action),
                          configured.action != .disabled else { return }
                    if configured.action.isAppInternal {
                        self.performInternalAction(configured.action, source: source, ownerID: ownerID)
                    } else {
                        _ = self.performExternalConfiguredAction(
                            configured,
                            accessibilityTrusted: { [weak self] in
                                self?.currentPermissionSnapshot().accessibilityGranted ?? false
                            },
                            sequenceOwnerID: ownerID
                        )
                    }
                }
            case .openCommonPhrases:
                return commonPhrases.open(
                    source: source,
                    model: Self.commonPhraseModel(forSource: source, settings: settings),
                    localization: LocalizationStore(settings: settings))
            default:
                return false
            }
        }
    }
}
