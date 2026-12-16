// SPDX-License-Identifier: GPL-3.0-only
import Darwin
import Foundation
import os

/// Opt-in BTLEServer unified log reader used exclusively during the New Remote Probe wizard
/// when a user explicitly enables Bluetooth log capture for remotes whose short HID reports
/// are dropped by macOS before reaching IOHID.
///
/// Unlike the G9N9N production recovery reader, this probe reader does not restrict report
/// shapes to G9N9N layouts so unknown remotes' 1–16 byte reports can be observed and logged.
final class NewRemoteProbeBTLEServerReader: @unchecked Sendable {
    enum AttributionResult: Equatable, Sendable {
        case attributed(peripheral: UUID, dispatchDeltaMilliseconds: Int)
        case unattributed(reason: String, candidatePeripherals: [UUID], dispatchDeltaMilliseconds: Int?)
    }

    enum Event: Sendable, Equatable {
        case report(
            reportID: UInt32,
            data: Data,
            attributedToTarget: Bool,
            peripheralUUID: UUID?,
            dispatchDeltaMilliseconds: Int?,
            attributionReason: String
        )
        case redacted(
            reportID: UInt32,
            attributedToTarget: Bool,
            peripheralUUID: UUID?,
            dispatchDeltaMilliseconds: Int?,
            attributionReason: String
        )
        case terminated(reason: String)
    }

    private let targetPeripheral: UUID?
    private let onEvent: @Sendable (Event) -> Void
    private let executableURL: URL
    private let arguments: [String]
    private let callbackQueue: DispatchQueue
    private let queue = DispatchQueue(label: "RemoteBuddy.NewRemoteProbeBTLEServerReader")
    private struct ResourceState {
        var running = false
        var launchID: UUID?
        var process: Process?
        var output: FileHandle?
        var readSource: DispatchSourceRead?
    }

    private let resourceLock = OSAllocatedUnfairLock(initialState: ResourceState())
    private var lineBuffer = BTLEServerReportLog.LineBuffer()
    private var pendingIndications: [(peripheral: UUID, timestamp: TimeInterval)] = []

    init(
        targetPeripheral: UUID?,
        executableURL: URL = URL(fileURLWithPath: "/usr/bin/log"),
        arguments: [String] = [
            "stream", "--style", "ndjson", "--level", "debug",
            "--predicate", BTLEServerReportLog.predicate,
        ],
        callbackQueue: DispatchQueue = .main,
        onEvent: @escaping @Sendable (Event) -> Void
    ) {
        self.targetPeripheral = targetPeripheral
        self.executableURL = executableURL
        self.arguments = arguments
        self.callbackQueue = callbackQueue
        self.onEvent = onEvent
    }

    deinit {
        let (readSource, process) = resourceLock.withLock { state -> (DispatchSourceRead?, Process?) in
            state.running = false
            state.launchID = nil
            let readSource = state.readSource
            let process = state.process
            state.readSource = nil
            state.output = nil
            state.process = nil
            return (readSource, process)
        }
        Self.tearDownResources(readSource: readSource, process: process, queue: queue)
    }

    var activeProcessIdentifierForTesting: Int32? {
        queue.sync {
            resourceLock.withLock { $0.process?.processIdentifier }
        }
    }

    var isRunningForTesting: Bool {
        resourceLock.withLock { $0.running }
    }

    func start() {
        let shouldStart = resourceLock.withLock { state -> Bool in
            guard !state.running else { return false }
            state.running = true
            return true
        }
        guard shouldStart else { return }

        queue.async { [weak self] in
            self?.launch()
        }
    }

    func stop() {
        resourceLock.withLock { $0.running = false }
        queue.async { [weak self] in
            guard let self else { return }
            self.releaseResources()
            self.lineBuffer.reset()
            self.pendingIndications.removeAll()
        }
    }

