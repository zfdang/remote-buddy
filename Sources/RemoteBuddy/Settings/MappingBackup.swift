import AppKit

struct MappingBindingBackup: Codable, Equatable, Identifiable {
    let button: RemoteButton
    let trigger: ButtonTrigger
    var configuration: ConfiguredButtonAction
    var launchBundleID: String?
    var id: String { button.rawValue + "/" + trigger.rawValue }

    init(_ button: RemoteButton, _ trigger: ButtonTrigger, _ action: ConfiguredButtonAction,
         apps: [CustomApplicationProfile]) {
        self.button = button
        self.trigger = trigger
        configuration = action.normalizedForAction()
        if configuration.action == .openCustomApplication {
            launchBundleID = apps.first { $0.id == configuration.applicationProfileID }?.bundleIdentifier
            configuration.applicationProfileID = nil
        }
    }

    func validate() throws {
        let c = configuration
        guard c == c.normalizedForAction(), c.applicationProfileID == nil,
              (launchBundleID != nil) == (c.action == .openCustomApplication),
              c.action != .directPassthrough || (trigger == .singleClick && button.supportsDirectPassthrough),
              c.action != .repeatSingleClick || trigger == .longPress
        else { throw BackupError.invalid }
        if let launchBundleID, !MappingScopeBackup.validBundleID(launchBundleID) { throw BackupError.invalid }
        if c.action == .openURL && CustomActionURLPolicy.validatedURL(from: c.urlString) == nil {
            throw BackupError.invalid
        }
        if c.action == .textSnippet && DirectPhrasePolicy.validatedText(from: c.phraseText) == nil {
            throw BackupError.invalid
        }
        if c.action == .directPassthrough, let keyCode = c.passthroughKeyCode,
           DirectPassthroughKey(rawValue: keyCode) == nil {
            throw BackupError.invalid
        }
        if c.action == .selectVoiceMode {
            guard let index = c.voiceModeIndex, (0..<VoiceInputModes.limit).contains(index) else { throw BackupError.invalid }
        }
        if c.action.usesShortcutConfiguration {
            guard c.shortcut != nil, c.action != .customShortcutSequence || c.secondaryShortcut != nil
            else { throw BackupError.invalid }
            for shortcut in [c.shortcut, c.secondaryShortcut].compactMap({ $0 }) {
                guard shortcut.keyCode < 128, shortcut.keyLabel.count <= 128,
                      shortcut.modifierFlagsRawValue == shortcut.modifierFlags.rawValue
                else { throw BackupError.invalid }
            }
        }
    }

    @MainActor
    func resolve(apps: inout [CustomApplicationProfile]) throws -> ConfiguredButtonAction {
        guard let launchBundleID else { return configuration }
        var result = configuration
        if let app = apps.first(where: { $0.bundleIdentifier == launchBundleID }) {
            result.applicationProfileID = app.id
        } else {
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: launchBundleID),
                  let identity = ApplicationButtonProfiles.applicationIdentity(at: url),
                  identity.bundleID == launchBundleID else { throw BackupError.unresolvedApp }
            let app = CustomApplicationProfile(displayName: identity.name, bundleIdentifier: launchBundleID,
                                               applicationPath: url.path)
            apps.append(app)
            result.applicationProfileID = app.id
        }
        return result
    }
}

struct MappingScopeBackup: Codable, Equatable, Identifiable {
    static let globalID = "*"
    let bundleID: String?
    let name: String?
    let bindings: [MappingBindingBackup]
    var wheel: [MappingBindingBackup]?
    var id: String { bundleID ?? Self.globalID }

    static func validBundleID(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 512 && value != globalID &&
            value.rangeOfCharacter(from: .controlCharacters.union(.whitespacesAndNewlines)
                .union(CharacterSet(charactersIn: "/\\"))) == nil
    }

    func validate(keys: Set<String>, model: RemoteModel) throws {
        if let bundleID {
            guard wheel == nil, Self.validBundleID(bundleID), (name?.count ?? 0) <= 256,
                  name?.rangeOfCharacter(from: .controlCharacters) == nil else { throw BackupError.invalid }
        } else {
            let buttons = ShortcutWheel.buttons(for: model)
            guard let wheel, wheel.count == buttons.count, Set(wheel.map(\.button)) == Set(buttons)
            else { throw BackupError.invalid }
            for entry in wheel {
                guard entry.trigger == .singleClick, ShortcutWheel.allows(entry.configuration.action)
                else { throw BackupError.invalid }
                try entry.validate()
            }
            let singles = bindings.filter { $0.trigger == .singleClick }
            guard name == nil, Set(singles.map { $0.button.rawValue }) == keys else { throw BackupError.invalid }
        }
        guard Set(bindings.map(\.id)).count == bindings.count else { throw BackupError.invalid }
        for binding in bindings {
            guard keys.contains(binding.button.rawValue) else { throw BackupError.invalid }
            try binding.validate()
        }
    }
}

