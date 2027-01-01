import AppKit
import Foundation

/// Controls which application scope is consulted when resolving per-application overrides.
enum ApplicationOverrideScope: Equatable {
    /// Resolve against the live frontmost application at lookup time.
    case live
    /// Resolve against a captured frontmost application bundle identifier (possibly `nil`).
    case fixed(String?)
    /// Ignore per-application overrides and use the remote's own base mapping.
    case disabled
}

/// Per-application button overrides for a single remote profile, chosen by the frontmost
/// application when a button press is resolved. Only buttons and triggers that differ from
/// the remote's base mapping are stored; unlisted buttons keep the remote's base mapping.
struct ApplicationButtonProfile: Codable, Equatable {
    var name: String?
    /// `RemoteButton.rawValue` -> `ButtonTrigger.rawValue` -> `ConfiguredButtonAction`.
    var buttons: [String: [String: ConfiguredButtonAction]]

    init(
        name: String? = nil,
        buttons: [String: [String: ConfiguredButtonAction]] = [:]
    ) {
        self.name = name
        self.buttons = buttons
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decodeIfPresent(String.self, forKey: .name)
        let rawButtons = try container.decodeIfPresent(
            [String: [String: ConfiguredButtonAction.LossyDecodedEntry]].self,
            forKey: .buttons
        ) ?? [:]
        buttons = ConfiguredButtonAction.compactLossyTriggerMap(rawButtons)
    }

    var buttonOverrideCount: Int {
        buttons.values.reduce(0) { $0 + $1.count }
    }

    func action(for button: RemoteButton, trigger: ButtonTrigger) -> ConfiguredButtonAction? {
        buttons[button.rawValue]?[trigger.rawValue]
    }

    mutating func setAction(
        _ action: ConfiguredButtonAction?,
        for button: RemoteButton,
        trigger: ButtonTrigger
    ) {
        var triggers = buttons[button.rawValue] ?? [:]
        triggers[trigger.rawValue] = action
        buttons[button.rawValue] = triggers.isEmpty ? nil : triggers
    }

    /// The same profile without `excluded` buttons, for seeding presets that must not
    /// take over buttons the user has remapped on the remote itself.
    func excludingButtons(_ excluded: Set<RemoteButton>) -> ApplicationButtonProfile {
        guard !excluded.isEmpty else { return self }
        var copy = self
        copy.buttons = buttons.filter { key, _ in
            RemoteButton(rawValue: key).map { !excluded.contains($0) } ?? true
        }
        return copy
    }
}

enum ApplicationButtonProfiles {

    static func displayName(bundleID: String, profile: ApplicationButtonProfile?) -> String {
        if let name = profile?.name, !name.isEmpty { return name }
        return bundleID
    }

    /// Reads an `.app` bundle's identifier and user-visible display name.
    static func applicationIdentity(at url: URL) -> (bundleID: String, name: String)? {
        guard let bundle = Bundle(url: url),
              let bundleID = bundle.bundleIdentifier,
              !bundleID.isEmpty
        else { return nil }
        let rawName = FileManager.default.displayName(atPath: url.path)
        let name = rawName.hasSuffix(".app") ? String(rawName.dropLast(4)) : rawName
        return (bundleID, name.isEmpty ? bundleID : name)
    }

    @MainActor
    static func currentFrontmostBundleIdentifier() -> String? {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    }

    /// Currently running desktop apps suitable for quick selection on the mapping page.
    @MainActor
    static func runningApplications(
        excluding excludedBundleIDs: Set<String>
    ) -> [(bundleID: String, name: String)] {
        let selfBundleID = Bundle.main.bundleIdentifier
        var seen: [String: String] = [:]
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            guard let bundleID = app.bundleIdentifier,
                  !bundleID.isEmpty,
                  bundleID != selfBundleID,
                  !excludedBundleIDs.contains(bundleID),
                  seen[bundleID] == nil
            else { continue }
            let rawName = app.localizedName ?? bundleID
            let name = rawName.isEmpty ? bundleID : rawName
            seen[bundleID] = name
        }
        return seen
            .map { (bundleID: $0.key, name: $0.value) }
            .sorted { left, right in
                let order = left.name.localizedStandardCompare(right.name)
                if order != .orderedSame { return order == .orderedAscending }
                return left.bundleID < right.bundleID
            }
    }
}

