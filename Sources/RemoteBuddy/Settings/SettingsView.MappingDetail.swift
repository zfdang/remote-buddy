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

    func editorConfiguration(_ target: ShortcutEditingTarget) -> ConfiguredButtonAction {
        target.isWheel ? settings.wheelAction(for: target.button)
            : mappingConfiguration(for: target.button, trigger: target.trigger)
    }

    func openMappingEditor(_ requested: ShortcutEditingTarget) {
        guard let target = requested.resolved(for: mappingModel), leaveMappingEditor() else { return }
        if !target.isWheel { selectedRemoteButton = target.button }
        mappingEditingTarget = target
        let action = editorConfiguration(target).action
        mappingActionFilter = MappingActionFilter(action: action) ?? .basicKeys
        if action.hasMappingParameters && !passthroughBlocks(target) { beginDraft(action, target: target) }
    }

    private func beginDraft(_ action: ButtonAction, target: ShortcutEditingTarget) {
        guard let id = settings.selectedRemoteProfileID else { return }
        model.mappingEditor.draft = MappingDraft(
            profileID: id, bundleID: target.isWheel ? nil : editingApplicationBundleID, target: target,
            original: editorConfiguration(target), action: action
        )
        mappingSaveConflict = false
        openURLTestFeedback = nil
    }

    func selectMappingCategory(_ filter: MappingActionFilter, target: ShortcutEditingTarget) {
        let saved = editorConfiguration(target).action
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
        if action == .repeatSingleClick, !allowsRepeatSingleClick(for: target) { return }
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
            let configured = ConfiguredButtonAction(action: action, shortcut: nil)
            if target.isWheel {
                settings.setWheelAction(configured, for: target.button)
            } else {
                saveMappingBinding(configured, button: target.button, trigger: target.trigger)
            }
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
            HStack(spacing: 8) {
                MappingKeyIcon(button: target.button, size: 19)
                    .accessibilityHidden(true)
                Text(name)
                    .font(.system(size: 21, weight: .bold))
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 12)
            .frame(height: 42)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.12)))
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

    private var gestureBackground: Color { Color.accentColor.opacity(0.13) }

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
            .padding(.bottom, selected ? 6 : 0)
            .background(selected ? gestureBackground : Color.primary.opacity(0.045),
                        in: UnevenRoundedRectangle(topLeadingRadius: 10, bottomLeadingRadius: selected ? 0 : 10,
                                                   bottomTrailingRadius: selected ? 0 : 10, topTrailingRadius: 10))
            .overlay(alignment: .top) {
                if selected {
                    Capsule().fill(Color.accentColor).frame(height: 3).padding(.horizontal, 12)
                }
            }
            .padding(.bottom, selected ? 0 : 6)
            .contentShape(Rectangle())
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

    private func allowsRepeatSingleClick(for target: ShortcutEditingTarget) -> Bool {
        guard target.trigger == .longPress else { return false }
        let single = mappingConfiguration(for: target.button, trigger: .singleClick).action
        return single != .disabled && !single.preventsHoldRepeat
    }

    private func behaviorRow(_ target: ShortcutEditingTarget, pane: MappingEditorPane) -> some View {
        HStack(spacing: 10) {
            behaviorButton("mapping.run", action: nil, target: target, pane: pane)
            if target.allowsPassthrough {
                behaviorButton("action.direct_passthrough", action: .directPassthrough, target: target, pane: pane)
            }
            if target.trigger == .longPress {
                behaviorButton("action.repeat_single_click", action: .repeatSingleClick, target: target, pane: pane)
                    .disabled(!allowsRepeatSingleClick(for: target))
            }
            behaviorButton("mapping.disabled", action: .disabled, target: target, pane: pane)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(localization.text("mapping.behavior"))
        .accessibilityIdentifier("mapping.behavior")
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
            HStack(spacing: 6) {
                if selected { Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)) }
                Text(localization.text(title))
                    .font(.system(size: 15, weight: selected ? .semibold : .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.9)
            }
            .frame(maxWidth: .infinity, minHeight: 38)
            .modifier(MappingBehaviorStyle(selected: selected))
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
            Label(
                target.button.directPassthroughActiveNote(
                    using: localization,
                    configured: mappingConfiguration(for: target.button, trigger: .singleClick)
                ),
                systemImage: "lock.fill"
            )
            Text(localization.text("mapping.retained") + " · " +
                 mappingActionSummary(for: target.button, trigger: target.trigger, configuredAction: stored, detailed: true))
        }
    }

    static func mappingKeyDescription(
        for button: RemoteButton, access: HIDDeviceAccessMode?, singleClickOnly: Bool
    ) -> String {
        if access?.isNonExclusive == true && (button == .volumeUp || button == .volumeDown) {
            return "mapping.key.nonExclusiveVolume"
        }
        return singleClickOnly ? "mapping.key.singleClickDescription" : "mapping.key.description"
    }

    func mappingDetail(_ target: ShortcutEditingTarget) -> some View {
        let triggers = RemoteCatalog.descriptor(for: mappingModel).supportedTriggers(for: target.button)
        let action = mappingConfiguration(for: target.button, trigger: target.trigger).action
        let draft = model.mappingEditor.draft.flatMap { $0.target == target ? $0 : nil }
        let pane = MappingEditorPane(saved: action, browsing: mappingBrowsing, hasDraft: draft != nil)
        let blocked = passthroughBlocks(target)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                mappingKeyTitle(target)
                if showsGlobalOverrideBadge(for: target.button) {
                    MappingOverrideBadge()
                }
                SettingsObservedPresentation(store: model.devicePresentation) {
                    let access = settings.selectedRemoteProfile.flatMap { model.hidAccessMode(for: $0) }
                    Text(localization.text(Self.mappingKeyDescription(
                        for: target.button, access: access, singleClickOnly: triggers == [.singleClick]
                    )))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if !blocked {
                    restoreMappingButton(target)
                        .layoutPriority(1)
                }
            }
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    ForEach(triggers) { trigger in
                        gestureButton(.init(button: target.button, trigger: trigger))
                    }
                }
                Group {
                    if blocked {
                        blockedDetails(target)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        behaviorRow(target, pane: pane)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(gestureBackground, in: UnevenRoundedRectangle(
                    topLeadingRadius: target.trigger == triggers.first ? 0 : 10,
                    bottomLeadingRadius: 10, bottomTrailingRadius: 10,
                    topTrailingRadius: target.trigger == triggers.last ? 0 : 10
                ))
            }
            if !blocked {
                switch pane {
                case .disabled:
                    Label(LocalizedMessage("mapping.disabled.note", arguments: [
                        target.trigger.displayName(using: localization),
                        target.button.displayName(using: localization)
                    ]).text(using: localization), systemImage: "info.circle")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("mapping.disabled.note")
                case .actions:
                    mappingActionBrowser(target, draft: draft)
                case .passthrough:
                    let configured = mappingConfiguration(for: target.button, trigger: .singleClick)
                    VStack(alignment: .leading, spacing: 12) {
                        Label(
                            target.button.directPassthroughActiveNote(using: localization, configured: configured),
                            systemImage: "info.circle"
                        )
                        .fixedSize(horizontal: false, vertical: true)
                        if let defaultKey = target.button.defaultDirectPassthroughKey {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(localization.text("button_mapping.direct_passthrough.key_label"))
                                    .font(.system(size: 13, weight: .semibold))
                                Picker(
                                    localization.text("button_mapping.direct_passthrough.key_label"),
                                    selection: Binding<UInt16?>(
                                        get: {
                                            configured.passthroughKeyCode.flatMap {
                                                DirectPassthroughKey(rawValue: $0)?.rawValue
                                            }
                                        },
                                        set: { newValue in
                                            guard newValue != configured.passthroughKeyCode else { return }
                                            saveMappingBinding(
                                                ConfiguredButtonAction(
                                                    action: .directPassthrough,
                                                    shortcut: nil,
                                                    passthroughKeyCode: newValue
                                                ),
                                                button: target.button,
                                                trigger: .singleClick
                                            )
                                        }
                                    )
                                ) {
                                    Text(
                                        LocalizedMessage(
                                            editingApplicationBundleID != nil
                                                ? "button_mapping.direct_passthrough.key_button_default"
                                                : "button_mapping.direct_passthrough.key_default",
                                            arguments: [defaultKey.symbol(using: localization)]
                                        ).text(using: localization)
                                    )
                                    .tag(Optional<UInt16>.none)
                                    Divider()
                                    ForEach(DirectPassthroughKey.allCases) { key in
                                        Text(key.pickerOptionLabel(using: localization))
                                            .tag(Optional<UInt16>.some(key.rawValue))
                                    }
                                }
                                .pickerStyle(.menu)
                                .labelsHidden()
                                .frame(width: 240, alignment: .leading)
                                .accessibilityIdentifier("mapping.passthrough.key-picker")
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
                        }
                    }
                case .repeatClick:
                    Text(mappingActionSummary(for: target.button, trigger: .singleClick, detailed: true))
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(localization.text("button_mapping.hold_repeat.help"))
                        .fixedSize(horizontal: false, vertical: true)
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

private struct MappingBehaviorStyle: ViewModifier {
    let selected: Bool
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content
            .foregroundStyle(selected ? Color.white : Color.primary)
            .background(selected ? Color.accentColor : Color(nsColor: .controlBackgroundColor),
                        in: RoundedRectangle(cornerRadius: 8))
            .opacity(isEnabled ? 1 : 0.55)
            .contentShape(Rectangle())
    }
}
