#if DEBUG
import Darwin
import Foundation
import IOKit
import IOKit.hid
import os
import RemoteHIDHelperSupport

enum RemoteHIDHelperProbeCLI {
    private static let presets: [String: (vendorID: Int, productID: Int)] = [
        "g10s": (0x620A, 0x0407),
        "rc003": (0x2717, 0x32B8),
        "g9n9n": (0x18D1, 0x9450),
        "gy3le": (0x18D1, 0x9451),
        "g10": (0x0957, 0x0006),
    ]

    private static func log(_ message: String) {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        print("\(formatter.string(from: Date())) \(message)")
        fflush(stdout)
    }

    private static func accessName(_ raw: UInt32) -> String {
        switch IOHIDAccessType(rawValue: raw) {
        case kIOHIDAccessTypeGranted: return "granted"
        case kIOHIDAccessTypeDenied: return "denied"
        case kIOHIDAccessTypeUnknown: return "unknown"
        default: return "other(\(raw))"
        }
    }

    private static func formatIOReturn(_ status: Int32) -> String {
        let hex = String(format: "0x%08x", UInt32(bitPattern: status))
        let name: String
        switch status {
        case kIOReturnSuccess: name = "kIOReturnSuccess"
        case kIOReturnNotPrivileged: name = "kIOReturnNotPrivileged"
        case kIOReturnNotPermitted: name = "kIOReturnNotPermitted"
        case kIOReturnExclusiveAccess: name = "kIOReturnExclusiveAccess"
        case kIOReturnBusy: name = "kIOReturnBusy"
        case kIOReturnNoDevice: name = "kIOReturnNoDevice"
        case kIOReturnNotAttached: name = "kIOReturnNotAttached"
        default: name = "other"
        }
        return "\(status) (\(hex), \(name))"
    }

    private static func parseHexUInt64(_ text: String) -> UInt64? {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let hex = cleaned.hasPrefix("0x") ? String(cleaned.dropFirst(2)) : cleaned
        guard !hex.isEmpty else { return nil }
        return UInt64(hex, radix: 16)
    }

    private final class ProbeClientReceiver: NSObject, RemoteHIDHelperSupport.RemoteHIDHelperClient, @unchecked Sendable {
        private let lock = OSAllocatedUnfairLock(initialState: [UInt64: Int]())

        func didReceiveReport(
            entryID: UInt64,
            sessionToken: String,
            sequence: UInt64,
            monotonicNanos: UInt64,
            reportID: UInt32,
            data: Data
        ) {
            lock.withLock { $0[entryID, default: 0] += 1 }
            let hex = data.map { String(format: "%02x", $0) }.joined(separator: " ")
            let entryHex = String(format: "0x%llx", entryID)
            log(
                "XPC_REPORT entry_id=\(entryHex) seq=\(sequence) " +
                "report_id=\(reportID) len=\(data.count) data=[\(hex)]"
            )
        }

        func didDisconnectInterface(entryID: UInt64, sessionToken: String) {
            let entryHex = String(format: "0x%llx", entryID)
            log("XPC_DISCONNECTED entry_id=\(entryHex) token=\(sessionToken)")
        }

        func reportCount(for entryID: UInt64) -> Int {
            lock.withLock { $0[entryID, default: 0] }
        }
    }

    private static func makeConnection(receiver: ProbeClientReceiver?) -> (NSXPCConnection, RemoteHIDHelperService)? {
        guard let helperRequirement = RemoteHIDHelper.helperRequirementForSelf() else {
            fputs(
                "ERROR: Current RemoteBuddy binary has no signing leaf certificate. " +
                "Build with 'python3 scripts/build-local-signed.py --configuration debug --with-hid-helper'.\n",
                stderr
            )
            return nil
        }
        let connection = NSXPCConnection(
            machServiceName: RemoteHIDHelper.machServiceName,
            options: .privileged
        )
        connection.setCodeSigningRequirement(helperRequirement)
        connection.remoteObjectInterface = NSXPCInterface(with: RemoteHIDHelperService.self)
        if let receiver {
            connection.exportedInterface = NSXPCInterface(with: RemoteHIDHelperSupport.RemoteHIDHelperClient.self)
            connection.exportedObject = receiver
        }
        connection.interruptionHandler = {
            log("XPC_INTERRUPTED")
        }
        connection.invalidationHandler = {
            log("XPC_INVALIDATED")
        }
        connection.resume()
        let proxy = connection.remoteObjectProxyWithErrorHandler { error in
            log("XPC_ERROR \(error.localizedDescription)")
        } as? RemoteHIDHelperService
        guard let proxy else {
            connection.invalidate()
            return nil
        }
        return (connection, proxy)
    }

