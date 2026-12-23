import CoreBluetooth
import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Bluetooth remote wake recovery")
struct BluetoothReconnectWakeTests {
    @Test func connectedRemoteInterruptsMinuteBackoffOnNextSnapshotCheck() {
        let clock = ControlledTestScheduler()
        let monitor = BluetoothReconnectWakeMonitor(scheduler: clock)
        var phase = BluetoothLifecyclePhase.waitingReconnect(8)
        var systemConnected = false
        var attempts = 0
        let delayedRetry = clock.schedule(afterMilliseconds: 60_000, repeatingEveryMilliseconds: nil) {
            attempts += 1
        }
        monitor.arm(isCurrent: {
            BluetoothReconnectWakePolicy.canRecover(phase: phase, shouldRun: true, suspended: false)
        }, checkConnected: {
            guard systemConnected else { return }
            delayedRetry.cancel()
            attempts += 1
            phase = .connecting(8)
        })
        clock.advance(to: 26_000)
        #expect(attempts == 0)
        systemConnected = true
        clock.advance(to: 28_000)
        #expect(attempts == 1)
        clock.advance(to: 60_000)
        #expect(attempts == 1)
        #expect(clock.activeCount == 0)
    }

    @Test func offlineSnapshotChecksPreserveTheScheduledRetry() {
        let clock = ControlledTestScheduler()
        let monitor = BluetoothReconnectWakeMonitor(scheduler: clock)
        var queries = 0
        var retries = 0
        clock.schedule(afterMilliseconds: 60_000, repeatingEveryMilliseconds: nil) { retries += 1 }
        monitor.arm(isCurrent: { true }, checkConnected: { queries += 1 })
        clock.advance(to: 59_999)
        #expect(queries == 29)
        #expect(retries == 0)
        clock.advance(to: 60_000)
        #expect(retries == 1)
        monitor.cancel()
    }

    @Test func cancellationAndReplacementIgnoreAlreadyQueuedChecks() throws {
        let clock = ControlledTestScheduler()
        let monitor = BluetoothReconnectWakeMonitor(scheduler: clock)
        var queries = 0
        monitor.arm(isCurrent: { true }, checkConnected: { queries += 1 })
        let stale = try #require(clock.tasks.first)
        monitor.arm(isCurrent: { true }, checkConnected: { queries += 1 })
        stale.fire(includingCancelled: true)
        #expect(queries == 0)
        clock.advance(to: 2_000)
        #expect(queries == 1)
        monitor.cancel()
        clock.tasks.last?.fire(includingCancelled: true)
        #expect(queries == 1)
        #expect(clock.activeCount == 0)
    }

    @Test func recoveryNeverInterruptsAnActiveAttemptOrSuspendedBridge() {
        let activePhases: [BluetoothLifecyclePhase] = [
            .stopped, .connecting(1), .discovering(1), .awaitingCapabilities(1),
            .ready(1), .disconnecting(1), .waitingBluetoothPower(1)
        ]
        for phase in activePhases {
            #expect(!BluetoothReconnectWakePolicy.canRecover(phase: phase, shouldRun: true, suspended: false))
        }
        for phase in [BluetoothLifecyclePhase.scanning(1), .waitingReconnect(1)] {
            #expect(BluetoothReconnectWakePolicy.canRecover(phase: phase, shouldRun: true, suspended: false))
            #expect(!BluetoothReconnectWakePolicy.canRecover(phase: phase, shouldRun: false, suspended: false))
            #expect(!BluetoothReconnectWakePolicy.canRecover(phase: phase, shouldRun: true, suspended: true))
        }
    }

    @Test func suspensionStopsPollingEvenWhenACallbackWasAlreadyQueued() throws {
        let clock = ControlledTestScheduler()
        let monitor = BluetoothReconnectWakeMonitor(scheduler: clock)
        var suspended = false
        var queries = 0
        monitor.arm(isCurrent: {
            BluetoothReconnectWakePolicy.canRecover(phase: .waitingReconnect(1), shouldRun: true, suspended: suspended)
        }, checkConnected: { queries += 1 })
        let queued = try #require(clock.tasks.first)
        suspended = true
        queued.fire()
        queued.fire(includingCancelled: true)
        #expect(queries == 0)
        #expect(clock.activeCount == 0)
    }

