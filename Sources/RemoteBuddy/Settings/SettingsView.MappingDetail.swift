import SwiftUI

extension SettingsView {
    var mappingModel: RemoteModel { settings.selectedRemoteProfile?.model ?? .unknown }

    func resetMappingEditor() {
        model.mappingEditor.draft = nil
        mappingSearch = ""
        mappingAppliedID = nil
        mappingBrowsing = false
        mappingSaveConflict = false
        shortcutCaptureTarget = nil
        openURLTestFeedback = nil
    }

    func leaveMappingEditor() -> Bool {
        guard model.mappingEditor.confirmDiscard(using: localization) else { return false }
        resetMappingEditor()
        return true
    }

    func openMappingEditor(_ requested: ShortcutEditingTarget) {
        guard leaveMappingEditor() else { return }
        let triggers = RemoteCatalog.descriptor(for: mappingModel).supportedTriggers(for: requested.button)
        let target = triggers.contains(requested.trigger) ? requested :
            ShortcutEditingTarget(button: requested.button, trigger: .singleClick)
        selectedRemoteButton = target.button
        mappingEditingTarget = target
        let action = mappingConfiguration(for: target.button, trigger: target.trigger).action
        mappingActionFilter = MappingActionFilter(action: action) ?? .basicKeys
        if action.hasMappingParameters && !passthroughBlocks(target) { beginDraft(action, target: target) }
    }

    private func beginDraft(_ action: ButtonAction, target: ShortcutEditingTarget) {
        guard let id = settings.selectedRemoteProfileID else { return }
        model.mappingEditor.draft = MappingDraft(
            profileID: id, bundleID: editingApplicationBundleID, target: target,
            original: mappingConfiguration(for: target.button, trigger: target.trigger), action: action
        )
        mappingSaveConflict = false
        openURLTestFeedback = nil
    }

    func chooseMappingAction(_ action: ButtonAction, target: ShortcutEditingTarget) {
        guard mappingEditingTarget == target, !passthroughBlocks(target),
              model.mappingEditor.confirmDiscard(using: localization) else { return }
        if action.hasMappingParameters {
            beginDraft(action, target: target)
        } else {
            saveMappingBinding(.init(action: action, shortcut: nil), button: target.button, trigger: target.trigger)
            resetMappingEditor()
            mappingActionFilter = MappingActionFilter(action: action) ?? .basicKeys
            mappingAppliedID = UUID()
        }
    }

    func mappingDetailHeader(_ target: ShortcutEditingTarget) -> some View {
        let buttons = RemoteCatalog.mappingLayout(for: mappingModel).placements.map(\.button)
        return HStack(spacing: 14) {
            Button {
                if leaveMappingEditor() { mappingEditingTarget = nil }
            } label: {
                Label(localization.text("mapping.overview"), systemImage: "chevron.left")
            }
            .compatibilityButtonStyle(.standard)
            .fixedSize()
            .accessibilityIdentifier("mapping.back")
            mappingDevicePicker
            mappingScopePicker
            Picker(localization.text("mapping.key"), selection: Binding(
                get: { target.button },
                set: { openMappingEditor(.init(button: $0, trigger: target.trigger)) }
            )) {
                ForEach(buttons, id: \.self) { button in
                    Text(button.displayName(using: localization)).tag(button)
                }
            }
            .labelsHidden()
            .font(.system(size: 15, weight: .semibold))
            .frame(width: 146)
            .accessibilityIdentifier("mapping.key")
        }
        .padding(.horizontal, AppTheme.contentPadding)
        .padding(.vertical, 14)
    }

    private func passthroughBlocks(_ target: ShortcutEditingTarget) -> Bool {
        target.trigger != .singleClick &&
            mappingConfiguration(for: target.button, trigger: .singleClick).action == .directPassthrough
    }

    private func overridden(_ target: ShortcutEditingTarget) -> Bool {
        guard let bundleID = editingApplicationBundleID else { return false }
        return settings.isApplicationOverride(bundleID: bundleID, button: target.button, trigger: target.trigger)
    }

