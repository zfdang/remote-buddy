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
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 21, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 34)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 16)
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
            .frame(width: 132, alignment: .leading)
            Button(actionTitle, action: action)
                .compatibilityButtonStyle(.standard)
                .fixedSize(horizontal: true, vertical: false)
                .frame(width: 180)
        }
        .padding(.vertical, 8)
    }

    func openSettingsURL(_ string: String) {
        guard let url = URL(string: string) else { return }
        NSWorkspace.shared.open(url)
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
        let logURL = logger.logURL
        let logExists = FileManager.default.fileExists(atPath: logURL.path)
        var logSizeBytes: Int64?
        if logExists,
           let attrs = try? FileManager.default.attributesOfItem(atPath: logURL.path),
           let size = attrs[.size] as? Int64 {
            logSizeBytes = size
        }

        let connectedProfiles = settings.remoteDeviceProfiles.filter {
            model.connectedRemoteProfileIDs.contains($0.id)
        }
        let selectedProfile = settings.remoteDeviceProfiles.first { $0.id == settings.selectedRemoteProfileID }
        let reportedProfiles = connectedProfiles.isEmpty ? selectedProfile.map { [$0] } ?? [] : connectedProfiles
        let remoteModelDesc = reportedProfiles.isEmpty ? localization.text("common.value.none") :
            reportedProfiles.map { profile in
                let info = profile.bluetoothIdentifier.flatMap { model.remoteDeviceInformation[$0] }
                return [
                    "model=\(profile.model.rawValue)", "profile=\(profile.id)",
                    "name=\(AppLogger.deviceName(profile.lastObservedSystemName))",
                    "alias=\(AppLogger.deviceName(profile.customName))",
                    "peripheral=\(profile.bluetoothIdentifier?.uuidString ?? "unknown")",
                    "manufacturer=\((info?.manufacturerReading ?? .notRead).diagnosticValue)",
                    "modelNumber=\(info?.modelNumber ?? "unknown")",
                    "vidPid=\(info?.identityValue ?? "unknown")", "hid=\(info?.hidVersionValue ?? "unknown")",
                    "firmware=\(info?.firmwareRevision ?? "unknown")", "hardware=\(info?.hardwareRevision ?? "unknown")",
                    "software=\(info?.softwareRevision ?? "unknown")", "voice=\(info?.protocolVersion ?? "unknown")",
                ].joined(separator: " ")
            }.joined(separator: " | ")

        let virtualMicReady = BuddyMicrophoneDevicePolicy.device(in: model.audioDevices) != nil

        let snapshot = SettingsDiagnosticSnapshot(
            appVersion: currentVersion,
            appBuild: appBuild,
            macosVersion: FirstUseDiagnosticSnapshot.systemVersion,
            architecture: FirstUseDiagnosticSnapshot.architecture,
            isRosetta: FirstUseDiagnosticSnapshot.runningUnderRosetta == "true",
            bluetoothGranted: bluetoothPermissionState == .granted,
            inputMonitoringGranted: inputMonitoringGranted,
            accessibilityGranted: accessibilityGranted,
            postEventAccessGranted: postEventAccessGranted,
            remoteConnected: model.isConnected,
            remoteModel: remoteModelDesc,
            virtualMicrophoneReady: virtualMicReady,
            audioOutputReady: model.isAudioOutputReady,
            voiceTool: settings.onboardingVoiceTool.rawValue,
            voiceShortcutName: settings.effectiveVoiceKeyMode.displayName(using: localization),
            runtimeLogEnabled: settings.diagnosticLoggingEnabled,
            runtimeLogAvailable: logExists,
            runtimeLogPath: logURL.path,
            runtimeLogSizeBytes: logSizeBytes,
            runtimePermissionIssue: model.runtimePermissionIssue?.diagnosticIdentifier ?? "none",
            runtimePermissionIssueUpdatedAt: model.runtimePermissionIssueUpdatedAt,
            runtimePermissionDiagnosisTrigger: model.runtimePermissionDiagnosisTrigger ?? "none",
            connectionStatusKey: model.connectionStatus.key,
            hidStatusKey: model.hidStatus.key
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
