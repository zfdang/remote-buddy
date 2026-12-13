import AppKit
import ApplicationServices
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
            enabled: enabled
        )
    }

    @Test func persistenceRoundTripSanitizesBuiltInsSelfAndDuplicates() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)

        // Built-in apps are rejected while their built-in toggle is enabled, and Remote Buddy itself is rejected.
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

        // Turning off a built-in toggle allows adding that app as a custom override.
        let weChatTarget = CustomIntegrationInputTarget.windowCoordinate(
            CustomIntegrationCoordinateTarget(
                horizontalRatio: 0.5,
                verticalRatio: 0.9,
                bottomInset: 48,
                minimumWindowWidth: 300,
                minimumWindowHeight: 200
            )
        )
        settings.setApplicationIntegration(.weChat, enabled: false)
        let weChatCustomID = try #require(
            settings.addCustomApplicationIntegration(
                CustomApplicationIntegration(
                    displayName: "WeChat",
                    bundleIdentifier: ApplicationIntegration.weChat.bundleIdentifier,
                    applicationPath: "/Applications/WeChat.app",
                    isEnabled: true,
                    target: weChatTarget
                )
            )
        )
        let reloadedWithOverride = AppSettings(defaults: defaults)
        let loadedWeChatOverride = try #require(reloadedWithOverride.customApplicationIntegration(id: weChatCustomID))
        #expect(reloadedWithOverride.activeApplicationIntegrationTarget(for: ApplicationIntegration.weChat.bundleIdentifier)
            == .custom(loadedWeChatOverride))

        // Even if the built-in toggle is turned back on later, active custom integration takes precedence.
        reloadedWithOverride.setApplicationIntegration(.weChat, enabled: true)
        #expect(reloadedWithOverride.activeApplicationIntegrationTarget(for: ApplicationIntegration.weChat.bundleIdentifier)
            == .custom(loadedWeChatOverride))
        reloadedWithOverride.setCustomApplicationIntegration(id: weChatCustomID, enabled: false)
        #expect(reloadedWithOverride.activeApplicationIntegrationTarget(for: ApplicationIntegration.weChat.bundleIdentifier)
            == .builtIn(.weChat))
        reloadedWithOverride.removeCustomApplicationIntegration(id: weChatCustomID)
        settings.removeCustomApplicationIntegration(id: weChatCustomID)
        settings.setApplicationIntegration(.weChat, enabled: true)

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
                    isEnabled: true,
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
        #expect(reloaded.activeApplicationIntegrationTarget(for: "com.tinyspeck.slackmacgap") == .custom(loadedItem))

        reloaded.setCustomApplicationIntegration(id: firstID, enabled: false)
        #expect(reloaded.activeApplicationIntegrationTarget(for: "com.tinyspeck.slackmacgap") == nil)

        reloaded.setAllApplicationIntegrations(enabled: true)
        #expect(reloaded.customApplicationIntegration(id: firstID)?.isEnabled == true)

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
                    isEnabled: true,
                    target: customTarget
                )
            )
        )
        let customItem = try #require(settings.customApplicationIntegration(id: customID))

        settings.setApplicationIntegration(.claude, enabled: false)
        let claudeCustomID = try #require(
            settings.addCustomApplicationIntegration(
                CustomApplicationIntegration(
                    displayName: "Claude Custom",
                    bundleIdentifier: ApplicationIntegration.claude.bundleIdentifier,
                    applicationPath: "/Applications/Claude.app",
                    isEnabled: true,
                    target: customTarget
                )
            )
        )
        let claudeCustom = try #require(settings.customApplicationIntegration(id: claudeCustomID))
        // Re-enable built-in Claude too; custom override must win whenever active.
        settings.setApplicationIntegration(.claude, enabled: true)

        var current: (bundleIdentifier: String?, pid: pid_t)? = ("com.example.customchat", 888)
        var builtInCalls: [ApplicationIntegration] = []
        var customCalls: [CustomApplicationIntegration] = []
        let controller = ApplicationIntegrationController(
            settings: settings,
            notifications: notifications,
            frontmost: { current },
            focus: { integration, _, done in
                builtInCalls.append(integration)
                done(.focused)
                return ScheduledOperation {}
            },
            focusCustom: { integration, _, done in
                customCalls.append(integration)
                done(.focused)
                return ScheduledOperation {}
            }
        )
        controller.start()

        var waitOutcome: VoiceInputDestinationWaitResult?
        _ = controller.prepareForVoiceInput { waitOutcome = $0 }
        #expect(builtInCalls.isEmpty)
        #expect(customCalls == [customItem])
        #expect(waitOutcome == .ready)

        // Active custom integration overrides enabled built-in integration for the same bundle ID.
        current = (ApplicationIntegration.claude.bundleIdentifier, 999)
        _ = controller.prepareForVoiceInput { _ in }
        #expect(builtInCalls.isEmpty)
        #expect(customCalls == [customItem, claudeCustom])

        // Disabling the custom integration falls back cleanly to the built-in integration.
        settings.setCustomApplicationIntegration(id: claudeCustomID, enabled: false)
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
        #expect(model.nextHIDPermissionRequest(
            permissionSnapshot: HIDPermissionSnapshot(inputMonitoringGranted: true, accessibilityGranted: false)
        ) == .none)

        let id = try #require(
            settings.addCustomApplicationIntegration(
                CustomApplicationIntegration(
                    displayName: "Custom Notes",
                    bundleIdentifier: "com.example.notes",
                    applicationPath: "/Applications/Notes.app",
                    isEnabled: true,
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
        #expect(model.nextHIDPermissionRequest(
            permissionSnapshot: HIDPermissionSnapshot(inputMonitoringGranted: true, accessibilityGranted: false)
        ) == .accessibility)

        settings.setCustomApplicationIntegration(id: id, enabled: false)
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

    @Test func unifiedListSortsBuiltInAndCustomTogetherWithCustomFirstOnDuplicates() throws {
        let localize: (String) -> String = { key in
            switch key {
            case "application.wechat": return "微信"
            default: return key
            }
        }
        let customFeishu = CustomApplicationIntegration(
            displayName: "飞书",
            bundleIdentifier: "com.electron.lark",
            applicationPath: "/Applications/Feishu.app"
        )
        let customSlack = CustomApplicationIntegration(
            displayName: "Slack",
            bundleIdentifier: "com.tinyspeck.slackmacgap",
            applicationPath: "/Applications/Slack.app"
        )
        let customChatGPT = CustomApplicationIntegration(
            displayName: "ChatGPT",
            bundleIdentifier: ApplicationIntegration.chatGPT.bundleIdentifier,
            applicationPath: "/Applications/ChatGPT.app"
        )
        let customWeChat = CustomApplicationIntegration(
            displayName: "WeChat",
            bundleIdentifier: ApplicationIntegration.weChat.bundleIdentifier,
            applicationPath: "/Applications/WeChat.app"
        )

        let entries = ApplicationIntegrationListEntry.sorted(
            builtIn: AppIntegrationCatalog.all,
            custom: [customSlack, customChatGPT, customFeishu, customWeChat],
            using: localize
        )
        let labels = entries.map { entry -> String in
            switch entry {
            case let .builtIn(def): return "builtin:\(def.displayName(using: localize))"
            case let .custom(item): return "custom:\(item.displayName)"
            }
        }
        let nonASCII = Array(labels.prefix(3))
        #expect(Set(nonASCII) == ["custom:飞书", "custom:WeChat", "builtin:微信"])
        let weChatCustomIndex = try #require(nonASCII.firstIndex(of: "custom:WeChat"))
        let weChatBuiltInIndex = try #require(nonASCII.firstIndex(of: "builtin:微信"))
        #expect(weChatCustomIndex + 1 == weChatBuiltInIndex)
        let feishuIndex = try #require(nonASCII.firstIndex(of: "custom:飞书"))
        if "微信".localizedCaseInsensitiveCompare("飞书") == .orderedAscending {
            #expect(weChatBuiltInIndex < feishuIndex)
        } else {
            #expect(feishuIndex < weChatCustomIndex)
        }

        #expect(Array(labels.dropFirst(3)) == [
            "builtin:Antigravity",
            "custom:ChatGPT",
            "builtin:ChatGPT",
            "builtin:Claude",
            "builtin:DeepSeek Harness",
            "builtin:Hermes",
            "custom:Slack",
            "builtin:WorkBuddy",
        ])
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
                    isEnabled: true,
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
            focusCustom: { _, _, done in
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
}
