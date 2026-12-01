import Foundation

enum SetupPermissionKind: String, CaseIterable, Identifiable {
    case bluetooth
    case accessibility
    case inputMonitoring
    case postEvent

    var id: String { rawValue }

    /// Input monitoring triggers an automatic relaunch on macOS. Keeping it
    /// before the global shortcut row lets that relaunch refresh the
    /// post-event status, which otherwise stays stale until a manual restart.
    static let displayOrder: [Self] = [.bluetooth, .accessibility, .inputMonitoring, .postEvent]
}

enum KeyboardPermissionSettings {
    case sharedAccessibility
    case sharedDeviceControl
    case split

    static var current: Self {
        resolve(
            version: ProcessInfo.processInfo.operatingSystemVersion,
            build: FirstUseDiagnosticSnapshot.systemBuild
        )
    }

    static func resolve(version: OperatingSystemVersion, build: String) -> Self {
        if version.majorVersion < 27 { return .sharedAccessibility }
        // macOS 27.3 beta 1 shares the product version with beta 2.
        let normalizedBuild = build.trimmingCharacters(in: .whitespacesAndNewlines)
        if version.majorVersion == 27,
           version.minorVersion < 3
            || normalizedBuild.caseInsensitiveCompare("26C5035r") == .orderedSame {
            return .sharedDeviceControl
        }
        return .split
    }

    var accessibilityTitleKey: String {
        switch self {
        case .sharedAccessibility: "permission.accessibility.title"
        case .sharedDeviceControl: "permission.accessibility.device_control.title"
        case .split: "permission.accessibility.split.title"
        }
    }

    var postEventSettingsURL: String {
        switch self {
        case .sharedAccessibility, .sharedDeviceControl:
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        case .split:
            // Open the parent pane. Apple does not document a link to the subpane.
            "x-apple.systempreferences:com.apple.preference.security?Privacy"
        }
    }

    /// Before macOS 27.3 beta 2 the keyboard permissions share one privacy
    /// pane, so the row should say that sending shortcuts uses it too. The
    /// split configuration grants keystrokes through a separate override.
    var accessibilityDetailKey: String {
        switch self {
        case .sharedAccessibility, .sharedDeviceControl: "permission.accessibility.description.shared"
        case .split: "permission.accessibility.description"
        }
    }

    var postEventSetupDetailKey: String {
        switch self {
        case .sharedAccessibility: "permission.post_event.setup.accessibility"
        case .sharedDeviceControl: "permission.post_event.setup.device_control"
        case .split: "permission.post_event.setup.split"
        }
    }
}
