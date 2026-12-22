import Combine
import Foundation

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

    func encodeAndSave<T: Encodable>(_ value: T, forKey key: String) {
        do {
            let data = try JSONEncoder().encode(value)
            defaults.set(data, forKey: key)
            clearPersistenceFailure(forKey: key)
        } catch {
            AppLogger.shared.write("SETTINGS ERROR save failed for \(key): \(Self.describeEncodingError(error))")
            recordPersistenceFailure(forKey: key)
        }
    }

    func saveButtonMappings() {
        let mappings = RemoteDeviceMappings(
            buttonBindings: buttonBindings,
            buttonShortcuts: buttonShortcuts,
            buttonShortcutDeliveryModes: buttonShortcutDeliveryModes,
            buttonSecondaryShortcuts: buttonSecondaryShortcuts,
            buttonApplicationProfileIDs: buttonApplicationProfileIDs,
            buttonURLs: buttonURLs,
            buttonPhraseTexts: buttonPhraseTexts,
            secondaryButtonBindings: secondaryButtonBindings,
            applicationButtonProfiles: applicationButtonProfiles
        )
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
