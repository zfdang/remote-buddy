import SwiftUI

extension SettingsView {
    var mappingModel: RemoteModel { settings.selectedRemoteProfile?.model ?? .unknown }

    func resetMappingEditor() {
        model.mappingEditor.draft = nil
        mappingSearch = ""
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

    func selectMappingCategory(_ filter: MappingActionFilter, target: ShortcutEditingTarget) {
        let saved = mappingConfiguration(for: target.button, trigger: target.trigger).action
        if mappingActionFilter != filter {
            guard model.mappingEditor.confirmDiscard(using: localization) else { return }
            model.mappingEditor.draft = nil
            mappingSaveConflict = false
            openURLTestFeedback = nil
            mappingActionFilter = filter
        }
        mappingSearch = ""
        mappingSearchFocused = false
        if model.mappingEditor.draft == nil, let action = filter.panelAction(saved: saved) {
            beginDraft(action, target: target)
        }
    }

    func chooseMappingAction(_ action: ButtonAction, target: ShortcutEditingTarget) {
        guard mappingEditingTarget == target, !passthroughBlocks(target) else { return }
        if model.mappingEditor.draft?.value.action == action {
            mappingSearch = ""
            mappingSearchFocused = false
            return
        }
        guard model.mappingEditor.confirmDiscard(using: localization) else { return }
        if action.hasMappingParameters {
            mappingSearch = ""
            mappingSearchFocused = false
            mappingActionFilter = MappingActionFilter(action: action) ?? .basicKeys
            beginDraft(action, target: target)
        } else {
            saveMappingBinding(.init(action: action, shortcut: nil), button: target.button, trigger: target.trigger)
            resetMappingEditor()
            mappingActionFilter = MappingActionFilter(action: action) ?? .basicKeys
        }
    }

    var mappingDetailHeader: some View {
        HStack(spacing: 12) {
            Button {
                if leaveMappingEditor() { mappingEditingTarget = nil }
            } label: {
                Label(localization.text("mapping.overview"), systemImage: "chevron.left")
            }
            .compatibilityButtonStyle(.standard)
            .fixedSize()
            .accessibilityIdentifier("mapping.back")
            Spacer(minLength: 8)
            mappingDevicePicker
                .frame(maxWidth: 280)
            Text(localization.text("button_mapping.app_scope.title"))
                .fixedSize()
            mappingScopePicker
                .frame(maxWidth: 190)
        }
        .padding(.horizontal, AppTheme.contentPadding)
        .padding(.vertical, 14)
    }

    private func mappingKeyTitle(_ target: ShortcutEditingTarget) -> some View {
        let name = target.button.displayName(using: localization)
        let buttons = RemoteCatalog.mappingLayout(for: mappingModel).placements.map(\.button)
        return Menu {
            Picker(localization.text("mapping.key"), selection: Binding(
                get: { target.button },
                set: { button in
                    if button != target.button {
                        openMappingEditor(.init(button: button, trigger: target.trigger))
                    }
                }
            )) {
                ForEach(buttons, id: \.self) { button in
                    Text(button.displayName(using: localization)).tag(button)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: 10) {
                MappingKeyIcon(button: target.button, size: 23)
                    .frame(width: 46, height: 46)
                    .foregroundStyle(Color.accentColor)
                    .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                Text(name)
                    .font(.system(size: 23, weight: .bold))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(localization.text("mapping.key"))
        .accessibilityValue(name)
        .accessibilityIdentifier("mapping.key")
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
        let source = isOverride ? "mapping.override" : "mapping.inherited"
        let unassigned = !blocked && mappingConfiguration(for: target.button, trigger: target.trigger).action == .disabled
        let summary = mappingActionSummary(for: target.button, trigger: target.trigger, detailed: true)
        let detail = blocked ? summary + " · " + localization.text("mapping.retained") : summary
        return Button {
            if !selected { openMappingEditor(target) }
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(target.trigger.displayName(using: localization))
                        .font(.system(size: 15, weight: .semibold))
                        .layoutPriority(1)
                    if !blocked && editingApplicationBundleID != nil {
                        Text(localization.text(source))
                            .font(.system(size: 11))
                            .foregroundStyle(isOverride ? Color(nsColor: .systemBrown) : Color.secondary)
                            .minimumScaleFactor(0.88)
                    }
                    Spacer(minLength: 0)
                    if blocked { Image(systemName: "lock.fill") }
                    if selected { Image(systemName: "checkmark.circle.fill") }
                }
                .foregroundStyle(selected ? Color.accentColor : Color.primary)
                Text(detail)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(unassigned || blocked ? Color.secondary : Color.primary)
                    .truncationMode(.middle)
            }
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 52)
            .modifier(MappingSegmentStyle(selected: selected))
        }
        .buttonStyle(.plain)
        .help(detail)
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
        }
        .buttonStyle(.link)
        .lineLimit(1)
        .help(label)
        .disabled(bundleID == nil ? current.normalizedForAction() == fallback.normalizedForAction() : !overridden(target))
        .accessibilityIdentifier("mapping.restore")
    }

