import Foundation
import IOKit
import IOKit.hid
import os
import RemoteHIDHelperSupport

enum RemoteHIDHelperStatus: Equatable, Sendable {
    case unknown
    case notInstalled
    case unsignedBuild
    case protocolMismatch(expected: Int, actual: Int, bundleVersion: String)
    case unreachable(String)
    case needsInputMonitoring(bundleVersion: String)
    case ready(bundleVersion: String)

    var isInstalled: Bool {
        switch self {
        case .notInstalled, .unknown: return false
        case .unsignedBuild, .protocolMismatch, .unreachable, .needsInputMonitoring, .ready: return true
        }
    }

    var isReady: Bool {
        if case .ready = self { return true }
        return false
    }

    var bundleVersion: String? {
        switch self {
        case let .needsInputMonitoring(version),
             let .ready(version),
             let .protocolMismatch(_, _, version):
            return version
        case .unknown, .notInstalled, .unsignedBuild, .unreachable:
            return nil
        }
    }
}

protocol RemoteHIDHelperTransportConnection: AnyObject {
    func proxy(errorHandler: @escaping @Sendable (Error) -> Void) -> RemoteHIDHelperService?
    func invalidate()
}

@MainActor
protocol RemoteHIDHelperTransport: AnyObject {
    func isHelperBundleInstalled() -> Bool
    func hasSigningRequirement() -> Bool
    func makeConnection(
        receiver: RemoteHIDHelperSupport.RemoteHIDHelperClient,
        onInterruption: @escaping @Sendable () -> Void,
        onInvalidation: @escaping @Sendable () -> Void
    ) -> RemoteHIDHelperTransportConnection?
}

private final class XPCTransportConnection: RemoteHIDHelperTransportConnection {
    private let connection: NSXPCConnection

    init(connection: NSXPCConnection) {
        self.connection = connection
    }

    func proxy(errorHandler: @escaping @Sendable (Error) -> Void) -> RemoteHIDHelperService? {
        connection.remoteObjectProxyWithErrorHandler(errorHandler) as? RemoteHIDHelperService
    }

    func invalidate() {
        connection.interruptionHandler = nil
        connection.invalidationHandler = nil
        connection.invalidate()
    }
}

@MainActor
private final class SystemXPCTransport: RemoteHIDHelperTransport {
    func isHelperBundleInstalled() -> Bool {
        FileManager.default.fileExists(atPath: RemoteHIDHelper.installedHelperBundlePath)
    }

    func hasSigningRequirement() -> Bool {
        RemoteHIDHelper.helperRequirementForSelf() != nil
    }

    func makeConnection(
        receiver: RemoteHIDHelperSupport.RemoteHIDHelperClient,
        onInterruption: @escaping @Sendable () -> Void,
        onInvalidation: @escaping @Sendable () -> Void
    ) -> RemoteHIDHelperTransportConnection? {
        guard let helperRequirement = RemoteHIDHelper.helperRequirementForSelf() else {
            return nil
        }
        let conn = NSXPCConnection(
            machServiceName: RemoteHIDHelper.machServiceName,
            options: .privileged
        )
        conn.setCodeSigningRequirement(helperRequirement)
        conn.remoteObjectInterface = NSXPCInterface(with: RemoteHIDHelperService.self)
        conn.exportedInterface = NSXPCInterface(with: RemoteHIDHelperSupport.RemoteHIDHelperClient.self)
        conn.exportedObject = receiver
        conn.interruptionHandler = onInterruption
        conn.invalidationHandler = onInvalidation
        conn.resume()
        return XPCTransportConnection(connection: conn)
    }
}

@MainActor
final class RemoteHIDHelperClient {
    static let shared = RemoteHIDHelperClient()

    struct Timeouts: Sendable {
        var ping: TimeInterval = 3.0
        var openInterface: TimeInterval = 4.0
        var requestAccess: TimeInterval = 5.0
        var restart: TimeInterval = 3.0
        var restartRepingDelay: TimeInterval = 0.25
        var automaticRestartCooldown: TimeInterval = RemoteHIDHelperClient.automaticRestartCooldown
        var manualRestartCooldown: TimeInterval = 2.0
        var heartbeatInterval: TimeInterval = 2.0
        var idleDisconnectDelay: TimeInterval = 180.0

