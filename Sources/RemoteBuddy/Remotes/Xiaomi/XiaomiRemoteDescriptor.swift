import Foundation
import SwiftUI

enum XiaomiRemoteDescriptor {
    /// 本桥会考虑的广播名（设备自报，小写）。**只作连接前的辅助筛选**：
    /// 广播名与型号不是一一对应（真机实测：广播名「小米蓝牙语音遥控器」、DIS 报 RC003；
    /// #629：HID 报 RC001 / 固件 2671 / 硬件 V2.0 的小米蓝牙遥控器 2，系统侧名字是「小米蓝牙遥控器」），
    /// 型号判定一律以 DIS 与后续握手为准。
    static let adoptedAdvertisedNames: Set<String> = [
        "mi bot",
        "mi rc",
        "xiaomi bluetooth remote 2",
        "xiaomi bluetooth remote 2 pro",
        "小米蓝牙语音遥控器",
        "小米蓝牙遥控器",
        "小米蓝牙遥控器2",
        "小米蓝牙遥控器2 pro",
    ]

    static let mappingLayout = RemoteMappingLayoutSpec(
        illustrationResource: "XiaomiRemoteIllustration",
        canvasHeight: 570,
        // Match the 508 × 1030 logical canvas of the 2× artwork without stretching buttons or their anchors.
        remoteSize: CGSize(width: 232, height: 232.0 * 1030 / 508),
        voiceSide: .right,
        voiceAnchor: UnitPoint(x: 0.630, y: 0.099),
        voiceTargetY: 0.07,
        placements: [
            RemoteMappingPlacement(button: .power, side: .left, anchor: UnitPoint(x: 0.386, y: 0.099), targetY: 0.08),
            RemoteMappingPlacement(button: .up, side: .left, anchor: UnitPoint(x: 0.502, y: 0.179), targetY: 0.23),
            RemoteMappingPlacement(button: .left, side: .left, anchor: UnitPoint(x: 0.362, y: 0.246), targetY: 0.38),
            RemoteMappingPlacement(button: .back, side: .left, anchor: UnitPoint(x: 0.406, y: 0.389), targetY: 0.53),
            RemoteMappingPlacement(button: .home, side: .left, anchor: UnitPoint(x: 0.406, y: 0.479), targetY: 0.68),
            RemoteMappingPlacement(button: .menu, side: .left, anchor: UnitPoint(x: 0.406, y: 0.569), targetY: 0.83),
            RemoteMappingPlacement(button: .right, side: .right, anchor: UnitPoint(x: 0.638, y: 0.246), targetY: 0.215),
            RemoteMappingPlacement(button: .ok, side: .right, anchor: UnitPoint(x: 0.502, y: 0.246), targetY: 0.36),
            RemoteMappingPlacement(button: .down, side: .right, anchor: UnitPoint(x: 0.502, y: 0.317), targetY: 0.505),
            RemoteMappingPlacement(button: .volumeUp, side: .right, anchor: UnitPoint(x: 0.604, y: 0.390), targetY: 0.65),
            RemoteMappingPlacement(button: .volumeDown, side: .right, anchor: UnitPoint(x: 0.604, y: 0.480), targetY: 0.795),
            RemoteMappingPlacement(button: .tv, side: .right, anchor: UnitPoint(x: 0.604, y: 0.569), targetY: 0.94),
        ]
    )

    static let commonPhraseExtraRows: [[RemoteButton?]] = [
        [nil, .volumeUp],
        [.home, .volumeDown],
        [.menu, .tv],
    ]

    static let pairingGuide = RemotePairingGuideSpec(
        titleKey: "onboarding.remote.first_pairing.title",
        firstStepKey: "onboarding.remote.first_pairing.wake",
        secondStepKey: "onboarding.remote.first_pairing.pair"
    )

