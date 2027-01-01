import AppKit
import Combine
import CoreBluetooth
import SwiftUI
import UniformTypeIdentifiers

extension SettingsView {
    var connectionPage: some View {
        settingsPage {
            HStack(spacing: 16) {
                PageHeader(
                    title: localization.text("connection.page.title"),
                    linkTitle: localization.text("connection.action.device_comparison"),
                    linkDestination: AppLinks.hardwareFAQ(for: localization.locale),
                    linkAccessibilityIdentifier: "connection.device-comparison-link"
                )
                Spacer()
                Button {
                    SettingsPageBehavior.beginDeviceSetup(settings: settings)
                } label: {
                    Label(localization.text("connection.action.add_device"), systemImage: "plus")
                        .font(.system(size: 14, weight: .semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                }
                .compatibilityButtonStyle(.prominent)
                .controlSize(.large)
                .disabled(model.isStreaming)
            }
        } content: {
            CompatibilityGlassContainer(spacing: 14) {
                let profiles = sortedRemoteProfiles
                VStack(spacing: 16) {
                    if let runtimeIssue = model.runtimePermissionIssue {
                        runtimePermissionIssuePanel(runtimeIssue)
                    }
                    if profiles.isEmpty {
                        ContentUnavailableView(
                            localization.text("connection.empty.title"),
                            systemImage: "appletvremote.gen4",
                            description: Text(localization.text("connection.empty.detail"))
                        )
                        .frame(maxWidth: .infinity, minHeight: 240)
                    }
                    ForEach(profiles) { profile in
                        connectionDeviceGroup(profile)
                    }
                    if Self.showsBluetoothLogRecoverySection(
                        profiles: profiles,
                        selectedProfileID: settings.selectedRemoteProfileID,
                        recoveryEnabled: settings.g9n9nBluetoothLogRecoveryEnabled
                    ) {
                        GlassPanel {
                            G9N9NBluetoothLoggingSection(model: model, settings: settings)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
        }
        .confirmationDialog(localization.text("remote.remove.confirm_title"),
                            isPresented: $isRemoteRemovalPresented,
                            presenting: remoteRemovalProfile) { profile in
            Button(localization.text("remote.remove.action"), role: .destructive) {
                _ = model.removeRemoteDevice(profile.id)
                remoteRemovalProfile = nil
            }
            Button(localization.text("common.action.cancel"), role: .cancel) {
                remoteRemovalProfile = nil
            }
        } message: { profile in
            Text(LocalizedMessage("remote.remove.confirm_detail", arguments: [remoteDisplayName(profile)]).text(using: localization))
        }
        .sheet(item: $buttonSourceProfile) { selected in
            SettingsObservedPresentation(store: model.devicePresentation) {
                let profile = settings.remoteDeviceProfiles.first { $0.id == selected.id } ?? selected
                ButtonInputSourcesSheet(
                    name: remoteDisplayName(profile),
                    descriptor: RemoteCatalog.descriptor(for: profile.model),
                    connected: model.isRemoteConnected(profile.id),
                    access: model.hidAccessMode(for: profile),
                    origins: model.devicePresentation.buttonOrigins[profile.id] ?? [:]
                )
            }
            .environmentObject(localization)
        }
        .sheet(item: $remoteAliasEditingProfile) { profile in
            AliasEditorSheet(
                subject: .remote, alias: profile.customName,
                defaultName: remoteModelName(profile)
            ) { alias in
                settings.updateRemoteProfileCustomName(profile.id, name: alias)
            }
            .environmentObject(localization)
        }
        .onAppear {
            model.refreshVoiceKeyCompatibilityWarning()
            if settings.g9n9nBluetoothLogRecoveryEnabled {
                model.refreshBluetoothLoggingProfileStatus()
            }
            if permissionOverrides == nil {
                model.refreshRuntimePermissionDiagnosis(trigger: "settings_connection_appear")
            }
        }
    }

    func voiceKeyCompatibilityWarningPanel(
        _ warning: VoiceKeyCompatibilityWarning
    ) -> some View {
        GlassPanel {
            VStack(alignment: .leading, spacing: 10) {
                Label {
                    Text(localization.text("connection.voice_key_compatibility.title"))
                        .font(.system(size: 13, weight: .semibold))
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }

                Text(LocalizedMessage(warning.messageKey).text(using: localization))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Button(localization.text("connection.voice_key_compatibility.recheck")) {
                    model.recheckRemoteInput()
                }
                .compatibilityButtonStyle(.standard)
            }
        }
    }

    func runtimePermissionIssuePanel(_ issue: RuntimePermissionIssue) -> some View {
        let canRelaunch = model.canRelaunchApplication
        let titleText: String
        let detailText: String
        switch issue {
        case .permissionDesynced:
            titleText = localization.text("permission.desync.banner.title")
            detailText = localization.text(
                canRelaunch ? "permission.desync.banner.detail.with_restart" : "permission.desync.banner.detail"
            )
        case .bluetoothPermissionDenied:
            titleText = localization.text("onboarding.remote.bluetooth_denied.title")
            detailText = localization.text("onboarding.remote.bluetooth_denied.detail")
        case .inputMonitoringPermissionDenied:
            titleText = localization.text("onboarding.remote.input_not_permitted.title")
            detailText = localization.text("onboarding.remote.input_not_permitted.detail")
        case .postEventAccessRestricted:
            titleText = localization.text("permission.post_event_restricted.banner.title")
            detailText = localization.text(KeyboardPermissionSettings.current.postEventSetupDetailKey)
        case let .bluetoothUnavailable(statusKey):
            titleText = LocalizedMessage(statusKey).text(using: localization)
            detailText = localization.text("onboarding.remote.bluetooth_unavailable.detail")
        }

        return GlassPanel {
            VStack(alignment: .leading, spacing: 10) {
                Label {
                    Text(titleText)
                        .font(.system(size: 13, weight: .semibold))
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }

                Text(detailText)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 10) {
                    switch issue {
                    case .permissionDesynced, .postEventAccessRestricted:
                        Button(localization.text("permission.desync.action.open_settings")) {
                            openSettingsURL(issue.preferredPrivacySettingsURLString)
                        }
                        .compatibilityButtonStyle(.prominent)
                        if canRelaunch {
                            Button(localization.text("permission.desync.action.restart")) {
                                isPermissionRelaunchConfirmationPresented = true
                            }
                            .compatibilityButtonStyle(.standard)
                        }
                    case .bluetoothPermissionDenied, .inputMonitoringPermissionDenied:
                        Button(localization.text("permission.action.open_settings")) {
                            openSettingsURL(issue.preferredPrivacySettingsURLString)
                        }
                        .compatibilityButtonStyle(.standard)
                    case .bluetoothUnavailable:
                        Button(localization.text("onboarding.remote.open_bluetooth")) {
                            openSettingsURL(issue.preferredPrivacySettingsURLString)
                        }
                        .compatibilityButtonStyle(.standard)
                    }

                    Button(localization.text("permission.desync.action.recheck")) {
                        model.recheckRemoteInput()
                    }
                    .compatibilityButtonStyle(.standard)
                }
            }
        }
    }

    private func connectionDeviceGroup(_ profile: RemoteDeviceProfile) -> some View {
        let connectionState = model.remoteConnectionDisplayState(for: profile.id)
        let isSelectedMultiDevice = settings.remoteDeviceProfiles.count > 1 &&
            settings.selectedRemoteProfileID == profile.id
        let expanded = !collapsedRemotes.contains(profile.id)
        let descriptor = RemoteCatalog.descriptor(for: profile.model)
        let supportMode = connectionState == .connected && descriptor.supportsBluetoothLogKeyRecovery
            ? profile.effectiveHIDInputMode : nil
        let access = model.hidAccessMode(for: profile)
        return GlassPanel {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    remoteDeviceIdentityHeader(profile, expanded: expanded)
                    if !expanded {
                        connectionInputWarnings(access: access, mode: supportMode)
                    }
                    connectionDeviceActions(profile)
                }
                if expanded {
                    Divider()
                    if model.runtimePermissionIssue == nil {
                        if connectionState == .waitingForWake {
                            waitingForWakeNotice
                        } else if connectionState == .connectionFailed {
                            connectionFailedNoticePanel
                        }
                    }
                    connectionAudioSettingsCard(for: profile)
                    Divider()
                    let observedOrigins = model.devicePresentation.buttonOrigins[profile.id]?.values
                    let sources = Self.buttonInputSourceKeys(
                        for: supportMode, access: access,
                        vendorGATTButtonObserved: observedOrigins?.contains { $0.contains(.gatt) } == true,
                        bluetoothLogButtonObserved: profile.model == .googleTVG10 &&
                            observedOrigins?.contains { $0.contains(.btleServerLog) } == true
                    )
                    connectionButtonInputRow(sources, profile: profile, access: access, mode: supportMode)
                    Divider()
                    let information = profile.bluetoothIdentifier.flatMap { model.remoteDeviceInformation[$0] }
                    let readings = Self.connectionDeviceReadings(information, localization: localization)
                    if readings.details.isEmpty {
                        HStack(spacing: 8) {
                            connectionLabel("connection.device.specifications")
                            Text(readings.summary).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else {
                        connectionDisclosure("connection.device.specifications", summary: readings.summary,
                                             id: profile.id, expanded: $expandedSpecifications) {
                            connectionDeviceInformation(readings.details)
                                .padding(14)
                                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
                        }
                    }
                    if let guide = ConnectionDeviceUsageGuide.make(
                        for: profile, voiceAutoStopDuration: settings.voiceAutoStopDuration
                    ) {
                        Divider()
                        connectionDisclosure("connection.device_guide.title", summary: localization.text(guide.summaryKey),
                                             id: profile.id, expanded: $expandedGuides) {
                            ConnectionDeviceUsageSection(guide: guide)
                        }
                    }
                }
            }
        }
        .overlay {
            if isSelectedMultiDevice {
                RoundedRectangle(cornerRadius: AppTheme.outerCornerRadius, style: .continuous)
                    .stroke(Color.accentColor.opacity(0.45), lineWidth: 1.5)
                    .allowsHitTesting(false)
            }
        }
    }

    private var connectionLabelWidth: CGFloat {
        localization.locale.language.languageCode == "zh" ? 138 : 188
    }

    private func connectionLabel(_ key: String) -> some View {
        Text(localization.text(key))
            .font(.headline)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: connectionLabelWidth, alignment: .leading)
    }

    private func connectionDisclosure<Content: View>(
        _ title: String, summary: String, id: UUID, expanded: Binding<Set<UUID>>,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let open = expanded.wrappedValue.contains(id)
        return VStack(alignment: .leading, spacing: 12) {
            Button {
                if open { expanded.wrappedValue.remove(id) }
                else { expanded.wrappedValue.insert(id) }
            } label: {
                HStack(spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: open ? "chevron.down" : "chevron.right")
                            .foregroundStyle(open ? Color.accentColor : Color.secondary)
                            .frame(width: 14)
                        Text(localization.text(title)).font(.headline)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(width: connectionLabelWidth, alignment: .leading)
                    Text(summary).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(localization.text(open ? "connection.expanded" : "connection.collapsed"))
            if open { content().padding(.leading, 22) }
        }
    }

    private func connectionAudioSettingsCard(for profile: RemoteDeviceProfile) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 8) {
                connectionLabel("connection.gain").padding(.top, 3)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 12) {
                        Slider(value: Binding(get: { settings.gainDB(for: profile.id) },
                            set: { settings.setGainDB($0, for: profile.id) }), in: 0...24, step: 1)
                            .accessibilityLabel(localization.text("connection.gain"))
                            .disabled(model.isStreaming)
                        Text("\(Int(settings.gainDB(for: profile.id))) dB")
                            .monospacedDigit().frame(width: 54, alignment: .trailing)
                    }
                    Text(localization.text("audio.gain.help"))
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(alignment: .top, spacing: 8) {
                connectionLabel("connection.g9n9n.voice_button_mode.title")
                if let fixed = Self.fixedVoiceTriggerKey(for: profile.model) {
                    Text(localization.text(fixed))
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        RemoteVoiceButtonModeSelector(
                            selection: settings.voiceButtonMode(for: profile.id),
                            isDisabled: model.isVoiceConfigurationBusy
                        ) { selectedMode in
                            settings.setVoiceButtonMode(selectedMode, for: profile.id)
                        }
                        Text(localization.text(profile.effectiveVoiceButtonMode == .smartToggle
                            ? "connection.g9n9n.voice_button_mode.smart_toggle_help"
                            : "connection.g9n9n.voice_button_mode.hold_help"))
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    static func fixedVoiceTriggerKey(for model: RemoteModel) -> String? {
        if RemoteCatalog.descriptor(for: model).supportsSmartToggleVoiceButton { return nil }
        switch model {
        case .rc001, .rc003:
            return "connection.g9n9n.voice_button_mode.hold"
        case .t1Remote, .g10sProBT:
            return "connection.voice.toggle"
        case .chromecastVoiceRemote, .googleStreamerVoiceRemote, .googleTVG10:
            return nil
        case .unknown:
            return "connection.voice.unknown"
        }
    }

    private var waitingForWakeNotice: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(localization.text("connection.device.waiting_for_wake.title"))
                    .font(.system(size: 13, weight: .semibold))
            } icon: {
                Image(systemName: "moon.zzz.fill")
                    .foregroundStyle(.secondary)
            }

            Text(SettingsPageBehavior.waitingForWakeDetail(using: localization))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.secondary.opacity(0.14), lineWidth: 1)
        }
    }

    private var connectionFailedNoticePanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(localization.text("connection.device.connection_failed.title"))
                    .font(.system(size: 13, weight: .semibold))
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }

            Text(localization.text("connection.device.connection_failed.detail"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Button(localization.text("onboarding.remote.open_bluetooth")) {
                openSettingsURL("x-apple.systempreferences:com.apple.BluetoothSettings")
            }
            .compatibilityButtonStyle(.standard)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.orange.opacity(0.32), lineWidth: 1)
        }
    }

