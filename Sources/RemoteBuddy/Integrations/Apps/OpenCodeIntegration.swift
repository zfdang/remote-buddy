import Foundation

enum OpenCodeIntegration {
    static let definition = AppIntegrationDefinition(
        integration: .openCode,
        bundleIdentifier: "ai.opencode.desktop",
        title: "OpenCode",
        detailKey: "application_integration.openCode.detail",
        focus: ComposerFocusProfile(
            // OpenCode also hosts file editors. Require a labeled prompt instead of guessing by position.
            verifiedTextAreaLabels: ["提示词", "提示詞", "Prompt"],
            verifiedOnly: true
        )
    )
}
