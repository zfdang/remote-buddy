import CoreBluetooth
import Foundation

extension BluetoothRemoteBridge {
    private var supportsHIDVoiceSearchFallback: Bool {
        candidateFamily == .g10sProBT || candidateFamily == .t1Remote
    }

    @discardableResult
    func requestMicrophoneOpen() -> Bool {
        guard !systemSuspension.isSuspended else { return false }
        guard let generation = currentGeneration(),
              ATVVSessionGate.canOpenMicrophone(
                  phase: lifecycle,
                  generation: generation,
                  capabilitiesConfirmed: capabilitiesConfirmed,
                  sampleRate: capabilities.sampleRate,
                  microphoneClosePending: microphoneClosePending
              ),
              !microphoneOpened,
              !streaming,
              !microphoneClosePending
        else {
            AppLogger.shared.write("ATVV MIC_OPEN host_request_rejected")
            return false
        }
        if !prefersCaptureModeMicrophoneOpen,
           settings.prefersCaptureModeMicrophoneOpen(forBluetoothIdentifier: deviceIdentifier) {
            // Remembered from an earlier connection: open in Capture mode straight away so
            // the first hands-free reopen after a relaunch has no 1 s silent fallback gap.
            prefersCaptureModeMicrophoneOpen = true
            captureModePreferenceRestoredUnconfirmed = true
            AppLogger.shared.write("ATVV MIC_OPEN capture_mode_restored")
        }
        let useCaptureMode = prefersCaptureModeMicrophoneOpen
        let submission = submitControlWrite(ATVVProtocol.microphoneOpen(
            version: capabilities.version,
            codec: capabilities.selectedCodec,
            mode: useCaptureMode ? .capture : .playback
        ))
        guard submission.isAccepted else {
            AppLogger.shared.write("ATVV MIC_OPEN host_request_write_failed submission=\(submission.logDescription)")
            return false
        }
        localMicrophoneCloseRequested = false
        cancelledMicrophoneOpenAt = nil
        suspendedRejectedStreamActive = false
        clearIgnoredPreReadyStreamState()
        microphoneOpened = true
        hostMicrophoneOpenSentAt = nowUptime()
        hostMicrophoneOpenUsedCaptureMode = useCaptureMode
        if supportsHIDVoiceSearchFallback {
            scheduleG10MicrophoneOpenTimeout(generation: generation)
        } else if useCaptureMode {
            cancelMicrophoneOpenFallback()
        } else {
            scheduleCaptureModeMicrophoneOpenFallback()
        }
        AppLogger.shared.write("ATVV MIC_OPEN host_request mode=\(useCaptureMode ? "capture" : "playback")")
        return true
    }

    // A successful BLE write does not guarantee that the remote started its microphone.
    private func scheduleG10MicrophoneOpenTimeout(generation: UInt64) {
        cancelMicrophoneOpenFallback()
        let sentAt = hostMicrophoneOpenSentAt
        microphoneOpenFallback = scheduleMicrophoneClose(ATVVProtocol.hostOpenAnswerWindow) { [weak self] in
            guard let self, self.currentGeneration() == generation,
                  self.hostMicrophoneOpenSentAt == sentAt else { return }
            self.expireG10MicrophoneOpenIfNeeded()
        }
    }

    private func expireG10MicrophoneOpenIfNeeded() {
        guard supportsHIDVoiceSearchFallback, microphoneOpened, !streaming, !microphoneClosePending,
              let sentAt = hostMicrophoneOpenSentAt,
              nowUptime() >= sentAt + ATVVProtocol.hostOpenAnswerWindow else { return }
        // Close the host request, not the previous physical session. The normal close path
        // suppresses late audio and retries failed writes.
        sessionID = ATVVProtocol.hostOpenedStreamID
        _ = requestMicrophoneClose()
        clearHostMicrophoneOpenRequest()
        let reason = switch candidateFamily {
        case .t1Remote: "t1_no_audio"
        default: "g10_no_audio"
        }
        AppLogger.shared.write("ATVV MIC_OPEN timeout reason=\(reason)")
    }

    /// Resends `MIC_OPEN` in Capture mode when the Playback-mode request got no `AUDIO_START`.
    func scheduleCaptureModeMicrophoneOpenFallback() {
        cancelMicrophoneOpenFallback()
        guard candidateFamily == .googleATVV || candidateFamily == .googleTVG10,
              capabilities.version >= 0x0100,
              let generation = currentGeneration()
        else { return }
        microphoneOpenFallback = scheduleMicrophoneClose(ATVVProtocol.captureModeOpenFallbackDelay) { [weak self] in
            guard let self,
                  self.currentGeneration() == generation,
                  self.microphoneOpened,
                  !self.streaming,
                  !self.microphoneClosePending,
                  !self.systemSuspension.isSuspended
            else { return }
            self.microphoneOpenFallback = nil
            let submission = self.submitControlWrite(ATVVProtocol.microphoneOpen(
                version: self.capabilities.version,
                codec: self.capabilities.selectedCodec,
                mode: .capture
            ))
            guard submission.isAccepted else {
                AppLogger.shared.write(
                    "ATVV MIC_OPEN capture_mode_fallback_write_failed submission=\(submission.logDescription)"
                )
                return
            }
            self.hostMicrophoneOpenSentAt = self.nowUptime()
            self.hostMicrophoneOpenUsedCaptureMode = true
            AppLogger.shared.write("ATVV MIC_OPEN capture_mode_fallback")
        }
    }

    func cancelMicrophoneOpenFallback() {
        microphoneOpenFallback?.cancel()
        microphoneOpenFallback = nil
    }

    /// Whether an incoming `AUDIO_START` answers the latest host `MIC_OPEN`. Playback-mode
    /// answers report reason `0x00`; the `0C 01` fallback is answered with reason `0x03`
    /// on `A3 / 26.5`, so after the fallback only the timing identifies it.
    func isAnswerToHostMicrophoneOpen(interaction: UInt8?) -> Bool {
        guard let sentAt = hostMicrophoneOpenSentAt else { return false }
        if interaction == 0x00 { return true }
        return hostMicrophoneOpenUsedCaptureMode &&
            nowUptime() - sentAt <= ATVVProtocol.hostOpenAnswerWindow
    }

    func clearHostMicrophoneOpenRequest() {
        cancelMicrophoneOpenFallback()
        hostMicrophoneOpenSentAt = nil
        hostMicrophoneOpenUsedCaptureMode = false
    }

    /// Stream id written in `MIC_CLOSE` / `MIC_EXTEND`. `A3 / 26.5` reports a non-zero id for
    /// host-opened streams but only honours `0x00` for them, as the v1.0 spec defines.
    var microphoneCommandSessionID: UInt8 {
        hostOpenedStream ? ATVVProtocol.hostOpenedStreamID : sessionID
    }

    @discardableResult
    func requestMicrophoneExtend() -> Bool {
        guard microphoneOpened,
              streaming,
              !microphoneClosePending,
              let command = ATVVProtocol.microphoneExtend(
                  version: capabilities.version,
                  sessionID: microphoneCommandSessionID
              )
        else {
            AppLogger.shared.write("ATVV MIC_EXTEND rejected session=\(sessionID)")
            return false
        }
        let submission = submitControlWrite(command)
        guard submission.isAccepted else {
            AppLogger.shared.write(
                "ATVV MIC_EXTEND rejected session=\(sessionID) submission=\(submission.logDescription)"
            )
            return false
        }
        AppLogger.shared.write("ATVV MIC_EXTEND request session=\(sessionID)")
        return true
    }

