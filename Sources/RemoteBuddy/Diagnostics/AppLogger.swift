import Darwin
import Foundation
import os
import OSLog

final class AppLogger: @unchecked Sendable {
    struct Metadata: Equatable {
        let processID: Int32
        let version: String
        let build: String

        static func current(
            bundle: Bundle = .main,
            processInfo: ProcessInfo = .processInfo
        ) -> Metadata {
            Metadata(
                processID: processInfo.processIdentifier,
                version: bundle.object(
                    forInfoDictionaryKey: "CFBundleShortVersionString"
                ) as? String ?? "unknown",
                build: bundle.object(
                    forInfoDictionaryKey: "CFBundleVersion"
                ) as? String ?? "unknown"
            )
        }
    }

    typealias RetirementHandler = (URL) throws -> Void

    static let diagnosticLoggingEnabledKey = "diagnosticLoggingEnabled"
    static let shared = AppLogger()

    let logURL: URL
    var isEnabled: Bool { enabledLock.withLock { $0 } }

    var logDirectoryURL: URL {
        logURL.deletingLastPathComponent()
    }

    private static let systemLogger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "RemoteBuddy",
        category: "AppLogger"
    )
    private static let defaultMaximumFileSize: UInt64 = 10 * 1_024 * 1_024
    private static let fileHeader = Data("Remote Buddy runtime log (UTF-8)\n".utf8)
    private static let diagnosticLogLineLimit = 300
    private static let initialReopenBackoff: TimeInterval = 1
    private static let maximumReopenBackoff: TimeInterval = 60

    private let queue = DispatchQueue(label: "RemoteBuddy.logger")
    private let enabledLock: OSAllocatedUnfairLock<Bool>
    private let formatter: ISO8601DateFormatter
    private let metadata: Metadata
    private let maximumFileSize: UInt64
    private let archiveCount: Int
    private let fileManager: FileManager
    private let retirementHandler: RetirementHandler?
    private let now: () -> Date
    private let reportFailure: (String) -> Void
    private var sessionDescriptor: Int32 = -1
    private var sessionSize: UInt64 = 0
    private var oversizedRecordWasReported = false
    private var fileLoggingStopped = false
    private var reopenPending = false
    private var nextReopenAttemptAt: Date?
    private var reopenBackoffSeconds: TimeInterval = AppLogger.initialReopenBackoff
    private var nextSequence: UInt64 = 0
    private var recentRecords: [String] = []
    private var nextRecentRecordIndex = 0

    static func defaultLogDirectory(libraries: [URL], home: URL) -> URL {
        let library = libraries.first ?? home.appendingPathComponent("Library", isDirectory: true)
        return library.appendingPathComponent("Logs", isDirectory: true)
            .appendingPathComponent("RemoteBuddy", isDirectory: true)
    }

    private convenience init() {
        let fileManager = FileManager.default
        let base = Self.defaultLogDirectory(
            libraries: fileManager.urls(for: .libraryDirectory, in: .userDomainMask),
            home: fileManager.homeDirectoryForCurrentUser
        )
        let sessionName = UUID().uuidString.replacingOccurrences(of: "-", with: "")
            .prefix(8)
        let day = Self.dayIdentifier(Date())
        let loggingEnabled = Self.shouldEnableSharedLogging()
        self.init(
            logURL: base.appendingPathComponent(
                "remotebuddy.app-\(day)-session-\(sessionName).log"
            ),
            metadata: .current(),
            fileManager: fileManager,
            isEnabled: loggingEnabled
        )
    }

    init(
        logURL: URL,
        metadata: Metadata = .current(),
        maximumFileSize: UInt64 = AppLogger.defaultMaximumFileSize,
        archiveCount: Int = 5,
        fileManager: FileManager = .default,
        retirementHandler: RetirementHandler? = nil,
        now: @escaping () -> Date = Date.init,
        reportFailure: ((String) -> Void)? = nil,
        isEnabled: Bool = true
    ) {
        self.logURL = logURL
        self.enabledLock = OSAllocatedUnfairLock(initialState: isEnabled)
        self.metadata = Metadata(
            processID: metadata.processID,
            version: Self.stableToken(metadata.version),
            build: Self.stableToken(metadata.build)
        )
        self.archiveCount = max(0, archiveCount)
        self.maximumFileSize = max(UInt64(Self.fileHeader.count), maximumFileSize)
        self.fileManager = fileManager
        self.retirementHandler = retirementHandler
        self.now = now
        self.reportFailure = reportFailure ?? { message in
            Self.systemLogger.error("\(message, privacy: .public)")
        }

        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        self.formatter = formatter

        guard isEnabled else { return }
        openSessionIfNeeded()
    }

    /// Enables or disables local file logging at runtime without requiring a restart.
    func setEnabled(_ enabled: Bool) {
        dispatchPrecondition(condition: .notOnQueue(queue))
        queue.sync {
            let currentlyEnabled = enabledLock.withLock { $0 }
            guard enabled != currentlyEnabled else { return }
            if enabled {
                openSessionIfNeeded()
                enabledLock.withLock { $0 = true }
                appendRecord(message: "LOGS enabled_by_user", date: now())
            } else {
                if sessionDescriptor >= 0, !fileLoggingStopped {
                    appendRecord(message: "LOGS disabled_by_user", date: now())
                }
                enabledLock.withLock { $0 = false }
                closeSessionDescriptor()
            }
        }
    }

    private func openSessionIfNeeded() {
        guard sessionDescriptor < 0 else { return }
        fileLoggingStopped = false
        oversizedRecordWasReported = false
        do {
            try fileManager.createDirectory(
                at: logDirectoryURL,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            try fileManager.setAttributes(
                [.posixPermissions: 0o700],
                ofItemAtPath: logDirectoryURL.path
            )

            try withExclusiveLogLock {
                // Session names are unique. Never follow symlinks; when re-enabled in-process,
                // only append to an existing regular file owned by the current user.
                let openMode = mode_t(S_IRUSR | S_IWUSR)
                var descriptor = Darwin.open(
                    logURL.path,
                    O_CREAT | O_EXCL | O_RDWR | O_APPEND | O_CLOEXEC | O_NOFOLLOW,
                    openMode
                )
                var openedExistingFile = false
                if descriptor < 0, errno == EEXIST {
                    descriptor = Darwin.open(
                        logURL.path,
                        O_RDWR | O_APPEND | O_CLOEXEC | O_NOFOLLOW,
                        openMode
                    )
                    openedExistingFile = descriptor >= 0
                }
                guard descriptor >= 0 else { throw POSIXError(.EIO) }
                var status = stat()
                guard fstat(descriptor, &status) == 0,
                      (status.st_mode & S_IFMT) == S_IFREG,
                      status.st_uid == getuid(),
                      flock(descriptor, LOCK_SH | LOCK_NB) == 0
                else {
                    _ = Darwin.close(descriptor)
                    throw POSIXError(.EIO)
                }
                sessionDescriptor = descriptor
                if openedExistingFile {
                    sessionSize = UInt64(max(0, status.st_size))
                    if sessionSize == 0 {
                        try appendAtomically(Self.fileHeader)
                    }
                } else {
                    sessionSize = 0
                    try appendAtomically(Self.fileHeader)
                }
                do { try retireOldSessions(archiveCount: max(0, archiveCount), handler: retirementHandler) }
                catch { diagnose("session_retirement_failed", error: error) }
            }
        } catch {
            fileLoggingStopped = true
            diagnose("session_file_create_failed", error: error)
        }
    }

    private func closeSessionDescriptor() {
        if sessionDescriptor >= 0 {
            _ = Darwin.close(sessionDescriptor)
            sessionDescriptor = -1
        }
        sessionSize = 0
        oversizedRecordWasReported = false
        fileLoggingStopped = false
        reopenPending = false
        nextReopenAttemptAt = nil
        reopenBackoffSeconds = Self.initialReopenBackoff
    }

    deinit {
        if sessionDescriptor >= 0 { _ = Darwin.close(sessionDescriptor) }
    }

    private func retireOldSessions(archiveCount: Int, handler: RetirementHandler?) throws {
        let candidates = try fileManager.contentsOfDirectory(
            at: logDirectoryURL, includingPropertiesForKeys: [.contentModificationDateKey]
        ).filter { url in
            url.lastPathComponent != logURL.lastPathComponent && url.pathExtension == "log" &&
                url.lastPathComponent.hasPrefix("remotebuddy.app-")
        }.sorted {
            let left = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            let right = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            return left == right ? $0.lastPathComponent > $1.lastPathComponent : left > right
        }
        for url in candidates.dropFirst(archiveCount) {
            let descriptor = Darwin.open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW)
            guard descriptor >= 0 else { continue }
            defer { _ = Darwin.close(descriptor) }
            var status = stat()
            guard fstat(descriptor, &status) == 0,
                  status.st_mode & S_IFMT == S_IFREG else { continue }
            var locked = false
            for _ in 0..<5 {
                if flock(descriptor, LOCK_EX | LOCK_NB) == 0 {
                    locked = true
                    break
                }
                usleep(2000)
            }
            guard locked else { continue }
            // Only files belonging to this logger are eligible; symlinks and active
            // sessions are skipped. A custom retirement handler can move an archive.
            if let handler { try handler(url) }
            else { try fileManager.removeItem(at: url) }
        }
    }

    func write(_ message: String) {
        guard isEnabled else { return }
        queue.async { [weak self] in
            guard let self, self.isEnabled else { return }
            self.appendRecord(message: message, date: self.now())
        }
    }

    /// Writes a diagnostic snapshot as ordered text records.
    func writeDiagnosticSummary(_ summary: String, event: String) {
        guard isEnabled else { return }
        let normalizedEvent = Self.singleLine(event)
        let lines = summary
            .split(omittingEmptySubsequences: false) { character in
                character == "\n" || character == "\r"
            }
            .map { Self.singleLine(String($0)) }
        queue.async { [weak self] in
            guard let self, self.isEnabled else { return }
            let eventDate = self.now()
            self.appendRecord(message: "\(normalizedEvent) BEGIN", date: eventDate)
            for line in lines {
                self.appendRecord(
                    message: "\(normalizedEvent) FIELD \(line)",
                    date: eventDate
                )
            }
            self.appendRecord(message: "\(normalizedEvent) END", date: eventDate)
        }
    }

    func flush() {
        dispatchPrecondition(condition: .notOnQueue(queue))
        queue.sync {}
    }

    func appendingRecentLog(to summary: String) -> String {
        dispatchPrecondition(condition: .notOnQueue(queue))
        return queue.sync { assembleRecentLog(summary) }
    }

    func assembleDiagnostics(_ summary: String, completion: @escaping @MainActor @Sendable (String) -> Void) {
        queue.async { [self] in
            let result = assembleRecentLog(summary)
            DispatchQueue.main.async { completion(result) }
        }
    }

    private func assembleRecentLog(_ summary: String) -> String {
        dispatchPrecondition(condition: .onQueue(queue))
        guard isEnabled else { return summary }
        let current = Array(recentRecords[nextRecentRecordIndex...] + recentRecords[..<nextRecentRecordIndex])
        let previous = previousSessionRecords(limit: Self.diagnosticLogLineLimit - current.count)
        let records = (previous + current).sorted { $0.prefix(24) < $1.prefix(24) }
        guard !records.isEmpty else { return summary }
        return summary + "\n\n### 最近运行日志 / Recent Runtime Log\n\n~~~text\n" +
            records.joined() + "~~~"
    }

    private func previousSessionRecords(limit: Int) -> [String] {
        guard limit > 0 else { return [] }
        let currentStem = logURL.deletingPathExtension().lastPathComponent
        let keys: Set<URLResourceKey> = [.contentModificationDateKey]
        let files = (try? fileManager.contentsOfDirectory(at: logDirectoryURL,
            includingPropertiesForKeys: Array(keys))) ?? []
        let previous = files.compactMap { url -> (URL, Date)? in
            let name = url.lastPathComponent
            guard url.pathExtension == "log", name.hasPrefix("remotebuddy.app-"),
                  url != logURL, !name.hasPrefix(currentStem + ".part-"),
                  let date = (try? url.resourceValues(forKeys: keys))?.contentModificationDate
            else { return nil }
            return (url, date)
        }.sorted {
            $0.1 == $1.1 ? $0.0.lastPathComponent > $1.0.lastPathComponent : $0.1 > $1.1
        }

        var records: [String] = []
        for (url, _) in previous {
            let descriptor = Darwin.open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
            guard descriptor >= 0 else { continue }
            let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
            var status = stat()
            guard fstat(descriptor, &status) == 0, status.st_mode & S_IFMT == S_IFREG,
                  status.st_uid == getuid(), status.st_size > 0,
                  status.st_size <= Int64(Self.defaultMaximumFileSize),
                  let data = try? handle.read(upToCount: Int(status.st_size)), data.starts(with: Self.fileHeader)
            else { continue }
            let lines = String(decoding: data.dropFirst(Self.fileHeader.count), as: UTF8.self)
                .split(separator: "\n", omittingEmptySubsequences: false).dropLast()
            records.insert(contentsOf: lines.suffix(limit - records.count).map { String($0) + "\n" }, at: 0)
            if records.count == limit { break }
        }
        return records
    }

    /// Test-only style entry point that writes UTF-8 text.
    func writeSynchronously(_ message: String, at date: Date) {
        guard isEnabled else { return }
        dispatchPrecondition(condition: .notOnQueue(queue))
        queue.sync {
            guard isEnabled else { return }
            appendRecord(message: message, date: date)
        }
    }

    static func isTestProcess(
        arguments: [String] = ProcessInfo.processInfo.arguments,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Bool {
        let isXCTestProcess = arguments.contains { argument in
            argument.contains(".xctest")
        }
        let hasTestEnvironment = environment["XCTestConfigurationFilePath"] != nil ||
            environment["XCTestBundlePath"] != nil ||
            environment["XCTestSessionIdentifier"] != nil
        return isXCTestProcess || hasTestEnvironment
    }

    static func shouldEnableSharedLogging(
        arguments: [String] = ProcessInfo.processInfo.arguments,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        defaults: UserDefaults = .standard
    ) -> Bool {
        guard !isTestProcess(arguments: arguments, environment: environment) else {
            return false
        }
        if defaults.object(forKey: diagnosticLoggingEnabledKey) == nil {
            return true
        }
        return defaults.bool(forKey: diagnosticLoggingEnabledKey)
    }

    private static let utcTimestampFormatter = OSAllocatedUnfairLock<ISO8601DateFormatter>(initialState: {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter
    }())

    static func utcTimestamp(_ date: Date) -> String {
        utcTimestampFormatter.withLock { $0.string(from: date) }
    }

    static func deviceName(_ rawName: String?) -> String {
        guard let name = rawName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
            return "unknown"
        }
        return name
    }

    static func errorFields(_ error: Error) -> String {
        let cocoaError = error as NSError
        var fields = [errorFields(domain: cocoaError.domain, code: cocoaError.code)]
        if let underlying = cocoaError.userInfo[NSUnderlyingErrorKey] as? NSError {
            fields.append(errorFields(domain: underlying.domain, code: underlying.code, fieldPrefix: "underlying"))
        }
        if let path = cocoaError.userInfo[NSFilePathErrorKey] as? String {
            fields.append("path=\(redactedPath(path))")
        }
        return fields.joined(separator: " ")
    }

    static func redactedPath(
        _ path: String,
        homeDirectoryPath: String = FileManager.default.homeDirectoryForCurrentUser.path
    ) -> String {
        var home = homeDirectoryPath
        while home.count > 1, home.hasSuffix("/") {
            home.removeLast()
        }
        guard !home.isEmpty, home != "/" else { return path }
        if path == home {
            return "~"
        }
        if path.hasPrefix(home + "/") {
            return "~" + String(path.dropFirst(home.count))
        }
        return path
    }

    static func errorFields(
        domain: String,
        code: Int,
        fieldPrefix: String = "error"
    ) -> String {
        let prefix = stableToken(fieldPrefix)
        return "\(prefix)_domain=\(stableToken(domain)) \(prefix)_code=\(code)"
    }

    static func optionalErrorFields(_ error: Error?) -> String {
        guard let error else { return "error_domain=none error_code=0" }
        return errorFields(error)
    }

    static func stableToken(_ value: String) -> String {
        let token = String(value.unicodeScalars.map { scalar -> Character in
            switch scalar.value {
            case 48 ... 57, 65 ... 90, 97 ... 122, 45, 46, 95:
                return Character(String(scalar))
            default:
                return "_"
            }
        })
        return token.isEmpty ? "unknown" : token
    }

    private func appendRecord(message: String, date: Date) {
        guard !fileLoggingStopped else { return }
        if reopenPending {
            if let nextAttempt = nextReopenAttemptAt, date < nextAttempt {
                return
            }
            guard attemptReopenAfterRotationFailure(at: date) else { return }
        }
        do {
            let sequence = nextSequence
            let line = "\(formatter.string(from: date)) pid=\(metadata.processID) " +
                "ver=\(metadata.version) build=\(metadata.build) seq=\(sequence) " +
                "\(Self.singleLine(message))\n"
            let record = Data(line.utf8)
            guard UInt64(record.count) + UInt64(Self.fileHeader.count) <= maximumFileSize else {
                if !oversizedRecordWasReported { reportFailure("log_record_too_large") }
                oversizedRecordWasReported = true
                return
            }
            oversizedRecordWasReported = false
            if sessionSize + UInt64(record.count) > maximumFileSize {
                try withExclusiveLogLock { try rotateCurrentSession(at: date) }
            }
            try appendAtomically(record)
            if recentRecords.count < Self.diagnosticLogLineLimit {
                recentRecords.append(line)
            } else {
                recentRecords[nextRecentRecordIndex] = line
                nextRecentRecordIndex = (nextRecentRecordIndex + 1) % Self.diagnosticLogLineLimit
            }
            nextSequence += 1
        } catch {
            diagnose("log_write_failed", error: error)
        }
    }

    private func scheduleReopenBackoff(from date: Date) {
        reopenPending = true
        nextReopenAttemptAt = date.addingTimeInterval(reopenBackoffSeconds)
        reopenBackoffSeconds = min(Self.maximumReopenBackoff, reopenBackoffSeconds * 2)
    }

    private func resetReopenBackoff() {
        reopenPending = false
        nextReopenAttemptAt = nil
        reopenBackoffSeconds = Self.initialReopenBackoff
    }

    private func attemptReopenAfterRotationFailure(at date: Date) -> Bool {
        do {
            try withExclusiveLogLock {
                let openMode = mode_t(S_IRUSR | S_IWUSR)
                var descriptor = Darwin.open(
                    logURL.path,
                    O_CREAT | O_EXCL | O_RDWR | O_APPEND | O_CLOEXEC | O_NOFOLLOW,
                    openMode
                )
                var openedExistingFile = false
                if descriptor < 0, errno == EEXIST {
                    descriptor = Darwin.open(
                        logURL.path,
                        O_RDWR | O_APPEND | O_CLOEXEC | O_NOFOLLOW,
                        openMode
                    )
                    openedExistingFile = descriptor >= 0
                }
                guard descriptor >= 0 else { throw POSIXError(.EIO) }
                var status = stat()
                guard fstat(descriptor, &status) == 0,
                      (status.st_mode & S_IFMT) == S_IFREG,
                      status.st_uid == getuid(),
                      flock(descriptor, LOCK_SH | LOCK_NB) == 0
                else {
                    _ = Darwin.close(descriptor)
                    throw POSIXError(.EIO)
                }
                sessionDescriptor = descriptor
                if openedExistingFile {
                    sessionSize = UInt64(max(0, status.st_size))
                    if sessionSize == 0 {
                        try appendAtomically(Self.fileHeader)
                    }
                } else {
                    sessionSize = 0
                    try appendAtomically(Self.fileHeader)
                }
            }
            resetReopenBackoff()
            return true
        } catch {
            if sessionDescriptor >= 0 {
                _ = Darwin.close(sessionDescriptor)
                sessionDescriptor = -1
            }
            scheduleReopenBackoff(from: date)
            diagnose("session_reopen_failed", error: error)
            return false
        }
    }

    private func rotateCurrentSession(at date: Date) throws {
        var current = stat(), owned = stat()
        guard sessionDescriptor >= 0,
              fstat(sessionDescriptor, &owned) == 0,
              lstat(logURL.path, &current) == 0,
              current.st_mode & S_IFMT == S_IFREG,
              current.st_dev == owned.st_dev, current.st_ino == owned.st_ino else {
            throw POSIXError(.EIO)
        }
        let archive = logURL.deletingPathExtension()
            .appendingPathExtension("part-" + UUID().uuidString + ".log")
        try fileManager.moveItem(at: logURL, to: archive)
        _ = Darwin.close(sessionDescriptor)
        sessionDescriptor = -1
        let descriptor = Darwin.open(logURL.path,
            O_CREAT | O_EXCL | O_RDWR | O_APPEND | O_CLOEXEC | O_NOFOLLOW,
            mode_t(S_IRUSR | S_IWUSR))
        guard descriptor >= 0 else {
            scheduleReopenBackoff(from: date)
            throw POSIXError(.EIO)
        }
        guard flock(descriptor, LOCK_SH | LOCK_NB) == 0 else {
            _ = Darwin.close(descriptor)
            _ = Darwin.unlink(logURL.path)
            scheduleReopenBackoff(from: date)
            throw POSIXError(.EIO)
        }
        sessionDescriptor = descriptor
        sessionSize = 0
        resetReopenBackoff()
        do {
            try appendAtomically(Self.fileHeader)
        } catch {
            _ = Darwin.close(sessionDescriptor)
            sessionDescriptor = -1
            _ = Darwin.unlink(logURL.path)
            scheduleReopenBackoff(from: date)
            throw error
        }
        do {
            try retireOldSessions(archiveCount: archiveCount, handler: retirementHandler)
        } catch {
            diagnose("session_retirement_failed", error: error)
        }
    }

    private func appendAtomically(_ data: Data) throws {
        let descriptor = sessionDescriptor
        guard descriptor >= 0 else { throw POSIXError(.EBADF) }

        try data.withUnsafeBytes { buffer in
            guard let baseAddress = buffer.baseAddress else { return }
            var offset = 0
            while offset < buffer.count {
                let written = Darwin.write(
                    descriptor,
                    baseAddress.advanced(by: offset),
                    buffer.count - offset
                )
                if written > 0 {
                    offset += written
                    sessionSize += UInt64(written)
                    continue
                }
                let errorCode = written == 0 ? EIO : errno
                if errorCode == EINTR { continue }
                throw POSIXError(POSIXErrorCode(rawValue: errorCode) ?? .EIO)
            }
        }
    }

    private func withExclusiveLogLock<T>(_ operation: () throws -> T) throws -> T {
        let lockURL = logURL.deletingLastPathComponent()
            .appendingPathComponent(".remotebuddy-diagnostic-log.lock")
        let descriptor = Darwin.open(
            lockURL.path,
            O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW,
            mode_t(S_IRUSR | S_IWUSR)
        )
        guard descriptor >= 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        defer { _ = Darwin.close(descriptor) }

        while flock(descriptor, LOCK_EX) != 0 {
            let errorCode = errno
            if errorCode == EINTR { continue }
            throw POSIXError(POSIXErrorCode(rawValue: errorCode) ?? .EIO)
        }
        defer { _ = flock(descriptor, LOCK_UN) }
        return try operation()
    }

    private func diagnose(_ operation: String, error: Error? = nil) {
        if let error {
            reportFailure("\(operation) \(Self.errorFields(error))")
        } else {
            reportFailure(operation)
        }
    }

    private static func singleLine(_ message: String) -> String {
        let collapsed = String(message.unicodeScalars.map { scalar in
            if CharacterSet.controlCharacters.contains(scalar) ||
                CharacterSet.newlines.contains(scalar)
            {
                return " "
            }
            return Character(String(scalar))
        })
        return collapsed
    }

    private static func dayIdentifier(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}
