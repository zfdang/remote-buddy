import Combine
import Foundation

struct UpdateReleaseNoteSection: Equatable, Sendable {
    let tag: String
    let publishedAt: Date?
    let notes: [String]
}

struct UpdateManifestReleaseEntry: Equatable, Sendable {
    let tag: String
    let publishedAt: Date?
    let notes: String
}

struct UpdateManifestSnapshot: Equatable, Sendable {
    let tag: String
    let publishedAt: Date?
    let notes: String?
    let recentReleases: [UpdateManifestReleaseEntry]
    let releasesURL: URL?
}

struct AvailableUpdateInformation: Equatable, Sendable {
    let displayVersion: String
    let buildVersion: String
    let releaseNotes: [String]
    let publishedAt: Date?
    let releaseNoteSections: [UpdateReleaseNoteSection]
    let changelogURL: URL

    init(
        displayVersion: String,
        buildVersion: String,
        releaseNotes: [String],
        publishedAt: Date? = nil,
        releaseNoteSections: [UpdateReleaseNoteSection]? = nil,
        changelogURL: URL? = nil
    ) {
        self.displayVersion = displayVersion
        self.buildVersion = buildVersion
        self.releaseNotes = releaseNotes
        self.publishedAt = publishedAt
        if let releaseNoteSections {
            self.releaseNoteSections = releaseNoteSections
        } else if releaseNotes.isEmpty {
            self.releaseNoteSections = []
        } else {
            self.releaseNoteSections = [
                UpdateReleaseNoteSection(
                    tag: displayVersion,
                    publishedAt: publishedAt,
                    notes: releaseNotes
                )
            ]
        }
        self.changelogURL = changelogURL ?? UpdateVersion.changelogURL(from: nil, to: displayVersion)
    }
}

enum UpdateInformationState: Equatable {
    case idle
    case checking
    case upToDate
    case unavailable
    case available(AvailableUpdateInformation)
}

enum UpdateVersion {
    struct ComparableReleaseTag: Comparable, Equatable, Sendable {
        let year: Int
        let month: Int
        let day: Int
        let suffix: Int
        let canonical: String

        static func < (lhs: Self, rhs: Self) -> Bool {
            (lhs.year, lhs.month, lhs.day, lhs.suffix) < (rhs.year, rhs.month, rhs.day, rhs.suffix)
        }
    }

    static func normalized(_ rawValue: String) -> String? {
        let stripped = rawValue.hasPrefix("v") ? String(rawValue.dropFirst()) : rawValue
        let value = stripped.range(of: #"^\d{2}-\d{2}-\d{2}\.\d{3,4}$"#, options: .regularExpression) != nil
            ? stripped.replacingOccurrences(of: "-", with: ".") : stripped
        guard value.range(of: #"^\d+(?:\.\d+){1,3}$"#, options: .regularExpression) != nil else {
            return nil
        }
        return value
    }

    static func parseTag(_ rawValue: String) -> ComparableReleaseTag? {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let regex = try? NSRegularExpression(
            pattern: #"^[vV]?(\d{2})[-.](\d{2})[-.](\d{2})\.(\d{3,4})$"#
        ) else { return nil }
        let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
        guard let match = regex.firstMatch(in: trimmed, range: range),
              let yearRange = Range(match.range(at: 1), in: trimmed),
              let monthRange = Range(match.range(at: 2), in: trimmed),
              let dayRange = Range(match.range(at: 3), in: trimmed),
              let suffixRange = Range(match.range(at: 4), in: trimmed),
              let year = Int(trimmed[yearRange]),
              let month = Int(trimmed[monthRange]), (1...12).contains(month),
              let day = Int(trimmed[dayRange]), (1...31).contains(day),
              let suffix = Int(trimmed[suffixRange])
        else {
            return nil
        }
        let canonical = "v\(trimmed[yearRange])-\(trimmed[monthRange])-\(trimmed[dayRange]).\(trimmed[suffixRange])"
        return ComparableReleaseTag(year: year, month: month, day: day, suffix: suffix, canonical: canonical)
    }

    static func changelogURL(
        from installedVersion: String?,
        to targetTag: String,
        fallbackReleasesURL: URL? = nil
    ) -> URL {
        if let installedVersion,
           let installed = parseTag(installedVersion),
           let target = parseTag(targetTag),
           installed < target,
           let url = URL(string: "https://github.com/zfdang/remote-buddy/compare/\(installed.canonical)...\(target.canonical)")
        {
            return url
        }
        if let fallbackReleasesURL, UpdateReleaseNotes.isTrustedReleasesURL(fallbackReleasesURL) {
            return fallbackReleasesURL
        }
        if let target = parseTag(targetTag),
           let url = URL(string: "https://github.com/zfdang/remote-buddy/releases/tag/\(target.canonical)")
        {
            return url
        }
        return AppLinks.githubReleases
    }
}

enum UpdateReleaseNotes {
    static let maxManifestBytes = 64 * 1024
    static let maxRecentReleases = 10

