import AppKit
import Combine
import CoreBluetooth
import SwiftUI

extension OnboardingView {
    struct SetupPermissionRow: Identifiable {
        let id: String
        let icon: String
        let titleKey: String
        let detailKey: String
        let granted: Bool
        let action: () -> Void
    }

    var setupPermissionRows: [SetupPermissionRow] {
        let keyboardPermissions = KeyboardPermissionSettings.current
        return SetupPermissionKind.displayOrder.map { kind in
            switch kind {
            case .bluetooth:
                SetupPermissionRow(id: "permission.bluetooth", icon: "antenna.radiowaves.left.and.right",
                    titleKey: "permission.bluetooth.title", detailKey: "permission.bluetooth.description",
                    granted: bluetoothAuthorization == .allowedAlways, action: requestBluetoothPermission)
            case .accessibility:
                SetupPermissionRow(id: "permission.accessibility", icon: "accessibility",
                    titleKey: keyboardPermissions.accessibilityTitleKey,
                    detailKey: "permission.accessibility.description",
                    granted: accessibilityGranted, action: requestAccessibilityPermission)
            case .inputMonitoring:
                SetupPermissionRow(id: "permission.input-monitoring", icon: "keyboard",
                    titleKey: "permission.input_monitoring.title",
                    detailKey: "permission.input_monitoring.description",
                    granted: inputMonitoringGranted, action: requestInputMonitoringPermission)
            case .postEvent:
                SetupPermissionRow(id: "permission.post-event", icon: "command",
                    titleKey: "permission.post_event.title",
                    detailKey: keyboardPermissions.postEventDetailKey(granted: postEventAccessGranted),
                    granted: postEventAccessGranted, action: requestPostEventPermission)
            }
        }
    }

    var permissionsContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            let needsMicrophone = settings.onboardingPurpose.requiresMicrophoneSetup
            onboardingTitle(
                needsMicrophone ? "onboarding.permissions.title" : "onboarding.side.permissions_only",
                faqID: "permissions.faq",
                faqTitleKey: "onboarding.permissions.faq_link",
                faqDestination: AppLinks.permissionsFAQ(for: localization.locale)
            )
            Text(verbatim: localization.text(needsMicrophone
                ? "onboarding.permissions.detail" : "onboarding.permissions.detail.permissions_only"))
                .font(.system(size: 14))
                .foregroundStyle(.secondary)

