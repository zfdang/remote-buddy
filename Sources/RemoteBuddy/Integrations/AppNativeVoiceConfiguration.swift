import AppKit
import Foundation

enum AppFocusMode: String, Codable, CaseIterable, Equatable, Sendable {
    case off
    case builtIn
    case custom
}

enum AppNativeVoiceGestureMode: String, Codable, CaseIterable, Equatable, Sendable {
    case toggle
    case hold
}

struct AppNativeVoicePreset: Equatable, Sendable {
    let shortcut: CustomKeyboardShortcut
    let gestureMode: AppNativeVoiceGestureMode
}

struct AppNativeVoiceConfiguration: Codable, Equatable, Sendable {
    var isEnabled: Bool
    var shortcut: CustomKeyboardShortcut?
    var gestureMode: AppNativeVoiceGestureMode

    init(
        isEnabled: Bool = false,
        shortcut: CustomKeyboardShortcut? = nil,
        gestureMode: AppNativeVoiceGestureMode = .toggle
    ) {
        self.isEnabled = isEnabled
        self.shortcut = shortcut
        self.gestureMode = gestureMode
    }

    var voiceKeyMode: VoiceKeyMode? {
        shortcut.flatMap { VoiceKeyMode(configuredShortcut: $0) }
    }

    var isActive: Bool {
        isEnabled && voiceKeyMode != nil
    }

    var usesToggleShortcut: Bool {
        isActive && gestureMode == .toggle
    }

    var usesHoldShortcut: Bool {
        isActive && gestureMode == .hold
    }

    static func defaultFor(preset: AppNativeVoicePreset?) -> Self {
        Self(
            isEnabled: false,
            shortcut: preset?.shortcut,
            gestureMode: preset?.gestureMode ?? .toggle
        )
    }

    func normalizedForPersistence() -> Self {
        let validShortcut = shortcut.flatMap { candidate in
            VoiceKeyMode(configuredShortcut: candidate) != nil ? candidate : nil
        }
        return Self(
            isEnabled: isEnabled,
            shortcut: validShortcut,
            gestureMode: gestureMode
        )
    }
}

enum ResolvedVoiceTarget: Equatable, Sendable {
    case globalVoiceTool(
        mode: VoiceKeyMode,
        tapModeEnabled: Bool,
        target: ApplicationIntegrationController.VoiceInputTarget? = nil
    )
    case appNativeVoice(
        integrationName: String,
        bundleIdentifier: String,
        pid: pid_t,
        keyMode: VoiceKeyMode,
        gestureMode: AppNativeVoiceGestureMode
    )

    var isAppNative: Bool {
        if case .appNativeVoice = self { return true }
        return false
    }

    var usesTapMode: Bool {
        switch self {
        case let .globalVoiceTool(_, tapModeEnabled, _):
            return tapModeEnabled
        case let .appNativeVoice(_, _, _, _, gestureMode):
            return gestureMode == .toggle
        }
    }

    var usesHoldMode: Bool {
        switch self {
        case let .globalVoiceTool(_, tapModeEnabled, _):
            return !tapModeEnabled
        case let .appNativeVoice(_, _, _, _, gestureMode):
            return gestureMode == .hold
        }
    }

    var voiceKeyMode: VoiceKeyMode {
        switch self {
        case let .globalVoiceTool(mode, _, _):
            return mode
        case let .appNativeVoice(_, _, _, keyMode, _):
            return keyMode
        }
    }

    var pinnedApplicationTarget: ApplicationIntegrationController.VoiceInputTarget? {
        switch self {
        case let .globalVoiceTool(_, _, target):
            return target
        case let .appNativeVoice(_, bundleIdentifier, pid, _, _):
            return ApplicationIntegrationController.VoiceInputTarget(
                bundleIdentifier: bundleIdentifier,
                pid: pid
            )
        }
    }

    var diagnosticDescription: String {
        switch self {
        case let .globalVoiceTool(mode, tapModeEnabled, _):
            return "global(mode=\(mode.rawValue),tap=\(tapModeEnabled))"
        case let .appNativeVoice(_, bundleIdentifier, _, keyMode, gestureMode):
            return "app_native(bundle=\(bundleIdentifier),trigger=\(keyMode.rawValue),gesture=\(gestureMode.rawValue))"
        }
    }
}
