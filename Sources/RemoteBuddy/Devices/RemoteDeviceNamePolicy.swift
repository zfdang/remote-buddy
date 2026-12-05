import Foundation

enum RemoteDeviceNamePolicy {
    /// nil 表示本次没有读到有效名称；空字符串表示出厂名称，调用方应清除旧缓存。
    static func customName(
        from rawName: String?,
        model: RemoteModel
    ) -> String? {
        guard let name = observedSystemName(from: rawName) else { return nil }
        return isFactoryName(name, model: model) ? "" : name
    }

    static func displayName(
        for profile: RemoteDeviceProfile,
        among profiles: [RemoteDeviceProfile],
        defaultName: String
    ) -> String {
        let customName = normalizedName(profile.customName)
        let base: String
        let peers: [RemoteDeviceProfile]
        if customName.isEmpty {
            base = defaultName
            // 保留原型号编号：已改名的历史档案仍占据其保存顺序中的位置。
            peers = profiles.filter { $0.model == profile.model }
        } else {
            base = customName
            // 同名分组跨型号且包含离线档案；Swift 字符串比较区分大小写。
            peers = profiles.filter { normalizedName($0.customName) == customName }
        }
        guard peers.count > 1,
              let index = peers.firstIndex(where: { $0.id == profile.id })
        else { return base }
        return "\(base) \(index + 1)"
    }

    static func normalizedShortIdentifier(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard trimmed.count == 4, trimmed.allSatisfy(isHexCharacter) else { return nil }
        return trimmed
    }

    static func shortIdentifier(for profile: RemoteDeviceProfile, length: Int = 4) -> String {
        if length == 4, let hardware = normalizedShortIdentifier(profile.hardwareShortID) {
            return hardware
        }
        for candidate in [
            profile.hidFingerprint,
            profile.bluetoothIdentifier?.uuidString,
            profile.id.uuidString,
        ] {
            guard let candidate else { continue }
            let hex = candidate.uppercased().filter(isHexCharacter)
            if hex.count >= length {
                return String(hex.prefix(length))
            }
        }
        return String(profile.id.uuidString.uppercased().filter(isHexCharacter).prefix(length))
    }

    static func disambiguatedModelName(
        for profile: RemoteDeviceProfile,
        among profiles: [RemoteDeviceProfile],
        baseModelName: String
    ) -> String {
        let peers = profiles.filter { $0.model == profile.model }
        guard peers.count > 1 else { return baseModelName }

        let resolved = resolvedShortIdentifiers(for: peers)
        let resolvedShortID = resolved[profile.id] ?? shortIdentifier(for: profile, length: 4)
        return "\(baseModelName) #\(resolvedShortID)"
    }

    private static func resolvedShortIdentifiers(for peers: [RemoteDeviceProfile]) -> [UUID: String] {
        var baseIDs: [UUID: String] = [:]
        var baseGroups: [String: [RemoteDeviceProfile]] = [:]
        for peer in peers {
            let shortID = shortIdentifier(for: peer, length: 4)
            baseIDs[peer.id] = shortID
            baseGroups[shortID, default: []].append(peer)
        }

        var proposed: [UUID: String] = [:]
        for peer in peers {
            guard let baseID = baseIDs[peer.id], let group = baseGroups[baseID] else { continue }
            if group.count == 1 {
                proposed[peer.id] = baseID
            } else if group.allSatisfy({ normalizedShortIdentifier($0.hardwareShortID) == nil }) {
                proposed[peer.id] = shortIdentifier(for: peer, length: 6)
            }
        }

        var candidateCounts: [String: Int] = [:]
        for value in proposed.values {
            candidateCounts[value, default: 0] += 1
        }

        var resolved: [UUID: String] = [:]
        for peer in peers {
            guard let baseID = baseIDs[peer.id], let group = baseGroups[baseID] else { continue }
            if group.count == 1 {
                resolved[peer.id] = baseID
            } else if group.allSatisfy({
                normalizedShortIdentifier($0.hardwareShortID) == nil &&
                    proposed[$0.id].map({ candidateCounts[$0] == 1 }) == true
            }), let uniqueExtended = proposed[peer.id] {
                resolved[peer.id] = uniqueExtended
            } else if let index = group.firstIndex(where: { $0.id == peer.id }) {
                resolved[peer.id] = "\(baseID)-\(index + 1)"
            } else {
                resolved[peer.id] = baseID
            }
        }
        return resolved
    }

