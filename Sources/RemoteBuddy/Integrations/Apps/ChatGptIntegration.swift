import AppKit
import Foundation

enum ChatGptIntegration {
    private static let composerLabels: Set<String> = [
        "詢問任何問題", "詢問 chatgpt", "輸入訊息", "傳送訊息",
        "與 codex 協作", "與 chatgpt 協作", "与 codex 协作", "与 chatgpt 协作",
        "ask a follow-up", "提出後續問題", "提出后续问题"
    ]

    // AX-only evidence: do not grant click fallback or inspect the draft's value.
    static func matchesComposerMetadata(_ field: KeyboardInjector.AccessibilityTextCandidate) -> Bool {
        guard field.role == "AXTextArea" else { return false }
        if field.identifier == "prompt-textarea" { return true }
        return [field.title, field.description, field.help, field.placeholder].contains {
            composerLabels.contains(AppIntegrationCatalog.normalizedLabel($0))
        }
    }

    static let definition = AppIntegrationDefinition(
        integration: .chatGPT,
        presetApplication: .chatGPT,
        bundleIdentifier: "com.openai.codex",
        foregroundBundleIdentifiers: ["com.openai.codex", "com.openai.chat"],
        launchBundleIdentifiers: ["com.openai.chat", "com.openai.codex"],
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
