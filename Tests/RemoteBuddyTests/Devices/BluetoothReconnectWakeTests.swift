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
        #expect(gate.observeSystemConnected(true))

        // After an unready connection/GATT failure, a persistently held BTLEServer link
        // must not retrigger immediate wake recovery on every 2s poll.
        gate.recordUnreadyFailure()
        #expect(gate.awaitingDisappearance)
        #expect(!gate.observeSystemConnected(true))
        #expect(!gate.observeSystemConnected(true))

        // Once the remote disappears from system-connected peripherals, the next rising edge recovers.
        #expect(!gate.observeSystemConnected(false))
        #expect(!gate.awaitingDisappearance)
        #expect(gate.observeSystemConnected(true))

        // Explicit reset (ready, manual reconnect, HID activity, Bluetooth power-on) clears suppression.
        gate.recordUnreadyFailure()
        #expect(gate.awaitingDisappearance)
        gate.reset()
        #expect(!gate.awaitingDisappearance)
        #expect(gate.observeSystemConnected(true))
    }

    @Test @MainActor func bridgeSuppressesLevelTriggeredWakeAfterUnreadyFailureAndSettlesOnRisingEdge() {
        var scheduledDelays: [TimeInterval] = []
        let bridge = BluetoothRemoteBridge(
            settings: AppSettings(defaults: EphemeralUserDefaults()),
            delegate: NoopBridgeDelegate(),
            targetIdentifier: UUID(),
            scheduleReconnect: { delay, _ in scheduledDelays.append(delay) }
        )
        defer { bridge.stop() }
        bridge.shouldRun = true

        // 1. Unexpected disconnect from .ready (e.g. MIC failure) still allows first rising-edge recovery
        //    with the BTLEServer encryption settle delay.
        bridge.simulateReadyStateForTesting()
        let unexpectedError = NSError(
            domain: CBErrorDomain,
            code: CBError.connectionTimeout.rawValue
        )
        bridge.handleDisconnect(error: unexpectedError)
        #expect(!bridge.isSystemConnectedWakeSuppressedForTesting)
        #expect(bridge.reconnectFailureCountForTesting == 1)
        let schedulesAfterReadyDrop = scheduledDelays.count

        #expect(bridge.simulateSystemConnectedWakePollForTesting(isSystemConnected: true))
        #expect(scheduledDelays.count == schedulesAfterReadyDrop + 1)
        #expect(scheduledDelays.last == BluetoothReconnectWakePolicy.systemConnectedSettleDelay)
        #expect(bridge.reconnectFailureCountForTesting == 0)

        // 2. Failing during an unready phase arms the edge gate so persistent BTLEServer links
        //    cannot wipe out backoff or bypassCachedTarget every 2 seconds.
        bridge.generationCounter &+= 1
        bridge.lifecycle = .discovering(bridge.generationCounter)
        bridge.simulateDiscoveryFailureReconnectForTesting(
            bypassCachedTarget: true,
            currentAttemptUsesCachedTarget: false
        )
        #expect(bridge.isSystemConnectedWakeSuppressedForTesting)
        #expect(bridge.reconnectFailureCountForTesting == 1)
        #expect(!bridge.allowsCachedTargetRetrievalForTesting)
        let schedulesAfterUnreadyFailure = scheduledDelays.count

        #expect(!bridge.simulateSystemConnectedWakePollForTesting(isSystemConnected: true))
        #expect(scheduledDelays.count == schedulesAfterUnreadyFailure)
        #expect(bridge.reconnectFailureCountForTesting == 1)
        #expect(!bridge.allowsCachedTargetRetrievalForTesting)

        // 3. Disappearance clears the gate, and the subsequent rising edge schedules settle-delayed recovery.
        #expect(!bridge.simulateSystemConnectedWakePollForTesting(isSystemConnected: false))
        #expect(!bridge.isSystemConnectedWakeSuppressedForTesting)
        #expect(bridge.simulateSystemConnectedWakePollForTesting(isSystemConnected: true))
        #expect(scheduledDelays.count == schedulesAfterUnreadyFailure + 1)
        #expect(scheduledDelays.last == BluetoothReconnectWakePolicy.systemConnectedSettleDelay)
        #expect(bridge.reconnectFailureCountForTesting == 0)

        // 4. Manual reconnect always clears suppression immediately.
        bridge.generationCounter &+= 1
        bridge.lifecycle = .discovering(bridge.generationCounter)
        bridge.handleDisconnect(error: unexpectedError)
        #expect(bridge.isSystemConnectedWakeSuppressedForTesting)
        bridge.reconnectNow()
        #expect(!bridge.isSystemConnectedWakeSuppressedForTesting)
    }
}
