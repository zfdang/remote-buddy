import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Remote device information")
struct RemoteDeviceInformationTests {
    @Test @MainActor func hidAccessHelpReflectsTheActualOpenResult() {
        #expect(SettingsView.hidAccessHelpKey(for: .seized) == "connection.hid.seized.help")
        #expect(SettingsView.hidAccessHelpKey(for: .monitored(seizeError: nil)) == "connection.hid.monitored.help")
        for error in [kIOReturnNotPrivileged, kIOReturnNotPermitted] {
            #expect(SettingsView.hidAccessHelpKey(for: .monitored(seizeError: error)) == "connection.hid.seize_denied")
        }
        for error in [kIOReturnExclusiveAccess, kIOReturnBusy] {
            #expect(SettingsView.hidAccessHelpKey(for: .monitored(seizeError: error)) == "connection.hid.seize_busy")
        }
        #expect(SettingsView.hidAccessHelpKey(for: .monitored(seizeError: kIOReturnError)) == "connection.hid.seize_failed")
    }

    @Test @MainActor func hidAccessModeTracksEachLiveConnectionOfTheSameModel() throws {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let firstID = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
        let secondID = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
        settings.bindHIDFingerprint("first", to: firstID)
        settings.bindHIDFingerprint("second", to: secondID)
        let first = try #require(settings.remoteDeviceProfiles.first { $0.id == firstID })
        let second = try #require(settings.remoteDeviceProfiles.first { $0.id == secondID })
        let model = BridgeAppModel(settings: settings, initialAudioDevices: [])
        model.connectedRemoteProfileIDs = [firstID, secondID]
        let a = model.makeHIDMonitor(profileID: firstID, targetFingerprint: "first")
        let b = model.makeHIDMonitor(profileID: secondID, targetFingerprint: "second")
        model.hidMonitors = ["first": a, "second": b]
        defer { model.stopHIDMonitors() }

        #expect(model.hidAccessMode(for: first) == nil)
        a.connectSimulatedDevice(fingerprint: "first", profileID: firstID, isSeized: true)
        b.connectSimulatedDevice(fingerprint: "second", profileID: secondID, isSeized: false)
        #expect(model.hidAccessMode(for: first) == .seized)
        #expect(model.hidAccessMode(for: second) == .monitored(seizeError: nil))

        #expect(model.hidAccessMode(for: second)?.seizeFailed == false)
        b.deviceAccessMode = .monitored(seizeError: kIOReturnNotPrivileged)
        #expect(model.hidAccessMode(for: second)?.seizeFailed == true)
        #expect(model.hidAccessMode(for: second)?.isNonExclusive == true)
        a.disconnectSimulatedDevice()
        #expect(model.hidAccessMode(for: first) == nil)
        #expect(model.hidAccessMode(for: second)?.seizeFailed == true)
        a.connectSimulatedDevice(fingerprint: "first", profileID: firstID, isSeized: false)
        #expect(model.hidAccessMode(for: first) == .monitored(seizeError: nil))
        model.connectedRemoteProfileIDs.remove(secondID)
        #expect(model.hidAccessMode(for: second)?.seizeFailed == true)
        b.disconnectSimulatedDevice()
        #expect(model.hidAccessMode(for: second) == nil)
        a.stop()
        #expect(model.hidAccessMode(for: first) == nil)
    }

    @Test @MainActor func deviceDetailsShowManufacturerEvenWithoutDeviceReadings() {
        let localization = LocalizationStore(settings: AppSettings(defaults: EphemeralUserDefaults()))
        localization.select(.simplifiedChinese)
        let empty = SettingsView.connectionDeviceReadings(nil, localization: localization)
        #expect(empty.summary == "制造商 待读取 · 型号 — · 固件版本 — · 硬件版本 —")
        #expect(empty.details.isEmpty)

        var info = RemoteDeviceInformation(modelNumber: "A0")
        #expect(info.manufacturerReading == .notRead)
        info.updateOptionalIdentityField(uuid: "2A29", data: nil)
        let missing = SettingsView.connectionDeviceReadings(info, localization: localization)
        #expect(missing.summary == "制造商 未提供 · 型号 A0 · 固件版本 — · 硬件版本 —")
        #expect(missing.details.isEmpty)
    }

