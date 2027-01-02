import AppKit
import ApplicationServices
import Foundation
import Testing
@testable import RemoteBuddy

extension ApplicationIntegrationTests {
    func candidate(_ label: String = "", role: String = "AXTextArea", identifier: String = "",
                           title: String = "", description: String = "", context: String = "",
                           protected: Bool = false, enabled: Bool = true, editable: Bool = true,
                           workBuddyControls: Bool = false, composerControls: Bool = false,
                           frame: CGRect = CGRect(x: 350, y: 620, width: 600, height: 140)) -> KeyboardInjector.AccessibilityTextCandidate {
        .init(role: role, protectedContent: protected, identifier: identifier, title: title, description: description,
              help: "", placeholder: label, context: context, frame: frame, enabled: enabled, editable: editable,
              hasWorkBuddyComposerControls: workBuddyControls, hasComposerControls: composerControls)
    }

    @Test func antigravityClickFallbackOnlyTargetsTheVerifiedVisibleMessageInput() {
        let field = candidate("Message input")
        let point = KeyboardInjector.integratedComposerClickPoint(field, integration: .antigravity, windowFrame: window)
        #expect(point == CGPoint(x: 374, y: 636))
        for app in [ApplicationIntegration.weChat, .chatGPT] {
            #expect(KeyboardInjector.integratedComposerClickPoint(field, integration: app, windowFrame: window) == nil)
        }
        for field in [candidate("Search messages"), candidate("Message input", protected: true),
                      candidate("composer"), candidate("Message input", enabled: false),
                      candidate("Message input", frame: CGRect(x: 1200, y: 600, width: 600, height: 100))] {
            #expect(KeyboardInjector.integratedComposerClickPoint(field, integration: .antigravity, windowFrame: window) == nil)
        }
    }

    @Test func antigravityClickWaitsForRealFocusAndStopsWhenCancelled() {
        for cancelled in [false, true] {
            var clicks = 0
            var waits = 0
            var queries = 0
            let result = KeyboardInjector.clickIntegratedComposer(candidate("Message input"),
                integration: .antigravity, windowFrame: window,
                canContinue: { !cancelled || waits == 0 }, hitTest: { _ in true },
                postClick: { _ in clicks += 1; return true },
                isFocused: { queries += 1; return waits >= 2 }, pause: { waits += 1 })
            #expect(clicks == 1)
            #expect(result == !cancelled)
            #expect(waits == (cancelled ? 1 : 2))
            #expect(queries == (cancelled ? 1 : 3))
        }
        let result = KeyboardInjector.clickIntegratedComposer(candidate("Message input"),
            integration: .antigravity, windowFrame: window, canContinue: { false }, hitTest: { _ in true },
            postClick: { _ in Issue.record("Cancelled work must not click"); return true },
            isFocused: { Issue.record("Cancelled work must not query focus"); return true }, pause: {})
        #expect(!result)
    }

