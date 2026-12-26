import AppKit
import Foundation
import Sparkle
import Testing
@testable import RemoteBuddy

@Suite("Localized update dialogs")
@MainActor
struct UpdateDialogTests {
    private func localization() -> LocalizationStore {
        LocalizationStore(settings: AppSettings(defaults: EphemeralUserDefaults()), resourceBundle: RemoteBuddyResourceBundle.mainOrDevelopment)
    }

    private func makeOffscreenWindowDriver(
        activateApplication: @escaping @MainActor () -> Void = {}
    ) -> LocalizedUpdateUserDriver {
        LocalizedUpdateUserDriver(
            localization: localization(),
            activateApplication: activateApplication,
            presentWindow: { window in
                window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
                window.orderBack(nil)
            }
        )
    }

    @Test func checkingFollowsChosenLanguageAndCancellationIsDeliveredOnce() throws {
        let language = localization()
        language.select(.english)
        let driver = LocalizedUpdateUserDriver(localization: language,
            currentVersion: .init(version: "v26-10-12.070", commitCount: "70"), presentsWindows: false)
        var cancellations = 0
        driver.showUserInitiatedUpdateCheck { cancellations += 1 }
        #expect(driver.title == "Checking for updates…")
        #expect(driver.versionRows == [.init(label: "Installed version", version: "v26-10-12.070")])
        language.select(.simplifiedChinese)
        #expect(driver.title == "正在检查更新…")
        #expect(driver.versionRows == [.init(label: "当前版本", version: "v26-10-12.070")])
        #expect(driver.actionTitles == ["取消"])
        driver.performAction(at: 0)
        driver.performAction(at: 0)
        #expect(cancellations == 1)
    }

    @Test func foundVersionsStaySeparateAndInstallChoiceIsExplicit() throws {
        let language = localization()
        language.select(.english)
        let driver = LocalizedUpdateUserDriver(localization: language,
            currentVersion: .init(version: "v26-10-12.070", commitCount: "70"), presentsWindows: false)
        var choices: [SPUUserUpdateChoice] = []
        driver.showAvailableUpdate(.init(version: "v26-10-12.073", commitCount: "73")) { choices.append($0) }
        #expect(driver.versionRows.map(\.version) == ["v26-10-12.070", "v26-10-12.073"])
        #expect(choices.isEmpty)
        language.select(.simplifiedChinese)
        #expect(driver.versionRows.map(\.label) == ["当前版本", "更新版本"])
        #expect(driver.actionTitles == ["稍后提醒", "跳过此版本", "安装并重启"])
        driver.performAction(at: 2)
        driver.performAction(at: 2)
        #expect(choices == [.install])
    }

