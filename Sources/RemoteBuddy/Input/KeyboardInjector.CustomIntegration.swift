import AppKit
import ApplicationServices
import CoreGraphics
import Darwin
import Foundation

enum CustomIntegrationCaptureInspection: Equatable, Sendable {
    case waitingForTargetApp
    case waitingForInput
    case sensitiveFieldBlocked
    case accessibilityTarget(CustomIntegrationAccessibilityTarget)
    case nonAccessibleClickReady(CustomIntegrationCoordinateTarget)
}

struct CustomCaptureWindowSignature: Equatable, Sendable {
    let pid: pid_t
    let frame: CGRect?
    let title: String
}

struct CustomIntegrationCaptureSnapshot: Equatable, Sendable {
    let inspection: CustomIntegrationCaptureInspection
    let windowSignature: CustomCaptureWindowSignature?
}

extension KeyboardInjector {
    private static let customInputRoles: Set<String> = ["AXTextArea", "AXTextField", "AXComboBox"]
    private static let coordinateUnreadableFocusedRoles: Set<String> = [
        "", "AXWindow", "AXApplication", "AXGroup", "AXUnknown", "AXWebArea",
    ]
    private static let coordinateBlockedControlRoles: Set<String> = [
        "AXButton", "AXPopUpButton", "AXMenuButton", "AXMenuItem", "AXMenuBarItem", "AXMenu",
        "AXCheckBox", "AXRadioButton", "AXSlider", "AXDisclosureTriangle", "AXLink", "AXTab",
        "AXToolbar", "AXSegmentedControl", "AXIncrementor", "AXColorWell",
        "AXCloseButton", "AXMinimizeButton", "AXZoomButton", "AXFullScreenButton",
    ]

