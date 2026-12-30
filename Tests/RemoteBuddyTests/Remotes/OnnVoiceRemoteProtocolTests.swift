import Foundation
import RemoteHIDHelperSupport
import Testing
@testable import RemoteBuddy

@Suite("Onn Voice Remote protocol and descriptor")
struct OnnVoiceRemoteProtocolTests {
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
        (0x79, 0x00, .disneyPlus),
        (0x7A, 0x00, .hboMax),
    ]

    @Test func decodesAll21CapturedConsumerButtonsWithAndWithoutReportID() {
        for testCase in Self.realButtonCases {
            let withID = Data([0x01, testCase.usageLo, testCase.usageHi, 0x00])
            let withoutID = Data([testCase.usageLo, testCase.usageHi, 0x00])
            let compact = Data([testCase.usageLo, testCase.usageHi])
            for payload in [withID, withoutID, compact] {
                let result = OnnVoiceRemoteProtocol.decodeHIDReportForMonitor(reportID: 1, data: payload)
                #expect(result == .usages([testCase.expected.hidUsage], voiceSearchPressed: false))
            }
        }
        #expect(
            OnnVoiceRemoteProtocol.decodeHIDReportForMonitor(
                reportID: 1,
                data: Data([0x01, 0x00, 0x00, 0x00])
            ) == .usages([], voiceSearchPressed: false)
        )
    }

    @Test func decodesFallbackVolumeUsagesAndVoiceSearch() {
        #expect(
            OnnVoiceRemoteProtocol.decodeHIDReportForMonitor(
                reportID: 1,
                data: Data([0x01, 0xE9, 0x00, 0x00])
            ) == .usages([RemoteButton.volumeUp.hidUsage], voiceSearchPressed: false)
        )
        #expect(
            OnnVoiceRemoteProtocol.decodeHIDReportForMonitor(
                reportID: 1,
                data: Data([0x01, 0xEA, 0x00, 0x00])
            ) == .usages([RemoteButton.volumeDown.hidUsage], voiceSearchPressed: false)
        )
        #expect(
            OnnVoiceRemoteProtocol.decodeHIDReportForMonitor(
                reportID: 1,
                data: Data([0x01, 0x21, 0x02, 0x00])
            ) == .usages([], voiceSearchPressed: true)
        )
        #expect(
            OnnVoiceRemoteProtocol.decodeHIDReportForMonitor(
                reportID: 1,
                data: Data([0x01, 0xFF, 0x01, 0x00])
            ) == .ignore(voiceSearchPressed: false)
        )
        #expect(
            OnnVoiceRemoteProtocol.decodeHIDReportForMonitor(
                reportID: 2,
                data: Data([0x02, 0x00, 0x00, 0x00])
            ) == .ignore(voiceSearchPressed: nil)
        )
        #expect(
            OnnVoiceRemoteProtocol.decodeHIDReportForMonitor(
                reportID: 1,
                data: Data([0x01])
            ) == .invalid
        )
    }

    @Test @MainActor func adapterEmitsVoiceSearchRisingEdgeAndReleasesHeldButton() {
        let adapter = OnnVoiceRemoteHIDAdapter()
        var voicePressCount = 0
        adapter.onVoiceSearchPressed = { voicePressCount += 1 }

        let okDown = adapter.decodeReport(
            reportID: 1,
            data: Data([0x01, 0x41, 0x00, 0x00]),
            descriptor: nil,
            origin: .iohid,
            source: "test",
            model: .onnVoiceRemote,
            googleIndexedReportsIncludeID: false,
            now: 1.0
        )
        guard case let .mapped(okReport, _) = okDown else {
            Issue.record("Expected mapped report for OK down")
            return
        }
        #expect(okReport.mappedUsages == [RemoteButton.ok.hidUsage])
        #expect(voicePressCount == 0)

        let voiceDown = adapter.decodeReport(
            reportID: 1,
            data: Data([0x01, 0x21, 0x02, 0x00]),
            descriptor: nil,
            origin: .iohid,
            source: "test",
            model: .onnVoiceRemote,
            googleIndexedReportsIncludeID: false,
            now: 1.1
        )
        guard case let .mapped(voiceReport, _) = voiceDown else {
            Issue.record("Expected mapped report for Voice down")
            return
        }
        #expect(voiceReport.mappedUsages.isEmpty)
        #expect(voicePressCount == 1)

        // Repeated press before release must not fire a second rising edge.
        _ = adapter.decodeReport(
            reportID: 1,
            data: Data([0x01, 0x21, 0x02, 0x00]),
            descriptor: nil,
            origin: .iohid,
            source: "test",
            model: .onnVoiceRemote,
            googleIndexedReportsIncludeID: false,
            now: 1.2
        )
        #expect(voicePressCount == 1)

        _ = adapter.decodeReport(
            reportID: 1,
            data: Data([0x01, 0x00, 0x00, 0x00]),
            descriptor: nil,
            origin: .iohid,
            source: "test",
            model: .onnVoiceRemote,
            googleIndexedReportsIncludeID: false,
            now: 1.3
        )
        _ = adapter.decodeReport(
            reportID: 1,
            data: Data([0x01, 0x21, 0x02, 0x00]),
            descriptor: nil,
            origin: .iohid,
            source: "test",
            model: .onnVoiceRemote,
            googleIndexedReportsIncludeID: false,
            now: 1.4
        )
        #expect(voicePressCount == 2)
    }

    @Test func parsesRealCapabilitiesAndDecodesIssue590AudioFrame() throws {
        let capsData = Data([0x0B, 0x00, 0x04, 0x00, 0x01, 0x00, 0x86, 0x00, 0x14])
        let caps = try #require(ATVVCapabilities.parse(capsData, allowingLegacyLayout: true))
        #expect(caps.version == 0x0004)
        #expect(caps.codecs == 0x01)
        #expect(caps.selectedCodec == 0x01)
        #expect(caps.sampleRate == 8_000)
        #expect(caps.frameSize == 134)
        #expect(caps.frameFormat == .inBandSixByteHeader)

        // Real AUDIO_SAMPLE #1..#7 from Issue #590 (134 bytes total: 6B header + 128B ADPCM payload).
        let frameHex = [
            "00 00 00 00 00 00 03 7F 7E 5D 4C 3B 3E FF FF C8 08 17 70 00",
            "80 00 80 08 00 80 08 00 80 08 00 80 80 8A BB BC AC 99 9A A8",
            "CB AC BB 9B A0 A0 81 1B 0B D8 9A D9 AF A9 BA B0 9B AE BB CA",
            "98 8A A1 0B B9 15 51 A1 9B E9 8C 90 0B B9 EB BA 89 21 CA 8B",
            "98 2C B4 49 BD 90 C3 0E 02 9B 80 09 24 38 18 98 EA AA A9 9E",
            "CB 9D 88 90 12 22 40 43 18 B1 24 08 8A DD 90 8B E8 01 89 20",
            "FD A1 22 28 51 00 11 AA 39 CA 92 24 88 B8",
        ].joined(separator: " ")
        let frameBytes = frameHex.split(separator: " ").compactMap { UInt8($0, radix: 16) }
        #expect(frameBytes.count == 134)

        let decoder = ATVVAudioDecoder()
        let decoded = decoder.append(
            Data(frameBytes),
            frameSize: caps.frameSize,
            sampleRate: caps.sampleRate,
            frameFormat: caps.frameFormat,
            gainDB: 0
        )
        #expect(decoded.count == 1)
        // 128 ADPCM payload bytes -> 256 samples @ 8 kHz -> 512 samples @ 16 kHz.
        #expect(decoded[0].count == 512)
        #expect(decoded[0].contains { $0 != 0 })
    }

    @Test func readinessAndIdentityGatingRequireBothCapsAndPnP() {
        var readiness = OnnVoiceRemoteReadiness()
        let validCaps = ATVVCapabilities(
            version: 0x0004,
            codecs: 0x01,
            interaction: 0,
            frameSize: 134,
            selectedCodec: 0x01,
            sampleRate: 8_000
        )
        let invalidCaps = ATVVCapabilities(
            version: 0x0004,
            codecs: 0x00,
            interaction: 0,
            frameSize: 134,
            selectedCodec: 0x00,
            sampleRate: 0
        )

        let acceptedInvalidCaps = readiness.acceptCapabilities(invalidCaps)
        let acceptedWrongIdentity = readiness.acceptIdentity(.chromecast, confirmedCapabilities: nil)
        #expect(!acceptedInvalidCaps)
        #expect(acceptedWrongIdentity == .wrongIdentity)
        #expect(!readiness.isReady)

        let acceptedValidCaps = readiness.acceptCapabilities(validCaps)
        #expect(acceptedValidCaps)
        #expect(!readiness.isReady)
        let acceptedOnnIdentity = readiness.acceptIdentity(.onnVoiceRemote, confirmedCapabilities: nil)
        #expect(acceptedOnnIdentity == .accepted)
        #expect(readiness.isReady)

        var renamed = OnnVoiceRemoteReadiness()
        let rejected = renamed.acceptIdentity(.onnVoiceRemote, confirmedCapabilities: invalidCaps)
        #expect(rejected == .unsupportedAudio)
        #expect(!renamed.isReady)
        let admitted = renamed.acceptIdentity(.onnVoiceRemote, confirmedCapabilities: validCaps)
        #expect(admitted == .accepted)
        #expect(renamed.isReady)

        readiness = OnnVoiceRemoteReadiness()
        let first = readiness.acceptIdentity(.onnVoiceRemote, confirmedCapabilities: nil)
        #expect(first == .accepted)
        #expect(!readiness.isReady)
        let later = readiness.acceptCapabilities(validCaps)
        #expect(later)
        #expect(readiness.isReady)

        #expect(
            ATVVSessionGate.canTransitionToReady(
                capabilitiesConfirmed: true,
                isGoogleCandidate: false,
                googleReady: false,
                isOnnCandidate: true,
                onnReady: true,
                modelFormatResolved: true
            )
        )
        #expect(
            !ATVVSessionGate.canTransitionToReady(
                capabilitiesConfirmed: true,
                isGoogleCandidate: false,
                googleReady: false,
                isOnnCandidate: true,
                onnReady: false,
                modelFormatResolved: true
            )
        )
    }

    @Test func candidateNamesExcludeT1CloneFallbackAndAllowHelperSeizure() {
        #expect(OnnVoiceRemoteProtocol.isCandidateName("TV BLE Remote"))
        #expect(OnnVoiceRemoteProtocol.isCandidateName("onn_voice_remote"))
        #expect(!OnnVoiceRemoteProtocol.isCandidateName("G10_REMOTE"))
        #expect(ForeignVoiceRemoteProduct.isExcludedFromT1CloneFallback("TV BLE Remote"))
        #expect(
            RemoteHIDHelper.isAllowedDevice(
                vendorID: Int(OnnVoiceRemoteProtocol.vendorID),
                productID: Int(OnnVoiceRemoteProtocol.productID),
                transport: "Bluetooth Low Energy"
            )
        )
        #expect(HIDRemoteMonitor.shouldAttemptSeizure(for: .onnVoiceRemote, outputReady: false))
        #expect(RemoteModel.onnVoiceRemote.hidMappingFamily == nil)
        #expect(!RemoteCatalog.requiresPowerKeySuppressionForHIDMonitoring(for: .onnVoiceRemote))
    }

    @Test func descriptorHas21UniqueButtonsNonOverlappingLayoutAndBrowserDefaults() {
        let descriptor = OnnVoiceRemoteDescriptor.descriptor
        #expect(descriptor.customizableButtons.count == 21)
        #expect(Set(descriptor.customizableButtons).count == 21)
        #expect(descriptor.defaultApplicationProfiles[PresetApplication.safari.bundleIdentifier] != nil)
        #expect(descriptor.defaultApplicationProfiles[PresetApplication.chrome.bundleIdentifier] != nil)

        let layout = OnnVoiceRemoteDescriptor.mappingLayout
        #expect(layout.placements.count == 21)
        #expect(Set(layout.placements.map(\.button)) == Set(descriptor.customizableButtons))

        let aspect = layout.remoteSize.height / layout.remoteSize.width
        #expect(abs(aspect - (1322.0 / 360.0)) < 0.02)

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
}
