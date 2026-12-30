import Foundation

extension BridgeAppModel {
    /// Per-attempt feedback is independent of the persistent voice shortcut status.
    /// Results expire so reopening settings never presents an old attempt as current.
    func recordApplicationIntegrationStatus(_ state: ApplicationIntegrationPreparationState) {
        applicationIntegrationStatusGeneration &+= 1
        applicationIntegrationStatusExpiry?.cancel()
        applicationIntegrationStatusExpiry = nil
        applicationIntegrationStatus = state
        guard state != .waiting else { return }
        let generation = applicationIntegrationStatusGeneration
        applicationIntegrationStatusExpiry = scheduleApplicationIntegrationStatus(15) { [weak self] in
            guard let self, self.applicationIntegrationStatusGeneration == generation else { return }
            self.clearApplicationIntegrationStatus()
        }
    }

    /// Only the actual key-post result can promote preparing feedback to triggered.
    func completeApplicationIntegrationVoiceTrigger(started: Bool) {
        guard let state = applicationIntegrationStatus else { return }
        switch state {
        case .voiceTriggered, .voiceTriggeredPreserved, .voiceTriggeredWithoutFocus, .cancelled: return
        default: break
        }
        if !started {
            recordApplicationIntegrationStatus(.cancelled(.actionFailed))
            return
        }
        switch state {
        case .ready: recordApplicationIntegrationStatus(.voiceTriggered)
        case .preserved: recordApplicationIntegrationStatus(.voiceTriggeredPreserved)
        case .unavailable, .focusTimedOut: recordApplicationIntegrationStatus(.voiceTriggeredWithoutFocus)
        default: break // Stop pulses and repeated callbacks do not start a new attempt.
        }
    }

    func recordApplicationFocusFailureFeedback(
        target: ApplicationIntegrationTarget,
        state: ApplicationIntegrationPreparationState,
        elapsedMilliseconds: Int
    ) {
        guard state == .unavailable || state == .focusTimedOut else { return }
        let localization = LocalizationStore(settings: settings)
        let appName: String
        let isCustomTarget: Bool
        switch target {
        case let .builtIn(integration):
            appName = integration.displayName(using: localization)
            isCustomTarget = false
        case let .custom(bundleIdentifier, displayName, _):
            appName = ApplicationIntegration.matching(bundleIdentifier)?.displayName(using: localization) ?? displayName
            isCustomTarget = true
        }

        let isTimeout = state == .focusTimedOut
        let detailKey = isTimeout
            ? "action_feedback.app_focus.timed_out.detail"
            : (isCustomTarget
                ? "action_feedback.app_focus.unavailable_custom.detail"
                : "action_feedback.app_focus.unavailable.detail")
        let contextKey = isTimeout
            ? "action_feedback.app_focus.timed_out.context"
            : "action_feedback.app_focus.unavailable.context"
        let detail = LocalizedMessage(detailKey, arguments: [appName]).text(using: localization)

        actionFeedbackCenter.record(
            ActionFeedbackEvent(
                operationID: UUID().uuidString,
                actionID: "app_focus",
                actionName: localization.text("action_feedback.app_focus.title"),
                result: isTimeout ? .timedOut : .failure(.executionFailed),
                elapsedMilliseconds: elapsedMilliseconds,
                presentsSuccess: false,
                presentsFailure: !settings.hideAllActionFeedback,
                actionOverride: isTimeout ? nil : .openApplicationIntegrations,
                contextOverride: localization.text(contextKey),
                detailOverride: detail,
                failureMergeKey: target.bundleIdentifier + (isCustomTarget ? ":custom" : ":builtIn")
            ),
            strings: ActionFeedbackStrings(localization: localization)
        )
    }

    func clearApplicationIntegrationStatus() {
        applicationIntegrationStatusGeneration &+= 1
        applicationIntegrationStatusExpiry?.cancel()
        applicationIntegrationStatusExpiry = nil
        applicationIntegrationStatus = nil
    }
}
