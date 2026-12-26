import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Chromecast G9N9N smart-toggle voice mode")
@MainActor
struct G9N9NSmartToggleTests {
    func makeSmartToggleFixture(
        initialTimeMs: UInt64 = 1_000,
        voiceButtonMode: RemoteVoiceButtonMode = .smartToggle,
        tapModeEnabled: Bool = false
    ) throws -> (
        model: BridgeAppModel,
        bridge: BluetoothRemoteBridge,
        clock: ControlledTestScheduler,
        flushAudio: () async -> Void,
        defaults: UserDefaults,
        writtenCommands: () -> [Data],
        keyEdges: () -> [Bool]
    ) {
        try makeChromecastSmartToggleFixture(
            initialTimeMs: initialTimeMs,
            voiceButtonMode: voiceButtonMode,
            tapModeEnabled: tapModeEnabled
        )
    }

    private func reReadyVirtualAudioOutput(for model: BridgeAppModel) {
        #expect(model.voiceTapSession.phase == .idle)
        model.cancelVirtualAudioReleaseIfPending(trigger: "smart_toggle_test_re_ready")
        model.audio.output.engineQueue.sync {}
        if let testDevice = model.audioDevices.first {
            model.audio.output.simulateReadyForTesting(device: testDevice)
            model.isAudioOutputReady = true
        }
        #expect(model.audio.output.isReadyForVoicePlayback)
    }

    @Test func handsFreeStopEchoWindowOnlyCoversTheFirmwareEcho() {
        #expect(!G9N9NSmartToggleState.isHandsFreeStopEcho(lastStopAt: nil, now: 10))
        #expect(G9N9NSmartToggleState.isHandsFreeStopEcho(lastStopAt: 10, now: 10))
        #expect(G9N9NSmartToggleState.isHandsFreeStopEcho(lastStopAt: 10, now: 10.033))
        #expect(!G9N9NSmartToggleState.isHandsFreeStopEcho(lastStopAt: 10, now: 10.3))
        #expect(!G9N9NSmartToggleState.isHandsFreeStopEcho(lastStopAt: 10, now: 10.9))
        #expect(!G9N9NSmartToggleState.isHandsFreeStopEcho(lastStopAt: 10, now: 9.9))

        #expect(!G9N9NSmartToggleState.isShortTapStopEcho(lastStopAt: nil, now: 10))
        #expect(G9N9NSmartToggleState.isShortTapStopEcho(lastStopAt: 10, now: 10))
        #expect(G9N9NSmartToggleState.isShortTapStopEcho(lastStopAt: 10, now: 10.020))
        #expect(G9N9NSmartToggleState.isShortTapStopEcho(lastStopAt: 10, now: 10.033))
        #expect(!G9N9NSmartToggleState.isShortTapStopEcho(lastStopAt: 10, now: 10.121))
        #expect(!G9N9NSmartToggleState.isShortTapStopEcho(lastStopAt: 10, now: 9.9))
    }

