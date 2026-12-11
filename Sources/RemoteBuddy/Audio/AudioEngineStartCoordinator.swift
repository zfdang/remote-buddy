import Foundation
import os

/// Result of building, preparing, and starting an audio engine inside a bounded worker.
enum AudioEngineStartOutcome<Value> {
    case ready(Value)
    case failed(Error)
    case timedOut
    case saturated(abandonedWorkers: Int)
}

/// Cancellation token shared with a worker that may be blocked in Core Audio HAL calls.
final class AudioEngineStartToken: Sendable {
    private let cancelled = OSAllocatedUnfairLock(initialState: false)

    var isCancelled: Bool {
        cancelled.withLock { $0 }
    }

    func cancel() {
        cancelled.withLock { $0 = true }
    }
}

/// Runs Core Audio graph construction and startup off the serial audio output queue
/// under a bounded wall-clock wait so a wedged HAL call cannot stall future requests.
final class AudioEngineStartCoordinator: Sendable {
    typealias QueueFactory = @Sendable (_ operationID: UInt64, _ attempt: Int) -> DispatchQueue
    typealias Work<Value> = (AudioEngineStartToken) throws -> Value

    static let defaultTimeout: TimeInterval = 2
    static let defaultMaximumAbandonedWorkers = 2

    private let timeout: TimeInterval
    private let maxAbandonedWorkers: Int
    private let abandonedWorkers = OSAllocatedUnfairLock(initialState: 0)
    private let queueFactory: QueueFactory

    var abandonedWorkerCount: Int {
        abandonedWorkers.withLock { $0 }
    }

    init(
        timeout: TimeInterval = AudioEngineStartCoordinator.defaultTimeout,
        maxAbandonedWorkers: Int = AudioEngineStartCoordinator.defaultMaximumAbandonedWorkers,
        queueFactory: @escaping QueueFactory = AudioEngineStartCoordinator.makeQueue
    ) {
        self.timeout = timeout
        self.maxAbandonedWorkers = max(1, maxAbandonedWorkers)
        self.queueFactory = queueFactory
    }

    func run<Value>(
        operationID: UInt64,
        attempt: Int,
        work: @escaping Work<Value>,
        cleanup: @escaping @Sendable () -> Void
    ) -> AudioEngineStartOutcome<Value> {
        let activeAbandonedWorkers = abandonedWorkers.withLock { $0 }
        if activeAbandonedWorkers >= maxAbandonedWorkers {
            return .saturated(abandonedWorkers: activeAbandonedWorkers)
        }

        let token = AudioEngineStartToken()
        let queue = queueFactory(operationID, attempt)
        let semaphore = DispatchSemaphore(value: 0)
        let resultLock = NSLock()
        let abandonedWorkers = self.abandonedWorkers
        nonisolated(unsafe) var outcome: AudioEngineStartOutcome<Value>?

        nonisolated(unsafe) let work = work
        queue.async {
            let result: AudioEngineStartOutcome<Value>
            do {
                result = .ready(try work(token))
            } catch {
                result = .failed(error)
            }
            let abandoned = resultLock.withLock {
                if token.isCancelled { return true }
                outcome = result
                semaphore.signal()
                return false
            }
            if abandoned {
                defer {
                    abandonedWorkers.withLock { count in
                        count = max(0, count - 1)
                    }
                }
                cleanup()
            }
        }

        _ = semaphore.wait(timeout: .now() + timeout)
        return resultLock.withLock {
            if let outcome { return outcome }
            token.cancel()
            abandonedWorkers.withLock { $0 += 1 }
            return .timedOut
        }
    }

    func start(
        operationID: UInt64,
        attempt: Int,
        start: @escaping Work<Void>,
        cleanup: @escaping @Sendable () -> Void
    ) -> AudioEngineStartOutcome<Void> {
        run(operationID: operationID, attempt: attempt, work: start, cleanup: cleanup)
    }

    @Sendable
    private static func makeQueue(operationID: UInt64, attempt: Int) -> DispatchQueue {
        DispatchQueue(
            label: "RemoteBuddy.audioOutput.prepare.\(operationID).\(attempt)",
            qos: .userInitiated
        )
    }
}

enum AudioEngineStartError: Error {
    case cancelled
}
