import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Ordered voice input activation")
@MainActor
struct VoiceInputActivationTests {
    private func makeModel() -> (model: BridgeAppModel, defaults: UserDefaults) {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        settings.setOnboardingVoiceTool(.weixin)
        settings.voiceKeyMode = .function
        return (BridgeAppModel(settings: settings, initialAudioDevices: []), defaults)
    }

    private func beginInlineSession(_ monitor: PreferredInputSourceMonitor) -> Bool {
        var result = false
        monitor.beginVoiceSession { result = $0 }
        return result
    }

    private func useReadyDestination(_ model: BridgeAppModel) {
        model.voiceInputDestinationCoordinator = makeReadyVoiceDestinationCoordinator()
    }

    @Test(arguments: [
        (tapMode: false, switchDuringFocus: false),
        (tapMode: true, switchDuringFocus: false),
        (tapMode: false, switchDuringFocus: true),
        (tapMode: true, switchDuringFocus: true),
    ])
    func foregroundSwitchAfterFocusCancelsVoiceStart(tapMode: Bool, switchDuringFocus: Bool) throws {
        let (model, _) = makeModel()
        model.settings.setApplicationIntegration(.chatGPT, enabled: true)
        useReadyDestination(model)
        var foreground = ("com.openai.codex", pid_t(42))
        var focusDone: ((ApplicationFocusResult) -> Void)?
        var sourceDone: ((Bool) -> Void)?
        var edges: [Bool] = []
        let center = NotificationCenter()
        let controller = ApplicationIntegrationController(settings: model.settings, notifications: center,
            frontmost: { foreground }, focus: { _, _, done in
                focusDone = done
                return ScheduledOperation {}
            }, onStateChange: { model.recordApplicationIntegrationStatus($0) })
        model.applicationIntegrationController = controller
        controller.start()
        defer { controller.stop() }

        let target = try #require(OnboardingVoiceTool.weixin.preferredInputSourceID)
        var inputSource = "previous"
        model.preferredInputSourceMonitor = PreferredInputSourceMonitor(
            voiceTool: { .weixin }, prepareInputSource: { _ in inputSource = target; return .selected },
            currentInputSourceID: { inputSource }, restoreInputSource: { inputSource = $0; return .selected },
            waitForInputSourceActivation: { _, _, _, done in sourceDone = done },
            installMonitor: { _ in nil }, logger: { _ in })
        if tapMode {
            model.voiceTapTrigger = VoiceTapTrigger(selectedMode: { .function }, setKey: { _, down in
                edges.append(down)
                return true
            })
            model.voiceTapSession = model.makeVoiceTapSession()
            model.voiceTapSession.setEnabled(true)
            #expect(model.voiceTapSession.startVoice())
        } else {
            #expect(model.updateVoiceKeyState(streaming: true, forceSoftware: true,
                keySetter: { _, down in edges.append(down); return true }))
        }
        let activate = try #require(sourceDone)
        if switchDuringFocus {
            activate(true)
            let focus = try #require(focusDone)
            foreground = ("com.apple.TextEdit", 43)
            center.post(name: NSWorkspace.didActivateApplicationNotification, object: nil)
            focus(.preserved)
        } else {
            foreground = ("com.apple.TextEdit", 43)
            center.post(name: NSWorkspace.didActivateApplicationNotification, object: nil)
            activate(true)
            #expect(focusDone == nil)
        }

        #expect(edges.isEmpty)
        #expect(model.applicationIntegrationStatus == .cancelled(.targetChanged))
        #expect(inputSource == "previous")
        #expect(!model.voiceKeyLatch.isHeld)
        #expect(model.voiceTapSession.phase == .idle)
    }

    @Test(arguments: [false, true])
    func foregroundSwitchFromNonIntegratedToIntegratedDuringSourceWaitCancelsVoiceStart(tapMode: Bool) throws {
        let (model, _) = makeModel()
        model.settings.setApplicationIntegration(.antigravity, enabled: true)
        useReadyDestination(model)
        var foreground = ("com.apple.TextEdit", pid_t(41))
        var focusCalls = 0
        var sourceDone: ((Bool) -> Void)?
        var edges: [Bool] = []
        let controller = ApplicationIntegrationController(
            settings: model.settings,
            notifications: NotificationCenter(),
            frontmost: { foreground },
            focusWithResync: { _, _, _, done in
                focusCalls += 1
                done(.preserved)
                return ScheduledOperation {}
            },
            onStateChange: { model.recordApplicationIntegrationStatus($0) }
        )
        model.applicationIntegrationController = controller
        controller.start()
        defer { controller.stop() }

        let target = try #require(OnboardingVoiceTool.weixin.preferredInputSourceID)
        var inputSource = "previous"
        model.preferredInputSourceMonitor = PreferredInputSourceMonitor(
            voiceTool: { .weixin },
            prepareInputSource: { _ in inputSource = target; return .selected },
            currentInputSourceID: { inputSource },
            restoreInputSource: { inputSource = $0; return .selected },
            waitForInputSourceActivation: { _, _, _, done in sourceDone = done },
            installMonitor: { _ in nil },
            logger: { _ in }
        )
        if tapMode {
            model.voiceTapTrigger = VoiceTapTrigger(selectedMode: { .function }, setKey: { _, down in
                edges.append(down)
                return true
            })
            model.voiceTapSession = model.makeVoiceTapSession()
            model.voiceTapSession.setEnabled(true)
            #expect(model.voiceTapSession.startVoice())
        } else {
            #expect(model.updateVoiceKeyState(streaming: true, forceSoftware: true,
                keySetter: { _, down in edges.append(down); return true }))
        }

        let activate = try #require(sourceDone)
        foreground = (ApplicationIntegration.antigravity.bundleIdentifier, pid_t(42))
        activate(true)

        #expect(focusCalls == 0)
        #expect(edges.isEmpty)
        #expect(inputSource == "previous")
        #expect(model.applicationIntegrationStatus == .cancelled(.targetChanged))
        #expect(!model.voiceKeyLatch.isHeld)
        #expect(model.voiceTapSession.phase == .idle)
    }

    @Test(arguments: [false, true])
    func abortedComposerResyncBlocksVoiceShortcutAndRollsBackInputSource(tapMode: Bool) throws {
        let (model, _) = makeModel()
        model.settings.setApplicationIntegration(.antigravity, enabled: true)
        useReadyDestination(model)
        var edges: [Bool] = []
        let controller = ApplicationIntegrationController(
            settings: model.settings,
            notifications: NotificationCenter(),
            frontmost: { (ApplicationIntegration.antigravity.bundleIdentifier, pid_t(42)) },
            focusWithResync: { _, _, resync, done in
                #expect(resync)
                done(.aborted)
                return ScheduledOperation {}
            },
            onStateChange: { model.recordApplicationIntegrationStatus($0) }
        )
        model.applicationIntegrationController = controller
        controller.start()
        defer { controller.stop() }

        let target = try #require(OnboardingVoiceTool.weixin.preferredInputSourceID)
        var inputSource = "previous"
        model.preferredInputSourceMonitor = PreferredInputSourceMonitor(
            voiceTool: { .weixin },
            prepareInputSource: { _ in inputSource = target; return .selected },
            currentInputSourceID: { inputSource },
            restoreInputSource: { inputSource = $0; return .selected },
            waitForInputSourceActivation: { _, _, _, done in done(true) },
            installMonitor: { _ in nil },
            logger: { _ in }
        )
        if tapMode {
            model.voiceTapTrigger = VoiceTapTrigger(selectedMode: { .function }, setKey: { _, down in
                edges.append(down)
                return true
            })
            let clock = ControlledTestScheduler()
            model.voiceTapSession = model.makeVoiceTapSession(schedule: clock.voiceSchedule)
            model.voiceTapSession.setEnabled(true)
            #expect(model.voiceTapSession.startVoice())
            clock.runAll()
        } else {
            #expect(!model.updateVoiceKeyState(streaming: true, forceSoftware: true,
                keySetter: { _, down in edges.append(down); return true }))
        }

        #expect(edges.isEmpty)
        #expect(inputSource == "previous")
        #expect(model.applicationIntegrationStatus == .cancelled(.actionFailed))
        #expect(!model.voiceKeyLatch.isHeld)
        #expect(model.voiceTapSession.phase == .idle)
    }

    @Test func dictationRechecksNonIntegratedForegroundBeforeSecondTap() throws {
        let (model, _) = makeModel()
        model.settings.setOnboardingVoiceTool(.macosDictation)
        model.settings.setAllApplicationIntegrations(enabled: false)
        useReadyDestination(model)
        var foreground = ("com.apple.TextEdit", pid_t(42))
        model.applicationIntegrationController = ApplicationIntegrationController(settings: model.settings,
            frontmost: { foreground })
        model.preferredInputSourceMonitor = PreferredInputSourceMonitor(
            voiceTool: { .macosDictation }, installMonitor: { _ in nil }, logger: { _ in })
        var edges: [Bool] = []
        model.voiceTapTrigger = VoiceTapTrigger(selectedMode: { .function }, setKey: { _, down in
            edges.append(down)
            return true
        })
        let clock = ControlledTestScheduler()
        model.voiceTapSession = model.makeVoiceTapSession(schedule: clock.voiceSchedule)
        model.voiceTapSession.setEnabled(true)
        #expect(model.voiceTapSession.startVoice())
        clock.advance(to: 280)
        #expect(edges == [true, false])

        foreground = ("com.apple.Notes", 43)
        clock.advance(to: 540)
        #expect(edges == [true, false])
        #expect(model.voiceTapSession.phase == .idle)
        #expect(model.applicationIntegrationStatus == .cancelled(.targetChanged))
    }

    @Test func tapPreparationWaitsForWeixinAndDoubaoAndCancelsLateActivation() throws {
        for tool in [OnboardingVoiceTool.weixin, .doubao] {
            let (model, _) = makeModel()
            useReadyDestination(model)
            model.settings.setOnboardingVoiceTool(tool)
            let target = try #require(tool.preferredInputSourceID)
            var source = "ABC"
            var activate: ((Bool) -> Void)?
            var continuing: (() -> Bool)?
            var results: [VoiceInputDestinationWaitResult] = []
            model.preferredInputSourceMonitor = PreferredInputSourceMonitor(
                voiceTool: { tool }, prepareInputSource: { _ in source = target; return .selected },
                currentInputSourceID: { source }, restoreInputSource: { source = $0; return .selected },
                waitForInputSourceActivation: { _, _, active, done in continuing = active; activate = done },
                installMonitor: { _ in nil }, logger: { _ in })
            let clock = ControlledTestScheduler()
            let wait = model.prepareIntegratedVoiceInputDestination(completion: { results.append($0) },
                schedule: clock.voiceSchedule)
            guard case let .waiting(operation) = wait else { Issue.record("Expected source activation wait"); continue }
            #expect(results.isEmpty)
            operation.cancel()
            #expect(continuing?() == false)
            activate?(true)
            #expect(results.isEmpty)
            #expect(source == "ABC")
            let nextWait = model.prepareIntegratedVoiceInputDestination(completion: { results.append($0) }, schedule: clock.voiceSchedule)
            withExtendedLifetime(nextWait) { activate?(true) }
            #expect(results == [.ready])
            model.preferredInputSourceMonitor.markVoiceTriggerSubmitted()
            model.preferredInputSourceMonitor.endVoiceSession()
            #expect(source == target)
        }
    }

    @Test func productionTapSessionMarksSuccessfulTriggerAndRetainsInputSource() throws {
        let (model, _) = makeModel()
        let target = try #require(OnboardingVoiceTool.weixin.preferredInputSourceID)
        var source = "ABC"
        var edges: [Bool] = []
        useReadyDestination(model)
        model.settings.voiceKeyMode = .rightOption
        model.preferredInputSourceMonitor = PreferredInputSourceMonitor(
            voiceTool: { .weixin }, prepareInputSource: { _ in source = target; return .selected },
            currentInputSourceID: { source }, restoreInputSource: { source = $0; return .selected },
            waitForInputSourceActivation: { _, _, _, done in done(true) },
            installMonitor: { _ in nil }, logger: { _ in })
        model.voiceTapTrigger = VoiceTapTrigger(selectedMode: { .rightOption }, setKey: { _, down in
            #expect(source == target)
            edges.append(down)
            return true
        })
        let clock = ControlledTestScheduler()
        model.voiceTapSession = model.makeVoiceTapSession(schedule: clock.voiceSchedule)
        model.voiceTapSession.setEnabled(true)
        #expect(model.voiceTapSession.startVoice())
        clock.runAll()
        #expect(edges == [true, false])
        model.voiceTapSession.setEnabled(false)
        #expect(source == target)
    }

    @Test func firstFnWaitsForActivationAndLeavesSourceSelectedAfterStop() throws {
        let (model, _) = makeModel()
        let target = try #require(OnboardingVoiceTool.weixin.preferredInputSourceID)
        var source = "previous"
        var events: [String] = []
        model.preferredInputSourceMonitor = PreferredInputSourceMonitor(
            voiceTool: { .weixin }, prepareInputSource: { _ in events.append("select"); return .selected },
            currentInputSourceID: { source },
            restoreInputSource: { source = $0; events.append("restore"); return .selected },
            waitForInputSourceActivation: { requested, current, continuing, done in
                #expect(current() == "previous")
                source = requested
                events.append("activated")
                done(continuing())
            }, installMonitor: { _ in nil }, logger: { _ in })
        for _ in 0..<2 {
            let started = model.updateVoiceKeyState(streaming: true, forceSoftware: true,
                keySetter: { mode, down in
                    #expect(mode == .function)
                    #expect(source == target)
                    events.append(down ? "fn_down" : "fn_up")
                    return true
                })
            #expect(started)
            let stopped = model.updateVoiceKeyState(streaming: false, forceSoftware: true,
                keySetter: { _, _ in events.append("fn_up"); return true })
            #expect(stopped)
            #expect(source == target)
            #expect(!model.voiceKeyLatch.isHeld)
            #expect(!model.preferredInputSourceMonitor.functionKeyIsPressedForDiagnostics)
        }
        #expect(events == ["select", "activated", "fn_down", "fn_up", "fn_down", "fn_up"])
    }

    @Test func cancelledActivationCannotSendFnDownOrBlockTheNextSession() throws {
        let (model, _) = makeModel()
        var source = "previous"
        var cancel = true
        var posted: [Bool] = []
        model.preferredInputSourceMonitor = PreferredInputSourceMonitor(
            voiceTool: { .weixin }, prepareInputSource: { _ in .selected },
            currentInputSourceID: { source }, restoreInputSource: { source = $0; return .selected },
            waitForInputSourceActivation: { target, _, continuing, done in
                source = target
                if cancel {
                    let stopped = model.updateVoiceKeyState(streaming: false, forceSoftware: true,
                        keySetter: { _, down in posted.append(down); return true })
                    #expect(stopped)

                }
                done(continuing())
            }, installMonitor: { _ in nil }, logger: { _ in })
        let cancelled = model.updateVoiceKeyState(streaming: true, forceSoftware: true,
            keySetter: { _, down in posted.append(down); return true })
        #expect(!cancelled)
        #expect(posted.isEmpty)
        #expect(model.pendingVoiceKeyMode == nil)
        #expect(!model.voiceKeyLatch.isHeld)
        #expect(source == "previous")
        cancel = false
        let restarted = model.updateVoiceKeyState(streaming: true, forceSoftware: true,
            keySetter: { _, down in posted.append(down); return true })
        #expect(restarted)
        #expect(posted == [true])
        let cleaned = model.releaseVoiceKeyIfNeeded(releaseKey: { _ in posted.append(false); return true })
        #expect(cleaned)
        #expect(posted == [true, false])
        #expect(source == OnboardingVoiceTool.weixin.preferredInputSourceID)
    }

    @Test func activationTimeoutRollsBackBeforePostingAnyKey() throws {
        let (model, _) = makeModel()
        var source = "previous"
        var posts = 0
        model.preferredInputSourceMonitor = PreferredInputSourceMonitor(
            voiceTool: { .weixin }, prepareInputSource: { _ in .selected },
            currentInputSourceID: { source }, restoreInputSource: { source = $0; return .selected },
            waitForInputSourceActivation: { _, _, _, done in done(false) }, installMonitor: { _ in nil }, logger: { _ in })
        let started = model.updateVoiceKeyState(streaming: true, forceSoftware: true,
            keySetter: { _, _ in posts += 1; return true })
        #expect(!started)
        #expect(posts == 0)
        #expect(!model.voiceKeyLatch.isHeld)
        #expect(model.pendingVoiceKeyMode == nil)
        #expect(!model.voiceSession.commandAudio.isWaiting)
    }

    @Test func failedFnUpAndConfirmedCleanupBothRetainSourceForComposition() throws {
        let (model, _) = makeModel()
        var source = "previous"
        model.preferredInputSourceMonitor = PreferredInputSourceMonitor(
            voiceTool: { .weixin }, prepareInputSource: { tool in source = tool.preferredInputSourceID!; return .selected },
            currentInputSourceID: { source }, restoreInputSource: { source = $0; return .selected },
            waitForInputSourceActivation: { _, _, continuing, done in done(continuing()) }, installMonitor: { _ in nil }, logger: { _ in })
        let started = model.updateVoiceKeyState(streaming: true, forceSoftware: true,
            keySetter: { _, _ in true })
        #expect(started)
        let stopped = model.updateVoiceKeyState(streaming: false, forceSoftware: true,
            keySetter: { _, _ in false })
        #expect(!stopped)
        #expect(model.voiceKeyLatch.isHeld)
        #expect(source == OnboardingVoiceTool.weixin.preferredInputSourceID)
        let cleaned = model.releaseVoiceKeyIfNeeded(releaseKey: { _ in true })
        #expect(cleaned)
        #expect(source == OnboardingVoiceTool.weixin.preferredInputSourceID)
    }

    @Test func alreadySelectedSourceAndUserChangesArePreserved() throws {
        let target = try #require(OnboardingVoiceTool.weixin.preferredInputSourceID)
        var source = target
        var restored: [String] = []
        let monitor = PreferredInputSourceMonitor(voiceTool: { .weixin },
            prepareInputSource: { _ in source = target; return .selected }, currentInputSourceID: { source },
            restoreInputSource: { restored.append($0); source = $0; return .selected },
            waitForInputSourceActivation: { _, _, continuing, done in done(continuing()) }, installMonitor: { _ in nil }, logger: { _ in })
        #expect(beginInlineSession(monitor))
        monitor.endVoiceSession()
        #expect(restored.isEmpty)
        source = "previous"
        #expect(beginInlineSession(monitor))
        source = "user_selected"
        monitor.endVoiceSession()
        #expect(restored.isEmpty)
        #expect(source == "user_selected")
    }

    @Test(arguments: ["previous", "user"])
    func explicitSessionRechecksSourceHeldByFn(sourceAfterFn: String) throws {
        let target = try #require(OnboardingVoiceTool.weixin.preferredInputSourceID)
        var source = "previous"
        var attempts = 0
        let monitor = PreferredInputSourceMonitor(voiceTool: { .weixin },
            prepareInputSource: { _ in attempts += 1; source = target; return .selected },
            currentInputSourceID: { source }, restoreInputSource: { source = $0; return .selected },
            waitForInputSourceActivation: { id, current, _, done in done(current() == id) },
            installMonitor: { _ in nil }, logger: { _ in })
        monitor.handleFunctionKeyPressed(true)
        source = sourceAfterFn
        let retry = sourceAfterFn == "previous"
        #expect(beginInlineSession(monitor) == retry)
        #expect(attempts == (retry ? 2 : 1))
        #expect(source == (retry ? target : "user"))
        monitor.endVoiceSession()
        monitor.handleFunctionKeyPressed(false)
    }

    @Test func ordinaryKeyboardFnLeavesItsInputSourceSelected() throws {
        var source = "previous"
        let target = try #require(OnboardingVoiceTool.weixin.preferredInputSourceID)
        let monitor = PreferredInputSourceMonitor(voiceTool: { .weixin },
            prepareInputSource: { _ in source = target; return .selected }, currentInputSourceID: { source },
            restoreInputSource: { source = $0; return .selected }, installMonitor: { _ in nil }, logger: { _ in })
        monitor.handleFunctionKeyPressed(true)
        #expect(source == target)
        #expect(monitor.functionKeyIsPressedForDiagnostics)
        monitor.handleFunctionKeyPressed(false)
        #expect(source == target)
    }

    @Test func delayedResultRemainsAttachedAfterKeyUpAndMonitorStop() throws {
        let (model, _) = makeModel()
        let target = try #require(OnboardingVoiceTool.weixin.preferredInputSourceID)
        var source = "previous"
        var restores = 0
        model.preferredInputSourceMonitor = PreferredInputSourceMonitor(
            voiceTool: { .weixin },
            prepareInputSource: { _ in source = target; return .selected },
            currentInputSourceID: { source },
            restoreInputSource: { source = $0; restores += 1; return .selected },
            waitForInputSourceActivation: { _, _, continuing, done in done(continuing()) },
            installMonitor: { _ in nil }, logger: { _ in })
        #expect(model.updateVoiceKeyState(streaming: true, forceSoftware: true,
            keySetter: { _, _ in true }))
        #expect(model.updateVoiceKeyState(streaming: false, forceSoftware: true,
            keySetter: { _, _ in true }))
        model.preferredInputSourceMonitor.stop()
        // A recognition result can arrive after both recording and monitoring
        // have ended. Its input method must still be the selected text client.
        #expect(source == target)
        #expect(restores == 0)
        #expect(!model.voiceKeyLatch.isHeld)
    }

    @Test func monitorStopDuringSubmittedVoiceRetainsSourceAndUserSelection() throws {
        let target = try #require(OnboardingVoiceTool.weixin.preferredInputSourceID)
        for userChanged in [false, true] {
            var source = "previous"
            var restores = 0
            let monitor = PreferredInputSourceMonitor(voiceTool: { .weixin },
                prepareInputSource: { _ in source = target; return .selected },
                currentInputSourceID: { source },
                restoreInputSource: { source = $0; restores += 1; return .selected },
                waitForInputSourceActivation: { _, _, continuing, done in done(continuing()) },
                installMonitor: { _ in nil }, logger: { _ in })
            #expect(beginInlineSession(monitor))
            monitor.markVoiceTriggerSubmitted()
            if userChanged { source = "user_selected" }
            monitor.stop()
            monitor.endVoiceSession()
            #expect(source == (userChanged ? "user_selected" : target))
            #expect(restores == 0)
        }
    }

    @Test func unsubmittedSessionRollsBackAndDoesNotAffectLaterSuccessfulSession() throws {
        let target = try #require(OnboardingVoiceTool.weixin.preferredInputSourceID)
        var source = "previous"
        var restored: [String] = []
        let monitor = PreferredInputSourceMonitor(voiceTool: { .weixin },
            prepareInputSource: { _ in source = target; return .selected },
            currentInputSourceID: { source },
            restoreInputSource: { restored.append($0); source = $0; return .selected },
            waitForInputSourceActivation: { _, _, continuing, done in done(continuing()) },
            installMonitor: { _ in nil }, logger: { _ in })
        #expect(beginInlineSession(monitor))
        monitor.endVoiceSession()
        #expect(source == "previous")
        #expect(restored == ["previous"])
        #expect(beginInlineSession(monitor))
        monitor.markVoiceTriggerSubmitted()
        monitor.endVoiceSession()
        #expect(source == target)
        #expect(restored == ["previous"])
    }

    @Test func standaloneToolsNeverSelectWaitForOrRestoreAnInputSource() {
        for tool in [OnboardingVoiceTool.voiceBuddy, .chatterfly, .typeless, .wisprFlow, .bageshuo, .other] {
            #expect(tool.preferredInputSourceID == nil)
            var sourceOperations = 0
            let monitor = PreferredInputSourceMonitor(voiceTool: { tool },
                prepareInputSource: { _ in sourceOperations += 1; return .failed },
                currentInputSourceID: { sourceOperations += 1; return "previous" },
                restoreInputSource: { _ in sourceOperations += 1; return .failed },
                waitForInputSourceActivation: { _, _, _, done in sourceOperations += 1; done(false) },
                installMonitor: { _ in nil }, logger: { _ in })
            #expect(beginInlineSession(monitor))
            monitor.markVoiceTriggerSubmitted()
            monitor.endVoiceSession()
            monitor.handleFunctionKeyPressed(true)
            monitor.handleFunctionKeyPressed(false)
            monitor.stop()
            #expect(sourceOperations == 0)
        }
    }

    @Test func bothSystemInputMethodsRetainSelectionAfterSuccessfulTrigger() throws {
        for tool in [OnboardingVoiceTool.weixin, .doubao] {
            let target = try #require(tool.preferredInputSourceID)
            var source = "previous"
            var restored: [String] = []
            let monitor = PreferredInputSourceMonitor(voiceTool: { tool },
                prepareInputSource: { _ in source = target; return .selected },
                currentInputSourceID: { source },
                restoreInputSource: { restored.append($0); source = $0; return .selected },
                waitForInputSourceActivation: { _, _, continuing, done in done(continuing()) },
                installMonitor: { _ in nil }, logger: { _ in })
            #expect(beginInlineSession(monitor))
            monitor.markVoiceTriggerSubmitted()
            monitor.endVoiceSession()
            monitor.stop()
            #expect(source == target)
            #expect(restored.isEmpty)
        }
    }

    @Test func modifierDeliveryDiagnosticsStayWithinVoiceAttemptsWithoutAcquiringSyntheticOwners() throws {
        let target = try #require(OnboardingVoiceTool.weixin.preferredInputSourceID)
        var callback: ((PreferredInputSourceMonitor.FunctionKeyEvent) -> Void)?
        var messages: [String] = []
        let monitor = PreferredInputSourceMonitor(voiceTool: { .weixin },
            currentInputSourceID: { target },
            installMonitor: { callback = $0; return NSObject() }, removeMonitor: { _ in },
            logger: { messages.append($0) })
        monitor.start()
        defer { monitor.stop() }
        let observe = try #require(callback)
        let nativeUp = PreferredInputSourceMonitor.FunctionKeyEvent(keyCode: 63, flags: [], marker: 0)
        observe(nativeUp)
        #expect(messages.isEmpty)
        monitor.beginVoiceSession { #expect($0) }
        monitor.markVoiceTriggerSubmitted()
        messages = []
        observe(.init(keyCode: 63, flags: .maskSecondaryFn, marker: KeyboardInjector.orderedVoiceEventMarker))
        #expect(!monitor.functionKeyIsPressedForDiagnostics)
        observe(nativeUp) // Repeated native up used to be invisible to lifecycle logs.
        #expect(messages.count == 2)
        #expect(messages[0].contains("origin=ordered_voice"))
        #expect(messages[1].contains("origin=external"))
        #expect(messages[1].contains("fn_down=false"))
        #expect(messages.allSatisfy { $0.contains("target_response=unknown") })
        observe(.init(keyCode: 0, flags: [], marker: 0))
        observe(.init(keyCode: 63, flags: .maskSecondaryFn, marker: KeyboardInjector.syntheticEventMarker))
        #expect(messages.count == 2)
        monitor.endVoiceSession()
        messages = []
        observe(nativeUp)
        #expect(messages.isEmpty)
        // Key-up observation can arrive after the explicit owner was released.
        observe(.init(keyCode: 63, flags: [], marker: KeyboardInjector.orderedVoiceEventMarker))
        #expect(messages.count == 1)
        #expect(messages[0].contains("origin=ordered_voice"))
    }

    @Test func orderedEventsCannotAcquireAnExtraGlobalFnOwnerAndRemainSynthetic() throws {
        #expect(!PreferredInputSourceMonitor.shouldObserveFunctionEvent(marker: KeyboardInjector.orderedVoiceEventMarker))
        #expect(PreferredInputSourceMonitor.shouldObserveFunctionEvent(marker: 0))
        // Both software markers must stay outside the physical Fn observer.
        #expect(!PreferredInputSourceMonitor.shouldObserveFunctionEvent(marker: KeyboardInjector.syntheticEventMarker))
        let event = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 63, keyDown: true))
        event.setIntegerValueField(.eventSourceUserData, value: KeyboardInjector.orderedVoiceEventMarker)
        #expect(KeyboardInjector.isSyntheticEvent(event))
        let ordinarySource = try #require(CGEventSource(stateID: .privateState))
        let ordinaryEvent = try #require(CGEvent(keyboardEventSource: ordinarySource, virtualKey: 63, keyDown: true))
        #expect(!KeyboardInjector.isSyntheticEvent(ordinaryEvent))
    }

    @Test func failedSourceSelectionOrFnDownNeverLeavesTheSourceOwned() throws {
        for selection in [OnboardingInputSourceSwitchResult.failed, .selected] {
            let (model, _) = makeModel()
            var source = "previous"
            var posts = 0
            model.preferredInputSourceMonitor = PreferredInputSourceMonitor(
                voiceTool: { .weixin }, prepareInputSource: { tool in
                    if selection == .selected { source = tool.preferredInputSourceID! }
                    return selection
                }, currentInputSourceID: { source }, restoreInputSource: { source = $0; return .selected },
                waitForInputSourceActivation: { _, _, continuing, done in done(continuing()) },
                installMonitor: { _ in nil }, logger: { _ in })
            let started = model.updateVoiceKeyState(streaming: true, forceSoftware: true,
                keySetter: { _, _ in posts += 1; return false })
            #expect(!started)
            #expect(posts == (selection == .selected ? 1 : 0))
            #expect(source == "previous")
            #expect(!model.voiceKeyLatch.isHeld)
            #expect(model.pendingVoiceKeyMode == nil)
        }
    }

    @Test func orderedHardwareFnRequiresNeutralizationAndPostingPermission() {
        #expect(OrderedVoiceActivationPolicy.needsSoftwareFn(mode: .function, tapModeEnabled: false,
            preferredInputSourceID: "weixin"))
        #expect(!OrderedVoiceActivationPolicy.needsSoftwareFn(mode: .function, tapModeEnabled: true,
            preferredInputSourceID: "weixin"))
        #expect(!OrderedVoiceActivationPolicy.needsSoftwareFn(mode: .function, tapModeEnabled: false,
            preferredInputSourceID: nil))
        #expect(!BridgeAppModel.canStartBluetoothVoice(mode: .function, isVoiceKeyNeutralized: false,
            accessibilityGranted: true, requiresOrderedFn: true))
        #expect(!BridgeAppModel.canStartBluetoothVoice(mode: .function, isVoiceKeyNeutralized: true,
            accessibilityGranted: false, requiresOrderedFn: true))
        #expect(BridgeAppModel.canStartBluetoothVoice(mode: .function, isVoiceKeyNeutralized: true,
            accessibilityGranted: true, requiresOrderedFn: true))
        #expect(BridgeAppModel.canStartBluetoothVoice(mode: .function, isVoiceKeyNeutralized: false))
        #expect(VoiceKeySessionPreservationPolicy.shouldPreserveInputSourceSession(latchHeld: true,
            heldMode: .function, pendingMode: nil))
    }

    @Test func repeatedStreamingTransitionsReleaseOnceWithoutRestoringTheSource() throws {
        let (model, _) = makeModel()
        var source = "previous"
        var posts: [Bool] = []
        model.preferredInputSourceMonitor = PreferredInputSourceMonitor(
            voiceTool: { .weixin }, prepareInputSource: { tool in source = tool.preferredInputSourceID!; return .selected },
            currentInputSourceID: { source }, restoreInputSource: { source = $0; return .selected },
            waitForInputSourceActivation: { _, _, continuing, done in done(continuing()) }, installMonitor: { _ in nil }, logger: { _ in })
        let setter: (VoiceKeyMode, Bool) -> Bool = { _, down in posts.append(down); return true }
        let first = model.updateVoiceKeyState(streaming: true, forceSoftware: true, keySetter: setter)
        let second = model.updateVoiceKeyState(streaming: true, forceSoftware: true, keySetter: setter)
        #expect(first && second)
        #expect(source == OnboardingVoiceTool.weixin.preferredInputSourceID)
        #expect(posts == [true])
        let stop = model.updateVoiceKeyState(streaming: false, forceSoftware: true, keySetter: setter)
        #expect(stop)
        #expect(source == OnboardingVoiceTool.weixin.preferredInputSourceID)
        #expect(posts == [true, false])
    }

    @Test func voiceKeyLatchTransitionsRollbackAndReset() {
        var latch = VoiceKeyLatch()
        #expect(!latch.isHeld)
        #expect(latch.transition(streaming: false) == nil)
        #expect(latch.transition(streaming: true) == .press)
        #expect(latch.isHeld)
        #expect(latch.transition(streaming: true) == nil)

        latch.rollback(.press)
        #expect(!latch.isHeld)

        #expect(latch.transition(streaming: true) == .press)
        #expect(latch.transition(streaming: false) == .release)
        #expect(!latch.isHeld)

        latch.rollback(.release)
        #expect(latch.isHeld)

        latch.reset()
        #expect(!latch.isHeld)
    }
    @Test func toolChangesRemainPendingUntilBothRecordingAndKeyCleanupEnd() throws {
        let (model, _) = makeModel()
        model.settings.setAllApplicationIntegrations(enabled: false)
        model.started = true
        model.isStreaming = true
        model.pendingVoiceToolMappingRefresh = true
        var refreshes = 0
        model.flushPendingVoiceToolMappingRefresh(applyMappings: { refreshes += 1 })
        #expect(refreshes == 0)
        model.settings.setOnboardingVoiceTool(.typeless)
        _ = model.voiceKeyLatch.transition(streaming: true)
        model.isStreaming = false
        model.flushPendingVoiceToolMappingRefresh(applyMappings: { refreshes += 1 })
        #expect(refreshes == 0)
        #expect(model.pendingVoiceToolMappingRefresh)
        model.voiceKeyLatch.reset()
        model.isStreaming = true
        model.endVoiceSessionIfNeeded(flushAudio: false, applyPendingMappings: { refreshes += 1 })
        #expect(refreshes == 1)
        #expect(!model.requiresOrderedVoiceFn)
        #expect(!model.pendingVoiceToolMappingRefresh)
        model.flushPendingVoiceToolMappingRefresh(applyMappings: { refreshes += 1 })
        #expect(refreshes == 1)
        model.started = false
    }

    private func finishMode(
        _ settings: AppSettings, tool: OnboardingVoiceTool, shortcut: VoiceKeyMode? = nil
    ) throws {
        settings.setOnboardingVoiceTool(tool)
        let plan = try #require(OnboardingVoicePairingPlan.resolve(
            tool: tool, controlSource: .chromecastRemote, selectedShortcut: shortcut
        ))
        settings.beginOnboardingVoiceTrial(plan)
        settings.verifyOnboardingVoiceBinding()
        settings.completeOnboarding()
    }

    private func addMode(
        _ settings: AppSettings, tool: OnboardingVoiceTool, shortcut: VoiceKeyMode? = nil
    ) throws {
        SettingsPageBehavior.beginIntegrationSetup(
            tool: .unselected, settings: settings, voiceModeIndex: settings.voiceInputModes.entries.count
        )
        try finishMode(settings, tool: tool, shortcut: shortcut)
    }

    @Test func voiceToolStartupLaunchesOnceAndKeyPressDoesNotCheckProcess() throws {
        let (model, _) = makeModel()
        defer { model.started = false }
        var checks = [String]()
        var launches = 0
        var logs = [String]()
        let launcher = model.voiceToolLauncher
        launcher.log = { logs.append($0) }
        launcher.running = { checks.append($0); return false }
        launcher.lookup = { _ in URL(fileURLWithPath: "/VoiceBuddy.app") }
        launcher.launch = { _, complete in launches += 1; complete(true, nil) }
        model.startIfNeeded { _ in }
        #expect(checks.isEmpty)
        model.started = false
        try finishMode(model.settings, tool: .voiceBuddy, shortcut: .suggestedShortcut)
        model.startIfNeeded { _ in }
        model.startIfNeeded { _ in Issue.record("Repeated startup") }
        #expect(model.voiceModeDiagnostic == "mode_index=0 tool=voice_buddy bundle=com.voicebuddy.app")
        #expect(logs.contains { $0.contains("reason=startup") && $0.contains("result=success") })
        model.voiceToolAvailabilityChecker = { _ in .available }
        useReadyDestination(model)
        var edges = [Bool]()
        for down in [true, false, true, false] {
            _ = model.updateVoiceKeyState(streaming: down, forceSoftware: true, keySetter: { _, pressed in
                edges.append(pressed)
                return true
            })
        }
        #expect(edges == [true, false, true, false])
        #expect(checks == ["com.voicebuddy.app"])
        #expect(launches == 1)
    }

    @Test func deferredVoiceModeLaunchIgnoresStaleFailure() throws {
        let (model, _) = makeModel()
        try finishMode(model.settings, tool: .doubao, shortcut: .rightOption)
        try addMode(model.settings, tool: .voiceBuddy)
        model.started = true
        defer { model.started = false }
        model.actionFeedbackCenter = ActionFeedbackCenter(log: { _ in })
        let launcher = model.voiceToolLauncher
        var logs = [String]()
        launcher.log = { logs.append($0) }
        launcher.running = { _ in false }
        launcher.lookup = { _ in URL(fileURLWithPath: "/VoiceBuddy.app") }
        var callbacks = [@MainActor @Sendable (Bool, Error?) -> Void]()
        launcher.launch = { _, complete in callbacks.append(complete) }
        for index in [1, 0, 1, 0] {
            model.isStreaming = true
            model.switchVoiceInputMode(to: index)
            #expect(model.settings.voiceInputModes.activeIndex != index)
            model.endVoiceSessionIfNeeded(flushAudio: false, applyPendingMappings: {})
        }
        #expect(callbacks.count == 1)
        let title = model.actionFeedbackCenter.presentation?.title
        let finishLaunch = try #require(callbacks.first)
        finishLaunch(false, NSError(domain: "Fixture", code: 17))
        #expect(model.actionFeedbackCenter.presentation?.title == title)
        #expect(logs.contains { $0.contains("reason=mode_switch") && $0.contains("error_domain=Fixture error_code=17") })
        model.deleteVoiceInputMode(at: 0)
        try #require(callbacks.count == 2)
        callbacks[1](false, nil)
        #expect(model.actionFeedbackCenter.presentation?.kind == .failure)
    }

    @Test func voiceToolLaunchSkipsRunningMissingAndNonApplicationTools() {
        let launcher = VoiceToolLauncher()
        launcher.running = { $0 == "com.voicebuddy.app" }
        launcher.lookup = { _ in nil }
        launcher.launch = { _, _ in Issue.record("Unexpected application launch") }
        var results = [VoiceToolLauncher.Outcome]()
        for tool in [OnboardingVoiceTool.voiceBuddy, .typeless, .doubao, .macosDictation, .other] {
            launcher.prepare(tool, reason: "startup") { results.append($0) }
        }
        #expect(results == [.available, .missing, .available, .available, .available])
    }

    @Test func stoppedModelIgnoresInFlightLaunchAndEmptyDeleteDoesNotPrepare() throws {
        let (model, _) = makeModel()
        try finishMode(model.settings, tool: .voiceBuddy, shortcut: .suggestedShortcut)
        model.started = true
        model.actionFeedbackCenter = ActionFeedbackCenter(log: { _ in })
        var completion: (@MainActor @Sendable (Bool, Error?) -> Void)?
        var checks = 0
        model.voiceToolLauncher.log = { _ in }
        model.voiceToolLauncher.running = { _ in checks += 1; return false }
        model.voiceToolLauncher.lookup = { _ in URL(fileURLWithPath: "/VoiceBuddy.app") }
        model.voiceToolLauncher.launch = { _, done in completion = done }

        model.prepareSelectedVoiceTool(reason: "startup")
        let finishLaunch = try #require(completion)
        model.started = false
        finishLaunch(false, NSError(domain: "Fixture", code: 23))
        #expect(model.actionFeedbackCenter.presentation == nil)

        model.deleteVoiceInputMode(at: 0)
        model.pendingVoiceToolMappingRefresh = false
        let checksBeforeEmptyDelete = checks
        model.deleteVoiceInputMode(at: 0)
        #expect(!model.pendingVoiceToolMappingRefresh)
        #expect(checks == checksBeforeEmptyDelete)
    }

    @Test func onlyVerifiedModesAreCommittedAndCancelledEditsSurviveRelaunch() throws {
        let (model, defaults) = makeModel()
        let settings = model.settings
        try finishMode(settings, tool: .weixin)
        settings.bypassInputSourceSwitching = true
        try addMode(settings, tool: .doubao, shortcut: .rightOption)
        let saved = settings.voiceInputModes
        #expect(saved.entries.count == 2)
        #expect(saved.activeIndex == 0)
        #expect(settings.onboardingVoiceTool == .weixin)
        #expect(settings.bypassInputSourceSwitching)
        SettingsPageBehavior.beginIntegrationSetup(tool: .doubao, settings: settings, voiceModeIndex: 1)
        #expect(settings.selectedVoiceTrigger.voiceKeyMode == .rightOption)
        settings.setOnboardingVoiceTool(.typeless)
        let plan = try #require(OnboardingVoicePairingPlan.resolve(tool: .typeless, controlSource: .chromecastRemote))
        settings.beginOnboardingVoiceTrial(plan)
        #expect(settings.voiceInputModes == saved)
        settings.verifyOnboardingVoiceBinding()
        let resumed = AppSettings(defaults: defaults)
        #expect(resumed.voiceInputModes == saved)
        resumed.dismissOnboarding()
        #expect(resumed.onboardingVoiceTool == .weixin)
        #expect(resumed.bypassInputSourceSwitching)
        #expect(resumed.voiceInputModes == saved)
        SettingsPageBehavior.beginIntegrationSetup(tool: .doubao, settings: resumed, voiceModeIndex: 1)
        resumed.draftVoiceModeName = "  翻译  "
        try finishMode(resumed, tool: .weixin, shortcut: .leftOption)
        #expect(AppSettings(defaults: defaults).voiceInputModes.entries[1].name == "翻译")
        #expect(resumed.voiceInputModes.entries.count == 2)
        #expect(resumed.voiceInputModes.entries[1].binding.shortcut == .leftOption)
        #expect(resumed.voiceInputModes.active == saved.active)
        SettingsPageBehavior.beginIntegrationSetup(tool: .unselected, settings: resumed, voiceModeIndex: 2)
        resumed.beginOnboardingVoiceTrial(plan)
        resumed.completeOnboarding()
        #expect(resumed.voiceInputModes.entries.count == 2)
    }

    @Test func fiveModesPersistAndDeletePreservesOrAdvancesSelection() throws {
        let (model, defaults) = makeModel()
        let settings = model.settings
        try finishMode(settings, tool: .weixin)
        settings.bypassInputSourceSwitching = true
        try addMode(settings, tool: .doubao, shortcut: .rightOption)
        try addMode(settings, tool: .macosDictation)
        try addMode(settings, tool: .weixin)
        try addMode(settings, tool: .doubao, shortcut: .suggestedShortcut)
        #expect(!settings.voiceInputModes.canAdd)
        SettingsPageBehavior.beginIntegrationSetup(tool: .unselected, settings: settings, voiceModeIndex: 5)
        #expect(settings.isOnboardingComplete)
        #expect(settings.voiceInputModes.entries.count == 5)
        settings.selectVoiceInputMode(1)
        #expect(settings.onboardingVoiceTool == .doubao)
        #expect(!settings.bypassInputSourceSwitching)
        let restored = AppSettings(defaults: defaults)
        #expect(restored.voiceInputModes == settings.voiceInputModes)
        #expect(restored.effectiveVoiceKeyMode == .rightOption)
        restored.removeVoiceInputMode(at: 4)
        restored.removeVoiceInputMode(at: 3)
        restored.removeVoiceInputMode(at: 0)
        #expect(restored.voiceInputModes.activeIndex == 0)
        #expect(restored.onboardingVoiceTool == .doubao)
        restored.removeVoiceInputMode(at: 0)
        #expect(restored.onboardingVoiceTool == .macosDictation)
        #expect(restored.effectiveVoiceTapModeEnabled)
        restored.removeVoiceInputMode(at: 0)
        #expect(restored.voiceInputModes.entries.isEmpty)
        #expect(restored.voiceInputModes.activeIndex == 0)
        #expect(restored.voiceInputModes.active == nil)
        #expect(restored.onboardingVoiceTool == .unselected)
        #expect(restored.verifiedVoiceToolBinding == nil)
        #expect(!restored.voiceTapModeEnabled)
        #expect(!restored.bypassInputSourceSwitching)
        let emptied = AppSettings(defaults: defaults)
        #expect(emptied.voiceInputModes.entries.isEmpty)
        #expect(emptied.voiceInputModes.active == nil)
        #expect(emptied.onboardingVoiceTool == .unselected)
        #expect(emptied.verifiedVoiceToolBinding == nil)
        try addMode(emptied, tool: .weixin)
        #expect(emptied.voiceInputModes.entries.count == 1)
        #expect(emptied.voiceInputModes.activeIndex == 0)
        #expect(emptied.onboardingVoiceTool == .weixin)
        emptied.removeVoiceInputMode(at: 0)
        emptied.restartOnboarding()
        #expect(emptied.replacedVoiceModeOnCompletion == nil)
        try finishMode(emptied, tool: .doubao, shortcut: .rightOption)
        #expect(emptied.voiceInputModes.entries.count == 1)
        #expect(emptied.voiceInputModes.activeIndex == 0)
        #expect(emptied.onboardingVoiceTool == .doubao)
    }

    @Test func fullWizardAddsModeUntilFullThenReplacesFifthAsFreshMode() throws {
        let (model, defaults) = makeModel()
        let settings = model.settings
        settings.applicationLanguage = .simplifiedChinese
        let localization = LocalizationStore(settings: settings)
        let profile = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        settings.selectRemoteProfile(profile)

        settings.draftVoiceModeName = "初始模式"
        try finishMode(settings, tool: .weixin)
        #expect(settings.voiceInputModes.entries.count == 1)
        #expect(settings.voiceInputModes.activeIndex == 0)

        // Fewer than 5 modes: full wizard adds a new mode as fresh and activates it.
        settings.restartOnboarding()
        #expect(settings.draftVoiceModeName.isEmpty)
        #expect(settings.replacedVoiceModeOnCompletion == nil)
        try finishMode(settings, tool: .doubao, shortcut: .rightOption)
        #expect(settings.voiceInputModes.entries.count == 2)
        #expect(settings.voiceInputModes.activeIndex == 1)
        #expect(settings.voiceInputModes.entries[0].name == "初始模式")
        #expect(settings.voiceInputModes.entries[0].binding.tool == .weixin)
        #expect(settings.voiceInputModes.entries[1].name.isEmpty)
        #expect(settings.voiceInputModes.entries[1].binding.tool == .doubao)
        #expect(settings.voiceInputModes.entries[1].binding.shortcut == .rightOption)
        #expect(settings.onboardingVoiceTool == .doubao)

        // Fill up to 5 modes, with a custom name on mode 5.
        try addMode(settings, tool: .macosDictation)
        try addMode(settings, tool: .weixin)
        SettingsPageBehavior.beginIntegrationSetup(tool: .unselected, settings: settings, voiceModeIndex: 4)
        settings.draftVoiceModeName = "第五个模式"
        try finishMode(settings, tool: .doubao, shortcut: .suggestedShortcut)
        settings.selectVoiceInputMode(0)
        #expect(settings.voiceInputModes.entries.count == 5)
        #expect(settings.voiceInputModes.activeIndex == 0)
        let originalFifth = settings.voiceInputModes.entries[4]
        #expect(originalFifth.name == "第五个模式")

        // At 5 modes: full wizard targets mode 5 with a fresh default name and reports replacement.
        settings.restartOnboarding()
        #expect(settings.draftVoiceModeName.isEmpty)
        #expect(settings.replacedVoiceModeOnCompletion == originalFifth)
        let resumed = AppSettings(defaults: defaults)
        #expect(resumed.draftVoiceModeName.isEmpty)
        #expect(resumed.replacedVoiceModeOnCompletion == originalFifth)

        // Dismissing keeps all 5 modes and active selection untouched.
        resumed.dismissOnboarding()
        #expect(resumed.voiceInputModes.entries.count == 5)
        #expect(resumed.voiceInputModes.activeIndex == 0)
        #expect(resumed.voiceInputModes.entries[4] == originalFifth)
        #expect(resumed.replacedVoiceModeOnCompletion == nil)

        // Completing without renaming replaces mode 5 with a default-named entry and activates it.
        resumed.restartOnboarding()
        #expect(resumed.draftVoiceModeName.isEmpty)
        #expect(resumed.replacedVoiceModeOnCompletion == originalFifth)
        try finishMode(resumed, tool: .typeless, shortcut: .leftCommand)
        #expect(resumed.voiceInputModes.entries.count == 5)
        #expect(resumed.voiceInputModes.activeIndex == 4)
        #expect(resumed.voiceInputModes.entries[0].name == "初始模式")
        #expect(resumed.voiceInputModes.entries[4].name.isEmpty)
        #expect(resumed.voiceInputModes.entries[4].displayName(using: localization)
            == VoiceInputMode.defaultName(tool: .typeless, shortcut: .leftCommand, using: localization))
        #expect(resumed.onboardingVoiceTool == .typeless)
        #expect(resumed.replacedVoiceModeOnCompletion == nil)

        // Completing at 5 modes with a new custom name saves that new name on mode 5.
        resumed.restartOnboarding()
        resumed.draftVoiceModeName = "  新五号  "
        try finishMode(resumed, tool: .weixin, shortcut: .leftOption)
        #expect(resumed.voiceInputModes.entries.count == 5)
        #expect(resumed.voiceInputModes.activeIndex == 4)
        #expect(resumed.voiceInputModes.entries[4].name == "新五号")

        // Explicit edit in guide for mode 5 still pre-fills its name and does not mark replacement.
        SettingsPageBehavior.beginIntegrationSetup(tool: .weixin, settings: resumed, voiceModeIndex: 4)
        #expect(resumed.draftVoiceModeName == "新五号")
        #expect(resumed.replacedVoiceModeOnCompletion == nil)
        resumed.dismissOnboarding()
    }

    @Test func defaultVoiceModeNameFollowsVerifiedShortcutUntilRenamed() throws {
        let (model, defaults) = makeModel()
        let settings = model.settings
        settings.applicationLanguage = .simplifiedChinese
        let localization = LocalizationStore(settings: settings)
        try finishMode(settings, tool: .doubao, shortcut: .suggestedShortcut)
        let first = try #require(settings.voiceInputModes.active)
        let tool = localization.text(OnboardingVoiceTool.doubao.titleKey)
        #expect(first.name.isEmpty)
        #expect(first.displayName(using: localization) == "\(tool) · \(VoiceKeyMode.suggestedShortcut.displayName(using: localization))")

        SettingsPageBehavior.beginIntegrationSetup(tool: .doubao, settings: settings, voiceModeIndex: 0)
        settings.draftVoiceModeName = " 豆包翻译 "
        try finishMode(settings, tool: .doubao, shortcut: .rightOption)
        #expect(settings.voiceInputModes.active?.displayName(using: localization) == "豆包翻译")

        SettingsPageBehavior.beginIntegrationSetup(tool: .doubao, settings: settings, voiceModeIndex: 0)
        settings.draftVoiceModeName = ""
        try finishMode(settings, tool: .doubao, shortcut: .rightOption)
        let restored = try #require(AppSettings(defaults: defaults).voiceInputModes.active)
        #expect(restored.name.isEmpty)
        #expect(restored.displayName(using: localization) == "\(tool) · \(VoiceKeyMode.rightOption.displayName(using: localization))")
    }

    @Test func namedModesForOneToolUseDifferentShortcutsAndLatestToast() throws {
        let (model, defaults) = makeModel()
        let settings = model.settings
        settings.applicationLanguage = .simplifiedChinese
        model.actionFeedbackCenter = ActionFeedbackCenter(log: { _ in })
        settings.draftVoiceModeName = "豆包听写"
        try finishMode(settings, tool: .doubao, shortcut: .suggestedShortcut)
        SettingsPageBehavior.beginIntegrationSetup(tool: .unselected, settings: settings, voiceModeIndex: 1)
        #expect(settings.draftVoiceModeName.isEmpty)
        settings.draftVoiceModeName = "豆包翻译"
        try finishMode(settings, tool: .doubao, shortcut: .rightOption)
        model.started = true
        defer { model.started = false }
        model.isStreaming = true
        model.switchVoiceInputMode(to: 1)
        model.endVoiceSessionIfNeeded(flushAudio: false, applyPendingMappings: {})
        #expect(model.actionFeedbackCenter.presentation?.title == "已切换到 豆包翻译")
        let translation = ConfiguredButtonAction(action: .selectVoiceMode, shortcut: nil, voiceModeIndex: 1)
        #expect(model.performExternalConfiguredAction(translation))
        #expect(model.actionFeedbackCenter.presentation?.title == "当前已是「豆包翻译」")
        #expect(AppSettings(defaults: defaults).effectiveVoiceKeyMode == .rightOption)
        model.isStreaming = true
        #expect(model.performExternalConfiguredAction(.init(action: .cycleVoiceInputMode, shortcut: nil)))
        model.endVoiceSessionIfNeeded(flushAudio: false, applyPendingMappings: {})
        #expect(model.actionFeedbackCenter.presentation?.title.contains("豆包听写") == true)
        #expect(settings.effectiveVoiceKeyMode == .suggestedShortcut)
        model.isStreaming = true
        model.switchVoiceInputMode(to: 1)
        model.switchVoiceInputMode(to: 0)
        #expect(model.actionFeedbackCenter.presentation?.title == "当前已是「豆包听写」")
        #expect(model.pendingVoiceModeChange == nil)
        var refreshes = 0
        model.endVoiceSessionIfNeeded(flushAudio: false, applyPendingMappings: { refreshes += 1 })
        #expect(refreshes == 0)
        #expect(settings.voiceInputModes.activeIndex == 0)
        SettingsPageBehavior.beginIntegrationSetup(tool: .doubao, settings: settings, voiceModeIndex: 1)
        #expect(settings.draftVoiceModeName == "豆包翻译")
        settings.draftVoiceModeName = "取消修改"
        settings.dismissOnboarding()
        #expect(settings.voiceInputModes.entries[1].name == "豆包翻译")
    }

    @Test func directMappingPersistsAndUsesCurrentNameInSearch() throws {
        let (model, defaults) = makeModel()
        let settings = model.settings
        let id = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        settings.selectRemoteProfile(id)
        settings.draftVoiceModeName = "豆包翻译"
        try finishMode(settings, tool: .doubao, shortcut: .rightOption)
        try addMode(settings, tool: .weixin)
        try addMode(settings, tool: .macosDictation)
        let gestures: [ButtonTrigger] = [.singleClick, .doubleClick, .longPress]
        for (index, trigger) in gestures.enumerated() {
            let target = ShortcutEditingTarget(button: .home, trigger: trigger)
            let original = settings.configuredAction(for: .home, trigger: trigger, profileID: id, applicationScope: .disabled)
            var draft = MappingDraft(profileID: id, bundleID: nil, target: target,
                                     original: original, action: .selectVoiceMode)
            #expect(!draft.apply(to: settings, bundleID: nil, target: target))
            draft.value.voiceModeIndex = 4
            #expect(!draft.apply(to: settings, bundleID: nil, target: target))
            draft.value.voiceModeIndex = index
            #expect(draft.apply(to: settings, bundleID: nil, target: target))
        }
        let restored = AppSettings(defaults: defaults)
        for (index, trigger) in gestures.enumerated() {
            let saved = restored.configuredAction(for: .home, trigger: trigger, profileID: id, applicationScope: .disabled)
            #expect(saved.action == .selectVoiceMode)
            #expect(saved.voiceModeIndex == index)
        }
        let localization = LocalizationStore(settings: restored)
        localization.select(.simplifiedChinese)
        #expect(ButtonAction.selectVoiceMode.displayName(using: localization) == "切换到指定语音集成模式")
        #expect(localization.voiceModeActionName(at: 0) == "切换到模式 1 · 豆包翻译")
        #expect(MappingActionFilter.matches(.selectVoiceMode, query: "翻译", using: localization))
        localization.select(.english)
        #expect(localization.voiceModeActionName(at: 4) == "Switch to Mode 5 · Unavailable")
    }

    @Test func directVoiceActionUsesExistingPositionsAndSharesPendingSelection() throws {
        let (model, defaults) = makeModel()
        let settings = model.settings
        settings.hideAllActionFeedback = true
        let fifth = ConfiguredButtonAction(action: .selectVoiceMode, shortcut: nil, voiceModeIndex: 4)
        let first = ConfiguredButtonAction(action: .selectVoiceMode, shortcut: nil, voiceModeIndex: 0)
        let cycle = ConfiguredButtonAction(action: .cycleVoiceInputMode, shortcut: nil)
        for count in 0...5 {
            let choices = ButtonAction.pickerActions(
                installedBundleIdentifiers: [], current: .disabled, voiceModeCount: count
            )
            #expect(choices.filter { $0 == .selectVoiceMode }.count == (count == 0 ? 0 : 1))
        }
        try finishMode(settings, tool: .weixin)
        for _ in 1..<5 { try addMode(settings, tool: .doubao, shortcut: .rightOption) }
        model.started = true
        defer { model.started = false }
        model.isStreaming = true
        #expect(model.performExternalConfiguredAction(fifth))
        #expect(settings.voiceInputModes.activeIndex == 0)
        #expect(model.performExternalConfiguredAction(cycle))
        #expect(model.pendingVoiceModeChange == nil)
        #expect(model.performExternalConfiguredAction(fifth))
        model.endVoiceSessionIfNeeded(flushAudio: false, applyPendingMappings: {})
        #expect(AppSettings(defaults: defaults).voiceInputModes.activeIndex == 4)
        #expect(model.performExternalConfiguredAction(fifth))
        #expect(settings.voiceInputModes.activeIndex == 4)
        model.isStreaming = true
        #expect(model.performExternalConfiguredAction(first))
        model.endVoiceSessionIfNeeded(flushAudio: false, applyPendingMappings: {})
        settings.removeVoiceInputMode(at: 4)
        #expect(!model.performExternalConfiguredAction(fifth))
        #expect(settings.voiceInputModes.activeIndex == 0)
    }

    @Test func cycleActionWaitsForReleaseAndUsesLastRequestedMode() throws {
        let (model, defaults) = makeModel()
        let settings = model.settings
        settings.hideAllActionFeedback = true
        let cycle = ConfiguredButtonAction(action: .cycleVoiceInputMode, shortcut: nil)
        try finishMode(settings, tool: .weixin)
        #expect(!model.performExternalConfiguredAction(cycle))
        try addMode(settings, tool: .doubao, shortcut: .rightOption)
        model.started = true
        defer { model.started = false }
        model.isStreaming = true
        _ = model.voiceKeyLatch.transition(streaming: true)
        #expect(model.performExternalConfiguredAction(cycle, sender: { _, _ in
            Issue.record("Cycling must not send a keyboard shortcut")
            return false
        }))
        var refreshes = 0
        model.endVoiceSessionIfNeeded(flushAudio: false, applyPendingMappings: { refreshes += 1 })
        #expect(settings.onboardingVoiceTool == .weixin)
        #expect(refreshes == 0)
        model.voiceKeyLatch.reset()
        model.flushPendingVoiceToolMappingRefresh(applyMappings: { refreshes += 1 })
        #expect(refreshes == 1)
        #expect(AppSettings(defaults: defaults).onboardingVoiceTool == .doubao)
        model.isStreaming = true
        #expect(model.performExternalConfiguredAction(cycle))
        #expect(model.performExternalConfiguredAction(cycle))
        #expect(model.pendingVoiceModeChange == nil)
        #expect(model.performExternalConfiguredAction(cycle))
        model.endVoiceSessionIfNeeded(flushAudio: false, applyPendingMappings: { refreshes += 1 })
        #expect(settings.onboardingVoiceTool == .weixin)
        #expect(refreshes == 2)
        try addMode(settings, tool: .macosDictation)
        for target in [1, 2, 0] {
            model.isStreaming = true
            #expect(model.performExternalConfiguredAction(cycle))
            model.endVoiceSessionIfNeeded(flushAudio: false, applyPendingMappings: { refreshes += 1 })
            #expect(settings.voiceInputModes.activeIndex == target)
            #expect(settings.verifiedVoiceToolBinding == settings.voiceInputModes.active?.binding)
        }
        model.isStreaming = true
        #expect(model.performExternalConfiguredAction(cycle))
        SettingsPageBehavior.beginIntegrationSetup(tool: .weixin, settings: settings, voiceModeIndex: 0)
        #expect(model.pendingVoiceModeChange == nil)
        #expect(!model.performExternalConfiguredAction(cycle))
        settings.dismissOnboarding()
        model.endVoiceSessionIfNeeded(flushAudio: false, applyPendingMappings: { refreshes += 1 })
        #expect(settings.voiceInputModes.activeIndex == 0)
    }

    @Test func addingModeClearsStaleDraftNameAndDeletingFollowsBusyGuard() throws {
        let (model, defaults) = makeModel()
        let settings = model.settings
        try finishMode(settings, tool: .weixin)
        try addMode(settings, tool: .doubao, shortcut: .rightOption)

        // Simulate a stale draft left behind alongside an existing return configuration.
        settings.preserveCompletedOnboarding(returnSection: .integration)
        settings.draftVoiceModeName = "过期草稿"
        #expect(defaults.string(forKey: AppSettings.Keys.draftVoiceModeName) == "过期草稿")
        settings.completeOnboarding()
        SettingsPageBehavior.beginIntegrationSetup(tool: .unselected, settings: settings, voiceModeIndex: 2)
        #expect(settings.draftVoiceModeName.isEmpty)
        settings.dismissOnboarding()

        // Deletion is blocked while voice configuration is busy, and succeeds when idle even if not started.
        model.started = false
        model.isStreaming = true
        model.deleteVoiceInputMode(at: 0)
        #expect(settings.voiceInputModes.entries.count == 2)
        model.isStreaming = false

        settings.selectVoiceInputMode(1)
        model.deleteVoiceInputMode(at: 1)
        #expect(settings.voiceInputModes.entries.count == 1)
        #expect(settings.voiceInputModes.activeIndex == 0)
        #expect(settings.onboardingVoiceTool == .weixin)
        #expect(model.pendingVoiceToolMappingRefresh)
    }

    @Test func perModeBypassToggleUpdatesInactiveAndActiveIMEEntriesOnly() throws {
        let (model, _) = makeModel()
        let settings = model.settings
        try finishMode(settings, tool: .weixin)
        try addMode(settings, tool: .doubao, shortcut: .rightOption)
        try addMode(settings, tool: .macosDictation)

        #expect(settings.voiceInputModes.activeIndex == 0)
        #expect(!settings.bypassInputSourceSwitching)

        // Updating an inactive IME mode keeps active bypass unchanged until switched.
        settings.setBypassInputSourceSwitching(true, forVoiceModeAt: 1)
        #expect(settings.voiceInputModes.entries[1].bypassInputSourceSwitching)
        #expect(!settings.voiceInputModes.entries[0].bypassInputSourceSwitching)
        #expect(!settings.bypassInputSourceSwitching)

        // Updating the active IME mode syncs both the entry and live setting.
        settings.setBypassInputSourceSwitching(true, forVoiceModeAt: 0)
        #expect(settings.voiceInputModes.entries[0].bypassInputSourceSwitching)
        #expect(settings.bypassInputSourceSwitching)

        // Switching applies the saved inactive flag.
        settings.setBypassInputSourceSwitching(false, forVoiceModeAt: 1)
        settings.selectVoiceInputMode(1)
        #expect(!settings.bypassInputSourceSwitching)

        // Non-IME mode is ignored.
        settings.setBypassInputSourceSwitching(true, forVoiceModeAt: 2)
        #expect(!settings.voiceInputModes.entries[2].bypassInputSourceSwitching)
    }

    @Test @MainActor func updateVoiceInputModeNamePersistsNormalizedAliasAndRestoresDefault() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        try finishMode(settings, tool: .weixin)
        try addMode(settings, tool: .doubao, shortcut: .rightOption)
        let localization = LocalizationStore(settings: settings)
        let defaultName = VoiceInputMode.defaultName(tool: .doubao, shortcut: .rightOption, using: localization)

        settings.updateVoiceInputModeName("  豆包翻译  ", at: 1)
        #expect(settings.voiceInputModes.entries[1].name == "豆包翻译")
        #expect(localization.voiceModeNames[1] == "豆包翻译")

        let reloaded = AppSettings(defaults: defaults)
        #expect(reloaded.voiceInputModes.entries[1].name == "豆包翻译")

        settings.updateVoiceInputModeName("   ", at: 1)
        #expect(settings.voiceInputModes.entries[1].name == "")
        #expect(localization.voiceModeNames[1] == defaultName)

        settings.updateVoiceInputModeName("临时名称", at: 1)
        settings.updateVoiceInputModeName(nil, at: 1)
        #expect(settings.voiceInputModes.entries[1].name == "")
        #expect(localization.voiceModeNames[1] == defaultName)

        // Out-of-bounds indices are safely ignored.
        settings.updateVoiceInputModeName("Invalid", at: -1)
        settings.updateVoiceInputModeName("Invalid", at: 99)
        #expect(settings.voiceInputModes.entries.count == 2)
    }

    @Test func voiceModeActionMenuLocalizationKeysResolveInBothLanguages() {
        let localization = LocalizationStore(settings: AppSettings(defaults: EphemeralUserDefaults()))
        for key in [
            "voice_mode.rename",
            "voice_mode.actions",
            "voice_mode.edit",
            "voice_mode.activate",
            "voice_mode.remove_last_detail",
            "onboarding.summary.replace_last_voice_mode_hint",
        ] {
            localization.select(.english)
            let en = localization.text(key)
            localization.select(.simplifiedChinese)
            let zh = localization.text(key)
            #expect(en != key)
            #expect(zh != key)
            #expect(en != zh)
        }
    }

    @Test func voiceModeShortcutsListDirectAndCycleMappingsAcrossScopes() throws {
        let (model, _) = makeModel()
        let settings = model.settings
        try finishMode(settings, tool: .weixin)
        let profileID = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        settings.selectRemoteProfile(profileID)
        let localization = LocalizationStore(settings: settings)

        // Chromecast G9N9N defaults Home long press to cycling voice input modes.
        #expect(settings.voiceModeShortcuts() == [
            VoiceModeShortcut(bundleID: nil, button: .home, trigger: .longPress, destination: .cycle),
        ])
        settings.setBaseBinding(
            ConfiguredButtonAction(action: .disabled, shortcut: nil),
            for: .home,
            trigger: .longPress,
            profileID: profileID
        )
        #expect(settings.voiceModeShortcuts().isEmpty)

        // Assign Home long press on the base mapping.
        settings.setBaseBinding(
            ConfiguredButtonAction(action: .cycleVoiceInputMode, shortcut: nil),
            for: .home,
            trigger: .longPress,
            profileID: profileID
        )
        // A per-application override should appear under its app scope without duplicating inherited global gestures.
        let bundleID = "com.example.cycle-override"
        settings.addApplicationButtonProfile(bundleID: bundleID, name: "Example App")
        settings.setApplicationScopedAction(
            ConfiguredButtonAction(action: .cycleVoiceInputMode, shortcut: nil),
            bundleID: bundleID,
            button: .back,
            trigger: .doubleClick
        )

        let existingMode = ConfiguredButtonAction(action: .selectVoiceMode, shortcut: nil, voiceModeIndex: 0)
        let missingMode = ConfiguredButtonAction(action: .selectVoiceMode, shortcut: nil, voiceModeIndex: 4)
        settings.setBaseBinding(existingMode, for: .ok, trigger: .longPress, profileID: profileID)
        settings.setBaseBinding(missingMode, for: .back, trigger: .singleClick, profileID: profileID)
        settings.setApplicationScopedAction(missingMode, bundleID: bundleID, button: .home, trigger: .longPress)
        settings.setBaseBinding(missingMode, for: .up, trigger: .doubleClick, profileID: profileID)
        settings.setBaseBinding(.init(action: .directPassthrough, shortcut: nil),
                                for: .up, trigger: .singleClick, profileID: profileID)

        let shortcuts = settings.voiceModeShortcuts()
        #expect(shortcuts == [
            VoiceModeShortcut(bundleID: nil, button: .home, trigger: .longPress, destination: .cycle),
            VoiceModeShortcut(bundleID: nil, button: .ok, trigger: .longPress, destination: .mode(0)),
            VoiceModeShortcut(bundleID: nil, button: .back, trigger: .singleClick, destination: .mode(4)),
            VoiceModeShortcut(bundleID: bundleID, button: .back, trigger: .doubleClick, destination: .cycle),
            VoiceModeShortcut(bundleID: bundleID, button: .home, trigger: .longPress, destination: .mode(4)),
        ])
        let globalCycle = shortcuts[0]
        let globalExisting = shortcuts[1]
        let globalMissing = shortcuts[2]
        let appCycle = shortcuts[3]
        for language in [AppLanguage.simplifiedChinese, .english] {
            localization.select(language)
            #expect(globalCycle.scopeTitle(using: settings, localization: localization)
                == localization.text("button_mapping.app_scope.all_apps"))
            #expect(appCycle.scopeTitle(using: settings, localization: localization) == "Example App")
            #expect(globalCycle.targetTitle(using: localization) == localization.text("voice_mode.shortcuts.cycle"))
            #expect(globalExisting.targetTitle(using: localization)
                == settings.voiceInputModes.entries[0].displayName(using: localization))
            #expect(globalMissing.targetTitle(using: localization).contains(localization.text("voice_mode.unavailable")))
            let actionName = localization.text("action.select_voice_input_mode")
            #expect(VoiceModeShortcut(bundleID: nil, button: .home, trigger: .longPress, destination: .mode(nil))
                .targetTitle(using: localization) == actionName)
            #expect(VoiceModeShortcut(bundleID: nil, button: .home, trigger: .longPress, destination: .mode(VoiceInputModes.limit + 1))
                .targetTitle(using: localization) == actionName)
        }
    }

    @Test func voiceModeShortcutsByRemoteListsEveryConfiguredRemoteIncludingAppOverrides() throws {
        let (model, _) = makeModel()
        let settings = model.settings
        try finishMode(settings, tool: .weixin)
        let remote1ID = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        let remote2ID = settings.registerBluetoothRemote(identifier: UUID(), model: .g10sProBT)
        let localization = LocalizationStore(settings: settings)
        let selectMode0 = ConfiguredButtonAction(action: .selectVoiceMode, shortcut: nil, voiceModeIndex: 0)

        let remote1BundleID = "com.example.remote1-app"
        settings.selectRemoteProfile(remote1ID)
        settings.addApplicationButtonProfile(bundleID: remote1BundleID, name: "Remote One App")
        settings.setApplicationScopedAction(
            selectMode0,
            bundleID: remote1BundleID,
            button: .back,
            trigger: .doubleClick
        )
        // Secondary override hidden by single-click direct passthrough on non-selected remote.
        settings.setApplicationScopedAction(
            selectMode0,
            bundleID: remote1BundleID,
            button: .up,
            trigger: .longPress
        )
        settings.setApplicationScopedAction(
            ConfiguredButtonAction(action: .directPassthrough, shortcut: nil),
            bundleID: remote1BundleID,
            button: .up,
            trigger: .singleClick
        )

        let remote2BundleID = "com.example.remote2-app"
        settings.selectRemoteProfile(remote2ID)
        settings.addApplicationButtonProfile(bundleID: remote2BundleID, name: "Remote Two App")
        settings.setApplicationScopedAction(
            selectMode0,
            bundleID: remote2BundleID,
            button: .ok,
            trigger: .longPress
        )

        let expectedRemote1Shortcuts = [
            VoiceModeShortcut(bundleID: nil, button: .home, trigger: .longPress, destination: .cycle),
            VoiceModeShortcut(bundleID: remote1BundleID, button: .back, trigger: .doubleClick, destination: .mode(0)),
        ]
        let expectedRemote2Shortcuts = [
            VoiceModeShortcut(bundleID: nil, button: .mute, trigger: .longPress, destination: .cycle),
            VoiceModeShortcut(bundleID: remote2BundleID, button: .ok, trigger: .longPress, destination: .mode(0)),
        ]

        let rows = settings.voiceModeShortcutsByRemote()
        #expect(rows.map(\.id) == [remote1ID, remote2ID])
        #expect(rows[0].shortcuts == expectedRemote1Shortcuts)
        #expect(rows[1].shortcuts == expectedRemote2Shortcuts)
        #expect(rows[0].shortcuts[1].scopeTitle(using: settings, profileID: remote1ID, localization: localization)
            == "Remote One App")
        #expect(rows[1].shortcuts[1].scopeTitle(using: settings, profileID: remote2ID, localization: localization)
            == "Remote Two App")
        #expect(!settings.isApplicationOverride(
            bundleID: remote1BundleID, button: .up, trigger: .longPress, profileID: remote1ID
        ))
        #expect(settings.isApplicationOverride(
            bundleID: remote1BundleID, button: .back, trigger: .doubleClick, profileID: remote1ID
        ))
        let unknownID = UUID()
        #expect(settings.voiceModeShortcuts(for: unknownID).isEmpty)
        #expect(!settings.isApplicationOverride(
            bundleID: remote2BundleID, button: .ok, trigger: .longPress, profileID: unknownID
        ))

        let remote1Profile = try #require(settings.remoteDeviceProfiles.first(where: { $0.id == remote1ID }))
        let remote2Profile = try #require(settings.remoteDeviceProfiles.first(where: { $0.id == remote2ID }))
        let reordered = settings.voiceModeShortcutsByRemote(for: [remote2Profile, remote1Profile])
        #expect(reordered.map(\.id) == [remote2ID, remote1ID])
        #expect(reordered[0].shortcuts == expectedRemote2Shortcuts)
        #expect(reordered[1].shortcuts == expectedRemote1Shortcuts)

        // Clearing all voice mode shortcuts on remote 2 omits it while keeping remote 1.
        settings.setBaseBinding(
            ConfiguredButtonAction(action: .disabled, shortcut: nil),
            for: .mute,
            trigger: .longPress,
            profileID: remote2ID
        )
        settings.removeApplicationButtonProfile(bundleID: remote2BundleID)
        let afterRemote2Cleared = settings.voiceModeShortcutsByRemote()
        #expect(afterRemote2Cleared.map(\.id) == [remote1ID])
        #expect(afterRemote2Cleared[0].shortcuts == expectedRemote1Shortcuts)

        // Clearing all voice mode shortcuts on remote 1 leaves the list empty.
        settings.selectRemoteProfile(remote1ID)
        settings.setBaseBinding(
            ConfiguredButtonAction(action: .disabled, shortcut: nil),
            for: .home,
            trigger: .longPress,
            profileID: remote1ID
        )
        settings.removeApplicationButtonProfile(bundleID: remote1BundleID)
        #expect(settings.voiceModeShortcutsByRemote().isEmpty)
    }

    @Test func lateSelectionReceivesAFullSettlingIntervalWithoutBlocking() {
        var time: TimeInterval = 0
        var queued: (() -> Void)?
        var result: Bool?
        PreferredInputSourceMonitor.waitForActivation(
            target: "target", current: { time >= 0.49 ? "target" : "previous" }, shouldContinue: { true },
            now: { time }, schedule: { _, work in queued = work }, completion: { result = $0 })
        #expect(result == nil)
        while let check = queued {
            queued = nil
            time += 0.01
            check()
        }
        #expect(result == true)
        #expect(time >= 0.54 && time <= 0.550000001)
    }

    @Test func selectionAfterDeadlineAndCancelledActivationFailOnce() {
        for cancelled in [false, true] {
            var time: TimeInterval = 0
            var queued: (() -> Void)?
            var results: [Bool] = []
            PreferredInputSourceMonitor.waitForActivation(
                target: "target", current: { time >= 0.51 ? "target" : "previous" },
                shouldContinue: { !cancelled || time < 0.1 }, now: { time },
                schedule: { _, work in queued = work }, completion: { results.append($0) })
            while let check = queued {
                queued = nil
                time += 0.01
                check()
            }
            #expect(results == [false])
            #expect(time < (cancelled ? 0.12 : 0.51))
        }
    }

    @Test func cancelledDeferredActivationCannotPostOrMutateNewSession() throws {
        let (model, _) = makeModel()
        model.settings.setApplicationIntegration(.antigravity, enabled: true)
        var resyncFlags: [Bool] = []
        let controller = ApplicationIntegrationController(
            settings: model.settings,
            notifications: NotificationCenter(),
            frontmost: { (ApplicationIntegration.antigravity.bundleIdentifier, 42) },
            focusWithResync: { _, _, resync, done in
                resyncFlags.append(resync)
                done(.preserved)
                return ScheduledOperation {}
            },
            onStateChange: { model.recordApplicationIntegrationStatus($0) }
        )
        model.applicationIntegrationController = controller
        controller.start()
        defer { controller.stop() }
        var source = "previous"
        var confirmations: [(Bool) -> Void] = []
        var posted: [Bool] = []
        model.preferredInputSourceMonitor = PreferredInputSourceMonitor(
            voiceTool: { .weixin }, prepareInputSource: { tool in source = tool.preferredInputSourceID!; return .selected },
            currentInputSourceID: { source }, restoreInputSource: { source = $0; return .selected },
            waitForInputSourceActivation: { _, _, _, done in confirmations.append(done) },
            installMonitor: { _ in nil }, logger: { _ in })
        let setter: (VoiceKeyMode, Bool) -> Bool = { _, down in posted.append(down); return true }
        #expect(model.updateVoiceKeyState(streaming: true, forceSoftware: true, keySetter: setter))
        #expect(posted.isEmpty)
        #expect(model.voiceSession.commandAudio.isWaiting)
        #expect(model.updateVoiceKeyState(streaming: false, forceSoftware: true, keySetter: setter))
        #expect(model.updateVoiceKeyState(streaming: true, forceSoftware: true, keySetter: setter))
        confirmations[0](true)
        #expect(posted.isEmpty)
        #expect(resyncFlags.isEmpty)
        #expect(model.preferredInputSourceMonitor.lastExplicitVoiceSessionSwitchedInputSource == true)
        #expect(model.pendingVoiceKeyMode == .function)
        confirmations[1](true)
        #expect(resyncFlags == [true])
        #expect(posted == [true])
        #expect(model.heldVoiceKeyMode == .function)
        #expect(model.updateVoiceKeyState(streaming: false, forceSoftware: true, keySetter: setter))
        #expect(posted == [true, false])
    }

    @Test func unavailableInputSourceTriggersThrottledPromptWithoutPostingVoiceKey() throws {
        let (model, _) = makeModel()
        model.settings.setOnboardingVoiceTool(.doubao)
        var failures: [(OnboardingVoiceTool, OnboardingInputSourceSwitchResult)] = []
        model.preferredInputSourceMonitor = PreferredInputSourceMonitor(
            voiceTool: { .doubao },
            prepareInputSource: { _ in .unavailable },
            currentInputSourceID: { "com.apple.keylayout.ABC" },
            restoreInputSource: { _ in .selected },
            waitForInputSourceActivation: { _, _, _, done in done(false) },
            installMonitor: { _ in nil },
            logger: { _ in },
            onSourcePreparationFailure: { [weak model] tool, result in
                failures.append((tool, result))
                model?.handleInputSourcePreparationFailure(for: tool, result: result, now: 100)
            }
        )
        var posted: [Bool] = []
        #expect(!model.updateVoiceKeyState(streaming: true, forceSoftware: true,
            keySetter: { _, down in posted.append(down); return true }))
        #expect(posted.isEmpty)
        #expect(failures.count == 1 && failures[0].0 == .doubao && failures[0].1 == .unavailable)
        #expect(model.unavailableVoiceToolPrompt == BridgeAppModel.VoiceToolUnavailablePrompt(
            tool: .doubao, reason: .unavailable))

        // Production mapping ignores non-failure switch results and enforces 10s per-tool throttling across reasons.
        for ignored in [OnboardingInputSourceSwitchResult.selected, .notSelected, .notApplicable] {
            model.unavailableVoiceToolPrompt = nil
            model.handleInputSourcePreparationFailure(for: .doubao, result: ignored, now: 120)
            #expect(model.unavailableVoiceToolPrompt == nil)
        }
        model.handleInputSourcePreparationFailure(for: .doubao, result: .failed, now: 105)
        #expect(model.unavailableVoiceToolPrompt == nil)
        model.handleInputSourcePreparationFailure(for: .weixin, result: .failed, now: 106)
        #expect(model.unavailableVoiceToolPrompt == BridgeAppModel.VoiceToolUnavailablePrompt(
            tool: .weixin, reason: .switchFailed))
        model.unavailableVoiceToolPrompt = nil
        model.handleInputSourcePreparationFailure(for: .doubao, result: .failed, now: 111)
        #expect(model.unavailableVoiceToolPrompt == BridgeAppModel.VoiceToolUnavailablePrompt(
            tool: .doubao, reason: .switchFailed))
    }

    @Test func missingApplicationVoiceToolTriggersPromptAndBlocksAllTriggerModes() throws {
        let (model, _) = makeModel()

        var available = false
        model.voiceToolAvailabilityChecker = { _ in available ? .available : .notInstalled }

        let cases: [(OnboardingVoiceTool, VoiceKeyMode, Bool, Bool)] = [
            (.chatterfly, .suggestedShortcut, false, true),
            (.voiceBuddy, .function, false, false),
            (.bageshuo, .function, true, true),
            (.typeless, .function, true, true),
        ]
        for (tool, mode, tapMode, forceSoftware) in cases {
            model.settings.setOnboardingVoiceTool(tool)
            model.settings.voiceKeyMode = mode
            model.settings.voiceTapModeEnabled = tapMode
            model.unavailableVoiceToolPrompt = nil
            var posted: [Bool] = []
            var completionResult: Bool?
            #expect(!model.updateVoiceKeyState(
                streaming: true,
                forceSoftware: forceSoftware,
                keySetter: { _, down in posted.append(down); return true },
                completion: { completionResult = $0 }
            ))
            #expect(completionResult == false)
            #expect(posted.isEmpty)
            #expect(model.unavailableVoiceToolPrompt == BridgeAppModel.VoiceToolUnavailablePrompt(
                tool: tool,
                reason: .applicationUnavailable
            ))
        }

        available = true
        model.settings.setOnboardingVoiceTool(.chatterfly)
        model.settings.voiceKeyMode = .suggestedShortcut
        model.settings.voiceTapModeEnabled = false
        model.unavailableVoiceToolPrompt = nil
        var posted: [Bool] = []
        #expect(model.updateVoiceKeyState(
            streaming: true,
            forceSoftware: true,
            keySetter: { _, down in posted.append(down); return true }
        ))
        #expect(posted == [true])
        #expect(model.unavailableVoiceToolPrompt == nil)
        #expect(model.updateVoiceKeyState(
            streaming: false,
            forceSoftware: true,
            keySetter: { _, down in posted.append(down); return true }
        ))
    }

    @Test func asyncActivationTimeoutNotifiesFailureAndCancellationStaysSilent() throws {
        let target = try #require(OnboardingVoiceTool.doubao.preferredInputSourceID)
        var source = "previous"
        var restored: [String] = []
        var finishWait: ((Bool) -> Void)?
        var failures: [(OnboardingVoiceTool, OnboardingInputSourceSwitchResult)] = []
        let monitor = PreferredInputSourceMonitor(
            voiceTool: { .doubao },
            prepareInputSource: { _ in source = target; return .selected },
            currentInputSourceID: { source },
            restoreInputSource: { id in restored.append(id); source = id; return .selected },
            waitForInputSourceActivation: { _, _, _, done in finishWait = done },
            installMonitor: { _ in nil },
            logger: { _ in },
            onSourcePreparationFailure: { tool, result in failures.append((tool, result)) }
        )

        var readyResults: [Bool] = []
        monitor.beginVoiceSession { readyResults.append($0) }
        finishWait?(false)
        #expect(readyResults == [false])
        #expect(failures.count == 1 && failures[0].0 == .doubao && failures[0].1 == .failed)
        #expect(restored == ["previous"] && source == "previous")

        failures.removeAll()
        restored.removeAll()
        readyResults.removeAll()
        finishWait = nil
        monitor.beginVoiceSession { readyResults.append($0) }
        monitor.endVoiceSession()
        finishWait?(false)
        #expect(readyResults == [false])
        #expect(failures.isEmpty)
        #expect(restored == ["previous"])
    }

    @Test func unavailableVoiceToolAlertCopyNavigationAndReentrancy() throws {
        let (model, _) = makeModel()
        let localization = LocalizationStore(settings: model.settings)

        for language in [AppLanguage.english, .simplifiedChinese] {
            localization.select(language)
            let toolTitle = localization.text(OnboardingVoiceTool.doubao.titleKey)
            let unavailable = UnavailableVoiceToolAlertContent(
                prompt: .init(tool: .doubao, reason: .unavailable),
                using: localization
            )
            let switchFailed = UnavailableVoiceToolAlertContent(
                prompt: .init(tool: .doubao, reason: .switchFailed),
                using: localization
            )
            let appToolTitle = localization.text(OnboardingVoiceTool.chatterfly.titleKey)
            let appUnavailable = UnavailableVoiceToolAlertContent(
                prompt: .init(tool: .chatterfly, reason: .applicationUnavailable),
                using: localization
            )
            for content in [unavailable, switchFailed] {
                #expect(!content.title.isEmpty && !content.title.contains("%@") && content.title.contains(toolTitle))
                #expect(!content.message.isEmpty && !content.message.contains("%@") && content.message.contains(toolTitle))
                #expect(!content.openSettingsTitle.isEmpty && content.openSettingsTitle != "voice_tool.unavailable.alert.open_settings")
                #expect(!content.cancelTitle.isEmpty && content.cancelTitle != "common.action.cancel")
            }
            #expect(!appUnavailable.title.isEmpty && !appUnavailable.title.contains("%@") && appUnavailable.title.contains(appToolTitle))
            #expect(!appUnavailable.message.isEmpty && !appUnavailable.message.contains("%@") && appUnavailable.message.contains(appToolTitle))
            #expect(appUnavailable.message != "voice_tool.application_unavailable.alert.message")
            #expect(appUnavailable.message != unavailable.message)
            #expect(unavailable.title != "voice_tool.unavailable.alert.title")
            #expect(unavailable.message != "voice_tool.unavailable.alert.message")
            #expect(switchFailed.title != "voice_tool.switch_failed.alert.title")
            #expect(switchFailed.message != "voice_tool.switch_failed.alert.message")
            #expect(unavailable.title != switchFailed.title)
            #expect(unavailable.message != switchFailed.message)
        }

        let coordinator = UnavailableVoiceToolAlertCoordinator()
        var shownTitles: [String] = []
        var openedSettings = 0
        var injectedReentrant = false
        model.unavailableVoiceToolPrompt = .init(tool: .doubao, reason: .unavailable)
        coordinator.presentIfIdle(
            model: model,
            localization: localization,
            runModal: { content in
                shownTitles.append(content.title)
                if !injectedReentrant {
                    injectedReentrant = true
                    // A prompt arriving while a modal is active must neither open a nested modal nor be dropped.
                    model.unavailableVoiceToolPrompt = .init(tool: .weixin, reason: .switchFailed)
                    coordinator.presentIfIdle(
                        model: model,
                        localization: localization,
                        runModal: { nested in
                            shownTitles.append("nested:\(nested.title)")
                            return .alertSecondButtonReturn
                        },
                        openSettings: { openedSettings += 1 }
                    )
                    return .alertSecondButtonReturn
                }
                return .alertFirstButtonReturn
            },
            openSettings: { openedSettings += 1 }
        )

        #expect(shownTitles.count == 2)
        #expect(shownTitles[0] != shownTitles[1])
        #expect(!shownTitles.contains { $0.hasPrefix("nested:") })
        #expect(model.requestedSettingsSection == .integration)
        #expect(openedSettings == 1)
        #expect(model.unavailableVoiceToolPrompt == nil)
    }

    @Test func bypassInputSourceSwitchingSkipsPrepareAndActivation() throws {
        let (_, _) = makeModel()
        let source = "ABC"
        var prepared = false
        var activated = false
        var logged: [String] = []

        let monitor = PreferredInputSourceMonitor(
            voiceTool: { .weixin },
            bypassInputSourceSwitching: { true },
            prepareInputSource: { _ in
                prepared = true
                return .selected
            },
            isInputSourceAvailable: { _ in true },
            currentInputSourceID: { source },
            restoreInputSource: { _ in .selected },
            waitForInputSourceActivation: { _, _, _, done in
                activated = true
                done(true)
            },
            installMonitor: { _ in nil },
            logger: { logged.append($0) }
        )

        var completed = false
        monitor.beginVoiceSession { completed = $0 }
        #expect(completed == true)
        #expect(prepared == false)
        #expect(activated == false)
        #expect(source == "ABC")
        #expect(logged.contains { $0.contains("result=bypassed managed=false") })
    }

    @Test func bypassInputSourceSwitchingSettingsLifecycle() throws {
        let (model, _) = makeModel()

        let profile = model.settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        model.settings.selectRemoteProfile(profile)
        model.settings.setOnboardingControlSource(.chromecastRemote)
        model.settings.completeOnboarding()
        #expect(model.settings.bypassInputSourceSwitching == false)

        model.settings.bypassInputSourceSwitching = true
        #expect(model.settings.bypassInputSourceSwitching == true)

        // Preserved across completing onboarding or verifying the same input-method tool.
        model.settings.completeOnboarding()
        #expect(model.settings.bypassInputSourceSwitching == true)

        let weixinPlan = try #require(OnboardingVoicePairingPlan.resolve(
            tool: .weixin, controlSource: .chromecastRemote
        ))
        model.settings.beginOnboardingVoiceTrial(weixinPlan)
        model.settings.verifyOnboardingVoiceBinding()
        #expect(model.settings.bypassInputSourceSwitching == true)

        // Preserved across adding a new device and re-configuring the same integration tool.
        SettingsPageBehavior.beginDeviceSetup(settings: model.settings)
        model.settings.completeOnboarding()
        #expect(model.settings.bypassInputSourceSwitching == true)

        SettingsPageBehavior.beginIntegrationSetup(tool: .weixin, settings: model.settings)
        #expect(model.settings.bypassInputSourceSwitching == true)
        model.settings.beginOnboardingVoiceTrial(weixinPlan)
        model.settings.verifyOnboardingVoiceBinding()
        model.settings.completeOnboarding()
        #expect(model.settings.bypassInputSourceSwitching == true)

        // Cancelling integration setup after switching to another tool restores true.
        SettingsPageBehavior.beginIntegrationSetup(tool: .doubao, settings: model.settings)
        #expect(model.settings.bypassInputSourceSwitching == false)
        model.settings.dismissOnboarding()
        #expect(model.settings.onboardingVoiceTool == .weixin)
        #expect(model.settings.bypassInputSourceSwitching == true)

        // Switching to a different tool resets to false.
        model.settings.setOnboardingVoiceTool(.doubao)
        #expect(model.settings.bypassInputSourceSwitching == false)

        model.settings.bypassInputSourceSwitching = true
        #expect(model.settings.bypassInputSourceSwitching == true)
        model.settings.completeOnboarding()
        #expect(model.settings.bypassInputSourceSwitching == true)

        // Switching to a standalone tool without an input source resets to false.
        model.settings.setOnboardingVoiceTool(.voiceBuddy)
        #expect(model.settings.bypassInputSourceSwitching == false)

        // Full onboarding restart resets to false.
        model.settings.setOnboardingVoiceTool(.weixin)
        model.settings.bypassInputSourceSwitching = true
        model.settings.restartOnboarding()
        #expect(model.settings.bypassInputSourceSwitching == false)
    }

    @Test func bypassInputSourceSwitchingLocalizationKeys() throws {
        let zh = LocalizationSnapshot(language: .simplifiedChinese)
        #expect(zh.text("settings.integration.bypass_switch_title.weixin") == "已开启「快捷键全局生效」")
        #expect(zh.text("settings.integration.bypass_switch_title.doubao") == "已开启「全局唤起语音」")
        #expect(zh.text("settings.integration.bypass_switch_detail.weixin").contains("遥控搭子将不再主动切换系统输入法"))
        #expect(zh.text("settings.integration.bypass_switch_detail.doubao").contains("遥控搭子将不再主动切换系统输入法"))

        let en = LocalizationSnapshot(language: .english)
        #expect(en.text("settings.integration.bypass_switch_title.weixin") == "“Global Shortcut” Enabled")
        #expect(en.text("settings.integration.bypass_switch_title.doubao") == "“Global Voice Activation” Enabled")
        #expect(en.text("settings.integration.bypass_switch_detail.weixin").contains("no longer proactively switch macOS input sources"))
        #expect(en.text("settings.integration.bypass_switch_detail.doubao").contains("no longer proactively switch macOS input sources"))
    }

    @Test func bypassInputSourceSwitchingBlocksAndReportsUnavailableWhenToolMissing() throws {
        let (model, _) = makeModel()
        model.settings.setOnboardingVoiceTool(.doubao)
        model.settings.bypassInputSourceSwitching = true

        var failures: [(OnboardingVoiceTool, OnboardingInputSourceSwitchResult)] = []
        var logged: [String] = []
        model.preferredInputSourceMonitor = PreferredInputSourceMonitor(
            voiceTool: { .doubao },
            bypassInputSourceSwitching: { true },
            prepareInputSource: { _ in .selected },
            isInputSourceAvailable: { _ in false },
            currentInputSourceID: { "com.apple.keylayout.ABC" },
            restoreInputSource: { _ in .selected },
            waitForInputSourceActivation: { _, _, _, done in done(false) },
            installMonitor: { _ in nil },
            logger: { logged.append($0) },
            onSourcePreparationFailure: { [weak model] tool, result in
                failures.append((tool, result))
                model?.handleInputSourcePreparationFailure(for: tool, result: result, now: 100)
            }
        )

        var posted: [Bool] = []
        let started = model.updateVoiceKeyState(
            streaming: true,
            forceSoftware: true,
            keySetter: { _, down in posted.append(down); return true }
        )

        #expect(!started)
        #expect(posted.isEmpty)
        #expect(failures.count == 1 && failures[0].0 == .doubao && failures[0].1 == .unavailable)
        #expect(model.unavailableVoiceToolPrompt == BridgeAppModel.VoiceToolUnavailablePrompt(
            tool: .doubao, reason: .unavailable))
        #expect(logged.contains { $0.contains("result=unavailable managed=false") })
    }

    @Test func bypassInputSourceSwitchingUsesModelAvailabilityChecker() throws {
        let (model, _) = makeModel()
        model.settings.setOnboardingVoiceTool(.doubao)
        model.settings.bypassInputSourceSwitching = true
        model.voiceToolAvailabilityChecker = { _ in .notInstalled }

        var posted: [Bool] = []
        let started = model.updateVoiceKeyState(
            streaming: true,
            forceSoftware: true,
            keySetter: { _, down in posted.append(down); return true }
        )

        #expect(!started)
        #expect(posted.isEmpty)
        #expect(model.unavailableVoiceToolPrompt == BridgeAppModel.VoiceToolUnavailablePrompt(
            tool: .doubao, reason: .unavailable))
    }
}

