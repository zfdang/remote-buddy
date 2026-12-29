import CoreGraphics
import Foundation
import IOKit
import Testing
@testable import RemoteBuddy
@testable import RemoteHIDHelperSupport

private final class FakeHelperService: NSObject, RemoteHIDHelperService, @unchecked Sendable {
    var onPing: ((@escaping (Data?) -> Void) -> Void)?
    var onRequestAccess: ((@escaping (Data?) -> Void) -> Void)?
    var onRestart: ((@escaping () -> Void) -> Void)?
    var onList: ((@escaping (Data?) -> Void) -> Void)?
    var onOpen: ((UInt64, Bool, Int, Int, String, @escaping (Data?) -> Void) -> Void)?
    var onRelease: ((UInt64, String, @escaping (Int32) -> Void) -> Void)?
    var onReleaseAll: ((@escaping () -> Void) -> Void)?
    var onHeartbeat: ((@escaping (Bool) -> Void) -> Void)?

    func ping(withReply reply: @escaping (Data?) -> Void) { onPing?(reply) }
    func requestInputMonitoringAccess(withReply reply: @escaping (Data?) -> Void) { onRequestAccess?(reply) }
    func restartForPermissionRefresh(withReply reply: @escaping () -> Void) { onRestart?(reply) }
    func listRemoteInterfaces(withReply reply: @escaping (Data?) -> Void) { onList?(reply) }
    func openInterface(
        entryID: UInt64,
        exclusive: Bool,
        authorizedCustomVendorID: Int,
        authorizedCustomProductID: Int,
        sessionToken: String,
        withReply reply: @escaping (Data?) -> Void
    ) {
        onOpen?(entryID, exclusive, authorizedCustomVendorID, authorizedCustomProductID, sessionToken, reply)
    }
    func releaseInterface(entryID: UInt64, sessionToken: String, withReply reply: @escaping (Int32) -> Void) {
        onRelease?(entryID, sessionToken, reply)
    }
    func releaseAll(withReply reply: @escaping () -> Void) { onReleaseAll?(reply) }
    func heartbeat(withReply reply: @escaping (Bool) -> Void) { onHeartbeat?(reply) }
}

private final class FakeTransportConnection: RemoteHIDHelperTransportConnection {
    let service: FakeHelperService
    private(set) var invalidated = false
    var errorHandlers: [@Sendable (Error) -> Void] = []

    init(service: FakeHelperService) {
        self.service = service
    }

    func proxy(errorHandler: @escaping @Sendable (Error) -> Void) -> RemoteHIDHelperService? {
        errorHandlers.append(errorHandler)
        return service
    }

    func invalidate() {
        invalidated = true
    }

    func emitError(_ message: String) {
        let error = NSError(domain: "TestXPC", code: -1, userInfo: [NSLocalizedDescriptionKey: message])
        for handler in errorHandlers {
            handler(error)
        }
    }
}

@MainActor
private final class FakeHelperTransport: RemoteHIDHelperTransport {
    var installed = true
    var signed = true
    var connectionFactory: (RemoteHIDHelperSupport.RemoteHIDHelperClient, @escaping @Sendable () -> Void, @escaping @Sendable () -> Void) -> FakeTransportConnection?
    private(set) var connections: [FakeTransportConnection] = []

    init(
        factory: @escaping (RemoteHIDHelperSupport.RemoteHIDHelperClient, @escaping @Sendable () -> Void, @escaping @Sendable () -> Void) -> FakeTransportConnection?
    ) {
        self.connectionFactory = factory
    }

    func isHelperBundleInstalled() -> Bool { installed }
    func hasSigningRequirement() -> Bool { signed }

    func makeConnection(
        receiver: RemoteHIDHelperSupport.RemoteHIDHelperClient,
        onInterruption: @escaping @Sendable () -> Void,
        onInvalidation: @escaping @Sendable () -> Void
    ) -> RemoteHIDHelperTransportConnection? {
        guard let conn = connectionFactory(receiver, onInterruption, onInvalidation) else { return nil }
        connections.append(conn)
        return conn
    }
}

private func makePingData(version: Int = RemoteHIDHelper.protocolVersion, granted: Bool = true) -> Data? {
    RemoteHIDHelper.encode(
        RemoteHIDHelper.PingResponse(
            protocolVersion: version,
            bundleVersion: "test (1)",
            uid: 0,
            euid: 0,
            pid: 999,
            listenAccessRaw: granted ? 0 : 1,
            listenAccessGranted: granted,
            leafCertificateSHA1: "abcdef0123456789abcdef0123456789abcdef01"
        )
    )
}

private func makeOpenData(
    entryID: UInt64,
    status: Int32,
    exclusive: Bool = true,
    message: String = "ok",
    releasedPreviousSessionToken: String? = nil
) -> Data? {
    RemoteHIDHelper.encode(
        RemoteHIDHelper.OpenResponse(
            entryID: entryID,
            exclusive: exclusive,
            status: status,
            listenAccessRaw: 0,
            message: message,
            releasedPreviousSessionToken: releasedPreviousSessionToken
        )
    )
}

