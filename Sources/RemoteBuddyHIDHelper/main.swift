import Darwin
import Foundation
import IOKit
import IOKit.hid
import os
import RemoteHIDHelperSupport
import SystemConfiguration

private let logger = Logger(subsystem: RemoteHIDHelper.helperBundleIdentifier, category: "daemon")

private func queryActiveConsoleUID() -> uid_t? {
    var consoleUID: uid_t = 0
    guard let name = SCDynamicStoreCopyConsoleUser(nil, &consoleUID, nil) as String?,
          !name.isEmpty,
          name != "loginwindow"
    else {
        return nil
    }
    return consoleUID
}

private final class ConsoleUserMonitor: @unchecked Sendable {
    static let shared = ConsoleUserMonitor()

    private let cachedUID = OSAllocatedUnfairLock<uid_t?>(initialState: queryActiveConsoleUID())
    private var dynamicStore: SCDynamicStore?

    func start() {
        refresh()
        guard dynamicStore == nil else { return }
        var context = SCDynamicStoreContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        let callback: SCDynamicStoreCallBack = { _, _, info in
            guard let info else { return }
            let monitor = Unmanaged<ConsoleUserMonitor>.fromOpaque(info).takeUnretainedValue()
            monitor.refresh()
        }
        guard let store = SCDynamicStoreCreate(
            nil,
            RemoteHIDHelper.helperBundleIdentifier as CFString,
            callback,
            &context
        ) else {
            logger.error("Failed to create SCDynamicStore console user monitor")
            return
        }
        let consoleKey = SCDynamicStoreKeyCreateConsoleUser(nil)
        SCDynamicStoreSetNotificationKeys(store, [consoleKey] as CFArray, nil)
        if let runLoopSource = SCDynamicStoreCreateRunLoopSource(nil, store, 0) {
            CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, CFRunLoopMode.commonModes)
        }
        dynamicStore = store
    }

    @discardableResult
    func refresh() -> uid_t? {
        let uid = queryActiveConsoleUID()
        let previous = cachedUID.withLock { current -> uid_t? in
            let prev = current
            current = uid
            return prev
        }
        if previous != uid {
            logger.notice("Console user changed from \(previous.map(String.init) ?? "none", privacy: .public) to \(uid.map(String.init) ?? "none", privacy: .public)")
        }
        return uid
    }

    func currentUID() -> uid_t? {
        cachedUID.withLock { $0 }
    }

    func isActiveConsoleUser(_ uid: uid_t) -> Bool {
        currentUID() == uid
    }
}

private func isActiveConsoleUser(_ uid: uid_t) -> Bool {
    ConsoleUserMonitor.shared.refresh() == uid
}

private func intProperty(_ device: IOHIDDevice, _ key: String) -> Int? {
    (IOHIDDeviceGetProperty(device, key as CFString) as? NSNumber)?.intValue
}

private func stringProperty(_ device: IOHIDDevice, _ key: String) -> String {
    (IOHIDDeviceGetProperty(device, key as CFString) as? String) ?? ""
}

private func registryEntryID(for device: IOHIDDevice) -> UInt64 {
    let service = IOHIDDeviceGetService(device)
    guard service != IO_OBJECT_NULL else { return 0 }
    var entryID: UInt64 = 0
    IORegistryEntryGetRegistryEntryID(service, &entryID)
    return entryID
}

private func makeInterfaceInfo(for device: IOHIDDevice) -> RemoteHIDHelper.InterfaceInfo {
    let primaryPage = intProperty(device, kIOHIDPrimaryUsagePageKey) ?? 0
    let primaryUsage = intProperty(device, kIOHIDPrimaryUsageKey) ?? 0
    var pairs: [(Int, Int)] = [(primaryPage, primaryUsage)]
    if let rawPairs = IOHIDDeviceGetProperty(device, kIOHIDDeviceUsagePairsKey as CFString) as? [[String: Any]] {
        for dict in rawPairs {
            if let page = (dict[kIOHIDDeviceUsagePageKey] as? NSNumber)?.intValue,
               let usage = (dict[kIOHIDDeviceUsageKey] as? NSNumber)?.intValue {
                pairs.append((page, usage))
            }
        }
    }
    let isKeyboard = pairs.contains { $0.0 == 0x01 && ($0.1 == 0x06 || $0.1 == 0x07) }
    let isPointing = pairs.contains { $0.0 == 0x01 && ($0.1 == 0x02 || $0.1 == 0x01) }
    let locationRaw = intProperty(device, kIOHIDLocationIDKey) ?? 0
    return RemoteHIDHelper.InterfaceInfo(
        entryID: registryEntryID(for: device),
        vendorID: intProperty(device, kIOHIDVendorIDKey) ?? 0,
        productID: intProperty(device, kIOHIDProductIDKey) ?? 0,
        product: stringProperty(device, kIOHIDProductKey),
        manufacturer: stringProperty(device, kIOHIDManufacturerKey),
        transport: stringProperty(device, kIOHIDTransportKey),
        locationID: UInt32(truncatingIfNeeded: locationRaw),
        primaryUsagePage: primaryPage,
        primaryUsage: primaryUsage,
        isKeyboardUsage: isKeyboard,
        isPointingUsage: isPointing,
        maxInputReportSize: intProperty(device, kIOHIDMaxInputReportSizeKey) ?? 0
    )
}

