import Foundation

enum ChatGptIntegration {
    static let definition = AppIntegrationDefinition(
        integration: .chatGPT,
        presetApplication: .chatGPT,
        bundleIdentifier: "com.openai.chat",
        title: "ChatGPT",
        detailKey: "application_integration.chatGPT.detail",
        focus: ComposerFocusProfile(
            specificHints: [
                "do anything", "work with chatgpt", "message chatgpt",
                "ask anything", "ask chatgpt", "询问任何问题", "询问 chatgpt"
            ]
        )
    )
}
