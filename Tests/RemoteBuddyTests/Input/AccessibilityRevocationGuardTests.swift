import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Accessibility revocation guard")
struct AccessibilityRevocationGuardTests {
    @Test func suppressorStopsImmediatelyOnAccessibilityNotificationAndUnregistersOnStop() {
        let guardCenter = AccessibilityRevocationGuard(observeSystemNotifications: false)
        var stopCount = 0
        var enabled = false
        let suppressor = KeyboardEventSuppressor(
            uptime: { 0 },
            permissionsGranted: { true },
            tapOperations: .init(
                start: {
                    enabled = true
                    return true
                },
                stop: {
                    if enabled { stopCount += 1 }
                    enabled = false
                },
                isEnabled: { enabled }
            ),
            revocationGuard: guardCenter
        )

        #expect(suppressor.start())
        #expect(suppressor.isRunning)

        guardCenter.handleAccessibilityChange(reason: "accessibility_api_notification")
        #expect(!suppressor.isRunning)
        #expect(stopCount == 1)

        // Firing again after stop must not invoke stop a second time.
        guardCenter.handleAccessibilityChange(reason: "accessibility_api_notification")
        #expect(stopCount == 1)
    }

    @Test func shortcutCaptureMonitorStopsAndReportsUnavailableOnAccessibilityNotification() {
        let guardCenter = AccessibilityRevocationGuard(observeSystemNotifications: false)
        var failures: [ShortcutCaptureStartFailure] = []
        let monitor = ShortcutCaptureMonitor(
            onCapture: { _ in },
            onUnavailable: { failures.append($0) },
            accessibilityTrusted: { true },
            modifierIsPressed: { _ in false },
            dispatchCallback: { $0() },
            revocationGuard: guardCenter
        )

        if case .success = monitor.start() {
        } else {
            Issue.record("Expected ShortcutCaptureMonitor.start() to succeed")
        }

        guardCenter.handleAccessibilityChange(reason: "accessibility_api_notification")
        #expect(failures == [.accessibilityPermissionRequired])

        // Once stopped, subsequent notifications must not report again.
        guardCenter.handleAccessibilityChange(reason: "accessibility_api_notification")
        #expect(failures == [.accessibilityPermissionRequired])
    }

    @Test @MainActor func bridgeModelReleasesTapsBeforeOpeningAccessibilitySettings() {
        let guardCenter = AccessibilityRevocationGuard(observeSystemNotifications: false)
        let suppressor = KeyboardEventSuppressor(
            uptime: { 0 },
            permissionsGranted: { true },
            revocationGuard: guardCenter
        )
        let model = BridgeAppModel(
            settings: AppSettings(defaults: UserDefaults(suiteName: "AccessibilityRevocationGuardTests.openSettings.\(UUID().uuidString)")!),
            hidEventSuppressor: suppressor,
            accessibilityRevocationGuard: guardCenter,
            accessibilityTrustedUncachedProvider: { true },
            permissionSnapshotProvider: {
                HIDPermissionSnapshot(
                    inputMonitoringGranted: true,
                    accessibilityGranted: true,
                    postEventAccessGranted: true
                )
            }
        )

        #expect(suppressor.start())
        #expect(suppressor.isRunning)
        model.hidMonitoringInterrupted = false

        model.releaseEventTapsBeforeOpeningAccessibilitySettings()

        #expect(!suppressor.isRunning)
        #expect(model.hidMonitoringInterrupted)
    }

    @Test @MainActor func bridgeModelTearsDownWhenUncachedAccessibilityProbeIsRevoked() async {
        let guardCenter = AccessibilityRevocationGuard(observeSystemNotifications: false)
        var uncachedTrusted = true
        let suppressor = KeyboardEventSuppressor(
            uptime: { 0 },
            permissionsGranted: { uncachedTrusted },
            revocationGuard: guardCenter
        )
        let model = BridgeAppModel(
            settings: AppSettings(defaults: UserDefaults(suiteName: "AccessibilityRevocationGuardTests.revoked.\(UUID().uuidString)")!),
            hidEventSuppressor: suppressor,
            accessibilityRevocationGuard: guardCenter,
            accessibilityTrustedUncachedProvider: { uncachedTrusted },
            permissionSnapshotProvider: {
                // Simulate stale macOS 15 cached true values for AXIsProcessTrusted / CGPreflightPostEventAccess.
                HIDPermissionSnapshot(
                    inputMonitoringGranted: true,
                    accessibilityGranted: true,
                    postEventAccessGranted: true
                )
            }
        )
        model.started = true
        model.accessibilityRecheckDelay = 0.02

        #expect(suppressor.start())
        #expect(suppressor.isRunning)

        uncachedTrusted = false
        guardCenter.handleAccessibilityChange(reason: "accessibility_api_notification")

        // Tap is released synchronously before the async recheck runs.
        #expect(!suppressor.isRunning)

        try? await Task.sleep(nanoseconds: 80_000_000)

        #expect(!suppressor.isRunning)
        #expect(model.hidMonitoringInterrupted)
        #expect(model.hidStatus.key == "button_mapping.permission.accessibility_required")
    }

    @Test @MainActor func bridgeModelRecoversWhenUncachedAccessibilityRemainsGranted() async {
        let guardCenter = AccessibilityRevocationGuard(observeSystemNotifications: false)
        let suppressor = KeyboardEventSuppressor(
            uptime: { 0 },
            permissionsGranted: { true },
            revocationGuard: guardCenter
        )
        let model = BridgeAppModel(
            settings: AppSettings(defaults: UserDefaults(suiteName: "AccessibilityRevocationGuardTests.stillGranted.\(UUID().uuidString)")!),
            hidEventSuppressor: suppressor,
            accessibilityRevocationGuard: guardCenter,
            accessibilityTrustedUncachedProvider: { true },
            permissionSnapshotProvider: {
                HIDPermissionSnapshot(
                    inputMonitoringGranted: true,
                    accessibilityGranted: true,
                    postEventAccessGranted: true
                )
            }
        )
        model.started = true
        model.accessibilityRecheckDelay = 0.02

        #expect(suppressor.start())
        #expect(suppressor.isRunning)

        guardCenter.handleAccessibilityChange(reason: "accessibility_api_notification")

        // Tap is released immediately upon notification.
        #expect(!suppressor.isRunning)

        // Because Accessibility is still genuinely granted (e.g. another app was toggled),
        // the delayed recheck restores the suppressor.
        try? await Task.sleep(nanoseconds: 80_000_000)

        #expect(suppressor.isRunning)
    }
}