    @Test func smartToggleStateMachineEnforcesThresholdsAndSecondPressTriggers() {
        var state = G9N9NSmartToggleState()
        let id = UUID()
        let otherID = UUID()

        #expect(!state.isActive)
        state.beginPhysicalPress(bridgeID: id, at: 10.0)
        #expect(state.isActive)
        #expect(state.ownerBridgeID == id)

        // Standard G9N9N: short tap (< 0.7s) reopens; >= 0.7s always stops even with 0 audio.
        #expect(state.shouldReopenOnPhysicalStop(
            bridgeID: id,
            stopReason: .remoteNotification,
            localCloseRequested: false,
            hasReceivedAudio: false,
            allowsDelayedZeroAudioShortTap: false,
            at: 10.25
        ))
        #expect(!state.shouldReopenOnPhysicalStop(
            bridgeID: id,
            stopReason: .remoteNotification,
            localCloseRequested: false,
            hasReceivedAudio: false,
            allowsDelayedZeroAudioShortTap: false,
            at: 11.29
        ))
        #expect(!state.shouldReopenOnPhysicalStop(
            bridgeID: id,
            stopReason: .remoteNotification,
            localCloseRequested: false,
            hasReceivedAudio: true,
            allowsDelayedZeroAudioShortTap: true,
            at: 10.75
        ))
        // 0x011B zero-audio delayed remoteNotification stops only reopen inside 1.0s...1.5s.
        #expect(!state.shouldReopenOnPhysicalStop(
            bridgeID: id,
            stopReason: .remoteNotification,
            localCloseRequested: false,
            hasReceivedAudio: false,
            allowsDelayedZeroAudioShortTap: true,
            at: 10.85
        ))
        #expect(state.shouldReopenOnPhysicalStop(
            bridgeID: id,
            stopReason: .remoteNotification,
            localCloseRequested: false,
            hasReceivedAudio: false,
            allowsDelayedZeroAudioShortTap: true,
            at: 11.00
        ))
        #expect(state.shouldReopenOnPhysicalStop(
            bridgeID: id,
            stopReason: .remoteNotification,
            localCloseRequested: false,
            hasReceivedAudio: false,
            allowsDelayedZeroAudioShortTap: true,
            at: 11.29
        ))
        #expect(!state.shouldReopenOnPhysicalStop(
            bridgeID: id,
            stopReason: .remoteNotification,
            localCloseRequested: false,
            hasReceivedAudio: true,
            allowsDelayedZeroAudioShortTap: true,
            at: 11.29
        ))
        #expect(!state.shouldReopenOnPhysicalStop(
            bridgeID: id,
            stopReason: .remoteNotification,
            localCloseRequested: false,
            hasReceivedAudio: false,
            allowsDelayedZeroAudioShortTap: true,
            at: 11.55
        ))
        #expect(!state.shouldReopenOnPhysicalStop(
            bridgeID: id,
            stopReason: .localStop,
            localCloseRequested: false,
            hasReceivedAudio: true,
            at: 10.25
        ))
        #expect(!state.shouldReopenOnPhysicalStop(
            bridgeID: id,
            stopReason: .remoteNotification,
            localCloseRequested: true,
            hasReceivedAudio: true,
            at: 10.25
        ))
        #expect(!state.shouldReopenOnPhysicalStop(
            bridgeID: otherID,
            stopReason: .remoteNotification,
            localCloseRequested: false,
            hasReceivedAudio: true,
            at: 10.25
        ))

        // While pressed, 0x08/0x04 must not be treated as a second-press stop.
        #expect(!state.shouldStopOnRemoteOpenRequest(bridgeID: id))
        #expect(!state.shouldStopOnRemoteAudioStart(
            bridgeID: id,
            interaction: 0x03,
            activeSessionID: 1,
            incomingSessionID: 2
        ))

        // Transition to awaitingReopen: 04 00 02 (0x0C response) is admitted; 04 03 02 or 0x08 stops.
        state.enterAwaitingReopen(bridgeID: id)
        #expect(state.isAwaitingReopen)
        #expect(state.shouldStopOnRemoteOpenRequest(bridgeID: id))
        #expect(!state.shouldStopOnRemoteAudioStart(
            bridgeID: id,
            interaction: 0x00,
            activeSessionID: 0,
            incomingSessionID: 0
        ))
        #expect(state.shouldStopOnRemoteAudioStart(
            bridgeID: id,
            interaction: 0x03,
            activeSessionID: 0,
            incomingSessionID: 1
        ))

        // Enter handsFreeActive: second press via 0x08, interaction=0x03, or new session ID stops.
        let deadlineGen = state.enterHandsFreeActive(bridgeID: id)
        #expect(deadlineGen != nil)
        #expect(!state.isAwaitingReopen)
        #expect(state.shouldStopOnRemoteOpenRequest(bridgeID: id))
        #expect(state.shouldStopOnRemoteAudioStart(
            bridgeID: id,
            interaction: 0x03,
            activeSessionID: 0,
            incomingSessionID: 0
        ))
        #expect(state.shouldStopOnRemoteAudioStart(
            bridgeID: id,
            interaction: 0x00,
            activeSessionID: 0,
            incomingSessionID: 1
        ))
        #expect(!state.shouldStopOnRemoteAudioStart(
            bridgeID: id,
            interaction: 0x00,
            activeSessionID: 0,
            incomingSessionID: 0
        ))

        // Closing keeps rejecting any trailing AUDIO_START.
        #expect(state.enterClosing(bridgeID: id) != nil)
        #expect(state.shouldStopOnRemoteAudioStart(
            bridgeID: id,
            interaction: 0x00,
            activeSessionID: 0,
            incomingSessionID: 0
        ))

        state.reset()
        #expect(!state.isActive)
        #expect(state.ownerBridgeID == nil)
    }

    @Test func voiceButtonModeDefaultsSmartToggleAndPersistsForChromecastOnly() throws {
        let defaults = EphemeralUserDefaults()

        let settings = AppSettings(defaults: defaults)
        let googleID = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        let xiaomiID = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)

        #expect(settings.voiceButtonMode(for: googleID) == .smartToggle)
        #expect(settings.voiceButtonMode(for: xiaomiID) == .holdToTalk)

        settings.setVoiceButtonMode(.holdToTalk, for: googleID)
        settings.setVoiceButtonMode(.smartToggle, for: xiaomiID)
        #expect(settings.voiceButtonMode(for: googleID) == .holdToTalk)
        #expect(settings.voiceButtonMode(for: xiaomiID) == .holdToTalk)

        let reloaded = AppSettings(defaults: defaults)
        #expect(reloaded.voiceButtonMode(for: googleID) == .holdToTalk)
        #expect(reloaded.remoteDeviceProfiles.first(where: { $0.id == googleID })?.voiceButtonMode == .holdToTalk)

        reloaded.setVoiceButtonMode(.smartToggle, for: googleID)
        #expect(reloaded.voiceButtonMode(for: googleID) == .smartToggle)
        #expect(reloaded.remoteDeviceProfiles.first(where: { $0.id == googleID })?.voiceButtonMode == nil)

        let localization = LocalizationStore(settings: reloaded)
        for key in [
            "connection.g9n9n.voice_button_mode.title",
            "connection.g9n9n.voice_button_mode.hold",
            "connection.g9n9n.voice_button_mode.smart_toggle",
            "connection.g9n9n.voice_button_mode.hold_help",
            "connection.g9n9n.voice_button_mode.smart_toggle_help",
        ] {
            localization.select(.english)
            let en = localization.text(key)
            localization.select(.simplifiedChinese)
            let zh = localization.text(key)
            #expect(en != key && zh != key && en != zh)
        }
    }

    /// `A3 / 26.5` (#370): ignores `0C 00`, answers `0C 01` with a reason-`0x03` AUDIO_START,
    /// and may repeat `04 03 02` without another physical press.
    @Test func captureModeFallbackReopensHandsFreeOnFirmware265AndClosesWithStreamZero() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        bridge.audioStallTimeout = nil
        defer {
            model.started = false
            bridge.stop()
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x37]))
        await flushAudio()
        clock.advance(to: 1_134)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        #expect(model.smartToggle.isAwaitingReopen)
        #expect(writtenCommands().isEmpty)

        clock.advance(to: 1_254)
        #expect(writtenCommands() == [Data([0x0C, 0x00])])

        // No answer to Playback mode: Capture mode is sent once after the fallback delay.
        clock.advance(to: 2_253)
        #expect(writtenCommands() == [Data([0x0C, 0x00])])
        clock.advance(to: 2_254)
        #expect(writtenCommands() == [Data([0x0C, 0x00]), Data([0x0C, 0x01])])

        // The answer carries reason 0x03 and a fresh id; it must reopen, not count as a second press.
        clock.advance(to: 2_300)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x38]))
        await flushAudio()
        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: bridge.deviceIdentifier!))
        #expect(model.isStreaming)
        #expect(keyEdges() == [true])
        // The learned answer is remembered for this remote so the next launch skips the fallback.
        #expect(model.settings.prefersCaptureModeMicrophoneOpen(forBluetoothIdentifier: bridge.deviceIdentifier))

        // Keepalive addresses the host-opened stream as 0x00.
        clock.advance(to: 12_300)
        #expect(writtenCommands().last == Data([0x0E, 0x00]))

        // A3 can repeat AUDIO_START without another physical press. Keep the Capture stream
        // until the remote's actual stop arrives; a real second press follows the same sequence.
        clock.advance(to: 13_000)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x39]))
        await flushAudio()
        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: bridge.deviceIdentifier!))
        #expect(model.isStreaming)
        #expect(writtenCommands().last != Data([0x0D, 0x39]))
        #expect(keyEdges() == [true])

        clock.advance(to: 13_140)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        #expect(!model.smartToggle.isActive)
        #expect(!model.isStreaming)
        #expect(keyEdges() == [true, false])

        // Later host opens on the same connection go straight to Capture mode without a fallback,
        // and the host-opened stream is closed with 0x00.
        let beforeReopen = writtenCommands().count
        clock.advance(to: 20_000)
        #expect(bridge.requestMicrophoneOpen())
        clock.advance(to: 20_050)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x3A]))
        await flushAudio()
        #expect(bridge.streaming)
        clock.advance(to: 22_000)
        #expect(Array(writtenCommands().dropFirst(beforeReopen)) == [Data([0x0C, 0x01])])
        #expect(bridge.requestMicrophoneClose())
        #expect(writtenCommands().last == Data([0x0D, 0x00]))
    }

    /// A remote that already answered Capture mode opens straight into it on the next launch:
    /// no unanswered Playback attempt, no 1 s silent gap between the start tap and the audio.
    @Test func rememberedCaptureModeSkipsPlaybackFallbackOnFirstReopen() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle, tapModeEnabled: true)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        defer {
            model.started = false
            bridge.stop()
        }
        let identifier = try #require(bridge.deviceIdentifier)
        model.settings.setPrefersCaptureModeMicrophoneOpen(true, forBluetoothIdentifier: identifier)
        #expect(model.settings.prefersCaptureModeMicrophoneOpen(forBluetoothIdentifier: identifier))

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x37]))
        await flushAudio()
        clock.advance(to: 1_134)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()

        // MIC_OPEN goes out in Capture mode immediately; no fallback is armed.
        clock.advance(to: 1_254)
        #expect(writtenCommands() == [Data([0x0C, 0x01])])
        clock.advance(to: 2_300)
        #expect(writtenCommands() == [Data([0x0C, 0x01])])
        #expect(keyEdges() == [true, false])

        clock.advance(to: 2_320)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x38]))
        await flushAudio()
        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: identifier))
        #expect(model.isStreaming)

        // A repeated AUDIO_START is a continuation, not a second press, on the first session too.
        clock.advance(to: 3_000)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x39]))
        await flushAudio()
        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: identifier))
        #expect(writtenCommands() == [Data([0x0C, 0x01])])
        clock.advance(to: 3_140)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        clock.advance(to: 3_700)
        #expect(!model.smartToggle.isActive)
        #expect(keyEdges() == [true, false, true, false])

        // The preference survives a profile save/load cycle.
        let encoded = try JSONEncoder().encode(model.settings.remoteDeviceProfiles)
        let decoded = try JSONDecoder().decode([RemoteDeviceProfile].self, from: encoded)
        #expect(decoded.first { $0.bluetoothIdentifier == identifier }?.prefersCaptureModeMicrophoneOpen == true)
    }

    /// windows#122: A3 / 26.5 answers the capture-mode `0C 01` fallback with reason `0x03`
    /// asynchronously. Early samples were 40–70 ms, but community logs show 282 ms and even
    /// 1489 ms. A too-short answer window misclassifies that late answer as a physical second
    /// press: the host abandons the stream while the remote enters hands-free (stuck light).
    @Test(arguments: [282, 1_489])
    func delayedCaptureModeAnswerStillReopensHandsFree(answerDelayMs: Int) async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        defer {
            model.started = false
            bridge.stop()
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x37]))
        await flushAudio()
        clock.advance(to: 1_134)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        #expect(model.smartToggle.isAwaitingReopen)
        #expect(writtenCommands().isEmpty)

        clock.advance(to: 1_254)
        #expect(writtenCommands() == [Data([0x0C, 0x00])])

        // Capture-mode fallback is sent 1 s after the unanswered playback-mode open.
        clock.advance(to: 2_254)
        #expect(writtenCommands() == [Data([0x0C, 0x00]), Data([0x0C, 0x01])])

        // The reason-0x03 answer arrives after the old 250 ms window but within 1.5 s.
        clock.advance(to: 2_254 + UInt64(answerDelayMs))
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x38]))
        await flushAudio()

        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: bridge.deviceIdentifier!))
        #expect(model.isStreaming)
        #expect(keyEdges() == [true])
        // No MIC_CLOSE: the late answer was credited to the open, not treated as a second press.
        #expect(writtenCommands() == [Data([0x0C, 0x00]), Data([0x0C, 0x01])])
    }

    /// PR #547 re-review: when Capture Mode audio arrives before the delayed `04 03 02 XX`
    /// `AUDIO_START` notification (observed at 70 ms, 282 ms, and 1489 ms on A3 / 26.5),
    /// the delayed `AUDIO_START` must still confirm the implicit stream, stay in hands-free
    /// without sending `MIC_CLOSE`, and learn/persist `prefersCaptureModeMicrophoneOpen`.
    @Test(arguments: [70, 282, 1_489])
    func delayedCaptureModeAnswerAfterImplicitAudioConfirmsAndLearnsPreference(answerDelayMs: Int) async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        defer {
            model.started = false
            bridge.stop()
        }
        let bridgeID = try #require(bridge.deviceIdentifier)

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x37]))
        await flushAudio()
        clock.advance(to: 1_134)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        #expect(model.smartToggle.isAwaitingReopen)
        #expect(writtenCommands().isEmpty)

        clock.advance(to: 1_254)
        #expect(writtenCommands() == [Data([0x0C, 0x00])])

        // Capture-mode fallback is sent 1 s after the unanswered playback-mode open.
        clock.advance(to: 2_254)
        #expect(writtenCommands() == [Data([0x0C, 0x00]), Data([0x0C, 0x01])])

        // Audio packet arrives before AUDIO_START -> implicit stream start.
        clock.advance(to: 2_274)
        bridge.handleAudio(Data(repeating: 0x55, count: 20))
        await flushAudio()
        #expect(bridge.streaming)
        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: bridgeID))

        // Delayed 0x03 AUDIO_START arrives at answerDelayMs after 0C 01 (within 1.5 s window).
        clock.advance(to: 2_254 + UInt64(answerDelayMs))
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x38]))
        await flushAudio()

        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: bridgeID))
        #expect(model.isStreaming)
        #expect(keyEdges() == [true])
        #expect(writtenCommands() == [Data([0x0C, 0x00]), Data([0x0C, 0x01])])
        #expect(bridge.prefersCaptureModeMicrophoneOpen)
        #expect(model.settings.prefersCaptureModeMicrophoneOpen(forBluetoothIdentifier: bridgeID))
        #expect(bridge.hostMicrophoneOpenSentAt == nil)
        #expect(bridge.sessionID == 0x38)

        // Closing the host-opened stream still addresses stream 0x00, not 0x38.
        #expect(bridge.requestMicrophoneClose())
        #expect(writtenCommands() == [Data([0x0C, 0x00]), Data([0x0C, 0x01]), Data([0x0D, 0x00])])
    }

    /// PR #547 re-review P2: when an implicit Capture Mode hands-free stream is stopped locally
    /// by another HID button before its `AUDIO_START` arrives, a delayed `04 03 02 XX` reply
    /// (282 ms or 1489 ms) must be rejected as an answer to the cancelled open rather than
    /// restarting voice, while the 230 ms control-first case stops cleanly and a subsequent
    /// real user voice press still works.
    @Test(arguments: [230, 282, 1_489])
    func localStopDuringImplicitCaptureStreamSuppressesDelayedAudioStartAndAllowsNextPress(
        audioStartDelayMs: Int
    ) async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        defer {
            model.started = false
            bridge.stop()
        }
        let bridgeID = try #require(bridge.deviceIdentifier)
        model.settings.setPrefersCaptureModeMicrophoneOpen(true, forBluetoothIdentifier: bridgeID)

        // Short tap -> release -> 120 ms settle -> Capture Mode MIC_OPEN [0C 01] at 1_254.
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x37]))
        await flushAudio()
        clock.advance(to: 1_134)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        clock.advance(to: 1_254)
        #expect(writtenCommands() == [Data([0x0C, 0x01])])

        let openTime: UInt64 = 1_254
        // +220 ms: first audio packet arrives -> implicit handsFreeActive.
        clock.advance(to: openTime + 220)
        bridge.handleAudio(Data(repeating: 0x55, count: 20))
        await flushAudio()
        #expect(bridge.streaming)
        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: bridgeID))

        if audioStartDelayMs < 250 {
            // Control-first baseline: AUDIO_START arrives at +230 ms before HID button stop.
            clock.advance(to: openTime + UInt64(audioStartDelayMs))
            bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x38]))
            await flushAudio()
            #expect(bridge.streaming)

            clock.advance(to: openTime + 250)
            model.stopG9N9NHandsFreeOnHIDButton(profileID: nil, button: .up)
            await flushAudio()

            #expect(!bridge.streaming)
            #expect(!model.isStreaming)
            #expect(!model.smartToggle.isActive)
            #expect(keyEdges() == [true, false])
            #expect(writtenCommands() == [Data([0x0C, 0x01]), Data([0x0D, 0x00])])
        } else {
            // +250 ms: user presses Up HID button to stop hands-free before AUDIO_START arrives.
            clock.advance(to: openTime + 250)
            model.stopG9N9NHandsFreeOnHIDButton(profileID: nil, button: .up)
            await flushAudio()
            #expect(!bridge.streaming)
            #expect(!model.isStreaming)
            #expect(!model.smartToggle.isActive)
            #expect(keyEdges() == [true, false])

            // Delayed AUDIO_START arrives at +282 ms or +1489 ms: must be ignored & closed, never restart.
            clock.advance(to: openTime + UInt64(audioStartDelayMs))
            bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x38]))
            await flushAudio()
            #expect(!bridge.streaming)
            #expect(!model.isStreaming)
            #expect(!model.smartToggle.isActive)
            #expect(keyEdges() == [true, false])
            #expect(writtenCommands() == [Data([0x0C, 0x01]), Data([0x0D, 0x00]), Data([0x0D, 0x00])])
        }

        // Subsequent real user voice press starts a fresh session cleanly without being blocked.
        clock.advance(to: openTime + UInt64(max(audioStartDelayMs, 250)) + 200)
        reReadyVirtualAudioOutput(for: model)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x39]))
        await flushAudio()
        #expect(bridge.streaming)
        #expect(model.isStreaming)
        #expect(keyEdges() == [true, false, true])
    }

    /// PR #547 re-review P2: when an external virtual mic client stops an implicit Capture Mode
    /// hands-free stream before its `AUDIO_START` arrives, the delayed `04 03 02 XX` must not
    /// restart voice or emit an extra tap.
    @Test(arguments: [550, 1_489])
    func virtualMicClientStopDuringImplicitCaptureStreamSuppressesDelayedAudioStart(
        audioStartDelayMs: Int
    ) async throws {
        let fixture = try makeSmartToggleFixture(
            voiceButtonMode: .smartToggle,
            tapModeEnabled: true
        )
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        defer {
            model.started = false
            bridge.stop()
        }
        let bridgeID = try #require(bridge.deviceIdentifier)
        model.settings.setPrefersCaptureModeMicrophoneOpen(true, forBluetoothIdentifier: bridgeID)
        var virtualMicClientRunning = true
        model.companionInputRunningOverride = { virtualMicClientRunning }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x41]))
        await flushAudio()
        clock.advance(to: 1_100)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        clock.advance(to: 1_220)
        #expect(writtenCommands() == [Data([0x0C, 0x01])])

        let openTime: UInt64 = 1_220
        // +220 ms (past 300 ms stop cooldown and tap pulse): audio arrives before AUDIO_START -> implicit handsFreeActive.
        clock.advance(to: openTime + 220)
        bridge.handleAudio(Data(repeating: 0x55, count: 20))
        await flushAudio()
        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: bridgeID))
        #expect(keyEdges() == [true, false])

        // Virtual mic client observed active, then stops -> 250 ms debounce triggers stopStreamLocally().
        model.handleVirtualMicInputRunningChanged(true)
        virtualMicClientRunning = false
        model.handleVirtualMicInputRunningChanged(false)
        clock.advance(to: openTime + 480)
        await flushAudio()
        #expect(!bridge.streaming)
        #expect(!model.isStreaming)
        #expect(!model.smartToggle.isActive)
        #expect(keyEdges() == [true, false])

        // Delayed AUDIO_START arrives after virtual-mic stop: must not restart or emit extra tap.
        clock.advance(to: openTime + UInt64(audioStartDelayMs))
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x42]))
        await flushAudio()
        #expect(!bridge.streaming)
        #expect(!model.isStreaming)
        #expect(!model.smartToggle.isActive)
        #expect(keyEdges() == [true, false])
        #expect(writtenCommands() == [Data([0x0C, 0x01]), Data([0x0D, 0x00]), Data([0x0D, 0x00])])
    }

    @Test func localStopImplicitStreamThenCloseAckAllowsImmediateNextUserPress() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        defer {
            model.started = false
            bridge.stop()
        }
        let bridgeID = try #require(bridge.deviceIdentifier)
        model.settings.setPrefersCaptureModeMicrophoneOpen(true, forBluetoothIdentifier: bridgeID)

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x51]))
        await flushAudio()
        clock.advance(to: 1_134)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        clock.advance(to: 1_254)
        #expect(writtenCommands() == [Data([0x0C, 0x01])])

        // Implicit audio start, then HID stop before AUDIO_START arrives.
        clock.advance(to: 1_474)
        bridge.handleAudio(Data(repeating: 0x55, count: 20))
        await flushAudio()
        clock.advance(to: 1_504)
        model.stopG9N9NHandsFreeOnHIDButton(profileID: nil, button: .up)
        await flushAudio()
        #expect(!bridge.streaming)
        #expect(keyEdges() == [true, false])

        // Remote acknowledges MIC_CLOSE with 00 00 (no delayed AUDIO_START arrives).
        clock.advance(to: 1_550)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x00]))
        await flushAudio()

        // User immediately initiates a new voice press 200 ms later (still within 2 s window).
        clock.advance(to: 1_750)
        reReadyVirtualAudioOutput(for: model)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x52]))
        await flushAudio()
        #expect(bridge.streaming)
        #expect(model.isStreaming)
        #expect(keyEdges() == [true, false, true])
    }

    @Test func playbackModeAnswerCancelsCaptureModeFallback() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, _) = fixture
        bridge.audioStallTimeout = nil
        defer {
            model.started = false
            bridge.stop()
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x01]))
        await flushAudio()
        clock.advance(to: 1_200)
        bridge.simulateControlPacketForTesting(Data([0x00]))
        await flushAudio()
        clock.advance(to: 1_320)
        clock.advance(to: 1_346)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()
        clock.advance(to: 5_000)
        #expect(writtenCommands() == [Data([0x0C, 0x00])])
        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: bridge.deviceIdentifier!))
    }

    @Test func shortTapReopensHandsFreeAndSecondPress0x08StopsCleanly() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        bridge.audioStallTimeout = nil
        defer {
            model.started = false
            bridge.stop()
        }

        // 1. First physical press: 0x04 03 02 01 starts session and holds voice key down once.
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x01]))
        await flushAudio()
        #expect(model.isStreaming)
        #expect(model.voiceSession.isActive)
        #expect(model.voiceKeyLatch.isHeld)
        #expect(keyEdges() == [true])

        // 2. Quick release at +250ms (< 0.7s): 0x00 does NOT release key or stop dictation; schedules 0x0C 00 after settle delay.
        clock.advance(to: 1_250)
        bridge.simulateControlPacketForTesting(Data([0x00]))
        await flushAudio()
        #expect(model.smartToggle.isAwaitingReopen)
        #expect(model.isStreaming)
        #expect(model.shouldKeepVirtualAudioActive)
        #expect(model.voiceKeyLatch.isHeld)
        #expect(keyEdges() == [true])
        #expect(writtenCommands().isEmpty)

        clock.advance(to: 1_370)
        #expect(writtenCommands() == [Data([0x0C, 0x00])])

        // 3. Hardware responds with 04 00 02 00: enters handsFreeActive without re-pressing key.
        clock.advance(to: 1_400)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()
        guard case .handsFreeActive = model.smartToggle.phase else {
            Issue.record("Expected handsFreeActive phase after reopen")
            return
        }
        #expect(model.voiceSession.isActive)
        #expect(model.isStreaming)
        #expect(keyEdges() == [true])

        // 4. Second press sends 0x08 -> Host sends 0x0D 00 -> remote confirms 0x00 -> clean stop.
        clock.advance(to: 5_000)
        bridge.simulateControlPacketForTesting(Data([0x08]))
        guard case .closing = model.smartToggle.phase else {
            Issue.record("Expected closing phase after second press")
            return
        }
        #expect(writtenCommands() == [Data([0x0C, 0x00]), Data([0x0D, 0x00])])

        bridge.simulateControlPacketForTesting(Data([0x00]))
        await flushAudio()
        #expect(!model.smartToggle.isActive)
        #expect(!model.voiceSession.isActive)
        #expect(!model.isStreaming)
        #expect(!model.voiceKeyLatch.isHeld)
        #expect(!model.shouldKeepVirtualAudioActive)
        #expect(keyEdges() == [true, false])
    }

    /// Regression for #551 (`A0 / 26.7-GLOBAL`, 2026-12-26 12:01:34Z): after a host-closed hands-free
    /// round the remote reports the next press only as `0x08`, so the stream is opened by the host
    /// `MIC_OPEN` and has no release. The following `0x08` must close it; leaving `0x08` unanswered
    /// makes the firmware report `0C 01 0F` about 3 s later and drops the connection.
    @Test(arguments: [false, true])
    func onRequestPressAfterHostClosedRoundStopsOnNextPress(tapModeEnabled: Bool) async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle, tapModeEnabled: tapModeEnabled)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        bridge.audioStallTimeout = nil
        defer {
            model.started = false
            bridge.stop()
        }
        let bridgeID = try #require(bridge.deviceIdentifier)
        let open = Data([0x0C, 0x00])
        let close = Data([0x0D, 0x00])
        let roundEdges = tapModeEnabled ? [true, false, true, false] : [true, false]

        // Round 1: 04 03 press, short release, host reopen, then 0x08 closes.
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x19]))
        await flushAudio()
        clock.advance(to: 1_146)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        clock.advance(to: 1_656)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()
        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: bridgeID))
        clock.advance(to: 8_691)
        bridge.simulateControlPacketForTesting(Data([0x08]))
        clock.advance(to: 9_126)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x00]))
        await flushAudio()
        clock.advance(to: 10_000)
        #expect(!model.smartToggle.isActive)
        #expect(writtenCommands() == [open, close])
        #expect(keyEdges() == roundEdges)

        // Rounds 2 and 3: every press arrives only as 0x08.
        for (round, start) in [(2, UInt64(10_746)), (3, UInt64(20_746))] {
            reReadyVirtualAudioOutput(for: model)
            clock.advance(to: start)
            bridge.simulateControlPacketForTesting(Data([0x08]))
            clock.advance(to: start + 30)
            bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
            await flushAudio()
            #expect(model.isStreaming)
            #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: bridgeID))

            clock.advance(to: start + 3_061)
            bridge.simulateControlPacketForTesting(Data([0x08]))
            #expect(model.smartToggle.phase == .closing(bridgeID: bridgeID))
            clock.advance(to: start + 3_496)
            bridge.simulateControlPacketForTesting(Data([0x00, 0x00]))
            await flushAudio()
            clock.advance(to: start + 4_500)
            #expect(!model.smartToggle.isActive)
            #expect(!model.isStreaming)
            #expect(writtenCommands() == Array(repeating: [open, close], count: round).flatMap { $0 })
            #expect(keyEdges() == Array(repeating: roundEdges, count: round).flatMap { $0 })
        }
    }

    /// An on-request session is hands-free from the start, so the auto-stop limit and the
    /// voice tool closing `Remote Buddy Mic` must end it like any other hands-free session.
    @Test func onRequestSessionArmsHandsFreeSafeguards() async throws {
        let timeoutFixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (timeoutModel, timeoutBridge, timeoutClock, flushTimeout, _, timeoutCommands, _) = timeoutFixture
        timeoutBridge.audioStallTimeout = nil
        timeoutModel.settings.voiceAutoStopDuration = .threeMinutes
        defer {
            timeoutModel.started = false
            timeoutBridge.stop()
        }
        let timeoutBridgeID = try #require(timeoutBridge.deviceIdentifier)
        timeoutBridge.simulateControlPacketForTesting(Data([0x08]))
        timeoutClock.advance(to: 1_030)
        timeoutBridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushTimeout()
        timeoutClock.advance(to: 181_030)
        #expect(timeoutModel.smartToggle.phase == .closing(bridgeID: timeoutBridgeID))
        #expect(timeoutCommands().last == Data([0x0D, 0x00]))

        let clientFixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle, tapModeEnabled: true)
        let (clientModel, clientBridge, clientClock, flushClient, _, clientCommands, clientKeyEdges) = clientFixture
        clientBridge.audioStallTimeout = nil
        defer {
            clientModel.started = false
            clientBridge.stop()
        }
        var virtualMicClientRunning = false
        clientModel.companionInputRunningOverride = { virtualMicClientRunning }
        clientBridge.simulateControlPacketForTesting(Data([0x08]))
        clientClock.advance(to: 1_030)
        clientBridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushClient()
        clientClock.advance(to: 1_500)
        #expect(clientKeyEdges() == [true, false])
        virtualMicClientRunning = true
        clientModel.handleVirtualMicInputRunningChanged(true)
        clientClock.advance(to: 3_000)
        virtualMicClientRunning = false
        clientModel.handleVirtualMicInputRunningChanged(false)
        clientClock.advance(to: 3_260)
        await flushClient()
        clientClock.advance(to: 4_000)
        #expect(!clientModel.smartToggle.isActive)
        #expect(!clientModel.isStreaming)
        #expect(clientCommands().last == Data([0x0D, 0x00]))
        #expect(clientKeyEdges() == [true, false])
    }

    @Test func onRequestStateMachineTransitionsAndClearsPressTiming() {
        let id = UUID()

        var state = G9N9NSmartToggleState()
        state.beginOnRequestPress(bridgeID: id, at: 10.0)
        #expect(state.phase == .handsFreeActive(bridgeID: id))
        #expect(state.shouldStopOnRemoteOpenRequest(bridgeID: id))
        #expect(state.shouldStopOnRemoteAudioStart(
            bridgeID: id,
            interaction: 0x03,
            activeSessionID: 0,
            incomingSessionID: 1
        ))
        #expect(state.shouldReopenOnPhysicalStop(
            bridgeID: id,
            stopReason: .remoteNotification,
            localCloseRequested: false,
            hasReceivedAudio: true,
            at: 10.5
        ))
        #expect(!state.shouldReopenOnPhysicalStop(
            bridgeID: id,
            stopReason: .remoteNotification,
            localCloseRequested: false,
            hasReceivedAudio: true,
            at: 10.75
        ))

        state.enterAwaitingReopen(bridgeID: id)
        #expect(state.enterHandsFreeActive(bridgeID: id) != nil)
        #expect(!state.shouldReopenOnPhysicalStop(
            bridgeID: id,
            stopReason: .remoteNotification,
            localCloseRequested: false,
            hasReceivedAudio: true,
            at: 10.5
        ))

        var onReqPrep = G9N9NSmartToggleState()
        onReqPrep.beginOnRequestPress(bridgeID: id, at: 10.0)
        let onReqPrepRecorded = onReqPrep.recordShortReleaseDuringPreparation(
            bridgeID: id,
            stopReason: .remoteNotification,
            localCloseRequested: false,
            hasReceivedAudio: true,
            at: 10.2
        )
        #expect(onReqPrepRecorded)
        var physPrep = G9N9NSmartToggleState()
        physPrep.beginPhysicalPress(bridgeID: id, at: 10.0)
        let physPrepRecorded = physPrep.recordShortReleaseDuringPreparation(
            bridgeID: id,
            stopReason: .remoteNotification,
            localCloseRequested: false,
            hasReceivedAudio: true,
            at: 10.2
        )
        #expect(physPrepRecorded)
        #expect(onReqPrep == physPrep)

        var onReqClosing = G9N9NSmartToggleState()
        onReqClosing.beginOnRequestPress(bridgeID: id, at: 10.0)
        #expect(onReqClosing.enterClosing(bridgeID: id) != nil)
        var physClosing = G9N9NSmartToggleState()
        physClosing.beginPhysicalPress(bridgeID: id, at: 10.0)
        let physClosingRecorded = physClosing.recordShortReleaseDuringPreparation(
            bridgeID: id,
            stopReason: .remoteNotification,
            localCloseRequested: false,
            hasReceivedAudio: true,
            at: 10.2
        )
        #expect(physClosingRecorded)
        #expect(physClosing.enterClosing(bridgeID: id) != nil)
        #expect(onReqClosing == physClosing)
    }

    @Test func onRequestShortReleaseDuringPendingAudioConfigClearsHandsFreeMonitoringAndReopens() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle, tapModeEnabled: true)
        let (model, bridge, clock, flushAudio, _, writtenCommands, _) = fixture
        bridge.audioStallTimeout = nil
        defer {
            model.started = false
            bridge.stop()
        }
        let bridgeID = try #require(bridge.deviceIdentifier)

        bridge.simulateControlPacketForTesting(Data([0x08]))
        clock.advance(to: 1_030)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x01]))
        await flushAudio()
        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: bridgeID))
        #expect(model.smartToggle.deadlineTimer != nil)
        #expect(model.smartToggle.silenceNoticeTimer != nil)
        #expect(model.smartToggle.handsFreeEnteredAt != nil)

        // Keep pendingStart active as if virtual audio output were still configuring when 00 02 arrives.
        model.voiceSession.pendingStart.begin(for: bridgeID)
        clock.advance(to: 1_230)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        #expect(model.smartToggle.state.isAwaitingReopenWithPendingPreparationRelease)
        #expect(model.smartToggle.deadlineTimer == nil)
        #expect(model.smartToggle.silenceNoticeTimer == nil)
        #expect(model.smartToggle.handsFreeEnteredAt == nil)

        model.voiceSession.pendingStart.cancel(ifOwnedBy: bridgeID)
        model.enterG9N9NSmartToggleAwaitingReopen(bridge: bridge, identifier: bridgeID)
        #expect(model.smartToggle.isAwaitingReopen)
        clock.advance(to: 1_350)
        #expect(writtenCommands() == [Data([0x0C, 0x00]), Data([0x0C, 0x00])])

        clock.advance(to: 1_380)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()
        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: bridgeID))

        clock.advance(to: 3_000)
        bridge.simulateControlPacketForTesting(Data([0x08]))
        #expect(model.smartToggle.phase == .closing(bridgeID: bridgeID))
        #expect(writtenCommands().last == Data([0x0D, 0x00]))
        clock.advance(to: 3_050)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x00]))
        await flushAudio()
        #expect(!model.smartToggle.isActive)
        #expect(!model.isStreaming)
    }

    @Test func onRequestCaptureModeFastSecondPressStopsInsteadOfReopening() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle, tapModeEnabled: true)
        let (model, bridge, clock, flushAudio, _, writtenCommands, _) = fixture
        bridge.audioStallTimeout = nil
        bridge.prefersCaptureModeMicrophoneOpen = true
        defer {
            model.started = false
            bridge.stop()
        }
        let bridgeID = try #require(bridge.deviceIdentifier)

        bridge.simulateControlPacketForTesting(Data([0x08]))
        #expect(writtenCommands() == [Data([0x0C, 0x01])])
        clock.advance(to: 1_030)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x01]))
        await flushAudio()
        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: bridgeID))
        #expect(model.isStreaming)

        // Fast second tap (capture_continuation) + release within < 0.7s of start must stop, not reopen.
        clock.advance(to: 1_300)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x02]))
        await flushAudio()
        clock.advance(to: 1_450)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        clock.advance(to: 2_000)
        #expect(!model.smartToggle.isActive)
        #expect(!model.isStreaming)
        #expect(writtenCommands() == [Data([0x0C, 0x01])])
    }

    @Test func onRequestImplicitAudioRaceEntersHandsFreeAndStopsOnNextPress() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, _) = fixture
        bridge.audioStallTimeout = nil
        defer {
            model.started = false
            bridge.stop()
        }
        let bridgeID = try #require(bridge.deviceIdentifier)

        bridge.simulateControlPacketForTesting(Data([0x08]))
        #expect(writtenCommands() == [Data([0x0C, 0x00])])
        clock.advance(to: 1_020)
        bridge.handleAudio(Data(repeating: 0x55, count: 160))
        await flushAudio()
        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: bridgeID))
        #expect(model.isStreaming)

        clock.advance(to: 1_040)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()
        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: bridgeID))

        clock.advance(to: 3_000)
        bridge.simulateControlPacketForTesting(Data([0x08]))
        #expect(model.smartToggle.phase == .closing(bridgeID: bridgeID))
        #expect(writtenCommands() == [Data([0x0C, 0x00]), Data([0x0D, 0x00])])
        clock.advance(to: 3_050)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x00]))
        await flushAudio()
        #expect(!model.smartToggle.isActive)
        #expect(!model.isStreaming)
    }

    @Test func secondPressAudioStart040302ClosesSessionInsteadOfReplacingStream() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        bridge.audioStallTimeout = nil
        defer {
            model.started = false
            bridge.stop()
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x01]))
        await flushAudio()
        #expect(model.isStreaming)
        #expect(model.smartToggle.isActive)
        clock.advance(to: 1_200)
        bridge.simulateControlPacketForTesting(Data([0x00]))
        await flushAudio()
        #expect(model.smartToggle.isAwaitingReopen)
        clock.advance(to: 1_350)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()
        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: bridge.deviceIdentifier!))
        guard case .handsFreeActive = model.smartToggle.phase else {
            Issue.record("Expected handsFreeActive phase")
            return
        }

        // Second physical press sends 04 03 02 02 directly -> must send MIC_CLOSE (0x0D 02), NOT replace stream.
        clock.advance(to: 4_000)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x02]))
        guard case .closing = model.smartToggle.phase else {
            Issue.record("Expected closing phase")
            return
        }
        #expect(writtenCommands() == [Data([0x0C, 0x00]), Data([0x0D, 0x02])])
        #expect(keyEdges() == [true])

        // Releasing 2nd press sends 0x00 -> completes stop without reopening again.
        clock.advance(to: 4_180)
        bridge.simulateControlPacketForTesting(Data([0x00]))
        await flushAudio()
        #expect(!model.smartToggle.isActive)
        #expect(!model.isStreaming)
        #expect(writtenCommands() == [Data([0x0C, 0x00]), Data([0x0D, 0x02])])
        #expect(keyEdges() == [true, false])
    }

    @Test func longHoldInSmartToggleModeStopsOnReleaseWithoutReopening() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        defer {
            model.started = false
            bridge.stop()
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x01]))
        await flushAudio()
        #expect(keyEdges() == [true])

        // Hold for 850ms (>= 0.7s) on standard G9N9N without injected audio then release: must stop.
        clock.advance(to: 1_850)
        bridge.simulateControlPacketForTesting(Data([0x00]))
        await flushAudio()

        #expect(writtenCommands().isEmpty)
        #expect(!model.smartToggle.isActive)
        #expect(!model.voiceSession.isActive)
        #expect(!model.isStreaming)
        #expect(keyEdges() == [true, false])
    }

    @Test func shortTapInHoldToTalkModeDoesNotReopen() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .holdToTalk)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        defer {
            model.started = false
            bridge.stop()
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x01]))
        await flushAudio()
        clock.advance(to: 1_200)
        bridge.simulateControlPacketForTesting(Data([0x00]))
        await flushAudio()

        #expect(writtenCommands().isEmpty)
        #expect(!model.smartToggle.isActive)
        #expect(!model.isStreaming)
        #expect(keyEdges() == [true, false])
    }

    @Test func secondPressWhileAwaitingReopenCancelsAndRejectsLateAudioStart() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        defer {
            model.started = false
            bridge.stop()
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x01]))
        await flushAudio()
        clock.advance(to: 1_200)
        bridge.simulateControlPacketForTesting(Data([0x00]))
        await flushAudio()
        #expect(model.smartToggle.isAwaitingReopen)
        clock.advance(to: 1_320)
        #expect(writtenCommands() == [Data([0x0C, 0x00])])

        // Second press 0x08 arrives before 04 00 02: immediately stops session and sends 0x0D 01.
        clock.advance(to: 1_340)
        bridge.simulateControlPacketForTesting(Data([0x08]))
        #expect(!model.smartToggle.isActive)
        #expect(!model.isStreaming)
        #expect(keyEdges() == [true, false])
        #expect(writtenCommands() == [Data([0x0C, 0x00]), Data([0x0D, 0x01])])

        // Late 04 00 02 00 from the cancelled 0x0C open must be rejected & closed without restarting.
        clock.advance(to: 1_370)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()
        #expect(!model.isStreaming)
        #expect(keyEdges() == [true, false])
        #expect(writtenCommands() == [Data([0x0C, 0x00]), Data([0x0D, 0x01]), Data([0x0D, 0x00])])
    }

    @Test func smartToggleWorksWithTapModeVoiceToolsAcrossReopenAndStop() async throws {
        let fixture = try makeSmartToggleFixture(
            voiceButtonMode: .smartToggle,
            tapModeEnabled: true
        )
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        defer {
            model.started = false
            bridge.stop()
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x01]))
        await flushAudio()
        clock.advance(to: 1_300)
        #expect(keyEdges() == [true, false])

        // Quick tap release reopens without sending stop tap yet.
        bridge.simulateControlPacketForTesting(Data([0x00]))
        await flushAudio()
        #expect(model.smartToggle.isAwaitingReopen)
        #expect(writtenCommands().isEmpty)
        #expect(keyEdges() == [true, false])

        clock.advance(to: 1_420)
        #expect(writtenCommands() == [Data([0x0C, 0x00])])

        // Hands-free reopen succeeds without sending a duplicate start tap.
        clock.advance(to: 1_450)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()
        clock.advance(to: 1_600)
        #expect(keyEdges() == [true, false])

        // Second press stops and sends the single stop tap pulse.
        bridge.simulateControlPacketForTesting(Data([0x08]))
        bridge.simulateControlPacketForTesting(Data([0x00]))
        await flushAudio()
        clock.advance(to: 2_000)
        #expect(!model.isStreaming)
        #expect(keyEdges() == [true, false, true, false])
    }

    @Test func disconnectDuringHandsFreeStopsCleanlyWithoutAutoReopeningAfterReconnect() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        defer {
            model.started = false
            bridge.stop()
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x01]))
        await flushAudio()
        #expect(model.isStreaming)
        #expect(model.smartToggle.isActive)
        clock.advance(to: 1_200)
        bridge.simulateControlPacketForTesting(Data([0x00]))
        await flushAudio()
        #expect(model.smartToggle.isAwaitingReopen)
        clock.advance(to: 1_350)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()
        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: bridge.deviceIdentifier!))

        let commandsBeforeDisconnect = writtenCommands().count
        bridge.prefersCaptureModeMicrophoneOpen = true
        model.bluetoothBridge(bridge, didChange: .reconnecting)
        #expect(!model.smartToggle.isActive)
        #expect(!model.voiceSession.isActive)
        #expect(!model.isStreaming)
        #expect(keyEdges() == [true, false])

        // Reconnect succeeds -> stays idle without auto-sending MIC_OPEN or auto-starting dictation.
        bridge.resetSession(reason: .disconnected)
        bridge.lifecycle = .ready(1)
        bridge.capabilities = ATVVCapabilities(
            version: 0x0100, codecs: 2, interaction: 3,
            frameSize: 240, selectedCodec: 2, sampleRate: 16_000
        )
        bridge.capabilitiesConfirmed = true
        model.bluetoothBridge(bridge, didChange: .ready("Chromecast Remote"))
        #expect(!model.smartToggle.isActive)
        #expect(!model.smartToggle.isAwaitingReopen)
        #expect(writtenCommands().count == commandsBeforeDisconnect)
        #expect(keyEdges() == [true, false])
    }

    @Test func holdDurationUsesProtocolStartTimestampAcrossDelayedStartDelivery() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        defer {
            model.started = false
            bridge.stop()
        }

        // Physical press starts at 1_000, but audio/HID start delivery completes 500ms later.
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x01]))
        clock.advance(to: 1_500)
        await flushAudio()
        #expect(model.isStreaming)

        // Release at 1_750 (750ms after 0x04, only 250ms after didStartVoice): must stop as long hold.
        clock.advance(to: 1_750)
        bridge.simulateControlPacketForTesting(Data([0x00]))
        await flushAudio()

        #expect(writtenCommands().isEmpty)
        #expect(!model.smartToggle.isActive)
        #expect(!model.isStreaming)
        #expect(keyEdges() == [true, false])
    }

    @Test func zeroAudioDelayedStopOn011BWithinWindowReopensHandsFree() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        bridge.deviceInformation.hidVersion = 0x011B
        defer {
            model.started = false
            bridge.stop()
        }

        // Compatible 0x011B short tap emits 0x04, produces zero audio frames, and stops at ~1.29s.
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x01]))
        await flushAudio()
        clock.advance(to: 2_290)
        bridge.simulateControlPacketForTesting(Data([0x00]))
        await flushAudio()

        #expect(model.smartToggle.isAwaitingReopen)
        #expect(writtenCommands().isEmpty)
        #expect(model.voiceKeyLatch.isHeld)
        #expect(keyEdges() == [true])

        clock.advance(to: 2_410)
        #expect(writtenCommands() == [Data([0x0C, 0x00])])

        clock.advance(to: 2_440)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()
        guard case .handsFreeActive = model.smartToggle.phase else {
            Issue.record("Expected handsFreeActive phase after zero-audio delayed reopen")
            return
        }
        #expect(model.voiceSession.isActive)
        #expect(model.isStreaming)
    }

    @Test(arguments: [850, 1_550])
    func zeroAudioHoldOutside011BDelayedWindowStopsWithoutReopening(durationMs: UInt64) async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        bridge.deviceInformation.hidVersion = 0x011B
        defer {
            model.started = false
            bridge.stop()
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x01]))
        await flushAudio()
        clock.advance(to: 1_000 + durationMs)
        bridge.simulateControlPacketForTesting(Data([0x00]))
        await flushAudio()

        #expect(writtenCommands().isEmpty)
        #expect(!model.smartToggle.isActive)
        #expect(!model.isStreaming)
        #expect(keyEdges() == [true, false])
    }

    @Test func standard0110ZeroAudioAt1290msStopsWithoutReopening() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        bridge.deviceInformation.hidVersion = 0x0110
        defer {
            model.started = false
            bridge.stop()
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x01]))
        await flushAudio()
        clock.advance(to: 2_290)
        bridge.simulateControlPacketForTesting(Data([0x00]))
        await flushAudio()

        #expect(writtenCommands().isEmpty)
        #expect(!model.smartToggle.isActive)
        #expect(!model.isStreaming)
        #expect(keyEdges() == [true, false])
    }

    @Test func holdWithAudioOn011BWithinDelayedWindowStopsWithoutReopening() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        bridge.deviceInformation.hidVersion = 0x011B
        defer {
            model.started = false
            bridge.stop()
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x01]))
        await flushAudio()
        clock.advance(to: 1_355)
        model.bluetoothBridge(bridge, didDecode: [250, -240, 180])
        clock.advance(to: 2_290)
        bridge.simulateControlPacketForTesting(Data([0x00]))
        await flushAudio()

        #expect(writtenCommands().isEmpty)
        #expect(!model.smartToggle.isActive)
        #expect(!model.isStreaming)
        #expect(keyEdges() == [true, false])
    }

    @Test func secondPress0x04FollowedBy0x08SendsSingleMicClose() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        bridge.audioStallTimeout = nil
        defer {
            model.started = false
            bridge.stop()
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x01]))
        await flushAudio()
        clock.advance(to: 1_200)
        bridge.simulateControlPacketForTesting(Data([0x00]))
        await flushAudio()
        clock.advance(to: 1_350)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()

        // Hardware sends 0x04 first and 0x08 a few ms later: MIC_CLOSE must only be written once.
        clock.advance(to: 4_000)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x02]))
        #expect(bridge.lastToggleSecondPressAudioStartAt == nil)
        clock.advance(to: 4_020)
        bridge.simulateControlPacketForTesting(Data([0x08]))
        #expect(writtenCommands() == [Data([0x0C, 0x00]), Data([0x0D, 0x02])])

        bridge.simulateControlPacketForTesting(Data([0x00]))
        await flushAudio()
        #expect(!model.smartToggle.isActive)
        #expect(!model.isStreaming)
        #expect(keyEdges() == [true, false])
    }

    @Test func retransmittedAudioStartDuringClosingKeepsWatchdogIntact() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        bridge.audioStallTimeout = nil
        defer {
            model.started = false
            bridge.stop()
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x01]))
        await flushAudio()
        clock.advance(to: 1_200)
        bridge.simulateControlPacketForTesting(Data([0x00]))
        await flushAudio()
        clock.advance(to: 1_350)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()

        clock.advance(to: 4_000)
        bridge.simulateControlPacketForTesting(Data([0x08]))
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        #expect(writtenCommands() == [Data([0x0C, 0x00]), Data([0x0D, 0x00])])

        // Original 5s stream-stop watchdog must still fire if 0x00 never arrives.
        clock.advance(to: 9_000)
        await flushAudio()
        #expect(!model.smartToggle.isActive)
        #expect(!model.isStreaming)
        #expect(keyEdges() == [true, false])
    }

    @Test func startSearchThenAudioStartMeasuresFromActualAudioStartAndReopens() async throws {
        // 1. Short tap with 400ms BLE RTT: 0x08 at 1_000, 0x04 at 1_400, 0x00 0x02 at 1_900 (500ms audio, 900ms since 0x08).
        let shortFixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (shortModel, shortBridge, shortClock, flushShort, _, shortCommands, shortKeyEdges) = shortFixture
        defer {
            shortModel.started = false
            shortBridge.stop()
        }

        shortBridge.simulateControlPacketForTesting(Data([0x08]))
        #expect(shortCommands() == [Data([0x0C, 0x00])])

        shortClock.advance(to: 1_400)
        shortBridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x01]))
        await flushShort()
        #expect(shortModel.isStreaming)
        #expect(shortKeyEdges() == [true])

        shortClock.advance(to: 1_900)
        shortBridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushShort()
        #expect(shortModel.smartToggle.isAwaitingReopen)
        #expect(shortCommands() == [Data([0x0C, 0x00])])

        shortClock.advance(to: 2_020)
        #expect(shortCommands() == [Data([0x0C, 0x00]), Data([0x0C, 0x00])])

        shortClock.advance(to: 2_050)
        shortBridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushShort()
        guard case .handsFreeActive = shortModel.smartToggle.phase else {
            Issue.record("Expected handsFreeActive phase after 0x08 -> 0x04 short tap reopen")
            return
        }

        // 2. Long hold with 400ms BLE RTT: 0x08 at 1_000, 0x04 at 1_400, 0x00 0x02 at 2_150 (750ms audio) -> stops cleanly.
        let longFixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (longModel, longBridge, longClock, flushLong, _, longCommands, longKeyEdges) = longFixture
        defer {
            longModel.started = false
            longBridge.stop()
        }

        longBridge.simulateControlPacketForTesting(Data([0x08]))
        longClock.advance(to: 1_400)
        longBridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x01]))
        await flushLong()
        longClock.advance(to: 2_150)
        longBridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushLong()
        #expect(longCommands() == [Data([0x0C, 0x00])])
        #expect(!longModel.smartToggle.isActive)
        #expect(!longModel.isStreaming)
        #expect(longKeyEdges() == [true, false])
    }

    @Test func directAudioStartA3Firmware260SequenceReopensAndStopsOnSecondPress() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        bridge.audioStallTimeout = nil
        defer {
            model.started = false
            bridge.stop()
        }

        // Direct AudioStart 04 03 02 5F (no prior 0x08) -> Streaming + PhysicalPressed
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x5F]))
        await flushAudio()
        #expect(model.isStreaming)
        #expect(model.smartToggle.isActive)
        #expect(keyEdges() == [true])

        // Quick release at +282ms sends 00 02 -> schedules MIC_OPEN (0C 00) after settle delay
        clock.advance(to: 1_282)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        #expect(model.smartToggle.isAwaitingReopen)
        #expect(writtenCommands().isEmpty)

        clock.advance(to: 1_402)
        #expect(writtenCommands() == [Data([0x0C, 0x00])])

        // Remote answers 04 00 02 00 -> enters handsFreeActive
        clock.advance(to: 1_433)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()
        guard case .handsFreeActive = model.smartToggle.phase else {
            Issue.record("Expected handsFreeActive phase after direct AudioStart reopen")
            return
        }

        // Second direct press 04 03 02 60 -> Closing + sends MIC_CLOSE (0D 60) -> 00 02 finishes stop
        clock.advance(to: 5_000)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x60]))
        guard case .closing = model.smartToggle.phase else {
            Issue.record("Expected closing phase on second press")
            return
        }
        #expect(writtenCommands() == [Data([0x0C, 0x00]), Data([0x0D, 0x60])])

        clock.advance(to: 5_200)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        #expect(!model.smartToggle.isActive)
        #expect(!model.isStreaming)
        #expect(keyEdges() == [true, false])
    }

    @Test func audioStopReason0x00DoesNotReopenWhilePhysicalPressed() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        defer {
            model.started = false
            bridge.stop()
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x5F]))
        await flushAudio()
        clock.advance(to: 1_200)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x00]))
        await flushAudio()

        #expect(writtenCommands().isEmpty)
        #expect(!model.smartToggle.isActive)
        #expect(!model.isStreaming)
        #expect(keyEdges() == [true, false])
    }

    @Test func unsolicitedAudioStartInteraction0x00DoesNotArmSmartToggle() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        defer {
            model.started = false
            bridge.stop()
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()
        #expect(model.isStreaming)
        #expect(!model.smartToggle.isActive)

        clock.advance(to: 1_200)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        #expect(writtenCommands().isEmpty)
        #expect(!model.smartToggle.isActive)
        #expect(!model.isStreaming)
        #expect(keyEdges() == [true, false])
    }

    @Test func remainingReopenSettleDelayRespectsElapsedTimeSinceStop() {
        #expect(G9N9NSmartToggleState.remainingReopenSettleDelay(lastStreamStopAt: nil, now: 10.0) == 0)
        #expect(abs(G9N9NSmartToggleState.remainingReopenSettleDelay(lastStreamStopAt: 10.0, now: 10.0) - 0.12) < 0.000_001)
        #expect(abs(G9N9NSmartToggleState.remainingReopenSettleDelay(lastStreamStopAt: 10.0, now: 10.05) - 0.07) < 0.000_001)
        #expect(G9N9NSmartToggleState.remainingReopenSettleDelay(lastStreamStopAt: 10.0, now: 10.12) == 0)
        #expect(G9N9NSmartToggleState.remainingReopenSettleDelay(lastStreamStopAt: 10.0, now: 10.25) == 0)
    }

    @Test func smartToggleDelaysMicOpenAfterStreamStopAndCancelsOnSecondPressDuringSettleWindow() async throws {
        // 1. After ATVV STREAM STOP, MIC_OPEN stays deferred for the full 120ms settle window
        //    and the 5s reopenTimeout starts once MIC_OPEN is actually written.
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        defer {
            model.started = false
            bridge.stop()
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x5F]))
        await flushAudio()
        clock.advance(to: 1_250)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()

        #expect(model.smartToggle.isAwaitingReopen)
        #expect(model.smartToggle.reopenDelayTimer != nil)
        #expect(model.smartToggle.reopenTimer == nil)
        #expect(writtenCommands().isEmpty)

        clock.advance(to: 1_369)
        #expect(writtenCommands().isEmpty)
        #expect(model.smartToggle.isAwaitingReopen)

        clock.advance(to: 1_370)
        #expect(writtenCommands() == [Data([0x0C, 0x00])])
        #expect(model.smartToggle.reopenDelayTimer == nil)
        #expect(model.smartToggle.reopenTimer != nil)

        // 1s capture-mode fallback and 5s reopen timeout both count from 1_370 (when MIC_OPEN was sent).
        clock.advance(to: 2_369)
        #expect(writtenCommands() == [Data([0x0C, 0x00])])
        clock.advance(to: 2_370)
        #expect(writtenCommands() == [Data([0x0C, 0x00]), Data([0x0C, 0x01])])
        clock.advance(to: 6_250)
        #expect(model.smartToggle.isAwaitingReopen)
        clock.advance(to: 6_370)
        #expect(!model.smartToggle.isActive)
        #expect(writtenCommands() == [Data([0x0C, 0x00]), Data([0x0C, 0x01]), Data([0x0D, 0x5F])])
        #expect(keyEdges() == [true, false])

        // 2. Second press (0x08) during the 120ms settle window cancels the deferred MIC_OPEN cleanly.
        let cancelFixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (cancelModel, cancelBridge, cancelClock, flushCancel, _, cancelCommands, cancelKeyEdges) = cancelFixture
        defer {
            cancelModel.started = false
            cancelBridge.stop()
        }

        cancelBridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x5F]))
        await flushCancel()
        cancelClock.advance(to: 1_250)
        cancelBridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushCancel()
        #expect(cancelModel.smartToggle.isAwaitingReopen)
        #expect(cancelCommands().isEmpty)

        cancelClock.advance(to: 1_310)
        cancelBridge.simulateControlPacketForTesting(Data([0x08]))
        #expect(!cancelModel.smartToggle.isActive)
        #expect(cancelModel.smartToggle.reopenDelayTimer == nil)
        #expect(cancelKeyEdges() == [true, false])

        cancelClock.advance(to: 1_500)
        #expect(cancelCommands().isEmpty)
    }

    /// #434: When a second physical press (`04 03 02`) arrives while host `MIC_OPEN` (`0C 00`)
    /// is still in flight, do not write `MIC_CLOSE` immediately (which triggers `0x0C` refusal
    /// and a BLE reconnect on G9N9N). Wait for the delayed `04 00 02 00` reply and close it then.
    @Test func secondPressAudioStartWhileMicOpenInFlightDefersMicCloseUntilDelayedReply() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        defer {
            model.started = false
            bridge.stop()
        }

        // 1. Short tap -> quick release -> settle delay -> host writes MIC_OPEN (0C 00).
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x5F]))
        await flushAudio()
        clock.advance(to: 1_250)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        clock.advance(to: 1_370)
        #expect(writtenCommands() == [Data([0x0C, 0x00])])
        #expect(model.smartToggle.isAwaitingReopen)

        // 2. 165ms later, before 04 00 02 00 arrives, second physical press arrives as 04 03 02 60.
        //    Must abort smart toggle and release key WITHOUT writing MIC_CLOSE immediately.
        clock.advance(to: 1_535)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x60]))
        await flushAudio()
        #expect(!model.smartToggle.isActive)
        #expect(!model.isStreaming)
        #expect(keyEdges() == [true, false])
        #expect(writtenCommands() == [Data([0x0C, 0x00])])

        // 3. Delayed reply to the in-flight 0C 00 arrives: recognized via preserved
        //    hostMicrophoneOpenSentAt and safely closed with MIC_CLOSE(0x00).
        clock.advance(to: 1_620)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()
        #expect(!model.isStreaming)
        #expect(keyEdges() == [true, false])
        #expect(writtenCommands() == [Data([0x0C, 0x00]), Data([0x0D, 0x00])])

        // Capture-mode fallback must have been cancelled and never fire at +1000ms.
        clock.advance(to: 3_000)
        #expect(writtenCommands() == [Data([0x0C, 0x00]), Data([0x0D, 0x00])])
    }

    /// #434 defense-in-depth: A `0x0C` refusal arriving during a local close / cancelled-open
    /// race must stop cleanly without failing the bridge or triggering a BLE reconnect.
    @Test func micRefusedDuringCancelledOpenRaceDoesNotFailOrReconnect() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, _, keyEdges) = fixture
        defer {
            model.started = false
            bridge.stop()
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x5F]))
        await flushAudio()
        clock.advance(to: 1_250)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        clock.advance(to: 1_370)
        clock.advance(to: 1_535)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x60]))
        await flushAudio()

        // Remote replies 0C 0F 80 right after the cancelled open: bridge stays .ready.
        clock.advance(to: 1_560)
        bridge.simulateControlPacketForTesting(Data([0x0C, 0x0F, 0x80]))
        await flushAudio()
        guard case .ready = bridge.state else {
            Issue.record("Expected bridge to remain ready on benign close-race 0x0C, got \(bridge.state)")
            return
        }
        #expect(keyEdges() == [true, false])

        // An unexpected 0x0C outside any close/cancel race still transitions to .failed.
        clock.advance(to: 5_000)
        bridge.simulateControlPacketForTesting(Data([0x0C, 0x0F, 0x80]))
        guard case .failed = bridge.state else {
            Issue.record("Expected unexpected 0x0C to fail the bridge, got \(bridge.state)")
            return
        }
    }

    /// #435-2: In tap mode, aborting an in-flight smart-toggle reopen via second press,
    /// reopen timeout, or disconnect must emit exactly one start tap paired with one stop tap.
    @Test func tapModeSmartToggleAbortsAndDisconnectMaintainStartStopTapParity() async throws {
        // 1. Second press while MIC_OPEN is in flight, followed by benign 0x0C race.
        do {
            let fixture = try makeSmartToggleFixture(
                voiceButtonMode: .smartToggle,
                tapModeEnabled: true
            )
            let (model, bridge, clock, flushAudio, _, _, keyEdges) = fixture
            defer {
                model.started = false
                bridge.stop()
            }

            bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x5F]))
            await flushAudio()
            clock.advance(to: 1_300)
            #expect(keyEdges() == [true, false])

            bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
            await flushAudio()
            clock.advance(to: 1_420) // MIC_OPEN sent
            clock.advance(to: 1_585) // second press arrives while MIC_OPEN is in flight
            bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x60]))
            await flushAudio()
            clock.advance(to: 1_610) // benign 0x0C race arrives
            bridge.simulateControlPacketForTesting(Data([0x0C, 0x0F, 0x80]))
            await flushAudio()
            clock.advance(to: 2_200)

            #expect(!model.smartToggle.isActive)
            #expect(!model.isStreaming)
            #expect(keyEdges() == [true, false, true, false])
        }

        // 2. Reopen timeout in tap mode emits exactly one stop tap.
        do {
            let fixture = try makeSmartToggleFixture(
                voiceButtonMode: .smartToggle,
                tapModeEnabled: true
            )
            let (model, bridge, clock, flushAudio, _, _, keyEdges) = fixture
            defer {
                model.started = false
                bridge.stop()
            }

            bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x5F]))
            await flushAudio()
            clock.advance(to: 1_300)
            #expect(keyEdges() == [true, false])

            bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
            await flushAudio()
            clock.advance(to: 1_420) // MIC_OPEN sent
            clock.advance(to: 6_420) // 5s reopen timeout fires
            await flushAudio()
            clock.advance(to: 7_000)

            #expect(!model.smartToggle.isActive)
            #expect(!model.isStreaming)
            #expect(keyEdges() == [true, false, true, false])
        }

        // 3. Disconnect during awaitingReopen in tap mode emits exactly one stop tap (not 0 or 2).
        do {
            let fixture = try makeSmartToggleFixture(
                voiceButtonMode: .smartToggle,
                tapModeEnabled: true
            )
            let (model, bridge, clock, flushAudio, _, _, keyEdges) = fixture
            defer {
                model.started = false
                bridge.stop()
            }

            bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x5F]))
            await flushAudio()
            clock.advance(to: 1_300)
            #expect(keyEdges() == [true, false])

            bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
            await flushAudio()
            #expect(model.smartToggle.isAwaitingReopen)

            model.bluetoothBridge(bridge, didChange: .reconnecting)
            await flushAudio()
            clock.advance(to: 2_000)

            #expect(!model.smartToggle.isActive)
            #expect(!model.isStreaming)
            #expect(keyEdges() == [true, false, true, false])
        }
    }

    /// #435: Manual Reset Voice State must close the remote mic and clear local smart-toggle
    /// and tap-session state without sending a stop tap to the host dictation app.
    @Test func manualResetVoiceStateStopsRemoteMicAndClearsTapSessionWithoutStopTap() async throws {
        let fixture = try makeSmartToggleFixture(
            voiceButtonMode: .smartToggle,
            tapModeEnabled: true
        )
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        defer {
            model.started = false
            bridge.stop()
        }

        // Start a hands-free smart-toggle session in tap mode.
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x5F]))
        await flushAudio()
        clock.advance(to: 1_300)
        #expect(keyEdges() == [true, false])

        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        clock.advance(to: 1_420)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()
        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: bridge.deviceIdentifier!))
        #expect(model.isStreaming)

        // User triggers "Reset Voice State" from the status menu.
        model.resetVoiceState()
        await flushAudio()
        clock.advance(to: 2_000)

        #expect(!model.smartToggle.isActive)
        #expect(!model.voiceSession.isActive)
        #expect(!model.isStreaming)
        #expect(model.voiceTapSession.phase == .idle)
        #expect(writtenCommands().last == Data([0x0D, 0x00]))
        // Crucial: no stop tap sent to the host (only the original start tap exists).
        #expect(keyEdges() == [true, false])

        // Remote's subsequent 0x00 confirmation must also not emit a stop tap.
        bridge.simulateControlPacketForTesting(Data([0x00, 0x00]))
        await flushAudio()
        clock.advance(to: 2_500)
        #expect(keyEdges() == [true, false])
    }

    /// PR #437 review: Manual Reset Voice State during deferred MIC_CLOSE must keep
    /// suppressing a delayed `04 00 02` reply even if it arrives past the 2s window.
    @Test func manualResetDuringDeferredMicOpenSuppressesDelayedReplyOutsideSuppressionWindow() async throws {
        let fixture = try makeSmartToggleFixture(
            voiceButtonMode: .smartToggle,
            tapModeEnabled: true
        )
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        defer {
            model.started = false
            bridge.stop()
        }

        // 1. Short tap -> quick release -> settle delay -> host writes MIC_OPEN (0C 00).
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x5F]))
        await flushAudio()
        clock.advance(to: 1_300)
        #expect(keyEdges() == [true, false])

        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        clock.advance(to: 1_420)
        #expect(writtenCommands() == [Data([0x0C, 0x00])])

        // 2. Second press arrives while MIC_OPEN is in flight (enters deferral).
        clock.advance(to: 1_585)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x60]))
        await flushAudio()
        clock.advance(to: 1_900)
        #expect(writtenCommands() == [Data([0x0C, 0x00])])
        #expect(keyEdges() == [true, false, true, false])

        // 3. User triggers Reset Voice State while the bridge is in deferral.
        model.resetVoiceState()
        await flushAudio()
        #expect(writtenCommands() == [Data([0x0C, 0x00])])

        // 4. Delayed 04 00 02 00 arrives 2.5s later (outside the 2s suppression window):
        //    must be closed with MIC_CLOSE(0x00) and never start a ghost session.
        clock.advance(to: 4_400)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()
        #expect(!bridge.streaming)
        #expect(!model.isStreaming)
        #expect(writtenCommands() == [Data([0x0C, 0x00]), Data([0x0D, 0x00])])
        #expect(keyEdges() == [true, false, true, false])
    }

    /// PR #437 review: A benign `0x0C` received during deferred MIC_CLOSE must preserve the
    /// cancelled in-flight open state so a subsequent delayed `04 00 02` cannot start a ghost stream.
    @Test func benignMicRefusedDuringDeferredOpenStillSuppressesDelayedAudioStart() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        defer {
            model.started = false
            bridge.stop()
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x5F]))
        await flushAudio()
        clock.advance(to: 1_250)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        clock.advance(to: 1_370)
        #expect(writtenCommands() == [Data([0x0C, 0x00])])

        // Second press enters deferral while MIC_OPEN is in flight.
        clock.advance(to: 1_535)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x60]))
        await flushAudio()
        #expect(writtenCommands() == [Data([0x0C, 0x00])])

        // Benign 0x0C arrives during the cancelled-open window.
        clock.advance(to: 1_560)
        bridge.simulateControlPacketForTesting(Data([0x0C, 0x0F, 0x80]))
        await flushAudio()
        guard case .ready = bridge.state else {
            Issue.record("Expected bridge to remain ready on benign close-race 0x0C, got \(bridge.state)")
            return
        }

        // Delayed 04 00 02 00 arrives afterwards: must be closed cleanly, not start streaming.
        clock.advance(to: 1_620)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()
        #expect(!bridge.streaming)
        #expect(!model.isStreaming)
        #expect(writtenCommands() == [Data([0x0C, 0x00]), Data([0x0D, 0x00])])
        #expect(keyEdges() == [true, false])
    }

    /// A3 / 26.5 echoes a zero-length `04 03 02` + `00 02` pair right after the stop that
    /// ends a hands-free session. The echo must not reopen the mic or emit another start tap.
    @Test func handsFreeStopEchoDoesNotReopenMicOrStartAnotherTap() async throws {
        let fixture = try makeSmartToggleFixture(
            voiceButtonMode: .smartToggle,
            tapModeEnabled: true
        )
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        bridge.audioStallTimeout = nil
        defer {
            model.started = false
            bridge.stop()
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x5F]))
        await flushAudio()
        clock.advance(to: 1_300)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        clock.advance(to: 1_420)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()
        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: bridge.deviceIdentifier!))
        #expect(keyEdges() == [true, false])

        // Second press ends hands-free.
        clock.advance(to: 5_000)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x60]))
        await flushAudio()
        clock.advance(to: 5_140)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()

        // Firmware echo 33 ms after the stop, before the stop tap has even been sent.
        clock.advance(to: 5_173)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x61]))
        await flushAudio()
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        clock.advance(to: 5_800)
        #expect(!model.smartToggle.isActive)
        #expect(!model.isStreaming)
        #expect(writtenCommands().last == Data([0x0D, 0x61]))
        // Only A's start tap and the stop tap: the echo added no start tap.
        #expect(keyEdges() == [true, false, true, false])

        // Re-ready the simulated virtual output after `voice_tap_idle` release so headless CI
        // runners without RemoteBuddyMic.driver do not hit host CoreAudio enumeration.
        reReadyVirtualAudioOutput(for: model)

        // A genuine press after the echo window reopens hands-free as usual.
        clock.advance(to: 6_000)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x62]))
        await flushAudio()
        clock.advance(to: 6_134)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        clock.advance(to: 6_254)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()
        clock.advance(to: 6_600)
        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: bridge.deviceIdentifier!))
        #expect(model.isStreaming)
        #expect(keyEdges() == [true, false, true, false, true, false])
    }

    /// A physical press on another connected remote takes over a hands-free session instead
    /// of being rejected as `smart_toggle_owner` until the first remote is stopped again.
    @Test func voicePressOnSecondRemotePreemptsStuckHandsFreeSession() async throws {
        let fixture = try makeSmartToggleFixture(
            voiceButtonMode: .smartToggle,
            tapModeEnabled: true
        )
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        bridge.audioStallTimeout = nil
        defer {
            model.started = false
            bridge.stop()
        }

        // Remote A is hands-free and the user never presses it again.
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x5F]))
        await flushAudio()
        clock.advance(to: 1_300)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        clock.advance(to: 1_420)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()
        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: bridge.deviceIdentifier!))
        #expect(keyEdges() == [true, false])

        // Remote B presses while A is still hands-free.
        let secondID = UUID()
        let secondProfile = model.settings.registerBluetoothRemote(
            identifier: secondID, model: .chromecastVoiceRemote
        )
        model.settings.setVoiceButtonMode(.smartToggle, for: secondProfile)
        let secondQueue = DispatchQueue(label: "g9n9n.preempt.test.\(UUID().uuidString)")
        var secondCommands: [Data] = []
        let secondBridge = BluetoothRemoteBridge(
            settings: model.settings,
            delegate: model,
            targetIdentifier: secondID,
            enabledFamilies: [.googleATVV],
            audioPipeline: BluetoothAudioPipeline(queue: secondQueue),
            voiceDiagnosticLogger: { _ in },
            scheduleMicrophoneClose: clock.voiceSchedule
        )
        secondBridge.testingControlWriteHandler = { data in
            secondCommands.append(data)
            return true
        }
        model.connections.bridges[secondID] = secondBridge
        secondBridge.simulateChromecastReadyStateForTesting(
            deviceName: "Second Remote", nowUptime: { Double(clock.now) / 1_000 })
        model.connections.states[ObjectIdentifier(secondBridge)] = .ready("Second Remote")
        defer { secondBridge.stop() }
        let flushSecond: () async -> Void = { await flushDispatchQueueToMain(secondQueue) }

        clock.advance(to: 4_000)
        secondBridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x01]))
        await flushSecond()

        // A's host-opened mic closes and B's press is accepted rather than rejected.
        #expect(writtenCommands().last == Data([0x0D, 0x00]))
        #expect(secondCommands.isEmpty)
        #expect(model.smartToggle.ownerBridgeID == secondID)
        #expect(model.voiceSession.activeDeviceIdentifier == secondID)

        // B's short release reopens B in hands-free; its start tap follows A's stop tap.
        clock.advance(to: 4_134)
        secondBridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushSecond()
        clock.advance(to: 4_254)
        #expect(secondCommands == [Data([0x0C, 0x00])])
        clock.advance(to: 4_400)
        secondBridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushSecond()
        clock.advance(to: 5_200)
        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: secondID))
        #expect(model.isStreaming)
        #expect(model.voiceSession.activeDeviceIdentifier == secondID)
        #expect(keyEdges() == [true, false, true, false, true, false])
    }

    /// Regression for A3 / 26.5 (2026-12-22 10:09:58): after the initial short-tap release
    /// (`00 02`), the firmware can emit a zero-length `04 03 02` + `00 02` echo 20 ms later
    /// while audio output is still preparing or during the reopen settle delay before host
    /// `MIC_OPEN` is sent. That echo must not abort the session as `second_press_before_stream`.
    @Test func shortTapStopEchoDuringPreparationOrSettleWindowStillReopensHandsFree() async throws {
        // 1. Preparation-release path (mirrors 02:09:58.593 -> .642 -> .662 -> .669).
        let prepFixture = try makeSmartToggleFixture(
            voiceButtonMode: .smartToggle,
            tapModeEnabled: true
        )
        let (prepModel, prepBridge, prepClock, flushPrep, _, prepCommands, prepKeyEdges) = prepFixture
        defer {
            prepModel.started = false
            prepBridge.stop()
        }
        let bridgeID = try #require(prepBridge.deviceIdentifier)
        prepBridge.prefersCaptureModeMicrophoneOpen = true

        prepBridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x38]))
        await flushPrep()
        // Keep pendingStart active as if virtual audio output were still rebinding when 00 02 arrives.
        prepModel.voiceSession.pendingStart.begin(for: bridgeID)
        prepClock.advance(to: 1_049)
        prepBridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushPrep()
        #expect(prepModel.smartToggle.state.isAwaitingReopenWithPendingPreparationRelease)

        // Firmware echo 20 ms after release, followed by its 00 02 stop 7 ms later.
        prepClock.advance(to: 1_069)
        prepBridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x39]))
        await flushPrep()
        prepClock.advance(to: 1_076)
        prepBridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushPrep()

        // Must stay in preparation-release state without sending MIC_CLOSE.
        #expect(prepModel.smartToggle.state.isAwaitingReopenWithPendingPreparationRelease)
        #expect(prepCommands().isEmpty)

        // Audio finishes preparing -> enters awaitingReopen, waits 120 ms settle delay after echo stop (1_076), sends 0C 01.
        prepModel.voiceSession.pendingStart.cancel(ifOwnedBy: bridgeID)
        prepModel.enterG9N9NSmartToggleAwaitingReopen(bridge: prepBridge, identifier: bridgeID)
        #expect(prepModel.smartToggle.isAwaitingReopen)
        prepClock.advance(to: 1_196)
        #expect(prepCommands() == [Data([0x0C, 0x01])])

        prepClock.advance(to: 1_448)
        prepBridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x3A]))
        await flushPrep()
        #expect(prepModel.smartToggle.phase == .handsFreeActive(bridgeID: bridgeID))
        #expect(prepModel.isStreaming)
        #expect(prepKeyEdges() == [true, false])

        // 2. Settle-window path (audio already ready, echo arrives 20 ms after 00 02 before 0C 01).
        let settleFixture = try makeSmartToggleFixture(
            voiceButtonMode: .smartToggle,
            tapModeEnabled: true
        )
        let (settleModel, settleBridge, settleClock, flushSettle, _, settleCommands, settleKeyEdges) = settleFixture
        defer {
            settleModel.started = false
            settleBridge.stop()
        }
        let settleID = try #require(settleBridge.deviceIdentifier)
        settleBridge.prefersCaptureModeMicrophoneOpen = true

        settleBridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x38]))
        await flushSettle()
        settleClock.advance(to: 1_049)
        settleBridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushSettle()
        #expect(settleModel.smartToggle.isAwaitingReopen)

        settleClock.advance(to: 1_069)
        settleBridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x39]))
        await flushSettle()
        settleClock.advance(to: 1_076)
        settleBridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushSettle()

        #expect(settleModel.smartToggle.isAwaitingReopen)
        #expect(settleCommands().isEmpty)

        settleClock.advance(to: 1_196)
        #expect(settleCommands() == [Data([0x0C, 0x01])])
        settleClock.advance(to: 1_448)
        settleBridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x3A]))
        await flushSettle()
        #expect(settleModel.smartToggle.phase == .handsFreeActive(bridgeID: settleID))
        #expect(settleModel.isStreaming)
        #expect(settleKeyEdges() == [true, false])

        // 3. Same-millisecond race path (mirrors 06:45:53.135): 04 03 02 arrives immediately
        //    after 00 02 before the async audioDecoder endStream callback delivers didStopVoice
        //    to the main actor (smartToggle is still in physicalPressed with releasedAt == nil).
        let raceFixture = try makeSmartToggleFixture(
            voiceButtonMode: .smartToggle,
            tapModeEnabled: true
        )
        let (raceModel, raceBridge, raceClock, flushRace, _, raceCommands, raceKeyEdges) = raceFixture
        defer {
            raceModel.started = false
            raceBridge.stop()
        }
        let raceID = try #require(raceBridge.deviceIdentifier)
        raceBridge.prefersCaptureModeMicrophoneOpen = true

        raceBridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x55]))
        await flushRace()
        raceClock.advance(to: 1_070)
        // Deliver 00 02 and the 0 ms echo 04 03 02 back-to-back without flushing in between.
        raceBridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        raceBridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x56]))
        await flushRace()

        #expect(!raceBridge.streaming)
        #expect(raceModel.smartToggle.isAwaitingReopen)
        #expect(raceCommands().isEmpty)

        // Echo's trailing 00 02 arrives 74 ms later and must not disturb awaitingReopen.
        raceClock.advance(to: 1_144)
        raceBridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushRace()
        #expect(raceModel.smartToggle.isAwaitingReopen)

        // Settle delay finishes 120 ms after echo stop (1_144 -> 1_264) -> MIC_OPEN (0C 01) succeeds.
        raceClock.advance(to: 1_264)
        #expect(raceCommands() == [Data([0x0C, 0x01])])
        raceClock.advance(to: 1_470)
        raceBridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x57]))
        await flushRace()
        #expect(raceModel.smartToggle.phase == .handsFreeActive(bridgeID: raceID))
        #expect(raceModel.isStreaming)
        #expect(raceKeyEdges() == [true, false])
    }

    /// Regression for 2026-12-22 15:04:45: on A3 / 26.5 (Capture mode), a quick tap can
    /// stream ~1.28 s of exact all-zero digital silence before emitting `00 02`. Because no
    /// non-zero microphone audio was received, it must reopen hands-free rather than stop as hold.
    @Test func captureModeDelayedAllZeroShortTapReopensHandsFree() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        bridge.audioStallTimeout = nil
        defer {
            model.started = false
            bridge.stop()
        }
        let identifier = try #require(bridge.deviceIdentifier)
        bridge.deviceInformation.hidVersion = 0x0110
        bridge.prefersCaptureModeMicrophoneOpen = true

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x7D]))
        await flushAudio()
        model.bluetoothBridge(bridge, didDecode: Array(repeating: Int16(0), count: 480))
        clock.advance(to: 2_278)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()

        #expect(model.smartToggle.isAwaitingReopen)
        clock.advance(to: 2_398)
        #expect(writtenCommands() == [Data([0x0C, 0x01])])
        clock.advance(to: 2_680)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x7E]))
        await flushAudio()
        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: identifier))
        #expect(model.isStreaming)
        #expect(keyEdges() == [true])
    }

    /// Regression for 2026-12-23 18:20:38: real BLE disconnect delivers `didStopVoice(.disconnected)`
    /// BEFORE `didChange(.reconnecting)`. Hands-free must stop cleanly, submit the spoken segment
    /// with one stop tap, and stay idle after reconnect until the user presses the voice button again.
    @Test func realOrderDisconnectDuringHandsFreeStopsCleanlyWithoutAutoReopeningAfterReconnect() async throws {
        let fixture = try makeSmartToggleFixture(
            voiceButtonMode: .smartToggle,
            tapModeEnabled: true
        )
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        bridge.audioStallTimeout = nil
        defer {
            model.started = false
            bridge.stop()
        }
        let identifier = try #require(bridge.deviceIdentifier)
        bridge.prefersCaptureModeMicrophoneOpen = true
        model.settings.setPrefersCaptureModeMicrophoneOpen(true, forBluetoothIdentifier: identifier)

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x74]))
        await flushAudio()
        clock.advance(to: 1_200)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        clock.advance(to: 1_320)
        clock.advance(to: 1_600)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x75]))
        await flushAudio()
        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: identifier))
        #expect(keyEdges() == [true, false])
        let commandsBeforeDisconnect = writtenCommands().count

        // Real CoreBluetooth disconnect order: resetPeripheral runs BEFORE didChange(.reconnecting).
        clock.advance(to: 5_000)
        bridge.resetPeripheral(reason: .disconnected)
        await flushAudio()
        model.bluetoothBridge(bridge, didChange: .reconnecting)
        clock.advance(to: 5_400)
        #expect(!model.smartToggle.isActive)
        #expect(!bridge.prefersCaptureModeMicrophoneOpen)
        #expect(keyEdges() == [true, false, true, false])

        // Reconnect succeeds -> stays idle, no unsolicited MIC_OPEN or Fn popup.
        bridge.candidateFamily = .googleATVV
        bridge.identifiedModel = .chromecastVoiceRemote
        bridge.lifecycle = .ready(2)
        bridge.capabilities = ATVVCapabilities(
            version: 0x0100, codecs: 2, interaction: 3,
            frameSize: 240, selectedCodec: 2, sampleRate: 16_000
        )
        bridge.capabilitiesConfirmed = true
        clock.advance(to: 9_000)
        model.bluetoothBridge(bridge, didChange: .ready("Chromecast Remote"))
        clock.advance(to: 9_600)
        #expect(!model.smartToggle.isActive)
        #expect(!model.smartToggle.isAwaitingReopen)
        #expect(!model.isStreaming)
        #expect(writtenCommands().count == commandsBeforeDisconnect)
        #expect(keyEdges() == [true, false, true, false])

        // Re-ready the simulated virtual output after disconnect/idle release for headless CI.
        reReadyVirtualAudioOutput(for: model)

        // Next user press after reconnect opens hands-free normally using persisted Capture preference.
        clock.advance(to: 10_000)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x76]))
        await flushAudio()
        clock.advance(to: 10_090)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        clock.advance(to: 10_210)
        #expect(writtenCommands().last == Data([0x0C, 0x01]))
        clock.advance(to: 10_490)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x77]))
        await flushAudio()
        clock.advance(to: 10_700)
        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: identifier))
        #expect(model.isStreaming)
        #expect(keyEdges() == [true, false, true, false, true, false])
    }

    /// Regression for 2026-12-22 15:57:01–06: a button bounce arrives 119 ms after release
    /// (1 ms before MIC_OPEN would fire) and holds for ~107 ms. MIC_OPEN must wait until
    /// after the bounce's `00 02` finishes instead of firing mid-bounce and getting killed
    /// 40 ms after entering hands-free. Also verifies Layer-2 premature-stop recovery if a
    /// stray `00 02` without `capture_continuation` stops hands-free within 250 ms.
    @Test func lateBounceDefersMicOpenUntilBounceEndsAndPrematureCaptureStopRecoversOnce() async throws {
        // 1. Layer 1: 119 ms bounce pauses reopenDelayTimer until bounce's 00 02 finishes.
        let bounceFixture = try makeSmartToggleFixture(
            voiceButtonMode: .smartToggle,
            tapModeEnabled: true
        )
        let (bModel, bBridge, bClock, flushB, _, bCommands, bKeyEdges) = bounceFixture
        bBridge.audioStallTimeout = nil
        defer {
            bModel.started = false
            bBridge.stop()
        }
        let bID = try #require(bBridge.deviceIdentifier)
        bBridge.prefersCaptureModeMicrophoneOpen = true

        bBridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x2C]))
        await flushB()
        bClock.advance(to: 1_046)
        bBridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushB()
        #expect(bModel.smartToggle.isAwaitingReopen)

        // Bounce arrives at +119 ms (1_165) — 1 ms before original 1_166 MIC_OPEN!
        bClock.advance(to: 1_165)
        bBridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x2D]))
        await flushB()
        // At 1_170, MIC_OPEN must NOT have been sent mid-bounce.
        bClock.advance(to: 1_170)
        #expect(bCommands().isEmpty)

        // Bounce ends 107 ms later (1_272).
        bClock.advance(to: 1_272)
        bBridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushB()
        #expect(bCommands().isEmpty)

        // 120 ms clean settle delay after 1_272 -> MIC_OPEN fires at 1_392.
        bClock.advance(to: 1_392)
        #expect(bCommands() == [Data([0x0C, 0x01])])
        bClock.advance(to: 1_672)
        bBridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x2E]))
        await flushB()
        #expect(bModel.smartToggle.phase == .handsFreeActive(bridgeID: bID))
        #expect(bModel.isStreaming)
        #expect(bKeyEdges() == [true, false])

        // 2. Layer 2: stray 00 02 kills Capture hands-free 40 ms after reopen with no capture_continuation.
        let recFixture = try makeSmartToggleFixture(
            voiceButtonMode: .smartToggle,
            tapModeEnabled: true
        )
        let (rModel, rBridge, rClock, flushR, _, rCommands, rKeyEdges) = recFixture
        rBridge.audioStallTimeout = nil
        defer {
            rModel.started = false
            rBridge.stop()
        }
        let rID = try #require(rBridge.deviceIdentifier)
        rBridge.prefersCaptureModeMicrophoneOpen = true

        rBridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x2C]))
        await flushR()
        rClock.advance(to: 1_046)
        rBridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushR()
        rClock.advance(to: 1_166)
        #expect(rCommands() == [Data([0x0C, 0x01])])
        rClock.advance(to: 1_206)
        rBridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x2E]))
        await flushR()
        #expect(rModel.smartToggle.phase == .handsFreeActive(bridgeID: rID))

        // 40 ms later, stray 00 02 arrives without any capture_continuation press -> recovers once.
        rClock.advance(to: 1_246)
        rBridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushR()
        #expect(rModel.smartToggle.isAwaitingReopen)
        rClock.advance(to: 1_366)
        #expect(rCommands() == [Data([0x0C, 0x01]), Data([0x0C, 0x01])])
        rClock.advance(to: 1_650)
        rBridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x2F]))
        await flushR()
        #expect(rModel.smartToggle.phase == .handsFreeActive(bridgeID: rID))
        #expect(rModel.isStreaming)
        // Still only the original start tap — user's dictation tool was never interrupted.
        #expect(rKeyEdges() == [true, false])
    }

    /// Regression for 2026-12-22 17:25:45 / 17:28:42: pressing another HID button (e.g. up/left/ok)
    /// during G9N9N Capture hands-free makes firmware stop audio DMA immediately without `00 02`.
    /// Remote Buddy should end the dictation session cleanly right away (sending `0D 00` and the
    /// stop tap, with no 2 s stall error notice), leave the remote ready for an immediate next
    /// voice press, and ignore button presses from a different remote profile.
    @Test func hidButtonDuringCaptureHandsFreeStopsImmediatelyWithoutStallNotice() async throws {
        let fixture = try makeSmartToggleFixture(
            voiceButtonMode: .smartToggle,
            tapModeEnabled: true
        )
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        defer {
            model.started = false
            bridge.stop()
        }
        var stallNoticeCount = 0
        model.onVoiceAudioStallStopNoticePresented = { _, _, _ in stallNoticeCount += 1 }
        let bridgeID = try #require(bridge.deviceIdentifier)
        bridge.prefersCaptureModeMicrophoneOpen = true

        // Enter hands-free Capture streaming.
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x20]))
        await flushAudio()
        clock.advance(to: 1_080)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        clock.advance(to: 1_200)
        #expect(writtenCommands() == [Data([0x0C, 0x01])])
        clock.advance(to: 1_480)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x21]))
        await flushAudio()
        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: bridgeID))
        #expect(keyEdges() == [true, false])

        // Press from a DIFFERENT remote profile must NOT stop G9N9N.
        let otherProfileID = UUID()
        if model.remoteProfileID(for: bridge) != nil {
            model.stopG9N9NHandsFreeOnHIDButton(profileID: otherProfileID, button: .up)
            #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: bridgeID))
            #expect(model.isStreaming)
        }

        // Press another HID button on G9N9N -> stops immediately with 0D 00 + stop tap, no stall banner.
        clock.advance(to: 2_300)
        model.stopG9N9NHandsFreeOnHIDButton(profileID: nil, button: .ok)
        await flushAudio()
        clock.advance(to: 2_500)
        #expect(!model.smartToggle.isActive)
        #expect(!model.isStreaming)
        #expect(!bridge.streaming)
        #expect(writtenCommands() == [Data([0x0C, 0x01]), Data([0x0D, 0x00])])
        #expect(keyEdges() == [true, false, true, false])
        #expect(stallNoticeCount == 0)

        // Advance past the 2 s stall window -> still no stall banner.
        clock.advance(to: 5_000)
        #expect(stallNoticeCount == 0)

        // Re-ready the simulated virtual output after `voice_tap_idle` release for headless CI.
        reReadyVirtualAudioOutput(for: model)

        // Pressing voice right away starts a clean new session (not blocked as stop echo).
        clock.advance(to: 5_100)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x22]))
        await flushAudio()
        clock.advance(to: 5_400)
        #expect(model.isStreaming)
        #expect(keyEdges() == [true, false, true, false, true, false])

        // Also test HID button press while `.awaitingReopen` cancels cleanly and rejects delayed 04.
        clock.advance(to: 5_420)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        clock.advance(to: 5_540) // sends 0C 01
        #expect(model.smartToggle.isAwaitingReopen)
        clock.advance(to: 5_590)
        model.stopG9N9NHandsFreeOnHIDButton(profileID: nil, button: .left)
        await flushAudio()
        clock.advance(to: 5_900)
        #expect(!model.smartToggle.isActive)
        #expect(keyEdges() == [true, false, true, false, true, false, true, false])
        // Delayed answer to the cancelled MIC_OPEN is rejected without reopening.
        clock.advance(to: 6_000)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x24]))
        await flushAudio()
        clock.advance(to: 6_200)
        #expect(!model.isStreaming)
        #expect(keyEdges() == [true, false, true, false, true, false, true, false])
    }

    /// A stale `00 02` (`AUDIO_STOP`) arriving while `!streaming` and a host `MIC_OPEN` is already
    /// in flight must not clear `hostMicrophoneOpenSentAt`, so the subsequent `04 03 02 XX` reply
    /// is still recognized as answering our `MIC_OPEN` rather than a second physical press.
    @Test func staleAudioStopWhileHostMicOpenInFlightDoesNotClearPendingOpen() async throws {
        let fixture = try makeSmartToggleFixture(
            voiceButtonMode: .smartToggle,
            tapModeEnabled: true
        )
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        defer {
            model.started = false
            bridge.stop()
        }
        let bridgeID = try #require(bridge.deviceIdentifier)
        bridge.prefersCaptureModeMicrophoneOpen = true

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x35]))
        await flushAudio()
        clock.advance(to: 1_090)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        clock.advance(to: 1_210) // sends 0C 01
        #expect(writtenCommands() == [Data([0x0C, 0x01])])
        #expect(model.smartToggle.isAwaitingReopen)

        // Stale 00 02 arrives 16 ms before the remote's answer to our 0C 01.
        clock.advance(to: 1_400)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        clock.advance(to: 1_416)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x36]))
        await flushAudio()

        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: bridgeID))
        #expect(model.isStreaming)
        #expect(writtenCommands() == [Data([0x0C, 0x01])])
        #expect(keyEdges() == [true, false])
    }

    @Test func playbackModeStopWhileHostMicOpenInFlightStillClearsPendingOpen() async throws {
        let fixture = try makeSmartToggleFixture(
            voiceButtonMode: .smartToggle,
            tapModeEnabled: true
        )
        let (model, bridge, clock, flushAudio, _, writtenCommands, _) = fixture
        defer {
            model.started = false
            bridge.stop()
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x35]))
        await flushAudio()
        clock.advance(to: 1_090)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        clock.advance(to: 1_210) // sends Playback-mode 0C 00
        #expect(writtenCommands() == [Data([0x0C, 0x00])])
        #expect(bridge.hostMicrophoneOpenSentAt != nil)
        #expect(!bridge.hostMicrophoneOpenUsedCaptureMode)

        clock.advance(to: 1_400)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        #expect(bridge.hostMicrophoneOpenSentAt == nil)
        #expect(!bridge.microphoneOpened)
    }

    /// Regression for 2026-12-23 18:19–18:20 phase inversion: if an external tap-mode voice tool
    /// opened `Remote Buddy Mic` (`running == true`) and then stopped on its own (`running == false`,
    /// e.g. user clicked cancel/confirm in the voice tool UI), Remote Buddy must close the remote mic
    /// after a brief debounce WITHOUT emitting a stop shortcut tap so the two sides stay in sync.
    @Test func externalVirtualMicClientStopEndsHandsFreeWithoutStopTap() async throws {
        let fixture = try makeSmartToggleFixture(
            voiceButtonMode: .smartToggle,
            tapModeEnabled: true
        )
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        bridge.audioStallTimeout = nil
        defer {
            model.started = false
            bridge.stop()
        }
        let bridgeID = try #require(bridge.deviceIdentifier)
        bridge.prefersCaptureModeMicrophoneOpen = true
        var virtualMicClientRunning = false
        model.companionInputRunningOverride = { virtualMicClientRunning }

        // Start hands-free recording; voice tool has not opened the mic yet (false -> must NOT stop).
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x41]))
        await flushAudio()
        clock.advance(to: 1_090)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        clock.advance(to: 1_210)
        clock.advance(to: 1_490)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x42]))
        await flushAudio()
        clock.advance(to: 1_900)
        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: bridgeID))
        #expect(keyEdges() == [true, false])

        // Voice tool starts reading Remote Buddy Mic (`true`), then has a 100 ms blip (`false -> true`).
        virtualMicClientRunning = true
        model.handleVirtualMicInputRunningChanged(true)
        clock.advance(to: 2_000)
        virtualMicClientRunning = false
        model.handleVirtualMicInputRunningChanged(false)
        clock.advance(to: 2_100)
        virtualMicClientRunning = true
        model.handleVirtualMicInputRunningChanged(true)
        clock.advance(to: 2_500)
        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: bridgeID))
        #expect(model.isStreaming)

        // User cancels in the voice tool UI -> input stays stopped past 250 ms debounce.
        virtualMicClientRunning = false
        model.handleVirtualMicInputRunningChanged(false)
        clock.advance(to: 2_760)
        await flushAudio()
        clock.advance(to: 3_000)

        #expect(!model.smartToggle.isActive)
        #expect(!model.isStreaming)
        #expect(writtenCommands().last == Data([0x0D, 0x00]))
        // Crucial: still only the initial start tap `[true, false]` — NO redundant stop tap!
        #expect(keyEdges() == [true, false])

        // Re-ready the simulated virtual output after `voice_tap_idle` release for headless CI.
        reReadyVirtualAudioOutput(for: model)

        // Next remote press starts a brand-new in-sync recording normally.
        clock.advance(to: 4_000)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x43]))
        await flushAudio()
        clock.advance(to: 4_300)
        #expect(model.isStreaming)
        #expect(keyEdges() == [true, false, true, false])
    }

    /// Regression for 2026-12-23 14:16:19 reconnect handshake race: if `AUDIO_START` arrives before
    /// `CAPS` completes (`ignored_not_ready`), mid-stream ADPCM packets arriving right after `.ready`
    /// must NOT trigger `implicit_audio_race` (which decoded garbled audio and popped up dictation).
    /// Instead, Remote Buddy closes the truncated stream and accepts the next clean `AUDIO_START`.
    @Test func truncatedPreReadyStreamAfterReconnectDoesNotTriggerImplicitAudioRace() async throws {
        let fixture = try makeSmartToggleFixture(
            voiceButtonMode: .smartToggle,
            tapModeEnabled: true
        )
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        defer {
            model.started = false
            bridge.stop()
        }
        let bridgeID = try #require(bridge.deviceIdentifier)

        // Bridge is mid-handshake (awaiting capabilities) when user presses voice button.
        bridge.lifecycle = .awaitingCapabilities(1)
        bridge.capabilitiesConfirmed = false
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x63]))
        await flushAudio()
        #expect(!bridge.streaming)
        #expect(!model.isStreaming)

        // 56 ms later, CAPS finishes and bridge becomes ready.
        clock.advance(to: 1_056)
        bridge.capabilitiesConfirmed = true
        bridge.lifecycle = .ready(1)

        // 23 ms later, mid-stream ADPCM audio arrives from session 0x63.
        clock.advance(to: 1_079)
        bridge.handleAudio(Data(repeating: 0x55, count: 20))
        bridge.handleAudio(Data(repeating: 0xAA, count: 20))
        await flushAudio()
        clock.advance(to: 1_400)

        #expect(!bridge.streaming)
        #expect(!model.isStreaming)
        #expect(keyEdges().isEmpty)
        // Sends MIC_CLOSE once for truncated session 0x63.
        #expect(writtenCommands() == [Data([0x0D, 0x63])])

        // Remote ends the truncated stream with `00 02`, then a clean press `04 03 02 64` succeeds.
        clock.advance(to: 1_450)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        clock.advance(to: 2_000)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x64]))
        await flushAudio()
        clock.advance(to: 2_300)
        #expect(bridge.streaming)
        #expect(model.isStreaming)
        #expect(model.smartToggle.ownerBridgeID == bridgeID)
        #expect(keyEdges() == [true, false])
    }

    @Test func captureContinuationRearmsAudioStallWatchdogForNewSession() async throws {
        let fixture = try makeSmartToggleFixture(
            voiceButtonMode: .smartToggle,
            tapModeEnabled: true
        )
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        defer {
            model.started = false
            bridge.stop()
        }
        var stallNoticeCount = 0
        model.onVoiceAudioStallStopNoticePresented = { _, _, _ in stallNoticeCount += 1 }
        let bridgeID = try #require(bridge.deviceIdentifier)
        bridge.prefersCaptureModeMicrophoneOpen = true

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x37]))
        await flushAudio()
        clock.advance(to: 1_090)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        clock.advance(to: 1_210)
        #expect(writtenCommands() == [Data([0x0C, 0x01])])
        clock.advance(to: 1_400)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x38]))
        await flushAudio()
        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: bridgeID))

        // 1 s later, Capture continuation switches sessionID to 0x39 without new audio packets.
        clock.advance(to: 2_400)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x39]))
        await flushAudio()
        #expect(bridge.streaming)
        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: bridgeID))

        // Original 2 s deadline (3_400) must not fire; re-armed deadline (4_400) must fire.
        clock.advance(to: 3_500)
        #expect(bridge.streaming)
        #expect(stallNoticeCount == 0)

        clock.advance(to: 4_400)
        await flushAudio()
        clock.advance(to: 4_700)
        #expect(!bridge.streaming)
        #expect(!model.smartToggle.isActive)
        #expect(writtenCommands().last == Data([0x0D, 0x00]))
        #expect(stallNoticeCount == 1)
        #expect(keyEdges() == [true, false, true, false])
    }

    @Test func delayedPlaybackAnswerAfterCaptureFallbackDoesNotPersistCaptureModeAndUnconfirmedPreferenceUnlearnsOnTimeout() async throws {
        // Part A: delayed Playback-mode reply (`interaction == 0x00`) after the 1 s Capture fallback
        // must not permanently persist Capture mode.
        let playbackFixture = try makeSmartToggleFixture(
            voiceButtonMode: .smartToggle,
            tapModeEnabled: true
        )
        let (pModel, pBridge, pClock, flushP, _, pCommands, _) = playbackFixture
        defer {
            pModel.started = false
            pBridge.stop()
        }
        let pID = try #require(pBridge.deviceIdentifier)

        pBridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x37]))
        await flushP()
        pClock.advance(to: 1_090)
        pBridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushP()
        pClock.advance(to: 1_210)
        #expect(pCommands() == [Data([0x0C, 0x00])])
        pClock.advance(to: 2_210)
        #expect(pCommands() == [Data([0x0C, 0x00]), Data([0x0C, 0x01])])

        pClock.advance(to: 2_300)
        pBridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushP()
        #expect(pModel.smartToggle.phase == .handsFreeActive(bridgeID: pID))
        #expect(!pBridge.prefersCaptureModeMicrophoneOpen)
        #expect(!pModel.settings.prefersCaptureModeMicrophoneOpen(forBluetoothIdentifier: pID))

        // Part B: restored (unconfirmed) Capture preference that hits reopen_timeout unlearns cleanly
        // so the next reopen starts with Playback mode (`0C 00`) again.
        let unlearnFixture = try makeSmartToggleFixture(
            voiceButtonMode: .smartToggle,
            tapModeEnabled: true
        )
        let (uModel, uBridge, uClock, flushU, _, uCommands, _) = unlearnFixture
        defer {
            uModel.started = false
            uBridge.stop()
        }
        let uID = try #require(uBridge.deviceIdentifier)
        uModel.settings.setPrefersCaptureModeMicrophoneOpen(true, forBluetoothIdentifier: uID)

        uBridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x37]))
        await flushU()
        uClock.advance(to: 1_090)
        uBridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushU()
        uClock.advance(to: 1_210)
        #expect(uCommands() == [Data([0x0C, 0x01])])
        #expect(uBridge.captureModePreferenceRestoredUnconfirmed)

        uClock.advance(to: 6_210)
        await flushU()
        #expect(!uModel.smartToggle.isActive)
        #expect(!uBridge.prefersCaptureModeMicrophoneOpen)
        #expect(!uBridge.captureModePreferenceRestoredUnconfirmed)
        #expect(!uModel.settings.prefersCaptureModeMicrophoneOpen(forBluetoothIdentifier: uID))

        // Advance past the 2 s cancelled-open suppression window from reopen_timeout (6_210)
        // and let voiceTapSession finish its stop tap + voice_tap_idle release.
        uClock.advance(to: 9_000)
        reReadyVirtualAudioOutput(for: uModel)
        uBridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x38]))
        await flushU()
        uClock.advance(to: 9_090)
        uBridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushU()
        uClock.advance(to: 9_210)
        #expect(uCommands().last == Data([0x0C, 0x00]))
    }

    @Test func virtualMicStopAndRapidHIDButtonsEnterClosingWithoutDoubleAbortOrSpuriousStopTap() async throws {
        // Part A: virtual_mic_client_stopped enters .closing before async stop completes, so an
        // overlapping HID button press must not abort with suppressStopTap=false.
        let micFixture = try makeSmartToggleFixture(
            voiceButtonMode: .smartToggle,
            tapModeEnabled: true
        )
        let (mModel, mBridge, mClock, flushM, _, mCommands, mKeyEdges) = micFixture
        mBridge.audioStallTimeout = nil
        defer {
            mModel.started = false
            mBridge.stop()
        }
        let mID = try #require(mBridge.deviceIdentifier)
        mBridge.prefersCaptureModeMicrophoneOpen = true
        var clientRunning = true
        mModel.companionInputRunningOverride = { clientRunning }

        mBridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x41]))
        await flushM()
        mClock.advance(to: 1_090)
        mBridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushM()
        mClock.advance(to: 1_210)
        mClock.advance(to: 1_400)
        mBridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x42]))
        await flushM()
        #expect(mModel.smartToggle.phase == .handsFreeActive(bridgeID: mID))

        clientRunning = false
        mModel.handleVirtualMicInputRunningChanged(false)
        mClock.advance(to: 1_660)
        // Before flushM(), smartToggle must already be in .closing.
        #expect(mModel.smartToggle.phase == .closing(bridgeID: mID))
        mModel.stopG9N9NHandsFreeOnHIDButton(profileID: nil, button: .ok)
        await flushM()
        mClock.advance(to: 1_900)
        #expect(!mModel.smartToggle.isActive)
        #expect(mCommands().last == Data([0x0D, 0x00]))
        #expect(mKeyEdges() == [true, false])

        // Part B: two back-to-back HID button presses before flush enter .closing once.
        let hidFixture = try makeSmartToggleFixture(
            voiceButtonMode: .smartToggle,
            tapModeEnabled: true
        )
        let (hModel, hBridge, hClock, flushH, _, hCommands, hKeyEdges) = hidFixture
        hBridge.audioStallTimeout = nil
        defer {
            hModel.started = false
            hBridge.stop()
        }
        let hID = try #require(hBridge.deviceIdentifier)
        hBridge.prefersCaptureModeMicrophoneOpen = true

        hBridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x20]))
        await flushH()
        hClock.advance(to: 1_090)
        hBridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushH()
        hClock.advance(to: 1_210)
        hClock.advance(to: 1_400)
        hBridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x21]))
        await flushH()
        #expect(hModel.smartToggle.phase == .handsFreeActive(bridgeID: hID))

        hModel.stopG9N9NHandsFreeOnHIDButton(profileID: nil, button: .down)
        #expect(hModel.smartToggle.phase == .closing(bridgeID: hID))
        hModel.stopG9N9NHandsFreeOnHIDButton(profileID: nil, button: .down)
        await flushH()
        hClock.advance(to: 1_700)
        #expect(!hModel.smartToggle.isActive)
        #expect(hCommands() == [Data([0x0C, 0x01]), Data([0x0D, 0x00])])
        #expect(hKeyEdges() == [true, false, true, false])
    }

    @Test func nonZeroAudioDecodedDuringPreparationIsNotWipedByVoiceKeyCompletion() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        bridge.audioStallTimeout = nil
        defer {
            model.started = false
            bridge.stop()
        }
        bridge.deviceInformation.hidVersion = 0x0110
        bridge.prefersCaptureModeMicrophoneOpen = true

        let originalSetter = model.voiceKeyStateSetter
        var injected = false
        model.voiceKeyStateSetter = { mode, isPressed in
            if isPressed, !injected {
                injected = true
                // Decode non-zero audio after voiceSession.begin() and before completion runs.
                model.bluetoothBridge(bridge, didDecode: Array(repeating: Int16(200), count: 480))
            }
            return originalSetter?(mode, isPressed) ?? true
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x7D]))
        await flushAudio()
        #expect(model.voiceSession.bluetoothVoiceHasNonZeroSample)

        // Release at 1.2 s (inside delayedZeroAudioShortTapRange): must stop as a hold, not reopen.
        clock.advance(to: 2_200)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        #expect(!model.smartToggle.isActive)
        #expect(!model.smartToggle.isAwaitingReopen)
        #expect(writtenCommands().isEmpty)
        #expect(keyEdges() == [true, false])
    }

    @Test func remoteStopDuringTransientVirtualMicBlipStillEmitsStopTap() async throws {
        let fixture = try makeSmartToggleFixture(
            voiceButtonMode: .smartToggle,
            tapModeEnabled: true
        )
        let (model, bridge, clock, flushAudio, _, _, keyEdges) = fixture
        bridge.audioStallTimeout = nil
        defer {
            model.started = false
            bridge.stop()
        }
        let bridgeID = try #require(bridge.deviceIdentifier)
        bridge.prefersCaptureModeMicrophoneOpen = true
        var clientRunning = true
        model.companionInputRunningOverride = { clientRunning }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x41]))
        await flushAudio()
        clock.advance(to: 1_090)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        clock.advance(to: 1_210)
        clock.advance(to: 1_400)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x42]))
        await flushAudio()
        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: bridgeID))
        #expect(keyEdges() == [true, false])

        // Transient blip (< 250 ms debounce) after prematureCaptureStopRecoveryWindow:
        // user stops via remote button 100 ms in.
        clock.advance(to: 1_900)
        clientRunning = false
        model.handleVirtualMicInputRunningChanged(false)
        clock.advance(to: 2_000)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        clock.advance(to: 2_300)

        #expect(!model.smartToggle.isActive)
        #expect(keyEdges() == [true, false, true, false])
    }

    @Test func preReadyAudioRefreshesIgnoreWindowAndHostOpenClearsStalePreReadyState() async throws {
        // Part A: pre-ready audio refreshes ignoredPreReadyStreamAt so a >2 s handshake still
        // ignores trailing mid-stream packets right after transitioning to .ready.
        let refreshFixture = try makeSmartToggleFixture(
            voiceButtonMode: .smartToggle,
            tapModeEnabled: true
        )
        let (rModel, rBridge, rClock, flushR, _, rCommands, rKeyEdges) = refreshFixture
        defer {
            rModel.started = false
            rBridge.stop()
        }

        rBridge.lifecycle = .awaitingCapabilities(1)
        rBridge.capabilitiesConfirmed = false
        rBridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x63]))
        await flushR()

        rClock.advance(to: 2_900)
        rBridge.handleAudio(Data(repeating: 0x55, count: 20))
        rClock.advance(to: 3_000)
        rBridge.capabilitiesConfirmed = true
        rBridge.lifecycle = .ready(1)

        // 2.1 s after AUDIO_START, but only 0.2 s after the last pre-ready audio packet.
        rClock.advance(to: 3_100)
        rBridge.handleAudio(Data(repeating: 0xAA, count: 20))
        await flushR()
        #expect(!rBridge.streaming)
        #expect(!rModel.isStreaming)
        #expect(rKeyEdges().isEmpty)
        #expect(rCommands() == [Data([0x0D, 0x63])])

        // Part B: requestMicrophoneOpen() clears stale pre-ready state so implicit audio arriving
        // before AUDIO_START is accepted rather than closed.
        let openFixture = try makeSmartToggleFixture(
            voiceButtonMode: .smartToggle,
            tapModeEnabled: true
        )
        let (oModel, oBridge, oClock, flushO, _, oCommands, _) = openFixture
        defer {
            oModel.started = false
            oBridge.stop()
        }

        oBridge.lifecycle = .awaitingCapabilities(1)
        oBridge.capabilitiesConfirmed = false
        oBridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x63]))
        await flushO()
        oClock.advance(to: 1_050)
        oBridge.capabilitiesConfirmed = true
        oBridge.lifecycle = .ready(1)

        oClock.advance(to: 1_100)
        #expect(oBridge.requestMicrophoneOpen())
        #expect(oBridge.ignoredPreReadyStreamAt == nil)
        oClock.advance(to: 1_120)
        oBridge.handleAudio(Data(repeating: 0x55, count: 20))
        await flushO()
        #expect(oBridge.streaming)
        #expect(oCommands() == [Data([0x0C, 0x00])])
    }

    @Test func playbackModeFastSecondPressIsNotIgnoredAsEchoAndCaptureAbortClearsEchoFlag() async throws {
        // 1. Playback-mode remote (prefersCaptureModeMicrophoneOpen == false):
        //    04 03 02 arriving 89 ms after short-tap 00 02 is a real second press, not an echo.
        let playbackFixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (pModel, pBridge, pClock, flushP, _, _, pKeyEdges) = playbackFixture
        defer {
            pModel.started = false
            pBridge.stop()
        }

        pBridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x53]))
        await flushP()
        pClock.advance(to: 1_210)
        pBridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushP()
        #expect(pModel.smartToggle.isAwaitingReopen)

        pClock.advance(to: 1_299)
        pBridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x54]))
        await flushP()
        #expect(!pBridge.awaitingShortTapEchoStop)
        #expect(!pModel.smartToggle.isActive)
        #expect(pKeyEdges() == [true, false])

        // 2. Capture-mode remote: aborting smart-toggle while awaitingShortTapEchoStop is set
        //    must clear the flag so a later 00 02 is not swallowed.
        let captureFixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (cModel, cBridge, cClock, flushC, _, _, _) = captureFixture
        defer {
            cModel.started = false
            cBridge.stop()
        }
        cBridge.prefersCaptureModeMicrophoneOpen = true

        cBridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x38]))
        await flushC()
        cClock.advance(to: 1_050)
        cBridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushC()
        cClock.advance(to: 1_070)
        cBridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x39]))
        await flushC()
        #expect(cBridge.awaitingShortTapEchoStop)

        cModel.abortG9N9NSmartToggleSession(reason: "test_abort", requestClose: false)
        #expect(!cBridge.awaitingShortTapEchoStop)
    }

    /// Regression for 2026-12-25 14:13:24 (A0 / 26.2 Playback mode):
    /// a second physical press (`04 03 02 54` + paired `0x08`) arriving 89 ms after short-tap
    /// `00 02` must write `MIC_CLOSE` (`0D 54`) immediately, suppress the paired `0x08`, block
    /// late audio past the 300 ms stop cooldown, and re-allow fresh presses after `00 00`.
    @Test func playbackModeSecondPressBeforeReopenClosesRemoteSessionAndSuppressesPairedOpen() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        defer {
            model.started = false
            bridge.stop()
        }

        // 1. Short tap: 04 03 02 53 + 08 -> 210 ms -> 00 02 (enters awaitingReopen, no MIC_OPEN yet).
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x53]))
        bridge.simulateControlPacketForTesting(Data([0x08]))
        await flushAudio()
        clock.advance(to: 1_210)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        #expect(model.smartToggle.isAwaitingReopen)
        #expect(writtenCommands().isEmpty)

        // 2. 89 ms later: second physical press 04 03 02 54, followed 1 ms later by paired 0x08.
        clock.advance(to: 1_299)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x54]))
        #expect(bridge.lastToggleSecondPressAudioStartAt != nil)
        clock.advance(to: 1_300)
        bridge.simulateControlPacketForTesting(Data([0x08]))
        await flushAudio()
        #expect(!model.smartToggle.isActive)
        #expect(!model.isStreaming)
        #expect(keyEdges() == [true, false])
        #expect(writtenCommands() == [Data([0x0D, 0x54])])

        // 3. Audio packets arriving 250–350 ms later (past 300 ms stop cooldown before 00 00)
        //    must stay suppressed instead of triggering implicit_audio_race.
        clock.advance(to: 1_550)
        bridge.handleAudio(Data(repeating: 0x55, count: 160))
        clock.advance(to: 1_650)
        bridge.handleAudio(Data(repeating: 0x55, count: 160))
        await flushAudio()
        #expect(!bridge.streaming)
        #expect(!model.isStreaming)
        #expect(keyEdges() == [true, false])

        // 4. Remote confirms close with 00 00: straggler at +50 ms is dropped by stop cooldown,
        //    while a fresh press at +400 ms (still inside 2 s) starts cleanly.
        clock.advance(to: 1_700)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x00]))
        #expect(bridge.lastToggleSecondPressAudioStartAt == nil)
        await flushAudio()
        clock.advance(to: 1_750)
        bridge.handleAudio(Data(repeating: 0x55, count: 160))
        await flushAudio()
        #expect(!bridge.streaming)
        #expect(!model.isStreaming)

        clock.advance(to: 2_100)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x55]))
        bridge.simulateControlPacketForTesting(Data([0x08]))
        await flushAudio()
        clock.advance(to: 2_300)
        #expect(bridge.streaming)
        #expect(model.isStreaming)
        #expect(keyEdges() == [true, false, true])
    }

    @Test func secondPressAudioStartWhileMicOpenInFlightSuppressesPairedOpenRequest() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        defer {
            model.started = false
            bridge.stop()
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x5F]))
        await flushAudio()
        clock.advance(to: 1_250)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        clock.advance(to: 1_370)
        #expect(writtenCommands() == [Data([0x0C, 0x00])])
        #expect(model.smartToggle.isAwaitingReopen)

        // Second press 04 03 02 60 arrives while 0C 00 is in flight, followed 1 ms later by paired 0x08.
        clock.advance(to: 1_535)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x60]))
        clock.advance(to: 1_536)
        bridge.simulateControlPacketForTesting(Data([0x08]))
        await flushAudio()
        #expect(!model.smartToggle.isActive)
        #expect(!model.isStreaming)
        #expect(keyEdges() == [true, false])
        #expect(writtenCommands() == [Data([0x0C, 0x00])])

        // Delayed 04 00 02 00 closes cleanly with MIC_CLOSE(0x00).
        clock.advance(to: 1_620)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()
        #expect(!model.isStreaming)
        #expect(writtenCommands() == [Data([0x0C, 0x00]), Data([0x0D, 0x00])])
    }

    @Test func simulateReadyAfterStopSurvivesQueuedEngineTeardown() {
        let output = VirtualAudioOutput()
        let device = AudioDeviceInfo(
            id: 202,
            uid: BuddyMicrophoneDevicePolicy.deviceUID,
            name: "Test Remote Buddy Mic"
        )
        for _ in 0..<20 {
            output.simulateReadyForTesting(device: device)
            output.stop()
            output.engineQueue.sync {}
            output.simulateReadyForTesting(device: device)
            output.engineQueue.sync {}
            #expect(output.isReadyForVoicePlayback)
            #expect(output.actualDevice == device)
        }
    }
}