    private func launch() {
        guard resourceLock.withLock({ $0.running && $0.process == nil }) else { return }
        let launchID = UUID()
        let process = Process()
        process.executableURL = executableURL
        process.arguments = arguments
        let pipe = Pipe()
        let output = pipe.fileHandleForReading
        // Prevent unrelated concurrent child processes from inheriting pipe FDs and stalling EOF.
        _ = fcntl(output.fileDescriptor, F_SETFD, FD_CLOEXEC)
        _ = fcntl(pipe.fileHandleForWriting.fileDescriptor, F_SETFD, FD_CLOEXEC)
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { [weak self] exitedProcess in
            let status = exitedProcess.terminationStatus
            guard let self else { return }
            self.queue.async {
                self.handleProcessExit(launchID: launchID, terminationStatus: status)
            }
        }
        lineBuffer.reset()
        pendingIndications.removeAll()

        do {
            try process.run()
            try? pipe.fileHandleForWriting.close()
            let fd = output.fileDescriptor
            let flags = fcntl(fd, F_GETFL)
            if flags >= 0 {
                _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
            }
            let readSource = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
            readSource.setEventHandler { [weak self] in
                self?.drainOutput(from: fd)
            }
            readSource.setCancelHandler {
                try? output.close()
            }
            let installed = resourceLock.withLock { state -> Bool in
                guard state.running, state.process == nil else { return false }
                state.launchID = launchID
                state.process = process
                state.output = output
                state.readSource = readSource
                return true
            }
            if installed {
                readSource.resume()
            } else {
                readSource.cancel()
                readSource.resume()
                Self.tearDownResources(readSource: nil, process: process, queue: queue)
            }
        } catch {
            process.terminationHandler = nil
            try? pipe.fileHandleForWriting.close()
            try? output.close()
            let wasRunning = resourceLock.withLock { state -> Bool in
                let previous = state.running
                state.running = false
                state.launchID = nil
                return previous
            }
            if wasRunning {
                callbackQueue.async { [onEvent] in
                    onEvent(.terminated(reason: "launch_failed"))
                }
            }
        }
    }

    private func drainOutput(from fd: Int32) {
        guard resourceLock.withLock({ $0.running }) else { return }
        var chunk = Data(count: 16 * 1_024)
        let bytesRead = chunk.withUnsafeMutableBytes { rawBuffer -> Int in
            guard let base = rawBuffer.baseAddress else { return -1 }
            return Darwin.read(fd, base, rawBuffer.count)
        }
        if bytesRead > 0 {
            chunk.count = bytesRead
            appendOutputChunk(chunk)
        } else if bytesRead == 0 || (errno != EAGAIN && errno != EWOULDBLOCK && errno != EINTR) {
            let reason = bytesRead == 0 ? "eof" : "read_error_\(errno)"
            let wasRunning = resourceLock.withLock { state -> Bool in
                let previous = state.running
                state.running = false
                state.launchID = nil
                return previous
            }
            releaseResources()
            lineBuffer.reset()
            pendingIndications.removeAll()
            if wasRunning {
                callbackQueue.async { [onEvent] in
                    onEvent(.terminated(reason: reason))
                }
            }
        }
    }

    private func handleProcessExit(launchID: UUID, terminationStatus: Int32) {
        guard let output = resourceLock.withLock({ state -> FileHandle? in
            guard state.running, state.launchID == launchID else { return nil }
            return state.output
        }) else { return }

        let fd = output.fileDescriptor
        while resourceLock.withLock({ $0.running && $0.launchID == launchID }) {
            var chunk = Data(count: 16 * 1_024)
            let bytesRead = chunk.withUnsafeMutableBytes { rawBuffer -> Int in
                guard let base = rawBuffer.baseAddress else { return -1 }
                return Darwin.read(fd, base, rawBuffer.count)
            }
            guard bytesRead > 0 else { break }
            chunk.count = bytesRead
            appendOutputChunk(chunk)
        }

        let wasRunning = resourceLock.withLock { state -> Bool in
            guard state.running, state.launchID == launchID else { return false }
            state.running = false
            state.launchID = nil
            return true
        }
        guard wasRunning else { return }
        releaseResources()
        lineBuffer.reset()
        pendingIndications.removeAll()
        callbackQueue.async { [onEvent] in
            onEvent(.terminated(reason: "exit_\(terminationStatus)"))
        }
    }

