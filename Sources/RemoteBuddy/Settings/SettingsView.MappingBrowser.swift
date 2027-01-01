import SwiftUI

extension SettingsView {
    func mappingActionBrowser(_ target: ShortcutEditingTarget, draft: MappingDraft?) -> some View {
        let selected = editorConfiguration(target).action
        let query = mappingSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        let actions = ButtonAction.pickerActions(
            installedBundleIdentifiers: installedPresetBundleIdentifiers, current: selected,
            button: target.button, trigger: target.trigger,
            voiceModeCount: settings.voiceInputModes.entries.count
        ).filter { !target.isWheel || ShortcutWheel.allows($0) }
        let categoryActions = actions.filter { MappingActionFilter(action: $0) == mappingActionFilter }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Text(localization.text("mapping.choose")).font(.headline)
                if target.isWheel {
                    Button(localization.text("mapping.disabled")) { chooseMappingAction(.disabled, target: target) }
                        .buttonStyle(.link)
                        .disabled(selected == .disabled && draft == nil)
                }
                Spacer()
                HStack(spacing: 6) {
                    Button { mappingSearchFocused = true } label: {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut("f", modifiers: .command)
                    .accessibilityLabel(localization.text("mapping.search"))
                    TextField(localization.text("mapping.search"), text: $mappingSearch)
                        .textFieldStyle(.plain)
                        .focused($mappingSearchFocused)
                        .accessibilityIdentifier("mapping.search")
                    if !mappingSearch.isEmpty {
                        Button { mappingSearch = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain)
                            .accessibilityLabel(localization.text("common.action.clear"))
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .frame(width: 246)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
            }
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(MappingActionFilter.allCases) { filter in
                        let active = query.isEmpty && mappingActionFilter == filter
                        Button {
                            selectMappingCategory(filter, target: target)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: filter.icon).frame(width: 17)
                                Text(localization.text(filter.localizationKey))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.88)
                                Spacer(minLength: 0)
                                if active { Image(systemName: "chevron.right").font(.caption) }
                            }
                            .font(.system(size: 13, weight: active ? .semibold : .regular))
                            .foregroundStyle(active ? Color.accentColor : Color.primary)
                            .padding(.horizontal, 10)
                            .frame(minHeight: target.isWheel ? 30 : 36)
                            .background(active ? Color.accentColor.opacity(0.12) : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 8))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(active ? .isSelected : [])
                        .accessibilityIdentifier("mapping.filter." + filter.rawValue)
                    }
                }
                .frame(width: localization.locale.language.languageCode?.identifier == "zh" ? 156 : 184)
                Divider()
                VStack(spacing: 10) {
                    // Keep the form and its local field state mounted while searching.
                    ZStack(alignment: .topLeading) {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 14) {
                                if categoryActions.isEmpty {
                                    Text(localization.text("mapping.empty")).foregroundStyle(.secondary)
                                } else {
                                    mappingCategoryContent(target, filter: mappingActionFilter, actions: categoryActions,
                                                           selected: selected, draft: draft)
                                }
                            }
                            .padding(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .id(mappingActionFilter)
                        .opacity(query.isEmpty ? 1 : 0)
                        .disabled(!query.isEmpty)
                        .allowsHitTesting(query.isEmpty)
                        .accessibilityHidden(!query.isEmpty)
                        if !query.isEmpty {
                            mappingSearchResults(target, actions: actions,
                                                 selected: draft?.value.action ?? selected, query: query)
                        }
                    }
                    if let draft, draft.isPending || mappingSaveConflict {
                        Divider()
                        mappingDraftFooter(draft, searching: !query.isEmpty)
                    }
                }
            }
            if !target.isWheel && target.trigger == .singleClick && selected != .directPassthrough &&
                mappingConfiguration(for: target.button, trigger: .doubleClick).action != .disabled {
                Text(localization.text("button_mapping.single_click.help")).font(.callout).foregroundStyle(.secondary)
            } else if target.trigger == .doubleClick && selected != .disabled {
                Text(localization.text("button_mapping.double_click.effect")).font(.callout).foregroundStyle(.secondary)
            } else if target.trigger == .longPress && selected != .disabled && selected != .repeatSingleClick {
                Text(localization.text("button_mapping.long_press.effect")).font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private func mappingSearchResults(_ target: ShortcutEditingTarget, actions: [ButtonAction],
                                      selected: ButtonAction, query: String) -> some View {
        let results = actions.filter {
            MappingActionFilter(action: $0) != nil && MappingActionFilter.matches($0, query: query, using: localization)
        }
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if results.isEmpty {
                    Text(localization.text("mapping.empty")).foregroundStyle(.secondary)
                }
                ForEach(MappingActionFilter.allCases) { filter in
                    let matches = results.filter { MappingActionFilter(action: $0) == filter }
                    if !matches.isEmpty {
                        Text(localization.text(filter.localizationKey)).font(.headline)
                        actionChoices(target, filter: filter, actions: matches, selected: selected, grouped: false)
                    }
                }
            }
            .padding(2)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .id(query)
    }

    @ViewBuilder
    private func mappingCategoryContent(_ target: ShortcutEditingTarget, filter: MappingActionFilter,
                                        actions: [ButtonAction], selected: ButtonAction, draft: MappingDraft?) -> some View {
        let highlighted = draft?.value.action ?? selected
        // Keep the custom app control and its panel together above the installed apps.
        if filter == .applications {
            actionChoices(target, filter: filter, actions: [.openCustomApplication], selected: highlighted, grouped: true)
        } else if filter != .links || draft == nil {
            actionChoices(target, filter: filter, actions: actions, selected: highlighted, grouped: true)
        }
        if let draft {
            mappingParameterEditor(draft).id(draft.id)
        }
        if filter == .applications {
            let presets = actions.filter { $0 != .openCustomApplication }
            if !presets.isEmpty {
                actionChoices(target, filter: filter, actions: presets, selected: highlighted, grouped: true)
            }
        }
    }

    @ViewBuilder
    private func actionChoices(_ target: ShortcutEditingTarget, filter: MappingActionFilter, actions: [ButtonAction],
                               selected: ButtonAction, grouped: Bool) -> some View {
        let choose: (ButtonAction) -> Void = { chooseMappingAction($0, target: target) }
        if filter == .commonPhrases {
            CommonPhrasesActionRow(actions: actions, selectedAction: selected, onSelect: choose,
                                   onEditCommonPhrases: { selectSection(.commonPhrases) })
        } else {
            let groups = grouped && (filter == .basicKeys || filter == .systemAndMedia)
                ? actions.map(MappingActionFilter.groupKey).reduce(into: [String]()) {
                    if !$0.contains($1) { $0.append($1) }
                } : [""]
            if actions.contains(.cycleVoiceInputMode) {
                let modes = settings.voiceInputModes
                HStack(spacing: 10) {
                    if let current = modes.active, modes.entries.count > 1 {
                        let next = modes.entries[(modes.activeIndex + 1) % modes.entries.count]
                        Text(current.displayName(using: localization) + " → " + next.displayName(using: localization))
                    } else {
                        Text(localization.text("voice_mode.need_more"))
                    }
                    Button(localization.text("voice_mode.title")) { selectSection(.integration) }
                        .buttonStyle(.link)
                        .fixedSize()
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }
            ForEach(groups, id: \.self) { group in
                VStack(alignment: .leading, spacing: 6) {
                    if !group.isEmpty {
                        Text(localization.text(group)).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                    }
                    mappingActionGrid(
                        filter: filter,
                        actions: group.isEmpty ? actions : actions.filter { MappingActionFilter.groupKey(for: $0) == group },
                        selectedAction: selected, installedBundleIdentifiers: installedPresetBundleIdentifiers,
                        onSelect: choose
                    )
                }
            }
        }
    }
}