    @Test @MainActor func collapsedSummaryKeepsBasicReadingsOutOfDetailGrid() throws {
        let localization = LocalizationStore(settings: AppSettings(defaults: EphemeralUserDefaults()))
        localization.select(.simplifiedChinese)
        let capabilities = try #require(ATVVCapabilities.parse(Data([0x0B, 1, 0, 2, 3, 0, 120])))
        var info = RemoteDeviceInformation(modelNumber: "A0", firmwareRevision: "26.2",
                                           capabilities: capabilities, hardwareRevision: "PVT/MP")
        info.updateOptionalIdentityField(uuid: "2A29", data: Data("Google Inc.".utf8))
        let readings = SettingsView.connectionDeviceReadings(info, localization: localization)
        #expect(readings.summary == "制造商 Google Inc. · 型号 A0 · 固件版本 26.2 · 硬件版本 PVT/MP")
        #expect(readings.details.map(\.1) == ["ATVV 1.0", "16 kHz · IMA ADPCM", "120 字节"])
    }

    @Test @MainActor func remotePreviewUsesAvailableCatalogPhotos() throws {
        #expect(RemoteCatalog.photoResource(for: .unknown) == nil)
        #expect(RemoteCatalogPhoto.image(named: "missing-remote-photo") == nil)
        for model in RemoteModel.allCases where model != .unknown {
            let resource = try #require(RemoteCatalog.photoResource(for: model))
            let photo = try #require(RemoteCatalogPhoto.image(named: resource))
            #expect(photo.size.width > 0 && photo.size.height > 0)
        }
    }

    @Test @MainActor func triggerControlMatchesRemoteCapabilities() {
        for model in RemoteModel.allCases {
            let key = SettingsView.fixedVoiceTriggerKey(for: model)
            switch model {
            case .chromecastVoiceRemote, .googleStreamerVoiceRemote: #expect(key == nil)
            case .rc001, .rc003: #expect(key == "connection.g9n9n.voice_button_mode.hold")
            case .t1Remote, .g10sProBT, .onnVoiceRemote: #expect(key == "connection.voice.toggle")
            case .unknown: #expect(key == "connection.voice.unknown")
            }
        }
    }

    @Test func readsManufacturerAndSoftwareAsReportedByTheDevice() {
        var information = RemoteDeviceInformation()
        information.updateOptionalIdentityField(uuid: "2A29", data: Data("  Vendor Research Ltd.  ".utf8))
        information.updateOptionalIdentityField(uuid: "2A28", data: Data("18.4.1".utf8))
        #expect(information.manufacturerReading == .value("Vendor Research Ltd."))
        #expect(information.softwareRevision == "18.4.1")
        information.updateOptionalIdentityField(uuid: "2A29", data: Data([0xFF]))
        #expect(information.manufacturerReading == .notFound)
        #expect(information.softwareRevision == "18.4.1")
    }

    @Test func missingReadingsDoNotAdvertiseDefaultIdentityOrAudio() {
        let information = RemoteDeviceInformation()
        #expect(information.modelNumber == nil)
        #expect(information.firmwareRevision == nil)
        #expect(information.identityValue == nil)
        #expect(information.hidVersionValue == nil)
        #expect(information.audioFormat == nil)
        #expect(information.protocolVersion == nil)
    }

    @Test func decodesOptionalBluetoothStringsWithoutPadding() {
        #expect(RemoteDeviceInformation.deviceString(Data(" RC003\0\r\n".utf8)) == "RC003")
        #expect(RemoteDeviceInformation.deviceString(Data("\0 \n".utf8)) == nil)
        #expect(RemoteDeviceInformation.deviceString(Data([0xFF])) == nil)
    }

    @Test func displaysReportedIdentityAndNegotiatedAudio() throws {
        let identity = try #require(RemoteHIDIdentity.fromPnP(Data([2, 0xD1, 0x18, 0x50, 0x94, 0, 0])))
        let capabilities = try #require(ATVVCapabilities.parse(Data([0x0B, 1, 0, 2, 3, 0, 120])))
        let information = RemoteDeviceInformation(identity: identity, capabilities: capabilities)
        #expect(information.identityValue == "18D1 / 9450")
        #expect(information.protocolVersion == "ATVV 1.0")
        #expect(information.capabilities?.frameSize == 120)
        #expect(information.audioFormat == "16 kHz · IMA ADPCM")
    }

