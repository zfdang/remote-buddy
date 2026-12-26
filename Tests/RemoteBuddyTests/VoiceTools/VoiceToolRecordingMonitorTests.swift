import Foundation
import Testing
@testable import RemoteBuddy

/// A dictation app that toggles on each key tap and records from its own microphone.
/// Timings follow the 2026-12-26 Qianwen logs.
@MainActor
private final class SimulatedToggleTool {
    enum StartBehaviour { case records, ignoresTap, closesAfter15Milliseconds, closesAfter60Milliseconds }

    private let clock: ControlledTestScheduler
    private var tapClosedTool = false
    private(set) var edges: [(at: UInt64, down: Bool)] = []
    private(set) var isRecording = false
    var nextStarts: [StartBehaviour] = []
    /// From key-up to recording.
    var startDelay: TimeInterval = 0.15
    var readsFail = false

    init(clock: ControlledTestScheduler) { self.clock = clock }

    var state: VoiceToolRecordingState { readsFail ? .unknown : isRecording ? .recording : .idle }
    var tapCount: Int { edges.filter(\.down).count }

    func key(down: Bool) {
        edges.append((clock.now, down))
        if down {
            tapClosedTool = isRecording
            isRecording = false
            return
        }
        guard !tapClosedTool else { return }
        let behaviour = nextStarts.isEmpty ? .records : nextStarts.removeFirst()
        guard behaviour != .ignoresTap else { return }
        _ = clock.voiceSchedule(startDelay) { [self] in
            isRecording = true
            guard behaviour != .records else { return }
            let duration = behaviour == .closesAfter15Milliseconds ? 0.015 : 0.06
            _ = clock.voiceSchedule(duration) { [self] in isRecording = false }
        }
    }

    /// Esc, a click in its own window, or its own time limit.
    func closeByItself() { isRecording = false }
}

/// Remote, Remote Buddy and voice tool together, driven only by voice-key presses.
@MainActor
private final class VoiceRoundHarness {
    let model: BridgeAppModel
    let bridge: BluetoothRemoteBridge
    let clock: ControlledTestScheduler
    let tool: SimulatedToggleTool
    private let flushAudio: () async -> Void
    private(set) var watchedBundleIdentifiers: [String] = []

    init(autoStop: VoiceAutoStopDuration = .fiveMinutes) throws {
        let fixture = try makeChromecastSmartToggleFixture(tapModeEnabled: true)
        model = fixture.model
        bridge = fixture.bridge
        clock = fixture.clock
        flushAudio = fixture.flushAudio
        let clock = fixture.clock
        let tool = SimulatedToggleTool(clock: clock)
        self.tool = tool
        model.settings.voiceAutoStopDuration = autoStop
        model.companionInputRunningOverride = { false }
        model.voiceTapTrigger = VoiceTapTrigger(selectedMode: { .rightCommand }, setKey: { _, down in
            tool.key(down: down)
            return true
        })
        model.voiceTapSession = model.makeVoiceTapSession(schedule: clock.voiceSchedule)
        model.voiceTapSession.setEnabled(true)
        model.settings.onboardingVoiceTool = .other
        model.settings.defaults.set("com.alibaba.tongyi", forKey: AppSettings.Keys.otherVoiceToolBundleIdentifier)
        model.makeVoiceToolRecordingMonitor = { [weak self] identifier in
            self?.watchedBundleIdentifiers.append(identifier)
            return VoiceToolRecordingMonitor(
                bundleIdentifier: identifier,
                sample: { $0(tool.state) },
                readNow: { tool.state },
                schedule: clock.voiceSchedule,
                uptime: { Double(clock.now) / 1_000 }
            )
        }
        bridge.audioStallTimeout = nil
        // The remote answers MIC_OPEN after 30 ms and MIC_CLOSE after 435 ms.
        bridge.testingControlWriteHandler = { [weak bridge] data in
            if data == Data([0x0C, 0x00]) {
                _ = clock.voiceSchedule(0.03) { bridge?.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00])) }
            } else if data == Data([0x0D, 0x00]) {
                _ = clock.voiceSchedule(0.435) { bridge?.simulateControlPacketForTesting(Data([0x00, 0x00])) }
            }
            return true
        }
    }

    var bothIdle: Bool { !model.smartToggle.isActive && !model.isStreaming && !tool.isRecording }
    var bothRecording: Bool { model.smartToggle.isActive && model.isStreaming && tool.isRecording }

    func wait(_ milliseconds: UInt64) async {
        let start = clock.now
        let end = start + milliseconds
        // Fine steps around hand-overs, one jump through the middle of a long wait.
        while clock.now < end {
            let canJump = clock.now >= start + 3_000 && end - clock.now > 3_000
            clock.advance(to: canJump ? end - 3_000 : min(end, clock.now + 10))
            await flushAudio()
        }
    }

    func press() async {
        if model.voiceTapSession.phase == .idle {
            model.cancelVirtualAudioReleaseIfPending(trigger: "voice_tool_test")
            model.audio.output.engineQueue.sync {}
            if let device = model.audioDevices.first {
                model.audio.output.simulateReadyForTesting(device: device)
                model.isAudioOutputReady = true
            }
        }
        bridge.simulateControlPacketForTesting(Data([0x08]))
        await flushAudio()
    }

    func finish() {
        model.started = false
        bridge.stop()
    }
}

