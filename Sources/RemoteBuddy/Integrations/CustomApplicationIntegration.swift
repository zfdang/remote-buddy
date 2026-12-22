import CoreGraphics
import Foundation

struct NormalizedAccessibilityFrame: Codable, Equatable, Sendable {
    let x: Double
    let y: Double
    let width: Double
    let height: Double

    static func from(elementFrame: CGRect?, windowFrame: CGRect?) -> Self? {
        guard let elementFrame, let windowFrame,
              windowFrame.width > 0, windowFrame.height > 0,
              elementFrame.width > 0, elementFrame.height > 0
        else { return nil }
        let normalized = Self(
            x: (elementFrame.minX - windowFrame.minX) / windowFrame.width,
            y: (elementFrame.minY - windowFrame.minY) / windowFrame.height,
            width: elementFrame.width / windowFrame.width,
            height: elementFrame.height / windowFrame.height
        )
        guard normalized.x.isFinite, normalized.y.isFinite,
              normalized.width.isFinite, normalized.height.isFinite
        else { return nil }
        return normalized
    }

    func manhattanDistance(to other: Self) -> Double? {
        let distance = abs(x - other.x) +
            abs(y - other.y) +
            abs(width - other.width) +
            abs(height - other.height)
        return distance.isFinite ? distance : nil
    }
}

struct CustomIntegrationAccessibilityTarget: Codable, Equatable, Sendable {
    let role: String
    let subrole: String
    let roleDescription: String
    let identifier: String
    let title: String
    let description: String
    let help: String
    let placeholder: String
    let context: String
    let ancestorRoles: [String]
    let normalizedFrame: NormalizedAccessibilityFrame?

