import CoreAudio
import Foundation

enum VoiceToolRecordingState: Equatable, Sendable {
    case recording
    case idle
    /// CoreAudio did not answer. Never treated as "stopped".
    case unknown
}

/// Reads whether one named app, including its helper processes, is recording from any
/// microphone. It never opens a microphone itself.
struct VoiceToolRecordingProbe: Sendable {
    let bundleIdentifier: String

    func matches(_ processBundleIdentifier: String) -> Bool {
        processBundleIdentifier == bundleIdentifier ||
            processBundleIdentifier.hasPrefix(bundleIdentifier + ".")
    }

    func read() -> VoiceToolRecordingState {
        guard let processes = Self.processes() else { return .unknown }
        // An app that is not running, or never touched audio, has no process object.
        return Self.combine(processes.map { process -> Bool? in
            switch Self.bundleIdentifier(process) {
            case let .success(identifier):
                return matches(identifier) ? Self.isRecording(process) : false
            case .failure:
                // Possibly the tool: only a definite "not recording" can be ignored.
                return Self.isRecording(process) == false ? false : nil
            }
        })
    }

    /// `nil` marks a process whose state could not be read.
    static func combine(_ states: [Bool?]) -> VoiceToolRecordingState {
        if states.contains(true) { return .recording }
        return states.contains(where: { $0 == nil }) ? .unknown : .idle
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
    }

    private static func processes() -> [AudioObjectID]? {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var property = address(kAudioHardwarePropertyProcessObjectList)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &property, 0, nil, &size) == noErr, size > 0 else { return nil }
        let stride = MemoryLayout<AudioObjectID>.stride
        var processes = [AudioObjectID](repeating: 0, count: Int(size) / stride)
        guard AudioObjectGetPropertyData(system, &property, 0, nil, &size, &processes) == noErr else { return nil }
        return Array(processes.prefix(Int(size) / stride))
    }

    private struct UnreadableProcess: Error {}

    private static func bundleIdentifier(_ process: AudioObjectID) -> Result<String, UnreadableProcess> {
        var property = address(kAudioProcessPropertyBundleID)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(process, &property, 0, nil, &size, &value) == noErr else {
            return .failure(UnreadableProcess())
        }
        return .success((value?.takeRetainedValue() as String?) ?? "")
    }

    private static func isRecording(_ process: AudioObjectID) -> Bool? {
        var property = address(kAudioProcessPropertyIsRunningInput)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(process, &property, 0, nil, &size, &value) == noErr else { return nil }
        return value != 0
    }
}

/// Follows the voice tool during one tap-mode hands-free round.
///
/// Toggle-style tools only see key taps. A start tap they ignore, or a round they end on
/// their own (Esc, a click), leaves both sides out of phase, and the next stop tap opens the
/// tool instead of closing it. Everything here runs on the main actor; only the periodic
/// CoreAudio read may happen elsewhere, so nothing is delivered after `end()`.
@MainActor
final class VoiceToolRecordingMonitor {
    enum Event: String, Equatable {
        case started
        case stopped
        case neverStarted = "never_started"
    }

    /// What a key press during a round asks for, judged by the tool rather than by our phase.
    enum PressMeaning: Equatable {
        case stop
        case startAgain
        /// The start tap is still taking effect; wait for the next event.
        case undecided
    }

    typealias Completion = @MainActor @Sendable (VoiceToolRecordingState) -> Void

    /// The tool has not accepted a start tap when it is still idle this long after key-down.
    /// Qianwen normally starts recording within 0.25 s.
    static let startTimeout: TimeInterval = 0.7
    static let sampleInterval: TimeInterval = 0.1

    let bundleIdentifier: String
    private let sample: (@escaping Completion) -> Void
    private let readNow: () -> VoiceToolRecordingState
    private let schedule: OperationScheduler
    private let uptime: () -> TimeInterval

    private var round: UInt64 = 0
    private var onEvent: ((Event) -> Void)?
    private var isStartTapSent: () -> Bool = { false }
    private var nextSample: ScheduledOperation?
    /// What was last reported for this round; `nil` until the tool is known to have started.
    private var reportedRecording: Bool?
    private var wasRecordingBeforeTap = false
    private var hasBaseline = false
    private var hasSeenOneRecordingSample = false