@MainActor
@Suite("Voice tool recording from its own microphone")
struct VoiceToolRecordingMonitorTests {
    @Test func normalRoundsStayInStepAcrossLongPauses() async throws {
        let harness = try VoiceRoundHarness()
        defer { harness.finish() }
        for round in 1...3 {
            await harness.press()
            await harness.wait(4_000)
            #expect(harness.bothRecording, "round \(round)")
            #expect(harness.tool.tapCount == round * 2 - 1)
            await harness.press()
            await harness.wait(2_000)
            #expect(harness.bothIdle, "round \(round)")
            #expect(harness.tool.tapCount == round * 2)
            await harness.wait(60_000)
        }
    }

    /// 2026-12-26 20:49:07: the tool recorded for 15 ms. This also covers the first press
    /// after launch and two failures in a row.
    @Test(arguments: [SimulatedToggleTool.StartBehaviour.closesAfter15Milliseconds, .ignoresTap])
    private func failedStartsEndWithoutAnotherTap(behaviour: SimulatedToggleTool.StartBehaviour) async throws {
        let harness = try VoiceRoundHarness()
        defer { harness.finish() }
        harness.tool.nextStarts = [behaviour, behaviour]
        for failure in 1...2 {
            await harness.press()
            await harness.wait(1_600)
            #expect(harness.bothIdle, "failure \(failure)")
            #expect(harness.tool.tapCount == failure)
            await harness.wait(1_000)
        }
        await harness.press()
        await harness.wait(2_000)
        #expect(harness.bothRecording)
        #expect(harness.tool.tapCount == 3)
    }

    /// Every retry must start the tool with exactly one more tap, whether it arrives before the
    /// failure is known, while the remote is closing, or later. The user's own retry came after
    /// 1140 ms on 2026-12-26.
    @Test(
        arguments: [SimulatedToggleTool.StartBehaviour.closesAfter15Milliseconds, .ignoresTap],
        [100, 200, 400, 600, 700, 800, 900, 1_000, 1_100, 1_140, 1_200, 1_300, 1_400, 1_500, 2_000] as [UInt64]
    )
    private func retryAfterAFailedStartAlwaysStartsTheTool(
        behaviour: SimulatedToggleTool.StartBehaviour, gap: UInt64
    ) async throws {
        for startDelay in [0.11, 0.15, 0.24] {
            let harness = try VoiceRoundHarness()
            defer { harness.finish() }
            harness.tool.startDelay = startDelay
            harness.tool.nextStarts = [behaviour]
            await harness.press()
            await harness.wait(gap)
            await harness.press()
            await harness.wait(4_000)
            #expect(harness.bothRecording, "start delay \(startDelay)")
            #expect(harness.tool.tapCount == 2, "start delay \(startDelay)")
            await harness.press()
            await harness.wait(2_000)
            #expect(harness.bothIdle, "start delay \(startDelay)")
            #expect(harness.tool.tapCount == 3, "start delay \(startDelay)")
        }
    }

