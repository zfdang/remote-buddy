import Foundation

enum RemotePowerState: Equatable {
    case onBattery
    case externalPower
    case charging
    case unknown

    var logValue: String {
        switch self {
        case .onBattery: return "on_battery"
        case .externalPower: return "external_power"
        case .charging: return "charging"
        case .unknown: return "unknown"
        }
    }

    static func decodeBatteryLevelStatus(_ data: Data) -> RemotePowerState? {
        guard data.count >= 3 else { return nil }
        let powerState = UInt16(data[data.startIndex + 1]) |
            UInt16(data[data.startIndex + 2]) << 8
        let batteryPresent = powerState & 0x0001 == 0x0001
        guard batteryPresent else { return .unknown }

        let wiredExternalPower = (powerState >> 1) & 0x0003
        let wirelessExternalPower = (powerState >> 3) & 0x0003
        let chargeState = (powerState >> 5) & 0x0003

        if chargeState == 0x0001 {
            return .charging
        }
        if wiredExternalPower == 0x0001 || wirelessExternalPower == 0x0001 {
            return .externalPower
        }
        if wiredExternalPower == 0 && wirelessExternalPower == 0 {
            return .onBattery
        }
        return .unknown
    }
}

struct RemoteDeviceMappings: Codable, Equatable {
    var buttonBindings: [String: ButtonAction]
    var buttonShortcuts: [String: CustomKeyboardShortcut]
    var buttonShortcutDeliveryModes: [String: ShortcutDeliveryMode]?
    var buttonSecondaryShortcuts: [String: CustomKeyboardShortcut]?
    var buttonSecondaryShortcutDelaysMs: [String: Int]?
    var buttonApplicationProfileIDs: [String: UUID]?
    var buttonURLs: [String: String]?
    var buttonPhraseTexts: [String: String]?
    var buttonVoiceModeIndices: [String: Int]?
    var buttonScrollAtPointer: [String: Bool]?
    var buttonPassthroughKeyCodes: [String: UInt16]?
    var secondaryButtonBindings: [String: [String: ConfiguredButtonAction]]
    var applicationButtonProfiles: [String: ApplicationButtonProfile]?

    private enum CodingKeys: String, CodingKey {
        case buttonBindings
        case buttonShortcuts
        case buttonShortcutDeliveryModes
        case buttonSecondaryShortcuts
        case buttonSecondaryShortcutDelaysMs
        case buttonApplicationProfileIDs
        case buttonURLs
        case buttonPhraseTexts
        case buttonVoiceModeIndices
        case buttonScrollAtPointer
        case buttonPassthroughKeyCodes
        case secondaryButtonBindings
        case applicationButtonProfiles
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawButtonBindings = try container.decode([String: String].self, forKey: .buttonBindings)
        buttonBindings = rawButtonBindings.compactMapValues(ButtonAction.init(rawValue:))
        buttonShortcuts = try container.decode([String: CustomKeyboardShortcut].self, forKey: .buttonShortcuts)
        buttonShortcutDeliveryModes = try container.decodeIfPresent(
            [String: ShortcutDeliveryMode].self,
            forKey: .buttonShortcutDeliveryModes
        )
        buttonSecondaryShortcuts = try container.decodeIfPresent(
            [String: CustomKeyboardShortcut].self,
            forKey: .buttonSecondaryShortcuts
        )
        buttonSecondaryShortcutDelaysMs = try container.decodeIfPresent(
            [String: Int].self,
            forKey: .buttonSecondaryShortcutDelaysMs
        )
        buttonApplicationProfileIDs = try container.decodeIfPresent(
            [String: UUID].self,
            forKey: .buttonApplicationProfileIDs
        )
        buttonURLs = try container.decodeIfPresent([String: String].self, forKey: .buttonURLs)
        buttonVoiceModeIndices = try container.decodeIfPresent([String: Int].self, forKey: .buttonVoiceModeIndices)
        buttonScrollAtPointer = try container.decodeIfPresent([String: Bool].self, forKey: .buttonScrollAtPointer)
        buttonPassthroughKeyCodes = try container.decodeIfPresent([String: UInt16].self, forKey: .buttonPassthroughKeyCodes)
        buttonPhraseTexts = try container.decodeIfPresent([String: String].self, forKey: .buttonPhraseTexts)
        let rawSecondary = try container.decode(
            [String: [String: ConfiguredButtonAction.LossyDecodedEntry]].self,
            forKey: .secondaryButtonBindings
        )
        secondaryButtonBindings = ConfiguredButtonAction.compactLossyTriggerMap(rawSecondary)
        applicationButtonProfiles = try container.decodeIfPresent(
            [String: ApplicationButtonProfile].self,
            forKey: .applicationButtonProfiles
        )
    }

