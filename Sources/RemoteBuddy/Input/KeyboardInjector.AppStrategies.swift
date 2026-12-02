import AppKit
import ApplicationServices
import CoreGraphics
import Darwin
import Foundation

extension KeyboardInjector {
    static func weChatComposerFocusPoint(windowFrame: CGRect) -> CGPoint? {
        guard windowFrame.width >= 700, windowFrame.height >= 500 else { return nil }
        return CGPoint(
            x: windowFrame.minX + windowFrame.width * weChatComposerHorizontalRatio,
            y: windowFrame.minY + windowFrame.height * weChatComposerVerticalRatio
        )
    }

    static func usesWeChatComposerFallback(bundleIdentifier: String?) -> Bool {
        bundleIdentifier == weChatBundleIdentifier
    }

    static func weChatComposerWindowFrame(
        _ windows: [(title: String, frame: CGRect)]
    ) -> CGRect? {
        windows
            .filter {
                ($0.title == "微信" || $0.title == "WeChat") &&
                    weChatComposerFocusPoint(windowFrame: $0.frame) != nil
            }
            .map(\.frame)
            .max { $0.width * $0.height < $1.width * $1.height }
    }

    static func focusWeChatComposer(processIdentifier: pid_t) -> Bool {
        guard !AXSelfTargetPolicy.isOwnProcess(processIdentifier) else { return false }
        let applicationElement = AXUIElementCreateApplication(processIdentifier)
        return focusWeChatComposerFlow(
            isAlreadyFocused: {
                isWeChatComposerFocused(applicationElement: applicationElement)
            },
            performWindowClick: {
                guard let frame = weChatComposerWindowFrame(
                    applicationWindows(applicationElement).compactMap { window in
                        guard let frame = axFrame(window) else { return nil }
                        return (
                            title: axString(window, attribute: kAXTitleAttribute),
                            frame: frame
                        )
                    }
                ),
                      let point = weChatComposerFocusPoint(windowFrame: frame),
                      let source = CGEventSource(stateID: .hidSystemState),
                      let down = CGEvent(
                          mouseEventSource: source,
                          mouseType: .leftMouseDown,
                          mouseCursorPosition: point,
                          mouseButton: .left
                      ),
                      let up = CGEvent(
                          mouseEventSource: source,
                          mouseType: .leftMouseUp,
                          mouseCursorPosition: point,
                          mouseButton: .left
                      )
                else { return false }
                let previousPointerLocation = CGEvent(source: nil)?.location
                down.setIntegerValueField(.eventSourceUserData, value: syntheticEventMarker)
                up.setIntegerValueField(.eventSourceUserData, value: syntheticEventMarker)
                down.post(tap: .cghidEventTap)
                up.post(tap: .cghidEventTap)
                if let previousPointerLocation,
                   let restore = CGEvent(
                       mouseEventSource: source,
                       mouseType: .mouseMoved,
                       mouseCursorPosition: previousPointerLocation,
                       mouseButton: .left
                   ) {
                    restore.setIntegerValueField(.eventSourceUserData, value: syntheticEventMarker)
                    restore.post(tap: .cghidEventTap)
                }
                return true
            },
            pauseAfterClick: { usleep(30_000) },
            confirmFocused: {
                isWeChatComposerFocused(applicationElement: applicationElement)
            },
            moveCaretToEnd: {
                if let focusedElement = axElement(applicationElement, attribute: kAXFocusedUIElementAttribute) {
                    _ = moveAccessibilityCaretToEnd(
                        of: focusedElement,
                        canContinue: {
                            applicationIsFrontmost(processIdentifier) &&
                                isAccessibilityTrusted &&
                                !SecureInputMonitor.isEnabled() &&
                                isWeChatComposerFocused(applicationElement: applicationElement)
                        }
                    )
                }
            }
        )
    }

    static func focusWeChatComposerFlow(
        isAlreadyFocused: () -> Bool,
        performWindowClick: () -> Bool,
        pauseAfterClick: () -> Void = { usleep(30_000) },
        confirmFocused: () -> Bool,
        moveCaretToEnd: () -> Void
    ) -> Bool {
        if isAlreadyFocused() {
            return true
        }
        guard performWindowClick() else { return false }
        pauseAfterClick()
        guard confirmFocused() else { return false }
        moveCaretToEnd()
        return true
    }

    static func isWeChatComposerFocused(applicationElement: AXUIElement) -> Bool {
        guard let focusedElement = axElement(applicationElement, attribute: kAXFocusedUIElementAttribute) else {
            return false
        }
        let attributes = AccessibilityMessaging.attributes(
            focusedElement,
            keys: [
                kAXRoleAttribute,
                kAXSubroleAttribute,
                kAXIdentifierAttribute,
                kAXTitleAttribute,
                kAXDescriptionAttribute,
                kAXHelpAttribute,
                kAXPlaceholderValueAttribute,
                kAXFocusedAttribute
            ]
        )
        let semanticText = [
            attributes[kAXIdentifierAttribute] as? String,
            attributes[kAXTitleAttribute] as? String,
            attributes[kAXDescriptionAttribute] as? String,
            attributes[kAXHelpAttribute] as? String,
            attributes[kAXPlaceholderValueAttribute] as? String
        ]
        .compactMap { $0 }
        .joined(separator: " ")
        return isWeChatComposerElementFocused(
            role: attributes[kAXRoleAttribute] as? String,
            subrole: attributes[kAXSubroleAttribute] as? String,
            identifier: attributes[kAXIdentifierAttribute] as? String,
            semanticText: semanticText,
            isFocused: attributes[kAXFocusedAttribute] as? Bool
        )
    }