    @Test func errorAcknowledgementUsesAppLanguageAndDoesNotExposeSystemMessage() throws {
        let language = localization()
        language.select(.simplifiedChinese)
        let driver = LocalizedUpdateUserDriver(localization: language, presentsWindows: false)
        var acknowledgements = 0
        let error = NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet,
                            userInfo: [NSLocalizedDescriptionKey: "Untranslated system message"])
        driver.showUpdaterError(error) { acknowledgements += 1 }
        #expect(driver.title == "更新未能完成")
        #expect(driver.diagnostic?.contains("-1009") == true)
        #expect(driver.actionTitles == ["关闭"])
        #expect(!driver.detail.contains("Untranslated system message"))
        driver.performAction(at: 0)
        driver.performAction(at: 0)
        #expect(acknowledgements == 1)
    }

    @Test(arguments: [true, false])
    func installationHandoffKeepsTheSameVisibleWindow(initialConsent: Bool) throws {
        _ = NSApplication.shared
        var activations = 0
        let driver = makeOffscreenWindowDriver(activateApplication: { activations += 1 })
        defer { driver.dismissUpdateInstallation() }
        var choices: [SPUUserUpdateChoice] = []
        driver.showAvailableUpdate(.init(version: "v26-10-15.215", commitCount: "215")) { choices.append($0) }
        let panel = try #require(driver.window)
        if initialConsent {
            driver.performAction(at: 2)
            #expect(driver.window === panel)
            #expect(panel.isVisible)
        }
        driver.showDownloadInitiated {}
        let downloadActivations = activations
        driver.showDownloadDidStartExtractingUpdate()
        #expect(driver.window === panel)
        #expect(panel.isVisible)
        #expect(activations == downloadActivations)
        driver.showExtractionReceivedProgress(1)
        driver.showReady(toInstallAndRelaunch: { choices.append($0) })
        if !initialConsent { driver.performAction(at: 2) }
        let installationActivations = activations
        #expect(driver.window === panel)
        #expect(panel.isVisible)
        #expect(driver.actionTitles.isEmpty)
        #expect(driver.displayedProgress == -1)
        #expect(choices == (initialConsent ? [.install, .install] : [.install]))
        driver.showInstallingUpdate(withApplicationTerminated: false) {}
        driver.showInstallingUpdate(withApplicationTerminated: true) {}
        #expect(driver.window === panel)
        #expect(panel.isVisible)
        #expect(activations == installationActivations)
        var acknowledged = false
        driver.showUpdateInstalledAndRelaunched(true) { acknowledged = true }
        #expect(acknowledged)
        #expect(!panel.isVisible)
        #expect(driver.window == nil)
    }

    @Test func hiddenProgressDoesNotReappearDuringAutomaticInstallation() throws {
        _ = NSApplication.shared
        var activations = 0
        let driver = makeOffscreenWindowDriver(activateApplication: { activations += 1 })
        defer { driver.dismissUpdateInstallation() }
        driver.showAvailableUpdate(.init(version: "v26-10-15.215", commitCount: "215")) { _ in }
        driver.performAction(at: 2)
        driver.showDownloadInitiated {}
        driver.showDownloadDidStartExtractingUpdate()
        let panel = try #require(driver.window)
        driver.closeWindow()
        let previousActivations = activations
        driver.showReady(toInstallAndRelaunch: { _ in })
        driver.showInstallingUpdate(withApplicationTerminated: false) {}
        #expect(driver.window === panel)
        #expect(!panel.isVisible)
        #expect(activations == previousActivations)
        driver.showUpdateInFocus()
        #expect(panel.isVisible)
        #expect(!driver.actionTitles.isEmpty)
    }

    @Test func confirmedUpgradeContinuesAfterPreparationWithoutAnotherConfirmation() throws {
        let language = localization()
        language.select(.english)
        let driver = LocalizedUpdateUserDriver(localization: language, presentsWindows: false)
        var choices: [SPUUserUpdateChoice] = []
        driver.showAvailableUpdate(.init(version: "v26-10-15.215", commitCount: "215")) { choices.append($0) }
        #expect(driver.actionTitles.last == "Install and Restart")
        #expect(driver.detail.contains("administrator authorization"))
        driver.performAction(at: 2)
        driver.performAction(at: 2)
        #expect(choices == [.install])
        driver.showDownloadInitiated {}
        driver.showDownloadDidReceiveExpectedContentLength(100)
        driver.showDownloadDidReceiveData(ofLength: 100)
        driver.showDownloadDidStartExtractingUpdate()
        driver.showExtractionReceivedProgress(1)
        driver.showReady(toInstallAndRelaunch: { choices.append($0) })
        #expect(choices == [.install, .install])
        #expect(driver.actionTitles.isEmpty)
        // The initial consent is consumed; a resumed update asks again.
        driver.showReady(toInstallAndRelaunch: { choices.append($0) })
        #expect(choices.count == 2)
        #expect(driver.actionTitles.last == "Install and Restart")
    }

    @Test(arguments: ["cancel", "dismiss", "error", "newCheck", "newCandidate"])
    func interruptedUpgradeDoesNotReuseRestartConsent(interruption: String) throws {
        let driver = LocalizedUpdateUserDriver(localization: localization(), presentsWindows: false)
        let next = UpdateDialogVersion(version: "v26-10-15.215", commitCount: "215")
        driver.showAvailableUpdate(next) { _ in }
        driver.performAction(at: 2)
        driver.showDownloadInitiated {}
        switch interruption {
        case "cancel": driver.closeWindow()
        case "dismiss": driver.dismissUpdateInstallation()
        case "error": driver.showUpdaterError(NSError(domain: NSURLErrorDomain, code: -1009)) {}
        case "newCheck": driver.showUserInitiatedUpdateCheck {}
        default: driver.showAvailableUpdate(next) { _ in }
        }
        var installs = 0
        driver.showReady(toInstallAndRelaunch: { _ in installs += 1 })
        #expect(installs == 0)
        #expect(driver.actionTitles.count == 3)
    }

    @Test func readyUpdateCanBeDeferredWithoutSkippingIt() throws {
        let language = localization()
        language.select(.english)
        let driver = LocalizedUpdateUserDriver(localization: language, presentsWindows: false)
        var choices: [SPUUserUpdateChoice] = []
        driver.showReady(toInstallAndRelaunch: { choices.append($0) })
        #expect(driver.actionTitles == ["Cancel Install", "Install Later", "Install and Restart"])
        driver.performAction(at: 1)
        driver.performAction(at: 1)
        #expect(choices == [.dismiss])
    }

    @Test func progressUpdatesReuseTheExistingIndicator() throws {
        let language = localization()
        let driver = LocalizedUpdateUserDriver(localization: language, presentsWindows: false)
        driver.showDownloadInitiated {}
        let content = driver.makeContentView()
        let indicator = try #require(content.progressIndicator)
        content.updateProgress(0.5, text: "50%")
        #expect(content.progressIndicator === indicator)
        #expect(!indicator.isIndeterminate)
        #expect(indicator.doubleValue == 0.5)
        content.updateProgress(1, text: "100%")
        #expect(content.progressIndicator === indicator)
        #expect(indicator.doubleValue == 1)
    }

    @Test func progressHandlesUnknownLengthsAndDismissalDoesNotCancelCompletedDownload() throws {
        let language = localization()
        let driver = LocalizedUpdateUserDriver(localization: language, presentsWindows: false)
        var cancellations = 0
        driver.showDownloadInitiated { cancellations += 1 }
        #expect(driver.displayedProgress == -1)
        driver.showDownloadDidReceiveExpectedContentLength(100)
        driver.showDownloadDidReceiveData(ofLength: 200)
        #expect(driver.displayedProgress == 1)
        driver.showDownloadDidStartExtractingUpdate()
        #expect(driver.actionTitles.isEmpty)
        driver.dismissUpdateInstallation()
        #expect(cancellations == 0)
    }

    @Test func latestVersionClaimRequiresAnExactInstalledVersionMatch() throws {
        let language = localization()
        language.select(.simplifiedChinese)
        let current = UpdateDialogVersion(version: "v26-10-13.111", commitCount: "111")
        let driver = LocalizedUpdateUserDriver(localization: language, currentVersion: current, presentsWindows: false)
        driver.showNoUpdate(latestVersion: nil, acknowledgement: {})
        #expect(driver.title == "暂无可安装的更新")
        driver.showNoUpdate(latestVersion: .init(version: "v26-10-14.112", commitCount: "112"), acknowledgement: {})
        #expect(driver.title == "暂无可安装的更新")
        #expect(driver.versionRows.count == 2)
        driver.showNoUpdate(latestVersion: current, acknowledgement: {})
        #expect(driver.title == "已是最新版本")
        #expect(driver.versionRows.count == 1)
        #expect(driver.actionTitles == ["关闭"])
    }

    @Test func installedUpdateAcknowledgesWithoutACompletionDialog() throws {
        let language = localization()
        language.select(.simplifiedChinese)
        let driver = LocalizedUpdateUserDriver(localization: language, presentsWindows: false)
        var acknowledgements = 0
        driver.showUpdateInstalledAndRelaunched(true) { acknowledgements += 1 }
        #expect(acknowledgements == 1)
        #expect(driver.actionTitles.isEmpty)
        #expect(driver.window == nil)
        driver.performAction(at: 0)
        driver.performAction(at: 0)
        #expect(acknowledgements == 1)
    }

    @Test func windowCloseDefersUpdatesAndAcknowledgesOnlyOnce() throws {
        let driver = LocalizedUpdateUserDriver(localization: localization(), presentsWindows: false)
        var choices: [SPUUserUpdateChoice] = []
        driver.showAvailableUpdate(.init(version: "v26-10-14.112", commitCount: "112")) { choices.append($0) }
        driver.closeWindow()
        driver.closeWindow()
        #expect(choices == [.dismiss])
        driver.showReady(toInstallAndRelaunch: { choices.append($0) })
        driver.closeWindow()
        driver.closeWindow()
        #expect(choices == [.dismiss, .dismiss])
        var acknowledgements = 0
        driver.showNoUpdate(latestVersion: nil) { acknowledgements += 1 }
        driver.closeWindow()
        driver.closeWindow()
        driver.showUpdaterError(NSError(domain: NSURLErrorDomain, code: -1009)) { acknowledgements += 1 }
        driver.closeWindow()
        driver.showUpdateInstalledAndRelaunched(true) { acknowledgements += 1 }
        driver.closeWindow()
        driver.closeWindow()
        #expect(acknowledgements == 3)
        var permission: SUUpdatePermissionResponse?
        driver.show(SPUUpdatePermissionRequest()) { permission = $0 }
        driver.closeWindow()
        #expect(permission?.automaticUpdateChecks == false)
        #expect(permission?.sendSystemProfile == false)
    }

    @Test func nativeCloseButtonCancelsDownloadAndHidesNoncancellableWork() throws {
        _ = NSApplication.shared
        let driver = makeOffscreenWindowDriver()
        defer { driver.dismissUpdateInstallation() }
        var cancellations = 0
        driver.showUserInitiatedUpdateCheck { cancellations += 1 }
        let checkingWindow = try #require(driver.window)
        #expect(checkingWindow.standardWindowButton(.closeButton)?.isEnabled == true)
        checkingWindow.performClose(nil)
        #expect(cancellations == 1)
        driver.showDownloadInitiated { cancellations += 1 }
        let downloadWindow = try #require(driver.window)
        downloadWindow.performClose(nil)
        downloadWindow.performClose(nil)
        #expect(cancellations == 2)
        driver.showDownloadDidStartExtractingUpdate()
        let extractionWindow = try #require(driver.window)
        extractionWindow.performClose(nil)
        #expect(!extractionWindow.isVisible)
        driver.showExtractionReceivedProgress(0.5)
        #expect(!extractionWindow.isVisible)
        #expect(driver.window === extractionWindow)
        var retries = 0
        driver.showInstallingUpdate(withApplicationTerminated: false) { retries += 1 }
        let installationWindow = try #require(driver.window)
        installationWindow.performClose(nil)
        #expect(!installationWindow.isVisible)
        #expect(retries == 0)
        driver.performAction(at: 0)
        #expect(retries == 1)
        #expect(cancellations == 2)
    }

    @Test func confirmationStagesRestoreTheWindowButProgressDoesNotStealFocus() throws {
        _ = NSApplication.shared
        var activations = 0
        let driver = makeOffscreenWindowDriver(activateApplication: { activations += 1 })
        defer { driver.dismissUpdateInstallation() }
        driver.showDownloadInitiated {}
        let window = try #require(driver.window)
        #expect(window.collectionBehavior.contains(.moveToActiveSpace))
        window.orderOut(nil)
        let downloadingActivations = activations
        driver.showDownloadDidReceiveData(ofLength: 100)
        #expect(activations == downloadingActivations)
        #expect(!window.isVisible)
        driver.showReady(toInstallAndRelaunch: { _ in })
        #expect(driver.window === window)
        #expect(window.isVisible)
        #expect(activations == downloadingActivations + 1)
        window.orderOut(nil)
        driver.showUpdateInFocus()
        #expect(window.isVisible)
        #expect(activations == downloadingActivations + 2)
        driver.dismissUpdateInstallation()
        driver.showUpdateInFocus()
        #expect(activations == downloadingActivations + 2)
        #expect(!window.isVisible)
    }

    @Test func restartConfirmationFloatsUntilInstallationContinuesOrIsDeferred() throws {
        _ = NSApplication.shared
        let driver = makeOffscreenWindowDriver()
        defer { driver.dismissUpdateInstallation() }
        driver.showDownloadInitiated {}
        let panel = try #require(driver.window as? NSPanel)
        #expect(panel.level == .normal)
        driver.showDownloadDidStartExtractingUpdate()
        #expect(panel.level == .normal)
        panel.orderOut(nil)
        var choices: [SPUUserUpdateChoice] = []
        driver.showReady(toInstallAndRelaunch: { choices.append($0) })
        #expect(driver.window === panel)
        #expect(panel.isVisible)
        #expect(panel.level == .floating)
        #expect(!panel.hidesOnDeactivate)
        #expect(panel.collectionBehavior.contains(.moveToActiveSpace))
        #expect(panel.collectionBehavior.contains(.fullScreenAuxiliary))
        driver.showInstallingUpdate(withApplicationTerminated: false) {}
        #expect(panel.level == .floating)
        driver.showInstallingUpdate(withApplicationTerminated: true) {}
        #expect(panel.level == .normal)
        driver.showReady(toInstallAndRelaunch: { choices.append($0) })
        driver.performAction(at: 1)
        #expect(choices == [.dismiss])
        #expect(!panel.isVisible)
        #expect(driver.window == nil)
        driver.showDownloadInitiated {}
        #expect(driver.window?.level == .normal)
    }

    @Test(arguments: [AppLanguage.english, .simplifiedChinese])
    func footerActionsFitTheDialogInBothLanguages(language: AppLanguage) throws {
        let localization = localization()
        localization.select(language)
        let driver = LocalizedUpdateUserDriver(localization: localization,
            currentVersion: .init(version: "v26-10-13.111", commitCount: "111"), presentsWindows: false)
        driver.showAvailableUpdate(.init(version: "v26-10-14.112", commitCount: "112")) { _ in }
        driver.showReady(toInstallAndRelaunch: { _ in })
        let content = driver.makeContentView()
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: content.preferredSize),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = content
        content.layoutSubtreeIfNeeded()
        var lastRight: CGFloat = 0
        for button in content.actionButtons {
            let rect = content.convert(button.alignmentRect(forFrame: button.bounds), from: button)
            #expect(content.bounds.contains(rect))
            #expect(rect.minX >= lastRight)
            #expect(button.bounds.width >= button.intrinsicContentSize.width)
            lastRight = rect.maxX
        }
        #expect(content.actionButtons.last?.keyEquivalent == "\r")
    }

    @Test func fallbackErrorSuppressionKeepsDownloadingAndAutoConfirmsRetry() throws {
        let loc = localization()
        let driver = LocalizedUpdateUserDriver(localization: loc, presentsWindows: false)

        driver.prepareForFallbackDownload(autoConfirmVersion: "867")
        var acks = 0
        driver.showUpdaterError(NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut)) {
            acks += 1
        }
        #expect(acks == 1)
        #expect(driver.title == loc.text("update.dialog.downloading"))
        // Sparkle's abort path calls dismissUpdateInstallation inside acknowledgement; fallback suppresses it once.
        driver.dismissUpdateInstallation()

        var cancellationCalls = 0
        driver.showUserInitiatedUpdateCheck { cancellationCalls += 1 }
        #expect(driver.title == loc.text("update.dialog.downloading"))
        #expect(cancellationCalls == 0)

        var readyChoices: [SPUUserUpdateChoice] = []
        driver.showReady(toInstallAndRelaunch: { readyChoices.append($0) })
        #expect(driver.title == loc.text("update.dialog.ready"))

        // Cycle 2 matching found update auto-confirms .install and arms installAndRelaunchWhenReady.
        var foundChoices: [SPUUserUpdateChoice] = []
        driver.showUpdateFound(UpdateDialogVersion(version: "v26-11-15.867", commitCount: "867")) {
            foundChoices.append($0)
        }
        #expect(foundChoices == [.install])
        #expect(driver.title == loc.text("update.dialog.downloading"))

        driver.showReady(toInstallAndRelaunch: { readyChoices.append($0) })
        #expect(readyChoices == [.install])

        // If a retry aborts during appcast fetch before showUpdateFound, the error is shown instead of suppressed.
        driver.prepareForFallbackDownload(autoConfirmVersion: "868")
        driver.showUpdaterError(NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut)) { acks += 1 }
        driver.dismissUpdateInstallation()
        var retryCancelCalls = 0
        driver.showUserInitiatedUpdateCheck { retryCancelCalls += 1 }
        #expect(retryCancelCalls == 0)
        driver.showUpdaterError(NSError(domain: NSURLErrorDomain, code: NSURLErrorCannotConnectToHost)) { acks += 1 }
        #expect(driver.title == loc.text("update.dialog.error"))
        driver.dismissUpdateInstallation()
    }

    @Test func confirmedUpdateSkipsConfirmationAndSkipDialogWhenVersionMatches() throws {
        let loc = localization()
        let driver = LocalizedUpdateUserDriver(localization: loc, presentsWindows: false)
        let update = AvailableUpdateInformation(displayVersion: "v26-11-28.1063", buildVersion: "1063", releaseNotes: [])

        driver.prepareForConfirmedInstall(update)
        var cancelled = false
        driver.showUserInitiatedUpdateCheck { cancelled = true }
        #expect(driver.title == loc.text("update.dialog.downloading"))
        #expect(driver.versionRows.last?.version == "v26-11-28.1063")
        #expect(driver.actionTitles == [loc.text("common.action.cancel")])

        var foundChoices: [SPUUserUpdateChoice] = []
        driver.showUpdateFound(UpdateDialogVersion(version: "v26-11-28.1063", commitCount: "1063")) {
            foundChoices.append($0)
        }
        #expect(foundChoices == [.install])
        #expect(driver.title == loc.text("update.dialog.downloading"))
        #expect(!cancelled)

        var readyChoices: [SPUUserUpdateChoice] = []
        driver.showReady(toInstallAndRelaunch: { readyChoices.append($0) })
        #expect(readyChoices == [.install])
        #expect(driver.title == loc.text("update.dialog.installing"))
    }

    @Test func confirmedUpdatePromptsAgainIfDifferentNewerVersionAppearsOrShowsErrorOnFailure() throws {
        let loc = localization()
        let driver = LocalizedUpdateUserDriver(localization: loc, presentsWindows: false)
        let update = AvailableUpdateInformation(displayVersion: "v26-11-28.1063", buildVersion: "1063", releaseNotes: [])

        driver.prepareForConfirmedInstall(update)
        driver.showUserInitiatedUpdateCheck {}
        var foundChoices: [SPUUserUpdateChoice] = []
        driver.showUpdateFound(UpdateDialogVersion(version: "v26-11-28.1064", commitCount: "1064")) {
            foundChoices.append($0)
        }
        #expect(foundChoices.isEmpty)
        #expect(driver.title == loc.text("update.dialog.found"))
        #expect(driver.versionRows.last?.version == "v26-11-28.1064")
        driver.dismissUpdateInstallation()

        driver.prepareForConfirmedInstall(update)
        driver.showUserInitiatedUpdateCheck {}
        var acks = 0
        driver.showUpdaterError(NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)) {
            acks += 1
        }
        #expect(acks == 0)
        #expect(driver.title == loc.text("update.dialog.error"))
        driver.performAction(at: 0)
        #expect(acks == 1)
    }
}

