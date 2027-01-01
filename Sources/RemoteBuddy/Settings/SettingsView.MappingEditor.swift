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

/// Three-part editor for `customShortcutSequence`: Step 1, editable inter-step delay,
/// and Step 2. All editing happens explicitly inside the panel without auto-opening a wizard.
private struct InlineShortcutSequenceEditor: View {
    @EnvironmentObject private var localization: LocalizationStore

    let configured: ConfiguredButtonAction
    let chooseFirst: () -> Void
    let clearFirst: () -> Void
    let chooseSecond: () -> Void
    let clearSecond: () -> Void
    @Binding var customDelayDraft: String
    let parsedDelay: Int?

    private var delaySummaryText: String {
        guard let effectiveDelayMs = parsedDelay else { return localization.text("mapping.invalidDelay") }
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

            inlineDelayPicker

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
            Button(localization.text(stepIdentifier == "first" ? "mapping.removeFirst" : "mapping.removeSecond"), action: clear)
                .compatibilityButtonStyle(.standard)
                .disabled(shortcut == nil)
                .accessibilityIdentifier("button-mapping.shortcut-sequence.\(stepIdentifier).clear")
        }
    }

    private var delayConnector: some View {
        Label(delaySummaryText, systemImage: "clock")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Color.accentColor)
    }

    private var inlineDelayPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 56), spacing: 6)],
                alignment: .leading,
                spacing: 6
            ) {
                ForEach(ShortcutSequenceDelayPolicy.presetDelaysMs, id: \.self) { preset in
                    let selected = parsedDelay == preset
                    Button {
                        customDelayDraft = String(preset)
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
                Text("ms").foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }

            if parsedDelay == nil {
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

}

private struct CustomApplicationProfileTile: View {
    @EnvironmentObject private var localization: LocalizationStore

    let profile: CustomApplicationProfile
    let installed: Bool
    let selected: Bool
    let onSelect: () -> Void
    let onDelete: () -> Void
    var canDelete = true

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
            .disabled(!canDelete)
            .opacity(canDelete ? 1 : 0)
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
    var pendingApplication: CustomApplicationProfile?
    let onSelectProfile: (UUID) -> Void
    let onAddApp: () -> Void
    let onDeleteApp: (UUID) -> Void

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

    private func deleteApplication(_ id: UUID) {
        if settings.removeCustomApplicationProfile(id: id) { onDeleteApp(id) }
    }

    private func refreshInstalledStates() {
        installedByProfileID = Dictionary(
            uniqueKeysWithValues: settings.customApplicationProfiles.map { ($0.id, $0.isInstalled) }
        )
    }

    var body: some View {
        let profiles = settings.customApplicationProfiles.filter { $0.id != pendingApplication?.id }
            + (pendingApplication.map { [$0] } ?? [])
        let selectedProfile = profiles.first { $0.id == configured.applicationProfileID }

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
                ForEach(profiles) { profile in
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
                                deleteApplication(profile.id)
                            }
                        },
                        canDelete: pendingApplication?.id != profile.id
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
                    deleteApplication(profile.id)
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
    func mappingActionGrid(
        filter: MappingActionFilter,
        actions: [ButtonAction],
        selectedAction: ButtonAction,
        installedBundleIdentifiers: Set<String>,
        onSelect: @escaping (ButtonAction) -> Void
    ) -> some View {
        let compact = filter == .basicKeys || filter == .systemAndMedia
        let isChinese = localization.locale.language.languageCode?.identifier == "zh"
        let minimum: CGFloat = compact ? (isChinese ? 142 : 178) : 238
        let columns = [GridItem(.adaptive(minimum: minimum), spacing: 8)]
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
                    Button {
                        onSelect(action)
                    } label: {
                        MappingActionLabel(
                            title: action.displayName(using: localization) +
                                (unavailableApplication
                                    ? localization.text("common.suffix.not_installed")
                                    : ""),
                            shortcutLabel: action.shortcutDisplayLabel,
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
                shortcutCaptureSecondaryStep = false
                shortcutCaptureTarget = target
            }
            .compatibilityButtonStyle(.standard)
            Button(localization.text("common.action.clear")) {
                model.mappingEditor.draft?.clearShortcut()
            }
            .compatibilityButtonStyle(.standard)
            .disabled(configured.shortcut == nil)
        }
        .padding(12)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))

    }

    @ViewBuilder
    private func inlineTextSnippetEditor(_ draft: Binding<MappingDraft>) -> some View {
        let configured = draft.wrappedValue.value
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
                                draft.wrappedValue.value.phraseText = phrase.insertionText
                            }
                        }
                    }
                    .fixedSize()
                }
            }

            TextEditor(
                text: Binding(
                    get: { configured.phraseText ?? "" },
                    set: { draft.wrappedValue.value.phraseText = $0 }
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
                    draft.wrappedValue.value.phraseText = nil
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

    func mappingParameterEditor(_ initial: MappingDraft) -> some View {
        let editor = model.mappingEditor
        let binding = Binding<MappingDraft>(
            get: { editor.draft?.id == initial.id ? (editor.draft ?? initial) : initial },
            set: { if editor.draft?.id == initial.id { editor.draft = $0 } }
        )
        return parameterFields(binding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("mapping.inlineParameters")
            .sheet(isPresented: Binding(
                get: { shortcutCaptureTarget == initial.target },
                set: { if !$0 { shortcutCaptureTarget = nil } }
            )) {
                mappingShortcutRecorder(binding)
            }
    }

    func mappingDraftFooter(_ draft: MappingDraft, searching: Bool) -> some View {
        let editor = model.mappingEditor
        let target = draft.target
        let validated = draft.validatedValue(applications: settings.customApplicationProfiles,
                                             voiceModeCount: settings.voiceInputModes.entries.count)
        let summary = draft.pendingApplication?.displayName ?? mappingActionSummary(
            for: target.button, trigger: target.trigger, configuredAction: validated ?? draft.value, detailed: true
        )
        let title = target.button.displayName(using: localization) + " · " +
            target.trigger.displayName(using: localization) + " → " + summary
        return HStack(spacing: 10) {
            if mappingSaveConflict {
                Text(localization.text("mapping.conflict")).foregroundStyle(.orange)
            } else {
                Text(localization.text("mapping.pending") + " · " + title)
                    .lineLimit(2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if searching {
                Button(localization.text("mapping.continue")) {
                    mappingSearch = ""
                    mappingSearchFocused = false
                }
                .buttonStyle(.link)
                .fixedSize()
            }
            Button(localization.text("common.action.cancel")) {
                cancelMappingDraft(draft)
            }
            .compatibilityButtonStyle(.standard)
            Button(localization.text("mapping.apply")) {
                guard let current = editor.draft, current.id == draft.id,
                      current.apply(to: settings, bundleID: editingApplicationBundleID, target: mappingEditingTarget)
                else {
                    mappingSaveConflict = true
                    return
                }
                resetMappingEditor()
                openMappingEditor(target)
            }
            .compatibilityButtonStyle(.prominent)
            .disabled(validated == nil || !draft.isPending)
            .accessibilityIdentifier("mapping.apply")
        }
    }

    private func mappingShortcutRecorder(_ binding: Binding<MappingDraft>) -> some View {
        let draft = binding.wrappedValue
        let action = draft.value.action
        let sequence = action == .customShortcutSequence
        let second = sequence && shortcutCaptureSecondaryStep
        return KeyboardShortcutEditor(
            shortcut: second ? draft.value.secondaryShortcut : draft.value.shortcut,
            purpose: .mapping,
            deliveryMode: draft.value.effectiveShortcutDeliveryMode,
            titleOverride: sequence ? localization.text(
                second ? "shortcut_sequence.editor.second_title" : "shortcut_sequence.editor.first_title"
            ) : nil,
            allowsHIDCompatibleMode: !sequence,
            onSelect: { shortcut, mode in
                if second {
                    binding.wrappedValue.value.secondaryShortcut = shortcut
                } else {
                    binding.wrappedValue.value.shortcut = shortcut
                    binding.wrappedValue.value.shortcutDeliveryMode = !sequence && mode == .hidCompatible ? mode : nil
                }
                shortcutCaptureTarget = nil
            }, onCancel: { shortcutCaptureTarget = nil }
        )
    }

    @ViewBuilder
    private func parameterFields(_ binding: Binding<MappingDraft>) -> some View {
        let draft = binding.wrappedValue
        let target = draft.target
        switch draft.value.action {
        case .scrollUp, .scrollDown:
            Picker(localization.text("mapping.scroll_target"), selection: Binding(
                get: { binding.wrappedValue.value.scrollAtPointer == true },
                set: { binding.wrappedValue.value.scrollAtPointer = $0 ? true : nil }
            )) {
                Text(localization.text("mapping.scroll_window")).tag(false)
                Text(localization.text("mapping.scroll_pointer")).tag(true)
            }
            .pickerStyle(.segmented)
            Text(localization.text("mapping.scroll_hint")).font(.caption).foregroundStyle(.secondary)
        case .selectVoiceMode:
            let entries = settings.voiceInputModes.entries
            let selection = Binding<Int?>(
                get: { binding.wrappedValue.value.voiceModeIndex.flatMap { entries.indices.contains($0) ? $0 : nil } },
                set: { binding.wrappedValue.value.voiceModeIndex = $0 }
            )
            Picker(localization.text("voice_mode.target"), selection: selection) {
                if selection.wrappedValue == nil {
                    Text(localization.text(draft.value.voiceModeIndex == nil ? "voice_mode.choose" : "voice_mode.unavailable"))
                        .tag(nil as Int?)
                }
                ForEach(entries.indices, id: \.self) { index in
                    Text("\(index + 1) · " + entries[index].displayName(using: localization)).tag(Optional(index))
                }
            }
            .pickerStyle(.menu)
            .disabled(entries.isEmpty)
            .accessibilityIdentifier("mapping.voice-mode-target")
        case .customShortcut:
            inlineShortcutEditor(button: target.button, trigger: target.trigger, configured: draft.value)
        case .customShortcutSequence:
            InlineShortcutSequenceEditor(
                configured: draft.value,
                chooseFirst: {
                    shortcutCaptureSecondaryStep = false
                    shortcutCaptureTarget = target
                },
                clearFirst: { binding.wrappedValue.clearShortcut() },
                chooseSecond: {
                    shortcutCaptureSecondaryStep = true
                    shortcutCaptureTarget = target
                },
                clearSecond: { binding.wrappedValue.value.secondaryShortcut = nil },
                customDelayDraft: binding.delayText,
                parsedDelay: draft.parsedDelay
            )
        case .openURL:
            InlineURLEditor(
                button: target.button, trigger: target.trigger, configured: draft.value,
                openURLTestFeedback: $openURLTestFeedback,
                setURLString: { binding.wrappedValue.value.urlString = $0 }
            )
        case .textSnippet:
            inlineTextSnippetEditor(binding)
        case .openCustomApplication:
            CustomApplicationEditorSection(
                settings: settings, configured: draft.value, pendingApplication: draft.pendingApplication,
                onSelectProfile: { id in
                    if id != draft.pendingApplication?.id { binding.wrappedValue.pendingApplication = nil }
                    binding.wrappedValue.value.applicationProfileID = id
                },
                onAddApp: { chooseCustomApplication(for: draft.id) },
                onDeleteApp: { binding.wrappedValue.didRemoveApplication($0) }
            )
        default: EmptyView()
        }
    }
}
