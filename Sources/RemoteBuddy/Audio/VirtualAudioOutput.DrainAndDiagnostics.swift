import CoreAudio
import Foundation

extension VirtualAudioOutput {
    func endSession() {
        flushPlayer()
    }

    func endSessionAfterDraining(
        source: String = "unspecified",
        operationID: UInt64? = nil,
        maximumDelay: TimeInterval? = 0.75,
        trailingSilenceDuration: TimeInterval = 0,
        completion: @escaping () -> Void
    ) {
        endSessionAfterDraining(
            source: source,
            operationID: operationID,
            maximumDelay: maximumDelay,
            trailingSilenceDuration: trailingSilenceDuration
        ) { _ in
            completion()
        }
    }

    func endSessionAfterDraining(
        source: String = "unspecified",
        operationID: UInt64? = nil,
        maximumDelay: TimeInterval? = 0.75,
        trailingSilenceDuration: TimeInterval = 0,
        completion: @escaping (VirtualAudioDrainOutcome) -> Void
    ) {
        let canAppendTrailingSilence = trailingSilenceDuration > 0 && isPlaybackReady && cachedOutputState.hasDirectSession
        let trailingSamples = canAppendTrailingSilence
            ? max(0, Int((trailingSilenceDuration * Self.sourceSampleRate).rounded()))
            : 0
        let trailingChunkCount = trailingSamples > 0
            ? (trailingSamples + VoicePlaybackQueueCapacity.maximumChunkSamples - 1) / VoicePlaybackQueueCapacity.maximumChunkSamples
            : 0

        playbackLock.lock()
        nextDrainOperationID &+= 1
        let resolvedOperationID = operationID ?? nextDrainOperationID
        let now = uptime()
        let request = DrainRequest(
            source: source,
            operationID: resolvedOperationID,
            startedAtUptime: now,
            requestedOnMainThread: Thread.isMainThread,
            deadline: maximumDelay.map { now + max(0, $0) },
            completion: completion
        )
        let wasWaiting = !drainRequests.isEmpty
        let trailingGeneration = playbackGeneration
        if trailingSamples > 0 {
            pendingTrailingSilenceBufferCount += trailingChunkCount
            pendingTrailingSilenceSampleCount += trailingSamples
        }
        let pendingBuffers = pendingVoiceBufferCount
        let pendingSamples = pendingVoiceSampleCount
        let totalPendingBuffers = pendingVoiceBufferCount + pendingTrailingSilenceBufferCount
        let shouldCompleteImmediately = totalPendingBuffers == 0 && !wasWaiting
        let generation: UInt64?
        if !shouldCompleteImmediately {
            drainRequests.append(request)
        }
        if totalPendingBuffers > 0 {
            drainGeneration &+= 1
            generation = drainGeneration
        } else {
            // An existing completion owns the zero-pending transition.
            generation = nil
        }
        // An untimed waiter adds no deadline of its own and cannot remove the
        // fallback for other waiters sharing this playback.
        let sharedDeadline = drainRequests.compactMap(\.deadline).max()
        playbackLock.unlock()

        let trailingField = trailingSamples > 0
            ? " trailing_silence_ms=\(Self.milliseconds(Double(trailingSamples) / Self.sourceSampleRate))"
            : ""
        logger(
            "AUDIO DRAIN operation_id=\(resolvedOperationID) source=\(source) " +
                "phase=requested result=pending pending_buffers=\(pendingBuffers) " +
                "pending_samples=\(pendingSamples) timeout_ms=\(Self.milliseconds(maximumDelay))" +
                "\(trailingField) joined_existing=\(wasWaiting)"
        )

        if shouldCompleteImmediately {
            drainReporter.complete(
                [request],
                outcome: .normal,
                phase: "completed",
                result: "normal",
                reason: "no_pending",
                pendingBuffers: 0,
                pendingSamples: 0,
                telemetry: cachedOutputState.lastTelemetry
            )
            return
        }
        if trailingSamples > 0 {
            enqueueTrailingSilenceOnEngineQueue(sampleCount: trailingSamples, generation: trailingGeneration)
        }
        if let sharedDeadline, let generation {
            _ = scheduleDrainDeadline(max(0, sharedDeadline - now)) { [weak self] in
                self?.finishDrainIfNeeded(generation: generation)
            }
        }
    }