    @discardableResult
    func requestMicrophoneClose(forceWrite: Bool = false) -> Bool {
        guard forceWrite || microphoneOpened || streaming || microphoneClosePending else { return true }
        localMicrophoneCloseRequested = true
        microphoneKeepalive?.cancel()
        microphoneKeepalive = nil
        cancelAudioStallWatchdog()
        cancelMicrophoneOpenFallback()
        let currentSession = sessionID
        let cancelledOpenAt = ATVVSessionGate.cancelledOpenUptime(
            microphoneOpened: microphoneOpened,
            streaming: streaming,
            now: nowUptime()
        )
        let submission = submitControlWrite(ATVVProtocol.microphoneClose(
            version: capabilities.version,
            sessionID: microphoneCommandSessionID
        ))
        let didWrite = submission.isAccepted
        if didWrite {
            microphoneOpened = false
            microphoneClosePending = false
            microphoneCloseSessionID = nil
            cancelMicrophoneCloseWatchdog()
            cancelledMicrophoneOpenAt = cancelledOpenAt
            if streaming {
                scheduleStreamStopWatchdog(for: currentSession)
            }
        } else {
            microphoneClosePending = true
            microphoneCloseSessionID = currentSession
            if cancelledMicrophoneOpenAt == nil {
                cancelledMicrophoneOpenAt = cancelledOpenAt
            }
            scheduleMicrophoneCloseWatchdog(for: currentSession)
            AppLogger.shared.write(
                "ATVV MIC_CLOSE write_failed session=\(currentSession) pending=true submission=\(submission.logDescription)"
            )
        }
        AppLogger.shared.write(
            "ATVV MIC_CLOSE request session=\(currentSession) written=\(didWrite) submission=\(submission.logDescription)"
        )
        return didWrite
    }

    func scheduleStreamStopWatchdog(for session: UInt8) {
        if streamStopWatchdog != nil {
            guard streamStopWatchdogSessionID != session else { return }
            cancelStreamStopWatchdog()
        }
        let generation = currentGeneration()
        let token = UUID()
        streamStopWatchdogToken = token
        streamStopWatchdogSessionID = session
        streamStopWatchdog = scheduleMicrophoneClose(5) { [weak self] in
            guard let self,
                  self.streaming,
                  self.streamStopWatchdogToken == token,
                  self.currentGeneration() == generation,
                  self.streamStopWatchdogSessionID == self.sessionID
            else { return }
            AppLogger.shared.write("ATVV STREAM_STOP timeout reason=close_unacknowledged session=\(self.sessionID)")
            self.handleRemoteStreamStop(reason: .closeUnacknowledged)
        }
    }

    func cancelStreamStopWatchdog() {
        streamStopWatchdogToken = nil
        streamStopWatchdogSessionID = nil
        streamStopWatchdog?.cancel()
        streamStopWatchdog = nil
    }

    func scheduleAudioStallWatchdog() {
        cancelAudioStallWatchdog()
        guard let timeout = audioStallTimeout,
              timeout > 0,
              streaming,
              !microphoneClosePending,
              streamStopWatchdog == nil,
              let generation = currentGeneration()
        else { return }
        let token = UUID()
        let expectedSession = sessionID
        audioStallWatchdogToken = token
        audioStallWatchdog = scheduleMicrophoneClose(timeout) { [weak self] in
            guard let self,
                  self.audioStallWatchdogToken == token,
                  self.currentGeneration() == generation,
                  self.streaming,
                  self.sessionID == expectedSession,
                  !self.microphoneClosePending,
                  self.streamStopWatchdog == nil
            else { return }
            self.cancelAudioStallWatchdog()
            let elapsedMilliseconds: Int
            if let startedAt = self.lastVoiceStartAt {
                elapsedMilliseconds = max(0, Int(((self.nowUptime() - startedAt) * 1_000).rounded()))
            } else {
                elapsedMilliseconds = 0
            }
            let audioPackets = self.streamAudioDiagnostics.packetCount
            AppLogger.shared.write(
                "ATVV AUDIO stall_timeout session=\(expectedSession) timeout_s=\(Int(timeout.rounded())) " +
                    "elapsed_ms=\(elapsedMilliseconds) audio_packets=\(audioPackets)"
            )
            _ = self.requestMicrophoneClose()
            self.stopStreaming(reason: .audioStallTimeout)
        }
    }

    func cancelAudioStallWatchdog() {
        audioStallWatchdogToken = nil
        audioStallWatchdog?.cancel()
        audioStallWatchdog = nil
    }

    func clearIgnoredPreReadyStreamState() {
        ignoredPreReadyStreamSessionID = nil
        ignoredPreReadyStreamAt = nil
        ignoredPreReadyStreamCloseSent = false
    }

    func clearUnconfirmedCaptureModePreferenceIfNeeded() {
        guard captureModePreferenceRestoredUnconfirmed else { return }
        captureModePreferenceRestoredUnconfirmed = false
        prefersCaptureModeMicrophoneOpen = false
        settings.setPrefersCaptureModeMicrophoneOpen(false, forBluetoothIdentifier: deviceIdentifier)
        AppLogger.shared.write("ATVV MIC_OPEN capture_mode_unlearned reason=reopen_timeout")
    }

    /// Immediately ends an active voice stream from a local trigger (HID button interruption
    /// or external virtual mic client stop) without waiting for the 2-second audio-stall watchdog.
    func stopStreamLocally() {
        let hadUnconfirmedImplicitHostOpen = streaming &&
            awaitingImplicitAudioStartConfirmation &&
            hostMicrophoneOpenSentAt != nil
        _ = requestMicrophoneClose()
        if streaming {
            stopStreaming(reason: .localStop)
        }
        hostOpenedStream = false
        awaitingImplicitAudioStartConfirmation = false
        if hadUnconfirmedImplicitHostOpen {
            cancelledMicrophoneOpenAt = nowUptime()
        }
    }

    func scheduleMicrophoneCloseWatchdog(for session: UInt8) {
        guard microphoneCloseWatchdog == nil else { return }
        let generation = currentGeneration()
        let token = UUID()
        microphoneCloseWatchdogToken = token
        microphoneCloseWatchdog = scheduleMicrophoneClose(5) { [weak self] in
            guard let self,
                  self.microphoneClosePending,
                  self.microphoneCloseWatchdogToken == token,
                  self.currentGeneration() == generation,
                  self.microphoneCloseSessionID == session
            else { return }
            AppLogger.shared.write("ATVV MIC_CLOSE timeout reason=close_retry_exhausted session=\(session)")
            self.microphoneOpened = false
            self.microphoneClosePending = false
            self.microphoneCloseSessionID = nil
            self.cancelMicrophoneCloseWatchdog()
            self.stopStreaming(reason: .closeRetryExhausted)
            self.scheduleReconnect()
        }
    }

    func cancelMicrophoneCloseWatchdog() {
        microphoneCloseWatchdogToken = nil
        microphoneCloseWatchdog?.cancel()
        microphoneCloseWatchdog = nil
    }

    func suspendVoiceTransferState() {
        recordStreamStop(reason: .systemSuspended)
        let needsReconnect = microphoneClosePending ||
            microphoneOpened ||
            acknowledgedWrites.hasPendingWork ||
            unacknowledgedWrites.hasPendingWork
        let wasStreaming = streaming
        let hadVoiceStartNotified = voiceStartNotified
        let stop = BluetoothVoiceStop(self)
        activeStreamSessionID = nil
        streamAudioDiagnostics.reset()
        microphoneOpened = false
        clearHostMicrophoneOpenRequest()
        hostOpenedStream = false
        awaitingImplicitAudioStartConfirmation = false
        awaitingShortTapEchoStop = false
        receivedCaptureContinuationInCurrentStream = false
        lastToggleSecondPressAudioStartAt = nil
        audioDecoder.reset()
        if hadVoiceStartNotified {
            voiceStartNotified = false
            delegate?.bluetoothBridgeDidStopVoice(self, stop: stop)
        }
        if wasStreaming {
            lastStopAt = nowUptime()
        }
        cancelAudioStallWatchdog()
        cancelMicrophoneCloseWatchdog()
        cancelStreamStopWatchdog()
        cancelG10VoiceSearchFallback()
        g10UnpairedVoiceSignalAt = nil
        voiceSessionGeneration &+= 1
        microphoneKeepalive?.cancel()
        microphoneKeepalive = nil
        microphoneKeepaliveCount = 0
        activeStreamKeepaliveIntervalSeconds = nil
        activeStreamMaxKeepaliveExtensions = nil
        microphoneClosePending = false
        microphoneCloseSessionID = nil
        acknowledgedWrites.reset()
        unacknowledgedWrites.reset()
        if needsReconnect, shouldRun {
            AppLogger.shared.write("ATVV MIC_CLOSE suspended_incomplete result=reconnect_needed")
            scheduleReconnect()
        }
    }

