import Foundation

enum ChatterflyVoiceTool {
    static let descriptor = VoiceToolDescriptor(
        tool: .chatterfly,
        iconSystemName: "waveform",
        applicationBundleIdentifier: "com.tencent.inputmethod.chatterfly",
        // Global voice shortcuts work without changing the active input source.
        // Only hold-to-talk is integrated; onboarding still requires a real voice test.
        supportedModes: [.hold],
        defaultShortcutByMode: [.hold: .suggestedShortcut],
        recommendedMode: .hold,
        installationProbe: .applicationBundle,
        supportsNonTextConfirmation: true,
        nonTextConfirmationLabelKey: "onboarding.voice_test.non_text_confirm.chatterfly",
        requiresGlobalVoiceConfirmation: true,
        guideSteps: [
            VoiceToolGuideStepSpec(
                id: 1,
                titleKey: "onboarding.voice_tool.guide.open_chatterfly",
                content: .instruction(
                    systemImage: "waveform",
                    detailKey: "onboarding.voice_tool.guide.open_chatterfly.detail"
                )
            ),
            VoiceToolGuideStepSpec(
                id: 2,
                titleKey: "onboarding.voice_tool.guide.configure_chatterfly",
                content: .screenshot(VoiceToolGuideScreenshot(
                    resourceName: "chatterfly-settings",
                    shortcutCallout: OnboardingGuideScreenshotShortcutCallout(trailingX: 0.700, centerY: 0.262),
                    shortcutNotice: .configureShortcut
                ))
            ),
        ],
        microphoneGuideScreenshotResourceName: "chatterfly-input-microphone",
        supplementalLink: VoiceToolSupplementalLink(
            style: .plainLink,
            probeID: "voice-tool.chatterfly.website",
            linkTitleKey: "onboarding.voice_tool.chatterfly.website",
            destination: { _ in AppLinks.chatterflyWebsite }
        )
    )
}
