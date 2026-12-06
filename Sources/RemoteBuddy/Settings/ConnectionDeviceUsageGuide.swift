import SwiftUI

struct ConnectionDeviceUsageItem: Equatable, Identifiable, Sendable {
    let symbol: String
    let tint: Color
    let titleKey: String
    let titleArguments: [String]
    let detailKey: String
    let detailArguments: [String]

    init(
        symbol: String,
        tint: Color,
        titleKey: String,
        titleArguments: [String] = [],
        detailKey: String,
        detailArguments: [String] = []
    ) {
        self.symbol = symbol
        self.tint = tint
        self.titleKey = titleKey
        self.titleArguments = titleArguments
        self.detailKey = detailKey
        self.detailArguments = detailArguments
    }

    var id: String { titleKey }
}

/// Concise, user-facing hardware and voice usage notes rendered in each
/// device's Connection detail panel.
struct ConnectionDeviceUsageGuide: Equatable, Sendable {
    let badgeKey: String?
    let badgeSymbol: String?
    let badgeTint: Color
    let items: [ConnectionDeviceUsageItem]

    static func make(
        for profile: RemoteDeviceProfile,
        voiceAutoStopDuration: VoiceAutoStopDuration = .fiveMinutes
    ) -> Self? {
        RemoteCatalog.descriptor(for: profile.model).usageGuide?(profile, voiceAutoStopDuration)
    }
}

struct RemoteVoiceButtonModeSelector: View {
    let selection: RemoteVoiceButtonMode
    let isDisabled: Bool
    let onSelect: (RemoteVoiceButtonMode) -> Void

    @EnvironmentObject private var localization: LocalizationStore
    @State private var hoveredMode: RemoteVoiceButtonMode?

    private struct Option {
        let mode: RemoteVoiceButtonMode
        let titleKey: String
        let symbol: String
        let tint: Color
    }

    private let options: [Option] = [
        Option(
            mode: .smartToggle,
            titleKey: "connection.g9n9n.voice_button_mode.smart_toggle",
            symbol: "hand.tap.fill",
            tint: .blue
        ),
        Option(
            mode: .holdToTalk,
            titleKey: "connection.g9n9n.voice_button_mode.hold",
            symbol: "hand.point.up.left.fill",
            tint: .indigo
        ),
    ]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(options, id: \.mode) { option in
                let isSelected = selection == option.mode
                let isHovered = hoveredMode == option.mode
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        onSelect(option.mode)
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: option.symbol)
                            .font(.system(size: 11, weight: .semibold))
                        Text(localization.text(option.titleKey))
                            .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(isSelected ? Color.white : (isHovered ? option.tint : Color.primary.opacity(0.84)))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .frame(minWidth: 108)
                    .background {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(
                                isSelected
                                    ? option.tint
                                    : (isHovered ? option.tint.opacity(0.14) : option.tint.opacity(0.06))
                            )
                    }
                    .overlay {
                        if !isSelected {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .stroke(option.tint.opacity(isHovered ? 0.45 : 0.22), lineWidth: 1)
                        }
                    }
                    .shadow(color: isSelected ? option.tint.opacity(0.32) : .clear, radius: 4, y: 1)
                    .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    hoveredMode = hovering ? option.mode : (hoveredMode == option.mode ? nil : hoveredMode)
                }
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.secondary.opacity(0.22), lineWidth: 1)
        }
        .opacity(isDisabled ? 0.55 : 1)
        .disabled(isDisabled)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("g9n9n-voice-button-mode-picker")
    }
}

struct ConnectionDeviceUsageSection: View {
    let guide: ConnectionDeviceUsageGuide
    @EnvironmentObject private var localization: LocalizationStore

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                Text(localization.text("connection.device_guide.title"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                if let badgeKey = guide.badgeKey {
                    badgePill(titleKey: badgeKey, symbol: guide.badgeSymbol, tint: guide.badgeTint)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(guide.items) { item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: item.symbol)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(item.tint)
                            .frame(width: 14)
                        (
                            Text(LocalizedMessage(item.titleKey, arguments: item.titleArguments).text(using: localization))
                                .fontWeight(.semibold)
                                .foregroundStyle(.primary)
                            + Text(" · ")
                                .foregroundStyle(.tertiary)
                            + Text(LocalizedMessage(item.detailKey, arguments: item.detailArguments).text(using: localization))
                                .foregroundStyle(.secondary)
                        )
                        .font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.secondary.opacity(0.14), lineWidth: 1)
        }
    }

    private func badgePill(titleKey: String, symbol: String?, tint: Color) -> some View {
        HStack(spacing: 4) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 10, weight: .semibold))
            }
            Text(localization.text(titleKey))
                .font(.system(size: 11, weight: .medium))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background(tint.opacity(0.12), in: Capsule())
    }
}
