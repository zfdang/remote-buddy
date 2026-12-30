import Foundation

@MainActor
final class OnnVoiceRemoteHIDAdapter: RemoteHIDProtocolAdapter {
    let family: RemoteProtocolFamily = .onnVoiceRemote
    let allowsDeviceSeizure = true

    private(set) var reportUsageState = T1ReportUsageState()
    private(set) var voiceSearchActive = false

    /// Set by `HIDRemoteMonitor` when a rising edge of Consumer AC Search (0x0221) is observed.
    var onVoiceSearchPressed: (() -> Void)?

    func shouldLogRawReport(reportID: UInt32, descriptor: Data?) -> Bool {
        reportID == OnnVoiceRemoteProtocol.consumerReportID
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
        switch OnnVoiceRemoteProtocol.decodeHIDReportForMonitor(reportID: reportID, data: data) {
        case let .usages(usages, voiceSearchPressed):
            updateVoiceSearchState(voiceSearchPressed)
            return .mapped(
                HIDRemoteMonitor.ParsedHIDReport(
                    mappedUsages: reportUsageState.update(reportID: reportID, usages: usages),
                    observedPassthroughUsages: []
                ),
                voiceHoldChanged: nil
            )
        case let .ignore(voiceSearchPressed):
            updateVoiceSearchState(voiceSearchPressed)
            return .ignored(logMessage: ignoredReportLogMessage(reportID: reportID, data: data, source: source))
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

    func resetReportState() {
        reportUsageState.reset()
    }

    func resetTransientState() {
        voiceSearchActive = false
    }

    func resetState() {
        reportUsageState.reset()
        resetTransientState()
    }

    private func ignoredReportLogMessage(
        reportID: UInt32,
        data: Data,
        source: String
    ) -> String? {
        if reportID == OnnVoiceRemoteProtocol.vendorReportID {
            return "HID Onn vendor_report source=\(source) id=\(reportID) bytes=\(data.count)"
        }
        return "HID Onn ignored_report source=\(source) id=\(reportID) bytes=\(data.count)"
    }
}
