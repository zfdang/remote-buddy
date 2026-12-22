import AppKit
import SwiftUI

enum ShortcutKeyboardPurpose {
    case voice, mapping
}

/// Whether a drafted temporary-switch shortcut would resolve to the same
/// voice mode as the current base shortcut (a no-op switch).
func shortcutMatchesBaseVoiceMode(_ shortcut: CustomKeyboardShortcut?, _ base: VoiceKeyMode?) -> Bool {
    guard let base, let shortcut, let mode = VoiceKeyMode(configuredShortcut: shortcut) else { return false }
    return mode == base
}

/// A draft key selection that retains the side of each modifier.
struct ShortcutKeyboardSelection {
    private(set) var modifiers: [StandaloneKeyboardModifier] = []
    private(set) var key: StandardKeyboardKey?

    init(shortcut: CustomKeyboardShortcut?) {
        guard let shortcut else { return }
        if let modifier = shortcut.standaloneModifier {
            modifiers = [modifier]
        } else {
            modifiers = ShortcutEventSequence.selectedModifiers(for: shortcut.cgEventFlags).compactMap { selected in
                StandaloneKeyboardModifier.allCases.first { $0.keyCode == selected.key }
            }
            key = StandardKeyboardKey.allKeys.first { $0.keyCode == shortcut.keyCode }
                ?? StandardKeyboardKey("captured", keyCode: shortcut.keyCode, label: shortcut.keyLabel)
        }
    }

    mutating func toggle(_ modifier: StandaloneKeyboardModifier, purpose: ShortcutKeyboardPurpose = .voice) {
        if modifiers.contains(modifier) {
            modifiers.removeAll { $0 == modifier }
        } else if modifier == .function && purpose == .voice {
            modifiers = [.function]
            key = nil
        } else {
            let family = modifier.modifierFlags.intersection(CustomKeyboardShortcut.supportedModifiers)
            modifiers.removeAll {
                (purpose == .voice && $0 == .function) || $0.modifierFlags.intersection(CustomKeyboardShortcut.supportedModifiers) == family
            }
            modifiers.append(modifier)
        }
    }

    mutating func select(_ key: StandardKeyboardKey, purpose: ShortcutKeyboardPurpose = .voice) {
        if purpose == .voice { modifiers.removeAll { $0 == .function } }
        self.key = key
    }

    var shortcut: CustomKeyboardShortcut? {
        if let key {
            return key.shortcut(modifierFlags: modifiers.reduce([]) { flags, modifier in
                flags.union(NSEvent.ModifierFlags(rawValue: UInt(ShortcutEventSequence.modifierFlags(for: modifier.keyCode).rawValue)))
            })
        }
        return modifiers.count == 1 ? modifiers[0].shortcut : nil
    }

    func canUse(for purpose: ShortcutKeyboardPurpose) -> Bool {
        guard let shortcut else { return false }
        if purpose == .mapping { return true }
        return VoiceKeyMode(configuredShortcut: shortcut) != nil
    }

    private static let functionAndNavigationKeyCodes: Set<UInt16> = [
        64, 79, 80, 90, 96, 97, 98, 99, 100, 101, 103, 105, 106, 107, 109, 111, 113, 118, 120, 122,
        114, 115, 116, 117, 119, 121, 123, 124, 125, 126,
    ]

    func validationHintKey(for purpose: ShortcutKeyboardPurpose) -> String? {
        guard key != nil || !modifiers.isEmpty, !canUse(for: purpose) else { return nil }
        return purpose == .voice ? "connection.voice_key.custom_unsupported" : "shortcut.keyboard.main_key_required"
    }

    func advisoryHintKey(for purpose: ShortcutKeyboardPurpose) -> String? {
        guard purpose == .mapping,
              canUse(for: purpose),
              let shortcut,
              shortcut.standaloneModifier == nil,
              shortcut.modifierFlags.contains(.function),
              !Self.functionAndNavigationKeyCodes.contains(shortcut.keyCode)
        else { return nil }
        return "shortcut.keyboard.fn_chord_warning"
    }