private func enumerateAllHIDDevices() -> [(device: IOHIDDevice, info: RemoteHIDHelper.InterfaceInfo)] {
    let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    IOHIDManagerSetDeviceMatching(manager, nil)
    guard let cfSet = IOHIDManagerCopyDevices(manager) else {
        return []
    }
    let count = CFSetGetCount(cfSet)
    var values = [UnsafeRawPointer?](repeating: nil, count: count)
    if count > 0 {
        CFSetGetValues(cfSet, &values)
    }
    var result: [(device: IOHIDDevice, info: RemoteHIDHelper.InterfaceInfo)] = []
    for ptr in values {
        guard let ptr else { continue }
        let device = Unmanaged<IOHIDDevice>.fromOpaque(ptr).takeUnretainedValue()
        let info = makeInterfaceInfo(for: device)
        result.append((device, info))
    }
    result.sort { $0.info.entryID < $1.info.entryID }
    return result
}

private func enumerateAllowedDevices() -> [(device: IOHIDDevice, info: RemoteHIDHelper.InterfaceInfo)] {
    enumerateAllHIDDevices().filter {
        RemoteHIDHelper.isAllowedDevice(
            vendorID: $0.info.vendorID,
            productID: $0.info.productID,
            transport: $0.info.transport
        )
    }
}

private func currentPingResponse() -> RemoteHIDHelper.PingResponse {
    let access = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent)
    let shortVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    let buildVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
    return RemoteHIDHelper.PingResponse(
        protocolVersion: RemoteHIDHelper.protocolVersion,
        bundleVersion: "\(shortVersion) (\(buildVersion))",
        uid: getuid(),
        euid: geteuid(),
        pid: getpid(),
        listenAccessRaw: access.rawValue,
        listenAccessGranted: access == kIOHIDAccessTypeGranted,
        leafCertificateSHA1: RemoteHIDHelper.selfLeafCertificateSHA1Hex()
    )
}

private func describeIOReturn(_ status: IOReturn) -> String {
    switch status {
    case kIOReturnSuccess: return "kIOReturnSuccess"
    case kIOReturnNotPrivileged: return "kIOReturnNotPrivileged"
    case kIOReturnNotPermitted: return "kIOReturnNotPermitted"
    case kIOReturnExclusiveAccess: return "kIOReturnExclusiveAccess"
    case kIOReturnBusy: return "kIOReturnBusy"
    case kIOReturnNoDevice: return "kIOReturnNoDevice"
    case kIOReturnNotAttached: return "kIOReturnNotAttached"
    default: return String(format: "0x%08x", UInt32(bitPattern: status))
    }
}

private final class SeizedDeviceContext {
    let entryID: UInt64
    let sessionToken: String
    let device: IOHIDDevice
    let buffer: UnsafeMutablePointer<UInt8>
    let bufferSize: Int
    weak var owner: HelperClientSession?
    var sequence: UInt64 = 0
    var scheduled = false
    var closed = false

