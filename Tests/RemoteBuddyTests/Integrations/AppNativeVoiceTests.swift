import AppKit
import Foundation
import Testing
@testable import RemoteBuddy

@Suite("App native voice integration")
@MainActor
struct AppNativeVoiceTests {
    private func makeModel(
        defaults: UserDefaults = EphemeralUserDefaults()
    ) -> (BridgeAppModel, AppSettings) {
        let settings = AppSettings(defaults: defaults)
        settings.setOnboardingVoiceTool(.weixin)
        settings.voiceKeyMode = .function
        settings.voiceTapModeEnabled = false
        let model = BridgeAppModel(settings: settings, initialAudioDevices: [])
        return (model, settings)
    }

    @Test func catalogPresetsAndUnifiedChatGPTCodexBundleMatching() {
        #expect(ApplicationIntegration.matching("com.openai.codex") == .chatGPT)
        #expect(ApplicationIntegration.matching("com.openai.chat") == .chatGPT)
        let chatGPTDef = AppIntegrationCatalog.definition(for: ApplicationIntegration.chatGPT)
        #expect(chatGPTDef.foregroundBundleIdentifiers == ["com.openai.codex", "com.openai.chat"])
        #expect(chatGPTDef.launchBundleIdentifiers == ["com.openai.chat", "com.openai.codex"])

        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let antigravity = settings.nativeVoiceConfiguration(for: .antigravity)
        #expect(!antigravity.isEnabled)
        #expect(antigravity.shortcut?.keyCode == 46)
        #expect(antigravity.shortcut?.modifierFlags == [.control])
        #expect(antigravity.gestureMode == .toggle)

        let chatGPT = settings.nativeVoiceConfiguration(for: .chatGPT)
        #expect(!chatGPT.isEnabled)
        #expect(chatGPT.shortcut?.keyCode == 2)
        #expect(chatGPT.shortcut?.modifierFlags == [.command, .shift])
        #expect(chatGPT.gestureMode == .toggle)

        let workBuddy = settings.nativeVoiceConfiguration(for: .workBuddy)
        #expect(!workBuddy.isEnabled)
        #expect(workBuddy.shortcut?.keyCode == 2)
        #expect(workBuddy.shortcut?.modifierFlags == [.command])
        #expect(workBuddy.gestureMode == .toggle)

        // All catalog apps default to focus ON (.builtIn) and native voice OFF.
        let catalogEntries = settings.applicationIntegrationEntries()
        #expect(catalogEntries.allSatisfy { $0.focusMode == .builtIn })
        #expect(catalogEntries.allSatisfy { !$0.nativeVoice.isEnabled })

        // Newly added user apps default to focus ON (.custom, awaiting recording) and native voice OFF.
        let newUserApp = CustomApplicationIntegration(
            displayName: "Notes",
            bundleIdentifier: "com.example.notes",
            applicationPath: "/Applications/Notes.app"
        )
        #expect(newUserApp.focusMode == .custom)
        #expect(newUserApp.target == nil)
        #expect(!newUserApp.isFocusActive)
        #expect(!newUserApp.nativeVoice.isEnabled)
        settings.addCustomApplicationIntegration(newUserApp)
        #expect(settings.activeApplicationIntegrationTarget(for: "com.example.notes") == nil)
    }

