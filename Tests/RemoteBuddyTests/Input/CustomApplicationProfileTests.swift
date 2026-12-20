import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Custom application profile lifecycle") @MainActor
struct CustomApplicationProfileTests {
    @Test func removeCustomApplicationProfileDeletesEntryAndClearsDanglingReferencesAcrossRemotes() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        settings.frontmostApplicationBundleIdentifier = { nil }

        let primaryRemote = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
        let secondaryRemote = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        settings.selectRemoteProfile(primaryRemote)

        let removedAppID = settings.addCustomApplicationProfile(
            CustomApplicationProfile(
                displayName: "RemovedApp",
                bundleIdentifier: "com.example.removed-app",
                applicationPath: "/Applications/RemovedApp.app"
            )
        )
        let keptAppID = settings.addCustomApplicationProfile(
            CustomApplicationProfile(
                displayName: "KeptApp",
                bundleIdentifier: "com.example.kept-app",
                applicationPath: "/Applications/KeptApp.app"
            )
        )

        // Primary remote: single-click, double-click, and per-app override bound to removedAppID, plus one bound to keptAppID.
        settings.setBaseBinding(
            ConfiguredButtonAction(action: .openCustomApplication, applicationProfileID: removedAppID),
            for: .home,
            trigger: .singleClick,
            profileID: primaryRemote
        )
        settings.setBaseBinding(
            ConfiguredButtonAction(action: .openCustomApplication, applicationProfileID: removedAppID),
            for: .menu,
            trigger: .doubleClick,
            profileID: primaryRemote
        )
        settings.setBaseBinding(
            ConfiguredButtonAction(action: .openCustomApplication, applicationProfileID: keptAppID),
            for: .tv,
            trigger: .singleClick,
            profileID: primaryRemote
        )
        settings.addApplicationButtonProfile(bundleID: "com.apple.Safari", name: "Safari")
        settings.setApplicationScopedAction(
            ConfiguredButtonAction(action: .openCustomApplication, applicationProfileID: removedAppID),
            bundleID: "com.apple.Safari",
            button: .back,
            trigger: .longPress
        )

        // Secondary (non-selected) remote: single-click and long-press bound to removedAppID.
        settings.setBaseBinding(
            ConfiguredButtonAction(action: .openCustomApplication, applicationProfileID: removedAppID),
            for: .home,
            trigger: .singleClick,
            profileID: secondaryRemote
        )
        settings.setBaseBinding(
            ConfiguredButtonAction(action: .openCustomApplication, applicationProfileID: removedAppID),
            for: .menu,
            trigger: .longPress,
            profileID: secondaryRemote
        )

        #expect(settings.removeCustomApplicationProfile(id: UUID()) == false)
        #expect(settings.removeCustomApplicationProfile(id: removedAppID) == true)

        // Entry removed from list while unrelated entry remains.
        #expect(settings.customApplicationProfiles.map(\.id) == [keptAppID])
        #expect(settings.customApplicationProfile(id: removedAppID) == nil)
        #expect(settings.customApplicationProfile(id: keptAppID)?.displayName == "KeptApp")

