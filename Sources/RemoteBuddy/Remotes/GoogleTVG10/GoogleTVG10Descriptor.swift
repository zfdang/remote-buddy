import Foundation
import SwiftUI

enum GoogleTVG10Descriptor {
    // 21 customizable buttons + 1 voice card = 22 cards (11 left, 11 right).
    // Match the 211 × 775 cutout (h/w = 3.6730, 170 × 624 = 3.6706).
    static let mappingLayout = RemoteMappingLayoutSpec(
        illustrationResource: "GoogleTVG10Illustration",
        canvasHeight: 1000,
        remoteSize: CGSize(width: 170, height: 624),
        voiceSide: .right,
        voiceAnchor: UnitPoint(x: 0.500, y: 0.138),
        voiceTargetY: 0.138,
        placements: [
            // Left column (11 cards, cardHeight=78, ~12.4pt vertical gap)
            .init(button: .power, side: .left, anchor: .init(x: 0.202, y: 0.053), targetY: 0.048),
            .init(button: .bookmark, side: .left, anchor: .init(x: 0.215, y: 0.156), targetY: 0.138),
            .init(button: .up, side: .left, anchor: .init(x: 0.500, y: 0.218), targetY: 0.229),
            .init(button: .left, side: .left, anchor: .init(x: 0.235, y: 0.291), targetY: 0.319),
            .init(button: .ok, side: .left, anchor: .init(x: 0.500, y: 0.291), targetY: 0.410),
            .init(button: .back, side: .left, anchor: .init(x: 0.215, y: 0.425), targetY: 0.500),
            .init(button: .home, side: .left, anchor: .init(x: 0.500, y: 0.444), targetY: 0.590),
            .init(button: .volumeUp, side: .left, anchor: .init(x: 0.215, y: 0.525), targetY: 0.681),
            .init(button: .volumeDown, side: .left, anchor: .init(x: 0.215, y: 0.610), targetY: 0.771),
            .init(button: .youtube, side: .left, anchor: .init(x: 0.280, y: 0.690), targetY: 0.862),
            .init(button: .primeVideo, side: .left, anchor: .init(x: 0.280, y: 0.745), targetY: 0.952),
            // Right column (10 button cards + voice at 0.138 = 11 cards)
            .init(button: .input, side: .right, anchor: .init(x: 0.805, y: 0.053), targetY: 0.048),
            .init(button: .settings, side: .right, anchor: .init(x: 0.785, y: 0.156), targetY: 0.229),
            .init(button: .right, side: .right, anchor: .init(x: 0.765, y: 0.291), targetY: 0.319),
            .init(button: .down, side: .right, anchor: .init(x: 0.500, y: 0.362), targetY: 0.410),
            .init(button: .tv, side: .right, anchor: .init(x: 0.785, y: 0.425), targetY: 0.500),
            .init(button: .channelUp, side: .right, anchor: .init(x: 0.785, y: 0.525), targetY: 0.590),
            .init(button: .channelDown, side: .right, anchor: .init(x: 0.785, y: 0.610), targetY: 0.681),
            .init(button: .mute, side: .right, anchor: .init(x: 0.500, y: 0.564), targetY: 0.771),
            .init(button: .netflix, side: .right, anchor: .init(x: 0.720, y: 0.690), targetY: 0.862),
            .init(button: .googlePlay, side: .right, anchor: .init(x: 0.720, y: 0.745), targetY: 0.952),
        ]
    )

    static let buttons: [RemoteButton] = [
        .power, .input, .bookmark, .settings,
        .up, .left, .ok, .right, .down,
        .back, .home, .tv,
        .volumeUp, .volumeDown, .mute, .channelUp, .channelDown,
        .youtube, .netflix, .primeVideo, .googlePlay,
    ]

    static let commonPhraseExtraRows: [[RemoteButton?]] = [
        [.bookmark, .settings],
        [.home, .mute],
        [.channelUp, .channelDown],
        [.youtube, .netflix],
        [.primeVideo, .googlePlay],
    ]