extension AppSettings {
    /// Per-application overrides owned by `profileID` (or the selected remote when `nil` / matching).
    func applicationButtonProfiles(for profileID: UUID?) -> [String: ApplicationButtonProfile] {
        guard let profileID else { return applicationButtonProfiles }
        if profileID == selectedRemoteProfileID {
            return applicationButtonProfiles
        }
        return remoteDeviceProfiles
            .first(where: { $0.id == profileID })?
            .mappings.parsedApplicationButtonProfiles ?? [:]
    }

    private func applicationButtonProfile(
        for profileID: UUID?,
        applicationScope: ApplicationOverrideScope
    ) -> ApplicationButtonProfile? {
        let profiles = applicationButtonProfiles(for: profileID)
        let bundleID: String?
        switch applicationScope {
        case .disabled:
            return nil
        case .live:
            guard !profiles.isEmpty else { return nil }
            bundleID = frontmostApplicationBundleIdentifier()
        case let .fixed(captured):
            bundleID = captured
        }
        guard let bundleID else { return nil }
        return profiles[bundleID]
    }

    /// Returns the frontmost or captured application's override for `button` and `trigger` on `profileID`, if any.
    func applicationButtonOverride(
        for button: RemoteButton,
        trigger: ButtonTrigger,
        profileID: UUID?,
        applicationScope: ApplicationOverrideScope = .live
    ) -> ConfiguredButtonAction? {
        applicationButtonProfile(for: profileID, applicationScope: applicationScope)?
            .action(for: button, trigger: trigger)
    }

    /// Returns `true` when the resolved application scope overrides `button` on any trigger.
    func hasApplicationOverride(
        for button: RemoteButton,
        profileID: UUID?,
        applicationScope: ApplicationOverrideScope = .live
    ) -> Bool {
        applicationButtonProfile(for: profileID, applicationScope: applicationScope)?
            .buttons[button.rawValue]?.isEmpty == false
    }

    /// Action inherited by `(bundleID, button, trigger)` when no override exists on that trigger.
    /// Respects any single-click override on the same button (for example `.openURL` disabling default hold-repeat).
    func applicationInheritedAction(
        bundleID: String,
        button: RemoteButton,
        trigger: ButtonTrigger
    ) -> ConfiguredButtonAction {
        inheritedBaseAction(
            for: button,
            trigger: trigger,
            profileID: selectedRemoteProfileID,
            applicationScope: .fixed(bundleID)
        )
    }

    /// Action displayed/edited for `bundleID` on the selected remote's mapping page.
    /// Uses `configuredAction` so display stays identical to runtime resolution
    /// (including suppressing secondary triggers when `.singleClick` is `.directPassthrough`).
    func applicationScopedAction(
        bundleID: String,
        button: RemoteButton,
        trigger: ButtonTrigger
    ) -> ConfiguredButtonAction {
        configuredAction(
            for: button,
            trigger: trigger,
            profileID: selectedRemoteProfileID,
            applicationScope: .fixed(bundleID)
        )
    }

    /// Saves a normalized override for `bundleID` on the selected remote; matching the inherited action removes it.
    func setApplicationScopedAction(
        _ action: ConfiguredButtonAction,
        bundleID: String,
        button: RemoteButton,
        trigger: ButtonTrigger
    ) {
        withMappingEdit {
            var profile = applicationButtonProfiles[bundleID] ?? ApplicationButtonProfile()
            let normalized = action.normalizedForAction()
            let inherited = applicationInheritedAction(bundleID: bundleID, button: button, trigger: trigger)
                .normalizedForAction()
            profile.setAction(normalized == inherited ? nil : normalized, for: button, trigger: trigger)
            if trigger == .singleClick,
               normalized.action.preventsHoldRepeat,
               profile.action(for: button, trigger: .longPress)?.action == .repeatSingleClick {
                profile.setAction(nil, for: button, trigger: .longPress)
            }
            applicationButtonProfiles[bundleID] = profile
            if trigger == .singleClick {
                pruneRedundantLongPressOverride(bundleID: bundleID, button: button)
            }
        }
    }

