import AppKit
import CoreGraphics
import Foundation
import RemoteHIDHelperSupport

struct PermissionDragHelperEnvironment {
    var now: @MainActor () -> Date
    var isSuppressedEnvironment: @MainActor () -> Bool
    var isPermissionGranted: @Sendable (PermissionDragHelperPane) -> Bool
    var windowSnapshot: @MainActor () -> PermissionDragHelperWindowSnapshot
    var fallbackVisibleFrame: @MainActor () -> CGRect?
    var openSettingsURL: @MainActor (URL) -> Bool
    var observeWorkspaceNotifications: Bool
    var scheduleTimers: Bool
    var waitingDelayAfterDrag: TimeInterval
    var closeDelayAfterGrant: TimeInterval
    var scheduleDelayed: @MainActor (TimeInterval, DispatchWorkItem) -> Void = { delay, work in
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
    var hidHelperBundleURL: @MainActor () -> URL? = { nil }
    var checkHIDHelperReady: @MainActor (_ restartIfDenied: Bool, _ completion: @escaping @MainActor (Bool) -> Void) -> Void = { _, completion in
        completion(true)
    }
    var revealInFinder: @MainActor (URL) -> Void = { url in
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @MainActor
    static let live = PermissionDragHelperEnvironment(
        now: { Date() },
        isSuppressedEnvironment: {
            SettingsVisualRenderingPolicy.isScreenshotHarness || AppLogger.isTestProcess()
        },
        isPermissionGranted: { pane in
            switch pane {
            case .inputMonitoring:
                return HIDRemoteMonitor.isInputMonitoringGranted
            case .accessibility:
                return AccessibilityRevocationGuard.isAccessibilityTrustedUncached()
            }
        },
        windowSnapshot: { PermissionDragHelperWindowLocator.snapshot() },
        fallbackVisibleFrame: {
            let screen = NSScreen.screens.first(where: {
                $0.frame.contains(NSEvent.mouseLocation)
            }) ?? NSScreen.main
            return screen?.visibleFrame
        },
        openSettingsURL: { NSWorkspace.shared.open($0) },
        observeWorkspaceNotifications: true,
        scheduleTimers: true,
        waitingDelayAfterDrag: PermissionDragHelperTiming.waitingDelayAfterDrag,
        closeDelayAfterGrant: PermissionDragHelperTiming.closeDelayAfterGrant,
        hidHelperBundleURL: {
            guard RemoteHIDHelperClient.isHelperBundleInstalled() else { return nil }
            return URL(fileURLWithPath: RemoteHIDHelper.installedHelperBundlePath)
        },
        checkHIDHelperReady: { restartIfDenied, completion in
            RemoteHIDHelperClient.shared.refreshStatus(restartIfDenied: restartIfDenied) { status in
                completion(status.isReady)
            }
        }
    )
}

/// Owns a non-activating utility panel that surfaces the running `.app` bundle as a draggable
/// card beside the System Settings permission list so users can drag Remote Buddy directly
/// into Input Monitoring or Accessibility without browsing `/Applications`.
@MainActor
final class PermissionDragHelperController {
    static let shared = PermissionDragHelperController()

    private let environment: PermissionDragHelperEnvironment

    private var panel: NSPanel?
    private var cardView: PermissionDragCardView?
    private(set) var activePane: PermissionDragHelperPane?
    private var source: PermissionDragHelperSource = .settings
    private var onPermissionGranted: (() -> Void)?
    private var customPermissionCheck: (@MainActor (Bool, @escaping @MainActor (Bool) -> Void) -> Void)?
    private var pendingCustomRestartCheck = false
    private var isDualInputMonitoringSession = false
    private var currentCardItemCount = 1
    private var generation = UUID()
    private var dragGeneration = UUID()
    private var sessionStartedAt: Date?
    private var requestedAt: Date?
    private var fallbackEnteredAt: Date?
    private var windowFound = false
    private(set) var isShown = false
    private(set) var isPanelVisible = false
    private var fallback = false
    private var isDragging = false
    private var missingWindowPolls = 0
    private var hiddenForSystemModal = false
    private var hiddenForInactiveApp = false
    private var permissionGrantedHandled = false
    private var permissionQueryInFlight = false
    private var windowPollTimer: Timer?
    private var permissionPollTimer: Timer?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var closeWorkItem: DispatchWorkItem?
    private var waitingWorkItem: DispatchWorkItem?

    var cardPhase: PermissionDragCardView.CardPhase? {
        cardView?.phase
    }

    @discardableResult
    func performCardReopenButtonClickForTesting() -> Bool {
        guard let button = cardView?.reopenButton else { return false }
        _ = NSApplication.shared
        return button.sendAction(button.action, to: button.target)
    }

    var cardItemBundleURLs: [URL] {
        cardView?.itemBundleURLs ?? []
    }

    var cardItemGrantedStates: [Bool] {
        cardView?.itemGrantedStates ?? []
    }

    var hasActiveSession: Bool {
        panel != nil
    }

    var hasActiveTimers: Bool {
        (windowPollTimer?.isValid ?? false) || (permissionPollTimer?.isValid ?? false)
    }

    init(environment: PermissionDragHelperEnvironment = .live) {
        self.environment = environment
    }

    /// Opens a System Settings URL and either presents the drag helper for supported
    /// privacy panes or closes any stale helper when navigating elsewhere / failing to open.
    @discardableResult
    static func openSystemSettings(
        url: URL,
        source: PermissionDragHelperSource,
        settings: AppSettings,
        onPermissionGranted: (() -> Void)? = nil
    ) -> Bool {
        if PermissionDragHelperPane(settingsURLString: url.absoluteString) == .accessibility {
            AccessibilityRevocationGuard.shared.releaseAllActiveTaps(
                reason: "opening_accessibility_settings"
            )
        }
        guard NSWorkspace.shared.open(url) else {
            shared.close(reason: "open_settings_failed")
            return false
        }
        if let helperPane = PermissionDragHelperPane(settingsURLString: url.absoluteString) {
            shared.present(
                pane: helperPane,
                source: source,
                settings: settings,
                onPermissionGranted: onPermissionGranted
            )
        } else {
            shared.close(reason: "switched_to_other_pane")
        }
        return true
    }

    @discardableResult
    static func openSystemSettingsForHIDHelper(
        source: PermissionDragHelperSource,
        settings: AppSettings,
        onPermissionGranted: (() -> Void)? = nil
    ) -> Bool {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") else {
            return false
        }
        guard NSWorkspace.shared.open(url) else {
            shared.close(reason: "open_settings_failed")
            return false
        }
        shared.present(
            pane: .inputMonitoring,
            source: source,
            settings: settings,
            onPermissionGranted: onPermissionGranted
        )
        return true
    }

    func present(
        pane: PermissionDragHelperPane,
        source: PermissionDragHelperSource,
        settings: AppSettings,
        targetBundleURL: URL? = nil,
        customPermissionCheck: (@MainActor (Bool, @escaping @MainActor (Bool) -> Void) -> Void)? = nil,
        onPermissionGranted: (() -> Void)? = nil
    ) {
        guard !environment.isSuppressedEnvironment() else {
            return
        }

        // Always close any previous session first so switching to an already-granted
        // pane never leaves a stale helper for a different permission on screen.
        if panel != nil {
            close(reason: "replaced")
        }

        let dualHelperURL: URL? = (pane == .inputMonitoring && targetBundleURL == nil && customPermissionCheck == nil)
            ? environment.hidHelperBundleURL()
            : nil
        let dualMode = dualHelperURL != nil

        // Keep System Settings links clickable after authorization, but omit the drag card
        // once permission is already granted so the UI is not misleading.
        if !dualMode, customPermissionCheck == nil, environment.isPermissionGranted(pane) {
            log("action=skipped result=already_granted pane=\(pane.rawValue) source=\(source.rawValue)")
            return
        }

        let localization = LocalizationStore(settings: settings)
        let copy = PermissionDragHelperCopy(
            localization: localization,
            pane: pane,
            isDualInputMonitoring: dualMode
        )
        let items: [PermissionDragItem]
        if let dualHelperURL {
            items = [
                PermissionDragItem(
                    id: "hid_helper",
                    bundleURL: dualHelperURL,
                    subtitle: localization.text("permission.drag_helper.item.hid_helper"),
                    isGranted: false
                ),
                PermissionDragItem(
                    id: "main_app",
                    bundleURL: Bundle.main.bundleURL,
                    subtitle: localization.text("permission.drag_helper.item.main_app"),
                    isGranted: environment.isPermissionGranted(.inputMonitoring)
                ),
            ]
        } else {
            items = [
                PermissionDragItem(
                    id: "primary",
                    bundleURL: targetBundleURL ?? Bundle.main.bundleURL,
                    subtitle: copy.product,
                    isGranted: false
                ),
            ]
        }
        let newGeneration = UUID()
        let now = environment.now()
        generation = newGeneration
        dragGeneration = UUID()
        activePane = pane
        self.source = source
        self.customPermissionCheck = customPermissionCheck
        self.pendingCustomRestartCheck = false
        self.isDualInputMonitoringSession = dualMode
        self.currentCardItemCount = items.count
        self.onPermissionGranted = onPermissionGranted
        sessionStartedAt = now
        requestedAt = now
        fallbackEnteredAt = nil
        windowFound = false
        isShown = false
        isPanelVisible = false
        fallback = false
        isDragging = false
        hiddenForSystemModal = false
        hiddenForInactiveApp = false
        missingWindowPolls = 0
        permissionGrantedHandled = false
        permissionQueryInFlight = false

        let card = PermissionDragCardView(
            items: items,
            copy: copy,
            onClose: { [weak self] in
                guard let self, self.generation == newGeneration else { return }
                self.close(reason: "close_button")
            },
            onDragStarted: { [weak self] itemIndex in
                guard let self, self.generation == newGeneration else { return }
                self.handleDragStarted(itemIndex: itemIndex)
            },
            onDragEnded: { [weak self] itemIndex, accepted in
                guard let self, self.generation == newGeneration else { return }
                self.handleDragEnded(accepted: accepted, itemIndex: itemIndex)
            },
            onReopen: { [weak self] in
                guard let self, self.generation == newGeneration else { return }
                self.reopenSettings()
            },
            onRevealHelper: { [weak self] url in
                guard let self, self.generation == newGeneration else { return }
                self.revealHelperInFinder(url)
            }
        )
        let panel = makePanel(cardView: card, itemCount: items.count)
        self.panel = panel
        cardView = card

        log("action=requested pane=\(pane.rawValue) source=\(source.rawValue)")
        if environment.observeWorkspaceNotifications {
            installWorkspaceObservers()
        }
        if environment.scheduleTimers {
            startTimers()
        }
        pollWindow()
    }

    func close(reason: String) {
        guard panel != nil else { return }
        let paneToken = activePane?.rawValue ?? "unknown"
        let sourceToken = source.rawValue
        generation = UUID()
        dragGeneration = UUID()
        sessionStartedAt = nil
        requestedAt = nil
        fallbackEnteredAt = nil
        windowPollTimer?.invalidate()
        permissionPollTimer?.invalidate()
        windowPollTimer = nil
        permissionPollTimer = nil
        closeWorkItem?.cancel()
        waitingWorkItem?.cancel()
        closeWorkItem = nil
        waitingWorkItem = nil
        removeWorkspaceObservers()
        panel?.orderOut(nil)
        panel?.close()
        panel = nil
        cardView = nil
        activePane = nil
        customPermissionCheck = nil
        pendingCustomRestartCheck = false
        isDualInputMonitoringSession = false
        currentCardItemCount = 1
        onPermissionGranted = nil
        windowFound = false
        isShown = false
        isPanelVisible = false
        fallback = false
        isDragging = false
        hiddenForSystemModal = false
        hiddenForInactiveApp = false
        missingWindowPolls = 0
        permissionGrantedHandled = false
        permissionQueryInFlight = false
        log("action=closed reason=\(reason) pane=\(paneToken) source=\(sourceToken)")
    }

    private func makePanel(cardView: PermissionDragCardView, itemCount: Int) -> NSPanel {
        let cardSize = PermissionDragHelperGeometry.cardSize(forItemCount: itemCount)
        let size = PermissionDragHelperGeometry.panelSize(forItemCount: itemCount)
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = []
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.isMovableByWindowBackground = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.ignoresMouseEvents = false
        panel.becomesKeyOnlyIfNeeded = true

        let container = NSView(frame: NSRect(origin: .zero, size: size))
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.clear.cgColor
        cardView.frame = NSRect(
            x: PermissionDragHelperGeometry.panelInset,
            y: PermissionDragHelperGeometry.panelInset,
            width: cardSize.width,
            height: cardSize.height
        )
        cardView.autoresizingMask = []
        container.addSubview(cardView)
        panel.contentView = container
        return panel
    }

    private func startTimers() {
        let windowTimer = Timer(
            timeInterval: PermissionDragHelperTiming.windowPollInterval,
            repeats: true
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.pollWindow()
            }
        }
        RunLoop.main.add(windowTimer, forMode: .common)
        windowPollTimer = windowTimer

        let permissionTimer = Timer(
            timeInterval: PermissionDragHelperTiming.permissionPollInterval,
            repeats: true
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.pollPermission()
            }
        }
        RunLoop.main.add(permissionTimer, forMode: .common)
        permissionPollTimer = permissionTimer
        pollPermission()
    }

    private func installWorkspaceObservers() {
        let center = NSWorkspace.shared.notificationCenter
        let activateObserver = center.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.pollWindow()
            }
        }
        let terminateObserver = center.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let bundleID = (notification.userInfo?[NSWorkspace.applicationUserInfoKey]
                as? NSRunningApplication)?.bundleIdentifier
            guard bundleID == PermissionDragHelperWindowLocator.systemSettingsBundleIdentifier else {
                return
            }
            Task { @MainActor [weak self] in
                self?.close(reason: "settings_app_terminated")
            }
        }
        workspaceObservers = [activateObserver, terminateObserver]
    }

    private func removeWorkspaceObservers() {
        let center = NSWorkspace.shared.notificationCenter
        workspaceObservers.forEach(center.removeObserver)
        workspaceObservers.removeAll()
    }

    func pollWindow() {
        guard panel != nil, let pane = activePane else { return }
        let now = environment.now()

        if let sessionStartedAt,
           now.timeIntervalSince(sessionStartedAt) >= PermissionDragHelperTiming.sessionTimeout {
            close(reason: "session_timeout")
            return
        }

        if let fallbackEnteredAt,
           now.timeIntervalSince(fallbackEnteredAt) >= PermissionDragHelperTiming.fallbackLifetime {
            close(reason: "fallback_timeout")
            return
        }

        let snapshot = environment.windowSnapshot()

        if windowFound, !snapshot.isSystemSettingsRunning {
            close(reason: "settings_app_terminated")
            return
        }

        if snapshot.hasModalWindow {
            hideForSystemModal()
            return
        }

        if let target = snapshot.target {
            missingWindowPolls = 0
            windowFound = true
            fallbackEnteredAt = nil

            if !snapshot.isSystemSettingsFrontmost, !isDragging {
                hideForInactiveApp()
                return
            }

            let placement = PermissionDragHelperPlacementCalculator.place(
                windowFrame: target.windowFrame,
                visibleFrame: target.visibleFrame,
                pane: pane,
                cardSize: PermissionDragHelperGeometry.cardSize(forItemCount: currentCardItemCount)
            )
            show(
                cardOrigin: placement.cardOrigin,
                placement: placement.placement
            )
            return
        }

        if windowFound, isShown {
            missingWindowPolls += 1
            if missingWindowPolls >= PermissionDragHelperTiming.missingWindowCloseThreshold {
                close(reason: "settings_window_closed")
            }
            return
        }

        if fallback {
            if !snapshot.isSystemSettingsFrontmost && !snapshot.isOwnAppFrontmost && !isDragging {
                hideForInactiveApp()
            } else if hiddenForInactiveApp || hiddenForSystemModal {
                restorePanelVisibility(reason: hiddenForSystemModal ? "system_modal_cleared" : "app_reactivated")
            }
            return
        }

        guard !isShown, let requestedAt,
              now.timeIntervalSince(requestedAt) >= PermissionDragHelperTiming.fallbackDelay
        else {
            return
        }

        guard let visibleFrame = environment.fallbackVisibleFrame() else {
            return
        }

        fallbackEnteredAt = now
        let cardSize = PermissionDragHelperGeometry.cardSize(forItemCount: currentCardItemCount)
        let safeOrigin = CGPoint(
            x: visibleFrame.maxX - PermissionDragHelperGeometry.safeAreaMargin - cardSize.width,
            y: visibleFrame.minY + PermissionDragHelperGeometry.safeAreaMargin
        )
        show(cardOrigin: safeOrigin, placement: .safeArea)
        if !snapshot.isSystemSettingsFrontmost && !snapshot.isOwnAppFrontmost && !isDragging {
            hideForInactiveApp()
        }
    }

    private func hideForSystemModal() {
        guard isShown, !hiddenForSystemModal, let pane = activePane else { return }
        hiddenForSystemModal = true
        isPanelVisible = false
        panel?.orderOut(nil)
        log(
            "action=hidden reason=system_modal pane=\(pane.rawValue) "
                + "source=\(source.rawValue)"
        )
    }

    private func hideForInactiveApp() {
        guard isShown, !hiddenForInactiveApp, let pane = activePane else { return }
        hiddenForInactiveApp = true
        isPanelVisible = false
        panel?.orderOut(nil)
        log(
            "action=hidden reason=settings_inactive pane=\(pane.rawValue) "
                + "source=\(source.rawValue)"
        )
    }

    private func restorePanelVisibility(reason: String) {
        guard let panel, let pane = activePane else { return }
        hiddenForSystemModal = false
        hiddenForInactiveApp = false
        isPanelVisible = true
        panel.orderFrontRegardless()
        log(
            "action=shown reason=\(reason) pane=\(pane.rawValue) "
                + "source=\(source.rawValue)"
        )
    }

    private func show(cardOrigin: CGPoint, placement: PermissionDragHelperPlacement) {
        guard let panel, let pane = activePane else { return }
        let panelOrigin = PermissionDragHelperPlacementCalculator.panelOrigin(for: cardOrigin)
        let wasFallback = fallback
        fallback = placement == .safeArea
        panel.setFrameOrigin(panelOrigin)

        if !isShown {
            isShown = true
            isPanelVisible = true
            if fallback {
                cardView?.setState(.fallback)
            }
            panel.orderFrontRegardless()
            log(
                "action=shown pane=\(pane.rawValue) source=\(source.rawValue) "
                    + "placement=\(placement.rawValue)"
            )
        } else if hiddenForSystemModal || hiddenForInactiveApp {
            let reason = hiddenForSystemModal ? "system_modal_cleared" : "settings_reactivated"
            if wasFallback, !fallback, cardView?.phase == .fallback {
                cardView?.setState(.idle)
            }
            restorePanelVisibility(reason: reason)
        } else if wasFallback, !fallback {
            if cardView?.phase == .fallback {
                cardView?.setState(.idle)
            }
            log(
                "action=repositioned pane=\(pane.rawValue) source=\(source.rawValue) "
                    + "placement=\(placement.rawValue)"
            )
        }
    }

    func pollPermission() {
        guard panel != nil, let pane = activePane, !permissionQueryInFlight, !permissionGrantedHandled else {
            return
        }
        permissionQueryInFlight = true
        let queryGeneration = generation
        if isDualInputMonitoringSession {
            let restartHelper = pendingCustomRestartCheck
            pendingCustomRestartCheck = false
            let checkPermission = environment.isPermissionGranted
            environment.checkHIDHelperReady(restartHelper) { [weak self] helperReady in
                guard let self, self.generation == queryGeneration else { return }
                DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                    let mainGranted = checkPermission(.inputMonitoring)
                    Task { @MainActor [weak self] in
                        guard let self, self.generation == queryGeneration else { return }
                        self.permissionQueryInFlight = false
                        let previouslyMainGranted = self.cardView?.itemGrantedStates.count == 2
                            && self.cardView?.itemGrantedStates[1] == true
                        self.cardView?.updateItemGranted(at: 0, granted: helperReady)
                        self.cardView?.updateItemGranted(at: 1, granted: mainGranted)
                        if helperReady && mainGranted {
                            self.handleGranted()
                        } else if helperReady && !mainGranted,
                                  let phase = self.cardView?.phase,
                                  [.checking, .waiting, .helperDragFailed].contains(phase) {
                            self.waitingWorkItem?.cancel()
                            self.waitingWorkItem = nil
                            self.cardView?.setState(.idle)
                        } else if !helperReady && mainGranted && !previouslyMainGranted,
                                  let phase = self.cardView?.phase,
                                  [.checking, .waiting].contains(phase) {
                            self.waitingWorkItem?.cancel()
                            self.waitingWorkItem = nil
                            self.cardView?.setState(.idle)
                        }
                    }
                }
            }
            return
        }
        if let customPermissionCheck {
            let restartIfDenied = pendingCustomRestartCheck
            pendingCustomRestartCheck = false
            customPermissionCheck(restartIfDenied) { [weak self] granted in
                guard let self, self.generation == queryGeneration else { return }
                self.permissionQueryInFlight = false
                if granted {
                    self.handleGranted()
                }
            }
            return
        }
        let checkPermission = environment.isPermissionGranted
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let granted = checkPermission(pane)
            Task { @MainActor [weak self] in
                guard let self, self.generation == queryGeneration else { return }
                self.permissionQueryInFlight = false
                if granted {
                    self.handleGranted()
                }
            }
        }
    }

    private func handleGranted() {
        guard !permissionGrantedHandled, let pane = activePane else { return }
        permissionGrantedHandled = true
        waitingWorkItem?.cancel()
        waitingWorkItem = nil
        let grantGeneration = generation
        let paneToken = pane.rawValue
        log("action=permission_granted pane=\(paneToken) source=\(source.rawValue)")
        cardView?.setState(.added)
        onPermissionGranted?()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.generation == grantGeneration else { return }
            self.close(reason: "granted")
        }
        closeWorkItem = work
        environment.scheduleDelayed(environment.closeDelayAfterGrant, work)
    }

    func handleDragStarted(itemIndex: Int = 0) {
        guard let pane = activePane else { return }
        isDragging = true
        dragGeneration = UUID()
        waitingWorkItem?.cancel()
        waitingWorkItem = nil
        cardView?.setState(.idle)
        log("action=drag_started pane=\(pane.rawValue) item=\(itemIndex) source=\(source.rawValue)")
    }

    func handleDragEnded(accepted: Bool, itemIndex: Int = 0) {
        guard let pane = activePane else { return }
        isDragging = false
        waitingWorkItem?.cancel()
        waitingWorkItem = nil

        if accepted {
            if customPermissionCheck != nil || (isDualInputMonitoringSession && itemIndex == 0) {
                pendingCustomRestartCheck = true
            }
            log("action=drag_ended result=accepted pane=\(pane.rawValue) item=\(itemIndex) source=\(source.rawValue)")
            cardView?.setState(.checking)
            let waitGeneration = generation
            let currentDragGeneration = dragGeneration
            let work = DispatchWorkItem { [weak self] in
                guard let self,
                      self.generation == waitGeneration,
                      self.dragGeneration == currentDragGeneration,
                      !self.permissionGrantedHandled
                else {
                    return
                }
                self.cardView?.setState(.waiting)
            }
            waitingWorkItem = work
            environment.scheduleDelayed(environment.waitingDelayAfterDrag, work)
        } else {
            let currentDragGeneration = UUID()
            dragGeneration = currentDragGeneration
            log(
                "action=drag_failed reason=drop_cancelled item=\(itemIndex) pane=\(pane.rawValue) "
                    + "source=\(source.rawValue)"
            )
            let helperDrop = isDualInputMonitoringSession && itemIndex == 0
            cardView?.setState(helperDrop ? .helperDragFailed : .dragFailed)
            if fallback && !helperDrop {
                let waitGeneration = generation
                let work = DispatchWorkItem { [weak self] in
                    guard let self,
                          self.generation == waitGeneration,
                          self.dragGeneration == currentDragGeneration,
                          self.fallback,
                          !self.permissionGrantedHandled
                    else {
                        return
                    }
                    self.cardView?.setState(.fallback)
                }
                waitingWorkItem = work
                environment.scheduleDelayed(environment.waitingDelayAfterDrag, work)
            }
        }
    }

    func reopenSettings() {
        guard let pane = activePane,
              let url = URL(
                  string: "x-apple.systempreferences:com.apple.preference.security?"
                      + pane.systemSettingsPane
              )
        else {
            return
        }
        log("action=reopen_requested pane=\(pane.rawValue) source=\(source.rawValue)")
        if environment.openSettingsURL(url) {
            let now = environment.now()
            requestedAt = now
            fallbackEnteredAt = fallback ? now : nil
            missingWindowPolls = 0
        }
    }

    private func revealHelperInFinder(_ url: URL) {
        guard let pane = activePane else { return }
        log("action=reveal_helper_in_finder pane=\(pane.rawValue) source=\(source.rawValue)")
        environment.revealInFinder(url)
    }

    private func log(_ message: String) {
        AppLogger.shared.write("PERMISSION_HELPER \(message)")
    }
}
