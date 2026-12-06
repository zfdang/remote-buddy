import Foundation

enum OnboardingVoiceGesturePrompt {
    static func text(
        for mode: VoiceGestureMode,
        fnTapModeEnabled: Bool = false,
        controlSource: OnboardingControlSource = .unselected,
        locale: Locale
    ) -> String {
        let isChinese = locale.identifier.lowercased().hasPrefix("zh")
        let snapshot = LocalizationSnapshot(language: isChinese ? .simplifiedChinese : .english)
        if let descriptor = RemoteCatalog.descriptor(for: controlSource) {
            if fnTapModeEnabled, let fnTapKey = descriptor.voicePromptFnTapKey {
                return snapshot.text(fnTapKey)
            }
            if !fnTapModeEnabled, let holdKey = descriptor.voicePromptHoldKey {
                return snapshot.text(holdKey)
            }
        }
        if fnTapModeEnabled {
            return snapshot.text("onboarding.voice_prompt.generic.fn_tap")
        }
        switch mode {
        case .hold:
            return snapshot.text("onboarding.voice_prompt.generic.hold")
        case .toggle:
            return snapshot.text("onboarding.voice_prompt.generic.toggle")
        }
    }
}

