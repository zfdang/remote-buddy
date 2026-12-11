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

/// Protects cache state without holding a lock during CoreAudio calls.
final class AudibilityCache: Sendable {
    private struct CacheState {
        var generation: UInt64 = 0
        var cached: (deviceID: AudioObjectID, checkTime: TimeInterval, healthy: Bool)?
    }

    private let state = OSAllocatedUnfairLock(initialState: CacheState())

    func invalidate() {
        state.withLock {
            $0.generation &+= 1
            $0.cached = nil
        }
    }

    func value(for deviceID: AudioObjectID, at time: TimeInterval, query: () -> Bool) -> Bool {
        for _ in 0..<4 {
            let snapshot = state.withLock { current -> (Bool?, UInt64) in
                if let cached = current.cached, cached.deviceID == deviceID, time - cached.checkTime < 2.0 {
                    return (cached.healthy, current.generation)
                }
                return (nil, current.generation)
            }
            if let value = snapshot.0 { return value }
            let value = query()
            let accepted = state.withLock { current -> Bool in
                guard current.generation == snapshot.1 else { return false }
                current.cached = (deviceID, time, value)
                return true
            }
            if accepted { return value }
        }
        return query()
    }
}
