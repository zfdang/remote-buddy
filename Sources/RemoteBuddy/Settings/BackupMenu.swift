import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum BackupOperation {
    case file(URL), paste, export, share

    var importing: Bool {
        switch self {
        case .file, .paste: true
        case .export, .share: false
        }
    }

    var logName: String {
        switch self {
        case .file: "file"
        case .paste: "paste"
        case .export: "export"
        case .share: "share"
        }
    }
}

@MainActor
struct BackupSession: Identifiable {
    private static var nextOperationID: UInt64 = 0

    let id = UUID()
    let operationID: UInt64
    let target: RemoteDeviceProfile
    let operation: BackupOperation
    let mappings: MappingBackupSnapshot?
    let archive: CommonPhraseArchive?
    let currentScope: String
    var kind: SettingsBackup.Kind { archive == nil ? .mappings : .phrases }

    init(operation: BackupOperation, settings: AppSettings, store: CommonPhraseStore?, scope: String?) throws {
        guard let target = settings.selectedRemoteProfile, target.model != .unknown else { throw BackupError.layout }
        Self.nextOperationID &+= 1
        operationID = Self.nextOperationID
        self.target = target
        self.operation = operation
        currentScope = scope ?? MappingScopeBackup.globalID
        mappings = store == nil ? try MappingBackupSnapshot(settings: settings) : nil
        archive = store?.archive
    }

    func outgoing(selected: Set<String>) throws -> SettingsBackup {
        if let mappings { return try mappings.export(selected: selected) }
        guard let archive else { throw BackupError.invalid }
        return SettingsBackup.phraseFile(archive, model: target.model)
    }
}

struct BackupMenu: View {
    @EnvironmentObject private var localization: LocalizationStore
    @ObservedObject var settings: AppSettings
    var store: CommonPhraseStore?
    var scope: String?
    var canRestoreClipboard = false
    var restoreClipboard: (() -> Void)?
    var onImport: () -> Void = {}
    @State private var session: BackupSession?
    @State private var failedToOpen = false

    var body: some View {
        Menu {
            Group {
                Button(localization.text("backup.file")) {
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = [.json, .plainText]
                    panel.allowsMultipleSelection = false
                    guard panel.runModal() == .OK, let url = panel.url else { return }
                    open(.file(url))
                }
                Button(localization.text("backup.paste")) { open(.paste) }
                Divider()
                Button(localization.text("backup.export")) { open(.export) }
                    .disabled(store?.isAvailable == false)
                Button(localization.text("backup.share")) { open(.share) }
                    .disabled(store?.isAvailable == false)
            }
            .disabled(settings.selectedRemoteProfile == nil || settings.selectedRemoteProfile?.model == .unknown)
            if let restoreClipboard {
                Divider()
                Button(localization.text("common_phrases.restore_clipboard"), action: restoreClipboard)
                    .disabled(!canRestoreClipboard)
                    .help(localization.text("common_phrases.restore_clipboard_hint"))
            }
        } label: {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 34, height: 28)
                .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(localization.text("backup.more"))
        .help(localization.text("backup.more"))
        .accessibilityIdentifier(store == nil ? "mapping.backup" : "common-phrases.backup")
        .sheet(item: $session) { request in
            BackupSheet(session: request, settings: settings, store: store, onImport: onImport)
                .environmentObject(localization)
        }
        .alert(localization.text("backup.invalid"), isPresented: $failedToOpen) {
            Button(localization.text("common.action.ok"), role: .cancel) {}
        }
    }

    private func open(_ operation: BackupOperation) {
        do {
            let created = try BackupSession(operation: operation, settings: settings, store: store, scope: scope)
            session = created
            AppLogger.shared.write(
                "BACKUP operation_id=\(created.operationID) kind=\(created.kind.rawValue) op=\(operation.logName) model=\(created.target.model.backupModelName) phase=opened"
            )
        } catch {
            let reason = (error as? BackupError)?.logReason ?? "invalid"
            AppLogger.shared.write(
                "BACKUP kind=\(store == nil ? "mappings" : "phrases") op=\(operation.logName) phase=failed result=failed reason=\(reason)"
            )
            failedToOpen = true
        }
    }
}

