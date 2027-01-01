import Combine
import Foundation

struct PreservedUnknownRemoteProfile {
    let id: String
    let model: String
    var bluetoothIdentifier: String?
    var hidFingerprint: String?
    var rawObject: [String: Any]
}

extension AppSettings {
    static func describeEncodingError(_ error: Error) -> String {
        if let encodingError = error as? EncodingError {
            switch encodingError {
            case .invalidValue: return "EncodingError.invalidValue"
            @unknown default: return "EncodingError"
            }
        }
        return String(describing: type(of: error))
    }

    private func persistEncodedJSON(forKey key: String, encode: () throws -> Data) {
        do {
            let data = try encode()
            defaults.set(data, forKey: key)
            if key == Keys.remoteDeviceProfiles || key == Keys.customApplicationProfiles {
                guard defaults.data(forKey: key) == data else { throw CocoaError(.fileWriteUnknown) }
            }
            clearPersistenceFailure(forKey: key)
        } catch {
            AppLogger.shared.write("SETTINGS ERROR save failed for \(key): \(Self.describeEncodingError(error))")
            recordPersistenceFailure(forKey: key)
        }
    }

    func encodeAndSave<T: Encodable>(_ value: T, forKey key: String) {
        persistEncodedJSON(forKey: key) {
            try JSONEncoder().encode(value)
        }
    }

