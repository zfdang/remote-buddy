enum VoiceKeyTransition: Equatable {
    case press
    case release
}

struct VoiceKeyLatch {
    private(set) var isHeld = false

    mutating func transition(streaming: Bool) -> VoiceKeyTransition? {
        guard streaming != isHeld else { return nil }
        isHeld = streaming
        return streaming ? .press : .release
    }

    mutating func rollback(_ transition: VoiceKeyTransition) {
        switch transition {
        case .press:
            isHeld = false
        case .release:
            isHeld = true
        }
    }

    mutating func reset() {
        isHeld = false
    }
}
