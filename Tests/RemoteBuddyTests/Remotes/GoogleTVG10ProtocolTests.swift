import Foundation
import RemoteHIDHelperSupport
import Testing
@testable import RemoteBuddy

@Suite("Google TV G10 Reference Remote protocol and descriptor")
struct GoogleTVG10ProtocolTests {
    private static let realButtonCases: [(usageLo: UInt8, usageHi: UInt8, expected: RemoteButton)] = [
        (0x30, 0x00, .power),
        (0xBB, 0x01, .input),
        (0x2A, 0x02, .bookmark),
        (0x96, 0x00, .settings),
        (0x41, 0x00, .ok),
        (0x42, 0x00, .up),
        (0x43, 0x00, .down),
        (0x44, 0x00, .left),
        (0x45, 0x00, .right),
        (0x24, 0x02, .back),
        (0x23, 0x02, .home),
        (0x8D, 0x00, .tv),
        (0x80, 0x00, .volumeUp),
        (0x81, 0x00, .volumeDown),
        (0xE2, 0x00, .mute),
        (0x9C, 0x00, .channelUp),
        (0x9D, 0x00, .channelDown),
        (0x77, 0x00, .youtube),
        (0x78, 0x00, .netflix),
        (0x79, 0x00, .primeVideo),
        (0x7A, 0x00, .googlePlay),
    ]

