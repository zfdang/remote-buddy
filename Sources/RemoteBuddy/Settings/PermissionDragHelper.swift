import AppKit
import CoreGraphics
import Foundation

enum PermissionDragHelperPane: String, Equatable, CaseIterable, Sendable {
    case inputMonitoring = "input_monitoring"
    case accessibility

    var systemSettingsPane: String {
        switch self {
        case .inputMonitoring:
            return "Privacy_ListenEvent"
        case .accessibility:
            return "Privacy_Accessibility"
        }
    }

    var hintLocalizationKey: String {
        switch self {
        case .inputMonitoring:
            return "permission.drag_helper.hint.input_monitoring"
        case .accessibility:
            return "permission.drag_helper.hint.accessibility"
        }
    }

    init?(privacyPane: String) {
        switch privacyPane {
        case "Privacy_ListenEvent":
            self = .inputMonitoring
        case "Privacy_Accessibility":
            self = .accessibility
        default:
            return nil
        }
    }

    init?(settingsURLString: String) {
        guard let components = URLComponents(string: settingsURLString),
              components.scheme == "x-apple.systempreferences",
              let query = components.query,
              let pane = PermissionDragHelperPane(privacyPane: query)
        else {
            return nil
        }
        self = pane
    }
}

enum PermissionDragHelperSource: String, Equatable, Sendable {
    case onboarding
    case settings
}

enum PermissionDragHelperPlacement: String, Equatable, Sendable {
    case belowList = "below_list"
    case sidecarRight = "sidecar_right"
    case sidecarLeft = "sidecar_left"
    case safeArea = "safe_area"
}

enum PermissionDragHelperGeometry {
    static let cardSize = CGSize(width: 318, height: 108)
    static let panelSize = CGSize(width: 330, height: 120)
    static let panelInset: CGFloat = 6
    static let listLeftOffset: CGFloat = 263
    static let listTopOffset: CGFloat = 105
    static let sidecarTopGap: CGFloat = 8
    static let cardTopOffset: CGFloat = 337
    static let sidecarGap: CGFloat = 16
    static let safeAreaMargin: CGFloat = 16
    static let visibleMargin: CGFloat = 8
}

enum PermissionDragHelperTiming {
    static let windowPollInterval: TimeInterval = 0.35
    static let permissionPollInterval: TimeInterval = 0.5
    static let fallbackDelay: TimeInterval = 2.5
    static let fallbackLifetime: TimeInterval = 30.0
    static let sessionTimeout: TimeInterval = 300.0
    static let waitingDelayAfterDrag: TimeInterval = 1.5
    static let closeDelayAfterGrant: TimeInterval = 0.8
    static let missingWindowCloseThreshold = 3
}

struct PermissionDragHelperPlacementResult: Equatable, Sendable {
    let cardOrigin: CGPoint
    let placement: PermissionDragHelperPlacement
}

enum PermissionDragHelperPlacementCalculator {
    /// `windowFrame` and `visibleFrame` are AppKit screen coordinates (bottom-left origin).
    ///
    /// The offsets are measured from the System Settings window frame. For Input Monitoring,
    /// the card tries to sit directly below the permission list first, then falls back to
    /// right sidecar, left sidecar, and finally the screen's bottom-right safe area.
    static func place(
        windowFrame: CGRect,
        visibleFrame: CGRect,
        pane: PermissionDragHelperPane
    ) -> PermissionDragHelperPlacementResult {
        let cardSize = PermissionDragHelperGeometry.cardSize
        let safe = visibleFrame.insetBy(
            dx: PermissionDragHelperGeometry.visibleMargin,
            dy: PermissionDragHelperGeometry.visibleMargin
        )
        func fits(_ origin: CGPoint) -> Bool {
            safe.contains(CGRect(origin: origin, size: cardSize))
        }

        let cardTop = windowFrame.maxY - PermissionDragHelperGeometry.cardTopOffset
        let cardY = cardTop - cardSize.height
        if pane == .inputMonitoring {
            let belowList = CGPoint(
                x: windowFrame.minX + PermissionDragHelperGeometry.listLeftOffset,
                y: cardY
            )
            if fits(belowList) {
                return PermissionDragHelperPlacementResult(
                    cardOrigin: belowList,
                    placement: .belowList
                )
            }
        }

        let sidecarTop = windowFrame.maxY
            - PermissionDragHelperGeometry.listTopOffset
            - PermissionDragHelperGeometry.sidecarTopGap
        let sidecarY = sidecarTop - cardSize.height
        let right = CGPoint(
            x: windowFrame.maxX + PermissionDragHelperGeometry.sidecarGap,
            y: sidecarY
        )
        if fits(right) {
            return PermissionDragHelperPlacementResult(cardOrigin: right, placement: .sidecarRight)
        }

        let left = CGPoint(
            x: windowFrame.minX - PermissionDragHelperGeometry.sidecarGap - cardSize.width,
            y: sidecarY
        )
        if fits(left) {
            return PermissionDragHelperPlacementResult(cardOrigin: left, placement: .sidecarLeft)
        }

        let safeOrigin = CGPoint(
            x: visibleFrame.maxX - PermissionDragHelperGeometry.safeAreaMargin - cardSize.width,
            y: visibleFrame.minY + PermissionDragHelperGeometry.safeAreaMargin
        )
        return PermissionDragHelperPlacementResult(cardOrigin: safeOrigin, placement: .safeArea)
    }

