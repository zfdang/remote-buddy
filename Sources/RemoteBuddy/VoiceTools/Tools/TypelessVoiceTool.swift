import Foundation

enum TypelessVoiceTool {
    static let descriptor = VoiceToolDescriptor(
        tool: .typeless,
        iconSystemName: "waveform.badge.mic",
        applicationBundleIdentifier: "now.typeless.desktop",
        supportedModes: [.toggle],
        defaultShortcutByMode: [.toggle: .suggestedShortcut],
        recommendedMode: .toggle,
        installationProbe: .applicationBundle,
        supportsNonTextConfirmation: true,
        nonTextConfirmationLabelKey: "onboarding.voice_test.non_text_confirm.typeless",
        guideSteps: [
            VoiceToolGuideStepSpec(
                id: 1,
                titleKey: "onboarding.voice_tool.guide.open_typeless",
                content: .instruction(
                    systemImage: "waveform.badge.mic",
                    detailKey: "onboarding.voice_tool.guide.open_typeless.detail"
                )
            ),
            VoiceToolGuideStepSpec(
                id: 2,
                titleKey: "onboarding.voice_tool.guide.configure_typeless",
                content: .screenshot(VoiceToolGuideScreenshot(
                    resourceName: "typeless-settings",
                    shortcutCallout: OnboardingGuideScreenshotShortcutCallout(trailingX: 0.695, centerY: 0.298),
                    shortcutNotice: .configureShortcut
                ))
            ),
        ],
        microphoneGuideScreenshotResourceName: "typeless-input-microphone"
    )
}
