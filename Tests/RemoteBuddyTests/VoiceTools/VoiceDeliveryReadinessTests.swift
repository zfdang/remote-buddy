import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Voice delivery after asynchronous configuration")
struct VoiceDeliveryReadinessTests {
    private func attempt() -> VoiceAudioDeliveryDiagnostic {
        var value = VoiceAudioDeliveryDiagnostic(generation: 1, route: .virtualAudioDirect,
            sessionEnded: true, receivedSamples: 22_560)
        value.outputAtObservation = VirtualAudioOutputDiagnosticSnapshot(
            selectedDeviceKind: .buddyMic, actualDeviceKind: .buddyMic,
            engineRunning: true, playerPlaying: true, boundToSelectedDevice: true,
            pendingBuffers: 4, pendingSamples: 960,
            counters: VirtualAudioPlaybackCounters(scheduledSamples: 22_560, playedSamples: 21_600))
        return value
    }

    @Test func coldStartWaitsForTailAndPassesWithoutReplacingHistoricalSnapshot() {
        var value = attempt()
        #expect(value.outputAtStart.selectedDeviceKind == .unavailable)
        #expect(value.result == .playbackPending)
        #expect(terminal(value, final: false) != .audioDeliveryFailed)
        value.outputAtObservation.pendingBuffers = 0
        value.outputAtObservation.pendingSamples = 0
        value.outputAtObservation.counters.playedSamples = 22_560
        #expect(value.result == .deliveredToSelectedDevice)
        #expect(terminal(value, final: false) == .passed)
        #expect(value.outputAtStart.selectedDeviceKind == .unavailable)
    }

    @Test(arguments: [false, true])
    func transientReadinessAndBindingWaitUntilDeadline(binding: Bool) {
        var value = attempt()
        if binding { value.outputAtObservation.boundToSelectedDevice = false }
        else { value.outputAtObservation.engineRunning = false }
        #expect(!value.result.isConfirmedFailure)
        #expect(terminal(value, final: false) != .audioDeliveryFailed)
        #expect(terminal(value, final: true) == .audioDeliveryFailed)
    }

    @Test func lostOrInterruptedAudioRemainsFailureAfterRecovery() {
        var value = attempt()
        value.enqueueFailures = 1
        #expect(terminal(value, final: false) == .audioDeliveryFailed)
        value.enqueueFailures = 0
        value.outputAtObservation.counters.interruptedSamples = 240
        #expect(terminal(value, final: false) == .audioDeliveryFailed)
    }

