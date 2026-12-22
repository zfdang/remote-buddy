import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Application activation")
struct ApplicationActivationTests {
    final class Recorder: @unchecked Sendable {
        var delays: [TimeInterval] = []
        var works: [@Sendable () -> Void] = []
        var requestedPIDs: [pid_t] = []
    }

    final class Flag: @unchecked Sendable {
        var value: Bool
        init(_ value: Bool) { self.value = value }
    }

    /// A background app's `openApplication` activation can be declined by the system; the
    /// Accessibility frontmost request must then run once, but never when the target is
    /// already frontmost.
    @Test func frontmostFallbackRunsOnlyWhenTargetStayedInBackground() {
        let recorder = Recorder()
        let frontmost = Flag(true)
        let schedule: @Sendable (TimeInterval, @escaping @Sendable () -> Void) -> Void = { delay, work in
            recorder.delays.append(delay)
            recorder.works.append(work)
        }
        let requestFrontmost: @Sendable (pid_t) -> Bool = { pid in
            recorder.requestedPIDs.append(pid)
            return true
        }

        KeyboardInjector.ensureFrontmost(
            pid: 4_242,
            delay: 0.2,
            isFrontmost: { frontmost.value },
            requestFrontmost: requestFrontmost,
            schedule: schedule
        )
        #expect(recorder.delays == [0.2])
        recorder.works[0]()
        #expect(recorder.requestedPIDs.isEmpty)

        frontmost.value = false
        KeyboardInjector.ensureFrontmost(
            pid: 4_242,
            isFrontmost: { frontmost.value },
            requestFrontmost: requestFrontmost,
            schedule: schedule
        )
        #expect(recorder.delays == [0.2, 0.2])
        #expect(recorder.requestedPIDs.isEmpty)
        recorder.works[1]()
        #expect(recorder.requestedPIDs == [4_242])
    }
}
