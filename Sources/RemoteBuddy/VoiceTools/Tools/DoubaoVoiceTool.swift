import Foundation

enum DoubaoVoiceTool {
    static let descriptor = VoiceToolDescriptor(
        tool: .doubao,
        iconSystemName: "quote.bubble.fill",
        preferredInputSourceID: "com.bytedance.inputmethod.doubaoime.pinyin",
        supportedModes: [.hold, .toggle],
        defaultShortcutByMode: [.hold: .suggestedShortcut, .toggle: .rightCommand],
        recommendedMode: .hold,
        installationProbe: .inputSource,
        evidenceState: .verified,
        requiresGlobalVoiceConfirmation: true,
        bypassInputSourceSwitchTitleKey: "settings.integration.bypass_switch_title.doubao",
        bypassInputSourceSwitchDetailKey: "settings.integration.bypass_switch_detail.doubao",
        guideSteps: [
            VoiceToolGuideStepSpec(
                id: 1,
                titleKey: "onboarding.voice_tool.guide.select_doubao",
                content: .screenshot(VoiceToolGuideScreenshot(resourceName: "doubao-menu"))
            ),
            VoiceToolGuideStepSpec(
                id: 2,
                titleKey: "onboarding.voice_tool.guide.configure_doubao",
                content: .screenshot(VoiceToolGuideScreenshot(
                    resourceName: "doubao-settings",
                    shortcutCallout: OnboardingGuideScreenshotShortcutCallout(trailingX: 0.795, centerY: 0.236),
                    shortcutNotice: .configureShortcut
                ))
            ),
        ],
        microphoneGuideScreenshotResourceName: "doubao-input-microphone",
        supplementalLink: VoiceToolSupplementalLink(
            style: .installWhenMissing,
            probeID: "voice-tool.doubao.install",
            linkTitleKey: "onboarding.voice_tool.doubao.install",
            installDetailKey: "onboarding.voice_tool.doubao.install_detail",
            destination: { _ in AppLinks.doubaoInputMethod }
        )
    )
}
