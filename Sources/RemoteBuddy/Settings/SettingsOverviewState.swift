import Foundation

/// Current prerequisites, independent of onboarding completion or an idle audio engine.
struct SettingsOverviewState: Equatable {
    let missingRequirementKeys: [String]
    let connectedRemoteNames: [String]
    let remoteConnectionStates: [UUID: RemoteConnectionDisplayState]
    let remoteOverviewStatus: RemoteConnectionDisplayState
    let integrationTool: OnboardingVoiceTool
    let integrationAvailability: OnboardingVoiceToolAvailability

    var permissionsReady: Bool { missingRequirementKeys.isEmpty }
    var remoteReady: Bool { remoteOverviewStatus == .connected }
    var integrationMissing: Bool {
        integrationTool != .unselected && integrationAvailability == .notInstalled
    }
    var integrationReady: Bool {
        integrationTool != .unselected && !integrationMissing
    }

    init(bluetoothGranted: Bool, inputMonitoringGranted: Bool, accessibilityGranted: Bool,
         postEventAccessGranted: Bool,
         hidHelperReady: Bool,
         audioDevices: [AudioDeviceInfo], profiles: [RemoteDeviceProfile], connectedIDs: Set<UUID>,
         remoteConnectionStates: [UUID: RemoteConnectionDisplayState] = [:],
         integrationTool: OnboardingVoiceTool,
         integrationAvailability: OnboardingVoiceToolAvailability = .available,
         remoteName: (RemoteDeviceProfile) -> String) {
        var missing: [String] = []
        if !bluetoothGranted { missing.append("permission.bluetooth.title") }
        if !inputMonitoringGranted { missing.append("permission.input_monitoring.title") }
        if !accessibilityGranted { missing.append(KeyboardPermissionSettings.current.accessibilityTitleKey) }
        if !postEventAccessGranted { missing.append("permission.post_event.title") }
        if !hidHelperReady { missing.append("onboarding.side.hid_helper") }
        if !audioDevices.contains(where: {
            OnboardingAudioSelectionPolicy.isSupportedDevice(uid: $0.uid, name: $0.name)
        }) { missing.append("settings.driver.title") }
        missingRequirementKeys = missing
        let connectedNames = profiles.filter { connectedIDs.contains($0.id) }.map(remoteName)
        connectedRemoteNames = connectedNames
        self.remoteConnectionStates = remoteConnectionStates
        if !connectedNames.isEmpty {
            remoteOverviewStatus = .connected
        } else {
            let states = profiles.map { remoteConnectionStates[$0.id] ?? .disconnected }
            if states.contains(.connectionFailed) {
                remoteOverviewStatus = .connectionFailed
            } else if states.contains(.connecting) {
                remoteOverviewStatus = .connecting
            } else if states.contains(.waitingForWake) {
                remoteOverviewStatus = .waitingForWake
            } else if states.contains(.sleeping) {
                remoteOverviewStatus = .sleeping
            } else {
                remoteOverviewStatus = .disconnected
            }
        }
        self.integrationTool = integrationTool
        self.integrationAvailability = integrationAvailability
    }

    @MainActor func remoteSummary(using localization: LocalizationStore) -> String {
        switch remoteOverviewStatus {
        case .connected:
            return Self.localizedList(connectedRemoteNames, locale: localization.locale)
        case .connecting:
            return localization.text("settings.overview.remote_connecting")
        case .waitingForWake:
            return localization.text("settings.overview.remote_waiting_for_wake")
        case .sleeping:
            return localization.text("settings.overview.remote_sleeping")
        case .connectionFailed:
            return localization.text("settings.overview.remote_connection_failed")
        case .disconnected:
            return localization.text("settings.overview.disconnected")
        }
    }

    @MainActor func integrationSummary(using localization: LocalizationStore) -> String {
        guard integrationTool != .unselected else {
            return localization.text("settings.overview.not_configured")
        }
        if integrationMissing {
            return LocalizedMessage("settings.overview.integration_unavailable", arguments: [
                localization.text(integrationTool.titleKey)
            ]).text(using: localization)
        }
        return localization.text(integrationTool.titleKey)
    }

    @MainActor func permissionsSummary(using localization: LocalizationStore) -> String {
        guard !permissionsReady else { return localization.text("settings.overview.ready") }
        return LocalizedMessage("settings.overview.missing_requirements", arguments: [
            Self.localizedList(missingRequirementKeys.map { localization.text($0) }, locale: localization.locale)
        ]).text(using: localization)
    }

    static func localizedList(_ values: [String], locale: Locale) -> String {
        let formatter = ListFormatter()
        formatter.locale = locale
        return formatter.string(from: values) ?? values.joined(separator: ", ")
    }

}