        // Dangling references cleared on primary remote.
        #expect(settings.configuredAction(for: .home, trigger: .singleClick).applicationProfileID == nil)
        #expect(settings.configuredAction(for: .menu, trigger: .doubleClick).applicationProfileID == nil)
        #expect(settings.configuredAction(for: .tv, trigger: .singleClick).applicationProfileID == keptAppID)
        #expect(
            settings.applicationButtonOverride(
                for: .back,
                trigger: .longPress,
                profileID: primaryRemote,
                applicationScope: .fixed("com.apple.Safari")
            )?.applicationProfileID == nil
        )

        // Dangling references cleared on non-selected remote.
        #expect(
            settings.configuredAction(
                for: .home,
                trigger: .singleClick,
                profileID: secondaryRemote,
                applicationScope: .disabled
            ).applicationProfileID == nil
        )
        #expect(
            settings.configuredAction(
                for: .menu,
                trigger: .longPress,
                profileID: secondaryRemote,
                applicationScope: .disabled
            ).applicationProfileID == nil
        )

        // Persisted cleanly across reload.
        let reloaded = AppSettings(defaults: defaults)
        #expect(reloaded.customApplicationProfiles.map(\.id) == [keptAppID])
        #expect(reloaded.configuredAction(for: .home, trigger: .singleClick).applicationProfileID == nil)
        #expect(reloaded.configuredAction(for: .tv, trigger: .singleClick).applicationProfileID == keptAppID)
    }

    @Test func removeCustomApplicationProfilePrunesNowRedundantApplicationOverrides() {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        settings.frontmostApplicationBundleIdentifier = { nil }

        let remoteID = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
        settings.selectRemoteProfile(remoteID)

        let removedAppID = settings.addCustomApplicationProfile(
            CustomApplicationProfile(
                displayName: "RemovedApp",
                bundleIdentifier: "com.example.removed-app",
                applicationPath: "/Applications/RemovedApp.app"
            )
        )

        // Base mapping is openCustomApplication (no target yet); Safari overrides with removedAppID.
        settings.setBaseBinding(
            ConfiguredButtonAction(action: .openCustomApplication, applicationProfileID: nil),
            for: .home,
            trigger: .singleClick,
            profileID: remoteID
        )
        settings.addApplicationButtonProfile(bundleID: "com.apple.Safari", name: "Safari")
        settings.setApplicationScopedAction(
            ConfiguredButtonAction(action: .openCustomApplication, applicationProfileID: removedAppID),
            bundleID: "com.apple.Safari",
            button: .home,
            trigger: .singleClick
        )
        #expect(
            settings.applicationButtonOverride(
                for: .home,
                trigger: .singleClick,
                profileID: remoteID,
                applicationScope: .fixed("com.apple.Safari")
            )?.applicationProfileID == removedAppID
        )

        #expect(settings.removeCustomApplicationProfile(id: removedAppID) == true)

        // After clearing removedAppID, Safari's override equals the inherited base action and must be pruned.
        #expect(
            settings.applicationButtonOverride(
                for: .home,
                trigger: .singleClick,
                profileID: remoteID,
                applicationScope: .fixed("com.apple.Safari")
            ) == nil
        )
    }

    @Test func isInstalledRequiresMatchingBundleIdentifierAtPathOrWorkspace() {
        let missing = CustomApplicationProfile(
            displayName: "GhostApp",
            bundleIdentifier: "com.example.definitely-not-installed-remote-buddy-test",
            applicationPath: "/Applications/DefinitelyNotInstalledRemoteBuddyTest.app"
        )
        #expect(missing.isInstalled == false)

        // An existing directory without a matching app bundle must not be treated as installed.
        let nonBundleDirectory = CustomApplicationProfile(
            displayName: "NotABundle",
            bundleIdentifier: "com.example.definitely-not-installed-remote-buddy-test",
            applicationPath: "/tmp"
        )
        #expect(nonBundleDirectory.isInstalled == false)
    }

    @Test func customApplicationProfileReferenceCountCountsOnlyActiveReferencesAcrossRemotes() {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        settings.frontmostApplicationBundleIdentifier = { nil }

        let primaryRemote = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
        let secondaryRemote = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        settings.selectRemoteProfile(primaryRemote)

        let appID = settings.addCustomApplicationProfile(
            CustomApplicationProfile(
                displayName: "TargetApp",
                bundleIdentifier: "com.example.target-app",
                applicationPath: "/Applications/TargetApp.app"
            )
        )
        #expect(settings.customApplicationProfileReferenceCount(id: appID) == 0)

        // 1: primary single-click
        settings.setBaseBinding(
            ConfiguredButtonAction(action: .openCustomApplication, applicationProfileID: appID),
            for: .home,
            trigger: .singleClick,
            profileID: primaryRemote
        )
        // 2: primary double-click
        settings.setBaseBinding(
            ConfiguredButtonAction(action: .openCustomApplication, applicationProfileID: appID),
            for: .menu,
            trigger: .doubleClick,
            profileID: primaryRemote
        )
        // 3: primary per-app override
        settings.addApplicationButtonProfile(bundleID: "com.apple.Safari", name: "Safari")
        settings.setApplicationScopedAction(
            ConfiguredButtonAction(action: .openCustomApplication, applicationProfileID: appID),
            bundleID: "com.apple.Safari",
            button: .back,
            trigger: .longPress
        )
        // 4: secondary remote single-click
        settings.setBaseBinding(
            ConfiguredButtonAction(action: .openCustomApplication, applicationProfileID: appID),
            for: .tv,
            trigger: .singleClick,
            profileID: secondaryRemote
        )
        // Stale applicationProfileID on a button whose action changed away from .openCustomApplication must NOT be counted.
        settings.setAction(.returnKey, for: .playPause)
        settings.buttonApplicationProfileIDs[.playPause] = appID

        #expect(settings.customApplicationProfileReferenceCount(id: appID) == 4)

        #expect(settings.removeCustomApplicationProfile(id: appID) == true)
        #expect(settings.customApplicationProfileReferenceCount(id: appID) == 0)
    }
}