    init(
        buttonBindings: [RemoteButton: ButtonAction],
        buttonShortcuts: [RemoteButton: CustomKeyboardShortcut],
        buttonShortcutDeliveryModes: [RemoteButton: ShortcutDeliveryMode] = [:],
        buttonSecondaryShortcuts: [RemoteButton: CustomKeyboardShortcut] = [:],
        buttonSecondaryShortcutDelaysMs: [RemoteButton: Int] = [:],
        buttonApplicationProfileIDs: [RemoteButton: UUID] = [:],
        buttonURLs: [RemoteButton: String] = [:],
        buttonPhraseTexts: [RemoteButton: String] = [:],
        buttonVoiceModeIndices: [RemoteButton: Int] = [:],
        buttonScrollAtPointer: [RemoteButton: Bool] = [:],
        buttonPassthroughKeyCodes: [RemoteButton: UInt16] = [:],
        secondaryButtonBindings: [RemoteButton: [ButtonTrigger: ConfiguredButtonAction]],
        applicationButtonProfiles: [String: ApplicationButtonProfile] = [:]
    ) {
        self.buttonBindings = Dictionary(
            uniqueKeysWithValues: buttonBindings.map { ($0.key.rawValue, $0.value) }
        )
        self.buttonShortcuts = Dictionary(
            uniqueKeysWithValues: buttonShortcuts.map { ($0.key.rawValue, $0.value) }
        )
        let encodedDeliveryModes: [String: ShortcutDeliveryMode] = Dictionary(
            uniqueKeysWithValues: buttonShortcutDeliveryModes.compactMap { button, mode in
                guard mode == .hidCompatible, buttonBindings[button] == .customShortcut,
                      buttonShortcuts[button]?.supportsHIDCompatibleDelivery == true else { return nil }
                return (button.rawValue, mode)
            }
        )
        self.buttonShortcutDeliveryModes = encodedDeliveryModes.isEmpty ? nil : encodedDeliveryModes
        let encodedSecondaryShortcuts: [String: CustomKeyboardShortcut] = Dictionary(
            uniqueKeysWithValues: buttonSecondaryShortcuts.compactMap { button, shortcut in
                guard buttonBindings[button] == .customShortcutSequence else { return nil }
                return (button.rawValue, shortcut)
            }
        )
        self.buttonSecondaryShortcuts = encodedSecondaryShortcuts.isEmpty ? nil : encodedSecondaryShortcuts
        let encodedSecondaryShortcutDelaysMs: [String: Int] = Dictionary(
            uniqueKeysWithValues: buttonSecondaryShortcutDelaysMs.compactMap { button, delayMs in
                guard let action = buttonBindings[button],
                      let stored = ShortcutSequenceDelayPolicy.storedValue(delayMs, action: action)
                else { return nil }
                return (button.rawValue, stored)
            }
        )
        self.buttonSecondaryShortcutDelaysMs = encodedSecondaryShortcutDelaysMs.isEmpty
            ? nil
            : encodedSecondaryShortcutDelaysMs
        let applicationProfileIDs = Dictionary(
            uniqueKeysWithValues: buttonApplicationProfileIDs.map { ($0.key.rawValue, $0.value) }
        )
        self.buttonApplicationProfileIDs = applicationProfileIDs.isEmpty ? nil : applicationProfileIDs
        let encodedURLs = Dictionary(
            uniqueKeysWithValues: buttonURLs.map { ($0.key.rawValue, $0.value) }
        )
        self.buttonURLs = encodedURLs.isEmpty ? nil : encodedURLs
        let encodedPhraseTexts = Dictionary(
            uniqueKeysWithValues: buttonPhraseTexts.map { ($0.key.rawValue, $0.value) }
        )
        self.buttonPhraseTexts = encodedPhraseTexts.isEmpty ? nil : encodedPhraseTexts
        self.buttonVoiceModeIndices = buttonVoiceModeIndices.isEmpty ? nil : Dictionary(
            uniqueKeysWithValues: buttonVoiceModeIndices.map { ($0.key.rawValue, $0.value) }
        )
        self.buttonScrollAtPointer = buttonScrollAtPointer.isEmpty ? nil : Dictionary(
            uniqueKeysWithValues: buttonScrollAtPointer.map { ($0.key.rawValue, $0.value) }
        )
        let encodedPassthroughKeyCodes: [String: UInt16] = Dictionary(
            uniqueKeysWithValues: buttonPassthroughKeyCodes.compactMap { button, code in
                guard buttonBindings[button] == .directPassthrough,
                      button.supportsDirectPassthrough,
                      DirectPassthroughKey(rawValue: code) != nil
                else { return nil }
                return (button.rawValue, code)
            }
        )
        self.buttonPassthroughKeyCodes = encodedPassthroughKeyCodes.isEmpty ? nil : encodedPassthroughKeyCodes
        self.secondaryButtonBindings = Dictionary(
            uniqueKeysWithValues: secondaryButtonBindings.map { button, bindings in
                (
                    button.rawValue,
                    Dictionary(uniqueKeysWithValues: bindings.map { ($0.key.rawValue, $0.value) })
                )
            }
        )
        self.applicationButtonProfiles = applicationButtonProfiles.isEmpty ? nil : applicationButtonProfiles
    }

