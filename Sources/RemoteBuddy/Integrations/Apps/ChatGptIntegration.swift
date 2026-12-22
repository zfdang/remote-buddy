import AppKit
import Foundation

enum ChatGptIntegration {
    static let definition = AppIntegrationDefinition(
        integration: .chatGPT,
        presetApplication: .chatGPT,
        bundleIdentifier: "com.openai.codex",
        foregroundBundleIdentifiers: ["com.openai.codex", "com.openai.chat"],
        launchBundleIdentifiers: ["com.openai.codex", "com.openai.chat"],
        title: "ChatGPT",
        detailKey: "application_integration.chatGPT.detail",
        focus: ComposerFocusProfile(
            specificHints: [
                "do anything", "work with chatgpt", "work with codex", "message chatgpt",
                "ask anything", "ask chatgpt", "询问任何问题", "询问 chatgpt"
            ]
        ),
        defaultNativeVoice: AppNativeVoicePreset(
            shortcut: CustomKeyboardShortcut(keyCode: 2, modifierFlags: [.command, .shift], keyLabel: "D"),
            gestureMode: .toggle
        )
    )
}
