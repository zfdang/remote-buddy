import ApplicationServices
import CoreGraphics
import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Input and BLE audit remediation")
struct InputAndBLEAuditRemediationTests {
    @Test func ambiguousMultiDeviceReleaseMarksCancellationInsteadOfNormalRelease() {
        var attributor = BTLEServerReportLog.Attributor()
        let target = UUID()
        let other = UUID()
        let peripherals: Set<UUID> = [target]

        _ = attributor.accept(.indication(peripheral: target, timestamp: 1.000), peripherals: peripherals)
        let pressEvent = attributor.accept(
            .report(.init(reportID: 2, data: Data([0x41, 0x00])), timestamp: 1.010),
            peripherals: peripherals
        )
        guard case let .report(pressReport) = pressEvent else {
            Issue.record("Expected attributed press report")
            return
        }
        #expect(pressReport.isAmbiguousReleaseCancellation == false)

        _ = attributor.accept(.indication(peripheral: target, timestamp: 1.050), peripherals: peripherals)
        _ = attributor.accept(.indication(peripheral: other, timestamp: 1.055), peripherals: peripherals)
        let releaseEvent = attributor.accept(
            .report(.init(reportID: 2, data: Data([0x00, 0x00])), timestamp: 1.060),
            peripherals: peripherals
        )
        guard case let .report(releaseReport) = releaseEvent else {
            Issue.record("Expected cancellation release report for held target")
            return
        }
        #expect(releaseReport.peripheral == target)
        #expect(releaseReport.isAmbiguousReleaseCancellation == true)
    }

    @Test @MainActor func ztkaIR57SixByteVolumeReportWithNonIndexedDescriptorIsNotRejected() {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let monitor = HIDRemoteMonitor(settings: settings, enabledFamilies: .allSupported)
        let nonIndexedDescriptor = Data([0x05, 0x0C, 0x09, 0x01, 0xA1, 0x01, 0xC0])
        monitor.currentReportFamily = .googleATVV
        monitor.currentReportOrigin = .btleServerLog
        monitor.currentReportGoogleModel = .chromecastVoiceRemote
        monitor.currentReportDescriptor = nonIndexedDescriptor

        let volumeUpReport = Data([0x01, 0x00, 0x00, 0x00, 0x00, 0x00])
        #expect(monitor.shouldRejectBTLEServerLogGoogleReport(reportID: 1, data: volumeUpReport) == nil)

        monitor.currentReportGoogleModel = .googleStreamerVoiceRemote
        #expect(monitor.shouldRejectBTLEServerLogGoogleReport(reportID: 1, data: volumeUpReport) == "descriptor_report_mismatch")
    }

    @Test func shortcutCaptureMonitorDefersAccessibilityProbeOffEventTapCallback() {
        var trustedChecks = 0
        var queuedCallbacks: [() -> Void] = []
        var unavailableFailures: [ShortcutCaptureStartFailure] = []
        let monitor = ShortcutCaptureMonitor(
            onCapture: { _ in },
            onUnavailable: { unavailableFailures.append($0) },
            accessibilityTrusted: {
                trustedChecks += 1
                return false
            },
            dispatchCallback: { callback in
                queuedCallbacks.append(callback)
            }
        )

        guard let dummyEvent = CGEvent(source: nil) else {
            Issue.record("Failed to create dummy CGEvent")
            return
        }
        let handled = monitor.handle(type: .tapDisabledByTimeout, event: dummyEvent)
        #expect(handled == false)
        // Must not call accessibilityTrusted() synchronously inside the event tap callback.
        #expect(trustedChecks == 0)
        #expect(queuedCallbacks.count == 1)

        // Resetting capture state invalidates the queued callback by generation.
        monitor.resetCaptureState()
        queuedCallbacks.removeFirst()()
        #expect(trustedChecks == 0)
        #expect(unavailableFailures.isEmpty)
    }

    @Test func accessibilityScanAttributesSkipsFallbackOnTimeoutAndRespectsDeadline() {
        let element = AXUIElementCreateSystemWide()
        var singleQueries: [String] = []
        let timeoutResult = KeyboardInjector.accessibilityScanAttributes(
            element,
            keys: [kAXRoleAttribute, kAXTitleAttribute],
            hasTimeRemaining: { true },
            batchQuery: { _, _ in ([:], .cannotComplete) },
            singleQuery: { _, key in
                singleQueries.append(key)
                return "value" as CFTypeRef
            }
        )
        #expect(timeoutResult.isEmpty)
        #expect(singleQueries.isEmpty)

        var remainingChecks = 0
        let unsupportedResult = KeyboardInjector.accessibilityScanAttributes(
            element,
            keys: [kAXRoleAttribute, kAXTitleAttribute, kAXDescriptionAttribute],
            hasTimeRemaining: {
                remainingChecks += 1
                // Allow initial check + first key, then expire before second key.
                return remainingChecks <= 2
            },
            batchQuery: { _, _ in ([:], .attributeUnsupported) },
            singleQuery: { _, key in
                singleQueries.append(key)
                return "ok" as CFTypeRef
            }
        )
        #expect(singleQueries == [kAXRoleAttribute])
        #expect(unsupportedResult[kAXRoleAttribute] as? String == "ok")
        #expect(unsupportedResult[kAXTitleAttribute] == nil)
    }
}
