import CryptoKit
import Foundation
import Security

@objc(RBRemoteHIDHelperService)
public protocol RemoteHIDHelperService {
    func ping(withReply reply: @escaping (Data?) -> Void)
    func requestInputMonitoringAccess(withReply reply: @escaping (Data?) -> Void)
    func restartForPermissionRefresh(withReply reply: @escaping () -> Void)
    func listRemoteInterfaces(withReply reply: @escaping (Data?) -> Void)
    func openInterface(
        entryID: UInt64,
        exclusive: Bool,
        authorizedCustomVendorID: Int,
        authorizedCustomProductID: Int,
        sessionToken: String,
        withReply reply: @escaping (Data?) -> Void
    )
    func releaseInterface(
        entryID: UInt64,
        sessionToken: String,
        withReply reply: @escaping (Int32) -> Void
    )
    func releaseAll(withReply reply: @escaping () -> Void)
    func heartbeat(withReply reply: @escaping (Bool) -> Void)
}

@objc(RBRemoteHIDHelperClient)
public protocol RemoteHIDHelperClient {
    func didReceiveReport(
        entryID: UInt64,
        sessionToken: String,
        sequence: UInt64,
        monotonicNanos: UInt64,
        reportID: UInt32,
        data: Data
    )
    func didDisconnectInterface(entryID: UInt64, sessionToken: String)
}

public enum RemoteHIDHelper {
    public static let machServiceName = "com.zfdang.remote-buddy.hid-helper"
    public static let helperBundleIdentifier = "com.zfdang.remote-buddy.hid-helper"
    public static let mainAppBundleIdentifier = "com.zfdang.remote-buddy"
    // Bumped to 6 when Google TV G10 Reference Remote (0957:0006) was added to allowlistedDevices
    // so older helpers surface .protocolMismatch immediately instead of failing with device_not_in_allowlist.
    public static let protocolVersion = 6
    public static let installedHelperBundlePath =
        "/Library/Application Support/RemoteBuddy/Remote Buddy HID Helper.app"
    public static let installedLaunchDaemonPlistPath =
        "/Library/LaunchDaemons/com.zfdang.remote-buddy.hid-helper.plist"
    public static let maximumReportLength = 256
    public static let allowlistedDevices: [(vendorID: Int, productID: Int)] = [
        (0x620A, 0x0407), // G10S Pro BT / T1
        (0x2717, 0x32B8), // Xiaomi RC001 / RC003
        (0x18D1, 0x9450), // Google G9N9N
        (0x18D1, 0x9451), // Google Streamer GY3LE
        (0x0957, 0x0006), // Google TV G10 Reference Remote (B21)
    ]

    public struct PingResponse: Codable, Sendable, Equatable {
        public let protocolVersion: Int
        public let bundleVersion: String
        public let uid: UInt32
        public let euid: UInt32
        public let pid: Int32
        public let listenAccessRaw: UInt32
        public let listenAccessGranted: Bool
        public let leafCertificateSHA1: String?

        public init(
            protocolVersion: Int,
            bundleVersion: String,
            uid: UInt32,
            euid: UInt32,
            pid: Int32,
            listenAccessRaw: UInt32,
            listenAccessGranted: Bool,
            leafCertificateSHA1: String?
        ) {
            self.protocolVersion = protocolVersion
            self.bundleVersion = bundleVersion
            self.uid = uid
            self.euid = euid
            self.pid = pid
            self.listenAccessRaw = listenAccessRaw
            self.listenAccessGranted = listenAccessGranted
            self.leafCertificateSHA1 = leafCertificateSHA1
        }
    }

    public struct InterfaceInfo: Codable, Sendable, Equatable {
        public let entryID: UInt64
        public let vendorID: Int
        public let productID: Int
        public let product: String
        public let manufacturer: String
        public let transport: String
        public let locationID: UInt32
        public let primaryUsagePage: Int
        public let primaryUsage: Int
        public let isKeyboardUsage: Bool
        public let isPointingUsage: Bool
        public let maxInputReportSize: Int

        public init(
            entryID: UInt64,
            vendorID: Int,
            productID: Int,
            product: String,
            manufacturer: String,
            transport: String,
            locationID: UInt32,
            primaryUsagePage: Int,
            primaryUsage: Int,
            isKeyboardUsage: Bool,
            isPointingUsage: Bool,
            maxInputReportSize: Int
        ) {
            self.entryID = entryID
            self.vendorID = vendorID
            self.productID = productID
            self.product = product
            self.manufacturer = manufacturer
            self.transport = transport
            self.locationID = locationID
            self.primaryUsagePage = primaryUsagePage
            self.primaryUsage = primaryUsage
            self.isKeyboardUsage = isKeyboardUsage
            self.isPointingUsage = isPointingUsage
            self.maxInputReportSize = maxInputReportSize
        }
    }