@MainActor
struct MappingBackupSnapshot {
    struct OmittedBinding: Equatable {
        let scopeID: String
        let button: RemoteButton
        let trigger: ButtonTrigger
        let action: ButtonAction
        let downgradedToDisabled: Bool
    }

    let targetID: UUID
    let model: RemoteModel
    let original: RemoteDeviceMappings
    private let originalWheel: [String: ConfiguredButtonAction]?
    let apps: [CustomApplicationProfile]
    let scopes: [MappingScopeBackup]
    let omittedBindings: [OmittedBinding]

    init(settings: AppSettings) throws {
        guard let target = settings.selectedRemoteProfile, target.model != .unknown else { throw BackupError.layout }
        targetID = target.id
        model = target.model
        original = settings.currentMappings
        originalWheel = target.wheelOverrides
        let installed = settings.customApplicationProfiles
        apps = installed
        var omitted: [OmittedBinding] = []
        let buttons = RemoteCatalog.descriptor(for: target.model).customizableButtons
        let global = buttons.flatMap { button in
            ButtonTrigger.allCases.compactMap { trigger -> MappingBindingBackup? in
                let binding = trigger == .singleClick
                    ? settings.configuredBaseAction(for: button, trigger: trigger)
                    : settings.secondaryButtonBindings[button]?[trigger]
                guard let binding else { return nil }
                let entry = MappingBindingBackup(button, trigger, binding, apps: installed)
                if (try? entry.validate()) != nil { return entry }
                omitted.append(OmittedBinding(
                    scopeID: MappingScopeBackup.globalID,
                    button: button,
                    trigger: trigger,
                    action: binding.action,
                    downgradedToDisabled: trigger == .singleClick
                ))
                return trigger == .singleClick ? MappingBindingBackup(button, .singleClick, .disabled, apps: []) : nil
            }
        }
        let actions = target.wheelActions
        let wheel = ShortcutWheel.buttons(for: target.model).map { button in
            let action = actions[button] ?? .disabled
            let entry = MappingBindingBackup(button, .singleClick, action, apps: installed)
            if (try? entry.validate()) != nil { return entry }
            omitted.append(OmittedBinding(scopeID: MappingScopeBackup.globalID, button: button,
                                          trigger: .singleClick, action: action.action, downgradedToDisabled: true))
            return MappingBindingBackup(button, .singleClick, .disabled, apps: [])
        }
        scopes = [MappingScopeBackup(bundleID: nil, name: nil, bindings: global, wheel: wheel)] +
            settings.sortedApplicationButtonProfiles.map { entry in
                let bindings = buttons.flatMap { button in
                    ButtonTrigger.allCases.compactMap { trigger -> MappingBindingBackup? in
                        guard let action = entry.profile.action(for: button, trigger: trigger) else { return nil }
                        let backup = MappingBindingBackup(button, trigger, action, apps: installed)
                        if (try? backup.validate()) != nil { return backup }
                        omitted.append(OmittedBinding(
                            scopeID: entry.bundleID,
                            button: button,
                            trigger: trigger,
                            action: action.action,
                            downgradedToDisabled: false
                        ))
                        return nil
                    }
                }
                return MappingScopeBackup(bundleID: entry.bundleID, name: entry.profile.name, bindings: bindings)
            }
        omittedBindings = omitted
    }

    func omittedBindings(for selected: Set<String>) -> [OmittedBinding] {
        omittedBindings.filter { selected.contains($0.scopeID) }
    }

    func export(selected: Set<String>) throws -> SettingsBackup {
        let included = scopes.filter { selected.contains($0.id) }
        guard !included.isEmpty, included.count == selected.count else { throw BackupError.empty }
        let file = SettingsBackup(version: SettingsBackup.Kind.mappings.version, kind: .mappings, model: model,
                                  layout: SettingsBackup.keys(.mappings, model), scopes: included)
        try file.validate(target: model)
        return file
    }