    @Test func occludedOrUnverifiedComposerNeverReceivesSyntheticClick() {
        for hit in [Int?.none, 7, 8] {
            let result = KeyboardInjector.clickIntegratedComposer(candidate("Message input"), integration: .antigravity,
                windowFrame: window, canContinue: { true }, hitTest: { _ in
                    KeyboardInjector.accessibilityAncestorChainContains(hit: hit, target: 1,
                        equal: ==, parent: { $0 == 8 ? 7 : nil })
                }, postClick: { _ in Issue.record("Occluded input must not be clicked"); return true },
                isFocused: { false }, pause: {})
            #expect(!result)
        }
        #expect(KeyboardInjector.accessibilityAncestorChainContains(hit: 3, target: 1,
            equal: ==, parent: { [3: 2, 2: 1][$0] }))
        #expect(KeyboardInjector.accessibilityAncestorChainContains(hit: 1, target: 1, equal: ==, parent: { _ in nil }))
        #expect(!KeyboardInjector.accessibilityAncestorChainContains(hit: 3, target: 1,
            equal: ==, parent: { [3: 2, 2: 3][$0] }))
    }

    @Test func resyncFocusedIntegratedComposerClicksOnlyVerifiedUnoccludedComposer() {
        var clicks = 0
        var pauses = 0
        let resynced = KeyboardInjector.resyncFocusedIntegratedComposer(
            candidate("Message input"),
            integration: .antigravity,
            windowFrame: window,
            canContinue: { true },
            hitTest: { _ in true },
            postClick: { _ in clicks += 1; return true },
            isFocused: { pauses == 1 },
            readSelectedRange: { CFRange(location: 0, length: 0) },
            isSelectedRangeSettable: { true },
            pause: { pauses += 1 }
        )
        #expect(resynced == .resynced)
        #expect(clicks == 1)
        #expect(pauses == 1)

        for disallowed in [candidate("Search messages"), candidate("code editor")] {
            #expect(KeyboardInjector.resyncFocusedIntegratedComposer(
                disallowed,
                integration: .antigravity,
                windowFrame: window,
                canContinue: { true },
                hitTest: { _ in true },
                postClick: { _ in Issue.record("Non-composer must not be clicked"); return true },
                isFocused: { true },
                readSelectedRange: { CFRange(location: 0, length: 0) },
                isSelectedRangeSettable: { true },
                pause: {}
            ) == .skipped)
        }
        for app in [ApplicationIntegration.weChat, .chatGPT] {
            #expect(KeyboardInjector.resyncFocusedIntegratedComposer(
                candidate("Message input"),
                integration: app,
                windowFrame: window,
                canContinue: { true },
                hitTest: { _ in true },
                postClick: { _ in Issue.record("App without verified click target must not be clicked"); return true },
                isFocused: { true },
                readSelectedRange: { CFRange(location: 0, length: 0) },
                isSelectedRangeSettable: { true },
                pause: {}
            ) == .skipped)
        }
        #expect(KeyboardInjector.resyncFocusedIntegratedComposer(
            candidate("Message input"),
            integration: .antigravity,
            windowFrame: window,
            canContinue: { true },
            hitTest: { _ in false },
            postClick: { _ in Issue.record("Occluded composer must not be clicked"); return true },
            isFocused: { true },
            readSelectedRange: { CFRange(location: 0, length: 0) },
            isSelectedRangeSettable: { true },
            pause: {}
        ) == .skipped)
        #expect(KeyboardInjector.resyncFocusedIntegratedComposer(
            candidate("Message input"),
            integration: .antigravity,
            windowFrame: window,
            canContinue: { true },
            preserveOtherFocus: { true },
            hitTest: { _ in true },
            postClick: { _ in Issue.record("Moved focus must not be clicked"); return true },
            isFocused: { true },
            readSelectedRange: { CFRange(location: 0, length: 0) },
            isSelectedRangeSettable: { true },
            pause: {}
        ) == .skipped)
    }

    @Test func resyncFocusedIntegratedComposerPreservesMidTextCaretAndSelection() {
        for saved in [CFRange(location: 5, length: 0), CFRange(location: 2, length: 6)] {
            var currentRange = saved
            var writes: [CFRange] = []
            let resynced = KeyboardInjector.resyncFocusedIntegratedComposer(
                candidate("Message input"),
                integration: .antigravity,
                windowFrame: window,
                canContinue: { true },
                hitTest: { _ in true },
                postClick: { _ in
                    currentRange = CFRange(location: 0, length: 0)
                    return true
                },
                isFocused: { true },
                readSelectedRange: { currentRange },
                isSelectedRangeSettable: { true },
                writeSelectedRange: { range in
                    writes.append(range)
                    currentRange = range
                    return true
                },
                pause: {}
            )
            #expect(resynced == .resynced)
            #expect(writes.count == 1)
            #expect(currentRange.location == saved.location && currentRange.length == saved.length)
        }

        // Unreadable or non-settable selection skips before posting any click.
        #expect(KeyboardInjector.resyncFocusedIntegratedComposer(
            candidate("Message input"),
            integration: .antigravity,
            windowFrame: window,
            canContinue: { true },
            hitTest: { _ in true },
            postClick: { _ in Issue.record("Unreadable selection must not be clicked"); return true },
            isFocused: { true },
            readSelectedRange: { nil },
            isSelectedRangeSettable: { true },
            pause: {}
        ) == .skipped)
        #expect(KeyboardInjector.resyncFocusedIntegratedComposer(
            candidate("Message input"),
            integration: .antigravity,
            windowFrame: window,
            canContinue: { true },
            hitTest: { _ in true },
            postClick: { _ in Issue.record("Non-settable selection must not be clicked"); return true },
            isFocused: { true },
            readSelectedRange: { CFRange(location: 3, length: 4) },
            isSelectedRangeSettable: { false },
            pause: {}
        ) == .skipped)

        // Failed restoration or mismatched re-read returns .failed so voice triggers are aborted.
        var current = CFRange(location: 4, length: 2)
        #expect(KeyboardInjector.resyncFocusedIntegratedComposer(
            candidate("Message input"),
            integration: .antigravity,
            windowFrame: window,
            canContinue: { true },
            hitTest: { _ in true },
            postClick: { _ in current = CFRange(location: 0, length: 0); return true },
            isFocused: { true },
            readSelectedRange: { current },
            isSelectedRangeSettable: { true },
            writeSelectedRange: { _ in false },
            pause: {}
        ) == .failed)
        current = CFRange(location: 4, length: 2)
        #expect(KeyboardInjector.resyncFocusedIntegratedComposer(
            candidate("Message input"),
            integration: .antigravity,
            windowFrame: window,
            canContinue: { true },
            hitTest: { _ in true },
            postClick: { _ in current = CFRange(location: 0, length: 0); return true },
            isFocused: { true },
            readSelectedRange: { current },
            isSelectedRangeSettable: { true },
            writeSelectedRange: { _ in true }, // Succeeds AX call but leaves range un-restored
            pause: {}
        ) == .failed)

        var movedAfterClick = false
        let aborted = KeyboardInjector.resyncFocusedIntegratedComposer(
            candidate("Message input"),
            integration: .antigravity,
            windowFrame: window,
            canContinue: { true },
            preserveOtherFocus: { movedAfterClick },
            hitTest: { _ in true },
            postClick: { _ in
                movedAfterClick = true
                return true
            },
            isFocused: { true },
            readSelectedRange: { CFRange(location: 4, length: 2) },
            isSelectedRangeSettable: { true },
            writeSelectedRange: { _ in
                Issue.record("Must not write selection after focus moved")
                return true
            },
            pause: {}
        )
        #expect(aborted == .failed)
    }

    @Test func automaticIntegrationSourceCannotEnableUndocumentedAccessibilityAttributes() throws {
        let root = try testRepositoryRootURL()
        let accessibilitySource = try String(contentsOf: root.appendingPathComponent("Sources/RemoteBuddy/Input/KeyboardInjector.Accessibility.swift"))
        let start = try #require(accessibilitySource.range(of: "static func focusIntegratedApplication("))
        let strategiesSource = try String(contentsOf: root.appendingPathComponent("Sources/RemoteBuddy/Input/KeyboardInjector.AppStrategies.swift"))
        let automaticPath = accessibilitySource[start.lowerBound...] + "\n" + strategiesSource
        for forbidden in ["announceManualAccessibility", "AXManualAccessibility", "AXEnhancedUserInterface"] {
            #expect(!automaticPath.contains(forbidden))
        }
    }

    @Test(arguments: [false, true])
    func focusWritesOnlyDocumentedFocusAttributes(pressFallback: Bool) {
        let input = AXUIElementCreateApplication(1234)
        let app = AXUIElementCreateApplication(1235)
        var writes: [String] = []
        var actions: [String] = []
        let result = KeyboardInjector.focusAccessibilityElement(input, applicationElement: app,
            requiresApplicationFocusedElement: true, allowPress: pressFallback,
            isFocused: { pressFallback ? !actions.isEmpty : writes.count == 2 },
            setAttribute: { _, key, _ in writes.append(key as String); return .success },
            performAction: { _, action in actions.append(action as String); return .success })
        #expect(result)
        #expect(writes == ["AXFocused", "AXFocusedUIElement"])
        #expect(actions == (pressFallback ? ["AXPress"] : []))
    }

    @Test(arguments: [0, 1, 2])
    func realFocusWriterStopsAtEveryWriteBoundaryWhenUserMovesFocus(afterWrites: Int) {
        let input = AXUIElementCreateApplication(1234)
        var writes: [String] = []
        let result = KeyboardInjector.focusAccessibilityElement(input, applicationElement: input,
            canWriteFocus: { writes.count < afterWrites }, isFocused: { false },
            setAttribute: { _, key, _ in writes.append(key as String); return .success },
            performAction: { _, _ in Issue.record("A moved focus must not receive AXPress"); return .success })
        #expect(!result)
        #expect(writes == Array(["AXFocused", "AXFocusedUIElement"].prefix(afterWrites)))
    }

    @Test func realWriterCannotPreserveItsOwnUnconfirmedFocusChange() {
        let input = AXUIElementCreateApplication(1234)
        for confirmed in [false, true] {
            var current = "document"
            var writes: [String] = []
            var preserved = 0
            let writable: Set<String> = ["composer", "question"]
            let result = KeyboardInjector.focusAccessibilityElement(input, applicationElement: input,
                allowPress: false, canWriteFocus: {
                    let shouldKeep = writable.contains(current) && KeyboardInjector.mayPreserveFocusedElement(
                        current, excluding: "composer", equal: ==)
                    if shouldKeep { preserved += 1 }
                    return !shouldKeep
                }, isFocused: { confirmed && writes.count == 2 }, setAttribute: { _, key, _ in
                    writes.append(key as String)
                    current = "composer" // AXFocused changed, but application focus is not yet confirmed.
                    return .success
                })
            #expect(result == confirmed)
            #expect(writes == ["AXFocused", "AXFocusedUIElement"])
            #expect(preserved == 0)
        }
    }

    @Test func writerOnlySucceedsAfterActualTargetConfirmation() {
        let input = AXUIElementCreateApplication(1234)
        for confirmed in [false, true] {
            var writes = 0
            let result = KeyboardInjector.focusAccessibilityElement(input, applicationElement: input,
                allowPress: false, isFocused: { confirmed && writes > 0 },
                setAttribute: { _, _, _ in writes += 1; return .success })
            #expect(result == confirmed)
            #expect(writes == (confirmed ? 1 : 2))
        }
    }

    @Test func preservingInputRequiresWritableEvidenceWithoutReadingValues() {
        for explicit in [Bool?.none, false, true] {
            for settable in [false, true] {
                let snapshot = KeyboardInjector.integratedPreservationSnapshot(bundleIdentifier: "com.openai.codex",
                    read: { key in
                        #expect(key != "AXValue" && key != "AXSelectedText")
                        if key == "AXRole" { return "AXTextArea" }
                        if key == "AXEditable" { return explicit }
                        return nil
                    }, valueIsSettable: { settable })
                #expect(KeyboardInjector.shouldPreserveIntegratedInput(snapshot, integration: .chatGPT) == (explicit ?? settable))
            }
        }
    }

    @Test func preservedResultHasSeparatePreparingAndTriggeredFeedback() throws {
        try withSettings { settings, _ in
            settings.setApplicationIntegration(.chatGPT, enabled: true)
            let model = BridgeAppModel(settings: settings)
            let controller = ApplicationIntegrationController(settings: settings,
                frontmost: { ("com.openai.codex", 42) }, focus: { _, _, done in
                    done(.preserved); return ScheduledOperation {}
                }, onStateChange: { model.recordApplicationIntegrationStatus($0) })
            controller.start()
            defer { controller.stop() }
            _ = controller.prepareForVoiceInput { #expect($0 == .ready) }
            #expect(model.applicationIntegrationStatus == .preserved)
            model.completeApplicationIntegrationVoiceTrigger(started: true)
            #expect(model.applicationIntegrationStatus == .voiceTriggeredPreserved)
        }
    }

    @Test func composerDiscoveryOnlyReadsControlMetadata() {
        var reads: [String] = []
        let field = KeyboardInjector.accessibilityTextMetadata(role: "AXTextArea", frame: window,
            context: "conversation", selectedContext: false, read: { key in
                reads.append(key)
                if key == "AXValue" || key == "AXSelectedText" { Issue.record("Message content must not be queried") }
                return ["AXIdentifier": "chat_input_field", "AXEnabled": true][key]
            })
        #expect(field.identifier == "chat_input_field")
        #expect(KeyboardInjector.integratedComposerScore(field, integration: .weChat, windowFrame: window) != nil)
        #expect(!reads.contains("AXValue") && !reads.contains("AXSelectedText"))
        #expect(Set(reads) == ["AXSubrole", "AXProtectedContent", "AXIdentifier", "AXTitle", "AXDescription",
                               "AXHelp", "AXPlaceholderValue", "AXEnabled", "AXFocused", "AXEditable"])
    }

    @Test func injectedCandidatePipelineOnlyFocusesTheUniqueComposerAndNeverSubmitsText() {
        let nodes = [(element: "search", snapshot: candidate("Search messages")),
                     (element: "editor", snapshot: candidate("code editor")),
                     (element: "composer", snapshot: candidate("Message input"))]
        var actions: [String] = []
        let focused = KeyboardInjector.focusIntegratedCandidates(nodes, integration: .antigravity,
            windowFrame: window, canContinue: { true }, focus: { actions.append("focus:\($0)"); return true },
            click: { _, _ in Issue.record("Direct focus must not click"); return false })
        #expect(focused && actions == ["focus:composer"])
        for current in [false, true] {
            actions.removeAll()
            let ambiguous = nodes + [(element: "other_composer", snapshot: candidate("Message input"))]
            let result = KeyboardInjector.focusIntegratedCandidates(ambiguous, integration: .antigravity,
                windowFrame: window, canContinue: { current },
                focus: { actions.append("focus:\($0)"); return true },
                click: { _, _ in actions.append("click"); return true })
            #expect(!result && actions.isEmpty)
        }
        actions.removeAll()
        let clicked = KeyboardInjector.focusIntegratedCandidates(nodes, integration: .antigravity,
            windowFrame: window, canContinue: { true }, focus: { actions.append("focus:\($0)"); return false },
            click: { element, snapshot in
                actions.append("click:\(element)")
                return KeyboardInjector.clickIntegratedComposer(snapshot, integration: .antigravity, windowFrame: window,
                    canContinue: { true }, hitTest: { _ in true }, postClick: { _ in true }, isFocused: { true }, pause: {})
            })
        #expect(clicked && actions == ["focus:composer", "click:composer"])
    }

    @Test func codexFocusUsesEditorMetadataWithoutReadingDraftOrClicking() {
        for field in [candidate("詢問任何問題…"), candidate("與 Codex 協作"),
                      candidate(description: "Ask a follow-up..."), candidate(identifier: "prompt-textarea"),
                      candidate(identifier: "Prompt-Textarea")] {
            let nodes = [(element: "search", snapshot: candidate("Search")),
                         (element: "composer", snapshot: field)]
            var focused: [String] = []
            let result = KeyboardInjector.focusIntegratedCandidates(nodes, integration: .chatGPT,
                windowFrame: window, canContinue: { true }, focus: { focused.append($0); return true },
                click: { _, _ in Issue.record("Unexpected click"); return false })
            #expect(result && focused == ["composer"])
            #expect(KeyboardInjector.integratedComposerClickPoint(field, integration: .chatGPT, windowFrame: window) == nil)
        }
    }

    @Test func codexIdentifierWinsOverGenericControlsWithoutEscalatingToClick() {
        for controls in [false, true] {
            let composer = candidate(identifier: "prompt-textarea", composerControls: controls)
            let other = candidate(composerControls: true)
            var attempts = [String]()
            let result = KeyboardInjector.focusIntegratedCandidates(
                [(element: "other", snapshot: other), (element: "composer", snapshot: composer)],
                integration: .chatGPT, windowFrame: window, canContinue: { true },
                focus: { attempts.append($0); return false },
                click: { _, _ in Issue.record("Metadata ID must remain AX-only"); return true }
            )
            #expect(!result)
            #expect(attempts == ["composer"])
            #expect(KeyboardInjector.integratedComposerClickPoint(composer, integration: .chatGPT, windowFrame: window) == nil)
        }
    }

    @Test func codexRejectsUnsafeOrAmbiguousMetadata() {
        for field in [candidate("詢問任何問題", role: "AXTextField"), candidate("搜尋：詢問任何問題"),
                      candidate(identifier: "other-prompt-textarea"), candidate(identifier: "prompt-textarea", protected: true),
                      candidate("詢問任何問題", context: "monaco code editor"),
                      candidate(editable: false),
                      candidate(frame: CGRect(x: 350, y: 60, width: 600, height: 80))] {
            #expect(KeyboardInjector.integratedComposerScore(field, integration: .chatGPT, windowFrame: window) == nil)
        }
        // Two tied metadata-label candidates are ambiguous and rejected.
        let tiedLabels = [(element: "main", snapshot: candidate("詢問任何問題")),
                          (element: "side", snapshot: candidate("與 Codex 協作"))]
        #expect(!KeyboardInjector.focusIntegratedCandidates(tiedLabels, integration: .chatGPT,
            windowFrame: window, canContinue: { true },
            focus: { _ in Issue.record("Ambiguous editor"); return true },
            click: { _, _ in Issue.record("Unexpected click"); return false }))

        // Identifier evidence outranks label-only metadata without authorizing clicks.
        let idVsLabel = [(element: "label", snapshot: candidate("詢問任何問題")),
                         (element: "id", snapshot: candidate(identifier: "prompt-textarea"))]
        var focused: [String] = []
        #expect(KeyboardInjector.focusIntegratedCandidates(idVsLabel, integration: .chatGPT,
            windowFrame: window, canContinue: { true },
            focus: { focused.append($0); return true },
            click: { _, _ in Issue.record("Unexpected click"); return false }))
        #expect(focused == ["id"])
        #expect(KeyboardInjector.integratedComposerClickPoint(candidate(identifier: "prompt-textarea"),
            integration: .chatGPT, windowFrame: window) == nil)

        // Unique unlabeled editable bottom AXTextArea falls back to AX-focus-only layout matching.
        let layoutMatch = KeyboardInjector.integratedComposerMatch(candidate(), integration: .chatGPT, windowFrame: window)
        #expect(layoutMatch == .init(score: 160, source: .layout, allowsFocusClick: false))
        #expect(!KeyboardInjector.focusIntegratedCandidates(
            [(element: "a", snapshot: candidate()), (element: "b", snapshot: candidate())],
            integration: .chatGPT, windowFrame: window, canContinue: { true },
            focus: { _ in Issue.record("Ambiguous layout candidates"); return true },
            click: { _, _ in Issue.record("Unexpected click"); return false }))
    }

    @Test func appSpecificComposersAreRecognized() {
        #expect(KeyboardInjector.integratedComposerScore(candidate("输入消息", identifier: "chat_input_field"),
            integration: .weChat, windowFrame: window) == 500)
        #expect(KeyboardInjector.integratedComposerScore(candidate("Message input"),
            integration: .antigravity, windowFrame: window) == 400)
        #expect(KeyboardInjector.integratedComposerScore(candidate("Work with ChatGPT"),
            integration: .chatGPT, windowFrame: window) != nil)
        #expect(KeyboardInjector.integratedComposerScore(candidate("Do anything"),
            integration: .chatGPT, windowFrame: window) != nil)
        #expect(ApplicationIntegration.chatGPT.bundleIdentifier == "com.openai.codex")
        #expect(ApplicationIntegration.matching("com.google.antigravity-ide") == nil)
        #expect(ApplicationIntegration.matching("com.openai.codex") == .chatGPT)
        #expect(ApplicationIntegration.matching("com.openai.chat") == .chatGPT)
        #expect(ApplicationIntegration.matching("com.nousresearch.hermes") == .hermes)
        #expect(KeyboardInjector.integratedComposerScore(candidate("", description: "消息"),
            integration: .hermes, windowFrame: window) == 400)
        #expect(KeyboardInjector.integratedComposerScore(candidate("", role: "AXTextArea", description: "Message"),
            integration: .hermes, windowFrame: window) == 400)
        #expect(KeyboardInjector.integratedComposerScore(candidate("Message Hermes", role: "AXTextArea", description: "Message Hermes"),
            integration: .hermes, windowFrame: window) == 400)
        #expect(KeyboardInjector.integratedComposerScore(candidate("", role: "AXTextField", description: "消息"),
            integration: .hermes, windowFrame: window) == nil)
        #expect(KeyboardInjector.integratedComposerScore(candidate("Message Hermes", role: "AXTextField", description: "Message Hermes"),
            integration: .hermes, windowFrame: window) == nil)
        #expect(KeyboardInjector.integratedComposerScore(candidate("搜索会话…", role: "AXTextField", description: "搜索会话"),
            integration: .hermes, windowFrame: window) == nil)
    }

    @Test(arguments: ApplicationIntegration.allCases)
    func existingEditableFocusWinsOverTheComposer(app: ApplicationIntegration) {
        func destination(role: String = "AXTextArea", enabled: Bool = true, editable: Bool = true,
                         protected: Bool = false, bundle: String? = nil) -> VoiceInputDestinationSnapshot {
            .init(bundleIdentifier: bundle ?? app.bundleIdentifier, role: role, subrole: "", enabled: enabled,
                editable: editable, protectedContent: protected, semanticText: "question response")
        }
        for role in ["AXTextArea", "AXTextField", "AXComboBox"] {
            let current = destination(role: role)
            #expect(KeyboardInjector.shouldPreserveIntegratedInput(current, integration: app))
            #expect(KeyboardInjector.focusIntegratedCandidates([(element: "composer", snapshot: candidate("Message input"))],
                integration: app, windowFrame: window, canContinue: { true },
                preserveFocus: { KeyboardInjector.shouldPreserveIntegratedInput(current, integration: app) },
                focus: { _ in Issue.record("Existing input must not lose focus"); return false },
                click: { _, _ in Issue.record("Existing input must not be replaced by a click"); return false }))
        }
        for invalid in [destination(role: "AXButton"), destination(enabled: false), destination(editable: false),
                        destination(protected: true), destination(role: "AXSecureTextField"),
                        destination(bundle: "com.apple.TextEdit")] {
            #expect(!KeyboardInjector.shouldPreserveIntegratedInput(invalid, integration: app))
        }
    }

    @Test func inputSelectedWhileScanningOrBeforeClickIsPreserved() {
        let nodes = [(element: "composer", snapshot: candidate("Message input"))]
        var checks = 0
        var editing = false
        #expect(KeyboardInjector.focusIntegratedCandidates(nodes, integration: .antigravity, windowFrame: window,
            canContinue: { checks += 1; if checks == 2 { editing = true }; return true },
            preserveFocus: { editing }, focus: { _ in Issue.record("Scan must recheck current input"); return false },
            click: { _, _ in Issue.record("Scan must not click"); return false }))
        editing = false
        #expect(KeyboardInjector.focusIntegratedCandidates(nodes, integration: .antigravity, windowFrame: window,
            canContinue: { true }, preserveFocus: { editing }, focus: { _ in editing = true; return false },
            click: { _, _ in Issue.record("Do not click after the user selects an input"); return false }))
        #expect(KeyboardInjector.clickIntegratedComposer(candidate("Message input"), integration: .antigravity,
            windowFrame: window, canContinue: { true }, preserveFocus: { editing },
            hitTest: { _ in Issue.record("Existing focus needs no hit test"); return false },
            postClick: { _ in Issue.record("Existing focus needs no click"); return false }, isFocused: { false }, pause: {}))
        let input = AXUIElementCreateApplication(1234)
        #expect(!KeyboardInjector.focusAccessibilityElement(input, applicationElement: input,
            canWriteFocus: { false }, isFocused: { false },
            setAttribute: { _, _, _ in Issue.record("Preserved focus must not write AX attributes"); return .failure },
            performAction: { _, _ in Issue.record("Preserved focus must not press a control"); return .failure }))
    }

    @Test func workBuddyComposerInspectionFixtureMatchesTheProductionWalker() throws {
        let root = try testRepositoryRootURL()
        let data = try Data(contentsOf: root.appendingPathComponent("docs/testing-fixtures/workbuddy-composer-5.11.3.json"))
        let fixture = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let rows = try #require(fixture["nodes"] as? [[String: Any]])
        let nodes = Dictionary(uniqueKeysWithValues: rows.compactMap { row -> (Int, [String: Any])? in
            guard let id = row["id"] as? Int else { return nil }; return (id, row)
        })
        #expect(KeyboardInjector.workBuddyComposerGroupMatches(0,
            role: { nodes[$0]?["role"] as? String ?? "" },
            children: { nodes[$0]?["children"] as? [Int] ?? [] },
            controlLabels: { nodes[$0]?["labels"] as? [String] ?? [] }))
        let editor = try #require(rows.first { $0["role"] as? String == "AXTextArea" }?["id"] as? Int)
        let parents = Dictionary(uniqueKeysWithValues: rows.flatMap { row -> [(Int, Int)] in
            (row["children"] as? [Int] ?? []).map { ($0, row["id"] as! Int) }
        })
        let matches: (Int) -> Bool = { group in
            KeyboardInjector.workBuddyComposerGroupMatches(group,
                role: { nodes[$0]?["role"] as? String ?? "" },
                children: { nodes[$0]?["children"] as? [Int] ?? [] },
                controlLabels: { nodes[$0]?["labels"] as? [String] ?? [] })
        }
        #expect(!matches(try #require(parents[editor])))
        #expect(KeyboardInjector.workBuddyComposerAncestorsMatch(editor,
            parent: { parents[$0] }, role: { nodes[$0]?["role"] as? String ?? "" },
            equal: ==, matches: matches))
        // Do not climb out of a local composer into a document/window or loop.
        #expect(!KeyboardInjector.workBuddyComposerAncestorsMatch(1, parent: { _ in 2 },
            role: { _ in "AXWebArea" }, equal: ==, matches: { _ in true }))
        #expect(!KeyboardInjector.workBuddyComposerAncestorsMatch(1, parent: { $0 == 1 ? 2 : 1 },
            role: { _ in "AXGroup" }, equal: ==, matches: { _ in false }))
        var inspected = 0
        #expect(!KeyboardInjector.workBuddyComposerAncestorsMatch(0, parent: { $0 + 1 },
            role: { _ in "AXGroup" }, equal: ==, matches: { _ in inspected += 1; return false }))
        #expect(inspected == 3)
    }

    @Test func composerLabelsHandleReplyAndLocalizedControlVariants() {
        for label in ["Write your prompt to Claude", "Write your reply to Claude", "Write your draft…", "Write your message...", "向 Claude 发送消息"] {
            #expect(KeyboardInjector.isVerifiedIntegratedComposer(candidate(label), integration: .claude))
        }
        for labels in [["Send", "More actions", "Voice input ⌘D"],
                       ["发送", "更多操作", "语音输入"],
                       ["Envoyer", "Plus d’actions", "Saisie vocale"],
                       ["送信", "その他の操作", "音声入力"],
                       ["Kirim", "Tindakan lainnya", "Input suara"]] {
            #expect(KeyboardInjector.workBuddyComposerControlsMatch(labels))
        }
        #expect(!KeyboardInjector.isVerifiedIntegratedComposer(candidate("今天帮你做些什么？"), integration: .workBuddy))
        #expect(!KeyboardInjector.workBuddyComposerGroupMatches(0,
            role: { $0 == 0 ? "AXGroup" : "AXTextArea" }, children: { $0 == 0 ? [1, 2] : [] },
            controlLabels: { _ in ["Send", "More actions", "Voice input"] }))
    }

    @Test func claudeCodeComposerRequiresTextAreaForBarePromptAndCodeHints() {
        let titledPrompt = candidate(title: "Prompt")
        let describedPrompt = candidate(description: "Prompt")
        #expect(KeyboardInjector.isVerifiedIntegratedComposer(titledPrompt, integration: .claude))
        #expect(KeyboardInjector.integratedComposerScore(titledPrompt, integration: .claude, windowFrame: window) == 400)
        #expect(KeyboardInjector.isVerifiedIntegratedComposer(describedPrompt, integration: .claude))
        #expect(KeyboardInjector.integratedComposerScore(describedPrompt, integration: .claude, windowFrame: window) == 400)

        for hint in ["Describe a task or ask a question",
                     "Reply at any time, even when Claude is working",
                     "Type / for commands",
                     "Type / for skills"] {
            let composer = candidate(hint)
            #expect(KeyboardInjector.isVerifiedIntegratedComposer(composer, integration: .claude))
            #expect(KeyboardInjector.integratedComposerScore(composer, integration: .claude, windowFrame: window) == 400)
            let singleLine = candidate(hint, role: "AXTextField")
            #expect(!KeyboardInjector.isVerifiedIntegratedComposer(singleLine, integration: .claude))
        }

        let singleLinePrompt = candidate(role: "AXTextField", title: "Prompt")
        #expect(!KeyboardInjector.isVerifiedIntegratedComposer(singleLinePrompt, integration: .claude))
        #expect(KeyboardInjector.integratedComposerScore(singleLinePrompt, integration: .claude, windowFrame: window) == nil)
    }

    @Test func integratedAppsCanFocusTheirComposerWithEitherSendOrStopControls() {
        let fields: [(ApplicationIntegration, KeyboardInjector.AccessibilityTextCandidate)] = [
            (.chatGPT, candidate("Ask anything")), (.antigravity, candidate("Message input")),
            (.claude, candidate("Write your prompt to Claude")),
            (.deepSeek, candidate("Message or run a task, / commands, @ files or sessions")),
            (.gemini, candidate("Ask Gemini")),
            (.zCode, candidate("Ask ZCode anything, @ to add context, / for commands or capabilities")),
            (.weChat, candidate(identifier: "chat_input_field")),
        ]
        for (app, field) in fields {
            for action in ["发送", "停止", "Send", "Stop generating"] {
                var focused: [Int] = []
                let candidates = [(element: 0, snapshot: candidate(action, role: "AXButton")),
                                  (element: 1, snapshot: field)]
                let result = KeyboardInjector.focusIntegratedCandidates(candidates, integration: app,
                    windowFrame: window, canContinue: { true },
                    focus: { focused.append($0); return true },
                    click: { _, _ in Issue.record("Focusing the editor must not click Send or Stop"); return false })
                #expect(result)
                #expect(focused == [1])
            }
        }
    }

    @Test func workBuddyComposerRemainsRecognizableWhileGeneratingAReply() {
        let roles = [0: "AXGroup", 1: "AXTextArea", 2: "AXPopUpButton", 3: "AXGroup", 4: "AXButton", 5: "AXButton"]
        let tree = [0: [1, 2, 3], 3: [4, 5]]
        for action in ["发送", "停止", "停止生成", "Send", "Stop", "Stop generating"] {
            let recognized = KeyboardInjector.workBuddyComposerGroupMatches(0,
                role: { roles[$0] ?? "" }, children: { tree[$0] ?? [] },
                controlLabels: { [2: ["更多操作"], 4: ["语音输入 ⌘D 或长按 ⌥"], 5: [action]][$0] ?? [] })
            #expect(recognized)
            #expect(KeyboardInjector.integratedComposerScore(candidate(workBuddyControls: recognized),
                integration: .workBuddy, windowFrame: window) != nil)
        }
        #expect(!KeyboardInjector.workBuddyComposerControlsMatch(["停止", "更多操作"]))
        #expect(!KeyboardInjector.workBuddyComposerControlsMatch(["停止", "语音输入"]))
        #expect(!KeyboardInjector.workBuddyComposerControlsMatch(["取消", "更多操作", "语音输入"]))
    }

    @Test func genericControlsRequireTwoRelevantButtonsAndCannotBypassWorkBuddyVerification() {
        func matches(_ first: [String], _ second: [String]) -> Bool {
            KeyboardInjector.genericChatComposerGroupMatches(
                0, role: { ["AXGroup", "AXTextArea", "AXButton", "AXButton"][$0] },
                children: { $0 == 0 ? [1, 2, 3] : [] },
                controlLabels: { $0 == 2 ? first : second }
            )
        }
        #expect(!matches(["More actions"], ["Close"]))
        #expect(!matches(["Model: Sonnet"], ["More actions"]))
        #expect(!matches(["Send", "send-message"], ["Close"]))
        #expect(matches(["Send"], ["More actions"]))
        let partial = candidate(composerControls: matches(["发送"], ["更多操作"]))
        #expect(KeyboardInjector.integratedComposerClickPoint(partial, integration: .workBuddy, windowFrame: window) == nil)
    }

    @Test func workBuddyUnlabeledComposerUsesOnlyItsSurroundingControls() {
        let roles = [0: "AXGroup", 1: "AXTextArea", 2: "AXPopUpButton", 3: "AXGroup", 4: "AXButton", 5: "AXButton", 6: "AXStaticText"]
        let tree = [0: [1, 2, 3, 6], 1: [99], 3: [4, 5]]
        for hasSend in [false, true] {
            var inspected: [Int] = []
            let verified = KeyboardInjector.workBuddyComposerGroupMatches(0,
                role: { roles[$0] ?? "AXGroup" }, children: { node in
                    #expect(node != 1 && node != 6)
                    return tree[node] ?? []
                }, controlLabels: { node in
                    inspected.append(node)
                    return [2: ["更多操作"], 4: ["语音输入 ⌘D 或长按 ⌥"], 5: hasSend ? ["发送"] : []][node] ?? []
                })
            #expect(verified == hasSend)
            #expect(Set(inspected) == [2, 4, 5])
            let field = KeyboardInjector.accessibilityTextMetadata(role: "AXTextArea", frame: window,
                context: "", selectedContext: false, hasWorkBuddyComposerControls: verified,
                read: { key in
                    #expect(key != "AXValue" && key != "AXSelectedText")
                    return nil
                })
            #expect(KeyboardInjector.isVerifiedIntegratedComposer(field, integration: .workBuddy) == hasSend)
            #expect(KeyboardInjector.integratedComposerScore(field, integration: .workBuddy, windowFrame: window) == (hasSend ? 420 : 160))
            #expect((KeyboardInjector.integratedComposerClickPoint(field, integration: .workBuddy, windowFrame: window) != nil) == hasSend)
            #expect(!KeyboardInjector.isVerifiedIntegratedComposer(field, integration: .claude))
            #expect(KeyboardInjector.integratedComposerScore(field, integration: .claude, windowFrame: window) == 160)
        }
        #expect(!KeyboardInjector.workBuddyComposerControlsMatch(["发送", "更多操作"]))
        #expect(!KeyboardInjector.workBuddyComposerControlsMatch(["发送", "语音输入"]))
    }

    @Test(arguments: [ApplicationIntegration.claude, .deepSeek, .gemini, .workBuddy, .hermes, .zCode])
    func newDesktopIntegrationsSelectOnlyTheirVerifiedComposer(app: ApplicationIntegration) {
        let label = switch app {
        case .deepSeek: "Message or run a task, / commands, @ files or sessions"
        case .gemini: "Ask Gemini"
        case .hermes: "Message Hermes"
        case .zCode: "Ask ZCode anything, @ to add context, / for commands or capabilities"
        default: "Write your prompt to Claude"
        }
        let field = switch app {
        case .workBuddy: candidate(workBuddyControls: true)
        case .hermes: candidate("", description: label)
        default: candidate(label)
        }
        let expectedScore = app == .workBuddy ? 420 : 400
        #expect(ApplicationIntegration.matching(app.bundleIdentifier) == app)
        #expect(KeyboardInjector.integratedComposerScore(field, integration: app, windowFrame: window) == expectedScore)
        for other in [ApplicationIntegration.claude, .deepSeek, .gemini, .workBuddy, .hermes, .zCode] where other != app {
            #expect(!KeyboardInjector.isVerifiedIntegratedComposer(field, integration: other))
            #expect(KeyboardInjector.integratedComposerMatch(field, integration: other, windowFrame: window)?.source == .layout)
        }
        // Unlabeled editable bottom AXTextArea qualifies via AX-focus-only layout fallback (never clicks).
        let layoutFallback = KeyboardInjector.integratedComposerMatch(candidate(), integration: app, windowFrame: window)
        #expect(layoutFallback == .init(score: 160, source: .layout, allowsFocusClick: false))
        for invalid in [candidate("Search " + label),
                        candidate(label, role: "AXTextField"),
                        candidate("Search session names", role: "AXTextField"),
                        candidate(label, protected: true), candidate(label, enabled: false),
                        candidate(label, editable: false),
                        candidate(frame: CGRect(x: 350, y: 60, width: 600, height: 80)),
                        candidate(frame: CGRect(x: 10, y: 620, width: 120, height: 80)),
                        candidate(label, context: "monaco code editor")] {
            if invalid.role == "AXTextField", app == .claude, invalid.placeholder == label { continue }
            #expect(KeyboardInjector.integratedComposerScore(invalid, integration: app, windowFrame: window) == nil)
        }
        var focused: [String] = []
        #expect(KeyboardInjector.focusIntegratedCandidates(
            [(element: "search", snapshot: candidate("Search session names", role: "AXTextField")),
             (element: "composer", snapshot: field)],
            integration: app, windowFrame: window, canContinue: { true },
            focus: { focused.append($0); return true },
            click: { _, _ in Issue.record("Direct focus must not click"); return false }))
        #expect(focused == ["composer"])
        #expect(!KeyboardInjector.focusIntegratedCandidates(
            [(element: "one", snapshot: field), (element: "two", snapshot: field)],
            integration: app, windowFrame: window, canContinue: { true },
            focus: { _ in Issue.record("Ambiguous composers must not focus"); return true },
            click: { _, _ in Issue.record("Ambiguous composers must not click"); return true }))
    }

    @Test func openCodeTargetsOnlyTheLabeledPrompt() {
        #expect(ApplicationIntegration.matching("ai.opencode.desktop") == .openCode)
        #expect(ApplicationIntegration.openCode.defaultNativeVoice == nil)
        let bounds = CGRect(x: 0, y: 38, width: 1728, height: 1079)
        let empty = CGRect(x: 424, y: 478, width: 872, height: 44)
        let active = CGRect(x: 504, y: 1009, width: 712, height: 44)
        for (label, frame) in [("提示词", empty), ("提示词", active), ("提示詞", empty), ("Prompt", active)] {
            let prompt = candidate(description: label, frame: frame)
            #expect(KeyboardInjector.integratedComposerMatch(prompt, integration: .openCode, windowFrame: bounds)
                == .init(score: 400, source: .text, allowsFocusClick: true))
        }
        for field in [candidate("搜索会话", role: "AXComboBox"), candidate(description: "搜索会话"),
                      candidate("Prompt", role: "AXTextField"), candidate(description: "Prompt history"),
                      candidate(description: "Prompt", context: "monaco code editor"),
                      candidate(description: "提示词", editable: false), candidate(composerControls: true)] {
            #expect(KeyboardInjector.integratedComposerMatch(field, integration: .openCode, windowFrame: window) == nil)
        }
    }

    @Test(arguments: [ApplicationIntegration.claude, .deepSeek, .gemini, .workBuddy, .hermes, .openCode, .zCode])
    func newDesktopComposerClicksRequireHitTestAndConfirmedFocus(app: ApplicationIntegration) {
        let field: KeyboardInjector.AccessibilityTextCandidate = switch app {
        case .claude: candidate("Write your prompt to Claude")
        case .deepSeek: candidate("Message or run a task, / commands, @ files or sessions")
        case .gemini: candidate("问问 Gemini")
        case .hermes: candidate("", description: "Message Hermes")
        case .openCode: candidate(description: "提示词")
        case .zCode: candidate("向 ZCode 提问，使用 @ 添加上下文，使用 / 选择命令或能力")
        default: candidate(workBuddyControls: true)
        }
        for hit in [false, true] {
            for focused in [false, true] {
                var clicks = 0
                let result = KeyboardInjector.clickIntegratedComposer(field, integration: app,
                    windowFrame: window, canContinue: { true }, hitTest: { _ in hit },
                    postClick: { _ in clicks += 1; return true }, isFocused: { focused }, pause: {})
                #expect(result == (hit && focused))
                #expect(clicks == (hit ? 1 : 0))
            }
        }
    }

    @Test func searchCodeSecureAndUnlabeledGenericEditorsAreNotComposers() {
        for app in ApplicationIntegration.allCases {
            for field in [candidate("Search messages"), candidate("API key composer"),
                          candidate("composer", protected: true), candidate("composer", enabled: false),
                          candidate("composer", context: "monaco code editor"),
                          candidate("composer", role: "AXSecureTextField"),
                          candidate("composer", frame: CGRect(x: 2000, y: 620, width: 600, height: 100))] {
                #expect(KeyboardInjector.integratedComposerScore(field, integration: app, windowFrame: window) == nil)
            }
            if app == .weChat || app == .antigravity || app == .openCode {
                #expect(KeyboardInjector.integratedComposerScore(candidate(context: "Chat message composer"),
                    integration: app, windowFrame: window) == nil)
            } else {
                #expect(KeyboardInjector.integratedComposerMatch(candidate(context: "Chat message composer"),
                    integration: app, windowFrame: window)?.source == .layout)
            }
        }
    }

    @Test func newAndActiveChatLayoutsSurviveFocusLossAndSidebarChanges() {
        let bounds = CGRect(x: 0, y: 38, width: 1728, height: 1079)
        // Public AX frames on macOS, with prompt text intentionally absent.
        let layouts: [(ApplicationIntegration, CGRect, CGRect, CGRect)] = [
            (.workBuddy, CGRect(x: 576, y: 425, width: 942, height: 94),
             CGRect(x: 640, y: 960, width: 824, height: 64), CGRect(x: 396, y: 425, width: 942, height: 94)),
            (.claude, CGRect(x: 643, y: 508, width: 831, height: 66),
             CGRect(x: 606, y: 1022, width: 847, height: 28), CGRect(x: 454, y: 508, width: 831, height: 66)),
            (.deepSeek, CGRect(x: 545, y: 578, width: 908, height: 52),
             CGRect(x: 477, y: 990, width: 909, height: 36), CGRect(x: 405, y: 578, width: 908, height: 52)),
            (.zCode, CGRect(x: 673, y: 536, width: 647, height: 40),
             CGRect(x: 433, y: 1004, width: 1127, height: 40), CGRect(x: 301, y: 1004, width: 1127, height: 40))
        ]
        for (app, empty, active, collapsed) in layouts {
            for frame in [empty, active, collapsed, empty] {
                let field = candidate(frame: frame)
                let placement = ComposerLayoutPolicy.chatComposer.placement(candidate: field, windowFrame: bounds)
                #expect(placement == (frame == active || (app == .zCode && frame == collapsed) ? .bottom : .centered))
                let side = candidate(frame: CGRect(x: 24, y: 440, width: 390, height: 48))
                var attempts = [Int]()
                let focused = KeyboardInjector.focusIntegratedCandidates(
                    [(element: 0, snapshot: side), (element: 1, snapshot: field)],
                    integration: app, windowFrame: bounds, canContinue: { true },
                    focus: { attempts.append($0); return true },
                    click: { _, _ in Issue.record("Layout alone cannot click"); return false })
                #expect(focused && attempts == [1])
                if app == .workBuddy {
                    let verified = candidate(workBuddyControls: true, frame: frame)
                    #expect(KeyboardInjector.integratedComposerMatch(verified, integration: app,
                        windowFrame: bounds)?.source == .controls)
                }
            }
        }
    }

    @Test func incompleteScanCannotProveLayoutUniqueness() {
        var attempted = false
        let result = KeyboardInjector.focusIntegratedCandidates(
            [(element: 1, snapshot: candidate())], integration: .workBuddy, windowFrame: window,
            scanTruncated: true, canContinue: { true }, preserveFocus: { _ in false },
            focus: { _ in attempted = true; return true }, click: { _, _ in attempted = true; return true })
        #expect(!result && !attempted)
        #expect(KeyboardInjector.integratedComposerMatch(candidate("What’s next?"), integration: .gemini,
            windowFrame: window, scanTruncated: true)?.source == .text)
    }

    @Test func liveProbedChatLayoutsAndGenericControlsMatchWithoutFragilePromptText() {
        let largeWindow = CGRect(x: 0, y: 38, width: 1728, height: 1079)

        // Gemini: composer ("What's next?" or arbitrary changed copy) alongside read-only message & disclaimer AXTextAreas.
        let geminiComposer = candidate("Completely new Gemini prompt", frame: CGRect(x: 666, y: 1012, width: 720, height: 37))
        let geminiBubble = candidate("Long previous response", editable: false, frame: CGRect(x: 666, y: 400, width: 720, height: 300))
        let geminiDisclaimer = candidate("Files are backed up", editable: false, frame: CGRect(x: 724, y: 1000, width: 630, height: 42))
        var focused: [String] = []
        #expect(KeyboardInjector.focusIntegratedCandidates(
            [(element: "bubble", snapshot: geminiBubble),
             (element: "disclaimer", snapshot: geminiDisclaimer),
             (element: "composer", snapshot: geminiComposer)],
            integration: .gemini, windowFrame: largeWindow, canContinue: { true },
            focus: { focused.append($0); return true },
            click: { _, _ in Issue.record("Layout match must not click"); return false }))
        #expect(focused == ["composer"])
        #expect(KeyboardInjector.integratedComposerScore(
            candidate("What’s next?", frame: CGRect(x: 666, y: 1012, width: 720, height: 37)),
            integration: .gemini, windowFrame: largeWindow) == 400)

        // DeepSeek Harness & ZCode: centered new-chat AXTextArea alongside AXTextField search box.
        let deepSeekCenter = candidate("Brand new placeholder", frame: CGRect(x: 545, y: 578, width: 908, height: 52))
        let searchSessions = candidate("Search sessions", role: "AXTextField", frame: CGRect(x: 20, y: 120, width: 220, height: 32))
        focused.removeAll()
        #expect(KeyboardInjector.focusIntegratedCandidates(
            [(element: "search", snapshot: searchSessions),
             (element: "composer", snapshot: deepSeekCenter)],
            integration: .deepSeek, windowFrame: largeWindow, canContinue: { true },
            focus: { focused.append($0); return true },
            click: { _, _ in Issue.record("Layout match must not click"); return false }))
        #expect(focused == ["composer"])

        let zCodeCenter = candidate("Updated ZCode prompt", frame: CGRect(x: 673, y: 536, width: 647, height: 40))
        #expect(KeyboardInjector.integratedComposerMatch(zCodeCenter, integration: .zCode, windowFrame: largeWindow)
            == .init(score: 160, source: .layout, allowsFocusClick: false))

        // Claude empty draft: surrounding controls match without a Send button and outrank bare layout.
        let roles = [0: "AXGroup", 1: "AXTextArea", 2: "AXPopUpButton", 3: "AXButton", 4: "AXButton", 5: "AXPopUpButton"]
        let tree = [0: [1, 2, 3, 4, 5]]
        let hasGenericControls = KeyboardInjector.genericChatComposerGroupMatches(
            0,
            role: { roles[$0] ?? "" },
            children: { tree[$0] ?? [] },
            controlLabels: { [2: ["Model: Sonnet"], 3: ["Use voice mode"], 4: ["Dictate"], 5: ["Add files, connectors"]][$0] ?? [] }
        )
        #expect(hasGenericControls)
        let claudeWithControls = candidate("Draft message", composerControls: hasGenericControls,
            frame: CGRect(x: 668, y: 1045, width: 644, height: 21))
        let claudeBareLayout = candidate("Other area", frame: CGRect(x: 668, y: 700, width: 644, height: 40))
        focused.removeAll()
        #expect(KeyboardInjector.focusIntegratedCandidates(
            [(element: "bare", snapshot: claudeBareLayout),
             (element: "controls", snapshot: claudeWithControls)],
            integration: .claude, windowFrame: largeWindow, canContinue: { true },
            focus: { focused.append($0); return true },
            click: { _, _ in Issue.record("Direct focus must not click"); return false }))
        #expect(focused == ["controls"])
        #expect(KeyboardInjector.integratedComposerMatch(claudeWithControls, integration: .claude, windowFrame: largeWindow)
            == .init(score: 410, source: .controls, allowsFocusClick: true))

        // Antigravity (IDE) keeps layoutPolicy == nil so unlabeled editors are never guessed.
        #expect(AppIntegrationCatalog.definition(for: .antigravity).focus.layoutPolicy == nil)
        #expect(KeyboardInjector.integratedComposerScore(candidate(), integration: .antigravity, windowFrame: window) == nil)
    }

    @Test func weChatRequiresVerifiedIdentifierRatherThanGeometryOrLabelGuessing() {
        #expect(KeyboardInjector.integratedComposerScore(candidate(), integration: .weChat, windowFrame: window) == nil)
        #expect(KeyboardInjector.integratedComposerScore(candidate("message"), integration: .weChat, windowFrame: window) == nil)
        #expect(KeyboardInjector.integratedComposerScore(candidate("Search", identifier: "chat_input_field"),
            integration: .weChat, windowFrame: window) == nil)
        let verified = candidate(identifier: "chat_input_field")
        #expect(KeyboardInjector.isVerifiedIntegratedComposer(verified, integration: .weChat))
        #expect(KeyboardInjector.integratedComposerClickPoint(verified, integration: .weChat, windowFrame: window) != nil)
        #expect(!KeyboardInjector.isVerifiedIntegratedComposer(candidate("Message input"), integration: .weChat))
    }

    @Test func builtInComposersAllowSensitiveKeywordsInWindowContextOnly() {
        let sensitiveContexts = ["Fix OAuth token refresh — Claude", "API key rotation", "Password reset flow", "微信支付银行卡"]
        for ctx in sensitiveContexts {
            let claude = candidate("Write your prompt to Claude", context: ctx)
            #expect(KeyboardInjector.integratedComposerMatch(claude, integration: .claude, windowFrame: window)?.source == .text)
            let codex = candidate(identifier: "prompt-textarea", context: ctx)
            #expect(KeyboardInjector.integratedComposerMatch(codex, integration: .chatGPT, windowFrame: window)?.source == .identifier)
            let weChat = candidate(identifier: "chat_input_field", context: ctx)
            #expect(KeyboardInjector.integratedComposerMatch(weChat, integration: .weChat, windowFrame: window)?.source == .identifier)
            let geminiLayout = candidate(context: ctx)
            #expect(KeyboardInjector.integratedComposerMatch(geminiLayout, integration: .gemini, windowFrame: window)?.source == .layout)
        }
        // Own-field sensitive labels remain strictly rejected.
        #expect(KeyboardInjector.integratedComposerMatch(candidate("API key"), integration: .claude, windowFrame: window) == nil)
        #expect(KeyboardInjector.integratedComposerMatch(candidate("Password", identifier: "prompt-textarea"), integration: .chatGPT, windowFrame: window) == nil)
    }

    @Test func resyncFocusedIntegratedComposerSupportsGenericControlVerifiedComposers() {
        let controlsOnly = candidate("Unrecognized prompt copy", composerControls: true)
        var clicks = 0
        let outcome = KeyboardInjector.resyncFocusedIntegratedComposer(
            controlsOnly,
            integration: .antigravity,
            windowFrame: window,
            canContinue: { true },
            hitTest: { _ in true },
            postClick: { _ in clicks += 1; return true },
            isFocused: { true },
            readSelectedRange: { CFRange(location: 0, length: 0) },
            isSelectedRangeSettable: { true },
            pause: {}
        )
        #expect(outcome == .resynced)
        #expect(clicks == 1)
    }

    @Test func appIntegrationIsImmediatelyBeforeAboutAndHasLocalizedDescriptions() throws {
        let sections = SettingsPageBehavior.sidebarSectionOrder
        #expect(sections.suffix(2) == [.applicationIntegration, .about])
        try withSettings { settings, _ in
            let localization = LocalizationStore(settings: settings)
            for language in [AppLanguage.english, .simplifiedChinese] {
                localization.select(language)
                for key in ["application_integration.title", "application_integration.introduction"] +
                    ApplicationIntegration.allCases.map(\.detailKey) +
                    [ApplicationIntegrationPreparationState.waiting, .ready, .preserved, .unavailable, .focusTimedOut,
                     .voiceTriggered, .voiceTriggeredPreserved, .voiceTriggeredWithoutFocus, .cancelled(.timedOut), .cancelled(.actionFailed)]
                        .map(ApplicationIntegrationStatus.messageKey) + ["application_integration.permission.missing"] {
                    #expect(localization.text(key) != key)
                }
            }
            localization.select(.simplifiedChinese)
            #expect(AppIntegrationCatalog.sortedDefinitions(using: localization).map(\.integration) ==
                [.weChat, .antigravity, .chatGPT, .claude, .deepSeek, .gemini, .hermes, .openCode, .workBuddy, .zCode])
            localization.select(.english)
            #expect(AppIntegrationCatalog.sortedDefinitions(using: localization).map(\.integration) ==
                [.antigravity, .chatGPT, .claude, .deepSeek, .gemini, .hermes, .openCode, .weChat, .workBuddy, .zCode])
        }
    }

    @Test func accessibilityChildPriorityTimeRemainingCheckerAvoidsExclusivityConflict() {
        var now: TimeInterval = 10
        var budget = AccessibilityTraversalBudget(maximumNodes: 4, maximumDuration: 1, uptime: { now })
        let hasRemainingTime = budget.timeRemainingChecker
        let windowFrame = CGRect(x: 0, y: 0, width: 1000, height: 800)

        let priority = KeyboardInjector.accessibilityChildPriority(
            role: {
                #expect(hasRemainingTime())
                return "AXTextArea"
            },
            frame: { CGRect(x: 200, y: 600, width: 600, height: 120) },
            windowFrame: windowFrame,
            budget: &budget
        )
        #expect(priority != nil)

        now = 12
        let expiredPriority = KeyboardInjector.accessibilityChildPriority(
            role: {
                #expect(!hasRemainingTime())
                return "AXTextArea"
            },
            frame: { nil },
            windowFrame: windowFrame,
            budget: &budget
        )
        #expect(expiredPriority == nil)
    }
}