    @Test @MainActor func voiceTestChecksRequireFullDeliveryAndVerifiedRecognition() {
        var delivery = attempt()
        var voiceAttempt = FirstUseVoiceAttemptDiagnostic(phase: .awaitingTranscript, audioDelivery: delivery)

        func checks(toolReady: Bool = true, trialActive: Bool = true, responseObserved: Bool = true) -> OnboardingVoiceTestChecks {
            OnboardingVoiceTestChecks(
                recordingCompleted: true, samplesReceived: true, attempt: voiceAttempt,
                responseObserved: responseObserved, voiceToolReady: toolReady, trialActive: trialActive,
                runtimePermissionFailure: nil
            )
        }

        #expect(checks().audioDelivery == .pending)
        #expect(checks().virtualMicRead == .pending)
        #expect(!checks().canContinue)

        delivery.outputAtObservation.pendingBuffers = 0
        delivery.outputAtObservation.pendingSamples = 0
        delivery.outputAtObservation.counters.playedSamples = delivery.receivedSamples
        voiceAttempt.audioDelivery = delivery
        #expect(checks().audioDelivery == .delivered)
        #expect(checks().virtualMicRead == .read)
        #expect(!checks().recognitionVerified)

        voiceAttempt.audioDelivery.enqueueFailures = 2
        #expect(checks().audioDelivery == .interrupted)
        #expect(checks().virtualMicRead == .pending)
        #expect(!checks().canContinue)
        #expect(OnboardingView.voiceTestStatusKey(
            toolReady: true, manualInput: false, result: voiceAttempt.result,
            sessionStarted: true, samplesReceived: true, sessionEnded: true,
            audioDelivery: checks().audioDelivery
        ) == "onboarding.voice_test.audio_interrupted")

        voiceAttempt.phase = .failed
        voiceAttempt.result = .audioDeliveryFailed
        #expect(checks().audioDelivery == .interrupted)
        #expect(!checks().canContinue)

        voiceAttempt.audioDelivery = delivery
        voiceAttempt.phase = .passed
        voiceAttempt.result = .passed
        #expect(checks().canContinue)
        #expect(!checks(toolReady: false).recognitionVerified)
        #expect(!checks(trialActive: false).canContinue)
        #expect(!checks(responseObserved: false).canContinue)
    }

    @Test(arguments: [
        FirstUseFailureReason.bluetoothPermissionDenied,
        .inputMonitoringPermissionDenied,
        .accessibilityPermissionDenied,
    ])
    func revokingPermissionAfterPassingBlocksVerificationAndContinue(revoked: FirstUseFailureReason) {
        var delivery = attempt()
        delivery.outputAtObservation.pendingBuffers = 0
        delivery.outputAtObservation.pendingSamples = 0
        delivery.outputAtObservation.counters.playedSamples = delivery.receivedSamples
        let voiceAttempt = FirstUseVoiceAttemptDiagnostic(phase: .passed, audioDelivery: delivery, result: .passed)

        func results(granted: OnboardingCapabilities) -> (FirstUseDiagnosticContext, OnboardingVoiceTestChecks) {
            let context = FirstUseDiagnosticContext(
                step: .voiceTest, capabilities: granted, hasSelectedAudioUID: true, voiceAttempt: voiceAttempt
            )
            return (context, OnboardingVoiceTestChecks(
                recordingCompleted: true, samplesReceived: true, attempt: voiceAttempt, responseObserved: true,
                voiceToolReady: true, trialActive: true, runtimePermissionFailure: context.runtimePermissionFailureReason
            ))
        }

        var permissions = OnboardingCapabilities(
            bluetoothGranted: true, inputMonitoringGranted: true,
            accessibilityGranted: true, postEventAccessGranted: true
        )
        #expect(results(granted: permissions).1.canContinue)

        permissions.bluetoothGranted = revoked != .bluetoothPermissionDenied
        permissions.inputMonitoringGranted = revoked != .inputMonitoringPermissionDenied
        permissions.accessibilityGranted = revoked != .accessibilityPermissionDenied
        let (diagnostics, checks) = results(granted: permissions)
        #expect(diagnostics.failureReason == revoked)
        #expect(checks.recordingCompleted)
        #expect(checks.samplesReceived)
        #expect(checks.audioDelivery == .delivered)
        #expect(!checks.recognitionVerified)
        #expect(!checks.canContinue)
    }

    @Test func incompleteAndPendingPlaybackCannotPassAtDeadline() {
        var value = attempt()
        #expect(terminal(value, final: true) == .audioDeliveryFailed)
        value.outputAtObservation.pendingSamples = 0
        #expect(value.result == .playbackIncomplete)
        #expect(terminal(value, final: true) == .audioDeliveryFailed)
    }

    @Test func driverTelemetryPreventsFalseDeliveryWhenSessionInactiveOrNoInputClient() {
        var value = attempt()
        value.outputAtObservation.pendingBuffers = 0
        value.outputAtObservation.pendingSamples = 0
        value.outputAtObservation.counters.playedSamples = value.receivedSamples

        // Inactive driver session with zero accepted frames must not report delivered.
        value.outputAtObservation.driverTelemetry = BuddyMicrophoneTelemetry(
            sessionToken: 0,
            acceptedFrames: 0,
            consumedFrames: 0,
            droppedFrames: 0,
            unheardFrames: 0,
            sessionActive: false,
            readerActive: false
        )
        #expect(value.result == .outputNotReady)
        #expect(terminal(value, final: true) == .audioDeliveryFailed)

        // Active session with no recording client reports noInputClient as an optional warning,
        // never failing as audioDeliveryFailed whether or not text appeared.
        value.outputAtObservation.driverTelemetry = BuddyMicrophoneTelemetry(
            sessionToken: 7,
            acceptedFrames: 0,
            consumedFrames: 0,
            droppedFrames: 0,
            unheardFrames: 320,
            sessionActive: true,
            readerActive: false
        )
        #expect(value.result == .noInputClient)
        #expect(terminal(value, final: true, transcriptionAppeared: false) == .externalToolNoCommit)
        #expect(terminal(value, final: true, transcriptionAppeared: true) == .passed)

        // Dropped frames with zero accepted frames must fail immediately as playbackInterrupted.
        value.outputAtObservation.driverTelemetry = BuddyMicrophoneTelemetry(
            sessionToken: 7,
            acceptedFrames: 0,
            consumedFrames: 0,
            droppedFrames: 320,
            unheardFrames: 0,
            sessionActive: true,
            readerActive: true
        )
        #expect(value.result == .playbackInterrupted)
        #expect(value.result.isConfirmedFailure)

        // Active session with accepted frames reports deliveredToSelectedDevice.
        value.outputAtObservation.driverTelemetry = BuddyMicrophoneTelemetry(
            sessionToken: 7,
            acceptedFrames: 22_560,
            consumedFrames: 22_560,
            droppedFrames: 0,
            unheardFrames: 0,
            sessionActive: true,
            readerActive: true
        )
        #expect(value.result == .deliveredToSelectedDevice)
    }

    @Test func driverTelemetryEvaluatesPerUtteranceDeltasWithinSameSession() {
        var value = attempt()
        value.outputAtObservation.pendingBuffers = 0
        value.outputAtObservation.pendingSamples = 0
        value.outputAtObservation.counters.playedSamples = value.receivedSamples

        // Utterance 1 succeeded (accepted=16_000), then Utterance 2 had no input client (unheard+=320).
        value.outputAtStart.driverTelemetry = BuddyMicrophoneTelemetry(
            sessionToken: 7,
            acceptedFrames: 16_000,
            consumedFrames: 16_000,
            droppedFrames: 0,
            unheardFrames: 0,
            sessionActive: true,
            readerActive: true
        )
        value.outputAtObservation.driverTelemetry = BuddyMicrophoneTelemetry(
            sessionToken: 7,
            acceptedFrames: 16_000,
            consumedFrames: 16_000,
            droppedFrames: 0,
            unheardFrames: 320,
            sessionActive: true,
            readerActive: false
        )
        #expect(value.result == .noInputClient)
        #expect(terminal(value, final: true, transcriptionAppeared: false) == .externalToolNoCommit)
        #expect(terminal(value, final: true, transcriptionAppeared: true) == .passed)

        // Utterance 2 dropped all frames while acceptedFrames remained unchanged from Utterance 1.
        value.outputAtObservation.driverTelemetry = BuddyMicrophoneTelemetry(
            sessionToken: 7,
            acceptedFrames: 16_000,
            consumedFrames: 16_000,
            droppedFrames: 320,
            unheardFrames: 0,
            sessionActive: true,
            readerActive: true
        )
        #expect(value.result == .playbackInterrupted)
        #expect(value.result.isConfirmedFailure)

        // Utterance 1 had unheardFrames, then Utterance 2 succeeded with an active reader.
        value.outputAtStart.driverTelemetry = BuddyMicrophoneTelemetry(
            sessionToken: 7,
            acceptedFrames: 0,
            consumedFrames: 0,
            droppedFrames: 0,
            unheardFrames: 3_200,
            sessionActive: true,
            readerActive: false
        )
        value.outputAtObservation.driverTelemetry = BuddyMicrophoneTelemetry(
            sessionToken: 7,
            acceptedFrames: 22_560,
            consumedFrames: 22_560,
            droppedFrames: 0,
            unheardFrames: 3_200,
            sessionActive: true,
            readerActive: true
        )
        #expect(value.result == .deliveredToSelectedDevice)

        // Session flush resets driver counters below outputAtStart without underflowing.
        value.outputAtStart.driverTelemetry = BuddyMicrophoneTelemetry(
            sessionToken: 7,
            acceptedFrames: 16_000,
            consumedFrames: 16_000,
            droppedFrames: 0,
            unheardFrames: 0,
            sessionActive: true,
            readerActive: true
        )
        value.outputAtObservation.driverTelemetry = BuddyMicrophoneTelemetry(
            sessionToken: 7,
            acceptedFrames: 0,
            consumedFrames: 0,
            droppedFrames: 0,
            unheardFrames: 320,
            sessionActive: true,
            readerActive: false
        )
        #expect(value.result == .noInputClient)
    }

    @Test func completedDeliverySurvivesIdleTeardownUntilTranscriptArrives() {
        var value = attempt()
        value.outputAtObservation.pendingBuffers = 0
        value.outputAtObservation.pendingSamples = 0
        value.outputAtObservation.counters.playedSamples = value.receivedSamples
        let delivered = value.outputAtObservation
        #expect(value.result == .deliveredToSelectedDevice)
        value.observeOutput(VirtualAudioOutputDiagnosticSnapshot(counters: delivered.counters))
        #expect(value.outputAtObservation == delivered)
        #expect(terminal(value, final: true) == .passed)
    }

    @Test @MainActor func noInputClientSurvivesIdleTeardownAndStaysNonBlockingWithTranscript() {
        var value = attempt()
        value.outputAtObservation.pendingBuffers = 0
        value.outputAtObservation.pendingSamples = 0
        value.outputAtObservation.counters.playedSamples = value.receivedSamples
        value.outputAtObservation.driverTelemetry = BuddyMicrophoneTelemetry(
            sessionToken: 9,
            acceptedFrames: 0,
            consumedFrames: 0,
            droppedFrames: 0,
            unheardFrames: 22_560,
            sessionActive: true,
            readerActive: false
        )
        let observed = value.outputAtObservation
        #expect(value.result == .noInputClient)
        #expect(value.result.preservesObservationAcrossIdleTeardown)

        // Idle teardown snapshot (engineRunning=false, playerPlaying=false, sessionActive=false)
        // must not overwrite noInputClient to outputNotReady.
        value.observeOutput(VirtualAudioOutputDiagnosticSnapshot(counters: observed.counters))
        #expect(value.outputAtObservation == observed)
        #expect(value.result == .noInputClient)

        // Preserved by BridgeAppModel across idle teardown and reset on the next session.
        let model = BridgeAppModel(settings: AppSettings(defaults: EphemeralUserDefaults()))
        model.voiceSession.voiceAudioDeliveryDiagnostic = value
        model.preserveCompletedVoiceAudioDelivery()
        #expect(model.voiceAudioDeliveryDiagnosticSnapshot().result == .noInputClient)
        model.beginVoiceSessionIfNeeded()
        #expect(model.voiceAudioDeliveryDiagnosticSnapshot().result == .receiving)

        // Even without text, noInputClient is never a blocking audioDeliveryFailed;
        // it satisfies audio delivery so non-text tools can confirm and text tools fall through normally.
        #expect(terminal(value, final: true, transcriptionAppeared: false) == .externalToolNoCommit)
        #expect(FirstUseVoiceAttemptPolicy.terminalResultAfterSession(
            manualInputObserved: false,
            samplesReceived: true,
            transcriptionAppeared: false,
            triggerReady: false,
            focusReadyAtDeadline: false,
            audioDeliveryResult: .noInputClient,
            finalObservation: true,
            nonTextResponseConfirmed: true
        ) == .passed)

        let awaitingAttempt = FirstUseVoiceAttemptDiagnostic(
            phase: .awaitingTranscript,
            audioDelivery: value,
            result: .none
        )
        let awaitingChecks = OnboardingVoiceTestChecks(
            recordingCompleted: true,
            samplesReceived: true,
            attempt: awaitingAttempt,
            responseObserved: false,
            voiceToolReady: true,
            trialActive: true,
            runtimePermissionFailure: nil
        )
        #expect(awaitingChecks.audioDelivery == .delivered)
        #expect(awaitingChecks.virtualMicRead == .notRead)

        // Late transcript recovers an externalToolNoCommit attempt with noInputClient,
        // whereas real playbackInterrupted cannot recover.
        #expect(FirstUseVoiceAttemptPolicy.canRecoverLateTranscript(
            phase: .failed,
            previousResult: .externalToolNoCommit,
            voiceSessionEnded: true,
            samplesReceived: true,
            manualInputObserved: false,
            transcriptionAppeared: true,
            audioDeliveryResult: .noInputClient,
            elapsedSinceWaitStartSeconds: 2
        ))
        #expect(!FirstUseVoiceAttemptPolicy.canRecoverLateTranscript(
            phase: .failed,
            previousResult: .audioDeliveryFailed,
            voiceSessionEnded: true,
            samplesReceived: true,
            manualInputObserved: false,
            transcriptionAppeared: true,
            audioDeliveryResult: .playbackInterrupted,
            elapsedSinceWaitStartSeconds: 2
        ))

        // When text appears (or non-text confirmation is checked), noInputClient passes without blocking Continue.
        #expect(terminal(value, final: true, transcriptionAppeared: true) == .passed)
        let passedAttempt = FirstUseVoiceAttemptDiagnostic(
            phase: .passed,
            audioDelivery: value,
            result: .passed
        )
        let checks = OnboardingVoiceTestChecks(
            recordingCompleted: true,
            samplesReceived: true,
            attempt: passedAttempt,
            responseObserved: true,
            voiceToolReady: true,
            trialActive: true,
            runtimePermissionFailure: nil
        )
        #expect(checks.audioDelivery == .delivered)
        #expect(checks.virtualMicRead == .notRead)
        #expect(checks.recognitionVerified)
        #expect(checks.canContinue)
    }

    @Test(arguments: ["pending", "interrupted", "wrong_route"])
    func idleTeardownCannotConvertUnverifiedDeliveryToSuccess(failure: String) {
        var value = attempt()
        if failure == "interrupted" { value.outputAtObservation.counters.interruptedSamples = 240 }
        if failure == "wrong_route" { value.outputAtObservation.boundToSelectedDevice = false }
        value.observeOutput(VirtualAudioOutputDiagnosticSnapshot(counters: value.outputAtObservation.counters))
        #expect(value.result != .deliveredToSelectedDevice)
        #expect(terminal(value, final: true) == .audioDeliveryFailed)
    }

    @Test @MainActor func completedModelSnapshotDoesNotLeakIntoTheNextVoiceSession() throws {
        let defaults = EphemeralUserDefaults()
        let model = BridgeAppModel(settings: AppSettings(defaults: defaults))
        var value = attempt()
        value.outputAtObservation.pendingBuffers = 0
        value.outputAtObservation.pendingSamples = 0
        value.outputAtObservation.counters.playedSamples = value.receivedSamples
        model.voiceSession.voiceAudioDeliveryDiagnostic = value
        model.preserveCompletedVoiceAudioDelivery()
        #expect(model.voiceAudioDeliveryDiagnosticSnapshot().result == .deliveredToSelectedDevice)
        model.beginVoiceSessionIfNeeded()
        #expect(model.voiceAudioDeliveryDiagnosticSnapshot().result == .receiving)
        #expect(model.voiceAudioDeliveryDiagnosticSnapshot().receivedSamples == 0)
    }

    private func terminal(
        _ value: VoiceAudioDeliveryDiagnostic,
        final: Bool,
        transcriptionAppeared: Bool = true
    ) -> FirstUseVoiceAttemptResult {
        FirstUseVoiceAttemptPolicy.terminalResultAfterSession(manualInputObserved: false,
            samplesReceived: true, transcriptionAppeared: transcriptionAppeared, triggerReady: true,
            focusReadyAtDeadline: true, audioDeliveryResult: value.result, finalObservation: final)
    }

    @Test func nonTextConfirmationAllowsPassOnlyAfterVerifiedAudioDelivery() {
        var delivered = attempt()
        delivered.outputAtObservation.pendingBuffers = 0
        delivered.outputAtObservation.pendingSamples = 0
        delivered.outputAtObservation.counters.playedSamples = delivered.receivedSamples

        #expect(FirstUseVoiceAttemptPolicy.terminalResultAfterSession(
            manualInputObserved: false,
            samplesReceived: true,
            transcriptionAppeared: false,
            triggerReady: false,
            focusReadyAtDeadline: false,
            audioDeliveryResult: delivered.result,
            finalObservation: true,
            nonTextResponseConfirmed: true
        ) == .passed)

        var failedAudio = attempt()
        failedAudio.enqueueFailures = 1
        #expect(FirstUseVoiceAttemptPolicy.terminalResultAfterSession(
            manualInputObserved: false,
            samplesReceived: true,
            transcriptionAppeared: false,
            triggerReady: false,
            focusReadyAtDeadline: false,
            audioDeliveryResult: failedAudio.result,
            finalObservation: true,
            nonTextResponseConfirmed: true
        ) == .audioDeliveryFailed)

        #expect(OnboardingVoiceTool.other.supportsNonTextConfirmation)
        #expect(OnboardingVoiceTool.chatterfly.supportsNonTextConfirmation)
        #expect(OnboardingVoiceTool.typeless.supportsNonTextConfirmation)
        #expect(!OnboardingVoiceTool.weixin.supportsNonTextConfirmation)
        #expect(OnboardingVoiceTool.other.nonTextConfirmationLabelKey == "onboarding.voice_test.non_text_confirm")
        #expect(OnboardingVoiceTool.chatterfly.nonTextConfirmationLabelKey == "onboarding.voice_test.non_text_confirm.chatterfly")
        #expect(OnboardingVoiceTool.typeless.nonTextConfirmationLabelKey == "onboarding.voice_test.non_text_confirm.typeless")

        let noNonTextCaps = OnboardingCapabilities(
            bluetoothGranted: true, inputMonitoringGranted: true,
            accessibilityGranted: true, postEventAccessGranted: true,
            voiceSessionStarted: true, voiceSamplesReceived: true, voiceSessionEnded: true,
            transcriptionAppeared: false, manualTranscriptInputObserved: false, nonTextResponseConfirmed: true
        )
        #expect(OnboardingFlowPolicy.canContinue(from: .voiceTest, voiceTool: .other, capabilities: noNonTextCaps))
        #expect(OnboardingFlowPolicy.canContinue(from: .voiceTest, voiceTool: .chatterfly, capabilities: noNonTextCaps))
        #expect(OnboardingFlowPolicy.canContinue(from: .voiceTest, voiceTool: .typeless, capabilities: noNonTextCaps))
        #expect(!OnboardingFlowPolicy.canContinue(from: .voiceTest, voiceTool: .weixin, capabilities: noNonTextCaps))

        var manualInputCaps = noNonTextCaps
        manualInputCaps.manualTranscriptInputObserved = true
        #expect(!OnboardingFlowPolicy.canContinue(from: .voiceTest, voiceTool: .other, capabilities: manualInputCaps))
        #expect(!OnboardingFlowPolicy.canContinue(from: .voiceTest, voiceTool: .chatterfly, capabilities: manualInputCaps))
        #expect(!OnboardingFlowPolicy.canContinue(from: .voiceTest, voiceTool: .typeless, capabilities: manualInputCaps))
    }
}

