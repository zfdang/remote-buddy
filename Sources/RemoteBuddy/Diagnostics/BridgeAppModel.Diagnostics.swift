import AppKit
import AVFoundation
import Combine
import CoreAudio
import CoreBluetooth
import Foundation

extension BridgeAppModel {
    @MainActor func openLogFolder() {
        let logger = AppLogger.shared
        logger.write("LOGS opened_by_user")
        logger.flush()
        if FileManager.default.fileExists(atPath: logger.logURL.path) {
            NSWorkspace.shared.activateFileViewerSelecting([logger.logURL])
        } else if FileManager.default.fileExists(atPath: logger.logDirectoryURL.path) {
            NSWorkspace.shared.open(logger.logDirectoryURL)
        } else {
            let localization = LocalizationStore(settings: settings)
            let alert = NSAlert()
            if !settings.diagnosticLoggingEnabled {
                alert.messageText = localization.text("diagnostics.logs.disabled_empty")
                alert.informativeText = localization.text("diagnostics.logs.disabled_empty.detail")
            } else {
                alert.messageText = localization.text("diagnostics.logs.open_failed")
                alert.informativeText = localization.text("diagnostics.logs.open_failed.detail")
            }
            alert.runModal()
        }
    }

    func openPrivacyPane(_ pane: String) {
        guard let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?\(pane)"
        ) else { return }
        guard NSWorkspace.shared.open(url) else {
            PermissionDragHelperController.shared.close(reason: "open_settings_failed")
            return
        }
        if let helperPane = PermissionDragHelperPane(privacyPane: pane) {
            let source: PermissionDragHelperSource = settings.isOnboardingComplete
                ? .settings
                : .onboarding
            PermissionDragHelperController.shared.present(
                pane: helperPane,
                source: source,
                settings: settings,
                onPermissionGranted: { [weak self] in
                    self?.refreshHIDAfterPermissionChange()
                }
            )
        } else {
            PermissionDragHelperController.shared.close(reason: "switched_to_other_pane")
        }
    }
}

extension BridgeAppModel {
    func optionalDiagnosticBool(_ value: Bool?) -> String {
        value.map(String.init) ?? "unknown"
    }

    func elapsedMilliseconds(since uptime: TimeInterval) -> Int {
        max(0, Int((ProcessInfo.processInfo.systemUptime - uptime) * 1_000))
    }
}