    private func enqueueTrailingSilenceOnEngineQueue(sampleCount: Int, generation: UInt64) {
        engineQueue.async { [weak self] in
            guard let self else { return }
            self.playbackLock.lock()
            let isCurrent = generation == self.playbackGeneration
            self.playbackLock.unlock()
            guard isCurrent else { return }
            guard self.activeDeviceID != nil else {
                self.stopOnEngineQueue()
                return
            }
            self.driverDrainDeadlineUptime = nil
            var remaining = sampleCount
            while remaining > 0 {
                let slice = min(remaining, VoicePlaybackQueueCapacity.maximumChunkSamples)
                self.queuedChunks.append(QueuedChunk(
                    samples: nil,
                    silenceFrameCount: slice,
                    generation: generation,
                    deliveryGeneration: 0,
                    isPreRoll: false,
                    kind: .trailingSilence
                ))
                remaining -= slice
            }
            self.ensurePacerTimerRunningOnEngineQueue()
            self.pumpPacerOnEngineQueue()
        }
    }

    func cancelPendingDrain() {
        playbackLock.lock()
        let cancelledRequests = drainRequests
        let pendingBuffers = pendingVoiceBufferCount
        let pendingSamples = pendingVoiceSampleCount
        drainRequests.removeAll(keepingCapacity: true)
        drainGeneration &+= 1
        playbackLock.unlock()
        drainReporter.complete(
            cancelledRequests,
            outcome: .forced,
            phase: "cancelled",
            result: "cancelled",
            reason: "explicit_cancel",
            pendingBuffers: pendingBuffers,
            pendingSamples: pendingSamples
        )
    }

    func logWhenPendingVoiceAudioDrains(context: String) {
        playbackLock.lock()
        let alreadyDrained = pendingVoiceBufferCount == 0
        if !alreadyDrained {
            pendingDrainLogContexts.append(context)
        }
        playbackLock.unlock()
        if alreadyDrained {
            AppLogger.shared.write("AUDIO PLAYBACK drained \(context) pending_buffers=0")
        }
    }

    func flushPlayer() {
        playbackLock.lock()
        let interrupted = interruptPendingPlaybackLocked()
        playbackLock.unlock()
        completeInterruptedPlayback(interrupted, reason: "player_flush")
    }

    private func interruptPendingPlaybackLocked() -> (
        contexts: [String], buffers: Int, samples: Int, drains: [DrainRequest]
    ) {
        let interruptedContexts = pendingVoiceBufferCount > 0 ? pendingDrainLogContexts : []
        let interruptedBuffers = pendingVoiceBufferCount
        let interruptedSamples = pendingVoiceSampleCount
        playbackCounters.interruptedBuffers += pendingVoiceBufferCount
        playbackCounters.interruptedSamples += pendingVoiceSampleCount
        recordPendingDeliveriesAsInterrupted()
        pendingVoiceBufferCount = 0
        pendingVoiceSampleCount = 0
        pendingStartupLeadSampleCount = 0
        pendingTrailingSilenceBufferCount = 0
        pendingTrailingSilenceSampleCount = 0
        pendingPreRollSampleCount = 0
        preRollSampleBudget = 0
        playbackGeneration &+= 1
        pendingDrainLogContexts.removeAll()
        // Taken before the teardown below so a nested `stop()` cannot pick it up a second
        // time, and invoked afterwards so it never runs against a half-restarted player.
        // An interruption is an outcome and must answer the waiter exactly once: dropping
        // it here strands the caller on a drain that can never report back, because the
        // fallback timer armed by `endSessionAfterDraining` is invalidated by the
        // generation bump below.
        let interruptedDrains = drainRequests
        drainRequests.removeAll(keepingCapacity: true)
        drainGeneration &+= 1
        return (interruptedContexts, interruptedBuffers, interruptedSamples, interruptedDrains)
    }

