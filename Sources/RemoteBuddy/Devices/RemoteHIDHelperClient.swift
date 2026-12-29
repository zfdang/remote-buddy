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

@MainActor
final class RemoteHIDHelperClient {
    static let shared = RemoteHIDHelperClient()

    private struct SessionHandlers {
        let sessionToken: String
        var sequenceTracker = RemoteHIDHelper.SequenceTracker()
        var onReport: @MainActor (UInt32, Data, UInt64) -> Void
        var onDisconnect: @MainActor () -> Void
    }

    static let automaticRestartCooldown: TimeInterval = 6.0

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

    private final class Receiver: NSObject, RemoteHIDHelperClientProtocolBox, @unchecked Sendable {
        weak var owner: RemoteHIDHelperClient?

        func didReceiveReport(
            entryID: UInt64,
            sessionToken: String,
            sequence: UInt64,
            monotonicNanos: UInt64,
            reportID: UInt32,
            data: Data
        ) {
            let capturedData = data
            Task { @MainActor [weak self] in
                self?.owner?.handleReport(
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
            Task { @MainActor [weak self] in
                self?.owner?.handleDisconnect(entryID: entryID, sessionToken: sessionToken)
            }
        }
    }

    private var connection: NSXPCConnection?
    private var receiver: Receiver?
    private var sessions: [UInt64: SessionHandlers] = [:]
    private var lastRestartAttemptAt: Date?

    private init() {}

    static func isHelperBundleInstalled() -> Bool {
        FileManager.default.fileExists(atPath: RemoteHIDHelper.installedHelperBundlePath)
    }

    private func handleReport(
        entryID: UInt64,
        sessionToken: String,
        sequence: UInt64,
        reportID: UInt32,
        data: Data,
        monotonicNanos: UInt64
    ) {
        guard var session = sessions[entryID], session.sessionToken == sessionToken else { return }
        switch session.sequenceTracker.observe(sequence) {
        case .accept:
            sessions[entryID] = session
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
            sessions.removeValue(forKey: entryID)
            if let (_, service) = connectIfNeeded() {
                service.releaseInterface(entryID: entryID) { _ in }
            }
            session.onDisconnect()
        }
    }

    func updateSessionHandlers(
        entryID: UInt64,
        sessionToken: String,
        onReport: @escaping @MainActor (UInt32, Data, UInt64) -> Void,
        onDisconnect: @escaping @MainActor () -> Void
    ) {
        guard var session = sessions[entryID], session.sessionToken == sessionToken else { return }
        session.onReport = onReport
        session.onDisconnect = onDisconnect
        sessions[entryID] = session
    }

    private func handleDisconnect(entryID: UInt64, sessionToken: String) {
        guard let session = sessions[entryID], session.sessionToken == sessionToken else { return }
        sessions.removeValue(forKey: entryID)
        session.onDisconnect()
    }

    private func handleConnectionLost() {
        let activeSessions = Array(sessions.values)
        sessions.removeAll()
        connection = nil
        receiver = nil
        for session in activeSessions {
            session.onDisconnect()
        }
    }

    private func invalidateConnection() {
        let current = connection
        connection = nil
        receiver = nil
        let activeSessions = Array(sessions.values)
        sessions.removeAll()
        current?.invalidationHandler = nil
        current?.interruptionHandler = nil
        current?.invalidate()
        for session in activeSessions {
            session.onDisconnect()
        }
    }

    private func connectIfNeeded() -> (NSXPCConnection, RemoteHIDHelperService)? {
        if let connection,
           let proxy = connection.remoteObjectProxyWithErrorHandler({ _ in }) as? RemoteHIDHelperService {
            return (connection, proxy)
        }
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
        let recv = Receiver()
        recv.owner = self
        conn.exportedObject = recv
        conn.interruptionHandler = { [weak self, weak conn] in
            Task { @MainActor [weak self] in
                guard let self, self.connection === conn else { return }
                AppLogger.shared.write("HID HELPER xpc_interrupted")
                self.handleConnectionLost()
            }
        }
        conn.invalidationHandler = { [weak self, weak conn] in
            Task { @MainActor [weak self] in
                guard let self, self.connection === conn else { return }
                AppLogger.shared.write("HID HELPER xpc_invalidated")
                self.handleConnectionLost()
            }
        }
        conn.resume()
        guard let proxy = conn.remoteObjectProxyWithErrorHandler({ error in
            AppLogger.shared.write("HID HELPER xpc_error message=\(AppLogger.stableToken(error.localizedDescription))")
        }) as? RemoteHIDHelperService else {
            conn.invalidate()
            return nil
        }
        connection = conn
        receiver = recv
        return (conn, proxy)
    }

    private func preflightFailureStatus() -> RemoteHIDHelperStatus? {
        if !Self.isHelperBundleInstalled() {
            return .notInstalled
        }
        if RemoteHIDHelper.helperRequirementForSelf() == nil {
            return .unsignedBuild
        }
        return nil
    }

    private func mapPingToStatus(_ data: Data?) -> RemoteHIDHelperStatus {
        guard let ping = RemoteHIDHelper.decode(RemoteHIDHelper.PingResponse.self, from: data) else {
            return .unreachable("invalid_ping_response")
        }
        guard ping.protocolVersion == RemoteHIDHelper.protocolVersion else {
            return .protocolMismatch(
                expected: RemoteHIDHelper.protocolVersion,
                actual: ping.protocolVersion,
                bundleVersion: ping.bundleVersion
            )
        }
        return ping.listenAccessGranted
            ? .ready(bundleVersion: ping.bundleVersion)
            : .needsInputMonitoring(bundleVersion: ping.bundleVersion)
    }

    func refreshStatus(
        restartIfDenied: Bool = false,
        forceRestart: Bool = false,
        completion: @escaping @MainActor (RemoteHIDHelperStatus) -> Void
    ) {
        if let preflight = preflightFailureStatus() {
            completion(preflight)
            return
        }
        guard let (conn, _) = connectIfNeeded() else {
            completion(.unreachable("xpc_connect_failed"))
            return
        }
        let answered = OneShotFlag()
        guard let proxy = conn.remoteObjectProxyWithErrorHandler({ [weak self] error in
            guard answered.claim() else { return }
            Task { @MainActor [weak self] in
                self?.handleConnectionLost()
                completion(.unreachable(error.localizedDescription))
            }
        }) as? RemoteHIDHelperService else {
            completion(.unreachable("xpc_proxy_unavailable"))
            return
        }

        proxy.ping { [weak self] data in
            guard answered.claim() else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                let status = self.mapPingToStatus(data)
                if restartIfDenied, case .needsInputMonitoring = status {
                    let now = Date()
                    let cooldownElapsed = self.lastRestartAttemptAt.map {
                        now.timeIntervalSince($0) >= Self.automaticRestartCooldown
                    } ?? true
                    if forceRestart || cooldownElapsed {
                        self.lastRestartAttemptAt = now
                        self.restartAndReping(completion: completion)
                        return
                    }
                }
                completion(status)
            }
        }
    }

