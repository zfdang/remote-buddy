import AppKit
import Combine
import CoreBluetooth
import SwiftUI
import UniformTypeIdentifiers

struct OpenURLTestFeedback: Equatable {
    let button: RemoteButton
    let trigger: ButtonTrigger
    let urlString: String
    let succeeded: Bool
}

struct RunScriptTestFeedback: Equatable {
    let button: RemoteButton
    let trigger: ButtonTrigger
    let scriptPath: String
    let failureDetail: String?
}

extension SettingsView {
    func mappingTriggerEditor(
        _ button: RemoteButton,
        trigger: ButtonTrigger
    ) -> some View {
        let configured = mappingConfiguration(for: button, trigger: trigger)
        let isDirectPassthroughActive = mappingConfiguration(for: button, trigger: .singleClick).action == .directPassthrough
        let installedBundleIdentifiers = PresetApplication.installedBundleIdentifiers
        let visibleFilters = MappingActionFilter.visibleCases(for: button, trigger: trigger)
        let activeFilter = visibleFilters.contains(mappingActionFilter) ? mappingActionFilter : (visibleFilters.first ?? .basicKeys)
        let actions = ButtonAction.pickerActions(
            installedBundleIdentifiers: installedBundleIdentifiers,
            current: configured.action,
            button: button,
            trigger: trigger
        ).filter { $0 != .disabled && $0 != .repeatSingleClick }
        return VStack(alignment: .leading, spacing: 16) {
            if trigger != .singleClick && isDirectPassthroughActive {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(.blue)
                        .font(.system(size: 16))
                    Text(localization.text("button_mapping.direct_passthrough.active_note"))
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            } else {
                if trigger == .longPress {
                    let isHoldRepeatSelected = configured.action == .repeatSingleClick
                    Button {
                        setMappingAction(.repeatSingleClick, for: button, trigger: .longPress)
                        shortcutCaptureTarget = nil
                        applicationShortcutCaptureProfileID = nil
                    } label: {
                        Label(localization.text("action.repeat_single_click"), systemImage:
                            isHoldRepeatSelected ? "checkmark.circle.fill" : "circle")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("button-mapping.hold-repeat")
                    .accessibilityAddTraits(isHoldRepeatSelected ? .isSelected : [])
                    Text(localization.text("button_mapping.hold_repeat.help"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }

                mappingActionFilterControl(filters: visibleFilters, activeFilter: activeFilter)

                let currentCategory = activeFilter.category
                let groupedActions = actions.filter { $0.category == currentCategory }
                if !groupedActions.isEmpty {
                    mappingActionGroup(
                        category: currentCategory,
                        actions: groupedActions,
                        selectedAction: configured.action,
                        installedBundleIdentifiers: installedBundleIdentifiers,
                        onSelect: { action in
                            applicationShortcutCaptureProfileID = nil
                            if action == .customShortcut {
                                shortcutCaptureTarget = ShortcutEditingTarget(button: button, trigger: trigger)
                            } else {
                                setMappingAction(action, for: button, trigger: trigger)
                                shortcutCaptureTarget = nil
                            }
                        }
                    )

                    if currentCategory == .applications, configured.action == .openCustomApplication {
                        customApplicationEditor(
                            button: button,
                            trigger: trigger,
                            configured: configured
                        )
                    }

                    if currentCategory == .custom, configured.action == .customShortcut {
                        inlineShortcutEditor(
                            button: button,
                            trigger: trigger,
                            configured: configured
                        )
                    }

                    if currentCategory == .custom, configured.action == .openURL {
                        inlineURLEditor(
                            button: button,
                            trigger: trigger,
                            configured: configured
                        )
                    }

                    if currentCategory == .custom, configured.action == .runScript {
                        inlineScriptEditor(
                            button: button,
                            trigger: trigger,
                            configured: configured
                        )
                    }
                }

                if trigger == .doubleClick && configured.action != .disabled {
                    Text(localization.text("button_mapping.double_click.effect"))
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                } else if trigger == .longPress && configured.action != .disabled && configured.action != .repeatSingleClick {
                    Text(localization.text("button_mapping.long_press.effect"))
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                } else if trigger == .singleClick {
                    Text(localization.text("button_mapping.single_click.help"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .sheet(isPresented: Binding(
            get: { shortcutCaptureTarget == ShortcutEditingTarget(button: button, trigger: trigger) },
            set: { if !$0 { shortcutCaptureTarget = nil } }
        )) {
            KeyboardShortcutEditor(shortcut: configured.shortcut, purpose: .mapping, onSelect: { shortcut in
                setMappingShortcut(shortcut, for: button, trigger: trigger)
                shortcutCaptureTarget = nil
            }, onCancel: { shortcutCaptureTarget = nil })
        }
    }

    private func mappingActionFilterControl(filters: [MappingActionFilter], activeFilter: MappingActionFilter) -> some View {
        HStack(spacing: 8) {
            ForEach(filters) { filter in
                let isSelected = activeFilter == filter
                Button {
                    guard mappingActionFilter != filter else { return }
                    mappingActionFilter = filter
                } label: {
                    Text(localization.text(filter.localizationKey))
                        .font(.system(size: 14, weight: isSelected ? .semibold : .medium))
                        .lineLimit(1)
                        .foregroundStyle(
                            isSelected
                                ? Color(nsColor: .alternateSelectedControlTextColor)
                                : Color.secondary
                        )
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(
                            isSelected ? Color.accentColor : Color.clear,
                            in: Capsule()
                        )
                        .overlay {
                            Capsule()
                                .stroke(
                                    isSelected ? Color.clear : Color.secondary.opacity(0.22),
                                    lineWidth: 1
                                )
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(8)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder
    private func mappingActionGroup(
        category: ButtonActionCategory,
        actions: [ButtonAction],
        selectedAction: ButtonAction,
        installedBundleIdentifiers: Set<String>,
        onSelect: @escaping (ButtonAction) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(localization.text(category.localizationKey))
                .font(.system(size: 14, weight: .semibold))

            mappingActionGrid(
                actions: actions,
                selectedAction: selectedAction,
                installedBundleIdentifiers: installedBundleIdentifiers,
                onSelect: onSelect
            )

            if category == .directPassthrough {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(Color.accentColor)
                        .font(.system(size: 16))
                    Text(localization.text("action.direct_passthrough.help"))
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    private func mappingActionGrid(
        actions: [ButtonAction],
        selectedAction: ButtonAction,
        installedBundleIdentifiers: Set<String>,
        onSelect: @escaping (ButtonAction) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 164), spacing: 8)],
                alignment: .leading,
                spacing: 8
            ) {
                ForEach(actions) { action in
                    let unavailableApplication = action.presetApplication.map {
                        !$0.isInstalled(in: installedBundleIdentifiers)
                    } ?? false
                    Button {
                        onSelect(action)
                    } label: {
                        mappingActionLabel(
                            title: action.displayName(using: localization) +
                                (unavailableApplication
                                    ? localization.text("common.suffix.not_installed")
                                    : ""),
                            shortcutLabel: action.shortcutDisplayLabel,
                            isSelected: selectedAction == action,
                            systemImage: selectedAction == action ? "checkmark.circle.fill" : "circle"
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selectedAction == action ? .isSelected : [])
                    .disabled(unavailableApplication)
                }
                if actions.contains(.openCommonPhrases) {
                    Button {
                        selectSection(.commonPhrases)
                    } label: {
                        mappingActionLabel(
                            title: localization.text("common_phrases.adjust"),
                            isSelected: false,
                            systemImage: "slider.horizontal.3"
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("common-phrases-adjust")
                }
            }
        }
    }

    private func mappingActionLabel(
        title: String,
        shortcutLabel: String? = nil,
        isSelected: Bool,
        systemImage: String
    ) -> some View {
        HStack(spacing: 7) {
            Image(systemName: systemImage)
                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
            Text(title).lineLimit(2).truncationMode(.tail)
            Spacer(minLength: 4)
            if let shortcutLabel {
                Text(shortcutLabel)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(
                        isSelected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.06),
                        in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                    )
                    .fixedSize()
            }
        }
        .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
        .background(
            isSelected ? Color.accentColor.opacity(0.13) : Color.primary.opacity(0.045),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(isSelected ? Color.accentColor.opacity(0.55) : Color.secondary.opacity(0.16))
        }
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    @ViewBuilder
    private func inlineShortcutEditor(
        button: RemoteButton,
        trigger: ButtonTrigger,
        configured: ConfiguredButtonAction
    ) -> some View {
        let target = ShortcutEditingTarget(button: button, trigger: trigger)
        HStack(spacing: 10) {
            Text(configured.shortcut?.detailedDisplayName(using: localization, showsModifierSymbols: true)
                 ?? localization.text("shortcut.editor.not_recorded"))
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(localization.text("shortcut.keyboard.choose")) {
                applicationShortcutCaptureProfileID = nil
                shortcutCaptureTarget = target
            }
            .compatibilityButtonStyle(.standard)
            Button(localization.text("common.action.clear")) {
                setMappingShortcut(nil, for: button, trigger: trigger)
            }
            .compatibilityButtonStyle(.standard)
            .disabled(configured.shortcut == nil)
        }
        .padding(12)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))

    }

    @ViewBuilder
    private func inlineURLEditor(
        button: RemoteButton,
        trigger: ButtonTrigger,
        configured: ConfiguredButtonAction
    ) -> some View {
        let rawInput = configured.urlString ?? ""
        let trimmed = CustomActionURLPolicy.normalizedInput(rawInput)
        let validatedURL = CustomActionURLPolicy.validatedURL(from: rawInput)
        VStack(alignment: .leading, spacing: 10) {
            Text(localization.text("open_url.input_title"))
                .font(.system(size: 14, weight: .semibold))

            TextField(
                localization.text("open_url.placeholder"),
                text: Binding(
                    get: { configured.urlString ?? "" },
                    set: { setMappingURLString($0, for: button, trigger: trigger) }
                )
            )
            .textFieldStyle(.roundedBorder)
            .font(.system(size: 13))
            .accessibilityIdentifier("button-mapping.open-url-field")

            if trimmed != nil && validatedURL == nil {
                Label(localization.text("open_url.invalid_hint"), systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            } else if openURLTestFeedback?.button == button,
                      openURLTestFeedback?.trigger == trigger,
                      openURLTestFeedback?.urlString == rawInput,
                      openURLTestFeedback?.succeeded == false {
                Label(localization.text("open_url.test_failed"), systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(localization.text("open_url.help"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                Button(localization.text("open_url.shortcuts_template")) {
                    openURLTestFeedback = nil
                    setMappingURLString("shortcuts://run-shortcut?name=", for: button, trigger: trigger)
                }
                .compatibilityButtonStyle(.standard)

                Spacer()

                Button(localization.text("common.action.clear")) {
                    openURLTestFeedback = nil
                    setMappingURLString(nil, for: button, trigger: trigger)
                }
                .compatibilityButtonStyle(.standard)
                .disabled(trimmed == nil)

                Button(localization.text("open_url.test")) {
                    let succeeded = KeyboardInjector.send(.openURL, urlString: configured.urlString)
                    openURLTestFeedback = OpenURLTestFeedback(
                        button: button,
                        trigger: trigger,
                        urlString: rawInput,
                        succeeded: succeeded
                    )
                }
                .compatibilityButtonStyle(.prominent)
                .disabled(validatedURL == nil)
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder
    private func inlineScriptEditor(
        button: RemoteButton,
        trigger: ButtonTrigger,
        configured: ConfiguredButtonAction
    ) -> some View {
        let rawInput = configured.scriptPath ?? ""
        let trimmed = CustomScriptPathPolicy.normalizedInput(rawInput)
        let validatedPath = CustomScriptPathPolicy.validatedPath(from: rawInput)
        VStack(alignment: .leading, spacing: 10) {
            Text(localization.text("run_script.input_title"))
                .font(.system(size: 14, weight: .semibold))

            TextField(
                localization.text("run_script.placeholder"),
                text: Binding(
                    get: { configured.scriptPath ?? "" },
                    set: { setMappingScriptPath($0, for: button, trigger: trigger) }
                )
            )
            .textFieldStyle(.roundedBorder)
            .font(.system(size: 13))
            .accessibilityIdentifier("button-mapping.run-script-field")

            if trimmed != nil && validatedPath == nil {
                Label(localization.text("run_script.invalid_hint"), systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            } else if runScriptTestFeedback?.button == button,
                      runScriptTestFeedback?.trigger == trigger,
                      runScriptTestFeedback?.scriptPath == rawInput,
                      let failureDetail = runScriptTestFeedback?.failureDetail {
                Label(failureDetail, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(localization.text("run_script.help"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                Button(localization.text("run_script.choose_path")) {
                    chooseScriptPath(for: button, trigger: trigger)
                }
                .compatibilityButtonStyle(.standard)

                Spacer()

                Button(localization.text("common.action.clear")) {
                    runScriptTestFeedback = nil
                    setMappingScriptPath(nil, for: button, trigger: trigger)
                }
                .compatibilityButtonStyle(.standard)
                .disabled(trimmed == nil)

                Button(localization.text("run_script.test")) {
                    runScriptTest(for: button, trigger: trigger, configured: configured, rawInput: rawInput)
                }
                .compatibilityButtonStyle(.prominent)
                .disabled(validatedPath == nil)
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
    }

    private func chooseScriptPath(for button: RemoteButton, trigger: ButtonTrigger) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.treatsFilePackagesAsDirectories = true
        panel.message = localization.text("run_script.choose_path_message")
        panel.prompt = localization.text("run_script.choose_path")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        runScriptTestFeedback = nil
        setMappingScriptPath(url.path, for: button, trigger: trigger)
    }

    private func runScriptTest(
        for button: RemoteButton,
        trigger: ButtonTrigger,
        configured: ConfiguredButtonAction,
        rawInput: String
    ) {
        runScriptTestFeedback = nil
        _ = ScriptCommandRunner.run(path: configured.scriptPath) { result in
            DispatchQueue.main.async {
                switch result {
                case .success:
                    runScriptTestFeedback = RunScriptTestFeedback(
                        button: button,
                        trigger: trigger,
                        scriptPath: rawInput,
                        failureDetail: nil
                    )
                case let .failure(reason):
                    runScriptTestFeedback = RunScriptTestFeedback(
                        button: button,
                        trigger: trigger,
                        scriptPath: rawInput,
                        failureDetail: reason.localizedDetail(using: localization)
                    )
                }
            }
        }
    }

    @ViewBuilder
    private func customApplicationEditor(
        button: RemoteButton,
        trigger: ButtonTrigger,
        configured: ConfiguredButtonAction
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {

            Text(localization.text("custom_application.target"))
                .font(.system(size: 14, weight: .semibold))

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 150), spacing: 8)],
                alignment: .leading,
                spacing: 8
            ) {
                ForEach(settings.customApplicationProfiles) { profile in
                    profileSelectionButton(
                        profile,
                        selected: configured.applicationProfileID == profile.id
                    ) {
                        setMappingApplicationProfileID(profile.id, for: button, trigger: trigger)
                    }
                }

                Button {
                    chooseCustomApplication(for: button, trigger: trigger)
                } label: {
                    Label(localization.text("custom_application.add"), systemImage: "plus")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .compatibilityButtonStyle(.standard)
            }

            if let profile = settings.customApplicationProfile(id: configured.applicationProfileID) {
                Divider()

                Text(localization.text("custom_application.focus_strategy"))
                    .font(.system(size: 14, weight: .semibold))

                HStack(spacing: 8) {
                    ForEach(CustomApplicationFocusStrategy.allCases) { strategy in
                        Button {
                            var updated = profile
                            updated.focusStrategy = strategy
                            settings.updateCustomApplicationProfile(updated)
                            applicationShortcutCaptureProfileID = nil
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: profile.focusStrategy == strategy ? "checkmark.circle.fill" : "circle")
                                Text(strategy.displayName(using: localization))
                                    .lineLimit(1)
                            }
                            .font(.system(size: 13, weight: profile.focusStrategy == strategy ? .semibold : .regular))
                            .frame(maxWidth: .infinity, minHeight: 36)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(profile.focusStrategy == strategy ? Color.accentColor : Color.primary)
                        .background(
                            profile.focusStrategy == strategy
                                ? Color.accentColor.opacity(0.12)
                                : Color.primary.opacity(0.04),
                            in: RoundedRectangle(cornerRadius: 8)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(
                                    profile.focusStrategy == strategy
                                        ? Color.accentColor.opacity(0.5)
                                        : Color.secondary.opacity(0.16)
                                )
                        }
                    }
                }

                if profile.focusStrategy == .keyboardShortcut {
                    inlineApplicationShortcutEditor(profile)
                }

                if profile.focusStrategy == .recordedAccessibility {
                    accessibilityLearningEditor(profile)
                }

                HStack {
                    Spacer()
                    Button(localization.text("custom_application.test")) {
                        _ = KeyboardInjector.send(
                            .openCustomApplication,
                            applicationProfile: profile
                        )
                    }
                    .compatibilityButtonStyle(.prominent)
                }
            } else {
                Text(localization.text("custom_application.not_configured"))
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
    }

    private func profileSelectionButton(
        _ profile: CustomApplicationProfile,
        selected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: selected ? "checkmark.circle.fill" : "app")
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                Text(profile.displayName)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
            }
            .font(.system(size: 13, weight: selected ? .semibold : .regular))
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
            .background(
                selected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.04),
                in: RoundedRectangle(cornerRadius: 8)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .stroke(selected ? Color.accentColor.opacity(0.5) : Color.secondary.opacity(0.16))
            }
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func inlineApplicationShortcutEditor(_ profile: CustomApplicationProfile) -> some View {
        let contextID = "application-\(profile.id.uuidString)"
        VStack(alignment: .leading, spacing: 10) {
            Text(localization.text("custom_application.shortcut.editor_instructions"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)

            if applicationShortcutCaptureProfileID == profile.id {
                HStack(spacing: 10) {
                    Label(localization.text("shortcut.editor.recording_prompt"), systemImage: "keyboard.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .fixedSize(horizontal: false, vertical: true)

                    Spacer(minLength: 10)

                    Button(localization.text("common.action.cancel")) {
                        applicationShortcutCaptureProfileID = nil
                    }
                    .compatibilityButtonStyle(.standard)
                }
                .padding(12)
                .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))

                ShortcutCaptureView(
                    onCapture: { shortcut in
                        guard var updated = settings.customApplicationProfile(id: profile.id) else { return }
                        updated.focusShortcut = shortcut
                        settings.updateCustomApplicationProfile(updated)
                        AppLogger.shared.write("SHORTCUT CAPTURE completed target=application_focus")
                        shortcutCaptureFeedback = ShortcutCaptureFeedback(
                            contextID: contextID,
                            result: .succeeded
                        )
                        applicationShortcutCaptureProfileID = nil
                    },
                    onFailure: { failure in
                        AppLogger.shared.write("SHORTCUT CAPTURE failed reason=\(failure)")
                        shortcutCaptureFeedback = ShortcutCaptureFeedback(
                            contextID: contextID,
                            result: .failed(failure)
                        )
                        applicationShortcutCaptureProfileID = nil
                        if failure == .accessibilityPermissionRequired {
                            _ = KeyboardInjector.requestAccessibilityAccess()
                        }
                    }
                )
                .frame(height: 1)
            } else {
                HStack(spacing: 10) {
                    Label {
                        Text(
                            profile.focusShortcut?.displayName(using: localization) ??
                                localization.text("shortcut.editor.not_recorded")
                        )
                    } icon: {
                        Image(systemName: profile.focusShortcut == nil ? "keyboard" : "keyboard.badge.checkmark")
                            .foregroundStyle(profile.focusShortcut == nil ? Color.secondary : Color.green)
                    }
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .foregroundStyle(profile.focusShortcut == nil ? Color.secondary : Color.primary)
                    .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading)
                    .padding(.horizontal, 12)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 9))

                    Button(localization.text(profile.focusShortcut == nil ? "shortcut.action.record" : "shortcut.action.record_again")) {
                        shortcutCaptureTarget = nil
                        shortcutCaptureFeedback = nil
                        applicationShortcutCaptureProfileID = profile.id
                    }
                    .compatibilityButtonStyle(.prominent)

                    Button(localization.text("common.action.clear")) {
                        var updated = profile
                        updated.focusShortcut = nil
                        settings.updateCustomApplicationProfile(updated)
                        shortcutCaptureFeedback = nil
                    }
                    .compatibilityButtonStyle(.standard)
                    .disabled(profile.focusShortcut == nil)
                }

                shortcutCaptureFeedbackView(contextID: contextID)
            }
        }
    }
}