@MainActor
private func waitUntil(
    timeoutSeconds: TimeInterval = 15.0,
    condition: () -> Bool
) async -> Bool {
    let deadline = Date().addingTimeInterval(timeoutSeconds)
    while !condition() {
        if Date() >= deadline { return false }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return true
}

@Suite("Remote HID helper reliability", .serialized)
struct RemoteHIDHelperReliabilityTests {
    @MainActor @Test func hangingHelperTimesOutAndInvalidatesConnection() async {
        let hangingService = FakeHelperService() // never calls any reply closure
        let transport = FakeHelperTransport { _, _, _ in FakeTransportConnection(service: hangingService) }
        let client = RemoteHIDHelperClient(
            transport: transport,
            timeouts: .init(
                ping: 0.05,
                openInterface: 0.05,
                requestAccess: 0.05,
                restart: 0.05,
                restartRepingDelay: 0.05,
                heartbeatInterval: 0,
                idleDisconnectDelay: 0
            )
        )

        let status = await withCheckedContinuation { continuation in
            client.refreshStatus { continuation.resume(returning: $0) }
        }
        #expect(status == .unreachable("xpc_timeout_ping"))
        #expect(transport.connections.first?.invalidated == true)

        let accessStatus = await withCheckedContinuation { continuation in
            client.requestInputMonitoringAccess { continuation.resume(returning: $0) }
        }
        #expect(accessStatus == .unreachable("xpc_timeout_request_access"))
        #expect(transport.connections.last?.invalidated == true)
    }

    @MainActor @Test func openInterfaceTimeoutClearsPendingSessionAndInvalidatesConnection() async {
        let service = FakeHelperService()
        service.onPing = { reply in reply(makePingData()) }
        // onOpen intentionally never replies.
        let transport = FakeHelperTransport { _, _, _ in FakeTransportConnection(service: service) }
        let client = RemoteHIDHelperClient(
            transport: transport,
            timeouts: .init(
                ping: 5.0,
                openInterface: 0.05,
                requestAccess: 5.0,
                restart: 5.0,
                restartRepingDelay: 0.05,
                heartbeatInterval: 0,
                idleDisconnectDelay: 0
            )
        )

        let result: (RemoteHIDHelper.OpenResponse?, RemoteHIDHelperStatus?) = await withCheckedContinuation { continuation in
            client.openInterface(
                entryID: 0x101,
                exclusive: true,
                sessionToken: "t1",
                onReport: { _, _, _ in },
                onDisconnect: {},
                completion: { resp, failure in continuation.resume(returning: (resp, failure)) }
            )
        }
        #expect(result.0 == nil)
        #expect(result.1 == .unreachable("xpc_timeout_open_interface"))
        #expect(client.pendingSessionCountForTesting == 0)
        #expect(client.activeSessionCountForTesting == 0)
        #expect(transport.connections.first?.invalidated == true)
    }

    @MainActor @Test func openInterfacePerformsMandatoryProtocolHandshakeForOldAndNewHelpers() async {
        var openCalled = false
        let oldHelper = FakeHelperService()
        oldHelper.onPing = { reply in reply(makePingData(version: RemoteHIDHelper.protocolVersion - 1)) }
        oldHelper.onOpen = { _, _, _, _, _, reply in
            openCalled = true
            reply(makeOpenData(entryID: 0x1, status: kIOReturnSuccess))
        }
        let oldTransport = FakeHelperTransport { _, _, _ in FakeTransportConnection(service: oldHelper) }
        let oldClient = RemoteHIDHelperClient(
            transport: oldTransport,
            timeouts: .init(ping: 5.0, openInterface: 5.0, requestAccess: 5.0, restart: 5.0, restartRepingDelay: 0.05, heartbeatInterval: 0, idleDisconnectDelay: 0)
        )
        let oldFailure: RemoteHIDHelperStatus? = await withCheckedContinuation { continuation in
            oldClient.openInterface(
                entryID: 0x1,
                exclusive: true,
                sessionToken: "old",
                onReport: { _, _, _ in },
                onDisconnect: {},
                completion: { _, err in continuation.resume(returning: err) }
            )
        }
        #expect(!openCalled)
        #expect(oldFailure == .protocolMismatch(expected: RemoteHIDHelper.protocolVersion, actual: RemoteHIDHelper.protocolVersion - 1, bundleVersion: "test (1)"))

        let newerHelper = FakeHelperService()
        newerHelper.onPing = { reply in reply(makePingData(version: RemoteHIDHelper.protocolVersion + 1)) }
        let newerTransport = FakeHelperTransport { _, _, _ in FakeTransportConnection(service: newerHelper) }
        let newerClient = RemoteHIDHelperClient(
            transport: newerTransport,
            timeouts: .init(ping: 5.0, openInterface: 5.0, requestAccess: 5.0, restart: 5.0, restartRepingDelay: 0.05, heartbeatInterval: 0, idleDisconnectDelay: 0)
        )
        let newerFailure: RemoteHIDHelperStatus? = await withCheckedContinuation { continuation in
            newerClient.openInterface(
                entryID: 0x1,
                exclusive: true,
                sessionToken: "new",
                onReport: { _, _, _ in },
                onDisconnect: {},
                completion: { _, err in continuation.resume(returning: err) }
            )
        }
        #expect(newerFailure == .protocolMismatch(expected: RemoteHIDHelper.protocolVersion, actual: RemoteHIDHelper.protocolVersion + 1, bundleVersion: "test (1)"))
    }

    @MainActor @Test func staleConnectionErrorDoesNotTearDownNewConnectionOrSessions() async {
        var firstConn: FakeTransportConnection?
        var secondConn: FakeTransportConnection?
        var firstInterruption: (@Sendable () -> Void)?
        var attempt = 0
        let transport = FakeHelperTransport { _, onInterrupt, _ in
            attempt += 1
            let svc = FakeHelperService()
            svc.onPing = { reply in reply(makePingData()) }
            svc.onOpen = { entryID, _, _, _, _, reply in
                reply(makeOpenData(entryID: entryID, status: kIOReturnSuccess))
            }
            let conn = FakeTransportConnection(service: svc)
            if attempt == 1 {
                firstConn = conn
                firstInterruption = onInterrupt
            } else {
                secondConn = conn
            }
            return conn
        }
        let client = RemoteHIDHelperClient(
            transport: transport,
            timeouts: .init(ping: 5.0, openInterface: 5.0, requestAccess: 5.0, restart: 5.0, restartRepingDelay: 0.05, heartbeatInterval: 0, idleDisconnectDelay: 0)
        )

        var firstDisconnected = false
        let _: RemoteHIDHelper.OpenResponse? = await withCheckedContinuation { continuation in
            client.openInterface(
                entryID: 0x10,
                exclusive: true,
                sessionToken: "s1",
                onReport: { _, _, _ in },
                onDisconnect: { firstDisconnected = true },
                completion: { resp, _ in continuation.resume(returning: resp) }
            )
        }
        #expect(client.activeSessionCountForTesting == 1)

        // Simulate interruption on connection 1, then open connection 2.
        firstInterruption?()
        #expect(await waitUntil { firstDisconnected })

        var secondDisconnected = false
        let _: RemoteHIDHelper.OpenResponse? = await withCheckedContinuation { continuation in
            client.openInterface(
                entryID: 0x10,
                exclusive: true,
                sessionToken: "s2",
                onReport: { _, _, _ in },
                onDisconnect: { secondDisconnected = true },
                completion: { resp, _ in continuation.resume(returning: resp) }
            )
        }
        #expect(secondConn != nil)
        #expect(client.activeSessionCountForTesting == 1)

        // Late error from connection 1 must NOT touch connection 2 or its active session.
        firstConn?.emitError("late_stale_error")
        firstInterruption?()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(!secondDisconnected)
        #expect(client.activeSessionCountForTesting == 1)
        #expect(secondConn?.invalidated == false)
    }

    @MainActor @Test func failedReopenDoesNotClobberActiveSession() async {
        let svc = FakeHelperService()
        svc.onPing = { reply in reply(makePingData()) }
        var openCount = 0
        svc.onOpen = { entryID, _, _, _, _, reply in
            openCount += 1
            if openCount == 1 {
                reply(makeOpenData(entryID: entryID, status: kIOReturnSuccess))
            } else if openCount == 2 {
                // Other live client rejected without releasing our active hold.
                reply(makeOpenData(entryID: entryID, status: kIOReturnBusy, message: "owned_by_other_session"))
            } else {
                // Real same-owner reopen: daemon closed "active-token" before open failed.
                reply(makeOpenData(
                    entryID: entryID,
                    status: kIOReturnExclusiveAccess,
                    message: "kIOReturnExclusiveAccess",
                    releasedPreviousSessionToken: "active-token"
                ))
            }
        }
        var receiverBox: RemoteHIDHelperSupport.RemoteHIDHelperClient?
        let transport = FakeHelperTransport { recv, _, _ in
            receiverBox = recv
            return FakeTransportConnection(service: svc)
        }
        let client = RemoteHIDHelperClient(
            transport: transport,
            timeouts: .init(ping: 5.0, openInterface: 5.0, requestAccess: 5.0, restart: 5.0, restartRepingDelay: 0.05, heartbeatInterval: 0, idleDisconnectDelay: 0)
        )

        var receivedReports = 0
        var disconnected = false
        let _: RemoteHIDHelper.OpenResponse? = await withCheckedContinuation { continuation in
            client.openInterface(
                entryID: 0x22,
                exclusive: true,
                sessionToken: "active-token",
                onReport: { _, _, _ in receivedReports += 1 },
                onDisconnect: { disconnected = true },
                completion: { resp, _ in continuation.resume(returning: resp) }
            )
        }
        #expect(client.activeSessionCountForTesting == 1)

        let otherClientResponse: RemoteHIDHelper.OpenResponse? = await withCheckedContinuation { continuation in
            client.openInterface(
                entryID: 0x22,
                exclusive: true,
                sessionToken: "failed-token",
                onReport: { _, _, _ in },
                onDisconnect: {},
                completion: { resp, _ in continuation.resume(returning: resp) }
            )
        }
        #expect(otherClientResponse?.status == kIOReturnBusy)
        #expect(client.pendingSessionCountForTesting == 0)
        #expect(client.activeSessionCountForTesting == 1)
        #expect(!disconnected)

        // Original active session still receives reports cleanly when it was NOT closed.
        receiverBox?.didReceiveReport(
            entryID: 0x22,
            sessionToken: "active-token",
            sequence: 1,
            monotonicNanos: 100,
            reportID: 1,
            data: Data([0x01, 0x00])
        )
        #expect(await waitUntil { receivedReports == 1 })

        // Real same-owner reopen failure where daemon closed "active-token" clears the stale client session.
        let closedResponse: RemoteHIDHelper.OpenResponse? = await withCheckedContinuation { continuation in
            client.openInterface(
                entryID: 0x22,
                exclusive: true,
                sessionToken: "upgrade-token",
                onReport: { _, _, _ in },
                onDisconnect: {},
                completion: { resp, _ in continuation.resume(returning: resp) }
            )
        }
        #expect(closedResponse?.status == kIOReturnExclusiveAccess)
        #expect(closedResponse?.releasedPreviousSessionToken == "active-token")
        #expect(client.activeSessionCountForTesting == 0)
        #expect(client.pendingSessionCountForTesting == 0)
        #expect(disconnected)
    }

    @Test func ownershipTableProtectsLiveOtherClientAndReplacesDeadClient() {
        var table = RemoteHIDHelper.SeizedOwnershipTable<String, String>()
        var liveClients: Set<String> = ["main-app", "probe-cli"]

        if case let .acquired(replaced, diff) = table.prepareOpen(
            entryID: 0x42,
            requester: "main-app",
            isOwnerAlive: { liveClients.contains($0) }
        ) {
            #expect(replaced == nil)
            #expect(!diff)
        } else {
            Issue.record("Expected first acquire to succeed")
        }
        table.store(entryID: 0x42, ownerID: "main-app", sessionToken: "tok1", context: "ctx1")

        // Another live client is refused.
        if case .ownedByOtherSession = table.prepareOpen(
            entryID: 0x42,
            requester: "probe-cli",
            isOwnerAlive: { liveClients.contains($0) }
        ) {
            // Expected.
        } else {
            Issue.record("Expected live other client to be rejected")
        }

        // Same owner can replace its own hold.
        if case let .acquired(replaced, diff) = table.prepareOpen(
            entryID: 0x42,
            requester: "main-app",
            isOwnerAlive: { liveClients.contains($0) }
        ) {
            #expect(replaced == "ctx1")
            #expect(!diff)
        } else {
            Issue.record("Expected same owner reopen to succeed")
        }
        table.store(entryID: 0x42, ownerID: "main-app", sessionToken: "tok2", context: "ctx2")
        #expect(table.count(for: "main-app") == 1)

        // Release with wrong token fails safely.
        #expect(table.remove(entryID: 0x42, ownerID: "main-app", sessionToken: "tok1") == nil)
        #expect(table.hasEntries(for: "main-app"))
        #expect(table.count(for: "main-app") == 1)

        // Once original owner dies, probe-cli may take over.
        liveClients.remove("main-app")
        if case let .acquired(replaced, diff) = table.prepareOpen(
            entryID: 0x42,
            requester: "probe-cli",
            isOwnerAlive: { liveClients.contains($0) }
        ) {
            #expect(replaced == "ctx2")
            #expect(diff)
            #expect(table.count(for: "main-app") == 0)
        } else {
            Issue.record("Expected dead owner hold to be replaced")
        }
    }

    @Test func sessionLivenessPolicyDetectsHeartbeatTimeoutAndConsoleUserSwitch() {
        let base: UInt64 = 10_000_000_000
        #expect(
            RemoteHIDHelper.SessionLivenessPolicy.evaluate(
                hasOpenInterfaces: false,
                sessionUID: 501,
                activeConsoleUID: 502,
                lastHeartbeatNanos: base,
                nowNanos: base + 20_000_000_000
            ) == nil
        )
        #expect(
            RemoteHIDHelper.SessionLivenessPolicy.evaluate(
                hasOpenInterfaces: true,
                sessionUID: 501,
                activeConsoleUID: 502,
                lastHeartbeatNanos: base,
                nowNanos: base + 1_000_000_000
            ) == .consoleUserChanged
        )
        #expect(
            RemoteHIDHelper.SessionLivenessPolicy.evaluate(
                hasOpenInterfaces: true,
                sessionUID: 501,
                activeConsoleUID: nil,
                lastHeartbeatNanos: base,
                nowNanos: base + 1_000_000_000
            ) == .consoleUserChanged
        )
        #expect(
            RemoteHIDHelper.SessionLivenessPolicy.evaluate(
                hasOpenInterfaces: true,
                sessionUID: 501,
                activeConsoleUID: 501,
                lastHeartbeatNanos: base,
                nowNanos: base + RemoteHIDHelper.SessionLivenessPolicy.defaultHeartbeatTimeoutNanos
            ) == nil
        )
        #expect(
            RemoteHIDHelper.SessionLivenessPolicy.evaluate(
                hasOpenInterfaces: true,
                sessionUID: 501,
                activeConsoleUID: 501,
                lastHeartbeatNanos: base,
                nowNanos: base + RemoteHIDHelper.SessionLivenessPolicy.defaultHeartbeatTimeoutNanos + 1
            ) == .heartbeatExpired
        )
    }

    @Test func multiInterfaceCandidateSelectionSkipsFailedEntryID() {
        struct MockCandidate: Equatable {
            let entryID: UInt64
            let eligible: Bool
        }
        let candidates = [
            MockCandidate(entryID: 0, eligible: true),     // invalid entryID
            MockCandidate(entryID: 0x10, eligible: true),  // previously failed
            MockCandidate(entryID: 0x20, eligible: false), // ineligible (wrong family / excluded)
            MockCandidate(entryID: 0x30, eligible: true),  // valid fallback
        ]
        #expect(
            HIDRemoteMonitor.fallbackCandidatesToAttempt(
                candidates: candidates,
                entryID: \.entryID,
                failed: [0x10],
                isEligible: \.eligible,
                isDiscovery: false
            ) == [MockCandidate(entryID: 0x30, eligible: true)]
        )
        #expect(
            HIDRemoteMonitor.fallbackCandidatesToAttempt(
                candidates: candidates,
                entryID: \.entryID,
                failed: [0x10, 0x30],
                isEligible: \.eligible,
                isDiscovery: false
            ).isEmpty
        )
        #expect(
            HIDRemoteMonitor.fallbackCandidatesToAttempt(
                candidates: candidates,
                entryID: \.entryID,
                failed: [0x10, 0x30],
                isEligible: \.eligible,
                isDiscovery: true
            ).isEmpty
        )
    }

    @MainActor @Test func replayedReleaseClearsHIDActiveUsagesWhilePreservingGATTUsages() {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let monitor = HIDRemoteMonitor(
            settings: settings,
            diagnosticLogger: { _ in }
        )
        monitor.gattActiveUsages = [RemoteButton.mute.hidUsage]
        monitor.hidActiveUsages = [RemoteButton.ok.hidUsage]
        monitor.activeUsages = [RemoteButton.mute.hidUsage, RemoteButton.ok.hidUsage]

        monitor.processParsedReport(
            reportID: 1,
            data: Data([0x01, 0x00]),
            source: "device",
            parsed: .init(mappedUsages: [], observedPassthroughUsages: [])
        )

        #expect(monitor.hidActiveUsages.isEmpty)
        #expect(monitor.gattActiveUsages == [RemoteButton.mute.hidUsage])
    }

    @MainActor @Test func g10sOutputReadinessRequiresAccessibilityAndPostEventAccess() {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let monitor = HIDRemoteMonitor(
            settings: settings,
            permissionSnapshot: {
                HIDPermissionSnapshot(
                    inputMonitoringGranted: true,
                    accessibilityGranted: true,
                    postEventAccessGranted: false
                )
            },
            diagnosticLogger: { _ in }
        )
        #expect(!monitor.isAirMouseOutputReady)
        #expect(!HIDRemoteMonitor.shouldAttemptSeizure(for: .g10sProBT, outputReady: monitor.isAirMouseOutputReady))

        let readyMonitor = HIDRemoteMonitor(
            settings: settings,
            permissionSnapshot: {
                HIDPermissionSnapshot(
                    inputMonitoringGranted: true,
                    accessibilityGranted: true,
                    postEventAccessGranted: true
                )
            },
            diagnosticLogger: { _ in }
        )
        #expect(readyMonitor.isAirMouseOutputReady)
        #expect(HIDRemoteMonitor.shouldAttemptSeizure(for: .g10sProBT, outputReady: readyMonitor.isAirMouseOutputReady))
    }

    @Test func airMouseReleaseResetsClickCountAndCoherenceHandlesRapidAndExternalMoves() {
        let displays = [CGRect(x: 0, y: 0, width: 200, height: 200)]
        var state = AirMouseState()

        // First click + release (not held at disconnect time).
        _ = state.actions(for: .init(buttons: 1, deltaX: 0, deltaY: 0, wheel: 0), currentLocation: CGPoint(x: 10, y: 10), displays: displays, now: 1.0, doubleClickInterval: 0.5)
        _ = state.actions(for: .init(buttons: 0, deltaX: 0, deltaY: 0, wheel: 0), currentLocation: CGPoint(x: 10, y: 10), displays: displays, now: 1.05, doubleClickInterval: 0.5)

        // Disconnect reset clears click count even when button is already released.
        #expect(state.releaseActions(currentLocation: CGPoint(x: 10, y: 10)).isEmpty)
        let afterReconnect = state.actions(for: .init(buttons: 1, deltaX: 0, deltaY: 0, wheel: 0), currentLocation: CGPoint(x: 10, y: 10), displays: displays, now: 1.15, doubleClickInterval: 0.5)
        #expect(afterReconnect == [.leftDown(point: CGPoint(x: 10, y: 10), clickCount: 1)])

        // Cursor coherence integrates from lastTarget when macOS hasn't applied the move yet.
        #expect(
            AirMouseState.resolveCursorOrigin(
                systemLocation: CGPoint(x: 10, y: 10),
                lastOrigin: CGPoint(x: 10, y: 10),
                lastTarget: CGPoint(x: 20, y: 25),
                now: 1.205,
                lastPostedAt: 1.200
            ) == CGPoint(x: 20, y: 25)
        )
        // Follows external trackpad/mouse movement immediately.
        #expect(
            AirMouseState.resolveCursorOrigin(
                systemLocation: CGPoint(x: 80, y: 90),
                lastOrigin: CGPoint(x: 10, y: 10),
                lastTarget: CGPoint(x: 20, y: 25),
                now: 1.205,
                lastPostedAt: 1.200
            ) == CGPoint(x: 80, y: 90)
        )
        // Missing system cursor falls back to lastTarget, or skips when none exists.
        #expect(
            AirMouseState.resolveEffectiveOrigin(
                systemLocation: nil,
                lastOrigin: CGPoint(x: 10, y: 10),
                lastTarget: CGPoint(x: 20, y: 25),
                now: 1.205,
                lastPostedAt: 1.200
            ) == CGPoint(x: 20, y: 25)
        )
        #expect(
            AirMouseState.resolveEffectiveOrigin(
                systemLocation: nil,
                lastOrigin: nil,
                lastTarget: nil,
                now: 1.205,
                lastPostedAt: nil
            ) == nil
        )
    }

    @MainActor @Test func idleClientDisconnectsConnectionAfterDelayWhenNoSessionsRemain() async {
        #expect(RemoteHIDHelperClient.Timeouts.default.idleDisconnectDelay == 180.0)
        let svc = FakeHelperService()
        svc.onPing = { reply in reply(makePingData()) }
        let transport = FakeHelperTransport { _, _, _ in FakeTransportConnection(service: svc) }
        let client = RemoteHIDHelperClient(
            transport: transport,
            timeouts: .init(
                ping: 0.5,
                openInterface: 0.5,
                requestAccess: 0.5,
                restart: 0.5,
                restartRepingDelay: 0.05,
                heartbeatInterval: 0,
                idleDisconnectDelay: 0.06
            )
        )

        let status = await withCheckedContinuation { continuation in
            client.refreshStatus { continuation.resume(returning: $0) }
        }
        #expect(status == .ready(bundleVersion: "test (1)"))
        #expect(client.isConnectedForTesting)

        #expect(await waitUntil { !client.isConnectedForTesting })
        #expect(transport.connections.first?.invalidated == true)
    }

    @MainActor @Test func probeSuccessOnAnotherInterfaceDoesNotCancelPendingRetry() {
        // Order 1: interface A fails first, then interface B succeeds.
        let settings1 = AppSettings(defaults: EphemeralUserDefaults())
        let scheduler1 = ControlledTestScheduler()
        let monitor1 = HIDRemoteMonitor(
            settings: settings1,
            scheduler: scheduler1,
            diagnosticLogger: { _ in }
        )
        var retryFired1 = 0
        monitor1.helperReconnectHandler = { retryFired1 += 1 }
        monitor1.recordProbeTransientFailure(entryID: 0xA)
        #expect(monitor1.pendingProbeRetryEntryIDs == [0xA])
        #expect(monitor1.helperReconnectAttempts == 1)
        #expect(scheduler1.activeCount == 1)

        monitor1.recordProbeSuccess(entryID: 0xB)
        #expect(monitor1.pendingProbeRetryEntryIDs == [0xA])
        #expect(monitor1.helperReconnectAttempts == 1)
        #expect(scheduler1.activeCount == 1)

        scheduler1.advance(to: 500)
        #expect(retryFired1 == 1)

        monitor1.recordProbeSuccess(entryID: 0xA)
        #expect(monitor1.pendingProbeRetryEntryIDs.isEmpty)
        #expect(monitor1.helperReconnectAttempts == 0)

        // Order 2: interface B succeeds first, then interface A fails.
        let settings2 = AppSettings(defaults: EphemeralUserDefaults())
        let scheduler2 = ControlledTestScheduler()
        let monitor2 = HIDRemoteMonitor(
            settings: settings2,
            scheduler: scheduler2,
            diagnosticLogger: { _ in }
        )
        var retryFired2 = 0
        monitor2.helperReconnectHandler = { retryFired2 += 1 }
        monitor2.recordProbeSuccess(entryID: 0xB)
        #expect(monitor2.pendingProbeRetryEntryIDs.isEmpty)
        #expect(monitor2.helperReconnectAttempts == 0)

        monitor2.recordProbeTransientFailure(entryID: 0xA)
        #expect(monitor2.pendingProbeRetryEntryIDs == [0xA])
        #expect(monitor2.helperReconnectAttempts == 1)
        #expect(scheduler2.activeCount == 1)

        scheduler2.advance(to: 500)
        #expect(retryFired2 == 1)

        monitor2.recordProbeSuccess(entryID: 0xA)
        #expect(monitor2.pendingProbeRetryEntryIDs.isEmpty)
        #expect(monitor2.helperReconnectAttempts == 0)
    }

    @Test func discoveryFallbackRestoresAllRemainingProbeCandidatesWhileTargetedTriesOneAtATime() {
        struct MockCandidate: Equatable {
            let entryID: UInt64
            let eligible: Bool
        }
        let candidates = [
            MockCandidate(entryID: 0xA, eligible: true),
            MockCandidate(entryID: 0xB, eligible: true),
            MockCandidate(entryID: 0xC, eligible: true),
            MockCandidate(entryID: 0xD, eligible: false),
        ]

        let discoveryResult = HIDRemoteMonitor.fallbackCandidatesToAttempt(
            candidates: candidates,
            entryID: \.entryID,
            failed: [0xA],
            isEligible: \.eligible,
            isDiscovery: true
        )
        #expect(discoveryResult == [
            MockCandidate(entryID: 0xB, eligible: true),
            MockCandidate(entryID: 0xC, eligible: true),
        ])

        let targetedFirst = HIDRemoteMonitor.fallbackCandidatesToAttempt(
            candidates: candidates,
            entryID: \.entryID,
            failed: [0xA],
            isEligible: \.eligible,
            isDiscovery: false
        )
        #expect(targetedFirst == [MockCandidate(entryID: 0xB, eligible: true)])

        let targetedAfterBFails = HIDRemoteMonitor.fallbackCandidatesToAttempt(
            candidates: candidates,
            entryID: \.entryID,
            failed: [0xA, 0xB],
            isEligible: \.eligible,
            isDiscovery: false
        )
        #expect(targetedAfterBFails == [MockCandidate(entryID: 0xC, eligible: true)])
    }

    @MainActor @Test func selfLeafCertificateSHA1HexIsStableAcrossCalls() async {
        let first = RemoteHIDHelper.selfLeafCertificateSHA1Hex()
        let second = RemoteHIDHelper.selfLeafCertificateSHA1Hex()
        let fromBackground = await Task.detached {
            RemoteHIDHelper.selfLeafCertificateSHA1Hex()
        }.value
        #expect(first == second)
        #expect(first == fromBackground)
    }

    @MainActor @Test func probeDisconnectRetryIsNotCancelledByAnotherInterfaceSuccess() {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let scheduler = ControlledTestScheduler()
        let monitor = HIDRemoteMonitor(
            settings: settings,
            scheduler: scheduler,
            diagnosticLogger: { _ in }
        )
        var retryFired = 0
        monitor.helperReconnectHandler = { retryFired += 1 }

        // Interface A opened, then disconnected unexpectedly, then interface B opened.
        monitor.recordProbeSuccess(entryID: 0xA)
        monitor.handleProbeDisconnect(entryID: 0xA)
        #expect(monitor.pendingProbeRetryEntryIDs == [0xA])
        #expect(monitor.helperReconnectAttempts == 1)
        #expect(scheduler.activeCount == 1)

        monitor.recordProbeSuccess(entryID: 0xB)
        #expect(monitor.pendingProbeRetryEntryIDs == [0xA])
        #expect(monitor.helperReconnectAttempts == 1)
        #expect(scheduler.activeCount == 1)

        scheduler.advance(to: 500)
        #expect(retryFired == 1)

        monitor.recordProbeSuccess(entryID: 0xA)
        #expect(monitor.pendingProbeRetryEntryIDs.isEmpty)
        #expect(monitor.helperReconnectAttempts == 0)
    }

    @MainActor @Test func removingPendingActivationSchedulesCandidateRecovery() {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let scheduler = ControlledTestScheduler()
        let monitor = HIDRemoteMonitor(
            settings: settings,
            scheduler: scheduler,
            diagnosticLogger: { _ in }
        )
        var recoveryFired = 0
        monitor.helperReconnectHandler = { recoveryFired += 1 }
        monitor.pendingActivateEntryID = 0xA
        monitor.pendingActivateToken = "tok-a"
        monitor.pendingActivateFingerprint = "fp-a"

        monitor.handlePendingActivationRemoved(entryID: 0xA)

        #expect(monitor.pendingActivateEntryID == nil)
        #expect(monitor.pendingActivateToken == nil)
        #expect(monitor.pendingActivateFingerprint == nil)
        #expect(monitor.helperReconnectAttempts == 1)
        #expect(scheduler.activeCount == 1)

        scheduler.advance(to: 500)
        #expect(recoveryFired == 1)
    }

    @MainActor @Test func staleRefreshStatusDoesNotOverwriteNewerReadyStatus() async {
        var pingCount = 0
        var deferredFirstReply: ((Data?) -> Void)?
        let service = FakeHelperService()
        service.onPing = { reply in
            pingCount += 1
            if pingCount == 1 {
                deferredFirstReply = reply
            } else {
                reply(makePingData(granted: true))
            }
        }
        let transport = FakeHelperTransport { _, _, _ in FakeTransportConnection(service: service) }
        let client = RemoteHIDHelperClient(
            transport: transport,
            timeouts: .init(
                ping: 5.0,
                openInterface: 5.0,
                requestAccess: 5.0,
                restart: 5.0,
                restartRepingDelay: 0.05,
                heartbeatInterval: 0,
                idleDisconnectDelay: 0
            )
        )

        var firstStatus: RemoteHIDHelperStatus?
        var secondStatus: RemoteHIDHelperStatus?
        client.refreshStatus(restartIfDenied: false) { status in
            firstStatus = status
        }
        #expect(await waitUntil { deferredFirstReply != nil })

        client.refreshStatus(restartIfDenied: false) { status in
            secondStatus = status
        }
        #expect(await waitUntil { secondStatus != nil })
        #expect(secondStatus == .ready(bundleVersion: "test (1)"))
        #expect(client.latestAppliedStatus == .ready(bundleVersion: "test (1)"))

        deferredFirstReply?(makePingData(granted: false))
        #expect(await waitUntil { firstStatus != nil })
        #expect(firstStatus == .ready(bundleVersion: "test (1)"))
        #expect(client.latestAppliedStatus == .ready(bundleVersion: "test (1)"))
    }

    @MainActor @Test func passiveRefreshStatusDoesNotRestartDeniedDaemon() async {
        var restartCalls = 0
        let service = FakeHelperService()
        service.onPing = { reply in reply(makePingData(granted: false)) }
        service.onRestart = { reply in
            restartCalls += 1
            reply()
        }
        let transport = FakeHelperTransport { _, _, _ in FakeTransportConnection(service: service) }
        let client = RemoteHIDHelperClient(
            transport: transport,
            timeouts: .init(
                ping: 5.0,
                openInterface: 5.0,
                requestAccess: 5.0,
                restart: 5.0,
                restartRepingDelay: 0.05,
                heartbeatInterval: 0,
                idleDisconnectDelay: 0
            )
        )

        let first = await withCheckedContinuation { continuation in
            client.refreshStatus(restartIfDenied: false) { continuation.resume(returning: $0) }
        }
        let second = await withCheckedContinuation { continuation in
            client.refreshStatus(restartIfDenied: false) { continuation.resume(returning: $0) }
        }
        #expect(first == .needsInputMonitoring(bundleVersion: "test (1)"))
        #expect(second == .needsInputMonitoring(bundleVersion: "test (1)"))
        #expect(restartCalls == 0)
    }

    @MainActor @Test func staleRefreshStatusDoesNotTriggerDaemonRestartWhenNewerQueryIsReady() async {
        var pingCount = 0
        var restartCalls = 0
        var deferredFirstReply: ((Data?) -> Void)?
        let service = FakeHelperService()
        service.onPing = { reply in
            pingCount += 1
            if pingCount == 1 {
                deferredFirstReply = reply
            } else {
                reply(makePingData(granted: true))
            }
        }
        service.onRestart = { reply in
            restartCalls += 1
            reply()
        }
        let transport = FakeHelperTransport { _, _, _ in FakeTransportConnection(service: service) }
        let client = RemoteHIDHelperClient(
            transport: transport,
            timeouts: .init(
                ping: 5.0,
                openInterface: 5.0,
                requestAccess: 5.0,
                restart: 5.0,
                restartRepingDelay: 0.05,
                heartbeatInterval: 0,
                idleDisconnectDelay: 0
            )
        )

        var firstStatus: RemoteHIDHelperStatus?
        var secondStatus: RemoteHIDHelperStatus?
        client.refreshStatus(restartIfDenied: true) { status in
            firstStatus = status
        }
        #expect(await waitUntil { deferredFirstReply != nil })

        client.refreshStatus(restartIfDenied: false) { status in
            secondStatus = status
        }
        #expect(await waitUntil { secondStatus != nil })
        #expect(secondStatus == .ready(bundleVersion: "test (1)"))
        #expect(client.latestAppliedStatus == .ready(bundleVersion: "test (1)"))

        deferredFirstReply?(makePingData(granted: false))
        #expect(await waitUntil { firstStatus != nil })
        #expect(firstStatus == .ready(bundleVersion: "test (1)"))
        #expect(client.latestAppliedStatus == .ready(bundleVersion: "test (1)"))
        #expect(restartCalls == 0)
    }

    @MainActor @Test func deniedInputMonitoringNeverSendsOpenInterfaceAcrossRepeatedAttempts() async {
        var granted = false
        var pingCalls = 0
        var openCalls = 0
        let service = FakeHelperService()
        service.onPing = { reply in
            pingCalls += 1
            reply(makePingData(granted: granted))
        }
        service.onOpen = { entryID, exclusive, _, _, _, reply in
            openCalls += 1
            reply(makeOpenData(entryID: entryID, status: kIOReturnSuccess, exclusive: exclusive))
        }
        let transport = FakeHelperTransport { _, _, _ in FakeTransportConnection(service: service) }
        let client = RemoteHIDHelperClient(
            transport: transport,
            timeouts: .init(
                ping: 5.0,
                openInterface: 5.0,
                requestAccess: 5.0,
                restart: 5.0,
                restartRepingDelay: 0.05,
                heartbeatInterval: 0,
                idleDisconnectDelay: 0
            )
        )

        let firstFailure: RemoteHIDHelperStatus? = await withCheckedContinuation { continuation in
            client.openInterface(
                entryID: 0x10,
                exclusive: true,
                sessionToken: "t1",
                onReport: { _, _, _ in },
                onDisconnect: {},
                completion: { _, err in continuation.resume(returning: err) }
            )
        }
        let secondFailure: RemoteHIDHelperStatus? = await withCheckedContinuation { continuation in
            client.openInterface(
                entryID: 0x20,
                exclusive: true,
                sessionToken: "t2",
                onReport: { _, _, _ in },
                onDisconnect: {},
                completion: { _, err in continuation.resume(returning: err) }
            )
        }
        #expect(firstFailure == .needsInputMonitoring(bundleVersion: "test (1)"))
        #expect(secondFailure == .needsInputMonitoring(bundleVersion: "test (1)"))
        #expect(openCalls == 0)

        // Once Input Monitoring is granted, handshake runs again and subsequent opens reuse the cached state.
        granted = true
        let pingsBeforeGrant = pingCalls
        let firstOpen: RemoteHIDHelper.OpenResponse? = await withCheckedContinuation { continuation in
            client.openInterface(
                entryID: 0x10,
                exclusive: true,
                sessionToken: "t3",
                onReport: { _, _, _ in },
                onDisconnect: {},
                completion: { resp, _ in continuation.resume(returning: resp) }
            )
        }
        let secondOpen: RemoteHIDHelper.OpenResponse? = await withCheckedContinuation { continuation in
            client.openInterface(
                entryID: 0x20,
                exclusive: true,
                sessionToken: "t4",
                onReport: { _, _, _ in },
                onDisconnect: {},
                completion: { resp, _ in continuation.resume(returning: resp) }
            )
        }
        #expect(firstOpen?.status == kIOReturnSuccess)
        #expect(secondOpen?.status == kIOReturnSuccess)
        #expect(openCalls == 2)
        #expect(pingCalls == pingsBeforeGrant + 1)
    }

    @MainActor @Test func stalePingDoesNotClearVerifiedListenAccessFastPath() async {
        var pingCalls = 0
        var openCalls = 0
        var deferredFirstReply: ((Data?) -> Void)?
        let service = FakeHelperService()
        service.onPing = { reply in
            pingCalls += 1
            if pingCalls == 1 {
                deferredFirstReply = reply
            } else {
                reply(makePingData(granted: true))
            }
        }
        service.onOpen = { entryID, exclusive, _, _, _, reply in
            openCalls += 1
            reply(makeOpenData(entryID: entryID, status: kIOReturnSuccess, exclusive: exclusive))
        }
        let transport = FakeHelperTransport { _, _, _ in FakeTransportConnection(service: service) }
        let client = RemoteHIDHelperClient(
            transport: transport,
            timeouts: .init(
                ping: 5.0,
                openInterface: 5.0,
                requestAccess: 5.0,
                restart: 5.0,
                restartRepingDelay: 0.05,
                heartbeatInterval: 0,
                idleDisconnectDelay: 0
            )
        )

        var firstStatus: RemoteHIDHelperStatus?
        var secondStatus: RemoteHIDHelperStatus?
        client.refreshStatus(restartIfDenied: false) { firstStatus = $0 }
        #expect(await waitUntil { deferredFirstReply != nil })

        client.refreshStatus(restartIfDenied: false) { secondStatus = $0 }
        #expect(await waitUntil { secondStatus == .ready(bundleVersion: "test (1)") })

        // Late denied reply from ping 1 must NOT clear the fast-path grant recorded by ping 2.
        deferredFirstReply?(makePingData(granted: false))
        #expect(await waitUntil { firstStatus != nil })
        #expect(firstStatus == .ready(bundleVersion: "test (1)"))

        let opened: RemoteHIDHelper.OpenResponse? = await withCheckedContinuation { continuation in
            client.openInterface(
                entryID: 0x33,
                exclusive: true,
                sessionToken: "fast",
                onReport: { _, _, _ in },
                onDisconnect: {},
                completion: { resp, _ in continuation.resume(returning: resp) }
            )
        }
        #expect(opened?.status == kIOReturnSuccess)
        #expect(openCalls == 1)
        #expect(pingCalls == 2)
    }

    @MainActor @Test func requestInputMonitoringAccessDoesNotBypassPingHandshakeForOpenInterface() async {
        var pinged = false
        var pingCalls = 0
        var openCalls = 0
        let service = FakeHelperService()
        service.onRequestAccess = { reply in
            reply(makePingData(granted: true))
        }
        service.onPing = { reply in
            pinged = true
            pingCalls += 1
            reply(makePingData(granted: true))
        }
        service.onOpen = { entryID, exclusive, _, _, _, reply in
            openCalls += 1
            if !pinged {
                reply(makeOpenData(entryID: entryID, status: kIOReturnNotReady, exclusive: exclusive, message: "handshake_required"))
            } else {
                reply(makeOpenData(entryID: entryID, status: kIOReturnSuccess, exclusive: exclusive))
            }
        }
        let transport = FakeHelperTransport { _, _, _ in FakeTransportConnection(service: service) }
        let client = RemoteHIDHelperClient(
            transport: transport,
            timeouts: .init(
                ping: 5.0,
                openInterface: 5.0,
                requestAccess: 5.0,
                restart: 5.0,
                restartRepingDelay: 0.05,
                heartbeatInterval: 0,
                idleDisconnectDelay: 0
            )
        )

        let accessStatus: RemoteHIDHelperStatus = await withCheckedContinuation { continuation in
            client.requestInputMonitoringAccess { status in
                continuation.resume(returning: status)
            }
        }
        #expect(accessStatus == .ready(bundleVersion: "test (1)"))
        #expect(pingCalls == 0)

        let opened: RemoteHIDHelper.OpenResponse? = await withCheckedContinuation { continuation in
            client.openInterface(
                entryID: 0x44,
                exclusive: true,
                sessionToken: "after-access",
                onReport: { _, _, _ in },
                onDisconnect: {},
                completion: { resp, _ in continuation.resume(returning: resp) }
            )
        }
        #expect(pingCalls == 1)
        #expect(openCalls == 1)
        #expect(opened?.status == kIOReturnSuccess)
    }

    @MainActor @Test func notReadyOpenResponseClearsVerifiedProtocolFastPath() async {
        var pingCalls = 0
        var openCalls = 0
        let service = FakeHelperService()
        service.onPing = { reply in
            pingCalls += 1
            reply(makePingData(granted: true))
        }
        service.onOpen = { entryID, exclusive, _, _, _, reply in
            openCalls += 1
            if openCalls == 1 {
                reply(makeOpenData(entryID: entryID, status: kIOReturnNotReady, exclusive: exclusive, message: "handshake_required"))
            } else {
                reply(makeOpenData(entryID: entryID, status: kIOReturnSuccess, exclusive: exclusive))
            }
        }
        let transport = FakeHelperTransport { _, _, _ in FakeTransportConnection(service: service) }
        let client = RemoteHIDHelperClient(
            transport: transport,
            timeouts: .init(
                ping: 5.0,
                openInterface: 5.0,
                requestAccess: 5.0,
                restart: 5.0,
                restartRepingDelay: 0.05,
                heartbeatInterval: 0,
                idleDisconnectDelay: 0
            )
        )

        let firstOpen: RemoteHIDHelper.OpenResponse? = await withCheckedContinuation { continuation in
            client.openInterface(
                entryID: 0x55,
                exclusive: true,
                sessionToken: "nr1",
                onReport: { _, _, _ in },
                onDisconnect: {},
                completion: { resp, _ in continuation.resume(returning: resp) }
            )
        }
        #expect(firstOpen?.status == kIOReturnNotReady)
        #expect(pingCalls == 1)
        #expect(openCalls == 1)

        let secondOpen: RemoteHIDHelper.OpenResponse? = await withCheckedContinuation { continuation in
            client.openInterface(
                entryID: 0x55,
                exclusive: true,
                sessionToken: "nr2",
                onReport: { _, _, _ in },
                onDisconnect: {},
                completion: { resp, _ in continuation.resume(returning: resp) }
            )
        }
        #expect(secondOpen?.status == kIOReturnSuccess)
        #expect(pingCalls == 2)
        #expect(openCalls == 2)
    }

    @MainActor @Test func restartRepingTimeoutPreservesNeedsInputMonitoringInsteadOfUnreachable() async {
        var pingCalls = 0
        var restartCalls = 0
        let service = FakeHelperService()
        service.onPing = { reply in
            pingCalls += 1
            if pingCalls == 1 {
                reply(makePingData(granted: false))
            }
            // Simulate a throttled daemon that never replies before the ping timeout.
        }
        service.onRestart = { reply in
            restartCalls += 1
            reply()
        }
        let transport = FakeHelperTransport { _, _, _ in FakeTransportConnection(service: service) }
        let client = RemoteHIDHelperClient(
            transport: transport,
            timeouts: .init(
                ping: 0.15,
                openInterface: 1.0,
                requestAccess: 1.0,
                restart: 1.0,
                restartRepingDelay: 0.05,
                heartbeatInterval: 0,
                idleDisconnectDelay: 0
            )
        )

        let resolved: RemoteHIDHelperStatus = await withCheckedContinuation { continuation in
            client.refreshStatus(restartIfDenied: true) { status in
                continuation.resume(returning: status)
            }
        }
        #expect(restartCalls == 1)
        #expect(pingCalls == 2)
        #expect(resolved == .needsInputMonitoring(bundleVersion: "test (1)"))
        #expect(client.latestAppliedStatus == .needsInputMonitoring(bundleVersion: "test (1)"))
    }

    @MainActor @Test func restartRepingTransitionsToReadyWhenPermissionIsGranted() async {
        var pingCalls = 0
        var restartCalls = 0
        let service = FakeHelperService()
        service.onPing = { reply in
            pingCalls += 1
            reply(makePingData(granted: pingCalls >= 2))
        }
        service.onRestart = { reply in
            restartCalls += 1
            reply()
        }
        let transport = FakeHelperTransport { _, _, _ in FakeTransportConnection(service: service) }
        let client = RemoteHIDHelperClient(
            transport: transport,
            timeouts: .init(
                ping: 1.0,
                openInterface: 1.0,
                requestAccess: 1.0,
                restart: 1.0,
                restartRepingDelay: 0.05,
                heartbeatInterval: 0,
                idleDisconnectDelay: 0
            )
        )

        let resolved: RemoteHIDHelperStatus = await withCheckedContinuation { continuation in
            client.refreshStatus(restartIfDenied: true) { status in
                continuation.resume(returning: status)
            }
        }
        #expect(restartCalls == 1)
        #expect(pingCalls == 2)
        #expect(resolved == .ready(bundleVersion: "test (1)"))
        #expect(client.latestAppliedStatus == .ready(bundleVersion: "test (1)"))
    }

    @MainActor @Test func rapidForceRestartAndConcurrentRefreshAreCoalescedAndThrottled() async {
        var pingCalls = 0
        var restartCalls = 0
        var deferredRestartReply: (() -> Void)?
        let service = FakeHelperService()
        service.onPing = { reply in
            pingCalls += 1
            reply(makePingData(granted: false))
        }
        service.onRestart = { reply in
            restartCalls += 1
            deferredRestartReply = reply
        }
        let transport = FakeHelperTransport { _, _, _ in FakeTransportConnection(service: service) }
        let client = RemoteHIDHelperClient(
            transport: transport,
            timeouts: .init(
                ping: 1.0,
                openInterface: 1.0,
                requestAccess: 1.0,
                restart: 5.0,
                restartRepingDelay: 0.05,
                manualRestartCooldown: 5.0,
                heartbeatInterval: 0,
                idleDisconnectDelay: 0
            )
        )

        var firstStatus: RemoteHIDHelperStatus?
        var secondStatus: RemoteHIDHelperStatus?
        client.refreshStatus(restartIfDenied: true, forceRestart: true) { firstStatus = $0 }
        #expect(await waitUntil { deferredRestartReply != nil })
        #expect(pingCalls == 1)
        #expect(restartCalls == 1)

        // Coalesced while the first restart is still in flight.
        client.refreshStatus(restartIfDenied: true, forceRestart: true) { secondStatus = $0 }
        #expect(pingCalls == 1)
        #expect(restartCalls == 1)
        #expect(secondStatus == nil)

        deferredRestartReply?()
        #expect(await waitUntil { firstStatus != nil && secondStatus != nil })
        #expect(firstStatus == .needsInputMonitoring(bundleVersion: "test (1)"))
        #expect(secondStatus == .needsInputMonitoring(bundleVersion: "test (1)"))
        #expect(pingCalls == 2)
        #expect(restartCalls == 1)

        // Rapid manual refresh inside manualRestartCooldown pings again without triggering another restart.
        let thirdStatus: RemoteHIDHelperStatus = await withCheckedContinuation { continuation in
            client.refreshStatus(restartIfDenied: true, forceRestart: true) { continuation.resume(returning: $0) }
        }
        #expect(thirdStatus == .needsInputMonitoring(bundleVersion: "test (1)"))
        #expect(pingCalls == 3)
        #expect(restartCalls == 1)
    }

    @MainActor @Test func manualRestartCooldownIsAnchoredToRestartCompletion() async {
        var pingCalls = 0
        var restartCalls = 0
        let service = FakeHelperService()
        service.onPing = { reply in
            pingCalls += 1
            reply(makePingData(granted: false))
        }
        service.onRestart = { reply in
            restartCalls += 1
            reply()
        }
        let transport = FakeHelperTransport { _, _, _ in FakeTransportConnection(service: service) }
        let client = RemoteHIDHelperClient(
            transport: transport,
            timeouts: .init(
                ping: 1.0,
                openInterface: 1.0,
                requestAccess: 1.0,
                restart: 5.0,
                restartRepingDelay: 0.20,
                manualRestartCooldown: 0.15,
                heartbeatInterval: 0,
                idleDisconnectDelay: 0
            )
        )

        let firstStatus: RemoteHIDHelperStatus = await withCheckedContinuation { continuation in
            client.refreshStatus(restartIfDenied: true, forceRestart: true) { continuation.resume(returning: $0) }
        }
        #expect(firstStatus == .needsInputMonitoring(bundleVersion: "test (1)"))
        #expect(pingCalls == 2)
        #expect(restartCalls == 1)

        // Because the restart cycle (0.20s) exceeded manualRestartCooldown (0.15s),
        // an immediate follow-up still stays within the post-completion quiet window.
        let secondStatus: RemoteHIDHelperStatus = await withCheckedContinuation { continuation in
            client.refreshStatus(restartIfDenied: true, forceRestart: true) { continuation.resume(returning: $0) }
        }
        #expect(secondStatus == .needsInputMonitoring(bundleVersion: "test (1)"))
        #expect(pingCalls == 3)
        #expect(restartCalls == 1)
    }
}