    private func restartAndReping(completion: @escaping @MainActor (RemoteHIDHelperStatus) -> Void) {
        guard let (conn, _) = connectIfNeeded() else {
            completion(.unreachable("xpc_connect_failed"))
            return
        }
        let answered = OneShotFlag()
        let finishRestart: @MainActor () -> Void = { [weak self] in
            self?.invalidateConnection()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.refreshStatus(restartIfDenied: false, completion: completion)
                }
            }
        }
        guard let service = conn.remoteObjectProxyWithErrorHandler({ _ in
            guard answered.claim() else { return }
            Task { @MainActor in finishRestart() }
        }) as? RemoteHIDHelperService else {
            completion(.unreachable("xpc_proxy_unavailable"))
            return
        }
        service.restartForPermissionRefresh {
            guard answered.claim() else { return }
            Task { @MainActor in finishRestart() }
        }
    }

    func requestInputMonitoringAccess(
        completion: @escaping @MainActor (RemoteHIDHelperStatus) -> Void
    ) {
        if let preflight = preflightFailureStatus() {
            completion(preflight)
            return
        }
        guard let (conn, _) = connectIfNeeded() else {
            completion(.unreachable("xpc_connect_failed"))
            return
        }
        let answered = OneShotFlag()
        guard let service = conn.remoteObjectProxyWithErrorHandler({ [weak self] error in
            guard answered.claim() else { return }
            Task { @MainActor [weak self] in
                self?.handleConnectionLost()
                completion(.unreachable(error.localizedDescription))
            }
        }) as? RemoteHIDHelperService else {
            completion(.unreachable("xpc_proxy_unavailable"))
            return
        }
        service.requestInputMonitoringAccess { [weak self] data in
            guard answered.claim() else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                completion(self.mapPingToStatus(data))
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
        guard let (conn, _) = connectIfNeeded() else {
            completion(nil, .unreachable("xpc_connect_failed"))
            return
        }
        let answered = OneShotFlag()
        guard let service = conn.remoteObjectProxyWithErrorHandler({ error in
            guard answered.claim() else { return }
            Task { @MainActor in
                completion(nil, .unreachable(error.localizedDescription))
            }
        }) as? RemoteHIDHelperService else {
            completion(nil, .unreachable("xpc_proxy_unavailable"))
            return
        }
        sessions[entryID] = SessionHandlers(
            sessionToken: sessionToken,
            onReport: onReport,
            onDisconnect: onDisconnect
        )
        service.openInterface(
            entryID: entryID,
            exclusive: exclusive,
            authorizedCustomVendorID: authorizedCustomVendorID,
            authorizedCustomProductID: authorizedCustomProductID,
            sessionToken: sessionToken
        ) { [weak self] data in
            guard answered.claim() else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                let response = RemoteHIDHelper.decode(RemoteHIDHelper.OpenResponse.self, from: data)
                if response?.status != kIOReturnSuccess,
                   self.sessions[entryID]?.sessionToken == sessionToken {
                    self.sessions.removeValue(forKey: entryID)
                }
                completion(response, nil)
            }
        }
    }

    func releaseInterface(entryID: UInt64, sessionToken: String) {
        guard sessions[entryID]?.sessionToken == sessionToken else { return }
        sessions.removeValue(forKey: entryID)
        guard let (_, service) = connectIfNeeded() else { return }
        service.releaseInterface(entryID: entryID) { _ in }
    }

    func releaseAll() {
        sessions.removeAll()
        guard let (_, service) = connectIfNeeded() else { return }
        service.releaseAll {}
    }
}

private typealias RemoteHIDHelperClientProtocolBox = RemoteHIDHelperSupport.RemoteHIDHelperClient
