import Foundation

enum WeChatIntegration {
    static let definition = AppIntegrationDefinition(
        integration: .weChat,
        presetApplication: .weChat,
        bundleIdentifier: "com.tencent.xinWeChat",
        title: "WeChat",
        titleLocalizationKey: "application.wechat",
        detailKey: "application_integration.weChat.detail",
        focus: ComposerFocusProfile(
            // Verified in the live WeChat accessibility tree; other text fields must not win.
            exactComposerIdentifier: "chat_input_field",
            specificHints: ["message", "输入", "编辑消息"]
        )
    )
}
