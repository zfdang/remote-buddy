import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Catalog extensibility invariants")
struct CatalogExtensibilityTests {
    @Test func voiceToolRegistryCoversAllCasesAndDerivesCapabilitiesConsistently() {
        let nonUnselected = OnboardingVoiceTool.allCases.filter { $0 != .unselected }
        #expect(VoiceToolRegistry.visibleTools == nonUnselected)
        #expect(Set(VoiceToolRegistry.visibleTools).count == nonUnselected.count)
        #expect(VoiceToolRegistry.descriptor(for: .unselected).tool == .unselected)

        for tool in VoiceToolRegistry.visibleTools {
            let descriptor = VoiceToolRegistry.descriptor(for: tool)
            #expect(descriptor.tool == tool)
            #expect(descriptor.supportsHoldVoiceRecording == descriptor.supportedModes.contains(.hold))
            #expect(!descriptor.iconSystemName.isEmpty)
            #expect(!descriptor.guideSteps.isEmpty)
            for step in descriptor.guideSteps {
                if case let .screenshot(shot) = step.content {
                    #expect(VoiceToolRegistry.screenshotMetadata(for: shot.resourceName) == shot)
                }
            }
        }
    }
}
