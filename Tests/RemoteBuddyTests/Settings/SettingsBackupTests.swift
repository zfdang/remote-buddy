import AppKit
import Testing
@testable import RemoteBuddy

private final class BackupWriteFailureDefaults: UserDefaults {
    var rejectWrites = false

    override func set(_ value: Any?, forKey key: String) {
        if !rejectWrites { super.set(value, forKey: key) }
    }
}

@Suite("Remote backup and sharing")
@MainActor
struct SettingsBackupTests {
    private func settings(_ model: RemoteModel = .chromecastVoiceRemote) -> AppSettings {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let id = settings.registerBluetoothRemote(identifier: UUID(), model: model)
        settings.selectRemoteProfile(id)
        return settings
    }

    private func phraseFile(_ archive: CommonPhraseArchive, model: RemoteModel = .rc001) -> SettingsBackup {
        SettingsBackup(kind: .phrases, platform: "Windows", model: model, layout: SettingsBackup.keys(.phrases, model),
                       phrases: PhraseBackup(archive: archive, model: model))
    }

    @Test func g9n9nBackupKeepsWheelCenterSeparateFromGlobalAndBrowserOK() throws {
        let global = MappingScopeBackup.globalID
        let safari = GoogleRemoteShared.defaultSafariBundleID
        let source = settings()
        let center = ConfiguredButtonAction(action: .customShortcut, shortcut:
            CustomKeyboardShortcut(keyCode: 9, modifierFlags: .command, keyLabel: "V"))
        source.setWheelAction(center, for: .ok)
        source.setApplicationScopedAction(.init(action: .space, shortcut: nil), bundleID: safari,
                                          button: .ok, trigger: .singleClick)
        let data = try MappingBackupSnapshot(settings: source).export(selected: [global, safari]).encoded()
        let file = try SettingsBackup.decode(data, kind: .mappings, target: .chromecastVoiceRemote)

        let defaults = EphemeralUserDefaults()
        let target = AppSettings(defaults: defaults)
        let id = target.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        target.selectRemoteProfile(id)
        target.setBaseBinding(.disabled, for: .ok, trigger: .singleClick, profileID: id)
        try MappingBackupSnapshot(settings: target).apply(file, selected: [safari], to: target)
        #expect(target.wheelAction(for: .ok).urlString == "https://remote.zfdang.com")
        #expect(target.buttonBindings[.ok] == .disabled)
        try MappingBackupSnapshot(settings: target).apply(file, selected: [global], to: target)

        let restored = AppSettings(defaults: defaults)
        restored.selectRemoteProfile(id)
        #expect(restored.buttonBindings[.ok] == .openShortcutWheel)
        #expect(restored.wheelAction(for: .ok) == center)
        #expect(restored.applicationScopedAction(bundleID: safari, button: .ok, trigger: .singleClick).action == .space)
    }