    private func appendOutputChunk(_ chunk: Data) {
        lineBuffer.append(
            chunk,
            shouldContinue: { self.resourceLock.withLock { $0.running } },
            onTruncated: {},
            onLine: { [weak self] lineData in
                self?.processLine(lineData)
            }
        )
    }

    private func processLine(_ lineData: Data) {
        guard let line = String(data: lineData, encoding: .utf8),
              let parsed = BTLEServerReportLog.parse(ndjsonLine: line)
        else { return }

        switch parsed {
        case let .indication(peripheral, timestamp):
            pendingIndications.removeAll { timestamp - $0.timestamp > BTLEServerReportLog.attributionWindow }
            pendingIndications.append((peripheral, timestamp))

        case let .redactedReport(reportID, timestamp):
            pendingIndications.removeAll { timestamp - $0.timestamp > BTLEServerReportLog.attributionWindow }
            let attribution = Self.consumeAttributionResult(
                at: timestamp,
                targetPeripheral: targetPeripheral,
                pendingIndications: &pendingIndications,
                allowUnattributedWhenRedacted: true
            )
            switch attribution {
            case let .attributed(peripheral, deltaMs):
                callbackQueue.async { [onEvent] in
                    onEvent(.redacted(
                        reportID: reportID,
                        attributedToTarget: true,
                        peripheralUUID: peripheral,
                        dispatchDeltaMilliseconds: deltaMs,
                        attributionReason: "matched_indication"
                    ))
                }
            case let .unattributed(reason, candidates, deltaMs):
                guard reason != "different_peripheral" else { return }
                let candidate = candidates.count == 1 ? candidates[0] : nil
                callbackQueue.async { [onEvent] in
                    onEvent(.redacted(
                        reportID: reportID,
                        attributedToTarget: false,
                        peripheralUUID: candidate,
                        dispatchDeltaMilliseconds: deltaMs,
                        attributionReason: reason
                    ))
                }
            }

        case let .report(report, timestamp):
            pendingIndications.removeAll { timestamp - $0.timestamp > BTLEServerReportLog.attributionWindow }
            let attribution = Self.consumeAttributionResult(
                at: timestamp,
                targetPeripheral: targetPeripheral,
                pendingIndications: &pendingIndications,
                allowUnattributedWhenRedacted: false
            )
            switch attribution {
            case let .attributed(peripheral, deltaMs):
                callbackQueue.async { [onEvent] in
                    onEvent(.report(
                        reportID: report.reportID,
                        data: report.data,
                        attributedToTarget: true,
                        peripheralUUID: peripheral,
                        dispatchDeltaMilliseconds: deltaMs,
                        attributionReason: "matched_indication"
                    ))
                }
            case let .unattributed(reason, candidates, deltaMs):
                guard reason != "different_peripheral" else { return }
                let candidate = candidates.count == 1 ? candidates[0] : nil
                let fullReason: String
                if candidates.count > 1 {
                    let joined = candidates.map(\.uuidString).joined(separator: ",")
                    fullReason = "\(reason):\(joined)"
                } else {
                    fullReason = reason
                }
                callbackQueue.async { [onEvent] in
                    onEvent(.report(
                        reportID: report.reportID,
                        data: report.data,
                        attributedToTarget: false,
                        peripheralUUID: candidate,
                        dispatchDeltaMilliseconds: deltaMs,
                        attributionReason: fullReason
                    ))
                }
            }
        }
    }