@Suite("Update feed descriptions")
struct ReleaseNotesAssetTests {
    @MainActor @Test func updateDetailsComeFromTheFeedWithoutSeparateAssets() throws {
        let defaults = EphemeralUserDefaults()
        let store = UpdateInformationStore(userDefaults: defaults)
        store.setAvailable(displayVersion: "v26-10-12.043", buildVersion: "43",
                           fallbackDescription: "- Updates app and driver.\n- Administrator authorization required.")
        guard case .available(let details) = store.state else {
            Issue.record("Expected available update"); return
        }
        #expect(details.releaseNotes == ["Updates app and driver.", "Administrator authorization required."])
        #expect(store.hasUnseenUpdate)
        store.markAvailableUpdateSeen()
        #expect(!store.hasUnseenUpdate)
        store.reset()
        #expect(store.state == .idle)
    }

    @Test func releaseTagParsingSupportsThreeAndFourDigitSuffixes() {
        let older = UpdateVersion.parseTag("v26-12-25.999")
        let newer = UpdateVersion.parseTag("v26.12.25.1000")
        #expect(older?.canonical == "v26-12-25.999")
        #expect(newer?.canonical == "v26-12-25.1000")
        #expect(older != nil && newer != nil && older! < newer!)
        #expect(UpdateVersion.parseTag("v1.0.0") == nil)
        #expect(UpdateVersion.parseTag("v26-13-01.001") == nil)
    }

