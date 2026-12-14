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
