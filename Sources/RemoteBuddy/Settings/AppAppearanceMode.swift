import AppKit
import Foundation

/// User-selectable color appearance for Remote Buddy windows and panels.
enum AppAppearanceMode: String, CaseIterable, Codable, Identifiable {
    case system
    case light
    case dark

    var id: Self { self }

    var titleKey: String {
        switch self {
        case .system:
            return "about.preferences.appearance.system"
        case .light:
            return "about.preferences.appearance.light"
        case .dark:
            return "about.preferences.appearance.dark"
        }
    }

    var appKitAppearance: NSAppearance? {
        switch self {
        case .system:
            return nil
        case .light:
            return NSAppearance(named: .aqua)
        case .dark:
            return NSAppearance(named: .darkAqua)
        }
    }
}