    @Test @MainActor func hidConnectionNotificationCarriesTheRemoteIdentity() throws {
        let defaults = EphemeralUserDefaults()
        let monitor = HIDRemoteMonitor(settings: AppSettings(defaults: defaults),
            runtimePermissions: { true }, actionPerformer: { _, _, _ in true }, diagnosticLogger: { _ in })
        let profile = UUID()
        var observed: [(UUID?, String)] = []
        monitor.onDeviceConnected = { observed.append(($0, $1)) }
        monitor.connectSimulatedDevice(fingerprint: "remote-a", profileID: profile)
        #expect(observed.count == 1)
        #expect(observed.first?.0 == profile)
        #expect(observed.first?.1 == "remote-a")
        monitor.disconnectSimulatedDevice()
    }

    @Test func systemConnectedWakeGateSuppressesPersistentLinkUntilDisappearanceOrReset() {
        var gate = BluetoothSystemConnectedWakeGate()
        #expect(!gate.awaitingDisappearance)
        let initial = gate.observeSystemConnected(true)
        #expect(initial)

        // After an unready connection/GATT failure, a persistently held BTLEServer link
        // must not retrigger immediate wake recovery on every 2s poll.
        gate.recordUnreadyFailure()
        #expect(gate.awaitingDisappearance)
        let suppressed1 = gate.observeSystemConnected(true)
        #expect(!suppressed1)
        let suppressed2 = gate.observeSystemConnected(true)
        #expect(!suppressed2)

        // Once the remote disappears from system-connected peripherals, the next rising edge recovers.
        let disappeared = gate.observeSystemConnected(false)
        #expect(!disappeared)
        #expect(!gate.awaitingDisappearance)
        let recovered = gate.observeSystemConnected(true)
        #expect(recovered)

        // Explicit reset (ready, manual reconnect, HID activity, Bluetooth power-on) clears suppression.
        gate.recordUnreadyFailure()
        #expect(gate.awaitingDisappearance)
        gate.reset()
        #expect(!gate.awaitingDisappearance)
        let afterReset = gate.observeSystemConnected(true)
        #expect(afterReset)
    }

