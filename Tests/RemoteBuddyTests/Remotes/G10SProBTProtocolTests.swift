import Foundation
import Testing
@testable import RemoteBuddy

struct G10SProBTProtocolTests {
    @Test func candidateNamesMatchG10RemoteAndRejectT1Remote() {
        #expect(G10SProBTProtocol.isCandidateName("G10_REMOTE"))
        #expect(G10SProBTProtocol.isCandidateName("g10-remote"))
        #expect(G10SProBTProtocol.isCandidateName("G10S Pro BT"))
        #expect(G10SProBTProtocol.isCandidateName("G10"))
        #expect(G10SProBTProtocol.isCandidateName("  g10  "))
        #expect(G10SProBTProtocol.isCandidateName("My G10 Voice Remote"))
        #expect(!G10SProBTProtocol.isCandidateName("T1-Remote"))
        #expect(!G10SProBTProtocol.isCandidateName("Chromecast Remote"))
        #expect(!G10SProBTProtocol.isCandidateName(nil))

        #expect(T1RemoteProtocol.isCandidateName("T1-Remote"))
        #expect(!T1RemoteProtocol.isCandidateName("G10_REMOTE"))
        #expect(ForeignVoiceRemoteProduct.isExcludedFromT1CloneFallback("G10_REMOTE"))
        #expect(ForeignVoiceRemoteProduct.isExcludedFromT1CloneFallback("G10"))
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
            .g10sProBT, identity: shared, fingerprint: "fp-g10", productName: "G10", profiles: []
        ))
        #expect(!HIDRemoteMonitor.matchesProtocolFamily(
            .t1Remote, identity: shared, fingerprint: "fp-g10", productName: "G10", profiles: []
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

    @Test @MainActor func sharedIdentityUsesExplicitSetupOnlyForAmbiguousNames() {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        func matches(_ family: RemoteProtocolFamily, _ name: String?) -> Bool {
            HIDRemoteMonitor.matchesProtocolFamily(
                family, identity: .t1Remote, fingerprint: "new-hid", productName: name,
                setupFamily: settings.sharedHIDSetupFamily, profiles: settings.remoteDeviceProfiles
            )
        }
        settings.setOnboardingControlSource(.t1Remote)
        settings.setOnboardingStep(.remoteAvailability)
        #expect(!matches(.t1Remote, nil))
        settings.setOnboardingStep(.remote)
        #expect(matches(.t1Remote, "T1 Air Mouse"))
        #expect(!matches(.t1Remote, "G10_REMOTE"))
        #expect(matches(.g10sProBT, "G10_REMOTE"))
        #expect(!matches(.t1Remote, "Chromecast"))
        #expect(!matches(.t1Remote, "Remote G10"))
        settings.setOnboardingControlSource(.g10sProBT)
        settings.setOnboardingStep(.controls)
        #expect(matches(.g10sProBT, nil))
        #expect(!matches(.g10sProBT, "T1-Remote"))
        #expect(matches(.t1Remote, "T1-Remote"))
        #expect(!matches(.t1Remote, nil))
        settings.onboardingCompletedVersion = AppSettings.currentOnboardingVersion
        #expect(!matches(.g10sProBT, nil))
    }

    @Test @MainActor func unnamedVariantBindsOnlyToAnUnambiguousBLEProfileDuringSetup() {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let t1 = settings.registerBluetoothRemote(identifier: UUID(), model: .t1Remote)
        settings.setOnboardingControlSource(.t1Remote)
        settings.setOnboardingStep(.controls)
        func acceptsVariant() -> Bool {
            HIDRemoteMonitor.matchesProtocolFamily(
                .t1Remote, identity: .t1Remote, fingerprint: "variant",
                setupFamily: settings.sharedHIDSetupFamily, profiles: settings.remoteDeviceProfiles
            )
        }
        #expect(acceptsVariant())
        let other = settings.registerBluetoothRemote(identifier: UUID(), model: .g10sProBT)
        #expect(!acceptsVariant())
        settings.bindHIDFingerprint("other", to: other)
        #expect(acceptsVariant())
        #expect(settings.registerHIDRemote(fingerprint: "variant", model: .t1Remote) == t1)
        settings.onboardingCompletedVersion = AppSettings.currentOnboardingVersion
        #expect(acceptsVariant())
    }

    @Test @MainActor func missingBLENameDoesNotBindAConflictingSharedIdentity() {
        let candidate = RemoteHIDCandidate(binding: .init(identity: .t1Remote, fingerprint: "g10"), name: "G10_REMOTE")
        for model in [RemoteModel.t1Remote, .g10sProBT] {
            let match = BridgeAppModel.resolveHIDCandidate(
                forModel: model, identity: .t1Remote, expectedName: nil,
                availableCandidates: [candidate], boundFingerprints: []
            )
            #expect(match == (model == .g10sProBT ? candidate : nil))
        }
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

        // Voice AC Search (0x0221) replaces Report 2 Consumer usages (3-byte and 2-byte) and signals rising edge.
        #expect(G10SProBTProtocol.decodeHIDReportForMonitor(reportID: 2, data: Data([0x02, 0x21, 0x02])) == .usages([], voiceHoldPressed: false, voiceSearchPressed: true))
        #expect(G10SProBTProtocol.decodeHIDReportForMonitor(reportID: 2, data: Data([0x21, 0x02])) == .usages([], voiceHoldPressed: false, voiceSearchPressed: true))
        // Unrecognized Report 2 Consumer usage clears voiceSearchPressed.
        #expect(G10SProBTProtocol.decodeHIDReportForMonitor(reportID: 2, data: Data([0x02, 0x99, 0x02])) == .ignore(voiceSearchPressed: false))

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

        // Voice search (0x0221) releases held Report 2 Consumer usage (Vol+) while preserving Report 1 (PageUp);
        // duplicate 0x0221 press fires callback only once until released with 0x0000 or another Report 2 usage.
        if case let .mapped(report, _) = adapter.decodeReport(
            reportID: 2, data: Data([0x02, 0x21, 0x02]), descriptor: nil,
            origin: .iohid, source: "test", model: .g10sProBT, googleIndexedReportsIncludeID: false, now: 2.0
        ) {
            #expect(!report.mappedUsages.contains(RemoteButton.volumeUp.hidUsage))
            #expect(report.mappedUsages.contains(RemoteButton.pageUp.hidUsage))
        } else {
            Issue.record("Expected voice search to release Report 2 while preserving Report 1")
        }
        _ = adapter.decodeReport(
            reportID: 2, data: Data([0x02, 0x21, 0x02]), descriptor: nil,
            origin: .iohid, source: "test", model: .g10sProBT, googleIndexedReportsIncludeID: false, now: 2.1
        )
        #expect(pressCount == 1)

        // Unrecognized Report 2 Consumer report clears voiceSearchActive so next press fires again.
        _ = adapter.decodeReport(
            reportID: 2, data: Data([0x02, 0x99, 0x02]), descriptor: nil,
            origin: .iohid, source: "test", model: .g10sProBT, googleIndexedReportsIncludeID: false, now: 2.2
        )
        #expect(!adapter.voiceSearchActive)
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

        let clock = ControlledTestScheduler()
        clock.advance(to: 1_000)
        var writtenCommands: [Data] = []
        let bridge = BluetoothRemoteBridge(
            settings: settings,
            delegate: spy,
            targetIdentifier: UUID(),
            enabledFamilies: .allSupported,
            audioPipeline: audioPipeline,
            scheduleMicrophoneClose: clock.voiceSchedule
        )
        bridge.audioStallTimeout = nil
        defer { bridge.stop() }
        bridge.testingControlWriteHandler = { data in
            writtenCommands.append(data)
            return true
        }
        bridge.simulateG10SReadyStateForTesting(nowUptime: { Double(clock.now) / 1_000 })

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

    @Test @MainActor func hidVoiceSearchFallbackOpensMicOnlyWhenNoATVVControlArrives() {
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
        let clock = ControlledTestScheduler()
        clock.advance(to: 1_000)
        var writtenCommands: [Data] = []
        let bridge = BluetoothRemoteBridge(
            settings: settings,
            delegate: spy,
            targetIdentifier: UUID(),
            enabledFamilies: .allSupported,
            scheduleMicrophoneClose: clock.voiceSchedule
        )
        bridge.audioStallTimeout = nil
        defer { bridge.stop() }
        bridge.testingControlWriteHandler = { data in
            writtenCommands.append(data)
            return true
        }
        bridge.simulateG10SReadyStateForTesting(nowUptime: { Double(clock.now) / 1_000 })

        // When no 0x04/0x08 arrives, fallback sends MIC_OPEN (0C 00).
        bridge.handleHIDVoiceSearchFallback(delay: 0.01)
        clock.advance(to: 1_080)
        #expect(writtenCommands == [Data([0x0C, 0x00])])

        // On a fresh ready bridge, arriving 0x04 cancels fallback before it fires.
        var cancelledCommands: [Data] = []
        let bridge2 = BluetoothRemoteBridge(
            settings: settings,
            delegate: spy,
            targetIdentifier: UUID(),
            enabledFamilies: .allSupported,
            scheduleMicrophoneClose: clock.voiceSchedule
        )
        bridge2.audioStallTimeout = nil
        defer { bridge2.stop() }
        bridge2.testingControlWriteHandler = { data in
            cancelledCommands.append(data)
            return true
        }
        bridge2.simulateG10SReadyStateForTesting(nowUptime: { Double(clock.now) / 1_000 })
        bridge2.handleHIDVoiceSearchFallback(delay: 0.04)
        bridge2.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x05]))
        clock.advance(to: 1_180)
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
            .onnVoiceRemote,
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

    @Test func commonPhraseGlyphsProvideDistinctIconsForG10SExtraKeys() {
        #expect(CommonPhraseKeyGlyph.glyph(for: .pageUp) == .symbol("chevron.up.2"))
        #expect(CommonPhraseKeyGlyph.glyph(for: .pageDown) == .symbol("chevron.down.2"))
        #expect(CommonPhraseKeyGlyph.glyph(for: .delete) == .symbol("delete.left"))
        #expect(CommonPhraseKeyGlyph.glyph(for: .playPause) == .symbol("playpause"))
    }

    @Test @MainActor func holdingPageKeysScrollsUntilRelease() {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let id = settings.registerBluetoothRemote(identifier: UUID(), model: .g10sProBT)
        settings.selectRemoteProfile(id)
        for (key, action) in [(UInt8(0x4B), ButtonAction.scrollUp), (0x4E, .scrollDown)] {
            let clock = ControlledTestScheduler()
            var actions: [ButtonAction] = []
            let monitor = HIDRemoteMonitor(
                settings: settings, enabledFamilies: [.g10sProBT], profileID: id,
                scheduler: clock, runtimePermissions: { true }, nativeSuppressionAvailable: { true },
                actionPerformer: { _, _, configured in
                    actions.append(configured.action)
                    return true
                },
                frontmostBundleIdentifier: { "test.editor" }
            )
            monitor.connectSimulatedDevice(fingerprint: "page", profileID: id, isSeized: false)
            defer { monitor.disconnectSimulatedDevice() }
            monitor.currentReportFamily = .g10sProBT
            monitor.handleSimulatedReport(reportID: 1, data: Data([1, 0, 0, key, 0, 0, 0, 0, 0]))
            clock.advance(to: 600)
            #expect(actions.count > 1)
            #expect(actions.allSatisfy { $0 == action })
            let count = actions.count
            monitor.handleSimulatedReport(reportID: 1, data: Data(repeating: 0, count: 8))
            clock.advance(to: 1_200)
            #expect(actions.count == count)
        }
    }

    @Test @MainActor func pageKeysRepeatByDefaultAndRespectExplicitBindings() {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let id = settings.registerBluetoothRemote(identifier: UUID(), model: .g10sProBT)
        settings.selectRemoteProfile(id)
        for button in [RemoteButton.pageUp, .pageDown] {
            let action: ButtonAction = button == .pageUp ? .scrollUp : .scrollDown
            #expect(settings.configuredAction(for: button, trigger: .singleClick).action == action)
            #expect(settings.defaultAction(for: button, trigger: .longPress).action == .repeatSingleClick)
            #expect(settings.allowsHoldRepeat(for: button, profileID: id))
            settings.setBaseBinding(.disabled, for: button, trigger: .longPress, profileID: id)
            #expect(!settings.allowsHoldRepeat(for: button, profileID: id))
        }
    }

    @Test @MainActor func g10sTriggerRestrictionsAndDefaultPowerDeleteMappings() {
        let descriptor = RemoteCatalog.descriptor(for: RemoteModel.g10sProBT)
        for button in [RemoteButton.back, .home, .menu] {
            #expect(descriptor.supportedTriggers(for: button) == [.singleClick])
        }
        for button in [RemoteButton.ok, .delete, .power] {
            #expect(descriptor.supportedTriggers(for: button) == ButtonTrigger.allCases)
        }

        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let profileID = settings.registerBluetoothRemote(identifier: UUID(), model: .g10sProBT)
        settings.selectRemoteProfile(profileID)

        // Power defaults to Command+W (single-click) with long-press disabled.
        #expect(settings.configuredAction(for: .power, trigger: .singleClick, profileID: profileID).action == .commandClose)
        #expect(settings.configuredAction(for: .power, trigger: .longPress, profileID: profileID).action == .disabled)

        // Menu defaults to opening Common Phrases on single-click.
        #expect(settings.configuredAction(for: .menu, trigger: .singleClick, profileID: profileID).action == .openCommonPhrases)

        // Dedicated Delete button sends deleteBackward and repeats while held.
        #expect(settings.configuredAction(for: .delete, trigger: .singleClick, profileID: profileID).action == .deleteBackward)
        #expect(settings.configuredAction(for: .delete, trigger: .longPress, profileID: profileID).action == .repeatSingleClick)
        #expect(settings.allowsHoldRepeat(for: .delete, profileID: profileID))

        // Back, Home, and Menu ignore double-click and long-press even if secondary bindings exist.
        for button in [RemoteButton.back, .home, .menu] {
            settings.setBaseBinding(.init(action: .commandCopy, shortcut: nil), for: button, trigger: .doubleClick, profileID: profileID)
            settings.setBaseBinding(.init(action: .commandPaste, shortcut: nil), for: button, trigger: .longPress, profileID: profileID)
            #expect(settings.configuredAction(for: button, trigger: .doubleClick, profileID: profileID).action == .disabled)
            #expect(settings.configuredAction(for: button, trigger: .longPress, profileID: profileID).action == .disabled)
        }
    }

    @Test func dcBlockerRemovesSustainedOffsetFromRealIssue512Frames() throws {
        func hexBytes(_ hex: String) -> Data {
            let parts = hex.split(separator: " ")
            return Data(parts.compactMap { UInt8($0, radix: 16) })
        }

        // Real G10S Pro BT 128-byte raw ADPCM frames captured in Issue #512.
        let frames = [
            "FF FF FF FF FF 89 80 80 00 88 00 88 80 00 08 88 00 08 88 00 88 00 08 08 08 08 08 08 08 08 08 08 80 80 00 08 00 08 00 00 00 80 D2 77 77 24 21 32 24 32 34 23 21 43 33 21 53 32 32 34 44 22 33 25 32 44 22 11 43 23 21 43 22 33 43 44 23 63 33 22 54 23 22 34 33 53 32 33 24 23 35 13 53 25 21 42 24 22 33 43 33 43 42 23 32 35 22 42 34 22 42 34 21 43 33 33 31 35 14 21 42 22 32 44 21 52 33 13",
            "32 45 22 20 43 23 32 44 31 52 33 23 32 46 23 32 44 32 32 35 23 33 45 23 21 53 33 22 44 33 33 53 23 42 24 13 23 35 33 11 43 34 22 43 43 12 33 34 22 53 14 20 33 15 30 21 34 02 61 12 85 20 15 01 51 22 20 42 12 32 34 33 34 22 47 02 30 34 21 63 12 21 43 23 34 11 63 12 11 53 12 31 24 11 44 22 00 43 43 22 08 42 23 11 63 21 41 03 80 33 34 14 10 53 85 10 32 15 18 34 11 52 22 43 32 48 17 11",
            "41 01 20 35 03 20 25 30 13 22 17 33 20 24 40 33 50 28 23 21 02 32 63 03 01 35 98 72 03 A8 31 23 39 01 95 58 31 09 00 24 12 AC 36 36 81 01 12 02 16 03 30 53 40 02 24 72 00 30 14 03 32 14 38 71 12 10 13 25 11 22 32 06 21 58 98 00 24 0B 18 52 08 19 01 91 1B A9 C5 0E 14 89 0C 4A C1 94 CB 02 A3 94 B8 1A 17 81 0C 23 11 10 98 27 85 12 01 23 71 A1 29 25 00 12 05 31 91 41 14 A0 88 86 8A 59",
            "01 0A 01 30 1D 0A 9C A0 1B 19 EF 01 98 88 0A BA 3A 09 8D 3A AC 19 BE 2B 08 0B 93 17 C3 00 A1 11 12 33 92 3E 25 50 90 92 11 94 13 9C 16 23 F1 00 99 97 18 90 5C 08 88 98 89 8A B0 C0 A0 A9 DB 1B B9 10 FB 9B B1 F8 A8 0E 80 98 A8 A0 0B 83 8F AA 11 21 F9 8C 29 90 21 30 D9 29 00 B1 34 4B 62 CA 01 1D B3 10 C2 4B 11 BF 92 20 00 BD 9B A4 80 DC 80 0C 29 FB 19 C1 98 9D 90 09 C9 18 AD 81 3B F1",
            "3C 2A A8 80 A8 B1 9B 09 B9 1B 97 F2 89 11 9C 84 13 89 F0 21 0C 81 90 39 FA 12 19 BA 20 B0 C0 19 AF A2 E1 08 8A B0 C2 DA 99 B8 11 AE 09 0B AC C8 F0 3B B0 99 BA 29 B9 BE B1 19 03 C1 F0 89 A0 09 0A B0 10 63 1A CB 19 B8 AA 7B 50 3C F4 81 C0 83 98 8A 08 00 BA 28 8A DA 88 9A 9E B9 B8 B9 1E 8B 9C BA D1 F9 0B 9A 20 C0 2B 10 AD 9A 09 C9 8F 08 B0 A8 DA 72 0A 0D 91 A2 90 90 20 B4 1D 08 3B B9",
        ].map(hexBytes)

        let rawDecoder = ATVVAudioDecoder()
        let dcDecoder = ATVVAudioDecoder()
        let rawBatches = frames.flatMap { rawDecoder.append($0, frameSize: 128, gainDB: 10, removeDC: false) }
        let dcBatches = frames.flatMap { dcDecoder.append($0, frameSize: 128, gainDB: 10, removeDC: true) }
        #expect(rawBatches.count == 5)
        #expect(dcBatches.count == 5)

        // Without DC blocking, F4/F5 sit at a huge positive offset (> 20,000).
        let rawF5Mean = rawBatches[4].reduce(0.0) { $0 + Double($1) } / Double(rawBatches[4].count)
        #expect(abs(rawF5Mean) > 15_000)

        // With DC blocking, F4 and F5 settle cleanly near zero with no clipping.
        for frame in [dcBatches[3], dcBatches[4]] {
            let mean = frame.reduce(0.0) { $0 + Double($1) } / Double(frame.count)
            let peak = frame.map { abs(Int($0)) }.max() ?? 0
            #expect(abs(mean) < 2_000)
            #expect(peak < 10_000)
        }
    }

    @Test @MainActor func secondPressStartSearchWhileStreamingOnG10SStopsVoiceSession() async {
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

        let clock = ControlledTestScheduler()
        let spy = SpyDelegate()
        let audioQueue = DispatchQueue(label: "g10s.second.press.startsearch")
        let audioPipeline = BluetoothAudioPipeline(queue: audioQueue)
        func flushAudio() async {
            await withCheckedContinuation { continuation in
                audioQueue.async { DispatchQueue.main.async { continuation.resume() } }
            }
        }
        var writtenCommands: [Data] = []
        let bridge = BluetoothRemoteBridge(
            settings: AppSettings(defaults: EphemeralUserDefaults()),
            delegate: spy,
            targetIdentifier: UUID(),
            enabledFamilies: .allSupported,
            audioPipeline: audioPipeline,
            scheduleMicrophoneClose: clock.voiceSchedule
        )
        bridge.audioStallTimeout = nil
        defer { bridge.stop() }
        bridge.testingControlWriteHandler = { data in
            writtenCommands.append(data)
            return true
        }
        bridge.simulateG10SReadyStateForTesting(nowUptime: { Double(clock.now) / 1_000 })

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x06]))
        await flushAudio()
        #expect(bridge.streaming)
        writtenCommands.removeAll()

        bridge.simulateControlPacketForTesting(Data([0x08]))
        await flushAudio()
        #expect(writtenCommands == [Data([0x0D, 0x06])])
    }
}