        static let `default` = Timeouts()
    }

    private struct SessionHandlers {
        let entryID: UInt64
        let sessionToken: String
        var sequenceTracker = RemoteHIDHelper.SequenceTracker()
        var onReport: @MainActor (UInt32, Data, UInt64) -> Void
        var onDisconnect: @MainActor () -> Void
    }

    nonisolated static let automaticRestartCooldown: TimeInterval = 6.0

    private final class OneShotFlag: @unchecked Sendable {
        private let lock = OSAllocatedUnfairLock(initialState: false)

        func claim() -> Bool {
            lock.withLock {
                if $0 { return false }
                $0 = true
                return true
            }
        }
    }

    private final class CancelableTimeout: Sendable {
        private let cancelled = OSAllocatedUnfairLock(initialState: false)

        func cancel() {
            cancelled.withLock { $0 = true }
        }

        var isCancelled: Bool {
            cancelled.withLock { $0 }
        }
    }

    private final class MainActorBox<Value>: @unchecked Sendable {
        let value: Value
        init(_ value: Value) { self.value = value }
    }

    private final class Receiver: NSObject, RemoteHIDHelperClientProtocolBox, @unchecked Sendable {
        weak var owner: RemoteHIDHelperClient?
        let generation: UInt64

        init(owner: RemoteHIDHelperClient, generation: UInt64) {
            self.owner = owner
            self.generation = generation
        }

        func didReceiveReport(
            entryID: UInt64,
            sessionToken: String,
            sequence: UInt64,
            monotonicNanos: UInt64,
            reportID: UInt32,
            data: Data
        ) {
            let capturedData = data
            let gen = generation
            Task { @MainActor [weak self] in
                self?.owner?.handleReport(
                    generation: gen,
                    entryID: entryID,
                    sessionToken: sessionToken,
                    sequence: sequence,
                    reportID: reportID,
                    data: capturedData,
                    monotonicNanos: monotonicNanos
                )
            }
        }

        func didDisconnectInterface(entryID: UInt64, sessionToken: String) {
            let gen = generation
            Task { @MainActor [weak self] in
                self?.owner?.handleDisconnect(generation: gen, entryID: entryID, sessionToken: sessionToken)
            }
        }
    }

    private let transport: RemoteHIDHelperTransport
    private let timeouts: Timeouts
    private var connection: RemoteHIDHelperTransportConnection?
    private var receiver: Receiver?
    private var connectionGeneration: UInt64 = 0
    private var verifiedProtocolGeneration: UInt64?
    private var verifiedListenAccessGeneration: UInt64?
    private var activeSessions: [UInt64: SessionHandlers] = [:]
    private var pendingSessions: [String: SessionHandlers] = [:]
    private var inFlightControlRequests = 0
    private var statusQuerySequence: UInt64 = 0
    private var latestAppliedStatusSequence: UInt64 = 0
    private var pingSequence: UInt64 = 0
    private var latestAppliedPingSequence: UInt64 = 0
    private(set) var latestAppliedStatus: RemoteHIDHelperStatus = .unknown
    private var lastLoggedAccess: String?
    private var lastRestartAttemptAt: Date?
    private var isRestartingForPermissionRefresh = false
    private var pendingRestartRefreshCompletions: [@MainActor (RemoteHIDHelperStatus) -> Void] = []
    private var heartbeatTimer: Timer?
    private var idleDisconnectWorkItem: DispatchWorkItem?

    init(
        transport: RemoteHIDHelperTransport = SystemXPCTransport(),
        timeouts: Timeouts = .default
    ) {
        self.transport = transport
        self.timeouts = timeouts
    }

    static func isHelperBundleInstalled() -> Bool {
        FileManager.default.fileExists(atPath: RemoteHIDHelper.installedHelperBundlePath)
    }

