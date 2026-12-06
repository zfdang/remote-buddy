import Foundation

@MainActor
final class XiaomiHIDAdapter: RemoteHIDProtocolAdapter {
    let family: RemoteProtocolFamily = .xiaomi
    let allowsDeviceSeizure = true

    func shouldLogRawReport(reportID: UInt32, descriptor: Data?) -> Bool {
        reportID == 1
    }

    func decodeReport(
        reportID: UInt32,
        data: Data,
        descriptor: Data?,
        origin: HIDReportOrigin,
        source: String,
        model: RemoteModel?,
        googleIndexedReportsIncludeID: Bool,
        now: TimeInterval
    ) -> RemoteHIDDecodedReport {
        guard let usages = RemoteHIDReportParser.usages(reportID: reportID, data: data) else {
            return .invalid
        }
        return .mapped(
            HIDRemoteMonitor.ParsedHIDReport(mappedUsages: usages, observedPassthroughUsages: []),
            voiceHoldChanged: nil
        )
    }

    func resetTransientState() {}

    func resetState() {}

    nonisolated static let keyMappingSpec = RemoteHIDKeyMappingSpec(
        family: .xiaomi,
        standardIdentities: [.xiaomi],
        managedSourceUsages: [
            RemoteHIDKeyMappingPolicy.remoteVoiceKey.source,
            RemoteHIDKeyMappingPolicy.suppressedRemotePowerKey.source,
        ],
        requiresCompleteMapping: false,
        extractOriginal: { current in
            let currentPower = current.first {
                $0.source == RemoteHIDKeyMappingPolicy.suppressedRemotePowerKey.source
            }
            let currentVoice = current.first {
                $0.source == RemoteHIDKeyMappingPolicy.remoteVoiceKey.source
            }
            // Recover older unjournaled sessions without saving our own output as input.
            return RemoteHIDOriginalMappings(
                voice: [
                    RemoteHIDKeyMappingPolicy.remoteVoiceKey,
                    RemoteHIDKeyMappingPolicy.neutralRemoteVoiceKey,
                ].contains(currentVoice) ? nil : currentVoice,
                power: currentPower == RemoteHIDKeyMappingPolicy.suppressedRemotePowerKey
                    ? nil : currentPower,
                family: .xiaomi
            )
        },
        desiredMappings: { current, suppressPowerKey, neutralizeVoiceKey, original in
            RemoteHIDKeyMappingPolicy.applying(
                to: current,
                voiceMapping: neutralizeVoiceKey
                    ? RemoteHIDKeyMappingPolicy.neutralRemoteVoiceKey
                    : RemoteHIDKeyMappingPolicy.remoteVoiceKey,
                powerMapping: suppressPowerKey
                    ? RemoteHIDKeyMappingPolicy.suppressedRemotePowerKey
                    : original?.power
            )
        },
        restoredMappings: { current, original in
            RemoteHIDKeyMappingPolicy.restoring(
                originalVoiceMapping: original.voice,
                originalPowerMapping: original.power,
                in: current
            )
        },
        matchesApplied: { mappings, suppressPowerKey, neutralizeVoiceKey in
            let expectedVoiceMapping = neutralizeVoiceKey
                ? RemoteHIDKeyMappingPolicy.neutralRemoteVoiceKey
                : RemoteHIDKeyMappingPolicy.remoteVoiceKey
            guard mappings.contains(expectedVoiceMapping) else { return false }
            if suppressPowerKey,
               !mappings.contains(RemoteHIDKeyMappingPolicy.suppressedRemotePowerKey) {
                return false
            }
            return true
        }
    )
}
