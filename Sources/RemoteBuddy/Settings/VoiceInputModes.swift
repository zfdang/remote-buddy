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

struct VoiceModeShortcut: Identifiable, Equatable, Hashable {
    enum Destination: Equatable, Hashable {
        case cycle
        case mode(Int?)
    }

    let bundleID: String?
    let button: RemoteButton
    let trigger: ButtonTrigger
    let destination: Destination

    var id: String { "\(bundleID ?? ""):\(button.rawValue):\(trigger.rawValue)" }

    @MainActor func scopeTitle(
        using settings: AppSettings,
        profileID: UUID? = nil,
        localization: LocalizationStore
    ) -> String {
        guard let bundleID else {
            return localization.text("button_mapping.app_scope.all_apps")
        }
        guard let profile = settings.applicationButtonProfiles(for: profileID)[bundleID] else {
            return bundleID
        }
        return ApplicationButtonProfiles.displayName(bundleID: bundleID, profile: profile)
    }

    @MainActor func targetTitle(using localization: LocalizationStore) -> String {
        switch destination {
        case .cycle:
            return localization.text("voice_mode.shortcuts.cycle")
        case .mode(let index):
            guard let index, (0..<VoiceInputModes.limit).contains(index) else {
                return localization.text("action.select_voice_input_mode")
            }
            let modeNames = localization.voiceModeNames
            if modeNames.indices.contains(index) {
                return modeNames[index]
            }
            return localization.voiceModeActionName(at: index)
        }
    }
}

struct RemoteVoiceModeShortcuts: Identifiable, Equatable {
    let profile: RemoteDeviceProfile
    let shortcuts: [VoiceModeShortcut]

    var id: UUID { profile.id }
}

struct VoiceInputModes: Codable, Equatable {
    static let limit = 5
    private(set) var entries: [VoiceInputMode] = []
    private(set) var activeIndex = 0
    var active: VoiceInputMode? { entries.isEmpty ? nil : entries[activeIndex] }
    var canAdd: Bool { entries.count < Self.limit }
    var fullWizardSaveTarget: (index: Int, replacesLast: Bool) {
        if canAdd {
            return (entries.count, false)
        }
        return (Self.limit - 1, true)
    }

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

    @discardableResult
    mutating func save(_ mode: VoiceInputMode, at index: Int) -> Bool {
        guard mode.binding.validationState == .verified, mode.binding.tool != .unselected else { return false }
        if entries.indices.contains(index) {
            entries[index] = mode
            return true
        } else if index == entries.count, canAdd {
            entries.append(mode)
            return true
        }
        return false
    }

    mutating func updateBypass(_ enabled: Bool) {
        updateBypass(enabled, at: activeIndex)
    }

    mutating func updateBypass(_ enabled: Bool, at index: Int) {
        guard entries.indices.contains(index) else { return }
        entries[index].bypassInputSourceSwitching = enabled
    }

    mutating func updateName(_ name: String, at index: Int) {
        guard entries.indices.contains(index) else { return }
        entries[index].name = name
    }

    mutating func select(_ index: Int) {
        guard entries.indices.contains(index) else { return }
        activeIndex = index
    }

    mutating func remove(at index: Int) {
        guard entries.indices.contains(index) else { return }
        entries.remove(at: index)
        if entries.isEmpty {
            activeIndex = 0
        } else if index < activeIndex {
            activeIndex -= 1
        } else if activeIndex == entries.count {
            activeIndex = 0
        }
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

    func clearVoiceInputModeConfiguration() {
        onboardingVoiceTrigger = nil
        onboardingVoiceTool = .unselected
        verifiedVoiceToolBinding = nil
        onboardingPreferredGesture = nil
        voiceKeyMode = .suggestedShortcut
        voiceTapModeEnabled = false
        bypassInputSourceSwitching = false
    }

    @discardableResult
    func saveVerifiedVoiceMode(at index: Int) -> Bool {
        guard let binding = verifiedVoiceToolBinding, binding.tool == onboardingVoiceTool,
              binding.shortcut == voiceKeyMode, (binding.gestureMode == .toggle) == voiceTapModeEnabled else { return false }
        return voiceInputModes.save(VoiceInputMode(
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
        guard isOnboardingComplete, voiceInputModes.entries.indices.contains(index) else { return }
        cancelPendingVoiceModeChange?()
        let removedActive = voiceInputModes.activeIndex == index
        voiceInputModes.remove(at: index)
        if removedActive {
            if let active = voiceInputModes.active {
                applyVoiceInputMode(active)
            } else {
                clearVoiceInputModeConfiguration()
            }
        }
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

    func updateVoiceInputModeName(_ name: String?, at index: Int) {
        guard voiceInputModes.entries.indices.contains(index) else { return }
        let normalized = RemoteDeviceNamePolicy.normalizedAlias(name) ?? ""
        guard voiceInputModes.entries[index].name != normalized else { return }
        voiceInputModes.updateName(normalized, at: index)
    }

    func voiceModeShortcuts(for profileID: UUID? = nil) -> [VoiceModeShortcut] {
        let resolvedProfileID = profileID ?? selectedRemoteProfileID
        guard let remote = resolvedProfileID.flatMap({ id in remoteDeviceProfiles.first(where: { $0.id == id }) })
        else { return [] }
        let descriptor = RemoteCatalog.descriptor(for: remote.model)
        let appProfiles = applicationButtonProfiles(for: remote.id)
        let scopes: [String?] = [nil] + sortedApplicationButtonProfiles(for: remote.id).map(\.bundleID)
        var result: [VoiceModeShortcut] = []
        for bundleID in scopes {
            var matches: [VoiceModeShortcut] = []
            for button in descriptor.customizableButtons {
                for trigger in descriptor.supportedTriggers(for: button) {
                    // Inherited gestures are already listed under Global Mapping.
                    if let bundleID {
                        guard appProfiles[bundleID]?.action(for: button, trigger: trigger)?.action.changesVoiceMode == true,
                              isApplicationOverride(bundleID: bundleID, button: button, trigger: trigger, profileID: remote.id) else { continue }
                    }
                    let action = configuredAction(
                        for: button, trigger: trigger, profileID: remote.id,
                        applicationScope: bundleID.map(ApplicationOverrideScope.fixed) ?? .disabled
                    )
                    guard action.action.changesVoiceMode else { continue }
                    let destination: VoiceModeShortcut.Destination = action.action == .cycleVoiceInputMode
                        ? .cycle : .mode(action.voiceModeIndex)
                    matches.append(VoiceModeShortcut(
                        bundleID: bundleID, button: button, trigger: trigger, destination: destination
                    ))
                }
            }
            result.append(contentsOf: matches.sorted { $0.destination.sortOrder < $1.destination.sortOrder })
        }
        return result
    }

    func voiceModeShortcutsByRemote(for profiles: [RemoteDeviceProfile]? = nil) -> [RemoteVoiceModeShortcuts] {
        (profiles ?? remoteDeviceProfiles).compactMap { profile in
            let shortcuts = voiceModeShortcuts(for: profile.id)
            guard !shortcuts.isEmpty else { return nil }
            return RemoteVoiceModeShortcuts(profile: profile, shortcuts: shortcuts)
        }
    }
}

private extension VoiceModeShortcut.Destination {
    var sortOrder: Int {
        switch self {
        case .cycle: return -1
        case .mode(let index): return index ?? Int.max
        }
    }
}
