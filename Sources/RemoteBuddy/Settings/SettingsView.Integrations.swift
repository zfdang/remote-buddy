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
                voiceInputModesPanel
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

    private var voiceInputModesPanel: some View {
        let modes = settings.voiceInputModes
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text(localization.text("voice_mode.title")).font(.headline)
                Text("\(modes.entries.count) / \(VoiceInputModes.limit)")
                    .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                Spacer()
                Button {
                    SettingsPageBehavior.beginIntegrationSetup(
                        tool: .unselected, settings: settings, voiceModeIndex: modes.entries.count
                    )
                } label: {
                    Label(localization.text("voice_mode.add"), systemImage: "plus")
                }
                .compatibilityButtonStyle(.prominent)
                .disabled(!modes.canAdd || model.isVoiceConfigurationBusy)
                .accessibilityIdentifier("integration.add-mode")
            }
            ForEach(modes.entries.indices, id: \.self) { index in
                voiceInputModeRow(modes.entries[index], index: index, active: modes.activeIndex == index)
            }
            Text(localization.text(modes.entries.isEmpty ? "voice_mode.empty" : "voice_mode.hint"))
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .alert(localization.text("voice_mode.remove_title"), isPresented: Binding(
            get: { voiceModeToDelete != nil },
            set: { if !$0 { voiceModeToDelete = nil } }
        ), presenting: voiceModeToDelete) { index in
            Button(localization.text("common.action.delete"), role: .destructive) {
                model.deleteVoiceInputMode(at: index)
            }
            Button(localization.text("common.action.cancel"), role: .cancel) {}
        } message: { index in
            if modes.entries.indices.contains(index) {
                let binding = modes.entries[index].binding
                Text(LocalizedMessage("voice_mode.remove_detail", arguments: [
                    modes.entries[index].displayName(using: localization), binding.shortcut.displayName(using: localization),
                ]).text(using: localization))
            }
        }
    }

    private func voiceInputModeRow(_ mode: VoiceInputMode, index: Int, active: Bool) -> some View {
        let binding = mode.binding
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let accent = Color.accentColor
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: active ? "checkmark.circle.fill" : "\(index + 1).circle")
                    .font(.system(size: 23, weight: .medium))
                    .foregroundStyle(active ? accent : Color.secondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 9) {
                        Text(mode.displayName(using: localization))
                            .font(.system(size: 15, weight: .semibold))
                            .lineLimit(1)
                            .help(mode.displayName(using: localization))
                        if active {
                            Text(localization.text("settings.integration.active_badge"))
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 9).padding(.vertical, 3)
                                .background(accent, in: Capsule())
                                .fixedSize()
                        }
                    }
                    HStack(spacing: 8) {
                        if !mode.name.isEmpty {
                            Text(localization.text(binding.tool.titleKey))
                            Text("·")
                        }
                        Label(binding.shortcut.displayName(using: localization), systemImage: "keyboard")
                        Text("·")
                        Text(localization.text("application_integration.voice_mode.gesture." + binding.gestureMode.rawValue))
                    }
                    .font(.callout).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(active ? .isSelected : [])
                Spacer(minLength: 4)
                if !active {
                    Button(localization.text("voice_mode.activate")) {
                        model.switchVoiceInputMode(to: index)
                    }
                    .accessibilityIdentifier("integration.activate-mode.\(index)")
                }
                Button(localization.text("voice_mode.edit")) {
                    SettingsPageBehavior.beginIntegrationSetup(
                        tool: binding.tool, settings: settings, voiceModeIndex: index
                    )
                }
                .accessibilityIdentifier("integration.edit-mode.\(index)")
                if settings.voiceInputModes.entries.count > 1 {
                    Button(role: .destructive) { voiceModeToDelete = index } label: {
                        Label(localization.text("common.action.delete"), systemImage: "trash")
                            .labelStyle(.iconOnly)
                    }
                    .buttonStyle(.borderless)
                    .help(localization.text("common.action.delete"))
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .disabled(model.isVoiceConfigurationBusy)
            if active, binding.tool.preferredInputSourceID != nil {
                Divider()
                Toggle(isOn: $settings.bypassInputSourceSwitching) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(bypassSwitchTitle).font(.system(size: 13, weight: .medium))
                        Text(bypassSwitchDetail).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 13)
        .background(active ? accent.opacity(0.09) : Color.primary.opacity(0.035), in: shape)
        .overlay { shape.stroke(active ? accent : Color.primary.opacity(0.13), lineWidth: active ? 1.6 : 1) }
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
