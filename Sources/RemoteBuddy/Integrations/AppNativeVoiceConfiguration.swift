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
    /// When `nil` while `isEnabled` is `true`, audio streams directly to `Remote Buddy Mic`
    /// without emitting any keyboard shortcut.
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

    var usesToggleShortcut: Bool {
        isEnabled && voiceKeyMode != nil && gestureMode == .toggle
    }

    var usesHoldShortcut: Bool {
        isEnabled && voiceKeyMode != nil && gestureMode == .hold
    }

    var usesAudioOnly: Bool {
        isEnabled && voiceKeyMode == nil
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
    case globalVoiceTool(mode: VoiceKeyMode, tapModeEnabled: Bool)
    case appNativeVoice(
        integrationName: String,
        bundleIdentifier: String,
        pid: pid_t,
        keyMode: VoiceKeyMode?,
        gestureMode: AppNativeVoiceGestureMode
    )

    var isAppNative: Bool {
        if case .appNativeVoice = self { return true }
        return false
    }

    var usesTapMode: Bool {
        switch self {
        case let .globalVoiceTool(_, tapModeEnabled):
            return tapModeEnabled
        case let .appNativeVoice(_, _, _, keyMode, gestureMode):
            return keyMode != nil && gestureMode == .toggle
        }
    }

    var usesHoldMode: Bool {
        switch self {
        case let .globalVoiceTool(_, tapModeEnabled):
            return !tapModeEnabled
        case let .appNativeVoice(_, _, _, keyMode, gestureMode):
            return keyMode != nil && gestureMode == .hold
        }
    }

    var usesAudioOnly: Bool {
        switch self {
        case .globalVoiceTool:
            return false
        case let .appNativeVoice(_, _, _, keyMode, _):
            return keyMode == nil
        }
    }

    var voiceKeyMode: VoiceKeyMode? {
        switch self {
        case let .globalVoiceTool(mode, _):
            return mode
        case let .appNativeVoice(_, _, _, keyMode, _):
            return keyMode
        }
    }

    var pinnedApplicationTarget: ApplicationIntegrationController.VoiceInputTarget? {
        switch self {
        case .globalVoiceTool:
            return nil
        case let .appNativeVoice(_, bundleIdentifier, pid, _, _):
            return ApplicationIntegrationController.VoiceInputTarget(
                bundleIdentifier: bundleIdentifier,
                pid: pid
            )
        }
    }

    var diagnosticDescription: String {
        switch self {
        case let .globalVoiceTool(mode, tapModeEnabled):
            return "global(mode=\(mode.rawValue),tap=\(tapModeEnabled))"
        case let .appNativeVoice(_, bundleIdentifier, _, keyMode, gestureMode):
            let trigger = keyMode?.rawValue ?? "audio_only"
            return "app_native(bundle=\(bundleIdentifier),trigger=\(trigger),gesture=\(gestureMode.rawValue))"
        }
    }
}