    var parsedButtonBindings: [RemoteButton: ButtonAction] {
        Dictionary(uniqueKeysWithValues: buttonBindings.compactMap { key, value in
            RemoteButton(rawValue: key).map { ($0, value) }
        })
    }

    var parsedButtonShortcuts: [RemoteButton: CustomKeyboardShortcut] {
        Dictionary(uniqueKeysWithValues: buttonShortcuts.compactMap { key, value in
            RemoteButton(rawValue: key).map { ($0, value) }
        })
    }

    var parsedButtonShortcutDeliveryModes: [RemoteButton: ShortcutDeliveryMode] {
        Dictionary(uniqueKeysWithValues: (buttonShortcutDeliveryModes ?? [:]).compactMap { key, value in
            guard value == .hidCompatible, buttonBindings[key] == .customShortcut,
                  buttonShortcuts[key]?.supportsHIDCompatibleDelivery == true else { return nil }
            return RemoteButton(rawValue: key).map { ($0, value) }
        })
    }

    var parsedButtonSecondaryShortcuts: [RemoteButton: CustomKeyboardShortcut] {
        Dictionary(uniqueKeysWithValues: (buttonSecondaryShortcuts ?? [:]).compactMap { key, value in
            guard buttonBindings[key] == .customShortcutSequence else { return nil }
            return RemoteButton(rawValue: key).map { ($0, value) }
        })
    }

    var parsedButtonSecondaryShortcutDelaysMs: [RemoteButton: Int] {
        Dictionary(uniqueKeysWithValues: (buttonSecondaryShortcutDelaysMs ?? [:]).compactMap { key, value in
            guard let action = buttonBindings[key],
                  let stored = ShortcutSequenceDelayPolicy.storedValue(value, action: action),
                  let button = RemoteButton(rawValue: key)
            else { return nil }
            return (button, stored)
        })
    }

    var parsedButtonApplicationProfileIDs: [RemoteButton: UUID] {
        Dictionary(uniqueKeysWithValues: (buttonApplicationProfileIDs ?? [:]).compactMap { key, value in
            RemoteButton(rawValue: key).map { ($0, value) }
        })
    }

    var parsedButtonURLs: [RemoteButton: String] {
        Dictionary(uniqueKeysWithValues: (buttonURLs ?? [:]).compactMap { key, value in
            RemoteButton(rawValue: key).map { ($0, value) }
        })
    }

    var parsedButtonVoiceModeIndices: [RemoteButton: Int] {
        Dictionary(uniqueKeysWithValues: (buttonVoiceModeIndices ?? [:]).compactMap { key, value in
            RemoteButton(rawValue: key).map { ($0, value) }
        })
    }
    var parsedButtonScrollAtPointer: [RemoteButton: Bool] {
        Dictionary(uniqueKeysWithValues: (buttonScrollAtPointer ?? [:]).compactMap { key, value in
            RemoteButton(rawValue: key).map { ($0, value) }
        })
    }

