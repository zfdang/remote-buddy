import AppKit
import Combine
import CoreBluetooth
import SwiftUI
import UniformTypeIdentifiers

extension SettingsView {
    var integrationPage: some View {
        settingsPage {
            PageHeader(
                title: localization.text("settings.integration.title"),
                linkTitle: localization.text("settings.integration.faq_link"),
                linkDestination: AppLinks.inputMethodsFAQ(for: localization.locale),
                linkAccessibilityIdentifier: "integration.faq-link"
            )
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                GlassPanel {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(alignment: .center, spacing: 16) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(localization.text("settings.integration.current"))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                Text(localization.text(settings.onboardingVoiceTool.titleKey))
                                    .font(.title3.weight(.bold))
                                    .foregroundStyle(Color.accentColor)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(minWidth: 132, maxWidth: 176, alignment: .leading)

                            Divider()

                            VStack(alignment: .leading, spacing: 6) {
                                Text(localization.text("settings.integration.shortcut_title"))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                voiceTriggerStatus
                                    .font(.system(size: 13))
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            Button(localization.text("settings.integration.configure")) {
                                SettingsPageBehavior.beginIntegrationSetup(
                                    tool: settings.onboardingVoiceTool,
                                    settings: settings
                                )
                            }
                            .compatibilityButtonStyle(.prominent)
                            .controlSize(.large)
                            .fixedSize()
                        }
                        .fixedSize(horizontal: false, vertical: true)

                        if settings.onboardingVoiceTool.preferredInputSourceID != nil {
                            Divider()
                            Toggle(isOn: $settings.bypassInputSourceSwitching) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(bypassSwitchTitle)
                                        .font(.system(size: 13, weight: .medium))
                                    Text(bypassSwitchDetail)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .toggleStyle(.switch)
                        }
                    }
                }
                Text(localization.text("settings.integration.supported_tools"))
                    .font(.headline)
                    .padding(.top, 4)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 14) {
                    ForEach(OnboardingVoiceToolVisibilityPolicy.tools) { tool in
                        integrationToolCard(tool)
                    }
                }

                if let warning = model.voiceKeyCompatibilityWarning {
                    voiceKeyCompatibilityWarningPanel(warning)
                }
            }
        }
        .onAppear {
            model.refreshVoiceKeyCompatibilityWarning()
            model.refreshAudioDevices()
        }
    }

    private func integrationToolCard(_ tool: OnboardingVoiceTool) -> some View {
        let isSelected = settings.onboardingVoiceTool == tool
        let settingsLink = tool.descriptor.supplementalLink.flatMap { $0.showsInSettingsCard ? $0 : nil }
        let activeSuccessAccent = AppTheme.successAccent(for: colorScheme)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(localization.text(tool.titleKey))
                    .font(.headline)
                Spacer(minLength: 0)
                if isSelected {
                    Text(localization.text("settings.integration.active_badge"))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(activeSuccessAccent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(activeSuccessAccent.opacity(0.12), in: Capsule())
                }
            }
            Text(localization.text(tool.detailKey))
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let settingsLink {
                Link(destination: settingsLink.destination(localization.locale)) {
                    Text(localization.text(settingsLink.linkTitleKey))
                        .font(.caption.weight(.semibold))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(16)
        .background(
            isSelected ? activeSuccessAccent.opacity(0.06) : Color.primary.opacity(0.03),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(
                    isSelected ? activeSuccessAccent.opacity(0.55) : Color.primary.opacity(0.14),
                    lineWidth: isSelected ? 1.5 : 1
                )
        }
        .accessibilityElement(children: settingsLink != nil ? .contain : .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var bypassSwitchTitle: String {
        localization.text(
            settings.onboardingVoiceTool.descriptor.bypassInputSourceSwitchTitleKey
                ?? "settings.integration.bypass_switch_title"
        )
    }

    private var bypassSwitchDetail: String {
        localization.text(
            settings.onboardingVoiceTool.descriptor.bypassInputSourceSwitchDetailKey
                ?? "settings.integration.bypass_switch_detail"
        )
    }
}
