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

/// Synchronous callers read the last measured value only. One background
/// refresh may run at a time, even when invalidations outpace HAL responses.
final class AudibilityCache: Sendable {
    private struct State {
        var generation: UInt64 = 0
        var sample: (device: AudioDeviceInfo, time: TimeInterval, healthy: Bool)?
        var refreshing = false
    }
    private let state = OSAllocatedUnfairLock(initialState: State())

    func invalidate() {
        state.withLock {
            $0.generation &+= 1
            $0.sample = nil
        }
    }

    func record(_ healthy: Bool, for device: AudioDeviceInfo, at time: TimeInterval) {
        state.withLock {
            $0.generation &+= 1
            $0.sample = (device, time, healthy)
        }
    }

    func value(for device: AudioDeviceInfo, at time: TimeInterval,
               query: @escaping @Sendable () -> Bool, changed: @escaping @Sendable () -> Void) -> Bool {
        let (value, token) = state.withLock { current -> (Bool, UInt64?) in
            let sample = current.sample.flatMap { $0.device == device ? $0 : nil }
            let value = sample?.healthy ?? false
            if current.refreshing || sample.map({ time - $0.time < 2 }) == true { return (value, nil) }
            current.refreshing = true
            return (value, current.generation)
        }
        guard let token else { return value }
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let result = query()
            let notify = state.withLock { current in
                current.refreshing = false
                guard token == current.generation else { return false }
                current.sample = (device, time, result)
                return result != value
            }
            if notify { changed() }
        }
        return value
    }
}
