import Foundation
import Testing
@testable import RemoteBuddy

@MainActor
struct PreservedRemoteProfileTests {
    private let defaults = EphemeralUserDefaults()
    private let first = UUID()
    private let second = UUID()

    private func futureProfile(_ bluetoothID: UUID, fingerprint: String) -> RemoteDeviceProfile {
        RemoteDeviceProfile(
            model: .g10sProBT, bluetoothIdentifier: bluetoothID, hidFingerprint: fingerprint,
            compatibleHIDBinding: .init(identity: .g10sProBT, fingerprint: fingerprint),
            mappings: AppSettings.defaultMappings(for: .g10sProBT)
        )
    }

    private func downgrade(_ profiles: [RemoteDeviceProfile]) throws -> AppSettings {
        let json = String(decoding: try JSONEncoder().encode(profiles), as: UTF8.self)
            .replacingOccurrences(of: RemoteModel.g10sProBT.rawValue, with: "future_remote")
        defaults.set(Data(json.utf8), forKey: AppSettings.Keys.remoteDeviceProfiles)
        defaults.set(profiles.first?.id.uuidString, forKey: AppSettings.Keys.selectedRemoteProfileID)
        let settings = AppSettings(defaults: defaults)
        settings.onboardingCompletedVersion = AppSettings.currentOnboardingVersion
        return settings
    }

    private func upgrade() throws -> AppSettings {
        let data = try #require(defaults.data(forKey: AppSettings.Keys.remoteDeviceProfiles))
        let json = String(decoding: data, as: UTF8.self)
            .replacingOccurrences(of: "future_remote", with: RemoteModel.g10sProBT.rawValue)
        defaults.set(Data(json.utf8), forKey: AppSettings.Keys.remoteDeviceProfiles)
        return AppSettings(defaults: defaults)
    }

    @Test(arguments: [false, true])
    func cancellingDeviceSetupKeepsOriginalHardware(restart: Bool) throws {
        let original = futureProfile(first, fingerprint: "first")
        let settings = try downgrade([original])
        SettingsPageBehavior.beginDeviceSetup(settings: settings)
        let candidate = settings.registerBluetoothRemote(identifier: first, model: .t1Remote)
        settings.bindHIDFingerprint("first", to: candidate)
        settings.selectRemoteProfile(candidate)
        let session = restart ? AppSettings(defaults: defaults) : settings
        session.dismissOnboarding()

        let restored = try upgrade()
        #expect(restored.remoteDeviceProfiles.map(\.id) == [original.id])
        #expect(restored.selectedRemoteProfileID == original.id)
        #expect(restored.profileID(forBluetoothIdentifier: first) == original.id)
        #expect(restored.profileID(forHIDFingerprint: "first") == original.id)
        #expect(restored.remoteDeviceProfiles.first?.compatibleHIDBinding == original.compatibleHIDBinding)
    }

    @Test(arguments: [false, true])
    func cancellingSetupRestoresBothFallbackAndPersistedSelection(addCandidate: Bool) throws {
        let original = futureProfile(first, fingerprint: "first")
        let fallback = RemoteDeviceProfile(model: .rc003, mappings: AppSettings.defaultMappings(for: .rc003))
        let settings = try downgrade([original, fallback])
        SettingsPageBehavior.beginDeviceSetup(settings: settings)
        if addCandidate {
            settings.selectRemoteProfile(settings.registerBluetoothRemote(identifier: second, model: .t1Remote))
        }
        let session = addCandidate ? AppSettings(defaults: defaults) : settings
        session.dismissOnboarding()
        #expect(session.selectedRemoteProfileID == fallback.id)
        #expect(session.preservedSelectedRemoteProfileID == original.id.uuidString)
        let restored = try upgrade()
        #expect(restored.selectedRemoteProfileID == original.id)
    }

    @Test func upgradingDuringSetupKeepsPreviouslyHiddenProfilesOnCancel() throws {
        let original = futureProfile(first, fingerprint: "first")
        let settings = try downgrade([original])
        SettingsPageBehavior.beginDeviceSetup(settings: settings)
        let restored = try upgrade()
        restored.dismissOnboarding()
        #expect(restored.remoteDeviceProfiles.map(\.id) == [original.id])
    }

    @Test func onlyExplicitSelectionCommitsTheActiveFallback() throws {
        let original = futureProfile(first, fingerprint: "first")
        let fallback = RemoteDeviceProfile(model: .rc003, mappings: AppSettings.defaultMappings(for: .rc003))
        let other = RemoteDeviceProfile(model: .rc001, mappings: AppSettings.defaultMappings(for: .rc001))
        let settings = try downgrade([original, fallback, other])
        let model = BridgeAppModel(settings: settings, initialAudioDevices: [])
        defer { model.connections.stopAll() }
        SettingsPageBehavior.beginDeviceSetup(settings: settings)
        model.dismissOnboardingSetup()
        #expect(settings.selectedRemoteProfileID == fallback.id)
        #expect(defaults.string(forKey: AppSettings.Keys.selectedRemoteProfileID) == original.id.uuidString)

        model.connectedRemoteProfileIDs = [other.id]
        model.selectDefaultMappingRemoteIfAvailable()
        #expect(settings.selectedRemoteProfileID == other.id)
        model.selectRemoteProfileAutomatically(other.id)
        #expect(defaults.string(forKey: AppSettings.Keys.selectedRemoteProfileID) == original.id.uuidString)

        model.selectRemoteProfile(other.id)
        #expect(settings.preservedSelectedRemoteProfileID == nil)
        let restored = try upgrade()
        #expect(restored.selectedRemoteProfileID == other.id)
    }

    @Test func completingSetupOnlyTransfersConfirmedHardware() throws {
        let original = futureProfile(first, fingerprint: "first")
        let untouched = futureProfile(second, fingerprint: "second")
        let settings = try downgrade([original, untouched])
        SettingsPageBehavior.beginDeviceSetup(settings: settings)
        settings.setOnboardingControlSource(.t1Remote)
        let chosen = settings.registerBluetoothRemote(identifier: first, model: .t1Remote)
        settings.bindHIDFingerprint("first", to: chosen)
        let other = settings.registerBluetoothRemote(identifier: second, model: .t1Remote)
        settings.bindHIDFingerprint("second", to: other)
        settings.selectRemoteProfile(chosen)
        settings.completeOnboarding()

        let restored = try upgrade()
        #expect(restored.remoteDeviceProfiles.map(\.id) == [original.id, untouched.id, chosen])
        #expect(restored.profileID(forBluetoothIdentifier: first) == chosen)
        #expect(restored.profileID(forHIDFingerprint: "first") == chosen)
        #expect(restored.remoteDeviceProfiles.first?.compatibleHIDBinding == nil)
        #expect(restored.profileID(forBluetoothIdentifier: second) == untouched.id)
        #expect(restored.profileID(forHIDFingerprint: "second") == untouched.id)
    }
}
