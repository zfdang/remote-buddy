import AppKit
import Combine
import CoreBluetooth
import SwiftUI
import UniformTypeIdentifiers

extension SettingsView {
    var bluetoothPermissionState: PermissionVisualState {
        bluetoothAuthorization == .allowedAlways ? .granted : .pending
    }

    func refreshPermissionStates(trigger: SettingsPermissionRefreshTrigger = .initialAppear) {
        let nextBluetoothAuthorization = permissionOverrides?.bluetooth ?? CBManager.authorization
        if bluetoothAuthorization != nextBluetoothAuthorization {
            bluetoothAuthorization = nextBluetoothAuthorization
        }
        let permissionSnapshot = model.currentPermissionSnapshot()
        let nextInputMonitoringGranted = permissionOverrides?.inputMonitoring ?? permissionSnapshot.inputMonitoringGranted
        if inputMonitoringGranted != nextInputMonitoringGranted {
            inputMonitoringGranted = nextInputMonitoringGranted
        }
        let nextAccessibilityGranted = permissionOverrides?.accessibility ?? permissionSnapshot.accessibilityGranted
        if accessibilityGranted != nextAccessibilityGranted {
            accessibilityGranted = nextAccessibilityGranted
        }
        let nextPostEventAccessGranted = permissionOverrides?.postEventAccess ?? permissionSnapshot.postEventAccessGranted
        if postEventAccessGranted != nextPostEventAccessGranted {
            postEventAccessGranted = nextPostEventAccessGranted
        }
        if permissionOverrides == nil {
            if showsPermissionStatus {
                let restartHelperIfDenied = trigger.allowsHIDHelperRestartIfDenied &&
                    (selectedSection == .general || selectedSection == .permissions)
                model.refreshHIDHelperStatus(restartIfDenied: restartHelperIfDenied)
            }
            if trigger.includesIntegrationAvailability {
                let nextIntegrationAvailability = model.voiceToolAvailabilityChecker(settings.onboardingVoiceTool)
                if integrationToolAvailability != nextIntegrationAvailability {
                    integrationToolAvailability = nextIntegrationAvailability
                }
            }
            model.refreshRuntimePermissionDiagnosis(
                trigger: "settings_permission_refresh",
                bluetoothGranted: nextBluetoothAuthorization == .allowedAlways
            )
        }
    }
}
