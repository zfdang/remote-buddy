import Foundation
import SwiftUI

enum GoogleStreamerGY3LEDescriptor {
    // Left: D-pad (up, left, OK), back, voice (fixed at 0.565), mute, YouTube, power.
    // Right: right, down, home, front volume rocker (+, -), Netflix, customizable star (★).
    static let mappingLayout = RemoteMappingLayoutSpec(
        illustrationResource: "GoogleStreamerGY3LEIllustration",
        canvasHeight: 650,
        // Match the 460 × 1380 GY3LE photo (exact 1:3 aspect ratio) without stretching buttons or anchors.
        remoteSize: CGSize(width: 160, height: 480),
        voiceSide: .left,
        voiceAnchor: UnitPoint(x: 0.235, y: 0.425),
        voiceTargetY: 0.565,
        placements: [
            .init(button: .up, side: .left, anchor: .init(x: 0.455, y: 0.055), targetY: 0.065),
            .init(button: .left, side: .left, anchor: .init(x: 0.175, y: 0.132), targetY: 0.190),
            .init(button: .ok, side: .left, anchor: .init(x: 0.455, y: 0.132), targetY: 0.315),
            .init(button: .back, side: .left, anchor: .init(x: 0.235, y: 0.312), targetY: 0.440),
            .init(button: .mute, side: .left, anchor: .init(x: 0.235, y: 0.540), targetY: 0.690),
            .init(button: .youtube, side: .left, anchor: .init(x: 0.235, y: 0.652), targetY: 0.815),
            .init(button: .power, side: .left, anchor: .init(x: 0.235, y: 0.758), targetY: 0.940),
            .init(button: .right, side: .right, anchor: .init(x: 0.735, y: 0.132), targetY: 0.070),
            .init(button: .down, side: .right, anchor: .init(x: 0.455, y: 0.215), targetY: 0.205),
            .init(button: .home, side: .right, anchor: .init(x: 0.660, y: 0.312), targetY: 0.340),
            .init(button: .volumeUp, side: .right, anchor: .init(x: 0.660, y: 0.425), targetY: 0.475),
            .init(button: .volumeDown, side: .right, anchor: .init(x: 0.660, y: 0.540), targetY: 0.610),
            .init(button: .netflix, side: .right, anchor: .init(x: 0.660, y: 0.652), targetY: 0.745),
            .init(button: .star, side: .right, anchor: .init(x: 0.660, y: 0.758), targetY: 0.880),
        ]
    )

    static let buttons: [RemoteButton] = [
        .power, .up, .left, .ok, .right, .down, .back,
        .home, .volumeUp, .volumeDown, .mute, .youtube, .netflix, .star,
    ]

    static let commonPhraseExtraRows: [[RemoteButton?]] = [
        [.mute, .home],
        [.youtube, .netflix],
        [.power, .star],
    ]

    static let descriptor = RemoteDescriptor(
        model: .googleStreamerVoiceRemote,
        setupDevice: .googleStreamerGY3LE,
        controlSource: .googleStreamerRemote,
        localizationKey: "remote.device.model.google_streamer_voice_remote",
        stableHardwareModelID: "google-streamer-gy3le",
        cardFamilyOrder: 2,
        googleHardwareModelNumber: "GY3LE",
        photoResource: "GoogleStreamerGY3LEIllustration",
        setupIllustrationResource: "GoogleStreamerGY3LEIllustration",
        setupIconSystemName: "antenna.radiowaves.left.and.right",
        controlSourceIconSystemName: "tv.and.hifispeaker.fill",
        batteryVisibility: .whenLevelKnown,
        mappingLayout: mappingLayout,
        customizableButtons: buttons,
        onboardingTestButtons: buttons,
        defaultButtonBindingOverrides: [
            .mute: .returnKey,
            .youtube: .previousCommandLeft,
            .netflix: .nextCommandRight,
            .star: .playPause,
        ],
        defaultSecondaryBindingOverrides: [
            .mute: [.longPress: ConfiguredButtonAction(action: .commandReturn, shortcut: nil)],
        ],
        defaultApplicationProfiles: GoogleRemoteShared.defaultApplicationProfiles,
        commonPhraseExtraRows: commonPhraseExtraRows,
        pairingGuide: RemotePairingGuideSpec(
            titleKey: "onboarding.remote.google_streamer_pairing.title",
            firstStepKey: "onboarding.remote.chromecast_pairing.first",
            secondStepKey: "onboarding.remote.chromecast_pairing.second",
            thirdStepKey: "onboarding.remote.chromecast_pairing.third"
        ),
        controlsDetailKey: "onboarding.controls.google_streamer.detail",
        usageGuide: { profile, duration in
            GoogleRemoteShared.usageGuide(
                voiceMode: profile.effectiveVoiceButtonMode,
                voiceAutoStopDuration: duration
            )
        },
        protocolFamily: .googleATVV,
        standardHIDIdentity: .googleStreamer,
        requiresPowerKeySuppressionForHIDMonitoring: false,
        allowsHIDSeizure: true,
        hasHardwareVoiceKey: false,
        supportsSmartToggleVoiceButton: true,
        supportsBluetoothLogKeyRecovery: true,
        allowsHIDIdentityFallbackWithoutNameMatch: true,
        factoryNameMatcher: { name in
            ["google tv remote", "google tv streamer voice remote", "google tv 遥控器"].contains(name.lowercased())
        }
    )
}