    /// Explicitly removes any override for `button` and `trigger` from `bundleID` on the selected remote.
    func clearApplicationOverride(
        bundleID: String,
        button: RemoteButton,
        trigger: ButtonTrigger
    ) {
        withMappingEdit {
            guard var profile = applicationButtonProfiles[bundleID] else { return }
            profile.setAction(nil, for: button, trigger: trigger)
            applicationButtonProfiles[bundleID] = profile
            if trigger == .singleClick {
                pruneRedundantLongPressOverride(bundleID: bundleID, button: button)
            }
        }
    }

    /// Removes stored per-application overrides on `profileID` that now match their inherited action
    /// after updating a base binding, preventing hidden overrides from reappearing later.
    func pruneMatchingApplicationOverrides(
        for button: RemoteButton,
        trigger: ButtonTrigger,
        profileID: UUID?
    ) {
        let resolvedProfileID = profileID ?? selectedRemoteProfileID
        let triggers: [ButtonTrigger] = trigger == .singleClick ? [.singleClick, .longPress] : [trigger]
        pruneApplicationOverrides(buttons: [button], triggers: triggers, profileID: resolvedProfileID)
    }

    func pruneAllMatchingApplicationOverrides(for profileID: UUID?) {
        let resolvedProfileID = profileID ?? selectedRemoteProfileID
        pruneApplicationOverrides(
            buttons: RemoteButton.allCases,
            triggers: [.singleClick, .doubleClick, .longPress],
            profileID: resolvedProfileID
        )
    }

    private func pruneApplicationOverrides(
        buttons: [RemoteButton],
        triggers: [ButtonTrigger],
        profileID: UUID?,
        bundleIDs: Set<String>? = nil
    ) {
        var profiles = applicationButtonProfiles(for: profileID)
        guard !profiles.isEmpty else { return }

        let targetBundleIDs = bundleIDs.map { Array($0) } ?? Array(profiles.keys)

        // Prune `.singleClick` before `.longPress` so `.longPress` inheritance observes cleared `.singleClick` state.
        let orderedTriggers = triggers.sorted { left, right in
            (left == .longPress ? 1 : 0) < (right == .longPress ? 1 : 0)
        }
        var didChange = false
        for trigger in orderedTriggers {
            for bundleID in targetBundleIDs {
                guard var profile = profiles[bundleID] else { continue }
                var profileChanged = false
                for button in buttons {
                    guard let override = profile.action(for: button, trigger: trigger) else { continue }
                    let inherited = inheritedBaseAction(
                        for: button,
                        trigger: trigger,
                        profileID: profileID,
                        applicationScope: .fixed(bundleID)
                    )
                    if override.normalizedForAction() == inherited.normalizedForAction() {
                        profile.setAction(nil, for: button, trigger: trigger)
                        profileChanged = true
                    }
                }
                if profileChanged {
                    profiles[bundleID] = profile
                    didChange = true
                }
            }
            if trigger == .singleClick, didChange {
                storeApplicationButtonProfiles(profiles, for: profileID)
            }
        }
        if didChange {
            storeApplicationButtonProfiles(profiles, for: profileID)
        }
    }