    public struct OpenResponse: Codable, Sendable, Equatable {
        public let entryID: UInt64
        public let exclusive: Bool
        public let status: Int32
        public let listenAccessRaw: UInt32
        public let message: String
        public let releasedPreviousSessionToken: String?

        public init(
            entryID: UInt64,
            exclusive: Bool,
            status: Int32,
            listenAccessRaw: UInt32,
            message: String,
            releasedPreviousSessionToken: String? = nil
        ) {
            self.entryID = entryID
            self.exclusive = exclusive
            self.status = status
            self.listenAccessRaw = listenAccessRaw
            self.message = message
            self.releasedPreviousSessionToken = releasedPreviousSessionToken
        }
    }

    public struct SequenceTracker: Sendable {
        public enum Verdict: Equatable, Sendable {
            case accept
            case stale
            case gap(expected: UInt64, actual: UInt64)
        }

        public private(set) var lastSequence: UInt64 = 0

        public init() {}

        public mutating func observe(_ sequence: UInt64) -> Verdict {
            guard sequence != 0 else { return .stale }
            if lastSequence == 0 {
                lastSequence = sequence
                return .accept
            }
            if sequence <= lastSequence {
                return .stale
            }
            let expected = lastSequence + 1
            if sequence == expected {
                lastSequence = sequence
                return .accept
            }
            return .gap(expected: expected, actual: sequence)
        }
    }

    public struct SeizedOwnershipTable<OwnerID: Hashable, Context> {
        public struct Entry {
            public let ownerID: OwnerID
            public let sessionToken: String
            public let context: Context

            public init(ownerID: OwnerID, sessionToken: String, context: Context) {
                self.ownerID = ownerID
                self.sessionToken = sessionToken
                self.context = context
            }
        }

        public enum AcquireDecision {
            case acquired(replacedContext: Context?, replacedDifferentOwner: Bool)
            case ownedByOtherSession
        }

        private var entries: [UInt64: Entry] = [:]

        public init() {}

        public mutating func prepareOpen(
            entryID: UInt64,
            requester: OwnerID,
            isOwnerAlive: (OwnerID) -> Bool
        ) -> AcquireDecision {
            guard let existing = entries[entryID] else {
                return .acquired(replacedContext: nil, replacedDifferentOwner: false)
            }
            if existing.ownerID == requester {
                entries.removeValue(forKey: entryID)
                return .acquired(replacedContext: existing.context, replacedDifferentOwner: false)
            }
            if !isOwnerAlive(existing.ownerID) {
                entries.removeValue(forKey: entryID)
                return .acquired(replacedContext: existing.context, replacedDifferentOwner: true)
            }
            return .ownedByOtherSession
        }

        public mutating func store(
            entryID: UInt64,
            ownerID: OwnerID,
            sessionToken: String,
            context: Context
        ) {
            entries[entryID] = Entry(ownerID: ownerID, sessionToken: sessionToken, context: context)
        }

        public mutating func remove(
            entryID: UInt64,
            ownerID: OwnerID,
            sessionToken: String? = nil
        ) -> Context? {
            guard let existing = entries[entryID], existing.ownerID == ownerID else {
                return nil
            }
            if let sessionToken, existing.sessionToken != sessionToken {
                return nil
            }
            entries.removeValue(forKey: entryID)
            return existing.context
        }

        public mutating func removeAll(ownerID: OwnerID) -> [Context] {
            let ownedKeys = entries.compactMap { key, value in
                value.ownerID == ownerID ? key : nil
            }
            return ownedKeys.compactMap { entries.removeValue(forKey: $0)?.context }
        }

        public func hasEntries(for ownerID: OwnerID) -> Bool {
            entries.values.contains { $0.ownerID == ownerID }
        }

        public func count(for ownerID: OwnerID) -> Int {
            entries.values.reduce(into: 0) { count, entry in
                if entry.ownerID == ownerID { count += 1 }
            }
        }
    }

    public enum SessionRevocationReason: Equatable, Sendable {
        case heartbeatExpired
        case consoleUserChanged
    }

    public enum SessionLivenessPolicy {
        public static let defaultHeartbeatTimeoutNanos: UInt64 = 6_000_000_000