    func resetSession(reason: BluetoothVoiceStopReason) {
        recordStreamStop(reason: reason)
        cancelAudioStallWatchdog()
        cancelMicrophoneCloseWatchdog()
        cancelStreamStopWatchdog()
        cancelG10VoiceSearchFallback()
        g10UnpairedVoiceSignalAt = nil
        voiceSessionGeneration &+= 1
        microphoneClosePending = false
        microphoneCloseSessionID = nil
        microphoneKeepalive?.cancel()
        microphoneKeepalive = nil
        microphoneKeepaliveCount = 0
        activeStreamKeepaliveIntervalSeconds = nil
        activeStreamMaxKeepaliveExtensions = nil
        let stop = BluetoothVoiceStop(self)
        audioDecoder.reset()
        if voiceStartNotified {
            voiceStartNotified = false
            delegate?.bluetoothBridgeDidStopVoice(self, stop: stop)
        }
        microphoneOpened = false
        localMicrophoneCloseRequested = false
        cancelledMicrophoneOpenAt = nil
        suspendedRejectedStreamActive = false
        clearHostMicrophoneOpenRequest()
        hostOpenedStream = false
        awaitingImplicitAudioStartConfirmation = false
        awaitingShortTapEchoStop = false
        receivedCaptureContinuationInCurrentStream = false
        lastToggleSecondPressAudioStartAt = nil
        sessionID = 0
        activeStreamSessionID = nil
        streamAudioDiagnostics.reset()
        lastVoiceStartAt = nil
        lastVoiceStopAt = nil
        lastVoiceStartIsPhysicalPress = false
    }

    static func controlWriteType(for properties: CBCharacteristicProperties) -> CBCharacteristicWriteType? {
        if properties.contains(.write) { return .withResponse }
        if properties.contains(.writeWithoutResponse) { return .withoutResponse }
        return nil
    }

    func submitControlWrite(_ data: Data) -> ATVVCommandSubmission {
#if DEBUG
        if let testingControlWriteHandler {
            return testingControlWriteHandler(data) ? .accepted : .rejected(.queueRejected)
        }
#endif
        guard peripheral != nil else { return .rejected(.missingPeripheral) }
        guard let transmitCharacteristic else { return .rejected(.missingCharacteristic) }
        guard let type = Self.controlWriteType(for: transmitCharacteristic.properties) else {
            return .rejected(.unsupportedProperties)
        }
        let accepted = type == .withResponse
            ? acknowledgedWrites.enqueue(data)
            : unacknowledgedWrites.enqueue(data)
        return accepted ? .accepted : .rejected(.queueRejected)
    }

    @discardableResult
    func write(_ data: Data) -> Bool {
        submitControlWrite(data).isAccepted
    }

    func handleWriteReady(peripheral: CBPeripheral, generation: UInt64) {
        guard shouldRun, isCurrent(peripheral), currentGeneration() == generation else { return }
        unacknowledgedWrites.pump()
        if microphoneClosePending, microphoneCloseSessionID == sessionID {
            _ = requestMicrophoneClose()
        }
    }

    func handleWriteResponse(peripheral: CBPeripheral, generation: UInt64,
                             characteristic: CBCharacteristic, error: Error?) {
        guard shouldRun, isCurrent(peripheral), currentGeneration() == generation,
              characteristic === transmitCharacteristic else { return }
        acknowledgedWrites.acknowledge(success: error == nil)
        if microphoneClosePending, microphoneCloseSessionID == sessionID {
            _ = requestMicrophoneClose()
        }
    }

    func closeMicrophoneIfNeeded() {
        _ = requestMicrophoneClose()
    }

    func closeMicrophoneForManualReset() {
        cancelG10VoiceSearchFallback()
        if microphoneOpened || streaming || microphoneClosePending {
            _ = requestMicrophoneClose()
            return
        }
        if hostMicrophoneOpenSentAt != nil {
            cancelMicrophoneOpenFallback()
            cancelledMicrophoneOpenAt = nowUptime()
            AppLogger.shared.write(
                "ATVV MIC_CLOSE manual_reset_deferred_open session=\(sessionID)"
            )
        }
    }

    func requestCapabilitiesIfPossible() {
        guard let generation = currentGeneration(),
              lifecycle.acceptsInitializationCallback(generation: generation)
        else { return }
        guard transmitCharacteristic != nil,
              let audioCharacteristic,
              let controlCharacteristic,
              subscribedUUIDs.contains(audioCharacteristic.uuid),
              subscribedUUIDs.contains(controlCharacteristic.uuid),
              let peripheral
        else { return }
        guard !capabilitiesRequested else { return }
        let capsSubmission = submitControlWrite(ATVVProtocol.getCapabilitiesV10)
        if !capsSubmission.isAccepted {
            AppLogger.shared.write("ATVV CAPABILITIES write_failed submission=\(capsSubmission.logDescription)")
            if candidateFamily == .googleATVV {
                failInitialization(LocalizedMessage("google.remote.unconfirmed_identity"))
            } else {
                scheduleReconnect(bypassCachedTarget: currentAttemptUsesCachedTarget)
            }
            return
        }
        capabilitiesRequested = true
        lifecycle = .awaitingCapabilities(generation)
        state = .discovering
        AppLogger.shared.write("ATVV CAPABILITIES requested name=\(AppLogger.deviceName(peripheral.name ?? "MI RC"))")
        scheduleCapabilitiesRetry(generation: generation)
    }

    func scheduleCapabilitiesRetry(generation: UInt64, after explicitDelay: TimeInterval? = nil) {
        capabilitiesRetryWorkItem?.cancel()
        capabilitiesRetryWorkItem = nil
        guard let delay = explicitDelay ?? BluetoothCapabilitiesRetryPolicy.nextDelay(afterAttempt: capabilitiesRetryAttempt) else {
            capabilitiesRetryToken = nil
            return
        }
        let token = UUID()
        capabilitiesRetryToken = token
        capabilitiesRetryWorkItem = scheduleCapabilitiesRetryOp(delay) { [weak self] in
            self?.performCapabilitiesRetry(generation: generation, token: token)
        }
    }

    func performCapabilitiesRetry(generation: UInt64, token: UUID) {
        guard capabilitiesRetryToken == token else { return }
        capabilitiesRetryToken = nil
        capabilitiesRetryWorkItem = nil
        guard shouldRun,
              !systemSuspension.isSuspended,
              currentGeneration() == generation,
              lifecycle == .awaitingCapabilities(generation),
              !capabilitiesConfirmed
        else { return }
        if acknowledgedWrites.hasPendingWork || unacknowledgedWrites.hasPendingWork {
            let deferral = capabilitiesRetryDeferralCount + 1
            capabilitiesRetryDeferralCount = deferral
            guard deferral <= BluetoothCapabilitiesRetryPolicy.maximumDeferrals else {
                AppLogger.shared.write(
                    "ATVV CAPABILITIES retry_deferred_exhausted deferrals=\(deferral - 1) reason=write_in_flight"
                )
                return
            }
            AppLogger.shared.write(
                "ATVV CAPABILITIES retry_deferred count=\(deferral) reason=write_in_flight"
            )
            scheduleCapabilitiesRetry(
                generation: generation,
                after: BluetoothCapabilitiesRetryPolicy.deferredRetryDelay
            )
            return
        }
        capabilitiesRetryDeferralCount = 0
        let attempt = capabilitiesRetryAttempt + 1
        capabilitiesRetryAttempt = attempt
        let submission = submitControlWrite(ATVVProtocol.getCapabilitiesV10)
        if submission.isAccepted {
            AppLogger.shared.write(
                "ATVV CAPABILITIES retry attempt=\(attempt) name=\(AppLogger.deviceName(peripheral?.name ?? "MI RC"))"
            )
        } else {
            AppLogger.shared.write(
                "ATVV CAPABILITIES retry_write_failed attempt=\(attempt) submission=\(submission.logDescription)"
            )
        }
        scheduleCapabilitiesRetry(generation: generation)
    }