    @Test func decodesAll21ConsumerButtonsWithAndWithoutReportID() {
        for testCase in Self.realButtonCases {
            let withID = Data([0x01, testCase.usageLo, testCase.usageHi, 0x00])
            let withoutID = Data([testCase.usageLo, testCase.usageHi, 0x00])
            let compact = Data([testCase.usageLo, testCase.usageHi])
            for payload in [withID, withoutID, compact] {
                let result = GoogleTVG10Protocol.decodeHIDReportForMonitor(reportID: 1, data: payload)
                #expect(result == .usages([testCase.expected.hidUsage]))
            }
        }
        #expect(
            GoogleTVG10Protocol.decodeHIDReportForMonitor(
                reportID: 1,
                data: Data([0x01, 0x00, 0x00, 0x00])
            ) == .usages([])
        )
    }

    @Test func decodesFallbackVolumeUsagesAndRejectsNonConsumerIOHIDReports() {
        #expect(
            GoogleTVG10Protocol.decodeHIDReportForMonitor(
                reportID: 1,
                data: Data([0x01, 0xE9, 0x00, 0x00])
            ) == .usages([RemoteButton.volumeUp.hidUsage])
        )
        #expect(
            GoogleTVG10Protocol.decodeHIDReportForMonitor(
                reportID: 1,
                data: Data([0x01, 0xEA, 0x00, 0x00])
            ) == .usages([RemoteButton.volumeDown.hidUsage])
        )
        #expect(
            GoogleTVG10Protocol.decodeHIDReportForMonitor(
                reportID: 1,
                data: Data([0x01, 0xFF, 0x01, 0x00])
            ) == .ignore
        )
        #expect(
            GoogleTVG10Protocol.decodeHIDReportForMonitor(
                reportID: 2,
                data: Data([0x80, 0x00, 0x00])
            ) == .ignore
        )
        #expect(
            GoogleTVG10Protocol.decodeHIDReportForMonitor(
                reportID: 1,
                data: Data([0x01])
            ) == .invalid
        )
    }

    @Test @MainActor func btleServerLogOnlyRecoversReport2VolumeAndNeverDoubleFiresReport1() {
        let adapter = GoogleTVG10HIDAdapter()

        // Report ID 1 arriving via BTLEServer log must be ignored so native IOHID never double-fires.
        let logReport1 = adapter.decodeReport(
            reportID: 1,
            data: Data([0x41, 0x00, 0x00]),
            descriptor: nil,
            origin: .btleServerLog,
            source: "btle_log",
            model: .googleTVG10,
            googleIndexedReportsIncludeID: false,
            now: 1.0
        )
        guard case .ignored = logReport1 else {
            Issue.record("Expected Report ID 1 from btleServerLog to be ignored")
            return
        }

        // Arbitrary Report ID 2 payloads (e.g. 7-byte mouse/vendor) must be ignored.
        let logReport2Other = adapter.decodeReport(
            reportID: 2,
            data: Data([0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00]),
            descriptor: nil,
            origin: .btleServerLog,
            source: "btle_log",
            model: .googleTVG10,
            googleIndexedReportsIncludeID: false,
            now: 1.1
        )
        guard case .ignored = logReport2Other else {
            Issue.record("Expected non-volume Report ID 2 payload to be ignored")
            return
        }

        // Hold OK via IOHID Report ID 1, then press/release Volume+ and Volume- via BTLEServer log Report ID 2.
        let okDown = adapter.decodeReport(
            reportID: 1,
            data: Data([0x01, 0x41, 0x00, 0x00]),
            descriptor: nil,
            origin: .iohid,
            source: "iohid",
            model: .googleTVG10,
            googleIndexedReportsIncludeID: false,
            now: 1.2
        )
        guard case let .mapped(okReport, _) = okDown else {
            Issue.record("Expected OK down on Report ID 1")
            return
        }
        #expect(okReport.mappedUsages == [RemoteButton.ok.hidUsage])

        let volUpDown = adapter.decodeReport(
            reportID: 2,
            data: Data([0x80, 0x00, 0x00]),
            descriptor: nil,
            origin: .btleServerLog,
            source: "btle_log",
            model: .googleTVG10,
            googleIndexedReportsIncludeID: false,
            now: 1.3
        )
        guard case let .mapped(volUpReport, _) = volUpDown else {
            Issue.record("Expected Volume+ down on Report ID 2")
            return
        }
        #expect(volUpReport.mappedUsages == [RemoteButton.ok.hidUsage, RemoteButton.volumeUp.hidUsage])

        let volUpRelease = adapter.decodeReport(
            reportID: 2,
            data: Data([0x00, 0x00, 0x00]),
            descriptor: nil,
            origin: .btleServerLog,
            source: "btle_log",
            model: .googleTVG10,
            googleIndexedReportsIncludeID: false,
            now: 1.4
        )
        guard case let .mapped(volReleaseReport, _) = volUpRelease else {
            Issue.record("Expected Volume+ release on Report ID 2")
            return
        }
        // Releasing Report ID 2 must preserve Report ID 1's active OK hold.
        #expect(volReleaseReport.mappedUsages == [RemoteButton.ok.hidUsage])

        let volDown = adapter.decodeReport(
            reportID: 2,
            data: Data([0x81, 0x00, 0x00]),
            descriptor: nil,
            origin: .btleServerLog,
            source: "btle_log",
            model: .googleTVG10,
            googleIndexedReportsIncludeID: false,
            now: 1.5
        )
        guard case let .mapped(volDownReport, _) = volDown else {
            Issue.record("Expected Volume- down on Report ID 2")
            return
        }
        #expect(volDownReport.mappedUsages == [RemoteButton.ok.hidUsage, RemoteButton.volumeDown.hidUsage])
    }

    @Test func parsesRealCapabilitiesAndDecodesIssue624AudioPackets() throws {
        // Real GET_CAPS_RESP from Issue #624 (Google TV G10 / B21, 0957:0006, 1836_HRM2302_230728X).
        let capsData = Data([0x0B, 0x01, 0x00, 0x01, 0x03, 0x00, 0x14, 0x00, 0x00])
        let caps = try #require(ATVVCapabilities.parse(capsData, allowingLegacyLayout: true))
        #expect(caps.version == 0x0100)
        #expect(caps.codecs == 0x01)
        #expect(caps.interaction == 0x03)
        #expect(caps.selectedCodec == 0x01)
        #expect(caps.sampleRate == 8_000)
        #expect(caps.frameSize == 20)
        #expect(caps.frameFormat == .rawADPCM)

        // Real AUDIO_SAMPLE #1..#2 from Issue #624 hold_mode (20-byte raw IMA-ADPCM frames).
        let sample1 = "FF FF FF 33 32 22 21 10 09 0A 0E 2F 77 98 99 99 88 80 80 01"
            .split(separator: " ").compactMap { UInt8($0, radix: 16) }
        let sample2 = "01 11 22 22 33 34 13 23 32 34 21 13 9A BE AA 9A FA B9 0B BA"
            .split(separator: " ").compactMap { UInt8($0, radix: 16) }
        #expect(sample1.count == 20)
        #expect(sample2.count == 20)

        let decoder = ATVVAudioDecoder()
        let decoded1 = decoder.append(
            Data(sample1),
            frameSize: caps.frameSize,
            sampleRate: caps.sampleRate,
            frameFormat: caps.frameFormat,
            gainDB: 0
        )
        let decoded2 = decoder.append(
            Data(sample2),
            frameSize: caps.frameSize,
            sampleRate: caps.sampleRate,
            frameFormat: caps.frameFormat,
            gainDB: 0
        )
        #expect(decoded1.count == 1)
        #expect(decoded2.count == 1)
        // 20 ADPCM bytes -> 40 samples @ 8 kHz -> 80 samples @ 16 kHz.
        #expect(decoded1[0].count == 80)
        #expect(decoded2[0].count == 80)
        #expect(decoded1[0].contains { $0 != 0 })
    }

    @Test func dcBlockerRemovesStartupOffsetOn8kHzRawADPCM() {
        let spike = Data(repeating: 0x77, count: 20)
        let quiet = Data(repeating: 0x00, count: 20)
        let frames = [spike, spike] + Array(repeating: quiet, count: 14)

        let rawDecoder = ATVVAudioDecoder()
        let dcDecoder = ATVVAudioDecoder()
        let rawSamples = frames.flatMap {
            rawDecoder.append($0, frameSize: 20, sampleRate: 8_000, frameFormat: .rawADPCM, gainDB: 0, removeDC: false)
        }.flatMap { $0 }
        let dcSamples = frames.flatMap {
            dcDecoder.append($0, frameSize: 20, sampleRate: 8_000, frameFormat: .rawADPCM, gainDB: 0, removeDC: true)
        }.flatMap { $0 }

        let rawTailMean = abs(rawSamples.suffix(320).map(Double.init).reduce(0, +) / 320.0)
        let dcTailMean = abs(dcSamples.suffix(320).map(Double.init).reduce(0, +) / 320.0)
        #expect(rawTailMean > 10_000)
        #expect(dcTailMean < 500)
    }

    @Test func readinessRequiresATVV10AndOhsungIdentity() {
        var readiness = GoogleTVG10Readiness()
        let v10Caps = ATVVCapabilities(
            version: 0x0100,
            codecs: 0x01,
            interaction: 0x03,
            frameSize: 20,
            selectedCodec: 0x01,
            sampleRate: 8_000
        )
        let v04Caps = ATVVCapabilities(
            version: 0x0004,
            codecs: 0x01,
            interaction: 0x00,
            frameSize: 134,
            selectedCodec: 0x01,
            sampleRate: 8_000
        )
        let invalidCaps = ATVVCapabilities(
            version: 0x0100,
            codecs: 0x00,
            interaction: 0x03,
            frameSize: 20,
            selectedCodec: 0x00,
            sampleRate: 0
        )

        let rejectedV04 = readiness.acceptCapabilities(v04Caps)
        let rejectedInvalid = readiness.acceptCapabilities(invalidCaps)
        let rejectedWrongID = readiness.acceptIdentity(
            RemoteHIDIdentity(vendorID: 0x0001, productID: 0x0002),
            confirmedCapabilities: nil
        )
        let rejectedChromecast = readiness.acceptIdentity(.chromecast, confirmedCapabilities: nil)
        #expect(!rejectedV04)
        #expect(!rejectedInvalid)
        #expect(rejectedWrongID == .wrongIdentity)
        #expect(rejectedChromecast == .wrongIdentity)
        #expect(!readiness.isReady)

        let acceptedV10 = readiness.acceptCapabilities(v10Caps)
        #expect(acceptedV10)
        #expect(!readiness.isReady)
        let acceptedID = readiness.acceptIdentity(.googleTVG10, confirmedCapabilities: nil)
        #expect(acceptedID == .accepted)
        #expect(readiness.isReady)

        var renamed = GoogleTVG10Readiness()
        let rejectedRenamed = renamed.acceptIdentity(.googleTVG10, confirmedCapabilities: v04Caps)
        #expect(rejectedRenamed == .unsupportedAudio)
        #expect(!renamed.isReady)
        let acceptedRenamed = renamed.acceptIdentity(.googleTVG10, confirmedCapabilities: v10Caps)
        #expect(acceptedRenamed == .accepted)
        #expect(renamed.isReady)

        #expect(
            ATVVSessionGate.canTransitionToReady(
                capabilitiesConfirmed: true,
                isGoogleCandidate: false,
                googleReady: false,
                isGoogleTVG10Candidate: true,
                googleTVG10Ready: true,
                modelFormatResolved: true
            )
        )
        #expect(
            !ATVVSessionGate.canTransitionToReady(
                capabilitiesConfirmed: true,
                isGoogleCandidate: false,
                googleReady: false,
                isGoogleTVG10Candidate: true,
                googleTVG10Ready: false,
                modelFormatResolved: true
            )
        )
    }

    @Test func candidateNamesAreDisjointFromG10SAndAllowlistMatches0957_0006() {
        #expect(GoogleTVG10Protocol.isCandidateName("B21"))
        #expect(GoogleTVG10Protocol.isCandidateName("Google TV G10"))
        #expect(GoogleTVG10Protocol.isCandidateName("Onn Voice Remote"))
        #expect(!GoogleTVG10Protocol.isCandidateName("G10_REMOTE"))

        #expect(G10SProBTProtocol.isCandidateName("G10_REMOTE"))
        #expect(!G10SProBTProtocol.isCandidateName("Google TV G10"))
        #expect(!G10SProBTProtocol.isCandidateName("B21"))

        #expect(ForeignVoiceRemoteProduct.isExcludedFromT1CloneFallback("B21"))
        #expect(ForeignVoiceRemoteProduct.isExcludedFromT1CloneFallback("Google TV G10"))

        #expect(RemoteHIDHelper.protocolVersion == 6)
        #expect(
            RemoteHIDHelper.isAllowedDevice(
                vendorID: 0x0957,
                productID: 0x0006,
                transport: "Bluetooth Low Energy"
            )
        )
        #expect(
            !RemoteHIDHelper.isAllowedDevice(
                vendorID: 0x0001,
                productID: 0x0002,
                transport: "Bluetooth Low Energy"
            )
        )
        #expect(HIDRemoteMonitor.shouldAttemptSeizure(for: .googleTVG10, outputReady: false))
        #expect(RemoteModel.googleTVG10.hidMappingFamily == nil)
        #expect(!RemoteCatalog.requiresPowerKeySuppressionForHIDMonitoring(for: .googleTVG10))
    }

    @Test func descriptorHas21UniqueButtonsGoogleFlagsAndNonOverlappingLayout() {
        let descriptor = GoogleTVG10Descriptor.descriptor
        #expect(descriptor.customizableButtons.count == 21)
        #expect(Set(descriptor.customizableButtons).count == 21)
        #expect(descriptor.supportsSmartToggleVoiceButton)
        #expect(descriptor.supportsBluetoothLogKeyRecovery)
        #expect(descriptor.defaultApplicationProfiles[PresetApplication.safari.bundleIdentifier] != nil)
        #expect(descriptor.defaultApplicationProfiles[PresetApplication.chrome.bundleIdentifier] != nil)

        let layout = GoogleTVG10Descriptor.mappingLayout
        #expect(layout.placements.count == 21)
        #expect(Set(layout.placements.map(\.button)) == Set(descriptor.customizableButtons))

        let aspect = layout.remoteSize.height / layout.remoteSize.width
        #expect(abs(aspect - (775.0 / 211.0)) < 0.02)

        let cardHeight: CGFloat = 78
        for side in [RemoteMappingSide.left, .right] {
            var yCenters = layout.placements.filter { $0.side == side }.map { $0.targetY * layout.canvasHeight }
            if layout.voiceSide == side {
                yCenters.append(layout.voiceTargetY * layout.canvasHeight)
            }
            yCenters.sort()
            #expect(yCenters.count == 11)
            for index in 1..<yCenters.count {
                #expect(yCenters[index] - yCenters[index - 1] >= cardHeight + 4)
            }
        }
    }

    @Test @MainActor func googleTVG10KeepsFullHIDInputModeAndReportsObservedLogRecoverySource() {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        settings.g9n9nBluetoothLogRecoveryEnabled = true
        let profileID = settings.registerBluetoothRemote(identifier: UUID(), model: .googleTVG10)

        // G10 is hybrid (19 native IOHID keys + optional Volume± via BTLEServer log);
        // observing or setting bluetoothLogRecovery must not flip its persisted HID mode.
        settings.setHIDInputMode(.bluetoothLogRecovery, for: profileID)
        #expect(settings.hidInputMode(for: profileID) == .full)
        #expect(!settings.recordBluetoothLogRecoveryIntegration(for: profileID))
        #expect(settings.hidInputMode(for: profileID) == .full)

        #expect(
            SettingsView.buttonInputSourceKeys(
                for: .full,
                access: .seized,
                vendorGATTButtonObserved: false,
                bluetoothLogButtonObserved: true
            ) == ["connection.hid.seized", "connection.hid.log_recovery"]
        )
        #expect(
            SettingsView.buttonInputSourceKeys(
                for: .full,
                access: .seized,
                vendorGATTButtonObserved: false,
                bluetoothLogButtonObserved: false
            ) == ["connection.hid.seized"]
        )
    }

    @Test @MainActor func vendorGATTReleaseClearsMirroredIOHIDMuteHoldWithoutStuckLongPress() {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        settings.frontmostApplicationBundleIdentifier = { nil }
        settings.onboardingStep = .complete
        let profileID = settings.registerBluetoothRemote(identifier: UUID(), model: .googleTVG10)

        let scheduler = ControlledTestScheduler()
        var active = Set<RemoteButton>()
        var performed: [(RemoteButton, ButtonTrigger, ButtonAction)] = []
        let monitor = HIDRemoteMonitor(
            settings: settings,
            profileID: profileID,
            eventSuppressor: KeyboardEventSuppressor(),
            ownsEventSuppressor: false,
            scheduler: scheduler,
            runtimePermissions: { true },
            nativeSuppressionAvailable: { false },
            actionPerformer: { button, trigger, action in
                performed.append((button, trigger, action.action))
                return true
            },
            frontmostBundleIdentifier: { nil },
            diagnosticLogger: { _ in }
        )
        monitor.onActiveButtons = { _, buttons in active = buttons }
        monitor.connectSimulatedDevice(fingerprint: "g10-b21", profileID: profileID)
        defer { monitor.disconnectSimulatedDevice() }

        // Exact B21 sequence: GATT mute down -> mirrored IOHID Report ID 1 mute down (no IOHID release) -> GATT mute up.
        monitor.handleVendorGATTButtonEvent(.mute, isDown: true, model: .googleTVG10)
        #expect(active == [.mute])
        monitor.handleSimulatedGoogleTVG10Report(reportID: 1, data: Data([0x01, 0xE2, 0x00, 0x00]))
        #expect(active == [.mute])
        monitor.handleVendorGATTButtonEvent(.mute, isDown: false, model: .googleTVG10)

        #expect(active.isEmpty)
        #expect(monitor.hidActiveUsages.isEmpty)
        #expect(monitor.gattActiveUsages.isEmpty)

        // Advance well past the long-press timeout to ensure no false commandReturn fires.
        scheduler.advance(to: 1_000)
        #expect(performed.count == 1)
        #expect(performed.first?.0 == .mute)
        #expect(performed.first?.1 == .singleClick)
        #expect(performed.first?.2 == .returnKey)

        // Subsequent IOHID key press/release works cleanly.
        performed.removeAll()
        monitor.handleSimulatedGoogleTVG10Report(reportID: 1, data: Data([0x01, 0x77, 0x00, 0x00]))
        #expect(active == [.youtube])
        monitor.handleSimulatedGoogleTVG10Report(reportID: 1, data: Data([0x01, 0x00, 0x00, 0x00]))
        #expect(active.isEmpty)
        #expect(performed.count == 1)
        #expect(performed.first?.0 == .youtube)
        #expect(performed.first?.1 == .singleClick)
        #expect(performed.first?.2 == .previousCommandLeft)

        // Releasing GATT volumeUp while IOHID ok is held must preserve ok.
        monitor.handleSimulatedGoogleTVG10Report(reportID: 1, data: Data([0x01, 0x41, 0x00, 0x00]))
        monitor.handleVendorGATTButtonEvent(.volumeUp, isDown: true, model: .googleTVG10)
        #expect(active == [.ok, .volumeUp])
        monitor.handleVendorGATTButtonEvent(.volumeUp, isDown: false, model: .googleTVG10)
        #expect(active == [.ok])
        #expect(monitor.hidActiveUsages == [RemoteButton.ok.hidUsage])
        #expect(monitor.gattActiveUsages.isEmpty)
    }
}
