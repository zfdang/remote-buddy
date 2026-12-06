import Foundation

enum WeixinVoiceTool {
    static let descriptor = VoiceToolDescriptor(
        tool: .weixin,
        iconSystemName: "message.fill",
        preferredInputSourceID: "com.tencent.inputmethod.wetype.pinyin",
        supportedModes: [.hold, .toggle],
        defaultShortcutByMode: [.hold: .suggestedShortcut, .toggle: .rightCommand],
        recommendedMode: .hold,
        installationProbe: .inputSource,
        evidenceState: .pending,
        bypassInputSourceSwitchTitleKey: "settings.integration.bypass_switch_title.weixin",
        bypassInputSourceSwitchDetailKey: "settings.integration.bypass_switch_detail.weixin",
        guideSteps: [
            VoiceToolGuideStepSpec(
                id: 1,
                titleKey: "onboarding.voice_tool.guide.select_weixin",
                content: .screenshot(VoiceToolGuideScreenshot(resourceName: "weixin-input-menu"))
            ),
            VoiceToolGuideStepSpec(
                id: 2,
                titleKey: "onboarding.voice_tool.guide.configure_weixin",
                content: .screenshot(VoiceToolGuideScreenshot(
                    resourceName: "weixin-input-settings",
                    shortcutCallout: OnboardingGuideScreenshotShortcutCallout(trailingX: 0.785, centerY: 0.317),
                    shortcutNotice: .configureShortcut
                ))
            ),
        ],
        microphoneGuideScreenshotResourceName: "weixin-input-microphone"
    )
}
