import AppKit
import SwiftUI
import Testing
@testable import RemoteBuddy

@Suite("Shortcut wheel")
@MainActor
struct ShortcutWheelTests {
    @Test func fixedSlotsAndPersistence() {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        #expect(ShortcutWheel.buttons == [.up, .mute, .right, .netflix, .down, .youtube, .left, .home])
        #expect(Set(settings.shortcutWheel.keys) == Set(ShortcutWheel.buttons))
        for action in [ButtonAction.openShortcutWheel, .directPassthrough, .repeatSingleClick] {
            settings.setWheelAction(.init(action: action, shortcut: nil), for: .up)
        }
        settings.setWheelAction(.init(action: .commandCopy, shortcut: nil), for: .ok)
        #expect(settings.shortcutWheel == ShortcutWheel.defaults)
        let id = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        settings.selectRemoteProfile(id)
        let base = settings.configuredBaseAction(for: .up, trigger: .singleClick)
        let target = ShortcutEditingTarget(button: .up, trigger: .singleClick, isWheel: true)
        var draft = MappingDraft(profileID: id, bundleID: nil, target: target,
                                 original: settings.wheelAction(for: .up), action: .openURL)
        draft.value.urlString = "https://example.com/"
        #expect(draft.apply(to: settings, bundleID: nil, target: target))
        #expect(!draft.apply(to: settings, bundleID: nil, target: target))
        #expect(settings.configuredBaseAction(for: .up, trigger: .singleClick) == base)
        #expect(AppSettings(defaults: defaults).wheelAction(for: .up).urlString == "https://example.com/")
    }

    @Test func onlyOwnerSelectsOnceAndReleaseIsConsumed() {
        _ = NSApplication.shared
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let localization = LocalizationStore(settings: settings)
        let controller = CommonPhraseController(store: CommonPhraseStore(defaults: defaults), frontmostProcessID: { 1 })
        defer { controller.close(reason: "test_cleanup") }
        var selections: [RemoteButton] = []
        for button in ShortcutWheel.buttons + [.back] {
            #expect(controller.openWheel(source: "a", localization: localization,
                                         labels: settings.wheelLabels(using: localization)) { selections.append($0) })
            #expect(!controller.handle(button, phase: .press, source: "b"))
            #expect(controller.claims(button, source: "a"))
            #expect(controller.handle(button, phase: .press, source: "a"))
            #expect(!controller.isVisible)
            #expect(controller.handle(button, phase: .press, source: "a"))
            #expect(controller.handle(button, phase: .release, source: "a"))
            #expect(!controller.claims(button, source: "a"))
        }
        #expect(selections == ShortcutWheel.buttons)
    }

    @Test func wheelOpenerAndTargetChanges() {
        _ = NSApplication.shared
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let localization = LocalizationStore(settings: settings)
        let model = BridgeAppModel(settings: settings)
        #expect(model.performInternalAction(.openShortcutWheel, source: "a"))
        #expect(model.commonPhrases.claims(.netflix, source: "a"))
        #expect(model.performInternalAction(.openShortcutWheel, source: "a"))
        #expect(!model.commonPhrases.isVisible)

        var pid: pid_t = 1
        let controller = CommonPhraseController(store: model.commonPhraseStore, frontmostProcessID: { pid })
        #expect(controller.openWheel(source: "a", localization: localization, labels: [:]) { _ in
            Issue.record("Action ran in a different application")
        })
        pid = 2
        #expect(controller.handle(.up, phase: .press, source: "a"))
        #expect(!controller.isVisible)
    }

    @Test func previewHasAllLabelsInBothLanguages() {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let localization = LocalizationStore(settings: settings)
        for language in [AppLanguage.simplifiedChinese, .english] {
            localization.select(language)
            let labels = settings.wheelLabels(using: localization)
            #expect(labels.count == 8)
            #expect(labels.values.allSatisfy { !$0.isEmpty })
            let view = ShortcutWheelView(labels: labels).environmentObject(localization)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 1
            #expect(renderer.cgImage?.width == Int(ShortcutWheelView.diameter))
        }
    }
}