    @Test func ordinaryDiscoverySettlePolicyAppliesOnlyToUnsettledSystemConnectedReconnects() {
        #expect(BluetoothReconnectWakePolicy.shouldSettleSystemConnectedAttempt(
            isSystemConnected: true,
            consecutiveFailureCount: 1,
            alreadySettled: false
        ))
        #expect(!BluetoothReconnectWakePolicy.shouldSettleSystemConnectedAttempt(
            isSystemConnected: false,
            consecutiveFailureCount: 1,
            alreadySettled: false
        ))
        #expect(!BluetoothReconnectWakePolicy.shouldSettleSystemConnectedAttempt(
            isSystemConnected: true,
            consecutiveFailureCount: 0,
            alreadySettled: false
        ))
        #expect(!BluetoothReconnectWakePolicy.shouldSettleSystemConnectedAttempt(
            isSystemConnected: true,
            consecutiveFailureCount: 2,
            alreadySettled: true
        ))
    }

    @Test @MainActor func bridgeSuppressesLevelTriggeredWakeAfterUnreadyFailureAndSettlesOnRisingEdge() throws {
        var scheduled: [(delay: TimeInterval, work: DispatchWorkItem)] = []
        let bridge = BluetoothRemoteBridge(
            settings: AppSettings(defaults: EphemeralUserDefaults()),
            delegate: BluetoothLifecycleTests.NoopBridgeDelegate(),
            targetIdentifier: UUID(),
            scheduleReconnect: { delay, work in scheduled.append((delay, work)) }
        )
        defer { bridge.stop() }
        bridge.shouldRun = true

        // 1. Unexpected disconnect from .ready (e.g. MIC failure) still allows first rising-edge recovery
        //    with the BTLEServer encryption settle delay, and keeps backoff intact until the work executes.
        bridge.simulateReadyStateForTesting()
        let unexpectedError = NSError(
            domain: CBErrorDomain,
            code: CBError.connectionTimeout.rawValue
        )
        bridge.handleDisconnect(error: unexpectedError)
        #expect(!bridge.isSystemConnectedWakeSuppressedForTesting)
        #expect(bridge.reconnectFailureCountForTesting == 1)
        let schedulesAfterReadyDrop = scheduled.count

        #expect(bridge.simulateSystemConnectedWakePollForTesting(isSystemConnected: true))
        #expect(scheduled.count == schedulesAfterReadyDrop + 1)
        let firstWake = try #require(scheduled.last)
        #expect(firstWake.delay == BluetoothReconnectWakePolicy.systemConnectedSettleDelay)
        // Backoff is NOT reset before the 800ms settle work actually fires.
        #expect(bridge.reconnectFailureCountForTesting == 1)

        // If the settle work is superseded by suspension, executing it must be a no-op and preserve backoff.
        bridge.setSystemSuspended(true, reason: "test_suspend")
        firstWake.work.perform()
        #expect(bridge.reconnectFailureCountForTesting == 1)
        #expect(!bridge.isSystemConnectedSettleSatisfiedForTesting)
        bridge.setSystemSuspended(false, reason: "test_resume")

        // Re-scheduling and executing a valid settle work item resets backoff and starts a fresh cycle.
        let generationBeforeWake = bridge.generationCounter
        #expect(bridge.simulateSystemConnectedWakePollForTesting(isSystemConnected: true))
        let liveWake = try #require(scheduled.last)
        #expect(liveWake.delay == BluetoothReconnectWakePolicy.systemConnectedSettleDelay)
        liveWake.work.perform()
        #expect(bridge.reconnectFailureCountForTesting == 0)
        #expect(bridge.generationCounter == generationBeforeWake + 1)
        #expect(bridge.lifecycle == BluetoothLifecyclePhase.scanning(bridge.generationCounter))

        // 2. Failing during an unready phase arms the edge gate so persistent BTLEServer links
        //    cannot wipe out backoff or bypassCachedTarget every 2 seconds.
        bridge.generationCounter &+= 1
        bridge.lifecycle = BluetoothLifecyclePhase.discovering(bridge.generationCounter)
        bridge.simulateDiscoveryFailureReconnectForTesting(
            bypassCachedTarget: true,
            currentAttemptUsesCachedTarget: false
        )
        #expect(bridge.isSystemConnectedWakeSuppressedForTesting)
        #expect(bridge.reconnectFailureCountForTesting == 1)
        #expect(!bridge.allowsCachedTargetRetrievalForTesting)
        let schedulesAfterUnreadyFailure = scheduled.count

        #expect(!bridge.simulateSystemConnectedWakePollForTesting(isSystemConnected: true))
        #expect(scheduled.count == schedulesAfterUnreadyFailure)
        #expect(bridge.reconnectFailureCountForTesting == 1)
        #expect(!bridge.allowsCachedTargetRetrievalForTesting)

        // 3. Disappearance clears the gate, and a stale generation must not execute an older settle item.
        #expect(!bridge.simulateSystemConnectedWakePollForTesting(isSystemConnected: false))
        #expect(!bridge.isSystemConnectedWakeSuppressedForTesting)
        #expect(bridge.simulateSystemConnectedWakePollForTesting(isSystemConnected: true))
        let staleGenerationWake = try #require(scheduled.last)
        #expect(staleGenerationWake.delay == BluetoothReconnectWakePolicy.systemConnectedSettleDelay)
        bridge.generationCounter &+= 1
        bridge.lifecycle = BluetoothLifecyclePhase.waitingReconnect(bridge.generationCounter)
        let generationAfterBump = bridge.generationCounter
        staleGenerationWake.work.perform()
        #expect(bridge.reconnectFailureCountForTesting == 1)
        #expect(bridge.generationCounter == generationAfterBump)

        // 4. Manual reconnect always clears suppression immediately.
        bridge.generationCounter &+= 1
        bridge.lifecycle = BluetoothLifecyclePhase.discovering(bridge.generationCounter)
        bridge.handleDisconnect(error: unexpectedError)
        #expect(bridge.isSystemConnectedWakeSuppressedForTesting)
        bridge.reconnectNow()
        #expect(!bridge.isSystemConnectedWakeSuppressedForTesting)
    }

    @Test @MainActor func ordinaryDiscoverySettlesSystemConnectedReconnectsWithoutDoubleWaiting() throws {
        struct MockCandidate: Equatable {
            let id: UUID
            let name: String?
        }

        let targetID = UUID()
        let remote = MockCandidate(id: targetID, name: "Chromecast Remote")
        var scheduled: [(delay: TimeInterval, work: DispatchWorkItem)] = []
        let bridge = BluetoothRemoteBridge(
            settings: AppSettings(defaults: EphemeralUserDefaults()),
            delegate: BluetoothLifecycleTests.NoopBridgeDelegate(),
            targetIdentifier: targetID,
            enabledFamilies: [.googleATVV],
            scheduleReconnect: { delay, work in scheduled.append((delay, work)) }
        )
        defer { bridge.stop() }
        bridge.shouldRun = true

        var connects: [(MockCandidate, BluetoothDiscoverySequence.Source)] = []
        var scanCount = 0
        func runDiscovery(
            cached: MockCandidate? = remote,
            systemConnected: [MockCandidate] = [remote]
        ) {
            bridge.runDiscoverySequence(
                generation: bridge.generationCounter,
                identifier: { (candidate: MockCandidate) in candidate.id },
                name: { $0.name },
                cachedTarget: { _ in cached },
                systemConnectedCandidates: { systemConnected },
                performConnect: { candidate, source in connects.append((candidate, source)) },
                scan: { scanCount += 1 }
            )
        }

        // 1. Fresh launch (consecutiveFailureCount == 0) connects cachedTarget immediately without settle delay.
        bridge.generationCounter &+= 1
        bridge.lifecycle = BluetoothLifecyclePhase.scanning(bridge.generationCounter)
        runDiscovery(cached: remote, systemConnected: [remote])
        #expect(connects.count == 1)
        #expect(connects.last?.0 == remote)
        #expect(connects.last?.1 == .cachedTarget)
        #expect(scheduled.isEmpty)

        // A cached UUID can also appear in the system-connected list.
        #expect(!bridge.reconnectPolicy.canWaitForWake)

        // 2. Reconnect with cachedTarget present in systemConnectedCandidates settles 800ms before connecting.
        bridge.simulateDiscoveryFailureReconnectForTesting(
            bypassCachedTarget: false,
            currentAttemptUsesCachedTarget: false
        )
        bridge.generationCounter &+= 1
        bridge.lifecycle = BluetoothLifecyclePhase.scanning(bridge.generationCounter)
        let schedulesBeforeCachedSettle = scheduled.count
        runDiscovery(cached: remote, systemConnected: [remote])
        #expect(connects.count == 1)
        #expect(scheduled.count == schedulesBeforeCachedSettle + 1)
        let cachedSettle = try #require(scheduled.last)
        #expect(cachedSettle.delay == BluetoothReconnectWakePolicy.systemConnectedSettleDelay)
        cachedSettle.work.perform()
        #expect(connects.count == 2)
        #expect(connects.last?.1 == .cachedTarget)

        // 3. Reconnect with cachedTarget bypassed hits connectedCandidates, settles 800ms, and respects generation.
        bridge.simulateDiscoveryFailureReconnectForTesting(
            bypassCachedTarget: true,
            currentAttemptUsesCachedTarget: false
        )
        bridge.generationCounter &+= 1
        bridge.lifecycle = BluetoothLifecyclePhase.scanning(bridge.generationCounter)
        let schedulesBeforeSystemSettle = scheduled.count
        runDiscovery(cached: remote, systemConnected: [remote])
        #expect(connects.count == 2)
        #expect(scheduled.count == schedulesBeforeSystemSettle + 1)
        let staleSystemSettle = try #require(scheduled.last)
        #expect(staleSystemSettle.delay == BluetoothReconnectWakePolicy.systemConnectedSettleDelay)

        // Generation change cancels stale settle work.
        bridge.generationCounter &+= 1
        bridge.lifecycle = BluetoothLifecyclePhase.scanning(bridge.generationCounter)
        staleSystemSettle.work.perform()
        #expect(connects.count == 2)

        // Fresh reconnect pass on connectedCandidates executes connect after settle fires.
        bridge.simulateDiscoveryFailureReconnectForTesting(
            bypassCachedTarget: true,
            currentAttemptUsesCachedTarget: false
        )
        bridge.generationCounter &+= 1
        bridge.lifecycle = BluetoothLifecyclePhase.scanning(bridge.generationCounter)
        runDiscovery(cached: remote, systemConnected: [remote])
        let liveSystemSettle = try #require(scheduled.last)
        #expect(liveSystemSettle.delay == BluetoothReconnectWakePolicy.systemConnectedSettleDelay)
        liveSystemSettle.work.perform()
        #expect(connects.count == 3)
        #expect(connects.last?.1 == .systemConnected)

        // 4. Adopting cachedTarget when target is NOT in systemConnectedCandidates clears the wake gate
        //    and connects immediately without settling.
        bridge.simulateDiscoveryFailureReconnectForTesting(
            bypassCachedTarget: false,
            currentAttemptUsesCachedTarget: false
        )
        #expect(bridge.isSystemConnectedWakeSuppressedForTesting)
        bridge.generationCounter &+= 1
        bridge.lifecycle = BluetoothLifecyclePhase.scanning(bridge.generationCounter)
        let schedulesBeforeOfflineCached = scheduled.count
        runDiscovery(cached: remote, systemConnected: [])
        #expect(!bridge.isSystemConnectedWakeSuppressedForTesting)
        #expect(scheduled.count == schedulesBeforeOfflineCached)
        #expect(connects.count == 4)
        #expect(connects.last?.1 == .cachedTarget)

        // 5. When wake recovery already settled this cycle, ordinary discovery connects immediately.
        bridge.simulateDiscoveryFailureReconnectForTesting(
            bypassCachedTarget: true,
            currentAttemptUsesCachedTarget: false
        )
        bridge.generationCounter &+= 1
        bridge.lifecycle = BluetoothLifecyclePhase.scanning(bridge.generationCounter)
        bridge.systemConnectedSettleSatisfied = true
        let schedulesBeforePreSettled = scheduled.count
        runDiscovery(cached: remote, systemConnected: [remote])
        #expect(scheduled.count == schedulesBeforePreSettled)
        #expect(connects.count == 5)
        #expect(connects.last?.1 == .systemConnected)
        #expect(!bridge.isSystemConnectedSettleSatisfiedForTesting)
        #expect(scanCount == 0)
    }

    @Test @MainActor func suspendedHIDActivityPreservesWaitingForWake() {
        var schedules = 0
        let bridge = BluetoothRemoteBridge(
            settings: AppSettings(defaults: EphemeralUserDefaults()),
            delegate: BluetoothLifecycleTests.NoopBridgeDelegate(), targetIdentifier: UUID(),
            scheduleReconnect: { _, _ in schedules += 1 }
        )
        bridge.shouldRun = true
        defer { bridge.stop() }
        for _ in 0 ..< BluetoothReconnectPolicy.maximumCachedTargetFailures {
            bridge.currentAttemptUsesCachedTarget = true
            bridge.scheduleReconnect(bypassCachedTarget: true, connectionTimedOut: true)
        }
        #expect(bridge.cachedTargetPauseReason == .automaticTimeouts)
        let beforeSuspend = schedules
        bridge.setSystemSuspended(true, reason: "test_suspend")
        bridge.recoverAfterRemoteActivity(reason: "hid")
        #expect(schedules == beforeSuspend)
        #expect(RemoteConnectionDisplayState.resolve(
            bridgeState: bridge.state, cachedTargetPauseReason: bridge.cachedTargetPauseReason
        ) == .waitingForWake)

        bridge.setSystemSuspended(false, reason: "test_resume")
        bridge.recoverAfterRemoteActivity(reason: "hid")
        #expect(bridge.cachedTargetPauseReason == nil)
    }

    @Test @MainActor func onboardingRecoveryDoesNotResetSleepingConfiguredRemoteOrInterruptDiscoveryHandshake() {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let g9n9nID = UUID()
        _ = settings.registerBluetoothRemote(identifier: g9n9nID, model: .chromecastVoiceRemote)
        settings.onboardingCompletedVersion = 0
        settings.onboardingStep = .remote

        let model = BridgeAppModel(settings: settings, initialAudioDevices: [])
        model.started = true
        defer { model.started = false }

        var g9n9nSchedules = 0
        let g9n9nBridge = BluetoothRemoteBridge(
            settings: settings,
            delegate: model,
            targetIdentifier: g9n9nID,
            enabledFamilies: [.googleATVV],
            scheduleReconnect: { _, _ in g9n9nSchedules += 1 }
        )
        defer { g9n9nBridge.stop() }
        g9n9nBridge.shouldRun = true
        for _ in 0 ..< BluetoothReconnectPolicy.maximumCachedTargetFailures {
            g9n9nBridge.currentAttemptUsesCachedTarget = true
            g9n9nBridge.scheduleReconnect(bypassCachedTarget: true, connectionTimedOut: true)
        }
        #expect(g9n9nBridge.cachedTargetPauseReason == .automaticTimeouts)
        #expect(g9n9nBridge.reconnectPolicy.canWaitForWake)
        model.connections.bridges[g9n9nID] = g9n9nBridge
        let g9n9nGenerationBefore = g9n9nBridge.generationCounter
        let g9n9nSchedulesBefore = g9n9nSchedules

        var discoverySchedules = 0
        let discoveryBridge = BluetoothRemoteBridge(
            settings: settings,
            delegate: model,
            enabledFamilies: .allSupported,
            scheduleReconnect: { _, _ in discoverySchedules += 1 }
        )
        defer { discoveryBridge.stop() }
        discoveryBridge.shouldRun = true
        discoveryBridge.lifecycle = .awaitingCapabilities(2)
        model.connections.discoveryBridge = discoveryBridge

        // Active handshake must not be interrupted by onboarding recovery or foreground refresh.
        model.recoverOnboardingRemoteConnection()
        model.refreshRemoteDiscovery()
        #expect(discoveryBridge.lifecycle == .awaitingCapabilities(2))
        #expect(discoverySchedules == 0)
        #expect(g9n9nBridge.cachedTargetPauseReason == .automaticTimeouts)
        #expect(g9n9nBridge.reconnectPolicy.canWaitForWake)
        #expect(g9n9nBridge.generationCounter == g9n9nGenerationBefore)
        #expect(g9n9nSchedules == g9n9nSchedulesBefore)
        #expect(RemoteConnectionDisplayState.resolve(
            bridgeState: g9n9nBridge.state,
            cachedTargetPauseReason: g9n9nBridge.cachedTargetPauseReason
        ) == .waitingForWake)

        // When discovery is scanning (idle), onboarding recovery triggers passive recovery on discovery only.
        discoveryBridge.lifecycle = .scanning(2)
        model.recoverOnboardingRemoteConnection()
        #expect(discoverySchedules == 1)
        #expect(discoveryBridge.reconnectPolicy.canWaitForWake)
        #expect(g9n9nBridge.cachedTargetPauseReason == .automaticTimeouts)
        #expect(g9n9nBridge.reconnectPolicy.canWaitForWake)
        #expect(g9n9nBridge.generationCounter == g9n9nGenerationBefore)
        #expect(g9n9nSchedules == g9n9nSchedulesBefore)
    }

    @Test @MainActor func passiveReconnectAfterPermissionGrantPreservesWaitingForWake() {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let g9n9nID = UUID()
        _ = settings.registerBluetoothRemote(identifier: g9n9nID, model: .chromecastVoiceRemote)
        settings.selectedRemoteProfileID = nil

        let model = BridgeAppModel(settings: settings, initialAudioDevices: [])
        model.started = true
        defer { model.started = false }

        var schedules = 0
        let bridge = BluetoothRemoteBridge(
            settings: settings,
            delegate: model,
            targetIdentifier: g9n9nID,
            enabledFamilies: [.googleATVV],
            scheduleReconnect: { _, _ in schedules += 1 }
        )
        defer { bridge.stop() }
        bridge.shouldRun = true
        for _ in 0 ..< BluetoothReconnectPolicy.maximumCachedTargetFailures {
            bridge.currentAttemptUsesCachedTarget = true
            bridge.scheduleReconnect(bypassCachedTarget: true, connectionTimedOut: true)
        }
        #expect(bridge.cachedTargetPauseReason == .automaticTimeouts)
        model.connections.bridges[g9n9nID] = bridge

        model.reconnect(trigger: .passiveRecovery)
        #expect(schedules > 0)
        #expect(bridge.reconnectPolicy.canWaitForWake)

        for _ in 0 ..< BluetoothReconnectPolicy.maximumCachedTargetFailures {
            bridge.currentAttemptUsesCachedTarget = true
            bridge.scheduleReconnect(bypassCachedTarget: true, connectionTimedOut: true)
        }
        #expect(bridge.cachedTargetPauseReason == .automaticTimeouts)
        #expect(RemoteConnectionDisplayState.resolve(
            bridgeState: bridge.state,
            cachedTargetPauseReason: bridge.cachedTargetPauseReason
        ) == .waitingForWake)

        // An actively handshaking bridge must not be interrupted by .passiveRecovery,
        // while explicit .manual reconnect still forces a fresh attempt.
        bridge.lifecycle = .awaitingCapabilities(2)
        let schedulesDuringHandshake = schedules
        model.reconnect(trigger: .passiveRecovery)
        #expect(bridge.lifecycle == .awaitingCapabilities(2))
        #expect(schedules == schedulesDuringHandshake)

        model.reconnect(trigger: .manual)
        #expect(schedules == schedulesDuringHandshake + 1)
        #expect(!bridge.reconnectPolicy.canWaitForWake)
    }

    @Test @MainActor func perProfileReconnectOnlyTargetsRequestedProfile() {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let g9n9nID = UUID()
        let g10ID = UUID()
        _ = settings.registerBluetoothRemote(identifier: g9n9nID, model: .chromecastVoiceRemote)
        let g10ProfileID = settings.registerBluetoothRemote(identifier: g10ID, model: .g10sProBT)

        let model = BridgeAppModel(settings: settings, initialAudioDevices: [])
        model.started = true
        defer { model.started = false }

        var g9n9nSchedules = 0
        let g9n9nBridge = BluetoothRemoteBridge(
            settings: settings,
            delegate: model,
            targetIdentifier: g9n9nID,
            enabledFamilies: [.googleATVV],
            scheduleReconnect: { _, _ in g9n9nSchedules += 1 }
        )
        defer { g9n9nBridge.stop() }
        g9n9nBridge.shouldRun = true
        for _ in 0 ..< BluetoothReconnectPolicy.maximumCachedTargetFailures {
            g9n9nBridge.currentAttemptUsesCachedTarget = true
            g9n9nBridge.scheduleReconnect(bypassCachedTarget: true, connectionTimedOut: true)
        }
        let g9n9nGenerationBefore = g9n9nBridge.generationCounter
        let g9n9nSchedulesBefore = g9n9nSchedules

        var g10Schedules = 0
        let g10Bridge = BluetoothRemoteBridge(
            settings: settings,
            delegate: model,
            targetIdentifier: g10ID,
            enabledFamilies: [.g10sProBT],
            scheduleReconnect: { _, _ in g10Schedules += 1 }
        )
        defer { g10Bridge.stop() }
        g10Bridge.shouldRun = true
        g10Bridge.lifecycle = .scanning(1)

        model.connections.bridges[g9n9nID] = g9n9nBridge
        model.connections.bridges[g10ID] = g10Bridge

        model.reconnect(profileID: g10ProfileID)
        #expect(g10Schedules == 1)
        #expect(!g10Bridge.reconnectPolicy.canWaitForWake)
        #expect(g9n9nSchedules == g9n9nSchedulesBefore)
        #expect(g9n9nBridge.generationCounter == g9n9nGenerationBefore)
        #expect(g9n9nBridge.cachedTargetPauseReason == .automaticTimeouts)
        #expect(g9n9nBridge.reconnectPolicy.canWaitForWake)

        // Missing bridge branch starts only the requested profile once with userInitiated: true,
        // without creating or disturbing other bridges (suspended here to avoid a real CBCentralManager).
        let missingID = UUID()
        let missingProfileID = settings.registerBluetoothRemote(identifier: missingID, model: .rc003)
        model.audio.suspensionState.apply(.systemWillSleep)
        model.reconnect(profileID: missingProfileID)
        let createdBridge = model.connections.bridges[missingID]
        #expect(createdBridge != nil)
        #expect(createdBridge?.shouldRun == true)
        #expect(createdBridge?.reconnectPolicy.canWaitForWake == false)
        #expect(createdBridge?.generationCounter == 0)
        #expect(g9n9nSchedules == g9n9nSchedulesBefore)
        #expect(g9n9nBridge.generationCounter == g9n9nGenerationBefore)
        createdBridge?.stop()
    }
}
