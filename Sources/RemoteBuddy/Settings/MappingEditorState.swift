import AppKit
import Observation

/// The segmented control and its content must always describe the same behavior.
/// A nil selection is the “Run Action” segment, including an uncommitted edit.
enum MappingEditorPane: Equatable {
    case actions, passthrough, repeatClick, disabled

    init(saved: ButtonAction, browsing: Bool, hasDraft: Bool) {
        if hasDraft || browsing { self = .actions }
        else {
            switch saved {
            case .disabled: self = .disabled
            case .directPassthrough: self = .passthrough
            case .repeatSingleClick: self = .repeatClick
            default: self = .actions
            }
        }
    }

    var selection: ButtonAction? {
        switch self {
        case .actions: nil
        case .disabled: .disabled
        case .passthrough: .directPassthrough
        case .repeatClick: .repeatSingleClick
        }
    }
}

/// Browsing is independent of the mapping and never changes the stored action.
enum MappingActionFilter: String, CaseIterable, Identifiable {
    case basicKeys, shortcuts, voice, commonPhrases, applications, links, systemAndMedia

    var id: String { rawValue }
    var localizationKey: String { "mapping.filter." + rawValue }

    var icon: String {
        switch self {
        case .basicKeys: "keyboard"
        case .shortcuts: "command"
        case .voice: "waveform"
        case .commonPhrases: "text.quote"
        case .applications: "arrow.up.forward.app"
        case .links: "link"
        case .systemAndMedia: "speaker.wave.2"
        }
    }

    init?(action: ButtonAction) {
        switch action {
        case .disabled, .directPassthrough, .repeatSingleClick: return nil
        case .customShortcut, .customShortcutSequence: self = .shortcuts
        case _ where action.changesVoiceMode: self = .voice
        case .openURL: self = .links
        case .openCustomApplication: self = .applications
        case .textSnippet, .openShortcutWheel, .openCommonPhrases: self = .commonPhrases
        default:
            if action.presetApplication != nil { self = .applications }
            else { self = action.category == .systemAndMedia ? .systemAndMedia : .basicKeys }
        }
    }

    /// Reopen a saved form when returning to its category. Links have only one action.
    func panelAction(saved: ButtonAction) -> ButtonAction? {
        if self == .links { return .openURL }
        guard saved.hasMappingParameters, MappingActionFilter(action: saved) == self else { return nil }
        return saved
    }

    static func groupKey(for action: ButtonAction) -> String {
        switch action {
        case .returnKey, .shiftReturn, .commandReturn, .escape, .space, .tab: "mapping.group.input"
        case .commandRefresh, .nextTab, .previousTab, .commandMinimize, .commandClose, .commandQuit: "mapping.group.window"
        case .arrowUp, .arrowDown, .arrowLeft, .arrowRight, .scrollUp, .scrollUpAtPointer, .scrollDown, .scrollDownAtPointer: "mapping.group.navigation"
        case .playPause, .previousCommandLeft, .nextCommandRight, .volumeUp, .volumeDown, .volumeMute:
            "mapping.group.media"
        default: action.category == .basicKeys ? "mapping.group.editing" : "mapping.group.system"
        }
    }

    @MainActor
    static func matches(_ action: ButtonAction, query: String, using localization: LocalizationStore) -> Bool {
        func normalize(_ value: String) -> String {
            value.lowercased()
                .replacingOccurrences(of: "command", with: "⌘")
                .replacingOccurrences(of: "cmd", with: "⌘")
                .replacingOccurrences(of: "shift", with: "⇧")
                .replacingOccurrences(of: "ctrl", with: "⌃")
                .replacingOccurrences(of: "option", with: "⌥")
                .replacingOccurrences(of: "return", with: "↩")
                .filter { !$0.isWhitespace && $0 != "+" }
        }
        let term = normalize(query)
        if action == .selectVoiceMode && localization.voiceModeNames.contains(where: { normalize($0).contains(term) }) {
            return true
        }
        return term.isEmpty || [action.displayName(using: localization), action.shortcutDisplayLabel ?? "",
                                action.rawValue].contains { normalize($0).contains(term) }
    }
}

extension ShortcutEditingTarget {
    func resolved(for model: RemoteModel) -> Self? {
        if isWheel { return ShortcutWheel.buttons(for: model).contains(button) && trigger == .singleClick ? self : nil }
        let descriptor = RemoteCatalog.descriptor(for: model)
        guard model != .unknown, descriptor.customizableButtons.contains(button) else { return nil }
        return descriptor.supportedTriggers(for: button).contains(trigger)
            ? self : Self(button: button, trigger: .singleClick)
    }

    var allowsPassthrough: Bool { trigger == .singleClick && button.supportsDirectPassthrough }
}

extension ButtonAction {
    var hasMappingParameters: Bool {
        usesShortcutConfiguration || self == .openURL || self == .openCustomApplication || self == .textSnippet || self == .selectVoiceMode
    }
}

/// A draft belongs to one exact destination, even if a device changes while a picker is open.
struct MappingDraft: Identifiable {
    let id = UUID()
    let profileID: UUID
    let bundleID: String?
    let target: ShortcutEditingTarget
    private(set) var original: ConfiguredButtonAction
    var value: ConfiguredButtonAction
    var delayText: String
    var pendingApplication: CustomApplicationProfile?

