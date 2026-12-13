import AppKit
import Combine
import CoreBluetooth
import SwiftUI
import UniformTypeIdentifiers

extension SettingsView {
    @ViewBuilder
    func shortcutCaptureFeedbackView(contextID: String) -> some View {
        if shortcutCaptureFeedback?.contextID == contextID,
           let result = shortcutCaptureFeedback?.result {
            switch result {
            case .succeeded:
                Label(localization.text("shortcut.editor.success"), systemImage: "checkmark.circle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.green)
            case .failed(.accessibilityPermissionRequired):
                Label(localization.text("shortcut.editor.permission_required"), systemImage: "lock.trianglebadge.exclamationmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            case .failed(.eventTapUnavailable):
                Label(localization.text("shortcut.editor.capture_unavailable"), systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    func chooseCustomApplication(
        for button: RemoteButton,
        trigger: ButtonTrigger
    ) {
        let panel = NSOpenPanel()
        panel.title = localization.text("custom_application.picker.title")
        panel.prompt = localization.text("common.action.choose")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.resolvesAliases = true
        guard panel.runModal() == .OK, let url = panel.url,
              let bundle = Bundle(url: url),
              let bundleIdentifier = bundle.bundleIdentifier,
              !bundleIdentifier.isEmpty
        else { return }

        let existing = settings.customApplicationProfiles.first {
            $0.bundleIdentifier == bundleIdentifier
        }
        let profileID: UUID
        if let existing {
            var updated = existing
            updated.applicationPath = url.path
            settings.updateCustomApplicationProfile(updated)
            profileID = existing.id
        } else {
            let displayName = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? url.deletingPathExtension().lastPathComponent
            profileID = settings.addCustomApplicationProfile(
                CustomApplicationProfile(
                    displayName: displayName,
                    bundleIdentifier: bundleIdentifier,
                    applicationPath: url.path
                )
            )
        }
        setMappingApplicationProfileID(profileID, for: button, trigger: trigger)
    }

    func mappingActionSummary(for button: RemoteButton, trigger: ButtonTrigger,
                              configuredAction: ConfiguredButtonAction? = nil,
                              detailed: Bool = false) -> String {
        if trigger != .singleClick && mappingConfiguration(for: button, trigger: .singleClick).action == .directPassthrough {
            return "-"
        }
        let configured = configuredAction ?? mappingConfiguration(for: button, trigger: trigger)
        guard configured.action != .disabled else {
            return localization.text("button_mapping.action.not_set")
        }
        if configured.action == .directPassthrough {
            return button.directPassthroughSummary(using: localization, detailed: detailed)
        }
        if configured.action == .customShortcut, let shortcut = configured.shortcut {
            return shortcut.visualDisplayName(using: localization)
        }
        if configured.action == .toggleTemporaryVoiceShortcut, let shortcut = configured.shortcut {
            if detailed {
                let title = configured.action.displayName(using: localization)
                return "\(title) · \(shortcut.detailedDisplayName(using: localization))"
            }
            return "⇄ \(shortcut.visualDisplayName(using: localization))"
        }
        if configured.action == .openCustomApplication {
            return settings.customApplicationProfile(id: configured.applicationProfileID)?.displayName
                ?? localization.text("custom_application.not_configured")
        }
        if configured.action == .openURL {
            return CustomActionURLPolicy.summaryLabel(for: configured.urlString)
                ?? localization.text("open_url.not_configured")
        }
        if configured.action == .textSnippet {
            return DirectPhrasePolicy.summaryLabel(for: configured.phraseText)
                ?? localization.text("text_snippet.not_configured")
        }
        if detailed {
            return configured.action.detailedDisplayName(using: localization)
        }
        switch configured.action {
        case .arrowUp: return "↑"
        case .arrowDown: return "↓"
        case .arrowLeft: return "←"
        case .arrowRight: return "→"
        case .deleteBackward: return "⌫"
        case .volumeUp: return localization.text("action.system_volume_up_short")
        case .volumeDown: return localization.text("action.system_volume_down_short")
        case .volumeMute: return localization.text("action.system_volume_mute_short")
        case .brightnessUp: return localization.text("action.brightness_up_short")
        case .brightnessDown: return localization.text("action.brightness_down_short")
        default: break
        }
        return configured.action.displayName(using: localization)
    }
}
