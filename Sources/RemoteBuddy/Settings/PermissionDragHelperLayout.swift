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

struct PermissionDragItem: Equatable, Sendable {
    let id: String
    let bundleURL: URL
    let subtitle: String
    var isGranted: Bool
}

enum PermissionDragHelperGeometry {
    static let cardSize = CGSize(width: 318, height: 98)
    static let panelSize = CGSize(width: 330, height: 110)
    static let panelInset: CGFloat = 6
    static let slotHeight: CGFloat = 54
    static let slotSpacing: CGFloat = 8
    static let listLeftOffset: CGFloat = 263
    static let listTopOffset: CGFloat = 105
    static let sidecarTopGap: CGFloat = 8
    static let cardTopOffset: CGFloat = 337
    static let sidecarGap: CGFloat = 16
    static let safeAreaMargin: CGFloat = 16
    static let visibleMargin: CGFloat = 8

    static func cardSize(forItemCount count: Int) -> CGSize {
        let extraSlots = CGFloat(max(1, count) - 1)
        return CGSize(
            width: cardSize.width,
            height: cardSize.height + extraSlots * (slotHeight + slotSpacing)
        )
    }

    static func panelSize(forItemCount count: Int) -> CGSize {
        let size = cardSize(forItemCount: count)
        return CGSize(
            width: size.width + panelInset * 2,
            height: size.height + panelInset * 2
        )
    }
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
        pane: PermissionDragHelperPane,
        cardSize: CGSize = PermissionDragHelperGeometry.cardSize
    ) -> PermissionDragHelperPlacementResult {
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

    // Defensive fallback for XPC UI hosts that may not appear in runningApplications(withBundleIdentifier:).
    private static let authAgentOwnerNames: Set<String> = [
        "SecurityAgent",
        "CoreServicesUIAgent",
        "LocalAuthenticationUIAgent",
        "LocalAuthenticationRemoteUIHost",
    ]

    struct SettingsWindowCandidate: Equatable, Sendable {
        let frame: CGRect
        let layer: Int
    }

    static let minimumMainWindowWidth: CGFloat = 550
    static let minimumMainWindowHeight: CGFloat = 450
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
                    && $0.frame.width >= minimumMainWindowWidth
                    && $0.frame.height >= minimumMainWindowHeight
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

        let authAgentPIDs = Set(
            authAgentBundleIdentifiers.flatMap { bundleID in
                NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                    .map(\.processIdentifier)
            }
        )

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

            if layer >= 0,
               (ownerPID.map { authAgentPIDs.contains($0) } ?? false)
               || authAgentOwnerNames.contains(ownerName) {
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
    let hint: String
    let checking: String
    let waiting: String
    let added: String
    let helperOnly: String
    let appOnly: String
    let showHelper: String
    let dragFailed: String
    let reopen: String
    let close: String
    let accessibilityLabel: String

    @MainActor
    init(
        localization: LocalizationStore,
        pane: PermissionDragHelperPane,
        isDualInputMonitoring: Bool = false
    ) {
        product = localization.text("app.name")
        if pane == .inputMonitoring && isDualInputMonitoring {
            hint = localization.text("permission.drag_helper.hint.input_monitoring_both")
        } else {
            hint = localization.text(pane.hintLocalizationKey)
        }
        checking = localization.text("permission.drag_helper.checking")
        waiting = localization.text("permission.drag_helper.waiting")
        added = localization.text("permission.drag_helper.added")
        helperOnly = localization.text("permission.drag_helper.hint.helper_only")
        appOnly = localization.text("permission.drag_helper.hint.app_only")
        showHelper = localization.text("permission.drag_helper.finder")
        dragFailed = localization.text("permission.drag_helper.drag_failed")
        reopen = localization.text("permission.drag_helper.reopen")
        close = localization.text("common.action.close")
        accessibilityLabel = localization.text("permission.drag_helper.accessibility_label")
    }
}