    private static let prSuffixPattern = #" by @[^\s]+ in https://github\.com/[^/\s]+/[^/\s]+/pull/(\d+)"#
    private static let markdownLinkPattern = #"\[([^\]]+)\]\(https?://[^)\s]+\)"#
    private static let markdownEscapePattern = #"\\([\\`\*_\[\]<>])"#
    private static let standaloneCompareLinkPattern = #"^\[查看完整变化\]\(https?://[^)\s]+\)$"#

    private struct RawManifest: Decodable {
        let tag: String
        let publishedAt: String?
        let notes: String?
        let releasesUrl: String?
        let recentReleases: [RawRecentRelease]?
    }

    private struct RawRecentRelease: Decodable {
        let tag: String?
        let publishedAt: String?
        let notes: String?
    }

    static func parse(_ text: String) -> [String] {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        return normalized.split(separator: "\n", omittingEmptySubsequences: false).compactMap { rawLine in
            let filtered = String(rawLine.unicodeScalars.filter { scalar in
                scalar.value == 9 || (scalar.value >= 32 && scalar.value != 127)
            })
            var value = filtered.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty, !value.hasPrefix("#") else { return nil }

            let lowered = value.lowercased()
            if lowered.hasPrefix("**full changelog**:") {
                return nil
            }
            if let compareRegex = try? NSRegularExpression(pattern: standaloneCompareLinkPattern) {
                let fullRange = NSRange(value.startIndex..<value.endIndex, in: value)
                if compareRegex.firstMatch(in: value, range: fullRange) != nil {
                    return nil
                }
            }

            if value.hasPrefix("- ") || value.hasPrefix("• ") || value.hasPrefix("* ") {
                value.removeFirst(2)
            }
            value = replace(value, pattern: prSuffixPattern, options: [.caseInsensitive], template: " (#$1)")
            value = replace(value, pattern: markdownLinkPattern, template: "$1")
            value = replace(value, pattern: markdownEscapePattern, template: "$1")
            value = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? nil : value
        }
    }

    static func isTrustedReleasesURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              url.host?.lowercased() == "github.com",
              url.port == nil,
              url.user == nil,
              url.password == nil,
              !url.pathComponents.contains("..")
        else { return false }
        let path = url.standardized.path.lowercased()
        return path == "/zfdang/remote-buddy/releases"
            || path.hasPrefix("/zfdang/remote-buddy/releases/")
    }

    static func parseManifest(data: Data) throws -> UpdateManifestSnapshot {
        guard data.count <= maxManifestBytes else {
            throw URLError(.dataLengthExceedsMaximum)
        }
        let raw = try JSONDecoder().decode(RawManifest.self, from: data)
        guard let canonicalTag = UpdateVersion.parseTag(raw.tag)?.canonical else {
            throw URLError(.cannotParseResponse)
        }
        let releasesURL = raw.releasesUrl
            .flatMap(URL.init(string:))
            .flatMap { isTrustedReleasesURL($0) ? $0 : nil }

        var recent: [UpdateManifestReleaseEntry] = []
        var seenTags = Set<String>()
        for item in raw.recentReleases ?? [] {
            guard let itemTag = item.tag,
                  let parsedTag = UpdateVersion.parseTag(itemTag)?.canonical,
                  let notes = item.notes,
                  !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  seenTags.insert(parsedTag.lowercased()).inserted
            else { continue }
            recent.append(UpdateManifestReleaseEntry(
                tag: parsedTag,
                publishedAt: parseISO8601Date(item.publishedAt),
                notes: notes
            ))
            if recent.count >= maxRecentReleases {
                break
            }
        }

        return UpdateManifestSnapshot(
            tag: canonicalTag,
            publishedAt: parseISO8601Date(raw.publishedAt),
            notes: raw.notes,
            recentReleases: recent,
            releasesURL: releasesURL
        )
    }