    private static func isHexCharacter(_ character: Character) -> Bool {
        ("0"..."9").contains(character) || ("A"..."F").contains(character)
    }

    static func observedSystemName(from rawName: String?) -> String? {
        guard let rawName else { return nil }
        let name = normalizedName(rawName)
        return name.isEmpty ? nil : name
    }

    static func sortedForCards(
        _ profiles: [RemoteDeviceProfile],
        modelName: (RemoteDeviceProfile) -> String,
        systemName: (RemoteDeviceProfile) -> String?
    ) -> [RemoteDeviceProfile] {
        profiles.sorted { lhs, rhs in
            let lhsFamily = cardFamilyOrder(lhs.model)
            let rhsFamily = cardFamilyOrder(rhs.model)
            if lhsFamily != rhsFamily { return lhsFamily < rhsFamily }

            let modelOrder = compareCardNames(modelName(lhs), modelName(rhs), emptyLast: false)
            if modelOrder != .orderedSame { return modelOrder == .orderedAscending }

            let systemOrder = compareCardNames(systemName(lhs), systemName(rhs), emptyLast: true)
            if systemOrder != .orderedSame { return systemOrder == .orderedAscending }

            return lhs.id.uuidString.lowercased() < rhs.id.uuidString.lowercased()
        }
    }

    static func defaultMappingProfile(
        from profiles: [RemoteDeviceProfile]
    ) -> RemoteDeviceProfile? {
        profiles.first { $0.model == .rc001 || $0.model == .rc003 }
    }

    private static func cardFamilyOrder(_ model: RemoteModel) -> Int {
        switch model {
        case .rc001, .rc003: 0
        case .t1Remote: 1
        case .chromecastVoiceRemote, .googleStreamerVoiceRemote: 2
        case .appleSiriRemoteA2854, .appleSiriRemoteA2540: 3
        case .unknown: 4
        }
    }

    private static func normalizedName(_ name: String) -> String {
        name.components(separatedBy: CharacterSet.newlines.union(CharacterSet(charactersIn: "\t")))
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .precomposedStringWithCanonicalMapping
    }

    private static func compareCardNames(
        _ lhs: String?,
        _ rhs: String?,
        emptyLast: Bool
    ) -> ComparisonResult {
        let left = cardSortKey(lhs)
        let right = cardSortKey(rhs)
        if emptyLast, left.isEmpty != right.isEmpty {
            return left.isEmpty ? .orderedDescending : .orderedAscending
        }
        if left < right { return .orderedAscending }
        if left > right { return .orderedDescending }
        return .orderedSame
    }

    private static func cardSortKey(_ rawName: String?) -> String {
        guard let name = rawName.map(normalizedName), !name.isEmpty else { return "" }
        let latin = name.applyingTransform(.toLatin, reverse: false) ?? name
        let withoutDiacritics = latin.applyingTransform(.stripDiacritics, reverse: false) ?? latin
        return withoutDiacritics
            .folding(
                options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                locale: Locale(identifier: "en_US_POSIX")
            )
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    static func isFactoryName(_ name: String, model: RemoteModel) -> Bool {
        let lowercased = name.lowercased()
        switch model {
        case .rc001, .rc003:
            return XiaomiVoiceRemoteNameMatcher.matches(name) || [
                "小米蓝牙遥控器 2",
                "小米蓝牙遥控器 2 pro",
            ].contains(lowercased)
        case .appleSiriRemoteA2854, .appleSiriRemoteA2540:
            let commonNames = ["siri remote", "apple tv remote", "apple remote"]
            let modelNames = model == .appleSiriRemoteA2854
                ? ["苹果遥控器 type-c", "apple remote type-c"]
                : ["苹果遥控器 lightning", "apple remote lightning"]
            return commonNames.contains(lowercased) || modelNames.contains(lowercased)
        case .chromecastVoiceRemote:
            return ["chromecast 遥控器", "chromecast remote"].contains(lowercased)
        case .googleStreamerVoiceRemote:
            return ["google tv remote", "google tv streamer voice remote", "google tv 遥控器"].contains(lowercased)
        case .t1Remote:
            return T1RemoteProtocol.isCandidateName(name)
        case .unknown:
            // 小米发现阶段可能先读到名称、后读到型号；沿用已有发现白名单。
            return XiaomiVoiceRemoteNameMatcher.matches(name)
        }
    }
}
