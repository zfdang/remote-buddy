import Foundation

/// Describes the current configuration without presenting untouched steps as tested.
struct OnboardingCompletionSummary {
    let remoteName: String?
    let remoteModelName: String?
    let buttonsVerified: Bool?
    let microphoneReady: Bool?
    let voiceKeyMode: VoiceKeyMode?
    let tapModeEnabled: Bool?
    let voiceTool: OnboardingVoiceTool?
    let voiceVerified: Bool?
    let hidInputMode: RemoteHIDInputMode?
    let replacedVoiceModeName: String?

    var showsRemoteSection: Bool { remoteName != nil }
    var showsIntegrationModeSection: Bool { voiceTool != nil && voiceKeyMode != nil }

    init(purpose: OnboardingPurpose, remoteName: String, remoteModelName: String? = nil,
         buttonsVerified: Bool, microphoneReady: Bool, voiceKeyMode: VoiceKeyMode,
         tapModeEnabled: Bool, voiceTool: OnboardingVoiceTool, binding: VoiceToolUserBinding?,
         hidInputMode: RemoteHIDInputMode? = nil, replacedVoiceModeName: String? = nil) {
        self.remoteName = purpose == .integration ? nil : remoteName
        self.remoteModelName = purpose == .integration ? nil : remoteModelName
        self.buttonsVerified = purpose == .integration ? nil : buttonsVerified
        self.microphoneReady = purpose == .initialSetup ? microphoneReady : nil
        self.voiceKeyMode = purpose == .addDevice ? nil : voiceKeyMode
        self.tapModeEnabled = purpose == .addDevice ? nil : tapModeEnabled
        self.voiceTool = purpose == .addDevice ? nil : voiceTool
        self.hidInputMode = purpose == .integration ? nil : hidInputMode
        self.voiceVerified = purpose == .addDevice ? nil : (
            binding?.validationState == .verified && binding?.tool == voiceTool &&
            binding?.shortcut == voiceKeyMode && binding?.gestureMode == (tapModeEnabled ? .toggle : .hold)
        )
        self.replacedVoiceModeName = purpose == .addDevice ? nil : replacedVoiceModeName
    }
}