    private func behaviorRow(_ target: ShortcutEditingTarget, pane: MappingEditorPane) -> some View {
        let single = mappingConfiguration(for: target.button, trigger: .singleClick).action
        return HStack(spacing: 12) {
            HStack(spacing: 4) {
                behaviorButton("mapping.run", action: nil, target: target, pane: pane)
                if target.allowsPassthrough {
                    behaviorButton("action.direct_passthrough", action: .directPassthrough, target: target, pane: pane)
                }
                if target.trigger == .longPress {
                    behaviorButton("action.repeat_single_click", action: .repeatSingleClick, target: target, pane: pane)
                        .disabled(single == .disabled || single == .customShortcutSequence)
                }
                behaviorButton("mapping.disabled", action: .disabled, target: target, pane: pane)
            }
            .padding(4)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
            .accessibilityElement(children: .contain)
            .accessibilityLabel(localization.text("mapping.behavior"))
            .accessibilityIdentifier("mapping.behavior")
            Spacer(minLength: 0)
            restoreMappingButton(target)
        }
    }

    private func behaviorButton(_ title: String, action: ButtonAction?, target: ShortcutEditingTarget,
                                pane: MappingEditorPane) -> some View {
        let selected = pane.selection == action
        return Button {
            guard !selected else { return }
            if let action {
                chooseMappingAction(action, target: target)
            } else {
                mappingBrowsing = true
            }
        } label: {
            Text(localization.text(title))
                .font(.system(size: 15, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? Color.accentColor : Color.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.9)
                .padding(.horizontal, 8)
                .frame(width: 164, height: 42)
                .modifier(MappingSegmentStyle(selected: selected))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("mapping.behavior." + (action?.rawValue ?? "run"))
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
            HStack(spacing: 16) {
                mappingKeyTitle(target)
                    .frame(minWidth: 168, alignment: .leading)
                HStack(spacing: 4) {
                    ForEach(triggers) { trigger in
                        gestureButton(.init(button: target.button, trigger: trigger))
                    }
                }
                .padding(4)
                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
            }
            if passthroughBlocks(target) {
                blockedDetails(target)
            } else {
                let draft = model.mappingEditor.draft.flatMap { $0.target == target ? $0 : nil }
                let pane = MappingEditorPane(saved: action, browsing: mappingBrowsing, hasDraft: draft != nil)
                behaviorRow(target, pane: pane)
                Divider()
                switch pane {
                case .disabled:
                    Label(LocalizedMessage("mapping.disabled.note", arguments: [
                        target.trigger.displayName(using: localization),
                        target.button.displayName(using: localization)
                    ]).text(using: localization), systemImage: "info.circle")
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("mapping.disabled.note")
                case .actions:
                    mappingActionBrowser(target, draft: draft)
                case .passthrough:
                    Label(target.button.directPassthroughActiveNote(using: localization), systemImage: "info.circle")
                case .repeatClick:
                    Text(mappingActionSummary(for: target.button, trigger: .singleClick, detailed: true))
                        .font(.headline)
                    Text(localization.text("button_mapping.hold_repeat.help"))
                }
            }
            Spacer(minLength: 0)
        }
        .padding(AppTheme.contentPadding)
        .onExitCommand {
            if shortcutCaptureTarget != nil { return }
            if !mappingSearch.isEmpty {
                mappingSearch = ""
            } else if let draft = model.mappingEditor.draft, draft.isPending {
                if model.mappingEditor.confirmDiscard(using: localization) { cancelMappingDraft(draft) }
            } else if leaveMappingEditor() {
                mappingEditingTarget = nil
            }
        }
    }

    func cancelMappingDraft(_ draft: MappingDraft) {
        guard model.mappingEditor.draft?.id == draft.id else { return }
        model.mappingEditor.draft = nil
        mappingSaveConflict = false
        openURLTestFeedback = nil
        let filter = mappingActionFilter == .links && draft.original.action != .openURL
            ? MappingActionFilter(action: draft.original.action) ?? .basicKeys : mappingActionFilter
        selectMappingCategory(filter, target: draft.target)
    }
}

private struct MappingSegmentStyle: ViewModifier {
    let selected: Bool
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9)
        content
            .background(selected ? Color.accentColor.opacity(0.10) : Color.clear, in: shape)
            .overlay(shape.strokeBorder(selected ? Color.accentColor : Color.clear, lineWidth: 1.5))
            .opacity(isEnabled ? 1 : 0.55)
            .contentShape(Rectangle())
    }
}
