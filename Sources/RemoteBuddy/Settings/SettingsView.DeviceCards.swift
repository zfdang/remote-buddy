import AppKit
import Combine
import CoreBluetooth
import SwiftUI
import UniformTypeIdentifiers

extension SettingsView {
    func remoteDeviceCard(_ profile: RemoteDeviceProfile) -> some View {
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
            level: batteryLevel,
            powerState: powerState
        )
        return ZStack(alignment: .topTrailing) {
            Button {
                model.selectRemoteProfile(profile.id)
            } label: {
                VStack(alignment: .center, spacing: 5) {
                    Text(displayName)
                        .help(displayName)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .minimumScaleFactor(0.88)
                        .padding(.horizontal, 24)
                    Text(subtitle)
                        .help(subtitleHelp)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    HStack(spacing: 7) {
                        remoteConnectionLabel(state: connectionState)
                        if showsBattery {
                            remoteBatteryLabel(level: batteryLevel, powerState: powerState)
                        }
                    }
                    .font(.system(size: 12))
                    .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("\(displayName), \(subtitle)"))
            .accessibilityAddTraits(selected ? .isSelected : [])

            RemoteAliasEditIconButton(
                helpText: localization.text("remote.alias.edit"),
                accessibilityLabel: LocalizedMessage(
                    "remote.alias.edit_for_device",
                    arguments: [displayName]
                ).text(using: localization),
                accessibilityIdentifier: "connection.remote-alias.edit.\(profile.id.uuidString)"
            ) {
                remoteAliasEditingProfile = profile
            }
            .offset(x: 2, y: -2)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .center)
        .background {
            // The background handles padding; foreground buttons keep their own actions.
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(selected ? Color.accentColor.opacity(0.13) : Color.primary.opacity(0.045))
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .onTapGesture {
                    model.selectRemoteProfile(profile.id)
                }
                .accessibilityHidden(true)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(selected ? Color.accentColor.opacity(0.65) : Color.secondary.opacity(0.18))
                .allowsHitTesting(false)
        }
    }

    private func remoteConnectionLabel(state: RemoteConnectionDisplayState) -> some View {
        let iconName: String
        let iconColor: Color
        let labelKey: String
        let textColor: Color
        switch state {
        case .connected:
            iconName = "checkmark.circle.fill"
            iconColor = .green
            labelKey = "common.status.connected"
            textColor = .secondary
        case .connecting:
            iconName = "arrow.triangle.2.circlepath"
            iconColor = .accentColor
            labelKey = "remote.device.connecting"
            textColor = .secondary
        case .sleeping:
            iconName = "moon.zzz.fill"
            iconColor = .secondary
            labelKey = "remote.device.sleeping"
            textColor = .secondary
        case .connectionFailed:
            iconName = "exclamationmark.triangle.fill"
            iconColor = .orange
            labelKey = "remote.device.connection_failed"
            textColor = .orange
        case .disconnected:
            iconName = "circle"
            iconColor = .secondary
            labelKey = "remote.device.disconnected"
            textColor = .secondary
        }
        return HStack(spacing: 4) {
            Image(systemName: iconName)
                .foregroundStyle(iconColor)
            Text(localization.text(labelKey))
                .foregroundStyle(textColor)
        }
    }

    private func remoteBatteryLabel(
        level: Int?,
        powerState: RemotePowerState?
    ) -> some View {
        HStack(spacing: 4) {
            ZStack(alignment: .bottomTrailing) {
                Image(systemName: batterySymbol(for: level))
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

            Text(level.map { "\($0)%" } ?? "—")
                .help(remoteBatteryHelp(level: level, powerState: powerState))
        }
        .foregroundStyle(batteryColor(for: level))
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