    private func storeApplicationButtonProfiles(
        _ profiles: [String: ApplicationButtonProfile],
        for profileID: UUID?
    ) {
        if let profileID, profileID != selectedRemoteProfileID {
            guard let index = remoteDeviceProfiles.firstIndex(where: { $0.id == profileID }) else { return }
            let mappings = remoteDeviceProfiles[index].mappings
            remoteDeviceProfiles[index].mappings = RemoteDeviceMappings(
                buttonBindings: mappings.parsedButtonBindings,
                buttonShortcuts: mappings.parsedButtonShortcuts,
                buttonShortcutDeliveryModes: mappings.parsedButtonShortcutDeliveryModes,
                buttonSecondaryShortcuts: mappings.parsedButtonSecondaryShortcuts,
                buttonSecondaryShortcutDelaysMs: mappings.parsedButtonSecondaryShortcutDelaysMs,
                buttonApplicationProfileIDs: mappings.parsedButtonApplicationProfileIDs,
                buttonURLs: mappings.parsedButtonURLs,
                buttonPhraseTexts: mappings.parsedButtonPhraseTexts,
                buttonVoiceModeIndices: mappings.parsedButtonVoiceModeIndices,
                buttonScrollAtPointer: mappings.parsedButtonScrollAtPointer,
                buttonPassthroughKeyCodes: mappings.parsedButtonPassthroughKeyCodes,
                secondaryButtonBindings: mappings.parsedSecondaryButtonBindings,
                applicationButtonProfiles: profiles
            )
            return
        }
        applicationButtonProfiles = profiles
    }

    private func pruneRedundantLongPressOverride(bundleID: String, button: RemoteButton) {
        guard var profile = applicationButtonProfiles[bundleID],
              let longPress = profile.action(for: button, trigger: .longPress)
        else { return }
        let inherited = applicationInheritedAction(bundleID: bundleID, button: button, trigger: .longPress)
            .normalizedForAction()
        if longPress.normalizedForAction() == inherited {
            profile.setAction(nil, for: button, trigger: .longPress)
            applicationButtonProfiles[bundleID] = profile
        }
    }

    func hasApplicationOverride(for button: RemoteButton) -> Bool {
        let triggers = RemoteCatalog.descriptor(for: selectedRemoteProfile?.model ?? .unknown)
            .supportedTriggers(for: button)
        return applicationButtonProfiles.contains { bundleID, profile in
            guard profile.buttons[button.rawValue] != nil else { return false }
            return triggers.contains { isApplicationOverride(bundleID: bundleID, button: button, trigger: $0) }
        }
    }

    func isApplicationOverride(
        bundleID: String,
        button: RemoteButton,
        trigger: ButtonTrigger,
        profileID: UUID? = nil
    ) -> Bool {
        let resolvedProfileID = profileID ?? selectedRemoteProfileID
        let targetModel = resolvedProfileID
            .flatMap { id in remoteDeviceProfiles.first(where: { $0.id == id }) }?.model
        if trigger != .singleClick,
           let targetModel,
           !RemoteCatalog.descriptor(for: targetModel).supportedTriggers(for: button).contains(trigger) {
            return false
        }
        if trigger != .singleClick,
           configuredAction(
               for: button,
               trigger: .singleClick,
               profileID: resolvedProfileID,
               applicationScope: .fixed(bundleID)
           ).action == .directPassthrough {
            return false
        }
        guard let override = applicationButtonProfiles(for: resolvedProfileID)[bundleID]?
            .action(for: button, trigger: trigger)
        else {
            return false
        }
        let inherited = inheritedBaseAction(
            for: button,
            trigger: trigger,
            profileID: resolvedProfileID,
            applicationScope: .fixed(bundleID)
        )
        return override.normalizedForAction() != inherited.normalizedForAction()
    }

    /// Returns `true` when any per-application profile on `profileID` overrides `button`
    /// on any trigger (single-click, double-click, or long-press).
    func hasAnyApplicationOverride(for button: RemoteButton, profileID: UUID?) -> Bool {
        applicationButtonProfiles(for: profileID).values.contains { profile in
            profile.buttons[button.rawValue]?.isEmpty == false
        }
    }

    func addApplicationButtonProfile(bundleID: String, name: String) {
        if var existing = applicationButtonProfiles[bundleID] {
            if existing.name?.isEmpty ?? true {
                existing.name = name
                applicationButtonProfiles[bundleID] = existing
            }
            return
        }
        applicationButtonProfiles[bundleID] = ApplicationButtonProfile(name: name)
    }

