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
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 14) {
                    GlassPanel {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(localization.text("settings.integration.current"))
                                .font(.headline)
                            Text(localization.text(settings.onboardingVoiceTool.titleKey))
                                .font(.title3.weight(.medium))

                            if settings.onboardingVoiceTool.preferredInputSourceID != nil {
                                Divider()
                                    .padding(.vertical, 2)
                                Toggle(isOn: $settings.bypassInputSourceSwitching) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(bypassSwitchTitle)
                                            .font(.body)
                                        Text(bypassSwitchDetail)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                                .toggleStyle(.switch)
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                    GlassPanel {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(localization.text("settings.integration.shortcut_title"))
                                .font(.headline)
                            voiceTriggerStatus
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 20) {
                    Rectangle()
                        .fill(Color.primary.opacity(0.18))
                        .frame(maxWidth: .infinity, minHeight: 1, maxHeight: 1)
                    Button(localization.text("settings.integration.configure")) {
                        SettingsPageBehavior.beginIntegrationSetup(
                            tool: settings.onboardingVoiceTool,
                            settings: settings
                        )
                    }
                    .compatibilityButtonStyle(.prominent)
                    .controlSize(.large)
                    .fixedSize()
                    Rectangle()
                        .fill(Color.primary.opacity(0.18))
                        .frame(maxWidth: .infinity, minHeight: 1, maxHeight: 1)
                }
                .padding(.vertical, 4)
                Text(localization.text("settings.integration.supported_tools"))
                    .font(.headline)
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
        let activeSuccessAccent = colorScheme == .dark
            ? Color(red: 0.36, green: 0.76, blue: 0.50)
            : Color(red: 0.14, green: 0.50, blue: 0.28)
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