    var hasOwnSemanticFingerprint: Bool {
        [identifier, title, description, help, placeholder].contains {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    var hasSemanticFingerprint: Bool {
        hasOwnSemanticFingerprint
    }

    var summaryLabel: String? {
        let candidates = [placeholder, title, description, help, identifier, roleDescription]
        for candidate in candidates {
            let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if trimmed.count > 36 {
                return "\(trimmed.prefix(35))…"
            }
            return trimmed
        }
        return nil
    }
}

struct CustomIntegrationCoordinateTarget: Codable, Equatable, Sendable {
    let horizontalRatio: Double
    let verticalRatio: Double
    let bottomInset: Double
    let minimumWindowWidth: Double
    let minimumWindowHeight: Double

    static func from(clickPoint: CGPoint, windowFrame: CGRect) -> Self? {
        guard windowFrame.width >= 120, windowFrame.height >= 120,
              windowFrame.contains(clickPoint),
              clickPoint.x.isFinite, clickPoint.y.isFinite
        else { return nil }
        let horizontal = (clickPoint.x - windowFrame.minX) / windowFrame.width
        let vertical = (clickPoint.y - windowFrame.minY) / windowFrame.height
        let bottomInset = windowFrame.maxY - clickPoint.y
        guard horizontal.isFinite, vertical.isFinite, bottomInset.isFinite,
              (0...1).contains(horizontal), (0...1).contains(vertical), bottomInset >= 0
        else { return nil }
        return Self(
            horizontalRatio: horizontal,
            verticalRatio: vertical,
            bottomInset: bottomInset,
            minimumWindowWidth: max(120, min(windowFrame.width * 0.5, 320)),
            minimumWindowHeight: max(120, min(windowFrame.height * 0.5, 240))
        )
    }

    func focusPoint(in windowFrame: CGRect) -> CGPoint? {
        guard windowFrame.width.isFinite, windowFrame.height.isFinite,
              horizontalRatio.isFinite, verticalRatio.isFinite,
              bottomInset.isFinite, bottomInset >= 0,
              minimumWindowWidth.isFinite, minimumWindowHeight.isFinite,
              (0...1).contains(horizontalRatio), (0...1).contains(verticalRatio),
              windowFrame.width >= max(120, minimumWindowWidth),
              windowFrame.height >= max(120, minimumWindowHeight)
        else { return nil }

        let x = windowFrame.minX + windowFrame.width * horizontalRatio
        let y: Double
        if verticalRatio >= 0.65 {
            let clampedInset = min(windowFrame.height * (1 - verticalRatio), bottomInset)
            y = windowFrame.maxY - clampedInset
        } else {
            y = windowFrame.minY + windowFrame.height * verticalRatio
        }
        let point = CGPoint(x: x, y: y)
        guard point.x.isFinite, point.y.isFinite, windowFrame.contains(point) else { return nil }
        return point
    }
}

enum CustomIntegrationInputTarget: Codable, Equatable, Sendable {
    case accessibility(CustomIntegrationAccessibilityTarget)
    case windowCoordinate(CustomIntegrationCoordinateTarget)
}

/// Persisted per-catalog-app configuration override (focus mode, optional recorded custom focus,
/// and native voice settings). Absence of an entry means `defaultFor(_:)`.
struct CatalogApplicationIntegrationConfig: Codable, Equatable, Sendable {
    var focusMode: AppFocusMode
    var customFocusTarget: CustomIntegrationInputTarget?
    var nativeVoice: AppNativeVoiceConfiguration

    init(
        focusMode: AppFocusMode = .builtIn,
        customFocusTarget: CustomIntegrationInputTarget? = nil,
        nativeVoice: AppNativeVoiceConfiguration = AppNativeVoiceConfiguration()
    ) {
        self.focusMode = focusMode
        self.customFocusTarget = customFocusTarget
        self.nativeVoice = nativeVoice
    }

    static func defaultFor(_ definition: AppIntegrationDefinition) -> Self {
        Self(
            focusMode: .builtIn,
            customFocusTarget: nil,
            nativeVoice: .defaultFor(preset: definition.defaultNativeVoice)
        )
    }

    func normalizedForPersistence() -> Self {
        Self(
            focusMode: focusMode,
            customFocusTarget: customFocusTarget,
            nativeVoice: nativeVoice.normalizedForPersistence()
        )
    }
}

/// Persisted user-added application integration (apps not in `AppIntegrationCatalog`).
struct CustomApplicationIntegration: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    var displayName: String
    var bundleIdentifier: String
    var applicationPath: String
    var focusMode: AppFocusMode
    var target: CustomIntegrationInputTarget?
    var nativeVoice: AppNativeVoiceConfiguration

    init(
        id: UUID = UUID(),
        displayName: String,
        bundleIdentifier: String,
        applicationPath: String,
        focusMode: AppFocusMode = .custom,
        target: CustomIntegrationInputTarget? = nil,
        nativeVoice: AppNativeVoiceConfiguration = AppNativeVoiceConfiguration()
    ) {
        self.id = id
        self.displayName = displayName
        self.bundleIdentifier = bundleIdentifier
        self.applicationPath = applicationPath
        self.focusMode = focusMode == .builtIn ? .off : focusMode
        self.target = target
        self.nativeVoice = nativeVoice
    }

    var isFocusActive: Bool {
        focusMode == .custom && target != nil
    }

    var isNativeVoiceActive: Bool {
        nativeVoice.isActive
    }

    var isActive: Bool {
        isFocusActive || isNativeVoiceActive
    }
}

/// Unified runtime/UI view model representing a single app entry in App Integrations,
/// regardless of whether it ships with built-in catalog metadata or was added by the user.
struct AppIntegrationEntry: Identifiable, Equatable, Sendable {
    static func catalogID(for integration: ApplicationIntegration) -> String {
        "catalog:\(integration.rawValue)"
    }

    static func userID(for id: UUID) -> String {
        "user:\(id.uuidString)"
    }

    let id: String
    let catalogIntegration: ApplicationIntegration?
    let userIntegrationID: UUID?
    let displayName: String
    let bundleIdentifier: String
    let foregroundBundleIdentifiers: [String]
    let launchBundleIdentifiers: [String]
    let applicationPath: String?
    let builtInFocusDetailKey: String?
    let defaultNativeVoicePreset: AppNativeVoicePreset?
    var focusMode: AppFocusMode
    var customFocusTarget: CustomIntegrationInputTarget?
    var nativeVoice: AppNativeVoiceConfiguration