    @Test func manifestAggregatesMultiVersionSectionsAndPrefersTopLevelNotes() throws {
        let fullLatest = "- [修复] full latest fix " + String(repeating: "x", count: 120)
        let json = """
        {
          "tag": "v26-12-25.1221",
          "publishedAt": "2026-12-25T11:05:37Z",
          "releasesUrl": "https://evil.example/zfdang/remote-buddy/releases/tag/v26-12-25.1221",
          "notes": "\(fullLatest)",
          "recentReleases": [
            { "tag": "bad-tag", "notes": "- ignored" },
            { "tag": "v26-12-25.1221", "publishedAt": "2026-12-25T10:00:00Z", "notes": "- [修复] truncated…" },
            { "tag": "v26-12-25.1219", "publishedAt": "2026-12-25T05:04:02Z", "notes": "- [新增] middle feat ([abc1234](https://github.com/zfdang/remote-buddy/commit/abc1234))" },
            { "tag": "v26-12-25.1215", "publishedAt": "2026-12-25T04:00:00Z", "notes": "- [修复] already installed" }
          ]
        }
        """
        let manifest = try UpdateReleaseNotes.parseManifest(data: Data(json.utf8))
        #expect(manifest.releasesURL == nil)
        #expect(manifest.recentReleases.map(\.tag) == ["v26-12-25.1221", "v26-12-25.1219", "v26-12-25.1215"])

        let info = UpdateReleaseNotes.buildInformation(
            displayVersion: "v26-12-25.1221",
            buildVersion: "1221",
            fallbackDescription: "- [修复] fallback",
            manifest: manifest,
            installedVersion: "v26-12-25.1215"
        )
        #expect(info.releaseNoteSections.map(\.tag) == ["v26-12-25.1221", "v26-12-25.1219"])
        #expect(info.releaseNoteSections[0].publishedAt == manifest.publishedAt)
        #expect(info.releaseNoteSections[0].notes.first?.contains(String(repeating: "x", count: 120)) == true)
        #expect(info.releaseNoteSections[1].notes == ["[新增] middle feat (abc1234)"])
        #expect(info.changelogURL.absoluteString == "https://github.com/zfdang/remote-buddy/compare/v26-12-25.1215...v26-12-25.1221")
    }

