import AppKit
import Combine
import CoreBluetooth
import SwiftUI
import UniformTypeIdentifiers

extension SettingsView {
    var permissionsPage: some View {
        settingsPage {
            PageHeader(
                title: localization.text("settings.permissions.page_title"),
                linkTitle: localization.text("settings.permissions.faq_link"),
                linkDestination: AppLinks.permissionsFAQ(for: localization.locale),
                linkAccessibilityIdentifier: "permissions.faq-link"
            )
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                Text(localization.text("settings.permissions.introduction"))
                    .foregroundStyle(.secondary)
                GlassPanel { inlinePermissionsSection }
                hidHelperPanel
                microphoneDriverPanel
                GlassPanel {
                    VStack(alignment: .leading, spacing: 10) {
                        Label(localization.text("settings.permissions.privacy_title"), systemImage: "lock.shield")
                            .font(.headline)
                        Text(localization.text("settings.permissions.privacy_detail"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .onAppear {
            refreshPermissionStates()
            model.refreshAudioDevices()
        }

    }

    private var hidHelperPanel: some View {
        let status = model.hidHelperStatus
        let statusKey: String
        let isReady = status.isReady
        switch status {
        case .unknown:
            statusKey = "settings.hid_helper.checking"
        case .ready:
            statusKey = "settings.hid_helper.ready"
        case .needsInputMonitoring:
            statusKey = "settings.hid_helper.needs_input_monitoring"
        case .notInstalled:
            statusKey = "settings.hid_helper.not_installed"
        case .unsignedBuild:
            statusKey = "settings.hid_helper.unsigned_build"
        case .protocolMismatch:
            statusKey = "settings.hid_helper.version_mismatch"
        case .unreachable:
            statusKey = "settings.hid_helper.unreachable"
        }
        return GlassPanel {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 5) {
                        Label(localization.text("settings.hid_helper.title"), systemImage: "keyboard.badge.ellipsis")
                            .font(.headline)
                        Text(localization.text("settings.hid_helper.detail"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Button(localization.text("settings.hid_helper.refresh")) {
                        model.refreshHIDHelperStatus(restartIfDenied: true, forceRestart: true)
                    }
                    .compatibilityButtonStyle(.standard)
                }
                HStack {
                    HStack(spacing: 6) {
                        Image(systemName: isReady ? "checkmark.circle.fill" : "exclamationmark.triangle")
                            .foregroundStyle(isReady ? AppTheme.successAccent(for: colorScheme) : AppTheme.warningAccent(for: colorScheme))
                        Text(localization.text(statusKey))
                            .foregroundStyle(.primary)
                        if let version = status.bundleVersion {
                            Text(version)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if case .needsInputMonitoring = status {
                        Button(localization.text("settings.hid_helper.open_input_monitoring")) {
                            _ = PermissionDragHelperController.openSystemSettingsForHIDHelper(
                                source: .settings,
                                settings: settings,
                                onPermissionGranted: {
                                    model.refreshHIDHelperStatus(restartIfDenied: false)
                                }
                            )
                        }
                        .compatibilityButtonStyle(.standard)
                    } else if case .notInstalled = status {
                        Button(localization.text("settings.hid_helper.download_installer")) {
                            NSWorkspace.shared.open(AppLinks.downloads(for: localization.locale))
                        }
                        .compatibilityButtonStyle(.standard)
                    } else if case .protocolMismatch = status {
                        Button(localization.text("settings.hid_helper.download_installer")) {
                            NSWorkspace.shared.open(AppLinks.downloads(for: localization.locale))
                        }
                        .compatibilityButtonStyle(.standard)
                    } else if case .ready = status {
                        Button(localization.text("permission.action.open_settings")) {
                            let urlString = "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
                            if inputMonitoringGranted, let url = URL(string: urlString) {
                                NSWorkspace.shared.open(url)
                            } else {
                                openSettingsURL(urlString)
                            }
                        }
                        .compatibilityButtonStyle(.standard)
                    }
                }
                if case .needsInputMonitoring = status {
                    Text(localization.text("settings.hid_helper.drag_help"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HIDHelperAuthorizationHelp()
                }
            }
        }
    }

    private var microphoneDriverPanel: some View {
        let installed = model.audioDevices.contains {
            OnboardingAudioSelectionPolicy.isSupportedDevice(uid: $0.uid, name: $0.name)
        }
        return GlassPanel {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 5) {
                        Label(localization.text("settings.driver.title"), systemImage: "mic.fill").font(.headline)
                        Text(localization.text("settings.driver.detail"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Button(localization.text("audio.action.refresh_devices")) { model.refreshAudioDevices() }
                        .compatibilityButtonStyle(.standard)
                }
                HStack {
                    HStack(spacing: 6) {
                        Image(systemName: installed ? "checkmark.circle.fill" : "exclamationmark.triangle")
                            .foregroundStyle(installed ? AppTheme.successAccent(for: colorScheme) : AppTheme.warningAccent(for: colorScheme))
                        Text(installed ? localization.text("settings.driver.installed") : localization.text("settings.driver.missing"))
                            .foregroundStyle(.primary)
                    }
                    Spacer()
                    if !installed {
                        Button(localization.text("audio.compatibility.open_install_guide")) {
                            model.openVirtualMicrophoneSetupInstructions(using: localization)
                        }
                        .compatibilityButtonStyle(.standard)
                    }
                }
                Divider()
                Label(BuddyMicrophoneDevicePolicy.deviceName, systemImage: "waveform")
                    .font(.subheadline)
                Text(localization.text("settings.driver.fixed_output_help"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !installed {
                    Text(localization.text("settings.driver.reload_help"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}
