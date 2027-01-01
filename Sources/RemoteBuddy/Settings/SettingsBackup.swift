import Foundation

enum BackupError: Error, Equatable {
    case invalid, version, kind, platform, layout, tooLarge, stale, save, empty, unresolvedApp
    case capacity(Int)

    var key: String {
        switch self {
        case .invalid: "backup.invalid"
        case .version: "backup.version"
        case .kind: "backup.kind"
        case .platform: "backup.platform"
        case .layout: "backup.layout"
        case .tooLarge: "backup.too_large"
        case .stale: "backup.stale"
        case .save: "backup.save_error"
        case .empty: "backup.empty"
        case .unresolvedApp: "backup.unresolved"
        case .capacity: "backup.capacity"
        }
    }

    var logReason: String {
        switch self {
        case .invalid: "invalid"
        case .version: "version"
        case .kind: "kind"
        case .platform: "platform"
        case .layout: "layout"
        case .tooLarge: "too_large"
        case .stale: "stale"
        case .save: "save_failed"
        case .empty: "empty_selection"
        case .unresolvedApp: "unresolved_app"
        case .capacity: "capacity_exceeded"
        }
    }
}

extension RemoteModel {
    var backupModelName: String {
        switch self {
        case .rc001: "RC001"
        case .rc003: "RC003"
        case .chromecastVoiceRemote: "G9N9N"
        case .googleStreamerVoiceRemote: "GY3LE"
        case .g10sProBT: "G10S-Pro-BT"
        case .googleTVG10: "Google-TV-G10"
        case .t1Remote: "T1"
        case .unknown: "Unknown"
        }
    }

    func acceptsBackup(from source: RemoteModel) -> Bool {
        self != .unknown && (self == source || ([.rc001, .rc003].contains(self) && [.rc001, .rc003].contains(source)))
    }
}

/// Exchange files contain no peripheral identity, local paths or installation-specific IDs.
struct SettingsBackup: Codable, Equatable {
    enum Kind: String, Codable {
        case phrases, mappings

        var version: Int { self == .mappings ? 2 : 1 }

        var discussionCategory: String {
            switch self {
            case .phrases: "常用语分享"
            case .mappings: "按键映射-MacOS"
            }
        }

        func newDiscussionURL(title: String, pasteHint: String) throws -> URL {
            let page = AppLinks.githubRepository.appendingPathComponent("discussions/new")
            guard var components = URLComponents(url: page, resolvingAgainstBaseURL: false) else {
                throw BackupError.invalid
            }
            // Only the template travels in the URL. Keep user content out of browser history.
            let body = "<!-- \(pasteHint) -->\n```json\n\n```"
            components.queryItems = [
                URLQueryItem(name: "category", value: discussionCategory.lowercased()),
                URLQueryItem(name: "title", value: title),
                URLQueryItem(name: "body", value: body),
            ]
            // GitHub interprets a literal '+' as a space in query values.
            components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
            guard let url = components.url else { throw BackupError.invalid }
            return url
        }
    }

    var version = 1
    var kind: Kind
    var platform = "macOS"
    var model: RemoteModel
    var layout: [String]
    var phrases: PhraseBackup?
    var scopes: [MappingScopeBackup]?

    var website: String?
    var github: String?

    static func phraseFile(_ archive: CommonPhraseArchive, model: RemoteModel) -> Self {
        Self(kind: .phrases, model: model, layout: keys(.phrases, model),
             phrases: PhraseBackup(archive: archive, model: model),
             website: AppLinks.chineseWebsite.absoluteString, github: AppLinks.githubRepository.absoluteString)
    }

    var filename: String {
        let base = model.backupModelName + "-" + kind.rawValue
        guard let scopes else { return base + ".json" }
        var suffix = ""
        if scopes.count == 1, let scope = scopes.first {
            let component = (scope.bundleID ?? "global").filter { $0.isASCII && ($0.isLetter || $0.isNumber || ".-_".contains($0)) }
            if !component.isEmpty { suffix = "-" + component.prefix(100) }
        }
        return base + suffix + "-macOS.json"
    }

    static func read(from url: URL) throws -> Data {
        try CommonPhraseFileReader.read(from: url, maximumBytes: byteLimit)
    }

    static let byteLimit = 16 * 1024 * 1024

    static func keys(_ kind: Kind, _ model: RemoteModel) -> [String] {
        let buttons = kind == .phrases ? CommonPhraseStore.buttons(for: model)
            : RemoteCatalog.descriptor(for: model).customizableButtons
        return buttons.map(\.rawValue).sorted()
    }

