import AppKit
import Combine
import CoreBluetooth
import SwiftUI
import UniformTypeIdentifiers

extension SettingsView {
    @ViewBuilder
    var updateInformationContent: some View {
        switch updateInformation.state {
        case .idle:
            EmptyView()
        case .checking:
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                Text(localization.text("about.version.checking"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .upToDate:
            Label(localization.text("about.version.up_to_date"), systemImage: "checkmark.circle.fill")
                .font(.headline)
                .foregroundStyle(AppTheme.successAccent(for: colorScheme))
            Text(currentVersion)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        case .unavailable:
            Label(localization.text("about.version.information_unavailable"), systemImage: "wifi.exclamationmark")
                .font(.headline)
                .foregroundStyle(AppTheme.warningAccent(for: colorScheme))
            Text(localization.text("about.version.information_unavailable_description"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        case let .available(update):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(String(
                    format: localization.text("about.version.release_notes_title"),
                    locale: localization.locale,
                    arguments: [update.displayVersion]
                ))
                .font(.headline)

                if let publishedAt = update.publishedAt {
                    Text(Self.formatReleaseDate(publishedAt))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }

                if update.releaseNoteSections.count > 1 {
                    Text(String(
                        format: localization.text("about.version.release_notes_count"),
                        locale: localization.locale,
                        arguments: [update.releaseNoteSections.count]
                    ))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                }
            }

            if update.releaseNoteSections.isEmpty {
                Text(localization.text("about.version.release_notes_unavailable"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(update.releaseNoteSections.enumerated()), id: \.offset) { _, section in
                            VStack(alignment: .leading, spacing: 4) {
                                if update.releaseNoteSections.count > 1 {
                                    Text(Self.sectionHeader(for: section))
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(Color.accentColor)
                                }

                                ForEach(Array(section.notes.enumerated()), id: \.offset) { index, note in
                                    HStack(alignment: .top, spacing: 6) {
                                        Text("\(index + 1)")
                                            .font(.system(size: 12, weight: .medium))
                                            .foregroundStyle(.secondary)
                                            .frame(width: 18, alignment: .trailing)
                                        Text(note)
                                            .font(.system(size: 12))
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                }
                .frame(maxHeight: 200)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.05 : 0.03))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(Color.secondary.opacity(0.18), lineWidth: 1)
                )
            }
        }
    }

    private static let releaseDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static func formatReleaseDate(_ date: Date) -> String {
        releaseDateFormatter.string(from: date)
    }

    private static func sectionHeader(for section: UpdateReleaseNoteSection) -> String {
        guard let publishedAt = section.publishedAt else { return section.tag }
        return "\(section.tag) (\(formatReleaseDate(publishedAt)))"
    }

    var currentVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "BuddyReleaseVersion") as? String) ??
            (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ??
            localization.text("common.value.unknown")
    }

}