    @Test func unifiedFocusAndNativeVoicePersistIndependentlyAcrossCatalogAndUserApps() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)

        let antigravityID = AppIntegrationEntry.catalogID(for: .antigravity)
        let customTarget = CustomIntegrationInputTarget.windowCoordinate(
            CustomIntegrationCoordinateTarget(
                horizontalRatio: 0.5,
                verticalRatio: 0.88,
                bottomInset: 44,
                minimumWindowWidth: 200,
                minimumWindowHeight: 160
            )
        )
        #expect(settings.saveRecordedCustomFocusTarget(customTarget, for: antigravityID))
        settings.setApplicationFocusMode(.off, for: antigravityID)

        var antigravityVoice = settings.nativeVoiceConfiguration(for: .antigravity)
        antigravityVoice.isEnabled = true
        settings.setApplicationNativeVoice(antigravityVoice, for: antigravityID)

        let userUUID = try #require(
            settings.addCustomApplicationIntegration(
                CustomApplicationIntegration(
                    displayName: "Voice Notes",
                    bundleIdentifier: "com.example.voicenotes",
                    applicationPath: "/Applications/VoiceNotes.app",
                    focusMode: .off,
                    target: nil,
                    nativeVoice: AppNativeVoiceConfiguration(
                        isEnabled: true,
                        shortcut: CustomKeyboardShortcut(keyCode: 46, modifierFlags: [.command], keyLabel: "M"),
                        gestureMode: .hold
                    )
                )
            )
        )

        let reloaded = AppSettings(defaults: defaults)
        let reloadedAntigravity = try #require(reloaded.applicationIntegrationEntry(id: antigravityID))
        #expect(reloadedAntigravity.focusMode == .off)
        #expect(reloadedAntigravity.customFocusTarget == customTarget)
        #expect(reloadedAntigravity.nativeVoice.isEnabled == true)
        #expect(reloadedAntigravity.nativeVoice.usesToggleShortcut == true)
        #expect(reloaded.activeApplicationIntegrationTarget(for: "com.google.antigravity") == nil)
        #expect(reloaded.activeNativeVoiceIntegration(for: "com.google.antigravity")?.config.usesToggleShortcut == true)

        // Switching back to built-in focus preserves native voice config and recorded target.
        reloaded.setApplicationFocusMode(.builtIn, for: antigravityID)
        #expect(reloaded.activeApplicationIntegrationTarget(for: "com.google.antigravity") == .builtIn(.antigravity))
        #expect(reloaded.activeNativeVoiceIntegration(for: "com.google.antigravity")?.config.isEnabled == true)

        let reloadedUser = try #require(reloaded.customApplicationIntegration(id: userUUID))
        #expect(reloadedUser.focusMode == .off)
        #expect(reloadedUser.target == nil)
        #expect(reloadedUser.isNativeVoiceActive == true)
        #expect(reloadedUser.isActive == true)
        #expect(reloaded.activeNativeVoiceIntegration(for: "com.example.voicenotes")?.config.usesHoldShortcut == true)
    }

    @Test func mixedModeResolvesAppNativeToggleAndFallsBackToGlobalHold() {
        let (model, settings) = makeModel()
        var foreground: (bundleIdentifier: String?, pid: pid_t)? = ("com.google.antigravity", 101)
        let controller = ApplicationIntegrationController(
            settings: settings,
            notifications: NotificationCenter(),
            frontmost: { foreground }
        )
        model.applicationIntegrationController = controller

        var antigravityVoice = settings.nativeVoiceConfiguration(for: .antigravity)
        antigravityVoice.isEnabled = true
        settings.setNativeVoiceConfiguration(antigravityVoice, for: .antigravity)

        let resolvedAntigravity = model.resolveVoiceTargetForCurrentFrontmost()
        #expect(resolvedAntigravity.isAppNative == true)
        #expect(resolvedAntigravity.usesTapMode == true)
        #expect(resolvedAntigravity.voiceKeyMode == VoiceKeyMode(configuredShortcut: antigravityVoice.shortcut!))
        #expect(settings.hasAnyEnabledNativeVoiceToggleIntegration == true)

        foreground = ("com.apple.Safari", 202)
        let resolvedSafari = model.resolveVoiceTargetForCurrentFrontmost()
        #expect(resolvedSafari == .globalVoiceTool(mode: .function, tapModeEnabled: false))
    }

    @Test func orthogonalFocusRunsOnlyWhenFocusModeEnabledAndSkipsVoiceToolAndIME() throws {
        let (model, settings) = makeModel()
        var foreground: (bundleIdentifier: String?, pid: pid_t)? = ("com.openai.codex", 303)
        var focusCalls: [ApplicationIntegration] = []
        let controller = ApplicationIntegrationController(
            settings: settings,
            notifications: NotificationCenter(),
            frontmost: { foreground },
            focus: { integration, _, done in
                focusCalls.append(integration)
                done(.focused)
                return ScheduledOperation {}
            }
        )
        model.applicationIntegrationController = controller
        controller.start()
        defer { controller.stop() }

        var inputSourcePrepared = false
        model.preferredInputSourceMonitor = PreferredInputSourceMonitor(
            voiceTool: { .weixin },
            prepareInputSource: { _ in
                inputSourcePrepared = true
                return .selected
            },
            currentInputSourceID: { "en" },
            restoreInputSource: { _ in .selected },
            waitForInputSourceActivation: { _, _, _, done in done(true) }
        )
        model.voiceInputDestinationCoordinator = VoiceInputDestinationCoordinator(
            snapshot: {
                VoiceInputDestinationSnapshot(
                    bundleIdentifier: "com.openai.codex",
                    role: "AXTextArea",
                    subrole: "",
                    enabled: true,
                    editable: true,
                    protectedContent: false,
                    semanticText: "",
                    secureInputEnabled: false
                )
            }
        )
        model.voiceToolAvailabilityChecker = { _ in
            Issue.record("App-native voice must not check third-party voice tool availability")
            return .notInstalled
        }

        var chatGPTVoice = settings.nativeVoiceConfiguration(for: .chatGPT)
        chatGPTVoice.isEnabled = true
        settings.setNativeVoiceConfiguration(chatGPTVoice, for: .chatGPT)

        // ChatGPT (running as com.openai.codex) with built-in focus ON: focuses composer, skips IME switching.
        let chatGPTTarget = model.resolveVoiceTargetForCurrentFrontmost()
        model.voiceSession.begin(deviceIdentifier: UUID(), voiceTarget: chatGPTTarget)
        var readyResult: VoiceInputDestinationWaitResult?
        let chatGPTWait = model.prepareIntegratedVoiceInputDestination(includeInputSourceSwitch: false) {
            readyResult = $0
        }
        #expect(focusCalls == [.chatGPT])
        #expect(inputSourcePrepared == false)
        if case .immediate = chatGPTWait {
            #expect(readyResult == nil || readyResult == .ready)
        } else {
            #expect(readyResult == .ready)
        }

        var activated = false
        let accepted = model.updateVoiceKeyState(streaming: true, forceSoftware: true, completion: { activated = $0 })
        #expect(accepted == true)
        #expect(activated == true)
        model.voiceSession.end()
        model.voiceSession.clearActiveVoiceTarget()

        // Antigravity with focus OFF: skips focus AND skips IME switching.
        focusCalls.removeAll()
        foreground = ("com.google.antigravity", 404)
        settings.setApplicationFocusMode(.off, for: AppIntegrationEntry.catalogID(for: .antigravity))
        var antigravityVoice = settings.nativeVoiceConfiguration(for: .antigravity)
        antigravityVoice.isEnabled = true
        settings.setNativeVoiceConfiguration(antigravityVoice, for: .antigravity)

        let antigravityTarget = model.resolveVoiceTargetForCurrentFrontmost()
        model.voiceSession.begin(deviceIdentifier: UUID(), voiceTarget: antigravityTarget)
        readyResult = nil
        let wait = model.prepareIntegratedVoiceInputDestination(includeInputSourceSwitch: false) {
            readyResult = $0
        }
        #expect(focusCalls.isEmpty)
        #expect(inputSourcePrepared == false)
        if case .immediate = wait {} else {
            Issue.record("Expected immediate wait when focus mode is off")
        }
        model.voiceSession.end()
        model.voiceSession.clearActiveVoiceTarget()
    }

    @Test func midSpeechAppSwitchSkipsStopTapAndClearsSession() throws {
        let (model, settings) = makeModel()
        var foreground: (bundleIdentifier: String?, pid: pid_t)? = ("com.google.antigravity", 505)
        settings.setApplicationFocusMode(.off, for: AppIntegrationEntry.catalogID(for: .antigravity))
        var antigravityVoice = settings.nativeVoiceConfiguration(for: .antigravity)
        antigravityVoice.isEnabled = true
        settings.setNativeVoiceConfiguration(antigravityVoice, for: .antigravity)

        let controller = ApplicationIntegrationController(
            settings: settings,
            notifications: NotificationCenter(),
            frontmost: { foreground }
        )
        model.applicationIntegrationController = controller
        controller.start()
        defer { controller.stop() }

        model.voiceInputDestinationCoordinator = VoiceInputDestinationCoordinator(
            snapshot: {
                VoiceInputDestinationSnapshot(
                    bundleIdentifier: "com.google.antigravity",
                    role: "AXTextArea",
                    subrole: "",
                    enabled: true,
                    editable: true,
                    protectedContent: false,
                    semanticText: "",
                    secureInputEnabled: false
                )
            }
        )

        var triggerEdges: [Bool] = []
        let expectedMode = try #require(VoiceKeyMode(configuredShortcut: antigravityVoice.shortcut!))
        model.voiceTapTrigger = VoiceTapTrigger(
            selectedMode: { expectedMode },
            setKey: { _, pressed in
                triggerEdges.append(pressed)
                return true
            }
        )

        final class CancellationBox: @unchecked Sendable {
            var cancelled = false
        }
        var scheduled: [() -> Void] = []
        let flushScheduled: () -> Void = {
            var guardCount = 0
            while !scheduled.isEmpty && guardCount < 20 {
                let batch = scheduled
                scheduled.removeAll()
                for action in batch {
                    action()
                }
                guardCount += 1
            }
        }
        let tapSession = model.makeVoiceTapSession(schedule: { _, action in
            let box = CancellationBox()
            scheduled.append {
                if !box.cancelled { action() }
            }
            return ScheduledOperation { box.cancelled = true }
        })
        model.voiceTapSession = tapSession
        tapSession.setEnabled(true)

        let target = model.resolveVoiceTargetForCurrentFrontmost()
        model.voiceSession.begin(deviceIdentifier: UUID(), voiceTarget: target)
        #expect(tapSession.startVoice())
        flushScheduled()
        #expect(triggerEdges == [true, false])

        // Switch frontmost app mid-speech before stop pulse is sent.
        foreground = ("com.apple.TextEdit", 606)
        model.voiceSession.end()
        #expect(tapSession.stopVoice())
        flushScheduled()

        // Confirm stop tap was NOT emitted again and session returned to idle.
        #expect(triggerEdges == [true, false])
        #expect(model.applicationIntegrationStatus == .cancelled(.targetChanged))
        #expect(model.voiceSession.activeVoiceTarget == nil)
    }

    @Test func nativeVoiceWithoutShortcutIsInactiveAndPresetAppsKeepDefaultShortcut() {
        let (model, settings) = makeModel()
        let weChatEntryID = AppIntegrationEntry.catalogID(for: .weChat)
        settings.setApplicationFocusMode(.off, for: weChatEntryID)
        settings.setApplicationNativeVoice(
            AppNativeVoiceConfiguration(isEnabled: true, shortcut: nil, gestureMode: .toggle),
            for: weChatEntryID
        )
        model.applicationIntegrationController = ApplicationIntegrationController(
            settings: settings,
            notifications: NotificationCenter(),
            frontmost: { ("com.tencent.xinWeChat", 707) }
        )

        let weChatEntry = settings.applicationIntegrationEntry(id: weChatEntryID)
        #expect(weChatEntry?.isNativeVoiceActive == false)
        #expect(settings.activeNativeVoiceIntegration(for: "com.tencent.xinWeChat") == nil)
        #expect(settings.hasAnyEnabledNativeVoiceIntegration == false)
        #expect(settings.hasAnyEnabledNativeVoiceToggleIntegration == false)
        #expect(model.resolveVoiceTargetForCurrentFrontmost() == .globalVoiceTool(mode: .function, tapModeEnabled: false))

        // Preset apps retain their default shortcut even if a stored override has shortcut == nil.
        let workBuddyEntryID = AppIntegrationEntry.catalogID(for: .workBuddy)
        settings.catalogApplicationIntegrations[ApplicationIntegration.workBuddy.rawValue] =
            CatalogApplicationIntegrationConfig(
                focusMode: .builtIn,
                customFocusTarget: nil,
                nativeVoice: AppNativeVoiceConfiguration(isEnabled: true, shortcut: nil, gestureMode: .toggle)
            )
        let workBuddyEntry = settings.applicationIntegrationEntry(id: workBuddyEntryID)
        #expect(workBuddyEntry?.nativeVoice.shortcut == AppIntegrationCatalog.definition(for: .workBuddy).defaultNativeVoice?.shortcut)
        #expect(workBuddyEntry?.isNativeVoiceActive == true)
    }

    @Test func appNativeHoldModeHoldsAndReleasesAppShortcutWithoutVoiceToolCheck() {
        let (model, settings) = makeModel()
        let holdShortcut = StandaloneKeyboardModifier.leftOption.shortcut
        let holdMode = VoiceKeyMode(configuredShortcut: holdShortcut)
        let entryID = AppIntegrationEntry.catalogID(for: .workBuddy)
        settings.setApplicationFocusMode(.off, for: entryID)
        settings.setApplicationNativeVoice(
            AppNativeVoiceConfiguration(isEnabled: true, shortcut: holdShortcut, gestureMode: .hold),
            for: entryID
        )
        model.applicationIntegrationController = ApplicationIntegrationController(
            settings: settings,
            notifications: NotificationCenter(),
            frontmost: { ("com.tencent.workbuddy.mac", 808) }
        )
        model.voiceToolAvailabilityChecker = { _ in
            Issue.record("App-native Hold mode must not check third-party voice tool availability")
            return .notInstalled
        }

        let target = model.resolveVoiceTargetForCurrentFrontmost()
        #expect(target.usesHoldMode == true)
        #expect(target.voiceKeyMode == holdMode)

        var keyEvents: [(VoiceKeyMode, Bool)] = []
        model.voiceSession.begin(deviceIdentifier: UUID(), voiceTarget: target)
        var activated = false
        let started = model.updateVoiceKeyState(
            streaming: true,
            forceSoftware: true,
            keySetter: { mode, pressed in
                keyEvents.append((mode, pressed))
                return true
            },
            completion: { activated = $0 }
        )
        #expect(started == true)
        #expect(activated == true)
        #expect(keyEvents.count == 1)
        #expect(keyEvents[0].0 == holdMode)
        #expect(keyEvents[0].1 == true)

        var released = false
        _ = model.updateVoiceKeyState(
            streaming: false,
            forceSoftware: true,
            keySetter: { mode, pressed in
                keyEvents.append((mode, pressed))
                return true
            },
            completion: { released = $0 }
        )
        #expect(released == true)
        #expect(keyEvents.count == 2)
        #expect(keyEvents[1].0 == holdMode)
        #expect(keyEvents[1].1 == false)
    }

    @Test func chatGPTAndCodexPresetLaunchResolutionCoversAllInstallCombinations() {
        let chatURL = URL(fileURLWithPath: "/Applications/ChatGPT.app")
        let codexURL = URL(fileURLWithPath: "/Applications/Codex.app")

        // Only com.openai.chat installed.
        let onlyChat: (String) -> URL? = { $0 == "com.openai.chat" ? chatURL : nil }
        #expect(KeyboardInjector.resolvePresetApplicationURL(.chatGPT, applicationURL: onlyChat)?.bundleID == "com.openai.chat")
        #expect(KeyboardInjector.resolvePresetApplicationURL(.codex, applicationURL: onlyChat) == nil)

        // Only com.openai.codex installed (modern ChatGPT desktop reports com.openai.codex).
        let onlyCodex: (String) -> URL? = { $0 == "com.openai.codex" ? codexURL : nil }
        #expect(KeyboardInjector.resolvePresetApplicationURL(.chatGPT, applicationURL: onlyCodex)?.bundleID == "com.openai.codex")
        #expect(KeyboardInjector.resolvePresetApplicationURL(.codex, applicationURL: onlyCodex)?.bundleID == "com.openai.codex")

        // Both installed: .chatGPT prefers com.openai.chat, .codex uses com.openai.codex.
        let both: (String) -> URL? = {
            if $0 == "com.openai.chat" { return chatURL }
            if $0 == "com.openai.codex" { return codexURL }
            return nil
        }
        #expect(KeyboardInjector.resolvePresetApplicationURL(.chatGPT, applicationURL: both)?.bundleID == "com.openai.chat")
        #expect(KeyboardInjector.resolvePresetApplicationURL(.codex, applicationURL: both)?.bundleID == "com.openai.codex")
    }

    @Test func drainingNativeToggleDoesNotLeakShortcutOrEatAudioForNextGlobalHoldSession() throws {
        let (model, settings) = makeModel()
        var foreground: (bundleIdentifier: String?, pid: pid_t)? = ("com.google.antigravity", 101)
        settings.setApplicationFocusMode(.off, for: AppIntegrationEntry.catalogID(for: .antigravity))
        var antigravityVoice = settings.nativeVoiceConfiguration(for: .antigravity)
        antigravityVoice.isEnabled = true
        settings.setNativeVoiceConfiguration(antigravityVoice, for: .antigravity)
        let antigravityMode = try #require(VoiceKeyMode(configuredShortcut: antigravityVoice.shortcut!))

        let controller = ApplicationIntegrationController(
            settings: settings,
            notifications: NotificationCenter(),
            frontmost: { foreground }
        )
        model.applicationIntegrationController = controller
        controller.start()
        defer { controller.stop() }

        model.voiceInputDestinationCoordinator = VoiceInputDestinationCoordinator(
            snapshot: {
                VoiceInputDestinationSnapshot(
                    bundleIdentifier: "com.google.antigravity",
                    role: "AXTextArea",
                    subrole: "",
                    enabled: true,
                    editable: true,
                    protectedContent: false,
                    semanticText: "",
                    secureInputEnabled: false
                )
            }
        )

        var triggerEvents: [(VoiceKeyMode, Bool)] = []
        model.voiceTapTrigger = VoiceTapTrigger(
            selectedMode: {
                model.voiceTapSession.activeTarget?.voiceKeyMode
                    ?? model.voiceSession.activeVoiceTarget?.voiceKeyMode
                    ?? model.settings.effectiveVoiceKeyMode
            },
            setKey: { mode, pressed in
                triggerEvents.append((mode, pressed))
                return true
            }
        )

        final class CancellationBox: @unchecked Sendable {
            var cancelled = false
        }
        var scheduled: [() -> Void] = []
        let flushScheduled: () -> Void = {
            var guardCount = 0
            while !scheduled.isEmpty && guardCount < 20 {
                let batch = scheduled
                scheduled.removeAll()
                for action in batch { action() }
                guardCount += 1
            }
        }
        var drainCompletion: (() -> Void)?
        var preRollEnqueued: [[Int16]] = []
        let tapSession = VoiceTapSessionController(
            startTapCount: { 1 },
            schedule: { _, action in
                let box = CancellationBox()
                scheduled.append { if !box.cancelled { action() } }
                return ScheduledOperation { box.cancelled = true }
            },
            destinationReadiness: { _ in .immediate },
            validateStop: { [weak model] in
                guard let model,
                      let target = model.voiceTapSession.activeTarget?.pinnedApplicationTarget
                else { return true }
                return model.applicationIntegrationController.isCurrentVoiceInputTarget(target)
            },
            setTriggerPressed: { [trigger = model.voiceTapTrigger] pressed in
                trigger.setPressed(pressed)
            },
            enqueueAudio: { _ in },
            drainAudio: { _, completion in
                drainCompletion = completion
            },
            onFailure: { _ in },
            enqueuePreRollAudio: { preRollEnqueued.append($0) },
            onIdle: { [weak model, trigger = model.voiceTapTrigger] in
                trigger.reset()
                guard let model else { return }
                let anotherSessionOwnsVoice = model.voiceSession.isActive
                    || model.voiceKeyLatch.isHeld
                    || model.voiceKeyActivationInProgress
                    || model.voiceSession.pendingKeyRelease != nil
                if !anotherSessionOwnsVoice {
                    model.voiceSession.clearActiveVoiceTarget()
                }
            }
        )
        model.voiceTapSession = tapSession
        tapSession.setEnabled(true)

        // Start Antigravity native toggle and enter draining.
        let antigravityTarget = model.resolveVoiceTargetForCurrentFrontmost()
        model.voiceSession.begin(deviceIdentifier: UUID(), voiceTarget: antigravityTarget)
        #expect(tapSession.startVoice(target: antigravityTarget))
        flushScheduled()
        #expect(triggerEvents.count == 2)
        #expect(triggerEvents.allSatisfy { $0.0 == antigravityMode })

        model.voiceSession.end()
        #expect(tapSession.stopVoice())
        #expect(drainCompletion != nil)

        // Switch to TextEdit and start a Global Hold session while Antigravity is still draining.
        foreground = ("com.apple.TextEdit", 202)
        let globalHoldTarget = model.resolveVoiceTargetForCurrentFrontmost()
        #expect(globalHoldTarget == .globalVoiceTool(mode: .function, tapModeEnabled: false))
        model.voiceSession.begin(deviceIdentifier: UUID(), voiceTarget: globalHoldTarget)

        // Resolve the old Antigravity drain callback.
        drainCompletion?()
        flushScheduled()

        // Old Antigravity stop tap must NOT fire, and Global Hold target must stay intact.
        #expect(triggerEvents.count == 2)
        #expect(model.voiceSession.activeVoiceTarget == globalHoldTarget)
        #expect(preRollEnqueued.isEmpty)
        #expect(model.voiceSession.activeVoiceTarget?.usesTapMode == false)
    }

    @Test func drainingNativeToggleTransitionsCleanlyToNativeHoldAndQueuedNativeToggleB() throws {
        let (model, settings) = makeModel()
        var foreground: (bundleIdentifier: String?, pid: pid_t)? = ("com.google.antigravity", 101)
        settings.setApplicationFocusMode(.off, for: AppIntegrationEntry.catalogID(for: .antigravity))
        var antigravityVoice = settings.nativeVoiceConfiguration(for: .antigravity)
        antigravityVoice.isEnabled = true
        settings.setNativeVoiceConfiguration(antigravityVoice, for: .antigravity)
        let antigravityMode = try #require(VoiceKeyMode(configuredShortcut: antigravityVoice.shortcut!))

        settings.setApplicationFocusMode(.off, for: AppIntegrationEntry.catalogID(for: .chatGPT))
        var chatGPTVoice = settings.nativeVoiceConfiguration(for: ApplicationIntegration.chatGPT)
        chatGPTVoice.isEnabled = true
        settings.setNativeVoiceConfiguration(chatGPTVoice, for: .chatGPT)
        let chatGPTMode = try #require(VoiceKeyMode(configuredShortcut: chatGPTVoice.shortcut!))

        let workBuddyHoldShortcut = StandaloneKeyboardModifier.leftOption.shortcut
        settings.setApplicationFocusMode(.off, for: AppIntegrationEntry.catalogID(for: .workBuddy))
        settings.setNativeVoiceConfiguration(
            AppNativeVoiceConfiguration(isEnabled: true, shortcut: workBuddyHoldShortcut, gestureMode: .hold),
            for: .workBuddy
        )

        let controller = ApplicationIntegrationController(
            settings: settings,
            notifications: NotificationCenter(),
            frontmost: { foreground }
        )
        model.applicationIntegrationController = controller
        controller.start()
        defer { controller.stop() }

        var triggerEvents: [(VoiceKeyMode, Bool)] = []
        model.voiceTapTrigger = VoiceTapTrigger(
            selectedMode: {
                model.voiceTapSession.activeTarget?.voiceKeyMode
                    ?? model.voiceSession.activeVoiceTarget?.voiceKeyMode
                    ?? model.settings.effectiveVoiceKeyMode
            },
            setKey: { mode, pressed in
                triggerEvents.append((mode, pressed))
                return true
            }
        )

        final class CancellationBox: @unchecked Sendable {
            var cancelled = false
        }
        var scheduled: [() -> Void] = []
        let flushScheduled: () -> Void = {
            var guardCount = 0
            while !scheduled.isEmpty && guardCount < 40 {
                let batch = scheduled
                scheduled.removeAll()
                for action in batch { action() }
                guardCount += 1
            }
        }
        var drainCompletions: [() -> Void] = []
        var preRollEnqueued: [[Int16]] = []
        let tapSession = VoiceTapSessionController(
            startTapCount: { 1 },
            schedule: { _, action in
                let box = CancellationBox()
                scheduled.append { if !box.cancelled { action() } }
                return ScheduledOperation { box.cancelled = true }
            },
            destinationReadiness: { _ in .immediate },
            validateStop: { [weak model] in
                guard let model,
                      let target = model.voiceTapSession.activeTarget?.pinnedApplicationTarget
                else { return true }
                return model.applicationIntegrationController.isCurrentVoiceInputTarget(target)
            },
            setTriggerPressed: { [trigger = model.voiceTapTrigger] pressed in
                trigger.setPressed(pressed)
            },
            enqueueAudio: { _ in },
            drainAudio: { _, completion in
                drainCompletions.append(completion)
            },
            onFailure: { _ in },
            enqueuePreRollAudio: { preRollEnqueued.append($0) },
            onIdle: { [weak model, trigger = model.voiceTapTrigger] in
                trigger.reset()
                guard let model else { return }
                let anotherSessionOwnsVoice = model.voiceSession.isActive
                    || model.voiceKeyLatch.isHeld
                    || model.voiceKeyActivationInProgress
                    || model.voiceSession.pendingKeyRelease != nil
                if !anotherSessionOwnsVoice {
                    model.voiceSession.clearActiveVoiceTarget()
                }
            }
        )
        model.voiceTapSession = tapSession
        tapSession.setEnabled(true)

        // Part 1: Native Toggle A (Antigravity) draining -> Native Hold (WorkBuddy).
        let antigravityTarget = model.resolveVoiceTargetForCurrentFrontmost()
        model.voiceSession.begin(deviceIdentifier: UUID(), voiceTarget: antigravityTarget)
        #expect(tapSession.startVoice(target: antigravityTarget))
        flushScheduled()
        model.voiceSession.end()
        #expect(tapSession.stopVoice())

        foreground = ("com.tencent.workbuddy.mac", 303)
        let workBuddyTarget = model.resolveVoiceTargetForCurrentFrontmost()
        #expect(workBuddyTarget.usesHoldMode == true)
        model.voiceSession.begin(deviceIdentifier: UUID(), voiceTarget: workBuddyTarget)
        drainCompletions.removeFirst()()
        flushScheduled()
        #expect(triggerEvents.count == 2)
        #expect(model.voiceSession.activeVoiceTarget == workBuddyTarget)
        model.voiceSession.end()
        model.voiceSession.clearActiveVoiceTarget()

        // Part 2: Native Toggle A (Antigravity) draining -> queued Native Toggle B (ChatGPT).
        triggerEvents.removeAll()
        foreground = ("com.google.antigravity", 101)
        let toggleATarget = model.resolveVoiceTargetForCurrentFrontmost()
        model.voiceSession.begin(deviceIdentifier: UUID(), voiceTarget: toggleATarget)
        #expect(tapSession.startVoice(target: toggleATarget))
        flushScheduled()
        model.voiceSession.end()
        #expect(tapSession.stopVoice())

        foreground = ("com.openai.codex", 404)
        let toggleBTarget = model.resolveVoiceTargetForCurrentFrontmost()
        model.voiceSession.begin(deviceIdentifier: UUID(), voiceTarget: toggleBTarget)
        #expect(tapSession.startVoice(target: toggleBTarget))
        #expect(tapSession.receive([11, 22, 33]))

        drainCompletions.removeFirst()()
        flushScheduled()

        // Toggle A start (2 events), Toggle A stop skipped, Toggle B start (2 events with ChatGPT shortcut).
        #expect(triggerEvents.count == 4)
        #expect(triggerEvents[0].0 == antigravityMode && triggerEvents[0].1 == true)
        #expect(triggerEvents[1].0 == antigravityMode && triggerEvents[1].1 == false)
        #expect(triggerEvents[2].0 == chatGPTMode && triggerEvents[2].1 == true)
        #expect(triggerEvents[3].0 == chatGPTMode && triggerEvents[3].1 == false)
        #expect(preRollEnqueued == [[11, 22, 33]])
    }

    @Test func smartToggleSafeTimeoutRespectsNativeToggleModeWhenGlobalModeIsHold() throws {
        let (model, settings) = makeModel()
        settings.setApplicationFocusMode(.off, for: AppIntegrationEntry.catalogID(for: .antigravity))
        var antigravityVoice = settings.nativeVoiceConfiguration(for: .antigravity)
        antigravityVoice.isEnabled = true
        settings.setNativeVoiceConfiguration(antigravityVoice, for: .antigravity)
        let antigravityMode = try #require(VoiceKeyMode(configuredShortcut: antigravityVoice.shortcut!))

        var foreground: (bundleIdentifier: String?, pid: pid_t)? = ("com.google.antigravity", 101)
        model.applicationIntegrationController = ApplicationIntegrationController(
            settings: settings,
            notifications: NotificationCenter(),
            frontmost: { foreground }
        )
        model.voiceInputDestinationCoordinator = VoiceInputDestinationCoordinator(
            snapshot: {
                VoiceInputDestinationSnapshot(
                    bundleIdentifier: "com.google.antigravity",
                    role: "AXTextArea",
                    subrole: "",
                    enabled: true,
                    editable: true,
                    protectedContent: false,
                    semanticText: "",
                    secureInputEnabled: false
                )
            }
        )

        var triggerEdges: [Bool] = []
        model.voiceTapTrigger = VoiceTapTrigger(
            selectedMode: { antigravityMode },
            setKey: { _, pressed in
                triggerEdges.append(pressed)
                return true
            }
        )

        final class CancellationBox: @unchecked Sendable {
            var cancelled = false
        }
        var scheduled: [() -> Void] = []
        let flushScheduled: () -> Void = {
            var guardCount = 0
            while !scheduled.isEmpty && guardCount < 20 {
                let batch = scheduled
                scheduled.removeAll()
                for action in batch { action() }
                guardCount += 1
            }
        }
        var deadlineWork: (() -> Void)?
        model.scheduleSmartToggle = { _, action in
            deadlineWork = action
            return ScheduledOperation {}
        }
        let tapSession = model.makeVoiceTapSession(schedule: { _, action in
            let box = CancellationBox()
            scheduled.append { if !box.cancelled { action() } }
            return ScheduledOperation { box.cancelled = true }
        })
        model.voiceTapSession = tapSession
        tapSession.setEnabled(true)

        // Case A: Silent > 60s at safe_timeout -> suppress stop tap even though global mode is Hold.
        let bridgeID = UUID()
        let target = model.resolveVoiceTargetForCurrentFrontmost()
        model.voiceSession.begin(deviceIdentifier: bridgeID, voiceTarget: target)
        model.smartToggle.state.beginPhysicalPress(bridgeID: bridgeID, at: 0)
        _ = model.smartToggle.state.enterHandsFreeActive(bridgeID: bridgeID)
        model.voiceSilenceNoticeTracker.endSession()
        let now = ProcessInfo.processInfo.systemUptime
        model.voiceSilenceNoticeTracker.audioReceived(at: now - VoiceSilenceNoticeTracker.silenceThreshold - 5)
        let didPresentSilence = model.voiceSilenceNoticeTracker.consumePresentationIfDue(now: now)
        #expect(didPresentSilence)
        #expect(tapSession.startVoice(target: target))
        flushScheduled()
        #expect(triggerEdges == [true, false])

        model.scheduleG9N9NSmartToggleDeadline(sessionGeneration: model.smartToggle.sessionGeneration)
        deadlineWork?()
        flushScheduled()
        #expect(triggerEdges == [true, false])

        // Case B: Audio resumed after silence notice -> safe_timeout must emit stop tap.
        triggerEdges.removeAll()
        foreground = ("com.google.antigravity", 101)
        let targetB = model.resolveVoiceTargetForCurrentFrontmost()
        model.voiceSession.begin(deviceIdentifier: bridgeID, voiceTarget: targetB)
        model.smartToggle.state.beginPhysicalPress(bridgeID: bridgeID, at: 0)
        _ = model.smartToggle.state.enterHandsFreeActive(bridgeID: bridgeID)
        let resumeNow = ProcessInfo.processInfo.systemUptime
        model.voiceSilenceNoticeTracker.audioReceived(at: resumeNow)
        #expect(tapSession.startVoice(target: targetB))
        flushScheduled()
        #expect(triggerEdges == [true, false])

        model.scheduleG9N9NSmartToggleDeadline(sessionGeneration: model.smartToggle.sessionGeneration)
        deadlineWork?()
        flushScheduled()
        #expect(triggerEdges == [true, false, true, false])
    }

    @Test func shutdownDuringStartingWithPressedTriggerStillValidatesStopTarget() throws {
        let (model, settings) = makeModel()
        var foreground: (bundleIdentifier: String?, pid: pid_t)? = ("com.google.antigravity", 505)
        settings.setApplicationFocusMode(.off, for: AppIntegrationEntry.catalogID(for: .antigravity))
        var antigravityVoice = settings.nativeVoiceConfiguration(for: .antigravity)
        antigravityVoice.isEnabled = true
        settings.setNativeVoiceConfiguration(antigravityVoice, for: .antigravity)
        let antigravityMode = try #require(VoiceKeyMode(configuredShortcut: antigravityVoice.shortcut!))

        let controller = ApplicationIntegrationController(
            settings: settings,
            notifications: NotificationCenter(),
            frontmost: { foreground }
        )
        model.applicationIntegrationController = controller
        controller.start()
        defer { controller.stop() }

        var triggerEdges: [Bool] = []
        model.voiceTapTrigger = VoiceTapTrigger(
            selectedMode: { antigravityMode },
            setKey: { _, pressed in
                triggerEdges.append(pressed)
                return true
            }
        )

        var scheduled: [(delay: TimeInterval, action: () -> Void)] = []
        let tapSession = VoiceTapSessionController(
            startDelay: 0.1,
            tapDuration: 0.12,
            startTapCount: { 1 },
            schedule: { delay, action in
                scheduled.append((delay, action))
                return ScheduledOperation {}
            },
            destinationReadiness: { _ in .immediate },
            validateStop: { [weak model] in
                guard let model,
                      let target = model.voiceTapSession.activeTarget?.pinnedApplicationTarget
                else { return true }
                return model.applicationIntegrationController.isCurrentVoiceInputTarget(target)
            },
            setTriggerPressed: { [trigger = model.voiceTapTrigger] pressed in
                trigger.setPressed(pressed)
            },
            enqueueAudio: { _ in },
            drainAudio: { _, done in done() },
            onFailure: { _ in }
        )
        model.voiceTapSession = tapSession
        tapSession.setEnabled(true)

        let target = model.resolveVoiceTargetForCurrentFrontmost()
        model.voiceSession.begin(deviceIdentifier: UUID(), voiceTarget: target)
        #expect(tapSession.startVoice(target: target))

        // Fire startDelay timer so key-down is sent and triggerIsPressed == true.
        let startDelayTimer = try #require(scheduled.first)
        scheduled.removeFirst()
        startDelayTimer.action()
        #expect(triggerEdges == [true])

        // Switch frontmost away, shut down while trigger is still pressed, then release.
        foreground = ("com.apple.TextEdit", 606)
        tapSession.shutdown()
        let releaseTimer = try #require(scheduled.first)
        scheduled.removeFirst()
        releaseTimer.action()

        // Only the original start key press+release should occur; shutdown stop tap must be skipped.
        #expect(triggerEdges == [true, false])
        #expect(tapSession.phase == .idle)
    }
}
