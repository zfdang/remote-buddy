import AppKit
import Testing
@testable import RemoteBuddy

@Suite("Single button mapping editor")
@MainActor
struct MappingEditorTests {
    private let key = ShortcutEditingTarget(button: .ok, trigger: .singleClick)

    private func fixture(_ model: RemoteModel = .chromecastVoiceRemote) -> AppSettings {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let id = settings.registerBluetoothRemote(identifier: UUID(), model: model)
        settings.selectRemoteProfile(id)
        return settings
    }

    private func draft(_ action: ButtonAction, in settings: AppSettings, bundle: String? = nil,
                       target: ShortcutEditingTarget? = nil) throws -> MappingDraft {
        let t = target ?? key
        let current = bundle.map {
            settings.applicationScopedAction(bundleID: $0, button: t.button, trigger: t.trigger)
        } ?? settings.configuredBaseAction(for: t.button, trigger: t.trigger)
        return MappingDraft(profileID: try #require(settings.selectedRemoteProfileID), bundleID: bundle,
                            target: t, original: current, action: action)
    }

    @Test func onlyNonExclusiveVolumeKeysExplainNativeVolumeChanges() {
        for button in [RemoteButton.volumeUp, .volumeDown] {
            #expect(SettingsView.mappingKeyDescription(for: button, access: .monitored(seizeError: nil), singleClickOnly: false)
                == "mapping.key.nonExclusiveVolume")
            #expect(SettingsView.mappingKeyDescription(for: button, access: .seized, singleClickOnly: false)
                == "mapping.key.description")
            #expect(SettingsView.mappingKeyDescription(for: button, access: nil, singleClickOnly: false)
                == "mapping.key.description")
        }
        #expect(SettingsView.mappingKeyDescription(for: .ok, access: .monitored(seizeError: nil), singleClickOnly: true)
            == "mapping.key.singleClickDescription")
    }

    @Test func nonActionBehaviorsNeverShowAnActionListUntilExplicitlyRequested() {
        let modes: [(ButtonAction, MappingEditorPane)] = [
            (.disabled, .disabled), (.directPassthrough, .passthrough), (.repeatSingleClick, .repeatClick)
        ]
        for (action, expected) in modes {
            let current = MappingEditorPane(saved: action, browsing: false, hasDraft: false)
            #expect(current == expected)
            #expect(current.selection == action)
            let browsing = MappingEditorPane(saved: action, browsing: true, hasDraft: false)
            #expect(browsing == .actions)
            #expect(browsing.selection == nil)
            let draft = MappingEditorPane(saved: action, browsing: true, hasDraft: true)
            #expect(draft == .actions)
            #expect(draft.selection == nil)
        }
        #expect(MappingEditorPane(saved: .returnKey, browsing: false, hasDraft: false) == .actions)
    }

    @Test func parameterActionsKeepTheBrowserAndReopenOnlyInTheirOwnCategory() throws {
        let settings = fixture()
        for action in ButtonAction.allCases.filter({ $0.hasMappingParameters }) {
            let filter = try #require(MappingActionFilter(action: action))
            #expect(filter.panelAction(saved: action) == action)
            #expect(MappingActionFilter.basicKeys.panelAction(saved: action) == (action.isScroll ? action : nil))
            let d = try draft(action, in: settings)
            #expect(!d.hasChanges)
            #expect(d.isPending == (action != d.original.action))
            #expect(MappingEditorPane(saved: .disabled, browsing: false, hasDraft: true) == .actions)
        }
        #expect(MappingActionFilter.links.panelAction(saved: .returnKey) == .openURL)
        #expect(MappingActionFilter.applications.panelAction(saved: .openFinder) == nil)
        #expect(MappingActionFilter.shortcuts.panelAction(saved: .openURL) == nil)
    }

    @Test func browsingGroupsAndSearch() {
        let localization = LocalizationStore(settings: fixture())
        #expect(MappingActionFilter.allCases.count == 7)
        let behaviors: Set<ButtonAction> = [.disabled, .directPassthrough, .repeatSingleClick]
        #expect(Set(ButtonAction.allCases.filter { MappingActionFilter(action: $0) == nil }) == behaviors)
        #expect(MappingActionFilter(action: .customShortcutSequence) == .shortcuts)
        #expect(MappingActionFilter(action: .textSnippet) == .commonPhrases)
        #expect(ButtonAction.allCases.filter { MappingActionFilter(action: $0) == .links } == [.openURL])
        #expect(MappingActionFilter(action: .openCustomApplication) == .applications)
        #expect(MappingActionFilter.matches(.openURL, query: "URL", using: localization))
        #expect(MappingActionFilter(action: .openFinder) == .applications)
        #expect(MappingActionFilter(action: .volumeUp) == .systemAndMedia)
        #expect(MappingActionFilter.matches(.commandReturn, query: "Cmd + Return", using: localization))
        #expect(MappingActionFilter.matches(.commandPaste, query: "⌘V", using: localization))
        #expect(!MappingActionFilter.matches(.commandCopy, query: "⌘V", using: localization))
    }

    @Test func cancelOrIncompleteSequencePreservesOriginalAndExport() throws {
        let settings = fixture()
        let before = settings.currentMappings
        let session = MappingEditorSession()
        session.draft = try draft(.customShortcutSequence, in: settings)
        session.draft?.value.shortcut = CustomKeyboardShortcut(keyCode: 9, modifierFlags: .command, keyLabel: "V")
        #expect(session.draft?.hasChanges == true)
        #expect(session.draft?.apply(to: settings, bundleID: nil, target: key) == false)
        session.draft = nil
        #expect(settings.currentMappings == before)
        #expect(try MappingBackupSnapshot(settings: settings).omittedBindings.isEmpty)
    }

    @Test func sequenceRequiresBothStepsAndValidDelay() throws {
        let settings = fixture()
        let target = ShortcutEditingTarget(button: .ok, trigger: .longPress)
        var d = try draft(.customShortcutSequence, in: settings, target: target)
        d.value.shortcut = CustomKeyboardShortcut(keyCode: 9, modifierFlags: .command, keyLabel: "V")
        d.value.secondaryShortcut = CustomKeyboardShortcut(keyCode: 36, modifierFlags: .command, keyLabel: "Return")
        for invalid in ["", "-1", "1.5", "5001", "foo"] {
            d.delayText = invalid
            #expect(!d.apply(to: settings, bundleID: nil, target: target))
        }
        for delay in [0, 350, 5000] {
            d.delayText = String(delay)
            #expect(d.validatedValue(applications: [])?.effectiveSecondaryShortcutDelayMs == delay)
        }
        d.delayText = "350"
        #expect(d.apply(to: settings, bundleID: nil, target: target))
        let saved = settings.configuredBaseAction(for: target.button, trigger: target.trigger)
        #expect(saved == d.validatedValue(applications: []))
        #expect(try MappingBackupSnapshot(settings: settings).omittedBindings.isEmpty)
        #expect(try !draft(.customShortcutSequence, in: settings, target: target).hasChanges)
    }

    @Test func appDraftCannotCrossScopeGestureOrDevice() throws {
        let settings = fixture()
        let bundle = "example.editor"
        settings.addApplicationButtonProfile(bundleID: bundle, name: "Editor")
        var d = try draft(.textSnippet, in: settings, bundle: bundle)
        d.value.phraseText = "  review\n"
        #expect(!d.apply(to: settings, bundleID: nil, target: key))
        #expect(!d.apply(to: settings, bundleID: bundle, target: .init(button: .ok, trigger: .doubleClick)))
        #expect(!d.apply(to: settings, bundleID: bundle, target: .init(button: .up, trigger: .singleClick)))
        let second = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        settings.selectRemoteProfile(second)
        #expect(!d.apply(to: settings, bundleID: bundle, target: key))
        settings.selectRemoteProfile(d.profileID)
        #expect(d.apply(to: settings, bundleID: bundle, target: key))
        #expect(settings.applicationScopedAction(bundleID: bundle, button: .ok, trigger: .singleClick).phraseText == "  review\n")
        #expect(settings.configuredBaseAction(for: .ok, trigger: .singleClick) == d.original)
        settings.clearApplicationOverride(bundleID: bundle, button: .ok, trigger: .singleClick)
        #expect(settings.applicationScopedAction(bundleID: bundle, button: .ok, trigger: .singleClick) == d.original)
    }

    @Test(arguments: [ButtonAction.scrollUp, .scrollDown])
    func scrollTargetCanBeChangedWithoutChangingTheAction(_ action: ButtonAction) throws {
        let settings = fixture()
        var d = try draft(action, in: settings)
        #expect(d.apply(to: settings, bundleID: nil, target: key))
        d = try draft(action, in: settings)
        #expect(!d.hasChanges)
        d.value.scrollAtPointer = true
        #expect(d.hasChanges)
        #expect(d.apply(to: settings, bundleID: nil, target: key))
        #expect(settings.configuredBaseAction(for: .ok, trigger: .singleClick).scrollAtPointer == true)
    }

    @Test func invalidParameterActionsNeverReplaceBinding() throws {
        let settings = fixture()
        for action in ButtonAction.allCases where action.hasMappingParameters && !action.isScroll {
            var d = try draft(action, in: settings)
            d.value.urlString = "not a URL"
            d.value.phraseText = " \n "
            d.value.applicationProfileID = UUID()
            #expect(!d.apply(to: settings, bundleID: nil, target: key))
            #expect(settings.configuredBaseAction(for: .ok, trigger: .singleClick) == d.original)
        }
    }

    @Test func pendingApplicationIsStagedAndStaleDraftIsRejected() throws {
        let settings = fixture()
        var d = try draft(.openCustomApplication, in: settings)
        let app = CustomApplicationProfile(displayName: "Editor", bundleIdentifier: "example.editor", applicationPath: "")
        d.pendingApplication = app
        d.value.applicationProfileID = app.id
        #expect(settings.customApplicationProfile(id: app.id) == nil)
        #expect(d.apply(to: settings, bundleID: nil, target: key))
        #expect(settings.customApplicationProfile(id: app.id) == app)
        #expect(settings.configuredBaseAction(for: .ok, trigger: .singleClick).applicationProfileID == app.id)
        #expect(!d.apply(to: settings, bundleID: nil, target: key))
    }

    @Test func deletingMappedApplicationAllowsReplacementWithoutMaskingOtherChanges() throws {
        let settings = fixture()
        let a = CustomApplicationProfile(displayName: "A", bundleIdentifier: "example.a", applicationPath: "")
        let b = CustomApplicationProfile(displayName: "B", bundleIdentifier: "example.b", applicationPath: "")
        settings.addCustomApplicationProfile(a)
        settings.addCustomApplicationProfile(b)
        var initial = try draft(.openCustomApplication, in: settings)
        initial.value.applicationProfileID = a.id
        #expect(initial.apply(to: settings, bundleID: nil, target: key))

        var replacement = try draft(.openCustomApplication, in: settings)
        var removed = replacement
        replacement.value.applicationProfileID = b.id
        #expect(settings.removeCustomApplicationProfile(id: a.id))
        removed.didRemoveApplication(a.id)
        #expect(removed.value.applicationProfileID == nil)
        #expect(!removed.hasChanges)
        removed.value.applicationProfileID = b.id
        replacement.didRemoveApplication(a.id)
        #expect(replacement.value.applicationProfileID == b.id)
        #expect(removed.apply(to: settings, bundleID: nil, target: key))
        #expect(!replacement.apply(to: settings, bundleID: nil, target: key))
    }

    @Test func deletingOnlyTheProposedApplicationRestoresTheSavedSelection() throws {
        let settings = fixture()
        let a = CustomApplicationProfile(displayName: "A", bundleIdentifier: "example.a", applicationPath: "")
        let b = CustomApplicationProfile(displayName: "B", bundleIdentifier: "example.b", applicationPath: "")
        settings.addCustomApplicationProfile(a)
        settings.addCustomApplicationProfile(b)
        let bundle = "example.editor"
        settings.addApplicationButtonProfile(bundleID: bundle, name: "Editor")
        var initial = try draft(.openCustomApplication, in: settings, bundle: bundle)
        initial.value.applicationProfileID = a.id
        #expect(initial.apply(to: settings, bundleID: bundle, target: key))
        var edit = try draft(.openCustomApplication, in: settings, bundle: bundle)
        edit.value.applicationProfileID = b.id
        #expect(settings.removeCustomApplicationProfile(id: b.id))
        edit.didRemoveApplication(b.id)
        #expect(edit.value.applicationProfileID == a.id)
        #expect(!edit.hasChanges)
        #expect(!edit.isPending)
    }

    @Test func clearingShortcutAlsoClearsDeliveryModeBeforeApply() throws {
        let settings = fixture()
        var edit = try draft(.customShortcut, in: settings)
        edit.value.shortcut = CustomKeyboardShortcut(keyCode: 9, modifierFlags: .command, keyLabel: "V")
        edit.value.shortcutDeliveryMode = .hidCompatible
        edit.clearShortcut()
        #expect(edit.value.shortcut == nil)
        #expect(edit.value.shortcutDeliveryMode == nil)
        #expect(!edit.hasChanges)
    }

    @Test func switchingRemotesResolvesOnlyAvailableKeysAndGestures() {
        let back = ShortcutEditingTarget(button: .back, trigger: .longPress)
        #expect(back.resolved(for: .chromecastVoiceRemote) == back)
        #expect(back.resolved(for: .g10sProBT) == ShortcutEditingTarget(button: .back, trigger: .singleClick))
        let youtube = ShortcutEditingTarget(button: .youtube, trigger: .doubleClick)
        #expect(youtube.resolved(for: .g10sProBT) == nil)
        #expect(key.resolved(for: .unknown) == nil)
    }

    @Test func passthroughAndSingleOnlyKeysBlockSecondaryWrites() throws {
        let settings = fixture()
        let target = ShortcutEditingTarget(button: .ok, trigger: .doubleClick)
        var d = try draft(.openURL, in: settings, target: target)
        d.value.urlString = "https://example.com"
        settings.setBaseBinding(.init(action: .directPassthrough, shortcut: nil), for: .ok,
                                trigger: .singleClick, profileID: d.profileID)
        #expect(!d.apply(to: settings, bundleID: nil, target: target))
        let g10 = fixture(.g10sProBT)
        let back = ShortcutEditingTarget(button: .back, trigger: .doubleClick)
        var other = try draft(.openURL, in: g10, target: back)
        other.value.urlString = "https://example.com"
        #expect(!other.apply(to: g10, bundleID: nil, target: back))
    }
}
