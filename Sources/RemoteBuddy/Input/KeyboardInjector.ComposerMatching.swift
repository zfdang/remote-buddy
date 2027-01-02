import AppKit
import ApplicationServices
import CoreGraphics
import Darwin
import Foundation

extension KeyboardInjector {
    enum ComposerMatchSource: String, Equatable, Sendable {
        case identifier
        case controls
        case text
        case layout
    }

    struct ComposerCandidateMatch: Equatable, Sendable {
        let score: Int
        let source: ComposerMatchSource
        let allowsFocusClick: Bool
    }

    private static let editorContextTerms = ["monaco", "code editor", "terminal content area"]

    private static let genericComposerActionLabels: [String] = [
        // Send / stop controls
        "发送", "send", "send message", "停止", "停止生成", "stop",
        "stop generating", "stop generation", "submit", "提交",
        "envoyer", "送信", "kirim", "send-message",
        // Voice / dictate / attach / model / overflow controls visible on empty drafts (e.g. Claude)
        "语音输入", "voice input", "use voice mode", "dictate", "听写",
        "add files", "添加文件", "attach", "附件",
    ]

    private static let genericComposerAuxiliaryLabels = [
        "select model", "model", "more actions", "更多操作",
    ]

    static func passesComposerSafetyGate(
        _ candidate: AccessibilityTextCandidate,
        allowedRoles: Set<String>,
        allowsSearchField: Bool = false,
        windowFrame: CGRect?,
        requireWindowFrame: Bool,
        rejectExcludedOwnText: Bool,
        rejectEditorContext: Bool,
        rejectSensitiveContext: Bool = true
    ) -> Bool {
        guard candidate.enabled,
              candidate.editable,
              !candidate.protectedContent,
              candidate.subrole != kAXSecureTextFieldSubrole,
              allowedRoles.contains(candidate.role)
        else { return false }

        if !allowsSearchField, candidate.subrole == "AXSearchField" {
            return false
        }

        if requireWindowFrame {
            guard let frame = candidate.frame,
                  frame.width > 0, frame.height > 0,
                  let windowFrame,
                  windowFrame.contains(CGPoint(x: frame.midX, y: frame.midY))
            else { return false }
        }

        let ownText = [
            candidate.identifier,
            candidate.title,
            candidate.description,
            candidate.help,
            candidate.placeholder,
        ].joined(separator: " ")
        let sensitiveText = rejectSensitiveContext
            ? [ownText, candidate.context].filter { !$0.isEmpty }.joined(separator: " ")
            : ownText
        guard !containsSensitiveAccessibilityTerms(sensitiveText) else { return false }

        if rejectExcludedOwnText, AppIntegrationCatalog.isExcludedComposerText(ownText) {
            return false
        }

        if rejectEditorContext {
            let normalizedContext = candidate.context.lowercased()
            if editorContextTerms.contains(where: normalizedContext.contains) {
                return false
            }
        }
        return true
    }

    private static func controlMatches(_ labels: [String], actions: [String]) -> Bool {
        let normalized = labels.map(normalizedComposerLabel)
        return normalized.contains { label in
            guard !label.isEmpty else { return false }
            return actions.contains { action in
                label == action ||
                    label.hasPrefix(action + " ") ||
                    label.hasPrefix(action + ":") ||
                    label.hasPrefix(action + ",")
            }
        }
    }

    static func genericChatComposerControlsSurround(_ input: AXUIElement) -> Bool {
        workBuddyComposerAncestorsMatch(
            input,
            parent: { axElement($0, attribute: kAXParentAttribute) },
            role: { axString($0, attribute: kAXRoleAttribute) },
            equal: { CFEqual($0, $1) },
            matches: { group in
                genericChatComposerGroupMatches(
                    group,
                    role: { axString($0, attribute: kAXRoleAttribute) },
                    children: { axElements($0, attribute: kAXChildrenAttribute) },
                    controlLabels: { element in
                        [
                            axString(element, attribute: kAXIdentifierAttribute),
                            axString(element, attribute: kAXTitleAttribute),
                            axString(element, attribute: kAXDescriptionAttribute),
                            axString(element, attribute: kAXHelpAttribute),
                        ]
                    }
                )
            }
        )
    }