    init(profileID: UUID, bundleID: String?, target: ShortcutEditingTarget,
         original: ConfiguredButtonAction, action: ButtonAction) {
        self.profileID = profileID
        self.bundleID = target.isWheel ? nil : bundleID
        self.target = target
        self.original = original.normalizedForAction()
        value = action == original.action ? original.normalizedForAction() : .init(action: action, shortcut: nil)
        delayText = String(value.effectiveSecondaryShortcutDelayMs)
    }

    mutating func clearShortcut() {
        value.shortcut = nil
        value.shortcutDeliveryMode = nil
    }

    mutating func didRemoveApplication(_ id: UUID) {
        // Mirror only the deleted reference. Other changes must still fail the conflict check.
        if original.applicationProfileID == id { original.applicationProfileID = nil }
        if value.applicationProfileID == id { value.applicationProfileID = original.applicationProfileID }
        if pendingApplication?.id == id { pendingApplication = nil }
    }

    var parsedDelay: Int? {
        guard let n = Int(delayText.trimmingCharacters(in: .whitespacesAndNewlines)),
              (ShortcutSequenceDelayPolicy.minimumDelayMs...ShortcutSequenceDelayPolicy.maximumDelayMs).contains(n)
        else { return nil }
        return n
    }

    var isPending: Bool { hasChanges || value.action != original.action }

    var hasChanges: Bool {
        let baseline = original.action == value.action ? original : .init(action: value.action, shortcut: nil)
        return value != baseline || pendingApplication != nil ||
            (value.action == .customShortcutSequence && parsedDelay != baseline.effectiveSecondaryShortcutDelayMs)
    }

    func validatedValue(applications: [CustomApplicationProfile], voiceModeCount: Int = 0) -> ConfiguredButtonAction? {
        var result = value.normalizedForAction()
        switch result.action {
        case .selectVoiceMode:
            guard let index = result.voiceModeIndex, (0..<voiceModeCount).contains(index) else { return nil }
        case .customShortcut:
            guard result.shortcut != nil else { return nil }
        case .customShortcutSequence:
            guard result.shortcut != nil, result.secondaryShortcut != nil, let delay = parsedDelay else { return nil }
            result.secondaryShortcutDelayMs = ShortcutSequenceDelayPolicy.storedValue(delay, action: result.action)
        case .openURL:
            guard CustomActionURLPolicy.validatedURL(from: result.urlString) != nil else { return nil }
        case .textSnippet:
            guard DirectPhrasePolicy.validatedText(from: result.phraseText) != nil else { return nil }
        case .openCustomApplication:
            guard let id = result.applicationProfileID,
                  pendingApplication?.id == id || applications.contains(where: { $0.id == id }) else { return nil }
        default: return nil
        }
        return result
    }

    @MainActor
    func apply(to settings: AppSettings, bundleID currentBundle: String?, target currentTarget: ShortcutEditingTarget?) -> Bool {
        let effectiveBundleID = target.isWheel ? nil : bundleID
        let effectiveCurrentBundle = target.isWheel ? nil : currentBundle
        guard target == currentTarget, effectiveBundleID == effectiveCurrentBundle, profileID == settings.selectedRemoteProfileID,
              let profile = settings.selectedRemoteProfile,
              target.resolved(for: profile.model) == target,
              let result = validatedValue(applications: settings.customApplicationProfiles,
                                          voiceModeCount: settings.voiceInputModes.entries.count) else { return false }
        if let bundleID = effectiveBundleID, settings.applicationButtonProfiles[bundleID] == nil { return false }
        let scope: ApplicationOverrideScope = effectiveBundleID.map { .fixed($0) } ?? .disabled
        let current = target.isWheel
            ? settings.wheelAction(for: target.button)
            : settings.configuredAction(for: target.button, trigger: target.trigger,
                                        profileID: profileID, applicationScope: scope)
        guard current.normalizedForAction() == original else { return false }
        if target.trigger != .singleClick,
           settings.configuredAction(for: target.button, trigger: .singleClick,
                                     profileID: profileID, applicationScope: scope).action == .directPassthrough {
            return false
        }
        if let app = pendingApplication, app.id == result.applicationProfileID {
            if settings.customApplicationProfile(id: app.id) == nil { settings.addCustomApplicationProfile(app) }
            else { settings.updateCustomApplicationProfile(app) }
        }
        if target.isWheel {
            settings.setWheelAction(result, for: target.button)
        } else if let bundleID {
            settings.setApplicationScopedAction(result, bundleID: bundleID, button: target.button, trigger: target.trigger)
        } else {
            settings.setBaseBinding(result, for: target.button, trigger: target.trigger, profileID: profileID)
        }
        return true
    }
}

/// Shared with the window delegate so Command-W uses the same discard check as navigation.
@MainActor @Observable
final class MappingEditorSession {
    var draft: MappingDraft?

    func confirmDiscard(using localization: LocalizationStore) -> Bool {
        guard draft?.hasChanges == true else { return true }
        let alert = NSAlert()
        alert.messageText = localization.text("mapping.discard.title")
        alert.informativeText = localization.text("mapping.discard.detail")
        alert.addButton(withTitle: localization.text("mapping.continue"))
        alert.addButton(withTitle: localization.text("mapping.discard"))
        return alert.runModal() == .alertSecondButtonReturn
    }
}