    private func handleReport(
        generation: UInt64,
        entryID: UInt64,
        sessionToken: String,
        sequence: UInt64,
        reportID: UInt32,
        data: Data,
        monotonicNanos: UInt64
    ) {
        guard generation == connectionGeneration else { return }
        guard var session = activeSessions[entryID], session.sessionToken == sessionToken else { return }
        switch session.sequenceTracker.observe(sequence) {
        case .accept:
            activeSessions[entryID] = session
            session.onReport(reportID, data, monotonicNanos)
        case .stale:
            AppLogger.shared.write(
                "HID HELPER stale_report entry_id=\(String(format: "0x%llx", entryID)) " +
                    "seq=\(sequence) last=\(session.sequenceTracker.lastSequence)"
            )
        case let .gap(expected, actual):
            AppLogger.shared.write(
                "HID HELPER sequence_gap entry_id=\(String(format: "0x%llx", entryID)) " +
                    "expected=\(expected) actual=\(actual)"
            )
            activeSessions.removeValue(forKey: entryID)
            updateLifecycleTimers()
            connection?.proxy(errorHandler: { _ in })?
                .releaseInterface(entryID: entryID, sessionToken: sessionToken) { _ in }
            session.onDisconnect()
        }
    }

    func updateSessionHandlers(
        entryID: UInt64,
        sessionToken: String,
        onReport: @escaping @MainActor (UInt32, Data, UInt64) -> Void,
        onDisconnect: @escaping @MainActor () -> Void
    ) {
        if var session = activeSessions[entryID], session.sessionToken == sessionToken {
            session.onReport = onReport
            session.onDisconnect = onDisconnect
            activeSessions[entryID] = session
        } else if var pending = pendingSessions[sessionToken], pending.entryID == entryID {
            pending.onReport = onReport
            pending.onDisconnect = onDisconnect
            pendingSessions[sessionToken] = pending
        }
    }

    private func handleDisconnect(generation: UInt64, entryID: UInt64, sessionToken: String) {
        guard generation == connectionGeneration else { return }
        if let pending = pendingSessions[sessionToken], pending.entryID == entryID {
            pendingSessions.removeValue(forKey: sessionToken)
            updateLifecycleTimers()
            pending.onDisconnect()
            return
        }
        guard let session = activeSessions[entryID], session.sessionToken == sessionToken else { return }
        activeSessions.removeValue(forKey: entryID)
        updateLifecycleTimers()
        session.onDisconnect()
    }

    private func handleConnectionLost(forGeneration generation: UInt64) {
        guard generation == connectionGeneration else { return }
        let oldActive = Array(activeSessions.values)
        let oldPending = Array(pendingSessions.values)
        activeSessions.removeAll()
        pendingSessions.removeAll()
        verifiedProtocolGeneration = nil
        verifiedListenAccessGeneration = nil
        connection = nil
        receiver = nil
        updateLifecycleTimers()
        for session in oldActive {
            session.onDisconnect()
        }
        for session in oldPending {
            session.onDisconnect()
        }
    }

    private func invalidateConnection(forGeneration generation: UInt64) {
        guard generation == connectionGeneration else { return }
        let current = connection
        connection = nil
        receiver = nil
        verifiedProtocolGeneration = nil
        verifiedListenAccessGeneration = nil
        let oldActive = Array(activeSessions.values)
        let oldPending = Array(pendingSessions.values)
        activeSessions.removeAll()
        pendingSessions.removeAll()
        updateLifecycleTimers()
        current?.invalidate()
        for session in oldActive {
            session.onDisconnect()
        }
        for session in oldPending {
            session.onDisconnect()
        }
    }

    private func updateLifecycleTimers() {
        if !activeSessions.isEmpty, connection != nil {
            idleDisconnectWorkItem?.cancel()
            idleDisconnectWorkItem = nil
            startHeartbeatTimerIfNeeded()
        } else {
            stopHeartbeatTimer()
            if activeSessions.isEmpty, pendingSessions.isEmpty, inFlightControlRequests == 0, connection != nil {
                scheduleIdleDisconnect()
            } else {
                idleDisconnectWorkItem?.cancel()
                idleDisconnectWorkItem = nil
            }
        }
    }

    private func startHeartbeatTimerIfNeeded() {
        guard heartbeatTimer == nil, timeouts.heartbeatInterval > 0 else { return }
        let interval = timeouts.heartbeatInterval
        let timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.sendHeartbeat()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        heartbeatTimer = timer
    }

    private func stopHeartbeatTimer() {
        heartbeatTimer?.invalidate()
        heartbeatTimer = nil
    }