    static func usageGuide(
        profile: RemoteDeviceProfile,
        voiceAutoStopDuration: VoiceAutoStopDuration
    ) -> ConnectionDeviceUsageGuide {
        let voiceMode = profile.effectiveVoiceButtonMode
        let minuteText = String(voiceAutoStopDuration.minutes)
        var items = [
            ConnectionDeviceUsageItem(
                symbol: "waveform",
                tint: .indigo,
                titleKey: voiceMode == .smartToggle
                    ? "connection.device_guide.google_tv_g10.voice_smart.title"
                    : "connection.device_guide.google_tv_g10.voice_hold.title",
                titleArguments: [minuteText],
                detailKey: voiceMode == .smartToggle
                    ? "connection.device_guide.google_tv_g10.voice_smart.detail"
                    : "connection.device_guide.google_tv_g10.voice_hold.detail",
                detailArguments: [minuteText]
            ),
            ConnectionDeviceUsageItem(
                symbol: "shield.checkered",
                tint: .blue,
                titleKey: "connection.device_guide.google_tv_g10.exclusive_hid.title",
                detailKey: "connection.device_guide.google_tv_g10.exclusive_hid.detail"
            ),
            ConnectionDeviceUsageItem(
                symbol: "speaker.wave.2",
                tint: .orange,
                titleKey: "connection.device_guide.google_tv_g10.volume_recovery.title",
                detailKey: "connection.device_guide.google_tv_g10.volume_recovery.detail"
            ),
        ]
        if voiceMode == .smartToggle {
            items.append(
                ConnectionDeviceUsageItem(
                    symbol: "hand.raised.fill",
                    tint: .orange,
                    titleKey: "connection.device_guide.g9n9n.other_key_stops.title",
                    detailKey: "connection.device_guide.g9n9n.other_key_stops.detail"
                )
            )
        }
        return ConnectionDeviceUsageGuide(
            summaryKey: voiceMode == .smartToggle
                ? "connection.device_guide.summary.google_tv_g10_smart"
                : "connection.device_guide.summary.google_tv_g10",
            badgeKey: nil,
            badgeSymbol: nil,
            badgeTint: .indigo,
            items: items
        )
    }

    static let descriptor = RemoteDescriptor(
        model: .googleTVG10,
        setupDevice: .googleTVG10,
        controlSource: .googleTVG10,
        localizationKey: "remote.device.model.google_tv_g10",
        cardFamilyOrder: 3,
        photoResource: "GoogleTVG10Illustration",
        setupIllustrationResource: "GoogleTVG10Illustration",
        setupIconSystemName: "antenna.radiowaves.left.and.right",
        batteryVisibility: .always,
        mappingLayout: mappingLayout,
        mappingCanvasHeaderNoteKey: "google_tv_g10.remote.helper_note",
        customizableButtons: buttons,
        onboardingTestButtons: buttons,
        defaultButtonBindingOverrides: [
            .mute: .returnKey,
            .youtube: .previousCommandLeft,
            .netflix: .nextCommandRight,
            .input: .playPause,
            .tv: .openCommonPhrases,
            .channelUp: .scrollUp,
            .channelDown: .scrollDown,
        ],
        defaultSecondaryBindingOverrides: [
            .home: [.longPress: ConfiguredButtonAction(action: .cycleVoiceInputMode, shortcut: nil)],
            .mute: [.longPress: ConfiguredButtonAction(action: .commandReturn, shortcut: nil)],
        ],
        defaultApplicationProfiles: BrowserMappingDefaults.googleTVG10.profiles,
        commonPhraseExtraRows: commonPhraseExtraRows,
        pairingGuide: RemotePairingGuideSpec(
            titleKey: "onboarding.remote.google_tv_g10_pairing.title",
            firstStepKey: "onboarding.remote.google_tv_g10_pairing.first",
            secondStepKey: "onboarding.remote.google_tv_g10_pairing.second",
            thirdStepKey: "onboarding.remote.google_tv_g10_pairing.third"
        ),
        controlsDetailKey: "onboarding.controls.google_tv_g10.detail",
        voicePromptHoldKey: "onboarding.voice_prompt.google_tv_g10.hold",
        voicePromptTapKey: "onboarding.voice_prompt.google_tv_g10.tap",
        usageGuide: { profile, duration in usageGuide(profile: profile, voiceAutoStopDuration: duration) },
        protocolFamily: .googleTVG10,
        standardHIDIdentity: .googleTVG10,
        requiresPowerKeySuppressionForHIDMonitoring: false,
        allowsHIDSeizure: true,
        hasHardwareVoiceKey: false,
        supportsSmartToggleVoiceButton: true,
        supportsBluetoothLogKeyRecovery: true,
        allowsHIDIdentityFallbackWithoutNameMatch: true
    )
}
