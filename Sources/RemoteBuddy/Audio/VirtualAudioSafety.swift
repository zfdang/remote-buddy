@preconcurrency import AVFoundation
import AudioExceptionGuard
import CoreAudio
import Foundation
import os

enum AudioEngineSafety {
    enum Failure: Error { case objectiveCException }

    static func start(_ engine: AVAudioEngine) throws {
        var error: NSError?
        guard RemoteBuddyTryStartAudioEngine(engine, &error) else {
            if let error { throw error }
            throw Failure.objectiveCException
        }
    }
}

enum AudioPlayerNodeSafety {
    static func play(_ player: AVAudioPlayerNode) -> Bool {
        RemoteBuddyTryPlayAudioPlayerNode(player)
    }

    static func schedule(_ player: AVAudioPlayerNode, buffer: AVAudioPCMBuffer,
                         completion: @escaping @Sendable (AVAudioPlayerNodeCompletionCallbackType) -> Void) -> Bool {
        RemoteBuddyTryScheduleAudioPlayerBuffer(player, buffer, completion)
    }

    static func reset(_ player: AVAudioPlayerNode) -> Bool {
        RemoteBuddyTryResetAudioPlayerNode(player)
    }
}

enum VirtualAudioDrainOutcome: String, Equatable {
    case normal
    case forced
}

/// A missing measurement does not veto an otherwise ready engine. Probe off
/// the caller's thread and report a change if HAL actually finds a problem.
final class AudibilityCache: Sendable {
    private struct Probe: Sendable {
        let device: AudioDeviceInfo
        let time: TimeInterval
        let generation: UInt64
        let previous: Bool
        let query: @Sendable () -> Bool
        let changed: @Sendable () -> Void
    }

    private struct State {
        var generation: UInt64 = 0
        var sample: (device: AudioDeviceInfo, time: TimeInterval, healthy: Bool)?
        var refreshing = false
        var pending: Probe?
    }
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let queue: DispatchQueue

    init(queue: DispatchQueue = DispatchQueue(label: "RemoteBuddy.audibility", qos: .userInitiated)) {
        self.queue = queue
    }

    func invalidate() {
        state.withLock {
            $0.generation &+= 1
            $0.sample = nil
            $0.pending = nil
        }
    }

    func record(_ healthy: Bool, for device: AudioDeviceInfo, at time: TimeInterval) {
        state.withLock {
            $0.generation &+= 1
            $0.sample = (device, time, healthy)
            $0.pending = nil
        }
    }

    func value(for device: AudioDeviceInfo, at time: TimeInterval,
               query: @escaping @Sendable () -> Bool, changed: @escaping @Sendable () -> Void) -> Bool {
        let (value, start) = state.withLock { current -> (Bool, Bool) in
            let sample = current.sample.flatMap { $0.device == device ? $0 : nil }
            let value = sample?.healthy ?? true
            if let sample, time - sample.time < 2 { return (value, false) }
            if current.refreshing, current.pending?.generation == current.generation,
               current.pending?.device == device { return (value, false) }
            // An invalidation may arrive during a blocked HAL call. Keep only
            // the latest request and run it when the obsolete call finishes.
            current.pending = Probe(device: device, time: time, generation: current.generation,
                                    previous: value, query: query, changed: changed)
            guard !current.refreshing else { return (value, false) }
            current.refreshing = true
            return (value, true)
        }
        if start { queue.async { [self] in refresh() } }
        return value
    }

    private func refresh() {
        while let probe = state.withLock({ current -> Probe? in
            if current.pending == nil { current.refreshing = false }
            return current.pending
        }) {
            let result = probe.query()
            let notify = state.withLock { current in
                guard probe.generation == current.generation,
                      current.pending?.device == probe.device else { return false }
                current.pending = nil
                current.sample = (probe.device, probe.time, result)
                return result != probe.previous
            }
            if notify { probe.changed() }
        }
    }
}
