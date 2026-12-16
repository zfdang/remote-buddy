import Foundation
import os
import Sparkle
import Testing
@testable import RemoteBuddy

@Suite("App lifecycle, updates, and logger audit remediations")
struct AppLifecycleAndLoggerAuditTests {
    @Test @MainActor func noUpdateFoundErrorClassifiesGenuineUpToDateSeparatelyFromIncompatibility() {
        func makeSparkleError(_ reason: SPUNoUpdateFoundReason) -> NSError {
            NSError(
                domain: SUSparkleErrorDomain,
                code: Int(SUError.noUpdateError.rawValue),
                userInfo: [SPUNoUpdateFoundReasonKey: NSNumber(value: reason.rawValue)]
            )
        }

        #expect(
            RemoteBuddyAppDelegate.classifyNoUpdateFoundError(makeSparkleError(.onLatestVersion))
                == .upToDate
        )
        #expect(
            RemoteBuddyAppDelegate.classifyNoUpdateFoundError(makeSparkleError(.onNewerThanLatestVersion))
                == .upToDate
        )
        #expect(
            RemoteBuddyAppDelegate.classifyNoUpdateFoundError(makeSparkleError(.systemIsTooOld))
                == .unavailable(reason: "system_is_too_old")
        )
        #expect(
            RemoteBuddyAppDelegate.classifyNoUpdateFoundError(makeSparkleError(.systemIsTooNew))
                == .unavailable(reason: "system_is_too_new")
        )
        #expect(
            RemoteBuddyAppDelegate.classifyNoUpdateFoundError(makeSparkleError(.hardwareDoesNotSupportARM64))
                == .unavailable(reason: "hardware_does_not_support_arm64")
        )
        #expect(
            RemoteBuddyAppDelegate.classifyNoUpdateFoundError(makeSparkleError(.unknown))
                == .unavailable(reason: "unknown")
        )
    }

    @Test func loggerRotationIsolatesArchiveRetirementErrorsAndKeepsWriting() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("remotebuddy-logger-audit-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let logURL = directory.appendingPathComponent("remotebuddy.app-2026-12-16-session-a.log")
        let failures = OSAllocatedUnfairLock(initialState: [String]())
        let retirementAttempts = OSAllocatedUnfairLock(initialState: 0)
        let logger = AppLogger(
            logURL: logURL,
            maximumFileSize: 220,
            archiveCount: 0,
            retirementHandler: { _ in
                retirementAttempts.withLock { $0 += 1 }
                throw POSIXError(.EACCES)
            },
            reportFailure: { message in
                failures.withLock { $0.append(message) }
            },
            isEnabled: true
        )

        let base = Date(timeIntervalSince1970: 1_765_843_200)
        logger.writeSynchronously("FIRST_RECORD_PAYLOAD_1234567890", at: base)
        logger.writeSynchronously("SECOND_RECORD_TRIGGERS_ROTATION_1234567890", at: base.addingTimeInterval(1))
        logger.writeSynchronously("THIRD_RECORD_AFTER_ROTATION", at: base.addingTimeInterval(2))

        #expect(retirementAttempts.withLock { $0 } >= 1)
        let recordedFailures = failures.withLock { $0 }
        #expect(recordedFailures.contains { $0.hasPrefix("session_retirement_failed") })
        #expect(!recordedFailures.contains { $0.hasPrefix("log_write_failed") })

        let currentLog = try String(contentsOf: logURL, encoding: .utf8)
        #expect(currentLog.contains("THIRD_RECORD_AFTER_ROTATION"))
    }
}