    @MainActor @Test func storeEnrichesAvailableUpdateFromManifestAndIgnoresMismatchedTag() async throws {
        let json = """
        {
          "tag": "v26-12-25.1221",
          "publishedAt": "2026-12-25T11:05:37Z",
          "notes": "- [修复] latest fix (1111111)",
          "recentReleases": [
            { "tag": "v26-12-25.1221", "publishedAt": "2026-12-25T11:05:37Z", "notes": "- [修复] latest fix (1111111)" },
            { "tag": "v26-12-25.1219", "publishedAt": "2026-12-25T05:04:02Z", "notes": "- [新增] earlier feat (2222222)" }
          ]
        }
        """
        let manifest = try UpdateReleaseNotes.parseManifest(data: Data(json.utf8))
        let store = UpdateInformationStore(
            userDefaults: EphemeralUserDefaults(),
            installedVersionProvider: { "v26-12-25.1215" },
            fetchManifest: { manifest }
        )
        store.setAvailable(
            displayVersion: "v26-12-25.1221",
            buildVersion: "1221",
            fallbackDescription: "- [修复] feed summary"
        )
        // Wait for async manifest enrichment task to finish.
        try await waitForTestCondition("manifest enriches available update") {
            if case .available(let current) = store.state {
                return current.releaseNoteSections.count == 2
            }
            return false
        }
        guard case .available(let enriched) = store.state else {
            Issue.record("Expected enriched available update")
            return
        }
        #expect(enriched.releaseNoteSections.map(\.tag) == ["v26-12-25.1221", "v26-12-25.1219"])

        var mismatchedFetchCompleted = false
        let mismatched = UpdateInformationStore(
            userDefaults: EphemeralUserDefaults(),
            installedVersionProvider: { "v26-12-25.1215" },
            fetchManifest: {
                await MainActor.run { mismatchedFetchCompleted = true }
                return manifest
            }
        )
        mismatched.setAvailable(
            displayVersion: "v26-12-26.1225",
            buildVersion: "1225",
            fallbackDescription: "- [修复] newer feed summary"
        )
        try await waitForTestCondition("mismatched manifest fetch runs") {
            mismatchedFetchCompleted
        }
        await Task.yield()
        guard case .available(let fallbackOnly) = mismatched.state else {
            Issue.record("Expected fallback available update")
            return
        }
        #expect(fallbackOnly.releaseNoteSections.count == 1)
        #expect(fallbackOnly.releaseNotes == ["[修复] newer feed summary"])
    }