    static func genericChatComposerGroupMatches<Element>(
        _ root: Element,
        role: (Element) -> String,
        children: (Element) -> [Element],
        controlLabels: (Element) -> [String]
    ) -> Bool {
        var pending: [(Element, Int)] = [(root, 0)]
        var matchingButtons = 0
        var hasAction = false
        var editors = 0
        var budget = AccessibilityTraversalBudget(maximumNodes: 96, maximumDuration: 0.15)
        while let (element, depth) = pending.popLast() {
            guard budget.admitNode() else { return false }
            let currentRole = role(element)
            if currentRole == "AXTextArea" { editors += 1 }
            if currentRole == "AXButton" || currentRole == "AXPopUpButton" {
                // An identifier and a title on one button are only one piece of evidence.
                let labels = controlLabels(element)
                if controlMatches(labels, actions: genericComposerActionLabels) {
                    hasAction = true
                    matchingButtons += 1
                } else if controlMatches(labels, actions: genericComposerAuxiliaryLabels) {
                    matchingButtons += 1
                }
            }
            if depth == 0 || ["AXGroup", "AXToolbar"].contains(currentRole) {
                let nested = children(element)
                guard depth < 5 || nested.isEmpty else { return false }
                pending += nested.map { ($0, depth + 1) }
            }
        }
        return editors == 1 && hasAction && matchingButtons >= 2
    }

    static func pollAccessibilityFocus(
        _ element: AXUIElement,
        applicationElement: AXUIElement,
        attempts: Int,
        delayMicroseconds: useconds_t,
        canContinue: () -> Bool,
        preserveOtherFocus: () -> Bool
    ) -> Bool {
        for _ in 0..<attempts {
            guard canContinue(), !preserveOtherFocus() else { return false }
            usleep(delayMicroseconds)
            guard canContinue(), !preserveOtherFocus() else { return false }
            if accessibilityElementIsFocused(
                element,
                applicationElement: applicationElement,
                requiresApplicationFocusedElement: true
            ) {
                return true
            }
        }
        return false
    }

    static func focusResolvedAccessibilityElement(
        _ element: AXUIElement,
        applicationElement: AXUIElement,
        processIdentifier: pid_t,
        allowPress: Bool,
        clickPoint: CGPoint?,
        clickAttempted: inout Bool,
        canContinue: () -> Bool,
        preserveOtherFocus: () -> Bool
    ) -> Bool {
        var focused = focusAccessibilityElement(
            element,
            applicationElement: applicationElement,
            requiresApplicationFocusedElement: true,
            allowPress: allowPress,
            canWriteFocus: { canContinue() && !preserveOtherFocus() }
        )
        if !focused {
            focused = pollAccessibilityFocus(
                element,
                applicationElement: applicationElement,
                attempts: 4,
                delayMicroseconds: 5_000,
                canContinue: canContinue,
                preserveOtherFocus: preserveOtherFocus
            )
        }
        if !focused,
           !clickAttempted,
           let point = clickPoint,
           accessibilityHitTestMatchesTarget(element, processIdentifier: processIdentifier, point: point),
           canContinue() {
            if preserveOtherFocus() { return false }
            if postAccessibilityFocusClick(point) {
                clickAttempted = true
                focused = pollAccessibilityFocus(
                    element,
                    applicationElement: applicationElement,
                    attempts: 5,
                    delayMicroseconds: 50_000,
                    canContinue: canContinue,
                    preserveOtherFocus: preserveOtherFocus
                )
            }
        }
        return focused
    }
}
