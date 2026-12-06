import Foundation

enum OnboardingStep: String, CaseIterable, Codable {
    case voiceTool
    case remoteAvailability
    case permissions
    case remote
    case voiceTrigger
    case voiceTest
    case controls
    case complete

    /// Match the main navigation: environment, connection, buttons, then integration.
    static let visibleCases: [Self] = [
        .permissions, .remoteAvailability, .remote, .controls, .voiceTrigger, .voiceTool,
        .voiceTest, .complete,
    ]

    var requiresRuntime: Bool {
        switch self {
        case .remoteAvailability:
            return false
        case .permissions, .remote, .voiceTrigger, .voiceTool, .voiceTest, .controls, .complete:
            return true
        }
    }

    var previous: OnboardingStep? {
        let step = self
        guard let index = Self.visibleCases.firstIndex(of: step), index > 0 else { return nil }
        return Self.visibleCases[index - 1]
    }

    var next: OnboardingStep? {
        let step = self
        guard let index = Self.visibleCases.firstIndex(of: step), index + 1 < Self.visibleCases.count else {
            return nil
        }
        return Self.visibleCases[index + 1]
    }
}

enum OnboardingPurpose: String, Codable {
    case initialSetup
    case addDevice
    case integration

    var completionDestination: SettingsSection {
        switch self {
        case .initialSetup: return .general
        case .addDevice: return .connection
        case .integration: return .integration
        }
    }

    var steps: [OnboardingStep] {
        switch self {
        case .initialSetup: return OnboardingStep.visibleCases
        case .addDevice: return [.permissions, .remoteAvailability, .remote, .controls, .complete]
        case .integration: return [.permissions, .voiceTrigger, .voiceTool, .voiceTest, .complete]
        }
    }

    var requiresMicrophoneSetup: Bool { self != .addDevice }

    func previousStep(before step: OnboardingStep) -> OnboardingStep? {
        guard let index = steps.firstIndex(of: step), index > 0 else { return nil }
        return steps[index - 1]
    }

    func nextStep(after step: OnboardingStep) -> OnboardingStep? {
        guard let index = steps.firstIndex(of: step), index + 1 < steps.count else { return nil }
        return steps[index + 1]
    }

    func progress(at step: OnboardingStep) -> Double {
        guard let index = steps.firstIndex(of: step), steps.count > 1 else { return 0 }
        return Double(index) / Double(steps.count - 1)
    }
}

enum OnboardingRemoteAvailability: String, CaseIterable, Codable, Identifiable {
    case unselected
    case hasRemote = "has_remote"
    case noRemote = "no_remote"

    var id: String { rawValue }
}

enum OnboardingControlMethod: String, CaseIterable, Codable, Identifiable {
    case unselected
    case physicalRemote = "physical_remote"

    var id: String { rawValue }

    var requiresBluetoothPermission: Bool {
        self != .unselected
    }

    var requiresInputMonitoringPermission: Bool {
        self != .unselected
    }

}


enum OnboardingControlSource: String, CaseIterable, Codable, Identifiable {
    case unselected
    case xiaomiRemote = "xiaomi_remote"
    case t1Remote = "t1_remote"
    case siriRemote = "siri_remote"
    case chromecastRemote = "chromecast_remote"
    case googleStreamerRemote = "google_streamer_remote"

    var id: String { rawValue }

    var titleKey: String { "onboarding.control_source.\(rawValue).title" }
    var detailKey: String { "onboarding.control_source.\(rawValue).detail" }

    var supportedGestureModes: Set<VoiceGestureMode> {
        switch self {
        case .unselected:
            return []
        case .xiaomiRemote, .t1Remote, .siriRemote, .chromecastRemote, .googleStreamerRemote:
            // From the input-tool / macOS Fn output perspective, Remote Buddy holds the configured
            // voice key continuously until audio stops (even though T1's physical voice button
            // operates as press-and-release to start / second-press to stop).
            return [.hold]
        }
    }

    var controlMethod: OnboardingControlMethod {
        switch self {
        case .xiaomiRemote, .t1Remote, .siriRemote, .chromecastRemote, .googleStreamerRemote:
            return .physicalRemote
        case .unselected:
            return .unselected
        }
    }

    func matches(_ model: RemoteModel) -> Bool {
        switch self {
        case .xiaomiRemote:
            return !model.isAppleSiriRemote && !model.isATVVRemote
        case .t1Remote:
            return model.isT1Remote
        case .siriRemote:
            return model.isAppleSiriRemote
        case .chromecastRemote:
            return model.isChromecastRemote
        case .googleStreamerRemote:
            return model.isGoogleStreamerRemote
        case .unselected:
            return false
        }
    }

    func matchesConfirmedCandidate(_ model: RemoteModel) -> Bool {
        model != .unknown && matches(model)
    }

    static func defaultSource(for method: OnboardingControlMethod) -> Self {
        switch method {
        case .physicalRemote: return .xiaomiRemote
        case .unselected: return .unselected
        }
    }
}
