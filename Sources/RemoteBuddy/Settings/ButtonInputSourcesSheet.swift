import SwiftUI

struct ButtonInputSourcesSheet: View {
    let name: String
    let descriptor: RemoteDescriptor
    let connected: Bool
    let access: HIDDeviceAccessMode?
    let origins: [RemoteButton: Set<HIDReportOrigin>]

    @EnvironmentObject private var localization: LocalizationStore
    @Environment(\.dismiss) private var dismiss

    // Include the T1's system-handled navigation keys as well as editable buttons.
    var buttons: [RemoteButton] {
        let layout = descriptor.onboardingTestButtons ?? descriptor.customizableButtons
        return layout + RemoteButton.allCases.filter { origins[$0] != nil && !layout.contains($0) }
    }

    static func sourceKeys(for origins: Set<HIDReportOrigin>) -> [String] {
        var keys: [String] = []
        if origins.contains(.iohid) { keys.append("connection.g9n9n.integration.native_hid") }
        if origins.contains(.gatt) { keys.append("connection.sources.gatt") }
        if origins.contains(.btleServerLog) { keys.append("connection.hid.log_recovery") }
        return keys
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(localization.text("connection.sources.title"))
                    .font(.title2.bold()).fixedSize()
                Spacer()
                Text(name).lineLimit(1).foregroundStyle(.secondary).help(name)
            }
            Text(localization.text(connected || access != nil ? "connection.sources.hint" : "connection.sources.offline"))
                .fixedSize(horizontal: false, vertical: true)
            if let access {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        if access.isNonExclusive {
                            ConnectionInputStatusIcon(isWarning: access.seizeFailed)
                        }
                        Text(localization.text(access.isNonExclusive ? "connection.hid.monitored" : "connection.hid.seized"))
                            .fontWeight(.semibold)
                    }
                    Text(localization.text(SettingsView.hidAccessHelpKey(for: access)))
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background((access.isNonExclusive ? Color.yellow : Color.accentColor).opacity(0.09),
                            in: RoundedRectangle(cornerRadius: 8))
            }
            VStack(spacing: 0) {
                HStack {
                    Text(localization.text("mapping.key")).frame(width: 164, alignment: .leading)
                    Text(localization.text("connection.sources.header"))
                }
                .font(.callout.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                .background(Color.primary.opacity(0.05))
                Divider()
                ScrollView {
                    VStack(spacing: 0) {
                        let rows = buttons
                        ForEach(rows) { button in
                            sourceRow(button)
                            if button != rows.last { Divider().padding(.horizontal, 12) }
                        }
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.secondary.opacity(0.25)) }
            HStack {
                Text(localization.text("connection.sources.voice"))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button(localization.text("common.action.close")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 540, height: 552)
    }

    private func sourceRow(_ button: RemoteButton) -> some View {
        let keys = Self.sourceKeys(for: origins[button] ?? [])
        return HStack {
            HStack(spacing: 8) {
                MappingKeyIcon(button: button).frame(width: 20).foregroundStyle(.secondary).accessibilityHidden(true)
                Text(button.displayName(using: localization))
            }
            .frame(width: 164, alignment: .leading)
            if keys.isEmpty {
                Text(localization.text("connection.sources.unseen")).foregroundStyle(.secondary)
            } else {
                Text(keys.map { localization.text($0) }.joined(separator: " + "))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
