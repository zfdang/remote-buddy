import CoreBluetooth
import Foundation
import Testing
@testable import RemoteBuddy

extension BluetoothLifecycleTests {
    @MainActor
    final class NoopBridgeDelegate: BluetoothRemoteBridgeDelegate {
        func bluetoothBridge(_ bridge: BluetoothRemoteBridge, didChange state: BluetoothBridgeState) {}
        func bluetoothBridgeDidStartVoice(_ bridge: BluetoothRemoteBridge) {}
        func bluetoothBridgeDidStopVoice(_ bridge: BluetoothRemoteBridge, stop: BluetoothVoiceStop) {}
        func bluetoothBridge(_ bridge: BluetoothRemoteBridge, didDecode samples: [Int16]) {}
        func bluetoothBridge(_ bridge: BluetoothRemoteBridge, didUpdateBatteryLevel level: Int?) {}
        func bluetoothBridge(_ bridge: BluetoothRemoteBridge, didIdentifyRemoteModel model: RemoteModel) {}
        func bluetoothBridge(_ bridge: BluetoothRemoteBridge, didUpdatePowerState state: RemotePowerState?) {}
        func bluetoothBridgeDeviceNameDidChange(_ bridge: BluetoothRemoteBridge) {}
    }

    @Test @MainActor func unacknowledgedWriteQueueCanSendReturnsFalseWithoutTransmitCharacteristic() throws {
        let defaults = EphemeralUserDefaults()
        let bridge = BluetoothRemoteBridge(
            settings: AppSettings(defaults: defaults),
            delegate: NoopBridgeDelegate()
        )
        defer { bridge.stop() }
        bridge.simulateReadyStateForTesting()

        #expect(bridge.enqueueUnacknowledgedWriteForTesting(Data([0x0D, 0x01])))
        #expect(bridge.hasPendingWriteWorkForTesting)
    }

    @Test @MainActor func bridgeIsolatesCachedFailureBudgetAndResetsOnPowerOnRecovery() throws {
        let defaults = EphemeralUserDefaults()
        let bridge = BluetoothRemoteBridge(
            settings: AppSettings(defaults: defaults),
            delegate: NoopBridgeDelegate(),
            targetIdentifier: UUID(),
            scheduleReconnect: { _, _ in }
        )
        defer { bridge.stop() }

        // A non-cached failure bypasses one discovery pass without incrementing cachedTargetFailureCount.
        bridge.simulateDiscoveryFailureReconnectForTesting(
            bypassCachedTarget: true,
            currentAttemptUsesCachedTarget: false
        )
        #expect(bridge.reconnectFailureCountForTesting == 1)
        #expect(bridge.cachedTargetFailureCountForTesting == 0)
        #expect(!bridge.allowsCachedTargetRetrievalForTesting)
        #expect(!bridge.advanceCachedTargetRetrievalPermissionForTesting())
        #expect(bridge.allowsCachedTargetRetrievalForTesting)

        // Three genuine cached-target failures pause blind cached retrieval on the bridge.
        for expectedCachedFailures in 1 ... BluetoothReconnectPolicy.maximumCachedTargetFailures {
            bridge.simulateDiscoveryFailureReconnectForTesting(
                bypassCachedTarget: true,
                currentAttemptUsesCachedTarget: true
            )
            #expect(bridge.cachedTargetFailureCountForTesting == expectedCachedFailures)
        }
        #expect(!bridge.allowsCachedTargetRetrievalForTesting)
        #expect(!bridge.advanceCachedTargetRetrievalPermissionForTesting())
        #expect(!bridge.allowsCachedTargetRetrievalForTesting)

        // Real Bluetooth power-on recovery resets both failure counters and resumes cached retrieval.
        bridge.simulatePowerOnRecoveryTransitionForTesting()
        #expect(bridge.reconnectFailureCountForTesting == 0)
        #expect(bridge.cachedTargetFailureCountForTesting == 0)
        #expect(bridge.allowsCachedTargetRetrievalForTesting)
    }

    @Test @MainActor func t1VerificationFailureSchedulesRetryAndSuccessfulApplyResetsCounter() throws {
        let defaults = EphemeralUserDefaults()

        let settings = AppSettings(defaults: defaults)
        let t1ID = settings.registerBluetoothRemote(identifier: UUID(), model: .t1Remote)
        settings.selectRemoteProfile(t1ID)

        var shouldFailVerification = true
        var appliedMappings: [HIDUsageMapping] = []
        let mapper = RemoteHIDKeyMapper(
            serviceProvider: {
                [
                    RemoteHIDMappingService(
                        registryID: 101,
                        locationID: 202,
                        hasVirtualNamePrefix: false,
                        family: .t1Remote,
                        readMappings: { shouldFailVerification ? [] : appliedMappings },
                        setMappings: {
                            appliedMappings = $0
                            return true
                        }
                    ),
                ]
            },
            recoveryDefaults: defaults,
            bootID: "t1-verification-recovery"
        )
        var tapEnabled = false
        let suppressor = KeyboardEventSuppressor(
            tapOperations: .init(
                start: { tapEnabled = true; return true },
                stop: { tapEnabled = false },
                isEnabled: { tapEnabled }
            )
        )
        let model = BridgeAppModel(
            settings: settings,
            initialAudioDevices: [],
            voiceFunctionMapper: mapper,
            hidEventSuppressor: suppressor,
            permissionSnapshotProvider: {
                HIDPermissionSnapshot(inputMonitoringGranted: true, accessibilityGranted: true)
            }
        )
        model.preferredInputSourceMonitor = PreferredInputSourceMonitor(
            voiceTool: { .unselected },
            installMonitor: { _ in NSObject() },
            removeMonitor: { _ in }
        )
        model.started = true
        defer {
            model.stopHIDMonitors()
            model.preferredInputSourceMonitor.stop()
            model.cancelHIDMappingRecovery(reason: "test_cleanup")
            model.started = false
        }

        // First apply fails readback verification on the T1 service -> must schedule verification retry.
        model.applyHIDSettings()
        #expect(mapper.lastApplyFailedVerification)
        #expect(mapper.hasMatchingServices)
        #expect(model.hidVerificationRecoveryAttempt == 1)
        #expect(model.hidMappingRecoveryWorkItem != nil)

        // Next apply succeeds -> must cancel recovery work item and reset verification attempt counter.
        shouldFailVerification = false
        model.applyHIDSettings()
        #expect(!mapper.lastApplyFailedVerification)
        #expect(model.hidVerificationRecoveryAttempt == 0)
        #expect(model.hidMappingRecoveryWorkItem == nil)
    }

    @Test func failedRollbackPreservesRecoveryJournalAndRestoresAfterRestart() throws {
        let defaults = EphemeralUserDefaults()

        let originalUserMapping = HIDUsageMapping(
            source: RemoteHIDKeyMappingPolicy.remoteVoiceKey.source,
            destination: 0x0000_0007_0000_0040
        )
        var backingMappings: [HIDUsageMapping] = [originalUserMapping]
        var writeAttempt = 0
        let mapper = RemoteHIDKeyMapper(
            serviceProvider: {
                [
                    RemoteHIDMappingService(
                        registryID: 55,
                        locationID: 77,
                        hasVirtualNamePrefix: false,
                        family: .xiaomi,
                        readMappings: { backingMappings },
                        setMappings: { desired in
                            writeAttempt += 1
                            if writeAttempt == 1 {
                                // Partial write accepted, but readback omits power suppression.
                                backingMappings = [RemoteHIDKeyMappingPolicy.neutralRemoteVoiceKey]
                                return true
                            }
                            // Snapshot rollback write fails: backingMappings stays overwritten.
                            return false
                        }
                    ),
                ]
            },
            recoveryDefaults: defaults,
            bootID: "rollback-failure-journal"
        )

        #expect(!mapper.apply(suppressPowerKey: true, neutralizeVoiceKey: true))
        #expect(mapper.lastApplyFailedVerification)
        #expect(writeAttempt == 2)
        #expect(backingMappings == [RemoteHIDKeyMappingPolicy.neutralRemoteVoiceKey])

        // Simulate app restart with a fresh mapper reading the same journal: restore() must recover original mapping.
        let restartedMapper = RemoteHIDKeyMapper(
            serviceProvider: {
                [
                    RemoteHIDMappingService(
                        registryID: 55,
                        locationID: 77,
                        hasVirtualNamePrefix: false,
                        family: .xiaomi,
                        readMappings: { backingMappings },
                        setMappings: { restored in
                            backingMappings = restored
                            return true
                        }
                    ),
                ]
            },
            recoveryDefaults: defaults,
            bootID: "rollback-failure-journal"
        )

        restartedMapper.restore()
        #expect(backingMappings == [originalUserMapping])
    }