    private func completeInterruptedPlayback(
        _ interrupted: (contexts: [String], buffers: Int, samples: Int, drains: [DrainRequest]),
        reason: String
    ) {
        for context in interrupted.contexts {
            AppLogger.shared.write("AUDIO PLAYBACK interrupted \(context)")
        }
        let drainReporter = self.drainReporter
        resetAndRestartPlayer {
            drainReporter.complete(
                interrupted.drains,
                outcome: .forced,
                phase: "completed",
                result: "forced",
                reason: reason,
                pendingBuffers: 0,
                pendingSamples: 0,
                interruptedBuffers: interrupted.buffers,
                interruptedSamples: interrupted.samples
            )
        }
    }

    private func resetAndRestartPlayer(completion: @escaping @Sendable () -> Void) {
        let restartSession: @Sendable () -> Void = { [weak self] in
            defer { completion() }
            guard let self else { return }
            self.stopPacerTimerOnEngineQueue()
            self.queuedChunks.removeAll()
            self.inFlightChunks.removeAll()
            self.nextPushDeadlineUptime = 0
            self.driverDrainDeadlineUptime = nil
            guard let deviceID = self.activeDeviceID, let sessionToken = self.activeSessionToken else { return }
            let status = self.transport.flushSession(deviceID: deviceID, sessionToken: sessionToken)
            if status != noErr {
                AppLogger.shared.write(
                    "AUDIO ERROR session_flush_failed " +
                        AppLogger.errorFields(domain: "os_status", code: Int(status)) +
                        " state={\(self.diagnosticState())}"
                )
                self.stopOnEngineQueue()
                self.notifyConfigurationChange()
                return
            }
            if let telemetry = self.transport.telemetry(deviceID: deviceID) {
                self.updateOutputState { $0.lastTelemetry = telemetry }
            }
        }
        if DispatchQueue.getSpecific(key: engineQueueKey) != nil {
            restartSession()
        } else {
            engineQueue.async(execute: restartSession)
        }
    }

    func scheduledStartupLeadDidFinish(sampleCount: Int, generation: UInt64) {
        playbackLock.lock()
        if generation == playbackGeneration {
            pendingStartupLeadSampleCount = max(0, pendingStartupLeadSampleCount - sampleCount)
        }
        playbackLock.unlock()
    }

    func scheduledTrailingSilenceDidFinish(sampleCount: Int, generation: UInt64) {
        let onEngineQueue = DispatchQueue.getSpecific(key: engineQueueKey) != nil
        var completedDrainRequests: [DrainRequest] = []
        var hasDrainWaiters = false
        playbackLock.lock()
        guard generation == playbackGeneration else {
            playbackLock.unlock()
            return
        }
        pendingTrailingSilenceBufferCount = max(0, pendingTrailingSilenceBufferCount - 1)
        pendingTrailingSilenceSampleCount = max(0, pendingTrailingSilenceSampleCount - sampleCount)
        let allDrainedToZero = pendingVoiceBufferCount == 0 && pendingTrailingSilenceBufferCount == 0
        if allDrainedToZero {
            hasDrainWaiters = !drainRequests.isEmpty
            if !onEngineQueue, hasDrainWaiters {
                completedDrainRequests = drainRequests
                drainRequests.removeAll(keepingCapacity: true)
                drainGeneration &+= 1
            }
        }
        playbackLock.unlock()
        guard allDrainedToZero else { return }
        var latestTelemetry = cachedOutputState.lastTelemetry
        if onEngineQueue, let deviceID = activeDeviceID,
           let telemetry = transport.telemetry(deviceID: deviceID) {
            latestTelemetry = telemetry
            updateOutputState { $0.lastTelemetry = telemetry }
        }
        if onEngineQueue, hasDrainWaiters {
            if shouldWaitForDriverDrain(latestTelemetry) {
                driverDrainDeadlineUptime = uptime() + Self.maxDriverDrainWaitSeconds
                return
            }
            playbackLock.lock()
            if pendingVoiceBufferCount == 0, pendingTrailingSilenceBufferCount == 0, !drainRequests.isEmpty {
                completedDrainRequests = drainRequests
                drainRequests.removeAll(keepingCapacity: true)
                drainGeneration &+= 1
            }
            playbackLock.unlock()
        }
        guard !completedDrainRequests.isEmpty else { return }
        drainReporter.complete(
            completedDrainRequests,
            outcome: .normal,
            phase: "completed",
            result: "normal",
            reason: "buffers_drained",
            pendingBuffers: 0,
            pendingSamples: 0,
            telemetry: latestTelemetry
        )
    }

