import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Application activation")
struct ApplicationActivationTests {
    // The injected queues run synchronously in these tests.
    final class Harness: @unchecked Sendable {
        var frontmostPID: pid_t? = 10
        var scheduled: [@Sendable () -> Void] = []
        var background: [@Sendable () -> Void] = []
        var requestedPIDs: [pid_t] = []

        func enqueueFallback(
            pid: pid_t,
            request: ApplicationActivationRequests.Request,
            requests: ApplicationActivationRequests
        ) {
            KeyboardInjector.ensureFrontmost(
                pid: pid,
                request: request,
                requests: requests,
                frontmostPID: { self.frontmostPID },
                requestFrontmost: { pid in
                    self.requestedPIDs.append(pid)
                    return true
                },
                schedule: { _, work in self.scheduled.append(work) },
                runInBackground: { work in self.background.append(work) }
            )
        }
    }

    @Test func fallbackRunsOnlyWhenOriginalAppIsStillFrontmost() {
        let requests = ApplicationActivationRequests()
        let harness = Harness()
        let request = requests.begin(frontmostPID: 10)
        harness.enqueueFallback(pid: 20, request: request, requests: requests)

        harness.frontmostPID = 20
        harness.scheduled.removeFirst()()
        #expect(harness.background.isEmpty)

        harness.enqueueFallback(pid: 20, request: request, requests: requests)
        harness.frontmostPID = 30
        harness.scheduled.removeFirst()()
        #expect(harness.background.isEmpty)

        harness.enqueueFallback(pid: 20, request: request, requests: requests)
        harness.frontmostPID = 10
        harness.scheduled.removeFirst()()
        #expect(harness.requestedPIDs.isEmpty)
        #expect(harness.background.count == 1)
        harness.background.removeFirst()()
        #expect(harness.requestedPIDs == [20])
    }

    @Test func switchingAwayAndBackCancelsFallback() {
        let requests = ApplicationActivationRequests()
        let harness = Harness()
        let request = requests.begin(frontmostPID: 10)
        harness.enqueueFallback(pid: 20, request: request, requests: requests)

        requests.recordFrontmostPID(30)
        requests.recordFrontmostPID(10)
        harness.scheduled.removeFirst()()
        #expect(harness.background.isEmpty)
        #expect(harness.requestedPIDs.isEmpty)
    }

    @Test func newerLaunchSupersedesScheduledAndQueuedFallbacks() {
        let requests = ApplicationActivationRequests()
        let harness = Harness()
        let first = requests.begin(frontmostPID: 10)
        harness.enqueueFallback(pid: 20, request: first, requests: requests)
        harness.enqueueFallback(pid: 20, request: first, requests: requests)
        harness.scheduled.removeFirst()()
        #expect(harness.background.count == 1)

        let second = requests.begin(frontmostPID: 10)
        harness.scheduled.removeFirst()()
        #expect(harness.background.count == 1)
        harness.background.removeFirst()()
        #expect(harness.requestedPIDs.isEmpty)

        harness.enqueueFallback(pid: 30, request: second, requests: requests)
        harness.scheduled.removeFirst()()
        harness.background.removeFirst()()
        #expect(harness.requestedPIDs == [30])
    }
}