    static func isWeChatComposerElementFocused(
        role: String?,
        subrole: String?,
        identifier: String?,
        semanticText: String,
        isFocused: Bool?
    ) -> Bool {
        guard role == "AXTextArea" || role == "AXTextField" else {
            return false
        }
        if subrole == "AXSearchField" || subrole == kAXSecureTextFieldSubrole {
            return false
        }
        let normalizedIdentifier = (identifier ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !normalizedIdentifier.isEmpty && normalizedIdentifier != "chat_input_field" {
            return false
        }
        let normalizedSemantic = semanticText.lowercased()
        if containsSensitiveAccessibilityTerms(normalizedSemantic) ||
            ["search", "find", "filter", "搜索", "查找", "筛选"].contains(where: normalizedSemantic.contains) {
            return false
        }
        return isFocused ?? true
    }

    static func normalizedComposerLabel(_ value: String) -> String {
        value.precomposedStringWithCompatibilityMapping.lowercased()
            .replacingOccurrences(of: "’", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".…")))
    }

    static func workBuddyComposerControlsMatch(_ labels: [String]) -> Bool {
        let labels = labels.map(normalizedComposerLabel)
        let send = ["发送", "send", "send message", "envoyer", "送信", "kirim", "send-message"]
        let stop = ["停止", "停止生成", "stop", "stop generating", "stop generation"]
        let more = ["更多操作", "more actions", "plus d'actions", "その他の操作", "その他のアクション", "tindakan lainnya", "aksi lainnya", "more-actions"]
        let voice = ["语音输入", "voice input", "saisie vocale", "音声入力", "input suara", "masukan suara", "voice-input"]
        // WorkBuddy replaces Send with Stop while a reply is being generated.
        // Both states still require the same local editor, More and Voice controls.
        return labels.contains(where: { send.contains($0) || stop.contains($0) }) && labels.contains(where: more.contains) &&
            labels.contains { label in voice.contains { label == $0 || label.hasPrefix($0 + " ") } }
    }

    /// Do not depend on WorkBuddy's placeholder being field metadata;
    /// it can be exposed only as editor content. Verify the same composer's surrounding controls instead;
    /// never read the text area's value or the conversation's static text.
    static func workBuddyComposerControlsSurround(_ input: AXUIElement) -> Bool {
        workBuddyComposerAncestorsMatch(input,
            parent: { axElement($0, attribute: kAXParentAttribute) },
            role: { axString($0, attribute: kAXRoleAttribute) },
            equal: { CFEqual($0, $1) },
            matches: { group in workBuddyComposerGroupMatches(group,
                role: { axString($0, attribute: kAXRoleAttribute) },
                children: { axElements($0, attribute: kAXChildrenAttribute) },
                controlLabels: { element in
                    [axString(element, attribute: kAXIdentifierAttribute),
                     axString(element, attribute: kAXTitleAttribute),
                     axString(element, attribute: kAXDescriptionAttribute),
                     axString(element, attribute: kAXHelpAttribute)]
                }) })
    }

    /// The editor is nested inside an inner layout group; its action bar is a
    /// sibling of that group. Stay within a small chain of layout ancestors.
    static func workBuddyComposerAncestorsMatch<Element>(_ input: Element,
        parent: (Element) -> Element?, role: (Element) -> String,
        equal: (Element, Element) -> Bool, matches: (Element) -> Bool) -> Bool {
        var current = input
        var visited = [input]
        var budget = AccessibilityTraversalBudget(maximumNodes: 3, maximumDuration: 0.15)
        while budget.admitNode(), let ancestor = parent(current) {
            guard role(ancestor) == "AXGroup", !visited.contains(where: { equal($0, ancestor) }) else { return false }
            if matches(ancestor) { return true }
            visited.append(ancestor)
            current = ancestor
        }
        return false
    }

    static func workBuddyComposerGroupMatches<Element>(_ root: Element,
        role: (Element) -> String, children: (Element) -> [Element],
        controlLabels: (Element) -> [String]) -> Bool {
        var pending: [(Element, Int)] = [(root, 0)]
        var labels: [String] = []
        var budget = AccessibilityTraversalBudget(maximumNodes: 96, maximumDuration: 0.15)
        var editors = 0
        while let (element, depth) = pending.popLast() {
            guard budget.admitNode() else { return false }
            let currentRole = role(element)
            if currentRole == "AXTextArea" { editors += 1 }
            if currentRole == "AXButton" || currentRole == "AXPopUpButton" {
                labels += controlLabels(element)
            }
            // Only descend through layout groups, not message/editor content.
            if depth == 0 || ["AXGroup", "AXToolbar"].contains(currentRole) {
                let nested = children(element)
                guard depth < 5 || nested.isEmpty else { return false }
                pending += nested.map { ($0, depth + 1) }
            }
        }
        return editors == 1 && workBuddyComposerControlsMatch(labels)
    }
}
