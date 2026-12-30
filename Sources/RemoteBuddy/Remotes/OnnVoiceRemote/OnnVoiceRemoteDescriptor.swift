import Foundation
import SwiftUI

enum OnnVoiceRemoteDescriptor {
    // 21 customizable buttons + 1 voice card = 22 cards (11 left, 11 right).
    // Match the 360 × 1322 cutout (h/w = 3.6722, 170 × 624 = 3.6706).
    static let mappingLayout = RemoteMappingLayoutSpec(
        illustrationResource: "OnnVoiceRemoteIllustration",
        canvasHeight: 1000,
        remoteSize: CGSize(width: 170, height: 624),
        voiceSide: .right,
        voiceAnchor: UnitPoint(x: 0.500, y: 0.136),
        voiceTargetY: 0.138,
        placements: [
            // Left column (11 cards, cardHeight=78, ~12.4pt vertical gap)
            .init(button: .power, side: .left, anchor: .init(x: 0.200, y: 0.056), targetY: 0.048),
            .init(button: .bookmark, side: .left, anchor: .init(x: 0.220, y: 0.156), targetY: 0.138),
            .init(button: .up, side: .left, anchor: .init(x: 0.500, y: 0.215), targetY: 0.229),
            .init(button: .left, side: .left, anchor: .init(x: 0.240, y: 0.285), targetY: 0.319),
            .init(button: .ok, side: .left, anchor: .init(x: 0.500, y: 0.285), targetY: 0.410),
            .init(button: .back, side: .left, anchor: .init(x: 0.215, y: 0.421), targetY: 0.500),
            .init(button: .home, side: .left, anchor: .init(x: 0.500, y: 0.438), targetY: 0.590),
            .init(button: .volumeUp, side: .left, anchor: .init(x: 0.215, y: 0.520), targetY: 0.681),
            .init(button: .volumeDown, side: .left, anchor: .init(x: 0.215, y: 0.598), targetY: 0.771),
            .init(button: .youtube, side: .left, anchor: .init(x: 0.280, y: 0.682), targetY: 0.862),
            .init(button: .disneyPlus, side: .left, anchor: .init(x: 0.280, y: 0.741), targetY: 0.952),
            // Right column (10 button cards + voice at 0.138 = 11 cards)
            .init(button: .input, side: .right, anchor: .init(x: 0.800, y: 0.056), targetY: 0.048),
            .init(button: .settings, side: .right, anchor: .init(x: 0.780, y: 0.156), targetY: 0.229),
            .init(button: .right, side: .right, anchor: .init(x: 0.760, y: 0.285), targetY: 0.319),
            .init(button: .down, side: .right, anchor: .init(x: 0.500, y: 0.358), targetY: 0.410),
            .init(button: .tv, side: .right, anchor: .init(x: 0.785, y: 0.421), targetY: 0.500),
            .init(button: .channelUp, side: .right, anchor: .init(x: 0.785, y: 0.520), targetY: 0.590),
            .init(button: .channelDown, side: .right, anchor: .init(x: 0.785, y: 0.598), targetY: 0.681),
            .init(button: .mute, side: .right, anchor: .init(x: 0.500, y: 0.558), targetY: 0.771),
            .init(button: .netflix, side: .right, anchor: .init(x: 0.720, y: 0.682), targetY: 0.862),
            .init(button: .hboMax, side: .right, anchor: .init(x: 0.720, y: 0.741), targetY: 0.952),
        ]
    )

    static let buttons: [RemoteButton] = [
        .power, .input, .bookmark, .settings,
        .up, .left, .ok, .right, .down,
        .back, .home, .tv,
        .volumeUp, .volumeDown, .mute, .channelUp, .channelDown,
        .youtube, .netflix, .disneyPlus, .hboMax,
    ]

    static let commonPhraseExtraRows: [[RemoteButton?]] = [
        [.bookmark, .settings],
        [.home, .mute],
        [.channelUp, .channelDown],
        [.youtube, .netflix],
        [.disneyPlus, .hboMax],
    ]

    static func usageGuide(voiceAutoStopDuration: VoiceAutoStopDuration) -> ConnectionDeviceUsageGuide {
        let minuteText = String(voiceAutoStopDuration.minutes)
        return ConnectionDeviceUsageGuide(
            summaryKey: "connection.device_guide.summary.onn",
            badgeKey: "connection.device_guide.badge.onn_toggle",
            badgeSymbol: "waveform",
            badgeTint: .indigo,
            items: [
                ConnectionDeviceUsageItem(
                    symbol: "waveform",
                    tint: .indigo,
                    titleKey: "connection.device_guide.onn.voice.title",
                    titleArguments: [minuteText],
                    detailKey: "connection.device_guide.onn.voice.detail",
                    detailArguments: [minuteText]
                ),
                ConnectionDeviceUsageItem(
                    symbol: "shield.checkered",
                    tint: .blue,
                    titleKey: "connection.device_guide.onn.exclusive_hid.title",
                    detailKey: "connection.device_guide.onn.exclusive_hid.detail"
                ),
            ]
        )
    }

    static let descriptor = RemoteDescriptor(
        model: .onnVoiceRemote,
        setupDevice: .onnVoiceRemote,
        controlSource: .onnVoiceRemote,
        localizationKey: "remote.device.model.onn_voice_remote",
        cardFamilyOrder: 3,
        photoResource: "OnnVoiceRemoteIllustration",
        setupIllustrationResource: "OnnVoiceRemoteIllustration",
        setupIconSystemName: "antenna.radiowaves.left.and.right",
        batteryVisibility: .always,
        mappingLayout: mappingLayout,
        mappingCanvasHeaderNoteKey: "onn.remote.helper_note",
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
        defaultApplicationProfiles: GoogleRemoteShared.defaultApplicationProfiles,
        commonPhraseExtraRows: commonPhraseExtraRows,
        pairingGuide: RemotePairingGuideSpec(
            titleKey: "onboarding.remote.onn_pairing.title",
            firstStepKey: "onboarding.remote.onn_pairing.first",
            secondStepKey: "onboarding.remote.onn_pairing.second",
            thirdStepKey: "onboarding.remote.onn_pairing.third"
        ),
        controlsDetailKey: "onboarding.controls.onn.detail",
        voicePromptHoldKey: "onboarding.voice_prompt.onn.hold",
        voicePromptTapKey: "onboarding.voice_prompt.onn.tap",
        usageGuide: { _, duration in usageGuide(voiceAutoStopDuration: duration) },
        protocolFamily: .onnVoiceRemote,
        standardHIDIdentity: .onnVoiceRemote,
        requiresPowerKeySuppressionForHIDMonitoring: false,
        allowsHIDSeizure: true,
        hasHardwareVoiceKey: false,
        supportsSmartToggleVoiceButton: false,
        supportsBluetoothLogKeyRecovery: false,
        allowsHIDIdentityFallbackWithoutNameMatch: true
    )
}