    func apply(_ file: SettingsBackup, selected: Set<String>, to settings: AppSettings) throws {
        guard settings.selectedRemoteProfileID == targetID, settings.selectedRemoteProfile?.model == model,
              let index = settings.remoteDeviceProfiles.firstIndex(where: { $0.id == targetID }),
              !selected.contains(MappingScopeBackup.globalID) || settings.selectedRemoteProfile?.wheelOverrides == originalWheel,
              settings.currentMappings == original, settings.customApplicationProfiles == apps
        else { throw BackupError.stale }
        try file.validate(target: model)
        guard let scopes = file.scopes, !selected.isEmpty, selected.isSubset(of: Set(scopes.map(\.id)))
        else { throw BackupError.empty }

        var wheel: [String: ConfiguredButtonAction] = [:]
        var updated = original
        var profiles = original.parsedApplicationButtonProfiles
        var resolved = apps
        for scope in scopes where selected.contains(scope.id) {
            if let bundleID = scope.bundleID {
                var profile = ApplicationButtonProfile(name: scope.name)
                for binding in scope.bindings {
                    profile.setAction(try binding.resolve(apps: &resolved), for: binding.button, trigger: binding.trigger)
                }
                profiles[bundleID] = profile
            } else {
                updated = try Self.globalMappings(scope, apps: &resolved)
                let defaults = ShortcutWheel.defaults(for: model)
                for entry in scope.wheel ?? [] {
                    let action = try entry.resolve(apps: &resolved)
                    if action != defaults[entry.button] { wheel[entry.button.rawValue] = action }
                }
            }
        }
        updated.applicationButtonProfiles = profiles.isEmpty ? nil : profiles
        // Finish validation and resolve every dependency before publishing any edit.
        if resolved != apps { settings.customApplicationProfiles = resolved }
        if resolved != apps && settings.persistenceFailedSettingKeys.contains(AppSettings.Keys.customApplicationProfiles) {
            settings.customApplicationProfiles = apps
            throw BackupError.save
        }
        func install(_ mappings: RemoteDeviceMappings, wheel: [String: ConfiguredButtonAction]?) {
            settings.withMappingEdit {
                if selected.contains(MappingScopeBackup.globalID) {
                    settings.applyMappings(mappings, model: model)
                    settings.remoteDeviceProfiles[index].wheelOverrides = wheel
                } else {
                    settings.applicationButtonProfiles = mappings.parsedApplicationButtonProfiles
                }
            }
        }
        install(updated, wheel: wheel.isEmpty ? nil : wheel)
        if settings.persistenceFailedSettingKeys.contains(AppSettings.Keys.remoteDeviceProfiles) {
            install(original, wheel: originalWheel)
            if resolved != apps { settings.customApplicationProfiles = apps }
            throw BackupError.save
        }
    }

    private static func globalMappings(_ scope: MappingScopeBackup,
                                       apps: inout [CustomApplicationProfile]) throws -> RemoteDeviceMappings {
        var singles: [RemoteButton: ConfiguredButtonAction] = [:]
        var secondary: [RemoteButton: [ButtonTrigger: ConfiguredButtonAction]] = [:]
        for binding in scope.bindings {
            let action = try binding.resolve(apps: &apps)
            if binding.trigger == .singleClick {
                singles[binding.button] = action
            } else {
                secondary[binding.button, default: [:]][binding.trigger] = action
            }
        }
        return RemoteDeviceMappings(
            buttonBindings: singles.mapValues(\.action),
            buttonShortcuts: singles.compactMapValues(\.shortcut),
            buttonShortcutDeliveryModes: singles.compactMapValues(\.storedShortcutDeliveryMode),
            buttonSecondaryShortcuts: singles.compactMapValues(\.secondaryShortcut),
            buttonSecondaryShortcutDelaysMs: singles.compactMapValues(\.storedSecondaryShortcutDelayMs),
            buttonApplicationProfileIDs: singles.compactMapValues(\.applicationProfileID),
            buttonURLs: singles.compactMapValues(\.urlString),
            buttonPhraseTexts: singles.compactMapValues(\.phraseText),
            buttonVoiceModeIndices: singles.compactMapValues(\.voiceModeIndex),
            buttonPassthroughKeyCodes: singles.compactMapValues(\.passthroughKeyCode),
            secondaryButtonBindings: secondary
        )
    }
}