    static func buildInformation(
        displayVersion: String,
        buildVersion: String,
        fallbackDescription: String?,
        manifest: UpdateManifestSnapshot?,
        installedVersion: String?
    ) -> AvailableUpdateInformation {
        let fallbackLines = fallbackDescription.map(parse) ?? []
        let installedTag = installedVersion.flatMap(UpdateVersion.parseTag)
        let targetTag = UpdateVersion.parseTag(displayVersion)
        let matchingManifest: UpdateManifestSnapshot? = {
            guard let manifest else { return nil }
            if manifest.tag.lowercased() == displayVersion.lowercased() {
                return manifest
            }
            if let targetTag, let manifestTag = UpdateVersion.parseTag(manifest.tag), targetTag == manifestTag {
                return manifest
            }
            return nil
        }()

        let topLevelNotes: [String] = {
            if let manifestNotes = matchingManifest?.notes {
                let parsed = parse(manifestNotes)
                if !parsed.isEmpty { return parsed }
            }
            return fallbackLines
        }()
        let topLevelDate = matchingManifest?.publishedAt

        var sections: [UpdateReleaseNoteSection] = []
        if let manifest = matchingManifest, !manifest.recentReleases.isEmpty {
            let candidates = manifest.recentReleases.compactMap { entry -> (UpdateVersion.ComparableReleaseTag, UpdateManifestReleaseEntry)? in
                guard let tag = UpdateVersion.parseTag(entry.tag) else { return nil }
                if let targetTag, tag > targetTag { return nil }
                if let installedTag, tag <= installedTag { return nil }
                return (tag, entry)
            }
            .sorted { $0.0 > $1.0 }

            for (entryTag, entry) in candidates {
                let isCurrentTarget = targetTag.map { $0 == entryTag }
                    ?? (entry.tag.lowercased() == displayVersion.lowercased())
                let lines = (isCurrentTarget && !topLevelNotes.isEmpty) ? topLevelNotes : parse(entry.notes)
                guard !lines.isEmpty else { continue }
                let date = isCurrentTarget ? (topLevelDate ?? entry.publishedAt) : entry.publishedAt
                sections.append(UpdateReleaseNoteSection(tag: entry.tag, publishedAt: date, notes: lines))
            }

            if !topLevelNotes.isEmpty,
               !sections.contains(where: { section in
                   if let targetTag, let sectionTag = UpdateVersion.parseTag(section.tag) {
                       return targetTag == sectionTag
                   }
                   return section.tag.lowercased() == displayVersion.lowercased()
               })
            {
                sections.insert(
                    UpdateReleaseNoteSection(tag: displayVersion, publishedAt: topLevelDate, notes: topLevelNotes),
                    at: 0
                )
            }
        }

        if sections.isEmpty && !topLevelNotes.isEmpty {
            sections = [
                UpdateReleaseNoteSection(tag: displayVersion, publishedAt: topLevelDate, notes: topLevelNotes)
            ]
        }

        let flatNotes = sections.first?.notes ?? topLevelNotes
        let changelogURL = UpdateVersion.changelogURL(
            from: installedVersion,
            to: targetTag?.canonical ?? displayVersion,
            fallbackReleasesURL: matchingManifest?.releasesURL
        )

        return AvailableUpdateInformation(
            displayVersion: displayVersion,
            buildVersion: buildVersion,
            releaseNotes: flatNotes,
            publishedAt: topLevelDate,
            releaseNoteSections: sections,
            changelogURL: changelogURL
        )
    }

    private static func parseISO8601Date(_ raw: String?) -> Date? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: raw) {
            return date
        }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: raw)
    }

    private static func replace(
        _ input: String,
        pattern: String,
        options: NSRegularExpression.Options = [],
        template: String
    ) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return input }
        let range = NSRange(input.startIndex..<input.endIndex, in: input)
        return regex.stringByReplacingMatches(in: input, range: range, withTemplate: template)
    }
}

