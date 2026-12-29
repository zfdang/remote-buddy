import Combine
import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Button input sources")
@MainActor
struct ButtonInputSourcesTests {
    @Test func sourceAttributionPrecedesCombiningHeldButtons() {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let id = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        settings.setHIDInputMode(.bluetoothLogRecovery, for: id)
        let model = BridgeAppModel(settings: settings, initialAudioDevices: [])
        model.connectedRemoteProfileIDs = [id]
        let monitor = model.makeHIDMonitor(profileID: id, targetFingerprint: "google", runtimePermissions: { true })
        monitor.onButtonPressed = { _, _, _ in (id, false) }
        monitor.connectSimulatedDevice(fingerprint: "google", profileID: id)
        defer { monitor.disconnectSimulatedDevice() }

        monitor.handleSimulatedGoogleReport(reportID: 2, data: Data([0x42, 0]), source: "btle_log")
        monitor.handleVendorGATTButtonEvent(.volumeUp, isDown: true)
        monitor.handleSimulatedGoogleReport(reportID: 2, data: Data([0x43, 0]), source: "device")
        monitor.handleVendorGATTButtonEvent(.volumeUp, isDown: false)
        // Native verification rejects later log reports.
        monitor.handleSimulatedGoogleReport(reportID: 2, data: Data([0x41, 0]), source: "btle_log")
        #expect(model.devicePresentation.buttonOrigins[id] == [
            .up: [.btleServerLog], .volumeUp: [.gatt], .down: [.iohid]
        ])
    }

    @Test func nativeWakePressPrecedesBluetoothReadiness() throws {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let id = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
        settings.bindHIDFingerprint("wake", to: id)
        let profile = try #require(settings.remoteDeviceProfiles.first { $0.id == id })
        let model = BridgeAppModel(settings: settings, initialAudioDevices: [])
        let monitor = model.makeHIDMonitor(profileID: id, targetFingerprint: "wake", runtimePermissions: { true })
        monitor.onButtonPressed = { _, _, _ in (id, false) }
        model.hidMonitors["wake"] = monitor
        defer { model.stopHIDMonitors() }

        func wake() {
            monitor.connectSimulatedDevice(fingerprint: "wake", profileID: id, isSeized: false)
            let report = Data([1, 0, 0, UInt8(RemoteButton.volumeUp.hidUsage), 0, 0, 0])
            monitor.handleSimulatedReport(reportID: 1, data: report, source: "device")
        }

        wake()
        #expect(!model.isRemoteConnected(id))
        #expect(model.hidAccessMode(for: profile)?.isNonExclusive == true)
        monitor.onButtonOrigins?(id, [.mute], .gatt)
        monitor.onButtonOrigins?(id, [.home], .btleServerLog)
        #expect(model.devicePresentation.buttonOrigins[id] == [.volumeUp: [.iohid]])
        monitor.disconnectSimulatedDevice()
        monitor.onButtonOrigins?(id, [.power], .iohid)
        #expect(model.devicePresentation.buttonOrigins[id] == nil)
        #expect(model.hidAccessMode(for: profile) == nil)

        wake()
        model.connectedRemoteProfileIDs.insert(id)
        #expect(model.devicePresentation.buttonOrigins[id] == [.volumeUp: [.iohid]])
        model.connectedRemoteProfileIDs.remove(id)
        #expect(model.devicePresentation.buttonOrigins[id] == nil)
    }

    @Test func onlyDistinctSourcesWithinEachConnectionArePublished() {
        let store = DeviceConnectionPresentation()
        let a = UUID(), b = UUID()
        store.connectedRemoteProfileIDs = [a, b]
        var updates = 0
        let sub = store.objectWillChange.sink { updates += 1 }
        store.recordButtonOrigins([.power], from: .iohid, for: a)
        store.recordButtonOrigins([.power], from: .iohid, for: a)
        store.recordButtonOrigins([.power], from: .gatt, for: a)
        store.recordButtonOrigins([.power], from: .simulated, for: a)
        store.recordButtonOrigins([.mute], from: .gatt, for: b)
        withExtendedLifetime(sub) { #expect(updates == 3) }
        #expect(store.buttonOrigins[a] == [.power: [.iohid, .gatt]])
        store.connectedRemoteProfileIDs.remove(a)
        store.recordButtonOrigins([.home], from: .iohid, for: a)
        store.connectedRemoteProfileIDs.insert(a)
        #expect(store.buttonOrigins[a] == nil)
        #expect(store.buttonOrigins[b] == [.mute: [.gatt]])
    }

    @Test func listsSystemHandledKeysWithoutInferringTheirSource() {
        let sheet = ButtonInputSourcesSheet(
            name: "T1", descriptor: T1RemoteDescriptor.descriptor, connected: true, access: nil, origins: [:]
        )
        #expect(sheet.buttons.contains(.ok))
        #expect(sheet.buttons.contains(.up))
        #expect(ButtonInputSourcesSheet.sourceKeys(for: []).isEmpty)
        #expect(ButtonInputSourcesSheet.sourceKeys(for: [.gatt, .iohid]) == [
            "connection.g9n9n.integration.native_hid", "connection.sources.gatt"
        ])
    }
}
