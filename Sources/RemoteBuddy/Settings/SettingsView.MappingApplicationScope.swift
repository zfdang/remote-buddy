import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct PendingMappingCopy: Equatable {
    let sourceProfileID: UUID
    let targetProfileID: UUID
    let targetDisplayName: String
    let applicationBundleID: String?
    let applicationDisplayName: String?
}

struct MappingCopyFeedback: Equatable {
    let id = UUID()
    let message: String
    var isError: Bool = false
}

/// Chooses which application scope the Mapping page edits for the selected remote:
/// either the remote's own default mapping, or overrides for one desktop application.
extension SettingsView {
    private var sameModelCopyTargets: [RemoteDeviceProfile] {
        guard let current = settings.selectedRemoteProfile, current.model != .unknown else { return [] }
        return sortedRemoteProfiles.filter {
            $0.id != current.id && $0.model == current.model
        }
    }

    var mappingScopePicker: some View {
        let profiles = settings.sortedApplicationButtonProfiles
        return Picker(localization.text("button_mapping.app_scope.title"), selection: Binding<String?>(
            get: { editingApplicationBundleID },
            set: { selectMappingApplication($0) }
        )) {
            Text(localization.text("button_mapping.app_scope.all_apps")).tag(Optional<String>.none)
            if !profiles.isEmpty { Divider() }
            ForEach(profiles, id: \.bundleID) { entry in
                Text(ApplicationButtonProfiles.displayName(
                    bundleID: entry.bundleID,
                    profile: entry.profile
                ))
                .tag(Optional(entry.bundleID))
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .frame(maxWidth: 220)
        .accessibilityIdentifier("mapping.app-scope.picker")
    }

    var mappingApplicationScopeBar: some View {
        let bundleID = editingApplicationBundleID
        let copyTargets = sameModelCopyTargets
        let runningApps = ApplicationButtonProfiles.runningApplications(
            excluding: Set(settings.applicationButtonProfiles.keys)
        )
        return GlassPanel {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 12) {
                    Text(localization.text("button_mapping.app_scope.title"))
                        .font(.system(size: 13, weight: .semibold))
                    mappingScopePicker

                    Menu {
                        Button {
                            chooseApplicationForMapping()
                        } label: {
                            Label(
                                localization.text("button_mapping.app_scope.choose_other"),
                                systemImage: "folder"
                            )
                        }
                        if !runningApps.isEmpty {
                            Divider()
                            Section(localization.text("button_mapping.app_scope.running_apps")) {
                                ForEach(runningApps, id: \.bundleID) { app in
                                    Button(app.name) {
                                        settings.addApplicationButtonProfile(
                                            bundleID: app.bundleID,
                                            name: app.name
                                        )
                                        selectMappingApplication(app.bundleID)
                                    }
                                }
                            }
                        }
                    } label: {
                        Label(localization.text("button_mapping.app_scope.add"), systemImage: "plus")
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .accessibilityIdentifier("mapping.app-scope.add")

                    Spacer(minLength: 8)

                    if !copyTargets.isEmpty, let sourceID = settings.selectedRemoteProfileID {
                        Menu {
                            ForEach(copyTargets) { target in
                                let targetName = remoteDisplayName(target)
                                Button(targetName) {
                                    let appName = bundleID.map { id in
                                        ApplicationButtonProfiles.displayName(
                                            bundleID: id,
                                            profile: settings.applicationButtonProfiles[id]
                                        )
                                    }
                                    pendingMappingCopy = PendingMappingCopy(
                                        sourceProfileID: sourceID,
                                        targetProfileID: target.id,
                                        targetDisplayName: targetName,
                                        applicationBundleID: bundleID,
                                        applicationDisplayName: appName
                                    )
                                }
                            }
                        } label: {
                            Label(localization.text("button_mapping.copy.action"), systemImage: "doc.on.doc")
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        .accessibilityIdentifier("mapping.copy-to-remote")
                    }

                    if let bundleID {
                        Button(role: .destructive) {
                            pendingRemoveApplicationBundleID = bundleID
                        } label: {
                            Label(localization.text("button_mapping.app_scope.remove"), systemImage: "trash")
                                .foregroundStyle(.red)
                        }
                        .compatibilityButtonStyle(.standard)
                        .accessibilityIdentifier("mapping.app-scope.remove")
                    }
                }

                if let bundleID {
                    Text(LocalizedMessage(
                        "button_mapping.app_scope.editing_hint",
                        arguments: [ApplicationButtonProfiles.displayName(
                            bundleID: bundleID,
                            profile: settings.applicationButtonProfiles[bundleID]
                        )]
                    ).text(using: localization))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                } else {
                    (Text(localization.text("button_mapping.app_scope.override_legend_prefix"))
                        + Text(Image(systemName: "square.2.layers.3d")).foregroundColor(.orange)
                        + Text(localization.text("button_mapping.app_scope.override_legend_suffix")))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let feedback = mappingCopyFeedback {
                    HStack(spacing: 6) {
                        Image(systemName: feedback.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .foregroundStyle(feedback.isError ? .orange : .green)
                        Text(feedback.message)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .accessibilityIdentifier("mapping.copy-feedback")
                }
            }
            .confirmationDialog(
                mappingCopyConfirmTitle,
                isPresented: Binding(
                    get: { pendingMappingCopy != nil },
                    set: { if !$0 { pendingMappingCopy = nil } }
                )
            ) {
                Button(localization.text("button_mapping.copy.confirm.action"), role: .destructive) {
                    if let pending = pendingMappingCopy {
                        executePendingMappingCopy(pending)
                    }
                    pendingMappingCopy = nil
                }
                Button(localization.text("common.action.cancel"), role: .cancel) {
                    pendingMappingCopy = nil
                }
            } message: {
                if let pending = pendingMappingCopy {
                    Text(mappingCopyConfirmMessage(for: pending))
                }
            }
        }
        .task(id: mappingCopyFeedback?.id) {
            guard let feedbackID = mappingCopyFeedback?.id else { return }
            do { try await Task.sleep(for: .seconds(4)) }
            catch { return }
            if mappingCopyFeedback?.id == feedbackID {
                mappingCopyFeedback = nil
            }
        }
        .confirmationDialog(
            localization.text("button_mapping.app_scope.remove_confirm.title"),
            isPresented: Binding(
                get: { pendingRemoveApplicationBundleID != nil },
                set: { if !$0 { pendingRemoveApplicationBundleID = nil } }
            )
        ) {
            Button(localization.text("button_mapping.app_scope.remove"), role: .destructive) {
                if let targetBundleID = pendingRemoveApplicationBundleID {
                    settings.removeApplicationButtonProfile(bundleID: targetBundleID)
                    selectMappingApplication(nil)
                }
                pendingRemoveApplicationBundleID = nil
            }
            Button(localization.text("common.action.cancel"), role: .cancel) {
                pendingRemoveApplicationBundleID = nil
            }
        } message: {
            if let targetBundleID = pendingRemoveApplicationBundleID {
                Text(LocalizedMessage(
                    "button_mapping.app_scope.remove_confirm.message",
                    arguments: [ApplicationButtonProfiles.displayName(
                        bundleID: targetBundleID,
                        profile: settings.applicationButtonProfiles[targetBundleID]
                    )]
                ).text(using: localization))
            }
        }
    }

    private var mappingCopyConfirmTitle: String {
        guard let pending = pendingMappingCopy else { return "" }
        if let appName = pending.applicationDisplayName {
            return LocalizedMessage(
                "button_mapping.copy.confirm.app_title",
                arguments: [appName, pending.targetDisplayName]
            ).text(using: localization)
        }
        return LocalizedMessage(
            "button_mapping.copy.confirm.default_title",
            arguments: [pending.targetDisplayName]
        ).text(using: localization)
    }

    private func mappingCopyConfirmMessage(for pending: PendingMappingCopy) -> String {
        if let appName = pending.applicationDisplayName {
            return LocalizedMessage(
                "button_mapping.copy.confirm.app_message",
                arguments: [appName, pending.targetDisplayName]
            ).text(using: localization)
        }
        return LocalizedMessage(
            "button_mapping.copy.confirm.default_message",
            arguments: [pending.targetDisplayName]
        ).text(using: localization)
    }

    private func executePendingMappingCopy(_ pending: PendingMappingCopy) {
        let copied: Bool
        let message: String
        if let bundleID = pending.applicationBundleID,
           let appName = pending.applicationDisplayName {
            copied = settings.copyApplicationButtonProfile(
                bundleID: bundleID,
                from: pending.sourceProfileID,
                to: pending.targetProfileID
            )
            message = LocalizedMessage(
                "button_mapping.copy.success.app",
                arguments: [appName, pending.targetDisplayName]
            ).text(using: localization)
        } else {
            copied = settings.copyBaseButtonMappings(
                from: pending.sourceProfileID,
                to: pending.targetProfileID
            )
            message = LocalizedMessage(
                "button_mapping.copy.success.default",
                arguments: [pending.targetDisplayName]
            ).text(using: localization)
        }
        if copied {
            mappingCopyFeedback = MappingCopyFeedback(message: message)
        } else {
            let scope = pending.applicationBundleID.map { "application bundle=\($0)" } ?? "default"
            AppLogger.shared.write(
                "SETTINGS MAPPING copy failed scope=\(scope) " +
                    "from=\(pending.sourceProfileID) to=\(pending.targetProfileID)"
            )
            mappingCopyFeedback = MappingCopyFeedback(
                message: LocalizedMessage(
                    "button_mapping.copy.failure",
                    arguments: [pending.targetDisplayName]
                ).text(using: localization),
                isError: true
            )
        }
    }

    func selectMappingApplication(_ bundleID: String?) {
        guard leaveMappingEditor() else { return }
        mappingApplicationBundleID = bundleID
        if let target = mappingEditingTarget { openMappingEditor(target) }
        mappingCopyFeedback = nil
    }

    private func chooseApplicationForMapping() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = localization.text("button_mapping.app_scope.add")
        guard panel.runModal() == .OK, let url = panel.url,
              let identity = ApplicationButtonProfiles.applicationIdentity(at: url)
        else { return }
        settings.addApplicationButtonProfile(bundleID: identity.bundleID, name: identity.name)
        selectMappingApplication(identity.bundleID)
    }
}