    func cancelCapabilitiesRetry() {
        capabilitiesRetryToken = nil
        capabilitiesRetryWorkItem?.cancel()
        capabilitiesRetryWorkItem = nil
        capabilitiesRetryAttempt = 0
        capabilitiesRetryDeferralCount = 0
    }

    func handleControl(_ data: Data) {
        let bytes = Array(data)
        guard let opcode = bytes.first,
              let generation = currentGeneration()
        else { return }

        if let diagnostic = ATVVProtocol.inboundControlDiagnostic(bytes) {
            AppLogger.shared.write(
                "ATVV CONTROL in peripheral=\(peripheral?.identifier.uuidString ?? "unknown") " +
                    "generation=\(generation) session=\(sessionID) \(diagnostic)"
            )
        }
        switch opcode {
        case 0x0B:
            guard lifecycle.acceptsCapabilities(generation: generation) else {
                AppLogger.shared.write("ATVV CAPS ignored_stale_phase")
                return
            }
            guard let parsed = ATVVCapabilities.parse(data, allowingLegacyLayout: candidateFamily != .googleATVV) else {
                failInitialization(LocalizedMessage("connection.error.invalid_voice_response"))
                return
            }
            if candidateFamily == .googleATVV && !googleReadiness.acceptCapabilities(parsed) {
                rejectUnsupportedAudio(LocalizedMessage("google.remote.unsupported_protocol"))
                return
            }
            if candidateFamily == .g10sProBT && !g10Readiness.acceptCapabilities(parsed) {
                rejectUnsupportedAudio(LocalizedMessage("connection.error.unsupported_16khz_codec"))
                return
            }
            if candidateFamily == .googleTVG10 && !googleTVG10Readiness.acceptCapabilities(parsed) {
                rejectUnsupportedAudio(LocalizedMessage("connection.error.unsupported_codec"))
                return
            }
            if candidateFamily == .t1Remote && !t1Readiness.acceptCapabilities(parsed) {
                rejectUnsupportedAudio(LocalizedMessage("connection.error.unsupported_16khz_codec"))
                return
            }
            deviceInformation.capabilities = parsed
            capabilities = parsed
            AppLogger.shared.write(
                "ATVV CAPS version=\(parsed.version) codec=\(parsed.selectedCodec) frame=\(parsed.frameSize) " +
                    "rate=\(Int(parsed.sampleRate)) format=\(parsed.frameFormat.rawValue)"
            )
            if !ATVVProtocol.supportsAudio(sampleRate: parsed.sampleRate) ||
                !ATVVProtocol.supportsFrameSize(parsed.frameSize) {
                rejectUnsupportedAudio(LocalizedMessage("connection.error.unsupported_codec"))
                return
            }
            capabilitiesConfirmed = true
            cancelCapabilitiesRetry()
            finishInitializationIfReady(generation: generation)
        case 0x08:
            guard lifecycle.acceptsProtocolData(generation: generation) else { return }
            recordG10VoiceSignal()
            let toggleStopRequested = delegate?.bluetoothBridgeShouldCloseStreamingOnRemoteOpenRequest(self) ?? false
            let isToggleFamily = candidateFamily == .t1Remote || candidateFamily == .g10sProBT
            if ATVVSessionGate.shouldCloseStreamingOnRemoteOpenRequest(
                isT1Candidate: isToggleFamily,
                isStreaming: streaming,
                allowsToggleStop: toggleStopRequested
            ) {
                if toggleStopRequested {
                    if delegate?.bluetoothBridgeIsClosingToggleVoice(self) == true,
                       streamStopWatchdog != nil || microphoneClosePending || !microphoneOpened {
                        AppLogger.shared.write("ATVV MIC_OPEN toggle_close_already_pending")
                        return
                    }
                    delegate?.bluetoothBridgeDidRequestStopToggleVoice(self)
                }
                let reason = switch candidateFamily {
                case .g10sProBT: "g10_second_press"
                case .t1Remote: "t1_second_press"
                default: "toggle_second_press"
                }
                if microphoneOpened || streaming || microphoneClosePending {
                    if requestMicrophoneClose() {
                        AppLogger.shared.write("ATVV MIC_CLOSE requested reason=\(reason)")
                    } else {
                        AppLogger.shared.write("ATVV MIC_OPEN toggle_close_already_pending")
                    }
                } else {
                    AppLogger.shared.write("ATVV MIC_CLOSE skipped reason=\(reason) state=idle")
                }
                return
            }
            if ATVVSessionGate.shouldIgnorePairedOpenRequestAfterToggleAudioStart(
                audioStartAt: lastToggleSecondPressAudioStartAt,
                now: nowUptime()
            ) {
                AppLogger.shared.write("ATVV MIC_OPEN ignored_after_toggle_audio_start")
                return
            }
            guard requestMicrophoneOpen() else {
                AppLogger.shared.write("ATVV MIC_OPEN remote_request_ignored")
                return
            }
            AppLogger.shared.write("ATVV MIC_OPEN remote_request")
        case 0x04:
            if candidateFamily == .googleATVV && (bytes.count < 4 || (bytes[2] != 0x01 && bytes[2] != 0x02)) {
                _ = requestMicrophoneClose()
                stopStreaming(reason: .unsupportedCodec)
                return
            }
            guard ATVVSessionGate.canOpenMicrophone(
                phase: lifecycle,
                generation: generation,
                capabilitiesConfirmed: capabilitiesConfirmed,
                sampleRate: capabilities.sampleRate,
                microphoneClosePending: microphoneClosePending
            ) else {
                if !microphoneClosePending,
                   !capabilitiesConfirmed || !lifecycle.acceptsProtocolData(generation: generation) {
                    ignoredPreReadyStreamSessionID = bytes.count >= 4 ? bytes[3] : 0
                    ignoredPreReadyStreamAt = nowUptime()
                    ignoredPreReadyStreamCloseSent = false
                }
                AppLogger.shared.write("ATVV STREAM_START ignored_not_ready")
                return
            }
            clearIgnoredPreReadyStreamState()
            var candidate = capabilities
            if bytes.count >= 3 {
                let codec = bytes[2]
                guard codec == 0x01 || codec == 0x02 else {
                    rejectUnsupportedAudio(LocalizedMessage("connection.error.unsupported_codec"))
                    return
                }
                candidate = ATVVCapabilities(
                    version: capabilities.version,
                    codecs: capabilities.codecs,
                    // AUDIO_START describes this press, not the negotiated button capability.
                    interaction: capabilities.interaction,
                    frameSize: capabilities.frameSize,
                    selectedCodec: codec,
                    sampleRate: codec == 0x02 ? 16_000 : 8_000
                )
            }
            guard ATVVProtocol.supportsAudio(sampleRate: candidate.sampleRate) else {
                rejectUnsupportedAudio(LocalizedMessage("connection.error.unsupported_codec"))
                return
            }
            let incomingInteraction: UInt8? = bytes.count >= 2 ? bytes[1] : nil
            let explicitSessionID: UInt8? = bytes.count >= 4 ? bytes[3] : nil
            let receivedSessionID = explicitSessionID ?? sessionID
            // G10S may answer a host open with interaction 0x03 and its own session ID.
            // Remember the pending press before clearing it, independently of session addressing.
            let pendingHostOpen = !streaming && hostMicrophoneOpenSentAt != nil
            let answersHostOpen = isAnswerToHostMicrophoneOpen(interaction: incomingInteraction)
            if answersHostOpen {
                if hostMicrophoneOpenUsedCaptureMode {
                    captureModePreferenceRestoredUnconfirmed = false
                    if incomingInteraction != 0x00, !prefersCaptureModeMicrophoneOpen {
                        prefersCaptureModeMicrophoneOpen = true
                        settings.setPrefersCaptureModeMicrophoneOpen(true, forBluetoothIdentifier: deviceIdentifier)
                        AppLogger.shared.write("ATVV MIC_OPEN capture_mode_preferred")
                    }
                }
                clearHostMicrophoneOpenRequest()
            }
            if (answersHostOpen && cancelledMicrophoneOpenAt != nil) ||
                ATVVSessionGate.shouldIgnoreStreamAfterCancelledOpen(
                    cancelledAt: cancelledMicrophoneOpenAt,
                    now: nowUptime()
                ) {
                if answersHostOpen {
                    cancelledMicrophoneOpenAt = nil
                }
                write(ATVVProtocol.microphoneClose(
                    version: capabilities.version,
                    sessionID: answersHostOpen ? ATVVProtocol.hostOpenedStreamID : receivedSessionID
                ))
                AppLogger.shared.write(
                    "ATVV STREAM_START ignored_cancelled session=\(receivedSessionID)"
                )
                return
            }
            cancelledMicrophoneOpenAt = nil
            // Initial audio can precede its own AUDIO_START notification.
            let confirmsImplicitStart = streaming &&
                awaitingImplicitAudioStartConfirmation &&
                activeStreamSessionID == nil &&
                (answersHostOpen ||
                    (hostOpenedStream && incomingInteraction == 0x00) ||
                    lastVoiceStartAt.map { nowUptime() - $0 <= Self.g10VoiceSignalWindow } == true)
            if confirmsImplicitStart {
                awaitingImplicitAudioStartConfirmation = false
                clearHostMicrophoneOpenRequest()
                let previousSessionID = sessionID
                capabilities = candidate
                deviceInformation.capabilities = candidate
                sessionID = receivedSessionID
                if let explicitSessionID { activeStreamSessionID = explicitSessionID }
                if answersHostOpen { hostOpenedStream = true }
                if streamStopWatchdog != nil {
                    streamStopWatchdogSessionID = receivedSessionID
                    if !hostOpenedStream, receivedSessionID != previousSessionID {
                        _ = submitControlWrite(ATVVProtocol.microphoneClose(
                            version: capabilities.version,
                            sessionID: microphoneCommandSessionID
                        ))
                    }
                } else {
                    scheduleAudioStallWatchdog()
                }
                AppLogger.shared.write(
                    "ATVV STREAM_START confirmed_implicit session=\(receivedSessionID) " +
                        "host_opened=\(hostOpenedStream) closing=\(streamStopWatchdog != nil)"
                )
                return
            }
            recordG10VoiceSignal(respondingToHostOpen: pendingHostOpen)
            if supportsHIDVoiceSearchFallback, streaming, !answersHostOpen {
                let previousCloseSessionID = microphoneCommandSessionID
                if previousCloseSessionID != receivedSessionID {
                    _ = submitControlWrite(ATVVProtocol.microphoneClose(
                        version: capabilities.version,
                        sessionID: previousCloseSessionID
                    ))
                }
                sessionID = receivedSessionID
                hostOpenedStream = false
                if let explicitSessionID { activeStreamSessionID = explicitSessionID }
                let didClose = requestMicrophoneClose()
                let reason = switch candidateFamily {
                case .t1Remote: "t1_second_press"
                default: "g10_second_press"
                }
                AppLogger.shared.write(
                    "ATVV MIC_CLOSE requested reason=\(reason) " +
                        "session=\(receivedSessionID) previous=\(previousCloseSessionID) written=\(didClose)"
                )
                return
            }
            if streaming,
               hostOpenedStream,
               prefersCaptureModeMicrophoneOpen,
               delegate?.bluetoothBridgeIsHandsFreeToggleVoice(self) == true {
                sessionID = receivedSessionID
                if let explicitSessionID { activeStreamSessionID = explicitSessionID }
                receivedCaptureContinuationInCurrentStream = true
                scheduleAudioStallWatchdog()
                AppLogger.shared.write(
                    "ATVV STREAM_START capture_continuation session=\(receivedSessionID)"
                )
                return
            }
            let isCaptureModeRemote = prefersCaptureModeMicrophoneOpen ||
                settings.prefersCaptureModeMicrophoneOpen(forBluetoothIdentifier: deviceIdentifier)
            if !streaming,
               !answersHostOpen,
               incomingInteraction == 0x03,
               hostMicrophoneOpenSentAt == nil,
               lastVoiceStopReason == .remoteNotification,
               isCaptureModeRemote,
               G9N9NSmartToggleState.isShortTapStopEcho(
                   lastStopAt: lastVoiceStopAt,
                   now: nowUptime()
               ),
               delegate?.bluetoothBridgeHasActiveToggleVoice(self) == true {
                awaitingShortTapEchoStop = true
                AppLogger.shared.write(
                    "ATVV STREAM_START ignored reason=short_tap_stop_echo session=\(receivedSessionID)"
                )
                delegate?.bluetoothBridgeDidObserveShortTapStopEcho(self)
                return
            }
            if delegate?.bluetoothBridgeShouldStopToggleVoiceOnRemoteAudioStart(
                self,
                interaction: answersHostOpen ? 0x00 : incomingInteraction,
                incomingSessionID: explicitSessionID
            ) == true {
                let alreadyClosing = delegate?.bluetoothBridgeIsClosingToggleVoice(self) == true
                if alreadyClosing,
                   explicitSessionID == nil || explicitSessionID == sessionID,
                   streamStopWatchdog != nil || microphoneClosePending || !microphoneOpened {
                    AppLogger.shared.write(
                        "ATVV STREAM_START ignored_closing session=\(receivedSessionID)"
                    )
                    return
                }
                if alreadyClosing, explicitSessionID != nil, explicitSessionID != sessionID {
                    // Re-arm the close watchdog when the remote bumps sessionID mid-close.
                    cancelStreamStopWatchdog()
                }
                sessionID = receivedSessionID
                hostOpenedStream = answersHostOpen
                if let explicitSessionID { activeStreamSessionID = explicitSessionID }
                delegate?.bluetoothBridgeDidRequestStopToggleVoice(self)
                if !streaming {
                    lastToggleSecondPressAudioStartAt = nowUptime()
                }
                if !streaming && hostMicrophoneOpenSentAt != nil {
                    // MIC_OPEN is still in flight; writing MIC_CLOSE now triggers a 0x0C refusal
                    // on G9N9N firmware. Keep hostMicrophoneOpenSentAt intact so the delayed
                    // reply is recognized and closed via shouldIgnoreStreamAfterCancelledOpen.
                    microphoneOpened = false
                    cancelMicrophoneOpenFallback()
                    cancelledMicrophoneOpenAt = nowUptime()
                    AppLogger.shared.write(
                        "ATVV MIC_CLOSE deferred reason=toggle_second_press_audio_start_open_in_flight " +
                            "session=\(receivedSessionID)"
                    )
                    return
                }
                let didClose = requestMicrophoneClose(forceWrite: !streaming)
                if !streaming {
                    cancelledMicrophoneOpenAt = nowUptime()
                }
                AppLogger.shared.write(
                    "ATVV MIC_CLOSE requested reason=toggle_second_press_audio_start " +
                        "session=\(receivedSessionID) written=\(didClose)"
                )
                return
            }
            if ATVVStreamStartPolicy.shouldReplaceStream(
                isStreaming: streaming,
                activeSessionID: activeStreamSessionID,
                incomingSessionID: explicitSessionID
            ) {
                stopStreaming(reason: .sessionReplaced)
            }
            capabilities = candidate
            deviceInformation.capabilities = candidate
            let initiatedByPhysicalPress = microphoneOpened || incomingInteraction == 0x03
            sessionID = receivedSessionID
            hostOpenedStream = answersHostOpen
            awaitingImplicitAudioStartConfirmation = false
            if let explicitSessionID { activeStreamSessionID = explicitSessionID }
            startStreaming(initiatedByPhysicalPress: initiatedByPhysicalPress)
            if answersHostOpen {
                AppLogger.shared.write(
                    "ATVV MIC_OPEN answered session=\(receivedSessionID) " +
                        "interaction=\(incomingInteraction.map { String(format: "0x%02X", $0) } ?? "none")"
                )
            }
        case 0x00:
            guard lifecycle.acceptsProtocolData(generation: generation) else { return }
            if awaitingShortTapEchoStop, !streaming {
                awaitingShortTapEchoStop = false
                let stoppedAt = nowUptime()
                lastVoiceStopAt = stoppedAt
                lastStopAt = stoppedAt
                AppLogger.shared.write("ATVV STREAM_STOP short_tap_stop_echo_finished session=\(sessionID)")
                delegate?.bluetoothBridgeDidFinishShortTapStopEcho(self)
                return
            }
            if !streaming,
               ignoredPreReadyStreamAt != nil {
                let ignoredSession = ignoredPreReadyStreamSessionID ?? 0
                clearIgnoredPreReadyStreamState()
                let stoppedAt = nowUptime()
                lastVoiceStopAt = stoppedAt
                lastStopAt = stoppedAt
                AppLogger.shared.write(
                    "ATVV STREAM_STOP truncated_pre_ready_stream_finished session=\(ignoredSession)"
                )
                return
            }
            if !streaming,
               candidateFamily == .googleATVV || candidateFamily == .googleTVG10,
               hostMicrophoneOpenUsedCaptureMode,
               hostMicrophoneOpenSentAt != nil,
               !localMicrophoneCloseRequested {
                AppLogger.shared.write(
                    "ATVV STREAM_STOP ignored_while_host_open_pending session=\(sessionID)"
                )
                return
            }
            let stopReason: BluetoothVoiceStopReason = (bytes.count > 1 && bytes[1] == 0x00)
                ? .localStop
                : .remoteNotification
            let completesCancelledPreStreamClose = !streaming &&
                stopReason == .localStop &&
                localMicrophoneCloseRequested
            suspendedRejectedStreamActive = false
            handleRemoteStreamStop(reason: stopReason)
            if completesCancelledPreStreamClose {
                cancelledMicrophoneOpenAt = nil
                lastToggleSecondPressAudioStartAt = nil
                lastStopAt = nowUptime()
            }
        case 0x0C:
            guard candidateFamily != .xiaomi, lifecycle.acceptsProtocolData(generation: generation) else { return }
            let isBenignCloseRace = localMicrophoneCloseRequested ||
                ATVVSessionGate.shouldIgnoreStreamAfterCancelledOpen(
                    cancelledAt: cancelledMicrophoneOpenAt,
                    now: nowUptime()
                )
            if isBenignCloseRace {
                let preservedHostOpenSentAt = hostMicrophoneOpenSentAt
                let preservedHostOpenCaptureMode = hostMicrophoneOpenUsedCaptureMode
                let preservedCancelledOpenAt = cancelledMicrophoneOpenAt
                AppLogger.shared.write(
                    "ATVV MIC_REFUSED ignored_during_close session=\(sessionID) " +
                        "local_close=\(localMicrophoneCloseRequested) " +
                        "cancelled_open=\(preservedCancelledOpenAt != nil)"
                )
                handleRemoteStreamStop(reason: .remoteMicrophoneRefused)
                if let preservedHostOpenSentAt, let preservedCancelledOpenAt {
                    hostMicrophoneOpenSentAt = preservedHostOpenSentAt
                    hostMicrophoneOpenUsedCaptureMode = preservedHostOpenCaptureMode
                    cancelledMicrophoneOpenAt = preservedCancelledOpenAt
                }
                return
            }
            handleRemoteStreamStop(reason: .remoteMicrophoneRefused)
            state = .failed(
                candidateFamily == .g10sProBT
                    ? LocalizedMessage("g10s.remote.microphone_refused")
                    : candidateFamily == .googleTVG10
                        ? LocalizedMessage("google_tv_g10.remote.microphone_refused")
                        : candidateFamily == .t1Remote
                            ? LocalizedMessage("t1.remote.microphone_refused")
                            : LocalizedMessage("google.remote.microphone_refused")
            )
            scheduleReconnect(bypassCachedTarget: true)
        case 0x0A:
            guard lifecycle.acceptsProtocolData(generation: generation) else { return }
            guard bytes.count >= 7 else { return }
            let frameNumber = UInt16(bytes[2]) << 8 | UInt16(bytes[3])
            let predictorBits = UInt16(bytes[4]) << 8 | UInt16(bytes[5])
            let predictor = Int(Int16(bitPattern: predictorBits))
            let stepIndex = Int(bytes[6])
            let ignoreContiguousZeroSync = ATVVProtocol.shouldIgnoreContiguousZeroAudioSync(
                deviceInformation: deviceInformation,
                capabilities: capabilities
            )
            audioDecoder.synchronize(
                predictor: predictor,
                stepIndex: stepIndex,
                frameNumber: frameNumber,
                ignoreContiguousZeroSync: ignoreContiguousZeroSync
            )
        default:
            break
        }
    }

