import Foundation
import SwiftUI

enum ChromecastG9N9NDescriptor {
    // Left: D-pad (up, left, OK, down) then left-hand buttons, top to bottom.
    // Right: right, then the side volume pair together, then right-hand buttons.
    static let mappingLayout = RemoteMappingLayoutSpec(
        illustrationResource: "ChromecastG9N9NPhoto",
        canvasHeight: 650,
        remoteSize: CGSize(width: 160, height: 480),
        voiceSide: .right,
        voiceAnchor: UnitPoint(x: 0.71, y: 0.38),
        voiceTargetY: 0.07,
        placements: [
            .init(button: .up, side: .left, anchor: .init(x: 0.50, y: 0.072), targetY: 0.065),
            .init(button: .left, side: .left, anchor: .init(x: 0.15, y: 0.185), targetY: 0.19),
            .init(button: .ok, side: .left, anchor: .init(x: 0.50, y: 0.185), targetY: 0.315),
            .init(button: .down, side: .left, anchor: .init(x: 0.50, y: 0.295), targetY: 0.44),
            .init(button: .back, side: .left, anchor: .init(x: 0.27, y: 0.38), targetY: 0.565),
            .init(button: .home, side: .left, anchor: .init(x: 0.27, y: 0.505), targetY: 0.69),
            .init(button: .youtube, side: .left, anchor: .init(x: 0.27, y: 0.625), targetY: 0.815),
            .init(button: .power, side: .left, anchor: .init(x: 0.27, y: 0.74), targetY: 0.94),
            .init(button: .right, side: .right, anchor: .init(x: 0.83, y: 0.185), targetY: 0.195),
            .init(button: .volumeUp, side: .right, anchor: .init(x: 0.95, y: 0.25), targetY: 0.32),
            .init(button: .volumeDown, side: .right, anchor: .init(x: 0.95, y: 0.35), targetY: 0.445),
            .init(button: .mute, side: .right, anchor: .init(x: 0.71, y: 0.505), targetY: 0.57),
            .init(button: .netflix, side: .right, anchor: .init(x: 0.71, y: 0.625), targetY: 0.695),
            .init(button: .input, side: .right, anchor: .init(x: 0.71, y: 0.74), targetY: 0.82),
        ]
    )

    static let buttons: [RemoteButton] = [
        .power, .up, .left, .ok, .right, .down, .back,
        .home, .volumeUp, .volumeDown, .mute, .youtube, .netflix, .input,
    ]

    static let commonPhraseExtraRows: [[RemoteButton?]] = [
        [.home, .mute],
        [.youtube, .netflix],
        [.power, .input],
    ]

    static let descriptor = RemoteDescriptor(
        model: .chromecastVoiceRemote,
        setupDevice: .chromecastG9N9N,
        controlSource: .chromecastRemote,
        localizationKey: "remote.device.model.chromecast_voice_remote",
        stableHardwareModelID: "chromecast-voice-remote",
        cardFamilyOrder: 2,
        googleHardwareModelNumber: "G9N9N",
        photoResource: "ChromecastG9N9NPhoto",
        setupIllustrationResource: "ChromecastG9N9NPhoto",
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
            .input: .playPause,
        ],
        defaultSecondaryBindingOverrides: [
            .mute: [.longPress: ConfiguredButtonAction(action: .commandReturn, shortcut: nil)],
        ],
        defaultApplicationProfiles: GoogleRemoteShared.defaultApplicationProfiles,
        commonPhraseExtraRows: commonPhraseExtraRows,
        pairingGuide: RemotePairingGuideSpec(
            titleKey: "onboarding.remote.chromecast_pairing.title",
            firstStepKey: "onboarding.remote.chromecast_pairing.first",
            secondStepKey: "onboarding.remote.chromecast_pairing.second",
            thirdStepKey: "onboarding.remote.chromecast_pairing.third"
        ),
        controlsDetailKey: "onboarding.controls.chromecast.detail",
        usageGuide: { profile, duration in
            GoogleRemoteShared.usageGuide(
                voiceMode: profile.effectiveVoiceButtonMode,
                voiceAutoStopDuration: duration
            )
        },
        protocolFamily: .googleATVV,
        standardHIDIdentity: .chromecast,
        requiresPowerKeySuppressionForHIDMonitoring: false,
        allowsHIDSeizure: true,
        hasHardwareVoiceKey: false,
        supportsSmartToggleVoiceButton: true,
        supportsBluetoothLogKeyRecovery: true,
        allowsHIDIdentityFallbackWithoutNameMatch: true,
        factoryNameMatcher: { name in
            ["chromecast 遥控器", "chromecast remote"].contains(name.lowercased())
        }
    )
}
