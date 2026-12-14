import AppKit
import Combine
import CoreBluetooth
import SwiftUI
import UniformTypeIdentifiers

extension SettingsView {
    func permissionRow(
        symbol: String,
        title: String,
        detail: String,
        state: PermissionVisualState,
        actionTitle: String,
        action: @escaping () -> Void
    ) -> some View {
        GridRow {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: AppTheme.leadingIconWidth)

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(AppTheme.cardTitleFont)
                    Text(detail)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 8)

            HStack(spacing: 7) {
                Circle()
                    .fill(state.tint)
                    .frame(width: 8, height: 8)
                Text(state.title(using: localization))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .gridColumnAlignment(.leading)

            Button(actionTitle, action: action)
                .compatibilityButtonStyle(.standard)
                .fixedSize(horizontal: true, vertical: false)
                .gridColumnAlignment(.trailing)
        }
    }

    func openSettingsURL(_ string: String) {
        guard let url = URL(string: string) else { return }
        guard NSWorkspace.shared.open(url) else {
            PermissionDragHelperController.shared.close(reason: "open_settings_failed")
            return
        }
        if let helperPane = PermissionDragHelperPane(settingsURLString: string) {
            let source: PermissionDragHelperSource = settings.isOnboardingComplete
                ? .settings
                : .onboarding
            PermissionDragHelperController.shared.present(
                pane: helperPane,
                source: source,
                settings: settings,
                onPermissionGranted: { [weak model] in
                    model?.refreshHIDAfterPermissionChange()
                }
            )
        } else {
            PermissionDragHelperController.shared.close(reason: "switched_to_other_pane")
        }
    }

    func performPermissionAction(
        _ action: SettingsPermissionAction,
        requestPermission: () -> Void
    ) {
        SettingsPageBehavior.perform(
            action,
            requestPermission: requestPermission,
            openSystemSettings: openSettingsURL
        )
    }

    func copySettingsDiagnosticSummary() {
        let appBuild = (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "unknown"
        let logger = AppLogger.shared
        let snapshot = SettingsDiagnosticSnapshot.capture(
            appVersion: currentVersion,
            appBuild: appBuild,
            bluetoothGranted: bluetoothPermissionState == .granted,
            inputMonitoringGranted: inputMonitoringGranted,
            accessibilityGranted: accessibilityGranted,
            postEventAccessGranted: postEventAccessGranted,
            settings: settings,
            model: model,
            localization: localization,
            logger: logger
        )
        SettingsPageBehavior.copyDiagnosticSummary(
            snapshot,
            writeToPasteboard: { summary in
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(logger.appendingRecentLog(to: summary), forType: .string)
            },
            writeAuditLog: logger.write
        )
    }
}
