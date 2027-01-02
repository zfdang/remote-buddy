import AppKit
import SwiftUI
import Testing
@testable import RemoteBuddy

@Suite("Shortcut wheel")
@MainActor
struct ShortcutWheelTests {
    @Test func resetOnlyClearsSelectedWheelAfterReload() {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let ids = (0..<2).map { _ in settings.registerBluetoothRemote(identifier: UUID(), model: .t1Remote) }
        for id in ids {
            settings.selectRemoteProfile(id)
            settings.setWheelAction(.init(action: .commandUndo, shortcut: nil), for: .power)
        }
        settings.resetBindings()
        let reloaded = AppSettings(defaults: defaults)
        reloaded.selectRemoteProfile(ids[1])
        #expect(reloaded.selectedRemoteProfile?.wheelActions == ShortcutWheel.defaults(for: .t1Remote))
        #expect(reloaded.selectedRemoteProfile?.wheelOverrides == nil)
        reloaded.selectRemoteProfile(ids[0])
        #expect(reloaded.wheelAction(for: .power).action == .commandUndo)
    }

    @Test func fixedSlotsAndPersistence() {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let id = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        settings.selectRemoteProfile(id)
        #expect(Set(settings.selectedRemoteProfile?.wheelActions.keys.map { $0 } ?? []) == Set(ShortcutWheel.buttons(for: .chromecastVoiceRemote)))
        for action in [ButtonAction.openShortcutWheel, .directPassthrough, .repeatSingleClick] {
            settings.setWheelAction(.init(action: action, shortcut: nil), for: .up)
        }
        settings.setWheelAction(.init(action: .commandCopy, shortcut: nil), for: .back)
        #expect(settings.selectedRemoteProfile?.wheelActions == ShortcutWheel.defaults(for: .chromecastVoiceRemote))
        let base = settings.configuredBaseAction(for: .up, trigger: .singleClick)
        let target = ShortcutEditingTarget(button: .up, trigger: .singleClick, isWheel: true)
        for action in [ButtonAction.openShortcutWheel, .directPassthrough, .repeatSingleClick] {
            let invalid = MappingDraft(profileID: id, bundleID: nil, target: target,
                                       original: settings.wheelAction(for: .up), action: action)
            #expect(!invalid.apply(to: settings, bundleID: nil, target: target))
        }
        var draft = MappingDraft(profileID: id, bundleID: nil, target: target,
                                 original: settings.wheelAction(for: .up), action: .openURL)
        draft.value.urlString = "https://example.com/"
        #expect(draft.apply(to: settings, bundleID: nil, target: target))
        #expect(!draft.apply(to: settings, bundleID: nil, target: target))
        #expect(settings.configuredBaseAction(for: .up, trigger: .singleClick) == base)
        let second = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        settings.selectRemoteProfile(second)
        #expect(settings.wheelAction(for: .up).action == .volumeUp)
        #expect(!draft.apply(to: settings, bundleID: nil, target: target))
        settings.setWheelAction(.init(action: .commandCopy, shortcut: nil), for: .up)
        let reloaded = AppSettings(defaults: defaults)
        reloaded.selectRemoteProfile(id)
        #expect(reloaded.wheelAction(for: .up).urlString == "https://example.com/")
        reloaded.selectRemoteProfile(second)
        #expect(reloaded.wheelAction(for: .up).action == .commandCopy)
    }

