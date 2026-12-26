// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import RemoteBuddy

private final class MockProbeBTLEServerLogReader: NewRemoteProbeBTLEServerLogReading {
    let targetPeripheral: UUID?
    let onEvent: @Sendable (NewRemoteProbeBTLEServerReader.Event) -> Void
    private(set) var startCount = 0
    private(set) var stopCount = 0
    var isRunning: Bool { startCount > stopCount }

    init(
        targetPeripheral: UUID?,
        onEvent: @escaping @Sendable (NewRemoteProbeBTLEServerReader.Event) -> Void
    ) {
        self.targetPeripheral = targetPeripheral
        self.onEvent = onEvent
    }

    func start() {
        startCount += 1
    }

    func stop() {
        stopCount += 1
    }
}

@Suite("New remote probe hardening")
struct NewRemoteProbeHardeningTests {
    @MainActor
    @Test func switchingTargetResetsCapturedButtonsVoiceAndLogsWhileSameTargetPreservesProgress() {
        let controller = NewRemoteProbeController()
        let remoteA = UUID()
        let remoteB = UUID()

        controller.selectedBLEID = remoteA
        controller.selectedHIDID = "hid-remote-a"
        controller.advanceFromDeviceSelection()
        controller.advanceToStandardButtons()

        let okID = NewRemoteProbeButtonSlot.ok.rawValue
        controller.selectButtonID(okID)
        controller.handleHIDInputReport(reportID: 1, data: Data([0x01, 0x0A, 0x00]))
        #expect(controller.buttonRecords.first(where: { $0.id == okID })?.status == .captured)

        controller.advanceToCustomButtons()
        controller.beginFreeformButtonCapture()
        controller.freeformButtonLabel = "Star"
        controller.handleHIDInputReport(reportID: 1, data: Data([0x01, 0x0B, 0x00]))
        controller.commitFreeformButtonAndPrepareNext()
        #expect(controller.customButtonRecords.count == 1)

        controller.advanceToVoiceCapture()
        controller.startVoiceCapture(mode: .tapMode)
        controller.stopVoiceCapture()
        #expect(controller.tapVoiceAttempt.tested)

        controller.advanceToReviewAndExport()
        #expect(!controller.renderedReportText.isEmpty)

        // Navigating back to selectDevice and advancing with the SAME target preserves progress.
        controller.step = .selectDevice
        controller.advanceFromDeviceSelection()
        #expect(controller.buttonRecords.first(where: { $0.id == okID })?.status == .captured)
        #expect(controller.customButtonRecords.count == 1)
        #expect(controller.tapVoiceAttempt.tested)

        // Switching to a DIFFERENT target resets all captured state.
        controller.step = .selectDevice
        controller.selectedBLEID = remoteB
        controller.selectedHIDID = "hid-remote-b"
        controller.advanceFromDeviceSelection()

        #expect(controller.standardButtonRecords.allSatisfy { $0.status == .pending && $0.events.isEmpty && $0.btleServerEvents.isEmpty })
        #expect(controller.customButtonRecords.isEmpty)
        #expect(controller.activeButtonID == NewRemoteProbeButtonSlot.ok.rawValue)
        #expect(!controller.isCapturingFreeformButton)
        #expect(!controller.tapVoiceAttempt.tested)
        #expect(!controller.holdVoiceAttempt.tested)
        #expect(!controller.hostInitiatedVoiceAttempt.tested)
        #expect(!controller.btleLogRedactedObserved)
        #expect(controller.renderedReportText.isEmpty)
        #expect(controller.probeLogLines.count == 1) // Only the fresh BLE probe log line for remoteB
    }

    @MainActor
    @Test func btleLogCaptureRestartsWhenReenteringStandardButtonsAndStaysBounded() {
        let controller = NewRemoteProbeController()
        let targetID = UUID()
        var createdReaders: [MockProbeBTLEServerLogReader] = []

        controller.makeBTLEServerLogReader = { peripheralID, onEvent in
            let reader = MockProbeBTLEServerLogReader(targetPeripheral: peripheralID, onEvent: onEvent)
            createdReaders.append(reader)
            return reader
        }

        controller.selectedBLEID = targetID
        controller.advanceFromDeviceSelection()
        controller.advanceToStandardButtons()

        // Disabled by default: entering standard buttons does not start a reader.
        #expect(createdReaders.isEmpty)
        #expect(!controller.btleLogCaptureEnabled)

        // User enables capture -> starts reader #1.
        controller.setBTLELogCaptureEnabled(true)
        #expect(createdReaders.count == 1)
        #expect(createdReaders.filter(\.isRunning).count == 1)
        #expect(createdReaders[0].targetPeripheral == targetID)

        // Going back to probeBluetooth stops reader #1 while keeping the user toggle enabled.
        controller.goBack()
        #expect(controller.step == .probeBluetooth)
        #expect(controller.btleLogCaptureEnabled)
        #expect(createdReaders.filter(\.isRunning).isEmpty)

        // Re-entering captureStandardButtons must restart BTLE log capture with reader #2.
        controller.advanceToStandardButtons()
        #expect(controller.step == .captureStandardButtons)
        #expect(createdReaders.count == 2)
        #expect(createdReaders.filter(\.isRunning).count == 1)
        #expect(createdReaders[1].isRunning)

        // Stale event from reader #1 is ignored; live event from reader #2 is captured.
        let okID = NewRemoteProbeButtonSlot.ok.rawValue
        controller.selectButtonID(okID)
        createdReaders[0].onEvent(.report(
            reportID: 1,
            data: Data([0x99, 0x00]),
            attributedToTarget: true,
            peripheralUUID: targetID,
            dispatchDeltaMilliseconds: 5,
            attributionReason: "matched_indication"
        ))
        #expect(controller.buttonRecords.first(where: { $0.id == okID })?.btleServerEvents.isEmpty == true)

        createdReaders[1].onEvent(.report(
            reportID: 1,
            data: Data([0x0A, 0x00]),
            attributedToTarget: true,
            peripheralUUID: targetID,
            dispatchDeltaMilliseconds: 5,
            attributionReason: "matched_indication"
        ))
        #expect(controller.buttonRecords.first(where: { $0.id == okID })?.status == .captured)
        #expect(controller.buttonRecords.first(where: { $0.id == okID })?.btleServerEvents.count == 1)

        // Advancing to voice stops reader #2; going back to custom buttons restarts reader #3; stopAll stops it.
        controller.advanceToVoiceCapture()
        #expect(createdReaders.filter(\.isRunning).isEmpty)

        controller.goBack()
        #expect(controller.step == .captureCustomButtons)
        #expect(createdReaders.count == 3)
        #expect(createdReaders.filter(\.isRunning).count == 1)

        controller.stopAll()
        #expect(createdReaders.filter(\.isRunning).isEmpty)
    }
}