    static func decodeRemoteDeviceProfiles(
        from defaults: UserDefaults,
        corrupted: inout [String]
    ) -> (profiles: [RemoteDeviceProfile], preserved: [PreservedUnknownRemoteProfile], idOrder: [String]) {
        guard let data = defaults.data(forKey: Keys.remoteDeviceProfiles) else {
            return ([], [], [])
        }
        let decoder = JSONDecoder()
        let initialError: Error
        do {
            let decoded = try decoder.decode([RemoteDeviceProfile].self, from: data)
            return (decoded, [], decoded.map { $0.id.uuidString.lowercased() })
        } catch {
            initialError = error
        }
        guard let rawArray = try? JSONSerialization.jsonObject(with: data) as? [Any] else {
            defaults.removeObject(forKey: Keys.remoteDeviceProfiles)
            corrupted.append(Keys.remoteDeviceProfiles)
            AppLogger.shared.write(
                "SETTINGS decode_failed category=\(diagnosticSettingCategory(Keys.remoteDeviceProfiles)) " +
                "bytes=\(data.count) reason=\(diagnosticDecodeReason(initialError))"
            )
            return ([], [], [])
        }
        var decodedProfiles: [RemoteDeviceProfile] = []
        var candidatePreserved: [PreservedUnknownRemoteProfile] = []
        var rawOrder: [String] = []
        var droppedCount = 0
        for element in rawArray {
            if JSONSerialization.isValidJSONObject(element),
               let elementData = try? JSONSerialization.data(withJSONObject: element),
               let profile = try? decoder.decode(RemoteDeviceProfile.self, from: elementData) {
                decodedProfiles.append(profile)
                rawOrder.append(profile.id.uuidString.lowercased())
            } else if let dict = element as? [String: Any],
                      let rawID = dict["id"] as? String,
                      let parsedID = UUID(uuidString: rawID),
                      let rawModel = dict["model"] as? String,
                      !rawModel.isEmpty,
                      RemoteModel(rawValue: rawModel) == nil {
                let normalizedID = parsedID.uuidString.lowercased()
                let bleID = (dict["bluetoothIdentifier"] as? String)
                    .flatMap(UUID.init(uuidString:))?
                    .uuidString.lowercased()
                let hidFP = (dict["hidFingerprint"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                candidatePreserved.append(
                    PreservedUnknownRemoteProfile(
                        id: normalizedID,
                        model: rawModel,
                        bluetoothIdentifier: bleID,
                        hidFingerprint: hidFP,
                        rawObject: dict
                    )
                )
                rawOrder.append(normalizedID)
            } else {
                droppedCount += 1
            }
        }
        let knownIDs = Set(decodedProfiles.map { $0.id.uuidString.lowercased() })
        var seenPreservedIDs = Set<String>()
        var preserved: [PreservedUnknownRemoteProfile] = []
        for entry in candidatePreserved {
            if knownIDs.contains(entry.id) || !seenPreservedIDs.insert(entry.id).inserted {
                droppedCount += 1
                continue
            }
            preserved.append(entry)
        }
        if decodedProfiles.isEmpty && preserved.isEmpty && !rawArray.isEmpty {
            defaults.removeObject(forKey: Keys.remoteDeviceProfiles)
            corrupted.append(Keys.remoteDeviceProfiles)
            AppLogger.shared.write(
                "SETTINGS decode_failed category=\(diagnosticSettingCategory(Keys.remoteDeviceProfiles)) " +
                "bytes=\(data.count) reason=\(diagnosticDecodeReason(initialError))"
            )
            return ([], [], [])
        }
        let survivingIDs = knownIDs.union(seenPreservedIDs)
        var seenOrderIDs = Set<String>()
        let idOrder = rawOrder.filter { survivingIDs.contains($0) && seenOrderIDs.insert($0).inserted }
        if !preserved.isEmpty || droppedCount > 0 {
            let models = Set(preserved.map(\.model)).sorted()
            let modelsField = models.isEmpty ? "none" : models.joined(separator: ",")
            AppLogger.shared.write(
                "SETTINGS preserved_unknown_remote_profiles decoded=\(decodedProfiles.count) " +
                "preserved=\(preserved.count) dropped=\(droppedCount) " +
                "reason=\(diagnosticDecodeReason(initialError)) models=\(modelsField)"
            )
        }
        return (decodedProfiles, preserved, idOrder)
    }

    func saveRemoteDeviceProfiles() {
        if isEditingMappings {
            profilesNeedPersistence = true
            return
        }
        if !preservedUnknownRemoteProfileObjects.isEmpty {
            let knownIDs = Set(remoteDeviceProfiles.map { $0.id.uuidString.lowercased() })
            preservedUnknownRemoteProfileObjects.removeAll { knownIDs.contains($0.id) }
            detachConflictingPreservedIdentities()
        }
        if preservedUnknownRemoteProfileObjects.isEmpty {
            preservedRemoteProfileIDOrder = remoteDeviceProfiles.map { $0.id.uuidString.lowercased() }
            encodeAndSave(remoteDeviceProfiles, forKey: Keys.remoteDeviceProfiles)
            return
        }
        persistEncodedJSON(forKey: Keys.remoteDeviceProfiles) {
            let encodedKnown = try JSONEncoder().encode(remoteDeviceProfiles)
            guard let knownObjects = try JSONSerialization.jsonObject(with: encodedKnown) as? [[String: Any]] else {
                throw CocoaError(.coderReadCorrupt)
            }
            var knownOrder: [String] = []
            var knownByID: [String: [String: Any]] = [:]
            for object in knownObjects {
                if let rawID = object["id"] as? String {
                    let normalizedID = rawID.lowercased()
                    knownOrder.append(normalizedID)
                    knownByID[normalizedID] = object
                }
            }
            var preservedByID = Dictionary(
                uniqueKeysWithValues: preservedUnknownRemoteProfileObjects.map { ($0.id, $0) }
            )
            var combined: [[String: Any]] = []
            var nextOrder: [String] = []
            for id in preservedRemoteProfileIDOrder {
                if let obj = knownByID.removeValue(forKey: id) {
                    combined.append(obj)
                    nextOrder.append(id)
                } else if let entry = preservedByID.removeValue(forKey: id) {
                    combined.append(entry.rawObject)
                    nextOrder.append(id)
                }
            }
            for id in knownOrder {
                if let obj = knownByID.removeValue(forKey: id) {
                    combined.append(obj)
                    nextOrder.append(id)
                }
            }
            for entry in preservedUnknownRemoteProfileObjects {
                if let remaining = preservedByID.removeValue(forKey: entry.id) {
                    combined.append(remaining.rawObject)
                    nextOrder.append(remaining.id)
                }
            }
            preservedRemoteProfileIDOrder = nextOrder
            return try JSONSerialization.data(withJSONObject: combined)
        }
    }

    private func detachConflictingPreservedIdentities() {
        // Discovery candidates can disappear on cancellation, even after a restart.
        let pending = Set(uncommittedOnboardingRemoteProfileIDs())
        let committed = remoteDeviceProfiles.filter { !pending.contains($0.id) }
        let knownBluetoothIDs = Set(
            committed.compactMap { $0.bluetoothIdentifier?.uuidString.lowercased() }
        )
        let knownHIDFingerprints = Set(
            committed.compactMap { $0.hidFingerprint }.filter { !$0.isEmpty } +
            committed.compactMap { $0.compatibleHIDBinding?.fingerprint }.filter { !$0.isEmpty }
        )
        guard !knownBluetoothIDs.isEmpty || !knownHIDFingerprints.isEmpty else { return }
        for index in preservedUnknownRemoteProfileObjects.indices {
            var detached = false
            if let bleID = preservedUnknownRemoteProfileObjects[index].bluetoothIdentifier,
               knownBluetoothIDs.contains(bleID) {
                preservedUnknownRemoteProfileObjects[index].bluetoothIdentifier = nil
                preservedUnknownRemoteProfileObjects[index].rawObject.removeValue(forKey: "bluetoothIdentifier")
                detached = true
            }
            if let fp = preservedUnknownRemoteProfileObjects[index].hidFingerprint,
               knownHIDFingerprints.contains(fp) {
                preservedUnknownRemoteProfileObjects[index].hidFingerprint = nil
                preservedUnknownRemoteProfileObjects[index].rawObject.removeValue(forKey: "hidFingerprint")
                detached = true
            }
            if let compat = preservedUnknownRemoteProfileObjects[index].rawObject["compatibleHIDBinding"] as? [String: Any],
               let compatFP = compat["fingerprint"] as? String,
               knownHIDFingerprints.contains(compatFP) {
                preservedUnknownRemoteProfileObjects[index].rawObject.removeValue(forKey: "compatibleHIDBinding")
                detached = true
            }
            if detached {
                let entry = preservedUnknownRemoteProfileObjects[index]
                AppLogger.shared.write(
                    "SETTINGS detached_preserved_remote_identity id=\(entry.id) model=\(entry.model)"
                )
            }
        }
    }

    var currentMappings: RemoteDeviceMappings {
        RemoteDeviceMappings(
            buttonBindings: buttonBindings,
            buttonShortcuts: buttonShortcuts,
            buttonShortcutDeliveryModes: buttonShortcutDeliveryModes,
            buttonSecondaryShortcuts: buttonSecondaryShortcuts,
            buttonSecondaryShortcutDelaysMs: buttonSecondaryShortcutDelaysMs,
            buttonApplicationProfileIDs: buttonApplicationProfileIDs,
            buttonURLs: buttonURLs,
            buttonPhraseTexts: buttonPhraseTexts,
            buttonVoiceModeIndices: buttonVoiceModeIndices,
            buttonScrollAtPointer: buttonScrollAtPointer,
            buttonPassthroughKeyCodes: buttonPassthroughKeyCodes,
            secondaryButtonBindings: secondaryButtonBindings,
            applicationButtonProfiles: applicationButtonProfiles
        )
    }

    func saveButtonMappings() {
        let mappings = currentMappings
        if let selectedRemoteProfileID,
           let index = remoteDeviceProfiles.firstIndex(where: { $0.id == selectedRemoteProfileID }) {
            if remoteDeviceProfiles[index].mappings != mappings {
                remoteDeviceProfiles[index].mappings = mappings
            }
        } else {
            encodeAndSave(mappings, forKey: Keys.buttonMappings)
        }
    }

    func saveCustomApplicationProfiles() {
        encodeAndSave(customApplicationProfiles, forKey: Keys.customApplicationProfiles)
    }

    func saveCatalogApplicationIntegrations() {
        encodeAndSave(catalogApplicationIntegrations, forKey: Keys.catalogApplicationIntegrations)
    }

    func saveCustomApplicationIntegrations() {
        encodeAndSave(customApplicationIntegrations, forKey: Keys.customApplicationIntegrations)
    }
}