    /// A 60 ms recording (2026-12-26 21:19:49) can be caught by one sample. Shift it across a
    /// whole sampling interval: a waiting retry must never be spent on stopping it.
    @Test(arguments: stride(from: 0.10, through: 0.20, by: 0.01).map { $0 })
    func briefRecordingCaughtByOneSampleIsNotAStart(startDelay: TimeInterval) async throws {
        let harness = try VoiceRoundHarness()
        defer { harness.finish() }
        harness.tool.startDelay = startDelay
        harness.tool.nextStarts = [.closesAfter60Milliseconds]
        await harness.press()
        await harness.wait(300)
        await harness.press()
        await harness.wait(4_000)
        #expect(harness.bothRecording)
        #expect(harness.tool.tapCount == 2)
    }

    @Test(arguments: [100, 200, 300, 400, 500, 600, 700, 800, 1_000, 1_500] as [UInt64])
    func secondPressStopsAToolThatStarted(gap: UInt64) async throws {
        for startDelay in [0.11, 0.15, 0.24] {
            let harness = try VoiceRoundHarness()
            defer { harness.finish() }
            harness.tool.startDelay = startDelay
            await harness.press()
            await harness.wait(gap)
            await harness.press()
            await harness.wait(4_000)
            #expect(harness.bothIdle, "start delay \(startDelay)")
            #expect(harness.tool.tapCount == 2, "start delay \(startDelay)")
        }
    }

    @Test(arguments: [10, 50, 100, 200, 300, 400, 500, 700, 800, 900, 1_000, 2_000] as [UInt64])
    func pressAfterTheToolClosedItselfStartsItAgain(gap: UInt64) async throws {
        let harness = try VoiceRoundHarness()
        defer { harness.finish() }
        await harness.press()
        await harness.wait(3_000)
        harness.tool.closeByItself()
        await harness.wait(gap)
        await harness.press()
        await harness.wait(4_000)
        #expect(harness.bothRecording)
        #expect(harness.tool.tapCount == 2)
    }

    /// The remote reports an error about 3 s after a press that nobody answers.
    @Test func pressIsAnsweredEvenWhenTheToolCannotBeRead() async throws {
        let harness = try VoiceRoundHarness()
        defer { harness.finish() }
        harness.tool.readsFail = true
        await harness.press()
        await harness.wait(400)
        await harness.press()
        await harness.wait(2_000)
        #expect(harness.bothIdle)
        #expect(harness.tool.tapCount == 2)
    }

    /// Another voice tool must not be judged by whether Qianwen is recording.
    @Test func switchingToAnotherVoiceToolStopsWatchingTheOldOne() async throws {
        let harness = try VoiceRoundHarness()
        defer { harness.finish() }
        await harness.press()
        await harness.wait(2_000)
        await harness.press()
        await harness.wait(2_000)
        #expect(harness.watchedBundleIdentifiers == ["com.alibaba.tongyi"])

        harness.model.settings.onboardingVoiceTool = .doubao
        harness.tool.nextStarts = [.ignoresTap]
        await harness.press()
        await harness.wait(5_000)
        #expect(harness.model.voiceToolRecordingMonitor == nil)
        #expect(harness.model.smartToggle.isActive)
        await harness.press()
        await harness.wait(2_000)
        #expect(!harness.model.smartToggle.isActive)
        #expect(harness.tool.tapCount == 4)

        harness.model.settings.onboardingVoiceTool = .other
        harness.tool.closeByItself()
        await harness.press()
        await harness.wait(2_000)
        #expect(harness.bothRecording)
        #expect(harness.watchedBundleIdentifiers == ["com.alibaba.tongyi", "com.alibaba.tongyi"])
    }

