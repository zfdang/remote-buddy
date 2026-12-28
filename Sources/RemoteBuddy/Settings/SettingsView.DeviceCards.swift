import AppKit
import Combine
import CoreBluetooth
import SwiftUI
import UniformTypeIdentifiers

extension SettingsView {
    func remoteDeviceIdentityHeader(_ profile: RemoteDeviceProfile) -> some View {
        let selected = settings.selectedRemoteProfileID == profile.id
        let connectionState = model.remoteConnectionDisplayState(for: profile.id)
        let batteryLevel = model.batteryLevel(for: profile.id)
        let powerState = model.powerState(for: profile.id)
        let displayName = remoteDisplayName(profile)
        let modelName = remoteModelName(profile)
        let systemName = remoteSystemName(profile)
        let hasAlias = RemoteDeviceNamePolicy.normalizedAlias(profile.customName) != nil
        let subtitle = hasAlias ? modelName : systemName
        let subtitleHelp = hasAlias ? "\(modelName) · \(systemName)" : systemName
        let showsBattery = RemoteBatteryPresentationPolicy.shouldShowBattery(
            model: profile.model,
            level: batteryLevel
        )
        return VStack(alignment: .center, spacing: 6) {
            HStack(alignment: .center, spacing: 4) {
                Button {
                    model.selectRemoteProfile(profile.id)
                } label: {
                    Text(displayName)
                        .help(displayName)
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .minimumScaleFactor(0.85)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("\(displayName), \(subtitle)"))
                .accessibilityAddTraits(selected ? .isSelected : [])

                AliasEditIconButton(
                    helpText: localization.text("remote.alias.edit"),
                    accessibilityLabel: LocalizedMessage(
                        "remote.alias.edit_for_device",
                        arguments: [displayName]
                    ).text(using: localization),
                    accessibilityIdentifier: "connection.remote-alias.edit.\(profile.id.uuidString)"
                ) {
                    remoteAliasEditingProfile = profile
                }
            }

            Text(subtitle)
                .help(subtitleHelp)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)

            HStack(spacing: 8) {
                remoteConnectionStatusPill(state: connectionState)
                if showsBattery {
                    remoteBatteryLabel(level: batteryLevel, powerState: powerState)
                        .font(.system(size: 12))
                }
            }
            .lineLimit(1)
            .padding(.top, 2)

            if let mode = model.hidAccessMode(for: profile) {
                let seized = mode == .seized
                Text(localization.text(seized ? "connection.hid.seized" : "connection.hid.monitored"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .help(localization.text(seized ? "connection.hid.seized.help" : "connection.hid.monitored.help"))
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .contentShape(Rectangle())
        .onTapGesture {
            model.selectRemoteProfile(profile.id)
        }
    }

    private func remoteConnectionStatusPill(state: RemoteConnectionDisplayState) -> some View {
        let iconName: String
        let foreground: Color
        let background: Color
        let labelKey: String
        switch state {
        case .connected:
            iconName = "checkmark.circle.fill"
            foreground = AppTheme.successAccent(for: colorScheme)
            background = foreground.opacity(colorScheme == .dark ? 0.18 : 0.12)
            labelKey = "common.status.connected"
        case .connecting:
            iconName = "arrow.triangle.2.circlepath"
            foreground = .accentColor
            background = Color.accentColor.opacity(colorScheme == .dark ? 0.20 : 0.12)
            labelKey = "remote.device.connecting"
        case .sleeping, .waitingForWake:
            iconName = "moon.zzz.fill"
            foreground = .secondary
            background = Color.primary.opacity(0.06)
            labelKey = state == .waitingForWake ? "remote.device.waiting_for_wake" : "remote.device.sleeping"
        case .connectionFailed:
            iconName = "exclamationmark.triangle.fill"
            foreground = .orange
            background = Color.orange.opacity(colorScheme == .dark ? 0.20 : 0.14)
            labelKey = "remote.device.connection_failed"
        case .disconnected:
            iconName = "circle"
            foreground = .secondary
            background = Color.primary.opacity(0.06)
            labelKey = "remote.device.disconnected"
        }
        return HStack(spacing: 4) {
            Image(systemName: iconName)
                .font(.system(size: 11, weight: .semibold))
            Text(localization.text(labelKey))
                .font(.system(size: 11.5, weight: .medium))
        }
        .foregroundStyle(foreground)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(background, in: Capsule())
    }

    private func remoteBatteryLabel(
        level: Int?,
        powerState: RemotePowerState?
    ) -> some View {
        let clampedLevel = level.map(BluetoothBatteryLevelPolicy.clampPercentage)
        return HStack(spacing: 4) {
            ZStack(alignment: .bottomTrailing) {
                Image(systemName: batterySymbol(for: clampedLevel))
                    .font(.system(size: 13, weight: .medium))
                if powerState == .charging || powerState == .externalPower {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 7, weight: .bold))
                        .foregroundStyle(Color.white)
                        .padding(2.5)
                        .background(AppTheme.successAccent(for: colorScheme), in: Circle())
                        .offset(x: 3, y: 3)
                }
            }
            .frame(width: 20)
            .accessibilityHidden(true)

            Text(clampedLevel.map { "\($0)%" } ?? "—")
                .help(remoteBatteryHelp(level: clampedLevel, powerState: powerState))
        }
        .foregroundStyle(batteryColor(for: clampedLevel))
    }

    private func batterySymbol(for level: Int?) -> String {
        guard let level else { return "battery.0percent" }
        switch level {
        case 76...: return "battery.100percent"
        case 51...: return "battery.75percent"
        case 26...: return "battery.50percent"
        case 11...: return "battery.25percent"
        default: return "battery.0percent"
        }
    }

    private func batteryColor(for level: Int?) -> Color {
        guard let level else { return .secondary }
        if level <= 10 { return .red }
        if level <= 25 { return .orange }
        return .secondary
    }

    private func remoteBatteryHelp(
        level: Int?,
        powerState: RemotePowerState?
    ) -> String {
        switch powerState {
        case .charging:
            return localization.text("remote.device.power.charging")
        case .externalPower:
            return localization.text("remote.device.power.external")
        case .onBattery:
            return level == nil
                ? localization.text("remote.device.battery_unavailable")
                : localization.text("remote.device.power.battery")
        case .unknown:
            return localization.text("remote.device.power.unknown")
        case nil:
            return level == nil
                ? localization.text("remote.device.battery_unavailable")
                : localization.text("remote.device.power.battery")
        }
    }

    static func prioritizingConnected(
        _ profiles: [RemoteDeviceProfile],
        connectedIDs: Set<UUID>
    ) -> [RemoteDeviceProfile] {
        profiles.filter { connectedIDs.contains($0.id) }
            + profiles.filter { !connectedIDs.contains($0.id) }
    }

    var sortedRemoteProfiles: [RemoteDeviceProfile] {
        Self.prioritizingConnected(
            RemoteDeviceNamePolicy.sortedForCards(
                settings.remoteDeviceProfiles,
                modelName: remoteBaseModelName,
                systemName: { model.systemDeviceName(for: $0) }
            ),
            connectedIDs: model.connectedRemoteProfileIDs
        )
    }

    func remoteBaseModelName(_ profile: RemoteDeviceProfile) -> String {
        localization.text(profile.displayNameFallbackKey)
    }

    func remoteDisplayName(_ profile: RemoteDeviceProfile) -> String {
        RemoteDeviceNamePolicy.preferredDisplayName(
            for: profile,
            among: settings.remoteDeviceProfiles,
            baseModelName: remoteBaseModelName(profile)
        )
    }

    func remoteModelName(_ profile: RemoteDeviceProfile) -> String {
        RemoteDeviceNamePolicy.disambiguatedModelName(
            for: profile,
            among: settings.remoteDeviceProfiles,
            baseModelName: remoteBaseModelName(profile)
        )
    }

    private func remoteSystemName(_ profile: RemoteDeviceProfile) -> String {
        model.systemDeviceName(for: profile)
            ?? localization.text("remote.device.system_name_unknown")
    }
}
