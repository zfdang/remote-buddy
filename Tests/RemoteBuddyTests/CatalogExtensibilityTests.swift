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

    @Test func remoteCatalogCoversAllModelsSetupDevicesAndAssets() {
        #expect(Set(RemoteCatalog.allDescriptors.map(\.model)) == Set(RemoteModel.allCases))
        #expect(RemoteCatalog.allDescriptors.count == RemoteModel.allCases.count)

        let bundle = RemoteBuddyResourceBundle.mainOrDevelopment
        for model in RemoteModel.allCases {
            let descriptor = RemoteCatalog.descriptor(for: model)
            #expect(descriptor.model == model)

            if let layout = descriptor.mappingLayout {
                #expect(bundle.url(forResource: layout.illustrationResource, withExtension: "png") != nil)
                let placedButtons = layout.placements.map(\.button)
                #expect(Set(placedButtons).count == placedButtons.count)
                #expect(Set(placedButtons) == Set(descriptor.customizableButtons))
            }

            if let photo = descriptor.photoResource {
                #expect(bundle.url(forResource: photo, withExtension: "png") != nil)
            }

            for row in descriptor.commonPhraseExtraRows {
                for case let button? in row {
                    #expect(CommonPhraseStore.buttons.contains(button))
                }
            }
        }

        for device in RemoteSetupDevice.allCases {
            let descriptor = RemoteCatalog.descriptor(for: device)
            #expect(descriptor.setupDevice == device)
            if let setupImage = descriptor.setupIllustrationResource {
                #expect(bundle.url(forResource: setupImage, withExtension: "png") != nil)
            }
        }

        #expect(RemoteCatalog.model(matchingDISModelNumber: "RC001") == .rc001)
        #expect(RemoteCatalog.model(matchingDISModelNumber: "RC003") == .rc003)
        #expect(RemoteCatalog.model(matchingDISModelNumber: "G9N9N") == nil)
        #expect(RemoteCatalog.model(matchingDISModelNumber: "GY3LE") == nil)
        #expect(RemoteCatalog.model(matchingDISModelNumber: "") == nil)
    }
}
