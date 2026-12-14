import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct CommonPhraseSettingsView: View {
    @ObservedObject private var clipboardPaste = CommonPhraseClipboardPaste.shared
    @ObservedObject var store: CommonPhraseStore
    var remoteModel: RemoteModel? = nil
    var onReturn: () -> Void = {}
    private var phraseButtons: [RemoteButton] { CommonPhraseStore.buttons(for: remoteModel) }
    private var extraRows: [[RemoteButton?]] { CommonPhraseStore.extraButtonRows(for: remoteModel) }
    @EnvironmentObject private var localization: LocalizationStore
    @State private var selectedButton: RemoteButton?
    @State private var selectedID: String?
    @State private var search = ""
    @State private var draggedPhraseID: String?
    @State private var text = ""
    @State private var shortLabel = ""
    @State private var messageKey: String?
    @State private var importing = false
    @State private var fileOperation: UInt64 = 0
    @State private var selectionOperation: UInt64 = 0
    @State private var pendingDeletePhraseID: String?
    private var canSave: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !shortLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && text.count <= CommonPhrase.maximumTextLength
            && shortLabel.count <= CommonPhrase.maximumLabelLength
            && store.isAvailable
    }
    private var filteredPhrases: [CommonPhrase] {
        store.archive.entries.filter {
            search.isEmpty || $0.label.localizedCaseInsensitiveContains(search)
                || $0.insertionText.localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                Button {
                    onReturn()
                } label: {
                    Label(localization.text("common_phrases.return_to_buttons"), systemImage: "chevron.left")
                }
                .compatibilityButtonStyle(.standard)
                .accessibilityIdentifier("common-phrases-return")

                PageHeader(title: localization.text("common_phrases.adjust"))

                Spacer(minLength: 0)

                if importing { ProgressView().controlSize(.small) }
                Menu {
                    Button(localization.text("common_phrases.restore_clipboard")) {
                        messageKey = clipboardPaste.restorePreviousClipboard()
                            ? "common_phrases.clipboard_restored" : "common_phrases.error.clipboard_restore_failed"
                    }
                    .disabled(!clipboardPaste.canRestoreClipboard)
                    .help(localization.text("common_phrases.restore_clipboard_hint"))
                    Divider()
                    Section(localization.text("common_phrases.import_hint")) {
                        Button(localization.text("common_phrases.import")) { importPhrases() }
                        Button(localization.text("common_phrases.export")) { exportPhrases() }
                            .disabled(!store.isAvailable)
                    }
                } label: {
                    Label(localization.text("common_phrases.more_actions"), systemImage: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            .padding(.horizontal, AppTheme.contentPadding)
            .padding(.top, 12)
            .padding(.bottom, 14)

            Divider()
                .reportUpdateCompletionHeaderDivider()

            GeometryReader { geometry in
                let available = geometry.size.width - AppTheme.contentPadding * 2 - 28
                let padWidth = min(300, max(230, available * 0.34))
                let libraryWidth = min(255, max(180, available * 0.29))
                HStack(alignment: .top, spacing: 14) {
                    assignmentColumn(diameter: padWidth - 28)
                        .frame(width: padWidth)
                    libraryColumn.frame(width: libraryWidth)
                    editorColumn.frame(maxWidth: .infinity)
                }
                .padding(.horizontal, AppTheme.contentPadding)
                .padding(.top, 16)
                .padding(.bottom, AppTheme.contentPadding)
            }
        }
        .confirmationDialog(
            localization.text("common_phrases.delete_confirm.title"),
            isPresented: Binding(
                get: { pendingDeletePhraseID != nil },
                set: { if !$0 { pendingDeletePhraseID = nil } }
            )
        ) {
            Button(localization.text("common_phrases.delete"), role: .destructive) {
                if let phraseID = pendingDeletePhraseID {
                    perform { try store.delete(phraseID); select(nil) }
                }
                pendingDeletePhraseID = nil
            }
            Button(localization.text("common.action.cancel"), role: .cancel) {
                pendingDeletePhraseID = nil
            }
        } message: {
            Text(localization.text("common_phrases.delete_confirm.message"))
        }
        .disabled(importing)
        .font(.system(size: 13)).textFieldStyle(.roundedBorder)
        .onAppear {
            if selectedID == nil { select(store.archive.entries.first) }
            AppLogger.shared.write("COMMON_PHRASES EDITOR phase=opened result=visible")
        }
        .onDisappear {
            fileOperation &+= 1 // A file read completing after navigation must not change settings.
            importing = false
            AppLogger.shared.write("COMMON_PHRASES EDITOR phase=closed result=hidden")
        }
        .onChange(of: remoteModel) { _, newModel in
            selectedButton = Self.reconciledSelection(selectedButton, for: newModel)
        }
    }

    private func assignmentColumn(diameter: CGFloat) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(localization.text("common_phrases.assign_hint")).font(.system(size: 16, weight: .semibold))
                Text(localization.text("common_phrases.position_first"))
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                CommonPhrasePad(store: store, diameter: diameter, selectedButton: selectedButton,
                                surfaceStyle: .adaptive, onSelect: selectPosition)
                    .padding(.vertical, 10)
                if !extraRows.isEmpty {
                    CommonPhraseKeyGrid(store: store, rows: extraRows, keyDiameter: 44,
                                        selectedButton: selectedButton, surfaceStyle: .adaptive,
                                        onSelect: selectPosition)
                        .frame(width: diameter)
                }
                Text(localization.text(selectedButton == nil ? "common_phrases.choose_position" : "common_phrases.choose_phrase"))
                    .foregroundStyle(selectedButton == nil ? Color.secondary : Color.accentColor)
                    .fixedSize(horizontal: false, vertical: true)
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
        }.scrollIndicators(.automatic).frame(maxHeight: .infinity)
            .background(Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: AppTheme.nestedCornerRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: AppTheme.nestedCornerRadius, style: .continuous).stroke(Color.primary.opacity(0.09)))
    }

    private var libraryColumn: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(localization.text("common_phrases.library")).font(.system(size: 16, weight: .semibold))
                Spacer(minLength: 0)
                Button {
                    selectedButton = nil
                    select(nil)
                } label: { Label(localization.text("common_phrases.add"), systemImage: "plus") }
                .compatibilityButtonStyle(.standard)
                .help(localization.text("common_phrases.add"))
                .accessibilityLabel(localization.text("common_phrases.add"))
                .accessibilityIdentifier("common-phrases-add")
            }
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(localization.text("common_phrases.search"), text: $search)
                    .textFieldStyle(.plain)
                    .accessibilityIdentifier("common-phrases-search")
            }
            .padding(10)
            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: AppTheme.controlCornerRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: AppTheme.controlCornerRadius, style: .continuous).stroke(Color.primary.opacity(0.10)))
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(filteredPhrases) { phrase in
                        libraryRow(phrase)
                    }
                }
            }.scrollIndicators(.automatic)
            if let selectedID {
                HStack {
                    Button { perform { try store.move(selectedID, by: -1) } } label: { Image(systemName: "arrow.up") }
                        .compatibilityButtonStyle(.standard)
                        .help(localization.text("common_phrases.move_up")).accessibilityLabel(localization.text("common_phrases.move_up"))
                    Button { perform { try store.move(selectedID, by: 1) } } label: { Image(systemName: "arrow.down") }
                        .compatibilityButtonStyle(.standard)
                        .help(localization.text("common_phrases.move_down")).accessibilityLabel(localization.text("common_phrases.move_down"))
                }
            }
        }.padding(14).frame(maxHeight: .infinity)
            .background(Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: AppTheme.nestedCornerRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: AppTheme.nestedCornerRadius, style: .continuous).stroke(Color.primary.opacity(0.09)))
    }

    private func libraryRow(_ phrase: CommonPhrase) -> some View {
        Button { choosePhrase(phrase) } label: {
            HStack(spacing: 6) {
                VStack(spacing: 3) {
                    ForEach(0..<3) { _ in
                        HStack(spacing: 3) {
                            Circle().frame(width: 2, height: 2)
                            Circle().frame(width: 2, height: 2)
                        }
                    }
                }
                    .frame(width: 10).foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(phrase.label)
                    .foregroundStyle(selectedID == phrase.id ? Color.accentColor : Color.primary)
                    .fontWeight(selectedID == phrase.id ? .semibold : .regular)
                    .lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 4) {
                    ForEach(phraseButtons.filter { store.phrase(for: $0)?.id == phrase.id }) { button in
                        CommonPhraseKeyGlyphView(button: button, symbolSize: 12, textSize: 12)
                    }
                }
                .padding(.horizontal, 7)
                .frame(minHeight: 24)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(Color.primary.opacity(0.10)))
                .foregroundStyle(.primary)
                .opacity(phraseButtons.contains { store.phrase(for: $0)?.id == phrase.id } ? 1 : 0)
            }
            .padding(.horizontal, 9).padding(.vertical, 7)
            .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
            .background(selectedID == phrase.id ? Color.accentColor.opacity(0.14) : Color(nsColor: .textBackgroundColor),
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(Color.primary.opacity(0.08)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(phrase.insertionText)
        .accessibilityIdentifier("common-phrases-entry-\(phrase.id)")
        .onDrag {
            draggedPhraseID = phrase.id
            let provider = NSItemProvider()
            provider.registerDataRepresentation(forTypeIdentifier: "com.zfdang.remote-buddy.common-phrase", visibility: .ownProcess) { completion in
                completion(Data(phrase.id.utf8), nil)
                return nil
            }
            return provider
        }
        .onDrop(of: ["com.zfdang.remote-buddy.common-phrase"], isTargeted: nil) { _ in
            defer { draggedPhraseID = nil }
            guard let draggedPhraseID,
                  let source = store.archive.entries.firstIndex(where: { $0.id == draggedPhraseID }),
                  let target = store.archive.entries.firstIndex(where: { $0.id == phrase.id }) else { return false }
            return perform { try store.move(draggedPhraseID, by: target - source) }
        }
    }

    private var editorColumn: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(localization.text("common_phrases.editor")).font(.system(size: 16, weight: .semibold))
                if store.loadFailed {
                    Text(localization.text("common_phrases.error.resource_unavailable")).foregroundStyle(.red)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(localization.text("common_phrases.short_label")).foregroundStyle(.secondary)
                    TextField("", text: $shortLabel)
                        .textFieldStyle(.plain).padding(10).frame(minHeight: 36)
                        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.12)))
                        .accessibilityLabel(localization.text("common_phrases.short_label"))
                        .accessibilityIdentifier("common-phrases-label")
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(localization.text("common_phrases.full_text")).foregroundStyle(.secondary)
                    TextEditor(text: $text)
                        .scrollContentBackground(.hidden).frame(height: 90).padding(8)
                        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.12)))
                        .accessibilityLabel(localization.text("common_phrases.full_text"))
                        .accessibilityIdentifier("common-phrases-text")
                    textFeedback(for: text)
                }
                ViewThatFits(in: .horizontal) {
                    HStack { editButtons }
                    VStack(alignment: .leading) { editButtons }
                }
                Text(localization.text("common_phrases.local_storage"))
                    .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let messageKey {
                    Text(localization.text(messageKey))
                        .foregroundStyle(messageKey.contains("error") ? Color.red : Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
        }.scrollIndicators(.automatic).frame(maxHeight: .infinity)
            .background(Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: AppTheme.nestedCornerRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: AppTheme.nestedCornerRadius, style: .continuous).stroke(Color.primary.opacity(0.09)))
    }

    private func characterCountText(for text: String) -> String {
        let key = text.count == 1 ? "common_phrases.character_count_single" : "common_phrases.character_count"
        return String(format: localization.text(key), locale: localization.locale, text.count, CommonPhrase.maximumTextLength)
    }

    @ViewBuilder private func textFeedback(for text: String) -> some View {
        let isOverLimit = text.count > CommonPhrase.maximumTextLength
        let boundaryState = CommonPhrase.boundaryWhitespaceState(for: text)

        HStack(alignment: .center, spacing: 10) {
            Text(characterCountText(for: text))
                .font(.system(size: 12))
                .foregroundStyle(isOverLimit ? Color.red : Color.secondary)
                .accessibilityIdentifier("common-phrases-character-count")

            switch boundaryState {
            case .trailingOnly:
                Label(localization.text("common_phrases.trailing_invisible_hint"), systemImage: "info.circle")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("common-phrases-trailing-invisible-hint")
            case .leadingOnly:
                Label(localization.text("common_phrases.leading_invisible_hint"), systemImage: "info.circle")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("common-phrases-leading-invisible-hint")
            case .both:
                Label(localization.text("common_phrases.both_invisible_hint"), systemImage: "info.circle")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("common-phrases-both-invisible-hint")
            case .none:
                EmptyView()
            }

            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private var editButtons: some View {
        Button {
            perform {
                let phrase = CommonPhrase(id: selectedID ?? "user-" + UUID().uuidString,
                    text: text, label: shortLabel)
                let savedID = try store.save(phrase, replacing: selectedID)
                select(store.archive.entries.first { $0.id == savedID })
            }
        } label: {
            Text(localization.text("common_phrases.save"))
        }
        .compatibilityButtonStyle(.prominent)
        .disabled(!canSave)
        .accessibilityIdentifier("common-phrases-save")
        if let selectedID {
            Button(role: .destructive) {
                pendingDeletePhraseID = selectedID
            } label: {
                Label(localization.text("common_phrases.delete"), systemImage: "trash")
            }
            .compatibilityButtonStyle(.standard)
        }
    }

    static func reconciledSelection(_ selectedButton: RemoteButton?, for model: RemoteModel?) -> RemoteButton? {
        guard let selectedButton, CommonPhraseStore.buttons(for: model).contains(selectedButton) else {
            return nil
        }
        return selectedButton
    }

    private func selectPosition(_ button: RemoteButton) {
        guard let validButton = Self.reconciledSelection(button, for: remoteModel) else {
            selectedButton = nil
            return
        }
        selectionOperation &+= 1
        AppLogger.shared.write("COMMON_PHRASES POSITION operation_id=\(selectionOperation) phase=requested button=\(validButton.rawValue)")
        selectedButton = validButton
        select(store.phrase(for: validButton))
        AppLogger.shared.write("COMMON_PHRASES POSITION operation_id=\(selectionOperation) phase=completed result=selected button=\(validButton.rawValue)")
    }

    private func choosePhrase(_ phrase: CommonPhrase) {
        select(phrase)
        guard let validButton = Self.reconciledSelection(selectedButton, for: remoteModel) else {
            selectedButton = nil
            return
        }
        perform { try store.assign(validButton, to: phrase.id) }
    }

    private func select(_ phrase: CommonPhrase?) {
        selectedID = phrase?.id
        text = phrase?.text ?? ""
        shortLabel = phrase?.label ?? ""
        messageKey = nil
    }

    @discardableResult
    private func perform(_ action: () throws -> Void) -> Bool {
        do { try action(); messageKey = "common_phrases.saved"; return true }
        catch {
            messageKey = "common_phrases.error.edit_failed"
            return false
        }
    }

    private func importPhrases() {
        fileOperation &+= 1
        let id = fileOperation
        AppLogger.shared.write("COMMON_PHRASES IMPORT operation_id=\(id) phase=requested")
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else {
            AppLogger.shared.write("COMMON_PHRASES IMPORT operation_id=\(id) phase=completed result=cancelled reason=user_cancelled")
            return
        }
        importing = true
        Task { @MainActor in
            let result = await Task.detached(priority: .userInitiated) {
                Result { try CommonPhraseStore.readImport(from: url) }
            }.value
            guard fileOperation == id else { return }
            importing = false
            let imported = perform {
                try store.importArchive(result.get())
                selectedButton = nil
                select(store.archive.entries.first)
            }
            AppLogger.shared.write("COMMON_PHRASES IMPORT operation_id=\(id) phase=completed result=\(imported ? "saved" : "failed") reason=\(imported ? "validated" : "invalid_data_or_io")")
        }
    }

    private func exportPhrases() {
        fileOperation &+= 1
        let id = fileOperation
        AppLogger.shared.write("COMMON_PHRASES EXPORT operation_id=\(id) phase=requested")
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "common-phrases.json"
        guard panel.runModal() == .OK, let url = panel.url else {
            AppLogger.shared.write("COMMON_PHRASES EXPORT operation_id=\(id) phase=completed result=cancelled reason=user_cancelled")
            return
        }
        let exported = perform { try store.exportData().write(to: url, options: .atomic) }
        AppLogger.shared.write("COMMON_PHRASES EXPORT operation_id=\(id) phase=completed result=\(exported ? "written" : "failed") reason=\(exported ? "file_written" : "io_failed") diagnostic_boundary=file_write_only")
    }
}
