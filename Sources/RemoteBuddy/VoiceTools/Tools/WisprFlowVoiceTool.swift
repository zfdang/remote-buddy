import Foundation

enum WisprFlowVoiceTool {
    static let descriptor = VoiceToolDescriptor(
        tool: .wisprFlow,
        iconSystemName: "waveform.path",
        applicationBundleIdentifier: "com.electron.wispr-flow",
        supportedModes: [.hold],
        defaultShortcutByMode: [.hold: .suggestedShortcut],
        recommendedMode: .hold,
        installationProbe: .applicationBundle,
        evidenceState: .pending,
        guideSteps: [
            VoiceToolGuideStepSpec(
                id: 1,
                titleKey: "onboarding.voice_tool.guide.open_wispr_flow",
                content: .instruction(
                    systemImage: "waveform.path",
                    detailKey: "onboarding.voice_tool.guide.open_wispr_flow.detail"
                )
            ),
            VoiceToolGuideStepSpec(
                id: 2,
                titleKey: "onboarding.voice_tool.guide.configure_wispr_flow",
                content: .screenshot(VoiceToolGuideScreenshot(
                    resourceName: "wispr-flow-settings",
                    shortcutCallout: OnboardingGuideScreenshotShortcutCallout(trailingX: 0.283, centerY: 0.259),
                    shortcutNotice: .configureShortcut
                ))
            ),
        ],
        microphoneGuideScreenshotResourceName: "wispr-flow-input-microphone"
    )
}
