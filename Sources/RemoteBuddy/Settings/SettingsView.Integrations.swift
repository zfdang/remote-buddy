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
                Text(LocalizedMessage("voice_mode.remove_detail", arguments: [
                    modes.entries[index].displayName(using: localization),
                ]).text(using: localization))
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
    private func voiceInputModeFooterHint(isEmpty: Bool) -> some View {
        if isEmpty {
            Text(localization.text("voice_mode.empty"))
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            let scopes = settings.voiceModeShortcutScopes()
            let apps = scopes.filter { $0.id != nil }
            HStack {
                Text(localization.text("voice_mode.shortcuts")).font(.headline)
                if let remote = settings.selectedRemoteProfile {
                    Text(remoteDisplayName(remote)).lineLimit(1).foregroundStyle(.secondary)
                }
                Spacer()
                Button(localization.text("voice_mode.shortcuts.open")) {
                    openVoiceModeMapping()
                }
                .buttonStyle(.link)
                .fixedSize()
            }
            if scopes.isEmpty {
                Text(localization.text("voice_mode.hint")).font(.callout).foregroundStyle(.secondary)
            } else {
                if let global = scopes.first, global.id == nil {
                    voiceModeShortcutRows(global, title: localization.text("button_mapping.app_scope.all_apps"))
                }
                if !apps.isEmpty {
                    DisclosureGroup(localization.text("voice_mode.shortcuts.apps")) {
                        ForEach(apps) { scope in
                            if let id = scope.id, let profile = settings.applicationButtonProfiles[id] {
                                voiceModeShortcutRows(scope, title: ApplicationButtonProfiles.displayName(
                                    bundleID: id, profile: profile
                                ))
                                .padding(.top, 6)
                            }
                        }
                    }
                }
            }
        }
    }

    private func openVoiceModeMapping(_ target: ShortcutEditingTarget? = nil, bundleID: String? = nil) {
        // The mapping page opens this target on appearance, after its scope has changed.
        mappingApplicationBundleID = bundleID
        mappingEditingTarget = target
        openingVoiceModeMappings = true
        selectSection(.mapping)
    }

    private func voiceModeShortcutRows(_ scope: VoiceModeShortcutScope, title: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.callout.weight(.medium)).foregroundStyle(.secondary)
            ForEach(scope.groups) { group in
                HStack(alignment: .top, spacing: 12) {
                    Text(group.title(using: localization))
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(width: 210, alignment: .leading)
                    VoiceModeHintWrapLayout {
                        ForEach(group.shortcuts) { target in
                            Button {
                                openVoiceModeMapping(target, bundleID: scope.id)
                            } label: {
                                Text(target.button.displayName(using: localization) + " · " +
                                     target.trigger.displayName(using: localization))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Color.accentColor)
                                    .padding(.horizontal, 9).padding(.vertical, 4)
                                    .background(Color.accentColor.opacity(0.12), in: Capsule())
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint(localization.text("voice_mode.shortcuts.open"))
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
            let size = subview.sizeThatFits(.unspecified)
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