    // These outlive `end()`: the stop tap is sent after the round has been closed.
    private var startTapAt: TimeInterval?
    private var sawRecordingSinceStartTap = false

    init(
        bundleIdentifier: String,
        sample: @escaping (@escaping Completion) -> Void,
        readNow: @escaping () -> VoiceToolRecordingState,
        schedule: @escaping OperationScheduler = ScheduledOperation.mainQueue,
        uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.bundleIdentifier = bundleIdentifier
        self.sample = sample
        self.readNow = readNow
        self.schedule = schedule
        self.uptime = uptime
    }

    convenience init(probe: VoiceToolRecordingProbe) {
        let queue = DispatchQueue(label: "com.zfdang.remote-buddy.voice-tool-recording", qos: .userInitiated)
        self.init(
            bundleIdentifier: probe.bundleIdentifier,
            sample: { completion in
                queue.async {
                    let state = probe.read()
                    DispatchQueue.main.async { completion(state) }
                }
            },
            readNow: { probe.read() }
        )
    }

    /// `isStartTapSent` must be about this round: a press can be queued behind the previous
    /// round's stop tap, and `startTapAt` then still belongs to that round.
    func begin(isStartTapSent: @escaping () -> Bool, onEvent: @escaping (Event) -> Void) {
        end()
        self.isStartTapSent = isStartTapSent
        self.onEvent = onEvent
        takeSample(round: round)
    }

    func end() {
        round &+= 1
        nextSample?.cancel()
        nextSample = nil
        onEvent = nil
        isStartTapSent = { false }
        reportedRecording = nil
        wasRecordingBeforeTap = false
        hasBaseline = false
        hasSeenOneRecordingSample = false
    }

    func noteStartTap() {
        startTapAt = uptime()
        sawRecordingSinceStartTap = false
    }

    func pressMeaning() -> PressMeaning {
        guard onEvent != nil else { return .stop }
        switch (reportedRecording, readNow()) {
        case (nil, _): return .undecided
        case (_, .recording), (true?, .unknown): return .stop
        case (_, .idle), (false?, .unknown): return .startAgain
        }
    }

    /// Checked right before a stop tap: true when the tool has already closed, so that the
    /// tap would open it. A tool that may still be starting is not reported as closed.
    func toolHasAlreadyStopped() -> Bool {
        guard readNow() == .idle, let startTapAt else { return false }
        return sawRecordingSinceStartTap || uptime() - startTapAt >= Self.startTimeout
    }

    private func takeSample(round: UInt64) {
        sample { [weak self] state in
            guard let self, self.round == round else { return }
            if let event = self.event(for: state) {
                self.onEvent?(event)
                // The handler may have ended or restarted the round.
                guard self.round == round else { return }
                if event == .neverStarted {
                    self.end()
                    return
                }
            }
            self.nextSample = self.schedule(Self.sampleInterval) { [weak self] in
                self?.takeSample(round: round)
            }
        }
    }

    private func event(for state: VoiceToolRecordingState) -> Event? {
        guard state != .unknown else { return nil }
        let isRecording = state == .recording
        if let reportedRecording {
            guard isRecording != reportedRecording else { return nil }
            self.reportedRecording = isRecording
            return isRecording ? .started : .stopped
        }
        let isOverdue = isStartTapSent() &&
            (startTapAt.map { uptime() - $0 >= Self.startTimeout } ?? false)
        if !hasBaseline {
            hasBaseline = true
            wasRecordingBeforeTap = isRecording
        }
        guard isRecording else {
            wasRecordingBeforeTap = false
            hasSeenOneRecordingSample = false
            return isOverdue ? .neverStarted : nil
        }
        // A tool that was already recording may be about to close because of the start tap.
        guard !wasRecordingBeforeTap || isOverdue else { return nil }
        sawRecordingSinceStartTap = true
        // Qianwen can open its microphone for 15-60 ms and close it again; that is no start.
        guard hasSeenOneRecordingSample else {
            hasSeenOneRecordingSample = true
            return nil
        }
        reportedRecording = true
        return .started
    }
}
