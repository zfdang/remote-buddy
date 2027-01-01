import Foundation

@MainActor
final class GoogleTVG10HIDAdapter: RemoteHIDProtocolAdapter {
    let family: RemoteProtocolFamily = .googleTVG10
    let allowsDeviceSeizure = true

    private(set) var reportUsageState = T1ReportUsageState()

    func shouldLogRawReport(reportID: UInt32, descriptor: Data?) -> Bool {
        reportID == GoogleTVG10Protocol.consumerReportID ||
            reportID == GoogleTVG10Protocol.keyboardReportID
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
        switch GoogleTVG10Protocol.decodeHIDReportForMonitor(
            reportID: reportID,
            data: data,
            origin: origin
        ) {
        case let .usages(usages):
            return .mapped(
                HIDRemoteMonitor.ParsedHIDReport(
                    mappedUsages: reportUsageState.update(reportID: reportID, usages: usages),
                    observedPassthroughUsages: []
                ),
                voiceHoldChanged: nil
            )
        case .ignore:
            return .ignored(logMessage: ignoredReportLogMessage(reportID: reportID, data: data, source: source))
        case .invalid:
            return .invalid
        }
    }

    func removeActiveUsage(_ usage: UInt16) {
        reportUsageState.remove(usage)
    }

    func resetReportState() {
        reportUsageState.reset()
    }

    func resetTransientState() {}

    func resetState() {
        reportUsageState.reset()
    }

    private func ignoredReportLogMessage(
        reportID: UInt32,
        data: Data,
        source: String
    ) -> String? {
        if reportID == GoogleTVG10Protocol.vendorReportID {
            return "HID GoogleTVG10 vendor_report source=\(source) id=\(reportID) bytes=\(data.count)"
        }
        return "HID GoogleTVG10 ignored_report source=\(source) id=\(reportID) bytes=\(data.count)"
    }
}