    @Test func wheelFollowsGlobalScopeAndRejectsInvalidImports() throws {
        let source = settings(.t1Remote)
        let app = "com.example.wheel"
        let global = MappingScopeBackup.globalID
        source.addApplicationButtonProfile(bundleID: app, name: "Example")
        source.setWheelAction(.init(action: .commandUndo, shortcut: nil), for: .power)
        source.setWheelAction(.init(action: .commandCopy, shortcut: nil), for: .ok)
        let data = try MappingBackupSnapshot(settings: source).export(selected: [global, app]).encoded()
        let file = try SettingsBackup.decode(data, kind: .mappings, target: .t1Remote)
        #expect(file.version == 3)
        var legacy = file
        legacy.version = 2
        legacy.scopes?[0].wheel?.removeAll { $0.button == .ok }
        let legacyData = try JSONEncoder().encode(legacy)
        #expect(throws: BackupError.version) {
            try SettingsBackup.decode(legacyData, kind: .mappings, target: .t1Remote)
        }
        var incomplete = file
        incomplete.scopes?[0].wheel?.removeAll { $0.button == .ok }
        #expect(throws: BackupError.invalid) { try incomplete.validate(target: .t1Remote) }
        incomplete.scopes?[0].wheel = nil
        #expect(throws: BackupError.invalid) { try incomplete.validate(target: .t1Remote) }
        var misplaced = file
        misplaced.scopes?[1].wheel = file.scopes?[0].wheel
        #expect(throws: BackupError.invalid) { try misplaced.validate(target: .t1Remote) }
        let target = settings(.t1Remote)
        let stale = try MappingBackupSnapshot(settings: target)
        target.setWheelAction(.disabled, for: .up)
        #expect(throws: BackupError.stale) { try stale.apply(file, selected: [global], to: target) }
        try MappingBackupSnapshot(settings: target).apply(file, selected: [app], to: target)
        #expect(target.wheelAction(for: .up).action == .disabled)
        try MappingBackupSnapshot(settings: target).apply(file, selected: [global], to: target)
        #expect(target.selectedRemoteProfile?.wheelOverrides == source.selectedRemoteProfile?.wheelOverrides)
        for button in [RemoteButton.home, .ok, .up] {
            var bad = file
            let action: ButtonAction = button == .up ? .openShortcutWheel : .commandCopy
            bad.scopes?[0].wheel?[0] = MappingBindingBackup(button, .singleClick, .init(action: action, shortcut: nil), apps: [])
            #expect(throws: BackupError.invalid) { try bad.validate(target: .t1Remote) }
        }
        let clean = try MappingBackupSnapshot(settings: settings(.t1Remote)).export(selected: [global])
        try MappingBackupSnapshot(settings: target).apply(clean, selected: [global], to: target)
        #expect(target.selectedRemoteProfile?.wheelOverrides == nil)
    }

    @Test func scrollTargetSurvivesMappingBackupAndApplicationOverrides() throws {
        let source = settings()
        let appID = "com.example.scroll"
        source.addApplicationButtonProfile(bundleID: appID, name: "Example")
        source.setBaseBinding(.init(action: .scrollDownAtPointer, shortcut: nil),
                              for: .home, trigger: .singleClick, profileID: source.selectedRemoteProfileID)
        source.setApplicationScopedAction(.init(action: .scrollDown, shortcut: nil),
                                          bundleID: appID, button: .home, trigger: .singleClick)
        let snapshot = try MappingBackupSnapshot(settings: source)
        let ids = Set(snapshot.scopes.map(\.id))
        let data = try snapshot.export(selected: ids).encoded()
        let file = try SettingsBackup.decode(data, kind: .mappings, target: .chromecastVoiceRemote)
        let target = settings()
        try MappingBackupSnapshot(settings: target).apply(file, selected: ids, to: target)
        #expect(target.configuredAction(for: .home, trigger: .singleClick).action == .scrollDownAtPointer)
        #expect(target.applicationScopedAction(bundleID: appID, button: .home, trigger: .singleClick).action == .scrollDown)
        #expect(target.isApplicationOverride(bundleID: appID, button: .home, trigger: .singleClick))
    }

    @Test func voiceModeTargetSurvivesMappingBackupAndApplicationOverrides() throws {
        let source = settings()
        let appID = "com.example.voice"
        source.addApplicationButtonProfile(bundleID: appID, name: "Example")
        source.setBaseBinding(.init(action: .selectVoiceMode, shortcut: nil, voiceModeIndex: 4),
                              for: .home, trigger: .singleClick, profileID: source.selectedRemoteProfileID)
        source.setApplicationScopedAction(.init(action: .selectVoiceMode, shortcut: nil, voiceModeIndex: 1),
                                          bundleID: appID, button: .home, trigger: .singleClick)
        let snapshot = try MappingBackupSnapshot(settings: source)
        let ids = Set(snapshot.scopes.map(\.id))
        let data = try snapshot.export(selected: ids).encoded()
        let file = try SettingsBackup.decode(data, kind: .mappings, target: .chromecastVoiceRemote)
        let target = settings()
        try MappingBackupSnapshot(settings: target).apply(file, selected: ids, to: target)
        #expect(target.configuredAction(for: .home, trigger: .singleClick).voiceModeIndex == 4)
        #expect(target.applicationScopedAction(bundleID: appID, button: .home, trigger: .singleClick).voiceModeIndex == 1)
        target.setBaseBinding(.init(action: .cycleVoiceInputMode, shortcut: nil),
                              for: .home, trigger: .singleClick, profileID: target.selectedRemoteProfileID)
        #expect(target.configuredAction(for: .home, trigger: .singleClick).voiceModeIndex == nil)
    }

    @Test func globalAndApplicationRoundTripForEachLayout() throws {
        for model in RemoteModel.allCases where model != .unknown {
            let source = settings(model)
            let snapshot = try MappingBackupSnapshot(settings: source)
            let ids = Set(snapshot.scopes.map(\.id))
            let file = try snapshot.export(selected: ids)
            let data = try file.encoded()
            let target = settings(model)
            let copy = try SettingsBackup.decode(data, kind: .mappings, target: model)
            #expect(source.selectedRemoteProfileID != target.selectedRemoteProfileID)
            try MappingBackupSnapshot(settings: target).apply(copy, selected: ids, to: target)
            #expect(try MappingBackupSnapshot(settings: target).export(selected: ids) == file)
        }
    }

    @Test func pasteWindowsPhrasesAcrossXiaomiModelsWithDedupAndExplicitClears() throws {
        let home = CommonPhrase(id: "home", text: "continue", label: "local")
        let other = CommonPhrase(id: "other", text: "keep", label: "other")
        let archive = CommonPhraseArchive(entries: [home, other], bindings: ["ok":"other", "left":"other", "mute":"other"])
        let incoming = CommonPhraseArchive(entries: [
            .init(id: "home", text: "continue ", label: "new"),
            .init(id: "2", text: "continue", label: "foreign"),
            .init(id: "3", text: "continue ", label: "duplicate")
        ], bindings: ["ok":"2", "tv":"3"])
        let file = phraseFile(incoming)
        let json = String(decoding: try file.encoded(), as: UTF8.self)
        let pasted = try SettingsBackup.pastedData("  ```json\r\n" + json + "\r\n``` ")
        let backup = try SettingsBackup.decode(pasted, kind: .phrases, target: .rc003)
        let plan = try PhraseMerge(backup, into: archive, model: .rc003)
        #expect(plan.added == 1)
        #expect(plan.reused == 2)
        #expect(plan.result.entries.prefix(2) == archive.entries[...])
        #expect(plan.result.bindings["ok"] == home.id)
        #expect(plan.result.bindings["tv"] == plan.result.entries.last?.id)
        #expect(plan.result.bindings["left"] == nil)
        #expect(plan.result.bindings["mute"] == other.id)
        let defaults = EphemeralUserDefaults()
        let builtIn = try JSONEncoder().encode(archive)
        let store = CommonPhraseStore(defaults: defaults, builtInData: builtIn)
        let transaction = try PhraseMerge(file, into: store.archive, model: .rc003)
        try store.apply(transaction)
        #expect(throws: BackupError.stale) { try store.apply(transaction) }
        let reloaded = CommonPhraseStore(defaults: defaults, builtInData: builtIn)
        let repeatPlan = try PhraseMerge(file, into: reloaded.archive, model: .rc003)
        #expect(repeatPlan.added == 0)
        #expect(repeatPlan.changedKeys.isEmpty)
        #expect(reloaded.archive.entries.count == 3)
    }

    @Test func capacityIsCheckedAfterMergingAndNeverTruncates() throws {
        let rows = (1...500).map { CommonPhrase(id: String($0), text: "item \($0)", label: "same") }
        let archive = CommonPhraseArchive(entries: rows, bindings: [:])
        let last = phraseFile(.init(entries: [rows[499]], bindings: [:]))
        #expect(try PhraseMerge(last, into: archive, model: .rc001).added == 0)
        let extra = phraseFile(.init(entries: [.init(id: "1", text: "extra", label: "same")], bindings: [:]))
        #expect(throws: BackupError.capacity(1)) { try PhraseMerge(extra, into: archive, model: .rc001) }
    }

    @Test func importedAppReplacesOnlyItsOverridesAndInheritsTargetGlobalAcrossRestart() throws {
        let values = EphemeralUserDefaults()
        let config = AppSettings(defaults: values)
        let first = config.registerBluetoothRemote(identifier: UUID(), model: .rc003)
        let second = config.registerBluetoothRemote(identifier: UUID(), model: .rc001)
        config.selectRemoteProfile(first)
        let a = "com.example.A", b = "com.example.B", c = "com.example.C"
        let escape = ConfiguredButtonAction(action: .escape, shortcut: nil)
        let profile = ApplicationButtonProfile(name: "Editor", buttons: ["back": ["singleClick": escape]])
        config.applicationButtonProfiles = [a: profile, b: profile, c: profile]
        let original = try MappingBackupSnapshot(settings: config)
        let data = try original.export(selected: [a, b]).encoded()
        let file = try SettingsBackup.decode(data, kind: .mappings, target: .rc001)
        #expect(file.scopes?.count == 2)
        #expect(!String(decoding: data, as: UTF8.self).contains(c))
        config.selectRemoteProfile(second)
        config.setBaseBinding(.init(action: .space, shortcut: nil), for: .ok, trigger: .singleClick, profileID: second)
        let other = ApplicationButtonProfile(name: "Keep", buttons: ["ok": ["longPress": escape]])
        config.applicationButtonProfiles = [a: other, c: other]
        let target = try MappingBackupSnapshot(settings: config)
        #expect(throws: BackupError.empty) { try target.apply(file, selected: [], to: config) }
        try target.apply(file, selected: [a, b], to: config)
        let reload = AppSettings(defaults: values)
        #expect(reload.selectedRemoteProfileID == second)
        #expect(reload.applicationButtonProfiles[a] == profile)
        #expect(reload.applicationButtonProfiles[b] == profile)
        #expect(reload.applicationButtonProfiles[c] == other)
        #expect(reload.applicationScopedAction(bundleID: a, button: .ok, trigger: .singleClick).action == .space)
        #expect(throws: BackupError.stale) { try target.apply(file, selected: [a], to: config) }
        #expect(config.remoteDeviceProfiles.first { $0.id == first }?.mappings == original.original)
    }

    @Test func globalOnlyPreservesOtherAppsAndRelinksLaunchTargetsWithoutPathsOrUUIDs() throws {
        let config = settings()
        let app = CustomApplicationProfile(displayName: "App", bundleIdentifier: "example.launch",
                                           applicationPath: "/Users/private/Example.app")
        config.customApplicationProfiles = [app]
        config.setBaseBinding(.init(action: .openCustomApplication, shortcut: nil, applicationProfileID: app.id),
                              for: .ok, trigger: .singleClick, profileID: config.selectedRemoteProfileID)
        let first = CustomKeyboardShortcut(keyCode: 9, modifierFlags: [.command], keyLabel: "V")
        config.setBaseBinding(.init(action: .customShortcutSequence, shortcut: first, secondaryShortcut: first,
                                    secondaryShortcutDelayMs: 200), for: .back, trigger: .doubleClick,
                              profileID: config.selectedRemoteProfileID)
        let global = MappingScopeBackup.globalID
        let data = try MappingBackupSnapshot(settings: config).export(selected: [global]).encoded()
        let json = String(decoding: data, as: UTF8.self)
        #expect(!json.contains(app.id.uuidString))
        #expect(!json.contains("/Users/"))
        let target = settings()
        let local = CustomApplicationProfile(displayName: "Local", bundleIdentifier: app.bundleIdentifier, applicationPath: "")
        target.customApplicationProfiles = [local]
        let before = target.applicationButtonProfiles
        let file = try SettingsBackup.decode(data, kind: .mappings, target: .chromecastVoiceRemote)
        try MappingBackupSnapshot(settings: target).apply(file, selected: [global], to: target)
        #expect(target.buttonApplicationProfileIDs[.ok] == local.id)
        #expect(target.applicationButtonProfiles == before)
        #expect(target.secondaryButtonBindings[.back]?[.doubleClick]?.effectiveSecondaryShortcutDelayMs == 200)
    }

    @Test func rejectsWrongKindLayoutPlatformAndUntrustedActionsBeforeMutation() throws {
        let config = settings()
        let snapshot = try MappingBackupSnapshot(settings: config)
        let global = MappingScopeBackup.globalID
        var file = try snapshot.export(selected: [global])
        let data = try file.encoded()
        #expect(throws: BackupError.kind) { try SettingsBackup.decode(data, kind: .phrases, target: .chromecastVoiceRemote) }
        #expect(throws: BackupError.layout) { try SettingsBackup.decode(data, kind: .mappings, target: .g10sProBT) }
        #expect(throws: BackupError.layout) { try SettingsBackup.decode(data, kind: .mappings, target: .unknown) }
        file.platform = "Windows"
        let foreign = try JSONEncoder().encode(file)
        #expect(throws: BackupError.platform) { try SettingsBackup.decode(foreign, kind: .mappings, target: .chromecastVoiceRemote) }
        file.platform = "macOS"
        file.layout.removeLast()
        #expect(throws: BackupError.layout) { try snapshot.apply(file, selected: [global], to: config) }
        let bad = MappingBindingBackup(.back, .doubleClick, .init(action: .openURL, shortcut: nil, urlString: "file:///private"), apps: [])
        #expect(throws: BackupError.invalid) { try bad.validate() }
        #expect(config.currentMappings == snapshot.original)
    }

    @Test func mappingBackupPreservesAndValidatesDirectPassthroughKeyCodes() throws {
        let config = settings()
        let appBundleID = "example.passthrough"
        config.addApplicationButtonProfile(bundleID: appBundleID, name: "Passthrough App")
        config.setBaseBinding(
            .init(action: .directPassthrough, shortcut: nil, passthroughKeyCode: DirectPassthroughKey.returnKey.rawValue),
            for: .ok,
            trigger: .singleClick,
            profileID: config.selectedRemoteProfileID
        )
        config.setApplicationScopedAction(
            .init(action: .directPassthrough, shortcut: nil, passthroughKeyCode: DirectPassthroughKey.pageDown.rawValue),
            bundleID: appBundleID,
            button: .down,
            trigger: .singleClick
        )

        let selectedScopes: Set<String> = [MappingScopeBackup.globalID, appBundleID]
        let file = try MappingBackupSnapshot(settings: config).export(selected: selectedScopes)
        let data = try file.encoded()
        let decoded = try SettingsBackup.decode(data, kind: .mappings, target: .chromecastVoiceRemote)

        let target = settings()
        try MappingBackupSnapshot(settings: target).apply(decoded, selected: selectedScopes, to: target)
        #expect(target.configuredAction(for: .ok, trigger: .singleClick).passthroughKeyCode == DirectPassthroughKey.returnKey.rawValue)
        #expect(target.applicationScopedAction(bundleID: appBundleID, button: .down, trigger: .singleClick).passthroughKeyCode == DirectPassthroughKey.pageDown.rawValue)

        let modifierCode = MappingBindingBackup(
            .ok, .singleClick,
            .init(action: .directPassthrough, shortcut: nil, passthroughKeyCode: 55),
            apps: []
        )
        #expect(throws: BackupError.invalid) { try modifierCode.validate() }

        let outOfRangeCode = MappingBindingBackup(
            .ok, .singleClick,
            .init(action: .directPassthrough, shortcut: nil, passthroughKeyCode: 999),
            apps: []
        )
        #expect(throws: BackupError.invalid) { try outOfRangeCode.validate() }

        var mismatched = MappingBindingBackup(.ok, .singleClick, .init(action: .escape, shortcut: nil), apps: [])
        mismatched.configuration.passthroughKeyCode = DirectPassthroughKey.returnKey.rawValue
        #expect(throws: BackupError.invalid) { try mismatched.validate() }
    }

    @Test func writeFailuresLeaveBothLibrariesUnchanged() throws {
        let suite = "RemoteBuddyTests.backup." + UUID().uuidString
        let defaults = try #require(BackupWriteFailureDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let config = AppSettings(defaults: defaults)
        let id = config.registerBluetoothRemote(identifier: UUID(), model: .rc001)
        config.selectRemoteProfile(id)
        let global = MappingScopeBackup.globalID
        let file = try MappingBackupSnapshot(settings: config).export(selected: [global])
        config.setBaseBinding(.init(action: .space, shortcut: nil), for: .ok, trigger: .singleClick, profileID: id)
        let snapshot = try MappingBackupSnapshot(settings: config)
        let initial = CommonPhraseArchive(entries: [], bindings: [:])
        let store = CommonPhraseStore(defaults: defaults, builtInData: try JSONEncoder().encode(initial))
        let incoming = phraseFile(.init(entries: [.init(id: "1", text: "new", label: "new")], bindings: ["ok": "1"]))
        let merge = try PhraseMerge(incoming, into: store.archive, model: .rc001)
        defaults.rejectWrites = true
        #expect(throws: BackupError.save) { try snapshot.apply(file, selected: [global], to: config) }
        #expect(config.currentMappings == snapshot.original)
        #expect(AppSettings(defaults: defaults).currentMappings == snapshot.original)
        #expect(throws: CommonPhraseStore.StoreError.self) { try store.apply(merge) }
        #expect(store.archive == merge.original)
        #expect(defaults.data(forKey: "commonPhrases.archive.v2") == nil)
    }

    @Test func sharingOpensANewDiscussionWithAnEmptyJSONBlock() throws {
        let title = "[macOS] [G9N9N] C++ & 终端 #1? 100%"
        let hint = "在空行按 ⌘V 粘贴。"
        let categories: [(SettingsBackup.Kind, String)] = [(.phrases, "常用语分享"), (.mappings, "按键映射-macos")]
        for (kind, slug) in categories {
            let url = try kind.newDiscussionURL(title: title, pasteHint: hint)
            #expect(url.absoluteString.hasPrefix("https://github.com/zfdang/remote-buddy/discussions/new?"))
            #expect(!url.absoluteString.contains("+"))
            let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
            let items = try #require(components.queryItems)
            #expect(items == [
                URLQueryItem(name: "category", value: slug),
                URLQueryItem(name: "title", value: title),
                URLQueryItem(name: "body", value: "<!-- \(hint) -->\n```json\n\n```"),
            ])
        }
    }

    @Test func exchangeFixturesSupportDiscussionPasteAndMixedScopes() throws {
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("docs/testing-fixtures")
        let data = try SettingsBackup.read(from: directory.appendingPathComponent("rc001-phrases.json"))
        let url = try SettingsBackup.Kind.phrases.newDiscussionURL(title: "常用语", pasteHint: "Paste here")
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        let body = try #require(query?.first { $0.name == "body" }?.value)
        let block = try #require(body.split(separator: "\n", maxSplits: 1).last)
        let text = block.replacingOccurrences(of: "\n\n", with: "\n" + String(decoding: data, as: UTF8.self) + "\n")
        let phrases = try SettingsBackup.decode(SettingsBackup.pastedData(text), kind: .phrases, target: .rc003)
        #expect(phrases.phrases?.bindings["tv"] == "2")
        #expect(phrases.phrases?.entries.last?.text == "检查变更\n")
        let mappings = try SettingsBackup.read(from: directory.appendingPathComponent("g9n9n-mappings-macos.json"))
        let file = try SettingsBackup.decode(mappings, kind: .mappings, target: .chromecastVoiceRemote)
        let config = settings()
        config.setBaseBinding(.init(action: .space, shortcut: nil), for: .ok, trigger: .singleClick,
                              profileID: config.selectedRemoteProfileID)
        let snapshot = try MappingBackupSnapshot(settings: config)
        let codex = "com.openai.codex"
        try snapshot.apply(file, selected: [MappingScopeBackup.globalID, codex], to: config)
        #expect(config.buttonBindings[.ok] == .openShortcutWheel)
        #expect(config.configuredBaseAction(for: .ok, trigger: .longPress).action == .returnKey)
        #expect(config.wheelAction(for: .ok).urlString == "https://remote.zfdang.com")
        #expect(config.applicationButtonProfiles[codex] != nil)
        #expect(config.applicationButtonProfiles["com.microsoft.VSCode"] == nil)
        let single = try MappingBackupSnapshot(settings: config).export(selected: [codex])
        #expect(single.scopes?.map(\.id) == [codex])
        #expect(single.filename == "G9N9N-mappings-com.openai.codex-macOS.json")
    }

    @Test func invalidOrIncompleteBackupNeverClearsUnspecifiedAssignments() throws {
        let local = CommonPhraseArchive(entries: [.init(id: "1", text: "keep", label: "keep")], bindings: ["ok": "1"])
        var file = phraseFile(.init(entries: [], bindings: [:]), model: .rc003)
        file.phrases?.unassigned.removeAll { $0 == "ok" }
        let plan = try PhraseMerge(file, into: local, model: .rc001)
        #expect(plan.result == local)
        file.version += 1
        #expect(throws: BackupError.version) { try PhraseMerge(file, into: local, model: .rc001) }
        file.version = 1
        file.layout.removeLast()
        #expect(throws: BackupError.layout) { try PhraseMerge(file, into: local, model: .rc001) }
    }

    @Test func pastedDataAcceptsDiscussionCommentHeaderAndTrailingFenceSpaces() throws {
        let archive = CommonPhraseArchive(entries: [.init(id: "1", text: "hello", label: "hi")], bindings: ["ok": "1"])
        let file = phraseFile(archive)
        let json = String(decoding: try file.encoded(), as: UTF8.self)
        let discussionText = "<!-- Click the blank line and paste -->\n```json   \n" + json + "\n```"
        let decoded = try SettingsBackup.decode(
            SettingsBackup.pastedData(discussionText),
            kind: .phrases,
            target: .rc001
        )
        #expect(decoded.phrases?.entries.first?.text == "hello")
    }

    @Test func exportSkipsOrDisablesIncompleteLocalBindingsInsteadOfFailing() throws {
        let config = settings(.chromecastVoiceRemote)
        let missingAppID = UUID()
        config.setBaseBinding(
            .init(action: .openCustomApplication, shortcut: nil, applicationProfileID: missingAppID),
            for: .ok,
            trigger: .singleClick,
            profileID: config.selectedRemoteProfileID
        )
        config.setBaseBinding(
            .init(action: .openURL, shortcut: nil, urlString: nil),
            for: .back,
            trigger: .doubleClick,
            profileID: config.selectedRemoteProfileID
        )
        let appScopeID = "com.example.Incomplete"
        config.applicationButtonProfiles = [
            appScopeID: ApplicationButtonProfile(
                name: "Incomplete",
                buttons: [
                    "ok": ["singleClick": .init(action: .textSnippet, shortcut: nil, phraseText: nil)],
                    "back": ["singleClick": .init(action: .escape, shortcut: nil)],
                ]
            )
        ]

        let snapshot = try MappingBackupSnapshot(settings: config)
        #expect(snapshot.omittedBindings.count == 3)
        #expect(snapshot.omittedBindings(for: [MappingScopeBackup.globalID]).count == 2)
        #expect(snapshot.omittedBindings(for: [appScopeID]).count == 1)
        let exported = try snapshot.export(selected: [MappingScopeBackup.globalID, appScopeID])
        let data = try exported.encoded()
        let decoded = try SettingsBackup.decode(data, kind: .mappings, target: .chromecastVoiceRemote)
        let globalScope = try #require(decoded.scopes?.first { $0.bundleID == nil })
        #expect(globalScope.bindings.first { $0.button == .ok && $0.trigger == .singleClick }?.configuration.action == .disabled)
        #expect(globalScope.bindings.contains { $0.button == .back && $0.trigger == .doubleClick } == false)
        let appScope = try #require(decoded.scopes?.first { $0.bundleID == appScopeID })
        #expect(appScope.bindings.count == 1)
        #expect(appScope.bindings.first?.button == .back)
        #expect(BackupError.layout.logReason == "layout")
        #expect(BackupError.capacity(2).logReason == "capacity_exceeded")
    }
}