/// Drives the session controller into the production playback admission/chunking
/// boundary, with only hardware scheduling and keyboard injection replaced.
@Suite("Voice pipeline integration")
struct VoicePipelineIntegrationTests {
    private final class PlaybackSink {
        var pending = 0
        var preRoll = 0
        var played: [Int16] = []
        var rejected = 0

        func enqueue(_ samples: [Int16], isPreRoll: Bool) {
            guard VoicePlaybackQueueCapacity.admits(pending: pending, incoming: samples.count,
                pendingPreRoll: preRoll, isPreRoll: isPreRoll) else { rejected += 1; return }
            pending += samples.count
            if isPreRoll { preRoll += samples.count }
            for chunk in VoicePlaybackQueueCapacity.chunks(samples) { played.append(contentsOf: chunk) }
        }
    }

    @Test(arguments: [12_000, 32_000, 80_000])
    func bufferedSpeechTraversesSessionAndPlaybackBoundaryWithoutDroppingSamples(count: Int) {
        let clock = ControlledTestScheduler()
        let sink = PlaybackSink()
        var drainCompletion: (() -> Void)?
        var keys: [Bool] = []
        let session = VoiceTapSessionController(schedule: clock.voiceSchedule,
            setTriggerPressed: { keys.append($0); return true },
            enqueueAudio: { sink.enqueue($0, isPreRoll: false) },
            drainAudio: { _, done in drainCompletion = done },
            onFailure: { _ in Issue.record("Unexpected key failure") },
            enqueuePreRollAudio: { sink.enqueue($0, isPreRoll: true) },
            pendingPlaybackDuration: { Double(sink.pending) / 16_000 })
        session.setEnabled(true)
        #expect(session.startVoice())
        let samples = (0..<count).map { Int16($0 % 30_000) }
        #expect(session.receive(samples))
        #expect(sink.played.isEmpty)
        clock.advance(to: 270)
        #expect(sink.played == samples)
        #expect(sink.rejected == 0)
        #expect(session.receive([7, 8, 9]))
        #expect(sink.played == samples + [7, 8, 9])
        #expect(session.stopVoice())
        guard case .draining = session.phase else { Issue.record("Must wait for playback"); return }
        if count == 80_000 {
            clock.advance(to: 2_500)
            guard case .draining = session.phase else { Issue.record("Five seconds of audio was cut off"); return }
            #expect(keys == [true, false])
        }
        drainCompletion?()
        clock.runAll()
        #expect(session.phase == .idle)
        #expect(keys == [true, false, true, false])
    }

    @Test func stalePlaybackCompletionCannotStopTheNextSession() {
        let clock = ControlledTestScheduler()
        var completions: [() -> Void] = []
        var keys: [Bool] = []
        let session = VoiceTapSessionController(schedule: clock.voiceSchedule,
            setTriggerPressed: { keys.append($0); return true }, enqueueAudio: { _ in },
            drainAudio: { _, done in completions.append(done) },
            onFailure: { _ in Issue.record("Unexpected key failure") })
        session.setEnabled(true)
        #expect(session.startVoice())
        clock.advance(to: 270)
        #expect(session.stopVoice())
        completions[0]()
        clock.advance(to: 390)
        #expect(session.startVoice())
        clock.advance(to: 660)
        let currentPhase = session.phase
        completions[0]()
        clock.tasks.filter { $0.cancelled }.forEach { $0.fire(includingCancelled: true) }
        #expect(session.phase == currentPhase)
        #expect(keys == [true, false, true, false, true, false])
        #expect(session.stopVoice())
        completions[1]()
        clock.runAll()
        #expect(session.phase == .idle)
    }
}
