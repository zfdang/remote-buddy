import AppKit
import AVFoundation
import Combine
import CoreAudio
import CoreBluetooth
import Foundation

extension BridgeAppModel {
    func toggleLongRecording() -> Bool {
        if longRecordingRequested {
            stopLongRecording(reason: "button_toggle")
            return true
        }
        guard isConnected,
              !voiceSession.isActive,
              !smartToggle.isActive,
              longRecordingCloseTimer == nil,
              let bridge = selectedBluetoothBridge
        else {
            AppLogger.shared.write(
                "LONG RECORDING rejected connected=\(isConnected) audio_ready=\(isAudioOutputReady) " +
                    "bluetooth_voice=\(voiceSession.isActive)"
            )
            return false
        }
        longRecordingGeneration &+= 1
        let generation = longRecordingGeneration
        longRecordingBridge = bridge
        longRecordingRequested = true
        if !audio.output.isReadyForVoicePlayback {
            ensureVirtualAudioOutputReady(reason: "long_recording_start") { [weak self] ready in
                guard let self, self.longRecordingRequested,
                      self.longRecordingGeneration == generation else { return }
                _ = self.startLongRecordingAfterAudioReady(ready, generation: generation)
            }
            return true
        }
        return startLongRecordingAfterAudioReady(true, generation: generation)
    }

    @discardableResult
    func startLongRecordingAfterAudioReady(_ ready: Bool, generation: UInt64) -> Bool {
        guard longRecordingRequested, longRecordingGeneration == generation else { return false }
        guard ready, isConnected, !voiceSession.isActive else {
            finishLongRecording(reason: "audio_not_ready")
            return false
        }
        guard let bridge = longRecordingBridge,
              bridge.requestMicrophoneOpen()
        else {
            finishLongRecording(reason: "open_rejected")
            return false
        }
        scheduleLongRecordingOpenTimeout(generation: generation)
        AppLogger.shared.write("LONG RECORDING opening generation=\(generation)")
        return true
    }