@MainActor
final class UpdateInformationStore: ObservableObject {
    @Published private(set) var state: UpdateInformationState = .idle
    @Published private(set) var hasUnseenUpdate = false

    private struct PendingUpdate: Equatable {
        let displayVersion: String
        let buildVersion: String
        let fallbackDescription: String?

        var identifier: String {
            "\(displayVersion)|\(buildVersion)"
        }
    }

    private static let lastSeenUpdateIdentifierKey =
        "updateInformation.lastSeenUpdateIdentifier"

    private let userDefaults: UserDefaults
    private var pendingUpdate: PendingUpdate?
    private var checkingDeadline: ScheduledOperation?
    private var manifestTask: Task<Void, Never>?
    private var manifestLoadedForIdentifier: String?
    private var checkingGeneration = UUID()
    private let schedule: OperationScheduler
    private let checkingTimeout: TimeInterval
    private let installedVersionProvider: @Sendable () -> String
    private let fetchManifest: (@Sendable () async -> UpdateManifestSnapshot?)?

    init(
        userDefaults: UserDefaults = .standard,
        checkingTimeout: TimeInterval = 30,
        schedule: @escaping OperationScheduler = ScheduledOperation.mainQueue,
        installedVersionProvider: @escaping @Sendable () -> String = {
            Bundle.main.object(forInfoDictionaryKey: "BuddyReleaseVersion") as? String
                ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
                ?? ""
        },
        fetchManifest: (@Sendable () async -> UpdateManifestSnapshot?)? = nil
    ) {
        self.userDefaults = userDefaults
        self.checkingTimeout = checkingTimeout
        self.schedule = schedule
        self.installedVersionProvider = installedVersionProvider
        self.fetchManifest = fetchManifest
    }

    isolated deinit {
        checkingDeadline?.cancel()
        manifestTask?.cancel()
    }

    nonisolated static func fetchOfficialManifest() async -> UpdateManifestSnapshot? {
        guard let officialManifestURL = URL(string: "https://remote.zfdang.com/downloads/latest.json") else {
            return nil
        }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 5
        config.timeoutIntervalForResource = 5
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        var request = URLRequest(
            url: officialManifestURL,
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: 5
        )
        request.setValue("RemoteBuddy-macOS/1.0", forHTTPHeaderField: "User-Agent")

        do {
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse,
                  http.statusCode == 200,
                  let finalURL = http.url,
                  finalURL.scheme?.lowercased() == "https",
                  finalURL.host?.lowercased() == "remote.zfdang.com"
            else {
                return nil
            }
            if http.expectedContentLength > Int64(UpdateReleaseNotes.maxManifestBytes) {
                return nil
            }
            var data = Data()
            if http.expectedContentLength > 0 {
                data.reserveCapacity(Int(http.expectedContentLength))
            }
            for try await byte in bytes {
                guard data.count < UpdateReleaseNotes.maxManifestBytes else {
                    return nil
                }
                data.append(byte)
            }
            return try UpdateReleaseNotes.parseManifest(data: data)
        } catch {
            return nil
        }
    }

    private func cancelCheckingDeadline() {
        checkingGeneration = UUID()
        checkingDeadline?.cancel()
        checkingDeadline = nil
    }

    private func cancelManifestTask() {
        manifestTask?.cancel()
        manifestTask = nil
    }

    func beginChecking(timeoutEnabled: Bool = true) {
        cancelCheckingDeadline()
        cancelManifestTask()
        manifestLoadedForIdentifier = nil
        state = .checking
        guard timeoutEnabled else { return }
        let generation = checkingGeneration
        checkingDeadline = schedule(checkingTimeout) { [weak self] in
            guard let self, self.checkingGeneration == generation,
                  self.state == .checking else { return }
            self.setUnavailable()
        }
    }

    func reset() {
        cancelCheckingDeadline()
        cancelManifestTask()
        manifestLoadedForIdentifier = nil
        pendingUpdate = nil
        state = .idle
        clearUnseenUpdate(reason: "update_state_reset")
    }

    func setUpToDate() {
        cancelCheckingDeadline()
        cancelManifestTask()
        manifestLoadedForIdentifier = nil
        pendingUpdate = nil
        state = .upToDate
        clearUnseenUpdate(reason: "up_to_date")
    }