    var hasBuiltInFocus: Bool { catalogIntegration != nil }
    var isRemovable: Bool { catalogIntegration == nil }

    var isFocusActive: Bool {
        switch focusMode {
        case .off: return false
        case .builtIn: return hasBuiltInFocus
        case .custom: return customFocusTarget != nil
        }
    }

    var isNativeVoiceActive: Bool {
        nativeVoice.isActive
    }

    var isActive: Bool {
        isFocusActive || isNativeVoiceActive
    }

    static func sorted(_ entries: [AppIntegrationEntry]) -> [AppIntegrationEntry] {
        entries.sorted { lhs, rhs in
            let lhsEnglish = lhs.displayName.allSatisfy(\.isASCII)
            let rhsEnglish = rhs.displayName.allSatisfy(\.isASCII)
            if lhsEnglish != rhsEnglish { return !lhsEnglish }
            let comparison = lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName)
            if comparison != .orderedSame { return comparison == .orderedAscending }
            return lhs.id < rhs.id
        }
    }
}

enum ApplicationIntegrationTarget: Equatable, Sendable {
    case builtIn(ApplicationIntegration)
    case custom(bundleIdentifier: String, displayName: String, target: CustomIntegrationInputTarget)

    var bundleIdentifier: String {
        switch self {
        case let .builtIn(integration): return integration.bundleIdentifier
        case let .custom(bundleIdentifier, _, _): return bundleIdentifier
        }
    }
}

extension AppSettings {
    static func sanitizeCatalogApplicationIntegrations(
        _ entries: [String: CatalogApplicationIntegrationConfig]
    ) -> [String: CatalogApplicationIntegrationConfig] {
        var sanitized: [String: CatalogApplicationIntegrationConfig] = [:]
        for (key, value) in entries {
            guard ApplicationIntegration(rawValue: key) != nil else { continue }
            sanitized[key] = value.normalizedForPersistence()
        }
        return sanitized
    }

    static func sanitizeCustomApplicationIntegrations(
        _ entries: [CustomApplicationIntegration],
        ownBundleIdentifier: String? = Bundle.main.bundleIdentifier
    ) -> [CustomApplicationIntegration] {
        var seenBundleIDs: Set<String> = []
        var sanitized: [CustomApplicationIntegration] = []
        for entry in entries {
            let bundleID = entry.bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !bundleID.isEmpty,
                  bundleID != ownBundleIdentifier,
                  AppIntegrationCatalog.matching(bundleID) == nil,
                  seenBundleIDs.insert(bundleID).inserted
            else { continue }
            var normalized = entry
            normalized.bundleIdentifier = bundleID
            if normalized.focusMode == .builtIn {
                normalized.focusMode = .off
            }
            normalized.nativeVoice = entry.nativeVoice.normalizedForPersistence()
            sanitized.append(normalized)
        }
        return sanitized
    }

    // MARK: - Unified Entries

    private func catalogConfig(for definition: AppIntegrationDefinition) -> CatalogApplicationIntegrationConfig {
        guard var stored = catalogApplicationIntegrations[definition.id] else {
            return .defaultFor(definition)
        }
        if stored.nativeVoice.shortcut == nil, let preset = definition.defaultNativeVoice {
            stored.nativeVoice.shortcut = preset.shortcut
        }
        return stored
    }

    private func makeCatalogEntry(
        _ definition: AppIntegrationDefinition,
        using localize: (String) -> String
    ) -> AppIntegrationEntry {
        let config = catalogConfig(for: definition)
        return AppIntegrationEntry(
            id: AppIntegrationEntry.catalogID(for: definition.integration),
            catalogIntegration: definition.integration,
            userIntegrationID: nil,
            displayName: definition.displayName(using: localize),
            bundleIdentifier: definition.bundleIdentifier,
            foregroundBundleIdentifiers: definition.foregroundBundleIdentifiers,
            launchBundleIdentifiers: definition.launchBundleIdentifiers,
            applicationPath: nil,
            builtInFocusDetailKey: definition.detailKey,
            defaultNativeVoicePreset: definition.defaultNativeVoice,
            focusMode: config.focusMode,
            customFocusTarget: config.customFocusTarget,
            nativeVoice: config.nativeVoice
        )
    }

