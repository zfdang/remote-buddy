import CoreAudio
import Foundation

final class VirtualAudioOutput: @unchecked Sendable {
    struct OutputState {
        var ready = false
        var healthy = false
        var engineRunning = false
        var playerPlaying = false
        var hasDirectSession = false
        var selectedDevice: AudioDeviceInfo?
        var actualDevice: AudioDeviceInfo?
        var lastTelemetry: BuddyMicrophoneTelemetry?
        var status = LocalizedMessage("audio.output.none_selected")
        var route = "default_input={unknown} default_output={unknown} default_system_output={unknown}"
    }

    struct PendingDeliveryCounters {
        var buffers = 0
        var samples = 0
    }

    struct DrainRequest: @unchecked Sendable {
        let source: String
        let operationID: UInt64
        let startedAtUptime: TimeInterval
        let requestedOnMainThread: Bool
        let deadline: TimeInterval?
        let completion: (VirtualAudioDrainOutcome) -> Void
    }

    private struct BuiltSession {
        let device: AudioDeviceInfo
        let sessionToken: UInt64
    }

    private struct SessionConfigurationFailure: Error {
        let status: LocalizedMessage
        let log: String
    }

    private final class SessionBuildTelemetry: @unchecked Sendable {
        private let lock = NSLock()
        private var lastStage: String?
        private var startedDeviceID: AudioDeviceID?
        private let sessionToken: UInt64
        private let transport: any BuddyMicrophoneTransport
        private let shouldTearDown: @Sendable (UInt64) -> Bool

        init(
            sessionToken: UInt64,
            transport: any BuddyMicrophoneTransport,
            shouldTearDown: @escaping @Sendable (UInt64) -> Bool
        ) {
            self.sessionToken = sessionToken
            self.transport = transport
            self.shouldTearDown = shouldTearDown
        }

        func record(stage: String) {
            lock.lock()
            lastStage = stage
            lock.unlock()
        }

        func recordStartedDevice(_ deviceID: AudioDeviceID) {
            lock.lock()
            startedDeviceID = deviceID
            lock.unlock()
        }

        var currentStage: String? {
            lock.lock()
            defer { lock.unlock() }
            return lastStage
        }

        func tearDownOrphanedSession() {
            lock.lock()
            let deviceID = startedDeviceID
            startedDeviceID = nil
            lock.unlock()
            if let deviceID, shouldTearDown(sessionToken) {
                _ = transport.stopSession(deviceID: deviceID, sessionToken: sessionToken)
            }
        }
    }

    enum ChunkKind {
        case voice
        case startupLead
        case trailingSilence
    }

    struct QueuedChunk {
        let samples: [Int16]?
        let silenceFrameCount: Int
        let generation: UInt64
        let deliveryGeneration: Int
        let isPreRoll: Bool
        let kind: ChunkKind

        var frameCount: Int {
            samples?.count ?? silenceFrameCount
        }
    }

    struct InFlightChunk {
        let sampleCount: Int
        let kind: ChunkKind
        let completeAtUptime: TimeInterval
        let generation: UInt64
        let deliveryGeneration: Int
        let isPreRoll: Bool
    }

    static let sourceSampleRate: Double = 16_000
    static let maxDriverDrainWaitSeconds: TimeInterval = 0.160
    /// Short silence tail paced into the virtual mic before releasing the voice shortcut,
    /// giving dictation tools a clean silence boundary to finalize the final words.
    static let voiceStopTrailingSilenceDuration: TimeInterval = 0.160
    private static let pacerIntervalSeconds: TimeInterval = 0.020
    private static let pacerLeewayMilliseconds = 2
    private static let maxLeadAheadSeconds: TimeInterval = 0.040
    // Tolerate IEEE-754 rounding when summing 20 ms chunks onto non-zero uptimes.
    private static let pacerLeadAheadEpsilonSeconds: TimeInterval = 0.000_001
    private static let maxChunksPerTick = 2

    var activeDeviceID: AudioDeviceID?
    var activeSessionToken: UInt64?
    private let sessionTokenLock = NSLock()
    private var nextSessionToken: UInt64 = 0
    private var latestSessionToken: UInt64 = 0
    var queuedChunks: [QueuedChunk] = []
    var inFlightChunks: [InFlightChunk] = []
    var pacerTimer: DispatchSourceTimer?
    var nextPushDeadlineUptime: TimeInterval = 0
    var driverDrainDeadlineUptime: TimeInterval?

