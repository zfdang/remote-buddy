import Foundation

enum SiriRemoteDescriptor {
    private static let pairingGuide = RemotePairingGuideSpec(
        titleKey: "onboarding.remote.siri_pairing.title",
        firstStepKey: "onboarding.remote.siri_pairing.first",
        secondStepKey: "onboarding.remote.siri_pairing.second",
        thirdStepKey: "onboarding.remote.siri_pairing.third"
    )

    private static let onboardingTestButtons: [RemoteButton] = [
        .power, .up, .left, .ok, .right, .down,
        .back, .volumeUp, .volumeDown, .tv, .playPause, .mute,
    ]

    static let a2854 = RemoteDescriptor(
        model: .appleSiriRemoteA2854,
        setupDevice: .siriRemote,
        controlSource: .siriRemote,
        canStartSetup: false,
        localizationKey: "remote.device.model.apple_siri_remote_a2854",
        stableHardwareModelID: "apple-siri-remote-a2854",
        cardFamilyOrder: 3,
        setupIllustrationResource: "SiriRemoteA2854Illustration",
        setupIconSystemName: "appletvremote.gen4.fill",
        controlSourceIconSystemName: "appletvremote.gen4.fill",
        batteryVisibility: .whenLevelKnownOrCharging,
        onboardingTestButtons: onboardingTestButtons,
        pairingGuide: pairingGuide,
        controlsDetailKey: "onboarding.controls.siri.detail",
        factoryNameMatcher: { name in
            let lowercased = name.lowercased()
            let commonNames = ["siri remote", "apple tv remote", "apple remote"]
            let modelNames = ["苹果遥控器 type-c", "apple remote type-c"]
            return commonNames.contains(lowercased) || modelNames.contains(lowercased)
        }
    )

    static let a2540 = RemoteDescriptor(
        model: .appleSiriRemoteA2540,
        setupDevice: .siriRemote,
        controlSource: .siriRemote,
        canStartSetup: false,
        localizationKey: "remote.device.model.apple_siri_remote_a2540",
        stableHardwareModelID: "apple-siri-remote-a2540",
        cardFamilyOrder: 3,
        setupIllustrationResource: "SiriRemoteA2854Illustration",
        setupIconSystemName: "appletvremote.gen4.fill",
        controlSourceIconSystemName: "appletvremote.gen4.fill",
        batteryVisibility: .whenLevelKnownOrCharging,
        onboardingTestButtons: onboardingTestButtons,
        pairingGuide: pairingGuide,
        controlsDetailKey: "onboarding.controls.siri.detail",
        factoryNameMatcher: { name in
            let lowercased = name.lowercased()
            let commonNames = ["siri remote", "apple tv remote", "apple remote"]
            let modelNames = ["苹果遥控器 lightning", "apple remote lightning"]
            return commonNames.contains(lowercased) || modelNames.contains(lowercased)
        }
    )
}