    private func makeUserEntry(_ integration: CustomApplicationIntegration) -> AppIntegrationEntry {
        AppIntegrationEntry(
            id: AppIntegrationEntry.userID(for: integration.id),
            catalogIntegration: nil,
            userIntegrationID: integration.id,
            displayName: integration.displayName,
            bundleIdentifier: integration.bundleIdentifier,
            foregroundBundleIdentifiers: [integration.bundleIdentifier],
            launchBundleIdentifiers: [integration.bundleIdentifier],
            applicationPath: integration.applicationPath,
            builtInFocusDetailKey: nil,
            defaultNativeVoicePreset: nil,
            focusMode: integration.focusMode == .builtIn ? .off : integration.focusMode,
            customFocusTarget: integration.target,
            nativeVoice: integration.nativeVoice
        )
    }

    func applicationIntegrationEntries(
        using localize: (String) -> String = { $0 }
    ) -> [AppIntegrationEntry] {
        let catalogEntries = AppIntegrationCatalog.all.map { makeCatalogEntry($0, using: localize) }
        let userEntries = customApplicationIntegrations.map(makeUserEntry)
        return catalogEntries + userEntries
    }

    @MainActor
    func sortedApplicationIntegrationEntries(
        using localization: LocalizationStore
    ) -> [AppIntegrationEntry] {
        AppIntegrationEntry.sorted(
            applicationIntegrationEntries(using: { localization.text($0) })
        )
    }

    func applicationIntegrationEntry(
        id entryID: String,
        using localize: (String) -> String = { $0 }
    ) -> AppIntegrationEntry? {
        if entryID.hasPrefix("catalog:") {
            let rawValue = String(entryID.dropFirst("catalog:".count))
            guard let integration = ApplicationIntegration(rawValue: rawValue) else { return nil }
            return makeCatalogEntry(AppIntegrationCatalog.definition(for: integration), using: localize)
        }
        if entryID.hasPrefix("user:") {
            guard let uuid = UUID(uuidString: String(entryID.dropFirst("user:".count))),
                  let item = customApplicationIntegration(id: uuid)
            else { return nil }
            return makeUserEntry(item)
        }
        return nil
    }

    func applicationIntegrationEntry(
        matching bundleIdentifier: String?,
        using localize: (String) -> String = { $0 }
    ) -> AppIntegrationEntry? {
        guard let bundleIdentifier, !bundleIdentifier.isEmpty else { return nil }
        if let definition = AppIntegrationCatalog.definition(matching: bundleIdentifier) {
            return makeCatalogEntry(definition, using: localize)
        }
        if let item = customApplicationIntegration(matching: bundleIdentifier) {
            return makeUserEntry(item)
        }
        return nil
    }

    // MARK: - Unified Mutations

    private func updateCatalogConfig(
        for integration: ApplicationIntegration,
        _ mutate: (inout CatalogApplicationIntegrationConfig) -> Void
    ) {
        let definition = AppIntegrationCatalog.definition(for: integration)
        let defaultConfig = CatalogApplicationIntegrationConfig.defaultFor(definition)
        var config = catalogApplicationIntegrations[integration.rawValue] ?? defaultConfig
        mutate(&config)
        let normalized = config.normalizedForPersistence()
        if normalized == defaultConfig {
            if catalogApplicationIntegrations[integration.rawValue] != nil {
                catalogApplicationIntegrations.removeValue(forKey: integration.rawValue)
            }
        } else if catalogApplicationIntegrations[integration.rawValue] != normalized {
            catalogApplicationIntegrations[integration.rawValue] = normalized
        }
    }

