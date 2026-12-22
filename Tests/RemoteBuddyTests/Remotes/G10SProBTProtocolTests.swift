import Foundation
import Testing
@testable import RemoteBuddy

struct G10SProBTProtocolTests {
    @Test func candidateNamesMatchG10RemoteAndRejectT1Remote() {
        #expect(G10SProBTProtocol.isCandidateName("G10_REMOTE"))
        #expect(G10SProBTProtocol.isCandidateName("g10-remote"))
        #expect(G10SProBTProtocol.isCandidateName("G10S Pro BT"))
        #expect(!G10SProBTProtocol.isCandidateName("T1-Remote"))
        #expect(!G10SProBTProtocol.isCandidateName("Chromecast Remote"))
        #expect(!G10SProBTProtocol.isCandidateName(nil))

        #expect(T1RemoteProtocol.isCandidateName("T1-Remote"))
        #expect(!T1RemoteProtocol.isCandidateName("G10_REMOTE"))
        #expect(ForeignVoiceRemoteProduct.isExcludedFromT1CloneFallback("G10_REMOTE"))
    }

    @Test func sharedVidPidDisambiguatesByProductNameAndSavedProfile() {
        let shared = RemoteHIDIdentity(vendorID: 0x620A, productID: 0x0407)

        // Unregistered devices sharing 620A:0407 require matching product name.
        #expect(HIDRemoteMonitor.matchesProtocolFamily(
            .g10sProBT, identity: shared, fingerprint: "fp-g10", productName: "G10_REMOTE", profiles: []
        ))
        #expect(!HIDRemoteMonitor.matchesProtocolFamily(
            .t1Remote, identity: shared, fingerprint: "fp-g10", productName: "G10_REMOTE", profiles: []
        ))
        #expect(HIDRemoteMonitor.matchesProtocolFamily(
            .t1Remote, identity: shared, fingerprint: "fp-t1", productName: "T1-Remote", profiles: []
        ))
        #expect(!HIDRemoteMonitor.matchesProtocolFamily(
            .g10sProBT, identity: shared, fingerprint: "fp-t1", productName: "T1-Remote", profiles: []
        ))
        #expect(!HIDRemoteMonitor.matchesProtocolFamily(
            .t1Remote, identity: shared, fingerprint: "fp-unknown", productName: nil, profiles: []
        ))
        #expect(!HIDRemoteMonitor.matchesProtocolFamily(
            .g10sProBT, identity: shared, fingerprint: "fp-unknown", productName: nil, profiles: []
        ))

        // Saved profile ownership wins even when productName is unavailable.
        let emptyMappings = RemoteDeviceMappings(
            buttonBindings: [:],
            buttonShortcuts: [:],
            secondaryButtonBindings: [:]
        )
        let g10Profile = RemoteDeviceProfile(
            model: .g10sProBT,
            hidFingerprint: "fp-g10",
            mappings: emptyMappings
        )
        #expect(HIDRemoteMonitor.matchesProtocolFamily(
            .g10sProBT, identity: shared, fingerprint: "fp-g10", productName: nil, profiles: [g10Profile]
        ))
        #expect(!HIDRemoteMonitor.matchesProtocolFamily(
            .t1Remote, identity: shared, fingerprint: "fp-g10", productName: "T1-Remote", profiles: [g10Profile]
        ))
    }

    @Test func decodesAllIssue512ButtonsAndIgnoresAirMouse() {
        // Report 1 keyboard samples from Issue #512.
        #expect(G10SProBTProtocol.usages(reportID: 1, data: Data([0x01, 0, 0, 0x28, 0, 0, 0, 0, 0])) == [RemoteButton.ok.hidUsage])
        #expect(G10SProBTProtocol.usages(reportID: 1, data: Data([0x01, 0, 0, 0x52, 0, 0, 0, 0, 0])) == [RemoteButton.up.hidUsage])
        #expect(G10SProBTProtocol.usages(reportID: 1, data: Data([0x01, 0, 0, 0x51, 0, 0, 0, 0, 0])) == [RemoteButton.down.hidUsage])
        #expect(G10SProBTProtocol.usages(reportID: 1, data: Data([0x01, 0, 0, 0x50, 0, 0, 0, 0, 0])) == [RemoteButton.left.hidUsage])
        #expect(G10SProBTProtocol.usages(reportID: 1, data: Data([0x01, 0, 0, 0x4F, 0, 0, 0, 0, 0])) == [RemoteButton.right.hidUsage])
        #expect(G10SProBTProtocol.usages(reportID: 1, data: Data([0x01, 0, 0, 0, 0x65, 0, 0, 0, 0])) == [RemoteButton.menu.hidUsage])
        #expect(G10SProBTProtocol.usages(reportID: 1, data: Data([0x01, 0, 0, 0x4B, 0, 0, 0, 0, 0])) == [RemoteButton.pageUp.hidUsage])
        #expect(G10SProBTProtocol.usages(reportID: 1, data: Data([0x01, 0, 0, 0x4E, 0, 0, 0, 0, 0])) == [RemoteButton.pageDown.hidUsage])
        #expect(G10SProBTProtocol.usages(reportID: 1, data: Data([0x01, 0, 0, 0x2A, 0, 0, 0, 0, 0])) == [RemoteButton.delete.hidUsage])

        // Report 2 consumer samples from Issue #512.
        #expect(G10SProBTProtocol.usages(reportID: 2, data: Data([0x02, 0x24, 0x02])) == [RemoteButton.back.hidUsage])
        #expect(G10SProBTProtocol.usages(reportID: 2, data: Data([0x02, 0x23, 0x02])) == [RemoteButton.home.hidUsage])
        #expect(G10SProBTProtocol.usages(reportID: 2, data: Data([0x02, 0xE9, 0x00])) == [RemoteButton.volumeUp.hidUsage])
        #expect(G10SProBTProtocol.usages(reportID: 2, data: Data([0x02, 0xEA, 0x00])) == [RemoteButton.volumeDown.hidUsage])
        #expect(G10SProBTProtocol.usages(reportID: 2, data: Data([0x02, 0xE2, 0x00])) == [RemoteButton.mute.hidUsage])
        #expect(G10SProBTProtocol.usages(reportID: 2, data: Data([0x02, 0xCD, 0x00])) == [RemoteButton.playPause.hidUsage])
        #expect(G10SProBTProtocol.usages(reportID: 2, data: Data([0x02, 0x00, 0x00])) == [])

        // Voice AC Search (0x0221) signals rising edge without mapping to a button.
        #expect(G10SProBTProtocol.decodeHIDReportForMonitor(reportID: 2, data: Data([0x02, 0x21, 0x02])) == .ignore(voiceSearchPressed: true))

        // Report 3 power key.
        #expect(G10SProBTProtocol.usages(reportID: 3, data: Data([0x03, 0x01])) == [RemoteButton.power.hidUsage])
        #expect(G10SProBTProtocol.usages(reportID: 3, data: Data([0x03, 0x00])) == [])

        // Report 4 air mouse is ignored.
        #expect(G10SProBTProtocol.decodeHIDReportForMonitor(reportID: 4, data: Data([0x04, 0x00, 0xFF, 0x02, 0x00])) == .ignore(voiceSearchPressed: nil))
    }

    @Test @MainActor func adapterEmitsVoiceSearchEdgeOnlyOncePerPressAndKeepsHeldKeys() {
        let adapter = G10SProBTHIDAdapter()
        var pressCount = 0
        adapter.onVoiceSearchPressed = { pressCount += 1 }

        // Hold VolumeUp on Report 2, then receive mouse motion on Report 4.
        _ = adapter.decodeReport(
            reportID: 2, data: Data([0x02, 0xE9, 0x00]), descriptor: nil,
            origin: .iohid, source: "test", model: .g10sProBT, googleIndexedReportsIncludeID: false, now: 1.0
        )
        if case .ignored = adapter.decodeReport(
            reportID: 4, data: Data([0x04, 0x00, 0x01, 0x02, 0x00]), descriptor: nil,
            origin: .iohid, source: "test", model: .g10sProBT, googleIndexedReportsIncludeID: false, now: 1.1
        ) {
            // Expected.
        } else {
            Issue.record("Expected mouse report to be ignored")
        }
        if case let .mapped(report, _) = adapter.decodeReport(
            reportID: 1, data: Data([0x01, 0, 0, 0x4B, 0, 0, 0, 0, 0]), descriptor: nil,
            origin: .iohid, source: "test", model: .g10sProBT, googleIndexedReportsIncludeID: false, now: 1.2
        ) {
            #expect(report.mappedUsages.contains(RemoteButton.volumeUp.hidUsage))
            #expect(report.mappedUsages.contains(RemoteButton.pageUp.hidUsage))
        } else {
            Issue.record("Expected keyboard report to map alongside consumer hold")
        }

        // Duplicate 0x0221 press fires callback only once until released with 0x0000.
        _ = adapter.decodeReport(
            reportID: 2, data: Data([0x02, 0x21, 0x02]), descriptor: nil,
            origin: .iohid, source: "test", model: .g10sProBT, googleIndexedReportsIncludeID: false, now: 2.0
        )
        _ = adapter.decodeReport(
            reportID: 2, data: Data([0x02, 0x21, 0x02]), descriptor: nil,
            origin: .iohid, source: "test", model: .g10sProBT, googleIndexedReportsIncludeID: false, now: 2.1
        )
        #expect(pressCount == 1)

        _ = adapter.decodeReport(
            reportID: 2, data: Data([0x02, 0x00, 0x00]), descriptor: nil,
            origin: .iohid, source: "test", model: .g10sProBT, googleIndexedReportsIncludeID: false, now: 2.2
        )
        _ = adapter.decodeReport(
            reportID: 2, data: Data([0x02, 0x21, 0x02]), descriptor: nil,
            origin: .iohid, source: "test", model: .g10sProBT, googleIndexedReportsIncludeID: false, now: 2.3
        )
        #expect(pressCount == 2)
    }

    @Test func atvvCapabilitiesMatchIssue512() {
        let caps = ATVVCapabilities.parse(Data([0x0B, 0x01, 0x00, 0x02, 0x03, 0x00, 0x80, 0x00, 0x00]))
        #expect(caps != nil)
        #expect(caps?.version == 0x0100)
        #expect(caps?.selectedCodec == 0x02)
        #expect(caps?.frameSize == 128)
        #expect(caps?.sampleRate == 16_000)
        #expect(caps?.frameFormat == .rawADPCM)

        var readiness = G10SProBTReadiness()
        let acceptedCaps = readiness.acceptCapabilities(caps!)
        #expect(acceptedCaps)
        #expect(!readiness.isReady)
        let acceptedIdentity = readiness.acceptIdentity(.g10sProBT)
        #expect(acceptedIdentity)
        #expect(readiness.isReady)
    }

    @Test @MainActor func bleAdmissionSeparatesG10RemoteFromT1Remote() {
        @MainActor
        final class SpyDelegate: BluetoothRemoteBridgeDelegate {
            func bluetoothBridge(_ bridge: BluetoothRemoteBridge, didChange state: BluetoothBridgeState) {}
            func bluetoothBridgeDidStartVoice(_ bridge: BluetoothRemoteBridge) {}
            func bluetoothBridgeDidStopVoice(_ bridge: BluetoothRemoteBridge, stop: BluetoothVoiceStop) {}
            func bluetoothBridge(_ bridge: BluetoothRemoteBridge, didDecode samples: [Int16]) {}
            func bluetoothBridge(_ bridge: BluetoothRemoteBridge, didUpdateBatteryLevel level: Int?) {}
            func bluetoothBridge(_ bridge: BluetoothRemoteBridge, didIdentifyRemoteModel model: RemoteModel) {}
            func bluetoothBridge(_ bridge: BluetoothRemoteBridge, didUpdatePowerState state: RemotePowerState?) {}
            func bluetoothBridgeDeviceNameDidChange(_ bridge: BluetoothRemoteBridge) {}
        }

        let decisionG10 = VoiceRemoteAdmission.decide(
            identifier: UUID(),
            targetIdentifier: nil,
            advertisesVoiceService: true,
            name: "G10_REMOTE",
            advertisedName: "G10_REMOTE",
            enabledFamilies: .allSupported,
            adoptUnidentifiedATVVAsT1: true
        )
        #expect(decisionG10 == .adoptRecognizedName("G10_REMOTE"))

        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let spy = SpyDelegate()
        let bridge = BluetoothRemoteBridge(
            settings: settings,
            delegate: spy,
            enabledFamilies: .allSupported,
            adoptUnidentifiedATVVAsT1: { true }
        )
        _ = bridge.admitCandidate(
            identifier: UUID(),
            advertisesVoiceService: true,
            name: "G10_REMOTE",
            advertisedName: "G10_REMOTE"
        )
        #expect(bridge.candidateFamily == .g10sProBT)

        _ = bridge.admitCandidate(
            identifier: UUID(),
            advertisesVoiceService: true,
            name: "T1-Remote",
            advertisedName: "T1-Remote"
        )
        #expect(bridge.candidateFamily == .t1Remote)
    }

    @Test @MainActor func secondPressAudioStartClosesStreamWithMicCloseInsteadOfRestarting() async {
        @MainActor
        final class SpyDelegate: BluetoothRemoteBridgeDelegate {
            var startCount = 0
            var stopCount = 0
            func bluetoothBridge(_ bridge: BluetoothRemoteBridge, didChange state: BluetoothBridgeState) {}
            func bluetoothBridgeDidStartVoice(_ bridge: BluetoothRemoteBridge) { startCount += 1 }
            func bluetoothBridgeDidStopVoice(_ bridge: BluetoothRemoteBridge, stop: BluetoothVoiceStop) { stopCount += 1 }
            func bluetoothBridge(_ bridge: BluetoothRemoteBridge, didDecode samples: [Int16]) {}
            func bluetoothBridge(_ bridge: BluetoothRemoteBridge, didUpdateBatteryLevel level: Int?) {}
            func bluetoothBridge(_ bridge: BluetoothRemoteBridge, didIdentifyRemoteModel model: RemoteModel) {}
            func bluetoothBridge(_ bridge: BluetoothRemoteBridge, didUpdatePowerState state: RemotePowerState?) {}
            func bluetoothBridgeDeviceNameDidChange(_ bridge: BluetoothRemoteBridge) {}
        }

        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let spy = SpyDelegate()
        let audioQueue = DispatchQueue(label: "g10s.second.press.audio")
        let audioPipeline = BluetoothAudioPipeline(queue: audioQueue)
        func flushAudio() async {
            await withCheckedContinuation { continuation in
                audioQueue.async {
                    DispatchQueue.main.async {
                        continuation.resume()
                    }
                }
            }
        }

        var writtenCommands: [Data] = []
        let bridge = BluetoothRemoteBridge(
            settings: settings,
            delegate: spy,
            targetIdentifier: UUID(),
            enabledFamilies: .allSupported,
            audioPipeline: audioPipeline
        )
        bridge.audioStallTimeout = nil
        defer { bridge.stop() }
        bridge.testingControlWriteHandler = { data in
            writtenCommands.append(data)
            return true
        }
        bridge.simulateG10SReadyStateForTesting()

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x04]))
        await flushAudio()
        #expect(spy.startCount == 1)
        #expect(writtenCommands.isEmpty)

        // Second voice press on G10S Pro BT sends AUDIO_START (0x04) again while streaming.
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x04]))
        await flushAudio()
        #expect(spy.startCount == 1)
        #expect(writtenCommands == [Data([0x0D, 0x04])])
    }

    @Test @MainActor func hidVoiceSearchFallbackOpensMicOnlyWhenNoATVVControlArrives() async {
        @MainActor
        final class SpyDelegate: BluetoothRemoteBridgeDelegate {
            var startCount = 0
            func bluetoothBridge(_ bridge: BluetoothRemoteBridge, didChange state: BluetoothBridgeState) {}
            func bluetoothBridgeDidStartVoice(_ bridge: BluetoothRemoteBridge) { startCount += 1 }
            func bluetoothBridgeDidStopVoice(_ bridge: BluetoothRemoteBridge, stop: BluetoothVoiceStop) {}
            func bluetoothBridge(_ bridge: BluetoothRemoteBridge, didDecode samples: [Int16]) {}
            func bluetoothBridge(_ bridge: BluetoothRemoteBridge, didUpdateBatteryLevel level: Int?) {}
            func bluetoothBridge(_ bridge: BluetoothRemoteBridge, didIdentifyRemoteModel model: RemoteModel) {}
            func bluetoothBridge(_ bridge: BluetoothRemoteBridge, didUpdatePowerState state: RemotePowerState?) {}
            func bluetoothBridgeDeviceNameDidChange(_ bridge: BluetoothRemoteBridge) {}
        }

        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let spy = SpyDelegate()
        var writtenCommands: [Data] = []
        let bridge = BluetoothRemoteBridge(
            settings: settings,
            delegate: spy,
            targetIdentifier: UUID(),
            enabledFamilies: .allSupported
        )
        bridge.audioStallTimeout = nil
        defer { bridge.stop() }
        bridge.testingControlWriteHandler = { data in
            writtenCommands.append(data)
            return true
        }
        bridge.simulateG10SReadyStateForTesting()

        // When no 0x04/0x08 arrives, fallback sends MIC_OPEN (0C 00).
        bridge.handleHIDVoiceSearchFallback(delay: 0.01)
        try? await Task.sleep(for: .milliseconds(80))
        #expect(writtenCommands == [Data([0x0C, 0x00])])

        // On a fresh ready bridge, arriving 0x04 cancels fallback before it fires.
        var cancelledCommands: [Data] = []
        let bridge2 = BluetoothRemoteBridge(
            settings: settings,
            delegate: spy,
            targetIdentifier: UUID(),
            enabledFamilies: .allSupported
        )
        bridge2.audioStallTimeout = nil
        defer { bridge2.stop() }
        bridge2.testingControlWriteHandler = { data in
            cancelledCommands.append(data)
            return true
        }
        bridge2.simulateG10SReadyStateForTesting()
        bridge2.handleHIDVoiceSearchFallback(delay: 0.04)
        bridge2.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x05]))
        try? await Task.sleep(for: .milliseconds(100))
        #expect(!cancelledCommands.contains(Data([0x0C, 0x00])))
    }

    @Test @MainActor func postOnboardingButtonPressDoesNotAutoRegisterUnregisteredFingerprint() {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        settings.onboardingCompletedVersion = AppSettings.currentOnboardingVersion
        settings.remoteDeviceProfiles = []

        let model = BridgeAppModel(
            settings: settings,
            initialAudioDevices: [],
            onboardingWindowIsActive: { false }
        )
        let monitor = model.makeHIDMonitor(
            profileID: nil,
            targetFingerprint: "unregistered-fp",
            runtimePermissions: { true }
        )

        let result = monitor.onButtonPressed?(nil, "unregistered-fp", .back)
        #expect(result == nil)
        #expect(settings.remoteDeviceProfiles.isEmpty)
    }

    @Test func addRemoteSetupDeviceOrderMatchesRequestedSequence() {
        #expect(RemoteSetupDevice.allCases == [
            .chromecastG9N9N,
            .g10sProBT,
            .xiaomi,
            .t1Remote,
            .googleStreamerGY3LE,
            .siriRemote,
        ])
    }

    @Test @MainActor func removingMisregisteredT1ProfileAllowsImmediateG10SProBTRegistrationAndBinding() {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let sharedBluetoothID = UUID()

        let t1ProfileID = settings.registerBluetoothRemote(identifier: sharedBluetoothID, model: .t1Remote)
        settings.bindHIDFingerprint("fp-shared", to: t1ProfileID)
        #expect(settings.removeRemoteProfile(t1ProfileID))
        #expect(settings.remoteDeviceProfiles.isEmpty)
        #expect(settings.profileID(forBluetoothIdentifier: sharedBluetoothID) == nil)
        #expect(settings.profileID(forHIDFingerprint: "fp-shared") == nil)

        let g10ProfileID = settings.registerBluetoothRemote(identifier: sharedBluetoothID, model: .g10sProBT)
        #expect(settings.bindCompatibleHID(.init(identity: .g10sProBT, fingerprint: "fp-shared"), to: g10ProfileID))
        #expect(settings.profileID(forHIDFingerprint: "fp-shared") == g10ProfileID)
        #expect(settings.remoteDeviceProfiles.first(where: { $0.id == g10ProfileID })?.model == .g10sProBT)
    }
}
