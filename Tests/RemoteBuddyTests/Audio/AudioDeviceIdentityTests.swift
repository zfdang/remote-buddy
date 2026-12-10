import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Virtual microphone identity")
struct AudioDeviceIdentityTests {
    @Test(arguments: ["Remote Buddy", "Remote Buddy Mic", "Foreign USB Mic", "Unrelated Audio Device", "BlackHole 2ch"])
    func matchingNameDoesNotProveDriverIsInstalled(name: String) {
        let foreign = AudioDeviceInfo(id: 1, uid: "unrelated-output", name: name)
        #expect(BuddyMicrophoneDevicePolicy.device(in: [foreign]) == nil)
        #expect(VirtualAudioDeviceDiagnosticKind.classify(foreign) == .other)
        #expect(!CoreAudioDeviceCatalog.ensureVirtualAudioDeviceAudible(foreign).applicable)
        #expect(!OnboardingAudioSelectionPolicy.isSupportedDevice(uid: foreign.uid, name: foreign.name))
    }

    @Test func stableUIDRecognizesRenamedDrivers() {
        let owned = AudioDeviceInfo(id: 1, uid: BuddyMicrophoneDevicePolicy.deviceUID, name: "Renamed microphone")
        #expect(BuddyMicrophoneDevicePolicy.device(in: [owned])?.id == owned.id)
        #expect(VirtualAudioDeviceDiagnosticKind.classify(owned) == .buddyMic)
        #expect(VirtualAudioDeviceDiagnosticKind.classify(
            AudioDeviceInfo(id: 2, uid: "BlackHole2ch_UID", name: "Renamed BlackHole")) == .blackHole2ch)
        #expect(OnboardingAudioSelectionPolicy.isSupportedDevice(uid: owned.uid, name: owned.name))
        #expect(!OnboardingAudioSelectionPolicy.isSupportedDevice(uid: "BlackHole2ch_UID", name: "Renamed BlackHole"))
    }

    @Test func classifiesDeviceUIDsAcrossAllDiagnosticKinds() {
        #expect(VirtualAudioDeviceDiagnosticKind.classify(nil) == .unavailable)
        #expect(VirtualAudioDeviceDiagnosticKind.classify(deviceUID: "") == .unavailable)
        #expect(VirtualAudioDeviceDiagnosticKind.classify(deviceUID: BuddyMicrophoneDevicePolicy.deviceUID) == .buddyMic)
        #expect(VirtualAudioDeviceDiagnosticKind.classify(deviceUID: "BlackHole2ch_UID") == .blackHole2ch)
        #expect(VirtualAudioDeviceDiagnosticKind.classify(deviceUID: "unrelated-output") == .other)
    }
}

@Suite("Device audio format lifetime")
struct AudioFormatLifetimeTests {
    @Test func streamResetAndPeripheralResetPreserveHighNibbleFirstADPCMDecoding() {
        let decoder = ATVVAudioDecoder()
        #expect(decoder.beginStream())
        decoder.reset()
        #expect(decoder.beginStream())
        decoder.synchronize(predictor: 0, stepIndex: 0)
        let bytes = Data([0x12, 0x34, 0x56])
        let reference = ATVVAudioDecoder()
        reference.synchronize(predictor: 0, stepIndex: 0)
        #expect(decoder.append(bytes, frameSize: 3, gainDB: 0) == reference.append(bytes, frameSize: 3, gainDB: 0))
        decoder.resetPeripheral()
        #expect(decoder.beginStream())
        let high = ATVVAudioDecoder()
        #expect(decoder.append(bytes, frameSize: 3, gainDB: 0) == high.append(bytes, frameSize: 3, gainDB: 0))
    }
}

@Suite("Foreign audio device safety")
struct ForeignAudioDeviceSafetyTests {
    @Test func foreignBlackHoleDevicesDoNotReceiveAudibilityRepairs() {
        let device = AudioDeviceInfo(id: 0, uid: "BlackHole2ch_UID", name: "BlackHole 2ch")
        #expect(!CoreAudioDeviceCatalog.ensureVirtualAudioDeviceAudible(device).applicable)
    }
}
