import Foundation

enum UnknownRemoteDescriptor {
    static let descriptor = RemoteDescriptor(
        model: .unknown,
        canStartSetup: false,
        localizationKey: "remote.device.model.unknown",
        stableHardwareModelID: nil,
        cardFamilyOrder: 4,
        customizableButtons: RemoteButton.xiaomiCases,
        commonPhraseExtraRows: XiaomiRemoteDescriptor.commonPhraseExtraRows,
        protocolFamily: nil,
        requiresPowerKeySuppressionForHIDMonitoring: true,
        allowsHIDSeizure: true,
        hasHardwareVoiceKey: true,
        factoryNameMatcher: { name in
            // 小米发现阶段可能先读到名称、后读到型号；沿用已有发现白名单。
            XiaomiVoiceRemoteNameMatcher.matches(name)
        }
    )
}