    @MainActor @Test func repeatingSetAvailableForSameVersionPreservesEnrichedNotesWithoutRefetchingManifest() async throws {
        final class FetchCounter: @unchecked Sendable {
            private let lock = NSLock()
            private var value = 0
            var count: Int { lock.withLock { value } }
            func increment() { lock.withLock { value += 1 } }
        }

        let json = """
        {
          "tag": "v26-12-25.1221",
          "publishedAt": "2026-12-25T11:05:37Z",
          "notes": "- [修复] latest fix (1111111)",
          "recentReleases": [
            { "tag": "v26-12-25.1221", "publishedAt": "2026-12-25T11:05:37Z", "notes": "- [修复] latest fix (1111111)" },
            { "tag": "v26-12-25.1219", "publishedAt": "2026-12-25T05:04:02Z", "notes": "- [新增] earlier feat (2222222)" }
          ]
        }
        """
        let manifest = try UpdateReleaseNotes.parseManifest(data: Data(json.utf8))
        let fetcher = FetchCounter()
        let store = UpdateInformationStore(
            userDefaults: EphemeralUserDefaults(),
            installedVersionProvider: { "v26-12-25.1215" },
            fetchManifest: {
                fetcher.increment()
                return manifest
            }
        )

        store.setAvailable(
            displayVersion: "v26-12-25.1221",
            buildVersion: "1221",
            fallbackDescription: "- [修复] feed summary"
        )
        try await waitForTestCondition("initial manifest enrichment") {
            if case .available(let current) = store.state {
                return current.releaseNoteSections.count == 2
            }
            return false
        }
        #expect(fetcher.count == 1)

        var emittedCount = 0
        let cancellable = store.$state.dropFirst().sink { _ in
            emittedCount += 1
        }
        defer { cancellable.cancel() }

        // Repeating the same candidate during confirmed install must not revert notes or refetch.
        store.setAvailable(
            displayVersion: "v26-12-25.1221",
            buildVersion: "1221",
            fallbackDescription: "- [修复] feed summary"
        )
        guard case .available(let preserved) = store.state else {
            Issue.record("Expected enriched update state to be preserved")
            return
        }
        #expect(preserved.releaseNoteSections.map(\.tag) == ["v26-12-25.1221", "v26-12-25.1219"])
        #expect(emittedCount == 0)
        await Task.yield()
        #expect(fetcher.count == 1)

        // An explicit check clears manifestLoadedForIdentifier and fetches fresh notes again.
        store.beginChecking()
        store.setAvailable(
            displayVersion: "v26-12-25.1221",
            buildVersion: "1221",
            fallbackDescription: "- [修复] feed summary"
        )
        try await waitForTestCondition("refreshed manifest after explicit beginChecking") {
            guard fetcher.count == 2 else { return false }
            if case .available(let refreshed) = store.state {
                return refreshed.releaseNoteSections.count == 2
            }
            return false
        }
        #expect(fetcher.count == 2)

        // A newer update version must always replace the state and fetch manifest again.
        store.setAvailable(
            displayVersion: "v26-12-26.1230",
            buildVersion: "1230",
            fallbackDescription: "- [修复] newer build"
        )
        try await waitForTestCondition("manifest fetch for newer candidate") {
            fetcher.count == 3
        }
        #expect(fetcher.count == 3)
        guard case .available(let newer) = store.state else {
            Issue.record("Expected newer available update")
            return
        }
        #expect(newer.displayVersion == "v26-12-26.1230")
    }

