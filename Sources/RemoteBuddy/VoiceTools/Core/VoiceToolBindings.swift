import Foundation

enum VoiceGestureMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case hold
    case toggle

    var id: String { rawValue }
}

enum VoiceToolBindingSource: String, Codable, Sendable {
    case documentedDefault = "documented_default"
    case userLearned = "user_learned"
    case manuallyConfirmed = "manually_confirmed"
}

enum VoiceToolBindingValidationState: String, Codable, Sendable {
    case staged
    case verified
    case failed
}

enum VoiceToolEvidenceState: String, Codable, Sendable {
    case verified
    case pending
    case stale
    case unknown
}

enum VoiceToolInstallationProbe: String, Codable, Sendable {
    case inputSource
    case applicationBundle
    case none
}

struct VoiceToolUserBinding: Codable, Equatable, Sendable {
    let tool: OnboardingVoiceTool
    let shortcut: VoiceKeyMode
    let gestureMode: VoiceGestureMode
    let source: VoiceToolBindingSource
    var validationState: VoiceToolBindingValidationState
    var verifiedToolVersion: String?
    var verifiedAt: Date?

    func verified(at date: Date = Date()) -> Self {
        var copy = self
        copy.validationState = .verified
        copy.verifiedAt = date
        return copy
    }
}