    let rejectedWriteLock = NSLock()
    var rejectedWriteCount = 0
    var lastRejectedWriteLogUptime = -TimeInterval.infinity
    let playbackLock = NSLock()
    var pendingVoiceBufferCount = 0
    var pendingVoiceSampleCount = 0
    var pendingStartupLeadSampleCount = 0
    var pendingTrailingSilenceBufferCount = 0
    var pendingTrailingSilenceSampleCount = 0
    var pendingPreRollSampleCount = 0
    var preRollSampleBudget = 0
    var playbackGeneration: UInt64 = 0
    private var startup = VoicePlaybackStartup()
    var playbackCounters = VirtualAudioPlaybackCounters()
    var playbackCountersByDeliveryGeneration: [Int: VirtualAudioPlaybackCounters] = [:]
    var pendingByDeliveryGeneration: [Int: PendingDeliveryCounters] = [:]
    let audibilityCache = AudibilityCache()
    var pendingDrainLogContexts: [String] = []
    var drainRequests: [DrainRequest] = []
    var drainGeneration: UInt64 = 0
    var nextDrainOperationID: UInt64 = 0
    let logger: (String) -> Void
    let scheduleDrainDeadline: OperationScheduler
    let uptime: () -> TimeInterval
    let drainReporter: VirtualAudioDrainReporter
    let engineQueue: DispatchQueue
    let engineQueueKey = DispatchSpecificKey<Void>()
    let engineStartCoordinator: AudioEngineStartCoordinator
    let transport: any BuddyMicrophoneTransport
    var nextConfigurationOperationID: UInt64 = 0
    let outputStateLock = NSLock()
    var outputState = OutputState()
    var cachedOutputState: OutputState {
        outputStateLock.lock()
        defer { outputStateLock.unlock() }
        return outputState
    }

    // This lock protects values only. Never hold it across CoreAudio HAL calls.
    func updateOutputState(_ update: (inout OutputState) -> Void) {
        outputStateLock.lock()
        let previousID = outputState.selectedDevice?.id
        update(&outputState)
        let newID = outputState.selectedDevice?.id
        outputStateLock.unlock()
        if previousID != newID {
            invalidateAudibilityCache()
        }
    }

    var selectedDevice: AudioDeviceInfo? { cachedOutputState.selectedDevice }
    private(set) var status: LocalizedMessage {
        get { cachedOutputState.status }
        set { updateOutputState { $0.status = newValue } }
    }
    private var configurationChangeHandler: (@Sendable () -> Void)?
    var onConfigurationChange: (@Sendable () -> Void)? {
        get {
            outputStateLock.lock()
            defer { outputStateLock.unlock() }
            return configurationChangeHandler
        }
        set {
            outputStateLock.lock()
            configurationChangeHandler = newValue
            outputStateLock.unlock()
        }
    }

    func notifyConfigurationChange() {
        onConfigurationChange?()
    }

    init(
        logger: @escaping (String) -> Void = { AppLogger.shared.write($0) },
        uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        scheduleDrainDeadline: @escaping OperationScheduler = ScheduledOperation.mainQueue,
        engineQueue: DispatchQueue = DispatchQueue(
            label: "RemoteBuddy.audioOutput.engine",
            qos: .userInitiated
        ),
        engineStartCoordinator: AudioEngineStartCoordinator = AudioEngineStartCoordinator(),
        transport: any BuddyMicrophoneTransport = CoreAudioBuddyMicrophoneTransport()
    ) {
        self.logger = logger
        self.uptime = uptime
        self.drainReporter = VirtualAudioDrainReporter(logger: logger, uptime: uptime)
        self.scheduleDrainDeadline = scheduleDrainDeadline
        self.engineQueue = engineQueue
        self.engineStartCoordinator = engineStartCoordinator
        self.transport = transport
        engineQueue.setSpecific(key: engineQueueKey, value: ())
    }

    deinit {
        pacerTimer?.cancel()
        pacerTimer = nil
        queuedChunks.removeAll()
        inFlightChunks.removeAll()
        let deviceID = activeDeviceID
        let sessionToken = activeSessionToken
        activeDeviceID = nil
        activeSessionToken = nil
        let transport = self.transport
        let requests = drainRequests
        let contexts = pendingVoiceBufferCount > 0 ? pendingDrainLogContexts : []
        let buffers = pendingVoiceBufferCount
        let samples = pendingVoiceSampleCount
        let reporter = drainReporter
        let teardown: @Sendable () -> Void = {
            for context in contexts {
                AppLogger.shared.write("AUDIO PLAYBACK interrupted \(context)")
            }
            if let deviceID, let sessionToken {
                _ = transport.stopSession(deviceID: deviceID, sessionToken: sessionToken)
            }
            reporter.complete(requests, outcome: .forced, phase: "completed",
                result: "forced", reason: "output_stop", pendingBuffers: 0, pendingSamples: 0,
                interruptedBuffers: buffers, interruptedSamples: samples)
        }
        if deviceID == nil || DispatchQueue.getSpecific(key: engineQueueKey) != nil {
            teardown()
        } else {
            engineQueue.async(execute: teardown)
        }
    }

