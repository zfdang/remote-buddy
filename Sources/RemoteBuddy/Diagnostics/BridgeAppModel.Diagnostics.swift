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
        if pane == "Privacy_Accessibility" {
            releaseEventTapsBeforeOpeningAccessibilitySettings()
        }
        guard let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?\(pane)"
        ) else { return }
        let source: PermissionDragHelperSource = settings.isOnboardingComplete
            ? .settings
            : .onboarding
        PermissionDragHelperController.openSystemSettings(
            url: url,
            source: source,
            settings: settings,
            onPermissionGranted: { [weak self] in
                self?.refreshHIDAfterPermissionChange()
            }
        )
    }

    func releaseEventTapsBeforeOpeningAccessibilitySettings() {
        hidMonitoringInterrupted = true
        if customIntegrationCaptureCoordinator.isCapturing {
            customIntegrationCaptureCoordinator.cancelCapture()
        }
        accessibilityRevocationGuard.releaseAllActiveTaps(reason: "opening_accessibility_settings")
    }

    func handleAccessibilityChangeNotification(reason: String) {
        // Active CGEventTaps have already been invalidated synchronously by
        // AccessibilityRevocationGuard. Defer full teardown (and capture cancellation)
        // until the uncached probe confirms Remote Buddy itself lost permission so
        // unrelated Accessibility changes for other apps avoid unnecessary disruption.
        hidMonitoringInterrupted = true
        accessibilityRecheckGeneration &+= 1
        accessibilityRecheckWorkItem?.cancel()
        let generation = accessibilityRecheckGeneration
        let workItem = DispatchWorkItem { [weak self] in
            guard let self, self.accessibilityRecheckGeneration == generation else { return }
            self.accessibilityRecheckWorkItem = nil
            guard self.started, !self.audio.suspensionState.suspendsHIDMonitoring else { return }
            if self.accessibilityTrustedUncachedProvider() {
                self.accessibilityRevokedByLiveProbe = false
                let monitors = Array(self.hidMonitors.values) + (self.discoveryHIDMonitor.map { [$0] } ?? [])
                if !monitors.isEmpty, monitors.allSatisfy({ $0.isMonitoring }) {
                    if self.hidEventSuppressor.start() {
                        self.hidMonitoringInterrupted = false
                        return
                    }
                }
                self.refreshHIDAfterPermissionChange()
            } else {
                self.accessibilityRevokedByLiveProbe = true
                if self.customIntegrationCaptureCoordinator.isCapturing {
                    self.customIntegrationCaptureCoordinator.cancelCapture()
                }
                self.stopHIDMonitors()
                self.appliedHIDPermissionSnapshot = self.currentPermissionSnapshot()
                self.hidStatus = LocalizedMessage("button_mapping.permission.accessibility_required")
                self.refreshRuntimePermissionDiagnosis(trigger: "accessibility_revoked")
                AppLogger.shared.write("HID TEARDOWN reason=\(reason)_revoked")
            }
        }
        accessibilityRecheckWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + accessibilityRecheckDelay, execute: workItem)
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
