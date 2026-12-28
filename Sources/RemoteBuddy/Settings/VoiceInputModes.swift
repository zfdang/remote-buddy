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

struct VoiceModeShortcutGroup: Identifiable {
    enum Destination: Hashable {
        case cycle
        case mode(Int?)
    }

    let id: Destination
    let shortcuts: [ShortcutEditingTarget]

    @MainActor func title(using localization: LocalizationStore) -> String {
        switch id {
        case .cycle: return localization.text("voice_mode.shortcuts.cycle")
        case .mode(let index):
            guard let index, (0..<VoiceInputModes.limit).contains(index) else {
                return localization.text("action.select_voice_input_mode")
            }
            return localization.voiceModeActionName(at: index)
        }
    }
}

struct VoiceModeShortcutScope: Identifiable {
    let id: String?
    let groups: [VoiceModeShortcutGroup]
}

struct VoiceInputModes: Codable, Equatable {
    static let limit = 5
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

    func voiceModeShortcutScopes() -> [VoiceModeShortcutScope] {
        guard let remote = selectedRemoteProfile else { return [] }
        let descriptor = RemoteCatalog.descriptor(for: remote.model)
        let scopes: [String?] = [nil] + sortedApplicationButtonProfiles.map { $0.bundleID }
        return scopes.compactMap { bundleID in
            var grouped: [VoiceModeShortcutGroup.Destination: [ShortcutEditingTarget]] = [:]
            for button in descriptor.customizableButtons {
                for trigger in descriptor.supportedTriggers(for: button) {
                    // Inherited gestures are already listed under Global Mapping.
                    if let bundleID {
                        guard applicationButtonProfiles[bundleID]?.action(for: button, trigger: trigger)?.action.changesVoiceMode == true,
                              isApplicationOverride(bundleID: bundleID, button: button, trigger: trigger) else { continue }
                    }
                    let action = configuredAction(
                        for: button, trigger: trigger, profileID: remote.id,
                        applicationScope: bundleID.map(ApplicationOverrideScope.fixed) ?? .disabled
                    )
                    guard action.action.changesVoiceMode else { continue }
                    let destination: VoiceModeShortcutGroup.Destination = action.action == .cycleVoiceInputMode
                        ? .cycle : .mode(action.voiceModeIndex)
                    grouped[destination, default: []].append(.init(button: button, trigger: trigger))
                }
            }
            guard !grouped.isEmpty else { return nil }
            let groups = grouped.map { VoiceModeShortcutGroup(id: $0.key, shortcuts: $0.value) }
                .sorted { $0.id.sortOrder < $1.id.sortOrder }
            return VoiceModeShortcutScope(id: bundleID, groups: groups)
        }
    }
}

private extension VoiceModeShortcutGroup.Destination {
    var sortOrder: Int {
        switch self {
        case .cycle: return -1
        case .mode(let index): return index ?? Int.max
        }
    }
}