            VStack(spacing: 10) {
                ForEach(setupPermissionRows) { row in
                    permissionRow(id: row.id, icon: row.icon, titleKey: row.titleKey,
                        detailKey: row.detailKey, granted: row.granted, action: row.action)
                    if row.id == "permission.post-event",
                       Self.shouldOfferInlinePostEventRestart(
                        keyboardPermissions: KeyboardPermissionSettings.current,
                        accessibilityGranted: accessibilityGranted,
                        postEventAccessGranted: postEventAccessGranted,
                        canOfferPermissionRelaunch: canOfferPermissionRelaunch,
                        hasRequestedPostEventPermission: hasRequestedPostEventPermission
                       ) {
                        HStack {
                            onboardingActionButton(id: "permission.post-event.restart") {
                                isPermissionRelaunchConfirmationPresented = true
                            } label: {
                                Text(localization.text("permission.desync.action.restart"))
                            }
                            .buttonStyle(.bordered)
                            Spacer(minLength: 0)
                        }
                    }
                }
                hidHelperSetupContent
            }
            if needsMicrophone {
                microphoneSetupContent
            }

        }
    }

    private var hidHelperStatusKey: String {
        if let override = permissionOverrides?.hidHelperReady {
            return override ? "settings.hid_helper.ready" : "settings.hid_helper.needs_input_monitoring"
        }
        switch model.hidHelperStatus {
        case .unknown:
            return "settings.hid_helper.checking"
        case .ready:
            return "settings.hid_helper.ready"
        case .needsInputMonitoring:
            return "settings.hid_helper.needs_input_monitoring"
        case .notInstalled:
            return "settings.hid_helper.not_installed"
        case .unsignedBuild:
            return "settings.hid_helper.unsigned_build"
        case .protocolMismatch:
            return "settings.hid_helper.version_mismatch"
        case .unreachable:
            return "settings.hid_helper.unreachable"
        }
    }

    private var hidHelperNeedsInputMonitoringUI: Bool {
        if permissionOverrides?.hidHelperReady == false {
            return true
        }
        if case .needsInputMonitoring = model.hidHelperStatus {
            return true
        }
        return false
    }

    private var hidHelperNeedsInstallerUI: Bool {
        guard permissionOverrides?.hidHelperReady == nil else { return false }
        switch model.hidHelperStatus {
        case .notInstalled, .protocolMismatch:
            return true
        case .unknown, .unsignedBuild, .unreachable, .needsInputMonitoring, .ready:
            return false
        }
    }

    var hidHelperSetupContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            permissionRow(
                id: "permission.hid-helper",
                icon: "keyboard.badge.ellipsis",
                titleKey: "settings.hid_helper.title",
                detailKey: hidHelperStatusKey,
                granted: hidHelperReady,
                action: handleHIDHelperRowAction
            )
            if !hidHelperReady {
                if hidHelperNeedsInputMonitoringUI {
                    Text(localization.text("settings.hid_helper.drag_help"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 10) {
                        Button(localization.text("settings.hid_helper.open_input_monitoring")) {
                            openHIDHelperInputMonitoringSettings()
                        }
                        .compatibilityButtonStyle(.standard)
                        Button(localization.text("settings.hid_helper.refresh")) {
                            model.refreshHIDHelperStatus(restartIfDenied: true, forceRestart: true)
                        }
                        .compatibilityButtonStyle(.standard)
                    }
                    HIDHelperAuthorizationHelp()
                } else if hidHelperNeedsInstallerUI {
                    HStack(spacing: 10) {
                        Button(localization.text("settings.hid_helper.download_installer")) {
                            openOnboardingURL(AppLinks.downloads(for: localization.locale))
                        }
                        .compatibilityButtonStyle(.standard)
                        Button(localization.text("settings.hid_helper.refresh")) {
                            model.refreshHIDHelperStatus(restartIfDenied: true, forceRestart: true)
                        }
                        .compatibilityButtonStyle(.standard)
                    }
                } else {
                    HStack(spacing: 10) {
                        Button(localization.text("settings.hid_helper.refresh")) {
                            model.refreshHIDHelperStatus(restartIfDenied: true, forceRestart: true)
                        }
                        .compatibilityButtonStyle(.standard)
                    }
                }
            }
        }
    }

    private func handleHIDHelperRowAction() {
        if hidHelperNeedsInstallerUI {
            openOnboardingURL(AppLinks.downloads(for: localization.locale))
        } else if hidHelperNeedsInputMonitoringUI {
            openHIDHelperInputMonitoringSettings()
        } else if hidHelperReady {
            guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") else {
                return
            }
            if let interactionProbe {
                interactionProbe.recordOpenedURL(url)
            } else {
                NSWorkspace.shared.open(url)
            }
        } else {
            model.refreshHIDHelperStatus(restartIfDenied: true, forceRestart: true)
        }
    }

    func openHIDHelperInputMonitoringSettings() {
        guard interactionProbe == nil else {
            interactionProbe?.recordOpenedURL(
                URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!
            )
            return
        }
        _ = PermissionDragHelperController.openSystemSettingsForHIDHelper(
            source: .onboarding,
            settings: settings,
            onPermissionGranted: { [weak model] in
                model?.refreshHIDHelperStatus(restartIfDenied: false)
            }
        )
    }

    func refreshPermissionStates(restartHelperIfDenied: Bool = false) {
        let snapshot = permissionOverrides == nil ? model.currentPermissionSnapshot() : nil
        let bluetooth = permissionOverrides?.bluetooth ?? CBManager.authorization
        let input = permissionOverrides?.inputMonitoring ?? snapshot?.inputMonitoringGranted ?? HIDRemoteMonitor.isInputMonitoringGranted
        let accessibility = permissionOverrides?.accessibility ?? snapshot?.accessibilityGranted ?? AccessibilityRevocationGuard.isAccessibilityTrustedUncached()
        if permissionOverrides == nil { BluetoothPermissionPrompt.authorizationDidChange(bluetooth) }
        if bluetoothAuthorization != bluetooth { bluetoothAuthorization = bluetooth }
        if inputMonitoringGranted != input { inputMonitoringGranted = input }
        if accessibilityGranted != accessibility { accessibilityGranted = accessibility }
        let postEvent = permissionOverrides?.postEventAccess ?? snapshot?.postEventAccessGranted ?? KeyboardInjector.isPostEventAccessGranted
        if postEventAccessGranted != postEvent { postEventAccessGranted = postEvent }
        if permissionOverrides == nil {
            model.refreshHIDHelperStatus(restartIfDenied: restartHelperIfDenied && settings.onboardingStep == .permissions)
            model.refreshRuntimePermissionDiagnosis(
                trigger: "onboarding_permission_refresh",
                bluetoothGranted: bluetooth == .allowedAlways
            )
        }
    }

    func refreshSecureInputState() {
        guard OnboardingSecureInputPolicy.shouldMonitor(
            step: settings.onboardingStep,
            source: settings.onboardingControlSource
        ) else {
            if secureInputActive != nil { secureInputActive = nil }
            if secureInputWaitStartedAtUptime != nil { secureInputWaitStartedAtUptime = nil }
            if lastLoggedSecureInputState != nil { lastLoggedSecureInputState = nil }
            return
        }

        let active = SecureInputMonitor.isEnabled()
        if secureInputActive != active { secureInputActive = active }
        if lastLoggedSecureInputState != active {
            AppLogger.shared.write(
                "ONBOARDING SECURE_INPUT phase=state_changed active=\(active)"
            )
            lastLoggedSecureInputState = active
        }

        let currentStepHasObservedButton = settings.onboardingStep == .controls
            ? !testedControlButtons.isEmpty
            : !observedRemoteButtons.isEmpty
        if selectedControlConnected && !currentStepHasObservedButton {
            if secureInputWaitStartedAtUptime == nil {
                secureInputWaitStartedAtUptime = ProcessInfo.processInfo.systemUptime
            }
        } else if secureInputWaitStartedAtUptime != nil {
            secureInputWaitStartedAtUptime = nil
        }
    }

    func recheckSecureInput() {
        AppLogger.shared.write("ONBOARDING SECURE_INPUT phase=recovery_requested")
        secureInputWaitStartedAtUptime = ProcessInfo.processInfo.systemUptime
        switch settings.onboardingControlSource {
        case .xiaomiRemote:
            model.applyHIDSettings()
        case .t1Remote, .g10sProBT, .chromecastRemote, .googleStreamerRemote, .onnVoiceRemote:
            prepareSelectedControlConnection()
        case .unselected:
            break
        }
        secureInputRecovery = .init(step: settings.onboardingStep, source: settings.onboardingControlSource)
    }

    func completeSecureInputRecovery(_ request: OnboardingSecureInputRecoveryRequest) async {
        do { try await Task.sleep(for: .milliseconds(250)) }
        catch { return }
        guard !Task.isCancelled, secureInputRecovery == request,
              request.matches(step: settings.onboardingStep, source: settings.onboardingControlSource)
        else { return }

        refreshSecureInputState()
        let buttonReceived = request.step == .controls ? !testedControlButtons.isEmpty : !observedRemoteButtons.isEmpty
        let result = buttonReceived ? "button_received" : (shouldShowSecureInputWarning ? "retry_required" : "unknown")
        AppLogger.shared.write("ONBOARDING SECURE_INPUT phase=recovery_completed result=\(result)")
        secureInputRecovery = nil
    }

    func requestBluetoothPermission() {
        guard interactionProbe == nil else { return }
        if bluetoothAuthorization == .allowedAlways {
            openBluetoothPrivacySettings()
            return
        }

        // Discovery stays off until the device step, so on a fresh install no
        // central manager exists yet and macOS never shows the Bluetooth prompt.
        if bluetoothAuthorization == .notDetermined {
            BluetoothPermissionPrompt.request()
        }
        model.reconnect(trigger: .passiveRecovery)
        if bluetoothAuthorization == .denied || bluetoothAuthorization == .restricted {
            openBluetoothPrivacySettings()
        }
    }

    func requestInputMonitoringPermission() {
        guard interactionProbe == nil else { return }
        model.requestInputMonitoringPermission()
    }

    func requestAccessibilityPermission() {
        guard interactionProbe == nil else { return }
        model.requestAccessibilityPermission()
    }

    static func shouldOfferInlinePostEventRestart(
        keyboardPermissions: KeyboardPermissionSettings,
        accessibilityGranted: Bool,
        postEventAccessGranted: Bool,
        canOfferPermissionRelaunch: Bool,
        hasRequestedPostEventPermission: Bool
    ) -> Bool {
        guard !postEventAccessGranted, accessibilityGranted, canOfferPermissionRelaunch else {
            return false
        }
        if keyboardPermissions == .split {
            return hasRequestedPostEventPermission
        }
        return true
    }

    private func requestPostEventPermission() {
        hasRequestedPostEventPermission = true
        if interactionProbe != nil || postEventAccessGranted {
            openPrivacySecuritySettings(urlString: KeyboardPermissionSettings.current.postEventSettingsURL)
        } else {
            model.requestPostEventPermission()
        }
    }

    private func openBluetoothPrivacySettings() {
        guard let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth"
        ) else { return }
        openOnboardingURL(url)
    }

    func openPrivacySecuritySettings(
        urlString: String = "x-apple.systempreferences:com.apple.preference.security?Privacy"
    ) {
        guard let url = URL(string: urlString) else { return }
        openOnboardingURL(url)
    }

    func openBluetoothSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings") else {
            return
        }
        openOnboardingURL(url)
    }

    func openKeyboardSettings() {
        guard let url = URL(
            string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension"
        ) else { return }
        openOnboardingURL(url)
    }

    func openOnboardingURL(_ url: URL) {
        if let interactionProbe {
            interactionProbe.recordOpenedURL(url)
            return
        }
        if PermissionDragHelperPane(settingsURLString: url.absoluteString) == .accessibility {
            model.releaseEventTapsBeforeOpeningAccessibilitySettings()
        }
        PermissionDragHelperController.openSystemSettings(
            url: url,
            source: .onboarding,
            settings: settings,
            onPermissionGranted: { [weak model] in
                model?.refreshHIDAfterPermissionChange()
            }
        )
    }
}

/// Creates a manager without scanning and releases it when authorization resolves.
@MainActor
final class BluetoothPermissionPrompt: NSObject, @preconcurrency CBCentralManagerDelegate {
    private static let shared = BluetoothPermissionPrompt()
    private var manager: CBCentralManager?

    nonisolated static func awaitsDecision(_ authorization: CBManagerAuthorization) -> Bool {
        authorization == .notDetermined
    }

    static func request() {
        guard shared.manager == nil, awaitsDecision(CBManager.authorization) else { return }
        shared.manager = CBCentralManager(delegate: shared, queue: .main,
            options: [CBCentralManagerOptionShowPowerAlertKey: false])
    }

    static func authorizationDidChange(_ authorization: CBManagerAuthorization) {
        guard !awaitsDecision(authorization) else { return }
        shared.manager?.delegate = nil
        shared.manager = nil
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        Self.authorizationDidChange(CBManager.authorization)
    }
}
