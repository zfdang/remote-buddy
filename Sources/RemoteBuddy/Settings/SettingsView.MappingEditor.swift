import AppKit
import Combine
import CoreBluetooth
import SwiftUI
import UniformTypeIdentifiers

struct OpenURLTestFeedback: Equatable {
    let button: RemoteButton
    let trigger: ButtonTrigger
    let urlString: String
    let succeeded: Bool
}

struct CommonPhrasesActionRow: View {
    struct LayoutGroups: Equatable {
        let showsOpenWithEdit: Bool
        let showsDirectSnippet: Bool
    }

    static func layoutGroups(for actions: [ButtonAction]) -> LayoutGroups {
        LayoutGroups(
            showsOpenWithEdit: actions.contains(.openCommonPhrases),
            showsDirectSnippet: actions.contains(.textSnippet)
        )
    }

    @EnvironmentObject private var localization: LocalizationStore
    let actions: [ButtonAction]
    let selectedAction: ButtonAction
    let onSelect: (ButtonAction) -> Void
    let onEditCommonPhrases: () -> Void

    var body: some View {
        let groups = Self.layoutGroups(for: actions)
        HStack(spacing: 12) {
            if groups.showsOpenWithEdit {
                HStack(spacing: 6) {
                    actionButton(
                        .openCommonPhrases,
                        accessibilityIdentifier: "button-mapping.action.open-common-phrases"
                    )
                    Button(action: onEditCommonPhrases) {
                        HStack(spacing: 5) {
                            Image(systemName: "pencil")
                                .font(.system(size: 12, weight: .medium))
                            Text(localization.text("common_phrases.adjust"))
                                .font(.system(size: 13, weight: .medium))
                                .lineLimit(1)
                        }
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 34)
                        .fixedSize()
                        .modifier(MappingActionTileSurface(isSelected: false))
                    }
                    .buttonStyle(.plain)
                    .help(localization.text("common_phrases.adjust"))
                    .accessibilityLabel(localization.text("common_phrases.adjust"))
                    .accessibilityIdentifier("common-phrases-adjust")
                }
                .frame(maxWidth: .infinity)
            }

            if groups.showsOpenWithEdit && groups.showsDirectSnippet {
                Divider()
                    .frame(height: 20)
            }

            if groups.showsDirectSnippet {
                actionButton(
                    .textSnippet,
                    accessibilityIdentifier: "button-mapping.action.text-snippet"
                )
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func actionButton(_ action: ButtonAction, accessibilityIdentifier: String) -> some View {
        let isSelected = selectedAction == action
        return Button {
            onSelect(action)
        } label: {
            MappingActionLabel(
                title: action.displayName(using: localization),
                shortcutLabel: action.shortcutDisplayLabel,
                isSelected: isSelected,
                systemImage: isSelected ? "checkmark.circle.fill" : "circle"
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(accessibilityIdentifier)
    }
}

private struct MappingActionLabel: View {
    let title: String
    var shortcutLabel: String? = nil
    let isSelected: Bool
    let systemImage: String

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: systemImage)
                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
            Text(title).lineLimit(2).truncationMode(.tail)
            Spacer(minLength: 4)
            if let shortcutLabel {
                Text(shortcutLabel)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(
                        isSelected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.06),
                        in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                    )
                    .fixedSize()
            }
        }
        .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
        .modifier(MappingActionTileSurface(isSelected: isSelected))
    }
}

private struct MappingActionTileSurface: ViewModifier {
    let isSelected: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        content
            .background(isSelected ? Color.accentColor.opacity(0.13) : Color.primary.opacity(0.045), in: shape)
            .overlay {
                shape.stroke(isSelected ? Color.accentColor.opacity(0.55) : Color.secondary.opacity(0.16))
            }
            .contentShape(shape)
    }
}

/// URL editor for `openURL`. Owns its shortcut-name draft locally so the draft
/// cannot leak between remotes, app scopes, buttons, or triggers.
private struct InlineURLEditor: View {
    @EnvironmentObject private var localization: LocalizationStore

    let button: RemoteButton
    let trigger: ButtonTrigger
    let configured: ConfiguredButtonAction
    @Binding var openURLTestFeedback: OpenURLTestFeedback?
    let setURLString: (String?) -> Void

    @State private var shortcutNameDraft: String