    init(
        entryID: UInt64,
        sessionToken: String,
        device: IOHIDDevice,
        maxInputReportSize: Int,
        owner: HelperClientSession
    ) {
        self.entryID = entryID
        self.sessionToken = sessionToken
        self.device = device
        self.bufferSize = max(64, min(maxInputReportSize, RemoteHIDHelper.maximumReportLength))
        self.buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: self.bufferSize)
        self.buffer.initialize(repeating: 0, count: self.bufferSize)
        self.owner = owner
    }

    func close() {
        guard !closed else { return }
        closed = true
        IOHIDDeviceRegisterInputReportCallback(device, buffer, 0, nil, nil)
        IOHIDDeviceRegisterRemovalCallback(device, nil, nil)
        if scheduled {
            IOHIDDeviceUnscheduleFromRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
            scheduled = false
        }
        let status = IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
        logger.notice("Closed seized interface entry_id=\(self.entryID, format: .hex) status=\(status)")
    }

    deinit {
        buffer.deinitialize(count: bufferSize)
        buffer.deallocate()
    }
}

private let hidInputReportCallback: IOHIDReportCallback = { context, result, _, _, reportID, report, length in
    guard let context, result == kIOReturnSuccess else { return }
    let ctx = Unmanaged<SeizedDeviceContext>.fromOpaque(context).takeUnretainedValue()
    guard length >= 0, length <= RemoteHIDHelper.maximumReportLength else { return }
    ctx.sequence &+= 1
    let seq = ctx.sequence
    let nanos = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
    let data = Data(bytes: report, count: length)
    ctx.owner?.forwardReport(
        entryID: ctx.entryID,
        sessionToken: ctx.sessionToken,
        sequence: seq,
        monotonicNanos: nanos,
        reportID: reportID,
        data: data
    )
}

private let hidRemovalCallback: IOHIDCallback = { context, _, _ in
    guard let context else { return }
    let ctx = Unmanaged<SeizedDeviceContext>.fromOpaque(context).takeUnretainedValue()
    ctx.owner?.handleRemoval(entryID: ctx.entryID, sessionToken: ctx.sessionToken)
}

/// Tracks active IOHIDDevice opens across all client sessions on the main queue
/// so rapid reconnects replace stale holds without evicting other live clients.
private final class SeizedInterfaceRegistry {
    struct OwnedContext {
        weak var owner: HelperClientSession?
        let context: SeizedDeviceContext
    }

    static let shared = SeizedInterfaceRegistry()
    private var table = RemoteHIDHelper.SeizedOwnershipTable<ObjectIdentifier, OwnedContext>()
    private var owners: [ObjectIdentifier: WeakSessionBox] = [:]

    private struct WeakSessionBox {
        weak var session: HelperClientSession?
    }

    func store(entryID: UInt64, owner: HelperClientSession, context: SeizedDeviceContext) {
        let ownerID = ObjectIdentifier(owner)
        owners[ownerID] = WeakSessionBox(session: owner)
        table.store(
            entryID: entryID,
            ownerID: ownerID,
            sessionToken: context.sessionToken,
            context: OwnedContext(owner: owner, context: context)
        )
        owner.syncOpenInterfaceCount(table.count(for: ownerID))
    }

    enum PrepareResult {
        case acquired(replacedSameOwnerSessionToken: String?)
        case ownedByOtherSession
    }

    func prepareOpen(entryID: UInt64, requester: HelperClientSession) -> PrepareResult {
        let requesterID = ObjectIdentifier(requester)
        let decision = table.prepareOpen(entryID: entryID, requester: requesterID) { ownerID in
            guard let owner = owners[ownerID]?.session else { return false }
            return owner.isAlive()
        }
        switch decision {
        case let .acquired(replaced, replacedDifferentOwner):
            if let replaced {
                replaced.context.close()
                if let replacedOwner = replaced.owner {
                    replacedOwner.syncOpenInterfaceCount(table.count(for: ObjectIdentifier(replacedOwner)))
                }
                if replacedDifferentOwner {
                    logger.notice("Released stale hold from inactive session entry_id=\(entryID, format: .hex)")
                    replaced.owner?.notifyDisconnected(entryID: entryID, sessionToken: replaced.context.sessionToken)
                }
                return .acquired(replacedSameOwnerSessionToken: replacedDifferentOwner ? nil : replaced.context.sessionToken)
            }
            return .acquired(replacedSameOwnerSessionToken: nil)
        case .ownedByOtherSession:
            return .ownedByOtherSession
        }
    }

    func removeIfOwned(entryID: UInt64, owner: HelperClientSession, sessionToken: String? = nil) -> SeizedDeviceContext? {
        let ownerID = ObjectIdentifier(owner)
        let removed = table.remove(entryID: entryID, ownerID: ownerID, sessionToken: sessionToken)?.context
        owner.syncOpenInterfaceCount(table.count(for: ownerID))
        return removed
    }