    func scheduledVoiceBufferDidFinish(
        sampleCount: Int,
        generation: UInt64,
        deliveryGeneration: Int,
        isPreRoll: Bool = false
    ) {
        let onEngineQueue = DispatchQueue.getSpecific(key: engineQueueKey) != nil
        var completedDrainRequests: [DrainRequest] = []
        var hasDrainWaiters = false
        var drainedContexts: [String] = []
        playbackLock.lock()
        guard generation == playbackGeneration else {
            playbackLock.unlock()
            return
        }
        pendingVoiceBufferCount = max(0, pendingVoiceBufferCount - 1)
        pendingVoiceSampleCount = max(0, pendingVoiceSampleCount - sampleCount)
        if isPreRoll { pendingPreRollSampleCount = max(0, pendingPreRollSampleCount - sampleCount) }
        playbackCounters.playedBuffers += 1
        playbackCounters.playedSamples += sampleCount
        playbackCountersByDeliveryGeneration[deliveryGeneration, default: .init()].playedBuffers += 1
        playbackCountersByDeliveryGeneration[deliveryGeneration, default: .init()].playedSamples += sampleCount
        if var pending = pendingByDeliveryGeneration[deliveryGeneration] {
            pending.buffers = max(0, pending.buffers - 1)
            pending.samples = max(0, pending.samples - sampleCount)
            if pending.buffers == 0 && pending.samples == 0 {
                pendingByDeliveryGeneration.removeValue(forKey: deliveryGeneration)
            } else {
                pendingByDeliveryGeneration[deliveryGeneration] = pending
            }
        }
        let voiceDrainedToZero = pendingVoiceBufferCount == 0
        if voiceDrainedToZero {
            pendingStartupLeadSampleCount = 0
            preRollSampleBudget = 0
            drainedContexts = pendingDrainLogContexts
            pendingDrainLogContexts.removeAll()
        }
        let allDrainedToZero = voiceDrainedToZero && pendingTrailingSilenceBufferCount == 0
        if allDrainedToZero {
            hasDrainWaiters = !drainRequests.isEmpty
            if !onEngineQueue, hasDrainWaiters {
                completedDrainRequests = drainRequests
                drainRequests.removeAll(keepingCapacity: true)
                drainGeneration &+= 1
            }
        }
        playbackLock.unlock()
        var latestTelemetry = cachedOutputState.lastTelemetry
        if voiceDrainedToZero, onEngineQueue, let deviceID = activeDeviceID,
           let telemetry = transport.telemetry(deviceID: deviceID) {
            latestTelemetry = telemetry
            updateOutputState { $0.lastTelemetry = telemetry }
        }
        for context in drainedContexts {
            AppLogger.shared.write("AUDIO PLAYBACK drained \(context) pending_buffers=0")
        }
        if allDrainedToZero, onEngineQueue, hasDrainWaiters {
            if shouldWaitForDriverDrain(latestTelemetry) {
                driverDrainDeadlineUptime = uptime() + Self.maxDriverDrainWaitSeconds
                return
            }
            playbackLock.lock()
            if pendingVoiceBufferCount == 0, pendingTrailingSilenceBufferCount == 0, !drainRequests.isEmpty {
                completedDrainRequests = drainRequests
                drainRequests.removeAll(keepingCapacity: true)
                drainGeneration &+= 1
            }
            playbackLock.unlock()
        }
        guard !completedDrainRequests.isEmpty else { return }
        drainReporter.complete(
            completedDrainRequests,
            outcome: .normal,
            phase: "completed",
            result: "normal",
            reason: "buffers_drained",
            pendingBuffers: 0,
            pendingSamples: 0,
            telemetry: latestTelemetry
        )
    }

