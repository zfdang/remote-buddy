import AppKit
import CoreGraphics
import Foundation
import os
import Testing
@testable import RemoteBuddy

@Suite("Button action catalog, labels and preset applications")
struct ButtonActionCatalogTests {
    @MainActor
    @Test func allActionsAndPresetApplicationsResolveLocalizedNamesInBothLanguages() throws {
        let defaults = EphemeralUserDefaults()
        let store = LocalizationStore(settings: AppSettings(defaults: defaults))

        for language in [AppLanguage.english, .simplifiedChinese] {
            store.select(language)
            for action in ButtonAction.allCases {
                let name = action.displayName(using: store)
                #expect(!name.isEmpty, "Empty displayName for \(action) in \(language)")
                #expect(!name.hasPrefix("action."), "Unresolved key \(name) for \(action) in \(language)")
            }
            for application in PresetApplication.allCases {
                let name = application.displayName(using: store)
                #expect(!name.isEmpty, "Empty displayName for \(application) in \(language)")
                #expect(!name.hasPrefix("application."), "Unresolved key \(name) for \(application) in \(language)")
            }
            for shortKey in ["action.brightness_up_short", "action.brightness_down_short"] {
                let text = store.text(shortKey)
                #expect(text != shortKey, "Unresolved short key \(shortKey) in \(language)")
            }
        }
    }

    @MainActor
    @Test func shortcutActionsExposeDescriptiveNamesAndShortcutLabels() throws {
        let defaults = EphemeralUserDefaults()
        let store = LocalizationStore(settings: AppSettings(defaults: defaults))

        store.select(.simplifiedChinese)
        #expect(ButtonAction.appSwitcher.displayName(using: store) == "切换应用")
        #expect(ButtonAction.appSwitcher.shortcutDisplayLabel == "⌘Tab")
        #expect(ButtonAction.appSwitcher.detailedDisplayName(using: store) == "切换应用 (⌘Tab)")
        #expect(ButtonAction.missionControl.detailedDisplayName(using: store) == "调度中心 (⌃↑)")
        #expect(ButtonAction.notificationCenter.detailedDisplayName(using: store) == "通知中心 (fn N)")
        #expect(ButtonAction.showDesktop.detailedDisplayName(using: store) == "显示桌面 (fn F11)")
        #expect(ButtonAction.spotlight.detailedDisplayName(using: store) == "聚焦搜索 (⌘Space)")
        #expect(ButtonAction.spaceLeft.detailedDisplayName(using: store) == "上一桌面 (⌃←)")
        #expect(ButtonAction.spaceRight.detailedDisplayName(using: store) == "下一桌面 (⌃→)")
        #expect(ButtonAction.lockScreen.detailedDisplayName(using: store) == "锁定屏幕 (⌃⌘Q)")
        #expect(ButtonAction.screenshot.detailedDisplayName(using: store) == "截屏 (⇧⌘5)")
        #expect(ButtonAction.commandCopy.detailedDisplayName(using: store) == "复制 (⌘C)")
        #expect(ButtonAction.commandRefresh.detailedDisplayName(using: store) == "刷新 (⌘R)")
        #expect(ButtonAction.commandMinimize.detailedDisplayName(using: store) == "最小化窗口 (⌘M)")
        #expect(ButtonAction.space.detailedDisplayName(using: store) == "空格 (Space)")
        #expect(ButtonAction.tab.detailedDisplayName(using: store) == "切换焦点 (⇥)")

        store.select(.english)
        #expect(ButtonAction.appSwitcher.detailedDisplayName(using: store) == "App Switcher (⌘Tab)")
        #expect(ButtonAction.missionControl.detailedDisplayName(using: store) == "Mission Control (⌃↑)")
        #expect(ButtonAction.notificationCenter.detailedDisplayName(using: store) == "Notification Center (fn N)")
        #expect(ButtonAction.commandCopy.detailedDisplayName(using: store) == "Copy (⌘C)")
        #expect(ButtonAction.commandRefresh.detailedDisplayName(using: store) == "Reload (⌘R)")
        #expect(ButtonAction.commandMinimize.detailedDisplayName(using: store) == "Minimize Window (⌘M)")

        // Non-shortcut actions should not display a shortcut badge
        #expect(ButtonAction.scrollUp.shortcutDisplayLabel == nil)
        #expect(ButtonAction.volumeUp.shortcutDisplayLabel == nil)
        #expect(ButtonAction.brightnessUp.shortcutDisplayLabel == nil)
        #expect(ButtonAction.openWorkBuddy.shortcutDisplayLabel == nil)
    }

