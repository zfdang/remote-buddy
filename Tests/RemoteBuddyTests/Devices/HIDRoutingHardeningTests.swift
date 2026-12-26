import Foundation
import Testing
@testable import RemoteBuddy

@Suite("HID routing and input hardening")
@MainActor
struct HIDRoutingHardeningTests {
    @Test func customShortcutSequenceNeverRepeatsAndClearsAppLongPressRepeat() {
        #expect(!HIDRemoteMonitor.shouldRepeat(
            action: .customShortcutSequence,
            frontmostBundleIdentifier: "com.apple.Safari",
            enabled: true
        ))

        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let bundleID = "com.example.App"
        settings.addApplicationButtonProfile(bundleID: bundleID, name: "Example")
        settings.setApplicationScopedAction(
            ConfiguredButtonAction(action: .repeatSingleClick, shortcut: nil),
            bundleID: bundleID,
            button: .ok,
            trigger: .longPress
        )
        let sequence = ConfiguredButtonAction(
            action: .customShortcutSequence,
            shortcut: CustomKeyboardShortcut(keyCode: 8, modifierFlags: [.command], keyLabel: "C"),
            secondaryShortcut: CustomKeyboardShortcut(keyCode: 9, modifierFlags: [.command], keyLabel: "V"),
            secondaryShortcutDelayMs: 120
        )
        settings.setApplicationScopedAction(
            sequence,
            bundleID: bundleID,
            button: .ok,
            trigger: .singleClick
        )
        #expect(
            settings.applicationButtonOverride(
                for: .ok,
                trigger: .longPress,
                profileID: settings.selectedRemoteProfileID,
                applicationScope: .fixed(bundleID)
            ) == nil
        )
    }

    @Test func directPassthroughFocusChangeSuppressesDuplicateReportUntilRelease() {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        var frontmost = "com.apple.Safari"
        settings.frontmostApplicationBundleIdentifier = { frontmost }
        let profileID = settings.registerHIDRemote(fingerprint: "fp-passthrough", model: .unknown)!
        settings.selectRemoteProfile(profileID)
        settings.setAction(.directPassthrough, for: .up, trigger: .singleClick)
        let scheduler = ControlledTestScheduler()
        var postedEvents: [(UInt16, Bool, Bool)] = []
        let monitor = HIDRemoteMonitor(
            settings: settings,
            enabledFamilies: .allSupported,
            profileID: profileID,
            targetFingerprint: "fp-passthrough",
            scheduler: scheduler,
            runtimePermissions: { true },
            nativeSuppressionAvailable: { true },
            frontmostBundleIdentifier: { frontmost },
            directPassthroughKeyStatePoster: { code, isDown, _, isRepeat in
                postedEvents.append((code, isDown, isRepeat))
                return true
            },
            directPassthroughRepeatTiming: {
                DirectPassthroughRepeatTiming(initialDelayMilliseconds: 200, repeatIntervalMilliseconds: 50)
            }
        )
        monitor.connectSimulatedDevice(fingerprint: "fp-passthrough", profileID: profileID, isSeized: true)
        monitor.process(usages: [RemoteButton.up.hidUsage])
        #expect(postedEvents.count == 1)
        #expect(postedEvents.first?.1 == true)

        // Focus moves to Remote Buddy, where direct passthrough is disallowed.
        frontmost = PresetApplication.remoteBuddy.bundleIdentifier
        scheduler.advance(to: 210)
        #expect(postedEvents.last?.1 == false)
        #expect(monitor.suppressedUntilReleasedUsages.contains(RemoteButton.up.hidUsage))

        // Duplicate held report before physical release must not retrigger passthrough.
        let countAfterSyntheticRelease = postedEvents.count
        monitor.process(usages: [RemoteButton.up.hidUsage])
        #expect(postedEvents.count == countAfterSyntheticRelease)
    }

    @Test func vendorGATTReleaseRoutesToMonitorThatHandledPress() {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        settings.onboardingCompletedVersion = AppSettings.currentOnboardingVersion
        let bleID = UUID()
        let profileID = settings.registerBluetoothRemote(identifier: bleID, model: .chromecastVoiceRemote)
        let model = BridgeAppModel(
            settings: settings,
            initialAudioDevices: [],
            permissionSnapshotProvider: {
                HIDPermissionSnapshot(
                    inputMonitoringGranted: true,
                    accessibilityGranted: true,
                    postEventAccessGranted: true
                )
            }
        )
        let bridge = BluetoothRemoteBridge(
            settings: settings,
            delegate: model,
            targetIdentifier: bleID,
            enabledFamilies: .allSupported
        )
        defer { bridge.stop() }
        model.connections.bridges[bleID] = bridge

        // Press arrives when only vendorGATTMonitors exists.
        model.bluetoothBridge(bridge, didReceiveVendorButtonEvent: .input, isDown: true)
        let vendorMonitor = model.vendorGATTMonitors[profileID]
        #expect(vendorMonitor != nil)
        #expect(vendorMonitor?.gattActiveUsages.contains(RemoteButton.input.hidUsage) == true)

        // Mid-press, a bound HID monitor appears for the same profile.
        settings.bindHIDFingerprint("fp-mid-press", to: profileID)
        let boundMonitor = model.makeHIDMonitor(
            profileID: profileID,
            targetFingerprint: "fp-mid-press",
            runtimePermissions: { true }
        )
        model.hidMonitors["fp-mid-press"] = boundMonitor

        // Duplicate Down while still held must stay routed to the original monitor rather than
        // overwriting ownership and stranding the original monitor's repeat timer.
        model.bluetoothBridge(bridge, didReceiveVendorButtonEvent: .input, isDown: true)
        #expect(boundMonitor.gattActiveUsages.isEmpty)
        #expect(vendorMonitor?.gattActiveUsages.contains(RemoteButton.input.hidUsage) == true)

        // Release must route back to the original vendor monitor so it does not stay stuck.
        model.bluetoothBridge(bridge, didReceiveVendorButtonEvent: .input, isDown: false)
        #expect(vendorMonitor?.gattActiveUsages.contains(RemoteButton.input.hidUsage) == false)
    }

    @Test func cancelPendingCommonPhraseButtonActionsCancelsBTLEAndVendorMonitors() {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let profileA = UUID()
        let profileB = UUID()
        let model = BridgeAppModel(settings: settings, initialAudioDevices: [])
        let btleMonitor = model.makeHIDMonitor(profileID: profileA, targetFingerprint: nil, runtimePermissions: { true })
        let vendorMonitor = model.makeHIDMonitor(profileID: profileB, targetFingerprint: nil, runtimePermissions: { true })
        btleMonitor.activeUsages.insert(RemoteButton.ok.hidUsage)
        vendorMonitor.gattActiveUsages.insert(RemoteButton.input.hidUsage)
        vendorMonitor.activeUsages.insert(RemoteButton.input.hidUsage)
        model.btleLogMonitors[profileA] = btleMonitor
        model.vendorGATTMonitors[profileB] = vendorMonitor

        model.cancelPendingCommonPhraseButtonActions()
        #expect(btleMonitor.activeUsages.isEmpty)
        #expect(vendorMonitor.activeUsages.isEmpty)
        #expect(vendorMonitor.gattActiveUsages.isEmpty)
    }

    @Test func unrelatedMonitorTransientResetDoesNotCancelOtherMonitorsShortcutSequence() {
        final class OutcomeBox: @unchecked Sendable {
            var values: [KeyboardInjector.ShortcutSequenceOutcome] = []
        }
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let monitorA = HIDRemoteMonitor(settings: settings, enabledFamilies: .allSupported, runtimePermissions: { true })
        let monitorB = HIDRemoteMonitor(settings: settings, enabledFamilies: .allSupported, runtimePermissions: { true })

        var pendingStep2: (@Sendable () -> Void)?
        let outcomes = OutcomeBox()
        let started = KeyboardInjector.send(
            .customShortcutSequence,
            shortcut: CustomKeyboardShortcut(keyCode: 8, modifierFlags: [], keyLabel: "C"),
            secondaryShortcut: CustomKeyboardShortcut(keyCode: 9, modifierFlags: [], keyLabel: "V"),
            secondaryShortcutDelayMs: 120,
            accessibilityTrusted: { true },
            secureInputEnabled: { false },
            keyPoster: { _, _ in },
            sequenceCompletion: { outcomes.values.append($0) },
            sequenceDelayScheduler: { _, work in pendingStep2 = work },
            sequenceOwnerID: monitorA.switcherOwnerToken
        )
        #expect(started)

        // Monitor B resetting transient state must not cancel Monitor A's sequence.
        monitorB.clearTransientInputState(emitEmptyActiveButtons: false)
        pendingStep2?()
        #expect(outcomes.values == [.succeeded])

        // Monitor A resetting transient state MUST cancel its own sequence.
        outcomes.values.removeAll()
        pendingStep2 = nil
        let startedAgain = KeyboardInjector.send(
            .customShortcutSequence,
            shortcut: CustomKeyboardShortcut(keyCode: 8, modifierFlags: [], keyLabel: "C"),
            secondaryShortcut: CustomKeyboardShortcut(keyCode: 9, modifierFlags: [], keyLabel: "V"),
            secondaryShortcutDelayMs: 120,
            accessibilityTrusted: { true },
            secureInputEnabled: { false },
            keyPoster: { _, _ in },
            sequenceCompletion: { outcomes.values.append($0) },
            sequenceDelayScheduler: { _, work in pendingStep2 = work },
            sequenceOwnerID: monitorA.switcherOwnerToken
        )
        #expect(startedAgain)
        monitorA.clearTransientInputState(emitEmptyActiveButtons: false)
        pendingStep2?()
        #expect(outcomes.values == [.superseded])
    }

    @Test func makeHIDMonitorRuntimePermissionsRespectsLiveAccessibilityRevocation() {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        var uncachedTrusted = true
        let model = BridgeAppModel(
            settings: settings,
            initialAudioDevices: [],
            accessibilityTrustedUncachedProvider: { uncachedTrusted },
            permissionSnapshotProvider: {
                HIDPermissionSnapshot(
                    inputMonitoringGranted: true,
                    accessibilityGranted: true,
                    postEventAccessGranted: true
                )
            }
        )
        let monitor = model.makeHIDMonitor(profileID: nil, targetFingerprint: nil)
        #expect(monitor.runtimePermissionsAreValid())

        uncachedTrusted = false
        model.accessibilityRevokedByLiveProbe = true
        #expect(!monitor.runtimePermissionsAreValid())
    }
}