    static func quartzPoint(fromAppKitPoint point: CGPoint, primaryScreenHeight: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: primaryScreenHeight - point.y)
    }

    static func customSemanticValuesMatch(_ lhs: String, _ rhs: String) -> Bool {
        let lhs = lhs.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let rhs = rhs.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lhs.isEmpty, !rhs.isEmpty else { return false }
        if lhs == rhs { return true }
        return min(lhs.count, rhs.count) >= 4 && (lhs.contains(rhs) || rhs.contains(lhs))
    }

    private static func customAccessibilityTokens(_ value: String) -> Set<String> {
        Set(
            value.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { $0.count >= 2 }
        )
    }

    static func customAccessibilityContextSimilarity(_ lhs: String, _ rhs: String) -> Double {
        let left = customAccessibilityTokens(lhs)
        let right = customAccessibilityTokens(rhs)
        guard !left.isEmpty, !right.isEmpty else { return 0 }
        return Double(left.intersection(right).count) / Double(max(left.count, right.count))
    }

    static func customAncestorRoleScore(candidate: [String], target: [String]) -> Int {
        guard !candidate.isEmpty, !target.isEmpty else { return 0 }
        let pairCount = min(candidate.count, target.count)
        let exactMatches = (0..<pairCount).filter { candidate[$0] == target[$0] }.count
        return Int((Double(exactMatches) / Double(max(candidate.count, target.count))) * 80)
    }

    static func permitsCoordinateFallbackClick(
        hitRole: String?,
        hitSubrole: String?,
        hitSemanticText: String
    ) -> Bool {
        if hitSubrole == kAXSecureTextFieldSubrole || hitSubrole == "AXSearchField" {
            return false
        }
        if containsSensitiveAccessibilityTerms(hitSemanticText) {
            return false
        }
        if let role = hitRole?.trimmingCharacters(in: .whitespacesAndNewlines),
           !role.isEmpty,
           coordinateBlockedControlRoles.contains(role) {
            return false
        }
        return true
    }

    static func coordinateFallbackHitTestPermitsClick(
        processIdentifier: pid_t,
        point: CGPoint
    ) -> Bool {
        guard !AXSelfTargetPolicy.isOwnProcess(processIdentifier) else { return false }
        var hit: AXUIElement?
        let error = AXUIElementCopyElementAtPosition(
            AXUIElementCreateSystemWide(),
            Float(point.x),
            Float(point.y),
            &hit
        )
        if error == .success, let hit {
            var hitPID: pid_t = 0
            guard AXUIElementGetPid(hit, &hitPID) == .success, hitPID == processIdentifier else {
                return false
            }
            let role = axString(hit, attribute: kAXRoleAttribute)
            let subrole = axString(hit, attribute: kAXSubroleAttribute)
            let semantic = combinedCustomSemanticText(for: hit)
            return permitsCoordinateFallbackClick(
                hitRole: role,
                hitSubrole: subrole,
                hitSemanticText: semantic
            )
        }
        return topmostWindowMatchesProcess(
            onScreenWindowSummaries(),
            processIdentifier: processIdentifier,
            point: point
        )
    }

    private static let changedPromptScore = 160

    private static func matchesPromptFrame(
        _ recorded: NormalizedAccessibilityFrame, _ current: NormalizedAccessibilityFrame
    ) -> Bool {
        let horizontal = abs(recorded.x - current.x) + abs(recorded.width - current.width)
        let centerX = abs((recorded.x + recorded.width / 2) - (current.x + current.width / 2))
        guard centerX < min(recorded.width, current.width) / 2 else { return false }

        let smallHeight = min(recorded.height, current.height)
        let centerY = abs((recorded.y + recorded.height / 2) - (current.y + current.height / 2))
        if let distance = recorded.manhattanDistance(to: current), distance < 0.12, centerY < smallHeight / 2 {
            return true
        }
        // A bottom-anchored composer grows upwards. Bound both the size change
        // and the bottom drift so an adjacent field cannot qualify.
        let bottomDrift = abs((recorded.y + recorded.height) - (current.y + current.height))
        let heightWithinGrowthBounds = max(recorded.height, current.height) <= 4 * smallHeight
            && abs(recorded.height - current.height) <= 0.18
        if horizontal < 0.06, bottomDrift < min(0.015, smallHeight / 4), heightWithinGrowthBounds {
            return true
        }
        // Toggling a left/right sidebar shifts and resizes a bottom-anchored composer
        // horizontally while preserving its bottom edge and substantial horizontal overlap.
        let overlap = min(recorded.x + recorded.width, current.x + current.width) - max(recorded.x, current.x)
        return recorded.y + recorded.height >= 0.65
            && bottomDrift < min(0.02, smallHeight / 4)
            && heightWithinGrowthBounds
            && recorded.width >= 0.25 && current.width >= 0.25
            && abs(recorded.x - current.x) <= 0.28
            && abs(recorded.width - current.width) <= 0.28
            && overlap >= 0.5 * min(recorded.width, current.width)
    }

    static func customRecordedCandidateScore(
        _ candidate: AccessibilityTextCandidate,
        target: CustomIntegrationAccessibilityTarget,
        windowFrame: CGRect?
    ) -> Int? {
        guard passesComposerSafetyGate(
            candidate,
            allowedRoles: [target.role],
            allowsSearchField: target.subrole == "AXSearchField",
            windowFrame: windowFrame,
            requireWindowFrame: false,
            rejectExcludedOwnText: false,
            rejectEditorContext: false
        ) else { return nil }

        let ownText = [
            candidate.identifier,
            candidate.title,
            candidate.description,
            candidate.help,
            candidate.placeholder,
        ].joined(separator: " ")

        let targetIdentifier = target.identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidateIdentifier = candidate.identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        if !targetIdentifier.isEmpty, !candidateIdentifier.isEmpty,
           !customSemanticValuesMatch(candidateIdentifier, targetIdentifier) {
            return nil
        }

        if target.hasOwnSemanticFingerprint {
            var score = 0
            var ownStrongMatches = 0
            if customSemanticValuesMatch(candidate.identifier, target.identifier) {
                score += 500
                ownStrongMatches += 1
            }
            if customSemanticValuesMatch(candidate.placeholder, target.placeholder) {
                score += 220
                ownStrongMatches += 1
            }
            if customSemanticValuesMatch(candidate.title, target.title) {
                score += 140
                ownStrongMatches += 1
            }
            if customSemanticValuesMatch(candidate.description, target.description) {
                score += 140
                ownStrongMatches += 1
            }
            if customSemanticValuesMatch(candidate.help, target.help) {
                score += 100
                ownStrongMatches += 1
            }
            if ownStrongMatches == 0 {
                // Electron can expose a changing prompt as the title, description or placeholder.
                // Require the same hierarchy and substantial overlap even for adjacent small fields.
                guard targetIdentifier.isEmpty,
                      candidate.role == "AXTextArea" || candidate.role == "AXTextField",
                      candidate.subrole == target.subrole, candidate.subrole != "AXSearchField",
                      !AppIntegrationCatalog.isExcludedComposerText(ownText),
                      target.ancestorRoles.count >= 2,
                      customAncestorRoleScore(candidate: candidate.ancestorRoles, target: target.ancestorRoles) >= 60,
                      let recorded = target.normalizedFrame,
                      let current = NormalizedAccessibilityFrame.from(elementFrame: candidate.frame, windowFrame: windowFrame),
                      matchesPromptFrame(recorded, current)
                else { return nil }
                // Below every semantic match (180) by more than the ambiguity margin (15).
                // Multiple structural matches tie and are rejected.
                return changedPromptScore
            }

            if !candidate.subrole.isEmpty, candidate.subrole == target.subrole {
                score += 40
            }
            if customSemanticValuesMatch(candidate.roleDescription, target.roleDescription) {
                score += 40
            }

            let contextSimilarity = customAccessibilityContextSimilarity(candidate.context, target.context)
            score += Int(contextSimilarity * 180)
            score += customAncestorRoleScore(candidate: candidate.ancestorRoles, target: target.ancestorRoles)

            if let targetFrame = target.normalizedFrame,
               let candidateFrame = NormalizedAccessibilityFrame.from(
                   elementFrame: candidate.frame,
                   windowFrame: windowFrame
               ),
               let distance = targetFrame.manhattanDistance(to: candidateFrame),
               distance < 1 {
                score += 120 - Int(distance * 120)
            }

            return score >= 180 ? score : nil
        }

        guard !AppIntegrationCatalog.isExcludedComposerText(ownText),
              let targetFrame = target.normalizedFrame,
              let candidateFrame = NormalizedAccessibilityFrame.from(
                  elementFrame: candidate.frame,
                  windowFrame: windowFrame
              ),
              let distance = targetFrame.manhattanDistance(to: candidateFrame),
              distance < 0.30
        else { return nil }

        var score = Int((1 - distance) * 200)
        if !candidate.subrole.isEmpty, candidate.subrole == target.subrole {
            score += 40
        }
        if customSemanticValuesMatch(candidate.roleDescription, target.roleDescription) {
            score += 40
        }
        score += customAncestorRoleScore(candidate: candidate.ancestorRoles, target: target.ancestorRoles)
        score += Int(customAccessibilityContextSimilarity(candidate.context, target.context) * 60)
        return score >= 160 ? score : nil
    }

    // A new chat can move its entire editor after the first turn. Only use this
    // fallback when the recorded target has no ID and normal matching found nothing.
    static func relocatedComposerIndex(
        _ candidates: [AccessibilityTextCandidate], target: CustomIntegrationAccessibilityTarget,
        windowFrame: CGRect, controlsSurround: (Int) -> Bool
    ) -> Int? {
        let layout = ComposerLayoutPolicy.chatComposer
        guard target.role == "AXTextArea", target.identifier.isEmpty, target.subrole != "AXSearchField",
              !AppIntegrationCatalog.isExcludedComposerText(
                  [target.title, target.description, target.help, target.placeholder].joined(separator: " ")),
              target.ancestorRoles.count >= 2, let recorded = target.normalizedFrame,
              let previous = layout.placement(of: recorded) else { return nil }
        let possible = candidates.indices.filter { index in
            let candidate = candidates[index]
            guard candidate.subrole == target.subrole, candidate.identifier.isEmpty,
                  customAncestorRoleScore(candidate: candidate.ancestorRoles, target: target.ancestorRoles) >= 60,
                  passesComposerSafetyGate(candidate, allowedRoles: layout.requiredRoles,
                      windowFrame: windowFrame, requireWindowFrame: true,
                      rejectExcludedOwnText: true, rejectEditorContext: true),
                  let placement = layout.placement(candidate: candidate, windowFrame: windowFrame),
                  placement != previous,
                  let current = NormalizedAccessibilityFrame.from(elementFrame: candidate.frame, windowFrame: windowFrame)
            else { return false }
            let dx = abs((recorded.x + recorded.width / 2) - (current.x + current.width / 2))
            let dy = abs((recorded.y + recorded.height / 2) - (current.y + current.height / 2))
            return dx <= 0.15 && dy >= 0.20
        }
        guard possible.count == 1, let index = possible.first, controlsSurround(index) else { return nil }
        return index
    }

    static func bestCustomRecordedCandidateIndex(
        _ candidates: [AccessibilityTextCandidate],
        target: CustomIntegrationAccessibilityTarget,
        windowFrame: CGRect?,
        relocationFallback: () -> Int? = { nil },
        diagnose: (String) -> Void = { _ in }
    ) -> Int? {
        let ranked = candidates.indices.compactMap { index -> (index: Int, score: Int)? in
            customRecordedCandidateScore(candidates[index], target: target, windowFrame: windowFrame)
                .map { (index, $0) }
        }.sorted { $0.score > $1.score }
        guard let best = ranked.first else {
            let relocated = relocationFallback()
            diagnose(relocated == nil ? "unmatched" : "relocated")
            return relocated
        }
        if ranked.count > 1 && best.score < ranked[1].score + 15 {
            diagnose("ambiguous")
            return nil
        }
        if !target.hasOwnSemanticFingerprint {
            diagnose("frame")
        } else {
            diagnose(best.score == changedPromptScore ? "structural" : "semantic")
        }
        return best.index
    }

    static func customIntegrationClickPoint(
        _ candidate: AccessibilityTextCandidate,
        windowFrame: CGRect?
    ) -> CGPoint? {
        guard let frame = candidate.frame,
              frame.width > 0, frame.height > 0,
              let windowFrame
        else { return nil }
        let point = CGPoint(x: frame.minX + min(24, frame.width / 2), y: frame.minY + min(16, frame.height / 2))
        guard point.x.isFinite, point.y.isFinite, windowFrame.contains(point) else { return nil }
        return point
    }

    private static func combinedCustomSemanticText(
        for element: AXUIElement,
        ancestorContext: String? = nil
    ) -> String {
        let ownSemantic = axSemanticText(element)
        let context = ancestorContext ?? collectAncestorMetadata(for: element).context
        return [ownSemantic, context].filter { !$0.isEmpty }.joined(separator: " ")
    }

    private static func isCustomElementSensitive(_ element: AXUIElement, semanticText: String) -> Bool {
        let subrole = axString(element, attribute: kAXSubroleAttribute)
        let protected = axBool(element, attribute: "AXProtectedContent") ?? false
        return subrole == kAXSecureTextFieldSubrole
            || protected
            || containsSensitiveAccessibilityTerms(semanticText)
    }

    private static func preserveEditableFocusInCustomApp(
        app: AXUIElement,
        processIdentifier: pid_t,
        bundleIdentifier: String,
        excluding target: AXUIElement? = nil,
        canContinue: () -> Bool
    ) -> Bool {
        guard canContinue(),
              let input = axElement(app, attribute: kAXFocusedUIElementAttribute),
              mayPreserveFocusedElement(input, excluding: target, equal: { CFEqual($0, $1) })
        else { return false }
        var owner: pid_t = 0
        guard AXUIElementGetPid(input, &owner) == .success, owner == processIdentifier else { return false }
        let keys = [
            kAXRoleAttribute, kAXSubroleAttribute, kAXEnabledAttribute, "AXEditable",
            "AXProtectedContent", kAXIdentifierAttribute, kAXTitleAttribute,
            kAXDescriptionAttribute, kAXHelpAttribute, kAXPlaceholderValueAttribute,
        ]
        let attributes = AccessibilityMessaging.attributes(input, keys: keys)
        let snapshot = integratedPreservationSnapshot(
            bundleIdentifier: bundleIdentifier,
            secureInputEnabled: SecureInputMonitor.isEnabled(),
            read: { attributes[$0] },
            valueIsSettable: { axValueIsSettable(input) }
        )
        guard customInputRoles.contains(snapshot.role),
              snapshot.enabled, snapshot.editable, !snapshot.isSensitiveDestination,
              canContinue(),
              let current = axElement(app, attribute: kAXFocusedUIElementAttribute),
              CFEqual(input, current)
        else { return false }
        return true
    }

    static func inspectCustomCapture(
        targetBundleIdentifier: String,
        frontmostBundleIdentifier: String?,
        frontmostPID: pid_t?,
        lastWindowClickQuartzPoint: CGPoint?
    ) -> CustomIntegrationCaptureSnapshot {
        guard isAccessibilityTrusted,
              let pid = frontmostPID,
              !AXSelfTargetPolicy.isOwnProcess(pid),
              frontmostBundleIdentifier == targetBundleIdentifier
        else {
            return CustomIntegrationCaptureSnapshot(inspection: .waitingForTargetApp, windowSignature: nil)
        }

        let app = AXUIElementCreateApplication(pid)
        guard axString(app, attribute: kAXRoleAttribute) == "AXApplication" else {
            return CustomIntegrationCaptureSnapshot(inspection: .waitingForTargetApp, windowSignature: nil)
        }

        let focusedWindow = axElement(app, attribute: kAXFocusedWindowAttribute)
        let windowSignature = focusedWindow.map {
            CustomCaptureWindowSignature(
                pid: pid,
                frame: axFrame($0),
                title: axString($0, attribute: kAXTitleAttribute)
            )
        }

        if SecureInputMonitor.isEnabled() {
            return CustomIntegrationCaptureSnapshot(
                inspection: .sensitiveFieldBlocked,
                windowSignature: windowSignature
            )
        }

        if let focusedElement = axElement(app, attribute: kAXFocusedUIElementAttribute) {
            var owner: pid_t = 0
            if AXUIElementGetPid(focusedElement, &owner) == .success, owner == pid {
                let ancestorInfo = collectAncestorMetadata(for: focusedElement)
                let combinedSemantic = combinedCustomSemanticText(
                    for: focusedElement,
                    ancestorContext: ancestorInfo.context
                )
                if isCustomElementSensitive(focusedElement, semanticText: combinedSemantic) {
                    return CustomIntegrationCaptureSnapshot(
                        inspection: .sensitiveFieldBlocked,
                        windowSignature: windowSignature
                    )
                }

                let role = axString(focusedElement, attribute: kAXRoleAttribute)
                let enabled = axBool(focusedElement, attribute: kAXEnabledAttribute) ?? true
                let editable = (axBool(focusedElement, attribute: "AXEditable") ?? false)
                    || axValueIsSettable(focusedElement)
                if customInputRoles.contains(role), enabled, editable {
                    let window = ancestorInfo.window ?? focusedWindow
                    let target = CustomIntegrationAccessibilityTarget(
                        role: role,
                        subrole: axString(focusedElement, attribute: kAXSubroleAttribute),
                        roleDescription: axString(focusedElement, attribute: kAXRoleDescriptionAttribute),
                        identifier: axString(focusedElement, attribute: kAXIdentifierAttribute),
                        title: axString(focusedElement, attribute: kAXTitleAttribute),
                        description: axString(focusedElement, attribute: kAXDescriptionAttribute),
                        help: axString(focusedElement, attribute: kAXHelpAttribute),
                        placeholder: axString(focusedElement, attribute: kAXPlaceholderValueAttribute),
                        context: ancestorInfo.context,
                        ancestorRoles: ancestorInfo.ancestorRoles,
                        normalizedFrame: NormalizedAccessibilityFrame.from(
                            elementFrame: axFrame(focusedElement),
                            windowFrame: window.flatMap(axFrame)
                        )
                    )
                    return CustomIntegrationCaptureSnapshot(
                        inspection: .accessibilityTarget(target),
                        windowSignature: windowSignature
                    )
                }
            }
        }

        if let clickPoint = lastWindowClickQuartzPoint,
           let window = focusedWindow,
           isEligibleIntegrationWindow(window),
           let windowFrame = axFrame(window),
           windowFrame.contains(clickPoint),
           coordinateFallbackHitTestPermitsClick(processIdentifier: pid, point: clickPoint),
           let coordinateTarget = CustomIntegrationCoordinateTarget.from(
               clickPoint: clickPoint,
               windowFrame: windowFrame
           ) {
            return CustomIntegrationCaptureSnapshot(
                inspection: .nonAccessibleClickReady(coordinateTarget),
                windowSignature: windowSignature
            )
        }

        return CustomIntegrationCaptureSnapshot(
            inspection: .waitingForInput,
            windowSignature: windowSignature
        )
    }

    private static func collectAncestorMetadata(
        for element: AXUIElement
    ) -> (context: String, ancestorRoles: [String], window: AXUIElement?) {
        var contextParts: [String] = []
        var ancestorRoles: [String] = []
        var current = axElement(element, attribute: kAXParentAttribute)
        var window = axElement(element, attribute: kAXWindowAttribute)
        var depth = 0
        while let node = current, depth < 8 {
            let role = axString(node, attribute: kAXRoleAttribute)
            if !role.isEmpty, ancestorRoles.count < 6 {
                ancestorRoles.append(role)
            }
            let semantic = axSemanticText(node)
            if !semantic.isEmpty {
                contextParts.append(semantic)
            }
            if role == "AXWindow" {
                window = window ?? node
                break
            }
            current = axElement(node, attribute: kAXParentAttribute)
            depth += 1
        }
        let context = String(contextParts.reversed().joined(separator: " ").suffix(512))
        return (context, ancestorRoles, window)
    }

    static func customFocusShouldRetry(
        result: ApplicationFocusResult,
        attemptNumber: Int,
        clickAttempted: Bool,
        target: CustomIntegrationInputTarget?
    ) -> Bool {
        guard result == .unavailable, attemptNumber < 2 else { return false }
        if case .windowCoordinate = target, clickAttempted {
            return false
        }
        return true
    }

    static func focusCustomIntegratedApplication(
        bundleIdentifier: String,
        target: CustomIntegrationInputTarget,
        processIdentifier: pid_t,
        completion: @escaping (ApplicationFocusResult) -> Void
    ) -> ScheduledOperation {
        let gate = ApplicationFocusRequestGate()
        let requestID = gate.begin()
        nonisolated(unsafe) let completion = completion

        @Sendable func finish(_ result: ApplicationFocusResult) {
            DispatchQueue.main.async {
                guard gate.isCurrent(requestID) else { return }
                if result == .unavailable {
                    AppLogger.shared.write("CUSTOM INTEGRATION failed bundle=\(bundleIdentifier) reason=focus_not_confirmed")
                }
                completion(result)
            }
        }

        @Sendable func attempt(_ number: Int, clickAttempted: Bool) {
            focusQueue.asyncAfter(deadline: .now() + (number == 0 ? 0 : 0.15)) {
                let canContinue = {
                    gate.isCurrent(requestID)
                        && applicationIsFrontmost(processIdentifier)
                        && isAccessibilityTrusted
                        && !SecureInputMonitor.isEnabled()
                }
                guard canContinue(),
                      NSRunningApplication(processIdentifier: processIdentifier)?.bundleIdentifier == bundleIdentifier
                else {
                    finish(.unavailable)
                    return
                }

                var nextClickAttempted = clickAttempted
                let result = focusRecordedCustomIntegration(
                    bundleIdentifier: bundleIdentifier,
                    target: target,
                    processIdentifier: processIdentifier,
                    clickAttempted: &nextClickAttempted,
                    canContinue: canContinue
                )
                if result != .unavailable {
                    let outcome = result == .preserved ? "preserved" : "focused"
                    AppLogger.shared.write("CUSTOM INTEGRATION \(outcome) bundle=\(bundleIdentifier)")
                    finish(result)
                } else if customFocusShouldRetry(
                    result: result,
                    attemptNumber: number,
                    clickAttempted: nextClickAttempted,
                    target: target
                ), canContinue() {
                    attempt(number + 1, clickAttempted: nextClickAttempted)
                } else {
                    finish(.unavailable)
                }
            }
        }

        attempt(0, clickAttempted: false)
        return ScheduledOperation { _ = gate.begin() }
    }

    private static func focusRecordedCustomIntegration(
        bundleIdentifier: String,
        target: CustomIntegrationInputTarget,
        processIdentifier: pid_t,
        clickAttempted: inout Bool,
        canContinue: @escaping () -> Bool
    ) -> ApplicationFocusResult {
        guard !AXSelfTargetPolicy.isOwnProcess(processIdentifier) else { return .unavailable }

        let app = AXUIElementCreateApplication(processIdentifier)
        guard canContinue(), axString(app, attribute: kAXRoleAttribute) == "AXApplication",
              canContinue()
        else { return .unavailable }

        if preserveEditableFocusInCustomApp(
            app: app,
            processIdentifier: processIdentifier,
            bundleIdentifier: bundleIdentifier,
            canContinue: canContinue
        ) {
            return .preserved
        }

        guard canContinue(),
              !VoiceInputDestinationSnapshot.system().isSensitiveDestination,
              let window = axElement(app, attribute: kAXFocusedWindowAttribute),
              isEligibleIntegrationWindow(window),
              let windowFrame = axFrame(window)
        else { return .unavailable }

        let targetIsCurrent = {
            guard canContinue(),
                  !VoiceInputDestinationSnapshot.system().isSensitiveDestination,
                  let current = axElement(app, attribute: kAXFocusedWindowAttribute),
                  CFEqual(window, current),
                  isEligibleIntegrationWindow(window)
            else { return false }
            return true
        }

        switch target {
        case let .accessibility(axTarget):
            return focusAccessibilityCustomTarget(
                axTarget,
                app: app,
                window: window,
                windowFrame: windowFrame,
                processIdentifier: processIdentifier,
                bundleIdentifier: bundleIdentifier,
                clickAttempted: &clickAttempted,
                canContinue: targetIsCurrent
            )
        case let .windowCoordinate(coordTarget):
            return focusCoordinateCustomTarget(
                coordTarget,
                app: app,
                windowFrame: windowFrame,
                processIdentifier: processIdentifier,
                bundleIdentifier: bundleIdentifier,
                clickAttempted: &clickAttempted,
                canContinue: targetIsCurrent
            )
        }
    }

    private static func focusAccessibilityCustomTarget(
        _ target: CustomIntegrationAccessibilityTarget,
        app: AXUIElement,
        window: AXUIElement,
        windowFrame: CGRect,
        processIdentifier: pid_t,
        bundleIdentifier: String,
        clickAttempted: inout Bool,
        canContinue: @escaping () -> Bool
    ) -> ApplicationFocusResult {
        var truncated = false
        let candidates = accessibilityTextCandidates(in: window, integration: nil, didScan: { _, cut in truncated = cut })
        let snapshots = candidates.map(\.snapshot)
        var relocated = false
        guard let bestIndex = bestCustomRecordedCandidateIndex(
            snapshots, target: target, windowFrame: windowFrame,
            relocationFallback: {
                guard !truncated else { return nil }
                let index = relocatedComposerIndex(snapshots, target: target, windowFrame: windowFrame) { index in
                    canContinue() && genericChatComposerControlsSurround(candidates[index].element)
                }
                relocated = index != nil
                return index
            },
            diagnose: { result in
                AppLogger.shared.write("CUSTOM INTEGRATION match bundle=\(bundleIdentifier) result=\(result) candidates=\(candidates.count)")
            }
        ) else { return .unavailable }

        let match = candidates[bestIndex]
        if accessibilityElementIsFocused(
            match.element,
            applicationElement: app,
            requiresApplicationFocusedElement: true
        ) {
            return .preserved
        }

        let preserveOther = {
            preserveEditableFocusInCustomApp(
                app: app,
                processIdentifier: processIdentifier,
                bundleIdentifier: bundleIdentifier,
                excluding: match.element,
                canContinue: canContinue
            )
        }
        guard !preserveOther() else { return .preserved }

        let focused = focusResolvedAccessibilityElement(
            match.element,
            applicationElement: app,
            processIdentifier: processIdentifier,
            allowPress: false,
            clickPoint: relocated ? nil : customIntegrationClickPoint(match.snapshot, windowFrame: windowFrame),
            clickAttempted: &clickAttempted,
            canContinue: canContinue,
            preserveOtherFocus: preserveOther
        )
        if !focused, canContinue(), preserveOther() {
            return .preserved
        }
        guard focused, canContinue() else { return .unavailable }

        _ = moveAccessibilityCaretToEnd(
            of: match.element,
            canContinue: {
                canContinue()
                    && !preserveOther()
                    && accessibilityElementIsFocused(
                        match.element,
                        applicationElement: app,
                        requiresApplicationFocusedElement: true
                    )
            }
        )
        return .focused
    }

    struct CoordinatePostClickFocusedSnapshot: Equatable, Sendable {
        let role: String
        let subrole: String
        let enabled: Bool
        let editable: Bool
        let isSensitive: Bool
    }

    static func verifyCoordinatePostClickFocus(
        maxPolls: Int = 5,
        canContinue: () -> Bool,
        sampleFocusedElement: () -> CoordinatePostClickFocusedSnapshot?,
        hitTestStillPermitsClick: () -> Bool,
        moveCaretToEnd: () -> Void,
        pause: () -> Void = { usleep(50_000) }
    ) -> ApplicationFocusResult {
        let pollCount = max(1, maxPolls)
        var lastSnapshot: CoordinatePostClickFocusedSnapshot?
        for attempt in 0..<pollCount {
            pause()
            guard canContinue() else { return .unavailable }
            let snapshot = sampleFocusedElement()
            lastSnapshot = snapshot
            if let snapshot,
               !snapshot.isSensitive,
               snapshot.subrole != "AXSearchField",
               snapshot.subrole != kAXSecureTextFieldSubrole,
               customInputRoles.contains(snapshot.role),
               snapshot.enabled,
               snapshot.editable {
                moveCaretToEnd()
                return .focused
            }
            if attempt == pollCount - 1 {
                break
            }
        }
        guard canContinue(), hitTestStillPermitsClick() else { return .unavailable }
        guard let lastSnapshot else {
            return .focused
        }
        if lastSnapshot.isSensitive
            || lastSnapshot.subrole == "AXSearchField"
            || lastSnapshot.subrole == kAXSecureTextFieldSubrole {
            return .unavailable
        }
        let normalizedRole = lastSnapshot.role.trimmingCharacters(in: .whitespacesAndNewlines)
        return coordinateUnreadableFocusedRoles.contains(normalizedRole) ? .focused : .unavailable
    }

    private static func focusCoordinateCustomTarget(
        _ target: CustomIntegrationCoordinateTarget,
        app: AXUIElement,
        windowFrame: CGRect,
        processIdentifier: pid_t,
        bundleIdentifier: String,
        clickAttempted: inout Bool,
        canContinue: @escaping () -> Bool
    ) -> ApplicationFocusResult {
        guard !clickAttempted, canContinue() else { return .unavailable }
        if preserveEditableFocusInCustomApp(
            app: app,
            processIdentifier: processIdentifier,
            bundleIdentifier: bundleIdentifier,
            canContinue: canContinue
        ) {
            return .preserved
        }
        guard let point = target.focusPoint(in: windowFrame),
              coordinateFallbackHitTestPermitsClick(processIdentifier: processIdentifier, point: point),
              canContinue()
        else { return .unavailable }

        guard postAccessibilityFocusClick(point) else { return .unavailable }
        clickAttempted = true

        var sampledElement: AXUIElement?
        var foreignOwnerDetected = false
        return verifyCoordinatePostClickFocus(
            canContinue: canContinue,
            sampleFocusedElement: {
                guard let focusedElement = axElement(app, attribute: kAXFocusedUIElementAttribute) else {
                    sampledElement = nil
                    return nil
                }
                var owner: pid_t = 0
                guard AXUIElementGetPid(focusedElement, &owner) == .success, owner == processIdentifier else {
                    sampledElement = nil
                    foreignOwnerDetected = true
                    return CoordinatePostClickFocusedSnapshot(
                        role: "AXForeignProcess",
                        subrole: "",
                        enabled: false,
                        editable: false,
                        isSensitive: true
                    )
                }
                sampledElement = focusedElement
                let role = axString(focusedElement, attribute: kAXRoleAttribute)
                let subrole = axString(focusedElement, attribute: kAXSubroleAttribute)
                let enabled = axBool(focusedElement, attribute: kAXEnabledAttribute) ?? true
                let editable = (axBool(focusedElement, attribute: "AXEditable") ?? false)
                    || axValueIsSettable(focusedElement)
                let semantic = combinedCustomSemanticText(for: focusedElement)
                let isSensitive = isCustomElementSensitive(focusedElement, semanticText: semantic)
                return CoordinatePostClickFocusedSnapshot(
                    role: role,
                    subrole: subrole,
                    enabled: enabled,
                    editable: editable,
                    isSensitive: isSensitive
                )
            },
            hitTestStillPermitsClick: {
                !foreignOwnerDetected && coordinateFallbackHitTestPermitsClick(
                    processIdentifier: processIdentifier,
                    point: point
                )
            },
            moveCaretToEnd: {
                guard let focusedElement = sampledElement else { return }
                _ = moveAccessibilityCaretToEnd(
                    of: focusedElement,
                    canContinue: {
                        canContinue() && accessibilityElementIsFocused(
                            focusedElement,
                            applicationElement: app,
                            requiresApplicationFocusedElement: false
                        )
                    }
                )
            }
        )
    }
}
