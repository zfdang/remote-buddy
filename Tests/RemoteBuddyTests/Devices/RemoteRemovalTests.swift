import CoreGraphics
import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Removing remotes") @MainActor
struct RemoteRemovalTests {
    @Test func removedRemoteKeepsNativeInputUntilExplicitSetup() throws {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        settings.onboardingCompletedVersion = AppSettings.currentOnboardingVersion
        let known = settings.registerBluetoothRemote(identifier: UUID(), model: .g10sProBT)
        settings.bindHIDFingerprint("known", to: known)
        let removed = settings.registerBluetoothRemote(identifier: UUID(), model: .g10sProBT)
        settings.bindHIDFingerprint("removed", to: removed)
        let model = BridgeAppModel(settings: settings, initialAudioDevices: [])
        #expect(model.removeRemoteDevice(removed))
        let monitor = model.makeHIDMonitor(profileID: nil, targetFingerprint: nil, runtimePermissions: { true })
        monitor.currentReportFamily = .g10sProBT
        monitor.connectSimulatedDevice(fingerprint: "removed", profileID: nil, isSeized: false)
        let up = Data([1, 0, 0, 0x52, 0, 0, 0, 0, 0])
        #expect(!monitor.allowsDiscoveryInput())
        monitor.handleSimulatedReport(reportID: 1, data: up, source: "device")
        #expect(settings.profileID(forHIDFingerprint: "removed") == nil)
        let event = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 126, keyDown: true))
        #expect(!model.hidEventSuppressor.handle(type: .keyDown, event: event))

        SettingsPageBehavior.beginDeviceSetup(settings: settings)
        settings.setOnboardingControlSource(.g10sProBT)
        settings.setOnboardingStep(.controls)
        #expect(monitor.allowsDiscoveryInput())
        monitor.handleSimulatedReport(reportID: 1, data: up, source: "device")
        #expect(settings.profileID(forHIDFingerprint: "removed") != nil)
    }

    @Test func removalPreservesOtherDeviceAndRemembersExclusionsAcrossRelaunch() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let firstIdentifier = UUID(), secondIdentifier = UUID()
        let first = settings.registerBluetoothRemote(identifier: firstIdentifier, model: .rc003)
        let second = settings.registerBluetoothRemote(identifier: secondIdentifier, model: .rc003)
        #expect(settings.registerBluetoothRemote(identifier: firstIdentifier, model: .rc003) == first)
        #expect(first != second)
        #expect(settings.bindCompatibleHID(.init(identity: .xiaomi, fingerprint: "first-hid"), to: first))
        #expect(settings.bindCompatibleHID(.init(identity: .xiaomi, fingerprint: "second-hid"), to: second))
        settings.selectRemoteProfile(second)
        settings.setGainDB(17, for: second)
        settings.setBaseBinding(.init(action: .commandCopy, shortcut: nil), for: .ok, trigger: .singleClick, profileID: second)
        settings.selectRemoteProfile(first)
        settings.setBaseBinding(.init(action: .commandPaste, shortcut: nil), for: .ok, trigger: .singleClick, profileID: first)
        #expect(settings.removeRemoteProfile(first))
        #expect(!settings.removeRemoteProfile(first))
        let restored = AppSettings(defaults: defaults)
        #expect(restored.remoteDeviceProfiles.map(\.id) == [second])
        #expect(restored.selectedRemoteProfileID == second)
        #expect(restored.gainDB(for: second) == 17)
        #expect(restored.configuredAction(for: .ok, trigger: .singleClick, profileID: second).action == .commandCopy)
        SettingsPageBehavior.beginDeviceSetup(settings: restored)
        #expect(restored.remoteDeviceProfiles.map(\.id) == [second])
    }

    @Test func removingLastDeviceDoesNotInheritItsMappingsOnNextAddition() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let first = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
        settings.selectRemoteProfile(first)
        settings.setAction(.commandCopy, for: .ok)
        #expect(settings.removeRemoteProfile(first))
        #expect(settings.selectedRemoteProfileID == nil)
        let restored = AppSettings(defaults: defaults)
        #expect(restored.remoteDeviceProfiles.isEmpty)
        let next = restored.registerBluetoothRemote(identifier: UUID(), model: .rc003)
        restored.selectRemoteProfile(next)
        #expect(restored.action(for: .ok) != .commandCopy)
    }

    @Test func removingADeviceStopsItsBridgeWithoutRemovingAnother() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let firstID = UUID(), secondID = UUID()
        let first = settings.registerBluetoothRemote(identifier: firstID, model: .rc003)
        let second = settings.registerBluetoothRemote(identifier: secondID, model: .rc003)
        let model = BridgeAppModel(settings: settings, initialAudioDevices: [])
        let firstBridge = BluetoothRemoteBridge(settings: settings, delegate: model, targetIdentifier: firstID)
        let secondBridge = BluetoothRemoteBridge(settings: settings, delegate: model, targetIdentifier: secondID)
        model.connections.bridges[firstID] = firstBridge
        model.connections.bridges[secondID] = secondBridge
        #expect(model.removeRemoteDevice(first))
        #expect(model.connections.bridges[firstID] == nil)
        #expect(model.connections.bridges[secondID] === secondBridge)
        #expect(settings.remoteDeviceProfiles.map(\.id) == [second])
        let discovery = BluetoothRemoteBridge(settings: settings, delegate: model,
            excludedIdentifiers: { Set(model.connections.bridges.keys) })
        #expect(discovery.acceptsCandidateIdentifier(firstID))
        #expect(!discovery.acceptsCandidateIdentifier(secondID))
        model.connections.stopAll()
    }

    @Test func cancellingAddDeviceRemovesTransientProfileWhileCompletingReleasesOnlyAddedRemote() throws {
        let defaults = EphemeralUserDefaults()

        let settings = AppSettings(defaults: defaults)
        let existingID = UUID()
        let xiaomiID = UUID()
        let t1ID = UUID()

        let existingProfile = settings.registerBluetoothRemote(identifier: existingID, model: .rc003)
        let xiaomiProfile = settings.registerBluetoothRemote(identifier: xiaomiID, model: .rc003)
        let t1Profile = settings.registerBluetoothRemote(identifier: t1ID, model: .t1Remote)
        #expect(settings.bindCompatibleHID(.init(identity: .xiaomi, fingerprint: "xiaomi-fp"), to: xiaomiProfile))
        #expect(settings.bindCompatibleHID(.init(identity: .t1Remote, fingerprint: "t1-fp"), to: t1Profile))
        settings.selectRemoteProfile(existingProfile)
        settings.completeOnboarding()

        let model = BridgeAppModel(settings: settings, initialAudioDevices: [])
        #expect(model.removeRemoteDevice(xiaomiProfile))
        #expect(model.removeRemoteDevice(t1Profile))

        // 1. Entering T1 Step 2 and dismissing removes the transient T1 profile added during setup.
        SettingsPageBehavior.beginDeviceSetup(settings: settings)
        settings.setOnboardingControlSource(.t1Remote)
        settings.setOnboardingStep(.remote)

        let transientT1Profile = settings.registerBluetoothRemote(identifier: t1ID, model: .t1Remote)
        let transientBridge = BluetoothRemoteBridge(settings: settings, delegate: model, targetIdentifier: t1ID)
        model.connections.bridges[t1ID] = transientBridge
        #expect(settings.remoteDeviceProfiles.contains { $0.id == transientT1Profile })

        model.dismissOnboardingSetup()
        #expect(settings.remoteDeviceProfiles.map(\.id) == [existingProfile])
        #expect(model.connections.bridges[t1ID] == nil)

        // 2. Completing T1 setup retains only the existing and confirmed T1 profiles.
        SettingsPageBehavior.beginDeviceSetup(settings: settings)
        settings.setOnboardingControlSource(.t1Remote)
        settings.setOnboardingStep(.remote)
        let confirmedT1 = settings.registerBluetoothRemote(identifier: t1ID, model: .t1Remote)
        #expect(settings.bindCompatibleHID(.init(identity: .t1Remote, fingerprint: "t1-fp"), to: confirmedT1))
        settings.selectRemoteProfile(confirmedT1)
        settings.completeOnboarding()

        #expect(Set(settings.remoteDeviceProfiles.map(\.id)) == [existingProfile, confirmedT1])
        model.connections.stopAll()
    }

    @Test func freshSetupCandidateIsRemovedOnExitAndCanBeAddedAgain() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let existing = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
        settings.selectRemoteProfile(existing)
        settings.completeOnboarding()
        let model = BridgeAppModel(settings: settings, initialAudioDevices: [])
        defer { model.connections.stopAll() }
        let t1 = UUID()

        SettingsPageBehavior.beginDeviceSetup(settings: settings)
        settings.setOnboardingControlSource(.t1Remote)
        settings.setOnboardingStep(.remote)
        let candidate = settings.registerBluetoothRemote(identifier: t1, model: .t1Remote)
        settings.selectRemoteProfile(candidate)
        model.connections.bridges[t1] = BluetoothRemoteBridge(settings: settings, delegate: model, targetIdentifier: t1)
        model.dismissOnboardingSetup()

        let reloaded = AppSettings(defaults: defaults)
        #expect(reloaded.remoteDeviceProfiles.map(\.id) == [existing])
        #expect(reloaded.selectedRemoteProfileID == existing)
        #expect(model.connections.bridges[t1] == nil)

        SettingsPageBehavior.beginDeviceSetup(settings: settings)
        settings.setOnboardingControlSource(.t1Remote)
        settings.setOnboardingStep(.remote)
        let confirmed = settings.registerBluetoothRemote(identifier: t1, model: .t1Remote)
        settings.selectRemoteProfile(confirmed)
        settings.setOnboardingStep(.complete)
        model.completeOnboardingSetup()
        #expect(AppSettings(defaults: defaults).remoteDeviceProfiles.map(\.id) == [existing, confirmed])
    }

    @Test func completingOnboardingUnforgetsOnlySelectedTransientRemoteAndTearsDownUnconfirmedPeers() throws {
        let defaults = EphemeralUserDefaults()

        let settings = AppSettings(defaults: defaults)
        let firstID = UUID()
        let secondID = UUID()

        let firstInitial = settings.registerBluetoothRemote(identifier: firstID, model: .rc003)
        let secondInitial = settings.registerBluetoothRemote(identifier: secondID, model: .rc003)
        #expect(settings.bindCompatibleHID(.init(identity: .xiaomi, fingerprint: "xiaomi-1"), to: firstInitial))
        #expect(settings.bindCompatibleHID(.init(identity: .xiaomi, fingerprint: "xiaomi-2"), to: secondInitial))
        settings.completeOnboarding()

        let model = BridgeAppModel(settings: settings, initialAudioDevices: [])
        #expect(model.removeRemoteDevice(firstInitial))
        #expect(model.removeRemoteDevice(secondInitial))

        SettingsPageBehavior.beginDeviceSetup(settings: settings)
        settings.setOnboardingControlSource(.xiaomiRemote)
        settings.setOnboardingStep(.remote)

        let firstTransient = settings.registerBluetoothRemote(identifier: firstID, model: .rc003)
        let secondTransient = settings.registerBluetoothRemote(identifier: secondID, model: .rc003)
        #expect(settings.bindCompatibleHID(.init(identity: .xiaomi, fingerprint: "xiaomi-1"), to: firstTransient))
        #expect(settings.bindCompatibleHID(.init(identity: .xiaomi, fingerprint: "xiaomi-2"), to: secondTransient))
        model.connections.bridges[firstID] = BluetoothRemoteBridge(settings: settings, delegate: model, targetIdentifier: firstID)
        model.connections.bridges[secondID] = BluetoothRemoteBridge(settings: settings, delegate: model, targetIdentifier: secondID)

        settings.selectRemoteProfile(secondTransient)
        settings.setOnboardingStep(.complete)
        model.completeOnboardingSetup()

        #expect(settings.remoteDeviceProfiles.map(\.id) == [secondTransient])
        #expect(model.connections.bridges[firstID] == nil)
        #expect(model.connections.bridges[secondID] != nil)
        model.connections.stopAll()
    }

    @Test func dismissingOnboardingDuringVoiceActivityStopsVoiceAndRemovesTransientBridge() throws {
        let defaults = EphemeralUserDefaults()

        let settings = AppSettings(defaults: defaults)
        let transientID = UUID()
        let initialProfile = settings.registerBluetoothRemote(identifier: transientID, model: .rc003)
        settings.completeOnboarding()

        let model = BridgeAppModel(settings: settings, initialAudioDevices: [])
        #expect(model.removeRemoteDevice(initialProfile))

        SettingsPageBehavior.beginDeviceSetup(settings: settings)
        settings.setOnboardingControlSource(.xiaomiRemote)
        settings.setOnboardingStep(.voiceTest)

        let transientProfile = settings.registerBluetoothRemote(identifier: transientID, model: .rc003)
        model.connections.bridges[transientID] = BluetoothRemoteBridge(
            settings: settings,
            delegate: model,
            targetIdentifier: transientID
        )
        model.voiceSession.isActive = true
        model.voiceSession.activeDeviceIdentifier = transientID
        model.voiceSession.pendingStart.begin(for: transientID)

        #expect(model.isVoiceConfigurationBusy)
        #expect(!model.removeRemoteDevice(transientProfile))

        model.dismissOnboardingSetup()

        #expect(settings.remoteDeviceProfiles.isEmpty)
        #expect(model.connections.bridges[transientID] == nil)
        #expect(!model.voiceSession.isActive)
        #expect(model.voiceSession.activeDeviceIdentifier == nil)
        #expect(model.voiceSession.pendingStart.identifier == nil)
        model.connections.stopAll()
    }
}
