import Foundation

enum BageshuoVoiceTool {
    static let descriptor = VoiceToolDescriptor(
        tool: .bageshuo,
        iconSystemName: "waveform.and.mic",
        applicationBundleIdentifier: "com.bageshuo",
        supportedModes: [.toggle],
        defaultShortcutByMode: [.toggle: .suggestedShortcut],
        recommendedMode: .toggle,
        installationProbe: .applicationBundle,
        evidenceState: .verified,
        guideSteps: [
            VoiceToolGuideStepSpec(
                id: 1,
                titleKey: "onboarding.voice_tool.guide.open_bageshuo",
                content: .screenshot(VoiceToolGuideScreenshot(resourceName: "bageshuo-menu"))
            ),
            VoiceToolGuideStepSpec(
                id: 2,
                titleKey: "onboarding.voice_tool.guide.configure_bageshuo",
                content: .screenshot(VoiceToolGuideScreenshot(
                    resourceName: "bageshuo-settings",
                    shortcutCallout: OnboardingGuideScreenshotShortcutCallout(trailingX: 0.722, centerY: 0.220),
                    shortcutNotice: .configureShortcut
                ))
            ),
        ],
        microphoneGuideScreenshotResourceName: "bageshuo-input-microphone",
        supplementalLink: VoiceToolSupplementalLink(
            style: .installWhenMissing,
            probeID: "voice-tool.bageshuo.install",
            linkTitleKey: "onboarding.voice_tool.bageshuo.install",
            installDetailKey: "onboarding.voice_tool.bageshuo.install_detail",
            destination: { _ in AppLinks.bageshuoWebsite }
        )
    )
}
