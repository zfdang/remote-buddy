import AppKit

@MainActor
final class VoiceToolLauncher {
    enum Outcome { case available, missing, failed }
    typealias Completion = @MainActor (Outcome) -> Void

    var running: (String) -> Bool = { bundleID in
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).contains { !$0.isTerminated }
    }
    var lookup: (String) -> URL? = { OnboardingInputSourceSwitcher.validApplicationURL(forBundleIdentifier: $0) }
    var launch: (URL, @escaping @MainActor @Sendable (Bool, Error?) -> Void) -> Void = { url, completion in
        OnboardingInputSourceSwitcher.openApplication(at: url, activates: false) { success, error in
            DispatchQueue.main.async { completion(success, error) }
        }
    }
    var log: (String) -> Void = { AppLogger.shared.write($0) }
    private var pending: [String: Completion] = [:]

    func prepare(_ tool: OnboardingVoiceTool, reason: String, completion: @escaping Completion) {
        let context = "reason=\(reason) tool=\(tool.rawValue) bundle=\(tool.applicationBundleIdentifier ?? "none")"
        guard OnboardingVoiceToolRuntimePolicy.requiresRunningApplication(for: tool),
              let bundle = tool.applicationBundleIdentifier else {
            log("VOICE TOOL check \(context) state=not_applicable")
            completion(.available)
            return
        }
        // Only the latest selection should receive feedback during a rapid A → B → A switch.
        if pending[bundle] != nil {
            pending[bundle] = completion
            log("VOICE TOOL check \(context) state=launching")
            return
        }
        if running(bundle) {
            log("VOICE TOOL check \(context) state=running")
            completion(.available)
            return
        }
        guard let url = lookup(bundle) else {
            log("VOICE TOOL check \(context) state=not_found")
            completion(.missing)
            return
        }
        pending[bundle] = completion
        let start = ProcessInfo.processInfo.systemUptime
        log("VOICE TOOL launch \(context) state=not_running activates=false result=requested")
        launch(url) { [weak self] success, error in
            guard let self else { return }
            let elapsed = Int((ProcessInfo.processInfo.systemUptime - start) * 1000)
            let detail = error.map { " error_domain=\(($0 as NSError).domain) error_code=\(($0 as NSError).code)" } ?? ""
            log("VOICE TOOL launch \(context) result=\(success ? "success" : "failed") elapsed_ms=\(elapsed)\(detail)")
            pending.removeValue(forKey: bundle)?(success ? .available : .failed)
        }
    }
}

extension BridgeAppModel {
    var voiceModeDiagnostic: String {
        let tool = settings.onboardingVoiceTool
        let index = settings.isOnboardingComplete && settings.voiceInputModes.active != nil
            ? String(settings.voiceInputModes.activeIndex) : "none"
        return "mode_index=\(index) tool=\(tool.rawValue) bundle=\(tool.applicationBundleIdentifier ?? "none")"
    }

    func prepareSelectedVoiceTool(reason: String, operationID: String? = nil) {
        guard started, !isTerminating, settings.isOnboardingComplete,
              let active = settings.voiceInputModes.active else { return }
        let tool = active.binding.tool
        voiceToolLauncher.prepare(tool, reason: reason) { [weak self] result in
            guard let self, started, !isTerminating, settings.isOnboardingComplete,
                  settings.voiceInputModes.active?.binding == active.binding else { return }
            switch result {
            case .available:
                if let operationID {
                    showVoiceModeStatus("voice_mode.switched", operationID: operationID)
                }
            case .missing:
                presentUnavailableVoiceToolPromptIfNeeded(for: tool, reason: .applicationUnavailable)
            case .failed:
                let localization = LocalizationStore(settings: settings)
                let title = LocalizedMessage("voice_mode.launch", arguments: [localization.text(tool.titleKey)])
                actionFeedbackCenter.record(ActionFeedbackEvent(
                    operationID: operationID ?? UUID().uuidString, actionID: "voice_tool_launch",
                    actionName: title.text(using: localization), result: .failure(.targetUnavailable),
                    elapsedMilliseconds: 0, presentsFailure: !settings.hideAllActionFeedback,
                    detailOverride: localization.text("voice_mode.launch_failed")
                ), strings: ActionFeedbackStrings(localization: localization))
            }
        }
    }
}
