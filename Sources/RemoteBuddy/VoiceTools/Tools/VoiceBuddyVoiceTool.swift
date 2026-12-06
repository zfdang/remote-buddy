import Foundation

enum VoiceBuddyVoiceTool {
    static let descriptor = VoiceToolDescriptor(
        tool: .voiceBuddy,
        iconSystemName: "waveform.circle.fill",
        applicationBundleIdentifier: "com.voicebuddy.app",
        supportedModes: [.hold, .toggle],
        defaultShortcutByMode: [.hold: .function, .toggle: .function],
        recommendedMode: .hold,
        installationProbe: .applicationBundle,
        evidenceState: .verified,
        guideSteps: [
            VoiceToolGuideStepSpec(
                id: 1,
                titleKey: "onboarding.voice_tool.guide.open_voice_buddy",
                content: .instruction(
                    systemImage: "waveform.circle.fill",
                    detailKey: "onboarding.voice_tool.guide.open_voice_buddy.detail"
                )
            ),
            VoiceToolGuideStepSpec(
                id: 2,
                titleKey: "onboarding.voice_tool.guide.configure_voice_buddy",
                content: .screenshot(VoiceToolGuideScreenshot(
                    resourceName: "voicebuddy-setting-fn",
                    shortcutCallout: OnboardingGuideScreenshotShortcutCallout(trailingX: 0.832, centerY: 0.348),
                    shortcutNotice: .configureShortcut
                ))
            ),
        ],
        microphoneGuideScreenshotResourceName: "voicebuddy-setting-mic",
        supplementalLink: VoiceToolSupplementalLink(
            style: .introCard,
            probeID: "voice-tool.voice-buddy.website",
            linkTitleKey: "onboarding.voice_tool.voice_buddy.website",
            introKey: "onboarding.voice_tool.voice_buddy.intro",
            installDetailKey: "onboarding.voice_tool.voice_buddy.install_detail",
            showsInSettingsCard: true,
            destination: { AppLinks.voiceBuddyWebsite(for: $0) }
        )
    )
}