    func shouldWaitForDriverDrain(_ telemetry: BuddyMicrophoneTelemetry?) -> Bool {
        guard let telemetry else { return false }
        return telemetry.sessionActive && telemetry.readerActive && telemetry.queuedFrames > 0
    }

    func completeDriverTailDrainIfReadyOnEngineQueue(deadline: TimeInterval) {
        dispatchPrecondition(condition: .onQueue(engineQueue))
        playbackLock.lock()
        let hasPendingBuffers = pendingVoiceBufferCount > 0 || pendingTrailingSilenceBufferCount > 0
        let hasDrainWaiters = !drainRequests.isEmpty
        playbackLock.unlock()
        guard !hasPendingBuffers, hasDrainWaiters else {
            driverDrainDeadlineUptime = nil
            return
        }
        var latestTelemetry = cachedOutputState.lastTelemetry
        if let deviceID = activeDeviceID, let telemetry = transport.telemetry(deviceID: deviceID) {
            latestTelemetry = telemetry
            updateOutputState { $0.lastTelemetry = telemetry }
        }
        let stillQueued = shouldWaitForDriverDrain(latestTelemetry)
        if stillQueued, uptime() < deadline {
            return
        }
        driverDrainDeadlineUptime = nil
        playbackLock.lock()
        guard pendingVoiceBufferCount == 0, pendingTrailingSilenceBufferCount == 0, !drainRequests.isEmpty else {
            playbackLock.unlock()
            return
        }
        let completedDrainRequests = drainRequests
        drainRequests.removeAll(keepingCapacity: true)
        drainGeneration &+= 1
        playbackLock.unlock()
        drainReporter.complete(
            completedDrainRequests,
            outcome: .normal,
            phase: "completed",
            result: "normal",
            reason: stillQueued ? "driver_drain_timeout" : "buffers_drained",
            pendingBuffers: 0,
            pendingSamples: 0,
            telemetry: latestTelemetry
        )
    }

    func finishDrainIfNeeded(generation: UInt64) {
        playbackLock.lock()
        guard generation == drainGeneration, !drainRequests.isEmpty else {
            playbackLock.unlock()
            return
        }
        let interrupted = interruptPendingPlaybackLocked()
        playbackLock.unlock()
        completeInterruptedPlayback(interrupted, reason: "deadline")
    }

    private static func milliseconds(_ interval: TimeInterval?) -> Int {
        guard let interval else { return -1 }
        return max(0, Int(interval * 1_000))
    }

    func diagnosticState() -> String {
        let state = cachedOutputState
        let isBound: String
        if let selectedDevice = state.selectedDevice, let actualOutput = state.actualDevice {
            isBound = selectedDevice.id == actualOutput.id ? "true" : "false"
        } else {
            isBound = "unknown"
        }
        let telemetryFields = state.lastTelemetry.map { " \($0.diagnosticFields)" } ?? ""
        return "engine_running=\(state.engineRunning) player_playing=\(state.playerPlaying) " +
            "selected={\(CoreAudioDeviceCatalog.deviceDiagnostic(state.selectedDevice))} " +
            "actual_output={\(CoreAudioDeviceCatalog.deviceDiagnostic(state.actualDevice))} " +
            "bound_to_selected=\(isBound) \(state.route)\(telemetryFields)"
    }

    func diagnosticSnapshot(deliveryGeneration: Int? = nil) -> VirtualAudioOutputDiagnosticSnapshot {
        let state = cachedOutputState
        let boundToSelected: Bool?
        if let selectedDevice = state.selectedDevice, let actualOutput = state.actualDevice {
            boundToSelected = selectedDevice.id == actualOutput.id
        } else {
            boundToSelected = nil
        }
        playbackLock.lock()
        let pendingBuffers: Int
        let pendingSamples: Int
        let counters: VirtualAudioPlaybackCounters
        if let deliveryGeneration {
            let pending = pendingByDeliveryGeneration[deliveryGeneration] ?? .init()
            pendingBuffers = pending.buffers
            pendingSamples = pending.samples
            counters = playbackCountersByDeliveryGeneration[deliveryGeneration] ?? .init()
            pruneDeliveryDiagnostics(keeping: deliveryGeneration)
        } else {
            pendingBuffers = pendingVoiceBufferCount
            pendingSamples = pendingVoiceSampleCount
            counters = playbackCounters
        }
        playbackLock.unlock()
        let audibilityHealthy = audibilityHealthy(for: state.selectedDevice)
        return VirtualAudioOutputDiagnosticSnapshot(
            selectedDeviceKind: .classify(state.selectedDevice),
            actualDeviceKind: .classify(state.actualDevice),
            engineRunning: state.engineRunning,
            playerPlaying: state.playerPlaying,
            boundToSelectedDevice: boundToSelected,
            audibilityHealthy: audibilityHealthy,
            pendingBuffers: pendingBuffers,
            pendingSamples: pendingSamples,
            counters: counters,
            driverTelemetry: state.lastTelemetry
        )
    }