struct BackupSheet: View {
    let session: BackupSession
    let settings: AppSettings
    let store: CommonPhraseStore?
    var onImport: () -> Void = {}
    @EnvironmentObject private var localization: LocalizationStore
    @Environment(\.dismiss) private var dismiss
    @State private var rawText = ""
    @State private var incoming: SettingsBackup?
    @State private var merge: PhraseMerge?
    @State private var selected = Set<String>()
    @State private var errorText: String?
    @State private var loading = false
    @State private var shareJSON: String?
    @State private var expanded = false
    @State private var completed = false

    private var scopes: [MappingScopeBackup] { incoming?.scopes ?? session.mappings?.scopes ?? [] }
    private var importing: Bool { session.operation.importing }
    private var isShare: Bool { if case .share = session.operation { return true }; return false }
    private var pasting: Bool { if case .paste = session.operation { return incoming == nil }; return false }
    private var kindTitle: String { localization.text(session.archive == nil ? "button_mapping.page.title" : "common_phrases.title") }

    private func message(_ key: String, _ values: String...) -> String {
        LocalizedMessage(key, arguments: values).text(using: localization)
    }

    private var title: String {
        if completed { return message("backup.done") }
        if shareJSON != nil { return message("backup.share_title") }
        if pasting { return message("backup.paste_title", kindTitle) }
        if merge != nil { return message("backup.merge") }
        if importing && incoming == nil { return message("backup.import_title", kindTitle) }
        if session.archive != nil { return message(isShare ? "backup.share_title" : "backup.export_phrases") }
        return message(importing ? "backup.choose_import" : isShare ? "backup.choose_share" : "backup.choose_export")
    }

    private var subtitle: String {
        let profile = session.target
        let model = localization.text(profile.model.localizationKey)
        if session.archive != nil { return message("backup.library") + "  ·  " + model }
        let name = RemoteDeviceNamePolicy.preferredDisplayName(for: profile, among: settings.remoteDeviceProfiles,
                                                               baseModelName: model)
        return (name == model ? name : name + "  ·  " + model) + "  ·  macOS"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.title2.bold())
            Text(subtitle).font(.callout).foregroundStyle(.secondary)
            if completed {
                Label(message("backup.saved"), systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else if let shareJSON {
                sharePreview(shareJSON)
            } else if pasting {
                pasteEditor
            } else if loading {
                ProgressView().frame(maxWidth: .infinity)
            } else if let merge {
                mergePreview(merge)
            } else if !importing || incoming != nil {
                if let archive = session.archive {
                    Text(message("backup.phrases_summary", String(archive.entries.count)))
                } else {
                    scopePicker
                }
            }
            if let errorText {
                Label(errorText, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            footer
        }
        .padding(24).frame(width: 550)
        .fixedSize(horizontal: false, vertical: true)
        .task { await prepare() }
    }

    private var pasteEditor: some View {
        VStack(alignment: .leading) {
            Text(message("backup.paste_hint")).foregroundStyle(.secondary)
            TextEditor(text: $rawText)
                .font(.system(.body, design: .monospaced)).frame(height: 164)
                .padding(6).overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.secondary.opacity(0.35)))
                .onChange(of: rawText) { _, _ in errorText = nil }
            Button(message("backup.clipboard")) {
                if let text = NSPasteboard.general.string(forType: .string) { rawText = text }
                else { errorText = message("backup.invalid") }
            }
        }
    }