    func removeAll(owner: HelperClientSession) -> [SeizedDeviceContext] {
        let ownerID = ObjectIdentifier(owner)
        owners.removeValue(forKey: ownerID)
        let removed = table.removeAll(ownerID: ownerID).map(\.context)
        owner.syncOpenInterfaceCount(0)
        return removed
    }
}

private final class HelperClientSession: NSObject, RemoteHIDHelperService, @unchecked Sendable {
    private weak var connection: NSXPCConnection?
    let clientUID: uid_t
    let clientPID: pid_t
    private let aliveState = OSAllocatedUnfairLock(initialState: true)
    private let lastHeartbeatNanos = OSAllocatedUnfairLock<UInt64>(initialState: clock_gettime_nsec_np(CLOCK_UPTIME_RAW))
    private let openInterfaceCount = OSAllocatedUnfairLock(initialState: 0)
    private let releaseScheduled = OSAllocatedUnfairLock(initialState: false)
    private let handshakeCompleted = OSAllocatedUnfairLock(initialState: false)

    init(connection: NSXPCConnection) {
        self.connection = connection
        self.clientUID = connection.effectiveUserIdentifier
        self.clientPID = connection.processIdentifier
    }

    func markHandshakeCompleted() {
        handshakeCompleted.withLock { $0 = true }
    }

    func hasCompletedHandshake() -> Bool {
        handshakeCompleted.withLock { $0 }
    }

    func isAlive() -> Bool {
        aliveState.withLock { $0 }
    }

    func markInactive() {
        aliveState.withLock { $0 = false }
    }

    func recordHeartbeat() {
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        lastHeartbeatNanos.withLock { $0 = now }
    }

    func lastHeartbeat() -> UInt64 {
        lastHeartbeatNanos.withLock { $0 }
    }

    func hasOpenInterfaces() -> Bool {
        openInterfaceCount.withLock { $0 > 0 }
    }

    func syncOpenInterfaceCount(_ count: Int) {
        openInterfaceCount.withLock { $0 = max(0, count) }
    }

    func invalidateConnection() {
        connection?.invalidate()
    }

    func notifyDisconnected(entryID: UInt64, sessionToken: String) {
        clientProxy()?.didDisconnectInterface(entryID: entryID, sessionToken: sessionToken)
    }