    func removeApplicationButtonProfile(bundleID: String) {
        applicationButtonProfiles.removeValue(forKey: bundleID)
    }

    /// Copies one application's button overrides from `sourceProfileID` to a same-model
    /// `targetProfileID`, overwriting any existing configuration for `bundleID` on the target.
    @discardableResult
    func copyApplicationButtonProfile(
        bundleID: String,
        from sourceProfileID: UUID,
        to targetProfileID: UUID
    ) -> Bool {
        guard sourceProfileID != targetProfileID,
              let source = remoteDeviceProfiles.first(where: { $0.id == sourceProfileID }),
              let target = remoteDeviceProfiles.first(where: { $0.id == targetProfileID }),
              source.model != .unknown,
              source.model == target.model,
              let sourceProfile = applicationButtonProfiles(for: sourceProfileID)[bundleID]
        else { return false }

        withMappingEdit {
            var targetProfiles = applicationButtonProfiles(for: targetProfileID)
            targetProfiles[bundleID] = sourceProfile
            storeApplicationButtonProfiles(targetProfiles, for: targetProfileID)
            pruneApplicationOverrides(
                buttons: RemoteButton.allCases,
                triggers: [.singleClick, .doubleClick, .longPress],
                profileID: targetProfileID,
                bundleIDs: [bundleID]
            )
        }
        AppLogger.shared.write(
            "SETTINGS MAPPING copied scope=application bundle=\(bundleID) " +
                "model=\(source.model.rawValue) from=\(sourceProfileID) to=\(targetProfileID)"
        )
        return true
    }