    /// Counts one buffer as queued for delivery. Together with
    /// `scheduledVoiceBufferDidFinish` this drives the pending-buffer count that
    /// draining waits on, so it is the single seam a test can use to arm drain
    /// bookkeeping without a live device.
    func registerPendingVoiceBuffer() {
        playbackLock.lock()
        pendingVoiceBufferCount += 1
        playbackLock.unlock()
    }

    var pendingVoiceBufferCountForDiagnostics: Int {
        playbackLock.lock()
        defer { playbackLock.unlock() }
        return pendingVoiceBufferCount
    }

    var hasAllocatedOutputResources: Bool {
        cachedOutputState.selectedDevice != nil
    }

    var isConfigurationHealthyForDiagnostics: Bool {
        cachedOutputState.healthy
    }

    private func allocateSessionToken() -> UInt64 {
        sessionTokenLock.lock()
        nextSessionToken &+= 1
        if nextSessionToken == 0 { nextSessionToken = 1 }
        let token = nextSessionToken
        latestSessionToken = token
        sessionTokenLock.unlock()
        return token
    }

    private func isLatestSessionToken(_ token: UInt64) -> Bool {
        sessionTokenLock.lock()
        defer { sessionTokenLock.unlock() }
        return token == latestSessionToken
    }

    private func isCurrentConfigurationOperation(_ operationID: UInt64) -> Bool {
        playbackLock.lock()
        defer { playbackLock.unlock() }
        return nextConfigurationOperationID == operationID
    }

    func configureAsync(deviceUID: String, completion: @escaping @Sendable (Bool) -> Void) {
        playbackLock.lock()
        nextConfigurationOperationID &+= 1
        let operationID = nextConfigurationOperationID
        playbackLock.unlock()
        let requestedAt = uptime()
        logger("AUDIO CONFIGURE operation_id=\(operationID) phase=requested result=pending queue=audio_output")
        engineQueue.async { [weak self] in
            guard let self else { return }
            let startedAt = self.uptime()
            self.logger(
                "AUDIO CONFIGURE operation_id=\(operationID) phase=started result=pending queue=audio_output " +
                    "queue_wait_ms=\(max(0, Int((startedAt - requestedAt) * 1_000)))"
            )
            let configured = self.configureOnEngineQueue(deviceUID: deviceUID, operationID: operationID)
            self.logger(
                "AUDIO CONFIGURE operation_id=\(operationID) phase=completed " +
                    "result=\(configured ? "ready" : "failed") reason=\(configured ? "ready" : "configure_failed") " +
                    "status_key=\(self.status.key) queue=audio_output " +
                    "elapsed_ms=\(max(0, Int((self.uptime() - requestedAt) * 1_000)))"
            )
            completion(configured)
        }
    }