    static func decode(_ data: Data, kind: Kind, target: RemoteModel) throws -> Self {
        guard data.count <= byteLimit else { throw BackupError.tooLarge }
        // Check the envelope before decoding any platform-specific actions.
        struct Header: Decodable { let version: Int; let kind: Kind; let platform: String }
        let decoder = JSONDecoder()
        let header = try decoder.decode(Header.self, from: data)
        guard header.version == header.kind.version else { throw BackupError.version }
        guard header.kind == kind else { throw BackupError.kind }
        guard kind == .phrases || header.platform == "macOS" else { throw BackupError.platform }
        let backup = try decoder.decode(Self.self, from: data)
        try backup.validate(target: target)
        return backup
    }

    static func pastedData(_ text: String) throws -> Data {
        guard text.utf8.count <= byteLimit + 1024 else { throw BackupError.tooLarge }
        var json = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while json.hasPrefix("<!--"), let close = json.range(of: "-->") {
            json = json[close.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if json.hasPrefix("```") {
            guard let first = json.firstIndex(where: \.isNewline), json.hasSuffix("```"),
                  ["```", "```json"].contains(json[..<first].trimmingCharacters(in: .whitespaces).lowercased())
            else { throw BackupError.invalid }
            json = String(json[json.index(after: first)...].dropLast(3))
        }
        return Data(json.utf8)
    }

    func encoded() throws -> Data {
        try validate(target: model)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(self)
        guard data.count <= Self.byteLimit else { throw BackupError.tooLarge }
        return data
    }

    func validate(target: RemoteModel) throws {
        guard version == kind.version else { throw BackupError.version }
        guard target.acceptsBackup(from: model), !layout.isEmpty,
              layout.sorted() == Self.keys(kind, target), layout.sorted() == Self.keys(kind, model)
        else { throw BackupError.layout }
        switch kind {
        case .phrases:
            guard platform == "macOS" || platform == "Windows", let phrases, scopes == nil else { throw BackupError.invalid }
            try phrases.validate(keys: Set(layout))
        case .mappings:
            guard platform == "macOS" else { throw BackupError.platform }
            guard let scopes, !scopes.isEmpty, phrases == nil, Set(scopes.map(\.id)).count == scopes.count
            else { throw BackupError.invalid }
            for scope in scopes { try scope.validate(keys: Set(layout), model: target) }
        }
    }
}

struct PhraseBackup: Codable, Equatable {
    var entries: [CommonPhrase]
    var bindings: [String: String]
    var unassigned: [String]

    func validate(keys: Set<String>) throws {
        guard Set(unassigned).count == unassigned.count, Set(unassigned).isSubset(of: keys),
              Set(bindings.keys).isSubset(of: keys), Set(bindings.keys).isDisjoint(with: unassigned)
        else { throw BackupError.invalid }
        try CommonPhraseArchive(entries: entries, bindings: bindings).validate()
    }

    init(archive: CommonPhraseArchive, model: RemoteModel) {
        let keys = SettingsBackup.keys(.phrases, model)
        var ids: [String: String] = [:]
        entries = archive.entries.enumerated().map { index, phrase in
            let id = String(index + 1)
            ids[phrase.id] = id
            return CommonPhrase(id: id, text: phrase.text, label: phrase.label)
        }
        bindings = archive.bindings.filter { keys.contains($0.key) }.compactMapValues { ids[$0] }
        unassigned = keys.filter { archive.bindings[$0] == nil }
    }
}

struct PhraseMerge {
    let original: CommonPhraseArchive
    let result: CommonPhraseArchive
    let reused: Int
    let changedKeys: [String]
    var added: Int { result.entries.count - original.entries.count }

    init(_ backup: SettingsBackup, into archive: CommonPhraseArchive, model: RemoteModel) throws {
        try backup.validate(target: model)
        guard let incoming = backup.phrases else { throw BackupError.kind }
        original = archive
        var draft = archive
        // Match complete authored text, including boundary whitespace. Never trust a foreign ID.
        var byText: [String: String] = [:]
        for phrase in archive.entries where byText[phrase.text] == nil { byText[phrase.text] = phrase.id }
        var ids: [String: String] = [:]
        for phrase in incoming.entries {
            if let id = byText[phrase.text] {
                ids[phrase.id] = id
            } else {
                let id = "user-" + UUID().uuidString
                draft.entries.append(CommonPhrase(id: id, text: phrase.text, label: phrase.label))
                ids[phrase.id] = id
                byText[phrase.text] = id
            }
        }
        let excess = draft.entries.count - CommonPhraseArchive.maximumEntryCount
        guard excess <= 0 else { throw BackupError.capacity(excess) }
        for (key, id) in incoming.bindings { draft.bindings[key] = ids[id] }
        for key in incoming.unassigned { draft.bindings[key] = nil }
        try draft.validate()
        changedKeys = backup.layout.filter { draft.bindings[$0] != archive.bindings[$0] }
        reused = incoming.entries.count - (draft.entries.count - archive.entries.count)
        result = draft
    }
}