    init(
        button: RemoteButton,
        trigger: ButtonTrigger,
        configured: ConfiguredButtonAction,
        openURLTestFeedback: Binding<OpenURLTestFeedback?>,
        setURLString: @escaping (String?) -> Void
    ) {
        self.button = button
        self.trigger = trigger
        self.configured = configured
        self._openURLTestFeedback = openURLTestFeedback
        self.setURLString = setURLString
        _shortcutNameDraft = State(
            initialValue: CustomActionURLPolicy.shortcutName(from: configured.urlString) ?? ""
        )
    }

    var body: some View {
        let rawInput = configured.urlString ?? ""
        let trimmed = CustomActionURLPolicy.normalizedInput(rawInput)
        let validatedURL = CustomActionURLPolicy.validatedURL(from: rawInput)
        let generatedURL = CustomActionURLPolicy.shortcutsRunURL(name: shortcutNameDraft)

        VStack(alignment: .leading, spacing: 10) {
            Text(localization.text("open_url.input_title"))
                .font(.system(size: 14, weight: .semibold))

            TextField(
                localization.text("open_url.placeholder"),
                text: Binding(
                    get: { configured.urlString ?? "" },
                    set: { setURLString($0) }
                )
            )
            .textFieldStyle(.roundedBorder)
            .font(.system(size: 13))
            .accessibilityIdentifier("button-mapping.open-url-field")

            if trimmed != nil && validatedURL == nil {
                Label(localization.text("open_url.invalid_hint"), systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            } else if openURLTestFeedback?.button == button,
                      openURLTestFeedback?.trigger == trigger,
                      openURLTestFeedback?.urlString == rawInput,
                      openURLTestFeedback?.succeeded == false {
                Label(localization.text("open_url.test_failed"), systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(localization.text("open_url.help"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                TextField(localization.text("open_url.shortcuts_name_placeholder"), text: $shortcutNameDraft)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                    .accessibilityIdentifier("button-mapping.shortcuts-name-field")
                    .onSubmit { apply(generatedURL) }

                Button(localization.text("open_url.shortcuts_generate")) {
                    apply(generatedURL)
                }
                .compatibilityButtonStyle(.standard)
                .disabled(generatedURL == nil)
            }

            HStack(spacing: 8) {
                Spacer()

                Button(localization.text("common.action.clear")) {
                    openURLTestFeedback = nil
                    shortcutNameDraft = ""
                    setURLString(nil)
                }
                .compatibilityButtonStyle(.standard)
                .disabled(trimmed == nil)

                Button(localization.text("open_url.test")) {
                    let succeeded = KeyboardInjector.send(.openURL, urlString: configured.urlString)
                    openURLTestFeedback = OpenURLTestFeedback(
                        button: button,
                        trigger: trigger,
                        urlString: rawInput,
                        succeeded: succeeded
                    )
                }
                .compatibilityButtonStyle(.prominent)
                .disabled(validatedURL == nil)
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
        .onChange(of: configured.urlString) { _, newValue in
            let decoded = CustomActionURLPolicy.shortcutName(from: newValue) ?? ""
            if decoded != shortcutNameDraft { shortcutNameDraft = decoded }
        }
    }

    private func apply(_ url: URL?) {
        guard let url else { return }
        openURLTestFeedback = nil
        setURLString(url.absoluteString)
    }
}

/// Inline three-part editor for `customShortcutSequence`: Step 1, clickable inter-step delay,
/// and Step 2. All editing happens explicitly inside the panel without auto-opening a wizard.
private struct InlineShortcutSequenceEditor: View {
    @EnvironmentObject private var localization: LocalizationStore

    let configured: ConfiguredButtonAction
    let chooseFirst: () -> Void
    let clearFirst: () -> Void
    let chooseSecond: () -> Void
    let clearSecond: () -> Void
    let setDelayMs: (Int) -> Void

    @State private var isEditingDelay = false
    @State private var customDelayDraft: String

    init(
        configured: ConfiguredButtonAction,
        chooseFirst: @escaping () -> Void,
        clearFirst: @escaping () -> Void,
        chooseSecond: @escaping () -> Void,
        clearSecond: @escaping () -> Void,
        setDelayMs: @escaping (Int) -> Void
    ) {
        self.configured = configured
        self.chooseFirst = chooseFirst
        self.clearFirst = clearFirst
        self.chooseSecond = chooseSecond
        self.clearSecond = clearSecond
        self.setDelayMs = setDelayMs
        _customDelayDraft = State(initialValue: String(configured.effectiveSecondaryShortcutDelayMs))
    }

    private var effectiveDelayMs: Int {
        configured.effectiveSecondaryShortcutDelayMs
    }

    private var parsedValidCustomDelayMs: Int? {
        let trimmed = customDelayDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let value = Int(trimmed),
              (ShortcutSequenceDelayPolicy.minimumDelayMs...ShortcutSequenceDelayPolicy.maximumDelayMs).contains(value)
        else { return nil }
        return value
    }

    private var isCustomDelayInvalid: Bool {
        let trimmed = customDelayDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && parsedValidCustomDelayMs == nil
    }

    private var delaySummaryText: String {
        if effectiveDelayMs == 0 {
            return localization.text("shortcut_sequence.delay.none")
        }
        return String(
            format: localization.text("shortcut_sequence.delay.label"),
            locale: localization.locale,
            effectiveDelayMs
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(localization.text("shortcut_sequence.help"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            stepRow(
                title: localization.text("shortcut_sequence.first_step"),
                shortcut: configured.shortcut,
                stepIdentifier: "first",
                choose: chooseFirst,
                clear: clearFirst
            )

            delayConnector

            if isEditingDelay {
                inlineDelayPicker
            }

            stepRow(
                title: localization.text("shortcut_sequence.second_step"),
                shortcut: configured.secondaryShortcut,
                stepIdentifier: "second",
                choose: chooseSecond,
                clear: clearSecond
            )

            if configured.shortcut == nil || configured.secondaryShortcut == nil {
                Label(
                    localization.text("shortcut_sequence.incomplete_hint"),
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.system(size: 12))
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
        .onChange(of: configured.effectiveSecondaryShortcutDelayMs) { _, newValue in
            let formatted = String(newValue)
            if customDelayDraft != formatted {
                customDelayDraft = formatted
            }
        }
    }

    private func stepRow(
        title: String,
        shortcut: CustomKeyboardShortcut?,
        stepIdentifier: String,
        choose: @escaping () -> Void,
        clear: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
                .fixedSize()
            Button(action: choose) {
                Text(shortcut?.detailedDisplayName(using: localization, showsModifierSymbols: true)
                     ?? localization.text("shortcut.editor.not_recorded"))
                    .font(.headline)
                    .foregroundStyle(shortcut == nil ? Color.secondary : Color.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button(localization.text("shortcut.keyboard.choose"), action: choose)
                .compatibilityButtonStyle(.standard)
                .accessibilityIdentifier("button-mapping.shortcut-sequence.\(stepIdentifier).choose")
            Button(localization.text("common.action.clear"), action: clear)
                .compatibilityButtonStyle(.standard)
                .disabled(shortcut == nil)
                .accessibilityIdentifier("button-mapping.shortcut-sequence.\(stepIdentifier).clear")
        }
    }

    private var delayConnector: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.down")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            Button {
                customDelayDraft = String(effectiveDelayMs)
                withAnimation(.easeInOut(duration: 0.15)) {
                    isEditingDelay.toggle()
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "clock")
                        .font(.system(size: 11, weight: .medium))
                    Text(delaySummaryText)
                        .font(.system(size: 12, weight: .medium))
                    Image(systemName: isEditingDelay ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(isEditingDelay || effectiveDelayMs > 0 ? Color.accentColor : Color.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    (isEditingDelay || effectiveDelayMs > 0
                        ? Color.accentColor.opacity(0.12)
                        : Color.primary.opacity(0.05)),
                    in: Capsule()
                )
                .overlay {
                    Capsule()
                        .stroke(
                            isEditingDelay ? Color.accentColor.opacity(0.5) : Color.secondary.opacity(0.18),
                            lineWidth: 1
                        )
                }
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("button-mapping.shortcut-sequence.delay.toggle")
        }
        .frame(maxWidth: .infinity, alignment: .center)
    }

    private var inlineDelayPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 56), spacing: 6)],
                alignment: .leading,
                spacing: 6
            ) {
                ForEach(ShortcutSequenceDelayPolicy.presetDelaysMs, id: \.self) { preset in
                    let selected = effectiveDelayMs == preset
                    Button {
                        applyDelay(preset)
                    } label: {
                        Text("\(preset) ms")
                            .font(.system(size: 11, weight: selected ? .semibold : .medium, design: .rounded))
                            .foregroundStyle(selected ? Color.white : Color.primary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                            .background(
                                selected ? Color.accentColor : Color(nsColor: .controlBackgroundColor),
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .stroke(selected ? Color.clear : Color.secondary.opacity(0.22), lineWidth: 1)
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("button-mapping.shortcut-sequence.delay.preset.\(preset)")
                }
            }

            HStack(spacing: 8) {
                Text(localization.text("shortcut_sequence.delay.custom_label"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("0", text: $customDelayDraft)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, design: .monospaced))
                    .frame(width: 72)
                    .accessibilityIdentifier("button-mapping.shortcut-sequence.delay.custom-field")
                    .onSubmit {
                        if let parsed = parsedValidCustomDelayMs {
                            applyDelay(parsed)
                        }
                    }
                Text("ms")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Button(localization.text("shortcut_sequence.delay.apply")) {
                    if let parsed = parsedValidCustomDelayMs {
                        applyDelay(parsed)
                    }
                }
                .compatibilityButtonStyle(.standard)
                .disabled(parsedValidCustomDelayMs == nil)
                .accessibilityIdentifier("button-mapping.shortcut-sequence.delay.apply")
                Spacer(minLength: 0)
            }

            if isCustomDelayInvalid {
                Label(localization.text("shortcut_sequence.delay.range_hint"), systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(localization.text("shortcut_sequence.delay.range_hint"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
    }

    private func applyDelay(_ delayMs: Int) {
        let clamped = ShortcutSequenceDelayPolicy.clamped(delayMs)
        customDelayDraft = String(clamped)
        setDelayMs(clamped)
    }
}

private struct CustomApplicationProfileTile: View {
    @EnvironmentObject private var localization: LocalizationStore

    let profile: CustomApplicationProfile
    let installed: Bool
    let selected: Bool
    let onSelect: () -> Void
    let onDelete: () -> Void

    @State private var isHoveringDelete = false

    var body: some View {
        let removeHelp = String(
            format: localization.text("custom_application.remove_help"),
            locale: localization.locale,
            profile.displayName
        )

        ZStack(alignment: .topTrailing) {
            Button(action: onSelect) {
                HStack(spacing: 7) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "app")
                        .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                    Text(
                        profile.displayName +
                        (installed ? "" : localization.text("common.suffix.not_installed"))
                    )
                    .foregroundStyle(installed ? Color.primary : Color.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    Spacer(minLength: 0)
                }
                .font(.system(size: 13, weight: selected ? .semibold : .regular))
                .padding(.leading, 10)
                .padding(.trailing, 14)
                .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                .background(
                    selected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.04),
                    in: RoundedRectangle(cornerRadius: 8)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(selected ? Color.accentColor.opacity(0.5) : Color.secondary.opacity(0.16))
                }
                .contentShape(RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("custom-application.select.\(profile.bundleIdentifier)")

            Button(action: onDelete) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(
                        isHoveringDelete ? Color.white : Color.secondary,
                        isHoveringDelete ? Color.red : Color(nsColor: .controlBackgroundColor)
                    )
                    .frame(width: 24, height: 24)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .offset(x: 6, y: -6)
            .onHover { isHoveringDelete = $0 }
            .help(removeHelp)
            .accessibilityLabel(removeHelp)
            .accessibilityIdentifier("custom-application.remove.\(profile.bundleIdentifier)")
        }
    }
}

struct CustomApplicationEditorSection: View {
    @ObservedObject var settings: AppSettings
    @EnvironmentObject private var localization: LocalizationStore

    let configured: ConfiguredButtonAction
    let onSelectProfile: (UUID) -> Void
    let onAddApp: () -> Void

    @State private var pendingDeleteProfile: CustomApplicationProfile?
    @State private var pendingDeleteReferenceCount = 0
    @State private var installedByProfileID: [UUID: Bool] = [:]

    @MainActor
    static func deleteConfirmationMessage(
        displayName: String,
        referenceCount: Int,
        using localization: LocalizationStore
    ) -> String {
        if referenceCount == 1 {
            return String(
                format: localization.text("custom_application.delete_confirm.message_single"),
                locale: localization.locale,
                displayName
            )
        }
        return String(
            format: localization.text("custom_application.delete_confirm.message"),
            locale: localization.locale,
            displayName,
            referenceCount
        )
    }

    private func refreshInstalledStates() {
        installedByProfileID = Dictionary(
            uniqueKeysWithValues: settings.customApplicationProfiles.map { ($0.id, $0.isInstalled) }
        )
    }

    var body: some View {
        let selectedProfile = settings.customApplicationProfile(id: configured.applicationProfileID)

        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                Text(localization.text("custom_application.target"))
                    .font(.system(size: 14, weight: .semibold))

                if selectedProfile == nil {
                    Text(localization.text("custom_application.not_configured"))
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                }

                Spacer(minLength: 8)

                if let profile = selectedProfile {
                    Button(localization.text("custom_application.test")) {
                        _ = KeyboardInjector.send(
                            .openCustomApplication,
                            applicationProfile: profile
                        )
                    }
                    .compatibilityButtonStyle(.prominent)
                }
            }

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 150), spacing: 10)],
                alignment: .leading,
                spacing: 10
            ) {
                ForEach(settings.customApplicationProfiles) { profile in
                    CustomApplicationProfileTile(
                        profile: profile,
                        installed: installedByProfileID[profile.id] ?? profile.isInstalled,
                        selected: configured.applicationProfileID == profile.id,
                        onSelect: {
                            onSelectProfile(profile.id)
                        },
                        onDelete: {
                            let refCount = settings.customApplicationProfileReferenceCount(id: profile.id)
                            if refCount > 0 {
                                pendingDeleteReferenceCount = refCount
                                pendingDeleteProfile = profile
                            } else {
                                settings.removeCustomApplicationProfile(id: profile.id)
                            }
                        }
                    )
                }

                Button(action: onAddApp) {
                    Label(localization.text("custom_application.add"), systemImage: "plus")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .compatibilityButtonStyle(.standard)
            }
            .padding(.top, 8)
            .padding(.trailing, 8)
        }
        .padding(12)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
        .onAppear {
            refreshInstalledStates()
        }
        .onChange(of: settings.customApplicationProfiles) { _, _ in
            refreshInstalledStates()
        }
        .confirmationDialog(
            localization.text("custom_application.delete_confirm.title"),
            isPresented: Binding(
                get: { pendingDeleteProfile != nil },
                set: { if !$0 { pendingDeleteProfile = nil } }
            )
        ) {
            Button(localization.text("common.action.delete"), role: .destructive) {
                if let profile = pendingDeleteProfile {
                    settings.removeCustomApplicationProfile(id: profile.id)
                }
                pendingDeleteProfile = nil
            }
            Button(localization.text("common.action.cancel"), role: .cancel) {
                pendingDeleteProfile = nil
            }
        } message: {
            if let profile = pendingDeleteProfile {
                Text(Self.deleteConfirmationMessage(
                    displayName: profile.displayName,
                    referenceCount: pendingDeleteReferenceCount,
                    using: localization
                ))
            }
        }
    }
}

extension SettingsView {
    func mappingTriggerEditor(
        _ button: RemoteButton,
        trigger: ButtonTrigger
    ) -> some View {
        let configured = mappingConfiguration(for: button, trigger: trigger)
        let isDirectPassthroughActive = mappingConfiguration(for: button, trigger: .singleClick).action == .directPassthrough
        let installedBundleIdentifiers = installedPresetBundleIdentifiers
        let visibleFilters = MappingActionFilter.visibleCases(for: button, trigger: trigger)
        let activeFilter = visibleFilters.contains(mappingActionFilter) ? mappingActionFilter : (visibleFilters.first ?? .basicKeys)
        let actions = ButtonAction.pickerActions(
            installedBundleIdentifiers: installedBundleIdentifiers,
            current: configured.action,
            button: button,
            trigger: trigger
        ).filter { $0 != .disabled && $0 != .repeatSingleClick }
        return VStack(alignment: .leading, spacing: 16) {
            if trigger != .singleClick && isDirectPassthroughActive {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(.blue)
                        .font(.system(size: 16))
                    Text(button.directPassthroughActiveNote(using: localization))
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            } else {
                if trigger == .longPress {
                    holdRepeatSection(
                        button: button,
                        isSelected: configured.action == .repeatSingleClick
                    )
                }

                mappingActionFilterControl(filters: visibleFilters, activeFilter: activeFilter)

                let currentCategory = activeFilter.category
                let groupedActions = actions.filter { $0.category == currentCategory }
                if !groupedActions.isEmpty {
                    mappingActionGroup(
                        button: button,
                        category: currentCategory,
                        actions: groupedActions,
                        selectedAction: configured.action,
                        installedBundleIdentifiers: installedBundleIdentifiers,
                        onSelect: { action in
                            if action == .customShortcutSequence {
                                setMappingAction(action, for: button, trigger: trigger)
                                shortcutCaptureTarget = nil
                            } else if action.usesShortcutConfiguration {
                                shortcutCaptureAction = action
                                shortcutCaptureSecondaryStep = false
                                shortcutCaptureTarget = ShortcutEditingTarget(button: button, trigger: trigger)
                            } else {
                                setMappingAction(action, for: button, trigger: trigger)
                                shortcutCaptureTarget = nil
                            }
                        }
                    )

                    if currentCategory == .applications, configured.action == .openCustomApplication {
                        customApplicationEditor(
                            button: button,
                            trigger: trigger,
                            configured: configured
                        )
                    }

                    if currentCategory == .commonPhrases, configured.action == .textSnippet {
                        inlineTextSnippetEditor(
                            button: button,
                            trigger: trigger,
                            configured: configured
                        )
                    }

                    if currentCategory == .custom, configured.action == .customShortcutSequence {
                        inlineShortcutSequenceEditor(
                            button: button,
                            trigger: trigger,
                            configured: configured
                        )
                    } else if currentCategory == .custom, configured.action.usesShortcutConfiguration {
                        inlineShortcutEditor(
                            button: button,
                            trigger: trigger,
                            configured: configured
                        )
                    }

                    if currentCategory == .custom, configured.action == .openURL {
                        inlineURLEditor(
                            button: button,
                            trigger: trigger,
                            configured: configured
                        )
                    }
                }

                if trigger == .doubleClick && configured.action != .disabled {
                    Text(localization.text("button_mapping.double_click.effect"))
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                } else if trigger == .longPress && configured.action != .disabled && configured.action != .repeatSingleClick {
                    Text(localization.text("button_mapping.long_press.effect"))
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                } else if trigger == .singleClick {
                    Text(localization.text("button_mapping.single_click.help"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .sheet(isPresented: Binding(
            get: { shortcutCaptureTarget == ShortcutEditingTarget(button: button, trigger: trigger) },
            set: { if !$0 { shortcutCaptureTarget = nil } }
        )) {
            let action = shortcutCaptureAction
            let isSecondaryStep = action == .customShortcutSequence && shortcutCaptureSecondaryStep
            let editingCurrentAction = configured.action == action
            let titleOverride: String? = if action == .customShortcutSequence {
                localization.text(
                    isSecondaryStep
                        ? "shortcut_sequence.editor.second_title"
                        : "shortcut_sequence.editor.first_title"
                )
            } else {
                nil
            }
            KeyboardShortcutEditor(
                shortcut: editingCurrentAction ? (isSecondaryStep ? configured.secondaryShortcut : configured.shortcut) : nil,
                purpose: action == .toggleTemporaryVoiceShortcut ? .voice : .mapping,
                baseVoiceMode: action == .toggleTemporaryVoiceShortcut ? settings.voiceKeyMode : nil,
                deliveryMode: editingCurrentAction ? configured.effectiveShortcutDeliveryMode : .standard,
                titleOverride: titleOverride,
                allowsHIDCompatibleMode: action != .customShortcutSequence,
                onSelect: { shortcut, deliveryMode in
                    setMappingShortcut(shortcut, action: action, deliveryMode: deliveryMode,
                                       secondaryStep: isSecondaryStep, for: button, trigger: trigger)
                    shortcutCaptureTarget = nil
                }, onCancel: { shortcutCaptureTarget = nil }
            )
        }
    }

    private func mappingActionFilterControl(filters: [MappingActionFilter], activeFilter: MappingActionFilter) -> some View {
        HStack(spacing: 8) {
            ForEach(filters) { filter in
                let isSelected = activeFilter == filter
                Button {
                    guard mappingActionFilter != filter else { return }
                    mappingActionFilter = filter
                } label: {
                    Text(localization.text(filter.localizationKey))
                        .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                        .padding(.horizontal, 6)
                        .foregroundStyle(
                            isSelected
                                ? Color(nsColor: .alternateSelectedControlTextColor)
                                : Color.secondary
                        )
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(
                            isSelected ? Color.accentColor : Color.clear,
                            in: Capsule()
                        )
                        .overlay {
                            Capsule()
                                .stroke(
                                    isSelected ? Color.clear : Color.secondary.opacity(0.22),
                                    lineWidth: 1
                                )
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(8)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: AppTheme.nestedCornerRadius, style: .continuous))
    }

    @ViewBuilder
    private func mappingActionGroup(
        button: RemoteButton,
        category: ButtonActionCategory,
        actions: [ButtonAction],
        selectedAction: ButtonAction,
        installedBundleIdentifiers: Set<String>,
        onSelect: @escaping (ButtonAction) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(localization.text(category.localizationKey))
                .font(.system(size: 14, weight: .semibold))

            if category == .commonPhrases {
                CommonPhrasesActionRow(
                    actions: actions,
                    selectedAction: selectedAction,
                    onSelect: onSelect,
                    onEditCommonPhrases: { selectSection(.commonPhrases) }
                )
            } else {
                mappingActionGrid(
                    button: button,
                    category: category,
                    actions: actions,
                    selectedAction: selectedAction,
                    installedBundleIdentifiers: installedBundleIdentifiers,
                    onSelect: onSelect
                )
            }

            if category == .directPassthrough {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(Color.accentColor)
                        .font(.system(size: 16))
                    Text(button.directPassthroughHelpText(using: localization))
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    private func mappingActionGrid(
        button: RemoteButton,
        category: ButtonActionCategory,
        actions: [ButtonAction],
        selectedAction: ButtonAction,
        installedBundleIdentifiers: Set<String>,
        onSelect: @escaping (ButtonAction) -> Void
    ) -> some View {
        let columns = category == .directPassthrough
            ? [GridItem(.flexible(), spacing: 8)]
            : [GridItem(.adaptive(minimum: 164), spacing: 8)]
        return VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(
                columns: columns,
                alignment: .leading,
                spacing: 8
            ) {
                ForEach(actions) { action in
                    let unavailableApplication = action.presetApplication.map {
                        !$0.isInstalled(in: installedBundleIdentifiers)
                    } ?? false
                    let shortcutLabel = action == .directPassthrough
                        ? (button.directPassthroughBadgeLabel(using: localization) ?? action.shortcutDisplayLabel)
                        : action.shortcutDisplayLabel
                    Button {
                        onSelect(action)
                    } label: {
                        MappingActionLabel(
                            title: action.displayName(using: localization) +
                                (unavailableApplication
                                    ? localization.text("common.suffix.not_installed")
                                    : ""),
                            shortcutLabel: shortcutLabel,
                            isSelected: selectedAction == action,
                            systemImage: selectedAction == action ? "checkmark.circle.fill" : "circle"
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selectedAction == action ? .isSelected : [])
                    .disabled(unavailableApplication)
                }
            }
        }
    }

    @ViewBuilder
    private func inlineShortcutEditor(
        button: RemoteButton,
        trigger: ButtonTrigger,
        configured: ConfiguredButtonAction
    ) -> some View {
        let target = ShortcutEditingTarget(button: button, trigger: trigger)
        let showsHIDBadge = configured.action == .customShortcut
            && configured.effectiveShortcutDeliveryMode == .hidCompatible
            && (configured.shortcut?.supportsHIDCompatibleDelivery ?? false)
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Text(configured.shortcut?.detailedDisplayName(using: localization, showsModifierSymbols: true)
                     ?? localization.text("shortcut.editor.not_recorded"))
                    .font(.headline)
                if showsHIDBadge {
                    Text(localization.text("shortcut.keyboard.hid_mode.badge"))
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(localization.text("shortcut.keyboard.choose")) {
                shortcutCaptureAction = configured.action
                shortcutCaptureTarget = target
            }
            .compatibilityButtonStyle(.standard)
            Button(localization.text("common.action.clear")) {
                setMappingShortcut(nil, for: button, trigger: trigger)
            }
            .compatibilityButtonStyle(.standard)
            .disabled(configured.shortcut == nil)
        }
        .padding(12)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))

    }

    /// Two independently recorded shortcuts with an optional inline inter-step delay.
    @ViewBuilder
    private func inlineShortcutSequenceEditor(
        button: RemoteButton,
        trigger: ButtonTrigger,
        configured: ConfiguredButtonAction
    ) -> some View {
        InlineShortcutSequenceEditor(
            configured: configured,
            chooseFirst: {
                shortcutCaptureAction = .customShortcutSequence
                shortcutCaptureSecondaryStep = false
                shortcutCaptureTarget = ShortcutEditingTarget(button: button, trigger: trigger)
            },
            clearFirst: {
                setMappingShortcut(nil, action: .customShortcutSequence, secondaryStep: false,
                                   for: button, trigger: trigger)
            },
            chooseSecond: {
                shortcutCaptureAction = .customShortcutSequence
                shortcutCaptureSecondaryStep = true
                shortcutCaptureTarget = ShortcutEditingTarget(button: button, trigger: trigger)
            },
            clearSecond: {
                setMappingShortcut(nil, action: .customShortcutSequence, secondaryStep: true,
                                   for: button, trigger: trigger)
            },
            setDelayMs: {
                setMappingSecondaryShortcutDelayMs($0, for: button, trigger: trigger)
            }
        )
        .id(
            "\(settings.selectedRemoteProfileID?.uuidString ?? "none")|" +
            "\(editingApplicationBundleID ?? "none")|" +
            "\(button.rawValue)|\(trigger.rawValue)"
        )
    }

    @ViewBuilder
    private func inlineTextSnippetEditor(
        button: RemoteButton,
        trigger: ButtonTrigger,
        configured: ConfiguredButtonAction
    ) -> some View {
        let rawInput = configured.phraseText ?? ""
        let isOverLimit = rawInput.count > DirectPhrasePolicy.maximumLength
        let isValid = DirectPhrasePolicy.validatedText(from: rawInput) != nil
        let countKey = rawInput.count == 1 ? "common_phrases.character_count_single" : "common_phrases.character_count"
        let countText = String(format: localization.text(countKey), locale: localization.locale,
                               rawInput.count, DirectPhrasePolicy.maximumLength)
        let boundaryState = CommonPhrase.boundaryWhitespaceState(for: rawInput)
        let libraryEntries = model.commonPhraseStore.archive.entries

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(localization.text("text_snippet.input_title"))
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                if !libraryEntries.isEmpty {
                    Menu(localization.text("text_snippet.fill_from_library")) {
                        ForEach(libraryEntries) { phrase in
                            Button(phrase.label) {
                                setMappingPhraseText(phrase.insertionText, for: button, trigger: trigger)
                            }
                        }
                    }
                    .fixedSize()
                }
            }

            TextEditor(
                text: Binding(
                    get: { configured.phraseText ?? "" },
                    set: { setMappingPhraseText($0, for: button, trigger: trigger) }
                )
            )
            .scrollContentBackground(.hidden)
            .font(.system(size: 13))
            .frame(height: 84)
            .padding(8)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.12)))
            .accessibilityLabel(localization.text("text_snippet.input_title"))
            .accessibilityIdentifier("button-mapping.text-snippet-field")

            HStack(alignment: .center, spacing: 8) {
                Text(countText)
                    .font(.system(size: 12))
                    .foregroundStyle(isOverLimit ? Color.red : Color.secondary)

                switch boundaryState {
                case .trailingOnly:
                    Label(localization.text("common_phrases.trailing_invisible_hint"), systemImage: "info.circle")
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                case .leadingOnly:
                    Label(localization.text("common_phrases.leading_invisible_hint"), systemImage: "info.circle")
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                case .both:
                    Label(localization.text("common_phrases.both_invisible_hint"), systemImage: "info.circle")
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                case .none:
                    EmptyView()
                }

                Spacer(minLength: 8)

                Button(localization.text("common.action.clear")) {
                    setMappingPhraseText(nil, for: button, trigger: trigger)
                }
                .compatibilityButtonStyle(.standard)
                .disabled(rawInput.isEmpty)
            }

            if isOverLimit {
                Label(localization.text("text_snippet.too_long_hint"), systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            } else if !isValid {
                Label(localization.text("text_snippet.empty_hint"), systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(localization.text("text_snippet.help"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder
    private func inlineURLEditor(
        button: RemoteButton,
        trigger: ButtonTrigger,
        configured: ConfiguredButtonAction
    ) -> some View {
        InlineURLEditor(
            button: button,
            trigger: trigger,
            configured: configured,
            openURLTestFeedback: $openURLTestFeedback,
            setURLString: { setMappingURLString($0, for: button, trigger: trigger) }
        )
        .id(
            "\(settings.selectedRemoteProfileID?.uuidString ?? "none")|" +
            "\(editingApplicationBundleID ?? "none")|" +
            "\(button.rawValue)|\(trigger.rawValue)"
        )
    }

    @ViewBuilder
    private func customApplicationEditor(
        button: RemoteButton,
        trigger: ButtonTrigger,
        configured: ConfiguredButtonAction
    ) -> some View {
        CustomApplicationEditorSection(
            settings: settings,
            configured: configured,
            onSelectProfile: { profileID in
                setMappingApplicationProfileID(profileID, for: button, trigger: trigger)
            },
            onAddApp: {
                chooseCustomApplication(for: button, trigger: trigger)
            }
        )
    }

    private func holdRepeatSection(
        button: RemoteButton,
        isSelected: Bool
    ) -> some View {
        Button {
            setMappingAction(.repeatSingleClick, for: button, trigger: .longPress)
            shortcutCaptureTarget = nil
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                    Text(localization.text("action.repeat_single_click"))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.primary)
                    Spacer(minLength: 0)
                }
                Text(localization.text("button_mapping.hold_repeat.help"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                isSelected ? Color.accentColor.opacity(0.10) : Color.primary.opacity(0.035),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(
                        isSelected ? Color.accentColor.opacity(0.65) : Color.primary.opacity(0.18),
                        lineWidth: isSelected ? 1.5 : 1
                    )
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("button-mapping.hold-repeat")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
