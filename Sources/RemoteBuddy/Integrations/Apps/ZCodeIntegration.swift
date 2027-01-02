import AppKit
import Foundation

enum ZCodeIntegration {
    static let definition = AppIntegrationDefinition(
        integration: .zCode,
        bundleIdentifier: "dev.zcode.app",
        title: "ZCode",
        detailKey: "application_integration.zCode.detail",
        focus: ComposerFocusProfile(
            // ZCode (Electron 44.7 / Lexical) renders its composer as an AXTextArea with
            // empty id/title/description/help and `AXPlaceholderValue` localized from
            // `chat.placeholder.newTask`, `newTaskMobile`, `followUpAsk`, and `followUpQueue`.
            // Live-verified on ZCode 4.2.1 once its WebContents AX tree is active
            // (`AXPlaceholderValue = "提出后续修改要求"`); automatic integration still does not
            // set `AXManualAccessibility`.
            verifiedTextAreaLabelPrefixes: [
                "ask zcode anything",
                "ask for follow-up changes",
                "keep typing to queue follow-up changes",
                "向 zcode 提问",
                "提出后续修改要求",
                "继续输入以排队后续修改"
            ],
            verifiedOnly: true,
            supportsGenericControls: true,
            layoutPolicy: .chatComposer
        ),
        // ZCode's `toggleVoiceInput` window-scoped shortcut defaults to CmdOrCtrl+Shift+D (toggle).
        defaultNativeVoice: AppNativeVoicePreset(
            shortcut: CustomKeyboardShortcut(keyCode: 2, modifierFlags: [.command, .shift], keyLabel: "D"),
            gestureMode: .toggle
        )
    )
}
