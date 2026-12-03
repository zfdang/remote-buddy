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
        let nextInputMonitoringGranted = permissionOverrides?.inputMonitoring ?? HIDRemoteMonitor.isInputMonitoringGranted
        if inputMonitoringGranted != nextInputMonitoringGranted {
            inputMonitoringGranted = nextInputMonitoringGranted
        }
        let nextAccessibilityGranted = permissionOverrides?.accessibility ?? KeyboardInjector.isAccessibilityTrusted
        if accessibilityGranted != nextAccessibilityGranted {
            accessibilityGranted = nextAccessibilityGranted
        }
        let nextPostEventAccessGranted = permissionOverrides?.postEventAccess ?? KeyboardInjector.isPostEventAccessGranted
        if postEventAccessGranted != nextPostEventAccessGranted {
            postEventAccessGranted = nextPostEventAccessGranted
        }
        if permissionOverrides == nil {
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
