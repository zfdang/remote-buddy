import Combine
import CoreAudio
import Foundation
import Testing
@testable import RemoteBuddy

@Suite("BridgeAppModel presentation sub-stores")
@MainActor
struct BridgeAppPresentationStoreTests {
    @Test func devicePresentationMutationsIsolateBridgeAppModelAndAudioObservers() {
        let model = BridgeAppModel(settings: AppSettings(defaults: EphemeralUserDefaults()))
        var modelInvalidations = 0
        var deviceInvalidations = 0
        var audioInvalidations = 0
        let modelSub = model.objectWillChange.sink { modelInvalidations += 1 }
        let deviceSub = model.devicePresentation.objectWillChange.sink { deviceInvalidations += 1 }
        let audioSub = model.audioPresentation.objectWillChange.sink { audioInvalidations += 1 }

        let profileID = UUID()
        model.isConnected = true
        model.connectionStatus = LocalizedMessage("bluetooth.status.connected")
        model.connectedRemoteProfileIDs = [profileID]
        model.remoteBatteryLevels[profileID] = 85
        model.remotePowerStates[profileID] = .charging
        model.remoteSystemDeviceNames[profileID] = "Living Room Remote"
        model.bluetoothLoggingProfileStatus = .installed
        model.btleServerLogRedactedObserved = true
        model.devicePresentation.recordButtonOrigins([.input], from: .gatt, for: profileID)

        withExtendedLifetime((modelSub, deviceSub, audioSub)) {
            #expect(modelInvalidations == 0)
            #expect(audioInvalidations == 0)
            #expect(deviceInvalidations == 9)
            #expect(model.devicePresentation.isConnected)
            #expect(model.devicePresentation.connectedRemoteProfileIDs == [profileID])
            #expect(model.devicePresentation.remoteBatteryLevels[profileID] == 85)
            #expect(model.devicePresentation.remotePowerStates[profileID] == .charging)
            #expect(model.devicePresentation.remoteSystemDeviceNames[profileID] == "Living Room Remote")
            #expect(model.devicePresentation.bluetoothLoggingProfileStatus == .installed)
            #expect(model.devicePresentation.btleServerLogRedactedObserved)
            #expect(model.devicePresentation.buttonOrigins[profileID] == [.input: [.gatt]])
        }
    }

    @Test func audioPresentationMutationsIsolateBridgeAppModelAndDeviceObservers() {
        let model = BridgeAppModel(settings: AppSettings(defaults: EphemeralUserDefaults()))
        var modelInvalidations = 0
        var deviceInvalidations = 0
        var audioInvalidations = 0
        let modelSub = model.objectWillChange.sink { modelInvalidations += 1 }
        let deviceSub = model.devicePresentation.objectWillChange.sink { deviceInvalidations += 1 }
        let audioSub = model.audioPresentation.objectWillChange.sink { audioInvalidations += 1 }

        let device = AudioDeviceInfo(id: AudioDeviceID(42), uid: "buddy.virtual.output", name: "Buddy Virtual Mic")
        model.audioDevices = [device]
        model.audioStatus = LocalizedMessage("audio.output.ready")
        model.buddyMicrophoneStatus = LocalizedMessage("audio.compatibility.ready")
        #expect(!model.isAudioOutputVerified)
        model.isAudioOutputReady = true

        withExtendedLifetime((modelSub, deviceSub, audioSub)) {
            #expect(modelInvalidations == 0)
            #expect(deviceInvalidations == 0)
            #expect(audioInvalidations >= 4)
            #expect(model.audioPresentation.audioDevices == [device])
            #expect(model.audioPresentation.isAudioOutputReady)
            #expect(model.audioPresentation.isAudioOutputVerified)
            #expect(model.isAudioOutputVerified)
        }
    }
}