    static let usageGuide = ConnectionDeviceUsageGuide(
        summaryKey: "connection.device_guide.summary.xiaomi",
        badgeKey: "connection.device_guide.badge.xiaomi_hold_only",
        badgeSymbol: "hand.point.up.left.fill",
        badgeTint: .blue,
        items: [
            ConnectionDeviceUsageItem(
                symbol: "mic.fill",
                tint: .blue,
                titleKey: "connection.device_guide.xiaomi.voice.title",
                detailKey: "connection.device_guide.xiaomi.voice.detail"
            ),
            ConnectionDeviceUsageItem(
                symbol: "timer",
                tint: .orange,
                titleKey: "connection.device_guide.xiaomi.limit.title",
                detailKey: "connection.device_guide.xiaomi.limit.detail"
            ),
        ]
    )

    // rc001 与 rc003 外观几乎一致，用户确认共用同一份真机素材（2026-09-19）——
    // 共用是显式声明，不是默认行为。
    static let rc001 = RemoteDescriptor(
        model: .rc001,
        setupDevice: .xiaomi,
        controlSource: .xiaomiRemote,
        localizationKey: "remote.device.model.rc001",
        cardFamilyOrder: 0,
        // 真机证实（2026-09-19）：小米蓝牙遥控器 2 的 DIS 报 RC001。
        disModelNumbers: ["RC001"],
        photoResource: "XiaomiRemoteIllustration",
        setupIllustrationResource: "XiaomiRemoteIllustration",
        setupIconSystemName: "antenna.radiowaves.left.and.right",
        batteryVisibility: .always,
        mappingLayout: mappingLayout,
        customizableButtons: RemoteButton.xiaomiCases,
        onboardingTestButtons: RemoteButton.xiaomiCases,
        defaultSecondaryBindingOverrides: [
            .home: [.longPress: ConfiguredButtonAction(action: .cycleVoiceInputMode, shortcut: nil)],
        ],
        defaultApplicationProfiles: BrowserMappingDefaults.xiaomi.profiles,
        commonPhraseExtraRows: commonPhraseExtraRows,
        pairingGuide: pairingGuide,
        controlsDetailKey: "onboarding.controls.xiaomi.detail",
        usageGuide: { _, _ in usageGuide },
        protocolFamily: .xiaomi,
        standardHIDIdentity: .xiaomi,
        requiresPowerKeySuppressionForHIDMonitoring: true,
        allowsHIDSeizure: true,
        hasHardwareVoiceKey: true,
        showsManualCompatibleHIDPicker: true
    )

    static let rc003 = RemoteDescriptor(
        model: .rc003,
        setupDevice: .xiaomi,
        controlSource: .xiaomiRemote,
        localizationKey: "remote.device.model.rc003",
        cardFamilyOrder: 0,
        // 真机证实（2026-09-19）：小米蓝牙遥控器 2 Pro 的 DIS 报 RC003。
        disModelNumbers: ["RC003"],
        photoResource: "XiaomiRemoteIllustration",
        setupIllustrationResource: "XiaomiRemoteIllustration",
        setupIconSystemName: "antenna.radiowaves.left.and.right",
        batteryVisibility: .always,
        mappingLayout: mappingLayout,
        customizableButtons: RemoteButton.xiaomiCases,
        onboardingTestButtons: RemoteButton.xiaomiCases,
        defaultSecondaryBindingOverrides: [
            .home: [.longPress: ConfiguredButtonAction(action: .cycleVoiceInputMode, shortcut: nil)],
        ],
        defaultApplicationProfiles: BrowserMappingDefaults.xiaomi.profiles,
        commonPhraseExtraRows: commonPhraseExtraRows,
        pairingGuide: pairingGuide,
        controlsDetailKey: "onboarding.controls.xiaomi.detail",
        usageGuide: { _, _ in usageGuide },
        protocolFamily: .xiaomi,
        standardHIDIdentity: .xiaomi,
        requiresPowerKeySuppressionForHIDMonitoring: true,
        allowsHIDSeizure: true,
        hasHardwareVoiceKey: true,
        showsManualCompatibleHIDPicker: true
    )
}
