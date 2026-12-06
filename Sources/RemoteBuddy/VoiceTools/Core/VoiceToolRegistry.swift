import Foundation

enum VoiceToolRegistry {
    static let registeredDescriptors: [VoiceToolDescriptor] = [
        WeixinVoiceTool.descriptor,
        DoubaoVoiceTool.descriptor,
        ChatterflyVoiceTool.descriptor,
        VoiceBuddyVoiceTool.descriptor,
        BageshuoVoiceTool.descriptor,
        TypelessVoiceTool.descriptor,
        WisprFlowVoiceTool.descriptor,
        MacOSDictationVoiceTool.descriptor,
        OtherVoiceTool.descriptor,
    ]

    static let visibleTools: [OnboardingVoiceTool] = registeredDescriptors.map(\.tool)

    private static let descriptorsByTool: [OnboardingVoiceTool: VoiceToolDescriptor] = Dictionary(
        uniqueKeysWithValues: registeredDescriptors.map { ($0.tool, $0) }
    )

    private static let screenshotsByResourceName: [String: VoiceToolGuideScreenshot] = {
        var result: [String: VoiceToolGuideScreenshot] = [:]
        for descriptor in registeredDescriptors {
            for step in descriptor.guideSteps {
                if case let .screenshot(screenshot) = step.content {
                    result[screenshot.resourceName] = screenshot
                }
            }
        }
        return result
    }()

    static func descriptor(for tool: OnboardingVoiceTool) -> VoiceToolDescriptor {
        descriptorsByTool[tool] ?? .unselected
    }

    static func screenshotMetadata(for resourceName: String) -> VoiceToolGuideScreenshot? {
        screenshotsByResourceName[resourceName]
    }

    static func guideSteps(
        for tool: OnboardingVoiceTool,
        voiceKeyMode: VoiceKeyMode
    ) -> [OnboardingInputMethodGuideStep] {
        guard tool != .unselected else { return [] }
        let descriptor = descriptor(for: tool)
        var steps = descriptor.guideSteps.map(\.onboardingStep) + [
            OnboardingInputMethodGuideStep(
                id: 3,
                titleKey: "onboarding.voice_tool.guide.select_microphone",
                content: .microphoneIntegration
            ),
        ]
        if voiceKeyMode == .function && descriptor.appendsSystemFunctionKeyStepWhenUsingFn {
            steps.append(
                OnboardingInputMethodGuideStep(
                    id: 4,
                    titleKey: "onboarding.voice_tool.guide.release_system_fn",
                    content: .systemFunctionKey
                )
            )
        }
        return steps
    }
}