    @MainActor @Test func confirmedInstallEarlyReturnDoesNotLeakAutoConfirmState() async throws {
        let delegate = RemoteBuddyAppDelegate()
        let loc = LocalizationStore(
            settings: AppSettings(defaults: EphemeralUserDefaults()),
            resourceBundle: RemoteBuddyResourceBundle.mainOrDevelopment
        )
        delegate.updateUserDriver = LocalizedUpdateUserDriver(localization: loc, presentsWindows: false)
        delegate.updateFeedSelection = UpdateFeedSelection(stableFeedURLString: nil)

        let update = AvailableUpdateInformation(
            displayVersion: "v26-12-25.1221",
            buildVersion: "1221",
            releaseNotes: []
        )
        delegate.installAvailableUpdate(update)
        await delegate.updateCheckTask?.value

        // Because feedURLString is nil, performUpdateCheck returned early and must not have armed confirmedInstallVersion.
        var choices: [SPUUserUpdateChoice] = []
        delegate.updateUserDriver.showUpdateFound(
            UpdateDialogVersion(version: "v26-12-25.1221", commitCount: "1221")
        ) {
            choices.append($0)
        }
        #expect(choices.isEmpty)
        #expect(delegate.updateUserDriver.title == loc.text("update.dialog.found"))
    }

