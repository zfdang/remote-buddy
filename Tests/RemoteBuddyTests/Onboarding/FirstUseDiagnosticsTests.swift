import Foundation
import Testing
@testable import RemoteBuddy

@Suite("First-use diagnostics timing") @MainActor
struct FirstUseDiagnosticsTests {
    @Test func enteringAStepResetsTheElapsedClockBeforeRecording() {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let start = Date(timeIntervalSince1970: 1_700_000_000)

        settings.recordFirstUseEvent(.entered, step: .permissions, at: start)
        settings.recordFirstUseEvent(.passed, step: .permissions, at: start.addingTimeInterval(2.5))

        #expect(settings.firstUseEvents.map(\.elapsedMilliseconds) == [0, 2500])
    }

    @Test func restartingTheAppDoesNotCarryOverStaleStepStartedAt() {
        let defaults = EphemeralUserDefaults()
        let oldLaunch = Date(timeIntervalSince1970: 1_700_000_000)
        let settings = AppSettings(defaults: defaults)
        settings.recordFirstUseEvent(.entered, step: .voiceTest, at: oldLaunch)

        // Simulate an app restart: persisted events survive, the step clock must not.
        let relaunched = AppSettings(defaults: defaults)
        let newLaunch = oldLaunch.addingTimeInterval(8 * 60 * 60)
        relaunched.recordFirstUseEvent(.blocked, step: .voiceTest, at: newLaunch)
        relaunched.recordFirstUseEvent(.passed, step: .voiceTest, at: newLaunch.addingTimeInterval(1.25))

        #expect(relaunched.firstUseEvents.last?.elapsedMilliseconds == 1250)
        #expect(relaunched.firstUseEvents.allSatisfy { $0.elapsedMilliseconds < 60_000 })
    }

    @Test func restartOnboardingClearsTheStepClock() {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        settings.recordFirstUseEvent(.entered, step: .permissions, at: start)
        settings.restartOnboarding()
        settings.recordFirstUseEvent(.entered, step: .permissions, at: start.addingTimeInterval(60))

        #expect(settings.firstUseEvents.last?.elapsedMilliseconds == 0)
    }

    @Test func recordingEventForDifferentStepResetsTheStepClock() {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let start = Date(timeIntervalSince1970: 1_700_000_000)

        settings.recordFirstUseEvent(.entered, step: .permissions, at: start)
        settings.recordFirstUseEvent(.passed, step: .voiceTest, at: start.addingTimeInterval(30))

        #expect(settings.firstUseEvents.last?.elapsedMilliseconds == 0)
    }
}