    private static func printPing(_ ping: RemoteHIDHelper.PingResponse) {
        log(
            "DAEMON protocol=\(ping.protocolVersion) version=\"\(ping.bundleVersion)\" " +
            "uid=\(ping.uid) euid=\(ping.euid) pid=\(ping.pid) " +
            "listen_access=\(accessName(ping.listenAccessRaw))(\(ping.listenAccessRaw)) " +
            "leaf=\(ping.leafCertificateSHA1 ?? "none")"
        )
    }

    private static func printInterfaces(_ list: [RemoteHIDHelper.InterfaceInfo]) {
        log("INTERFACES count=\(list.count)")
        for (idx, info) in list.enumerated() {
            let entryHex = String(format: "0x%llx", info.entryID)
            let vidPid = String(format: "0x%04x:0x%04x", info.vendorID, info.productID)
            let usage = String(format: "%02X/%02X", info.primaryUsagePage, info.primaryUsage)
            print(
                "  [\(idx)] entry_id=\(entryHex) \(vidPid) product=\"\(info.product)\" " +
                "transport=\"\(info.transport)\" primary=\(usage) " +
                "is_keyboard=\(info.isKeyboardUsage) is_pointing=\(info.isPointingUsage) " +
                "max_input=\(info.maxInputReportSize)"
            )
        }
        fflush(stdout)
    }

    private final class ReplyBox<Value>: @unchecked Sendable {
        var value: Value?
    }

    private static func waitForReply<T>(_ invoke: (@escaping (T) -> Void) -> Void, timeout: TimeInterval = 5) -> T? {
        let box = ReplyBox<T>()
        let semaphore = DispatchSemaphore(value: 0)
        invoke { result in
            box.value = result
            semaphore.signal()
        }
        if semaphore.wait(timeout: .now() + timeout) == .timedOut {
            log("TIMEOUT waiting for daemon reply after \(timeout)s")
            return nil
        }
        return box.value
    }

    static func run(arguments: [String]) -> Never {
        let leaf = RemoteHIDHelper.selfLeafCertificateSHA1Hex() ?? "none"
        let clientAccess = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent)
        log(
            "CLIENT uid=\(getuid()) euid=\(geteuid()) pid=\(getpid()) " +
            "listen_access=\(accessName(clientAccess.rawValue))(\(clientAccess.rawValue)) leaf=\(leaf)"
        )

        guard let subcommand = arguments.first else {
            fputs(
                "Usage: RemoteBuddy --hid-helper-probe <ping | request-access | restart | seize [--preset g10s|rc003|g9n9n | --entry-id <hex>] [--duration <sec>]>\n",
                stderr
            )
            exit(2)
        }
        let rest = Array(arguments.dropFirst())

