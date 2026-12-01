import Combine
import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Remote input presentation")
@MainActor
struct RemoteInputPresentationTests {
    @Test func inputBurstReachesItsConsumersWithoutInvalidatingTheSharedCoordinator() {
        let model = BridgeAppModel(settings: AppSettings(defaults: EphemeralUserDefaults()))
        var invalidations = 0
        let observer = model.objectWillChange.sink { invalidations += 1 }
        var reportCount = 0
        let reports = model.remoteInput.$lastObservedRemoteButtonReport.compactMap { $0 }.sink { _ in reportCount += 1 }
        var sampleReceipts = 0
        let samples = model.remoteInput.$hasReceivedCurrentVoiceSamples.filter { $0 }.sink { _ in sampleReceipts += 1 }
        for index in 0..<24 {
            let button: RemoteButton = index.isMultiple(of: 2) ? .left : .right
            model.remoteInput.activeRemoteButtons = [button]
            model.remoteInput.lastRemoteButtonPress = button
            model.remoteInput.lastObservedRemoteButtonReport = RemoteButtonObservation(profileID: nil, buttons: [button])
            model.publishCurrentVoiceSampleReceiptIfNeeded(sampleCount: 160)
        }
        withExtendedLifetime((observer, reports, samples)) {
            #expect(invalidations == 0)
            #expect(reportCount == 24)
            #expect(sampleReceipts == 1)
        }
    }
    @Test(arguments: [RemoteModel.rc003, .chromecastVoiceRemote])
    func changingSelectionAndDisconnectingTheVoiceOwnerReapsItsReopenTimer(remote: RemoteModel) {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let id = UUID()
        let profile = settings.registerBluetoothRemote(identifier: id, model: remote)
        let other = settings.registerBluetoothRemote(identifier: UUID(), model: .t1Remote)
        settings.selectRemoteProfile(profile)
        let model = BridgeAppModel(settings: settings, rc003VoiceExtensionTestEnabled: true)
        let bridge = BluetoothRemoteBridge(settings: settings, delegate: model, targetIdentifier: id,
            allowsG9N9N: remote.isChromecastRemote)
        model.connections.bridges[id] = bridge
        model.voiceSession.activeDeviceIdentifier = id

        if remote.isChromecastRemote {
            model.g9n9nSmartToggle.beginPhysicalPress(bridgeID: id, at: 0)
            let generation = model.g9n9nSmartToggle.enterAwaitingReopen(bridgeID: id)
            model.g9n9nSmartToggleBridge = bridge
            model.scheduleG9N9NSmartToggleReopenTimeout(generation: generation)
            #expect(model.g9n9nSmartToggleReopenTimer != nil)
        } else {
            model.rc003VoiceExtensionActive = true
            model.rc003VoiceExtensionBridge = bridge
            model.scheduleRC003VoiceExtensionOpenTimeout(generation: model.rc003VoiceExtensionGeneration)
            #expect(model.rc003VoiceExtensionOpenTimer != nil)
        }

        settings.selectRemoteProfile(other)
        model.bluetoothBridge(bridge, didChange: .stopped)
        #expect(model.g9n9nSmartToggleReopenTimer == nil)
        #expect(model.rc003VoiceExtensionOpenTimer == nil)
        #expect(model.voiceSession.activeDeviceIdentifier == nil)
    }

}
