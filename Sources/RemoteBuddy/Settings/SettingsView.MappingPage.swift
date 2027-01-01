import AppKit
import Combine
import CoreBluetooth
import SwiftUI
import UniformTypeIdentifiers

struct MappingPanelButton: View {
    enum Panel { case phrases, wheel }

    @EnvironmentObject private var localization: LocalizationStore
    let panel: Panel
    let onEdit: (Panel) -> Void

    var body: some View {
        Button { onEdit(panel) } label: {
            switch panel {
            case .phrases:
                Label(localization.text("common_phrases.title"), systemImage: "quote.bubble")
            case .wheel:
                HStack {
                    WheelIcon()
                    Text(localization.text("wheel.title"))
                }
            }
        }
        .compatibilityButtonStyle(.standard)
        .fixedSize()
        .help(localization.text(panel == .phrases ? "common_phrases.adjust" : "wheel.edit"))
    }
}

extension SettingsView {
    func editMappingPanel(_ panel: MappingPanelButton.Panel) {
        switch panel {
        case .phrases: selectSection(.commonPhrases)
        case .wheel: openMappingEditor(.init(button: .up, trigger: .singleClick, isWheel: true))
        }
    }

    /// Bundle identifier of the application whose per-app overrides are being edited on the
    /// selected remote, or `nil` when editing the selected remote's default mapping.
    var editingApplicationBundleID: String? {
        guard let bundleID = mappingApplicationBundleID,
              settings.applicationButtonProfiles[bundleID] != nil
        else { return nil }
        return bundleID
    }

    func showsGlobalOverrideBadge(for button: RemoteButton) -> Bool {
        editingApplicationBundleID == nil && settings.hasApplicationOverride(for: button)
    }

    func mappingConfiguration(for button: RemoteButton, trigger: ButtonTrigger) -> ConfiguredButtonAction {
        if let bundleID = editingApplicationBundleID {
            return settings.applicationScopedAction(bundleID: bundleID, button: button, trigger: trigger)
        }
        return settings.configuredBaseAction(for: button, trigger: trigger)
    }

    func saveMappingBinding(_ configured: ConfiguredButtonAction, button: RemoteButton, trigger: ButtonTrigger) {
        if let bundleID = editingApplicationBundleID {
            settings.setApplicationScopedAction(configured, bundleID: bundleID, button: button, trigger: trigger)
            return
        }
        settings.setBaseBinding(configured, for: button, trigger: trigger, profileID: settings.selectedRemoteProfileID)
    }

    private var isSelectedChromecastBluetoothLogRecovery: Bool {
        guard let profile = settings.selectedRemoteProfile else { return false }
        return RemoteCatalog.descriptor(for: profile.model).supportsBluetoothLogKeyRecovery &&
            settings.hidInputMode(for: settings.selectedRemoteProfileID) == .bluetoothLogRecovery
    }

    private var mappingPageHeader: some View {
        let model = settings.selectedRemoteProfile?.model
        let descriptor = model.map(RemoteCatalog.descriptor(for:))
        let subtitleKey: String? = if isSelectedChromecastBluetoothLogRecovery {
            "button_mapping.google.btle_log_subtitle"
        } else {
            descriptor?.mappingPageSubtitleKey
        }
        return VStack(alignment: .leading, spacing: 6) {
            PageHeader(
                title: localization.text("button_mapping.page.title"),
                linkTitle: localization.text("button_mapping.faq_link"),
                linkDestination: AppLinks.buttonMappingFAQ(for: localization.locale),
                linkAccessibilityIdentifier: "button-mapping.faq-link"
            )
            .fixedSize(horizontal: true, vertical: false)
            if let subtitleKey {
                Text(localization.text(subtitleKey))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    var mappingPage: some View {
        hardwareMappingPage {
            if let headerNoteKey = settings.selectedRemoteProfile.flatMap({
                RemoteCatalog.descriptor(for: $0.model).mappingCanvasHeaderNoteKey
            }) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)
                    Text(localization.text(headerNoteKey))
                        .foregroundStyle(.primary)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.system(size: 14, weight: .medium))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            }
            RemoteMappingCanvas(
                selectedButton: $selectedRemoteButton,
                remoteInput: model.remoteInput,
                voiceActive: model.isStreaming,
                actionSummary: { button, trigger in mappingActionSummary(for: button, trigger: trigger) },
                actionHelpSummary: { button, trigger in mappingActionSummary(for: button, trigger: trigger, detailed: true) },
                onEdit: { button, trigger in
                    openMappingEditor(.init(button: button, trigger: trigger))
                },
                onVoiceSettings: { selectSection(.integration) },
                remoteModel: settings.selectedRemoteProfile?.model ?? .unknown,
                showsGlobalOverrideBadge: showsGlobalOverrideBadge(for:),
                isOverridden: { button, trigger in
                    guard let bundleID = editingApplicationBundleID else { return false }
                    return settings.isApplicationOverride(bundleID: bundleID, button: button, trigger: trigger)
                }
            )
        }
    }