    private func scheduleRevocationRelease(reason: RemoteHIDHelper.SessionRevocationReason) {
        let shouldSchedule = releaseScheduled.withLock { pending -> Bool in
            if pending { return false }
            pending = true
            return true
        }
        guard shouldSchedule else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.releaseScheduled.withLock { $0 = false }
            let active = SeizedInterfaceRegistry.shared.removeAll(owner: self)
            self.openInterfaceCount.withLock { $0 = 0 }
            guard !active.isEmpty else { return }
            for ctx in active {
                ctx.close()
                self.notifyDisconnected(entryID: ctx.entryID, sessionToken: ctx.sessionToken)
            }
            if reason == .heartbeatExpired {
                logger.notice("Watchdog released \(active.count) interface(s) for unresponsive pid=\(self.clientPID)")
                self.markInactive()
                self.invalidateConnection()
            } else {
                logger.notice("Console user changed; released \(active.count) interface(s) for uid=\(self.clientUID) pid=\(self.clientPID)")
            }
        }
    }

    func checkLiveness(activeConsoleUID: uid_t?, nowNanos: UInt64) {
        guard let reason = RemoteHIDHelper.SessionLivenessPolicy.evaluate(
            hasOpenInterfaces: hasOpenInterfaces(),
            sessionUID: clientUID,
            activeConsoleUID: activeConsoleUID,
            lastHeartbeatNanos: lastHeartbeat(),
            nowNanos: nowNanos
        ) else { return }
        scheduleRevocationRelease(reason: reason)
    }

    private func clientProxy() -> RemoteHIDHelperClient? {
        connection?.remoteObjectProxyWithErrorHandler { error in
            logger.error("XPC remoteObjectProxy error: \(error.localizedDescription, privacy: .public)")
        } as? RemoteHIDHelperClient
    }

    func forwardReport(
        entryID: UInt64,
        sessionToken: String,
        sequence: UInt64,
        monotonicNanos: UInt64,
        reportID: UInt32,
        data: Data
    ) {
        guard ConsoleUserMonitor.shared.isActiveConsoleUser(clientUID) else {
            scheduleRevocationRelease(reason: .consoleUserChanged)
            return
        }
        clientProxy()?.didReceiveReport(
            entryID: entryID,
            sessionToken: sessionToken,
            sequence: sequence,
            monotonicNanos: monotonicNanos,
            reportID: reportID,
            data: data
        )
    }

    func handleRemoval(entryID: UInt64, sessionToken: String) {
        guard let ctx = SeizedInterfaceRegistry.shared.removeIfOwned(
            entryID: entryID,
            owner: self,
            sessionToken: sessionToken
        ) else { return }
        ctx.close()
        notifyDisconnected(entryID: entryID, sessionToken: sessionToken)
    }

    func heartbeat(withReply reply: @escaping (Bool) -> Void) {
        recordHeartbeat()
        reply(true)
    }

    func ping(withReply reply: @escaping (Data?) -> Void) {
        DispatchQueue.main.async { [weak self] in
            self?.markHandshakeCompleted()
            reply(RemoteHIDHelper.encode(currentPingResponse()))
        }
    }

    func requestInputMonitoringAccess(withReply reply: @escaping (Data?) -> Void) {
        DispatchQueue.main.async { [weak self] in
            self?.markHandshakeCompleted()
            let requested = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
            logger.notice("IOHIDRequestAccess(ListenEvent) returned \(requested)")
            reply(RemoteHIDHelper.encode(currentPingResponse()))
        }
    }

    func restartForPermissionRefresh(withReply reply: @escaping () -> Void) {
        DispatchQueue.main.async { [weak self] in
            guard let self else {
                reply()
                return
            }
            guard ConsoleUserMonitor.shared.isActiveConsoleUser(self.clientUID) else {
                logger.notice("Rejecting restartForPermissionRefresh from inactive console user uid=\(self.clientUID) pid=\(self.clientPID)")
                reply()
                return
            }
            self.releaseAllSync()
            reply()
            logger.notice("Restarting daemon process to refresh TCC Input Monitoring state")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                _exit(0)
            }
        }
    }

    func listRemoteInterfaces(withReply reply: @escaping (Data?) -> Void) {
        DispatchQueue.main.async {
            let list = enumerateAllowedDevices().map(\.info)
            reply(RemoteHIDHelper.encode(list))
        }
    }

    func openInterface(
        entryID: UInt64,
        exclusive: Bool,
        authorizedCustomVendorID: Int,
        authorizedCustomProductID: Int,
        sessionToken: String,
        withReply reply: @escaping (Data?) -> Void
    ) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let access = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent)
            guard self.hasCompletedHandshake() else {
                logger.notice("Rejected openInterface entry_id=\(entryID, format: .hex) reason=handshake_required")
                let resp = RemoteHIDHelper.OpenResponse(
                    entryID: entryID,
                    exclusive: exclusive,
                    status: kIOReturnNotReady,
                    listenAccessRaw: access.rawValue,
                    message: "handshake_required"
                )
                reply(RemoteHIDHelper.encode(resp))
                return
            }
            if let connection = self.connection, !isActiveConsoleUser(connection.effectiveUserIdentifier) {
                logger.notice(
                    "Rejected openInterface for inactive console user uid=\(connection.effectiveUserIdentifier)"
                )
                let resp = RemoteHIDHelper.OpenResponse(
                    entryID: entryID,
                    exclusive: exclusive,
                    status: kIOReturnNotPrivileged,
                    listenAccessRaw: access.rawValue,
                    message: "inactive_console_user"
                )
                reply(RemoteHIDHelper.encode(resp))
                return
            }
            guard access == kIOHIDAccessTypeGranted else {
                logger.notice(
                    "Rejected openInterface entry_id=\(entryID, format: .hex) reason=input_monitoring_not_granted access=\(access.rawValue)"
                )
                let resp = RemoteHIDHelper.OpenResponse(
                    entryID: entryID,
                    exclusive: exclusive,
                    status: kIOReturnNotPermitted,
                    listenAccessRaw: access.rawValue,
                    message: "input_monitoring_not_granted"
                )
                reply(RemoteHIDHelper.encode(resp))
                return
            }
            guard let match = enumerateAllHIDDevices().first(where: { $0.info.entryID == entryID }) else {
                let resp = RemoteHIDHelper.OpenResponse(
                    entryID: entryID,
                    exclusive: exclusive,
                    status: kIOReturnNoDevice,
                    listenAccessRaw: access.rawValue,
                    message: "device_not_found"
                )
                reply(RemoteHIDHelper.encode(resp))
                return
            }
            guard RemoteHIDHelper.isAllowedDevice(
                vendorID: match.info.vendorID,
                productID: match.info.productID,
                transport: match.info.transport,
                authorizedCustomVendorID: authorizedCustomVendorID,
                authorizedCustomProductID: authorizedCustomProductID
            ) else {
                logger.notice(
                    "Rejected openInterface entry_id=\(entryID, format: .hex) reason=device_not_in_allowlist vid=\(UInt32(truncatingIfNeeded: match.info.vendorID), format: .hex) pid=\(UInt32(truncatingIfNeeded: match.info.productID), format: .hex)"
                )
                let resp = RemoteHIDHelper.OpenResponse(
                    entryID: entryID,
                    exclusive: exclusive,
                    status: kIOReturnNotPrivileged,
                    listenAccessRaw: access.rawValue,
                    message: "device_not_in_allowlist"
                )
                reply(RemoteHIDHelper.encode(resp))
                return
            }
            self.recordHeartbeat()
            let releasedSameOwnerToken: String?
            switch SeizedInterfaceRegistry.shared.prepareOpen(entryID: entryID, requester: self) {
            case .ownedByOtherSession:
                logger.notice(
                    "Rejected openInterface entry_id=\(entryID, format: .hex) reason=owned_by_other_session pid=\(self.clientPID)"
                )
                let resp = RemoteHIDHelper.OpenResponse(
                    entryID: entryID,
                    exclusive: exclusive,
                    status: kIOReturnBusy,
                    listenAccessRaw: access.rawValue,
                    message: "owned_by_other_session"
                )
                reply(RemoteHIDHelper.encode(resp))
                return
            case let .acquired(replacedSameOwnerSessionToken):
                releasedSameOwnerToken = replacedSameOwnerSessionToken
            }
            let options = IOOptionBits(exclusive ? kIOHIDOptionsTypeSeizeDevice : kIOHIDOptionsTypeNone)
            let status = IOHIDDeviceOpen(match.device, options)
            let message = describeIOReturn(status)
            logger.notice(
                "Open entry_id=\(entryID, format: .hex) exclusive=\(exclusive) status=\(status) (\(message, privacy: .public)) access=\(access.rawValue)"
            )
            if status == kIOReturnSuccess {
                let ctx = SeizedDeviceContext(
                    entryID: entryID,
                    sessionToken: sessionToken,
                    device: match.device,
                    maxInputReportSize: match.info.maxInputReportSize,
                    owner: self
                )
                IOHIDDeviceScheduleWithRunLoop(match.device, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
                ctx.scheduled = true
                let rawCtx = Unmanaged.passUnretained(ctx).toOpaque()
                IOHIDDeviceRegisterInputReportCallback(
                    match.device,
                    ctx.buffer,
                    ctx.bufferSize,
                    hidInputReportCallback,
                    rawCtx
                )
                IOHIDDeviceRegisterRemovalCallback(match.device, hidRemovalCallback, rawCtx)
                SeizedInterfaceRegistry.shared.store(entryID: entryID, owner: self, context: ctx)
            }
            let resp = RemoteHIDHelper.OpenResponse(
                entryID: entryID,
                exclusive: exclusive,
                status: status,
                listenAccessRaw: access.rawValue,
                message: message,
                releasedPreviousSessionToken: releasedSameOwnerToken
            )
            reply(RemoteHIDHelper.encode(resp))
        }
    }

    func releaseInterface(
        entryID: UInt64,
        sessionToken: String,
        withReply reply: @escaping (Int32) -> Void
    ) {
        DispatchQueue.main.async { [weak self] in
            guard let self else {
                reply(kIOReturnNotOpen)
                return
            }
            if let ctx = SeizedInterfaceRegistry.shared.removeIfOwned(
                entryID: entryID,
                owner: self,
                sessionToken: sessionToken
            ) {
                ctx.close()
                reply(kIOReturnSuccess)
            } else {
                reply(kIOReturnNotOpen)
            }
        }
    }

    func releaseAll(withReply reply: @escaping () -> Void) {
        DispatchQueue.main.async { [weak self] in
            self?.releaseAllSync()
            reply()
        }
    }

    func releaseAllSync() {
        let active = SeizedInterfaceRegistry.shared.removeAll(owner: self)
        openInterfaceCount.withLock { $0 = 0 }
        for ctx in active {
            ctx.close()
        }
    }
}

