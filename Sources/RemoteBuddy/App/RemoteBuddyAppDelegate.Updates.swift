import AppKit
import Combine
import Foundation
import Sparkle

extension RemoteBuddyAppDelegate {
    enum UpdateCheckPurpose {
        case information
        case userInitiated
        case confirmedInstall

        var usesInformationTimeout: Bool {
            if case .information = self { return true }
            return false
        }

        var showsCheckingState: Bool {
            switch self {
            case .information, .userInitiated:
                return true
            case .confirmedInstall:
                return false
            }
        }

        var triggersInteractiveCheck: Bool {
            switch self {
            case .information:
                return false
            case .userInitiated, .confirmedInstall:
                return true
            }
        }
    }

    func observeUpdatePreferences() {
        model.settings.$receiveUpdateNotifications
            .removeDuplicates()
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] isEnabled in
                guard let self else { return }
                updateCheckTask?.cancel()
                updateInformation.reset()
                let policy = UpdateCheckPolicy(receiveUpdateNotifications: isEnabled)
                if updaterStarted {
                    updater.automaticallyChecksForUpdates =
                        policy.enablesSparkleAutomaticChecks
                }
                if policy.checksForUpdateInformationOnAboutAppear {
                    refreshUpdateInformation()
                }
            }
            .store(in: &subscriptions)
    }

    func configureUpdater() {
        startUpdaterIfNeeded()
    }

    @discardableResult
    func startUpdaterIfNeeded() -> Bool {
        if updaterStarted { return true }
        guard updateFeedSelection.validatedStableFeedURL != nil else {
            updateInformation.setUnavailable()
            return false
        }
        updater.automaticallyChecksForUpdates =
            UpdateCheckPolicy(
                receiveUpdateNotifications: model.settings.receiveUpdateNotifications
            ).enablesSparkleAutomaticChecks
        do { try updater.start() }
        catch {
            updateInformation.setUnavailable()
            AppLogger.shared.write("UPDATE START failed " + AppLogger.errorFields(error))
            return false
        }
        updaterStarted = true
        return true
    }

    func feedURLString(for updater: SPUUpdater) -> String? {
        updateFeedSelection.feedURLString
    }

    func installAvailableUpdate(_ update: AvailableUpdateInformation) {
        if updater.sessionInProgress {
            updateUserDriver.showUpdateInFocus()
            return
        }
        packageFallbackCoordinator.resetForManualCheck()
        performUpdateCheck(.confirmedInstall, confirmedUpdate: update)
    }

    func refreshUpdateInformation() {
        performUpdateCheck(.information)
    }

    func performUpdateCheck(
        _ purpose: UpdateCheckPurpose,
        confirmedUpdate: AvailableUpdateInformation? = nil
    ) {
        if updater.sessionInProgress {
            if purpose.triggersInteractiveCheck { updateUserDriver.showUpdateInFocus() }
            return
        }
        updateCheckTask?.cancel()
        updateCheckTask = Task { [weak self] in
            guard let self else { return }
            if updater.sessionInProgress {
                if purpose.triggersInteractiveCheck { updateUserDriver.showUpdateInFocus() }
                return
            }
            if purpose.showsCheckingState {
                updateInformation.beginChecking(timeoutEnabled: purpose.usesInformationTimeout)
            }
            guard updateFeedSelection.feedURLString != nil else {
                updateInformation.setUnavailable()
                AppLogger.shared.write(
                    "UPDATE CHECK resolved=false source=cloudflare_channel user_alert=false"
                )
                return
            }
            AppLogger.shared.write(
                "UPDATE CHECK resolved=true selected_channel=stable source=cloudflare_channel"
            )
            guard startUpdaterIfNeeded() else { return }
            if updater.sessionInProgress {
                if purpose.triggersInteractiveCheck { updateUserDriver.showUpdateInFocus() }
                return
            }
            switch purpose {
            case .information:
                updater.checkForUpdateInformation()
            case .userInitiated:
                updater.checkForUpdates()
            case .confirmedInstall:
                if let confirmedUpdate {
                    updateUserDriver.prepareForConfirmedInstall(confirmedUpdate)
                }
                updater.checkForUpdates()
            }
        }
    }

    enum NoUpdateFoundOutcome: Equatable {
        case upToDate
        case unavailable(reason: String)
    }

    static func classifyNoUpdateFoundError(_ error: Error) -> NoUpdateFoundOutcome {
        let nsError = error as NSError
        if let rawReason = (nsError.userInfo[SPUNoUpdateFoundReasonKey] as? NSNumber)?.int32Value,
           let reason = SPUNoUpdateFoundReason(rawValue: rawReason)
        {
            switch reason {
            case .onLatestVersion, .onNewerThanLatestVersion:
                return .upToDate
            case .systemIsTooOld:
                return .unavailable(reason: "system_is_too_old")
            case .systemIsTooNew:
                return .unavailable(reason: "system_is_too_new")
            case .hardwareDoesNotSupportARM64:
                return .unavailable(reason: "hardware_does_not_support_arm64")
            case .unknown:
                return .unavailable(reason: "unknown")
            @unknown default:
                return .unavailable(reason: "reason_\(rawReason)")
            }
        }
        if nsError.domain == SUSparkleErrorDomain,
           nsError.code == Int(SUError.noUpdateError.rawValue)
        {
            return .upToDate
        }
        return .unavailable(reason: "error_code_\(nsError.code)")
    }

    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        updateInformation.setAvailable(
            displayVersion: item.displayVersionString,
            buildVersion: item.versionString,
            fallbackDescription: item.itemDescription
        )
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater) {
        updateInformation.setUpToDate()
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: Error) {
        switch Self.classifyNoUpdateFoundError(error) {
        case .upToDate:
            updateInformation.setUpToDate()
        case let .unavailable(reason):
            updateInformation.setUnavailable()
            AppLogger.shared.write(
                "UPDATE CHECK no_update_unavailable reason=\(AppLogger.stableToken(reason)) " +
                    AppLogger.errorFields(error)
            )
        }
    }

    func updater(_ updater: SPUUpdater, willDownloadUpdate item: SUAppcastItem, with request: NSMutableURLRequest) {
        if let fallbackURL = packageFallbackCoordinator.downloadURLOverride(
            forVersion: item.versionString,
            fileURL: item.fileURL
        ) {
            request.url = fallbackURL
        }
    }

    func updater(_ updater: SPUUpdater, didDownloadUpdate item: SUAppcastItem) {
        packageFallbackCoordinator.recordDownloadSucceeded(forVersion: item.versionString)
        updateUserDriver.clearFallbackState()
    }

    func updater(_ updater: SPUUpdater, failedToDownloadUpdate item: SUAppcastItem, error: Error) {
        if case .retryWithFallback = packageFallbackCoordinator.recordDownloadFailure(
            forVersion: item.versionString,
            fileURL: item.fileURL,
            error: error
        ) {
            updateUserDriver.prepareForFallbackDownload(autoConfirmVersion: item.versionString)
        } else {
            updateUserDriver.clearFallbackState()
        }
    }

    func userDidCancelDownload(_ updater: SPUUpdater) {
        packageFallbackCoordinator.cancelFallback()
        updateUserDriver.clearFallbackState()
    }

    func updater(
        _ updater: SPUUpdater,
        didFinishUpdateCycleFor updateCheck: SPUUpdateCheck,
        error: Error?
    ) {
        if error != nil, packageFallbackCoordinator.consumePendingRetry() {
            DispatchQueue.main.async { [weak self] in
                self?.performUpdateCheck(.confirmedInstall)
            }
            return
        }
        if error != nil {
            updateUserDriver.clearFallbackState()
        }
        if error != nil, updateInformation.state == .checking {
            updateInformation.setUnavailable()
        }
    }
}