    @Test func newBasicKeysAndBrightnessMediaKeysInjectExpectedEvents() {
        var keys: [(CGKeyCode, CGEventFlags)] = []
        #expect(KeyboardInjector.send(.space, accessibilityTrusted: { true }, secureInputEnabled: { false },
            keyPoster: { keys.append(($0, $1)) }))
        #expect(KeyboardInjector.send(.tab, accessibilityTrusted: { true }, secureInputEnabled: { false },
            keyPoster: { keys.append(($0, $1)) }))
        #expect(keys.count == 2)
        #expect(keys[0].0 == 49 && keys[0].1.isEmpty)
        #expect(keys[1].0 == 48 && keys[1].1.isEmpty)

        var mediaKeys: [Int32] = []
        #expect(KeyboardInjector.send(.brightnessUp, accessibilityTrusted: { true }, secureInputEnabled: { false },
            systemKeyPoster: { mediaKeys.append($0) }))
        #expect(KeyboardInjector.send(.brightnessDown, accessibilityTrusted: { true }, secureInputEnabled: { false },
            systemKeyPoster: { mediaKeys.append($0) }))
        #expect(mediaKeys == [2, 3])
    }

    @Test func secureInputPolicyClassifiesNewActionsCorrectly() {
        #expect(ButtonAction.space.requiresNonSecureInput == true)
        #expect(ButtonAction.tab.requiresNonSecureInput == true)
        #expect(ButtonAction.commandMinimize.category == .basicKeys)
        for action: ButtonAction in [
            .commandRefresh, .commandMinimize, .missionControl, .notificationCenter, .spotlight, .spaceLeft, .spaceRight,
            .lockScreen, .screenshot, .brightnessUp, .brightnessDown,
            .openDeepSeekHarness, .openWorkBuddy, .openChatGPT, .openVSCode,
            .openGhostty, .openITerm2, .openTerminal, .openFeishu, .openDingTalk,
            .openAppleMusic, .openSpotify, .openFinder,
        ] {
            #expect(action.requiresNonSecureInput == false, "\(action) should not require non-secure input")
        }
        for action in ButtonAction.allCases {
            if action.presetApplication != nil {
                #expect(action.category == .applications)
                #expect(action.requiresNonSecureInput == false)
            } else {
                _ = action.category
            }
        }
    }

    @Test func presetApplicationsSupportAlternateBundleIdentifiersAndNewEntries() {
        #expect(PresetApplication.deepSeekHarness.bundleIdentifier == "com.deepseek.dsh")
        #expect(PresetApplication.workBuddy.bundleIdentifier == "com.tencent.workbuddy.mac")
        #expect(PresetApplication.workBuddy.isInstalled(in: ["com.tencent.workbuddy.mac"]))
        #expect(PresetApplication.workBuddy.isInstalled(in: ["com.workbuddy.workbuddy"]))
        #expect(PresetApplication.workBuddy.isInstalled(in: ["com.workbuddy.workbuddy-ai"]))
        #expect(PresetApplication.feishu.isInstalled(in: ["com.bytedance.macos.feishu"]))
        #expect(PresetApplication.feishu.isInstalled(in: ["com.electron.lark"]))
        #expect(PresetApplication.dingTalk.isInstalled(in: ["5ZSL2CJU2T.com.dingtalk.mac"]))
        #expect(PresetApplication.dingTalk.isInstalled(in: ["com.alibaba.DingTalkMac"]))

        let installed: Set<String> = [
            "com.deepseek.dsh",
            "com.workbuddy.workbuddy-ai",
            "com.bytedance.macos.feishu",
        ]
        let picker = ButtonAction.pickerActions(installedBundleIdentifiers: installed, current: .disabled)
        #expect(picker.contains(.openDeepSeekHarness))
        #expect(picker.contains(.openWorkBuddy))
        #expect(picker.contains(.openFeishu))
        #expect(!picker.contains(.openSpotify))

        nonisolated(unsafe) var openedURL: URL?
        KeyboardInjector.open(
            .workBuddy,
            focusRequestID: 1,
            applicationURL: { bundleID in
                bundleID == "com.workbuddy.workbuddy-ai" ? URL(fileURLWithPath: "/Applications/WorkBuddy AI.app") : nil
            },
            applicationOpener: { url, _, completion in
                openedURL = url
                completion(123, nil)
            },
            applicationFocuser: { _, _, _, _ in }
        )
        #expect(openedURL == URL(fileURLWithPath: "/Applications/WorkBuddy AI.app"))
    }

    @Test @MainActor func remoteActionOpensCustomAppFromSavedPathBeforeLaunchServicesRegistration() throws {
        let bundleID = "com.example.remote-buddy-test.\(UUID().uuidString.lowercased())"
        let defaults = EphemeralUserDefaults()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(bundleID, isDirectory: true)
        let app = directory.appendingPathComponent("Custom.app", isDirectory: true)
        let contents = app.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let info = ["CFBundleIdentifier": bundleID, "CFBundlePackageType": "APPL"]
        let plist = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try plist.write(to: contents.appendingPathComponent("Info.plist"))
        #expect(NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) == nil)

        let settings = AppSettings(defaults: defaults)
        let profileID = settings.addCustomApplicationProfile(.init(displayName: "Custom",
            bundleIdentifier: bundleID, applicationPath: app.path))
        let model = BridgeAppModel(settings: settings, initialAudioDevices: [])
        let openedPath = OSAllocatedUnfairLock(initialState: Optional<String>.none)
        #expect(model.performExternalConfiguredAction(
            .init(action: .openCustomApplication, shortcut: nil, applicationProfileID: profileID),
            customApplicationOpener: { url, _, completion in
                openedPath.withLock { $0 = url.path }
                completion(nil, nil)
            }
        ))
        #expect(openedPath.withLock { $0 } == app.path)
    }

    @Test @MainActor func openURLActionValidatesPersistsAndOpensWithoutAccessibility() throws {
        #expect(ButtonAction.openURL.category == .custom)
        #expect(ButtonAction.openURL.requiresNonSecureInput == false)

        #expect(CustomActionURLPolicy.validatedURL(from: " https://remote.zfdang.com ")?.absoluteString == "https://remote.zfdang.com")
        #expect(CustomActionURLPolicy.validatedURL(from: "shortcuts://")?.absoluteString == "shortcuts://")
        #expect(CustomActionURLPolicy.validatedURL(from: "shortcuts://run-shortcut?name=Morning Brief") != nil)
        #expect(CustomActionURLPolicy.validatedURL(from: "shortcuts://run-shortcut?name=早安工作流") != nil)
        #expect(CustomActionURLPolicy.summaryLabel(for: "https://remote.zfdang.com/docs") == "remote.zfdang.com")
        #expect(CustomActionURLPolicy.summaryLabel(for: "shortcuts://run-shortcut?name=早安") == "shortcuts: 早安")

        for unsafeOrInvalid in [nil, "", "   ", "https://", "http://", "shortcuts://run-shortcut?name=", "file:///etc/passwd", "javascript:alert(1)", "data:text/html,test", "not a url"] {
            #expect(CustomActionURLPolicy.validatedURL(from: unsafeOrInvalid) == nil)
        }

        var launchedURLs: [URL] = []
        #expect(KeyboardInjector.send(
            .openURL,
            urlString: "shortcuts://run-shortcut?name=Test%20Flow",
            urlOpener: {
                launchedURLs.append($0)
                return true
            },
            accessibilityTrusted: { false }
        ))
        #expect(launchedURLs == [URL(string: "shortcuts://run-shortcut?name=Test%20Flow")!])

        #expect(!KeyboardInjector.send(
            .openURL,
            urlString: "file:///bin/sh",
            urlOpener: {
                launchedURLs.append($0)
                return true
            },
            accessibilityTrusted: { true }
        ))
        #expect(launchedURLs.count == 1)

        // Verify per-remote & secondary-trigger URL persistence across reload.
        let defaults = EphemeralUserDefaults()

        let settings = AppSettings(defaults: defaults)
        let profileID = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        settings.selectRemoteProfile(profileID)
        settings.setBaseBinding(
            ConfiguredButtonAction(action: .openURL, shortcut: nil, urlString: "https://example.com"),
            for: .home,
            trigger: .singleClick,
            profileID: profileID
        )
        settings.setBaseBinding(
            ConfiguredButtonAction(action: .openURL, shortcut: nil, urlString: "shortcuts://run-shortcut?name=Combo"),
            for: .home,
            trigger: .doubleClick,
            profileID: profileID
        )

        let reloaded = AppSettings(defaults: defaults)
        let single = reloaded.configuredAction(for: .home, trigger: .singleClick)
        let double = reloaded.configuredAction(for: .home, trigger: .doubleClick)
        #expect(single.action == .openURL)
        #expect(single.urlString == "https://example.com")
        #expect(double.action == .openURL)
        #expect(double.urlString == "shortcuts://run-shortcut?name=Combo")
    }

    @Test @MainActor func runScriptActionValidatesPersistsAndSkipsAccessibility() throws {
        #expect(ButtonAction.runScript.category == .custom)
        #expect(ButtonAction.runScript.requiresNonSecureInput == false)
        #expect(ButtonAction.runScript.requiresAccessibilityForAction == false)
        #expect(ConfiguredButtonAction(action: .runScript, shortcut: nil, scriptPath: "/tmp/x.sh")
            .showsActionSuccessFeedback == false)

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("remote-buddy-run-script-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let scriptURL = directory.appendingPathComponent("ok.sh")
        try "#!/bin/sh\nexit 0\n".write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)
        let entryURL = directory.appendingPathComponent("run.sh")
        try "#!/bin/sh\nexit 0\n".write(to: entryURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: entryURL.path)

        #expect(CustomScriptPathPolicy.validatedPath(from: " \(scriptURL.path) ") == scriptURL.path)
        #expect(CustomScriptPathPolicy.summaryLabel(for: scriptURL.path) == "ok.sh")
        #expect(CustomScriptPathPolicy.validatedPath(from: "relative/path.sh") == nil)
        #expect(CustomScriptPathPolicy.validatedPath(from: directory.path) == directory.path)
        #expect(CustomScriptPathPolicy.resolvedExecutable(from: directory.path)?.executable == entryURL.path)
        #expect(CustomScriptPathPolicy.validatedPath(from: nil) == nil)

        var completed: [ScriptCommandResult] = []
        #expect(KeyboardInjector.send(
            .runScript,
            scriptPath: scriptURL.path,
            scriptRunner: { path, completion in
                #expect(path == scriptURL.path)
                completion(.success)
                return true
            },
            scriptCompletion: { completed.append($0) },
            accessibilityTrusted: { false }
        ))
        #expect(completed == [.success])

        #expect(!KeyboardInjector.send(
            .runScript,
            scriptPath: "/tmp/does-not-exist-\(UUID().uuidString).sh",
            accessibilityTrusted: { true }
        ))

        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let profileID = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        settings.selectRemoteProfile(profileID)
        settings.setBaseBinding(
            ConfiguredButtonAction(action: .runScript, shortcut: nil, scriptPath: scriptURL.path),
            for: .input,
            trigger: .singleClick,
            profileID: profileID
        )
        settings.setBaseBinding(
            ConfiguredButtonAction(action: .runScript, shortcut: nil, scriptPath: "~/scripts/backup.sh"),
            for: .input,
            trigger: .doubleClick,
            profileID: profileID
        )

        let reloaded = AppSettings(defaults: defaults)
        let single = reloaded.configuredAction(for: .input, trigger: .singleClick)
        let double = reloaded.configuredAction(for: .input, trigger: .doubleClick)
        #expect(single.action == .runScript)
        #expect(single.scriptPath == scriptURL.path)
        #expect(double.action == .runScript)
        #expect(double.scriptPath == "~/scripts/backup.sh")
        #expect(single.normalizedForAction().urlString == nil)
        #expect(ConfiguredButtonAction(action: .runScript, shortcut: nil, urlString: "https://x", scriptPath: scriptURL.path)
            .normalizedForAction().urlString == nil)
    }
}