    private func scheduleLongRecordingOpenTimeout(generation: UInt64) {
        longRecordingOpenTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + Self.longRecordingOpenTimeout)
        timer.setEventHandler { [weak self] in
            guard let self,
                  self.longRecordingRequested,
                  self.longRecordingGeneration == generation,
                  !self.voiceSession.isActive
            else { return }
            self.longRecordingBridge?.clearUnconfirmedCaptureModePreferenceIfNeeded()
            self.stopLongRecording(reason: "open_timeout")
        }
        longRecordingOpenTimer = timer
        timer.resume()
    }

    func stopLongRecording(reason: String) {
        guard longRecordingRequested else { return }
        longRecordingRequested = false
        longRecordingGeneration &+= 1
        cancelLongRecordingTimers()
        let bridge = longRecordingBridge
        let closeWritten = bridge?.requestMicrophoneClose() ?? false
        if voiceSession.isActive,
           BluetoothVoiceDeviceOwnershipPolicy.matches(bridge?.deviceIdentifier, active: voiceSession.activeDeviceIdentifier) {
            scheduleLongRecordingCloseTimeout(generation: longRecordingGeneration)
        } else {
            longRecordingBridge = nil
        }
        releaseVirtualAudioOutputIfUnused(reason: "long_recording_stopped")
        AppLogger.shared.write(
            "LONG RECORDING stopping reason=\(reason) close_written=\(closeWritten)"
        )
    }

    private func scheduleLongRecordingCloseTimeout(generation: UInt64) {
        longRecordingCloseTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + Self.longRecordingCloseTimeout)
        timer.setEventHandler { [weak self] in
            self?.handleLongRecordingCloseTimeout(generation: generation)
        }
        longRecordingCloseTimer = timer
        timer.resume()
    }

    func handleLongRecordingCloseTimeout(generation: UInt64) {
        guard longRecordingGeneration == generation,
              !longRecordingRequested,
              voiceSession.isActive,
              let bridge = longRecordingBridge,
              BluetoothVoiceDeviceOwnershipPolicy.matches(bridge.deviceIdentifier, active: voiceSession.activeDeviceIdentifier)
        else { return }
        longRecordingCloseTimer = nil
        AppLogger.shared.write("LONG RECORDING close_timeout reconnecting=true")
        bridge.reconnectNow(trigger: .recordingCloseTimeout)
    }

    func finishLongRecording(reason: String) {
        longRecordingBridge = nil
        longRecordingRequested = false
        longRecordingGeneration &+= 1
        cancelLongRecordingTimers()
        releaseVirtualAudioOutputIfUnused(reason: "long_recording_finished")
        AppLogger.shared.write("LONG RECORDING finished reason=\(reason)")
    }

    func cancelLongRecordingTimers() {
        longRecordingOpenTimer?.cancel()
        longRecordingOpenTimer = nil
        longRecordingCloseTimer?.cancel()
        longRecordingCloseTimer = nil
    }

    func scheduleRC003VoiceExtensionOpenTimeout(generation: UInt64) {
        rc003VoiceExtension.openTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + RC003VoiceExtensionController.openTimeout)
        timer.setEventHandler { [weak self] in
            guard let self,
                  self.rc003VoiceExtension.isActive,
                  self.rc003VoiceExtension.isAwaitingReopen,
                  self.rc003VoiceExtension.generation == generation
            else { return }
            self.finishRC003VoiceExtensionTest(reason: "reopen_timeout")
        }
        rc003VoiceExtension.openTimer = timer
        timer.resume()
    }

    func scheduleRC003VoiceExtensionDeadline(generation: UInt64) {
        rc003VoiceExtension.deadlineTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + RC003VoiceExtensionController.maximumDuration)
        timer.setEventHandler { [weak self] in
            guard let self,
                  self.rc003VoiceExtension.isActive,
                  self.rc003VoiceExtension.generation == generation
            else { return }
            self.finishRC003VoiceExtensionTest(reason: "safe_timeout")
        }
        rc003VoiceExtension.deadlineTimer = timer
        timer.resume()
    }

    func startRC003VoiceExtensionTimer() {
        guard rc003VoiceExtension.extensionTimer == nil,
              rc003VoiceExtension.isActive,
              !rc003VoiceExtension.isAwaitingReopen,
              rc003VoiceExtension.didReceiveAudio,
              let bridge = rc003VoiceExtension.bridge
        else { return }
        let generation = rc003VoiceExtension.generation
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(
            deadline: .now() + RC003VoiceExtensionController.interval,
            repeating: RC003VoiceExtensionController.interval
        )
        timer.setEventHandler { [weak self, weak bridge] in
            guard let self,
                  let bridge,
                  self.rc003VoiceExtension.isActive,
                  !self.rc003VoiceExtension.isAwaitingReopen,
                  self.rc003VoiceExtension.generation == generation,
                  self.rc003VoiceExtension.didReceiveAudio
            else { return }
            guard bridge.requestMicrophoneExtend() else {
                AppLogger.shared.write("RC003 EXTENSION MIC_EXTEND failed")
                self.finishRC003VoiceExtensionTest(reason: "extend_rejected")
                return
            }
            AppLogger.shared.write("RC003 EXTENSION MIC_EXTEND sent")
        }
        rc003VoiceExtension.extensionTimer = timer
        timer.resume()
    }

    func finishRC003VoiceExtensionTest(reason: String) {
        guard rc003VoiceExtension.isActive || rc003VoiceExtension.isAwaitingReopen else { return }
        let bridge = rc003VoiceExtension.bridge
        let wasStreaming = voiceSession.isActive
        rc003VoiceExtension.reset()
        if wasStreaming {
            _ = bridge?.requestMicrophoneClose()
            AppLogger.shared.write("RC003 EXTENSION stopping reason=\(reason) close_requested=true")
            return
        }
        voiceSession.activeDeviceIdentifier = nil
        voiceSession.isActive = false
        _ = voiceTapSession.stopVoice()
        releaseVoiceKeyIfNeeded(forceSoftware: false)
        endVoiceSessionIfNeeded(flushAudio: true)
        AppLogger.shared.write("RC003 EXTENSION finished reason=\(reason)")
    }

    /// Immediately ends an active G9N9N Capture hands-free session when another HID button on
    /// the same remote is pressed. On G9N9N A3/26.5 firmware, any non-voice button stops audio
    /// DMA immediately without sending `00 02`; stopping here closes the dictation session right
    /// away instead of waiting for the 2-second audio-stall error banner.
    func stopG9N9NHandsFreeOnHIDButton(
        profileID: UUID?,
        button: RemoteButton
    ) {
        let identifier: UUID
        let phaseName: String
        switch smartToggle.phase {
        case let .handsFreeActive(bridgeID):
            identifier = bridgeID
            phaseName = "hands_free"
        case let .awaitingReopen(bridgeID):
            identifier = bridgeID
            phaseName = "awaiting_reopen"
        default:
            return
        }
        guard let bridge = smartToggle.bridge,
              bridge.deviceIdentifier == identifier,
              (bridge.prefersCaptureModeMicrophoneOpen ||
                  settings.prefersCaptureModeMicrophoneOpen(forBluetoothIdentifier: bridge.deviceIdentifier))
        else { return }
        if let profileID,
           let bridgeProfileID = remoteProfileID(for: bridge),
           bridgeProfileID != profileID {
            return
        }
        AppLogger.shared.write(
            "G9N9N SMART_TOGGLE stop_on_hid_button button=\(button.rawValue) phase=\(phaseName)"
        )
        if bridge.streaming {
            _ = smartToggle.state.enterClosing(bridgeID: identifier)
            cancelG9N9NSmartToggleTimers()
            bridge.stopStreamLocally()
        } else {
            abortG9N9NSmartToggleSession(reason: "hid_button_interrupted", requestClose: true)
        }
    }

    func enterG9N9NSmartToggleAwaitingReopen(
        bridge: BluetoothRemoteBridge,
        identifier: UUID
    ) {
        stopG9N9NHandsFreeMonitoring()
        smartToggle.bridge = bridge
        voiceSession.isActive = false
        voiceSession.loggedBluetoothVoiceAudioDeviceIdentifier = nil
        let generation = smartToggle.state.enterAwaitingReopen(bridgeID: identifier)
        if bridge.awaitingShortTapEchoStop {
            let fallbackDelay = G9N9NSmartToggleState.shortTapEchoStopFallbackDelay
            AppLogger.shared.write(
                "G9N9N SMART_TOGGLE reopen_deferred_for_echo fallback_ms=\(Int((fallbackDelay * 1_000).rounded())) " +
                    "generation=\(generation)"
            )
            smartToggle.reopenDelayTimer = scheduleSmartToggle(fallbackDelay) { [weak self] in
                guard let self,
                      self.smartToggle.isAwaitingReopen,
                      self.smartToggle.generation == generation,
                      self.smartToggle.bridge === bridge,
                      bridge.deviceIdentifier == identifier
                else { return }
                self.smartToggle.reopenDelayTimer = nil
                bridge.awaitingShortTapEchoStop = false
                self.dispatchG9N9NSmartToggleReopen(bridge: bridge, generation: generation)
            }
            return
        }
        let settleDelay = G9N9NSmartToggleState.remainingReopenSettleDelay(
            lastStreamStopAt: bridge.lastVoiceStopAt,
            now: bridge.nowUptime()
        )
        guard settleDelay > 0 else {
            dispatchG9N9NSmartToggleReopen(bridge: bridge, generation: generation)
            return
        }
        AppLogger.shared.write(
            "G9N9N SMART_TOGGLE reopen_scheduled delay_ms=\(Int((settleDelay * 1_000).rounded())) " +
                "generation=\(generation)"
        )
        smartToggle.reopenDelayTimer = scheduleSmartToggle(settleDelay) { [weak self] in
            guard let self,
                  self.smartToggle.isAwaitingReopen,
                  self.smartToggle.generation == generation,
                  self.smartToggle.bridge === bridge,
                  bridge.deviceIdentifier == identifier
            else { return }
            self.smartToggle.reopenDelayTimer = nil
            self.dispatchG9N9NSmartToggleReopen(bridge: bridge, generation: generation)
        }
    }

    private func dispatchG9N9NSmartToggleReopen(
        bridge: BluetoothRemoteBridge,
        generation: UInt64
    ) {
        let opened = bridge.requestMicrophoneOpen()
        AppLogger.shared.write(
            "G9N9N SMART_TOGGLE awaiting_reopen opened=\(opened) generation=\(generation)"
        )
        if opened {
            scheduleG9N9NSmartToggleReopenTimeout(generation: generation)
        } else {
            abortG9N9NSmartToggleSession(reason: "reopen_rejected", requestClose: false)
        }
    }

    func scheduleG9N9NSmartToggleReopenTimeout(generation: UInt64) {
        smartToggle.reopenTimer?.cancel()
        smartToggle.reopenTimer = scheduleSmartToggle(G9N9NSmartToggleState.reopenTimeout) { [weak self] in
            guard let self,
                  self.smartToggle.isAwaitingReopen,
                  self.smartToggle.generation == generation
            else { return }
            self.smartToggle.bridge?.clearUnconfirmedCaptureModePreferenceIfNeeded()
            self.abortG9N9NSmartToggleSession(reason: "reopen_timeout", requestClose: true)
        }
    }

    func startG9N9NHandsFreeMonitoring(bridge: BluetoothRemoteBridge) {
        smartToggle.handsFreeEnteredAt = bridge.nowUptime()
        smartToggle.cancelSegmentTimers()
        scheduleG9N9NSmartToggleDeadline(sessionGeneration: smartToggle.sessionGeneration)
        startVoiceSilenceNoticeMonitoring(sessionGeneration: smartToggle.sessionGeneration)
        startVoiceToolRecordingMonitoring(sessionGeneration: smartToggle.sessionGeneration)
    }

    /// The monitor for the voice tool that is selected now, or `nil` when it is not one we can
    /// watch. Switching tools replaces it, so one tool is never judged by another's state.
    func currentVoiceToolRecordingMonitor() -> VoiceToolRecordingMonitor? {
        let identifier = settings.otherVoiceToolBundleIdentifier
        if voiceToolRecordingMonitor?.bundleIdentifier != identifier {
            voiceToolRecordingMonitor?.end()
            voiceToolRecordingMonitor = identifier.flatMap { makeVoiceToolRecordingMonitor?($0) }
            AppLogger.shared.write("VOICE TOOL recording_monitor bundle=\(identifier ?? "none")")
        }
        return voiceToolRecordingMonitor
    }

    private func startVoiceToolRecordingMonitoring(sessionGeneration: UInt64) {
        let usesTapMode = voiceSession.activeVoiceTarget?.usesTapMode
            ?? settings.effectiveVoiceTapModeEnabled
        guard usesTapMode, voiceSession.activeVoiceTarget?.isAppNative != true else { return }
        currentVoiceToolRecordingMonitor()?.begin(isStartTapSent: { [weak self] in
            self?.voiceTapSession.hasBegunStartTap == true
        }, onEvent: { [weak self] event in
            self?.handleVoiceToolRecordingEvent(event, sessionGeneration: sessionGeneration)
        })
    }

    /// Ends the round without a stop tap once the voice tool itself is no longer recording,
    /// whichever microphone it uses.
    private func handleVoiceToolRecordingEvent(
        _ event: VoiceToolRecordingMonitor.Event,
        sessionGeneration: UInt64
    ) {
        guard smartToggle.isActive, smartToggle.sessionGeneration == sessionGeneration else { return }
        AppLogger.shared.write("G9N9N SMART_TOGGLE voice_tool_recording event=\(event.rawValue)")
        smartToggle.voiceToolIsRecording = event == .started
        let hasWaitingPress = smartToggle.pressAwaitingVoiceTool != nil
        switch event {
        case .started where hasWaitingPress:
            stopHandsFreeForWaitingPress()
        case .started, .stopped:
            handleVirtualMicInputRunningChanged(event == .started)
        case .neverStarted:
            guard case let .handsFreeActive(bridgeID) = smartToggle.phase else { return }
            endHandsFreeAfterVoiceToolStopped(
                bridgeID: bridgeID,
                reason: "voice_tool_never_started",
                restarts: hasWaitingPress
            )
        }
    }

    /// A voice-key press while a watched tool's round is open. Returns `true` when the press is
    /// handled here instead of simply closing the round.
    ///
    /// The press toggles what the tool is really doing. Closing blindly while its start is still
    /// unconfirmed would swallow a retry, or send a stop tap that opens the tool.
    func handleVoiceKeyPressForWatchedTool(bridge: BluetoothRemoteBridge, bridgeID: UUID) -> Bool {
        guard smartToggle.bridge === bridge else { return false }
        switch smartToggle.phase {
        case .closing(bridgeID) where smartToggle.isClosingAfterVoiceToolStopped:
            smartToggle.restartsAfterClose = true
            AppLogger.shared.write("G9N9N SMART_TOGGLE press_queued reason=closing_after_voice_tool_stopped")
            return true
        case .handsFreeActive(bridgeID) where bridge.streaming:
            if smartToggle.pressAwaitingVoiceTool != nil { return true }
            switch currentVoiceToolRecordingMonitor()?.pressMeaning() ?? .stop {
            case .stop:
                return false
            case .startAgain:
                endHandsFreeAfterVoiceToolStopped(
                    bridgeID: bridgeID,
                    reason: "press_after_voice_tool_stopped",
                    restarts: true
                )
            case .undecided:
                AppLogger.shared.write("G9N9N SMART_TOGGLE press_queued reason=voice_tool_start_unconfirmed")
                // The monitor normally answers within the start timeout. If it cannot, treat the
                // press as a stop; the remote gives up on an unanswered press after 3 s.
                smartToggle.pressAwaitingVoiceTool = scheduleSmartToggle(
                    VoiceToolRecordingMonitor.startTimeout + 0.5
                ) { [weak self] in
                    self?.stopHandsFreeForWaitingPress()
                }
            }
            return true
        default:
            return false
        }
    }

    private func stopHandsFreeForWaitingPress() {
        guard let bridge = smartToggle.bridge, case let .handsFreeActive(bridgeID) = smartToggle.phase else { return }
        _ = smartToggle.state.enterClosing(bridgeID: bridgeID)
        cancelG9N9NSmartToggleTimers()
        _ = bridge.requestMicrophoneClose()
        AppLogger.shared.write("G9N9N SMART_TOGGLE stopping reason=queued_press")
    }

    /// The remote has confirmed the close of a round whose tool had stopped, and the user has
    /// pressed the key since: open the microphone again and start the tool.
    func restartHandsFreeAfterClose(bridge: BluetoothRemoteBridge, identifier: UUID) {
        smartToggle.resetVoiceToolState()
        _ = voiceTapSession.cancelVoiceWithoutStopTap()
        AppLogger.shared.write("G9N9N SMART_TOGGLE restarting reason=queued_press")
        enterG9N9NSmartToggleAwaitingReopen(bridge: bridge, identifier: identifier)
    }

    /// The tool's own process is the better witness; fall back to the virtual microphone.
    func isVoiceToolReadingMicrophone() -> Bool? {
        smartToggle.voiceToolIsRecording ?? isCompanionVirtualMicInputRunning()
    }

    func stopG9N9NHandsFreeMonitoring() {
        cancelG9N9NSmartToggleTimers()
        smartToggle.handsFreeEnteredAt = nil
        voiceSilenceNoticeTracker.endSession()
    }

    func scheduleG9N9NSmartToggleDeadline(sessionGeneration: UInt64) {
        smartToggle.deadlineTimer?.cancel()
        let timeoutSeconds = settings.voiceAutoStopDuration.timeInterval
        smartToggle.deadlineTimer = scheduleSmartToggle(timeoutSeconds) { [weak self] in
            guard let self,
                  self.smartToggle.sessionGeneration == sessionGeneration,
                  let bridgeID = self.smartToggle.ownerBridgeID
            else { return }
            let bridge = self.smartToggle.bridge
            let maxMinutes = self.settings.voiceAutoStopDuration.minutes
            let now = bridge?.nowUptime() ?? ProcessInfo.processInfo.systemUptime
            let usesTapMode = self.voiceSession.activeVoiceTarget?.usesTapMode
                ?? self.settings.effectiveVoiceTapModeEnabled
            // Prefer what the tool is really doing; silence on the remote's microphone says
            // nothing about a tool that records from another one.
            let toolIsClosed = self.smartToggle.voiceToolIsRecording.map { !$0 }
                ?? self.voiceSilenceNoticeTracker.isCurrentlySilent(now: now)
            let suppressStopTap = usesTapMode && toolIsClosed
            if bridge?.streaming == true {
                self.smartToggle.suppressNextTapStopOnClose = suppressStopTap
                _ = self.smartToggle.state.enterClosing(bridgeID: bridgeID)
                self.cancelG9N9NSmartToggleTimers()
                _ = bridge?.requestMicrophoneClose()
                AppLogger.shared.write(
                    "G9N9N SMART_TOGGLE stopping reason=safe_timeout max_minutes=\(maxMinutes) " +
                        "suppress_stop_tap=\(suppressStopTap)"
                )
            } else {
                self.abortG9N9NSmartToggleSession(
                    reason: "safe_timeout",
                    requestClose: true,
                    suppressStopTap: suppressStopTap
                )
            }
        }
    }

    static let virtualMicClientStoppedDebounce: TimeInterval = 0.25

    func observeVirtualMicInputClientState() {
        guard let isRunning = isCompanionVirtualMicInputRunning() else { return }
        handleVirtualMicInputRunningChanged(isRunning)
    }

    /// Tracks whether an external dictation tool is actively reading from the separate
    /// `Remote Buddy Mic` input device during tap-mode hands-free recording. If a client
    /// was observed reading (`true`) and then stops (`false`) — e.g. the user cancelled
    /// or finished in the dictation app UI, or the app timed out — stop the remote mic
    /// without emitting a redundant stop shortcut tap so both sides never invert phase.
    func handleVirtualMicInputRunningChanged(_ isRunning: Bool) {
        let usesTapMode = voiceSession.activeVoiceTarget?.usesTapMode
            ?? settings.effectiveVoiceTapModeEnabled
        guard usesTapMode, smartToggle.isActive else { return }
        if isRunning {
            smartToggle.observedVirtualMicClientActive = true
            smartToggle.virtualMicClientStoppedAt = nil
            if smartToggle.clientStoppedDebounceTimer != nil {
                smartToggle.clientStoppedDebounceTimer?.cancel()
                smartToggle.clientStoppedDebounceTimer = nil
            }
            return
        }
        if smartToggle.observedVirtualMicClientActive && smartToggle.virtualMicClientStoppedAt == nil {
            smartToggle.virtualMicClientStoppedAt = smartToggle.bridge?.nowUptime()
                ?? ProcessInfo.processInfo.systemUptime
        }
        guard smartToggle.observedVirtualMicClientActive,
              case .handsFreeActive = smartToggle.phase,
              smartToggle.clientStoppedDebounceTimer == nil
        else { return }
        let sessionGeneration = smartToggle.sessionGeneration
        smartToggle.clientStoppedDebounceTimer = scheduleSmartToggle(
            Self.virtualMicClientStoppedDebounce
        ) { [weak self] in
            guard let self,
                  self.smartToggle.sessionGeneration == sessionGeneration,
                  case let .handsFreeActive(bridgeID) = self.smartToggle.phase,
                  self.smartToggle.observedVirtualMicClientActive
            else { return }
            self.smartToggle.clientStoppedDebounceTimer = nil
            if self.isVoiceToolReadingMicrophone() == true {
                return
            }
            self.endHandsFreeAfterVoiceToolStopped(bridgeID: bridgeID, reason: "virtual_mic_client_stopped")
        }
    }

    private func endHandsFreeAfterVoiceToolStopped(bridgeID: UUID, reason: String, restarts: Bool = false) {
        let isWatchedTool = smartToggle.voiceToolIsRecording != nil
        smartToggle.suppressNextTapStopOnClose = true
        smartToggle.isClosingAfterVoiceToolStopped = isWatchedTool
        smartToggle.restartsAfterClose = restarts
        AppLogger.shared.write(
            "G9N9N SMART_TOGGLE stopping reason=\(reason) suppress_stop_tap=true restarts=\(restarts)"
        )
        if let bridge = smartToggle.bridge,
           bridge.deviceIdentifier == bridgeID,
           bridge.streaming {
            _ = smartToggle.state.enterClosing(bridgeID: bridgeID)
            cancelG9N9NSmartToggleTimers()
            if isWatchedTool {
                // Stay in `.closing` until the remote confirms. Its reply arrives about 0.45 s
                // later and would otherwise end a round that was started in between.
                _ = bridge.requestMicrophoneClose()
            } else {
                bridge.stopStreamLocally()
            }
        } else {
            abortG9N9NSmartToggleSession(reason: reason, requestClose: true, suppressStopTap: true)
        }
    }

    func abortG9N9NSmartToggleSession(
        reason: String,
        requestClose: Bool,
        suppressStopTap: Bool = false
    ) {
        guard smartToggle.isActive else { return }
        let bridge = smartToggle.bridge
        bridge?.awaitingShortTapEchoStop = false
        clearG9N9NSmartToggleState(reason: reason)
        if requestClose {
            _ = bridge?.requestMicrophoneClose()
        }
        voiceSession.end()
        voiceSession.pendingKeyRelease = nil
        if suppressStopTap {
            _ = voiceTapSession.cancelVoiceWithoutStopTap()
        } else {
            _ = voiceTapSession.stopVoice()
        }
        releaseVoiceKeyIfNeeded(forceSoftware: true)
        endVoiceSessionIfNeeded(flushAudio: false)
        releaseVirtualAudioOutputIfUnused(reason: "g9n9n_smart_toggle_\(reason)")
        AppLogger.shared.write(
            "G9N9N SMART_TOGGLE aborted reason=\(reason) suppress_stop_tap=\(suppressStopTap)"
        )
    }

    func startVoiceSilenceNoticeMonitoring(sessionGeneration: UInt64) {
        smartToggle.silenceNoticeTimer?.cancel()
        voiceSilenceNoticeTracker.beginSession()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 1, repeating: 1)
        timer.setEventHandler { [weak self] in
            guard let self,
                  self.smartToggle.sessionGeneration == sessionGeneration,
                  case let .handsFreeActive(bridgeID) = self.smartToggle.phase,
                  let bridge = self.smartToggle.bridge,
                  bridge.deviceIdentifier == bridgeID
            else { return }
            _ = self.evaluateVoiceSilenceNotice(now: bridge.nowUptime())
        }
        smartToggle.silenceNoticeTimer = timer
        timer.resume()
    }

    @discardableResult
    func evaluateVoiceSilenceNotice(now: TimeInterval) -> Bool {
        guard voiceSilenceNoticeTracker.consumePresentationIfDue(now: now) else { return false }
        let localization = LocalizationStore(settings: settings)
        let title = localization.text("voice.silence_notice.title")
        let text = localization.text("voice.silence_notice.body")
        if let onVoiceSilenceNoticePresented {
            onVoiceSilenceNoticePresented(title, text)
        } else {
            voiceSilenceNoticeController.present(
                title: title,
                text: text,
                tier: .tip,
                accessibilityPrefix: NoticeTier.tip.accessibilityPrefixKey.map { localization.text($0) },
                closeAccessibilityLabel: localization.text("notice.accessibility.dismiss")
            )
        }
        return true
    }

    func presentVoiceAudioStallStopNotice(timeoutSeconds: Int) {
        let seconds = max(1, timeoutSeconds)
        let localization = LocalizationStore(settings: settings)
        let title = localization.text("voice.audio_stall_stop_notice.title")
        let text = String(
            format: localization.text("voice.audio_stall_stop_notice.body"),
            locale: localization.locale,
            seconds
        )
        AppLogger.shared.write(
            "VOICE AUDIO_STALL_NOTICE phase=presented timeout_s=\(seconds) tier=\(NoticeTier.error.rawValue)"
        )
        if let onVoiceAudioStallStopNoticePresented {
            onVoiceAudioStallStopNoticePresented(title, text, .error)
        } else {
            voiceSilenceNoticeController.present(
                title: title,
                text: text,
                tier: .error,
                accessibilityPrefix: NoticeTier.error.accessibilityPrefixKey.map { localization.text($0) },
                closeAccessibilityLabel: localization.text("notice.accessibility.dismiss")
            )
        }
    }

    func clearG9N9NSmartToggleState(reason: String) {
        guard smartToggle.isActive else { return }
        cancelG9N9NSmartToggleTimers()
        voiceSilenceNoticeTracker.endSession()
        voiceSilenceNoticeController.dismiss(reason: reason)
        smartToggle.reset()
        AppLogger.shared.write("G9N9N SMART_TOGGLE cleared reason=\(reason)")
    }

    func cancelG9N9NSmartToggleTimers() {
        voiceToolRecordingMonitor?.end()
        smartToggle.cancelTimers()
    }

    /// Purely resets Remote Buddy's local voice/smart-toggle/tap state and closes any open
    /// remote microphone without emitting a host stop tap, so the user can realign Remote Buddy
    /// with a toggle-mode voice tool when the two sides fall out of phase.
    func resetVoiceState() {
        let wasActive = isStreaming ||
            voiceSession.isActive ||
            voiceSession.activeDeviceIdentifier != nil ||
            voiceSession.pendingStart.identifier != nil ||
            voiceSession.pendingKeyRelease != nil ||
            smartToggle.isActive ||
            rc003VoiceExtension.isActive ||
            rc003VoiceExtension.isAwaitingReopen ||
            longRecordingRequested ||
            longRecordingBridge != nil ||
            voiceTapSession.phase != .idle ||
            voiceKeyLatch.isHeld
        if smartToggle.isActive {
            clearG9N9NSmartToggleState(reason: "manual_reset")
        }
        if rc003VoiceExtension.isActive || rc003VoiceExtension.isAwaitingReopen {
            rc003VoiceExtension.reset()
        }
        if longRecordingRequested || longRecordingBridge != nil {
            finishLongRecording(reason: "manual_reset")
        }
        voiceSession.end()
        voiceSession.pendingKeyRelease = nil
        for bridge in connections.bridges.values {
            bridge.closeMicrophoneForManualReset()
        }
        _ = voiceTapSession.cancelVoiceWithoutStopTap()
        releaseVoiceKeyIfNeeded(forceSoftware: true)
        endVoiceSessionIfNeeded(flushAudio: true)
        releaseVirtualAudioOutputIfUnused(reason: "manual_voice_reset")
        AppLogger.shared.write(
            "VOICE RESET manual_reset was_active=\(wasActive) tap_mode=\(settings.effectiveVoiceTapModeEnabled)"
        )
    }
}