    private var scopePicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(message("backup.count", String(selected.count), String(scopes.count))).foregroundStyle(.secondary)
                Spacer()
                Button(message(selected.count == scopes.count ? "backup.none" : "backup.all")) {
                    selected = selected.count == scopes.count ? [] : Set(scopes.map(\.id))
                }.buttonStyle(.link)
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(scopes) { scope in
                        scopeRow(scope)
                        if scope.id != scopes.last?.id { Divider() }
                    }
                }
            }
            .frame(height: min(242, CGFloat(scopes.count) * 53))
            .background(Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.secondary.opacity(0.2)))
            let global = selected.contains(MappingScopeBackup.globalID)
            if !selected.isEmpty {
                Text(message(importing ? (global ? "backup.global_hint" : "backup.apps_hint") : (global ? "backup.with_global" : "backup.only_apps")))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if !importing, let omitted = session.mappings?.omittedBindings(for: selected), !omitted.isEmpty {
                Label(message("backup.omitted_incomplete", String(omitted.count)), systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            if importing && !selected.isEmpty {
                DisclosureGroup(message("backup.changes"), isExpanded: $expanded) {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 6) {
                            ForEach(scopes.filter { selected.contains($0.id) }) { scope in
                                Text(scopeName(scope)).fontWeight(.semibold)
                                let before = session.mappings?.scopes.first { $0.id == scope.id }
                                ForEach(changes(scope, before: before), id: \.self) { row in
                                    Text(verbatim: row).font(.callout).textSelection(.enabled)
                                }
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(height: 118)
                }
            }
        }
        .onChange(of: selected) { _, _ in errorText = nil }
    }

    private func scopeName(_ scope: MappingScopeBackup) -> String {
        guard let id = scope.bundleID else {
            return localization.text("button_mapping.app_scope.all_apps") + " · " + localization.text("wheel.title")
        }
        return scope.name.flatMap { $0.isEmpty ? nil : $0 } ?? id
    }

    private func exists(_ scope: MappingScopeBackup) -> Bool {
        scope.bundleID.map { session.mappings?.original.applicationButtonProfiles?[$0] != nil } ?? true
    }

    private func scopeRow(_ scope: MappingScopeBackup) -> some View {
        let checked = selected.contains(scope.id)
        return Toggle(isOn: Binding(get: { selected.contains(scope.id) }, set: { value in
            if value { selected.insert(scope.id) } else { selected.remove(scope.id) }
        })) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: scopeName(scope)).fontWeight(.medium).lineLimit(1)
                    if let id = scope.bundleID { Text(verbatim: id).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer()
                Text(message("backup.bindings", String(scope.bindings.count + (scope.wheel?.count ?? 0)))).foregroundStyle(.secondary).font(.callout)
                if importing {
                    let color: Color = exists(scope) ? .orange : .green
                    Text(message(exists(scope) ? "backup.replace" : "backup.create"))
                        .font(.caption.bold()).foregroundStyle(color).padding(.horizontal, 8).padding(.vertical, 3)
                        .background(color.opacity(0.12), in: Capsule())
                }
            }
        }
        .toggleStyle(.checkbox).padding(.horizontal, 12).frame(height: 52)
        .background(checked ? Color.accentColor.opacity(0.08) : Color.clear)
    }

    private func describe(_ binding: MappingBindingBackup?, in scope: MappingScopeBackup) -> String {
        guard let binding else {
            return message(scope.bundleID == nil ? "backup.default_trigger" : "backup.inherit")
        }
        let c = binding.configuration
        if c.action == .directPassthrough {
            return binding.button.directPassthroughSummary(using: localization, configured: c, detailed: true)
        }
        if c.action == .selectVoiceMode, let index = c.voiceModeIndex {
            return localization.voiceModeActionName(at: index)
        }
        var parts = [c.action.displayName(using: localization)]
        if let shortcut = c.shortcut { parts.append(shortcut.displayName(using: localization)) }
        if let second = c.secondaryShortcut { parts.append("\(c.effectiveSecondaryShortcutDelayMs) ms → " + second.displayName(using: localization)) }
        if c.storedShortcutDeliveryMode == .hidCompatible { parts.append("HID") }
        return (parts + [binding.launchBundleID, c.urlString, c.phraseText].compactMap { $0 }).joined(separator: " ")
    }

    private func changes(_ scope: MappingScopeBackup, before: MappingScopeBackup?) -> [String] {
        let old = before?.bindings ?? []
        let keys = scope.bindings + old.filter { prior in !scope.bindings.contains { $0.id == prior.id } }
        let wheelChanges = (scope.wheel ?? []).compactMap { entry -> String? in
            let prior = before?.wheel?.first { $0.button == entry.button }
            guard prior != entry else { return nil }
            let label = localization.text("wheel.title") + " · " + entry.button.displayName(using: localization)
            return label + "    " + describe(prior, in: scope) + " → " + describe(entry, in: scope)
        }
        return wheelChanges + keys.compactMap { key in
            let a = old.first { $0.id == key.id }
            let b = scope.bindings.first { $0.id == key.id }
            guard a != b else { return nil }
            let label = key.button.displayName(using: localization) + " · " + key.trigger.displayName(using: localization)
            return label + "    " + describe(a, in: scope) + " → " + describe(b, in: scope)
        }
    }

    private func mergePreview(_ plan: PhraseMerge) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(message("backup.total", String(plan.original.entries.count), String(plan.result.entries.count)))
                    .font(.headline)
                Spacer()
                Text(message("backup.added", String(plan.added), String(plan.reused))).foregroundStyle(.secondary)
            }
            Text(message("backup.merge_hint")).fixedSize(horizontal: false, vertical: true)
            if !plan.changedKeys.isEmpty {
                Text(message("backup.shared_warning")).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(plan.changedKeys, id: \.self) { key in
                            let label = RemoteButton(rawValue: key)?.displayName(using: localization) ?? key
                            let from = phraseLabel(plan.original, key)
                            let to = phraseLabel(plan.result, key)
                            let showText = from == to
                            let old = showText ? phraseText(plan.original, key) : from
                            let new = showText ? phraseText(plan.result, key) : to
                            Text(verbatim: label + "    " + old + " → " + new)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }
                    }
                }.frame(height: min(170, CGFloat(plan.changedKeys.count) * 30))
            }
        }
    }

    private func phraseLabel(_ archive: CommonPhraseArchive, _ key: String) -> String {
        archive.entries.first { $0.id == archive.bindings[key] }?.label ?? localization.text("common_phrases.unassigned")
    }

    private func phraseText(_ archive: CommonPhraseArchive, _ key: String) -> String {
        let text = archive.entries.first { $0.id == archive.bindings[key] }?.text
        return text.map { String(reflecting: $0) } ?? localization.text("common_phrases.unassigned")
    }

    private var discussionTitle: String {
        let names = scopes.filter { selected.contains($0.id) }.map(scopeName)
        let topic = names.isEmpty ? kindTitle : names.joined(separator: " · ")
        let title = "[macOS] [\(session.target.model.backupModelName)] " + topic
        return title.count > 150 ? String(title.prefix(149)) + "…" : title
    }

    private func sharePreview(_ json: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(message("backup.privacy")).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            Text(verbatim: discussionTitle)
                .fontWeight(.medium).lineLimit(2).textSelection(.enabled)
            Text(verbatim: "remote-buddy / " + session.kind.discussionCategory)
                .font(.caption).foregroundStyle(.secondary)
            ScrollView {
                Text(verbatim: json).font(.system(.caption, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
            }.frame(height: 210).padding(8).background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
            Text(message("backup.manual")).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var footer: some View {
        HStack {
            if importing, incoming != nil, session.mappings != nil {
                let count = scopes.filter { selected.contains($0.id) && exists($0) }.count
                Text(message("backup.impact", String(count), String(selected.count - count))).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if completed {
                Button(localization.text("common.action.close")) { dismiss() }.keyboardShortcut(.defaultAction)
            } else {
                if shareJSON != nil || (incoming != nil && isPasteOperation) {
                    Button(localization.text("onboarding.action.back")) {
                        if shareJSON != nil { shareJSON = nil } else { incoming = nil; merge = nil; selected = [] }
                        errorText = nil
                    }
                }
                Button(localization.text("common.action.cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                if !loading && (!importing || incoming != nil || pasting) {
                    Button(primaryTitle, action: proceed)
                        .compatibilityButtonStyle(.prominent)
                        .disabled(pasting ? rawText.isEmpty : session.mappings != nil && selected.isEmpty)
                }
            }
        }
    }

    private var isPasteOperation: Bool { if case .paste = session.operation { return true }; return false }

    private var primaryTitle: String {
        if shareJSON != nil { return message("backup.copy_share") }
        if pasting { return message("backup.preview") }
        if isShare { return message("backup.preview_share") }
        if session.archive != nil { return message(importing ? "backup.confirm" : "backup.save") }
        return message(importing ? "backup.import_n" : "backup.export_n", String(selected.count))
    }

    private func prepare() async {
        switch session.operation {
        case .file(let url):
            loading = true
            defer { loading = false }
            do {
                let data = try await Task.detached(priority: .userInitiated) {
                    try SettingsBackup.read(from: url)
                }.value
                try Task.checkCancellation()
                try preview(data)
            } catch { report(error) }
        case .share: selected = [session.currentScope]
        case .export: selected = Set(scopes.map(\.id))
        case .paste: break
        }
    }

    private func preview(_ data: Data) throws {
        let file = try SettingsBackup.decode(data, kind: session.kind, target: session.target.model)
        if let archive = session.archive { merge = try PhraseMerge(file, into: archive, model: session.target.model) }
        incoming = file
        errorText = nil
        log("previewed", bytes: data.count, scopes: file.scopes?.count)
    }

    private func proceed() {
        do {
            guard settings.selectedRemoteProfileID == session.target.id,
                  settings.selectedRemoteProfile?.model == session.target.model else { throw BackupError.stale }
            if pasting {
                try preview(SettingsBackup.pastedData(rawText))
            } else if let shareJSON {
                let url = try session.kind.newDiscussionURL(
                    title: discussionTitle, pasteHint: message("backup.paste_in_block")
                )
                let board = NSPasteboard.general
                board.clearContents()
                guard board.setString(shareJSON, forType: .string),
                      NSWorkspace.shared.open(url) else { throw BackupError.save }
                log("completed", result: "shared", bytes: shareJSON.utf8.count, scopes: session.mappings != nil ? selected.count : nil)
                dismiss()
            } else if importing {
                if let store, let merge {
                    do { try store.apply(merge) }
                    catch is CommonPhraseStore.StoreError { throw BackupError.save }
                } else if let mappings = session.mappings, let incoming {
                    try mappings.apply(incoming, selected: selected, to: settings)
                } else { throw BackupError.invalid }
                log("completed", result: "imported", scopes: session.mappings != nil ? selected.count : nil)
                onImport()
                completed = true
            } else {
                let file = try session.outgoing(selected: selected)
                let data = try file.encoded()
                let omitted = session.mappings?.omittedBindings(for: selected) ?? []
                if !omitted.isEmpty {
                    let summary = omitted.prefix(16).map { "\($0.button.rawValue)/\($0.trigger.rawValue):\($0.action.rawValue)" }.joined(separator: ",")
                    AppLogger.shared.write(
                        "BACKUP OMITTED operation_id=\(session.operationID) count=\(omitted.count) items=\(summary)"
                    )
                }
                if isShare {
                    guard data.count <= 60_000 else { throw BackupError.tooLarge }
                    shareJSON = String(decoding: data, as: UTF8.self)
                    log("previewed", bytes: data.count, scopes: session.mappings != nil ? selected.count : nil, omitted: omitted.isEmpty ? nil : omitted.count)
                } else {
                    let panel = NSSavePanel()
                    panel.allowedContentTypes = [.json]
                    panel.nameFieldStringValue = file.filename
                    guard panel.runModal() == .OK, let url = panel.url else {
                        log("cancelled", result: "cancelled")
                        return
                    }
                    do { try data.write(to: url, options: .atomic) }
                    catch { throw BackupError.save }
                    log("completed", result: "exported", bytes: data.count, scopes: session.mappings != nil ? selected.count : nil, omitted: omitted.isEmpty ? nil : omitted.count)
                    dismiss()
                }
            }
            errorText = nil
        } catch { report(error) }
    }

    private func report(_ error: Error) {
        let issue = error as? BackupError ?? ((error as? CommonPhraseFileReader.ReadError) == .fileTooLarge ? .tooLarge : .invalid)
        log("failed", result: "failed", reason: issue.logReason)
        if case .capacity(let excess) = issue { errorText = message("backup.capacity", String(excess)) }
        else if issue == .version && session.kind == .mappings {
            errorText = message("backup.mapping_version", String(session.kind.version))
        } else { errorText = localization.text(issue.key) }
    }

    private func log(_ phase: String, result: String? = nil, bytes: Int? = nil, scopes: Int? = nil, omitted: Int? = nil, reason: String? = nil) {
        var parts = [
            "BACKUP",
            "operation_id=\(session.operationID)",
            "kind=\(session.kind.rawValue)",
            "op=\(session.operation.logName)",
            "model=\(session.target.model.backupModelName)",
            "phase=\(phase)",
        ]
        if let result { parts.append("result=\(result)") }
        if let bytes { parts.append("bytes=\(bytes)") }
        if let scopes { parts.append("scopes=\(scopes)") }
        if let omitted { parts.append("omitted=\(omitted)") }
        if let reason { parts.append("reason=\(reason)") }
        AppLogger.shared.write(parts.joined(separator: " "))
    }
}