        public static func evaluate(
            hasOpenInterfaces: Bool,
            sessionUID: UInt32,
            activeConsoleUID: UInt32?,
            lastHeartbeatNanos: UInt64,
            nowNanos: UInt64,
            timeoutNanos: UInt64 = defaultHeartbeatTimeoutNanos
        ) -> SessionRevocationReason? {
            guard hasOpenInterfaces else { return nil }
            if activeConsoleUID != sessionUID {
                return .consoleUserChanged
            }
            if nowNanos >= lastHeartbeatNanos, (nowNanos - lastHeartbeatNanos) > timeoutNanos {
                return .heartbeatExpired
            }
            return nil
        }
    }

    public static func isAllowedDevice(
        vendorID: Int,
        productID: Int,
        transport: String,
        authorizedCustomVendorID: Int = 0,
        authorizedCustomProductID: Int = 0
    ) -> Bool {
        if vendorID == 0 || vendorID == 0x05AC || vendorID == 0x004C {
            return false
        }
        let upperTransport = transport.uppercased()
        if upperTransport == "SPI" || upperTransport == "FIFO" || upperTransport == "AID" {
            return false
        }
        if allowlistedDevices.contains(where: { $0.vendorID == vendorID && $0.productID == productID }) {
            return true
        }
        if authorizedCustomVendorID != 0,
           authorizedCustomProductID != 0,
           vendorID == authorizedCustomVendorID,
           productID == authorizedCustomProductID,
           transport.caseInsensitiveCompare("Bluetooth Low Energy") == .orderedSame {
            return true
        }
        return false
    }

    public static func codeSigningRequirement(
        bundleIdentifier: String,
        leafCertificateSHA1Hex: String
    ) -> String? {
        guard !bundleIdentifier.isEmpty, !bundleIdentifier.contains("\"") else {
            return nil
        }
        let normalized = leafCertificateSHA1Hex
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard normalized.count == 40,
              normalized.unicodeScalars.allSatisfy({
                  ("0"..."9").contains($0) || ("a"..."f").contains($0)
              })
        else {
            return nil
        }
        return "identifier \"\(bundleIdentifier)\" and certificate leaf = H\"\(normalized)\""
    }

    private final class CertificateDigestBox: @unchecked Sendable {
        var value: String?
    }

    private static let cachedSelfLeafCertificateSHA1Hex: String? = {
        guard Thread.isMainThread else {
            return computeSelfLeafCertificateSHA1Hex()
        }
        let box = CertificateDigestBox()
        let semaphore = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            box.value = computeSelfLeafCertificateSHA1Hex()
            semaphore.signal()
        }
        semaphore.wait()
        return box.value
    }()

    private static func computeSelfLeafCertificateSHA1Hex() -> String? {
        var selfCode: SecCode?
        guard SecCodeCopySelf(SecCSFlags(), &selfCode) == errSecSuccess, let selfCode else {
            return nil
        }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(selfCode, SecCSFlags(), &staticCode) == errSecSuccess, let staticCode else {
            return nil
        }
        var infoRef: CFDictionary?
        let status = SecCodeCopySigningInformation(
            staticCode,
            SecCSFlags(rawValue: kSecCSSigningInformation),
            &infoRef
        )
        guard status == errSecSuccess,
              let info = infoRef as? [String: Any],
              let certificates = info[kSecCodeInfoCertificates as String] as? [SecCertificate],
              let leaf = certificates.first
        else {
            return nil
        }
        let data = SecCertificateCopyData(leaf) as Data
        let digest = Insecure.SHA1.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public static func selfLeafCertificateSHA1Hex() -> String? {
        cachedSelfLeafCertificateSHA1Hex
    }

    public static func clientRequirementForSelf() -> String? {
        guard let leaf = selfLeafCertificateSHA1Hex() else { return nil }
        return codeSigningRequirement(bundleIdentifier: mainAppBundleIdentifier, leafCertificateSHA1Hex: leaf)
    }

    public static func helperRequirementForSelf() -> String? {
        guard let leaf = selfLeafCertificateSHA1Hex() else { return nil }
        return codeSigningRequirement(bundleIdentifier: helperBundleIdentifier, leafCertificateSHA1Hex: leaf)
    }

    public static func encode<T: Encodable>(_ value: T) -> Data? {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return try? encoder.encode(value)
    }

    public static func decode<T: Decodable>(_ type: T.Type, from data: Data?) -> T? {
        guard let data else { return nil }
        return try? PropertyListDecoder().decode(type, from: data)
    }
}
