import CoreGraphics
import Foundation
import Testing
@testable import RemoteBuddy
@testable import RemoteHIDHelperSupport

struct RemoteHIDHelperSupportTests {
    @Test func isAllowedDeviceEnforcesAllowlistAndBlocksBuiltins() {
        #expect(
            RemoteHIDHelper.isAllowedDevice(
                vendorID: 0x620A,
                productID: 0x0407,
                transport: "Bluetooth Low Energy"
            )
        )
        #expect(
            RemoteHIDHelper.isAllowedDevice(
                vendorID: 0x2717,
                productID: 0x32B8,
                transport: "Bluetooth Low Energy"
            )
        )
        #expect(
            RemoteHIDHelper.isAllowedDevice(
                vendorID: 0x18D1,
                productID: 0x9450,
                transport: "Bluetooth Low Energy"
            )
        )
        #expect(
            RemoteHIDHelper.isAllowedDevice(
                vendorID: 0x18D1,
                productID: 0x9451,
                transport: "Bluetooth Low Energy"
            )
        )
        #expect(
            !RemoteHIDHelper.isAllowedDevice(
                vendorID: 0x05AC,
                productID: 0x024F,
                transport: "Bluetooth"
            )
        )
        #expect(
            !RemoteHIDHelper.isAllowedDevice(
                vendorID: 0x004C,
                productID: 0x0269,
                transport: "Bluetooth Low Energy"
            )
        )
        for blockedTransport in ["SPI", "spi", "FIFO", "AID"] {
            #expect(
                !RemoteHIDHelper.isAllowedDevice(
                    vendorID: 0x620A,
                    productID: 0x0407,
                    transport: blockedTransport
                )
            )
        }
        #expect(
            !RemoteHIDHelper.isAllowedDevice(
                vendorID: 0x1234,
                productID: 0x5678,
                transport: "USB"
            )
        )
        // Custom compatible BLE bindings are allowed only when explicitly authorized.
        #expect(
            RemoteHIDHelper.isAllowedDevice(
                vendorID: 0x1234,
                productID: 0x5678,
                transport: "Bluetooth Low Energy",
                authorizedCustomVendorID: 0x1234,
                authorizedCustomProductID: 0x5678
            )
        )
        #expect(
            !RemoteHIDHelper.isAllowedDevice(
                vendorID: 0x1234,
                productID: 0x5678,
                transport: "USB",
                authorizedCustomVendorID: 0x1234,
                authorizedCustomProductID: 0x5678
            )
        )
        #expect(
            !RemoteHIDHelper.isAllowedDevice(
                vendorID: 0x05AC,
                productID: 0x5678,
                transport: "Bluetooth Low Energy",
                authorizedCustomVendorID: 0x05AC,
                authorizedCustomProductID: 0x5678
            )
        )
        #expect(
            !RemoteHIDHelper.isAllowedDevice(
                vendorID: 0x1234,
                productID: 0x5679,
                transport: "Bluetooth Low Energy",
                authorizedCustomVendorID: 0x1234,
                authorizedCustomProductID: 0x5678
            )
        )
        #expect(
            !RemoteHIDHelper.isAllowedDevice(
                vendorID: 0x1234,
                productID: 0x0000,
                transport: "Bluetooth Low Energy",
                authorizedCustomVendorID: 0x1234,
                authorizedCustomProductID: 0x0000
            )
        )
    }

    @Test func sequenceTrackerDetectsStaleAndGapFrames() {
        var tracker = RemoteHIDHelper.SequenceTracker()
        #expect(tracker.observe(0) == .stale)
        #expect(tracker.observe(1) == .accept)
        #expect(tracker.observe(2) == .accept)
        #expect(tracker.observe(2) == .stale)
        #expect(tracker.observe(1) == .stale)
        #expect(tracker.observe(4) == .gap(expected: 3, actual: 4))
    }

    @Test func codeSigningRequirementValidatesIdentityAndLeafHash() {
        let upperHash = "ABCDEF0123456789ABCDEF0123456789ABCDEF01"
        #expect(
            RemoteHIDHelper.codeSigningRequirement(
                bundleIdentifier: "com.zfdang.remote-buddy",
                leafCertificateSHA1Hex: upperHash
            ) == "identifier \"com.zfdang.remote-buddy\" and certificate leaf = H\"abcdef0123456789abcdef0123456789abcdef01\""
        )
        #expect(
            RemoteHIDHelper.codeSigningRequirement(
                bundleIdentifier: "com.zfdang.remote-buddy",
                leafCertificateSHA1Hex: "too-short"
            ) == nil
        )
        #expect(
            RemoteHIDHelper.codeSigningRequirement(
                bundleIdentifier: "com.zfdang.remote-buddy",
                leafCertificateSHA1Hex: String(repeating: "g", count: 40)
            ) == nil
        )
        #expect(
            RemoteHIDHelper.codeSigningRequirement(
                bundleIdentifier: "",
                leafCertificateSHA1Hex: upperHash
            ) == nil
        )
        #expect(
            RemoteHIDHelper.codeSigningRequirement(
                bundleIdentifier: "bad\"id",
                leafCertificateSHA1Hex: upperHash
            ) == nil
        )
    }

    @Test func g10sMouseReportDecodesSignedDeltasAndButtons() {
        let withID = Data([0x04, 0x01, 0x03, 0xFE, 0xFF])
        let decodedWithID = G10SProBTProtocol.decodeMouseReport(reportID: 4, data: withID)
        #expect(
            decodedWithID == G10SProBTProtocol.MouseReport(
                buttons: 0x01,
                deltaX: 3,
                deltaY: -2,
                wheel: -1
            )
        )
        #expect(decodedWithID?.leftButtonPressed == true)

        let payloadOnly = Data([0x00, 0xFB, 0x05, 0x02])
        let decodedPayload = G10SProBTProtocol.decodeMouseReport(reportID: 4, data: payloadOnly)
        #expect(
            decodedPayload == G10SProBTProtocol.MouseReport(
                buttons: 0x00,
                deltaX: -5,
                deltaY: 5,
                wheel: 2
            )
        )
        #expect(decodedPayload?.leftButtonPressed == false)

        #expect(G10SProBTProtocol.decodeMouseReport(reportID: 1, data: withID) == nil)
        #expect(G10SProBTProtocol.decodeMouseReport(reportID: 4, data: Data([0x04, 0x00])) == nil)
    }

    @Test func airMouseStateClampsTracksClickCountAndPreventsStuckButton() {
        let displays = [CGRect(x: 0, y: 0, width: 100, height: 100)]
        var state = AirMouseState()

        let moved = state.actions(
            for: .init(buttons: 0, deltaX: 10, deltaY: -20, wheel: 0),
            currentLocation: CGPoint(x: 5, y: 5),
            displays: displays,
            now: 1.0,
            doubleClickInterval: 0.5
        )
        #expect(moved == [.move(point: CGPoint(x: 15, y: 0), deltaX: 10, deltaY: -20)])

        let down1 = state.actions(
            for: .init(buttons: 1, deltaX: 0, deltaY: 0, wheel: 0),
            currentLocation: CGPoint(x: 15, y: 0),
            displays: displays,
            now: 1.1,
            doubleClickInterval: 0.5
        )
        #expect(down1 == [.leftDown(point: CGPoint(x: 15, y: 0), clickCount: 1)])
        let up1 = state.actions(
            for: .init(buttons: 0, deltaX: 0, deltaY: 0, wheel: 0),
            currentLocation: CGPoint(x: 15, y: 0),
            displays: displays,
            now: 1.2,
            doubleClickInterval: 0.5
        )
        #expect(up1 == [.leftUp(point: CGPoint(x: 15, y: 0), clickCount: 1)])

        // Second click within interval and distance becomes clickCount 2 (double click).
        let down2 = state.actions(
            for: .init(buttons: 1, deltaX: 0, deltaY: 0, wheel: 0),
            currentLocation: CGPoint(x: 16, y: 1),
            displays: displays,
            now: 1.35,
            doubleClickInterval: 0.5
        )
        #expect(down2 == [.leftDown(point: CGPoint(x: 16, y: 1), clickCount: 2)])

        let drag = state.actions(
            for: .init(buttons: 1, deltaX: 10, deltaY: 12, wheel: 0),
            currentLocation: CGPoint(x: 16, y: 1),
            displays: displays,
            now: 1.4,
            doubleClickInterval: 0.5
        )
        #expect(drag == [.leftDrag(point: CGPoint(x: 26, y: 13), deltaX: 10, deltaY: 12, clickCount: 2)])

        let releasedOnError = state.releaseActions(currentLocation: CGPoint(x: 26, y: 13))
        #expect(releasedOnError == [.leftUp(point: CGPoint(x: 26, y: 13), clickCount: 2)])
        #expect(!state.leftButtonPressed)
        #expect(state.releaseActions(currentLocation: CGPoint(x: 26, y: 13)).isEmpty)

        // Click after timeout resets clickCount back to 1.
        let downAfterTimeout = state.actions(
            for: .init(buttons: 1, deltaX: 0, deltaY: 0, wheel: 0),
            currentLocation: CGPoint(x: 26, y: 13),
            displays: displays,
            now: 3.0,
            doubleClickInterval: 0.5
        )
        #expect(downAfterTimeout == [.leftDown(point: CGPoint(x: 26, y: 13), clickCount: 1)])
    }

    @Test func seizurePolicyRequiresOutputReadyForG10S() {
        #expect(HIDRemoteMonitor.shouldAttemptSeizure(for: .g10sProBT, outputReady: true))
        #expect(!HIDRemoteMonitor.shouldAttemptSeizure(for: .g10sProBT, outputReady: false))
        #expect(!HIDRemoteMonitor.shouldAttemptSeizure(for: .t1Remote, outputReady: true))
        #expect(HIDRemoteMonitor.shouldAttemptSeizure(for: .xiaomi, outputReady: false))
        #expect(HIDRemoteMonitor.shouldAttemptSeizure(for: .googleATVV, outputReady: false))
        #expect(HIDRemoteMonitor.shouldAttemptSeizure(for: .onnVoiceRemote, outputReady: false))
    }

    @Test func startupPromptOnlyTriggersForConfiguredExistingUsersMissingHelper() {
        #expect(
            BridgeAppModel.shouldPromptHIDHelperSetupOnLaunch(
                isOnboardingComplete: true,
                hasConfiguredRemotes: true,
                status: .needsInputMonitoring(bundleVersion: "26.12.29 (1253)")
            )
        )
        #expect(
            BridgeAppModel.shouldPromptHIDHelperSetupOnLaunch(
                isOnboardingComplete: true,
                hasConfiguredRemotes: true,
                status: .notInstalled
            )
        )
        #expect(
            BridgeAppModel.shouldPromptHIDHelperSetupOnLaunch(
                isOnboardingComplete: true,
                hasConfiguredRemotes: true,
                status: .protocolMismatch(expected: 3, actual: 2, bundleVersion: "26.12.29 (1253)")
            )
        )
        #expect(
            !BridgeAppModel.shouldPromptHIDHelperSetupOnLaunch(
                isOnboardingComplete: true,
                hasConfiguredRemotes: true,
                status: .ready(bundleVersion: "26.12.29 (1253)")
            )
        )
        #expect(
            !BridgeAppModel.shouldPromptHIDHelperSetupOnLaunch(
                isOnboardingComplete: false,
                hasConfiguredRemotes: true,
                status: .needsInputMonitoring(bundleVersion: "26.12.29 (1253)")
            )
        )
        #expect(
            !BridgeAppModel.shouldPromptHIDHelperSetupOnLaunch(
                isOnboardingComplete: true,
                hasConfiguredRemotes: false,
                status: .needsInputMonitoring(bundleVersion: "26.12.29 (1253)")
            )
        )
        #expect(
            BridgeAppModel.shouldPromptHIDHelperSetupOnLaunch(
                isOnboardingComplete: true,
                hasConfiguredRemotes: true,
                status: .unreachable("transient")
            )
        )
    }

    @Test func onboardingGatingRequiresHIDHelperReadyWhenControlSourceSelected() {
        var capabilities = OnboardingCapabilities(
            bluetoothGranted: true,
            inputMonitoringGranted: true,
            hidHelperReady: false,
            accessibilityGranted: true,
            postEventAccessGranted: true,
            microphoneDriverInstalled: true,
            audioReady: true,
            audioOutputSelected: true
        )
        #expect(OnboardingFlowPolicy.missingSetupPermission(capabilities: capabilities) == .hidHelperNotReady)
        #expect(OnboardingFlowPolicy.missingRuntimePermission(hasSelectedControlSource: true, capabilities: capabilities) == .hidHelperNotReady)
        #expect(OnboardingFlowPolicy.missingRuntimePermission(hasSelectedControlSource: false, capabilities: capabilities) == nil)
        #expect(
            !OnboardingFlowPolicy.canContinue(
                from: .permissions,
                voiceTool: .unselected,
                capabilities: capabilities
            )
        )

        capabilities.hidHelperReady = true
        #expect(OnboardingFlowPolicy.missingSetupPermission(capabilities: capabilities) == nil)
        #expect(
            OnboardingFlowPolicy.canContinue(
                from: .permissions,
                voiceTool: .unselected,
                capabilities: capabilities
            )
        )
    }

    @MainActor @Test func helperDisconnectInterruptsSchedulesBackoffReconnectAndResetsOnStop() {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let scheduler = ControlledTestScheduler()
        let monitor = HIDRemoteMonitor(
            settings: settings,
            scheduler: scheduler,
            diagnosticLogger: { _ in }
        )

        var interruptedCount = 0
        var reconnectCount = 0
        monitor.onMonitoringInterrupted = { interruptedCount += 1 }
        monitor.helperReconnectHandler = { reconnectCount += 1 }

        monitor.handleActiveHelperDisconnect()
        #expect(interruptedCount == 1)
        #expect(monitor.helperReconnectAttempts == 1)
        #expect(reconnectCount == 0)

        scheduler.advance(to: 499)
        #expect(reconnectCount == 0)

        scheduler.advance(to: 500)
        #expect(reconnectCount == 1)

        // Second retry uses the next backoff delay (1,000 ms).
        monitor.scheduleHelperReconnectIfNeeded()
        #expect(monitor.helperReconnectAttempts == 2)
        scheduler.advance(to: 1_499)
        #expect(reconnectCount == 1)

        // Stopping cancels pending retries and resets backoff attempts.
        monitor.stop()
        #expect(monitor.helperReconnectAttempts == 0)
        #expect(monitor.helperReconnectTask == nil)
        scheduler.advance(to: 2_000)
        #expect(reconnectCount == 1)
    }
}