    @discardableResult
    private func configureOnEngineQueue(deviceUID: String, operationID: UInt64) -> Bool {
        dispatchPrecondition(condition: .onQueue(engineQueue))
        let startedAtUptime = uptime()
        let elapsedMilliseconds: @Sendable () -> Int = {
            max(0, Int((self.uptime() - startedAtUptime) * 1_000))
        }
        guard isCurrentConfigurationOperation(operationID) else {
            logger(
                "AUDIO CONFIGURE operation_id=\(operationID) phase=cancelled result=superseded " +
                    "stage=before_start queue=audio_output elapsed_ms=\(elapsedMilliseconds())"
            )
            return false
        }
        let logStage: @Sendable (String) -> Void = { stage in
            self.logger(
                "AUDIO CONFIGURE operation_id=\(operationID) phase=applying result=pending " +
                    "stage=\(stage) queue=audio_output elapsed_ms=\(elapsedMilliseconds())"
            )
        }
        let previousState = diagnosticState()
        logStage("stop_previous")
        stopOnEngineQueue()
        guard !deviceUID.isEmpty else {
            status = LocalizedMessage("audio.output.none_selected")
            logger(
                "AUDIO CONFIGURE skipped reason=no_selected_device queue=audio_output " +
                    "elapsed_ms=\(elapsedMilliseconds()) previous={\(previousState)}"
            )
            return false
        }

        let maximumAttempts = 2
        var builtSession: BuiltSession?
        for attempt in 1...maximumAttempts {
            guard isCurrentConfigurationOperation(operationID) else {
                logger(
                    "AUDIO CONFIGURE operation_id=\(operationID) attempt=\(attempt) " +
                        "phase=cancelled result=superseded stage=before_attempt queue=audio_output " +
                        "elapsed_ms=\(elapsedMilliseconds())"
                )
                return false
            }
            let sessionToken = allocateSessionToken()
            let telemetry = SessionBuildTelemetry(
                sessionToken: sessionToken,
                transport: transport,
                shouldTearDown: { [weak self] token in
                    self?.isLatestSessionToken(token) == true
                }
            )
            let recordStage: @Sendable (String) -> Void = { stage in
                telemetry.record(stage: stage)
                logStage(stage)
            }
            let outcome: AudioEngineStartOutcome<BuiltSession> = engineStartCoordinator.run(
                operationID: operationID,
                attempt: attempt,
                work: { token in
                    try self.buildAndStartSession(
                        deviceUID: deviceUID,
                        sessionToken: sessionToken,
                        previousState: previousState,
                        elapsedMilliseconds: elapsedMilliseconds,
                        recordStage: recordStage,
                        telemetry: telemetry,
                        token: token
                    )
                },
                cleanup: {
                    telemetry.tearDownOrphanedSession()
                }
            )
            switch outcome {
            case .ready(let built):
                builtSession = built
            case .failed(let error):
                telemetry.tearDownOrphanedSession()
                if let failure = error as? SessionConfigurationFailure {
                    status = failure.status
                    logger(failure.log)
                } else {
                    status = LocalizedMessage(
                        "audio.output.start_failed",
                        arguments: [error.localizedDescription]
                    )
                    logger(
                        "AUDIO ERROR start_failed " + AppLogger.errorFields(error) + " " +
                            "queue=audio_output elapsed_ms=\(elapsedMilliseconds()) " +
                            "state={\(diagnosticState())}"
                    )
                }
                return false
            case .timedOut:
                let lastStage = telemetry.currentStage ?? "unknown"
                logger(
                    "AUDIO CONFIGURE operation_id=\(operationID) attempt=\(attempt) " +
                        "phase=timed_out result=failed reason=prepare_timeout " +
                        "last_stage=\(lastStage) queue=audio_output elapsed_ms=\(elapsedMilliseconds())"
                )
                if attempt < maximumAttempts {
                    guard isCurrentConfigurationOperation(operationID) else {
                        logger(
                            "AUDIO CONFIGURE operation_id=\(operationID) attempt=\(attempt) " +
                                "phase=cancelled result=superseded stage=before_retry queue=audio_output " +
                                "elapsed_ms=\(elapsedMilliseconds())"
                        )
                        return false
                    }
                    logger(
                        "AUDIO CONFIGURE retry operation_id=\(operationID) next_attempt=\(attempt + 1) " +
                            "reason=prepare_timeout queue=audio_output"
                    )
                    continue
                }
                status = LocalizedMessage("audio.output.selected_unavailable")
                return false
            case .saturated(let abandonedWorkers):
                logger(
                    "AUDIO CONFIGURE operation_id=\(operationID) attempt=\(attempt) " +
                        "phase=rejected result=failed reason=abandoned_worker_limit " +
                        "abandoned_workers=\(abandonedWorkers) queue=audio_output " +
                        "elapsed_ms=\(elapsedMilliseconds())"
                )
                status = LocalizedMessage("audio.output.selected_unavailable")
                return false
            }
            if builtSession != nil {
                break
            }
        }

        guard let built = builtSession else {
            status = LocalizedMessage("audio.output.selected_unavailable")
            return false
        }

        let device = built.device
        let sessionToken = built.sessionToken
        var accepted = false
        defer {
            if !accepted, isLatestSessionToken(sessionToken) {
                _ = transport.stopSession(deviceID: device.id, sessionToken: sessionToken)
            }
        }
        guard isCurrentConfigurationOperation(operationID) else {
            logger(
                "AUDIO CONFIGURE operation_id=\(operationID) phase=cancelled result=superseded " +
                    "stage=before_install queue=audio_output elapsed_ms=\(elapsedMilliseconds())"
            )
            return false
        }

        activeDeviceID = device.id
        activeSessionToken = sessionToken
        nextPushDeadlineUptime = 0
        driverDrainDeadlineUptime = nil
        updateOutputState { $0.selectedDevice = device; $0.lastTelemetry = nil }
        logStage("verify_output")
        refreshOutputStateOnEngineQueue()
        guard isReadyForVoicePlayback else {
            let snapshot = diagnosticSnapshot()
            logger(
                "AUDIO CONFIGURE failed reason=verify_output queue=audio_output " +
                    "elapsed_ms=\(elapsedMilliseconds()) " +
                    "engine_running=\(snapshot.engineRunning) player_playing=\(snapshot.playerPlaying) " +
                    "bound_to_selected=\(snapshot.boundToSelectedDevice.map(String.init) ?? "unknown") " +
                    "audibility_healthy=\(snapshot.audibilityHealthy) state={\(diagnosticState())}"
            )
            stopOnEngineQueue()
            status = LocalizedMessage("audio.output.selected_unavailable")
            return false
        }
        accepted = true
        status = LocalizedMessage("audio.output.current_format", arguments: [BuddyMicrophoneDevicePolicy.displayName(for: device)])
        logger(
            "AUDIO READY target={\(CoreAudioDeviceCatalog.deviceDiagnostic(device))} " +
                "transport=hal_direct elapsed_ms=\(elapsedMilliseconds()) " +
                "queue=audio_output state={\(diagnosticState())}"
        )
        return true
    }