    func finishInitializationIfReady(generation: UInt64) {
        guard ATVVSessionGate.canTransitionToReady(
            capabilitiesConfirmed: capabilitiesConfirmed,
            isGoogleCandidate: candidateFamily == .googleATVV,
            googleReady: googleReadiness.isReady,
            isT1Candidate: candidateFamily == .t1Remote,
            t1Ready: t1Readiness.isReady,
            isG10SCandidate: candidateFamily == .g10sProBT,
            g10sReady: g10Readiness.isReady,
            isGoogleTVG10Candidate: candidateFamily == .googleTVG10,
            googleTVG10Ready: googleTVG10Readiness.isReady,
            modelFormatResolved: modelFormatResolved
        ),
        lifecycle == .awaitingCapabilities(generation), let peripheral else { return }
        if candidateFamily == .g10sProBT && g10Readiness.isReady && identifiedModel == nil {
            identifiedModel = .g10sProBT
            delegate?.bluetoothBridge(self, didIdentifyRemoteModel: .g10sProBT)
        } else if candidateFamily == .googleTVG10 && googleTVG10Readiness.isReady && identifiedModel == nil {
            identifiedModel = .googleTVG10
            delegate?.bluetoothBridge(self, didIdentifyRemoteModel: .googleTVG10)
        } else if candidateFamily == .t1Remote && t1Readiness.isReady && identifiedModel == nil {
            identifiedModel = .t1Remote
            delegate?.bluetoothBridge(self, didIdentifyRemoteModel: .t1Remote)
        }
        initializationTimeoutWorkItem?.cancel()
        initializationTimeoutWorkItem = nil
        cancelCapabilitiesRetry()
        reconnectPolicy.reset()
        systemConnectedWakeGate.reset()
        currentAttemptUsesCachedTarget = false
        lifecycle = .ready(generation)
        finishRemoteWakeRecovery(result: "ready")
        let fallbackName = switch candidateFamily {
        case .googleATVV: identifiedModel == .googleStreamerVoiceRemote ? "GY3LE" : "G9N9N"
        case .t1Remote: "T1-Remote"
        case .g10sProBT: "G10_REMOTE"
        case .googleTVG10: "B21"
        case .xiaomi: "MI RC"
        }
        state = .ready(peripheral.name ?? fallbackName)
    }