    @MainActor func displayName(using localization: LocalizationStore) -> String {
        if key != nil, let shortcut {
            return shortcut.detailedDisplayName(using: localization, showsModifierSymbols: true)
        }
        let order: [StandaloneKeyboardModifier] = [.leftControl, .rightControl, .leftOption, .rightOption,
            .leftShift, .rightShift, .leftCommand, .rightCommand, .function]
        return order.filter { modifiers.contains($0) }.map { modifier in
            let name = modifier.displayName(using: localization, abbreviated: true)
            return "\(name) (\(modifier == .function ? "🌐" : modifier.symbol))"
        }.joined(separator: " + ")
    }
}

enum ShortcutKeyboardKey: Identifiable {
    case key(StandardKeyboardKey)
    case modifier(StandaloneKeyboardModifier, Double)
    case arrows

    var id: String {
        switch self {
        case let .key(key): return key.id
        case let .modifier(modifier, _): return "modifier-\(modifier.rawValue)"
        case .arrows: return "up-down"
        }
    }

    var widthUnits: Double {
        switch self {
        case let .key(key): return key.widthUnits
        case let .modifier(_, width): return width
        case .arrows: return 1
        }
    }

    /// ANSI MacBook positions, with distinct left and right modifier keys.
    static let macBookRows: [[ShortcutKeyboardKey]] = Array(StandardKeyboardKey.mainRows.prefix(4)).map {
        $0.map(ShortcutKeyboardKey.key)
    } + [
        [.modifier(.leftShift, 2.3)] + StandardKeyboardKey.mainRows[4].map(ShortcutKeyboardKey.key)
            + [.modifier(.rightShift, 2.25)],
        [.modifier(.function, 1), .modifier(.leftControl, 1), .modifier(.leftOption, 1),
         .modifier(.leftCommand, 1.3), .key(.init("space", keyCode: 49, label: "Space", widthUnits: 4.95)),
         .modifier(.rightCommand, 1.3), .modifier(.rightOption, 1),
         .key(.init("left", keyCode: 123, label: "←")), .arrows,
         .key(.init("right", keyCode: 124, label: "→"))],
    ]
}

struct KeyboardShortcutEditor: View {
    let purpose: ShortcutKeyboardPurpose
    /// When the drafted shortcut resolves to this mode, show a note explaining
    /// that the mapped button will switch back to the base voice key.
    let baseVoiceMode: VoiceKeyMode?
    let titleOverride: String?
    let subtitleOverride: String?
    /// Actions whose delivery mode is fixed to `.standard` hide the HID-compatible toggle.
    let allowsHIDCompatibleMode: Bool
    let onSelect: (CustomKeyboardShortcut, ShortcutDeliveryMode) -> Void
    let onCancel: () -> Void
    @EnvironmentObject private var localization: LocalizationStore
    @State private var selection: ShortcutKeyboardSelection
    @State private var useHIDCompatibleMode: Bool
    @State private var recording = false
    @State private var errorKey: String?
    @State private var replacedFnSelection = false

    init(shortcut: CustomKeyboardShortcut?, purpose: ShortcutKeyboardPurpose = .voice,
         baseVoiceMode: VoiceKeyMode? = nil,
         deliveryMode: ShortcutDeliveryMode = .standard,
         titleOverride: String? = nil,
         subtitleOverride: String? = nil,
         allowsHIDCompatibleMode: Bool = true,
         onSelect: @escaping (CustomKeyboardShortcut, ShortcutDeliveryMode) -> Void,
         onCancel: @escaping () -> Void) {
        let selection = ShortcutKeyboardSelection(shortcut: shortcut)
        _selection = State(initialValue: selection)
        _useHIDCompatibleMode = State(initialValue: purpose == .mapping && deliveryMode == .hidCompatible)
        self.purpose = purpose
        self.baseVoiceMode = baseVoiceMode
        self.titleOverride = titleOverride
        self.subtitleOverride = subtitleOverride
        self.allowsHIDCompatibleMode = allowsHIDCompatibleMode
        self.onSelect = onSelect
        self.onCancel = onCancel
    }

