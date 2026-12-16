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

struct CustomApplicationIntegration: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    var displayName: String
    var bundleIdentifier: String
    var applicationPath: String
    var isEnabled: Bool
    var target: CustomIntegrationInputTarget?

    init(
        id: UUID = UUID(),
        displayName: String,
        bundleIdentifier: String,
        applicationPath: String,
        isEnabled: Bool = true,
        target: CustomIntegrationInputTarget? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.bundleIdentifier = bundleIdentifier
        self.applicationPath = applicationPath
        self.isEnabled = isEnabled
        self.target = target
    }

    var isActive: Bool {
        isEnabled && target != nil
    }
}

enum ApplicationIntegrationListEntry: Identifiable, Sendable {
    case builtIn(AppIntegrationDefinition)
    case custom(CustomApplicationIntegration)

    var id: String {
        switch self {
        case let .builtIn(definition): return "builtin:\(definition.id)"
        case let .custom(integration): return "custom:\(integration.id.uuidString)"
        }
    }

    var isCustom: Bool {
        if case .custom = self { return true }
        return false
    }

    func sortDisplayName(using localize: (String) -> String) -> String {
        switch self {
        case let .builtIn(definition):
            return definition.displayName(using: localize)
        case let .custom(integration):
            if let matchedBuiltIn = AppIntegrationCatalog.definition(matching: integration.bundleIdentifier) {
                return matchedBuiltIn.displayName(using: localize)
            }
            return integration.displayName
        }
    }

    static func sorted(
        builtIn: [AppIntegrationDefinition],
        custom: [CustomApplicationIntegration],
        using localize: (String) -> String
    ) -> [ApplicationIntegrationListEntry] {
        let entries = builtIn.map(Self.builtIn) + custom.map(Self.custom)
        return entries.sorted { lhs, rhs in
            let lhsName = lhs.sortDisplayName(using: localize)
            let rhsName = rhs.sortDisplayName(using: localize)
            let lhsEnglish = lhsName.allSatisfy(\.isASCII)
            let rhsEnglish = rhsName.allSatisfy(\.isASCII)
            if lhsEnglish != rhsEnglish { return !lhsEnglish }
            let comparison = lhsName.localizedCaseInsensitiveCompare(rhsName)
            if comparison != .orderedSame { return comparison == .orderedAscending }
            if lhs.isCustom != rhs.isCustom { return lhs.isCustom }
            return lhs.id < rhs.id
        }
    }

    @MainActor
    static func sorted(
        builtIn: [AppIntegrationDefinition],
        custom: [CustomApplicationIntegration],
        using localization: LocalizationStore
    ) -> [ApplicationIntegrationListEntry] {
        sorted(builtIn: builtIn, custom: custom, using: { localization.text($0) })
    }
}

enum ApplicationIntegrationTarget: Equatable, Sendable {
    case builtIn(ApplicationIntegration)
    case custom(CustomApplicationIntegration)

    var bundleIdentifier: String {
        switch self {
        case let .builtIn(integration): return integration.bundleIdentifier
        case let .custom(integration): return integration.bundleIdentifier
        }
    }
}

extension AppSettings {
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
                  seenBundleIDs.insert(bundleID).inserted
            else { continue }
            var normalized = entry
            normalized.bundleIdentifier = bundleID
            sanitized.append(normalized)
        }
        return sanitized
    }

    var hasAnyEnabledApplicationIntegration: Bool {
        !enabledApplicationIntegrations.isEmpty
            || customApplicationIntegrations.contains(where: \.isActive)
    }

    func customApplicationIntegration(id: UUID) -> CustomApplicationIntegration? {
        customApplicationIntegrations.first { $0.id == id }
    }

    func customApplicationIntegration(matching bundleIdentifier: String?) -> CustomApplicationIntegration? {
        guard let bundleIdentifier, !bundleIdentifier.isEmpty else { return nil }
        return customApplicationIntegrations.first { $0.bundleIdentifier == bundleIdentifier }
    }

    func activeApplicationIntegrationTarget(for bundleIdentifier: String?) -> ApplicationIntegrationTarget? {
        if let custom = customApplicationIntegration(matching: bundleIdentifier), custom.isActive {
            return .custom(custom)
        }
        if let builtIn = ApplicationIntegration.matching(bundleIdentifier),
           isApplicationIntegrationEnabled(builtIn) {
            return .builtIn(builtIn)
        }
        return nil
    }

    func validatedCustomApplicationIntegration(
        _ integration: CustomApplicationIntegration,
        excludingID: UUID? = nil,
        ownBundleIdentifier: String? = Bundle.main.bundleIdentifier
    ) -> CustomApplicationIntegration? {
        let bundleID = integration.bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !bundleID.isEmpty,
              bundleID != ownBundleIdentifier
        else { return nil }
        if let builtIn = AppIntegrationCatalog.matching(bundleID),
           isApplicationIntegrationEnabled(builtIn) {
            return nil
        }
        if customApplicationIntegrations.contains(where: {
            $0.bundleIdentifier == bundleID && $0.id != excludingID
        }) {
            return nil
        }
        var normalized = integration
        normalized.bundleIdentifier = bundleID
        return normalized
    }

    @discardableResult
    func addCustomApplicationIntegration(_ integration: CustomApplicationIntegration) -> UUID? {
        let bundleID = integration.bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !bundleID.isEmpty,
              bundleID != Bundle.main.bundleIdentifier
        else { return nil }
        if let builtIn = AppIntegrationCatalog.matching(bundleID),
           isApplicationIntegrationEnabled(builtIn) {
            return nil
        }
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

    func setCustomApplicationIntegration(id: UUID, enabled: Bool) {
        guard let index = customApplicationIntegrations.firstIndex(where: { $0.id == id }) else {
            return
        }
        customApplicationIntegrations[index].isEnabled = enabled
    }
}
