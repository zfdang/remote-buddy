import AppKit
import Foundation

enum ChatGptIntegration {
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
            ],
            // AX-only metadata evidence: matches the prompt textarea by identifier or
            // exact normalized label without inspecting the draft's value, and never
            // authorizes the click fallback (that stays gated on verified evidence).
            metadataComposerIdentifiers: ["prompt-textarea"],
            metadataComposerLabels: [
                "詢問任何問題", "詢問 chatgpt", "輸入訊息", "傳送訊息",
                "與 codex 協作", "與 chatgpt 協作", "与 codex 协作", "与 chatgpt 协作",
                "ask a follow-up", "提出後續問題", "提出后续问题"
            ],
            supportsGenericControls: true,
            layoutPolicy: .chatComposer
        ),
        defaultNativeVoice: AppNativeVoicePreset(
            shortcut: CustomKeyboardShortcut(keyCode: 2, modifierFlags: [.command, .shift], keyLabel: "D"),
            gestureMode: .toggle
        )
    )
}
