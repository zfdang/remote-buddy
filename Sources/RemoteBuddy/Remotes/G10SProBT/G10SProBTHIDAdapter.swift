import Foundation

@MainActor
final class G10SProBTHIDAdapter: RemoteHIDProtocolAdapter {
    let family: RemoteProtocolFamily = .g10sProBT
    let allowsDeviceSeizure = false

    private(set) var reportUsageState = T1ReportUsageState()
    private(set) var voiceHoldActive = false
    private(set) var voiceSearchActive = false
    private var lastMouseHeader: Data?
    private var lastMouseLogTime: TimeInterval = 0

    /// Set by `HIDRemoteMonitor` when a rising edge of Consumer AC Search (0x0221) is observed.
    var onVoiceSearchPressed: (() -> Void)?

    func shouldLogRawReport(reportID: UInt32, descriptor: Data?) -> Bool {
        reportID == G10SProBTProtocol.consumerReportID ||
            reportID == G10SProBTProtocol.systemControlReportID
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
        switch G10SProBTProtocol.decodeHIDReportForMonitor(reportID: reportID, data: data) {
        case let .usages(usages, voiceHoldPressed, voiceSearchPressed):
            updateVoiceSearchState(voiceSearchPressed)
            let voiceHoldChanged: Bool?
            if reportID == G10SProBTProtocol.keyboardReportID, voiceHoldActive != voiceHoldPressed {
                voiceHoldActive = voiceHoldPressed
                voiceHoldChanged = voiceHoldPressed
            } else {
                voiceHoldChanged = nil
            }
            return .mapped(
                HIDRemoteMonitor.ParsedHIDReport(
                    mappedUsages: reportUsageState.update(reportID: reportID, usages: usages),
                    observedPassthroughUsages: []
                ),
                voiceHoldChanged: voiceHoldChanged
            )
        case let .ignore(voiceSearchPressed):
            updateVoiceSearchState(voiceSearchPressed)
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

    func resetReportState() {
        reportUsageState.reset()
    }

    func resetTransientState() {
        voiceHoldActive = false
        voiceSearchActive = false
        lastMouseHeader = nil
        lastMouseLogTime = 0
    }

    func resetState() {
        reportUsageState.reset()
        resetTransientState()
    }

    private func ignoredReportLogMessage(
        reportID: UInt32,
        data: Data,
        source: String,
        now: TimeInterval
    ) -> String? {
        if reportID == G10SProBTProtocol.vendorReportID {
            return "HID G10S vendor_report source=\(source) id=\(reportID) bytes=\(data.count) " +
                "payload=\(Self.boundedDiagnosticHIDPayload(data))"
        }
        if reportID == G10SProBTProtocol.mouseReportID {
            let header = data.prefix(2)
            let hasMotionOrButtons = data.dropFirst().contains(where: { $0 != 0 })
            let shouldLog = header != lastMouseHeader ||
                (hasMotionOrButtons && now - lastMouseLogTime >= 0.5)
            guard shouldLog else { return nil }
            lastMouseHeader = header
            lastMouseLogTime = now
            return "HID G10S mouse_report source=\(source) id=\(reportID) bytes=\(data.count) " +
                "payload=\(Self.boundedDiagnosticHIDPayload(data))"
        }
        return "HID G10S ignored_report source=\(source) id=\(reportID) bytes=\(data.count)"
    }

    private static func boundedDiagnosticHIDPayload(_ data: Data) -> String {
        guard data.count <= 16 else { return "outside_diagnostic_bound" }
        return data.map { String(format: "%02X", $0) }.joined(separator: " ")
    }
}
