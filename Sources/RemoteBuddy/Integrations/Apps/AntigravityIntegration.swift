import AppKit
import Foundation

enum AntigravityIntegration {
    static let definition = AppIntegrationDefinition(
        integration: .antigravity,
        presetApplication: .antigravity,
        bundleIdentifier: "com.google.antigravity",
        title: "Antigravity",
        detailKey: "application_integration.antigravity.detail",
        focus: ComposerFocusProfile(
            verifiedExactRawLabels: ["message input"],
            specificHints: ["ask anything", "ask agent", "message agent", "agent input", "向 agent 提问"],
            supportsGenericControls: true
        ),
        defaultNativeVoice: AppNativeVoicePreset(
            shortcut: CustomKeyboardShortcut(keyCode: 46, modifierFlags: [.control], keyLabel: "M"),
            gestureMode: .toggle
        )
    )
}
