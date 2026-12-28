import Foundation

/// A mode is a complete wizard result. The list stays committed while the wizard
/// uses the live trigger fields for testing, including across an app restart.
struct VoiceInputMode: Codable, Equatable {
    let binding: VoiceToolUserBinding
    var bypassInputSourceSwitching: Bool
    var name = ""

    @MainActor static func defaultName(
        tool: OnboardingVoiceTool, shortcut: VoiceKeyMode, using localization: LocalizationStore
    ) -> String {
        "\(localization.text(tool.titleKey)) · \(shortcut.displayName(using: localization))"
    }

    @MainActor func displayName(using localization: LocalizationStore) -> String {
        name.isEmpty ? Self.defaultName(tool: binding.tool, shortcut: binding.shortcut, using: localization) : name
    }
}

struct CycleVoiceInputModeBinding: Equatable, Hashable {
    let button: RemoteButton
    let trigger: ButtonTrigger

    @MainActor func displayLabel(using localization: LocalizationStore) -> String {
        "\(button.displayName(using: localization)) · \(trigger.displayName(using: localization))"
    }
}

struct VoiceInputModes: Codable, Equatable {
    static let limit = ButtonAction.directVoiceModes.count
    private(set) var entries: [VoiceInputMode] = []
    private(set) var activeIndex = 0
    var active: VoiceInputMode? { entries.isEmpty ? nil : entries[activeIndex] }
    var canAdd: Bool { entries.count < Self.limit }

    init() {}

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        entries = try values.decode([VoiceInputMode].self, forKey: .entries)
        activeIndex = try values.decode(Int.self, forKey: .activeIndex)
        guard entries.count <= Self.limit,
              entries.isEmpty ? activeIndex == 0 : entries.indices.contains(activeIndex),
              entries.allSatisfy({ $0.binding.validationState == .verified && $0.binding.tool != .unselected })
        else {
            throw DecodingError.dataCorruptedError(
                forKey: .entries, in: values, debugDescription: "Invalid voice modes"
            )
        }
    }

    mutating func save(_ mode: VoiceInputMode, at index: Int) {
        guard mode.binding.validationState == .verified, mode.binding.tool != .unselected else { return }
        if entries.indices.contains(index) {
            entries[index] = mode
        } else if index == entries.count, canAdd {
            entries.append(mode)
        }
    }

    mutating func updateBypass(_ enabled: Bool) {
        updateBypass(enabled, at: activeIndex)
    }

    mutating func updateBypass(_ enabled: Bool, at index: Int) {
        guard entries.indices.contains(index) else { return }
        entries[index].bypassInputSourceSwitching = enabled
    }

    mutating func select(_ index: Int) {
        guard entries.indices.contains(index) else { return }
        activeIndex = index
    }

    mutating func remove(at index: Int) {
        guard entries.count > 1, entries.indices.contains(index) else { return }
        entries.remove(at: index)
        if index < activeIndex { activeIndex -= 1 }
        if activeIndex == entries.count { activeIndex = 0 }
    }
}

extension AppSettings {
    func applyVoiceInputMode(_ mode: VoiceInputMode) {
        let binding = mode.binding
        onboardingVoiceTrigger = nil
        onboardingVoiceTool = binding.tool
        verifiedVoiceToolBinding = binding
        onboardingPreferredGesture = binding.gestureMode
        voiceKeyMode = binding.shortcut
        voiceTapModeEnabled = binding.gestureMode == .toggle
        bypassInputSourceSwitching = mode.bypassInputSourceSwitching
    }

    func saveVerifiedVoiceMode(at index: Int) {
        guard let binding = verifiedVoiceToolBinding, binding.tool == onboardingVoiceTool,
              binding.shortcut == voiceKeyMode, (binding.gestureMode == .toggle) == voiceTapModeEnabled else { return }
        voiceInputModes.save(VoiceInputMode(
            binding: binding, bypassInputSourceSwitching: bypassInputSourceSwitching,
            name: RemoteDeviceNamePolicy.normalizedAlias(draftVoiceModeName) ?? ""
        ), at: index)
    }

    func selectVoiceInputMode(_ index: Int) {
        guard isOnboardingComplete, voiceInputModes.entries.indices.contains(index) else { return }
        voiceInputModes.select(index)
        applyVoiceInputMode(voiceInputModes.entries[index])
    }

    func removeVoiceInputMode(at index: Int) {
        guard isOnboardingComplete, voiceInputModes.entries.count > 1,
              voiceInputModes.entries.indices.contains(index) else { return }
        cancelPendingVoiceModeChange?()
        let removedActive = voiceInputModes.activeIndex == index
        voiceInputModes.remove(at: index)
        if removedActive, let active = voiceInputModes.active { applyVoiceInputMode(active) }
    }

    func setBypassInputSourceSwitching(_ enabled: Bool, forVoiceModeAt index: Int) {
        guard voiceInputModes.entries.indices.contains(index),
              voiceInputModes.entries[index].binding.tool.preferredInputSourceID != nil
        else { return }
        voiceInputModes.updateBypass(enabled, at: index)
        if index == voiceInputModes.activeIndex, bypassInputSourceSwitching != enabled {
            bypassInputSourceSwitching = enabled
        }
    }

    func cycleVoiceInputModeBindings() -> [CycleVoiceInputModeBinding] {
        let profileID = selectedRemoteProfileID
        let descriptor = RemoteCatalog.descriptor(for: selectedRemoteProfile?.model ?? .unknown)
        var matches: [CycleVoiceInputModeBinding] = []
        for button in descriptor.customizableButtons {
            for trigger in descriptor.supportedTriggers(for: button) {
                if configuredAction(
                    for: button,
                    trigger: trigger,
                    profileID: profileID,
                    applicationScope: .disabled
                ).action == .cycleVoiceInputMode {
                    matches.append(CycleVoiceInputModeBinding(button: button, trigger: trigger))
                }
            }
        }
        return matches
    }
}