    @Test func retainsActualEightKilohertzReading() throws {
        let capabilities = try #require(ATVVCapabilities.parse(Data([0x0B, 1, 0, 1, 3, 0, 134])))
        let information = RemoteDeviceInformation(capabilities: capabilities)
        #expect(information.audioFormat == "8 kHz · IMA ADPCM")
    }

    @Test @MainActor func readsAndFormatsPnPHIDVersionAcrossBatchesAndLocales() throws {
        let v0110 = Data([1, 0xD1, 0x18, 0x50, 0x94, 0x10, 0x01])
        let v011B = Data([2, 0xD1, 0x18, 0x50, 0x94, 0x1B, 0x01])
        let vZero = Data([2, 0xD1, 0x18, 0x50, 0x94, 0x00, 0x00])
        #expect(RemoteHIDIdentity.productVersionFromPnP(v0110) == 0x0110)
        #expect(RemoteHIDIdentity.productVersionFromPnP(v011B) == 0x011B)
        #expect(RemoteHIDIdentity.productVersionFromPnP(vZero) == nil)
        #expect(RemoteHIDIdentity.productVersionFromPnP(Data([1, 0xD1, 0x18])) == nil)

        let info0110 = RemoteDeviceInformation(
            identity: RemoteHIDIdentity.fromPnP(v0110),
            hidVersion: RemoteHIDIdentity.productVersionFromPnP(v0110)
        )
        let info011B = RemoteDeviceInformation(
            identity: RemoteHIDIdentity.fromPnP(v011B),
            hidVersion: RemoteHIDIdentity.productVersionFromPnP(v011B)
        )
        #expect(info0110.hidVersionValue == "0x0110")
        #expect(info011B.hidVersionValue == "0x011B")

        let defaults = EphemeralUserDefaults()
        let localization = LocalizationStore(settings: AppSettings(defaults: defaults))
        localization.select(.english)
        let english = localization.text("connection.device.hid_version")
        localization.select(.simplifiedChinese)
        let chinese = localization.text("connection.device.hid_version")
        #expect(english == "HID version")
        #expect(chinese == "HID 版本")

        let localizedInfo = RemoteDeviceInformation(
            modelNumber: "A0",
            firmwareRevision: "26.2",
            identity: RemoteHIDIdentity.fromPnP(v0110),
            hidVersion: 0x0110
        )
        localization.select(.english)
        #expect(
            localizedInfo.conciseHardwareSummary(using: localization)
                == "Model A0 · VID/PID 18D1/9450 · HID version 0x0110 · Firmware 26.2"
        )
        localization.select(.simplifiedChinese)
        #expect(
            localizedInfo.conciseHardwareSummary(using: localization)
                == "型号 A0 · VID/PID 18D1/9450 · HID 版本 0x0110 · 固件 26.2"
        )
        #expect(RemoteDeviceInformation().conciseHardwareSummary(using: localization) == nil)
    }

    @Test func formatsPnPLogFieldsAcrossBatchesAndMalformedPayloads() {
        let v0110 = Data([1, 0xD1, 0x18, 0x50, 0x94, 0x10, 0x01])
        let v011B = Data([2, 0xD1, 0x18, 0x50, 0x94, 0x1B, 0x01])
        let vZero = Data([2, 0xD1, 0x18, 0x50, 0x94, 0x00, 0x00])
        let malformed = Data([1, 0xD1, 0x18])

        #expect(RemoteHIDIdentity.parsePnPInfo(v0110) == RemoteHIDIdentity.PnPInfo(
            vendorIDSource: 1,
            identity: .chromecast,
            productVersion: 0x0110
        ))
        #expect(RemoteHIDIdentity.pnpLogFields(from: v0110) == "vendor_source=1 vid=18D1 pid=9450 hid_version=0x0110")
        #expect(RemoteHIDIdentity.pnpLogFields(from: v011B) == "vendor_source=2 vid=18D1 pid=9450 hid_version=0x011B")
        #expect(RemoteHIDIdentity.pnpLogFields(from: vZero) == "vendor_source=2 vid=18D1 pid=9450 hid_version=none")
        #expect(RemoteHIDIdentity.pnpLogFields(from: malformed) == "unreadable raw_bytes=3")
    }

    @Test func formatsFirmwareAndHardwareRevisionLogLinesSafely() {
        #expect(RemoteDeviceInformation.firmwareLogLine(from: Data("26.2\0".utf8)) == "BLE FIRMWARE observed firmwareRevision=26.2")
        #expect(RemoteDeviceInformation.hardwareLogLine(from: Data("PVT/MP\r\n".utf8)) == "BLE HARDWARE observed hardwareRevision=PVT/MP")
        #expect(RemoteDeviceInformation.hardwareLogLine(from: Data("CR PVT/MP".utf8)) == "BLE HARDWARE observed hardwareRevision=\"CR PVT/MP\"")
        #expect(RemoteDeviceInformation.firmwareLogLine(from: Data([0xFF, 0xFE])) == "BLE FIRMWARE unreadable bytes=2")
        #expect(RemoteDeviceInformation.hardwareLogLine(from: Data(" \0\n".utf8)) == "BLE HARDWARE unreadable bytes=3")
    }

    @Test func formatsHIDDeviceHardwareInfoLogFields() {
        let complete = HIDDeviceHardwareInfo(
            identity: .chromecast,
            versionNumber: 0x0110,
            maxInputReportSize: 3,
            reportDescriptorBytes: 57,
            indexedConsumerLayout: true,
            modelNumber: "A0",
            firmwareRevision: "26.2",
            hardwareRevision: "PVT/MP"
        )
        #expect(
            complete.logFields
                == "vid=18D1 pid=9450 hid_version=0x0110 max_input_bytes=3 descriptor_bytes=57 indexed_consumer=true model=A0 firmware=26.2 hardware=PVT/MP"
        )

        let spacedHardware = HIDDeviceHardwareInfo(
            identity: .chromecast,
            versionNumber: 0x0110,
            maxInputReportSize: 3,
            reportDescriptorBytes: 57,
            indexedConsumerLayout: true,
            modelNumber: "A0",
            firmwareRevision: "26.0",
            hardwareRevision: "CR PVT/MP"
        )
        #expect(
            spacedHardware.logFields
                == "vid=18D1 pid=9450 hid_version=0x0110 max_input_bytes=3 descriptor_bytes=57 indexed_consumer=true model=A0 firmware=26.0 hardware=\"CR PVT/MP\""
        )

        let empty = HIDDeviceHardwareInfo(
            identity: nil,
            versionNumber: nil,
            maxInputReportSize: nil,
            reportDescriptorBytes: nil,
            indexedConsumerLayout: nil,
            modelNumber: nil,
            firmwareRevision: nil,
            hardwareRevision: nil
        )
        #expect(empty.logFields.isEmpty)
    }

    @Test @MainActor func fixedVoiceTriggerKeyCoversAllRemoteModelsAndLocalizations() {
        #expect(SettingsView.fixedVoiceTriggerKey(for: .chromecastVoiceRemote) == nil)
        #expect(SettingsView.fixedVoiceTriggerKey(for: .googleStreamerVoiceRemote) == nil)
        #expect(SettingsView.fixedVoiceTriggerKey(for: .rc001) == "connection.g9n9n.voice_button_mode.hold")
        #expect(SettingsView.fixedVoiceTriggerKey(for: .rc003) == "connection.g9n9n.voice_button_mode.hold")
        #expect(SettingsView.fixedVoiceTriggerKey(for: .t1Remote) == "connection.voice.toggle")
        #expect(SettingsView.fixedVoiceTriggerKey(for: .g10sProBT) == "connection.voice.toggle")
        #expect(SettingsView.fixedVoiceTriggerKey(for: .onnVoiceRemote) == "connection.voice.toggle")
        #expect(SettingsView.fixedVoiceTriggerKey(for: .unknown) == "connection.voice.unknown")

        let localization = LocalizationStore(settings: AppSettings(defaults: EphemeralUserDefaults()))
        let keys = Set(RemoteModel.allCases.compactMap { SettingsView.fixedVoiceTriggerKey(for: $0) })
        for key in keys {
            localization.select(.english)
            let en = localization.text(key)
            localization.select(.simplifiedChinese)
            let zh = localization.text(key)
            #expect(en != key)
            #expect(zh != key)
            #expect(en != zh)
        }
    }
}