    @Test func toolClosedByTheUserEndsTheRoundAndTheNextPressStartsAgain() async throws {
        let harness = try VoiceRoundHarness()
        defer { harness.finish() }
        await harness.press()
        await harness.wait(3_000)
        harness.tool.closeByItself()
        await harness.wait(1_000)
        #expect(harness.bothIdle)
        #expect(harness.tool.tapCount == 1)
        await harness.press()
        await harness.wait(1_000)
        #expect(harness.bothRecording)
    }

    /// The stop tap goes out about 0.45 s after the press; the tool can close in between.
    @Test func toolClosingWhileTheRemoteClosesIsNotReopened() async throws {
        let harness = try VoiceRoundHarness()
        defer { harness.finish() }
        await harness.press()
        await harness.wait(3_000)
        await harness.press()
        await harness.wait(200)
        harness.tool.closeByItself()
        await harness.wait(2_000)
        #expect(harness.bothIdle)
        #expect(harness.tool.tapCount == 1)
    }

    @Test(arguments: [false, true])
    func autoStopClosesARecordingToolAndNeverOpensAClosedOne(closesDuringAutoStop: Bool) async throws {
        let harness = try VoiceRoundHarness(autoStop: .threeMinutes)
        defer { harness.finish() }
        await harness.press()
        await harness.wait(179_900)
        #expect(harness.bothRecording)
        await harness.wait(300)
        if closesDuringAutoStop { harness.tool.closeByItself() }
        await harness.wait(5_000)
        #expect(harness.bothIdle)
        #expect(harness.tool.tapCount == (closesDuringAutoStop ? 1 : 2))
    }

    @Test func failedReadsNeverEndARoundThatIsStillRecording() async throws {
        let harness = try VoiceRoundHarness()
        defer { harness.finish() }
        await harness.press()
        await harness.wait(2_000)
        harness.tool.readsFail = true
        await harness.wait(5_000)
        #expect(harness.bothRecording)
        await harness.press()
        await harness.wait(2_000)
        #expect(harness.bothIdle)
        #expect(harness.tool.tapCount == 2)
    }

    @Test func pressQueuedBehindTheStopTapStartsANewRound() async throws {
        let harness = try VoiceRoundHarness()
        defer { harness.finish() }
        await harness.press()
        await harness.wait(3_000)
        await harness.press()
        await harness.wait(440)
        await harness.press()
        await harness.wait(3_000)
        #expect(harness.bothRecording)
        #expect(harness.tool.tapCount == 3)
    }

    @Test func voiceTapsAreReleasedAfter80Milliseconds() async throws {
        let harness = try VoiceRoundHarness()
        defer { harness.finish() }
        await harness.press()
        await harness.wait(3_000)
        await harness.press()
        await harness.wait(2_000)
        let edges = harness.tool.edges
        try #require(edges.map(\.down) == [true, false, true, false])
        #expect(edges[1].at - edges[0].at == 80)
        #expect(edges[3].at - edges[2].at == 80)
    }

    @Test func onlyTheConfiguredAppIsWatched() {
        let probe = VoiceToolRecordingProbe(bundleIdentifier: "com.alibaba.tongyi")
        #expect(probe.matches("com.alibaba.tongyi"))
        #expect(probe.matches("com.alibaba.tongyi.helper.shell"))
        #expect(!probe.matches("com.alibaba.tongyiother"))
        #expect(!probe.matches("us.zoom.xos"))

        #expect(VoiceToolRecordingProbe.combine([]) == .idle)
        #expect(VoiceToolRecordingProbe.combine([false, false]) == .idle)
        #expect(VoiceToolRecordingProbe.combine([false, nil, true]) == .recording)
        #expect(VoiceToolRecordingProbe.combine([false, nil]) == .unknown)

        let settings = AppSettings(defaults: EphemeralUserDefaults())
        settings.onboardingVoiceTool = .other
        #expect(settings.otherVoiceToolBundleIdentifier == nil)
        settings.defaults.set("com.alibaba.tongyi", forKey: AppSettings.Keys.otherVoiceToolBundleIdentifier)
        #expect(settings.otherVoiceToolBundleIdentifier == "com.alibaba.tongyi")
        settings.onboardingVoiceTool = .doubao
        #expect(settings.otherVoiceToolBundleIdentifier == nil)
    }
}
