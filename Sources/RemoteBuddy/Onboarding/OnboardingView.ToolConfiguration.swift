import AppKit
import Combine
import CoreBluetooth
import SwiftUI

extension OnboardingView {
    func refreshVoiceToolAvailability() {
        if let voiceToolAvailabilityOverride {
            voiceToolAvailability = voiceToolAvailabilityOverride
            refreshSelectedVoiceToolRuntimeState()
            return
        }
        voiceToolAvailability = Self.detectVoiceToolAvailability()
        refreshSelectedVoiceToolRuntimeState()
    }

    static func detectVoiceToolAvailability()
        -> [OnboardingVoiceTool: OnboardingVoiceToolAvailability] {
        var availability: [OnboardingVoiceTool: OnboardingVoiceToolAvailability] = [:]
        for tool in OnboardingVoiceToolVisibilityPolicy.tools {
            availability[tool] = OnboardingInputSourceSwitcher.availability(for: tool)
        }
        return availability
    }

    func refreshSelectedVoiceToolRuntimeState() {
        let tool = settings.onboardingVoiceTool
        let state = interactionProbe?.voiceToolRuntimeOverrides[tool]
            ?? OnboardingInputSourceSwitcher.runtimeState(for: tool)
        if voiceToolRuntimeState[tool] != state { voiceToolRuntimeState[tool] = state }
    }

    func selectControlSource(_ source: OnboardingControlSource) {
        settings.setOnboardingControlSource(source)
        if source.supportedGestureModes.count == 1 {
            settings.setOnboardingPreferredGesture(source.supportedGestureModes.first)
        } else {
            settings.setOnboardingPreferredGesture(nil)
        }
        observedRemoteButtons.removeAll()
        chromecastSingleKeyObserved = false
        remoteInputDiagnostic = FirstUseRemoteInputDiagnostic()
        testedControlButtons.removeAll()
        secureInputActive = nil
        secureInputWaitStartedAtUptime = nil
        lastLoggedSecureInputState = nil
    }

    func refreshSystemFunctionKeyUsage() {
        guard systemFunctionKeyAvailableOverride == nil else { return }
        let usage = OnboardingSystemFunctionKeyUsage.current
        if systemFunctionKeyUsage != usage { systemFunctionKeyUsage = usage }
    }
}