    @Test(arguments: RemoteModel.allCases.filter { $0 != .unknown })
    func physicalKeysAndOverridesMatchModel(model: RemoteModel) {
        let corners: [RemoteButton] = switch model {
        case .chromecastVoiceRemote, .googleStreamerVoiceRemote: [.home, .youtube, .mute, .netflix]
        case .rc001, .rc003: [.home, .menu, .volumeUp, .volumeDown]
        case .g10sProBT: [.pageUp, .pageDown, .volumeUp, .volumeDown]
        case .googleTVG10: [.youtube, .netflix, .primeVideo, .googlePlay]
        case .t1Remote: [.mute, .power, .home, .menu]
        case .unknown: []
        }
        let buttons = ShortcutWheel.buttons(for: model)
        #expect(buttons.count == 9)
        #expect(buttons.last == .ok)
        let actions = ShortcutWheel.defaults(for: model)
        #expect(buttons.compactMap { actions[$0]?.action } == [
            .volumeUp, .appSwitcher, .brightnessDown, .commandQuit,
            .volumeDown, .openCommonPhrases, .brightnessUp, .openFinder, .openURL
        ])
        #expect(actions[.ok]?.urlString == "https://remote.zfdang.com")
        #expect([buttons[0], buttons[2], buttons[4], buttons[6]] == [.up, .right, .down, .left])
        #expect([buttons[7], buttons[5], buttons[1], buttons[3]] == corners)
        #expect(Set(buttons).count == 9)
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let id = settings.registerBluetoothRemote(identifier: UUID(), model: model)
        settings.selectRemoteProfile(id)
        for button in RemoteButton.allCases {
            let target = ShortcutEditingTarget(button: button, trigger: .singleClick, isWheel: true)
            #expect((target.resolved(for: model) != nil) == buttons.contains(button))
            settings.setWheelAction(.init(action: .commandUndo, shortcut: nil), for: button)
        }
        let reloaded = AppSettings(defaults: defaults)
        reloaded.selectRemoteProfile(id)
        let overrides = reloaded.selectedRemoteProfile?.wheelOverrides ?? [:]
        #expect(Set(overrides.keys) == Set(buttons.map(\.rawValue)))
        #expect(buttons.allSatisfy { reloaded.wheelAction(for: $0).action == .commandUndo })
    }

    @Test(arguments: RemoteModel.allCases.filter { $0 != .unknown })
    func onlyOwnerSelectsOnceAndReleaseIsConsumed(model: RemoteModel) {
        _ = NSApplication.shared
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let localization = LocalizationStore(settings: settings)
        let controller = CommonPhraseController(store: CommonPhraseStore(defaults: defaults), frontmostProcessID: { 1 })
        defer { controller.close(reason: "test_cleanup") }
        var selections: [RemoteButton] = []
        let buttons = ShortcutWheel.buttons(for: model)
        let labels = settings.wheelLabels(for: ShortcutWheel.defaults(for: model), using: localization)
        for button in buttons + [.back] {
            #expect(controller.openWheel(source: "a", model: model, localization: localization,
                                         labels: labels) { selections.append($0) })
            #expect(!controller.handle(button, phase: .press, source: "b"))
            #expect(controller.claims(button, source: "a"))
            #expect(controller.handle(button, phase: .press, source: "a"))
            #expect(!controller.isVisible)
            #expect(controller.handle(button, phase: .press, source: "a"))
            #expect(controller.handle(button, phase: .release, source: "a"))
            #expect(!controller.claims(button, source: "a"))
        }
        #expect(selections == buttons)
    }

    @Test func g9n9nOKOpensWheelThenOpensCenterURLOnce() {
        _ = NSApplication.shared
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        settings.onboardingStep = .complete
        settings.frontmostApplicationBundleIdentifier = { GoogleRemoteShared.defaultSafariBundleID }
        let id = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        settings.selectRemoteProfile(id)
        let model = BridgeAppModel(settings: settings, initialAudioDevices: [])
        model.commonPhrases = CommonPhraseController(store: model.commonPhraseStore, frontmostProcessID: { 1 })
        var opened: [String] = []
        model.actionURLOpener = { opened.append($0.absoluteString); return true }
        let monitor = model.makeHIDMonitor(profileID: id, targetFingerprint: "google", runtimePermissions: { true })
        monitor.onButtonPressed = { _, _, _ in (id, true) }
        monitor.connectSimulatedDevice(fingerprint: "google", profileID: id)
        defer {
            monitor.disconnectSimulatedDevice()
            model.commonPhrases.close(reason: "test_cleanup")
        }
        func tapOK() {
            for index: UInt8 in [7, 0] {
                monitor.handleSimulatedGoogleReport(reportID: 1, data: Data([1, index, 0]),
                                                    descriptor: G9N9NProtocol.indexedConsumerDescriptor)
            }
        }

        tapOK()
        #expect(model.commonPhrases.isVisible)
        #expect(opened.isEmpty)
        tapOK()
        #expect(!model.commonPhrases.isVisible)
        #expect(opened == ["https://remote.zfdang.com"])
        #expect(settings.configuredBaseAction(for: .ok, trigger: .singleClick).action == .openShortcutWheel)
    }

    @Test func wheelOpenerAndTargetChanges() {
        _ = NSApplication.shared
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let localization = LocalizationStore(settings: settings)
        let source = BridgeAppModel.commonPhraseHIDSource(
            settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        )
        let model = BridgeAppModel(settings: settings)
        #expect(!model.performInternalAction(.openShortcutWheel, source: "hid:unassigned"))
        #expect(model.performInternalAction(.openShortcutWheel, source: source))
        #expect(model.commonPhrases.claims(.netflix, source: source))
        #expect(model.performInternalAction(.openShortcutWheel, source: source))
        #expect(!model.commonPhrases.isVisible)

        var pid: pid_t = 1
        let controller = CommonPhraseController(store: model.commonPhraseStore, frontmostProcessID: { pid })
        #expect(controller.openWheel(source: "a", model: .chromecastVoiceRemote, localization: localization, labels: [:]) { _ in
            Issue.record("Action ran in a different application")
        })
        pid = 2
        #expect(controller.handle(.up, phase: .press, source: "a"))
        #expect(!controller.isVisible)
    }

    @Test func openingRemoteDeterminesWheelEvenWhenAnotherIsSelected() throws {
        _ = NSApplication.shared
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let first = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        let second = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        settings.selectRemoteProfile(first)
        settings.setWheelAction(.init(action: .openCommonPhrases, shortcut: nil), for: .up)
        settings.selectRemoteProfile(second)
        settings.setWheelAction(.init(action: .disabled, shortcut: nil), for: .up)
        let data = try JSONEncoder().encode(CommonPhraseArchive(
            entries: [CommonPhrase(id: "builtin-one", text: "OK", label: "OK")], bindings: [:]))
        let store = CommonPhraseStore(defaults: defaults, builtInData: data)
        let model = BridgeAppModel(settings: settings, commonPhraseStore: store)
        defer { model.commonPhrases.close(reason: "test_cleanup") }
        for id in [first, second] {
            let source = BridgeAppModel.commonPhraseHIDSource(id)
            #expect(model.performInternalAction(.openShortcutWheel, source: source))
            #expect(model.commonPhrases.handle(.up, phase: .press, source: source))
            #expect(model.commonPhrases.isVisible == (id == first))
            #expect(model.commonPhrases.handle(.up, phase: .release, source: source))
        }
    }

    @Test(arguments: RemoteModel.allCases.filter { $0 != .unknown })
    func previewHasAllLabelsInBothLanguages(model: RemoteModel) {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let localization = LocalizationStore(settings: settings)
        for language in [AppLanguage.simplifiedChinese, .english] {
            localization.select(language)
            let labels = settings.wheelLabels(for: ShortcutWheel.defaults(for: model), using: localization)
            #expect(labels.count == 9)
            #expect(labels[.ok] == "remote.zfdang.com")
            #expect(labels.values.allSatisfy { !$0.isEmpty })
            let view = ShortcutWheelView(buttons: ShortcutWheel.buttons(for: model), labels: labels)
                .environmentObject(localization)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 1
            #expect(renderer.cgImage?.width == Int(ShortcutWheelView.diameter))
            let editor = ShortcutWheelView(buttons: ShortcutWheel.buttons(for: model), labels: labels,
                                           selected: .ok, size: 316, onSelect: { _ in })
                .environmentObject(localization)
            let preview = ImageRenderer(content: editor)
            #expect(preview.cgImage?.width == 316)
        }
    }

    @Test func centerShortcutDoesNotReplaceTheWheelOpener() {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let id = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        settings.selectRemoteProfile(id)
        let target = ShortcutEditingTarget(button: .ok, trigger: .singleClick, isWheel: true)
        let original = settings.wheelAction(for: .ok)
        var draft = MappingDraft(profileID: id, bundleID: nil, target: target,
                                 original: original, action: .customShortcut)
        let shortcut = CustomKeyboardShortcut(keyCode: 9, modifierFlags: .command, keyLabel: "V")
        draft.value.shortcut = shortcut
        #expect(draft.apply(to: settings, bundleID: nil, target: target))

        let reloaded = AppSettings(defaults: defaults)
        reloaded.selectRemoteProfile(id)
        #expect(reloaded.wheelAction(for: .ok).shortcut == shortcut)
        #expect(reloaded.configuredBaseAction(for: .ok, trigger: .singleClick).action == .openShortcutWheel)
        reloaded.setWheelAction(original, for: .ok)
        #expect(reloaded.selectedRemoteProfile?.wheelOverrides == nil)
    }

    @Test func wheelDraftIgnoresApplicationScope() {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let id = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        settings.selectRemoteProfile(id)
        let target = ShortcutEditingTarget(button: .up, trigger: .singleClick, isWheel: true)
        var draft = MappingDraft(
            profileID: id,
            bundleID: "com.example.NonExistentApp",
            target: target,
            original: settings.wheelAction(for: .up),
            action: .openURL
        )
        #expect(draft.bundleID == nil)
        draft.value.urlString = "https://example.com/wheel"
        #expect(draft.apply(to: settings, bundleID: "com.example.OtherApp", target: target))
        #expect(settings.wheelAction(for: .up).urlString == "https://example.com/wheel")
    }

    @Test func customApplicationRemovalPreservesWheelDraftEditing() {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let id = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        settings.selectRemoteProfile(id)
        let appA = CustomApplicationProfile(displayName: "A", bundleIdentifier: "example.a", applicationPath: "")
        let appB = CustomApplicationProfile(displayName: "B", bundleIdentifier: "example.b", applicationPath: "")
        settings.addCustomApplicationProfile(appA)
        settings.addCustomApplicationProfile(appB)

        let target = ShortcutEditingTarget(button: .up, trigger: .singleClick, isWheel: true)
        settings.setWheelAction(
            ConfiguredButtonAction(action: .openCustomApplication, shortcut: nil, applicationProfileID: appA.id),
            for: .up
        )
        #expect(settings.customApplicationProfileReferenceCount(id: appA.id) == 1)

        var draft = MappingDraft(
            profileID: id,
            bundleID: nil,
            target: target,
            original: settings.wheelAction(for: .up),
            action: .openCustomApplication
        )
        #expect(settings.removeCustomApplicationProfile(id: appA.id))
        draft.didRemoveApplication(appA.id)

        #expect(settings.customApplicationProfileReferenceCount(id: appA.id) == 0)
        #expect(settings.wheelAction(for: .up).action == .openCustomApplication)
        #expect(settings.wheelAction(for: .up).applicationProfileID == nil)

        draft.value.applicationProfileID = appB.id
        #expect(draft.apply(to: settings, bundleID: nil, target: target))
        #expect(settings.wheelAction(for: .up).applicationProfileID == appB.id)
    }

    @Test func wheelAppSwitcherUsesTheSameHeldSessionAsHomeButton() {
        _ = NSApplication.shared
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        settings.onboardingStep = .complete
        settings.frontmostApplicationBundleIdentifier = { GoogleRemoteShared.defaultSafariBundleID }
        let id = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        settings.selectRemoteProfile(id)
        settings.setWheelAction(.init(action: .appSwitcher, shortcut: nil), for: .mute)

        let clock = ControlledTestScheduler()
        var events: [(code: CGKeyCode, down: Bool, flags: CGEventFlags)] = []
        let coordinator = HIDAppSwitcherCoordinator(
            session: KeyboardInjector.AppSwitcherSession(
                hardwareFlags: { [] },
                keyStatePoster: { code, down, flags, _ in
                    events.append((code, down, flags))
                    return true
                },
                scheduleRelease: clock.voiceSchedule
            ),
            scheduler: clock,
            frontmostBundleIdentifier: { "com.apple.Safari" },
            queryHUD: { $0(true) },
            diagnosticLogger: { _ in }
        )
        let model = BridgeAppModel(
            settings: settings,
            initialAudioDevices: [],
            permissionSnapshotProvider: {
                HIDPermissionSnapshot(inputMonitoringGranted: true, accessibilityGranted: true)
            }
        )
        model.appSwitcherCoordinator = coordinator
        model.commonPhrases = CommonPhraseController(store: model.commonPhraseStore, frontmostProcessID: { 1 })
        let source = BridgeAppModel.commonPhraseHIDSource(id)
        defer {
            coordinator.cancelAll()
            model.commonPhrases.close(reason: "test_cleanup")
        }

        #expect(model.performInternalAction(.openShortcutWheel, source: source))
        #expect(model.commonPhrases.isVisible)
        #expect(model.commonPhrases.handle(.mute, phase: .press, source: source))
        #expect(!model.commonPhrases.isVisible)
        #expect(coordinator.isActive)
        #expect(events.contains { $0.code == KeyboardInjector.leftCommandKeyCode && $0.down })

        // A one-shot Command+Tab would auto-confirm at 1s; the shared session stays open.
        clock.advance(to: 1_000)
        #expect(coordinator.isActive)
        events.removeAll()
        #expect(coordinator.handleControlPress(.right, owner: UUID()))
        #expect(events.contains { $0.code == 124 && $0.down })
        #expect(coordinator.handleControlPress(.ok, owner: UUID()))
        #expect(!coordinator.isActive)
        #expect(settings.configuredBaseAction(for: .ok, trigger: .singleClick).action == .openShortcutWheel)
    }

    @Test func configuredAppSwitcherActionsAlwaysUseTheSharedCoordinator() {
        _ = NSApplication.shared
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let model = BridgeAppModel(settings: settings, initialAudioDevices: [])
        let clock = ControlledTestScheduler()
        let coordinator = HIDAppSwitcherCoordinator(
            session: KeyboardInjector.AppSwitcherSession(
                hardwareFlags: { [] },
                keyStatePoster: { _, _, _, _ in true },
                scheduleRelease: clock.voiceSchedule
            ),
            scheduler: clock,
            queryHUD: { $0(true) },
            diagnosticLogger: { _ in }
        )
        model.appSwitcherCoordinator = coordinator
        defer { coordinator.cancelAll() }

        #expect(model.performExternalConfiguredAction(
            ConfiguredButtonAction(action: .appSwitcher, shortcut: nil),
            accessibilityTrusted: { true },
            secureInputEnabled: { false }
        ))
        #expect(coordinator.isActive)
        clock.advance(to: 1_000)
        #expect(coordinator.isActive)
        coordinator.cancelAll()
        #expect(!coordinator.isActive)

        #expect(!model.performExternalConfiguredAction(
            ConfiguredButtonAction(action: .appSwitcher, shortcut: nil),
            accessibilityTrusted: { false },
            secureInputEnabled: { false }
        ))
        #expect(!coordinator.isActive)

        var intercepted: [ButtonAction] = []
        #expect(model.performExternalConfiguredAction(
            ConfiguredButtonAction(action: .appSwitcher, shortcut: nil),
            accessibilityTrusted: { true },
            secureInputEnabled: { false },
            sender: { configured, _ in
                intercepted.append(configured.action)
                return true
            }
        ))
        #expect(intercepted.isEmpty)
        #expect(coordinator.isActive)
        coordinator.cancelAll()
    }

    @Test func configuredAppSwitcherPreservesExistingOwnerWhenSourceHasNoOwner() {
        let clock = ControlledTestScheduler()
        let coordinator = HIDAppSwitcherCoordinator(
            session: KeyboardInjector.AppSwitcherSession(
                hardwareFlags: { [] },
                keyStatePoster: { _, _, _, _ in true },
                scheduleRelease: clock.voiceSchedule
            ),
            scheduler: clock,
            queryHUD: { $0(true) },
            diagnosticLogger: { _ in }
        )
        defer { coordinator.cancelAll() }
        let owner = UUID()
        #expect(coordinator.trigger(for: .home, trigger: .singleClick, owner: owner))
        #expect(coordinator.isOwned(by: owner))
        #expect(coordinator.trigger(source: "configured_action", owner: nil))
        #expect(coordinator.isOwned(by: owner))
    }

    @Test func wheelAppSwitcherSessionCancelsOnOwningMonitorDisconnect() {
        _ = NSApplication.shared
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        settings.onboardingStep = .complete
        settings.frontmostApplicationBundleIdentifier = { GoogleRemoteShared.defaultSafariBundleID }
        let primaryID = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        let secondaryID = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        settings.selectRemoteProfile(primaryID)
        settings.setWheelAction(.init(action: .appSwitcher, shortcut: nil), for: .ok)

        let clock = ControlledTestScheduler()
        let coordinator = HIDAppSwitcherCoordinator(
            session: KeyboardInjector.AppSwitcherSession(
                hardwareFlags: { [] },
                keyStatePoster: { _, _, _, _ in true },
                scheduleRelease: clock.voiceSchedule
            ),
            scheduler: clock,
            frontmostBundleIdentifier: { "com.apple.Safari" },
            queryHUD: { $0(true) },
            diagnosticLogger: { _ in }
        )
        let model = BridgeAppModel(
            settings: settings,
            initialAudioDevices: [],
            permissionSnapshotProvider: {
                HIDPermissionSnapshot(inputMonitoringGranted: true, accessibilityGranted: true)
            }
        )
        model.appSwitcherCoordinator = coordinator
        model.commonPhrases = CommonPhraseController(store: model.commonPhraseStore, frontmostProcessID: { 1 })

        let primaryMonitor = model.makeHIDMonitor(profileID: primaryID, targetFingerprint: "google-a", runtimePermissions: { true })
        primaryMonitor.onButtonPressed = { _, _, _ in (primaryID, true) }
        primaryMonitor.connectSimulatedDevice(fingerprint: "google-a", profileID: primaryID)

        let secondaryMonitor = model.makeHIDMonitor(profileID: secondaryID, targetFingerprint: "google-b", runtimePermissions: { true })
        secondaryMonitor.onButtonPressed = { _, _, _ in (secondaryID, true) }
        secondaryMonitor.connectSimulatedDevice(fingerprint: "google-b", profileID: secondaryID)

        defer {
            primaryMonitor.disconnectSimulatedDevice()
            secondaryMonitor.disconnectSimulatedDevice()
            coordinator.cancelAll()
            model.commonPhrases.close(reason: "test_cleanup")
        }

        func tapOK(on monitor: HIDRemoteMonitor, source: String = "simulated", origin: HIDReportOrigin? = nil) {
            for index: UInt8 in [7, 0] {
                let data = origin == .btleServerLog ? Data([index, 0]) : Data([1, index, 0])
                monitor.handleSimulatedGoogleReport(
                    reportID: 1,
                    data: data,
                    descriptor: G9N9NProtocol.indexedConsumerDescriptor,
                    source: source,
                    origin: origin
                )
            }
        }

        // First OK opens the wheel; second OK triggers the wheel's .appSwitcher slot.
        tapOK(on: primaryMonitor)
        #expect(model.commonPhrases.isVisible)
        tapOK(on: primaryMonitor)
        #expect(!model.commonPhrases.isVisible)
        #expect(coordinator.isActive)
        #expect(coordinator.isOwned(by: primaryMonitor.switcherOwnerToken))

        // Disconnecting an unrelated second remote must not cancel the session.
        secondaryMonitor.disconnectSimulatedDevice()
        #expect(coordinator.isActive)

        // Disconnecting the owning remote must cancel the held session.
        primaryMonitor.disconnectSimulatedDevice()
        #expect(!coordinator.isActive)

        // Reconnect in BTLE-log mode and verify wheel trigger is cancelled by cancelBTLEServerLogInteractions().
        settings.setHIDInputMode(.bluetoothLogRecovery, for: primaryID)
        primaryMonitor.connectSimulatedDevice(fingerprint: "google-a", profileID: primaryID)
        tapOK(on: primaryMonitor, source: "btle_log", origin: .btleServerLog)
        #expect(model.commonPhrases.isVisible)
        tapOK(on: primaryMonitor, source: "btle_log", origin: .btleServerLog)
        #expect(coordinator.isActive)
        #expect(coordinator.isOwned(by: primaryMonitor.switcherOwnerToken))
        primaryMonitor.cancelBTLEServerLogInteractions()
        #expect(!coordinator.isActive)
    }
}
