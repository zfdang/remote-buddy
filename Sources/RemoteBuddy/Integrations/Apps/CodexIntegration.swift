import AppKit
import Foundation

enum CodexIntegration {
    static let definition = AppIntegrationDefinition(
        integration: .codex,
        presetApplication: .codex,
        bundleIdentifier: "com.openai.codex",
        title: "Codex",
        detailKey: "application_integration.codex.detail",
        focus: ComposerFocusProfile(
            specificHints: [
                "work with codex", "do anything", "ask anything", "message codex", "询问任何问题"
            ]
        ),
        defaultNativeVoice: AppNativeVoicePreset(
            shortcut: CustomKeyboardShortcut(keyCode: 2, modifierFlags: [.command, .shift], keyLabel: "D"),
            gestureMode: .toggle
        )
    )
}