    func recordPendingDeliveriesAsInterrupted() {
        for (generation, pending) in pendingByDeliveryGeneration {
            playbackCountersByDeliveryGeneration[generation, default: .init()].interruptedBuffers += pending.buffers
            playbackCountersByDeliveryGeneration[generation, default: .init()].interruptedSamples += pending.samples
        }
        pendingByDeliveryGeneration.removeAll(keepingCapacity: true)
    }

    private func pruneDeliveryDiagnostics(keeping generation: Int) {
        guard playbackCountersByDeliveryGeneration.count > 32 else { return }
        let minimumGeneration = max(0, generation - 16)
        playbackCountersByDeliveryGeneration = playbackCountersByDeliveryGeneration.filter {
            $0.key >= minimumGeneration || pendingByDeliveryGeneration[$0.key] != nil
        }
    }

    func basicDiagnosticState() -> String {
        let state = cachedOutputState
        return "engine_running=\(state.engineRunning) player_playing=\(state.playerPlaying) " +
            "selected={\(CoreAudioDeviceCatalog.deviceDiagnostic(state.selectedDevice))}"
    }
}

struct VirtualAudioDrainReporter: @unchecked Sendable {
    let logger: (String) -> Void
    let uptime: () -> TimeInterval

    func complete(
        _ requests: [VirtualAudioOutput.DrainRequest],
        outcome: VirtualAudioDrainOutcome,
        phase: String,
        result: String,
        reason: String,
        pendingBuffers: Int,
        pendingSamples: Int,
        interruptedBuffers: Int = 0,
        interruptedSamples: Int = 0,
        telemetry: BuddyMicrophoneTelemetry? = nil
    ) {
        logDrainRequests(
            requests,
            phase: phase,
            result: result,
            reason: reason,
            pendingBuffers: pendingBuffers,
            pendingSamples: pendingSamples,
            interruptedBuffers: interruptedBuffers,
            interruptedSamples: interruptedSamples,
            telemetry: telemetry
        )
        requests.forEach { request in
            guard request.requestedOnMainThread, !Thread.isMainThread else {
                request.completion(outcome)
                return
            }
            DispatchQueue.main.async {
                request.completion(outcome)
            }
        }
    }

    private func logDrainRequests(
        _ requests: [VirtualAudioOutput.DrainRequest],
        phase: String,
        result: String,
        reason: String,
        pendingBuffers: Int,
        pendingSamples: Int,
        interruptedBuffers: Int = 0,
        interruptedSamples: Int = 0,
        telemetry: BuddyMicrophoneTelemetry? = nil
    ) {
        let now = uptime()
        let telemetryFields = telemetry.map { " \($0.diagnosticFields)" } ?? ""
        for request in requests {
            let elapsedMilliseconds = max(0, Int((now - request.startedAtUptime) * 1_000))
            logger(
                "AUDIO DRAIN operation_id=\(request.operationID) source=\(request.source) " +
                    "phase=\(phase) result=\(result) reason=\(reason) " +
                    "elapsed_ms=\(elapsedMilliseconds) pending_buffers=\(pendingBuffers) " +
                    "pending_samples=\(pendingSamples) interrupted_buffers=\(interruptedBuffers) " +
                    "interrupted_samples=\(interruptedSamples)\(telemetryFields)"
            )
        }
    }
}