    static func panelOrigin(for cardOrigin: CGPoint) -> CGPoint {
        CGPoint(
            x: cardOrigin.x - PermissionDragHelperGeometry.panelInset,
            y: cardOrigin.y - PermissionDragHelperGeometry.panelInset
        )
    }
}

struct PermissionDragHelperTarget: Equatable {
    let windowFrame: CGRect
    let visibleFrame: CGRect
}

struct PermissionDragHelperWindowSnapshot: Equatable {
    let target: PermissionDragHelperTarget?
    let hasModalWindow: Bool
    let isSystemSettingsRunning: Bool
    let isSystemSettingsFrontmost: Bool
    let isOwnAppFrontmost: Bool

    init(
        target: PermissionDragHelperTarget?,
        hasModalWindow: Bool,
        isSystemSettingsRunning: Bool = true,
        isSystemSettingsFrontmost: Bool = true,
        isOwnAppFrontmost: Bool = false
    ) {
        self.target = target
        self.hasModalWindow = hasModalWindow
        self.isSystemSettingsRunning = isSystemSettingsRunning
        self.isSystemSettingsFrontmost = isSystemSettingsFrontmost
        self.isOwnAppFrontmost = isOwnAppFrontmost
    }
}

enum PermissionDragHelperWindowLocator {
    static let systemSettingsBundleIdentifier = "com.apple.systempreferences"

    private static let authAgentBundleIdentifiers: Set<String> = [
        "com.apple.SecurityAgent",
        "com.apple.LocalAuthentication.UIAgent",
        "com.apple.LocalAuthenticationRemoteUIHost",
        "com.apple.coreservices.uiagent",
    ]

    private static let authAgentOwnerNames: Set<String> = [
        "SecurityAgent",
        "CoreServicesUIAgent",
        "LocalAuthenticationRemoteUIHost",
    ]

    struct SettingsWindowCandidate: Equatable, Sendable {
        let frame: CGRect
        let layer: Int
    }

    static let minimumMainWindowDimension: CGFloat = 600
    static let minimumModalSheetWidth: CGFloat = 260
    static let minimumModalSheetHeight: CGFloat = 120
    static let minimumModalOverlapRatio: CGFloat = 0.5

    /// Evaluates System Settings windows in CG coordinates (top-left origin) to pick the
    /// primary window and detect attached modal sheets without false positives from small
    /// tooltips/popovers, high-layer menus, or non-overlapping auxiliary windows.
    static func analyzeWindows(
        settingsWindows: [SettingsWindowCandidate],
        hasVisibleAuthAgentWindow: Bool
    ) -> (mainWindowFrame: CGRect?, hasModalWindow: Bool) {
        let mainWindow = settingsWindows
            .filter {
                $0.layer == 0
                    && $0.frame.width >= minimumMainWindowDimension
                    && $0.frame.height >= minimumMainWindowDimension
            }
            .max(by: { $0.frame.area < $1.frame.area })

        guard let mainWindow else {
            return (nil, hasVisibleAuthAgentWindow)
        }

        if hasVisibleAuthAgentWindow {
            return (mainWindow.frame, true)
        }

        let mainFrame = mainWindow.frame
        let modalLayerMax = Int(CGWindowLevelForKey(.modalPanelWindow))
        var skippedMain = false

        for candidate in settingsWindows {
            if !skippedMain, candidate == mainWindow {
                skippedMain = true
                continue
            }
            guard candidate.layer >= 0, candidate.layer <= modalLayerMax else {
                continue
            }
            let frame = candidate.frame
            guard frame.width >= minimumModalSheetWidth,
                  frame.height >= minimumModalSheetHeight,
                  frame.area > 0
            else {
                continue
            }
            let intersection = mainFrame.intersection(frame)
            guard !intersection.isNull, !intersection.isEmpty else {
                continue
            }
            if intersection.area / frame.area >= minimumModalOverlapRatio {
                return (mainFrame, true)
            }
        }

        return (mainFrame, false)
    }