    private func gestureButton(_ target: ShortcutEditingTarget) -> some View {
        let selected = mappingEditingTarget == target
        let blocked = passthroughBlocks(target)
        let isOverride = overridden(target)
        let source = blocked ? "mapping.retained" : editingApplicationBundleID == nil
            ? "button_mapping.app_scope.all_apps" : (isOverride ? "mapping.override" : "mapping.inherited")
        let summary = mappingActionSummary(for: target.button, trigger: target.trigger, detailed: true)
        return Button {
            if !selected { openMappingEditor(target) }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(target.trigger.displayName(using: localization))
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    if selected { Image(systemName: "checkmark.circle.fill") }
                    if blocked { Image(systemName: "lock.fill") }
                }
                .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                Text(summary)
                    .font(.system(size: 16, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(localization.text(source))
                    .font(.system(size: 12))
                    .foregroundStyle(isOverride ? Color(nsColor: .systemBrown) : Color.secondary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? Color.accentColor.opacity(0.10) : Color.primary.opacity(0.035),
                        in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10)
                .stroke(selected ? Color.accentColor : Color.secondary.opacity(0.20), lineWidth: selected ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(summary)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("mapping.gesture." + target.trigger.rawValue)
    }

    private func restoreMappingButton(_ target: ShortcutEditingTarget) -> some View {
        let bundleID = editingApplicationBundleID
        let fallback = bundleID.map {
            settings.applicationInheritedAction(bundleID: $0, button: target.button, trigger: target.trigger)
        } ?? settings.defaultAction(for: target.button, trigger: target.trigger)
        let current = mappingConfiguration(for: target.button, trigger: target.trigger)
        let label = localization.text(bundleID == nil ? "mapping.factory" : "mapping.inherit") + " · " +
            mappingActionSummary(for: target.button, trigger: target.trigger, configuredAction: fallback)
        return Button(label) {
            guard leaveMappingEditor() else { return }
            if let bundleID {
                settings.clearApplicationOverride(bundleID: bundleID, button: target.button, trigger: target.trigger)
            } else {
                saveMappingBinding(fallback, button: target.button, trigger: target.trigger)
            }
            openMappingEditor(target)
            mappingAppliedID = UUID()
        }
        .buttonStyle(.link)
        .lineLimit(1)
        .help(label)
        .disabled(bundleID == nil ? current.normalizedForAction() == fallback.normalizedForAction() : !overridden(target))
        .accessibilityIdentifier("mapping.restore")
    }

    private func behaviorRow(_ target: ShortcutEditingTarget) -> some View {
        let action = mappingConfiguration(for: target.button, trigger: target.trigger).action
        let choosing = mappingBrowsing || model.mappingEditor.draft != nil || MappingActionFilter(action: action) != nil
        let single = mappingConfiguration(for: target.button, trigger: .singleClick).action
        return HStack(spacing: 12) {
            Picker(localization.text("mapping.behavior"), selection: Binding<ButtonAction?>(
                get: { choosing ? nil : action },
                set: { choice in
                    if let choice {
                        chooseMappingAction(choice, target: target)
                    } else {
                        mappingBrowsing = true
                    }
                }
            )) {
                Text(localization.text("mapping.run")).tag(Optional<ButtonAction>.none)
                if target.allowsPassthrough {
                    Text(localization.text("action.direct_passthrough")).tag(Optional(ButtonAction.directPassthrough))
                }
                if target.trigger == .longPress {
                    Text(localization.text("action.repeat_single_click")).tag(Optional(ButtonAction.repeatSingleClick))
                        .disabled(single == .disabled || single == .customShortcutSequence)
                }
                Text(localization.text("mapping.disabled")).tag(Optional(ButtonAction.disabled))
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .fixedSize()
            .accessibilityIdentifier("mapping.behavior")
            if mappingAppliedID != nil {
                Label(localization.text("mapping.applied"), systemImage: "checkmark")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            Spacer(minLength: 0)
            restoreMappingButton(target)
        }
    }

    @ViewBuilder
    private func behaviorDetails(_ target: ShortcutEditingTarget, action: ButtonAction) -> some View {
        if action == .directPassthrough {
            Label(target.button.directPassthroughActiveNote(using: localization), systemImage: "info.circle")
        } else {
            Text(mappingActionSummary(for: target.button, trigger: .singleClick, detailed: true))
                .font(.headline)
            Text(localization.text("button_mapping.hold_repeat.help"))
        }
        Button(localization.text("mapping.choose")) { mappingBrowsing = true }
            .compatibilityButtonStyle(.standard)
    }

    private func blockedDetails(_ target: ShortcutEditingTarget) -> some View {
        let stored = settings.configuredBaseAction(
            for: target.button, trigger: target.trigger, profileID: settings.selectedRemoteProfileID,
            applicationScope: editingApplicationBundleID.map { .fixed($0) } ?? .disabled
        )
        return VStack(alignment: .leading, spacing: 14) {
            Label(target.button.directPassthroughActiveNote(using: localization), systemImage: "lock.fill")
            Text(localization.text("mapping.retained") + " · " +
                 mappingActionSummary(for: target.button, trigger: target.trigger, configuredAction: stored, detailed: true))
            Button(localization.text("mapping.editSingle")) {
                openMappingEditor(.init(button: target.button, trigger: .singleClick))
            }
            .compatibilityButtonStyle(.standard)
        }
    }

    func mappingDetail(_ target: ShortcutEditingTarget) -> some View {
        let triggers = RemoteCatalog.descriptor(for: mappingModel).supportedTriggers(for: target.button)
        let action = mappingConfiguration(for: target.button, trigger: target.trigger).action
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                ForEach(triggers) { trigger in
                    gestureButton(.init(button: target.button, trigger: trigger))
                }
            }
            if passthroughBlocks(target) {
                blockedDetails(target)
            } else {
                behaviorRow(target)
                Divider()
                if let draft = model.mappingEditor.draft, draft.target == target {
                    mappingParameterEditor(draft)
                        .id(draft.id)
                } else if !mappingBrowsing && (action == .repeatSingleClick || action == .directPassthrough) {
                    behaviorDetails(target, action: action)
                } else {
                    mappingActionBrowser(target)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(AppTheme.contentPadding)
        .task(id: mappingAppliedID) {
            guard let id = mappingAppliedID else { return }
            do { try await Task.sleep(for: .seconds(1.6)) } catch { return }
            if mappingAppliedID == id { mappingAppliedID = nil }
        }
        .onExitCommand {
            if shortcutCaptureTarget != nil { return }
            if model.mappingEditor.draft != nil {
                showMappingBrowser()
            } else if !mappingSearch.isEmpty {
                mappingSearch = ""
            } else if leaveMappingEditor() {
                mappingEditingTarget = nil
            }
        }
    }

    func showMappingBrowser() {
        guard model.mappingEditor.confirmDiscard(using: localization) else { return }
        model.mappingEditor.draft = nil
        mappingBrowsing = true
        mappingSaveConflict = false
        openURLTestFeedback = nil
    }
}