    func scheduleMicrophoneKeepalive() {
        microphoneKeepalive?.cancel()
        microphoneKeepalive = nil
        guard candidateFamily != .xiaomi, streaming, !microphoneClosePending,
              streamStopWatchdog == nil,
              let generation = currentGeneration() else { return }
        let intervalSeconds = activeStreamKeepaliveIntervalSeconds
            ?? VoiceAutoStopDuration.resolveKeepaliveInterval(from: settings.defaults).intervalSeconds
        microphoneKeepalive = scheduleMicrophoneClose(TimeInterval(intervalSeconds)) { [weak self] in
            guard let self, self.streaming, !self.microphoneClosePending,
                  self.streamStopWatchdog == nil,
                  self.currentGeneration() == generation else { return }
            if self.microphoneKeepaliveCount >= self.maxMicrophoneKeepaliveExtensions {
                AppLogger.shared.write(
                    "ATVV MIC_EXTEND limit_reached session=\(self.sessionID) max_minutes=\(self.settings.voiceAutoStopDuration.minutes)"
                )
                _ = self.requestMicrophoneClose()
                return
            }
            self.microphoneKeepaliveCount += 1
            _ = self.requestMicrophoneExtend()
            self.scheduleMicrophoneKeepalive()
        }
    }

    func startStreaming(initiatedByPhysicalPress: Bool = true) {
        guard !systemSuspension.isSuspended || streaming else {
            _ = requestMicrophoneClose(forceWrite: true)
            suspendedRejectedStreamActive = true
            return
        }
        guard !streaming else { return }
        voiceSessionGeneration &+= 1
        suspendedRejectedStreamActive = false
        if awaitingImplicitAudioStartConfirmation {
            // Keep host-open mode/timestamp until explicit AUDIO_START confirms the stream
            // or the stream stops, while cancelling the Playback->Capture fallback timer.
            cancelMicrophoneOpenFallback()
        } else {
            clearHostMicrophoneOpenRequest()
        }
        awaitingShortTapEchoStop = false
        receivedCaptureContinuationInCurrentStream = false
        lastToggleSecondPressAudioStartAt = nil
        lastVoiceStopReason = nil
        streamStopRecorded = false
        localMicrophoneCloseRequested = false
        cancelStreamStopWatchdog()
        microphoneKeepaliveCount = 0
        let resolvedKeepalive = VoiceAutoStopDuration.resolveKeepaliveInterval(from: settings.defaults)
        let snapshottedMaxExtensions = settings.voiceAutoStopDuration.maxKeepaliveExtensions(
            intervalSeconds: resolvedKeepalive.intervalSeconds
        )
        activeStreamKeepaliveIntervalSeconds = resolvedKeepalive.intervalSeconds
        activeStreamMaxKeepaliveExtensions = snapshottedMaxExtensions
        if resolvedKeepalive.status != .defaultValue {
            AppLogger.shared.write(
                "ATVV MIC_EXTEND keepalive_config status=\(resolvedKeepalive.status.rawValue) " +
                    "raw=\(AppLogger.stableToken(resolvedKeepalive.rawStoredValue ?? "none")) " +
                    "effective_s=\(resolvedKeepalive.intervalSeconds) " +
                    "max_extensions=\(snapshottedMaxExtensions)"
            )
        }
        let partialFrameBytes = audioDecoder.pendingByteCount
        if partialFrameBytes > 0 {
            AppLogger.shared.write(
                "ATVV FRAME discarded session=\(sessionID) reason=stream_start " +
                    "streaming_before=\(streaming) partial_frame_bytes=\(partialFrameBytes)"
            )
        }
        let capturedStartAt = nowUptime()
        guard audioDecoder.beginStream(onStart: { [weak self] in
            guard let self else { return }
            self.voiceStartNotified = true
            self.delegate?.bluetoothBridgeDidStartVoice(self)
        }) else { return }
        streamAudioDiagnostics.reset()
        lastVoiceStartAt = capturedStartAt
        lastVoiceStopAt = nil
        lastVoiceStartIsPhysicalPress = initiatedByPhysicalPress
        lastStopAt = nil
        microphoneOpened = true
        scheduleMicrophoneKeepalive()
        scheduleAudioStallWatchdog()
        AppLogger.shared.write("ATVV STREAM START session=\(sessionID)")
    }