        switch subcommand {
        case "ping":
            guard let (connection, service) = makeConnection(receiver: nil) else { exit(2) }
            defer { connection.invalidate() }
            guard let pingData = waitForReply({ service.ping(withReply: $0) }),
                  let ping = RemoteHIDHelper.decode(RemoteHIDHelper.PingResponse.self, from: pingData)
            else { exit(1) }
            printPing(ping)
            if let listData = waitForReply({ service.listRemoteInterfaces(withReply: $0) }),
               let list = RemoteHIDHelper.decode([RemoteHIDHelper.InterfaceInfo].self, from: listData) {
                printInterfaces(list)
            }
            exit(0)

        case "request-access":
            guard let (connection, service) = makeConnection(receiver: nil) else { exit(2) }
            defer { connection.invalidate() }
            guard let data = waitForReply({ service.requestInputMonitoringAccess(withReply: $0) }, timeout: 15),
                  let ping = RemoteHIDHelper.decode(RemoteHIDHelper.PingResponse.self, from: data)
            else { exit(1) }
            printPing(ping)
            exit(ping.listenAccessGranted ? 0 : 1)

        case "restart":
            guard let (connection, service) = makeConnection(receiver: nil) else { exit(2) }
            defer { connection.invalidate() }
            let _ = waitForReply { done in
                service.restartForPermissionRefresh { done(()) }
            }
            log("RESTART requested")
            exit(0)

        case "seize":
            var presetName: String? = "g10s"
            var entryIDFilter: UInt64?
            var duration = 20
            var i = 0
            while i < rest.count {
                let arg = rest[i]
                switch arg {
                case "--preset":
                    i += 1
                    guard i < rest.count, presets[rest[i].lowercased()] != nil else {
                        fputs("ERROR: invalid --preset (expected g10s|rc003|g9n9n)\n", stderr)
                        exit(2)
                    }
                    presetName = rest[i].lowercased()
                    entryIDFilter = nil
                case "--entry-id":
                    i += 1
                    guard i < rest.count, let parsed = parseHexUInt64(rest[i]) else {
                        fputs("ERROR: invalid --entry-id\n", stderr)
                        exit(2)
                    }
                    entryIDFilter = parsed
                    presetName = nil
                case "--duration":
                    i += 1
                    guard i < rest.count, let parsed = Int(rest[i]), (1...120).contains(parsed) else {
                        fputs("ERROR: invalid --duration (expected 1...120)\n", stderr)
                        exit(2)
                    }
                    duration = parsed
                default:
                    fputs("ERROR: unknown argument '\(arg)'\n", stderr)
                    exit(2)
                }
                i += 1
            }

            let receiver = ProbeClientReceiver()
            guard let (connection, service) = makeConnection(receiver: receiver) else { exit(2) }
            defer { connection.invalidate() }

            guard let pingData = waitForReply({ service.ping(withReply: $0) }),
                  let ping = RemoteHIDHelper.decode(RemoteHIDHelper.PingResponse.self, from: pingData)
            else {
                log("HANDSHAKE_FAILED reason=ping_timeout_or_decode")
                exit(1)
            }
            guard ping.protocolVersion == RemoteHIDHelper.protocolVersion else {
                log(
                    "HANDSHAKE_FAILED reason=protocol_mismatch " +
                    "expected=\(RemoteHIDHelper.protocolVersion) actual=\(ping.protocolVersion)"
                )
                exit(1)
            }

            guard let listData = waitForReply({ service.listRemoteInterfaces(withReply: $0) }),
                  let list = RemoteHIDHelper.decode([RemoteHIDHelper.InterfaceInfo].self, from: listData)
            else { exit(1) }
            printInterfaces(list)

            let targets: [RemoteHIDHelper.InterfaceInfo]
            if let entryIDFilter {
                targets = list.filter { $0.entryID == entryIDFilter }
            } else if let presetName, let preset = presets[presetName] {
                targets = list.filter { $0.vendorID == preset.vendorID && $0.productID == preset.productID }
            } else {
                targets = []
            }
            guard !targets.isEmpty else {
                log("NO_MATCHING_INTERFACES")
                exit(1)
            }

            var seizedEntries: [(RemoteHIDHelper.InterfaceInfo, RemoteHIDHelper.OpenResponse)] = []
            let sessionToken = UUID().uuidString
            for target in targets {
                let entryHex = String(format: "0x%llx", target.entryID)
                guard let respData = waitForReply({
                    service.openInterface(
                        entryID: target.entryID,
                        exclusive: true,
                        authorizedCustomVendorID: 0,
                        authorizedCustomProductID: 0,
                        sessionToken: sessionToken,
                        withReply: $0
                    )
                }),
                let resp = RemoteHIDHelper.decode(RemoteHIDHelper.OpenResponse.self, from: respData)
                else {
                    log("SEIZE entry_id=\(entryHex) status=timeout")
                    continue
                }
                log(
                    "SEIZE entry_id=\(entryHex) status=\(formatIOReturn(resp.status)) " +
                    "message=\(resp.message) " +
                    "daemon_access=\(accessName(resp.listenAccessRaw))(\(resp.listenAccessRaw)) " +
                    "is_keyboard=\(target.isKeyboardUsage) is_pointing=\(target.isPointingUsage)"
                )
                seizedEntries.append((target, resp))
            }

            let succeeded = seizedEntries.filter { $0.1.status == kIOReturnSuccess }
            if !succeeded.isEmpty {
                log("CAPTURING count=\(succeeded.count) duration=\(duration)s (press Ctrl-C to stop early)")
                let done = DispatchSemaphore(value: 0)
                signal(SIGINT, SIG_IGN)
                signal(SIGTERM, SIG_IGN)
                let sigint = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global())
                sigint.setEventHandler {
                    log("SIGNAL SIGINT; releasing")
                    done.signal()
                }
                let sigterm = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .global())
                sigterm.setEventHandler {
                    log("SIGNAL SIGTERM; releasing")
                    done.signal()
                }
                let heartbeatTimer = DispatchSource.makeTimerSource(queue: .global())
                heartbeatTimer.schedule(deadline: .now() + .seconds(2), repeating: .seconds(2))
                heartbeatTimer.setEventHandler {
                    service.heartbeat { _ in }
                }
                heartbeatTimer.resume()
                sigint.resume()
                sigterm.resume()
                _ = done.wait(timeout: .now() + .seconds(duration))
                heartbeatTimer.cancel()
                sigint.cancel()
                sigterm.cancel()
                let _ = waitForReply { done in
                    service.releaseAll(withReply: { done(()) })
                }
            }

            log("SUMMARY")
            for (target, resp) in seizedEntries {
                let entryHex = String(format: "0x%llx", target.entryID)
                print(
                    "  entry_id=\(entryHex) status=\(formatIOReturn(resp.status)) " +
                    "reports=\(receiver.reportCount(for: target.entryID))"
                )
            }
            fflush(stdout)
            exit(succeeded.isEmpty ? 1 : 0)

        default:
            fputs("ERROR: unknown subcommand '\(subcommand)'\n", stderr)
            exit(2)
        }
    }
}
#endif