    @Test func readbackRejectsLingeringRemovedManagedMappingsWhenExpectedVoiceMappingExists() throws {
        let defaults = EphemeralUserDefaults()

        let staleMappings = [
            RemoteHIDKeyMappingPolicy.remoteVoiceKey,
            RemoteHIDKeyMappingPolicy.suppressedRemotePowerKey,
        ]
        var appliedResult = staleMappings
        let mapper = RemoteHIDKeyMapper(
            serviceProvider: {
                [
                    RemoteHIDMappingService(
                        registryID: 88,
                        locationID: 99,
                        hasVirtualNamePrefix: false,
                        family: .xiaomi,
                        readMappings: { appliedResult },
                        setMappings: { _ in
                            // System acknowledges write while leaving stale Power -> F20 intact.
                            appliedResult = staleMappings
                            return true
                        }
                    ),
                ]
            },
            recoveryDefaults: defaults,
            bootID: "lingering-power-mapping"
        )

        #expect(!mapper.apply(suppressPowerKey: false, neutralizeVoiceKey: false))
        #expect(mapper.lastApplyFailedVerification)
        #expect(!mapper.isPowerKeySuppressed)

        // T1 managed-source readback check also rejects lingering suppressedT1PowerKey when suppression is off.
        let t1Desired = RemoteHIDKeyMappingPolicy.applyingT1(
            to: [],
            neutralizeVoiceKeys: true,
            powerMapping: nil
        )
        let t1StaleReadback = t1Desired + [RemoteHIDKeyMappingPolicy.suppressedT1PowerKey]
        #expect(!RemoteHIDKeyMappingPolicy.readbackMatchesManagedSources(
            desired: t1Desired,
            readback: t1StaleReadback,
            family: .t1Remote
        ))

        // Preserved user mappings missing from readback must also fail verification.
        let existingUserMapping = HIDUsageMapping(
            source: 0x0000_0007_0000_0039,
            destination: 0x0000_0007_0000_00E0
        )
        var droppedUserResult: [HIDUsageMapping] = [existingUserMapping]
        let userMappingMapper = RemoteHIDKeyMapper(
            serviceProvider: {
                [
                    RemoteHIDMappingService(
                        registryID: 89,
                        locationID: 100,
                        hasVirtualNamePrefix: false,
                        family: .xiaomi,
                        readMappings: { droppedUserResult },
                        setMappings: { _ in
                            // System returns success while silently dropping existing user custom mapping.
                            droppedUserResult = [RemoteHIDKeyMappingPolicy.remoteVoiceKey]
                            return true
                        }
                    ),
                ]
            },
            recoveryDefaults: defaults,
            bootID: "dropped-user-mapping"
        )
        #expect(!userMappingMapper.apply(suppressPowerKey: false, neutralizeVoiceKey: false))
        #expect(userMappingMapper.lastApplyFailedVerification)
    }

    @Test func rollbackReturningTrueWithoutRestoringPreservesJournalForRestart() throws {
        let defaults = EphemeralUserDefaults()

        let originalUserMapping = HIDUsageMapping(
            source: RemoteHIDKeyMappingPolicy.remoteVoiceKey.source,
            destination: 0x0000_0007_0000_0040
        )
        var backingMappings: [HIDUsageMapping] = [originalUserMapping]
        var writeAttempt = 0
        let mapper = RemoteHIDKeyMapper(
            serviceProvider: {
                [
                    RemoteHIDMappingService(
                        registryID: 56,
                        locationID: 78,
                        hasVirtualNamePrefix: false,
                        family: .xiaomi,
                        readMappings: { backingMappings },
                        setMappings: { _ in
                            writeAttempt += 1
                            if writeAttempt == 1 {
                                // Partial write leaves neutral voice key without power suppression.
                                backingMappings = [RemoteHIDKeyMappingPolicy.neutralRemoteVoiceKey]
                                return true
                            }
                            // Rollback lies and returns true without actually restoring backingMappings.
                            return true
                        }
                    ),
                ]
            },
            recoveryDefaults: defaults,
            bootID: "rollback-true-unrestored"
        )

        #expect(!mapper.apply(suppressPowerKey: true, neutralizeVoiceKey: true))
        #expect(mapper.lastApplyFailedVerification)
        #expect(writeAttempt == 2)
        #expect(backingMappings == [RemoteHIDKeyMappingPolicy.neutralRemoteVoiceKey])

        // Restarting with a fresh mapper must still find the journal and restore the user's original mapping.
        let restartedMapper = RemoteHIDKeyMapper(
            serviceProvider: {
                [
                    RemoteHIDMappingService(
                        registryID: 56,
                        locationID: 78,
                        hasVirtualNamePrefix: false,
                        family: .xiaomi,
                        readMappings: { backingMappings },
                        setMappings: { restored in
                            backingMappings = restored
                            return true
                        }
                    ),
                ]
            },
            recoveryDefaults: defaults,
            bootID: "rollback-true-unrestored"
        )

        restartedMapper.restore()
        #expect(backingMappings == [originalUserMapping])
    }

    @Test func restoreReturningTrueWithoutRestoringRetainsJournalUntilReadbackMatches() throws {
        let defaults = EphemeralUserDefaults()

        let originalUserMapping = HIDUsageMapping(
            source: RemoteHIDKeyMappingPolicy.remoteVoiceKey.source,
            destination: 0x0000_0007_0000_0040
        )
        var backingMappings: [HIDUsageMapping] = [originalUserMapping]
        let mapper = RemoteHIDKeyMapper(
            serviceProvider: {
                [
                    RemoteHIDMappingService(
                        registryID: 57,
                        locationID: 79,
                        hasVirtualNamePrefix: false,
                        family: .xiaomi,
                        readMappings: { backingMappings },
                        setMappings: { updated in
                            backingMappings = updated
                            return true
                        }
                    ),
                ]
            },
            recoveryDefaults: defaults,
            bootID: "restore-true-unrestored"
        )
        #expect(mapper.apply(suppressPowerKey: false, neutralizeVoiceKey: true))
        #expect(backingMappings == [RemoteHIDKeyMappingPolicy.neutralRemoteVoiceKey])

        // First restart: restore write returns true without actually restoring hardware state -> journal kept.
        let lyingRestoreMapper = RemoteHIDKeyMapper(
            serviceProvider: {
                [
                    RemoteHIDMappingService(
                        registryID: 57,
                        locationID: 79,
                        hasVirtualNamePrefix: false,
                        family: .xiaomi,
                        readMappings: { backingMappings },
                        setMappings: { _ in true }
                    ),
                ]
            },
            recoveryDefaults: defaults,
            bootID: "restore-true-unrestored"
        )
        lyingRestoreMapper.restore()
        #expect(backingMappings == [RemoteHIDKeyMappingPolicy.neutralRemoteVoiceKey])

        // Second restart: journal is still intact, and a functioning write restores original mapping.
        let workingRestoreMapper = RemoteHIDKeyMapper(
            serviceProvider: {
                [
                    RemoteHIDMappingService(
                        registryID: 57,
                        locationID: 79,
                        hasVirtualNamePrefix: false,
                        family: .xiaomi,
                        readMappings: { backingMappings },
                        setMappings: { restored in
                            backingMappings = restored
                            return true
                        }
                    ),
                ]
            },
            recoveryDefaults: defaults,
            bootID: "restore-true-unrestored"
        )
        workingRestoreMapper.restore()
        #expect(backingMappings == [originalUserMapping])
    }

    @Test func nonCompleteMappingRollbackVerifiesReadbackAndRetainsJournalWhenUnrestored() throws {
        let defaults = EphemeralUserDefaults()

        let originalUserMapping = HIDUsageMapping(
            source: RemoteHIDKeyMappingPolicy.remoteVoiceKey.source,
            destination: 0x0000_0007_0000_0040
        )
        var backingMappings: [HIDUsageMapping] = [originalUserMapping]
        var writeAttempt = 0
        let mapper = RemoteHIDKeyMapper(
            serviceProvider: {
                [
                    RemoteHIDMappingService(
                        registryID: 58,
                        locationID: 80,
                        hasVirtualNamePrefix: false,
                        family: .xiaomi,
                        readMappings: { backingMappings },
                        setMappings: { _ in
                            writeAttempt += 1
                            if writeAttempt == 1 {
                                // Write leaves stale power suppression -> readback fails even with neutralizeVoiceKey=false.
                                backingMappings = [
                                    RemoteHIDKeyMappingPolicy.remoteVoiceKey,
                                    RemoteHIDKeyMappingPolicy.suppressedRemotePowerKey,
                                ]
                                return true
                            }
                            // Single-service rollback lies and returns true without restoring originalUserMapping.
                            return true
                        }
                    ),
                ]
            },
            recoveryDefaults: defaults,
            bootID: "non-complete-rollback"
        )

        #expect(!mapper.apply(suppressPowerKey: false, neutralizeVoiceKey: false))
        #expect(mapper.lastApplyFailedVerification)
        #expect(writeAttempt == 2)

        // Fresh mapper must still find the preserved journal entry and restore originalUserMapping.
        let restartedMapper = RemoteHIDKeyMapper(
            serviceProvider: {
                [
                    RemoteHIDMappingService(
                        registryID: 58,
                        locationID: 80,
                        hasVirtualNamePrefix: false,
                        family: .xiaomi,
                        readMappings: { backingMappings },
                        setMappings: { restored in
                            backingMappings = restored
                            return true
                        }
                    ),
                ]
            },
            recoveryDefaults: defaults,
            bootID: "non-complete-rollback"
        )
        restartedMapper.restore()
        #expect(backingMappings == [originalUserMapping])
    }

    @Test func restoreExpiresJournalAfterMaximumOnlineFailuresWhilePreservingOfflineEntries() throws {
        let defaults = EphemeralUserDefaults()

        let originalOnlineMapping = HIDUsageMapping(
            source: RemoteHIDKeyMappingPolicy.remoteVoiceKey.source,
            destination: 0x0000_0007_0000_0041
        )
        let originalOfflineMapping = HIDUsageMapping(
            source: RemoteHIDKeyMappingPolicy.remoteVoiceKey.source,
            destination: 0x0000_0007_0000_0042
        )
        var onlineMappings: [HIDUsageMapping] = [originalOnlineMapping]
        var offlineMappings: [HIDUsageMapping] = [originalOfflineMapping]
        var offlineServicePresent = true

        let mapper = RemoteHIDKeyMapper(
            serviceProvider: {
                var list = [
                    RemoteHIDMappingService(
                        registryID: 61,
                        locationID: 91,
                        hasVirtualNamePrefix: false,
                        family: .xiaomi,
                        readMappings: { onlineMappings },
                        setMappings: { onlineMappings = $0; return true }
                    ),
                ]
                if offlineServicePresent {
                    list.append(
                        RemoteHIDMappingService(
                            registryID: 62,
                            locationID: 92,
                            hasVirtualNamePrefix: false,
                            family: .xiaomi,
                            readMappings: { offlineMappings },
                            setMappings: { offlineMappings = $0; return true }
                        )
                    )
                }
                return list
            },
            recoveryDefaults: defaults,
            bootID: "restore-max-attempts"
        )
        #expect(mapper.apply(suppressPowerKey: false, neutralizeVoiceKey: true))
        #expect(onlineMappings == [RemoteHIDKeyMappingPolicy.neutralRemoteVoiceKey])
        #expect(offlineMappings == [RemoteHIDKeyMappingPolicy.neutralRemoteVoiceKey])

        // Device 62 goes offline while Device 61 fails readback on `maximumRestoreFailureAttempts` online restores.
        offlineServicePresent = false
        for _ in 0 ..< RemoteHIDKeyMapper.maximumRestoreFailureAttempts {
            let failingMapper = RemoteHIDKeyMapper(
                serviceProvider: {
                    [
                        RemoteHIDMappingService(
                            registryID: 61,
                            locationID: 91,
                            hasVirtualNamePrefix: false,
                            family: .xiaomi,
                            readMappings: { onlineMappings },
                            setMappings: { _ in true }
                        ),
                    ]
                },
                recoveryDefaults: defaults,
                bootID: "restore-max-attempts"
            )
            failingMapper.restore()
        }

        // Device 61's journal entry is now exhausted & cleared, whereas Device 62 (offline) still restores once reconnected.
        var onlineSetCalls = 0
        var offlineSetCalls = 0
        let finalMapper = RemoteHIDKeyMapper(
            serviceProvider: {
                [
                    RemoteHIDMappingService(
                        registryID: 61,
                        locationID: 91,
                        hasVirtualNamePrefix: false,
                        family: .xiaomi,
                        readMappings: { onlineMappings },
                        setMappings: { onlineSetCalls += 1; onlineMappings = $0; return true }
                    ),
                    RemoteHIDMappingService(
                        registryID: 62,
                        locationID: 92,
                        hasVirtualNamePrefix: false,
                        family: .xiaomi,
                        readMappings: { offlineMappings },
                        setMappings: { offlineSetCalls += 1; offlineMappings = $0; return true }
                    ),
                ]
            },
            recoveryDefaults: defaults,
            bootID: "restore-max-attempts"
        )
        finalMapper.restore()
        #expect(onlineSetCalls == 0)
        #expect(offlineSetCalls == 1)
        #expect(offlineMappings == [originalOfflineMapping])
    }

    @MainActor
    private func withMultiRemoteMappingRecoveryModel(
        serviceProvider: @escaping RemoteHIDKeyMapper.ServiceProvider,
        body: (
            _ model: BridgeAppModel,
            _ settings: AppSettings,
            _ scheduled: () -> [(delay: TimeInterval, work: DispatchWorkItem)],
            _ runNextScheduled: () -> Void
        ) throws -> Void
    ) throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let mapper = RemoteHIDKeyMapper(
            serviceProvider: serviceProvider,
            recoveryDefaults: defaults,
            bootID: "multi-remote-mapping-recovery"
        )
        var tapEnabled = false
        let suppressor = KeyboardEventSuppressor(
            permissionsGranted: { true },
            tapOperations: .init(
                start: { tapEnabled = true; return true },
                stop: { tapEnabled = false },
                isEnabled: { tapEnabled }
            )
        )
        let model = BridgeAppModel(
            settings: settings,
            initialAudioDevices: [],
            voiceFunctionMapper: mapper,
            hidEventSuppressor: suppressor,
            permissionSnapshotProvider: {
                HIDPermissionSnapshot(inputMonitoringGranted: true, accessibilityGranted: true)
            }
        )
        model.preferredInputSourceMonitor = PreferredInputSourceMonitor(
            voiceTool: { [weak settings] in settings?.onboardingVoiceTool ?? .unselected },
            installMonitor: { _ in NSObject() },
            removeMonitor: { _ in }
        )
        var scheduledItems: [(delay: TimeInterval, work: DispatchWorkItem)] = []
        model.scheduleHIDMappingRecovery = { delay, work in
            scheduledItems.append((delay, work))
        }
        model.started = true
        defer {
            model.stopHIDMonitors()
            model.preferredInputSourceMonitor.stop()
            model.cancelHIDMappingRecovery(reason: "test_cleanup")
            model.connections.stopAll()
            model.started = false
        }
        try body(
            model,
            settings,
            { scheduledItems },
            {
                let item = scheduledItems.removeFirst()
                item.work.perform()
            }
        )
    }

    @Test @MainActor func g10sReadyWhileGoogleRemoteSelectedRecoversDelayedHIDService() throws {
        var services: [RemoteHIDMappingService] = []
        var t1Mappings: [HIDUsageMapping] = []
        try withMultiRemoteMappingRecoveryModel(
            serviceProvider: { services }
        ) { model, settings, scheduled, runNextScheduled in
            let googleID = UUID()
            let g10sID = UUID()
            let googleProfileID = settings.registerBluetoothRemote(
                identifier: googleID,
                model: .chromecastVoiceRemote
            )
            _ = settings.registerBluetoothRemote(identifier: g10sID, model: .g10sProBT)
            settings.selectRemoteProfile(googleProfileID)

            let googleBridge = BluetoothRemoteBridge(
                settings: settings,
                delegate: model,
                targetIdentifier: googleID
            )
            googleBridge.identifiedModel = .chromecastVoiceRemote
            model.connections.bridges[googleID] = googleBridge
            googleBridge.simulateReadyStateForTesting(deviceName: "Chromecast Remote")
            model.connections.states[ObjectIdentifier(googleBridge)] = googleBridge.state

            let g10sBridge = BluetoothRemoteBridge(
                settings: settings,
                delegate: model,
                targetIdentifier: g10sID
            )
            g10sBridge.identifiedModel = .g10sProBT
            model.connections.bridges[g10sID] = g10sBridge
            g10sBridge.simulateReadyStateForTesting(deviceName: "G10_REMOTE")
            model.bluetoothBridge(g10sBridge, didChange: .ready("G10_REMOTE"))

            #expect(model.readyNativeHIDMappingFamilies == [.t1Remote])
            #expect(model.hidMappingRecoveryWorkItem != nil)
            #expect(model.hidMappingRecoveryAttempt == 1)
            #expect(scheduled().count == 1)
            #expect(scheduled().first?.delay == 0.5)

            // Retry 1 fires while G10S HID service is still absent -> advances backoff to 1.0 s.
            runNextScheduled()
            #expect(model.hidMappingRecoveryWorkItem != nil)
            #expect(model.hidMappingRecoveryAttempt == 2)
            #expect(scheduled().count == 1)
            #expect(scheduled().first?.delay == 1.0)

            // Retry 2 sees the delayed G10S HID service -> neutralizes 0x0221/0xAA and completes recovery.
            services = [
                RemoteHIDMappingService(
                    registryID: 0x100199B9B,
                    locationID: 7,
                    hasVirtualNamePrefix: false,
                    family: .t1Remote,
                    readMappings: { t1Mappings },
                    setMappings: { t1Mappings = $0; return true }
                ),
            ]
            runNextScheduled()

            #expect(t1Mappings.contains(RemoteHIDKeyMappingPolicy.neutralT1VoiceSearchKey))
            #expect(t1Mappings.contains(RemoteHIDKeyMappingPolicy.neutralT1VoiceHoldKey))
            #expect(model.voiceFunctionMapper.matchedFamilies == [.t1Remote])
            #expect(model.hidMappingRecoveryWorkItem == nil)
            #expect(model.hidMappingRecoveryAttempt == 0)
            #expect(scheduled().isEmpty)
        }
    }

    @Test @MainActor func googleOnlyReadyRemoteDoesNotScheduleHIDMappingRecoveryWhenG10SOffline() throws {
        try withMultiRemoteMappingRecoveryModel(
            serviceProvider: { [] }
        ) { model, settings, scheduled, _ in
            let googleID = UUID()
            let g10sID = UUID()
            let googleProfileID = settings.registerBluetoothRemote(
                identifier: googleID,
                model: .chromecastVoiceRemote
            )
            _ = settings.registerBluetoothRemote(identifier: g10sID, model: .g10sProBT)
            settings.selectRemoteProfile(googleProfileID)

            let googleBridge = BluetoothRemoteBridge(
                settings: settings,
                delegate: model,
                targetIdentifier: googleID
            )
            googleBridge.identifiedModel = .chromecastVoiceRemote
            model.connections.bridges[googleID] = googleBridge
            googleBridge.simulateReadyStateForTesting(deviceName: "Chromecast Remote")
            model.connections.states[ObjectIdentifier(googleBridge)] = googleBridge.state

            model.applyHIDSettings()
            model.scheduleHIDMappingRecoveryIfNeeded()

            #expect(model.readyNativeHIDMappingFamilies.isEmpty)
            #expect(model.hidMappingRecoveryWorkItem == nil)
            #expect(model.hidMappingRecoveryAttempt == 0)
            #expect(scheduled().isEmpty)
        }
    }

    @Test @MainActor func xiaomiMappedDoesNotShadowMissingG10SHIDServiceRecovery() throws {
        var xiaomiMappings: [HIDUsageMapping] = []
        var t1Mappings: [HIDUsageMapping] = []
        var includeT1Service = false
        try withMultiRemoteMappingRecoveryModel(
            serviceProvider: {
                var result = [
                    RemoteHIDMappingService(
                        registryID: 201,
                        locationID: 11,
                        hasVirtualNamePrefix: false,
                        family: .xiaomi,
                        readMappings: { xiaomiMappings },
                        setMappings: { xiaomiMappings = $0; return true }
                    ),
                ]
                if includeT1Service {
                    result.append(
                        RemoteHIDMappingService(
                            registryID: 202,
                            locationID: 12,
                            hasVirtualNamePrefix: false,
                            family: .t1Remote,
                            readMappings: { t1Mappings },
                            setMappings: { t1Mappings = $0; return true }
                        )
                    )
                }
                return result
            }
        ) { model, settings, scheduled, runNextScheduled in
            let xiaomiID = UUID()
            let g10sID = UUID()
            let xiaomiProfileID = settings.registerBluetoothRemote(identifier: xiaomiID, model: .rc003)
            _ = settings.registerBluetoothRemote(identifier: g10sID, model: .g10sProBT)
            settings.selectRemoteProfile(xiaomiProfileID)

            let xiaomiBridge = BluetoothRemoteBridge(
                settings: settings,
                delegate: model,
                targetIdentifier: xiaomiID
            )
            xiaomiBridge.identifiedModel = .rc003
            model.connections.bridges[xiaomiID] = xiaomiBridge
            xiaomiBridge.simulateReadyStateForTesting(deviceName: "小米蓝牙语音遥控器")
            model.connections.states[ObjectIdentifier(xiaomiBridge)] = xiaomiBridge.state

            model.applyHIDSettings()
            #expect(model.voiceFunctionMapper.matchedFamilies == [.xiaomi])
            #expect(model.hidMappingRecoveryWorkItem == nil)

            let g10sBridge = BluetoothRemoteBridge(
                settings: settings,
                delegate: model,
                targetIdentifier: g10sID
            )
            g10sBridge.identifiedModel = .g10sProBT
            model.connections.bridges[g10sID] = g10sBridge
            g10sBridge.simulateReadyStateForTesting(deviceName: "G10_REMOTE")
            model.bluetoothBridge(g10sBridge, didChange: .ready("G10_REMOTE"))

            #expect(model.hasMissingNativeHIDMappingServices)
            #expect(model.missingNativeHIDMappingFamilies == [.t1Remote])
            #expect(model.hidMappingRecoveryWorkItem != nil)
            #expect(model.hidMappingRecoveryAttempt == 1)
            #expect(scheduled().first?.delay == 0.5)

            // Xiaomi staying mapped must not reset recovery attempt while T1/G10S is still absent.
            runNextScheduled()
            #expect(model.hidMappingRecoveryWorkItem != nil)
            #expect(model.hidMappingRecoveryAttempt == 2)
            #expect(scheduled().first?.delay == 1.0)

            includeT1Service = true
            runNextScheduled()

            #expect(model.voiceFunctionMapper.matchedFamilies == [.xiaomi, .t1Remote])
            #expect(t1Mappings.contains(RemoteHIDKeyMappingPolicy.neutralT1VoiceSearchKey))
            #expect(model.hidMappingRecoveryWorkItem == nil)
            #expect(model.hidMappingRecoveryAttempt == 0)
            #expect(scheduled().isEmpty)
        }
    }

    @Test @MainActor func disconnectingG10SWhileGoogleRemainsReadyCancelsPendingHIDRecovery() throws {
        try withMultiRemoteMappingRecoveryModel(
            serviceProvider: { [] }
        ) { model, settings, scheduled, _ in
            let googleID = UUID()
            let g10sID = UUID()
            let googleProfileID = settings.registerBluetoothRemote(
                identifier: googleID,
                model: .chromecastVoiceRemote
            )
            _ = settings.registerBluetoothRemote(identifier: g10sID, model: .g10sProBT)
            settings.selectRemoteProfile(googleProfileID)

            let googleBridge = BluetoothRemoteBridge(
                settings: settings,
                delegate: model,
                targetIdentifier: googleID
            )
            googleBridge.identifiedModel = .chromecastVoiceRemote
            model.connections.bridges[googleID] = googleBridge
            googleBridge.simulateReadyStateForTesting(deviceName: "Chromecast Remote")
            model.connections.states[ObjectIdentifier(googleBridge)] = googleBridge.state

            let g10sBridge = BluetoothRemoteBridge(
                settings: settings,
                delegate: model,
                targetIdentifier: g10sID
            )
            g10sBridge.identifiedModel = .g10sProBT
            model.connections.bridges[g10sID] = g10sBridge
            g10sBridge.simulateReadyStateForTesting(deviceName: "G10_REMOTE")
            model.bluetoothBridge(g10sBridge, didChange: .ready("G10_REMOTE"))

            #expect(model.hidMappingRecoveryWorkItem != nil)
            #expect(model.hidMappingRecoveryAttempt == 1)
            #expect(scheduled().count == 1)

            model.bluetoothBridge(g10sBridge, didChange: .reconnecting)

            #expect(model.readyNativeHIDMappingFamilies.isEmpty)
            #expect(model.hidMappingRecoveryWorkItem == nil)
            #expect(model.hidMappingRecoveryAttempt == 0)
        }
    }

    @Test @MainActor func googleRemoteReadyDoesNotCancelActiveVerificationFailureRetry() throws {
        var shouldFailVerification = true
        var t1Mappings: [HIDUsageMapping] = []
        try withMultiRemoteMappingRecoveryModel(
            serviceProvider: {
                [
                    RemoteHIDMappingService(
                        registryID: 301,
                        locationID: 21,
                        hasVirtualNamePrefix: false,
                        family: .t1Remote,
                        readMappings: { shouldFailVerification ? [] : t1Mappings },
                        setMappings: { t1Mappings = $0; return true }
                    ),
                ]
            }
        ) { model, settings, scheduled, runNextScheduled in
            let googleID = UUID()
            let googleProfileID = settings.registerBluetoothRemote(
                identifier: googleID,
                model: .chromecastVoiceRemote
            )
            settings.selectRemoteProfile(googleProfileID)

            // Initial apply fails verification on the attached T1 HID service while no native bridge is ready.
            model.applyHIDSettings()
            #expect(model.voiceFunctionMapper.lastApplyFailedVerification)
            #expect(model.hidVerificationRecoveryAttempt == 1)
            #expect(model.hidMappingRecoveryWorkItem != nil)
            #expect(scheduled().count == 1)

            // Google remote becoming ready must not cancel the active verification-failure retry.
            let googleBridge = BluetoothRemoteBridge(
                settings: settings,
                delegate: model,
                targetIdentifier: googleID
            )
            googleBridge.identifiedModel = .chromecastVoiceRemote
            model.connections.bridges[googleID] = googleBridge
            googleBridge.simulateReadyStateForTesting(deviceName: "Chromecast Remote")
            model.bluetoothBridge(googleBridge, didChange: .ready("Chromecast Remote"))

            #expect(model.readyNativeHIDMappingFamilies.isEmpty)
            #expect(model.hidVerificationRecoveryAttempt == 1)
            #expect(model.hidMappingRecoveryWorkItem != nil)
            #expect(scheduled().count == 1)

            // When verification recovers on the scheduled retry, the retry completes cleanly.
            shouldFailVerification = false
            runNextScheduled()
            #expect(!model.voiceFunctionMapper.lastApplyFailedVerification)
            #expect(model.hidVerificationRecoveryAttempt == 0)
            #expect(model.hidMappingRecoveryWorkItem == nil)
        }
    }

    @Test @MainActor func disconnectingG10SWhileXiaomiStaysReadyCancelsRecoveryAndResetsExhaustedBudget() throws {
        var xiaomiMappings: [HIDUsageMapping] = []
        var t1Mappings: [HIDUsageMapping] = []
        var includeT1Service = false
        try withMultiRemoteMappingRecoveryModel(
            serviceProvider: {
                var result = [
                    RemoteHIDMappingService(
                        registryID: 401,
                        locationID: 31,
                        hasVirtualNamePrefix: false,
                        family: .xiaomi,
                        readMappings: { xiaomiMappings },
                        setMappings: { xiaomiMappings = $0; return true }
                    ),
                ]
                if includeT1Service {
                    result.append(
                        RemoteHIDMappingService(
                            registryID: 402,
                            locationID: 32,
                            hasVirtualNamePrefix: false,
                            family: .t1Remote,
                            readMappings: { t1Mappings },
                            setMappings: { t1Mappings = $0; return true }
                        )
                    )
                }
                return result
            }
        ) { model, settings, scheduled, runNextScheduled in
            let xiaomiID = UUID()
            let g10sID = UUID()
            let xiaomiProfileID = settings.registerBluetoothRemote(identifier: xiaomiID, model: .rc003)
            _ = settings.registerBluetoothRemote(identifier: g10sID, model: .g10sProBT)
            settings.selectRemoteProfile(xiaomiProfileID)

            let xiaomiBridge = BluetoothRemoteBridge(
                settings: settings,
                delegate: model,
                targetIdentifier: xiaomiID
            )
            xiaomiBridge.identifiedModel = .rc003
            model.connections.bridges[xiaomiID] = xiaomiBridge
            xiaomiBridge.simulateReadyStateForTesting(deviceName: "小米蓝牙语音遥控器")
            model.connections.states[ObjectIdentifier(xiaomiBridge)] = xiaomiBridge.state
            model.applyHIDSettings()

            let g10sBridge = BluetoothRemoteBridge(
                settings: settings,
                delegate: model,
                targetIdentifier: g10sID
            )
            g10sBridge.identifiedModel = .g10sProBT
            model.connections.bridges[g10sID] = g10sBridge
            g10sBridge.simulateReadyStateForTesting(deviceName: "G10_REMOTE")
            model.bluetoothBridge(g10sBridge, didChange: .ready("G10_REMOTE"))

            // Exhaust all missing-service recovery attempts while G10S HID service stays absent.
            for _ in 0 ..< HIDMappingRecoveryPolicy.retryDelays.count {
                runNextScheduled()
            }
            #expect(model.hidMappingRecoveryAttempt == HIDMappingRecoveryPolicy.retryDelays.count)
            #expect(model.hidMappingRecoveryWorkItem == nil)
            #expect(scheduled().isEmpty)

            // Disconnecting G10S while Xiaomi stays ready & mapped must cancel/reset the exhausted counter.
            model.bluetoothBridge(g10sBridge, didChange: .reconnecting)
            #expect(model.readyNativeHIDMappingFamilies == [.xiaomi])
            #expect(!model.hasMissingNativeHIDMappingServices)
            #expect(model.hidMappingRecoveryAttempt == 0)
            #expect(model.hidMappingRecoveryWorkItem == nil)

            // Reconnecting G10S gets a fresh retry budget and recovers once its HID service appears.
            model.bluetoothBridge(g10sBridge, didChange: .ready("G10_REMOTE"))
            #expect(model.hidMappingRecoveryAttempt == 1)
            #expect(model.hidMappingRecoveryWorkItem != nil)
            #expect(scheduled().first?.delay == 0.5)

            includeT1Service = true
            runNextScheduled()
            #expect(model.voiceFunctionMapper.matchedFamilies == [.xiaomi, .t1Remote])
            #expect(model.hidMappingRecoveryAttempt == 0)
            #expect(model.hidMappingRecoveryWorkItem == nil)
        }
    }

    @Test @MainActor func identifyingUnknownRemoteAsGoogleWhileT1IsMappedCancelsRecovery() throws {
        var t1Mappings: [HIDUsageMapping] = []
        try withMultiRemoteMappingRecoveryModel(
            serviceProvider: {
                [
                    RemoteHIDMappingService(
                        registryID: 501,
                        locationID: 41,
                        hasVirtualNamePrefix: false,
                        family: .t1Remote,
                        readMappings: { t1Mappings },
                        setMappings: { t1Mappings = $0; return true }
                    ),
                ]
            }
        ) { model, settings, _, _ in
            let t1ID = UUID()
            let unknownID = UUID()
            let t1ProfileID = settings.registerBluetoothRemote(identifier: t1ID, model: .t1Remote)
            _ = settings.registerBluetoothRemote(identifier: unknownID, model: .unknown)
            settings.selectRemoteProfile(t1ProfileID)

            let t1Bridge = BluetoothRemoteBridge(
                settings: settings,
                delegate: model,
                targetIdentifier: t1ID
            )
            t1Bridge.identifiedModel = .t1Remote
            model.connections.bridges[t1ID] = t1Bridge
            t1Bridge.simulateReadyStateForTesting(deviceName: "T1-Remote")
            model.connections.states[ObjectIdentifier(t1Bridge)] = t1Bridge.state
            model.applyHIDSettings()

            let unknownBridge = BluetoothRemoteBridge(
                settings: settings,
                delegate: model,
                targetIdentifier: unknownID
            )
            model.connections.bridges[unknownID] = unknownBridge
            unknownBridge.simulateReadyStateForTesting(deviceName: "Chromecast Remote")
            model.bluetoothBridge(unknownBridge, didChange: .ready("Chromecast Remote"))

            #expect(model.hasMissingNativeHIDMappingServices)
            #expect(model.hidMappingRecoveryWorkItem != nil)

            // Once DIS identifies it as a Google remote, all remaining ready native families are matched.
            unknownBridge.identifiedModel = .chromecastVoiceRemote
            model.bluetoothBridge(unknownBridge, didIdentifyRemoteModel: .chromecastVoiceRemote)

            #expect(model.readyNativeHIDMappingFamilies == [.t1Remote])
            #expect(!model.hasMissingNativeHIDMappingServices)
            #expect(model.hidMappingRecoveryWorkItem == nil)
            #expect(model.hidMappingRecoveryAttempt == 0)
        }
    }

    @Test func remoteModelHIDMappingFamilyCoversAllModels() {
        #expect(RemoteModel.rc001.hidMappingFamily == .xiaomi)
        #expect(RemoteModel.rc003.hidMappingFamily == .xiaomi)
        #expect(RemoteModel.unknown.hidMappingFamily == .xiaomi)
        #expect(RemoteModel.t1Remote.hidMappingFamily == .t1Remote)
        #expect(RemoteModel.g10sProBT.hidMappingFamily == .t1Remote)
        #expect(RemoteModel.chromecastVoiceRemote.hidMappingFamily == nil)
        #expect(RemoteModel.googleStreamerVoiceRemote.hidMappingFamily == nil)
    }

    @Test func refreshAppliedMappingsValidityUpdatesMatchedFamiliesOnEarlyReturn() {
        let defaults = EphemeralUserDefaults()
        var includeXiaomi = true
        let mapper = RemoteHIDKeyMapper(
            serviceProvider: {
                guard includeXiaomi else { return [] }
                return [
                    RemoteHIDMappingService(
                        registryID: 601,
                        locationID: 51,
                        hasVirtualNamePrefix: false,
                        family: .xiaomi,
                        readMappings: { [] },
                        setMappings: { _ in true }
                    ),
                ]
            },
            recoveryDefaults: defaults,
            bootID: "refresh-early-return-families"
        )

        #expect(mapper.refreshAppliedMappingsValidity(
            expectedPowerKeySuppression: false,
            expectedVoiceKeyNeutralization: false
        ))
        #expect(mapper.matchedFamilies == [.xiaomi])
        #expect(mapper.matchedServiceCount == 1)

        includeXiaomi = false
        #expect(mapper.refreshAppliedMappingsValidity(
            expectedPowerKeySuppression: false,
            expectedVoiceKeyNeutralization: false
        ))
        #expect(mapper.matchedFamilies.isEmpty)
        #expect(mapper.matchedServiceCount == 0)
    }

    @Test @MainActor func readyATVVRemoteKeepsVoiceTapEnabledWhenOfflineXiaomiIsSelected() throws {
        try withMultiRemoteMappingRecoveryModel(
            serviceProvider: { [] }
        ) { model, settings, _, _ in
            let xiaomiID = UUID()
            let googleID = UUID()
            let xiaomiProfileID = settings.registerBluetoothRemote(identifier: xiaomiID, model: .rc003)
            _ = settings.registerBluetoothRemote(identifier: googleID, model: .chromecastVoiceRemote)
            settings.selectRemoteProfile(xiaomiProfileID)
            settings.onboardingVoiceTool = .typeless
            settings.voiceTapModeEnabled = true

            let googleBridge = BluetoothRemoteBridge(
                settings: settings,
                delegate: model,
                targetIdentifier: googleID
            )
            googleBridge.identifiedModel = .chromecastVoiceRemote
            model.connections.bridges[googleID] = googleBridge
            googleBridge.simulateReadyStateForTesting(deviceName: "Chromecast Remote")
            model.connections.states[ObjectIdentifier(googleBridge)] = googleBridge.state

            model.applyHIDSettings()

            #expect(model.hasReadyATVVRemote)
            #expect(model.voiceTapSession.isEnabled)
        }
    }

    @Test @MainActor func atvvSelectedStillFallsBackXiaomiPowerSuppressionWithoutClobberingTapOrShortcut() throws {
        var xiaomiValidMappings: [HIDUsageMapping] = []
        try withMultiRemoteMappingRecoveryModel(
            serviceProvider: {
                [
                    RemoteHIDMappingService(
                        registryID: 301,
                        locationID: 21,
                        hasVirtualNamePrefix: false,
                        family: .xiaomi,
                        readMappings: { xiaomiValidMappings },
                        setMappings: { xiaomiValidMappings = $0; return true }
                    ),
                    RemoteHIDMappingService(
                        registryID: nil,
                        locationID: 22,
                        hasVirtualNamePrefix: false,
                        family: .xiaomi,
                        readMappings: { [] },
                        setMappings: { _ in true }
                    ),
                ]
            }
        ) { model, settings, _, _ in
            let googleID = UUID()
            let xiaomiID = UUID()
            let googleProfileID = settings.registerBluetoothRemote(
                identifier: googleID,
                model: .chromecastVoiceRemote
            )
            _ = settings.registerBluetoothRemote(identifier: xiaomiID, model: .rc003)
            settings.selectRemoteProfile(googleProfileID)

            let googleBridge = BluetoothRemoteBridge(
                settings: settings,
                delegate: model,
                targetIdentifier: googleID
            )
            googleBridge.identifiedModel = .chromecastVoiceRemote
            model.connections.bridges[googleID] = googleBridge
            googleBridge.simulateReadyStateForTesting(deviceName: "Chromecast Remote")
            model.connections.states[ObjectIdentifier(googleBridge)] = googleBridge.state

            let xiaomiBridge = BluetoothRemoteBridge(
                settings: settings,
                delegate: model,
                targetIdentifier: xiaomiID
            )
            xiaomiBridge.identifiedModel = .rc003
            model.connections.bridges[xiaomiID] = xiaomiBridge
            xiaomiBridge.simulateReadyStateForTesting(deviceName: "小米蓝牙语音遥控器")
            model.connections.states[ObjectIdentifier(xiaomiBridge)] = xiaomiBridge.state

            // Tap mode: Chromecast tap stays enabled while valid Xiaomi service falls back to Power suppression.
            settings.onboardingVoiceTool = .typeless
            settings.voiceTapModeEnabled = true
            model.applyHIDSettings()

            #expect(model.voiceTapSession.isEnabled)
            #expect(model.voiceFunctionMapper.isPowerKeySuppressed)
            #expect(model.voiceFunctionMapper.lastApplyFailedVerification)
            #expect(xiaomiValidMappings.contains(RemoteHIDKeyMappingPolicy.suppressedRemotePowerKey))

            // Non-tap custom shortcut: Xiaomi neutralization failure must not clobber global shortcut while Chromecast is configured.
            settings.voiceTapModeEnabled = false
            settings.onboardingVoiceTool = .unselected
            settings.voiceKeyMode = .rightCommand
            model.applyHIDSettings()

            #expect(settings.voiceKeyMode == .rightCommand)
            #expect(model.voiceFunctionMapper.lastApplyFailedVerification)
        }
    }

    @Test @MainActor func exhaustedVerificationRetryResetsWhenNativeBridgeReconnects() throws {
        var shouldFailVerification = true
        var t1Mappings: [HIDUsageMapping] = []
        try withMultiRemoteMappingRecoveryModel(
            serviceProvider: {
                [
                    RemoteHIDMappingService(
                        registryID: 701,
                        locationID: 61,
                        hasVirtualNamePrefix: false,
                        family: .t1Remote,
                        readMappings: { shouldFailVerification ? [] : t1Mappings },
                        setMappings: { t1Mappings = $0; return true }
                    ),
                ]
            }
        ) { model, settings, scheduled, runNextScheduled in
            let g10sID = UUID()
            let g10sProfileID = settings.registerBluetoothRemote(identifier: g10sID, model: .g10sProBT)
            settings.selectRemoteProfile(g10sProfileID)

            let g10sBridge = BluetoothRemoteBridge(
                settings: settings,
                delegate: model,
                targetIdentifier: g10sID
            )
            g10sBridge.identifiedModel = .g10sProBT
            model.connections.bridges[g10sID] = g10sBridge
            g10sBridge.simulateReadyStateForTesting(deviceName: "G10_REMOTE")
            model.bluetoothBridge(g10sBridge, didChange: .ready("G10_REMOTE"))

            // Exhaust all verification-failure retries.
            for _ in 0 ..< HIDMappingRecoveryPolicy.retryDelays.count {
                runNextScheduled()
            }
            #expect(model.hidVerificationRecoveryAttempt == HIDMappingRecoveryPolicy.retryDelays.count)
            #expect(model.hidMappingRecoveryWorkItem == nil)
            #expect(scheduled().isEmpty)

            // Bridge disconnects and reconnects without a new IOHID onDeviceConnected callback -> fresh retry budget.
            model.bluetoothBridge(g10sBridge, didChange: .reconnecting)
            model.bluetoothBridge(g10sBridge, didChange: .ready("G10_REMOTE"))
            #expect(model.hidVerificationRecoveryAttempt == 1)
            #expect(model.hidMappingRecoveryWorkItem != nil)

            shouldFailVerification = false
            runNextScheduled()
            #expect(!model.voiceFunctionMapper.lastApplyFailedVerification)
            #expect(model.hidVerificationRecoveryAttempt == 0)
            #expect(model.hidMappingRecoveryWorkItem == nil)
        }
    }

    @Test @MainActor func t1OnlyRemoteReportsCommandPermissionWhenAccessibilityMissingBeforeServicesArrive() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let g10sProfileID = settings.registerBluetoothRemote(identifier: UUID(), model: .g10sProBT)
        settings.selectRemoteProfile(g10sProfileID)
        settings.voiceTapModeEnabled = false
        settings.onboardingVoiceTool = .unselected
        settings.voiceKeyMode = .rightCommand

        let mapper = RemoteHIDKeyMapper(
            serviceProvider: { [] },
            recoveryDefaults: defaults,
            bootID: "g10s-missing-accessibility"
        )
        let model = BridgeAppModel(
            settings: settings,
            initialAudioDevices: [],
            voiceFunctionMapper: mapper,
            permissionSnapshotProvider: {
                HIDPermissionSnapshot(inputMonitoringGranted: true, accessibilityGranted: false)
            }
        )
        model.preferredInputSourceMonitor = PreferredInputSourceMonitor(
            voiceTool: { .unselected },
            installMonitor: { _ in NSObject() },
            removeMonitor: { _ in }
        )
        model.started = true
        defer {
            model.stopHIDMonitors()
            model.preferredInputSourceMonitor.stop()
            model.cancelHIDMappingRecovery(reason: "test_cleanup")
            model.started = false
        }

        model.applyHIDSettings()

        #expect(model.voiceShortcutStatus.key == "connection.voice_key_mode.command_permission")
    }

    @Test @MainActor func voiceStartReapplyEnablesATVVTapEvenWhenXiaomiNeutralizationFails() throws {
        try withMultiRemoteMappingRecoveryModel(
            serviceProvider: {
                [
                    RemoteHIDMappingService(
                        registryID: nil,
                        locationID: 22,
                        hasVirtualNamePrefix: false,
                        family: .xiaomi,
                        readMappings: { [] },
                        setMappings: { _ in true }
                    ),
                ]
            }
        ) { model, settings, _, _ in
            let googleID = UUID()
            let xiaomiID = UUID()
            _ = settings.registerBluetoothRemote(identifier: googleID, model: .chromecastVoiceRemote)
            let xiaomiProfileID = settings.registerBluetoothRemote(identifier: xiaomiID, model: .rc003)
            settings.selectRemoteProfile(xiaomiProfileID)
            settings.onboardingVoiceTool = .typeless
            settings.voiceTapModeEnabled = true

            let googleBridge = BluetoothRemoteBridge(
                settings: settings,
                delegate: model,
                targetIdentifier: googleID
            )
            googleBridge.identifiedModel = .chromecastVoiceRemote
            model.connections.bridges[googleID] = googleBridge
            googleBridge.simulateReadyStateForTesting(deviceName: "Chromecast Remote")
            model.connections.states[ObjectIdentifier(googleBridge)] = googleBridge.state

            let xiaomiBridge = BluetoothRemoteBridge(
                settings: settings,
                delegate: model,
                targetIdentifier: xiaomiID
            )
            xiaomiBridge.identifiedModel = .rc003
            model.connections.bridges[xiaomiID] = xiaomiBridge
            xiaomiBridge.simulateReadyStateForTesting(deviceName: "小米蓝牙语音遥控器")
            model.connections.states[ObjectIdentifier(xiaomiBridge)] = xiaomiBridge.state

            model.voiceTapSession.setEnabled(false)
            model.applyHIDSettings(allowVoiceKeyModeFallback: false)

            #expect(model.voiceTapSession.isEnabled)
        }
    }

    @Test @MainActor func otherRemoteDisconnectingDoesNotCancelPendingG10SRecoveryAfterUnmappedServiceAppears() throws {
        var services: [RemoteHIDMappingService] = []
        var t1Mappings: [HIDUsageMapping] = []
        try withMultiRemoteMappingRecoveryModel(
            serviceProvider: { services }
        ) { model, settings, scheduled, runNextScheduled in
            let googleID = UUID()
            let g10sID = UUID()
            let googleProfileID = settings.registerBluetoothRemote(
                identifier: googleID,
                model: .chromecastVoiceRemote
            )
            _ = settings.registerBluetoothRemote(identifier: g10sID, model: .g10sProBT)
            settings.selectRemoteProfile(googleProfileID)

            let googleBridge = BluetoothRemoteBridge(
                settings: settings,
                delegate: model,
                targetIdentifier: googleID
            )
            googleBridge.identifiedModel = .chromecastVoiceRemote
            model.connections.bridges[googleID] = googleBridge
            googleBridge.simulateReadyStateForTesting(deviceName: "Chromecast Remote")
            model.connections.states[ObjectIdentifier(googleBridge)] = googleBridge.state

            let g10sBridge = BluetoothRemoteBridge(
                settings: settings,
                delegate: model,
                targetIdentifier: g10sID
            )
            g10sBridge.identifiedModel = .g10sProBT
            model.connections.bridges[g10sID] = g10sBridge
            g10sBridge.simulateReadyStateForTesting(deviceName: "G10_REMOTE")
            model.bluetoothBridge(g10sBridge, didChange: .ready("G10_REMOTE"))

            #expect(model.hidMappingRecoveryWorkItem != nil)
            #expect(scheduled().count == 1)

            // G10S HID service arrives unmapped before the scheduled retry fires.
            services = [
                RemoteHIDMappingService(
                    registryID: 801,
                    locationID: 71,
                    hasVirtualNamePrefix: false,
                    family: .t1Remote,
                    readMappings: { t1Mappings },
                    setMappings: { t1Mappings = $0; return true }
                ),
            ]

            // Another remote disconnects and triggers pruneAppliedServices() before retry executes.
            model.bluetoothBridge(googleBridge, didChange: .reconnecting)

            #expect(model.voiceFunctionMapper.matchedFamilies == [.t1Remote])
            #expect(model.voiceFunctionMapper.appliedFamilies.isEmpty)
            #expect(model.hasMissingNativeHIDMappingServices)
            #expect(model.hidMappingRecoveryWorkItem != nil)

            // Scheduled retry still executes and neutralizes the G10S voice key.
            runNextScheduled()
            #expect(t1Mappings.contains(RemoteHIDKeyMappingPolicy.neutralT1VoiceSearchKey))
            #expect(t1Mappings.contains(RemoteHIDKeyMappingPolicy.neutralT1VoiceHoldKey))
            #expect(model.voiceFunctionMapper.appliedFamilies == [.t1Remote])
            #expect(model.hidMappingRecoveryWorkItem == nil)
            #expect(model.hidMappingRecoveryAttempt == 0)
        }
    }

    @Test @MainActor func customShortcutModeWithConfiguredATVVStillAppliesXiaomiPowerSuppressionFallbackFromEmptyMappings() throws {
        var xiaomiValidMappings: [HIDUsageMapping] = []
        try withMultiRemoteMappingRecoveryModel(
            serviceProvider: {
                [
                    RemoteHIDMappingService(
                        registryID: 901,
                        locationID: 81,
                        hasVirtualNamePrefix: false,
                        family: .xiaomi,
                        readMappings: { xiaomiValidMappings },
                        setMappings: { xiaomiValidMappings = $0; return true }
                    ),
                    RemoteHIDMappingService(
                        registryID: nil,
                        locationID: 82,
                        hasVirtualNamePrefix: false,
                        family: .xiaomi,
                        readMappings: { [] },
                        setMappings: { _ in true }
                    ),
                ]
            }
        ) { model, settings, _, _ in
            let googleID = UUID()
            let xiaomiID = UUID()
            let googleProfileID = settings.registerBluetoothRemote(
                identifier: googleID,
                model: .chromecastVoiceRemote
            )
            _ = settings.registerBluetoothRemote(identifier: xiaomiID, model: .rc003)
            settings.selectRemoteProfile(googleProfileID)
            settings.voiceTapModeEnabled = false
            settings.onboardingVoiceTool = .unselected
            settings.voiceKeyMode = .rightCommand

            let xiaomiBridge = BluetoothRemoteBridge(
                settings: settings,
                delegate: model,
                targetIdentifier: xiaomiID
            )
            xiaomiBridge.identifiedModel = .rc003
            model.connections.bridges[xiaomiID] = xiaomiBridge
            xiaomiBridge.simulateReadyStateForTesting(deviceName: "小米蓝牙语音遥控器")
            model.connections.states[ObjectIdentifier(xiaomiBridge)] = xiaomiBridge.state

            model.applyHIDSettings()

            #expect(settings.voiceKeyMode == .rightCommand)
            #expect(model.voiceFunctionMapper.isPowerKeySuppressed)
            #expect(xiaomiValidMappings.contains(RemoteHIDKeyMappingPolicy.suppressedRemotePowerKey))
            #expect(model.voiceFunctionMapper.lastApplyFailedVerification)
            #expect(model.voiceShortcutStatus.key == "voice_button.status.waiting")
        }
    }

    @Test @MainActor func nonSelectedReadyRemoteExclusiveAccessWarningClearsWhenRemoteRecovers() throws {
        try withMultiRemoteMappingRecoveryModel(
            serviceProvider: { [] }
        ) { model, settings, _, _ in
            let googleID = UUID()
            let xiaomiID = UUID()
            let g10sID = UUID()
            let googleProfileID = settings.registerBluetoothRemote(
                identifier: googleID,
                model: .chromecastVoiceRemote
            )
            let xiaomiProfileID = settings.registerBluetoothRemote(identifier: xiaomiID, model: .rc003)
            let g10sProfileID = settings.registerBluetoothRemote(identifier: g10sID, model: .g10sProBT)
            settings.selectRemoteProfile(googleProfileID)

            let xiaomiBridge = BluetoothRemoteBridge(
                settings: settings,
                delegate: model,
                targetIdentifier: xiaomiID
            )
            xiaomiBridge.identifiedModel = .rc003
            model.connections.bridges[xiaomiID] = xiaomiBridge
            xiaomiBridge.simulateReadyStateForTesting(deviceName: "小米蓝牙语音遥控器")
            model.connections.states[ObjectIdentifier(xiaomiBridge)] = xiaomiBridge.state

            let g10sBridge = BluetoothRemoteBridge(
                settings: settings,
                delegate: model,
                targetIdentifier: g10sID
            )
            g10sBridge.identifiedModel = .g10sProBT
            model.connections.bridges[g10sID] = g10sBridge
            g10sBridge.simulateReadyStateForTesting(deviceName: "G10_REMOTE")
            model.connections.states[ObjectIdentifier(g10sBridge)] = g10sBridge.state

            let xiaomiMonitor = model.makeHIDMonitor(profileID: xiaomiProfileID, targetFingerprint: nil)
            let g10sMonitor = model.makeHIDMonitor(profileID: g10sProfileID, targetFingerprint: nil)
            model.isConnected = true
            model.hidStatus = LocalizedMessage("button_mapping.status.connected")

            // Non-selected ready Xiaomi reports exclusive access -> warning surfaces without clobbering selected status.
            xiaomiMonitor.onStatus?(LocalizedMessage("button_mapping.error.exclusive_access"))
            #expect(model.voiceKeyCompatibilityWarning == .otherInputTool)

            // Another healthy ready remote reporting connected must not clear Xiaomi's active warning.
            g10sMonitor.onStatus?(LocalizedMessage("button_mapping.status.connected"))
            #expect(model.voiceKeyCompatibilityWarning == .otherInputTool)

            // Once Xiaomi itself recovers, the warning clears automatically.
            xiaomiMonitor.onStatus?(LocalizedMessage("button_mapping.status.connected"))
            #expect(model.voiceKeyCompatibilityWarning == nil)
        }
    }

    @Test @MainActor func needsReapplyInvalidatesVanishedAppliedFamiliesAndSchedulesRecovery() throws {
        var xiaomiMappings: [HIDUsageMapping] = []
        var t1Mappings: [HIDUsageMapping] = []
        var includeXiaomi = true
        var includeT1 = true
        try withMultiRemoteMappingRecoveryModel(
            serviceProvider: {
                var result: [RemoteHIDMappingService] = []
                if includeXiaomi {
                    result.append(
                        RemoteHIDMappingService(
                            registryID: 1001,
                            locationID: 91,
                            hasVirtualNamePrefix: false,
                            family: .xiaomi,
                            readMappings: { xiaomiMappings },
                            setMappings: { xiaomiMappings = $0; return true }
                        )
                    )
                }
                if includeT1 {
                    result.append(
                        RemoteHIDMappingService(
                            registryID: 1002,
                            locationID: 92,
                            hasVirtualNamePrefix: false,
                            family: .t1Remote,
                            readMappings: { t1Mappings },
                            setMappings: { t1Mappings = $0; return true }
                        )
                    )
                }
                return result
            }
        ) { model, settings, scheduled, _ in
            let xiaomiID = UUID()
            let g10sID = UUID()
            let xiaomiProfileID = settings.registerBluetoothRemote(identifier: xiaomiID, model: .rc003)
            _ = settings.registerBluetoothRemote(identifier: g10sID, model: .g10sProBT)
            settings.selectRemoteProfile(xiaomiProfileID)

            let xiaomiBridge = BluetoothRemoteBridge(
                settings: settings,
                delegate: model,
                targetIdentifier: xiaomiID
            )
            xiaomiBridge.identifiedModel = .rc003
            model.connections.bridges[xiaomiID] = xiaomiBridge
            xiaomiBridge.simulateReadyStateForTesting(deviceName: "小米蓝牙语音遥控器")
            model.connections.states[ObjectIdentifier(xiaomiBridge)] = xiaomiBridge.state

            let g10sBridge = BluetoothRemoteBridge(
                settings: settings,
                delegate: model,
                targetIdentifier: g10sID
            )
            g10sBridge.identifiedModel = .g10sProBT
            model.connections.bridges[g10sID] = g10sBridge
            g10sBridge.simulateReadyStateForTesting(deviceName: "G10_REMOTE")
            model.connections.states[ObjectIdentifier(g10sBridge)] = g10sBridge.state

            model.applyHIDSettings()
            #expect(model.voiceFunctionMapper.appliedFamilies == [.xiaomi, .t1Remote])
            #expect(model.hidMappingRecoveryWorkItem == nil)

            // Partial disappearance: T1 service vanishes while Xiaomi stays mapped.
            includeT1 = false
            model.pendingHIDServiceMappingRefresh = true
            model.flushPendingHIDServiceMappingRefreshIfNeeded()
            #expect(model.voiceFunctionMapper.appliedFamilies == [.xiaomi])
            #expect(model.missingNativeHIDMappingFamilies == [.t1Remote])
            #expect(model.hidMappingRecoveryWorkItem != nil)
            #expect(model.hidMappingRecoveryAttempt == 1)
            #expect(scheduled().count == 1)

            // Total disappearance: remaining Xiaomi service also vanishes -> appliedFamilies clears completely.
            model.cancelHIDMappingRecovery(reason: "reset_for_empty_check")
            includeXiaomi = false
            model.pendingHIDServiceMappingRefresh = true
            model.flushPendingHIDServiceMappingRefreshIfNeeded()
            #expect(model.voiceFunctionMapper.appliedFamilies.isEmpty)
            #expect(model.missingNativeHIDMappingFamilies == [.xiaomi, .t1Remote])
            #expect(model.hidMappingRecoveryWorkItem != nil)
            #expect(model.hidMappingRecoveryAttempt == 1)
        }
    }

    @Test @MainActor func transientWriteFailureDuringPowerFallbackStillSchedulesVerificationRetry() throws {
        var xiaomiMappings: [HIDUsageMapping] = []
        var failNeutralVoiceWrite = true
        try withMultiRemoteMappingRecoveryModel(
            serviceProvider: {
                [
                    RemoteHIDMappingService(
                        registryID: 1101,
                        locationID: 101,
                        hasVirtualNamePrefix: false,
                        family: .xiaomi,
                        readMappings: { xiaomiMappings },
                        setMappings: { desired in
                            if failNeutralVoiceWrite,
                               desired.contains(RemoteHIDKeyMappingPolicy.neutralRemoteVoiceKey) {
                                return false
                            }
                            xiaomiMappings = desired
                            return true
                        }
                    ),
                ]
            }
        ) { model, settings, scheduled, runNextScheduled in
            let googleID = UUID()
            let xiaomiID = UUID()
            let googleProfileID = settings.registerBluetoothRemote(
                identifier: googleID,
                model: .chromecastVoiceRemote
            )
            _ = settings.registerBluetoothRemote(identifier: xiaomiID, model: .rc003)
            settings.selectRemoteProfile(googleProfileID)

            let xiaomiBridge = BluetoothRemoteBridge(
                settings: settings,
                delegate: model,
                targetIdentifier: xiaomiID
            )
            xiaomiBridge.identifiedModel = .rc003
            model.connections.bridges[xiaomiID] = xiaomiBridge
            xiaomiBridge.simulateReadyStateForTesting(deviceName: "小米蓝牙语音遥控器")
            model.connections.states[ObjectIdentifier(xiaomiBridge)] = xiaomiBridge.state

            // Case 1: Tap mode transient write failure falls back to power suppression yet keeps verification retry armed.
            settings.onboardingVoiceTool = .typeless
            settings.voiceTapModeEnabled = true
            model.applyHIDSettings()

            #expect(model.voiceFunctionMapper.isPowerKeySuppressed)
            #expect(!model.voiceFunctionMapper.isVoiceKeyNeutralized)
            #expect(model.hidVerificationRecoveryAttempt == 1)
            #expect(model.hidMappingRecoveryWorkItem != nil)
            #expect(scheduled().count == 1)

            failNeutralVoiceWrite = false
            runNextScheduled()
            #expect(model.voiceFunctionMapper.isVoiceKeyNeutralized)
            #expect(model.hidVerificationRecoveryAttempt == 0)
            #expect(model.hidMappingRecoveryWorkItem == nil)

            // Case 2: Custom shortcut mode with ATVV configured behaves identically on transient write failure.
            failNeutralVoiceWrite = true
            xiaomiMappings = []
            settings.voiceTapModeEnabled = false
            settings.onboardingVoiceTool = .unselected
            settings.voiceKeyMode = .rightCommand
            model.applyHIDSettings()

            #expect(settings.voiceKeyMode == .rightCommand)
            #expect(model.voiceFunctionMapper.isPowerKeySuppressed)
            #expect(!model.voiceFunctionMapper.isVoiceKeyNeutralized)
            #expect(model.hidVerificationRecoveryAttempt == 1)
            #expect(model.hidMappingRecoveryWorkItem != nil)

            failNeutralVoiceWrite = false
            runNextScheduled()
            #expect(model.voiceFunctionMapper.isVoiceKeyNeutralized)
            #expect(model.hidVerificationRecoveryAttempt == 0)
            #expect(model.hidMappingRecoveryWorkItem == nil)
        }
    }

    @Test @MainActor func switchingSelectedCardBeforeExclusiveAccessRecoveryDoesNotLeaveWarningStuck() throws {
        try withMultiRemoteMappingRecoveryModel(
            serviceProvider: { [] }
        ) { model, settings, _, _ in
            let googleID = UUID()
            let xiaomiID = UUID()
            let googleProfileID = settings.registerBluetoothRemote(
                identifier: googleID,
                model: .chromecastVoiceRemote
            )
            let xiaomiProfileID = settings.registerBluetoothRemote(identifier: xiaomiID, model: .rc003)
            settings.selectRemoteProfile(xiaomiProfileID)

            let googleBridge = BluetoothRemoteBridge(
                settings: settings,
                delegate: model,
                targetIdentifier: googleID
            )
            googleBridge.identifiedModel = .chromecastVoiceRemote
            model.connections.bridges[googleID] = googleBridge
            googleBridge.simulateReadyStateForTesting(deviceName: "Chromecast Remote")
            model.connections.states[ObjectIdentifier(googleBridge)] = googleBridge.state

            let xiaomiBridge = BluetoothRemoteBridge(
                settings: settings,
                delegate: model,
                targetIdentifier: xiaomiID
            )
            xiaomiBridge.identifiedModel = .rc003
            model.connections.bridges[xiaomiID] = xiaomiBridge
            xiaomiBridge.simulateReadyStateForTesting(deviceName: "小米蓝牙语音遥控器")
            model.connections.states[ObjectIdentifier(xiaomiBridge)] = xiaomiBridge.state
            model.refreshBluetoothPresentation()

            let xiaomiMonitor = model.makeHIDMonitor(profileID: xiaomiProfileID, targetFingerprint: nil)
            xiaomiMonitor.onStatus?(LocalizedMessage("button_mapping.error.exclusive_access"))
            #expect(model.voiceKeyCompatibilityWarning == .otherInputTool)

            // User switches selected card to Chromecast before Xiaomi recovers -> warning remains active for Xiaomi.
            model.selectRemoteProfile(googleProfileID)
            #expect(model.voiceKeyCompatibilityWarning == .otherInputTool)

            // Once Xiaomi recovers, stale selected hidStatus must not keep the warning stuck.
            xiaomiMonitor.onStatus?(LocalizedMessage("button_mapping.status.connected"))
            #expect(model.voiceKeyCompatibilityWarning == nil)
        }
    }

    @Test @MainActor func disconnectingUnselectedG10SWithExclusiveAccessClearsWarningWhileSelectedChromecastStaysReady() throws {
        try withMultiRemoteMappingRecoveryModel(
            serviceProvider: { [] }
        ) { model, settings, _, _ in
            let googleID = UUID()
            let g10sID = UUID()
            let googleProfileID = settings.registerBluetoothRemote(
                identifier: googleID,
                model: .chromecastVoiceRemote
            )
            let g10sProfileID = settings.registerBluetoothRemote(identifier: g10sID, model: .g10sProBT)
            settings.selectRemoteProfile(googleProfileID)

            let googleBridge = BluetoothRemoteBridge(
                settings: settings,
                delegate: model,
                targetIdentifier: googleID
            )
            googleBridge.identifiedModel = .chromecastVoiceRemote
            model.connections.bridges[googleID] = googleBridge
            googleBridge.simulateReadyStateForTesting(deviceName: "Chromecast Remote")
            model.connections.states[ObjectIdentifier(googleBridge)] = googleBridge.state

            let g10sBridge = BluetoothRemoteBridge(
                settings: settings,
                delegate: model,
                targetIdentifier: g10sID
            )
            g10sBridge.identifiedModel = .g10sProBT
            model.connections.bridges[g10sID] = g10sBridge
            g10sBridge.simulateReadyStateForTesting(deviceName: "G10_REMOTE")
            model.connections.states[ObjectIdentifier(g10sBridge)] = g10sBridge.state
            model.refreshBluetoothPresentation()

            let g10sMonitor = model.makeHIDMonitor(profileID: g10sProfileID, targetFingerprint: nil)
            g10sMonitor.onStatus?(LocalizedMessage("button_mapping.error.exclusive_access"))
            #expect(model.voiceKeyCompatibilityWarning == .otherInputTool)

            // Unselected G10S disconnects while selected Chromecast stays ready -> warning clears immediately.
            model.bluetoothBridge(g10sBridge, didChange: .reconnecting)
            #expect(model.voiceKeyCompatibilityWarning == nil)
        }
    }

    @Test @MainActor func disconnectingOrRemovingSelectedRemoteWithExclusiveAccessClearsWarningWhileOtherStaysReady() throws {
        try withMultiRemoteMappingRecoveryModel(
            serviceProvider: { [] }
        ) { model, settings, _, _ in
            let googleID = UUID()
            let g10sID = UUID()
            _ = settings.registerBluetoothRemote(identifier: googleID, model: .chromecastVoiceRemote)
            let g10sProfileID = settings.registerBluetoothRemote(identifier: g10sID, model: .g10sProBT)
            settings.selectRemoteProfile(g10sProfileID)

            let googleBridge = BluetoothRemoteBridge(
                settings: settings,
                delegate: model,
                targetIdentifier: googleID
            )
            googleBridge.identifiedModel = .chromecastVoiceRemote
            model.connections.bridges[googleID] = googleBridge
            googleBridge.simulateReadyStateForTesting(deviceName: "Chromecast Remote")
            model.connections.states[ObjectIdentifier(googleBridge)] = googleBridge.state

            let g10sBridge = BluetoothRemoteBridge(
                settings: settings,
                delegate: model,
                targetIdentifier: g10sID
            )
            g10sBridge.identifiedModel = .g10sProBT
            model.connections.bridges[g10sID] = g10sBridge
            g10sBridge.simulateReadyStateForTesting(deviceName: "G10_REMOTE")
            model.connections.states[ObjectIdentifier(g10sBridge)] = g10sBridge.state
            model.refreshBluetoothPresentation()

            let g10sMonitor = model.makeHIDMonitor(profileID: g10sProfileID, targetFingerprint: nil)
            g10sMonitor.onStatus?(LocalizedMessage("button_mapping.error.exclusive_access"))
            #expect(model.voiceKeyCompatibilityWarning == .otherInputTool)

            // Selected G10S disconnects while Chromecast stays ready -> warning must clear.
            model.bluetoothBridge(g10sBridge, didChange: .reconnecting)
            #expect(model.voiceKeyCompatibilityWarning == nil)

            // Selected G10S reconnects, hits exclusive_access again, then is removed -> warning must clear.
            g10sBridge.simulateReadyStateForTesting(deviceName: "G10_REMOTE")
            model.connections.states[ObjectIdentifier(g10sBridge)] = g10sBridge.state
            model.refreshBluetoothPresentation()
            g10sMonitor.onStatus?(LocalizedMessage("button_mapping.error.exclusive_access"))
            #expect(model.voiceKeyCompatibilityWarning == .otherInputTool)

            #expect(model.removeRemoteDevice(g10sProfileID))
            #expect(model.voiceKeyCompatibilityWarning == nil)
        }
    }

    @Test @MainActor func switchingSelectedProfileClearsNonExclusiveAccessStaleHIDStatus() throws {
        try withMultiRemoteMappingRecoveryModel(
            serviceProvider: { [] }
        ) { model, settings, _, _ in
            let googleID = UUID()
            let g10sID = UUID()
            let googleProfileID = settings.registerBluetoothRemote(
                identifier: googleID,
                model: .chromecastVoiceRemote
            )
            let g10sProfileID = settings.registerBluetoothRemote(identifier: g10sID, model: .g10sProBT)
            settings.completeOnboarding()
            settings.selectRemoteProfile(g10sProfileID)

            let googleBridge = BluetoothRemoteBridge(
                settings: settings,
                delegate: model,
                targetIdentifier: googleID
            )
            googleBridge.identifiedModel = .chromecastVoiceRemote
            model.connections.bridges[googleID] = googleBridge
            googleBridge.simulateReadyStateForTesting(deviceName: "Chromecast Remote")
            model.connections.states[ObjectIdentifier(googleBridge)] = googleBridge.state
            model.refreshBluetoothPresentation()

            // Selected G10S hits a non-exclusive_access HID error; Google profile has no HID status entry.
            model.hidStatusByProfileID.removeAll()
            let g10sMonitor = model.makeHIDMonitor(profileID: g10sProfileID, targetFingerprint: nil)
            g10sMonitor.onStatus?(LocalizedMessage("button_mapping.error.device_open_failed"))
            #expect(model.hidStatus.key == "button_mapping.error.device_open_failed")
            #expect(model.hidStatusByProfileID[googleProfileID] == nil)

            // Switching to connected Google remote must fall back to connected instead of retaining G10S's error.
            model.selectRemoteProfile(googleProfileID)
            #expect(model.hidStatus.key == "button_mapping.status.connected")

            // Switching to a disconnected profile with no HID status entry must fall back to disabled.
            let offlineProfileID = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
            model.selectRemoteProfile(offlineProfileID)
            #expect(model.hidStatus.key == "button_mapping.status.disabled")
        }
    }

    @Test @MainActor func switchingSelectedProfilePreservesGlobalPermissionAndInterruptedHIDStatus() throws {
        try withMultiRemoteMappingRecoveryModel(
            serviceProvider: { [] }
        ) { model, settings, _, _ in
            let firstID = UUID()
            let secondID = UUID()
            let firstProfileID = settings.registerBluetoothRemote(
                identifier: firstID,
                model: .chromecastVoiceRemote
            )
            let secondProfileID = settings.registerBluetoothRemote(
                identifier: secondID,
                model: .g10sProBT
            )
            settings.completeOnboarding()
            settings.selectRemoteProfile(firstProfileID)

            let secondBridge = BluetoothRemoteBridge(
                settings: settings,
                delegate: model,
                targetIdentifier: secondID
            )
            secondBridge.identifiedModel = .g10sProBT
            model.connections.bridges[secondID] = secondBridge
            secondBridge.simulateReadyStateForTesting(deviceName: "G10S")
            model.connections.states[ObjectIdentifier(secondBridge)] = secondBridge.state
            model.refreshBluetoothPresentation()

            for globalKey in HIDStatusKeys.globalSystemStatusKeys.sorted() {
                let targetProfile = model.settings.selectedRemoteProfileID == firstProfileID
                    ? secondProfileID
                    : firstProfileID
                // Even when the destination profile has a cached per-profile status, the global
                // permission/interruption state must take precedence and not be overwritten.
                model.hidStatusByProfileID = [
                    targetProfile: LocalizedMessage("button_mapping.status.connected"),
                ]
                model.hidStatus = LocalizedMessage(globalKey)
                model.selectRemoteProfile(targetProfile)
                #expect(model.hidStatus.key == globalKey)
            }
        }
    }

    @Test @MainActor func verificationExhaustedDedupFlagSetsOnceAndResetsOnReconnect() throws {
        var shouldFailVerification = true
        var t1Mappings: [HIDUsageMapping] = []
        try withMultiRemoteMappingRecoveryModel(
            serviceProvider: {
                [
                    RemoteHIDMappingService(
                        registryID: 1301,
                        locationID: 121,
                        hasVirtualNamePrefix: false,
                        family: .t1Remote,
                        readMappings: { shouldFailVerification ? [] : t1Mappings },
                        setMappings: { t1Mappings = $0; return true }
                    ),
                ]
            }
        ) { model, settings, _, runNextScheduled in
            let g10sID = UUID()
            let g10sProfileID = settings.registerBluetoothRemote(identifier: g10sID, model: .g10sProBT)
            settings.selectRemoteProfile(g10sProfileID)

            let g10sBridge = BluetoothRemoteBridge(
                settings: settings,
                delegate: model,
                targetIdentifier: g10sID
            )
            g10sBridge.identifiedModel = .g10sProBT
            model.connections.bridges[g10sID] = g10sBridge
            g10sBridge.simulateReadyStateForTesting(deviceName: "G10_REMOTE")
            model.bluetoothBridge(g10sBridge, didChange: .ready("G10_REMOTE"))

            #expect(!model.hidVerificationRecoveryExhaustedLogged)
            for _ in 0 ..< HIDMappingRecoveryPolicy.retryDelays.count {
                runNextScheduled()
            }
            #expect(model.hidVerificationRecoveryAttempt == HIDMappingRecoveryPolicy.retryDelays.count)
            #expect(model.hidVerificationRecoveryExhaustedLogged)

            // Re-invoking while still exhausted keeps the dedup flag latched.
            model.scheduleHIDMappingRecoveryIfNeeded(verificationFailed: true)
            #expect(model.hidVerificationRecoveryExhaustedLogged)

            // Reconnecting resets both the attempt counter and the dedup flag.
            model.resetExhaustedMissingHIDMappingRecoveryIfNeeded()
            #expect(model.hidVerificationRecoveryAttempt == 0)
            #expect(!model.hidVerificationRecoveryExhaustedLogged)

            shouldFailVerification = false
            model.applyHIDSettings()
            #expect(!model.hidVerificationRecoveryExhaustedLogged)
        }
    }

    @Test func needsReapplyClearsAppliedFamiliesWhenConfigurationChanges() {
        let defaults = EphemeralUserDefaults()
        var xiaomiMappings: [HIDUsageMapping] = []
        let mapper = RemoteHIDKeyMapper(
            serviceProvider: {
                [
                    RemoteHIDMappingService(
                        registryID: 1201,
                        locationID: 111,
                        hasVirtualNamePrefix: false,
                        family: .xiaomi,
                        readMappings: { xiaomiMappings },
                        setMappings: { xiaomiMappings = $0; return true }
                    ),
                ]
            },
            recoveryDefaults: defaults,
            bootID: "needs-reapply-config-mismatch"
        )

        #expect(mapper.apply(suppressPowerKey: true, neutralizeVoiceKey: false))
        #expect(mapper.appliedFamilies == [.xiaomi])

        // Requesting a different configuration must report needsReapply=true and clear stale appliedFamilies.
        #expect(mapper.needsReapply(suppressPowerKey: true, neutralizeVoiceKey: true))
        #expect(mapper.appliedFamilies.isEmpty)
    }
}
