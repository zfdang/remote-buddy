import Foundation

@MainActor
final class T1RemoteHIDAdapter: RemoteHIDProtocolAdapter {
    let family: RemoteProtocolFamily = .t1Remote
    let allowsDeviceSeizure = false

    private(set) var reportUsageState = T1ReportUsageState()
    private(set) var passthroughUsageState = T1ReportUsageState()
    private(set) var voiceHoldActive = false
    private(set) var voiceSearchActive = false
    private var lastMouseHeader: Data?
    private var lastMouseLogTime: TimeInterval = 0

    /// Set by `HIDRemoteMonitor` when a rising edge of Consumer AC Search (0x0221) is observed.
    var onVoiceSearchPressed: (() -> Void)?

    func shouldLogRawReport(reportID: UInt32, descriptor: Data?) -> Bool {
        reportID == T1RemoteProtocol.consumerReportID ||
            reportID == T1RemoteProtocol.systemControlReportID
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
        let decoded = T1RemoteProtocol.decodeHIDReportForMonitor(reportID: reportID, data: data)
        switch decoded.result {
        case let .usages(usages, voiceHoldPressed):
            updateVoiceSearchState(decoded.voiceSearchPressed)
            let voiceHoldChanged: Bool?
            if reportID == T1RemoteProtocol.keyboardReportID, voiceHoldActive != voiceHoldPressed {
                voiceHoldActive = voiceHoldPressed
                voiceHoldChanged = voiceHoldPressed
            } else {
                voiceHoldChanged = nil
            }
            return .mapped(
                HIDRemoteMonitor.ParsedHIDReport(
                    mappedUsages: reportUsageState.update(reportID: reportID, usages: usages),
                    observedPassthroughUsages: passthroughUsageState.update(
                        reportID: reportID,
                        usages: decoded.observedPassthroughUsages
                    )
                ),
                voiceHoldChanged: voiceHoldChanged
            )
        case .ignore:
            updateVoiceSearchState(decoded.voiceSearchPressed)
            return .ignored(logMessage: ignoredReportLogMessage(reportID: reportID, data: data, source: source, now: now))
        case .invalid:
            return .invalid
        }
    }

    private func updateVoiceSearchState(_ pressed: Bool?) {
        guard let pressed else { return }
        let wasActive = voiceSearchActive
        voiceSearchActive = pressed
        if pressed, !wasActive {
            onVoiceSearchPressed?()
        }
    }

    func removeActiveUsage(_ usage: UInt16) {
        reportUsageState.remove(usage)
    }

    func removePassthroughUsage(_ usage: UInt16) {
        passthroughUsageState.remove(usage)
    }

    func resetReportState() {
        reportUsageState.reset()
    }

    func resetPassthroughState() {
        passthroughUsageState.reset()
    }

    func resetTransientState() {
        voiceHoldActive = false
        voiceSearchActive = false
        lastMouseHeader = nil
        lastMouseLogTime = 0
    }

    func resetState() {
        reportUsageState.reset()
        passthroughUsageState.reset()
        resetTransientState()
    }

    private func ignoredReportLogMessage(
        reportID: UInt32,
        data: Data,
        source: String,
        now: TimeInterval
    ) -> String? {
        if reportID == T1RemoteProtocol.vendorReportID {
            return "HID T1 vendor_report source=\(source) id=\(reportID) bytes=\(data.count) " +
                "payload=\(Self.boundedDiagnosticHIDPayload(data))"
        }
        if reportID == T1RemoteProtocol.mouseReportID {
            let header = data.prefix(2)
            let hasMotionOrButtons = data.dropFirst().contains(where: { $0 != 0 })
            let shouldLog = header != lastMouseHeader ||
                (hasMotionOrButtons && now - lastMouseLogTime >= 0.5)
            guard shouldLog else { return nil }
            lastMouseHeader = header
            lastMouseLogTime = now
            return "HID T1 mouse_report source=\(source) id=\(reportID) bytes=\(data.count) " +
                "payload=\(Self.boundedDiagnosticHIDPayload(data))"
        }
        return "HID T1 ignored_report source=\(source) id=\(reportID) bytes=\(data.count)"
    }

    private static func boundedDiagnosticHIDPayload(_ data: Data) -> String {
        guard data.count <= 16 else { return "outside_diagnostic_bound" }
        return data.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    nonisolated static let keyMappingSpec = RemoteHIDKeyMappingSpec(
        family: .t1Remote,
        standardIdentities: [.t1Remote],
        managedSourceUsages: [
            RemoteHIDKeyMappingPolicy.neutralT1VoiceSearchKey.source,
            RemoteHIDKeyMappingPolicy.neutralT1VoiceHoldKey.source,
            RemoteHIDKeyMappingPolicy.suppressedT1PowerKey.source,
        ],
        requiresCompleteMapping: true,
        extractOriginal: { current in
            let currentSearch = current.first {
                $0.source == RemoteHIDKeyMappingPolicy.neutralT1VoiceSearchKey.source
            }
            let currentHold = current.first {
                $0.source == RemoteHIDKeyMappingPolicy.neutralT1VoiceHoldKey.source
            }
            let currentPower = current.first {
                $0.source == RemoteHIDKeyMappingPolicy.suppressedT1PowerKey.source
            }
            return RemoteHIDOriginalMappings(
                family: .t1Remote,
                t1Search: currentSearch == RemoteHIDKeyMappingPolicy.neutralT1VoiceSearchKey
                    ? nil : currentSearch,
                t1Hold: currentHold == RemoteHIDKeyMappingPolicy.neutralT1VoiceHoldKey
                    ? nil : currentHold,
                t1Power: currentPower == RemoteHIDKeyMappingPolicy.suppressedT1PowerKey
                    ? nil : currentPower
            )
        },
        desiredMappings: { current, suppressPowerKey, _, original in
            RemoteHIDKeyMappingPolicy.applyingT1(
                to: current,
                neutralizeVoiceKeys: true,
                originalSearchMapping: original?.t1Search,
                originalHoldMapping: original?.t1Hold,
                powerMapping: suppressPowerKey
                    ? RemoteHIDKeyMappingPolicy.suppressedT1PowerKey
                    : original?.t1Power
            )
        },
        restoredMappings: { current, original in
            RemoteHIDKeyMappingPolicy.restoringT1(
                originalSearchMapping: original.t1Search,
                originalHoldMapping: original.t1Hold,
                originalPowerMapping: original.t1Power,
                in: current
            )
        },
        matchesApplied: { mappings, suppressPowerKey, _ in
            guard mappings.contains(RemoteHIDKeyMappingPolicy.neutralT1VoiceSearchKey),
                  mappings.contains(RemoteHIDKeyMappingPolicy.neutralT1VoiceHoldKey)
            else { return false }
            if suppressPowerKey,
               !mappings.contains(RemoteHIDKeyMappingPolicy.suppressedT1PowerKey) {
                return false
            }
            return true
        }
    )
}