    /// Locates the System Settings window by bundle identifier PID (locale-independent)
    /// and detects active system authentication dialogs / modal sheets so the floating card
    /// hides whenever System Settings is covered by an auth prompt or loses foreground focus.
    @MainActor
    static func snapshot() -> PermissionDragHelperWindowSnapshot {
        let runningSettingsApps = NSRunningApplication.runningApplications(
            withBundleIdentifier: systemSettingsBundleIdentifier
        )
        let settingsPIDs = Set(runningSettingsApps.map(\.processIdentifier))
        let isSettingsRunning = !settingsPIDs.isEmpty

        let frontmostBundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let isSettingsFrontmost = frontmostBundleID == systemSettingsBundleIdentifier
        let isOwnAppFrontmost = frontmostBundleID != nil
            && frontmostBundleID == Bundle.main.bundleIdentifier
        let isAuthAgentFrontmost = frontmostBundleID.map {
            authAgentBundleIdentifiers.contains($0)
        } ?? false

        guard isSettingsRunning else {
            return PermissionDragHelperWindowSnapshot(
                target: nil,
                hasModalWindow: isAuthAgentFrontmost,
                isSystemSettingsRunning: false,
                isSystemSettingsFrontmost: false,
                isOwnAppFrontmost: isOwnAppFrontmost
            )
        }

        guard let windows = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return PermissionDragHelperWindowSnapshot(
                target: nil,
                hasModalWindow: isAuthAgentFrontmost,
                isSystemSettingsRunning: true,
                isSystemSettingsFrontmost: isSettingsFrontmost,
                isOwnAppFrontmost: isOwnAppFrontmost
            )
        }

        var settingsWindows: [SettingsWindowCandidate] = []
        var hasVisibleAuthAgentWindow = isAuthAgentFrontmost

