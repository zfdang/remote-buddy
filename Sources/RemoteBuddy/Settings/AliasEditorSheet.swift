import SwiftUI

struct AliasEditIconButton: View {
    let helpText: String
    let accessibilityLabel: String
    let accessibilityIdentifier: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "pencil")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(isHovered ? Color.primary : Color.secondary)
                .frame(width: 22, height: 22)
                .background(
                    isHovered ? Color.primary.opacity(0.08) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(helpText)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityIdentifier(accessibilityIdentifier)
        .onHover { isHovered = $0 }
    }
}

struct AliasEditorSheet: View {
    enum Subject {
        case remote, voiceMode

        var identifier: String { self == .remote ? "remote-alias" : "voice-mode-alias" }
        var titleKey: String { self == .remote ? "remote.alias.sheet.title" : "voice_mode.edit_name" }
        var detailKey: String { self == .remote ? "remote.alias.sheet.detail" : "voice_mode.name_detail" }
        var fieldKey: String { self == .remote ? "remote.alias.field.title" : "voice_mode.name" }
    }

    let subject: Subject
    let hasExistingAlias: Bool
    let defaultName: String
    let onSave: (String?) -> Void

    @EnvironmentObject var localization: LocalizationStore
    @Environment(\.dismiss) private var dismiss

    @State private var draft: String
    @FocusState private var isFieldFocused: Bool

    init(
        subject: Subject,
        alias: String?,
        defaultName: String,
        onSave: @escaping (String?) -> Void
    ) {
        self.subject = subject
        let value = RemoteDeviceNamePolicy.normalizedAlias(alias)
        self.hasExistingAlias = value != nil
        self.defaultName = defaultName
        self.onSave = onSave
        _draft = State(initialValue: value ?? (subject == .voiceMode ? defaultName : ""))
    }

    private var trimmedLength: Int {
        RemoteDeviceNamePolicy.aliasCharacterCount(for: draft)
    }

    private var isOverLimit: Bool {
        trimmedLength > RemoteDeviceNamePolicy.maximumAliasLength
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(verbatim: localization.text(subject.titleKey))
                .font(.title3.weight(.semibold))

            Text(
                LocalizedMessage(
                    subject.detailKey,
                    arguments: [defaultName]
                ).text(using: localization)
            )
            .font(.system(size: 12.5))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 6) {
                TextField(
                    subject == .remote ? localization.text("remote.alias.sheet.placeholder") : defaultName,
                    text: $draft
                )
                .textFieldStyle(.roundedBorder)
                .focused($isFieldFocused)
                .onSubmit(submit)
                .accessibilityLabel(localization.text(subject.fieldKey))
                .accessibilityIdentifier("\(subject.identifier).text-field")

                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if isOverLimit {
                        Text(
                            LocalizedMessage(
                                "remote.alias.sheet.too_long",
                                arguments: [String(RemoteDeviceNamePolicy.maximumAliasLength)]
                            ).text(using: localization)
                        )
                        .font(.caption)
                        .foregroundStyle(.red)
                    }
                    Spacer()
                    if trimmedLength > 0 {
                        Text("\(trimmedLength)/\(RemoteDeviceNamePolicy.maximumAliasLength)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(isOverLimit ? Color.red : Color.secondary)
                    }
                }
                .frame(minHeight: 16)
            }

            HStack(spacing: 10) {
                if hasExistingAlias {
                    Button(localization.text("remote.alias.sheet.restore_default")) {
                        onSave(nil)
                        dismiss()
                    }
                    .compatibilityButtonStyle(.standard)
                    .accessibilityIdentifier("\(subject.identifier).restore-default")
                }
                Spacer()
                Button(localization.text("common.action.cancel")) {
                    dismiss()
                }
                .compatibilityButtonStyle(.standard)
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("\(subject.identifier).cancel")

                Button(localization.text("common.action.save")) {
                    submit()
                }
                .compatibilityButtonStyle(.prominent)
                .disabled(isOverLimit)
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("\(subject.identifier).save")
            }
        }
        .padding(22)
        .frame(width: 400)
        .environment(\.locale, localization.locale)
        .onAppear {
            isFieldFocused = true
        }
    }

    private func submit() {
        guard !isOverLimit else { return }
        let alias = RemoteDeviceNamePolicy.normalizedAlias(draft)
        onSave(subject == .voiceMode && alias == defaultName ? nil : alias)
        dismiss()
    }
}