    static func connectionDeviceReadings(
        _ information: RemoteDeviceInformation?,
        localization: LocalizationStore
    ) -> (summary: String, details: [(String, String)]) {
        let manufacturer: String = switch information?.manufacturerReading ?? .notRead {
        case .notRead: localization.text("connection.device.manufacturer.unread")
        case .notFound: localization.text("connection.device.manufacturer.not_found")
        case let .value(name): name
        }
        let basic: [(String, String?)] = [
            ("connection.device.manufacturer", manufacturer),
            ("connection.device.model", information?.modelNumber),
            ("connection.device.firmware_version", information?.firmwareRevision),
            ("connection.device.hardware", information?.hardwareRevision),
        ]
        let summary = basic.map { key, value in
            localization.text(key) + " " + (value ?? "—")
        }.joined(separator: " · ")
        let details: [(String, String?)] = [
            ("connection.device.identity", information?.identityValue),
            ("connection.device.software", information?.softwareRevision),
            ("connection.device.hid_version", information?.hidVersionValue),
            ("connection.device.protocol", information?.protocolVersion),
            ("connection.device.audio", information?.audioFormat),
            ("connection.device.frame_size", information?.capabilities.map { capabilities in
                LocalizedMessage("connection.device.frame_bytes", arguments: [String(capabilities.frameSize)])
                    .text(using: localization)
            }),
        ]
        return (summary, details.compactMap { key, value in value.map { (key, $0) } })
    }