    func recordStreamStop(reason: BluetoothVoiceStopReason) {
        guard streaming || voiceStartNotified, !streamStopRecorded else { return }
        streamStopRecorded = true
        if lastVoiceStopAt == nil {
            lastVoiceStopAt = nowUptime()
        }
        lastVoiceStopReason = reason
        voiceDiagnosticLogger(
            "ATVV STREAM STOP session=\(sessionID) reason=\(reason.rawValue) " +
                "close_requested=\(localMicrophoneCloseRequested) " +
                "partial_frame_bytes=\(audioDecoder.pendingByteCount)"
        )
    }

    var removesAudioDCOffset: Bool {
        candidateFamily == .g10sProBT || candidateFamily == .googleTVG10
    }

    func stopStreaming(reason: BluetoothVoiceStopReason) {
        recordStreamStop(reason: reason)
        let stop = BluetoothVoiceStop(self)
        activeStreamSessionID = nil
        streamAudioDiagnostics.reset()
        microphoneKeepalive?.cancel()
        microphoneKeepalive = nil
        microphoneKeepaliveCount = 0
        activeStreamKeepaliveIntervalSeconds = nil
        activeStreamMaxKeepaliveExtensions = nil
        cancelAudioStallWatchdog()
        cancelStreamStopWatchdog()
        guard streaming else { return }
        voiceSessionGeneration &+= 1
        let gain = settings.gainDB(forBluetoothIdentifier: deviceIdentifier)
        audioDecoder.endStream(
            frameSize: capabilities.frameSize,
            sampleRate: capabilities.sampleRate,
            frameFormat: capabilities.frameFormat,
            gainDB: gain,
            removeDC: removesAudioDCOffset,
            onDecoded: { [weak self] samples in
                guard let self else { return }
                self.delegate?.bluetoothBridge(self, didDecode: samples)
            },
            onStop: { [weak self] in
                guard let self else { return }
                self.voiceStartNotified = false
                self.delegate?.bluetoothBridgeDidStopVoice(self, stop: stop)
            }
        )
        lastStopAt = nowUptime()
    }

    func handleRemoteStreamStop(reason: BluetoothVoiceStopReason) {
        cancelG10VoiceSearchFallback()
        recordStreamStop(reason: reason)
        clearHostMicrophoneOpenRequest()
        hostOpenedStream = false
        awaitingImplicitAudioStartConfirmation = false
        microphoneOpened = false
        microphoneClosePending = false
        microphoneCloseSessionID = nil
        cancelMicrophoneCloseWatchdog()
        cancelStreamStopWatchdog()
        stopStreaming(reason: reason)
        localMicrophoneCloseRequested = false
    }