    func setApplicationFocusMode(_ mode: AppFocusMode, for entryID: String) {
        if entryID.hasPrefix("catalog:") {
            let rawValue = String(entryID.dropFirst("catalog:".count))
            guard let integration = ApplicationIntegration(rawValue: rawValue) else { return }
            updateCatalogConfig(for: integration) { config in
                config.focusMode = mode
            }
        } else if entryID.hasPrefix("user:") {
            guard let uuid = UUID(uuidString: String(entryID.dropFirst("user:".count))),
                  let index = customApplicationIntegrations.firstIndex(where: { $0.id == uuid })
            else { return }
            let clamped: AppFocusMode = mode == .builtIn ? .off : mode
            if customApplicationIntegrations[index].focusMode != clamped {
                customApplicationIntegrations[index].focusMode = clamped
            }
        }
    }

    @discardableResult
    func saveRecordedCustomFocusTarget(_ target: CustomIntegrationInputTarget, for entryID: String) -> Bool {
        if entryID.hasPrefix("catalog:") {
            let rawValue = String(entryID.dropFirst("catalog:".count))
            guard let integration = ApplicationIntegration(rawValue: rawValue) else { return false }
            updateCatalogConfig(for: integration) { config in
                config.customFocusTarget = target
                config.focusMode = .custom
            }
            return true
        } else if entryID.hasPrefix("user:") {
            guard let uuid = UUID(uuidString: String(entryID.dropFirst("user:".count))),
                  var integration = customApplicationIntegration(id: uuid)
            else { return false }
            integration.target = target
            integration.focusMode = .custom
            return updateCustomApplicationIntegration(integration)
        }
        return false
    }

    func setApplicationNativeVoice(_ configuration: AppNativeVoiceConfiguration, for entryID: String) {
        let normalized = configuration.normalizedForPersistence()
        if entryID.hasPrefix("catalog:") {
            let rawValue = String(entryID.dropFirst("catalog:".count))
            guard let integration = ApplicationIntegration(rawValue: rawValue) else { return }
            updateCatalogConfig(for: integration) { config in
                config.nativeVoice = normalized
            }
        } else if entryID.hasPrefix("user:") {
            guard let uuid = UUID(uuidString: String(entryID.dropFirst("user:".count))),
                  let index = customApplicationIntegrations.firstIndex(where: { $0.id == uuid })
            else { return }
            if customApplicationIntegrations[index].nativeVoice != normalized {
                customApplicationIntegrations[index].nativeVoice = normalized
            }
        }
    }

    func removeApplicationIntegration(id entryID: String) {
        guard entryID.hasPrefix("user:"),
              let uuid = UUID(uuidString: String(entryID.dropFirst("user:".count)))
        else { return }
        removeCustomApplicationIntegration(id: uuid)
    }

    // MARK: - Capability Queries

    var hasAnyEnabledFocusIntegration: Bool {
        applicationIntegrationEntries().contains(where: \.isFocusActive)
    }

    var hasAnyEnabledNativeVoiceIntegration: Bool {
        applicationIntegrationEntries().contains(where: \.isNativeVoiceActive)
    }

    var hasAnyEnabledNativeVoiceToggleIntegration: Bool {
        applicationIntegrationEntries().contains { $0.nativeVoice.usesToggleShortcut }
    }

    var hasAnyEnabledNativeVoiceShortcutIntegration: Bool {
        applicationIntegrationEntries().contains { $0.nativeVoice.isActive }
    }

    var hasAnyEnabledApplicationIntegration: Bool {
        hasAnyEnabledFocusIntegration || hasAnyEnabledNativeVoiceIntegration
    }

    var allFocusIntegrationsEnabled: Bool {
        let catalogAllEnabled = AppIntegrationCatalog.all.allSatisfy { definition in
            catalogConfig(for: definition).focusMode != .off
        }
        let userAllEnabled = customApplicationIntegrations
            .filter { $0.target != nil }
            .allSatisfy { $0.focusMode == .custom }
        return catalogAllEnabled && userAllEnabled
    }

    func nativeVoiceConfiguration(for integration: ApplicationIntegration) -> AppNativeVoiceConfiguration {
        catalogConfig(for: AppIntegrationCatalog.definition(for: integration)).nativeVoice
    }

