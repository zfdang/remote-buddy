import AppKit
import Combine
import CoreBluetooth
import SwiftUI
import UniformTypeIdentifiers

extension SettingsView {
    var inlinePermissionsSection: some View {
        let keyboardPermissions = KeyboardPermissionSettings.current
        let bluetoothAction = SettingsPageBehavior.permissionAction(
            for: .bluetooth,
            isGranted: bluetoothPermissionState == .granted
        )
        let inputMonitoringAction = SettingsPageBehavior.permissionAction(
            for: .inputMonitoring,
            isGranted: inputMonitoringGranted
        )
        let accessibilityAction = SettingsPageBehavior.permissionAction(
            for: .accessibility,
            isGranted: accessibilityGranted
        )

        return VStack(alignment: .leading, spacing: 0) {
            Text(localization.text("settings.permissions.title"))
                .font(AppTheme.sectionTitleFont)
                .padding(.bottom, 4)

            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 0) {
                ForEach(Array(SetupPermissionKind.displayOrder.enumerated()), id: \.element.id) { index, kind in
                    if index > 0 {
                        Divider()
                            .padding(.leading, AppTheme.leadingIconWidth + 14)
                            .gridCellUnsizedAxes(.horizontal)
                    }
                    switch kind {
                    case .bluetooth:
                        permissionRow(
                            symbol: "antenna.radiowaves.left.and.right",
                            title: localization.text("permission.bluetooth.title"),
                            detail: localization.text("permission.bluetooth.description"),
                            state: bluetoothPermissionState,
                            actionTitle: localization.text("permission.bluetooth.open_settings")
                        ) {
                            performPermissionAction(bluetoothAction) {}
                        }
                    case .accessibility:
                        permissionRow(
                            symbol: "accessibility",
                            title: localization.text(keyboardPermissions.accessibilityTitleKey),
                            detail: localization.text("permission.accessibility.description"),
                            state: accessibilityGranted ? .granted : .pending,
                            actionTitle: localization.text(accessibilityAction.titleKey)
                        ) {
                            performPermissionAction(accessibilityAction) {
                                model.requestAccessibilityPermission()
                            }
                        }
                    case .inputMonitoring:
                        permissionRow(
                            symbol: "keyboard",
                            title: localization.text("permission.input_monitoring.title"),
                            detail: localization.text("permission.input_monitoring.description"),
                            state: inputMonitoringGranted ? .granted : .pending,
                            actionTitle: localization.text(inputMonitoringAction.titleKey)
                        ) {
                            performPermissionAction(inputMonitoringAction) {
                                model.requestInputMonitoringPermission()
                            }
                        }
                    case .postEvent:
                        permissionRow(
                            symbol: "command",
                            title: localization.text("permission.post_event.title"),
                            detail: localization.text(keyboardPermissions.postEventDetailKey(granted: postEventAccessGranted)),
                            state: postEventAccessGranted ? .granted : .pending,
                            actionTitle: localization.text("permission.action.open_settings")
                        ) {
                            if postEventAccessGranted {
                                openSettingsURL(keyboardPermissions.postEventSettingsURL)
                            } else {
                                model.requestPostEventPermission()
                            }
                        }
                    }
                }
            }

            if !postEventAccessGranted && accessibilityGranted && model.canRelaunchApplication &&
               model.runtimePermissionIssue?.isPermissionDesynced != true {
                HStack {
                    Spacer()
                    Button(localization.text("permission.desync.action.restart")) {
                        isPermissionRelaunchConfirmationPresented = true
                    }
                    .compatibilityButtonStyle(.standard)
                }
                .padding(.bottom, 8)
            }

            if let runtimeIssue = model.runtimePermissionIssue, runtimeIssue.isPermissionDesynced {
                Divider().padding(.leading, AppTheme.leadingIconWidth + 14)
                VStack(alignment: .leading, spacing: 8) {
                    Label {
                        let detailKey = model.canRelaunchApplication
                            ? "permission.desync.banner.detail.with_restart"
                            : "permission.desync.banner.detail"
                        Text(localization.text(detailKey))
                            .font(.system(size: 12))
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                    HStack(spacing: 10) {
                        Button(localization.text("permission.desync.action.open_settings")) {
                            openSettingsURL(runtimeIssue.preferredPrivacySettingsURLString)
                        }
                        .compatibilityButtonStyle(.prominent)
                        if model.canRelaunchApplication {
                            Button(localization.text("permission.desync.action.restart")) {
                                isPermissionRelaunchConfirmationPresented = true
                            }
                            .compatibilityButtonStyle(.standard)
                        }
                        Button(localization.text("permission.desync.action.recheck")) {
                            model.recheckRemoteInput()
                        }
                        .compatibilityButtonStyle(.standard)
                    }
                }
                .padding(.vertical, 9)
            }

            if settings.isOnboardingComplete,
               !inputMonitoringGranted || !accessibilityGranted || !postEventAccessGranted {
                Divider().padding(.leading, AppTheme.leadingIconWidth + 14)
                Label(localization.text("permissions.upgrade_identity_help"), systemImage: "arrow.triangle.2.circlepath")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 9)
            }
        }
    }

    var inlineDiagnosticsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: AppTheme.leadingIconWidth)
                VStack(alignment: .leading, spacing: 2) {
                    Text(localization.text("diagnostics.logs.enabled.title"))
                        .font(AppTheme.cardTitleFont)
                    Text(localization.text("diagnostics.logs.enabled.detail"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 16)
                Toggle("", isOn: $settings.diagnosticLoggingEnabled)
                    .labelsHidden()
                    .accessibilityLabel(localization.text("diagnostics.logs.enabled.title"))
                    .toggleStyle(.switch)
            }

            Divider()

            HStack(spacing: 14) {
                Image(systemName: "doc.text")
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: AppTheme.leadingIconWidth)
                VStack(alignment: .leading, spacing: 2) {
                    Text(localization.text("diagnostics.logs.title"))
                        .font(AppTheme.cardTitleFont)
                    Text(localization.text("diagnostics.logs.last_entry"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                HStack(spacing: 8) {
                    Button(localization.text("diagnostics.logs.show_in_finder")) { model.openLogFolder() }
                        .compatibilityButtonStyle(.standard)
                    Button(localization.text("diagnostics.logs.copy_summary")) { copySettingsDiagnosticSummary() }
                        .compatibilityButtonStyle(.standard)
                }
            }

            Text(localization.text("diagnostics.logs.privacy"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
    }

    var inlineNewRemoteProbeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                Image(systemName: "antenna.radiowaves.left.and.right")
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: AppTheme.leadingIconWidth)
                VStack(alignment: .leading, spacing: 2) {
                    Text(localization.text("new_remote_probe.section.heading"))
                        .font(AppTheme.cardTitleFont)
                    Text(localization.text("new_remote_probe.section.detail"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 16)
                Button(localization.text("new_remote_probe.section.action")) {
                    isNewRemoteProbePresented = true
                }
                .compatibilityButtonStyle(.standard)
            }

            Text(localization.text("new_remote_probe.section.privacy"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
        .sheet(isPresented: $isNewRemoteProbePresented) {
            NewRemoteProbeWizardView(model: model)
                .environmentObject(localization)
        }
    }
}
