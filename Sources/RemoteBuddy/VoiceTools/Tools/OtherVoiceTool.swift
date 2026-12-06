import Foundation

enum OtherVoiceTool {
    static let descriptor = VoiceToolDescriptor(
        tool: .other,
        iconSystemName: "ellipsis.circle.fill",
        supportedModes: [.hold, .toggle],
        // The third-party tool remains unobserved; the preset chord is only
        // the temporary Onboarding trigger and still requires the user's
        // real voice-text confirmation before it can be committed.
        defaultShortcutByMode: [.hold: .suggestedShortcut, .toggle: .suggestedShortcut],
        recommendedMode: .hold,
        installationProbe: .none,
        evidenceState: .unknown,
        supportsNonTextConfirmation: true,
        guideBannerDetailKey: "onboarding.voice_tool.other.setup_detail",
        guideSteps: [
            VoiceToolGuideStepSpec(
                id: 1,
                titleKey: "onboarding.voice_tool.guide.open_other",
                content: .instruction(
                    systemImage: "mic.fill",
                    detailKey: "onboarding.voice_tool.guide.open_other.detail"
                )
            ),
            VoiceToolGuideStepSpec(
                id: 2,
                titleKey: "onboarding.voice_tool.guide.configure_other",
                content: .instruction(
                    systemImage: "globe",
                    detailKey: "onboarding.voice_tool.guide.configure_other.detail"
                )
            ),
        ]
    )
}