    var parsedButtonPassthroughKeyCodes: [RemoteButton: UInt16] {
        Dictionary(uniqueKeysWithValues: (buttonPassthroughKeyCodes ?? [:]).compactMap { key, value in
            guard let button = RemoteButton(rawValue: key),
                  buttonBindings[key] == .directPassthrough,
                  button.supportsDirectPassthrough,
                  DirectPassthroughKey(rawValue: value) != nil
            else { return nil }
            return (button, value)
        })
    }

    var parsedButtonPhraseTexts: [RemoteButton: String] {
        Dictionary(uniqueKeysWithValues: (buttonPhraseTexts ?? [:]).compactMap { key, value in
            RemoteButton(rawValue: key).map { ($0, value) }
        })
    }

    var parsedSecondaryButtonBindings: [RemoteButton: [ButtonTrigger: ConfiguredButtonAction]] {
        Dictionary(uniqueKeysWithValues: secondaryButtonBindings.compactMap { buttonKey, bindings in
            guard let button = RemoteButton(rawValue: buttonKey) else { return nil }
            let parsed = Dictionary(uniqueKeysWithValues: bindings.compactMap { triggerKey, value in
                ButtonTrigger(rawValue: triggerKey).map { ($0, value) }
            })
            return parsed.isEmpty ? nil : (button, parsed)
        })
    }

    var parsedApplicationButtonProfiles: [String: ApplicationButtonProfile] {
        applicationButtonProfiles ?? [:]
    }
}

/// Operating mode for remotes with optional Bluetooth logging key recovery.
enum RemoteHIDInputMode: String, Codable, Equatable, CaseIterable, Sendable {
    case full = "full"
    case bluetoothLogRecovery = "bluetooth_log_recovery"
}

/// Physical voice button behavior for remotes that support smart toggle mode.
enum RemoteVoiceButtonMode: String, Codable, Equatable, CaseIterable, Sendable {
    case holdToTalk = "hold_to_talk"
    case smartToggle = "smart_toggle"
}

struct RemoteDeviceProfile: Codable, Equatable, Identifiable {
    let id: UUID
    var model: RemoteModel
    var customName: String
    var lastObservedSystemName: String?
    var hardwareShortID: String?
    var bluetoothIdentifier: UUID?
    var hidFingerprint: String?
    var gainDB: Double?
    var compatibleHIDBinding: RemoteHIDBinding?
    var hidInputMode: RemoteHIDInputMode?
    var voiceButtonMode: RemoteVoiceButtonMode?
    /// Learned ATVV answer: this remote only answers a Capture-mode `MIC_OPEN`, so
    /// hosts skip the unanswered Playback-mode attempt and its 1 s fallback delay.
    var prefersCaptureModeMicrophoneOpen: Bool?
    var seededDefaultApplicationProfiles: [String]?
    var mappings: RemoteDeviceMappings

    var displayNameFallbackKey: String { model.localizationKey }

    // A completed BLE-only profile may never have received a native HID callback.
    // Allow a first attributed key to confirm recovery after explicit opt-in.
    func canTryChromecastLogRecovery(selectedProfileID: UUID?) -> Bool {
        id == selectedProfileID && model == .chromecastVoiceRemote && bluetoothIdentifier != nil &&
            hidFingerprint == nil && compatibleHIDBinding == nil && hidInputMode == nil
    }

    var effectiveHIDInputMode: RemoteHIDInputMode {
        RemoteCatalog.descriptor(for: model).supportsBluetoothLogKeyRecovery
            ? (hidInputMode ?? .full)
            : .full
    }

    var effectiveVoiceButtonMode: RemoteVoiceButtonMode {
        RemoteCatalog.descriptor(for: model).supportsSmartToggleVoiceButton
            ? (voiceButtonMode ?? .smartToggle)
            : .holdToTalk
    }

    /// Buttons whose base mapping differs from the device defaults on any trigger. Seeded
    /// per-application presets must leave these alone, or the user's own button silently
    /// stops working inside those apps.
    func userCustomizedButtons(deviceDefaults: RemoteDeviceMappings) -> Set<RemoteButton> {
        var customized = Set<RemoteButton>()
        for (button, action) in mappings.parsedButtonBindings
        where deviceDefaults.parsedButtonBindings[button] != action {
            customized.insert(button)
        }
        for (button, code) in mappings.parsedButtonPassthroughKeyCodes
        where deviceDefaults.parsedButtonPassthroughKeyCodes[button] != code {
            customized.insert(button)
        }
        for (button, triggers) in mappings.parsedSecondaryButtonBindings {
            let actions = triggers.mapValues(\.action)
            let defaultActions = (deviceDefaults.parsedSecondaryButtonBindings[button] ?? [:]).mapValues(\.action)
            if actions != defaultActions { customized.insert(button) }
        }
        return customized
    }

