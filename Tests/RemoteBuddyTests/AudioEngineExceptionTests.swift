import AudioExceptionFixtures
import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Audio engine exception boundary")
struct AudioEngineExceptionTests {
    @Test func catchesCppExceptionsAtTheAudioBoundary() {
        #expect(AudioFixtureCatchesCppException())
    }

    @Test func catchesObjectiveCExceptionsFromTypedPlayerOperations() {
        #expect(AudioFixtureCatchesObjectiveCException())
    }

    @Test func preservesNSErrorReturnedByEngineStart() {
        do {
            try AudioEngineSafety.start(AudioFixtureFailingStartEngine())
            Issue.record("Expected the engine's start error")
        } catch {
            let error = error as NSError
            #expect(error.domain == "test.audio.start")
            #expect(error.code == 73)
        }
    }
}