    private func hardwareMappingPage<HardwareCanvas: View>(
        @ViewBuilder hardwareCanvas: @escaping () -> HardwareCanvas
    ) -> some View {
        VStack(spacing: 0) {
            if mappingEditingTarget?.isWheel == true {
                wheelEditorHeader
            } else if mappingEditingTarget != nil {
                mappingDetailHeader
            } else {
                HStack(alignment: .center, spacing: 14) {
                    mappingPageHeader
                    mappingDevicePicker
                        .layoutPriority(1)
                    MappingPanelButton(panel: .phrases, onEdit: editMappingPanel)
                        .accessibilityIdentifier("mapping.open-common-phrases")
                    MappingPanelButton(panel: .wheel, onEdit: editMappingPanel)
                        .disabled(settings.selectedRemoteProfileID == nil)
                        .accessibilityIdentifier("mapping.open-wheel")
                    BackupMenu(settings: settings, scope: editingApplicationBundleID)
                }
                .padding(.horizontal, AppTheme.contentPadding)
                .padding(.vertical, 12)
            }
            Divider().reportUpdateCompletionHeaderDivider()
            persistenceFailureBanner
            // Keep the overview mounted to preserve its precise scroll position on return.
            ZStack(alignment: .top) {
                ScrollView {
                    VStack(spacing: 16) {
                        if SettingsPageBehavior.canEditButtonMappings(remoteProfiles: settings.remoteDeviceProfiles) {
                            mappingApplicationScopeBar
                            hardwareCanvas()
                            if editingApplicationBundleID == nil { mappingResetAllDefaultsSection }
                        } else {
                            mappingEmptyDeviceState
                        }
                    }
                    .padding(AppTheme.contentPadding)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .id(settings.selectedRemoteProfileID)
                .compatibilityScrollEdgeEffect()
                .opacity(mappingEditingTarget == nil ? 1 : 0)
                .allowsHitTesting(mappingEditingTarget == nil)
                .disabled(mappingEditingTarget != nil)
                .accessibilityHidden(mappingEditingTarget != nil)

                if let target = mappingEditingTarget {
                    if target.isWheel {
                        wheelEditor(target).id(target.id)
                    } else {
                        mappingDetail(target).id(target.id)
                    }
                }
            }
        }
        .onAppear {
            if let target = mappingEditingTarget { openMappingEditor(target) }
        }
        .onChange(of: settings.selectedRemoteProfileID) { _, id in
            // Only the editor's picker should redirect an edit to another remote.
            let target = id == requestedMappingProfileID ? mappingEditingTarget?.resolved(for: mappingModel) : nil
            requestedMappingProfileID = nil
            mappingApplicationBundleID = target == nil ? nil : editingApplicationBundleID
            pendingRemoveApplicationBundleID = nil
            pendingMappingCopy = nil
            mappingCopyFeedback = nil
            mappingEditingTarget = nil
            resetMappingEditor()
            if let target { openMappingEditor(target) }
        }
    }

    @ViewBuilder
    private var persistenceFailureBanner: some View {
        if let summary = PersistenceFailureNotice.visibleSummary(
            for: settings.persistenceFailedSettingKeys,
            dismissed: settings.persistenceFailureNoticeDismissed,
            localize: localization.text
        ) {
            settingsNoticeBanner(
                titleKey: PersistenceFailureNotice.titleKey,
                summary: summary,
                detailKeys: [PersistenceFailureNotice.detailKey],
                onDismiss: { settings.dismissPersistenceFailureNotice() }
            )
        }
    }

    private func settingsNoticeBanner(
        titleKey: String,
        summary: String,
        detailKeys: [String],
        onDismiss: @escaping () -> Void
    ) -> some View {
        GlassPanel {
            HStack(alignment: .top, spacing: 11) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.orange)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 5) {
                    Text(localization.text(titleKey))
                        .font(.system(size: 12, weight: .semibold))
                    Text(summary)
                        .font(.system(size: 12))
                    ForEach(detailKeys, id: \.self) { detailKey in
                        Text(localization.text(detailKey))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(localization.text("notice.accessibility.dismiss"))
                .accessibilityIdentifier("settings.notice.dismiss")
            }
        }
    }

