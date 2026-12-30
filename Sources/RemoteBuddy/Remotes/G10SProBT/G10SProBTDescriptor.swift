import Foundation
import SwiftUI

enum G10SProBTDescriptor {
    // 16 customizable front-panel buttons + 1 voice card = 17 cards (9 left, 8 right).
    // Air Mouse toggle operates locally in hardware (Report 4 stays passthrough).
    // Back (tap) and Home (long-press) share one physical key; Menu long-press toggles backlight.
    static let mappingLayout = RemoteMappingLayoutSpec(
        illustrationResource: "G10SProBTIllustration",
        canvasHeight: 820,
        // Match the 290 × 872 G10S Pro BT cutout (near-exact 1:3 aspect ratio).
        remoteSize: CGSize(width: 170, height: 511),
        voiceSide: .right,
        voiceAnchor: UnitPoint(x: 0.499, y: 0.544),
        voiceTargetY: 0.655,
        placements: [
            // Left column (9 cards, ~10px vertical gap with cardHeight=78)
            .init(button: .power, side: .left, anchor: .init(x: 0.325, y: 0.101), targetY: 0.068),
            .init(button: .playPause, side: .left, anchor: .init(x: 0.325, y: 0.160), targetY: 0.176),
            .init(button: .up, side: .left, anchor: .init(x: 0.500, y: 0.221), targetY: 0.284),
            .init(button: .left, side: .left, anchor: .init(x: 0.280, y: 0.295), targetY: 0.392),
            .init(button: .home, side: .left, anchor: .init(x: 0.225, y: 0.427), targetY: 0.500),
            .init(button: .back, side: .left, anchor: .init(x: 0.335, y: 0.427), targetY: 0.608),
            .init(button: .pageUp, side: .left, anchor: .init(x: 0.251, y: 0.501), targetY: 0.716),
            .init(button: .pageDown, side: .left, anchor: .init(x: 0.252, y: 0.583), targetY: 0.824),
            .init(button: .delete, side: .left, anchor: .init(x: 0.376, y: 0.664), targetY: 0.932),
            // Right column (7 button cards + voice at 0.655 = 8 cards)
            .init(button: .right, side: .right, anchor: .init(x: 0.721, y: 0.294), targetY: 0.095),
            .init(button: .ok, side: .right, anchor: .init(x: 0.500, y: 0.295), targetY: 0.207),
            .init(button: .down, side: .right, anchor: .init(x: 0.502, y: 0.368), targetY: 0.319),
            .init(button: .menu, side: .right, anchor: .init(x: 0.670, y: 0.425), targetY: 0.431),
            .init(button: .volumeUp, side: .right, anchor: .init(x: 0.749, y: 0.503), targetY: 0.543),
            .init(button: .volumeDown, side: .right, anchor: .init(x: 0.750, y: 0.586), targetY: 0.767),
            .init(button: .mute, side: .right, anchor: .init(x: 0.630, y: 0.666), targetY: 0.879),
        ]
    )

    static let buttons: [RemoteButton] = [
        .power, .playPause, .up, .left, .ok, .right, .down,
        .back, .home, .menu, .pageUp, .pageDown, .volumeUp, .volumeDown, .delete, .mute,
    ]

    static let commonPhraseExtraRows: [[RemoteButton?]] = [
        [nil, .menu],
        [.pageUp, .volumeUp],
        [.pageDown, .volumeDown],
        [.delete, .mute],
    ]

    static func usageGuide(voiceAutoStopDuration: VoiceAutoStopDuration) -> ConnectionDeviceUsageGuide {
        let minuteText = String(voiceAutoStopDuration.minutes)
        return ConnectionDeviceUsageGuide(
            summaryKey: "connection.device_guide.summary.g10s",
            badgeKey: "connection.device_guide.badge.g10s_toggle",
            badgeSymbol: "waveform",
            badgeTint: .indigo,
            items: [
                ConnectionDeviceUsageItem(
                    symbol: "waveform",
                    tint: .indigo,
                    titleKey: "connection.device_guide.g10s.voice.title",
                    titleArguments: [minuteText],
                    detailKey: "connection.device_guide.g10s.voice.detail",
                    detailArguments: [minuteText]
                ),
                ConnectionDeviceUsageItem(
                    symbol: "hand.tap",
                    tint: .blue,
                    titleKey: "connection.device_guide.g10s.shared_keys.title",
                    detailKey: "connection.device_guide.g10s.shared_keys.detail"
                ),
                ConnectionDeviceUsageItem(
                    symbol: "cursorarrow.motionlines",
                    tint: .purple,
                    titleKey: "connection.device_guide.g10s.airmouse.title",
                    detailKey: "connection.device_guide.g10s.airmouse.detail"
                ),
            ]
        )
    }

    static let descriptor = RemoteDescriptor(
        model: .g10sProBT,
        setupDevice: .g10sProBT,
        controlSource: .g10sProBT,
        localizationKey: "remote.device.model.g10s_pro_bt",
        cardFamilyOrder: 1,
        photoResource: "G10SProBTIllustration",
        setupIllustrationResource: "G10SProBTIllustration",
        setupIconSystemName: "antenna.radiowaves.left.and.right",
        batteryVisibility: .always,
        mappingLayout: mappingLayout,
        mappingCanvasHeaderNoteKey: "g10s.remote.airmouse_note",
        customizableButtons: buttons,
        singleClickOnlyButtons: [.back, .home, .menu],
        onboardingTestButtons: buttons,
        defaultButtonBindingOverrides: [
            .power: .commandClose,
            .menu: .openCommonPhrases,
            .playPause: .playPause,
            .pageUp: .scrollUp,
            .pageDown: .scrollDown,
            .delete: .deleteBackward,
        ],
        defaultSecondaryBindingOverrides: [
            .mute: [.longPress: ConfiguredButtonAction(action: .cycleVoiceInputMode, shortcut: nil)],
            .power: [.longPress: .disabled],
            .delete: [.longPress: ConfiguredButtonAction(action: .repeatSingleClick, shortcut: nil)],
        ],
        defaultApplicationProfiles: BrowserMappingDefaults.g10s.profiles,
        commonPhraseExtraRows: commonPhraseExtraRows,
        pairingGuide: RemotePairingGuideSpec(
            titleKey: "onboarding.remote.g10s_pairing.title",
            firstStepKey: "onboarding.remote.g10s_pairing.first",
            secondStepKey: "onboarding.remote.g10s_pairing.second",
            thirdStepKey: "onboarding.remote.g10s_pairing.third"
        ),
        controlsDetailKey: "onboarding.controls.g10s.detail",
        voicePromptHoldKey: "onboarding.voice_prompt.g10s.hold",
        voicePromptTapKey: "onboarding.voice_prompt.g10s.tap",
        usageGuide: { _, duration in usageGuide(voiceAutoStopDuration: duration) },
        protocolFamily: .g10sProBT,
        standardHIDIdentity: .g10sProBT,
        requiresPowerKeySuppressionForHIDMonitoring: true,
        allowsHIDSeizure: true,
        hasHardwareVoiceKey: false,
        supportsSmartToggleVoiceButton: false,
        supportsBluetoothLogKeyRecovery: false,
        allowsHIDIdentityFallbackWithoutNameMatch: false,
        showsManualCompatibleHIDPicker: true
    )
}