        for window in windows {
            let ownerPID = (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value
            let ownerName = window[kCGWindowOwnerName as String] as? String ?? ""
            let layer = (window[kCGWindowLayer as String] as? NSNumber)?.intValue ?? -1
            let alpha = (window[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1.0
            guard alpha > 0,
                  let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  let x = (bounds["X"] as? NSNumber)?.doubleValue,
                  let y = (bounds["Y"] as? NSNumber)?.doubleValue,
                  let width = (bounds["Width"] as? NSNumber)?.doubleValue,
                  let height = (bounds["Height"] as? NSNumber)?.doubleValue,
                  width >= 100,
                  height >= 100
            else {
                continue
            }

            if authAgentOwnerNames.contains(ownerName), layer >= 0 {
                hasVisibleAuthAgentWindow = true
                continue
            }

            guard let ownerPID, settingsPIDs.contains(ownerPID), layer >= 0 else { continue }
            settingsWindows.append(
                SettingsWindowCandidate(
                    frame: CGRect(x: x, y: y, width: width, height: height),
                    layer: layer
                )
            )
        }

        let analysis = analyzeWindows(
            settingsWindows: settingsWindows,
            hasVisibleAuthAgentWindow: hasVisibleAuthAgentWindow
        )
        let hasModalWindow = analysis.hasModalWindow

        guard let cgFrame = analysis.mainWindowFrame else {
            return PermissionDragHelperWindowSnapshot(
                target: nil,
                hasModalWindow: hasModalWindow,
                isSystemSettingsRunning: true,
                isSystemSettingsFrontmost: isSettingsFrontmost,
                isOwnAppFrontmost: isOwnAppFrontmost
            )
        }

        // CGWindowList uses the primary display's top-left origin; AppKit uses bottom-left.
        let primaryHeight = NSScreen.screens.first?.frame.maxY ?? 0
        let windowFrame = CGRect(
            x: cgFrame.minX,
            y: primaryHeight - cgFrame.maxY,
            width: cgFrame.width,
            height: cgFrame.height
        )
        let screen = NSScreen.screens.max { lhs, rhs in
            lhs.frame.intersection(windowFrame).area
                < rhs.frame.intersection(windowFrame).area
        } ?? NSScreen.main
        guard let screen else {
            return PermissionDragHelperWindowSnapshot(
                target: nil,
                hasModalWindow: hasModalWindow,
                isSystemSettingsRunning: true,
                isSystemSettingsFrontmost: isSettingsFrontmost,
                isOwnAppFrontmost: isOwnAppFrontmost
            )
        }
        return PermissionDragHelperWindowSnapshot(
            target: PermissionDragHelperTarget(
                windowFrame: windowFrame,
                visibleFrame: screen.visibleFrame
            ),
            hasModalWindow: hasModalWindow,
            isSystemSettingsRunning: true,
            isSystemSettingsFrontmost: isSettingsFrontmost,
            isOwnAppFrontmost: isOwnAppFrontmost
        )
    }
}

private extension CGRect {
    var area: CGFloat {
        guard !isNull, !isEmpty else { return 0 }
        return width * height
    }
}

struct PermissionDragHelperCopy: Equatable {
    let product: String
    let drag: String
    let hint: String
    let idle: String
    let checking: String
    let waiting: String
    let added: String
    let dragFailed: String
    let reopen: String
    let close: String
    let accessibilityLabel: String

    @MainActor
    init(localization: LocalizationStore, pane: PermissionDragHelperPane) {
        product = localization.text("app.name")
        drag = localization.text("permission.drag_helper.drag")
        hint = localization.text(pane.hintLocalizationKey)
        idle = localization.text("permission.drag_helper.idle")
        checking = localization.text("permission.drag_helper.checking")
        waiting = localization.text("permission.drag_helper.waiting")
        added = localization.text("permission.drag_helper.added")
        dragFailed = localization.text("permission.drag_helper.drag_failed")
        reopen = localization.text("permission.drag_helper.reopen")
        close = localization.text("common.action.close")
        accessibilityLabel = localization.text("permission.drag_helper.accessibility_label")
    }
}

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
                return KeyboardInjector.isAccessibilityTrusted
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
        closeDelayAfterGrant: PermissionDragHelperTiming.closeDelayAfterGrant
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

    var hasActiveSession: Bool {
        panel != nil
    }

    var hasActiveTimers: Bool {
        (windowPollTimer?.isValid ?? false) || (permissionPollTimer?.isValid ?? false)
    }

    init(environment: PermissionDragHelperEnvironment = .live) {
        self.environment = environment
    }

    func present(
        pane: PermissionDragHelperPane,
        source: PermissionDragHelperSource,
        settings: AppSettings,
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

        // Keep System Settings links clickable after authorization, but omit the drag card
        // once permission is already granted so the UI is not misleading.
        if environment.isPermissionGranted(pane) {
            log("action=skipped result=already_granted pane=\(pane.rawValue) source=\(source.rawValue)")
            return
        }

        let localization = LocalizationStore(settings: settings)
        let copy = PermissionDragHelperCopy(localization: localization, pane: pane)
        let bundleURL = Bundle.main.bundleURL
        let newGeneration = UUID()
        let now = environment.now()
        generation = newGeneration
        dragGeneration = UUID()
        activePane = pane
        self.source = source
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
            bundleURL: bundleURL,
            copy: copy,
            onClose: { [weak self] in
                guard let self, self.generation == newGeneration else { return }
                self.close(reason: "close_button")
            },
            onDragStarted: { [weak self] in
                guard let self, self.generation == newGeneration else { return }
                self.handleDragStarted()
            },
            onDragEnded: { [weak self] accepted in
                guard let self, self.generation == newGeneration else { return }
                self.handleDragEnded(accepted: accepted)
            },
            onReopen: { [weak self] in
                guard let self, self.generation == newGeneration else { return }
                self.reopenSettings()
            }
        )
        let panel = makePanel(cardView: card)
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

    private func makePanel(cardView: PermissionDragCardView) -> NSPanel {
        let size = PermissionDragHelperGeometry.panelSize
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
            width: PermissionDragHelperGeometry.cardSize.width,
            height: PermissionDragHelperGeometry.cardSize.height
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
                pane: pane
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
        let safeOrigin = CGPoint(
            x: visibleFrame.maxX - PermissionDragHelperGeometry.safeAreaMargin
                - PermissionDragHelperGeometry.cardSize.width,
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
        DispatchQueue.main.asyncAfter(
            deadline: .now() + environment.closeDelayAfterGrant,
            execute: work
        )
    }

    func handleDragStarted() {
        guard let pane = activePane else { return }
        isDragging = true
        dragGeneration = UUID()
        waitingWorkItem?.cancel()
        waitingWorkItem = nil
        cardView?.setState(.idle)
        log("action=drag_started pane=\(pane.rawValue) source=\(source.rawValue)")
    }

    func handleDragEnded(accepted: Bool) {
        guard let pane = activePane else { return }
        isDragging = false
        waitingWorkItem?.cancel()
        waitingWorkItem = nil

        if accepted {
            log("action=drag_ended result=accepted pane=\(pane.rawValue) source=\(source.rawValue)")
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
            DispatchQueue.main.asyncAfter(
                deadline: .now() + environment.waitingDelayAfterDrag,
                execute: work
            )
        } else {
            dragGeneration = UUID()
            log(
                "action=drag_failed reason=drop_cancelled pane=\(pane.rawValue) "
                    + "source=\(source.rawValue)"
            )
            cardView?.setState(.dragFailed)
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

    private func log(_ message: String) {
        AppLogger.shared.write("PERMISSION_HELPER \(message)")
    }
}
