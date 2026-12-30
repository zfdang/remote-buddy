import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Permission drag helper", .serialized)
struct PermissionDragHelperTests {
    private final class LockedFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Bool

        init(_ value: Bool) {
            self.value = value
        }

        func get() -> Bool {
            lock.withLock { value }
        }

        func set(_ newValue: Bool) {
            lock.withLock { value = newValue }
        }
    }
    @Test func paneParsesPrivacyPaneIdentifier() {
        #expect(PermissionDragHelperPane(privacyPane: "Privacy_ListenEvent") == .inputMonitoring)
        #expect(PermissionDragHelperPane(privacyPane: "Privacy_Accessibility") == .accessibility)
        #expect(PermissionDragHelperPane(privacyPane: "Privacy_Bluetooth") == nil)
        #expect(PermissionDragHelperPane(privacyPane: "Privacy") == nil)
        #expect(PermissionDragHelperPane(privacyPane: "") == nil)
    }

    @Test func paneParsesSystemSettingsURLString() {
        #expect(
            PermissionDragHelperPane(
                settingsURLString: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
            ) == .inputMonitoring
        )
        #expect(
            PermissionDragHelperPane(
                settingsURLString: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
            ) == .accessibility
        )
        #expect(
            PermissionDragHelperPane(
                settingsURLString: "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth"
            ) == nil
        )
        #expect(
            PermissionDragHelperPane(
                settingsURLString: "custom-scheme:com.apple.preference.security?Privacy_ListenEvent"
            ) == nil
        )
    }

    @Test func inputMonitoringPrefersBelowListWhenItFits() {
        let visibleFrame = CGRect(x: 0, y: 0, width: 1728, height: 1080)
        let windowFrame = CGRect(x: 400, y: 200, width: 715, height: 700)

        let result = PermissionDragHelperPlacementCalculator.place(
            windowFrame: windowFrame,
            visibleFrame: visibleFrame,
            pane: .inputMonitoring
        )

        #expect(result.placement == .belowList)
        #expect(result.cardOrigin.x == windowFrame.minX + PermissionDragHelperGeometry.listLeftOffset)
        #expect(
            result.cardOrigin.y == windowFrame.maxY
                - PermissionDragHelperGeometry.cardTopOffset
                - PermissionDragHelperGeometry.cardSize.height
        )
    }

    @Test func accessibilitySkipsBelowListAndPrefersSidecarRight() {
        let visibleFrame = CGRect(x: 0, y: 0, width: 1728, height: 1080)
        let windowFrame = CGRect(x: 400, y: 200, width: 715, height: 700)

        let result = PermissionDragHelperPlacementCalculator.place(
            windowFrame: windowFrame,
            visibleFrame: visibleFrame,
            pane: .accessibility
        )

        #expect(result.placement == .sidecarRight)
        #expect(result.cardOrigin.x == windowFrame.maxX + PermissionDragHelperGeometry.sidecarGap)
    }

    @Test func placementFallsBackToSidecarLeftWhenRightEdgeIsTight() {
        let visibleFrame = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let windowFrame = CGRect(x: 700, y: 120, width: 715, height: 700)

        let result = PermissionDragHelperPlacementCalculator.place(
            windowFrame: windowFrame,
            visibleFrame: visibleFrame,
            pane: .accessibility
        )

        #expect(result.placement == .sidecarLeft)
        #expect(
            result.cardOrigin.x == windowFrame.minX
                - PermissionDragHelperGeometry.sidecarGap
                - PermissionDragHelperGeometry.cardSize.width
        )
    }

    @Test func placementFallsBackToSafeAreaWhenBothSidesAreTight() {
        let visibleFrame = CGRect(x: 0, y: 0, width: 1000, height: 760)
        let windowFrame = CGRect(x: 150, y: 30, width: 715, height: 700)

        let result = PermissionDragHelperPlacementCalculator.place(
            windowFrame: windowFrame,
            visibleFrame: visibleFrame,
            pane: .accessibility
        )

        #expect(result.placement == .safeArea)
        #expect(
            result.cardOrigin.x == visibleFrame.maxX
                - PermissionDragHelperGeometry.safeAreaMargin
                - PermissionDragHelperGeometry.cardSize.width
        )
        #expect(
            result.cardOrigin.y == visibleFrame.minY
                + PermissionDragHelperGeometry.safeAreaMargin
        )
    }

    @Test func panelOriginAppliesSymmetricInset() {
        let cardOrigin = CGPoint(x: 500, y: 300)
        let panelOrigin = PermissionDragHelperPlacementCalculator.panelOrigin(for: cardOrigin)
        #expect(panelOrigin.x == cardOrigin.x - PermissionDragHelperGeometry.panelInset)
        #expect(panelOrigin.y == cardOrigin.y - PermissionDragHelperGeometry.panelInset)
    }

    @Test @MainActor func localizedCopyIsPopulatedAndFitsHintLabelWidthInBothLanguages() {
        _ = NSApplication.shared
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let localization = LocalizationStore(settings: settings)

        for language in [AppLanguage.english, .simplifiedChinese] {
            localization.select(language)
            for pane in PermissionDragHelperPane.allCases {
                let copy = PermissionDragHelperCopy(localization: localization, pane: pane)
                #expect(!copy.product.isEmpty)
                #expect(copy.hint != pane.hintLocalizationKey)
                #expect(copy.checking != "permission.drag_helper.checking")
                #expect(copy.waiting != "permission.drag_helper.waiting")
                #expect(copy.added != "permission.drag_helper.added")
                #expect(copy.dragFailed != "permission.drag_helper.drag_failed")
                #expect(copy.reopen != "permission.drag_helper.reopen")
                #expect(copy.close != "common.action.close")
                #expect(copy.accessibilityLabel != "permission.drag_helper.accessibility_label")

                let card = PermissionDragCardView(
                    bundleURL: URL(fileURLWithPath: "/Applications/Remote Buddy.app"),
                    copy: copy,
                    onClose: {},
                    onDragStarted: {},
                    onDragEnded: { _ in },
                    onReopen: {}
                )
                card.layoutSubtreeIfNeeded()
                let availableWidth = card.hintLabel.frame.width
                let intrinsicWidth = card.hintLabel.intrinsicContentSize.width
                #expect(availableWidth > 0)
                #expect(
                    intrinsicWidth <= availableWidth + 0.5,
                    "Hint '\(copy.hint)' (\(intrinsicWidth)pt) overflows available width (\(availableWidth)pt)"
                )
            }
        }
    }

    @Test @MainActor func cardHitTestConvertsFromSuperviewCoordinatesAndRejectsOutsideCard() {
        _ = NSApplication.shared
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let localization = LocalizationStore(settings: settings)
        let copy = PermissionDragHelperCopy(localization: localization, pane: .inputMonitoring)

        let container = NSView(frame: NSRect(origin: .zero, size: PermissionDragHelperGeometry.panelSize))
        let card = PermissionDragCardView(
            bundleURL: URL(fileURLWithPath: "/Applications/Remote Buddy.app"),
            copy: copy,
            onClose: {},
            onDragStarted: {},
            onDragEnded: { _ in },
            onReopen: {}
        )
        card.frame = NSRect(
            x: PermissionDragHelperGeometry.panelInset,
            y: PermissionDragHelperGeometry.panelInset,
            width: PermissionDragHelperGeometry.cardSize.width,
            height: PermissionDragHelperGeometry.cardSize.height
        )
        container.addSubview(card)
        card.setState(.fallback)
        container.layoutSubtreeIfNeeded()

        func toSuperview(_ localPoint: NSPoint) -> NSPoint {
            card.convert(localPoint, to: container)
        }

        // Close button center & top-right corner
        let closeRect = card.closeButton.frame
        let closeCenter = NSPoint(x: closeRect.midX, y: closeRect.midY)
        let closeTopRight = NSPoint(x: closeRect.maxX - 1, y: closeRect.maxY - 1)
        let outsideCloseLeft = NSPoint(x: closeRect.minX - 2, y: closeRect.midY)
        #expect(card.hitTest(toSuperview(closeCenter)) === card.closeButton)
        #expect(card.hitTest(toSuperview(closeTopRight)) === card.closeButton)
        #expect(card.hitTest(toSuperview(outsideCloseLeft)) === card)

        // Reopen button center & top-right corner
        let reopenRect = card.reopenButton.frame
        let reopenCenter = NSPoint(x: reopenRect.midX, y: reopenRect.midY)
        let reopenTopRight = NSPoint(x: reopenRect.maxX - 1, y: reopenRect.maxY - 1)
        let outsideReopenLeft = NSPoint(x: reopenRect.minX - 2, y: reopenRect.midY)
        #expect(card.hitTest(toSuperview(reopenCenter)) === card.reopenButton)
        #expect(card.hitTest(toSuperview(reopenTopRight)) === card.reopenButton)
        #expect(card.hitTest(toSuperview(outsideReopenLeft)) === card)

        // Transparent inset outside the card frame returns nil
        #expect(card.hitTest(NSPoint(x: 2, y: 2)) == nil)
        #expect(card.hitTest(NSPoint(x: PermissionDragHelperGeometry.panelSize.width - 2, y: 2)) == nil)
    }

    @Test @MainActor func helperHidesWhenSystemSettingsLosesFocusAndRestoresOnReactivation() {
        _ = NSApplication.shared
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let visibleFrame = CGRect(x: 0, y: 0, width: 1728, height: 1080)
        let windowFrame = CGRect(x: 400, y: 200, width: 715, height: 700)
        var snapshot = PermissionDragHelperWindowSnapshot(
            target: PermissionDragHelperTarget(windowFrame: windowFrame, visibleFrame: visibleFrame),
            hasModalWindow: false,
            isSystemSettingsRunning: true,
            isSystemSettingsFrontmost: true
        )

        let env = PermissionDragHelperEnvironment(
            now: { Date(timeIntervalSinceReferenceDate: 1_000) },
            isSuppressedEnvironment: { false },
            isPermissionGranted: { _ in false },
            windowSnapshot: { snapshot },
            fallbackVisibleFrame: { visibleFrame },
            openSettingsURL: { _ in true },
            observeWorkspaceNotifications: false,
            scheduleTimers: false,
            waitingDelayAfterDrag: 0.05,
            closeDelayAfterGrant: 0.05
        )
        let controller = PermissionDragHelperController(environment: env)
        defer { controller.close(reason: "test_cleanup") }

        controller.present(pane: .inputMonitoring, source: .settings, settings: settings)
        #expect(controller.hasActiveSession)
        #expect(controller.isPanelVisible)

        // Switching to Safari hides the panel without closing the session
        snapshot = PermissionDragHelperWindowSnapshot(
            target: PermissionDragHelperTarget(windowFrame: windowFrame, visibleFrame: visibleFrame),
            hasModalWindow: false,
            isSystemSettingsRunning: true,
            isSystemSettingsFrontmost: false
        )
        controller.pollWindow()
        #expect(controller.hasActiveSession)
        #expect(!controller.isPanelVisible)

        // Returning to System Settings restores the panel
        snapshot = PermissionDragHelperWindowSnapshot(
            target: PermissionDragHelperTarget(windowFrame: windowFrame, visibleFrame: visibleFrame),
            hasModalWindow: false,
            isSystemSettingsRunning: true,
            isSystemSettingsFrontmost: true
        )
        controller.pollWindow()
        #expect(controller.hasActiveSession)
        #expect(controller.isPanelVisible)

        // Active drag keeps the panel visible even if focus flickers
        controller.handleDragStarted()
        snapshot = PermissionDragHelperWindowSnapshot(
            target: PermissionDragHelperTarget(windowFrame: windowFrame, visibleFrame: visibleFrame),
            hasModalWindow: false,
            isSystemSettingsRunning: true,
            isSystemSettingsFrontmost: false
        )
        controller.pollWindow()
        #expect(controller.isPanelVisible)

        // Quitting System Settings closes the session
        controller.handleDragEnded(accepted: false)
        snapshot = PermissionDragHelperWindowSnapshot(
            target: nil,
            hasModalWindow: false,
            isSystemSettingsRunning: false,
            isSystemSettingsFrontmost: false
        )
        controller.pollWindow()
        #expect(!controller.hasActiveSession)
    }

    @Test @MainActor func presentingAlreadyGrantedPaneClosesPreviousHelperSession() {
        _ = NSApplication.shared
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let visibleFrame = CGRect(x: 0, y: 0, width: 1728, height: 1080)
        let windowFrame = CGRect(x: 400, y: 200, width: 715, height: 700)
        let env = PermissionDragHelperEnvironment(
            now: { Date(timeIntervalSinceReferenceDate: 1_000) },
            isSuppressedEnvironment: { false },
            isPermissionGranted: { pane in pane == .accessibility },
            windowSnapshot: {
                PermissionDragHelperWindowSnapshot(
                    target: PermissionDragHelperTarget(windowFrame: windowFrame, visibleFrame: visibleFrame),
                    hasModalWindow: false,
                    isSystemSettingsRunning: true,
                    isSystemSettingsFrontmost: true
                )
            },
            fallbackVisibleFrame: { visibleFrame },
            openSettingsURL: { _ in true },
            observeWorkspaceNotifications: false,
            scheduleTimers: false,
            waitingDelayAfterDrag: 0.05,
            closeDelayAfterGrant: 0.05
        )
        let controller = PermissionDragHelperController(environment: env)
        defer { controller.close(reason: "test_cleanup") }

        controller.present(pane: .inputMonitoring, source: .settings, settings: settings)
        #expect(controller.hasActiveSession)
        #expect(controller.activePane == .inputMonitoring)

        // Switching to an already-granted pane must dismiss the stale inputMonitoring card
        controller.present(pane: .accessibility, source: .settings, settings: settings)
        #expect(!controller.hasActiveSession)
        #expect(controller.activePane == nil)
        #expect(!controller.isShown)
    }

    @Test @MainActor func fallbackModeTimesOutAndCleansUpTimers() {
        _ = NSApplication.shared
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let visibleFrame = CGRect(x: 0, y: 0, width: 1728, height: 1080)
        var currentTime = Date(timeIntervalSinceReferenceDate: 1_000)
        let env = PermissionDragHelperEnvironment(
            now: { currentTime },
            isSuppressedEnvironment: { false },
            isPermissionGranted: { _ in false },
            windowSnapshot: {
                PermissionDragHelperWindowSnapshot(
                    target: nil,
                    hasModalWindow: false,
                    isSystemSettingsRunning: false,
                    isSystemSettingsFrontmost: false,
                    isOwnAppFrontmost: true
                )
            },
            fallbackVisibleFrame: { visibleFrame },
            openSettingsURL: { _ in true },
            observeWorkspaceNotifications: false,
            scheduleTimers: true,
            waitingDelayAfterDrag: 0.05,
            closeDelayAfterGrant: 0.05
        )
        let controller = PermissionDragHelperController(environment: env)
        defer { controller.close(reason: "test_cleanup") }

        controller.present(pane: .inputMonitoring, source: .settings, settings: settings)
        #expect(controller.hasActiveSession)
        #expect(controller.hasActiveTimers)
        #expect(!controller.isShown)

        // After fallbackDelay (2.5s), card enters fallback state
        currentTime = currentTime.addingTimeInterval(PermissionDragHelperTiming.fallbackDelay + 0.1)
        controller.pollWindow()
        #expect(controller.isShown)
        #expect(controller.cardPhase == .fallback)

        // After fallbackLifetime (30s), session auto-closes and invalidates timers
        currentTime = currentTime.addingTimeInterval(PermissionDragHelperTiming.fallbackLifetime + 0.1)
        controller.pollWindow()
        #expect(!controller.hasActiveSession)
        #expect(!controller.hasActiveTimers)
    }

    @Test @MainActor func consecutiveDragFailureIsNotOverwrittenByPreviousWaitingCallback() {
        _ = NSApplication.shared
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let visibleFrame = CGRect(x: 0, y: 0, width: 1728, height: 1080)
        let windowFrame = CGRect(x: 400, y: 200, width: 715, height: 700)
        var scheduledWork: [DispatchWorkItem] = []
        let env = PermissionDragHelperEnvironment(
            now: { Date(timeIntervalSinceReferenceDate: 1_000) },
            isSuppressedEnvironment: { false },
            isPermissionGranted: { _ in false },
            windowSnapshot: {
                PermissionDragHelperWindowSnapshot(
                    target: PermissionDragHelperTarget(windowFrame: windowFrame, visibleFrame: visibleFrame),
                    hasModalWindow: false,
                    isSystemSettingsRunning: true,
                    isSystemSettingsFrontmost: true
                )
            },
            fallbackVisibleFrame: { visibleFrame },
            openSettingsURL: { _ in true },
            observeWorkspaceNotifications: false,
            scheduleTimers: false,
            waitingDelayAfterDrag: 0.06,
            closeDelayAfterGrant: 0.05,
            scheduleDelayed: { _, work in scheduledWork.append(work) }
        )
        let controller = PermissionDragHelperController(environment: env)
        defer { controller.close(reason: "test_cleanup") }

        controller.present(pane: .inputMonitoring, source: .settings, settings: settings)

        // First drag accepted schedules .waiting
        controller.handleDragStarted()
        controller.handleDragEnded(accepted: true)
        #expect(controller.cardPhase == .checking)
        #expect(scheduledWork.count == 1)

        // Second drag fails before the first waiting callback fires
        controller.handleDragStarted()
        controller.handleDragEnded(accepted: false)
        #expect(controller.cardPhase == .dragFailed)

        // Even if the previously scheduled work item runs, it must be cancelled/ignored
        for work in scheduledWork where !work.isCancelled {
            work.perform()
        }
        #expect(controller.cardPhase == .dragFailed)
    }

    @Test @MainActor func reopenInFallbackModeRestartsFallbackLifetimeInsteadOfDisablingTimeout() {
        _ = NSApplication.shared
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let visibleFrame = CGRect(x: 0, y: 0, width: 1728, height: 1080)
        var currentTime = Date(timeIntervalSinceReferenceDate: 1_000)
        var reopenCount = 0
        let env = PermissionDragHelperEnvironment(
            now: { currentTime },
            isSuppressedEnvironment: { false },
            isPermissionGranted: { _ in false },
            windowSnapshot: {
                PermissionDragHelperWindowSnapshot(
                    target: nil,
                    hasModalWindow: false,
                    isSystemSettingsRunning: false,
                    isSystemSettingsFrontmost: false,
                    isOwnAppFrontmost: true
                )
            },
            fallbackVisibleFrame: { visibleFrame },
            openSettingsURL: { _ in
                reopenCount += 1
                return true
            },
            observeWorkspaceNotifications: false,
            scheduleTimers: true,
            waitingDelayAfterDrag: 0.05,
            closeDelayAfterGrant: 0.05
        )
        let controller = PermissionDragHelperController(environment: env)
        defer { controller.close(reason: "test_cleanup") }

        controller.present(pane: .inputMonitoring, source: .settings, settings: settings)
        currentTime = currentTime.addingTimeInterval(PermissionDragHelperTiming.fallbackDelay + 0.1)
        controller.pollWindow()
        #expect(controller.cardPhase == .fallback)
        #expect(controller.hasActiveTimers)

        // User clicks "Open System Settings" 20s into fallback; lifetime should restart from now
        currentTime = currentTime.addingTimeInterval(20)
        controller.reopenSettings()
        #expect(reopenCount == 1)

        // 15s after reopen (35s after initial fallback) should still be alive
        currentTime = currentTime.addingTimeInterval(15)
        controller.pollWindow()
        #expect(controller.hasActiveSession)
        #expect(controller.hasActiveTimers)

        // 30.1s after reopen (well before the 300s session timeout) must auto-close
        currentTime = currentTime.addingTimeInterval(PermissionDragHelperTiming.fallbackLifetime - 15 + 0.1)
        controller.pollWindow()
        #expect(!controller.hasActiveSession)
        #expect(!controller.hasActiveTimers)
    }

    @Test func windowLocatorDistinguishesModalSheetsFromPopoversAndNonOverlappingWindows() {
        let mainFrame = CGRect(x: 300, y: 120, width: 715, height: 700)
        let mainWindow = PermissionDragHelperWindowLocator.SettingsWindowCandidate(
            frame: mainFrame,
            layer: 0
        )

        // Single main window: no modal
        let single = PermissionDragHelperWindowLocator.analyzeWindows(
            settingsWindows: [mainWindow],
            hasVisibleAuthAgentWindow: false
        )
        #expect(single.mainWindowFrame == mainFrame)
        #expect(!single.hasModalWindow)

        // Auth agent visible: always modal
        let authAgent = PermissionDragHelperWindowLocator.analyzeWindows(
            settingsWindows: [mainWindow],
            hasVisibleAuthAgentWindow: true
        )
        #expect(authAgent.mainWindowFrame == mainFrame)
        #expect(authAgent.hasModalWindow)

        // Overlapping sheet on layer 0: modal
        let sheet = PermissionDragHelperWindowLocator.SettingsWindowCandidate(
            frame: CGRect(x: 420, y: 260, width: 420, height: 220),
            layer: 0
        )
        let withSheet = PermissionDragHelperWindowLocator.analyzeWindows(
            settingsWindows: [mainWindow, sheet],
            hasVisibleAuthAgentWindow: false
        )
        #expect(withSheet.hasModalWindow)

        // Overlapping modal panel on modal layer: modal
        let modalPanel = PermissionDragHelperWindowLocator.SettingsWindowCandidate(
            frame: CGRect(x: 450, y: 280, width: 380, height: 200),
            layer: Int(CGWindowLevelForKey(.modalPanelWindow))
        )
        let withModalPanel = PermissionDragHelperWindowLocator.analyzeWindows(
            settingsWindows: [mainWindow, modalPanel],
            hasVisibleAuthAgentWindow: false
        )
        #expect(withModalPanel.hasModalWindow)

        // Small tooltip/popover overlapping main window: not modal
        let smallPopover = PermissionDragHelperWindowLocator.SettingsWindowCandidate(
            frame: CGRect(x: 500, y: 300, width: 180, height: 110),
            layer: 3
        )
        let withPopover = PermissionDragHelperWindowLocator.analyzeWindows(
            settingsWindows: [mainWindow, smallPopover],
            hasVisibleAuthAgentWindow: false
        )
        #expect(!withPopover.hasModalWindow)

        // High-layer context menu (above modal panel layer): not modal
        let popupMenu = PermissionDragHelperWindowLocator.SettingsWindowCandidate(
            frame: CGRect(x: 480, y: 260, width: 300, height: 240),
            layer: Int(CGWindowLevelForKey(.popUpMenuWindow))
        )
        let withPopupMenu = PermissionDragHelperWindowLocator.analyzeWindows(
            settingsWindows: [mainWindow, popupMenu],
            hasVisibleAuthAgentWindow: false
        )
        #expect(!withPopupMenu.hasModalWindow)

        // Non-overlapping secondary window: not modal
        let separateWindow = PermissionDragHelperWindowLocator.SettingsWindowCandidate(
            frame: CGRect(x: 1100, y: 120, width: 400, height: 300),
            layer: 0
        )
        let withSeparate = PermissionDragHelperWindowLocator.analyzeWindows(
            settingsWindows: [mainWindow, separateWindow],
            hasVisibleAuthAgentWindow: false
        )
        #expect(!withSeparate.hasModalWindow)

        // Vertically compacted System Settings window (height between 450 and 599pt) is still recognized
        let compactFrame = CGRect(x: 300, y: 120, width: 715, height: 500)
        let compact = PermissionDragHelperWindowLocator.analyzeWindows(
            settingsWindows: [
                PermissionDragHelperWindowLocator.SettingsWindowCandidate(
                    frame: compactFrame,
                    layer: 0
                )
            ],
            hasVisibleAuthAgentWindow: false
        )
        #expect(compact.mainWindowFrame == compactFrame)
        #expect(!compact.hasModalWindow)
    }

    @Test @MainActor func cancelledDragInFallbackModeRestoresFallbackReopenButton() {
        _ = NSApplication.shared
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let visibleFrame = CGRect(x: 0, y: 0, width: 1728, height: 1080)
        var currentTime = Date(timeIntervalSinceReferenceDate: 1_000)
        var scheduledWork: [DispatchWorkItem] = []
        let env = PermissionDragHelperEnvironment(
            now: { currentTime },
            isSuppressedEnvironment: { false },
            isPermissionGranted: { _ in false },
            windowSnapshot: {
                PermissionDragHelperWindowSnapshot(
                    target: nil,
                    hasModalWindow: false,
                    isSystemSettingsRunning: false,
                    isSystemSettingsFrontmost: false,
                    isOwnAppFrontmost: true
                )
            },
            fallbackVisibleFrame: { visibleFrame },
            openSettingsURL: { _ in true },
            observeWorkspaceNotifications: false,
            scheduleTimers: false,
            waitingDelayAfterDrag: 0.05,
            closeDelayAfterGrant: 0.05,
            scheduleDelayed: { _, work in scheduledWork.append(work) }
        )
        let controller = PermissionDragHelperController(environment: env)
        defer { controller.close(reason: "test_cleanup") }

        controller.present(pane: .inputMonitoring, source: .settings, settings: settings)
        currentTime = currentTime.addingTimeInterval(PermissionDragHelperTiming.fallbackDelay + 0.1)
        controller.pollWindow()
        #expect(controller.cardPhase == .fallback)

        controller.handleDragStarted()
        controller.handleDragEnded(accepted: false)
        #expect(controller.cardPhase == .dragFailed)
        #expect(scheduledWork.count == 1)

        for work in scheduledWork where !work.isCancelled {
            work.perform()
        }
        #expect(controller.cardPhase == .fallback)
    }

    @Test @MainActor func dualInputMonitoringCopyFitsAndOrdersHelperBeforeMainApp() {
        _ = NSApplication.shared
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let localization = LocalizationStore(settings: settings)
        let helperURL = URL(fileURLWithPath: "/Library/Application Support/RemoteBuddy/Remote Buddy HID Helper.app")
        let mainURL = URL(fileURLWithPath: "/Applications/Remote Buddy.app")

        for language in [AppLanguage.english, .simplifiedChinese] {
            localization.select(language)
            let copy = PermissionDragHelperCopy(
                localization: localization,
                pane: .inputMonitoring,
                isDualInputMonitoring: true
            )
            let items = [
                PermissionDragItem(
                    id: "hid_helper",
                    bundleURL: helperURL,
                    subtitle: localization.text("permission.drag_helper.item.hid_helper"),
                    isGranted: false
                ),
                PermissionDragItem(
                    id: "main_app",
                    bundleURL: mainURL,
                    subtitle: localization.text("permission.drag_helper.item.main_app"),
                    isGranted: false
                ),
            ]
            let card = PermissionDragCardView(
                items: items,
                copy: copy,
                onClose: {},
                onDragStarted: { _ in },
                onDragEnded: { _, _ in },
                onReopen: {}
            )
            card.layoutSubtreeIfNeeded()
            #expect(card.itemBundleURLs == [helperURL, mainURL])
            #expect(card.slotIndex(at: NSPoint(x: 100, y: card.bounds.height - 25)) == 0)
            #expect(card.slotIndex(at: NSPoint(x: 100, y: card.bounds.height - 90)) == 1)
            let availableWidth = card.hintLabel.frame.width
            let intrinsicWidth = card.hintLabel.intrinsicContentSize.width
            #expect(availableWidth > 0)
            #expect(
                intrinsicWidth <= availableWidth + 0.5,
                "Dual hint '\(copy.hint)' (\(intrinsicWidth)pt) overflows available width (\(availableWidth)pt)"
            )
            #expect(HIDHelperAuthorizationHelp.helperURL == helperURL)
            #expect(HIDHelperAuthorizationHelp.directoryPath == "/Library/Application Support/RemoteBuddy/")
            card.updateItemGranted(at: 1, granted: true)
            #expect(card.hintLabel.stringValue == copy.helperOnly)
            #expect(card.hintLabel.intrinsicContentSize.width <= availableWidth + 0.5)
            card.setState(.helperDragFailed)
            card.layoutSubtreeIfNeeded()
            #expect(!card.reopenButton.isHidden)
            #expect(card.reopenButton.title == copy.showHelper)
            #expect(card.reopenButton.intrinsicContentSize.width <= availableWidth + 0.5)
            card.setState(.fallback)
            #expect(card.reopenButton.title == copy.reopen)
            card.setState(.idle)
            card.updateItemGranted(at: 1, granted: false)
            card.updateItemGranted(at: 0, granted: true)
            #expect(card.hintLabel.stringValue == copy.appOnly)
            #expect(card.hintLabel.intrinsicContentSize.width <= availableWidth + 0.5)
        }
    }

    @Test @MainActor func dualCardPlacementRespectsTallerHeight() {
        _ = NSApplication.shared
        let visibleFrame = CGRect(x: 0, y: 0, width: 1728, height: 1080)
        let windowFrame = CGRect(x: 400, y: 300, width: 715, height: 700)
        let dualSize = PermissionDragHelperGeometry.cardSize(forItemCount: 2)
        #expect(dualSize.height == PermissionDragHelperGeometry.cardSize.height + PermissionDragHelperGeometry.slotHeight + PermissionDragHelperGeometry.slotSpacing)
        let result = PermissionDragHelperPlacementCalculator.place(
            windowFrame: windowFrame,
            visibleFrame: visibleFrame,
            pane: .inputMonitoring,
            cardSize: dualSize
        )
        #expect(result.placement == .belowList)
        #expect(
            result.cardOrigin.y == windowFrame.maxY
                - PermissionDragHelperGeometry.cardTopOffset
                - dualSize.height
        )
    }

    @Test @MainActor func dualInputMonitoringControllerRequiresBothPermissionsAndRestartsHelperOnceAfterDrag() async {
        _ = NSApplication.shared
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let helperURL = URL(fileURLWithPath: "/Library/Application Support/RemoteBuddy/Remote Buddy HID Helper.app")
        let visibleFrame = CGRect(x: 0, y: 0, width: 1728, height: 1080)
        let windowFrame = CGRect(x: 400, y: 300, width: 715, height: 700)
        let mainGranted = LockedFlag(false)
        let helperReady = LockedFlag(false)
        var restartFlags: [Bool] = []
        var grantedCallbackCount = 0

        let env = PermissionDragHelperEnvironment(
            now: { Date() },
            isSuppressedEnvironment: { false },
            isPermissionGranted: { _ in mainGranted.get() },
            windowSnapshot: {
                PermissionDragHelperWindowSnapshot(
                    target: PermissionDragHelperTarget(windowFrame: windowFrame, visibleFrame: visibleFrame),
                    hasModalWindow: false
                )
            },
            fallbackVisibleFrame: { visibleFrame },
            openSettingsURL: { _ in true },
            observeWorkspaceNotifications: false,
            scheduleTimers: false,
            waitingDelayAfterDrag: 5.0,
            closeDelayAfterGrant: 5.0,
            scheduleDelayed: { _, _ in },
            hidHelperBundleURL: { helperURL },
            checkHIDHelperReady: { restartIfDenied, completion in
                restartFlags.append(restartIfDenied)
                completion(helperReady.get())
            }
        )
        let controller = PermissionDragHelperController(environment: env)
        defer { controller.close(reason: "test_cleanup") }

        controller.present(
            pane: .inputMonitoring,
            source: .onboarding,
            settings: settings,
            onPermissionGranted: { grantedCallbackCount += 1 }
        )
        #expect(controller.cardItemBundleURLs == [helperURL, Bundle.main.bundleURL])
        #expect(controller.cardItemGrantedStates == [false, false])

        controller.handleDragStarted(itemIndex: 1)
        controller.handleDragEnded(accepted: false, itemIndex: 1)
        #expect(controller.cardPhase == .dragFailed)
        controller.handleDragStarted(itemIndex: 0)
        controller.handleDragEnded(accepted: false, itemIndex: 0)
        #expect(controller.cardPhase == .helperDragFailed)
        #expect(restartFlags.isEmpty)

        // Dragging slot 0 (Helper) requests a single restart-checked refresh.
        controller.handleDragStarted(itemIndex: 0)
        controller.handleDragEnded(accepted: true, itemIndex: 0)
        #expect(controller.cardPhase == .checking)

        helperReady.set(true)
        controller.pollPermission()
        try? await Task.sleep(for: .milliseconds(50))

        #expect(restartFlags == [true])
        #expect(controller.cardItemGrantedStates == [true, false])
        #expect(grantedCallbackCount == 0)
        #expect(controller.cardPhase == .idle)

        // Subsequent poll does NOT request restart again, and once Remote Buddy is granted it completes.
        mainGranted.set(true)
        controller.pollPermission()
        try? await Task.sleep(for: .milliseconds(50))

        #expect(restartFlags == [true, false])
        #expect(controller.cardItemGrantedStates == [true, true])
        #expect(grantedCallbackCount == 1)
        #expect(controller.cardPhase == .added)
    }

    @Test @MainActor func failedHelperDropInFallbackModeKeepsFinderButtonAvailable() {
        _ = NSApplication.shared
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let helperURL = URL(fileURLWithPath: "/Library/Application Support/RemoteBuddy/Remote Buddy HID Helper.app")
        let visibleFrame = CGRect(x: 0, y: 0, width: 1728, height: 1080)
        var currentTime = Date(timeIntervalSince1970: 2_000)
        var scheduledWork: [DispatchWorkItem] = []
        var openedSettingsCount = 0
        var revealedURLs: [URL] = []

        let env = PermissionDragHelperEnvironment(
            now: { currentTime },
            isSuppressedEnvironment: { false },
            isPermissionGranted: { _ in false },
            windowSnapshot: {
                PermissionDragHelperWindowSnapshot(
                    target: nil,
                    hasModalWindow: false,
                    isSystemSettingsRunning: false,
                    isSystemSettingsFrontmost: false,
                    isOwnAppFrontmost: true
                )
            },
            fallbackVisibleFrame: { visibleFrame },
            openSettingsURL: { _ in
                openedSettingsCount += 1
                return true
            },
            observeWorkspaceNotifications: false,
            scheduleTimers: false,
            waitingDelayAfterDrag: 0.05,
            closeDelayAfterGrant: 0.05,
            scheduleDelayed: { _, work in scheduledWork.append(work) },
            hidHelperBundleURL: { helperURL },
            checkHIDHelperReady: { _, completion in completion(false) },
            revealInFinder: { url in revealedURLs.append(url) }
        )
        let controller = PermissionDragHelperController(environment: env)
        defer { controller.close(reason: "test_cleanup") }

        controller.present(pane: .inputMonitoring, source: .settings, settings: settings)
        currentTime = currentTime.addingTimeInterval(PermissionDragHelperTiming.fallbackDelay + 0.1)
        controller.pollWindow()
        #expect(controller.cardPhase == .fallback)

        // Slot 0 (Helper) drop failure keeps .helperDragFailed ("Show Helper in Finder") without scheduling revert.
        controller.handleDragStarted(itemIndex: 0)
        controller.handleDragEnded(accepted: false, itemIndex: 0)
        #expect(controller.cardPhase == .helperDragFailed)
        #expect(scheduledWork.isEmpty)

        // Tapping the button in .helperDragFailed reveals the helper in Finder instead of reopening System Settings.
        #expect(controller.performCardReopenButtonClickForTesting())
        #expect(revealedURLs == [helperURL])
        #expect(openedSettingsCount == 0)

        // Slot 1 (main app) drop failure in fallback mode still schedules revert to .fallback.
        controller.handleDragStarted(itemIndex: 1)
        controller.handleDragEnded(accepted: false, itemIndex: 1)
        #expect(controller.cardPhase == .dragFailed)
        #expect(scheduledWork.count == 1)

        for work in scheduledWork where !work.isCancelled {
            work.perform()
        }
        #expect(controller.cardPhase == .fallback)
        #expect(controller.performCardReopenButtonClickForTesting())
        #expect(openedSettingsCount == 1)
    }

    @Test @MainActor func dualInputMonitoringResetsCheckingToIdleWhenMainAppGrantedFirst() async {
        _ = NSApplication.shared
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let helperURL = URL(fileURLWithPath: "/Library/Application Support/RemoteBuddy/Remote Buddy HID Helper.app")
        let visibleFrame = CGRect(x: 0, y: 0, width: 1728, height: 1080)
        let windowFrame = CGRect(x: 400, y: 300, width: 715, height: 700)
        let mainGranted = LockedFlag(false)

        let env = PermissionDragHelperEnvironment(
            now: { Date() },
            isSuppressedEnvironment: { false },
            isPermissionGranted: { _ in mainGranted.get() },
            windowSnapshot: {
                PermissionDragHelperWindowSnapshot(
                    target: PermissionDragHelperTarget(windowFrame: windowFrame, visibleFrame: visibleFrame),
                    hasModalWindow: false
                )
            },
            fallbackVisibleFrame: { visibleFrame },
            openSettingsURL: { _ in true },
            observeWorkspaceNotifications: false,
            scheduleTimers: false,
            waitingDelayAfterDrag: 5.0,
            closeDelayAfterGrant: 5.0,
            scheduleDelayed: { _, _ in },
            hidHelperBundleURL: { helperURL },
            checkHIDHelperReady: { _, completion in completion(false) }
        )
        let controller = PermissionDragHelperController(environment: env)
        defer { controller.close(reason: "test_cleanup") }

        controller.present(pane: .inputMonitoring, source: .settings, settings: settings)
        controller.handleDragStarted(itemIndex: 1)
        controller.handleDragEnded(accepted: true, itemIndex: 1)
        #expect(controller.cardPhase == .checking)

        // Main app transitions false -> true while helper is still ungranted: reset to .idle to show helperOnly hint.
        mainGranted.set(true)
        controller.pollPermission()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(controller.cardItemGrantedStates == [false, true])
        #expect(controller.cardPhase == .idle)

        // Subsequent helper drag while main app stays granted must remain in .checking.
        controller.handleDragStarted(itemIndex: 0)
        controller.handleDragEnded(accepted: true, itemIndex: 0)
        #expect(controller.cardPhase == .checking)
        controller.pollPermission()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(controller.cardPhase == .checking)
    }
}