    private func connectionDeviceInformation(_ available: [(String, String)]) -> some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 3),
            alignment: .leading,
            spacing: 10
        ) {
            ForEach(available, id: \.0) { key, value in
                VStack(alignment: .leading, spacing: 2) {
                    Text(localization.text(key))
                        .font(.caption).foregroundStyle(.secondary)
                    Text(value)
                        .font(.system(size: 12, weight: .medium))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .help(value)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    static func buttonInputSourceKeys(
        for mode: RemoteHIDInputMode?,
        access: HIDDeviceAccessMode?,
        vendorGATTButtonObserved: Bool,
        bluetoothLogButtonObserved: Bool = false
    ) -> [String] {
        var sources: [String] = []
        switch access {
        case .seized: sources.append("connection.hid.seized")
        case .monitored: sources.append("connection.hid.monitored")
        case nil:
            if mode == .full { sources.append("connection.g9n9n.integration.native_hid") }
        }
        if mode == .bluetoothLogRecovery || bluetoothLogButtonObserved {
            sources.append("connection.hid.log_recovery")
        }
        if vendorGATTButtonObserved { sources.append("connection.g9n9n.integration.tv_gatt") }
        return sources
    }

    static func hidAccessHelpKey(for access: HIDDeviceAccessMode) -> String {
        switch access {
        case .seized: return "connection.hid.seized.help"
        case .monitored(nil): return "connection.hid.monitored.help"
        case .monitored(let error?):
            switch error {
            case kIOReturnNotPrivileged, kIOReturnNotPermitted: return "connection.hid.seize_denied"
            case kIOReturnExclusiveAccess, kIOReturnBusy: return "connection.hid.seize_busy"
            default: return "connection.hid.seize_failed"
            }
        }
    }

    @ViewBuilder
    private func connectionInputWarnings(access: HIDDeviceAccessMode?, mode: RemoteHIDInputMode?) -> some View {
        let isBluetoothLogInactive = mode == .bluetoothLogRecovery &&
            (!settings.g9n9nBluetoothLogRecoveryEnabled ||
                model.bluetoothLoggingProfileStatus != .installed ||
                model.btleServerLogRedactedObserved)
        if let access, access.isNonExclusive {
            ConnectionInputHelpButton(
                title: localization.text("connection.hid.monitored"),
                message: localization.text(Self.hidAccessHelpKey(for: access)),
                isWarning: access.seizeFailed
            )
        }
        if isBluetoothLogInactive {
            ConnectionInputHelpButton(
                title: localization.text("connection.hid.log_recovery"),
                message: localization.text("connection.g9n9n.btle_log_inactive_warning"),
                isWarning: true
            )
        }
    }

    private func connectionButtonInputRow(
        _ sources: [String], profile: RemoteDeviceProfile, access: HIDDeviceAccessMode?, mode: RemoteHIDInputMode?
    ) -> some View {
        HStack(alignment: .center, spacing: 8) {
            connectionLabel("connection.device.button_integration")
            connectionInputWarnings(access: access, mode: mode)
            let value = sources.isEmpty
                ? localization.text(model.isRemoteConnected(profile.id) ? "connection.sources.unseen" : "remote.device.disconnected")
                : sources.map { localization.text($0) }.joined(separator: " + ")
            Text(value)
                .font(.system(size: 12, weight: .medium))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: 0)
            Button(localization.text("connection.sources.details")) {
                buttonSourceProfile = profile
            }
            .buttonStyle(.link)
            .font(.callout)
            .fixedSize()
            .accessibilityIdentifier("connection.button-sources")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func connectionDeviceActions(_ profile: RemoteDeviceProfile) -> some View {
        if SettingsPageBehavior.showsReconnectAction(for: profile) {
            Button {
                model.selectRemoteProfile(profile.id)
                model.reconnect(profileID: profile.id)
            } label: {
                Label(localization.text("connection.action.reconnect"), systemImage: "arrow.clockwise")
            }
            .compatibilityButtonStyle(.standard)
            .disabled(model.isStreaming)
            .fixedSize()
        }
        Menu {
            Button(localization.text("remote.alias.edit")) {
                remoteAliasEditingProfile = profile
            }
            .accessibilityIdentifier("connection.remote-alias.edit.\(profile.id.uuidString)")
            Divider()
            Button(localization.text("remote.remove.action"), role: .destructive) {
                remoteRemovalProfile = profile
                isRemoteRemovalPresented = true
            }
            .disabled(model.isVoiceConfigurationBusy)
        } label: {
            Image(systemName: "ellipsis")
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(localization.text("connection.actions") + " " + remoteDisplayName(profile))
    }

    static func showsBluetoothLogRecoverySection(
        profiles: [RemoteDeviceProfile],
        selectedProfileID: UUID?,
        recoveryEnabled: Bool
    ) -> Bool {
        profiles.contains { profile in
            guard RemoteCatalog.descriptor(for: profile.model).supportsBluetoothLogKeyRecovery else {
                return false
            }
            return profile.model == .googleTVG10 ||
                profile.canTryChromecastLogRecovery(selectedProfileID: selectedProfileID) ||
                profile.effectiveHIDInputMode == .bluetoothLogRecovery ||
                recoveryEnabled
        }
    }
}

struct ConnectionInputStatusIcon: View {
    let isWarning: Bool

    var body: some View {
        Image(systemName: isWarning ? "exclamationmark.triangle.fill" : "info.circle.fill")
            .symbolRenderingMode(.palette)
            .foregroundStyle(.black, .yellow)
            .accessibilityHidden(true)
    }
}

private struct ConnectionInputHelpButton: View {
    let title: String
    let message: String
    let isWarning: Bool
    @State private var isPresented = false

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            ConnectionInputStatusIcon(isWarning: isWarning)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(message))
        .popover(isPresented: $isPresented) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline)
                Text(message)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            .frame(width: 300, alignment: .leading)
            .padding()
        }
    }
}