    static func consumeAttributionResult(
        at timestamp: TimeInterval,
        targetPeripheral: UUID?,
        pendingIndications: inout [(peripheral: UUID, timestamp: TimeInterval)],
        allowUnattributedWhenRedacted: Bool
    ) -> AttributionResult {
        let validIndices = pendingIndications.indices.filter { index in
            let delta = timestamp - pendingIndications[index].timestamp
            return delta >= -0.005 && delta <= BTLEServerReportLog.attributionWindow
        }
        if !validIndices.isEmpty {
            let distinct = Set(validIndices.map { pendingIndications[$0].peripheral })
            guard distinct.count == 1, let only = distinct.first else {
                let sortedCandidates = Array(distinct).sorted { $0.uuidString < $1.uuidString }
                return .unattributed(
                    reason: "ambiguous_multiple_peripherals",
                    candidatePeripherals: sortedCandidates,
                    dispatchDeltaMilliseconds: nil
                )
            }
            let matchedIndication = pendingIndications.remove(at: validIndices[0])
            let deltaMs = Int(((timestamp - matchedIndication.timestamp) * 1_000).rounded())
            guard let targetPeripheral else {
                return .unattributed(
                    reason: "no_target_peripheral",
                    candidatePeripherals: [only],
                    dispatchDeltaMilliseconds: deltaMs
                )
            }
            if only != targetPeripheral {
                return .unattributed(
                    reason: "different_peripheral",
                    candidatePeripherals: [only],
                    dispatchDeltaMilliseconds: deltaMs
                )
            }
            return .attributed(peripheral: only, dispatchDeltaMilliseconds: deltaMs)
        }
        if allowUnattributedWhenRedacted {
            return .unattributed(
                reason: "redacted_without_indication",
                candidatePeripherals: [],
                dispatchDeltaMilliseconds: nil
            )
        }
        return .unattributed(
            reason: "missing_dispatch_indication",
            candidatePeripherals: [],
            dispatchDeltaMilliseconds: nil
        )
    }

    static func consumeAttribution(
        at timestamp: TimeInterval,
        targetPeripheral: UUID?,
        pendingIndications: inout [(peripheral: UUID, timestamp: TimeInterval)],
        allowUnattributedWhenRedacted: Bool
    ) -> Bool {
        switch consumeAttributionResult(
            at: timestamp,
            targetPeripheral: targetPeripheral,
            pendingIndications: &pendingIndications,
            allowUnattributedWhenRedacted: allowUnattributedWhenRedacted
        ) {
        case .attributed:
            return true
        case let .unattributed(reason, _, _):
            return allowUnattributedWhenRedacted && reason == "redacted_without_indication"
        }
    }

    static func isAttributedToTarget(
        at timestamp: TimeInterval,
        targetPeripheral: UUID?,
        pendingIndications: [(peripheral: UUID, timestamp: TimeInterval)],
        allowUnattributedWhenRedacted: Bool
    ) -> Bool {
        var copy = pendingIndications
        return consumeAttribution(
            at: timestamp,
            targetPeripheral: targetPeripheral,
            pendingIndications: &copy,
            allowUnattributedWhenRedacted: allowUnattributedWhenRedacted
        )
    }

    private func releaseResources() {
        let (readSource, process) = resourceLock.withLock { state -> (DispatchSourceRead?, Process?) in
            let readSource = state.readSource
            let process = state.process
            state.launchID = nil
            state.readSource = nil
            state.output = nil
            state.process = nil
            return (readSource, process)
        }
        Self.tearDownResources(readSource: readSource, process: process, queue: queue)
    }

    private static func tearDownResources(
        readSource: DispatchSourceRead?,
        process: Process?,
        queue: DispatchQueue
    ) {
        readSource?.cancel()
        process?.terminationHandler = nil
        guard let process, process.isRunning else { return }
        let pid = process.processIdentifier
        process.terminate()
        if pid > 0 {
            queue.asyncAfter(deadline: .now() + .milliseconds(150)) {
                if process.isRunning {
                    _ = Darwin.kill(pid, SIGKILL)
                }
            }
        }
    }
}