    func setNativeVoiceConfiguration(
        _ configuration: AppNativeVoiceConfiguration,
        for integration: ApplicationIntegration
    ) {
        setApplicationNativeVoice(configuration, for: AppIntegrationEntry.catalogID(for: integration))
    }

    func activeNativeVoiceIntegration(
        for bundleIdentifier: String?
    ) -> (name: String, bundleIdentifier: String, config: AppNativeVoiceConfiguration)? {
        guard let bundleIdentifier, !bundleIdentifier.isEmpty,
              let entry = applicationIntegrationEntry(matching: bundleIdentifier),
              entry.nativeVoice.isActive
        else { return nil }
        return (entry.catalogIntegration?.title ?? entry.displayName, bundleIdentifier, entry.nativeVoice)
    }

    func customApplicationIntegration(id: UUID) -> CustomApplicationIntegration? {
        customApplicationIntegrations.first { $0.id == id }
    }

    func customApplicationIntegration(matching bundleIdentifier: String?) -> CustomApplicationIntegration? {
        guard let bundleIdentifier, !bundleIdentifier.isEmpty else { return nil }
        return customApplicationIntegrations.first { $0.bundleIdentifier == bundleIdentifier }
    }

    func activeApplicationIntegrationTarget(for bundleIdentifier: String?) -> ApplicationIntegrationTarget? {
        guard let bundleIdentifier, !bundleIdentifier.isEmpty,
              let entry = applicationIntegrationEntry(matching: bundleIdentifier)
        else { return nil }
        switch entry.focusMode {
        case .off:
            return nil
        case .builtIn:
            guard let integration = entry.catalogIntegration else { return nil }
            return .builtIn(integration)
        case .custom:
            guard let target = entry.customFocusTarget else { return nil }
            return .custom(
                bundleIdentifier: bundleIdentifier,
                displayName: entry.catalogIntegration?.title ?? entry.displayName,
                target: target
            )
        }
    }

    // MARK: - User-Added App CRUD

    func validatedCustomApplicationIntegration(
        _ integration: CustomApplicationIntegration,
        excludingID: UUID? = nil,
        ownBundleIdentifier: String? = Bundle.main.bundleIdentifier
    ) -> CustomApplicationIntegration? {
        let bundleID = integration.bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !bundleID.isEmpty,
              bundleID != ownBundleIdentifier,
              AppIntegrationCatalog.matching(bundleID) == nil
        else { return nil }
        if customApplicationIntegrations.contains(where: {
            $0.bundleIdentifier == bundleID && $0.id != excludingID
        }) {
            return nil
        }
        var normalized = integration
        normalized.bundleIdentifier = bundleID
        if normalized.focusMode == .builtIn {
            normalized.focusMode = .off
        }
        normalized.nativeVoice = integration.nativeVoice.normalizedForPersistence()
        return normalized
    }

    @discardableResult
    func addCustomApplicationIntegration(_ integration: CustomApplicationIntegration) -> UUID? {
        let bundleID = integration.bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !bundleID.isEmpty,
              bundleID != Bundle.main.bundleIdentifier,
              AppIntegrationCatalog.matching(bundleID) == nil
        else { return nil }
        if let existing = customApplicationIntegrations.first(where: { $0.bundleIdentifier == bundleID }) {
            return existing.id
        }
        guard let validated = validatedCustomApplicationIntegration(integration) else {
            return nil
        }
        customApplicationIntegrations.append(validated)
        return validated.id
    }

    @discardableResult
    func updateCustomApplicationIntegration(_ integration: CustomApplicationIntegration) -> Bool {
        guard let index = customApplicationIntegrations.firstIndex(where: { $0.id == integration.id }),
              let validated = validatedCustomApplicationIntegration(integration, excludingID: integration.id)
        else {
            return false
        }
        customApplicationIntegrations[index] = validated
        return true
    }

    func removeCustomApplicationIntegration(id: UUID) {
        customApplicationIntegrations.removeAll { $0.id == id }
    }
}