    init(shortcut: CustomKeyboardShortcut?, purpose: ShortcutKeyboardPurpose = .voice,
         baseVoiceMode: VoiceKeyMode? = nil,
         titleOverride: String? = nil,
         subtitleOverride: String? = nil,
         onSelect: @escaping (CustomKeyboardShortcut) -> Void,
         onCancel: @escaping () -> Void) {
        self.init(
            shortcut: shortcut,
            purpose: purpose,
            baseVoiceMode: baseVoiceMode,
            deliveryMode: .standard,
            titleOverride: titleOverride,
            subtitleOverride: subtitleOverride,
            onSelect: { shortcut, _ in onSelect(shortcut) },
            onCancel: onCancel
        )
    }

    private var matchesBaseVoiceMode: Bool {
        shortcutMatchesBaseVoiceMode(selection.shortcut, baseVoiceMode)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(titleOverride ?? localization.text(purpose == .voice ? "voice.keyboard.title" : "shortcut.keyboard.title")).font(.title3.bold())
            Text(subtitleOverride ?? localization.text(purpose == .voice ? "voice.keyboard.help" : "shortcut.keyboard.help"))
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 14) {
                let name = selection.displayName(using: localization)
                Text(name.isEmpty ? localization.text("voice.keyboard.choose_keys") : name)
                    .font(.headline).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button(localization.text(recording ? "voice.keyboard.stop_recording" : "shortcut.action.record")) {
                    errorKey = nil
                    recording.toggle()
                }.compatibilityButtonStyle(.standard)
            }
            .frame(minHeight: 36)
            if recording {
                Text(localization.text("shortcut.editor.recording_prompt"))
                    .font(.callout).foregroundStyle(Color.accentColor)
                    .fixedSize(horizontal: false, vertical: true)
                ShortcutCaptureView(onCapture: { shortcut in
                    recording = false
                    selection = ShortcutKeyboardSelection(shortcut: shortcut)
                    errorKey = nil
                    replacedFnSelection = false
                }, onFailure: { failure in
                    recording = false
                    errorKey = failure == .accessibilityPermissionRequired
                        ? "shortcut.editor.permission_required" : "shortcut.editor.capture_unavailable"
                }).frame(width: 1, height: 1)
            }
            ScrollView {
                VStack(spacing: 5) {
                    ForEach(Array(ShortcutKeyboardKey.macBookRows.enumerated()), id: \.offset) { _, row in
                        keyboardRow(row)
                    }
                }.padding(10)
                    .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
            }
            if let hint = errorKey ?? selection.validationHintKey(for: purpose)
                ?? selection.advisoryHintKey(for: purpose)
                ?? (replacedFnSelection ? "voice.keyboard.fn_replaced" : nil)
                ?? (matchesBaseVoiceMode ? "voice.keyboard.matches_base_voice" : nil) {
                Text(localization.text(hint)).font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(alignment: .center, spacing: 12) {
                if purpose == .mapping, allowsHIDCompatibleMode {
                    let supportsHIDMode = selection.shortcut?.supportsHIDCompatibleDelivery ?? false
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Toggle(isOn: $useHIDCompatibleMode) {
                                Text(localization.text("shortcut.keyboard.hid_mode"))
                                    .font(.callout)
                            }
                            .toggleStyle(.checkbox)
                            .disabled(!supportsHIDMode)
                            .accessibilityIdentifier("shortcut.keyboard.hid-mode-toggle")

                            Link(
                                localization.text("shortcut.keyboard.hid_mode.faq_link"),
                                destination: AppLinks.shortcutHIDModeFAQ(for: localization.locale)
                            )
                            .font(.caption)
                            .accessibilityIdentifier("shortcut.keyboard.hid-mode-faq-link")
                        }
                        Text(localization.text(
                            supportsHIDMode
                                ? "shortcut.keyboard.hid_mode.help"
                                : "shortcut.keyboard.hid_mode.unsupported_help"
                        ))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 12)
                Button(localization.text("common.action.cancel")) { recording = false; onCancel() }
                    .compatibilityButtonStyle(.standard)
                Button(localization.text(purpose == .voice ? "voice.keyboard.use_shortcut" : "shortcut.keyboard.use_shortcut")) {
                    guard selection.canUse(for: purpose), let shortcut = selection.shortcut else { return }
                    recording = false
                    let resolvedDeliveryMode: ShortcutDeliveryMode =
                        (purpose == .mapping && allowsHIDCompatibleMode && useHIDCompatibleMode
                         && shortcut.supportsHIDCompatibleDelivery)
                        ? .hidCompatible
                        : .standard
                    onSelect(shortcut, resolvedDeliveryMode)
                }.compatibilityButtonStyle(.prominent).disabled(!selection.canUse(for: purpose))
            }
        }
        .padding(20)
        .frame(minWidth: 680, idealWidth: 880, maxWidth: 940, minHeight: 460, idealHeight: 540)
        .onDisappear { recording = false }
    }

    private func keyboardRow(_ keys: [ShortcutKeyboardKey]) -> some View {
        GeometryReader { geometry in
            let units = keys.reduce(0) { $0 + $1.widthUnits }
            let unitWidth = max(0, geometry.size.width - CGFloat(keys.count - 1) * 5) / CGFloat(units)
            HStack(spacing: 5) {
                ForEach(keys) { key in
                    keyboardKey(key).frame(width: unitWidth * CGFloat(key.widthUnits), height: 42)
                }
            }
        }.frame(height: 42)
    }

    @ViewBuilder private func keyboardKey(_ item: ShortcutKeyboardKey) -> some View {
        switch item {
        case let .modifier(modifier, _):
            keyButton(selected: selection.modifiers.contains(modifier), title: modifier.displayName(using: localization)) {
                recording = false
                errorKey = nil
                replacedFnSelection = purpose == .voice && (
                    (modifier == .function && (selection.key != nil || selection.modifiers.contains { $0 != .function })) ||
                    (modifier != .function && selection.modifiers.contains(.function)))
                selection.toggle(modifier, purpose: purpose)
            } label: {
                VStack(spacing: 1) {
                    Text(modifier == .function ? "🌐" : modifier.symbol).font(.system(size: 14))
                    Text(modifierName(modifier)).font(.system(size: 10))
                }
            }
        case let .key(key):
            normalKey(key)
        case .arrows:
            VStack(spacing: 3) {
                normalKey(.init("up", keyCode: 126, label: "↑"))
                normalKey(.init("down", keyCode: 125, label: "↓"))
            }
        }
    }

    private func normalKey(_ key: StandardKeyboardKey) -> some View {
        keyButton(selected: selection.key?.keyCode == key.keyCode, title: key.keyLabel) {
            recording = false
            errorKey = nil
            replacedFnSelection = purpose == .voice && selection.modifiers.contains(.function)
            selection.select(key, purpose: purpose)
        } label: {
            Text(key.keyCode == 49 ? localization.text("voice.keyboard.space") : (key.keyCode == 53 ? "esc" : key.visualLabel))
                .font(.system(size: 12, weight: .medium))
        }
        .help(key.keyCode == 57 && purpose == .voice
            ? localization.text("voice.keyboard.caps_unsupported") : key.keyLabel)
        .disabled(key.keyCode == 57 && purpose == .voice) // Voice triggers exclude Caps Lock.
        .opacity(key.keyCode == 57 && purpose == .voice ? 0.45 : 1)
    }

    private func keyButton<Label: View>(selected: Bool, title: String, action: @escaping () -> Void,
                                       @ViewBuilder label: () -> Label) -> some View {
        Button(action: action) {
            label().frame(maxWidth: .infinity, maxHeight: .infinity)
                .foregroundStyle(selected ? Color.white : Color.primary)
                .background(selected ? Color.accentColor : Color(nsColor: .controlBackgroundColor),
                    in: RoundedRectangle(cornerRadius: 5))
                .overlay { RoundedRectangle(cornerRadius: 5).stroke(Color.primary.opacity(0.15)) }
                .contentShape(RoundedRectangle(cornerRadius: 5))
        }.buttonStyle(.plain).help(title).accessibilityLabel(title)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func modifierName(_ modifier: StandaloneKeyboardModifier) -> String {
        switch modifier {
        case .leftControl, .rightControl: return "control"
        case .leftOption, .rightOption: return "option"
        case .leftCommand, .rightCommand: return "command"
        case .leftShift, .rightShift: return "shift"
        case .function: return "fn"
        }
    }
}
