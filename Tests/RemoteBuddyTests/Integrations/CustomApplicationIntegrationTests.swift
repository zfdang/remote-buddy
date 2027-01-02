import AppKit
import ApplicationServices
import Combine
import CoreGraphics
import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Custom application integrations")
@MainActor
struct CustomApplicationIntegrationTests {
    private func candidate(
        role: String = "AXTextArea",
        subrole: String = "",
        roleDescription: String = "",
        identifier: String = "",
        title: String = "",
        description: String = "",
        help: String = "",
        placeholder: String = "",
        context: String = "",
        ancestorRoles: [String] = [],
        frame: CGRect? = CGRect(x: 120, y: 580, width: 520, height: 80),
        enabled: Bool = true,
        editable: Bool = true,
        protectedContent: Bool = false
    ) -> KeyboardInjector.AccessibilityTextCandidate {
        KeyboardInjector.AccessibilityTextCandidate(
            role: role,
            subrole: subrole,
            roleDescription: roleDescription,
            protectedContent: protectedContent,
            identifier: identifier,
            title: title,
            description: description,
            help: help,
            placeholder: placeholder,
            context: context,
            ancestorRoles: ancestorRoles,
            frame: frame,
            enabled: enabled,
            editable: editable
        )
    }

    @Test func persistenceRoundTripSanitizesBuiltInsSelfAndDuplicates() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)

        // Catalog apps already have unified entries and cannot be added again as user entries;
        // Remote Buddy itself is also rejected.
        #expect(settings.addCustomApplicationIntegration(
            CustomApplicationIntegration(
                displayName: "WeChat",
                bundleIdentifier: ApplicationIntegration.weChat.bundleIdentifier,
                applicationPath: "/Applications/WeChat.app"
            )
        ) == nil)
        if let ownBundle = Bundle.main.bundleIdentifier {
            #expect(settings.addCustomApplicationIntegration(
                CustomApplicationIntegration(
                    displayName: "Remote Buddy",
                    bundleIdentifier: ownBundle,
                    applicationPath: Bundle.main.bundlePath
                )
            ) == nil)
        }

        // Catalog apps can record a custom focus target directly on their unified entry,
        // switch freely between builtIn / custom / off, and retain the recorded target.
        let weChatEntryID = AppIntegrationEntry.catalogID(for: .weChat)
        let weChatTarget = CustomIntegrationInputTarget.windowCoordinate(
            CustomIntegrationCoordinateTarget(
                horizontalRatio: 0.5,
                verticalRatio: 0.9,
                bottomInset: 48,
                minimumWindowWidth: 300,
                minimumWindowHeight: 200
            )
        )
        #expect(settings.saveRecordedCustomFocusTarget(weChatTarget, for: weChatEntryID))
        let reloadedWithOverride = AppSettings(defaults: defaults)
        #expect(reloadedWithOverride.activeApplicationIntegrationTarget(for: ApplicationIntegration.weChat.bundleIdentifier)
            == .custom(bundleIdentifier: ApplicationIntegration.weChat.bundleIdentifier, displayName: "WeChat", target: weChatTarget))

        reloadedWithOverride.setAllApplicationIntegrations(enabled: false)
        #expect(reloadedWithOverride.activeApplicationIntegrationTarget(for: ApplicationIntegration.weChat.bundleIdentifier) == nil)
        reloadedWithOverride.setAllApplicationIntegrations(enabled: true)
        #expect(reloadedWithOverride.isApplicationIntegrationEnabled(.weChat))
        #expect(reloadedWithOverride.isApplicationIntegrationEnabled(.claude))
        // Switching back to built-in restores built-in focus while preserving the recorded target.
        reloadedWithOverride.setApplicationFocusMode(.builtIn, for: weChatEntryID)
        #expect(reloadedWithOverride.activeApplicationIntegrationTarget(for: ApplicationIntegration.weChat.bundleIdentifier)
            == .builtIn(.weChat))
        #expect(reloadedWithOverride.applicationIntegrationEntry(id: weChatEntryID)?.customFocusTarget == weChatTarget)
        reloadedWithOverride.setApplicationFocusMode(.custom, for: weChatEntryID)
        #expect(reloadedWithOverride.activeApplicationIntegrationTarget(for: ApplicationIntegration.weChat.bundleIdentifier)
            == .custom(bundleIdentifier: ApplicationIntegration.weChat.bundleIdentifier, displayName: "WeChat", target: weChatTarget))

        let target = CustomIntegrationAccessibilityTarget(
            role: "AXTextArea",
            subrole: "",
            roleDescription: "text entry area",
            identifier: "reply-input",
            title: "",
            description: "Reply",
            help: "",
            placeholder: "Write a reply…",
            context: "Channel thread",
            ancestorRoles: ["AXScrollArea", "AXGroup", "AXWindow"],
            normalizedFrame: NormalizedAccessibilityFrame(x: 0.2, y: 0.8, width: 0.6, height: 0.1)
        )
        let firstID = try #require(
            settings.addCustomApplicationIntegration(
                CustomApplicationIntegration(
                    displayName: "Slack",
                    bundleIdentifier: "com.tinyspeck.slackmacgap",
                    applicationPath: "/Applications/Slack.app",
                    focusMode: .custom,
                    target: .accessibility(target)
                )
            )
        )
        // Adding duplicate bundleIdentifier returns the existing ID rather than duplicating.
        let duplicateID = settings.addCustomApplicationIntegration(
            CustomApplicationIntegration(
                displayName: "Slack Copy",
                bundleIdentifier: "com.tinyspeck.slackmacgap",
                applicationPath: "/Applications/Slack.app"
            )
        )
        #expect(duplicateID == firstID)
        #expect(settings.customApplicationIntegrations.count == 1)

        let reloaded = AppSettings(defaults: defaults)
        let loadedItem = try #require(reloaded.customApplicationIntegration(id: firstID))
        #expect(loadedItem.target == .accessibility(target))
        #expect(loadedItem.isActive)
        #expect(reloaded.activeApplicationIntegrationTarget(for: "com.tinyspeck.slackmacgap")
            == .custom(bundleIdentifier: "com.tinyspeck.slackmacgap", displayName: "Slack", target: .accessibility(target)))

        reloaded.setApplicationFocusMode(.off, for: AppIntegrationEntry.userID(for: firstID))
        #expect(reloaded.activeApplicationIntegrationTarget(for: "com.tinyspeck.slackmacgap") == nil)

        reloaded.setAllApplicationIntegrations(enabled: true)
        #expect(reloaded.customApplicationIntegration(id: firstID)?.focusMode == .custom)

        reloaded.removeCustomApplicationIntegration(id: firstID)
        #expect(AppSettings(defaults: defaults).customApplicationIntegrations.isEmpty)
    }

    @Test func semanticAndUnlabeledCandidateScoringEnforcePrecisionAndSafety() throws {
        let windowFrame = CGRect(x: 100, y: 100, width: 800, height: 600)

        let semanticTarget = CustomIntegrationAccessibilityTarget(
            role: "AXTextArea",
            subrole: "",
            roleDescription: "text entry area",
            identifier: "composer-input",
            title: "",
            description: "Message box",
            help: "",
            placeholder: "Type a message",
            context: "Main conversation",
            ancestorRoles: ["AXScrollArea", "AXGroup", "AXWindow"],
            normalizedFrame: NormalizedAccessibilityFrame.from(
                elementFrame: CGRect(x: 220, y: 600, width: 620, height: 60),
                windowFrame: windowFrame
            )
        )
        let matchingCandidate = candidate(
            identifier: "composer-input",
            description: "Message box",
            placeholder: "Type a message",
            context: "Main conversation",
            ancestorRoles: ["AXScrollArea", "AXGroup", "AXWindow"],
            frame: CGRect(x: 220, y: 600, width: 620, height: 60)
        )
        let unrelatedCandidate = candidate(
            identifier: "sidebar-search",
            placeholder: "Search messages",
            frame: CGRect(x: 110, y: 140, width: 180, height: 32)
        )
        let sensitiveCandidate = candidate(
            identifier: "composer-input",
            title: "API Key Password",
            placeholder: "Type a message",
            frame: CGRect(x: 220, y: 600, width: 620, height: 60)
        )

        #expect(KeyboardInjector.customRecordedCandidateScore(
            matchingCandidate,
            target: semanticTarget,
            windowFrame: windowFrame
        ) != nil)
        #expect(KeyboardInjector.customRecordedCandidateScore(
            unrelatedCandidate,
            target: semanticTarget,
            windowFrame: windowFrame
        ) == nil)
        #expect(KeyboardInjector.customRecordedCandidateScore(
            sensitiveCandidate,
            target: semanticTarget,
            windowFrame: windowFrame
        ) == nil)
        #expect(KeyboardInjector.bestCustomRecordedCandidateIndex(
            [unrelatedCandidate, matchingCandidate],
            target: semanticTarget,
            windowFrame: windowFrame
        ) == 1)

        // Unlabeled UI relies on tight geometry + ancestor roles, rejecting ties and search fields.
        let unlabeledTarget = CustomIntegrationAccessibilityTarget(
            role: "AXTextArea",
            subrole: "",
            roleDescription: "",
            identifier: "",
            title: "",
            description: "",
            help: "",
            placeholder: "",
            context: "",
            ancestorRoles: ["AXScrollArea", "AXGroup", "AXWindow"],
            normalizedFrame: NormalizedAccessibilityFrame.from(
                elementFrame: CGRect(x: 220, y: 600, width: 620, height: 60),
                windowFrame: windowFrame
            )
        )
        let unlabeledMatch = candidate(
            ancestorRoles: ["AXScrollArea", "AXGroup", "AXWindow"],
            frame: CGRect(x: 225, y: 598, width: 615, height: 60)
        )
        let unlabeledSearch = candidate(
            placeholder: "Search",
            ancestorRoles: ["AXScrollArea", "AXGroup", "AXWindow"],
            frame: CGRect(x: 225, y: 598, width: 615, height: 60)
        )
        #expect(KeyboardInjector.bestCustomRecordedCandidateIndex(
            [unlabeledSearch, unlabeledMatch],
            target: unlabeledTarget,
            windowFrame: windowFrame
        ) == 1)

        // Exact tie returns nil instead of guessing.
        #expect(KeyboardInjector.bestCustomRecordedCandidateIndex(
            [unlabeledMatch, unlabeledMatch],
            target: unlabeledTarget,
            windowFrame: windowFrame
        ) == nil)
    }

    @Test func coordinateFallbackPreservesBottomInsetAndRejectsTinyWindows() throws {
        let recordedWindow = CGRect(x: 100, y: 100, width: 800, height: 600)
        // Bottom-anchored click: y = 640 (bottomInset = 60, verticalRatio = 540/600 = 0.90 >= 0.65)
        let coord = try #require(
            CustomIntegrationCoordinateTarget.from(
                clickPoint: CGPoint(x: 500, y: 640),
                windowFrame: recordedWindow
            )
        )

        let tallerWindow = CGRect(x: 50, y: 50, width: 1000, height: 1000)
        let tallerPoint = try #require(coord.focusPoint(in: tallerWindow))
        #expect(abs(tallerPoint.x - 550) < 0.01)
        // Clamped by bottomInset (60), not drifted 100pt up!
        #expect(abs((tallerWindow.maxY - tallerPoint.y) - 60) < 0.01)

        let tinyWindow = CGRect(x: 0, y: 0, width: 100, height: 100)
        #expect(coord.focusPoint(in: tinyWindow) == nil)
    }

    @Test func controllerDispatchesCustomIntegrationWithHigherPrecedenceThanBuiltIn() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let notifications = NotificationCenter()

        let customTarget = CustomIntegrationInputTarget.windowCoordinate(
            CustomIntegrationCoordinateTarget(
                horizontalRatio: 0.5,
                verticalRatio: 0.9,
                bottomInset: 50,
                minimumWindowWidth: 300,
                minimumWindowHeight: 200
            )
        )
        let customID = try #require(
            settings.addCustomApplicationIntegration(
                CustomApplicationIntegration(
                    displayName: "Custom Chat",
                    bundleIdentifier: "com.example.customchat",
                    applicationPath: "/Applications/CustomChat.app",
                    focusMode: .custom,
                    target: customTarget
                )
            )
        )
        _ = try #require(settings.customApplicationIntegration(id: customID))

        let claudeEntryID = AppIntegrationEntry.catalogID(for: .claude)
        #expect(settings.saveRecordedCustomFocusTarget(customTarget, for: claudeEntryID))

        var current: (bundleIdentifier: String?, pid: pid_t)? = ("com.example.customchat", 888)
        var builtInCalls: [ApplicationIntegration] = []
        var customCalls: [(bundleIdentifier: String, target: CustomIntegrationInputTarget)] = []
        let controller = ApplicationIntegrationController(
            settings: settings,
            notifications: notifications,
            frontmost: { current },
            focus: { integration, _, done in
                builtInCalls.append(integration)
                done(.focused)
                return ScheduledOperation {}
            },
            focusCustom: { bundleID, target, _, done in
                customCalls.append((bundleID, target))
                done(.focused)
                return ScheduledOperation {}
            }
        )
        controller.start()

        var waitOutcome: VoiceInputDestinationWaitResult?
        _ = controller.prepareForVoiceInput { waitOutcome = $0 }
        #expect(builtInCalls.isEmpty)
        #expect(customCalls.count == 1)
        #expect(customCalls[0].bundleIdentifier == "com.example.customchat")
        #expect(customCalls[0].target == customTarget)
        #expect(waitOutcome == .ready)

        // Catalog app switched to custom focus mode uses the recorded custom target.
        current = (ApplicationIntegration.claude.bundleIdentifier, 999)
        _ = controller.prepareForVoiceInput { _ in }
        #expect(builtInCalls.isEmpty)
        #expect(customCalls.count == 2)
        #expect(customCalls[1].bundleIdentifier == ApplicationIntegration.claude.bundleIdentifier)
        #expect(customCalls[1].target == customTarget)

        // Switching the catalog app back to built-in falls back cleanly to built-in focus.
        settings.setApplicationFocusMode(.builtIn, for: claudeEntryID)
        _ = controller.prepareForVoiceInput { _ in }
        #expect(builtInCalls == [.claude])
    }

    @Test func enabledCustomIntegrationRequestsAccessibilityAndOrderedVoiceFn() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        settings.setAllApplicationIntegrations(enabled: false)
        settings.voiceKeyMode = .function
        settings.voiceTapModeEnabled = false

        let model = BridgeAppModel(settings: settings, initialAudioDevices: [])
        #expect(!model.requiresOrderedVoiceFn)

        let id = try #require(
            settings.addCustomApplicationIntegration(
                CustomApplicationIntegration(
                    displayName: "Custom Notes",
                    bundleIdentifier: "com.example.notes",
                    applicationPath: "/Applications/Notes.app",
                    focusMode: .custom,
                    target: .windowCoordinate(
                        CustomIntegrationCoordinateTarget(
                            horizontalRatio: 0.5,
                            verticalRatio: 0.85,
                            bottomInset: 40,
                            minimumWindowWidth: 200,
                            minimumWindowHeight: 160
                        )
                    )
                )
            )
        )
        #expect(settings.hasAnyEnabledApplicationIntegration)
        #expect(model.requiresOrderedVoiceFn)

        settings.setApplicationFocusMode(.off, for: AppIntegrationEntry.userID(for: id))
        #expect(!model.requiresOrderedVoiceFn)
    }

    @Test func customIntegrationPathNeverEnablesUndocumentedAXAttributesOrReadsTextValues() throws {
        let root = try testRepositoryRootURL()
        let customSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteBuddy/Input/KeyboardInjector.CustomIntegration.swift")
        )
        for forbidden in ["announceManualAccessibility", "AXManualAccessibility", "AXEnhancedUserInterface", "kAXValueAttribute"] {
            #expect(!customSource.contains(forbidden))
        }
        #expect(KeyboardInjector.quartzPoint(fromAppKitPoint: CGPoint(x: 320, y: 200), primaryScreenHeight: 1080)
            == CGPoint(x: 320, y: 880))
    }

    @Test func unifiedListSortsCatalogAndUserEntriesTogether() throws {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        _ = try #require(settings.addCustomApplicationIntegration(
            CustomApplicationIntegration(
                displayName: "飞书",
                bundleIdentifier: "com.electron.lark",
                applicationPath: "/Applications/Feishu.app"
            )
        ))
        _ = try #require(settings.addCustomApplicationIntegration(
            CustomApplicationIntegration(
                displayName: "Slack",
                bundleIdentifier: "com.tinyspeck.slackmacgap",
                applicationPath: "/Applications/Slack.app"
            )
        ))

        let entries = AppIntegrationEntry.sorted(
            settings.applicationIntegrationEntries(using: { key in
                key == "application.wechat" ? "微信" : key
            })
        )
        let names = entries.map(\.displayName)
        #expect(entries.count == ApplicationIntegration.allCases.count + 2)
        #expect(Set(names.prefix(2)) == ["微信", "飞书"])
        #expect(names.contains("Slack"))
        #expect(names.filter { $0 == "ChatGPT" }.count == 1)
        #expect(names.filter { $0 == "微信" }.count == 1)

        #expect(Array(names.dropFirst(2)) == [
            "Antigravity",
            "ChatGPT",
            "Claude",
            "DeepSeek Harness",
            "Gemini",
            "Hermes",
            "OpenCode",
            "Slack",
            "WorkBuddy",
            "ZCode",
        ])
    }

    @Test func dynamicPromptRequiresUniqueMatchingStructure() {
        let window = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let frame = CGRect(x: 100, y: 600, width: 700, height: 48)
        let roles = ["AXGroup", "AXWindow"]
        func recording(role: String = "AXTextArea", identifier: String = "") -> CustomIntegrationAccessibilityTarget {
            CustomIntegrationAccessibilityTarget(
                role: role, subrole: "", roleDescription: "", identifier: identifier,
                title: "有问题尽管问", description: "", help: "", placeholder: "Ask anything",
                context: "", ancestorRoles: roles,
                normalizedFrame: .from(elementFrame: frame, windowFrame: window)
            )
        }
        var result = ""
        func best(_ candidates: [KeyboardInjector.AccessibilityTextCandidate],
                  target: CustomIntegrationAccessibilityTarget? = nil) -> Int? {
            KeyboardInjector.bestCustomRecordedCandidateIndex(
                candidates, target: target ?? recording(), windowFrame: window, diagnose: { result = $0 }
            )
        }
        let changed = candidate(title: "帮我总结", ancestorRoles: roles, frame: frame.offsetBy(dx: 2, dy: 1))
        let empty = candidate(ancestorRoles: roles, frame: frame)
        let grown = CGRect(x: 100, y: 528, width: 700, height: 120)
        #expect(best([candidate(ancestorRoles: roles, frame: grown)]) == 0)
        #expect(result == "structural")
        #expect(best([candidate(ancestorRoles: roles, frame: grown.offsetBy(dx: 0, dy: -24))]) == nil)
        #expect(result == "unmatched")
        #expect(best([changed], target: recording(identifier: "composer")) == nil)
        #expect(best([candidate(role: "AXComboBox", ancestorRoles: roles, frame: frame)],
                     target: recording(role: "AXComboBox")) == nil)
        #expect(best([candidate(subrole: "AXOther", ancestorRoles: roles, frame: frame)]) == nil)
        #expect(best([changed]) == 0)
        #expect(best([empty]) == 0)
        #expect(best([changed, empty]) == nil)
        #expect(result == "ambiguous")
        #expect(best([changed, candidate(title: "有问题尽管问", ancestorRoles: roles, frame: frame)]) == 1)
        #expect(result == "semantic")
        #expect(best([candidate(title: "Search", ancestorRoles: roles, frame: frame)]) == nil)
        #expect(best([candidate(title: "Password", ancestorRoles: roles, frame: frame)]) == nil)
        #expect(best([candidate(ancestorRoles: ["AXToolbar", "AXWindow"], frame: frame)]) == nil)
        #expect(best([candidate(ancestorRoles: roles, frame: frame.offsetBy(dx: 0, dy: 50))]) == nil)
        #expect(best([candidate(ancestorRoles: roles, frame: nil)]) == nil)
        // Read-only AXTextArea (e.g. Gemini bubbles/disclaimers) is rejected even at the exact recorded frame.
        #expect(best([candidate(title: "有问题尽管问", ancestorRoles: roles, frame: frame, editable: false)]) == nil)

        // Bottom-anchored composer still matches structurally after sidebar toggle shifts x/width.
        let sidebarCollapsed = CGRect(x: 280, y: 604, width: 520, height: 48)
        #expect(best([candidate(title: "全新提示词", ancestorRoles: roles, frame: sidebarCollapsed)]) == 0)
        #expect(result == "structural")
        // Narrow sidebar field or non-overlapping opposite-side box is rejected.
        #expect(best([candidate(ancestorRoles: roles, frame: CGRect(x: 10, y: 600, width: 200, height: 48))]) == nil)
        #expect(best([candidate(ancestorRoles: roles, frame: CGRect(x: 680, y: 600, width: 300, height: 48))]) == nil)
    }

    @Test func changedPromptCanMoveBetweenNewAndActiveChatOnlyWithControls() {
        let bounds = CGRect(x: 0, y: 38, width: 1728, height: 1079)
        let roles = ["AXGroup", "AXGroup", "AXWebArea"]
        let empty = CGRect(x: 576, y: 425, width: 942, height: 94)
        let active = CGRect(x: 640, y: 960, width: 824, height: 64)
        for (before, after) in [(empty, active), (active, empty)] {
            let target = CustomIntegrationAccessibilityTarget(
                role: "AXTextArea", subrole: "", roleDescription: "", identifier: "",
                title: "Original prompt", description: "", help: "", placeholder: "", context: "",
                ancestorRoles: roles, normalizedFrame: .from(elementFrame: before, windowFrame: bounds))
            let moved = candidate(title: "Different prompt", ancestorRoles: roles, frame: after)
            let search = candidate(title: "Search", ancestorRoles: roles, frame: after)
            let bubble = candidate(ancestorRoles: roles, frame: after, editable: false)
            let other = candidate(ancestorRoles: roles, frame: after.offsetBy(dx: -550, dy: 0))
            func best(_ fields: [KeyboardInjector.AccessibilityTextCandidate], controls: Bool) -> Int? {
                KeyboardInjector.bestCustomRecordedCandidateIndex(fields, target: target, windowFrame: bounds,
                    relocationFallback: {
                        KeyboardInjector.relocatedComposerIndex(fields, target: target, windowFrame: bounds,
                            controlsSurround: { _ in controls })
                    })
            }
            #expect(best([search, bubble, other, moved], controls: true) == 3)
            let recordedSearch = CustomIntegrationAccessibilityTarget(
                role: "AXTextArea", subrole: "", roleDescription: "", identifier: "",
                title: "Search", description: "", help: "", placeholder: "", context: "",
                ancestorRoles: roles, normalizedFrame: target.normalizedFrame)
            #expect(KeyboardInjector.relocatedComposerIndex([moved], target: recordedSearch,
                windowFrame: bounds, controlsSurround: { _ in true }) == nil)
            #expect(best([moved], controls: false) == nil)
            #expect(best([moved, moved], controls: true) == nil)
            let exact = candidate(title: "Original prompt", ancestorRoles: roles, frame: before)
            #expect(best([exact, exact, moved], controls: true) == nil)
        }
    }

    @Test func sidebarToleranceRejectsAnAdjacentFieldInATallWindow() {
        let window = CGRect(x: 0, y: 0, width: 1000, height: 1600)
        let recorded = CGRect(x: 100, y: 1300, width: 700, height: 24)
        let roles = ["AXGroup", "AXWindow"]
        let target = CustomIntegrationAccessibilityTarget(
            role: "AXTextArea", subrole: "", roleDescription: "", identifier: "",
            title: "Old prompt", description: "", help: "", placeholder: "",
            context: "", ancestorRoles: roles,
            normalizedFrame: .from(elementFrame: recorded, windowFrame: window)
        )
        let resized = CGRect(x: 280, y: 1300, width: 520, height: 24)
        let adjacent = candidate(title: "Other", ancestorRoles: roles, frame: resized.offsetBy(dx: 0, dy: 28))
        let composer = candidate(title: "New prompt", ancestorRoles: roles, frame: resized)
        #expect(KeyboardInjector.customRecordedCandidateScore(adjacent, target: target, windowFrame: window) == nil)
        #expect(KeyboardInjector.customRecordedCandidateScore(composer, target: target, windowFrame: window) != nil)
    }

    @Test func recordedComposerRejectsSearchBoxSharingWindowContext() {
        let windowFrame = CGRect(x: 100, y: 100, width: 800, height: 600)
        let recordedComposer = CustomIntegrationAccessibilityTarget(
            role: "AXTextField",
            subrole: "",
            roleDescription: "text field",
            identifier: "composer",
            title: "",
            description: "",
            help: "",
            placeholder: "Message",
            context: "Acme Chat",
            ancestorRoles: ["AXGroup", "AXWindow"],
            normalizedFrame: NormalizedAccessibilityFrame.from(
                elementFrame: CGRect(x: 200, y: 620, width: 620, height: 48),
                windowFrame: windowFrame
            )
        )
        let searchBox = candidate(
            role: "AXTextField",
            subrole: "",
            roleDescription: "text field",
            identifier: "search",
            placeholder: "Search",
            context: "Acme Chat",
            ancestorRoles: ["AXGroup", "AXWindow"],
            frame: CGRect(x: 120, y: 130, width: 220, height: 28)
        )
        let searchBoxWithSubrole = candidate(
            role: "AXTextField",
            subrole: "AXSearchField",
            roleDescription: "search text field",
            identifier: "",
            placeholder: "Message",
            context: "Acme Chat",
            ancestorRoles: ["AXGroup", "AXWindow"],
            frame: CGRect(x: 120, y: 130, width: 220, height: 28)
        )

        #expect(KeyboardInjector.customRecordedCandidateScore(
            searchBox,
            target: recordedComposer,
            windowFrame: windowFrame
        ) == nil)
        #expect(KeyboardInjector.customRecordedCandidateScore(
            searchBoxWithSubrole,
            target: recordedComposer,
            windowFrame: windowFrame
        ) == nil)
        #expect(KeyboardInjector.bestCustomRecordedCandidateIndex(
            [searchBox, searchBoxWithSubrole],
            target: recordedComposer,
            windowFrame: windowFrame
        ) == nil)

        // Even an unlabeled recorded composer sharing window context must not match a distant search box.
        let unlabeledComposerWithWindowContext = CustomIntegrationAccessibilityTarget(
            role: "AXTextArea",
            subrole: "",
            roleDescription: "",
            identifier: "",
            title: "",
            description: "",
            help: "",
            placeholder: "",
            context: "Acme Chat",
            ancestorRoles: ["AXGroup", "AXWindow"],
            normalizedFrame: NormalizedAccessibilityFrame.from(
                elementFrame: CGRect(x: 200, y: 620, width: 620, height: 48),
                windowFrame: windowFrame
            )
        )
        #expect(!unlabeledComposerWithWindowContext.hasOwnSemanticFingerprint)
        let distantBox = candidate(
            role: "AXTextArea",
            context: "Acme Chat",
            ancestorRoles: ["AXGroup", "AXWindow"],
            frame: CGRect(x: 120, y: 130, width: 220, height: 28)
        )
        #expect(KeyboardInjector.customRecordedCandidateScore(
            distantBox,
            target: unlabeledComposerWithWindowContext,
            windowFrame: windowFrame
        ) == nil)
    }

    @Test func preRollBufferUsesFiveSecondCapacityWhenOnlyCustomIntegrationIsEnabled() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        settings.setAllApplicationIntegrations(enabled: false)
        settings.voiceKeyMode = .function
        settings.voiceTapModeEnabled = false

        let customTarget = CustomIntegrationInputTarget.windowCoordinate(
            CustomIntegrationCoordinateTarget(
                horizontalRatio: 0.5,
                verticalRatio: 0.9,
                bottomInset: 48,
                minimumWindowWidth: 200,
                minimumWindowHeight: 160
            )
        )
        _ = try #require(
            settings.addCustomApplicationIntegration(
                CustomApplicationIntegration(
                    displayName: "Custom Chat",
                    bundleIdentifier: "com.example.customchat",
                    applicationPath: "/Applications/CustomChat.app",
                    focusMode: .custom,
                    target: customTarget
                )
            )
        )

        let model = BridgeAppModel(settings: settings, initialAudioDevices: [])
        var focusDone: ((ApplicationFocusResult) -> Void)?
        let controller = ApplicationIntegrationController(
            settings: settings,
            notifications: NotificationCenter(),
            frontmost: { ("com.example.customchat", 777) },
            focusCustom: { _, _, _, done in
                focusDone = done
                return ScheduledOperation {}
            },
            onStateChange: { model.recordApplicationIntegrationStatus($0) }
        )
        model.applicationIntegrationController = controller
        controller.start()
        defer { controller.stop() }

        #expect(model.updateVoiceKeyState(
            streaming: true,
            forceSoftware: false,
            keySetter: { _, _ in true }
        ))
        // Simulate 1 full second (16,000 samples at 16 kHz); must retain all samples instead of 0.5s (8,000).
        let oneSecondAudio = [Int16](repeating: 1, count: 16_000)
        let buffered = model.voiceSession.commandAudio.appendIfWaiting(oneSecondAudio)
        #expect(buffered)
        let finishFocus = try #require(focusDone)
        finishFocus(.focused)
        let drained = model.voiceSession.commandAudio.drain()
        #expect(drained.count == 16_000)
        #expect(model.updateVoiceKeyState(streaming: false, forceSoftware: true, keySetter: { _, _ in true }))
    }

    @Test func coordinateFallbackRejectsNonInputControlsAndStopsRetryingAfterSingleClick() {
        for blockedRole in ["AXButton", "AXMenuItem", "AXLink", "AXCheckBox", "AXPopUpButton", "AXToolbar", "AXTab"] {
            #expect(!KeyboardInjector.permitsCoordinateFallbackClick(
                hitRole: blockedRole,
                hitSubrole: "",
                hitSemanticText: "Send"
            ))
        }
        #expect(!KeyboardInjector.permitsCoordinateFallbackClick(
            hitRole: "AXTextField",
            hitSubrole: "AXSearchField",
            hitSemanticText: "Search"
        ))
        #expect(!KeyboardInjector.permitsCoordinateFallbackClick(
            hitRole: "AXTextField",
            hitSubrole: kAXSecureTextFieldSubrole,
            hitSemanticText: ""
        ))
        #expect(!KeyboardInjector.permitsCoordinateFallbackClick(
            hitRole: "AXGroup",
            hitSubrole: "",
            hitSemanticText: "API Key"
        ))
        for permittedRole in [nil, "", "AXGroup", "AXWindow", "AXWebArea", "AXUnknown", "AXTextArea"] {
            #expect(KeyboardInjector.permitsCoordinateFallbackClick(
                hitRole: permittedRole,
                hitSubrole: "",
                hitSemanticText: "Chat canvas"
            ))
        }

        let coordTarget = CustomIntegrationInputTarget.windowCoordinate(
            CustomIntegrationCoordinateTarget(
                horizontalRatio: 0.5,
                verticalRatio: 0.9,
                bottomInset: 48,
                minimumWindowWidth: 200,
                minimumWindowHeight: 160
            )
        )
        // Before any click has been posted, retry is allowed; once a coordinate click ran, never retry clicking.
        #expect(KeyboardInjector.customFocusShouldRetry(
            result: .unavailable,
            attemptNumber: 0,
            clickAttempted: false,
            target: coordTarget
        ))
        #expect(!KeyboardInjector.customFocusShouldRetry(
            result: .unavailable,
            attemptNumber: 0,
            clickAttempted: true,
            target: coordTarget
        ))
    }

    @Test func captureEventCoordinatesPreferEventLocationAndResetOnWindowSwitch() {
        let exactEventPoint = CGPoint(x: 412, y: 730)
        let fallbackAppKitPoint = CGPoint(x: 900, y: 100)
        #expect(CustomIntegrationCaptureCoordinator.resolvedEventQuartzPoint(
            eventQuartzPoint: exactEventPoint,
            appKitPoint: fallbackAppKitPoint,
            primaryScreenHeight: 1080
        ) == exactEventPoint)
        #expect(CustomIntegrationCaptureCoordinator.resolvedEventQuartzPoint(
            eventQuartzPoint: nil,
            appKitPoint: CGPoint(x: 300, y: 200),
            primaryScreenHeight: 1080
        ) == CGPoint(x: 300, y: 880))

        let windowA = CustomCaptureWindowSignature(
            pid: 100,
            frame: CGRect(x: 0, y: 0, width: 800, height: 600),
            title: "Main"
        )
        let windowB = CustomCaptureWindowSignature(
            pid: 100,
            frame: CGRect(x: 100, y: 100, width: 640, height: 480),
            title: "Settings"
        )
        #expect(!CustomIntegrationCaptureCoordinator.shouldResetRecordedClick(
            previousWindowSignature: nil,
            nextWindowSignature: windowA
        ))
        #expect(!CustomIntegrationCaptureCoordinator.shouldResetRecordedClick(
            previousWindowSignature: windowA,
            nextWindowSignature: windowA
        ))
        #expect(CustomIntegrationCaptureCoordinator.shouldResetRecordedClick(
            previousWindowSignature: windowA,
            nextWindowSignature: windowB
        ))
        #expect(CustomIntegrationCaptureCoordinator.shouldResetRecordedClick(
            previousWindowSignature: windowA,
            nextWindowSignature: nil
        ))
    }

    @Test func coordinatePostClickVerificationPollsAndEnforcesInputSafety() {
        // 1. Async focus settles on the third poll to an editable composer input.
        var asyncPolls = 0
        var caretMoved = 0
        var hitTests = 0
        let settledSnapshots: [KeyboardInjector.CoordinatePostClickFocusedSnapshot?] = [
            nil,
            KeyboardInjector.CoordinatePostClickFocusedSnapshot(
                role: "AXGroup", subrole: "", enabled: true, editable: false, isSensitive: false
            ),
            KeyboardInjector.CoordinatePostClickFocusedSnapshot(
                role: "AXTextArea", subrole: "", enabled: true, editable: true, isSensitive: false
            ),
        ]
        let asyncResult = KeyboardInjector.verifyCoordinatePostClickFocus(
            canContinue: { true },
            sampleFocusedElement: {
                let idx = min(asyncPolls, settledSnapshots.count - 1)
                asyncPolls += 1
                return settledSnapshots[idx]
            },
            hitTestStillPermitsClick: {
                hitTests += 1
                return true
            },
            moveCaretToEnd: { caretMoved += 1 },
            pause: {}
        )
        #expect(asyncResult == .focused)
        #expect(asyncPolls == 3)
        #expect(caretMoved == 1)
        #expect(hitTests == 0)

        // 2. Search fields, sensitive elements, non-input controls, and read-only fields must fail.
        let blockedSnapshots: [KeyboardInjector.CoordinatePostClickFocusedSnapshot] = [
            .init(role: "AXTextField", subrole: "AXSearchField", enabled: true, editable: true, isSensitive: false),
            .init(role: "AXTextField", subrole: kAXSecureTextFieldSubrole, enabled: true, editable: true, isSensitive: false),
            .init(role: "AXTextArea", subrole: "", enabled: true, editable: true, isSensitive: true),
            .init(role: "AXButton", subrole: "", enabled: true, editable: false, isSensitive: false),
            .init(role: "AXTextField", subrole: "", enabled: true, editable: false, isSensitive: false),
            .init(role: "AXTextField", subrole: "", enabled: false, editable: true, isSensitive: false),
        ]
        for snapshot in blockedSnapshots {
            var blockedCaretMoves = 0
            let result = KeyboardInjector.verifyCoordinatePostClickFocus(
                canContinue: { true },
                sampleFocusedElement: { snapshot },
                hitTestStillPermitsClick: { true },
                moveCaretToEnd: { blockedCaretMoves += 1 },
                pause: {}
            )
            #expect(result == .unavailable)
            #expect(blockedCaretMoves == 0)
        }

        // 3. Unreadable container or nil focus requires hit-test re-verification after polling.
        for nonAccessibleSnapshot in [
            nil,
            KeyboardInjector.CoordinatePostClickFocusedSnapshot(
                role: "AXWebArea", subrole: "", enabled: true, editable: false, isSensitive: false
            ),
        ] {
            var pollsWhenPermitted = 0
            let permitted = KeyboardInjector.verifyCoordinatePostClickFocus(
                canContinue: { true },
                sampleFocusedElement: {
                    pollsWhenPermitted += 1
                    return nonAccessibleSnapshot
                },
                hitTestStillPermitsClick: { true },
                moveCaretToEnd: {},
                pause: {}
            )
            #expect(permitted == .focused)
            #expect(pollsWhenPermitted == 5)

            let denied = KeyboardInjector.verifyCoordinatePostClickFocus(
                canContinue: { true },
                sampleFocusedElement: { nonAccessibleSnapshot },
                hitTestStillPermitsClick: { false },
                moveCaretToEnd: {},
                pause: {}
            )
            #expect(denied == .unavailable)
        }

        // 4. Mid-poll cancellation aborts immediately.
        var abortPolls = 0
        let aborted = KeyboardInjector.verifyCoordinatePostClickFocus(
            canContinue: { abortPolls < 1 },
            sampleFocusedElement: {
                abortPolls += 1
                return nil
            },
            hitTestStillPermitsClick: { true },
            moveCaretToEnd: {},
            pause: {}
        )
        #expect(aborted == .unavailable)
        #expect(abortPolls == 1)
    }

    @Test func escapeEventTapConsumesOnlyEscapeKey() {
        #expect(CustomCaptureEscapeEventTap.shouldConsumeKeyDown(keyCode: 53))
        #expect(!CustomCaptureEscapeEventTap.shouldConsumeKeyDown(keyCode: 36))
        #expect(!CustomCaptureEscapeEventTap.shouldConsumeKeyDown(keyCode: 0))
        #expect(!CustomCaptureEscapeEventTap.shouldConsumeKeyDown(keyCode: 49))

        let targetBundle = "com.example.target"
        let ownBundle = "com.example.remotebuddy"
        #expect(CustomCaptureEscapeEventTap.shouldConsumeKeyDown(
            keyCode: 53,
            frontmostBundleIdentifier: targetBundle,
            targetBundleIdentifier: targetBundle,
            ownBundleIdentifier: ownBundle
        ))
        #expect(CustomCaptureEscapeEventTap.shouldConsumeKeyDown(
            keyCode: 53,
            frontmostBundleIdentifier: ownBundle,
            targetBundleIdentifier: targetBundle,
            ownBundleIdentifier: ownBundle
        ))
        #expect(!CustomCaptureEscapeEventTap.shouldConsumeKeyDown(
            keyCode: 53,
            frontmostBundleIdentifier: "com.apple.Safari",
            targetBundleIdentifier: targetBundle,
            ownBundleIdentifier: ownBundle
        ))
        #expect(!CustomCaptureEscapeEventTap.shouldConsumeKeyDown(
            keyCode: 53,
            frontmostBundleIdentifier: nil,
            targetBundleIdentifier: targetBundle,
            ownBundleIdentifier: ownBundle
        ))
    }

    @Test func semanticCandidateScoringRequiresClearMargin() {
        let windowFrame = CGRect(x: 0, y: 0, width: 1000, height: 1000)
        let target = CustomIntegrationAccessibilityTarget(
            role: "AXTextArea",
            subrole: "",
            roleDescription: "text entry area",
            identifier: "",
            title: "",
            description: "",
            help: "",
            placeholder: "Message",
            context: "Workspace Chat",
            ancestorRoles: ["AXGroup", "AXWindow"],
            normalizedFrame: NormalizedAccessibilityFrame(x: 0.2, y: 0.8, width: 0.6, height: 0.1)
        )
        let exact = candidate(
            placeholder: "Message",
            context: "Workspace Chat",
            ancestorRoles: ["AXGroup", "AXWindow"],
            frame: CGRect(x: 200, y: 800, width: 600, height: 100)
        )
        // Only 7 points lower due to slight geometry offset (< 15 minimum margin): rejected as ambiguous.
        let nearTie = candidate(
            placeholder: "Message",
            context: "Workspace Chat",
            ancestorRoles: ["AXGroup", "AXWindow"],
            frame: CGRect(x: 220, y: 780, width: 580, height: 100)
        )
        #expect(KeyboardInjector.bestCustomRecordedCandidateIndex(
            [exact, nearTie],
            target: target,
            windowFrame: windowFrame
        ) == nil)

        // With >= 15 points lead, the better match wins deterministically.
        let weaker = candidate(
            placeholder: "Message",
            context: "Workspace Chat",
            ancestorRoles: ["AXGroup", "AXWindow"],
            frame: CGRect(x: 250, y: 700, width: 500, height: 100)
        )
        #expect(KeyboardInjector.bestCustomRecordedCandidateIndex(
            [weaker, exact],
            target: target,
            windowFrame: windowFrame
        ) == 1)
    }

    @Test func captureCoordinatorStateMachineHandlesConfirmCancelOpenFailureAndTimeoutGenerationGuard() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let appUUID = try #require(
            settings.addCustomApplicationIntegration(
                CustomApplicationIntegration(
                    displayName: "Demo App",
                    bundleIdentifier: "com.example.demo",
                    applicationPath: "/Applications/Demo.app",
                    focusMode: .off
                )
            )
        )
        let appID = AppIntegrationEntry.userID(for: appUUID)
        let secondAppUUID = try #require(
            settings.addCustomApplicationIntegration(
                CustomApplicationIntegration(
                    displayName: "Second App",
                    bundleIdentifier: "com.example.second",
                    applicationPath: "/Applications/Second.app",
                    focusMode: .off
                )
            )
        )
        let secondAppID = AppIntegrationEntry.userID(for: secondAppUUID)

        final class FakeCaptureBox: @unchecked Sendable {
            var snapshot = CustomIntegrationCaptureSnapshot(
                inspection: .waitingForTargetApp,
                windowSignature: nil
            )
        }
        var openSucceeded = true
        let captureBox = FakeCaptureBox()
        var afterTimers: [(delay: TimeInterval, work: @MainActor () -> Void)] = []
        let env = CustomIntegrationCaptureCoordinator.Environment(
            isAccessibilityTrusted: { true },
            resolveApplicationURL: { URL(fileURLWithPath: $0.applicationPath ?? "/Applications/App.app") },
            openApplication: { _, done in done(openSucceeded) },
            frontmostApplication: { ("com.example.demo", 321) },
            inspectCapture: { _, _, _, _ in captureBox.snapshot },
            dispatchInspection: { $0() },
            deliverMain: { work in MainActor.assumeIsolated { work() } },
            schedulePoll: { _, _ in ScheduledOperation {} },
            scheduleAfter: { delay, work in
                afterTimers.append((delay, work))
                return ScheduledOperation {}
            },
            enablesUIAndSystemMonitors: false
        )
        let coordinator = CustomIntegrationCaptureCoordinator(
            settings: settings,
            environment: env
        )

        // Confirm on waiting/sensitive states must remain a no-op.
        coordinator.startCapture(for: appID)
        #expect(coordinator.isCapturing)
        #expect(coordinator.inspection == .waitingForTargetApp)
        coordinator.confirmCapture()
        #expect(coordinator.isCapturing)
        #expect(coordinator.lastOutcome == nil)

        captureBox.snapshot = CustomIntegrationCaptureSnapshot(
            inspection: .sensitiveFieldBlocked,
            windowSignature: nil
        )
        coordinator.refreshInspection()
        #expect(coordinator.inspection == .sensitiveFieldBlocked)
        coordinator.confirmCapture()
        #expect(coordinator.isCapturing)

        // Confirm accessibility target saves, enables custom focus, and clears active capture.
        let axTarget = CustomIntegrationAccessibilityTarget(
            role: "AXTextArea",
            subrole: "",
            roleDescription: "text entry area",
            identifier: "composer",
            title: "",
            description: "Message",
            help: "",
            placeholder: "Message",
            context: "",
            ancestorRoles: ["AXWindow"],
            normalizedFrame: nil
        )
        captureBox.snapshot = CustomIntegrationCaptureSnapshot(
            inspection: .accessibilityTarget(axTarget),
            windowSignature: nil
        )
        coordinator.refreshInspection()
        coordinator.confirmCapture()
        #expect(!coordinator.isCapturing)
        #expect(coordinator.lastOutcome == .saved(
            entryID: appID,
            bundleIdentifier: "com.example.demo",
            kind: .accessibility
        ))
        #expect(settings.customApplicationIntegration(id: appUUID)?.target == .accessibility(axTarget))
        #expect(settings.customApplicationIntegration(id: appUUID)?.focusMode == .custom)

        // Confirm window coordinate target saves coordinate kind.
        let coordTarget = CustomIntegrationCoordinateTarget(
            horizontalRatio: 0.5,
            verticalRatio: 0.9,
            bottomInset: 48,
            minimumWindowWidth: 200,
            minimumWindowHeight: 160
        )
        captureBox.snapshot = CustomIntegrationCaptureSnapshot(
            inspection: .nonAccessibleClickReady(coordTarget),
            windowSignature: nil
        )
        coordinator.startCapture(for: appID)
        coordinator.confirmCapture()
        #expect(coordinator.lastOutcome == .saved(
            entryID: appID,
            bundleIdentifier: "com.example.demo",
            kind: .windowCoordinate
        ))

        // Cancel clears capture and records cancelled outcome.
        coordinator.startCapture(for: appID)
        coordinator.cancelCapture()
        #expect(!coordinator.isCapturing)
        #expect(coordinator.lastOutcome == .cancelled(entryID: appID))

        // Open failure sets openFailed and stops capture.
        openSucceeded = false
        coordinator.startCapture(for: appID)
        #expect(!coordinator.isCapturing)
        #expect(coordinator.lastOutcome == .openFailed(entryID: appID))

        // Stale timeout from an older session generation must not stop a newer session.
        openSucceeded = true
        afterTimers.removeAll()
        coordinator.startCapture(for: appID)
        let firstSessionTimeout = try #require(afterTimers.last(where: { $0.delay == 60 })?.work)
        coordinator.startCapture(for: secondAppID)
        let secondSessionTimeout = try #require(afterTimers.last(where: { $0.delay == 60 })?.work)

        firstSessionTimeout()
        #expect(coordinator.activeEntryID == secondAppID)
        #expect(coordinator.lastOutcome == nil)

        secondSessionTimeout()
        #expect(!coordinator.isCapturing)
        #expect(coordinator.lastOutcome == .timedOut(entryID: secondAppID))
    }

    @Test @MainActor func captureCoordinatorRecordsCustomFocusDirectlyOnCatalogApp() throws {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let weChatEntryID = AppIntegrationEntry.catalogID(for: .weChat)
        let weChatBundle = ApplicationIntegration.weChat.bundleIdentifier

        final class FakeCaptureBox {
            var snapshot = CustomIntegrationCaptureSnapshot(
                inspection: .waitingForTargetApp,
                windowSignature: nil
            )
        }
        let captureBox = FakeCaptureBox()
        let env = CustomIntegrationCaptureCoordinator.Environment(
            isAccessibilityTrusted: { true },
            resolveApplicationURL: { _ in URL(fileURLWithPath: "/Applications/WeChat.app") },
            openApplication: { _, done in done(true) },
            frontmostApplication: { (weChatBundle, 432) },
            inspectCapture: { _, _, _, _ in captureBox.snapshot },
            dispatchInspection: { $0() },
            deliverMain: { work in MainActor.assumeIsolated { work() } },
            schedulePoll: { _, _ in ScheduledOperation {} },
            scheduleAfter: { _, _ in ScheduledOperation {} },
            enablesUIAndSystemMonitors: false
        )
        let coordinator = CustomIntegrationCaptureCoordinator(
            settings: settings,
            environment: env
        )

        let axTarget = CustomIntegrationAccessibilityTarget(
            role: "AXTextArea",
            subrole: "",
            roleDescription: "text entry area",
            identifier: "chat-composer",
            title: "",
            description: "Message",
            help: "",
            placeholder: "Message",
            context: "",
            ancestorRoles: ["AXWindow"],
            normalizedFrame: nil
        )
        captureBox.snapshot = CustomIntegrationCaptureSnapshot(
            inspection: .accessibilityTarget(axTarget),
            windowSignature: nil
        )

        coordinator.startCapture(for: weChatEntryID)
        #expect(coordinator.isCapturing)
        #expect(coordinator.inspection == .accessibilityTarget(axTarget))

        coordinator.confirmCapture()
        #expect(!coordinator.isCapturing)
        #expect(coordinator.lastOutcome == .saved(
            entryID: weChatEntryID,
            bundleIdentifier: weChatBundle,
            kind: .accessibility
        ))
        let entry = try #require(settings.applicationIntegrationEntry(id: weChatEntryID))
        #expect(entry.focusMode == .custom)
        #expect(entry.customFocusTarget == .accessibility(axTarget))
        #expect(settings.activeApplicationIntegrationTarget(for: weChatBundle)
            == .custom(bundleIdentifier: weChatBundle, displayName: "WeChat", target: .accessibility(axTarget)))
    }

    @Test func captureClickWindowTrackingPreservesNewClickAcrossStalePollAndWindowSwitch() {
        let windowA = CustomCaptureWindowSignature(
            pid: 100,
            frame: CGRect(x: 0, y: 0, width: 800, height: 600),
            title: "Main"
        )
        let windowB = CustomCaptureWindowSignature(
            pid: 100,
            frame: CGRect(x: 100, y: 100, width: 700, height: 500),
            title: "Compose"
        )
        let windowBTitleUpdated = CustomCaptureWindowSignature(
            pid: 100,
            frame: CGRect(x: 100, y: 100, width: 700, height: 500),
            title: "Compose (2)"
        )
        let windowC = CustomCaptureWindowSignature(
            pid: 100,
            frame: CGRect(x: 140, y: 120, width: 640, height: 480),
            title: "Settings"
        )

        // Stale background poll from an earlier click generation must not clear a newly recorded click.
        let stalePoll = CustomIntegrationCaptureCoordinator.resolveClickWindowTracking(
            inspectionClickGeneration: 1,
            currentClickGeneration: 2,
            hasRecordedClick: true,
            recordedClickWindowSignature: windowA,
            nextWindowSignature: windowB
        )
        #expect(!stalePoll.shouldClearClick)
        #expect(stalePoll.nextRecordedClickWindowSignature == windowA)

        // First inspection for a new click binds it to the window it actually landed in without clearing.
        let initialBind = CustomIntegrationCaptureCoordinator.resolveClickWindowTracking(
            inspectionClickGeneration: 2,
            currentClickGeneration: 2,
            hasRecordedClick: true,
            recordedClickWindowSignature: nil,
            nextWindowSignature: windowB
        )
        #expect(!initialBind.shouldClearClick)
        #expect(initialBind.nextRecordedClickWindowSignature == windowB)

        // Title-only changes on the same window (e.g. unread badge count) must preserve the click.
        let titleJitter = CustomIntegrationCaptureCoordinator.resolveClickWindowTracking(
            inspectionClickGeneration: 2,
            currentClickGeneration: 2,
            hasRecordedClick: true,
            recordedClickWindowSignature: windowB,
            nextWindowSignature: windowBTitleUpdated
        )
        #expect(!titleJitter.shouldClearClick)
        #expect(titleJitter.nextRecordedClickWindowSignature == windowB)

        // Later window frame/PID switch invalidates the previously bound click.
        let switched = CustomIntegrationCaptureCoordinator.resolveClickWindowTracking(
            inspectionClickGeneration: 2,
            currentClickGeneration: 2,
            hasRecordedClick: true,
            recordedClickWindowSignature: windowB,
            nextWindowSignature: windowC
        )
        #expect(switched.shouldClearClick)
        #expect(switched.nextRecordedClickWindowSignature == nil)
    }

    @Test func corruptedJSONRecoveryAndSanitizeEdgeCases() {
        let defaults = EphemeralUserDefaults()
        defaults.set(
            Data("corrupted-json".utf8),
            forKey: AppSettings.Keys.customApplicationIntegrations
        )
        let recovered = AppSettings(defaults: defaults)
        #expect(recovered.customApplicationIntegrations.isEmpty)
        #expect(recovered.corruptedSettingKeys.contains(AppSettings.Keys.customApplicationIntegrations))

        let ownBundle = "com.example.remotebuddy"
        let sanitized = AppSettings.sanitizeCustomApplicationIntegrations(
            [
                CustomApplicationIntegration(
                    displayName: "Empty",
                    bundleIdentifier: "   \n  ",
                    applicationPath: "/Applications/Empty.app"
                ),
                CustomApplicationIntegration(
                    displayName: "Self",
                    bundleIdentifier: ownBundle,
                    applicationPath: "/Applications/Self.app"
                ),
                CustomApplicationIntegration(
                    displayName: "Trimmed First",
                    bundleIdentifier: "  com.example.alpha \n",
                    applicationPath: "/Applications/Alpha.app"
                ),
                CustomApplicationIntegration(
                    displayName: "Duplicate Alpha",
                    bundleIdentifier: "com.example.alpha",
                    applicationPath: "/Applications/Alpha2.app"
                ),
                CustomApplicationIntegration(
                    displayName: "BuiltIn Override",
                    bundleIdentifier: ApplicationIntegration.chatGPT.bundleIdentifier,
                    applicationPath: "/Applications/ChatGPT.app"
                ),
            ],
            ownBundleIdentifier: ownBundle
        )
        #expect(sanitized.map(\.bundleIdentifier) == [
            "com.example.alpha",
        ])
        #expect(sanitized.first?.displayName == "Trimmed First")
    }

    @Test func applicationIntegrationSettingsSubscriptionsDeduplicateAndBatchEnableAll() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let target = CustomIntegrationInputTarget.windowCoordinate(
            CustomIntegrationCoordinateTarget(
                horizontalRatio: 0.5,
                verticalRatio: 0.9,
                bottomInset: 48,
                minimumWindowWidth: 200,
                minimumWindowHeight: 160
            )
        )
        for index in 1...3 {
            _ = try #require(
                settings.addCustomApplicationIntegration(
                    CustomApplicationIntegration(
                        displayName: "Custom \(index)",
                        bundleIdentifier: "com.example.app\(index)",
                        applicationPath: "/Applications/App\(index).app",
                        focusMode: .custom,
                        target: target
                    )
                )
            )
        }

        var combinedEmissions = 0
        let combinedSub = Publishers.CombineLatest(
            settings.$catalogApplicationIntegrations.removeDuplicates(),
            settings.$customApplicationIntegrations.removeDuplicates()
        )
        .dropFirst()
        .sink { _ in
            combinedEmissions += 1
        }
        defer { combinedSub.cancel() }

        // Identical re-assignments must not trigger Combined emissions.
        settings.catalogApplicationIntegrations = settings.catalogApplicationIntegrations
        settings.customApplicationIntegrations = settings.customApplicationIntegrations
        #expect(combinedEmissions == 0)

        var customBatchEmissions = 0
        let customSub = settings.$customApplicationIntegrations
            .dropFirst()
            .sink { _ in
                customBatchEmissions += 1
            }
        defer { customSub.cancel() }

        settings.setAllApplicationIntegrations(enabled: false)
        #expect(customBatchEmissions == 1)
        #expect(settings.customApplicationIntegrations.allSatisfy { $0.focusMode == .off })

        // Repeated call with no change must not emit again.
        settings.setAllApplicationIntegrations(enabled: false)
        #expect(customBatchEmissions == 1)

        settings.setAllApplicationIntegrations(enabled: true)
        #expect(customBatchEmissions == 2)
        let allEnabled = settings.customApplicationIntegrations.allSatisfy { $0.focusMode == .custom }
        #expect(allEnabled)
    }
}
