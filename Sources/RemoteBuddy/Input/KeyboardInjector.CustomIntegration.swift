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

extension KeyboardInjector {
    private static let customInputRoles: Set<String> = ["AXTextArea", "AXTextField", "AXComboBox"]
    private static let coordinateUnreadableFocusedRoles: Set<String> = [
        "", "AXWindow", "AXApplication", "AXGroup", "AXUnknown", "AXWebArea",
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

    static func customRecordedCandidateScore(
        _ candidate: AccessibilityTextCandidate,
        target: CustomIntegrationAccessibilityTarget,
        windowFrame: CGRect?
    ) -> Int? {
        guard candidate.enabled,
              !candidate.protectedContent,
              candidate.subrole != kAXSecureTextFieldSubrole,
              candidate.role == target.role
        else { return nil }

        let ownText = [
            candidate.identifier,
            candidate.title,
            candidate.description,
            candidate.help,
            candidate.placeholder,
        ].joined(separator: " ")
        let semanticText = [ownText, candidate.context].filter { !$0.isEmpty }.joined(separator: " ")
        guard !containsSensitiveAccessibilityTerms(semanticText) else { return nil }

        if target.hasSemanticFingerprint {
            var score = 0
            var strongMatches = 0
            if customSemanticValuesMatch(candidate.identifier, target.identifier) {
                score += 500
                strongMatches += 1
            }
            if customSemanticValuesMatch(candidate.placeholder, target.placeholder) {
                score += 220
                strongMatches += 1
            }
            if customSemanticValuesMatch(candidate.title, target.title) {
                score += 140
                strongMatches += 1
            }
            if customSemanticValuesMatch(candidate.description, target.description) {
                score += 140
                strongMatches += 1
            }
            if customSemanticValuesMatch(candidate.help, target.help) {
                score += 100
                strongMatches += 1
            }
            if !candidate.subrole.isEmpty, candidate.subrole == target.subrole {
                score += 40
            }
            if customSemanticValuesMatch(candidate.roleDescription, target.roleDescription) {
                score += 40
            }

            let contextSimilarity = customAccessibilityContextSimilarity(candidate.context, target.context)
            score += Int(contextSimilarity * 180)
            if contextSimilarity >= 0.5 {
                strongMatches += 1
            }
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

            guard strongMatches > 0, score >= 180 else { return nil }
            return score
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
        score += customAncestorRoleScore(candidate: candidate.ancestorRoles, target: target.ancestorRoles)
        return score >= 160 ? score : nil
    }

    static func bestCustomRecordedCandidateIndex(
        _ candidates: [AccessibilityTextCandidate],
        target: CustomIntegrationAccessibilityTarget,
        windowFrame: CGRect?
    ) -> Int? {
        let ranked = candidates.indices.compactMap { index -> (index: Int, score: Int)? in
            customRecordedCandidateScore(candidates[index], target: target, windowFrame: windowFrame)
                .map { (index, $0) }
        }.sorted { $0.score > $1.score }
        guard let best = ranked.first else { return nil }
        if ranked.count > 1 {
            let minimumMargin = target.hasSemanticFingerprint ? 1 : 15
            guard best.score >= ranked[1].score + minimumMargin else { return nil }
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

    static func inspectFrontmostCustomCapture(
        bundleIdentifier: String,
        lastWindowClickQuartzPoint: CGPoint?
    ) -> CustomIntegrationCaptureInspection {
        guard isAccessibilityTrusted,
              let frontmost = NSWorkspace.shared.frontmostApplication,
              !AXSelfTargetPolicy.isOwnProcess(frontmost.processIdentifier),
              frontmost.bundleIdentifier == bundleIdentifier
        else { return .waitingForTargetApp }

        let pid = frontmost.processIdentifier
        let app = AXUIElementCreateApplication(pid)
        guard axString(app, attribute: kAXRoleAttribute) == "AXApplication" else {
            return .waitingForTargetApp
        }
        if SecureInputMonitor.isEnabled() {
            return .sensitiveFieldBlocked
        }

        if let focusedElement = axElement(app, attribute: kAXFocusedUIElementAttribute) {
            var owner: pid_t = 0
            if AXUIElementGetPid(focusedElement, &owner) == .success, owner == pid {
                let ancestorInfo = collectAncestorMetadata(for: focusedElement)
                let ownSemantic = axSemanticText(focusedElement)
                let combinedSemantic = [ownSemantic, ancestorInfo.context]
                    .filter { !$0.isEmpty }
                    .joined(separator: " ")
                if isCustomElementSensitive(focusedElement, semanticText: combinedSemantic) {
                    return .sensitiveFieldBlocked
                }

                let role = axString(focusedElement, attribute: kAXRoleAttribute)
                let enabled = axBool(focusedElement, attribute: kAXEnabledAttribute) ?? true
                let editable = (axBool(focusedElement, attribute: "AXEditable") ?? false)
                    || axValueIsSettable(focusedElement)
                if customInputRoles.contains(role), enabled, editable {
                    let window = ancestorInfo.window ?? axElement(app, attribute: kAXFocusedWindowAttribute)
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
                    return .accessibilityTarget(target)
                }
            }
        }

        if let clickPoint = lastWindowClickQuartzPoint,
           let window = axElement(app, attribute: kAXFocusedWindowAttribute),
           isEligibleIntegrationWindow(window),
           let windowFrame = axFrame(window),
           windowFrame.contains(clickPoint),
           accessibilityHitTestMatchesProcess(pid, point: clickPoint),
           let coordinateTarget = CustomIntegrationCoordinateTarget.from(
               clickPoint: clickPoint,
               windowFrame: windowFrame
           ) {
            return .nonAccessibleClickReady(coordinateTarget)
        }

        return .waitingForInput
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

    static func focusCustomIntegratedApplication(
        _ integration: CustomApplicationIntegration,
        processIdentifier: pid_t,
        completion: @escaping (ApplicationFocusResult) -> Void
    ) -> ScheduledOperation {
        let gate = ApplicationFocusRequestGate()
        let requestID = gate.begin()
        let bundleIdentifier = integration.bundleIdentifier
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

        @Sendable func attempt(_ number: Int) {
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

                let result = focusRecordedCustomIntegration(
                    integration,
                    processIdentifier: processIdentifier,
                    canContinue: canContinue
                )
                if result != .unavailable {
                    let outcome = result == .preserved ? "preserved" : "focused"
                    AppLogger.shared.write("CUSTOM INTEGRATION \(outcome) bundle=\(bundleIdentifier)")
                    finish(result)
                } else if number < 2, canContinue() {
                    attempt(number + 1)
                } else {
                    finish(.unavailable)
                }
            }
        }

        attempt(0)
        return ScheduledOperation { _ = gate.begin() }
    }

    private static func focusRecordedCustomIntegration(
        _ integration: CustomApplicationIntegration,
        processIdentifier: pid_t,
        canContinue: @escaping () -> Bool
    ) -> ApplicationFocusResult {
        guard let target = integration.target,
              !AXSelfTargetPolicy.isOwnProcess(processIdentifier)
        else { return .unavailable }

        let app = AXUIElementCreateApplication(processIdentifier)
        guard canContinue(), axString(app, attribute: kAXRoleAttribute) == "AXApplication",
              canContinue()
        else { return .unavailable }

        if preserveEditableFocusInCustomApp(
            app: app,
            processIdentifier: processIdentifier,
            bundleIdentifier: integration.bundleIdentifier,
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
                bundleIdentifier: integration.bundleIdentifier,
                canContinue: targetIsCurrent
            )
        case let .windowCoordinate(coordTarget):
            return focusCoordinateCustomTarget(
                coordTarget,
                app: app,
                windowFrame: windowFrame,
                processIdentifier: processIdentifier,
                bundleIdentifier: integration.bundleIdentifier,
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
        canContinue: @escaping () -> Bool
    ) -> ApplicationFocusResult {
        let candidates = accessibilityTextCandidates(in: window, integration: nil)
        guard let bestIndex = bestCustomRecordedCandidateIndex(
            candidates.map(\.snapshot),
            target: target,
            windowFrame: windowFrame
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

        var focused = focusAccessibilityElement(
            match.element,
            applicationElement: app,
            requiresApplicationFocusedElement: true,
            allowPress: false,
            canWriteFocus: { canContinue() && !preserveOther() }
        )
        if !focused {
            for _ in 0..<4 {
                guard canContinue(), !preserveOther() else { return .unavailable }
                usleep(5_000)
                if accessibilityElementIsFocused(
                    match.element,
                    applicationElement: app,
                    requiresApplicationFocusedElement: true
                ) {
                    focused = true
                    break
                }
            }
        }
        if !focused,
           let point = customIntegrationClickPoint(match.snapshot, windowFrame: windowFrame),
           accessibilityHitTestMatchesTarget(match.element, processIdentifier: processIdentifier, point: point),
           canContinue(),
           !preserveOther(),
           postAccessibilityFocusClick(point) {
            for _ in 0..<5 {
                guard canContinue() else { return .unavailable }
                if accessibilityElementIsFocused(
                    match.element,
                    applicationElement: app,
                    requiresApplicationFocusedElement: true
                ) {
                    focused = true
                    break
                }
                usleep(50_000)
            }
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

    private static func focusCoordinateCustomTarget(
        _ target: CustomIntegrationCoordinateTarget,
        app: AXUIElement,
        windowFrame: CGRect,
        processIdentifier: pid_t,
        bundleIdentifier: String,
        canContinue: @escaping () -> Bool
    ) -> ApplicationFocusResult {
        guard canContinue(),
              !preserveEditableFocusInCustomApp(
                  app: app,
                  processIdentifier: processIdentifier,
                  bundleIdentifier: bundleIdentifier,
                  canContinue: canContinue
              ),
              let point = target.focusPoint(in: windowFrame),
              accessibilityHitTestMatchesProcess(processIdentifier, point: point),
              canContinue(),
              postAccessibilityFocusClick(point)
        else { return .unavailable }

        usleep(30_000)
        guard canContinue() else { return .unavailable }
        if let focusedElement = axElement(app, attribute: kAXFocusedUIElementAttribute) {
            let role = axString(focusedElement, attribute: kAXRoleAttribute)
            let semantic = axSemanticText(focusedElement)
            if isCustomElementSensitive(focusedElement, semanticText: semantic) {
                return .unavailable
            }
            if customInputRoles.contains(role) {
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
                return .focused
            }
            let normalizedRole = role.trimmingCharacters(in: .whitespacesAndNewlines)
            return coordinateUnreadableFocusedRoles.contains(normalizedRole) ? .focused : .unavailable
        }
        return .focused
    }
}