    func handleAudio(_ data: Data) {
        guard let generation = currentGeneration(),
              ATVVSessionGate.canOpenMicrophone(
                phase: lifecycle,
                generation: generation,
                capabilitiesConfirmed: capabilitiesConfirmed,
                sampleRate: capabilities.sampleRate,
                microphoneClosePending: microphoneClosePending
              )
        else {
            if !microphoneClosePending,
               !capabilitiesConfirmed || currentGeneration().map({ !lifecycle.acceptsProtocolData(generation: $0) }) == true {
                if ignoredPreReadyStreamSessionID == nil {
                    ignoredPreReadyStreamSessionID = 0
                }
                ignoredPreReadyStreamAt = nowUptime()
                ignoredPreReadyStreamCloseSent = false
            }
            AppLogger.shared.write("ATVV AUDIO ignored_not_ready")
            return
        }
        if ATVVSessionGate.shouldIgnoreStreamAfterCancelledOpen(
            cancelledAt: cancelledMicrophoneOpenAt,
            now: nowUptime()
        ) {
            AppLogger.shared.write("ATVV AUDIO ignored_cancelled_open")
            return
        }
        cancelledMicrophoneOpenAt = nil
        if !streaming {
            if suspendedRejectedStreamActive {
                AppLogger.shared.write("ATVV AUDIO ignored_suspended_rejected_stream session=\(sessionID)")
                return
            }
            let receivedAt = nowUptime()
            if hostMicrophoneOpenSentAt == nil, let ignoredAt = ignoredPreReadyStreamAt {
                if ATVVSessionGate.shouldIgnoreTruncatedPreReadyStream(
                    ignoredAt: ignoredAt,
                    now: receivedAt
                ) {
                    if !ignoredPreReadyStreamCloseSent {
                        let ignoredSession = ignoredPreReadyStreamSessionID ?? 0
                        let submission = submitControlWrite(ATVVProtocol.microphoneClose(
                            version: capabilities.version,
                            sessionID: ignoredSession
                        ))
                        if submission.isAccepted {
                            ignoredPreReadyStreamCloseSent = true
                        }
                        AppLogger.shared.write(
                            "ATVV AUDIO ignored_truncated_pre_ready_stream session=\(ignoredSession) " +
                                "bytes=\(data.count) close_written=\(submission.isAccepted)"
                        )
                    }
                    return
                }
                clearIgnoredPreReadyStreamState()
            } else if hostMicrophoneOpenSentAt != nil {
                clearIgnoredPreReadyStreamState()
            }
            let cooldown = ATVVSessionGate.audioAfterStopCooldown(
                isT1Candidate: candidateFamily == .t1Remote || candidateFamily == .g10sProBT
            )
            if let lastStopAt, ATVVSessionGate.shouldIgnoreAudioAfterStop(
                stoppedAt: lastStopAt,
                now: receivedAt,
                cooldown: cooldown
            ) {
                let delayMilliseconds = max(
                    0,
                    Int(((receivedAt - lastStopAt) * 1_000).rounded())
                )
                AppLogger.shared.write(
                    "ATVV AUDIO ignored_after_stop session=\(sessionID) " +
                        "delay_ms=\(delayMilliseconds) bytes=\(data.count)"
                )
                return
            }
            let respondingToHostOpen = hostMicrophoneOpenSentAt != nil
            recordG10VoiceSignal(respondingToHostOpen: respondingToHostOpen)
            if respondingToHostOpen {
                hostOpenedStream = true
            }
            awaitingImplicitAudioStartConfirmation = true
            startStreaming(initiatedByPhysicalPress: microphoneOpened || capabilities.interaction == 0x03)
            if !streaming {
                clearHostMicrophoneOpenRequest()
                hostOpenedStream = false
                awaitingImplicitAudioStartConfirmation = false
                return
            }
            AppLogger.shared.write("ATVV STREAM implicit_audio_race")
        }
        streamAudioDiagnostics.recordPacket(byteCount: data.count, at: nowUptime(), date: nowDate())
        scheduleAudioStallWatchdog()

        let accepted = audioDecoder.append(
            data,
            frameSize: capabilities.frameSize,
            sampleRate: capabilities.sampleRate,
            frameFormat: capabilities.frameFormat,
            gainDB: settings.gainDB(forBluetoothIdentifier: deviceIdentifier),
            removeDC: removesAudioDCOffset,
            ignoreContiguousZeroSync: ATVVProtocol.shouldIgnoreContiguousZeroAudioSync(
                deviceInformation: deviceInformation,
                capabilities: capabilities
            )
        ) { [weak self] samples in
            guard let self else { return }
            self.delegate?.bluetoothBridge(self, didDecode: samples)
        }
        if !accepted {
            AppLogger.shared.write("ATVV AUDIO rejected reason=decode_backlog")
            _ = requestMicrophoneClose()
            stopStreaming(reason: .decodeBacklog)
        }
    }

    private static let g10VoiceSignalWindow: TimeInterval = 0.12

    // HID and ATVV arrive on separate callbacks. Pair one rising edge with one remote
    // signal in either order, without consuming the next independent press.
    private func recordG10VoiceSignal(respondingToHostOpen: Bool = false) {
        guard supportsHIDVoiceSearchFallback else { return }
        // A host reply belongs to the preceding HID edge or 0x08, never to the next press.
        if !respondingToHostOpen {
            g10UnpairedVoiceSignalAt = g10VoiceSearchFallback == nil ? nowUptime() : nil
        }
        cancelG10VoiceSearchFallback()
    }

    func cancelG10VoiceSearchFallback() {
        g10VoiceSearchFallback?.cancel()
        g10VoiceSearchFallback = nil
    }

    /// G10S Pro BT and T1-Remote may emit only Consumer AC Search (0x0221) on a voice press.
    /// If no `0x04`/`0x08` arrives within 120 ms, open (only when the press started idle in the
    /// same voice session generation) or close (if already streaming) from the host side.
    func handleHIDVoiceSearchFallback(delay: TimeInterval = BluetoothRemoteBridge.g10VoiceSignalWindow) {
        guard supportsHIDVoiceSearchFallback,
              lifecycle.isReady,
              capabilitiesConfirmed
        else { return }
        if let signalAt = g10UnpairedVoiceSignalAt {
            g10UnpairedVoiceSignalAt = nil
            if nowUptime() - signalAt <= Self.g10VoiceSignalWindow { return }
        }
        cancelG10VoiceSearchFallback()
        let startedIdle = !streaming
        let capturedSessionGeneration = voiceSessionGeneration
        g10VoiceSearchFallback = scheduleMicrophoneClose(delay) { [weak self] in
            guard let self,
                  self.supportsHIDVoiceSearchFallback,
                  self.lifecycle.isReady,
                  self.capabilitiesConfirmed
            else { return }
            self.g10VoiceSearchFallback = nil
            self.expireG10MicrophoneOpenIfNeeded()
            let reason = switch self.candidateFamily {
            case .t1Remote: "t1_hid_search_fallback"
            default: "g10_hid_search_fallback"
            }
            if self.streaming {
                let closed = self.requestMicrophoneClose()
                AppLogger.shared.write("ATVV MIC_CLOSE requested reason=\(reason) written=\(closed)")
            } else if startedIdle,
                      capturedSessionGeneration == self.voiceSessionGeneration,
                      !self.microphoneOpened,
                      !self.microphoneClosePending {
                let opened = self.requestMicrophoneOpen()
                AppLogger.shared.write("ATVV MIC_OPEN requested reason=\(reason) written=\(opened)")
            }
        }
    }

    func rejectUnsupportedAudio(_ message: LocalizedMessage) {
        state = .failed(message)
        closeMicrophoneIfNeeded()
        resetSession(reason: .unsupportedAudio)
        scheduleReconnect(bypassCachedTarget: true)
    }

    func failInitialization(_ message: LocalizedMessage) {
        let generationText = currentGeneration().map(String.init) ?? "none"
        let peripheralState = peripheral.map { String($0.state.rawValue) } ?? "none"
        AppLogger.shared.write(
            "BLE INITIALIZATION failed reason=\(message.key) phase=\(lifecycle) " +
                "generation=\(generationText) peripheral_state=\(peripheralState)"
        )
        state = .failed(message)
        resetSession(reason: .initializationFailed)
        scheduleReconnect(bypassCachedTarget: true)
    }
}