    @Test func confirmedInstallUpdateCheckPurposePreservesExistingAboutState() {
        #expect(!RemoteBuddyAppDelegate.UpdateCheckPurpose.confirmedInstall.showsCheckingState)
        #expect(RemoteBuddyAppDelegate.UpdateCheckPurpose.confirmedInstall.triggersInteractiveCheck)
        #expect(!RemoteBuddyAppDelegate.UpdateCheckPurpose.confirmedInstall.usesInformationTimeout)

        #expect(RemoteBuddyAppDelegate.UpdateCheckPurpose.information.showsCheckingState)
        #expect(!RemoteBuddyAppDelegate.UpdateCheckPurpose.information.triggersInteractiveCheck)
        #expect(RemoteBuddyAppDelegate.UpdateCheckPurpose.information.usesInformationTimeout)

        #expect(RemoteBuddyAppDelegate.UpdateCheckPurpose.userInitiated.showsCheckingState)
        #expect(RemoteBuddyAppDelegate.UpdateCheckPurpose.userInitiated.triggersInteractiveCheck)
        #expect(!RemoteBuddyAppDelegate.UpdateCheckPurpose.userInitiated.usesInformationTimeout)
    }

    @Test func isTrustedReleasesURLRejectsPathTraversalAndUntrustedHosts() throws {
        func makeURL(scheme: String = "https", host: String = "github.com", percentEncodedPath: String) throws -> URL {
            var components = URLComponents()
            components.scheme = scheme
            components.host = host
            components.percentEncodedPath = percentEncodedPath
            return try #require(components.url)
        }

        let validIndex = try makeURL(percentEncodedPath: "/zfdang/remote-buddy/releases")
        let validTag = try makeURL(percentEncodedPath: "/zfdang/remote-buddy/releases/tag/v26-12-25.1221")
        let siblingPath = try makeURL(percentEncodedPath: "/zfdang/remote-buddy/releases-evil/tag/v1")
        let traversalRaw = try makeURL(percentEncodedPath: "/zfdang/remote-buddy/releases/../../other/repo")
        let traversalEncoded = try makeURL(percentEncodedPath: "/zfdang/remote-buddy/releases/%2e%2e/%2e%2e/other/repo")
        let wrongHost = try makeURL(host: "example.com", percentEncodedPath: "/zfdang/remote-buddy/releases/tag/v26-12-25.1221")
        let httpScheme = try makeURL(scheme: "http", percentEncodedPath: "/zfdang/remote-buddy/releases/tag/v26-12-25.1221")

        #expect(UpdateReleaseNotes.isTrustedReleasesURL(validIndex))
        #expect(UpdateReleaseNotes.isTrustedReleasesURL(validTag))
        #expect(!UpdateReleaseNotes.isTrustedReleasesURL(siblingPath))
        #expect(!UpdateReleaseNotes.isTrustedReleasesURL(traversalRaw))
        #expect(!UpdateReleaseNotes.isTrustedReleasesURL(traversalEncoded))
        #expect(!UpdateReleaseNotes.isTrustedReleasesURL(wrongHost))
        #expect(!UpdateReleaseNotes.isTrustedReleasesURL(httpScheme))
    }
}
