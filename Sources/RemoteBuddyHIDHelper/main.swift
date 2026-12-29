import Darwin
import Foundation
import IOKit
import IOKit.hid
import os
import RemoteHIDHelperSupport
import SystemConfiguration

private let logger = Logger(subsystem: RemoteHIDHelper.helperBundleIdentifier, category: "daemon")

private func isActiveConsoleUser(_ uid: uid_t) -> Bool {
    var consoleUID: uid_t = 0
    guard let name = SCDynamicStoreCopyConsoleUser(nil, &consoleUID, nil) as String?,
          !name.isEmpty,
          name != "loginwindow"
    else {
        return false
    }
    return consoleUID == uid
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
/// so a fast reconnect never self-contends with an older session's pending close.
private final class SeizedInterfaceRegistry {
    struct Entry {
        let ownerID: ObjectIdentifier
        weak var owner: HelperClientSession?
        let context: SeizedDeviceContext
    }

    static let shared = SeizedInterfaceRegistry()
    private var entries: [UInt64: Entry] = [:]

    func store(entryID: UInt64, owner: HelperClientSession, context: SeizedDeviceContext) {
        entries[entryID] = Entry(ownerID: ObjectIdentifier(owner), owner: owner, context: context)
    }

    func releaseForReopen(entryID: UInt64, requester: HelperClientSession) {
        guard let existing = entries.removeValue(forKey: entryID) else { return }
        existing.context.close()
        if existing.ownerID != ObjectIdentifier(requester) {
            logger.notice("Released stale hold from prior session entry_id=\(entryID, format: .hex)")
            existing.owner?.notifyDisconnected(entryID: entryID, sessionToken: existing.context.sessionToken)
        }
    }

    func removeIfOwned(entryID: UInt64, owner: HelperClientSession, sessionToken: String? = nil) -> SeizedDeviceContext? {
        guard let existing = entries[entryID], existing.ownerID == ObjectIdentifier(owner) else {
            return nil
        }
        if let sessionToken, existing.context.sessionToken != sessionToken {
            return nil
        }
        entries.removeValue(forKey: entryID)
        return existing.context
    }

    func removeAll(owner: HelperClientSession) -> [SeizedDeviceContext] {
        let ownerID = ObjectIdentifier(owner)
        let ownedKeys = entries.compactMap { key, value in
            value.ownerID == ownerID ? key : nil
        }
        return ownedKeys.compactMap { entries.removeValue(forKey: $0)?.context }
    }
}

private final class HelperClientSession: NSObject, RemoteHIDHelperService {
    private weak var connection: NSXPCConnection?

    init(connection: NSXPCConnection) {
        self.connection = connection
    }

    func notifyDisconnected(entryID: UInt64, sessionToken: String) {
        clientProxy()?.didDisconnectInterface(entryID: entryID, sessionToken: sessionToken)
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

    func ping(withReply reply: @escaping (Data?) -> Void) {
        DispatchQueue.main.async {
            reply(RemoteHIDHelper.encode(currentPingResponse()))
        }
    }

    func requestInputMonitoringAccess(withReply reply: @escaping (Data?) -> Void) {
        DispatchQueue.main.async {
            let requested = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
            logger.notice("IOHIDRequestAccess(ListenEvent) returned \(requested)")
            reply(RemoteHIDHelper.encode(currentPingResponse()))
        }
    }

    func restartForPermissionRefresh(withReply reply: @escaping () -> Void) {
        DispatchQueue.main.async { [weak self] in
            self?.releaseAllSync()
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
            SeizedInterfaceRegistry.shared.releaseForReopen(entryID: entryID, requester: self)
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
                message: message
            )
            reply(RemoteHIDHelper.encode(resp))
        }
    }

    func releaseInterface(entryID: UInt64, withReply reply: @escaping (Int32) -> Void) {
        DispatchQueue.main.async { [weak self] in
            guard let self else {
                reply(kIOReturnNotOpen)
                return
            }
            if let ctx = SeizedInterfaceRegistry.shared.removeIfOwned(entryID: entryID, owner: self) {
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
        for ctx in active {
            ctx.close()
        }
    }
}

private final class HelperListenerDelegate: NSObject, NSXPCListenerDelegate {
    private let clientRequirement: String?
    private let idleExitDelay: TimeInterval = 5
    private var activeConnections = 0
    private var idleExitWorkItem: DispatchWorkItem?

    init(clientRequirement: String?) {
        self.clientRequirement = clientRequirement
    }

    private func connectionDidOpen() {
        idleExitWorkItem?.cancel()
        idleExitWorkItem = nil
        activeConnections += 1
    }

    private func connectionDidClose() {
        activeConnections = max(0, activeConnections - 1)
        guard activeConnections == 0 else { return }
        idleExitWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self, self.activeConnections == 0 else { return }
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
        DispatchQueue.main.async { [weak self] in
            self?.connectionDidOpen()
        }
        connection.interruptionHandler = {
            logger.notice("XPC client interrupted; releasing seized devices")
            DispatchQueue.main.async {
                session.releaseAllSync()
            }
        }
        connection.invalidationHandler = { [weak self] in
            logger.notice("XPC client invalidated; releasing seized devices")
            DispatchQueue.main.async {
                session.releaseAllSync()
                self?.connectionDidClose()
            }
        }
        connection.resume()
        logger.notice("Accepted XPC connection pid=\(connection.processIdentifier)")
        return true
    }
}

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
