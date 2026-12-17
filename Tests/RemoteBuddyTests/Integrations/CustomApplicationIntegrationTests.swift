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

        reloadedWithOverride.setAllApplicationIntegrations(enabled: false)
        reloadedWithOverride.setAllApplicationIntegrations(enabled: true)
        #expect(!reloadedWithOverride.isApplicationIntegrationEnabled(.weChat))
        #expect(reloadedWithOverride.isApplicationIntegrationEnabled(.claude))
        #expect(reloadedWithOverride.updateCustomApplicationIntegration(loadedWeChatOverride))
        #expect(!AppSettings(defaults: defaults).isApplicationIntegrationEnabled(.weChat))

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
        let appID = try #require(
            settings.addCustomApplicationIntegration(
                CustomApplicationIntegration(
                    displayName: "Demo App",
                    bundleIdentifier: "com.example.demo",
                    applicationPath: "/Applications/Demo.app",
                    isEnabled: false
                )
            )
        )
        let secondAppID = try #require(
            settings.addCustomApplicationIntegration(
                CustomApplicationIntegration(
                    displayName: "Second App",
                    bundleIdentifier: "com.example.second",
                    applicationPath: "/Applications/Second.app",
                    isEnabled: false
                )
            )
        )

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
            resolveApplicationURL: { URL(fileURLWithPath: $0.applicationPath) },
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

        // Confirm accessibility target saves, enables integration, and clears active capture.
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
            integrationID: appID,
            bundleIdentifier: "com.example.demo",
            kind: .accessibility
        ))
        #expect(settings.customApplicationIntegration(id: appID)?.target == .accessibility(axTarget))
        #expect(settings.customApplicationIntegration(id: appID)?.isEnabled == true)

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
            integrationID: appID,
            bundleIdentifier: "com.example.demo",
            kind: .windowCoordinate
        ))

        // Cancel clears capture and records cancelled outcome.
        coordinator.startCapture(for: appID)
        coordinator.cancelCapture()
        #expect(!coordinator.isCapturing)
        #expect(coordinator.lastOutcome == .cancelled(integrationID: appID))

        // Open failure sets openFailed and stops capture.
        openSucceeded = false
        coordinator.startCapture(for: appID)
        #expect(!coordinator.isCapturing)
        #expect(coordinator.lastOutcome == .openFailed(integrationID: appID))

        // Stale timeout from an older session generation must not stop a newer session.
        openSucceeded = true
        afterTimers.removeAll()
        coordinator.startCapture(for: appID)
        let firstSessionTimeout = try #require(afterTimers.last(where: { $0.delay == 60 })?.work)
        coordinator.startCapture(for: secondAppID)
        let secondSessionTimeout = try #require(afterTimers.last(where: { $0.delay == 60 })?.work)

        firstSessionTimeout()
        #expect(coordinator.activeIntegrationID == secondAppID)
        #expect(coordinator.lastOutcome == nil)

        secondSessionTimeout()
        #expect(!coordinator.isCapturing)
        #expect(coordinator.lastOutcome == .timedOut(integrationID: secondAppID))
    }

    @Test @MainActor func captureCoordinatorSurfacesSaveFailureAndKeepsCaptureOpenWhenUpdateIsRejected() throws {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        settings.setApplicationIntegration(.weChat, enabled: false)
        let wechatBundle = ApplicationIntegration.weChat.bundleIdentifier
        let customWeChat = CustomApplicationIntegration(
            displayName: "WeChat",
            bundleIdentifier: wechatBundle,
            applicationPath: "/Applications/WeChat.app",
            isEnabled: false
        )
        let customID = try #require(settings.addCustomApplicationIntegration(customWeChat))

        final class FakeCaptureBox {
            var snapshot = CustomIntegrationCaptureSnapshot(
                inspection: .waitingForTargetApp,
                windowSignature: nil
            )
        }
        let captureBox = FakeCaptureBox()
        let env = CustomIntegrationCaptureCoordinator.Environment(
            isAccessibilityTrusted: { true },
            resolveApplicationURL: { URL(fileURLWithPath: $0.applicationPath) },
            openApplication: { _, done in done(true) },
            frontmostApplication: { (wechatBundle, 432) },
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

        coordinator.startCapture(for: customID)
        #expect(coordinator.isCapturing)
        #expect(coordinator.inspection == .accessibilityTarget(axTarget))

        // Enabling the built-in integration before confirmCapture causes updateCustomApplicationIntegration to reject.
        settings.setApplicationIntegration(.weChat, enabled: true)
        coordinator.confirmCapture()

        #expect(coordinator.isCapturing)
        #expect(coordinator.lastOutcome == .saveFailed(integrationID: customID))
        #expect(settings.customApplicationIntegration(id: customID)?.target == nil)
        #expect(settings.customApplicationIntegration(id: customID)?.isEnabled == false)
        #expect(CustomIntegrationNotice.saveFailed("WeChat").isWarning == true)

        // Turning off the conflicting built-in integration allows confirming again cleanly.
        settings.setApplicationIntegration(.weChat, enabled: false)
        coordinator.confirmCapture()

        #expect(!coordinator.isCapturing)
        #expect(coordinator.lastOutcome == .saved(
            integrationID: customID,
            bundleIdentifier: wechatBundle,
            kind: .accessibility
        ))
        #expect(settings.customApplicationIntegration(id: customID)?.target == .accessibility(axTarget))
        #expect(settings.customApplicationIntegration(id: customID)?.isEnabled == true)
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
            ApplicationIntegration.chatGPT.bundleIdentifier,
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
                        isEnabled: true,
                        target: target
                    )
                )
            )
        }

        var combinedEmissions = 0
        let combinedSub = Publishers.CombineLatest(
            settings.$enabledApplicationIntegrations.removeDuplicates(),
            settings.$customApplicationIntegrations.removeDuplicates()
        )
        .dropFirst()
        .sink { _ in
            combinedEmissions += 1
        }
        defer { combinedSub.cancel() }

        // Identical re-assignments must not trigger Combined emissions.
        settings.enabledApplicationIntegrations = settings.enabledApplicationIntegrations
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
        #expect(settings.customApplicationIntegrations.allSatisfy { !$0.isEnabled })

        // Repeated call with no change must not emit again.
        settings.setAllApplicationIntegrations(enabled: false)
        #expect(customBatchEmissions == 1)

        settings.setAllApplicationIntegrations(enabled: true)
        #expect(customBatchEmissions == 2)
        let allEnabled = settings.customApplicationIntegrations.allSatisfy { $0.isEnabled }
        #expect(allEnabled)
    }
}