    private func sendHeartbeat() {
        guard !activeSessions.isEmpty, let conn = connection else {
            stopHeartbeatTimer()
            return
        }
        let gen = connectionGeneration
        guard let proxy = conn.proxy(errorHandler: { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleConnectionLost(forGeneration: gen)
            }
        }) else {
            handleConnectionLost(forGeneration: gen)
            return
        }
        proxy.heartbeat { _ in }
    }

    private func scheduleIdleDisconnect() {
        guard idleDisconnectWorkItem == nil, timeouts.idleDisconnectDelay > 0 else { return }
        let gen = connectionGeneration
        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.idleDisconnectWorkItem = nil
                guard self.connectionGeneration == gen,
                      self.activeSessions.isEmpty,
                      self.pendingSessions.isEmpty,
                      self.inFlightControlRequests == 0,
                      self.connection != nil
                else { return }
                AppLogger.shared.write("HID HELPER idle_disconnect gen=\(gen)")
                self.invalidateConnection(forGeneration: gen)
            }
        }
        idleDisconnectWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + timeouts.idleDisconnectDelay, execute: item)
    }

    private func scheduleTimeout(
        seconds: TimeInterval,
        operation: String,
        generation: UInt64,
        flag: OneShotFlag,
        onTimeout: @escaping @MainActor () -> Void
    ) -> CancelableTimeout {
        let callbackBox = MainActorBox(onTimeout)
        let timeout = CancelableTimeout()
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard !timeout.isCancelled, flag.claim() else { return }
            Task { @MainActor [weak self] in
                AppLogger.shared.write("HID HELPER xpc_timeout op=\(operation) gen=\(generation)")
                callbackBox.value()
                self?.invalidateConnection(forGeneration: generation)
            }
        }
        return timeout
    }

    private func connectIfNeeded() -> (UInt64, RemoteHIDHelperTransportConnection, RemoteHIDHelperService)? {
        if let connection,
           let service = connection.proxy(errorHandler: { error in
               AppLogger.shared.write("HID HELPER xpc_error message=\(AppLogger.stableToken(error.localizedDescription))")
           }) {
            return (connectionGeneration, connection, service)
        }
        connectionGeneration &+= 1
        let gen = connectionGeneration
        let recv = Receiver(owner: self, generation: gen)
        guard let conn = transport.makeConnection(
            receiver: recv,
            onInterruption: { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self, self.connectionGeneration == gen else { return }
                    AppLogger.shared.write("HID HELPER xpc_interrupted gen=\(gen)")
                    self.handleConnectionLost(forGeneration: gen)
                }
            },
            onInvalidation: { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self, self.connectionGeneration == gen else { return }
                    AppLogger.shared.write("HID HELPER xpc_invalidated gen=\(gen)")
                    self.handleConnectionLost(forGeneration: gen)
                }
            }
        ) else {
            return nil
        }
        guard let service = conn.proxy(errorHandler: { error in
            AppLogger.shared.write("HID HELPER xpc_error message=\(AppLogger.stableToken(error.localizedDescription))")
        }) else {
            conn.invalidate()
            return nil
        }
        connection = conn
        receiver = recv
        verifiedProtocolGeneration = nil
        verifiedListenAccessGeneration = nil
        updateLifecycleTimers()
        return (gen, conn, service)
    }

    private func preflightFailureStatus() -> RemoteHIDHelperStatus? {
        if !transport.isHelperBundleInstalled() {
            return .notInstalled
        }
        if !transport.hasSigningRequirement() {
            return .unsignedBuild
        }
        return nil
    }

    private func mapPingToStatus(
        _ data: Data?,
        generation: UInt64,
        pingSequence: UInt64,
        recordsHandshake: Bool = true
    ) -> RemoteHIDHelperStatus {
        guard let ping = RemoteHIDHelper.decode(RemoteHIDHelper.PingResponse.self, from: data) else {
            return .unreachable("invalid_ping_response")
        }
        let shouldUpdateCache = generation == connectionGeneration && pingSequence >= latestAppliedPingSequence
        guard ping.protocolVersion == RemoteHIDHelper.protocolVersion else {
            if shouldUpdateCache {
                latestAppliedPingSequence = pingSequence
                verifiedProtocolGeneration = nil
                verifiedListenAccessGeneration = nil
            }
            return .protocolMismatch(
                expected: RemoteHIDHelper.protocolVersion,
                actual: ping.protocolVersion,
                bundleVersion: ping.bundleVersion
            )
        }
        if shouldUpdateCache && recordsHandshake {
            let access = "helper_pid=\(ping.pid) listen_access=\(ping.listenAccessRaw) granted=\(ping.listenAccessGranted)"
            if access != lastLoggedAccess {
                lastLoggedAccess = access
                AppLogger.shared.write("HID HELPER input_monitoring \(access)")
            }
            latestAppliedPingSequence = pingSequence
            verifiedProtocolGeneration = generation
            verifiedListenAccessGeneration = ping.listenAccessGranted ? generation : nil
        }
        return ping.listenAccessGranted
            ? .ready(bundleVersion: ping.bundleVersion)
            : .needsInputMonitoring(bundleVersion: ping.bundleVersion)
    }

    private func performPingHandshake(
        completion: @escaping @MainActor (UInt64?, RemoteHIDHelperStatus) -> Void
    ) {
        if let preflight = preflightFailureStatus() {
            completion(nil, preflight)
            return
        }
        guard let (gen, conn, _) = connectIfNeeded() else {
            completion(nil, .unreachable("xpc_connect_failed"))
            return
        }
        pingSequence &+= 1
        let seq = pingSequence
        inFlightControlRequests += 1
        updateLifecycleTimers()
        let answered = OneShotFlag()
        let completionBox = MainActorBox(completion)
        let timeoutItem = scheduleTimeout(
            seconds: timeouts.ping,
            operation: "ping",
            generation: gen,
            flag: answered
        ) { [weak self] in
            self?.finishControlRequest()
            completionBox.value(nil, .unreachable("xpc_timeout_ping"))
        }
        guard let proxy = conn.proxy(errorHandler: { [weak self] error in
            guard answered.claim() else { return }
            timeoutItem.cancel()
            Task { @MainActor [weak self] in
                self?.finishControlRequest()
                self?.handleConnectionLost(forGeneration: gen)
                completionBox.value(nil, .unreachable(error.localizedDescription))
            }
        }) else {
            if answered.claim() {
                timeoutItem.cancel()
                finishControlRequest()
                completionBox.value(nil, .unreachable("xpc_proxy_unavailable"))
            }
            return
        }
        proxy.ping { [weak self] data in
            guard answered.claim() else { return }
            timeoutItem.cancel()
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.finishControlRequest()
                let status = self.mapPingToStatus(data, generation: gen, pingSequence: seq)
                completionBox.value(gen, status)
            }
        }
    }

    private func finishControlRequest() {
        inFlightControlRequests = max(0, inFlightControlRequests - 1)
        updateLifecycleTimers()
    }

    private func finishStatusQuery(
        querySequence: UInt64,
        status: RemoteHIDHelperStatus,
        completion: @escaping @MainActor (RemoteHIDHelperStatus) -> Void
    ) {
        if querySequence >= latestAppliedStatusSequence {
            latestAppliedStatusSequence = querySequence
            latestAppliedStatus = status
            completion(status)
        } else {
            completion(latestAppliedStatus)
        }
    }

    private func completeRestartRefresh(
        querySequence: UInt64,
        rawStatus: RemoteHIDHelperStatus,
        priorStatus: RemoteHIDHelperStatus
    ) {
        isRestartingForPermissionRefresh = false
        lastRestartAttemptAt = Date()
        let completions = pendingRestartRefreshCompletions
        pendingRestartRefreshCompletions.removeAll()
        if querySequence >= latestAppliedStatusSequence {
            let finalStatus: RemoteHIDHelperStatus
            if case let .unreachable(reason) = rawStatus {
                AppLogger.shared.write(
                    "HID HELPER restart_reping_unreachable reason=\(AppLogger.stableToken(reason)) " +
                        "preserving_status=needs_input_monitoring"
                )
                finalStatus = priorStatus
            } else {
                finalStatus = rawStatus
            }
            latestAppliedStatusSequence = querySequence
            latestAppliedStatus = finalStatus
        }
        let resolvedStatus = latestAppliedStatus
        for completion in completions {
            completion(resolvedStatus)
        }
    }

    func refreshStatus(
        restartIfDenied: Bool = false,
        forceRestart: Bool = false,
        completion: @escaping @MainActor (RemoteHIDHelperStatus) -> Void
    ) {
        if isRestartingForPermissionRefresh {
            pendingRestartRefreshCompletions.append(completion)
            return
        }
        statusQuerySequence &+= 1
        let querySeq = statusQuerySequence
        performPingHandshake { [weak self] _, status in
            guard let self else { return }
            guard querySeq >= self.latestAppliedStatusSequence else {
                completion(self.latestAppliedStatus)
                return
            }
            if self.isRestartingForPermissionRefresh {
                self.pendingRestartRefreshCompletions.append(completion)
                return
            }
            if restartIfDenied, case .needsInputMonitoring = status {
                let now = Date()
                let cooldown = forceRestart ? self.timeouts.manualRestartCooldown : self.timeouts.automaticRestartCooldown
                let cooldownElapsed = self.lastRestartAttemptAt.map {
                    now.timeIntervalSince($0) >= cooldown
                } ?? true
                if cooldownElapsed {
                    self.lastRestartAttemptAt = now
                    self.latestAppliedStatusSequence = querySeq
                    self.latestAppliedStatus = status
                    self.isRestartingForPermissionRefresh = true
                    self.pendingRestartRefreshCompletions.append(completion)
                    self.lastLoggedAccess = nil
                    AppLogger.shared.write("HID HELPER permission_restart requested force=\(forceRestart)")
                    self.restartAndReping(querySequence: querySeq, priorStatus: status)
                    return
                }
                AppLogger.shared.write("HID HELPER permission_restart skipped reason=cooldown")
            }
            self.finishStatusQuery(querySequence: querySeq, status: status, completion: completion)
        }
    }

    private func restartAndReping(
        querySequence: UInt64,
        priorStatus: RemoteHIDHelperStatus
    ) {
        guard let (gen, conn, _) = connectIfNeeded() else {
            completeRestartRefresh(
                querySequence: querySequence,
                rawStatus: .unreachable("xpc_connect_failed"),
                priorStatus: priorStatus
            )
            return
        }
        inFlightControlRequests += 1
        updateLifecycleTimers()
        let answered = OneShotFlag()
        let finishRestartBox = MainActorBox<@MainActor (Bool) -> Void> { [weak self] timedOut in
            guard let self else { return }
            self.finishControlRequest()
            self.invalidateConnection(forGeneration: gen)
            if timedOut {
                self.completeRestartRefresh(
                    querySequence: querySequence,
                    rawStatus: .unreachable("xpc_timeout_restart"),
                    priorStatus: priorStatus
                )
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + self.timeouts.restartRepingDelay) {
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    guard querySequence >= self.latestAppliedStatusSequence else {
                        self.completeRestartRefresh(
                            querySequence: querySequence,
                            rawStatus: self.latestAppliedStatus,
                            priorStatus: priorStatus
                        )
                        return
                    }
                    self.performPingHandshake { [weak self] _, status in
                        self?.completeRestartRefresh(
                            querySequence: querySequence,
                            rawStatus: status,
                            priorStatus: priorStatus
                        )
                    }
                }
            }
        }
        let timeoutItem = scheduleTimeout(
            seconds: timeouts.restart,
            operation: "restart",
            generation: gen,
            flag: answered
        ) {
            finishRestartBox.value(true)
        }
        guard let service = conn.proxy(errorHandler: { _ in
            guard answered.claim() else { return }
            timeoutItem.cancel()
            Task { @MainActor in finishRestartBox.value(false) }
        }) else {
            if answered.claim() {
                timeoutItem.cancel()
                finishControlRequest()
                completeRestartRefresh(
                    querySequence: querySequence,
                    rawStatus: .unreachable("xpc_proxy_unavailable"),
                    priorStatus: priorStatus
                )
            }
            return
        }
        service.restartForPermissionRefresh {
            guard answered.claim() else { return }
            timeoutItem.cancel()
            Task { @MainActor in finishRestartBox.value(false) }
        }
    }

    func requestInputMonitoringAccess(
        completion: @escaping @MainActor (RemoteHIDHelperStatus) -> Void
    ) {
        if let preflight = preflightFailureStatus() {
            completion(preflight)
            return
        }
        guard let (gen, conn, _) = connectIfNeeded() else {
            completion(.unreachable("xpc_connect_failed"))
            return
        }
        pingSequence &+= 1
        let seq = pingSequence
        inFlightControlRequests += 1
        updateLifecycleTimers()
        let answered = OneShotFlag()
        let completionBox = MainActorBox(completion)
        let timeoutItem = scheduleTimeout(
            seconds: timeouts.requestAccess,
            operation: "request_access",
            generation: gen,
            flag: answered
        ) { [weak self] in
            self?.finishControlRequest()
            completionBox.value(.unreachable("xpc_timeout_request_access"))
        }
        guard let service = conn.proxy(errorHandler: { [weak self] error in
            guard answered.claim() else { return }
            timeoutItem.cancel()
            Task { @MainActor [weak self] in
                self?.finishControlRequest()
                self?.handleConnectionLost(forGeneration: gen)
                completionBox.value(.unreachable(error.localizedDescription))
            }
        }) else {
            if answered.claim() {
                timeoutItem.cancel()
                finishControlRequest()
                completionBox.value(.unreachable("xpc_proxy_unavailable"))
            }
            return
        }
        service.requestInputMonitoringAccess { [weak self] data in
            guard answered.claim() else { return }
            timeoutItem.cancel()
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.finishControlRequest()
                completionBox.value(
                    self.mapPingToStatus(data, generation: gen, pingSequence: seq, recordsHandshake: false)
                )
            }
        }
    }

    func openInterface(
        entryID: UInt64,
        exclusive: Bool,
        authorizedCustomVendorID: Int = 0,
        authorizedCustomProductID: Int = 0,
        sessionToken: String,
        onReport: @escaping @MainActor (UInt32, Data, UInt64) -> Void,
        onDisconnect: @escaping @MainActor () -> Void,
        completion: @escaping @MainActor (RemoteHIDHelper.OpenResponse?, RemoteHIDHelperStatus?) -> Void
    ) {
        if let preflight = preflightFailureStatus() {
            completion(nil, preflight)
            return
        }
        let proceed: @MainActor (UInt64) -> Void = { [weak self] verifiedGen in
            guard let self else { return }
            self.sendOpenInterface(
                expectedGeneration: verifiedGen,
                entryID: entryID,
                exclusive: exclusive,
                authorizedCustomVendorID: authorizedCustomVendorID,
                authorizedCustomProductID: authorizedCustomProductID,
                sessionToken: sessionToken,
                onReport: onReport,
                onDisconnect: onDisconnect,
                completion: completion
            )
        }
        if let connectionGenerationVerified = verifiedProtocolGeneration,
           let listenAccessVerified = verifiedListenAccessGeneration,
           connection != nil,
           connectionGenerationVerified == connectionGeneration,
           listenAccessVerified == connectionGeneration {
            proceed(connectionGenerationVerified)
            return
        }
        performPingHandshake { gen, status in
            guard let gen else {
                completion(nil, status)
                return
            }
            switch status {
            case .ready:
                proceed(gen)
            case .needsInputMonitoring:
                completion(nil, status)
            case .protocolMismatch, .notInstalled, .unsignedBuild, .unreachable, .unknown:
                completion(nil, status)
            }
        }
    }

    private func sendOpenInterface(
        expectedGeneration: UInt64,
        entryID: UInt64,
        exclusive: Bool,
        authorizedCustomVendorID: Int,
        authorizedCustomProductID: Int,
        sessionToken: String,
        onReport: @escaping @MainActor (UInt32, Data, UInt64) -> Void,
        onDisconnect: @escaping @MainActor () -> Void,
        completion: @escaping @MainActor (RemoteHIDHelper.OpenResponse?, RemoteHIDHelperStatus?) -> Void
    ) {
        guard let conn = connection, connectionGeneration == expectedGeneration else {
            completion(nil, .unreachable("xpc_connection_changed"))
            return
        }
        let handlers = SessionHandlers(
            entryID: entryID,
            sessionToken: sessionToken,
            onReport: onReport,
            onDisconnect: onDisconnect
        )
        pendingSessions[sessionToken] = handlers
        updateLifecycleTimers()

        let answered = OneShotFlag()
        let completionBox = MainActorBox(completion)
        let timeoutItem = scheduleTimeout(
            seconds: timeouts.openInterface,
            operation: "open_interface",
            generation: expectedGeneration,
            flag: answered
        ) { [weak self] in
            self?.pendingSessions.removeValue(forKey: sessionToken)
            self?.updateLifecycleTimers()
            completionBox.value(nil, .unreachable("xpc_timeout_open_interface"))
        }
        guard let service = conn.proxy(errorHandler: { [weak self] error in
            guard answered.claim() else { return }
            timeoutItem.cancel()
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.pendingSessions.removeValue(forKey: sessionToken)
                self.handleConnectionLost(forGeneration: expectedGeneration)
                completionBox.value(nil, .unreachable(error.localizedDescription))
            }
        }) else {
            if answered.claim() {
                timeoutItem.cancel()
                pendingSessions.removeValue(forKey: sessionToken)
                updateLifecycleTimers()
                completionBox.value(nil, .unreachable("xpc_proxy_unavailable"))
            }
            return
        }
        service.openInterface(
            entryID: entryID,
            exclusive: exclusive,
            authorizedCustomVendorID: authorizedCustomVendorID,
            authorizedCustomProductID: authorizedCustomProductID,
            sessionToken: sessionToken
        ) { [weak self] data in
            guard answered.claim() else { return }
            timeoutItem.cancel()
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard let pending = self.pendingSessions.removeValue(forKey: sessionToken) else {
                    self.updateLifecycleTimers()
                    completionBox.value(nil, .unreachable("session_cancelled"))
                    return
                }
                guard self.connectionGeneration == expectedGeneration else {
                    self.updateLifecycleTimers()
                    completionBox.value(nil, .unreachable("xpc_connection_changed"))
                    return
                }
                let response = RemoteHIDHelper.decode(RemoteHIDHelper.OpenResponse.self, from: data)
                if response?.status == kIOReturnSuccess {
                    let previous = self.activeSessions[entryID]
                    self.activeSessions[entryID] = pending
                    self.updateLifecycleTimers()
                    if let previous, previous.sessionToken != sessionToken {
                        previous.onDisconnect()
                    }
                    completionBox.value(response, nil)
                } else {
                    if response?.status == kIOReturnNotPermitted {
                        self.verifiedListenAccessGeneration = nil
                    } else if response?.status == kIOReturnNotReady {
                        self.verifiedProtocolGeneration = nil
                        self.verifiedListenAccessGeneration = nil
                    }
                    var releasedSession: SessionHandlers?
                    if let releasedToken = response?.releasedPreviousSessionToken,
                       self.activeSessions[entryID]?.sessionToken == releasedToken {
                        releasedSession = self.activeSessions.removeValue(forKey: entryID)
                    }
                    self.updateLifecycleTimers()
                    completionBox.value(response, nil)
                    releasedSession?.onDisconnect()
                }
            }
        }
    }

    func releaseInterface(entryID: UInt64, sessionToken: String) {
        let removedPending = pendingSessions[sessionToken]?.entryID == entryID
            ? pendingSessions.removeValue(forKey: sessionToken)
            : nil
        let removedActive = activeSessions[entryID]?.sessionToken == sessionToken
            ? activeSessions.removeValue(forKey: entryID)
            : nil
        guard removedPending != nil || removedActive != nil else { return }
        updateLifecycleTimers()
        guard let conn = connection else { return }
        conn.proxy(errorHandler: { _ in })?
            .releaseInterface(entryID: entryID, sessionToken: sessionToken) { _ in }
    }

    func releaseAll() {
        activeSessions.removeAll()
        pendingSessions.removeAll()
        updateLifecycleTimers()
        guard let conn = connection else { return }
        conn.proxy(errorHandler: { _ in })?.releaseAll {}
    }

    var activeSessionCountForTesting: Int { activeSessions.count }
    var pendingSessionCountForTesting: Int { pendingSessions.count }
    var currentGenerationForTesting: UInt64 { connectionGeneration }
    var isConnectedForTesting: Bool { connection != nil }
}

private typealias RemoteHIDHelperClientProtocolBox = RemoteHIDHelperSupport.RemoteHIDHelperClient
