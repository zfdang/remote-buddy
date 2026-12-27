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

    func chooseMappingAction(_ action: ButtonAction, target: ShortcutEditingTarget) {
        guard mappingEditingTarget == target, !passthroughBlocks(target),
              model.mappingEditor.confirmDiscard(using: localization) else { return }
        if action.hasMappingParameters {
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
        let source = blocked ? "mapping.retained" : (isOverride ? "mapping.override" : "mapping.inherited")
        let showSource = blocked || editingApplicationBundleID != nil
        let unassigned = !blocked && mappingConfiguration(for: target.button, trigger: target.trigger).action == .disabled
        let summary = mappingActionSummary(for: target.button, trigger: target.trigger, detailed: true)
        return Button {
            if !selected { openMappingEditor(target) }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Text(target.trigger.displayName(using: localization))
                        .font(.system(size: 16, weight: .semibold))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if blocked { Image(systemName: "lock.fill") }
                    if selected { Image(systemName: "checkmark.circle.fill") }
                }
                .foregroundStyle(selected ? Color.accentColor : Color.primary)
                Text(summary)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(unassigned || blocked ? Color.secondary : Color.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if showSource {
                    Text(localization.text(source))
                        .font(.system(size: 12))
                        .foregroundStyle(isOverride ? Color(nsColor: .systemBrown) : Color.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(selected ? Color.accentColor.opacity(0.10) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9)
                .strokeBorder(selected ? Color.accentColor : Color.clear, lineWidth: 1.5))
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
            Picker(localization.text("mapping.behavior"), selection: Binding<ButtonAction?>(
                get: { pane.selection },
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
            Spacer(minLength: 0)
            restoreMappingButton(target)
        }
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
                .fixedSize(horizontal: false, vertical: true)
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
                    mappingActionBrowser(target)
                case .parameters:
                    if let draft {
                        mappingParameterEditor(draft).id(draft.id)
                    }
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