    enum CodingKeys: String, CodingKey {
        case id
        case model
        case customName
        case lastObservedSystemName
        case hardwareShortID
        case bluetoothIdentifier
        case hidFingerprint
        case gainDB
        case compatibleHIDBinding
        case hidInputMode
        case voiceButtonMode
        case prefersCaptureModeMicrophoneOpen
        case seededDefaultApplicationProfiles
        case mappings
    }

    private enum LegacyCodingKeys: String, CodingKey {
        case g9n9nInputMode
        case g9n9nVoiceButtonMode
    }

    init(
        id: UUID = UUID(),
        model: RemoteModel = .unknown,
        customName: String = "",
        lastObservedSystemName: String? = nil,
        hardwareShortID: String? = nil,
        bluetoothIdentifier: UUID? = nil,
        hidFingerprint: String? = nil,
        compatibleHIDBinding: RemoteHIDBinding? = nil,
        gainDB: Double? = nil,
        hidInputMode: RemoteHIDInputMode? = nil,
        voiceButtonMode: RemoteVoiceButtonMode? = nil,
        prefersCaptureModeMicrophoneOpen: Bool? = nil,
        seededDefaultApplicationProfiles: [String]? = nil,
        mappings: RemoteDeviceMappings
    ) {
        self.id = id
        self.model = model
        self.customName = customName
        self.lastObservedSystemName = lastObservedSystemName
        self.hardwareShortID = hardwareShortID
        self.bluetoothIdentifier = bluetoothIdentifier
        self.hidFingerprint = hidFingerprint
        self.gainDB = gainDB
        self.compatibleHIDBinding = compatibleHIDBinding
        self.hidInputMode = hidInputMode
        self.voiceButtonMode = voiceButtonMode
        self.prefersCaptureModeMicrophoneOpen = prefersCaptureModeMicrophoneOpen
        self.seededDefaultApplicationProfiles = seededDefaultApplicationProfiles?.isEmpty == true
            ? nil
            : seededDefaultApplicationProfiles
        self.mappings = mappings
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(UUID.self, forKey: .id)
        self.model = try container.decode(RemoteModel.self, forKey: .model)
        self.customName = try container.decode(String.self, forKey: .customName)
        self.lastObservedSystemName = try container.decodeIfPresent(String.self, forKey: .lastObservedSystemName)
        self.hardwareShortID = try container.decodeIfPresent(String.self, forKey: .hardwareShortID)
        self.bluetoothIdentifier = try container.decodeIfPresent(UUID.self, forKey: .bluetoothIdentifier)
        self.hidFingerprint = try container.decodeIfPresent(String.self, forKey: .hidFingerprint)
        self.gainDB = try container.decodeIfPresent(Double.self, forKey: .gainDB)
        self.compatibleHIDBinding = try container.decodeIfPresent(RemoteHIDBinding.self, forKey: .compatibleHIDBinding)
        let legacyContainer = try decoder.container(keyedBy: LegacyCodingKeys.self)
        self.hidInputMode = try container.decodeIfPresent(RemoteHIDInputMode.self, forKey: .hidInputMode)
            ?? legacyContainer.decodeIfPresent(RemoteHIDInputMode.self, forKey: .g9n9nInputMode)
        self.voiceButtonMode = try container.decodeIfPresent(
            RemoteVoiceButtonMode.self,
            forKey: .voiceButtonMode
        ) ?? legacyContainer.decodeIfPresent(
            RemoteVoiceButtonMode.self,
            forKey: .g9n9nVoiceButtonMode
        )
        self.prefersCaptureModeMicrophoneOpen = try container.decodeIfPresent(
            Bool.self,
            forKey: .prefersCaptureModeMicrophoneOpen
        )
        let decodedSeeded = try container.decodeIfPresent(
            [String].self,
            forKey: .seededDefaultApplicationProfiles
        )
        self.seededDefaultApplicationProfiles = decodedSeeded?.isEmpty == true ? nil : decodedSeeded
        self.mappings = try container.decode(RemoteDeviceMappings.self, forKey: .mappings)
    }
}