    /// Copies the base (all-applications default) mappings from `sourceProfileID` to a
    /// same-model `targetProfileID`, preserving the target's own per-application overrides
    /// while pruning any overrides that now match the copied base mappings.
    @discardableResult
    func copyBaseButtonMappings(
        from sourceProfileID: UUID,
        to targetProfileID: UUID
    ) -> Bool {
        guard sourceProfileID != targetProfileID,
              let sourceIndex = remoteDeviceProfiles.firstIndex(where: { $0.id == sourceProfileID }),
              let targetIndex = remoteDeviceProfiles.firstIndex(where: { $0.id == targetProfileID }),
              remoteDeviceProfiles[sourceIndex].model != .unknown,
              remoteDeviceProfiles[sourceIndex].model == remoteDeviceProfiles[targetIndex].model
        else { return false }

        let sourceModel = remoteDeviceProfiles[sourceIndex].model
        let isSourceSelected = sourceProfileID == selectedRemoteProfileID
        let sourceBindings = isSourceSelected ? buttonBindings : remoteDeviceProfiles[sourceIndex].mappings.parsedButtonBindings
        let sourceShortcuts = isSourceSelected ? buttonShortcuts : remoteDeviceProfiles[sourceIndex].mappings.parsedButtonShortcuts
        let sourceDeliveryModes = isSourceSelected ? buttonShortcutDeliveryModes : remoteDeviceProfiles[sourceIndex].mappings.parsedButtonShortcutDeliveryModes
        let sourceSecondaryShortcuts = isSourceSelected ? buttonSecondaryShortcuts : remoteDeviceProfiles[sourceIndex].mappings.parsedButtonSecondaryShortcuts
        let sourceSecondaryShortcutDelaysMs = isSourceSelected ? buttonSecondaryShortcutDelaysMs : remoteDeviceProfiles[sourceIndex].mappings.parsedButtonSecondaryShortcutDelaysMs
        let sourceAppIDs = isSourceSelected ? buttonApplicationProfileIDs : remoteDeviceProfiles[sourceIndex].mappings.parsedButtonApplicationProfileIDs
        let sourceURLs = isSourceSelected ? buttonURLs : remoteDeviceProfiles[sourceIndex].mappings.parsedButtonURLs
        let sourcePhraseTexts = isSourceSelected ? buttonPhraseTexts : remoteDeviceProfiles[sourceIndex].mappings.parsedButtonPhraseTexts
        let sourceVoiceModeIndices = isSourceSelected ? buttonVoiceModeIndices : remoteDeviceProfiles[sourceIndex].mappings.parsedButtonVoiceModeIndices
        let sourceScrollAtPointer = isSourceSelected ? buttonScrollAtPointer : remoteDeviceProfiles[sourceIndex].mappings.parsedButtonScrollAtPointer
        let sourcePassthroughKeyCodes = isSourceSelected ? buttonPassthroughKeyCodes : remoteDeviceProfiles[sourceIndex].mappings.parsedButtonPassthroughKeyCodes
        let sourceSecondary = isSourceSelected ? secondaryButtonBindings : remoteDeviceProfiles[sourceIndex].mappings.parsedSecondaryButtonBindings

        withMappingEdit {
            if targetProfileID == selectedRemoteProfileID {
                buttonBindings = sourceBindings
                buttonShortcuts = sourceShortcuts
                buttonShortcutDeliveryModes = sourceDeliveryModes
                buttonSecondaryShortcuts = sourceSecondaryShortcuts
                buttonSecondaryShortcutDelaysMs = sourceSecondaryShortcutDelaysMs
                buttonApplicationProfileIDs = sourceAppIDs
                buttonURLs = sourceURLs
                buttonPhraseTexts = sourcePhraseTexts
                buttonVoiceModeIndices = sourceVoiceModeIndices
                buttonScrollAtPointer = sourceScrollAtPointer
                buttonPassthroughKeyCodes = sourcePassthroughKeyCodes
                secondaryButtonBindings = sourceSecondary
            } else {
                let targetAppProfiles = remoteDeviceProfiles[targetIndex].mappings.parsedApplicationButtonProfiles
                remoteDeviceProfiles[targetIndex].mappings = RemoteDeviceMappings(
                    buttonBindings: sourceBindings,
                    buttonShortcuts: sourceShortcuts,
                    buttonShortcutDeliveryModes: sourceDeliveryModes,
                    buttonSecondaryShortcuts: sourceSecondaryShortcuts,
                    buttonSecondaryShortcutDelaysMs: sourceSecondaryShortcutDelaysMs,
                    buttonApplicationProfileIDs: sourceAppIDs,
                    buttonURLs: sourceURLs,
                    buttonPhraseTexts: sourcePhraseTexts,
                    buttonVoiceModeIndices: sourceVoiceModeIndices,
                    buttonScrollAtPointer: sourceScrollAtPointer,
                    buttonPassthroughKeyCodes: sourcePassthroughKeyCodes,
                    secondaryButtonBindings: sourceSecondary,
                    applicationButtonProfiles: targetAppProfiles
                )
            }
            pruneAllMatchingApplicationOverrides(for: targetProfileID)
        }
        AppLogger.shared.write(
            "SETTINGS MAPPING copied scope=default model=\(sourceModel.rawValue) " +
                "from=\(sourceProfileID) to=\(targetProfileID)"
        )
        return true
    }

    var sortedApplicationButtonProfiles: [(bundleID: String, profile: ApplicationButtonProfile)] {
        sortedApplicationButtonProfiles(for: nil)
    }

    func sortedApplicationButtonProfiles(for profileID: UUID?) -> [(bundleID: String, profile: ApplicationButtonProfile)] {
        applicationButtonProfiles(for: profileID)
            .map { (bundleID: $0.key, profile: $0.value) }
            .sorted { left, right in
                let leftName = ApplicationButtonProfiles.displayName(bundleID: left.bundleID, profile: left.profile)
                let rightName = ApplicationButtonProfiles.displayName(bundleID: right.bundleID, profile: right.profile)
                let order = leftName.localizedStandardCompare(rightName)
                if order != .orderedSame { return order == .orderedAscending }
                return left.bundleID < right.bundleID
            }
    }
}
