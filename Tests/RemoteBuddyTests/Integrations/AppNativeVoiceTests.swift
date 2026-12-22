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
        #expect(chatGPTDef.launchBundleIdentifiers == ["com.openai.codex", "com.openai.chat"])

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

    @Test func audioOnlyModeSkipsShortcutsAndCleansUpOnStop() {
        let (model, settings) = makeModel()
        let entryID = AppIntegrationEntry.catalogID(for: .workBuddy)
        settings.setApplicationFocusMode(.off, for: entryID)
        settings.setApplicationNativeVoice(
            AppNativeVoiceConfiguration(isEnabled: true, shortcut: nil, gestureMode: .toggle),
            for: entryID
        )
        model.applicationIntegrationController = ApplicationIntegrationController(
            settings: settings,
            notifications: NotificationCenter(),
            frontmost: { ("com.tencent.workbuddy.mac", 707) }
        )
        model.voiceToolAvailabilityChecker = { _ in
            Issue.record("Audio-only mode must not check third-party voice tool availability")
            return .notInstalled
        }

        let target = model.resolveVoiceTargetForCurrentFrontmost()
        #expect(target.usesAudioOnly == true)
        #expect(target.usesTapMode == false)
        #expect(target.usesHoldMode == false)
        #expect(BridgeAppModel.canStartBluetoothVoice(
            mode: .function,
            voiceTapModeEnabled: false,
            isVoiceKeyNeutralized: false,
            hasHardwareVoiceKey: false,
            accessibilityGranted: false,
            audioOnly: true
        ) == true)
        #expect(BridgeAppModel.canStartBluetoothVoice(
            mode: .function,
            voiceTapModeEnabled: false,
            isVoiceKeyNeutralized: false,
            hasHardwareVoiceKey: true,
            accessibilityGranted: true,
            audioOnly: true
        ) == false)

        var emittedKeys: [(VoiceKeyMode, Bool)] = []
        model.voiceSession.begin(deviceIdentifier: UUID(), voiceTarget: target)
        var activated = false
        let accepted = model.updateVoiceKeyState(
            streaming: true,
            forceSoftware: true,
            keySetter: { mode, pressed in
                emittedKeys.append((mode, pressed))
                return true
            },
            completion: { activated = $0 }
        )
        #expect(accepted == true)
        #expect(activated == true)
        #expect(emittedKeys.isEmpty)

        model.voiceSession.end()
        model.finishBluetoothVoicePlayback(deviceIdentifier: UUID(), handledByTapMode: false)
        #expect(model.voiceSession.activeVoiceTarget == nil)
        #expect(emittedKeys.isEmpty)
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
}
