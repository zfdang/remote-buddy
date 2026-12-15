import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Accessibility revocation guard")
struct AccessibilityRevocationGuardTests {
    @MainActor
    private func waitUntil(
        timeout: TimeInterval = 1.0,
        pollIntervalNanoseconds: UInt64 = 10_000_000,
        condition: @MainActor () -> Bool
    ) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: pollIntervalNanoseconds)
        }
        return condition()
    }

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

    @Test func shortcutCaptureMonitorReportsAccessibilityRequiredWhenRevoked() {
        let guardCenter = AccessibilityRevocationGuard(observeSystemNotifications: false)
        var trusted = true
        var failures: [ShortcutCaptureStartFailure] = []
        let monitor = ShortcutCaptureMonitor(
            onCapture: { _ in },
            onUnavailable: { failures.append($0) },
            accessibilityTrusted: { trusted },
            modifierIsPressed: { _ in false },
            dispatchCallback: { $0() },
            revocationGuard: guardCenter
        )

        if case .success = monitor.start() {
        } else {
            Issue.record("Expected ShortcutCaptureMonitor.start() to succeed")
        }

        trusted = false
        guardCenter.handleAccessibilityChange(reason: "accessibility_api_notification")
        #expect(failures == [.accessibilityPermissionRequired])

        // Once stopped, subsequent notifications must not report again.
        guardCenter.handleAccessibilityChange(reason: "accessibility_api_notification")
        #expect(failures == [.accessibilityPermissionRequired])
    }

    @Test func shortcutCaptureMonitorReportsTapUnavailableWhenPermissionRemainsGranted() {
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

        // Another app's Accessibility entry changed; tap is released immediately
        // without falsely telling the user Accessibility permission is missing.
        guardCenter.handleAccessibilityChange(reason: "accessibility_api_notification")
        #expect(failures == [.eventTapUnavailable])
    }

    @Test func customCaptureEscapeEventTapStopsImmediatelyOnAccessibilityNotification() {
        let guardCenter = AccessibilityRevocationGuard(observeSystemNotifications: false)
        var releaseCount = 0
        let escapeTap = CustomCaptureEscapeEventTap(
            onEscape: {},
            accessibilityTrusted: { true },
            releasePort: { _, _ in
                releaseCount += 1
                return true
            },
            revocationGuard: guardCenter
        )

        #expect(escapeTap.start())
        #expect(escapeTap.isRunning)
        let releaseCountAfterStart = releaseCount

        guardCenter.handleAccessibilityChange(reason: "accessibility_api_notification")
        #expect(!escapeTap.isRunning)
        #expect(releaseCount == releaseCountAfterStart + 1)

        // Subsequent notifications after stop must not invoke release again.
        guardCenter.handleAccessibilityChange(reason: "accessibility_api_notification")
        #expect(releaseCount == releaseCountAfterStart + 1)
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

    @Test @MainActor func bridgeModelTearsDownAndBlocksRestartWhileCachedPermissionIsStale() async {
        let guardCenter = AccessibilityRevocationGuard(observeSystemNotifications: false)
        var uncachedTrusted = true
        let suppressor = KeyboardEventSuppressor(
            uptime: { 0 },
            permissionsGranted: { uncachedTrusted },
            revocationGuard: guardCenter
        )
        let staleGrantedSnapshot = HIDPermissionSnapshot(
            inputMonitoringGranted: true,
            accessibilityGranted: true,
            postEventAccessGranted: true
        )
        let model = BridgeAppModel(
            settings: AppSettings(defaults: UserDefaults(suiteName: "AccessibilityRevocationGuardTests.revoked.\(UUID().uuidString)")!),
            hidEventSuppressor: suppressor,
            accessibilityRevocationGuard: guardCenter,
            accessibilityTrustedUncachedProvider: { uncachedTrusted },
            permissionSnapshotProvider: {
                // Simulate stale macOS 15 cached true values for AXIsProcessTrusted / CGPreflightPostEventAccess.
                staleGrantedSnapshot
            }
        )
        model.started = true
        model.appliedHIDPermissionSnapshot = staleGrantedSnapshot
        model.accessibilityRecheckDelay = 0.01

        #expect(suppressor.start())
        #expect(suppressor.isRunning)

        uncachedTrusted = false
        guardCenter.handleAccessibilityChange(reason: "accessibility_api_notification")

        // Tap is released synchronously before the async recheck runs.
        #expect(!suppressor.isRunning)

        let revokedApplied = await waitUntil {
            model.accessibilityRevokedByLiveProbe &&
                model.hidStatus.key == "button_mapping.permission.accessibility_required"
        }
        #expect(revokedApplied)
        #expect(!suppressor.isRunning)
        #expect(model.hidMonitoringInterrupted)
        #expect(!model.currentPermissionSnapshot().accessibilityGranted)

        // Subsequent permission refresh with stale cached true values must not restart monitoring.
        model.refreshHIDAfterPermissionChange()
        #expect(!suppressor.isRunning)
        #expect(model.hidMonitors.isEmpty)
        #expect(model.discoveryHIDMonitor == nil)

        // Once Accessibility is genuinely restored, refreshHIDAfterPermissionChange recovers cleanly.
        uncachedTrusted = true
        model.refreshHIDAfterPermissionChange()
        #expect(!model.accessibilityRevokedByLiveProbe)
        #expect(model.currentPermissionSnapshot().accessibilityGranted)
        #expect(suppressor.isRunning)
    }

    @Test @MainActor func bridgeModelRecoversWhenUncachedAccessibilityRemainsGranted() async {
        let guardCenter = AccessibilityRevocationGuard(observeSystemNotifications: false)
        let suppressor = KeyboardEventSuppressor(
            uptime: { 0 },
            permissionsGranted: { true },
            revocationGuard: guardCenter
        )
        let grantedSnapshot = HIDPermissionSnapshot(
            inputMonitoringGranted: true,
            accessibilityGranted: true,
            postEventAccessGranted: true
        )
        let model = BridgeAppModel(
            settings: AppSettings(defaults: UserDefaults(suiteName: "AccessibilityRevocationGuardTests.stillGranted.\(UUID().uuidString)")!),
            hidEventSuppressor: suppressor,
            accessibilityRevocationGuard: guardCenter,
            accessibilityTrustedUncachedProvider: { true },
            permissionSnapshotProvider: { grantedSnapshot }
        )
        model.started = true
        model.appliedHIDPermissionSnapshot = grantedSnapshot
        model.accessibilityRecheckDelay = 0.01

        #expect(suppressor.start())
        #expect(suppressor.isRunning)

        guardCenter.handleAccessibilityChange(reason: "accessibility_api_notification")

        // Tap is released immediately upon notification.
        #expect(!suppressor.isRunning)

        // Because Accessibility is still genuinely granted (e.g. another app was toggled),
        // the delayed recheck restores the suppressor.
        let recovered = await waitUntil { suppressor.isRunning }
        #expect(recovered)
    }
}
