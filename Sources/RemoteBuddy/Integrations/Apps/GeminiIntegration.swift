import Foundation

enum GeminiIntegration {
    static let definition = AppIntegrationDefinition(
        integration: .gemini,
        presetApplication: .gemini,
        bundleIdentifier: "com.google.GeminiMacOS",
        title: "Gemini",
        detailKey: "application_integration.gemini.detail",
        focus: ComposerFocusProfile(
            // Strings taken from Gemini.app v1.159.5.1849 (en / zh_CN / zh_TW):
            //   - `UserInputPlaceholderStandardModeConcise` / `VegaComposerPlaceholder` /
            //     `CANVAS_COCREATION_PLACEHOLDER` ("Ask Gemini", "问问 Gemini", "問問 Gemini")
            //   - `CHAT_INPUT_DESCRIBE_TASK_PLACEHOLDER`
            //     ("Describe a task", "描述任务", "說明要執行的任務")
            //   - `CHAT_INPUT_HELP` / `CHAT_INPUT_HELP_WITH_MENTIONS` prefixes
            //     ("Enter your prompt for Gemini", "输入给 Gemini 的提示", "輸入要給 Gemini 的提示詞")
            verifiedTextAreaLabels: [
                "ask gemini",
                "问问 gemini",
                "問問 gemini",
                "what's next?",
                "describe a task",
                "描述任务",
                "說明要執行的任務"
            ],
            verifiedTextAreaLabelPrefixes: [
                "enter your prompt for gemini",
                "输入给 gemini 的提示",
                "輸入要給 gemini 的提示詞"
            ],
            verifiedOnly: true,
            supportsGenericControls: true,
            layoutPolicy: .chatComposer
        )
    )
}