private final class HelperListenerDelegate: NSObject, NSXPCListenerDelegate, @unchecked Sendable {
    private let clientRequirement: String?
    private let idleExitDelay: TimeInterval = 5
    private var idleExitWorkItem: DispatchWorkItem?
    private let sessionsLock = OSAllocatedUnfairLock(initialState: [ObjectIdentifier: HelperClientSession]())
    private let watchdogQueue = DispatchQueue(label: "com.zfdang.remote-buddy.hid-helper.watchdog")
    private var watchdogTimer: DispatchSourceTimer?

    init(clientRequirement: String?) {
        self.clientRequirement = clientRequirement
        super.init()
        startWatchdog()
    }

    private func startWatchdog() {
        let timer = DispatchSource.makeTimerSource(queue: watchdogQueue)
        timer.schedule(deadline: .now() + .seconds(1), repeating: .seconds(1))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let snapshot = self.sessionsLock.withLock { Array($0.values) }
            guard !snapshot.isEmpty else { return }
            let consoleUID = ConsoleUserMonitor.shared.currentUID()
            let nowNanos = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
            for session in snapshot {
                session.checkLiveness(activeConsoleUID: consoleUID, nowNanos: nowNanos)
            }
        }
        timer.resume()
        watchdogTimer = timer
    }

    private func cancelIdleExit() {
        idleExitWorkItem?.cancel()
        idleExitWorkItem = nil
    }

    private func scheduleIdleExitIfNoClients() {
        guard sessionsLock.withLock({ $0.isEmpty }) else { return }
        idleExitWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self, self.sessionsLock.withLock({ $0.isEmpty }) else { return }
            logger.notice("No active XPC clients for \(self.idleExitDelay)s; exiting idle daemon")
            _exit(0)
        }
        idleExitWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + idleExitDelay, execute: workItem)
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard let clientRequirement else {
            logger.error("missing leaf signing certificate; refusing XPC connection")
            return false
        }
        guard isActiveConsoleUser(connection.effectiveUserIdentifier) else {
            logger.notice("Refusing XPC connection from inactive console user uid=\(connection.effectiveUserIdentifier) pid=\(connection.processIdentifier)")
            return false
        }
        connection.setCodeSigningRequirement(clientRequirement)
        connection.exportedInterface = NSXPCInterface(with: RemoteHIDHelperService.self)
        connection.remoteObjectInterface = NSXPCInterface(with: RemoteHIDHelperClient.self)
        let session = HelperClientSession(connection: connection)
        connection.exportedObject = session
        sessionsLock.withLock { $0[ObjectIdentifier(session)] = session }
        DispatchQueue.main.async { [weak self] in
            self?.cancelIdleExit()
        }
        connection.interruptionHandler = {
            session.markInactive()
            logger.notice("XPC client interrupted; releasing seized devices")
            DispatchQueue.main.async {
                session.releaseAllSync()
            }
        }
        connection.invalidationHandler = { [weak self] in
            session.markInactive()
            _ = self?.sessionsLock.withLock { $0.removeValue(forKey: ObjectIdentifier(session)) }
            logger.notice("XPC client invalidated; releasing seized devices")
            DispatchQueue.main.async {
                session.releaseAllSync()
                self?.scheduleIdleExitIfNoClients()
            }
        }
        connection.resume()
        logger.notice("Accepted XPC connection pid=\(connection.processIdentifier)")
        return true
    }
}

ConsoleUserMonitor.shared.start()
let clientRequirement = RemoteHIDHelper.clientRequirementForSelf()
logger.notice(
    "Starting \(RemoteHIDHelper.helperBundleIdentifier, privacy: .public) uid=\(getuid()) euid=\(geteuid()) pid=\(getpid()) has_req=\(clientRequirement != nil)"
)
let listener = NSXPCListener(machServiceName: RemoteHIDHelper.machServiceName)
private let delegate = HelperListenerDelegate(clientRequirement: clientRequirement)
listener.delegate = delegate
listener.resume()
withExtendedLifetime(delegate) {
    RunLoop.main.run()
}