    func setUnavailable() {
        cancelCheckingDeadline()
        cancelManifestTask()
        manifestLoadedForIdentifier = nil
        pendingUpdate = nil
        state = .unavailable
        clearUnseenUpdate(reason: "update_information_unavailable")
    }

    func setAvailable(
        displayVersion: String,
        buildVersion: String,
        fallbackDescription: String?
    ) {
        let pending = PendingUpdate(
            displayVersion: displayVersion,
            buildVersion: buildVersion,
            fallbackDescription: fallbackDescription
        )
        let candidateChanged = pendingUpdate?.identifier != pending.identifier
        let installedVersion = installedVersionProvider()
        if !candidateChanged, case .available = state {
            cancelCheckingDeadline()
            if manifestTask == nil,
               manifestLoadedForIdentifier != pending.identifier,
               fetchManifest != nil
            {
                startManifestEnrichment(
                    displayVersion: displayVersion,
                    buildVersion: buildVersion,
                    fallbackDescription: fallbackDescription,
                    installedVersion: installedVersion,
                    expectedIdentifier: pending.identifier
                )
            }
            return
        }
        cancelCheckingDeadline()
        cancelManifestTask()
        manifestLoadedForIdentifier = nil
        pendingUpdate = pending
        state = .available(UpdateReleaseNotes.buildInformation(
            displayVersion: displayVersion,
            buildVersion: buildVersion,
            fallbackDescription: fallbackDescription,
            manifest: nil,
            installedVersion: installedVersion
        ))
        if candidateChanged {
            hasUnseenUpdate = userDefaults.string(
                forKey: Self.lastSeenUpdateIdentifierKey
            ) != pending.identifier
            AppLogger.shared.write(
                "UPDATE BADGE phase=completed result=\(hasUnseenUpdate ? "shown" : "suppressed") " +
                    "reason=\(hasUnseenUpdate ? "new_update_detected" : "already_seen") " +
                    "display_version=\(AppLogger.stableToken(displayVersion)) " +
                    "build_version=\(AppLogger.stableToken(buildVersion))"
            )
        }

        startManifestEnrichment(
            displayVersion: displayVersion,
            buildVersion: buildVersion,
            fallbackDescription: fallbackDescription,
            installedVersion: installedVersion,
            expectedIdentifier: pending.identifier
        )
    }

    private func startManifestEnrichment(
        displayVersion: String,
        buildVersion: String,
        fallbackDescription: String?,
        installedVersion: String,
        expectedIdentifier: String
    ) {
        guard let fetchManifest else { return }
        manifestTask = Task { [weak self] in
            let manifest = await fetchManifest()
            guard !Task.isCancelled, let self,
                  self.pendingUpdate?.identifier == expectedIdentifier
            else { return }
            self.manifestTask = nil
            guard let manifest else { return }
            self.manifestLoadedForIdentifier = expectedIdentifier
            self.state = .available(UpdateReleaseNotes.buildInformation(
                displayVersion: displayVersion,
                buildVersion: buildVersion,
                fallbackDescription: fallbackDescription,
                manifest: manifest,
                installedVersion: installedVersion
            ))
        }
    }

    func waitForPendingManifestForTesting() async {
        await manifestTask?.value
    }

    var hasPendingManifestTaskForTesting: Bool {
        manifestTask != nil
    }

    func markAvailableUpdateSeen() {
        guard hasUnseenUpdate, let pendingUpdate else { return }
        userDefaults.set(pendingUpdate.identifier, forKey: Self.lastSeenUpdateIdentifierKey)
        hasUnseenUpdate = false
        AppLogger.shared.write(
            "UPDATE BADGE phase=completed result=cleared reason=settings_opened " +
                "display_version=\(AppLogger.stableToken(pendingUpdate.displayVersion)) " +
                "build_version=\(AppLogger.stableToken(pendingUpdate.buildVersion))"
        )
    }

    private func clearUnseenUpdate(reason: String) {
        guard hasUnseenUpdate else { return }
        hasUnseenUpdate = false
        AppLogger.shared.write(
            "UPDATE BADGE phase=completed result=cleared reason=\(reason)"
        )
    }
}