@Suite("Voice key release recovery")
@MainActor
struct VoiceKeyReleaseRecoveryTests {
    @Test func failedDisconnectReleaseRetriesWithoutAnotherDeviceEvent() throws {
        let values = EphemeralUserDefaults()
        let model = BridgeAppModel(settings: AppSettings(defaults: values))
        let clock = ControlledTestScheduler()
        model.scheduleVoiceKeyReleaseRetry = clock.voiceSchedule
        _ = model.voiceKeyLatch.transition(streaming: true)
        model.heldVoiceKeyMode = .leftCommand
        var attempts = 0
        #expect(!model.releaseVoiceKeyIfNeeded { _ in attempts += 1; return attempts >= 3 })
        let old = try #require(clock.tasks.first)
        #expect(!model.updateVoiceKeyState(streaming: true, forceSoftware: true,
            keySetter: { _, _ in Issue.record("Cleanup must finish before another press"); return true }))
        clock.runNext()
        #expect(model.voiceKeyLatch.isHeld)
        clock.runNext()
        #expect(!model.voiceKeyLatch.isHeld)
        #expect(model.heldVoiceKeyMode == nil)
        #expect(attempts == 3)
        old.fire(includingCancelled: true)
        #expect(attempts == 3)
        #expect(clock.activeCount == 0)
    }
}

@Suite("Voice source exclusion") @MainActor
struct VoiceSourceExclusionTests {
    @Test func pendingReleaseBlocksAnotherVoiceStart() throws {
        let values = EphemeralUserDefaults()
        let model = BridgeAppModel(settings: AppSettings(defaults: values))
        #expect(model.canAcceptNewVoiceSession())
        model.voiceKeyReleaseRetry = ScheduledOperation {}
        #expect(!model.canAcceptNewVoiceSession())
        model.voiceKeyReleaseRetry = nil
        #expect(model.canAcceptNewVoiceSession())
    }
}