    private func buildAndStartSession(
        deviceUID: String,
        sessionToken: UInt64,
        previousState: String,
        elapsedMilliseconds: @escaping @Sendable () -> Int,
        recordStage: @escaping @Sendable (String) -> Void,
        telemetry: SessionBuildTelemetry,
        token: AudioEngineStartToken
    ) throws -> BuiltSession {
        recordStage("enumerate_devices")
        let availableDevices = transport.availableDevices()
        guard let device = BuddyMicrophoneDevicePolicy.resolveOutputDevice(for: deviceUID, in: availableDevices) else {
            throw SessionConfigurationFailure(
                status: LocalizedMessage("audio.output.selected_unavailable"),
                log: "AUDIO CONFIGURE failed reason=selected_device_unavailable " +
                    "queue=audio_output elapsed_ms=\(elapsedMilliseconds()) " +
                    "available={\(CoreAudioDeviceCatalog.outputDevicesDiagnostic(availableDevices))}"
            )
        }
        logger(
            "AUDIO CONFIGURE begin queue=audio_output transport=hal_direct " +
                "target={\(CoreAudioDeviceCatalog.deviceDiagnostic(device))} " +
                "elapsed_ms=\(elapsedMilliseconds()) previous={\(previousState)}"
        )
        guard !token.isCancelled else { throw AudioEngineStartError.cancelled }

        recordStage("verify_direct_injection")
        guard transport.supportsDirectInjection(deviceID: device.id) else {
            throw SessionConfigurationFailure(
                status: LocalizedMessage("audio.output.selected_unavailable"),
                log: "AUDIO CONFIGURE failed reason=direct_injection_unsupported " +
                    "queue=audio_output elapsed_ms=\(elapsedMilliseconds()) " +
                    "target={\(CoreAudioDeviceCatalog.deviceDiagnostic(device))}"
            )
        }
        guard !token.isCancelled else { throw AudioEngineStartError.cancelled }

        recordStage("repair_audibility")
        let audibilityRepair = transport.repairAudibility(for: device)
        invalidateAudibilityCache()
        if audibilityRepair.applicable {
            logger(
                "AUDIO AUDIBILITY repair " +
                    "device_kind=\(VirtualAudioDeviceDiagnosticKind.classify(device).rawValue) " +
                    "unmute_attempted=\(audibilityRepair.unmuteAttempted) " +
                    "volume_restore_attempted=\(audibilityRepair.volumeRestoreAttempted) " +
                    "write_failed=\(audibilityRepair.writeFailed) " +
                    "before={\(audibilityRepair.before.diagnostic)} " +
                    "after={\(audibilityRepair.after.diagnostic)} " +
                    "result=\(audibilityRepair.isReady ? "ready" : "below_minimum")"
            )
        }
        guard audibilityRepair.isReady else {
            throw SessionConfigurationFailure(
                status: LocalizedMessage("audio.output.selected_unavailable"),
                log: "AUDIO CONFIGURE failed reason=virtual_device_level_below_minimum " +
                    "queue=audio_output elapsed_ms=\(elapsedMilliseconds()) " +
                    "device_kind=\(VirtualAudioDeviceDiagnosticKind.classify(device).rawValue)"
            )
        }
        guard !token.isCancelled else { throw AudioEngineStartError.cancelled }

        recordStage("start_session")
        let startStatus = transport.startSession(deviceID: device.id, sessionToken: sessionToken)
        guard startStatus == noErr else {
            throw SessionConfigurationFailure(
                status: LocalizedMessage("audio.output.select_failed", arguments: [String(startStatus)]),
                log: "AUDIO CONFIGURE failed reason=direct_session_start " +
                    "queue=audio_output elapsed_ms=\(elapsedMilliseconds()) " +
                    "target={\(CoreAudioDeviceCatalog.deviceDiagnostic(device))} " +
                    AppLogger.errorFields(domain: "os_status", code: Int(startStatus))
            )
        }
        telemetry.recordStartedDevice(device.id)
        guard !token.isCancelled else { throw AudioEngineStartError.cancelled }
        return BuiltSession(device: device, sessionToken: sessionToken)
    }