    private var mappingResetAllDefaultsSection: some View {
        GlassPanel {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(localization.text("button_mapping.restore_all.title"))
                        .font(.system(size: 13, weight: .semibold))
                    Text(localization.text("button_mapping.restore_all.hint"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 16)
                Button(role: .destructive) {
                    isShowingRestoreAllDefaultsAlert = true
                } label: {
                    Label(
                        localization.text("button_mapping.action.restore_all_defaults"),
                        systemImage: "arrow.counterclockwise"
                    )
                    .foregroundStyle(.red)
                }
                .compatibilityButtonStyle(.standard)
            }
        }
        .alert(
            localization.text("button_mapping.restore_all.confirm_title"),
            isPresented: $isShowingRestoreAllDefaultsAlert
        ) {
            Button(
                localization.text("button_mapping.restore_all.confirm_action"),
                role: .destructive
            ) {
                settings.resetBindings()
                selectedRemoteButton = .ok
                mappingEditingTarget = nil
                resetMappingEditor()
            }
            Button(localization.text("common.action.cancel"), role: .cancel) {}
        } message: {
            Text(localization.text("button_mapping.restore_all.confirm_message"))
        }
    }

    private var mappingEmptyDeviceState: some View {
        ContentUnavailableView {
            Label(localization.text("button_mapping.empty.title"), systemImage: "appletvremote.gen4")
        } description: {
            Text(localization.text("button_mapping.empty.detail"))
        } actions: {
            Button {
                SettingsPageBehavior.beginDeviceSetup(settings: settings)
            } label: {
                Label(localization.text("connection.action.add_device"), systemImage: "plus")
            }
            .compatibilityButtonStyle(.prominent)
            .controlSize(.large)
            .disabled(model.isStreaming)
            .accessibilityIdentifier("button-mapping.empty.add-device")
        }
        .frame(maxWidth: .infinity, minHeight: 260)
    }

    var mappingDevicePicker: some View {
        SettingsObservedPresentation(store: model.devicePresentation) {
            let profiles = sortedRemoteProfiles
            Picker(localization.text("remote.device.selector"), selection: Binding<UUID?>(
                get: { settings.selectedRemoteProfileID },
                set: { id in
                    if let id, id != settings.selectedRemoteProfileID, leaveMappingEditor() {
                        requestedMappingProfileID = id
                        model.selectRemoteProfile(id)
                    }
                }
            )) {
                if profiles.isEmpty || settings.selectedRemoteProfileID == nil {
                    Text(localization.text("remote.device.select_placeholder")).tag(Optional<UUID>.none)
                }
                ForEach(profiles) { profile in
                    Text(remoteDisplayName(profile)).tag(Optional(profile.id))
                }
            }
            .pickerStyle(.menu)
            .frame(maxWidth: 340)
            .disabled(profiles.isEmpty)
        }
    }
}
