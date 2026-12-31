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
                if let warning = model.voiceKeyCompatibilityWarning {
                    voiceKeyCompatibilityWarningPanel(warning)
                }
                voiceInputModesPanel
                Divider()
                    .padding(.vertical, 6)
                Text(localization.text("settings.integration.supported_tools"))
                    .font(AppTheme.sectionTitleFont)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                    ForEach(OnboardingVoiceToolVisibilityPolicy.tools) { tool in
                        integrationToolCard(tool)
                    }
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
                Text(localization.text("voice_mode.title")).font(AppTheme.sectionTitleFont)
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
            if !modes.entries.isEmpty {
                GlassPanel {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(modes.entries.indices, id: \.self) { index in
                            if index > 0 {
                                Divider()
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 8)
                            }
                            voiceInputModeRow(modes.entries[index], index: index, active: modes.activeIndex == index)
                        }
                    }
                }
            }
            voiceInputModeFooterHint(isEmpty: modes.entries.isEmpty)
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
                let messageKey = modes.entries.count == 1
                    ? "voice_mode.remove_last_detail"
                    : "voice_mode.remove_detail"
                Text(LocalizedMessage(messageKey, arguments: [
                    modes.entries[index].displayName(using: localization),
                ]).text(using: localization))
            }
        }
        .sheet(item: $voiceModeEditingTarget) { target in
            if modes.entries.indices.contains(target.index) {
                let mode = modes.entries[target.index]
                let defaultName = VoiceInputMode.defaultName(
                    tool: mode.binding.tool,
                    shortcut: mode.binding.shortcut,
                    using: localization
                )
                AliasEditorSheet(
                    subject: .voiceMode,
                    alias: mode.name,
                    defaultName: defaultName
                ) { alias in
                    settings.updateVoiceInputModeName(alias, at: target.index)
                }
                .environmentObject(localization)
            } else {
                Color.clear
                    .frame(width: 1, height: 1)
                    .onAppear {
                        voiceModeEditingTarget = nil
                    }
            }
        }
    }

    private func voiceInputModeRow(_ mode: VoiceInputMode, index: Int, active: Bool) -> some View {
        let binding = mode.binding
        let shape = RoundedRectangle(cornerRadius: AppTheme.nestedCornerRadius, style: .continuous)
        let accent = Color.accentColor
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: active ? "\(index + 1).circle.fill" : "\(index + 1).circle")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(active ? accent : Color.secondary)
                    .frame(width: 24)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 9) {
                        Text(mode.displayName(using: localization))
                            .font(.system(size: 15, weight: .semibold))
                            .fixedSize(horizontal: false, vertical: true)
                            .help(mode.displayName(using: localization))
                            .accessibilityAddTraits(active ? .isSelected : [])
                        if active {
                            Text(localization.text("settings.integration.active_badge"))
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 9).padding(.vertical, 3)
                                .background(accent, in: Capsule())
                                .fixedSize()
                        }
                    }
                    .frame(minHeight: 22)
                    HStack(spacing: 8) {
                        if !mode.name.isEmpty {
                            Label(VoiceInputMode.defaultName(
                                tool: binding.tool, shortcut: binding.shortcut, using: localization
                            ), systemImage: "keyboard")
                            Text("·")
                        }
                        Text(localization.text("application_integration.voice_mode.gesture." + binding.gestureMode.rawValue))
                    }
                    .font(.callout).foregroundStyle(.secondary)
                    .accessibilityElement(children: .combine)
                }
                Spacer(minLength: 4)
                voiceInputModeActions(mode, index: index, active: active)
            }
            .fixedSize(horizontal: false, vertical: true)
            .disabled(model.isVoiceConfigurationBusy)
            if binding.tool.preferredInputSourceID != nil {
                VStack(alignment: .leading, spacing: 8) {
                    Divider()
                        .opacity(0.6)
                    Toggle(isOn: Binding(
                        get: { mode.bypassInputSourceSwitching },
                        set: { settings.setBypassInputSourceSwitching($0, forVoiceModeAt: index) }
                    )) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(bypassSwitchTitle(for: binding.tool)).font(.system(size: 13, weight: .medium))
                            Text(bypassSwitchDetail(for: binding.tool)).font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .toggleStyle(.switch)
                    .disabled(model.isVoiceConfigurationBusy)
                }
                .padding(.leading, 36)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(active ? accent.opacity(0.08) : Color.clear, in: shape)
    }

    @ViewBuilder
    private func voiceInputModeActions(_ mode: VoiceInputMode, index: Int, active: Bool) -> some View {
        if !active {
            Button(localization.text("voice_mode.activate")) {
                model.switchVoiceInputMode(to: index)
            }
            .compatibilityButtonStyle(.standard)
            .fixedSize()
            .accessibilityIdentifier("integration.activate-mode.\(index)")
        }
        Menu {
            Button(localization.text("voice_mode.edit")) {
                SettingsPageBehavior.beginIntegrationSetup(
                    tool: mode.binding.tool, settings: settings, voiceModeIndex: index
                )
            }
            .accessibilityIdentifier("integration.edit-mode.\(index)")
            Button(localization.text("voice_mode.rename")) {
                voiceModeEditingTarget = VoiceModeRenameTarget(index: index)
            }
            .accessibilityIdentifier("integration.rename-mode.\(index)")
            Divider()
            Button(localization.text("common.action.delete"), role: .destructive) {
                voiceModeToDelete = index
            }
            .accessibilityIdentifier("integration.delete-mode.\(index)")
        } label: {
            Image(systemName: "ellipsis")
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(localization.text("voice_mode.actions") + " " + mode.displayName(using: localization))
        .accessibilityIdentifier("integration.mode-actions.\(index)")
    }

    @ViewBuilder
    private func voiceInputModeFooterHint(isEmpty: Bool) -> some View {
        if isEmpty {
            Text(localization.text("voice_mode.empty"))
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            SettingsObservedPresentation(store: model.devicePresentation) {
                let profiles = sortedRemoteProfiles
                let rows = settings.voiceModeShortcutsByRemote(for: profiles)
                if rows.isEmpty {
                    Text(localization.text("voice_mode.hint"))
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(rows) { row in
                            VoiceModeHintWrapLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                                Text(voiceModeShortcutsPrefix(for: row.profile, remoteCount: profiles.count))
                                    .font(.callout).foregroundStyle(.secondary)
                                ForEach(row.shortcuts) { shortcut in
                                    voiceModeShortcutPill(shortcut, profileID: row.profile.id)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func voiceModeShortcutsPrefix(for remote: RemoteDeviceProfile, remoteCount: Int) -> String {
        if remoteCount > 1 {
            return LocalizedMessage("voice_mode.shortcuts.remote", arguments: [remoteDisplayName(remote)])
                .text(using: localization)
        }
        return localization.text("voice_mode.shortcuts")
    }

    private func voiceModeShortcutPill(_ shortcut: VoiceModeShortcut, profileID: UUID) -> some View {
        let scope = shortcut.scopeTitle(using: settings, profileID: profileID, localization: localization)
        let gesture = "\(shortcut.button.displayName(using: localization)) · \(shortcut.trigger.displayName(using: localization))"
        let target = shortcut.targetTitle(using: localization)
        return HStack(spacing: 4) {
            Text(scope).foregroundStyle(.secondary)
            Text("·").foregroundStyle(.tertiary)
            Text(gesture).fontWeight(.semibold).foregroundStyle(Color.accentColor)
            Text("→").foregroundStyle(.secondary)
            Text(target).fontWeight(.medium).foregroundStyle(.primary)
        }
        .font(.caption)
        .lineLimit(1)
        .padding(.horizontal, 9)
        .padding(.vertical, 3.5)
        .background(Color.accentColor.opacity(0.10), in: Capsule())
        .accessibilityElement(children: .combine)
    }

    private func integrationToolCard(_ tool: OnboardingVoiceTool) -> some View {
        let settingsLink = tool.descriptor.supplementalLink.flatMap { $0.showsInSettingsCard ? $0 : nil }
        let cardShape = RoundedRectangle(cornerRadius: AppTheme.nestedCornerRadius, style: .continuous)
        return VStack(alignment: .leading, spacing: 6) {
            Text(localization.text(tool.titleKey))
                .font(AppTheme.cardTitleFont)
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
        .padding(13)
        .background(Color.primary.opacity(0.025), in: cardShape)
        .overlay {
            cardShape.stroke(Color.primary.opacity(0.09), lineWidth: 1)
        }
        .accessibilityElement(children: settingsLink != nil ? .contain : .combine)
    }

    private func bypassSwitchTitle(for tool: OnboardingVoiceTool) -> String {
        localization.text(
            tool.descriptor.bypassInputSourceSwitchTitleKey
                ?? "settings.integration.bypass_switch_title"
        )
    }

    private func bypassSwitchDetail(for tool: OnboardingVoiceTool) -> String {
        localization.text(
            tool.descriptor.bypassInputSourceSwitchDetailKey
                ?? "settings.integration.bypass_switch_detail"
        )
    }
}

private struct VoiceModeHintWrapLayout: Layout {
    var horizontalSpacing: CGFloat = 6
    var verticalSpacing: CGFloat = 6

    private struct Row {
        var indices: [Int] = []
        var sizes: [CGSize] = []
        var maxHeight: CGFloat = 0
    }

    private func rows(subviews: Subviews, maxWidth: CGFloat) -> [Row] {
        var result: [Row] = []
        var current = Row()
        var currentWidth: CGFloat = 0
        for (index, subview) in subviews.enumerated() {
            let raw = subview.sizeThatFits(.unspecified)
            let size = CGSize(
                width: maxWidth.isFinite ? min(raw.width, maxWidth) : raw.width,
                height: raw.height
            )
            let needed = current.indices.isEmpty ? size.width : currentWidth + horizontalSpacing + size.width
            if !current.indices.isEmpty && needed > maxWidth {
                result.append(current)
                current = Row(indices: [index], sizes: [size], maxHeight: size.height)
                currentWidth = size.width
            } else {
                current.indices.append(index)
                current.sizes.append(size)
                current.maxHeight = max(current.maxHeight, size.height)
                currentWidth = needed
            }
        }
        if !current.indices.isEmpty {
            result.append(current)
        }
        return result
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .greatestFiniteMagnitude
        let computedRows = rows(subviews: subviews, maxWidth: maxWidth)
        var maxRowWidth: CGFloat = 0
        var totalHeight: CGFloat = 0
        for (rowIndex, row) in computedRows.enumerated() {
            let rowWidth = row.sizes.reduce(CGFloat(0)) { $0 + $1.width }
                + CGFloat(max(0, row.sizes.count - 1)) * horizontalSpacing
            maxRowWidth = max(maxRowWidth, rowWidth)
            totalHeight += row.maxHeight
            if rowIndex > 0 {
                totalHeight += verticalSpacing
            }
        }
        return CGSize(width: proposal.width ?? maxRowWidth, height: totalHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let computedRows = rows(subviews: subviews, maxWidth: bounds.width)
        var y = bounds.minY
        for row in computedRows {
            var x = bounds.minX
            for (index, size) in zip(row.indices, row.sizes) {
                let itemY = y + (row.maxHeight - size.height) / 2
                subviews[index].place(
                    at: CGPoint(x: x, y: itemY),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(size)
                )
                x += size.width + horizontalSpacing
            }
            y += row.maxHeight + verticalSpacing
        }
    }
}

struct VoiceModeRenameTarget: Identifiable, Equatable {
    let index: Int
    var id: Int { index }
}