    var isReadyForVoicePlayback: Bool {
        cachedOutputState.ready
    }

    var actualDevice: AudioDeviceInfo? {
        cachedOutputState.actualDevice
    }

    @discardableResult
    func enqueue(samples: [Int16], deliveryGeneration: Int = 0, isPreRoll: Bool = false) -> Bool {
        guard !samples.isEmpty else {
            logRejectedWrite(reason: "empty_samples")
            return false
        }
        guard isPlaybackReady else {
            logRejectedWrite(reason: "playback_not_ready")
            return false
        }
        guard samples.count <= (isPreRoll ? VoicePlaybackQueueCapacity.maximumPreRollSamples : VoicePlaybackQueueCapacity.maximumSamples) else {
            logRejectedWrite(reason: "oversized_batch")
            return false
        }
        let chunks = VoicePlaybackQueueCapacity.chunks(samples)
        rejectedWriteLock.lock()
        let rejectedCount = rejectedWriteCount
        rejectedWriteCount = 0
        rejectedWriteLock.unlock()
        if rejectedCount > 0 {
            AppLogger.shared.write("AUDIO WRITE resumed rejected_count=\(rejectedCount) state={\(basicDiagnosticState())}")
        }
        playbackLock.lock()
        let generation = playbackGeneration
        let sampleCount = samples.count
        guard VoicePlaybackQueueCapacity.admits(pending: pendingVoiceSampleCount, incoming: sampleCount,
            pendingPreRoll: pendingPreRollSampleCount, isPreRoll: isPreRoll, preRollBudget: preRollSampleBudget) else {
            playbackLock.unlock()
            logRejectedWrite(reason: "queue_capacity")
            return false
        }
        let lead = startup.leadSamples(
            delivery: deliveryGeneration, playback: generation, pending: pendingVoiceSampleCount, incoming: sampleCount
        )
        pendingVoiceBufferCount += chunks.count
        pendingVoiceSampleCount += sampleCount
        pendingStartupLeadSampleCount += lead
        if isPreRoll {
            pendingPreRollSampleCount += sampleCount
            preRollSampleBudget = max(preRollSampleBudget, pendingPreRollSampleCount)
        }
        playbackCounters.scheduledBuffers += chunks.count
        playbackCounters.scheduledSamples += sampleCount
        playbackCountersByDeliveryGeneration[deliveryGeneration, default: .init()].scheduledBuffers += chunks.count
        playbackCountersByDeliveryGeneration[deliveryGeneration, default: .init()].scheduledSamples += sampleCount
        pendingByDeliveryGeneration[deliveryGeneration, default: .init()].buffers += chunks.count
        pendingByDeliveryGeneration[deliveryGeneration, default: .init()].samples += sampleCount
        playbackLock.unlock()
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
            if lead > 0 {
                var remaining = lead
                while remaining > 0 {
                    let slice = min(remaining, VoicePlaybackQueueCapacity.maximumChunkSamples)
                    self.queuedChunks.append(QueuedChunk(
                        samples: nil,
                        silenceFrameCount: slice,
                        generation: generation,
                        deliveryGeneration: deliveryGeneration,
                        isPreRoll: false,
                        kind: .startupLead
                    ))
                    remaining -= slice
                }
                self.logger("AUDIO PLAYBACK startup delivery=\(deliveryGeneration) lead_samples=\(lead) source_rate=16000")
            }
            for chunk in chunks {
                self.queuedChunks.append(QueuedChunk(
                    samples: chunk,
                    silenceFrameCount: 0,
                    generation: generation,
                    deliveryGeneration: deliveryGeneration,
                    isPreRoll: isPreRoll,
                    kind: .voice
                ))
            }
            self.ensurePacerTimerRunningOnEngineQueue()
            self.pumpPacerOnEngineQueue()
        }
        return true
    }

    func ensurePacerTimerRunningOnEngineQueue() {
        dispatchPrecondition(condition: .onQueue(engineQueue))
        guard pacerTimer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: engineQueue)
        timer.schedule(
            deadline: .now() + Self.pacerIntervalSeconds,
            repeating: Self.pacerIntervalSeconds,
            leeway: .milliseconds(Self.pacerLeewayMilliseconds)
        )
        timer.setEventHandler { [weak self] in
            self?.pumpPacerOnEngineQueue()
        }
        pacerTimer = timer
        timer.resume()
    }

    func stopPacerTimerOnEngineQueue() {
        dispatchPrecondition(condition: .onQueue(engineQueue))
        pacerTimer?.cancel()
        pacerTimer = nil
    }

    func pumpPacerOnEngineQueue() {
        dispatchPrecondition(condition: .onQueue(engineQueue))
        var now = uptime()

        var finishedCount = 0
        while finishedCount < inFlightChunks.count && inFlightChunks[finishedCount].completeAtUptime <= now {
            let done = inFlightChunks[finishedCount]
            finishedCount += 1
            switch done.kind {
            case .startupLead:
                scheduledStartupLeadDidFinish(sampleCount: done.sampleCount, generation: done.generation)
            case .trailingSilence:
                scheduledTrailingSilenceDidFinish(sampleCount: done.sampleCount, generation: done.generation)
            case .voice:
                scheduledVoiceBufferDidFinish(
                    sampleCount: done.sampleCount,
                    generation: done.generation,
                    deliveryGeneration: done.deliveryGeneration,
                    isPreRoll: done.isPreRoll
                )
            }
        }
        if finishedCount > 0 {
            inFlightChunks.removeFirst(finishedCount)
        }

        var pushedThisTick = 0
        while !queuedChunks.isEmpty,
              pushedThisTick < Self.maxChunksPerTick,
              (nextPushDeadlineUptime - now) < Self.maxLeadAheadSeconds - Self.pacerLeadAheadEpsilonSeconds {
            let chunk = queuedChunks.removeFirst()
            playbackLock.lock()
            let isCurrent = chunk.generation == playbackGeneration
            playbackLock.unlock()
            guard isCurrent else { continue }
            guard let deviceID = activeDeviceID, let sessionToken = activeSessionToken else {
                stopOnEngineQueue()
                return
            }
            let pcmData: Data
            if let samples = chunk.samples {
                pcmData = BuddyMicrophonePCMPayload.encode(samples: samples)
            } else {
                pcmData = BuddyMicrophonePCMPayload.silence(frameCount: chunk.silenceFrameCount)
            }
            let status = transport.pushPCM16kMonoInt16(
                deviceID: deviceID,
                sessionToken: sessionToken,
                data: pcmData
            )
            guard status == noErr else {
                logger(
                    "AUDIO ERROR direct_push_failed " +
                        AppLogger.errorFields(domain: "os_status", code: Int(status)) +
                        " state={\(diagnosticState())}"
                )
                stopOnEngineQueue()
                notifyConfigurationChange()
                return
            }
            // Re-sample monotonic clock after the synchronous HAL call so write stalls
            // cannot make the chunk appear finished before entering the driver.
            let acceptedAt = uptime()
            let duration = Double(chunk.frameCount) / Self.sourceSampleRate
            let base = max(acceptedAt, nextPushDeadlineUptime)
            let endTime = base + duration
            nextPushDeadlineUptime = endTime
            now = acceptedAt
            inFlightChunks.append(InFlightChunk(
                sampleCount: chunk.frameCount,
                kind: chunk.kind,
                completeAtUptime: endTime,
                generation: chunk.generation,
                deliveryGeneration: chunk.deliveryGeneration,
                isPreRoll: chunk.isPreRoll
            ))
            pushedThisTick += 1
        }

        if queuedChunks.isEmpty && inFlightChunks.isEmpty {
            if let deadline = driverDrainDeadlineUptime {
                completeDriverTailDrainIfReadyOnEngineQueue(deadline: deadline)
            }
            if driverDrainDeadlineUptime == nil {
                stopPacerTimerOnEngineQueue()
                nextPushDeadlineUptime = 0
            }
        }
    }

    var pendingPlaybackDuration: TimeInterval {
        playbackLock.lock()
        defer { playbackLock.unlock() }
        return Double(
            pendingVoiceSampleCount + pendingStartupLeadSampleCount + pendingTrailingSilenceSampleCount
        ) / Self.sourceSampleRate
    }

    func stop() {
        playbackLock.lock()
        nextConfigurationOperationID &+= 1
        playbackLock.unlock()
        if DispatchQueue.getSpecific(key: engineQueueKey) != nil {
            stopOnEngineQueue()
        } else if Thread.isMainThread {
            updateOutputState {
                $0.ready = false
                $0.healthy = false
                $0.engineRunning = false
                $0.playerPlaying = false
                $0.hasDirectSession = false
            }
            engineQueue.async { [weak self] in
                self?.stopOnEngineQueue()
            }
        } else {
            engineQueue.sync {
                stopOnEngineQueue()
            }
        }
    }

    func audibilityHealthy(for device: AudioDeviceInfo?) -> Bool {
        guard let device else { return true }
        return audibilityCache.value(for: device, at: uptime(), query: { [transport] in
            !transport.audibilitySnapshot(for: device).requiresAudibilityRepair
        }, changed: { [weak self] in self?.notifyConfigurationChange() })
    }

    func invalidateAudibilityCache() {
        audibilityCache.invalidate()
    }

    func stopOnEngineQueue() {
        dispatchPrecondition(condition: .onQueue(engineQueue))
        invalidateAudibilityCache()
        stopPacerTimerOnEngineQueue()
        queuedChunks.removeAll()
        inFlightChunks.removeAll()
        nextPushDeadlineUptime = 0
        driverDrainDeadlineUptime = nil
        updateOutputState {
            $0.ready = false
            $0.healthy = false
            $0.engineRunning = false
            $0.playerPlaying = false
            $0.hasDirectSession = false
        }
        playbackLock.lock()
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
        let interruptedDrains = drainRequests
        drainRequests.removeAll(keepingCapacity: true)
        drainGeneration &+= 1
        playbackLock.unlock()
        for context in interruptedContexts {
            AppLogger.shared.write("AUDIO PLAYBACK interrupted \(context)")
        }
        if let deviceID = activeDeviceID {
            let sessionToken = activeSessionToken
            activeDeviceID = nil
            activeSessionToken = nil
            if let sessionToken {
                if let telemetry = transport.telemetry(deviceID: deviceID) {
                    updateOutputState { $0.lastTelemetry = telemetry }
                }
                _ = transport.stopSession(deviceID: deviceID, sessionToken: sessionToken)
            }
        }
        updateOutputState {
            $0.selectedDevice = nil
            $0.actualDevice = nil
            $0.ready = false
            $0.healthy = false
            $0.engineRunning = false
            $0.playerPlaying = false
            $0.hasDirectSession = false
        }
        drainReporter.complete(
            interruptedDrains,
            outcome: .forced,
            phase: "completed",
            result: "forced",
            reason: "output_stop",
            pendingBuffers: 0,
            pendingSamples: 0,
            interruptedBuffers: interruptedBuffers,
            interruptedSamples: interruptedSamples,
            telemetry: cachedOutputState.lastTelemetry
        )
    }

    var isPlaybackReady: Bool {
        let state = cachedOutputState
        return state.ready && VirtualAudioHealthPolicy.isPlaybackReady(
            hasSelectedDevice: state.selectedDevice != nil,
            engineRunning: state.engineRunning,
            playerPlaying: state.playerPlaying
        )
    }

    var canAppendTrailingSilence: Bool {
        isPlaybackReady && cachedOutputState.hasDirectSession
    }

    private func refreshOutputStateOnEngineQueue() {
        dispatchPrecondition(condition: .onQueue(engineQueue))
        let selected = selectedDevice
        let active = activeDeviceID != nil && activeDeviceID == selected?.id
        let actual = active ? selected : nil
        let telemetry = active ? activeDeviceID.flatMap { transport.telemetry(deviceID: $0) } : nil
        let audibility = selected.map { transport.audibilitySnapshot(for: $0) } ?? .init()
        if let selected {
            audibilityCache.record(!audibility.requiresAudibilityRepair, for: selected, at: uptime())
        }
        let route = transport.routeDiagnostic()
        let healthy = VirtualAudioHealthPolicy.isConfigurationHealthy(
            hasSelectedDevice: selected != nil,
            engineRunning: active,
            playerPlaying: active,
            boundToSelectedDevice: selected?.id == actual?.id
        ) && !audibility.requiresAudibilityRepair
        updateOutputState {
            $0.actualDevice = actual
            $0.lastTelemetry = telemetry
            $0.engineRunning = active
            $0.playerPlaying = active
            $0.hasDirectSession = active && activeSessionToken != nil
            $0.ready = healthy
            $0.healthy = healthy
            $0.route = route
        }
    }

    private func logRejectedWrite(reason: String) {
        rejectedWriteLock.lock()
        rejectedWriteCount += 1
        let count = rejectedWriteCount
        let now = uptime()
        let shouldLog = now - lastRejectedWriteLogUptime >= 1
        if shouldLog { lastRejectedWriteLogUptime = now }
        rejectedWriteLock.unlock()
        guard shouldLog else { return }
        AppLogger.shared.write(
            "AUDIO WRITE rejected count=\(count) reason=\(reason) " +
                "state={\(diagnosticState())}"
        )
    }

#if DEBUG
    func simulateReadyForTesting(device: AudioDeviceInfo, installActiveDevice: Bool = false) {
        if installActiveDevice {
            let token = allocateSessionToken()
            engineQueue.sync {
                activeDeviceID = device.id
                activeSessionToken = token
                nextPushDeadlineUptime = 0
                driverDrainDeadlineUptime = nil
            }
        }
        updateOutputState {
            $0.selectedDevice = device
            $0.actualDevice = device
            $0.lastTelemetry = nil
            $0.engineRunning = true
            $0.playerPlaying = true
            $0.hasDirectSession = installActiveDevice
            $0.ready = true
            $0.healthy = true
        }
        audibilityCache.record(true, for: device, at: uptime())
    }
#endif
}
