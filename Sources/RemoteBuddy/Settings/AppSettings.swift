import Combine
import Foundation

/// Safety cap options (in minutes) for continuous or hands-free voice sessions across
/// supported remotes (such as G9N9N and T1), stopping forgotten sessions automatically.
enum VoiceAutoStopDuration: Int, CaseIterable, Codable, Identifiable {
    case threeMinutes = 3
    case fiveMinutes = 5
    case tenMinutes = 10
    case fifteenMinutes = 15
    case thirtyMinutes = 30

    static let keepaliveIntervalSeconds = 10
    static let keepaliveIntervalUserDefaultsKey = "voiceKeepaliveIntervalSeconds"
    static let minimumKeepaliveIntervalSeconds = 5
    static let maximumKeepaliveIntervalSeconds = 25

    struct ResolvedKeepaliveInterval: Equatable, Sendable {
        enum Status: String, Equatable, Sendable {
            case defaultValue = "default"
            case override
            case clamped
            case invalid
        }

        let intervalSeconds: Int
        let rawStoredValue: String?
        let status: Status
    }

    static func resolveKeepaliveInterval(
        from defaults: UserDefaults = .standard
    ) -> ResolvedKeepaliveInterval {
        guard let rawObject = defaults.object(forKey: keepaliveIntervalUserDefaultsKey) else {
            return ResolvedKeepaliveInterval(
                intervalSeconds: keepaliveIntervalSeconds,
                rawStoredValue: nil,
                status: .defaultValue
            )
        }
        let parsed: Int?
        if let number = rawObject as? NSNumber {
            if CFGetTypeID(number) != CFBooleanGetTypeID(),
               Double(number.intValue) == number.doubleValue {
                parsed = number.intValue
            } else {
                parsed = nil
            }
        } else if let intValue = rawObject as? Int {
            parsed = intValue
        } else if let stringValue = rawObject as? String,
                  let intValue = Int(stringValue.trimmingCharacters(in: .whitespacesAndNewlines)) {
            parsed = intValue
        } else {
            parsed = nil
        }
        guard let parsed else {
            return ResolvedKeepaliveInterval(
                intervalSeconds: keepaliveIntervalSeconds,
                rawStoredValue: String(describing: rawObject),
                status: .invalid
            )
        }
        let clamped = min(max(parsed, minimumKeepaliveIntervalSeconds), maximumKeepaliveIntervalSeconds)
        return ResolvedKeepaliveInterval(
            intervalSeconds: clamped,
            rawStoredValue: String(parsed),
            status: clamped == parsed ? .override : .clamped
        )
    }

    /// Read from UserDefaults so users can override without recompiling.
    /// Clamped to [5, 25] to stay below the ~30s firmware auto-stop window.
    static var effectiveKeepaliveIntervalSeconds: Int {
        resolveKeepaliveInterval(from: .standard).intervalSeconds
    }

    var id: Int { rawValue }
    var minutes: Int { rawValue }
    var timeInterval: TimeInterval { TimeInterval(rawValue * 60) }

    func maxKeepaliveExtensions(intervalSeconds: Int) -> Int {
        (rawValue * 60) / max(1, intervalSeconds)
    }

    var maxKeepaliveExtensions: Int {
        maxKeepaliveExtensions(intervalSeconds: Self.effectiveKeepaliveIntervalSeconds)
    }

    var titleKey: String {
        switch self {
        case .threeMinutes:
            return "about.preferences.voice_auto_stop_duration.3m"
        case .fiveMinutes:
            return "about.preferences.voice_auto_stop_duration.5m"
        case .tenMinutes:
            return "about.preferences.voice_auto_stop_duration.10m"
        case .fifteenMinutes:
            return "about.preferences.voice_auto_stop_duration.15m"
        case .thirtyMinutes:
            return "about.preferences.voice_auto_stop_duration.30m"
        }
    }
}

@MainActor
final class AppSettings: ObservableObject {
    static let currentOnboardingVersion = 1

    enum Keys {
        static let catalogApplicationIntegrations = "catalogApplicationIntegrations"
        static let gainDB = "gainDB"
        static let shortcutWheel = "shortcutWheel"
        static let buttonMappings = "buttonMappings"
        static let customApplicationProfiles = "customApplicationProfiles"
        static let customApplicationIntegrations = "customApplicationIntegrations"
        static let remoteDeviceProfiles = "remoteDeviceProfiles"
        static let selectedRemoteProfileID = "selectedRemoteProfileID"
        static let applicationLanguage = "applicationLanguage"
        static let appearanceMode = "appearanceMode"
        static let showDockIcon = "showDockIcon"
        static let showStatusBarIcon = "showStatusBarIcon"
        static let statusItemIconStyle = "statusItemIconStyle"
        static let openMainWindowAtLaunch = "openMainWindowAtLaunch"
        static let receiveUpdateNotifications = "receiveUpdateNotifications"
        static let diagnosticLoggingEnabled = AppLogger.diagnosticLoggingEnabledKey
        static let g9n9nBluetoothLogRecoveryEnabled = "g9n9nBluetoothLogRecoveryEnabled"
        static let voiceTapModeEnabled = "voiceTapModeEnabled"
        static let draftVoiceModeName = "onboarding.voiceModeName"
        static let voiceInputModes = "voiceInputModes"
        static let voiceKeyMode = "voiceKeyMode"
        static let voiceAutoStopMinutes = "voiceAutoStopMinutes"
        static let hideAllActionFeedback = "hideAllActionFeedback"
        static let hideSuccessActionFeedback = "hideSuccessActionFeedback"
        static let lastLaunchedBuild = "launch.lastLaunchedBuild"
        static let onboardingPurpose = "onboarding.purpose"
        static let onboardingCompletedVersion = "onboarding.completedVersion"
        static let onboardingStep = "onboarding.step"
        static let onboardingControlSource = "onboarding.controlSource"
        static let onboardingDevice = "onboarding.device"
        static let onboardingVoiceTool = "onboarding.voiceTool"
        static let bypassInputSourceSwitching = "voiceTool.bypassInputSourceSwitching"
        static let onboardingPreferredGesture = "onboarding.preferredGesture"
        static let onboardingVerifiedVoiceBinding = "onboarding.verifiedVoiceBinding"
        static let onboardingStagedVoiceBinding = "onboarding.stagedVoiceBinding"
        static let onboardingVoiceTrigger = "onboarding.voiceTrigger"
        static let firstUseEvents = "onboarding.diagnostics.events"
        static let firstUseLastSignature = "onboarding.diagnostics.lastSignature"
        static let persistenceFailureNoticeDismissed = "persistenceFailureNoticeDismissed"
        static let nextGeneralTipIndex = "generalTips.nextIndex"
    }

    let defaults: UserDefaults
    /// Onboarding step timing belongs to the running process only. Persisting it caused
    /// `elapsed_ms` to include hours of app downtime after a restart.
    var firstUseStepStartedAt: Date?
    var firstUseStepStartedStep: OnboardingStep?
    /// Bundle identifier of the frontmost application; injectable for tests.
    var frontmostApplicationBundleIdentifier: () -> String? = {
        ApplicationButtonProfiles.currentFrontmostBundleIdentifier()
    }

    @Published private var storedGainDB: Double
    var gainDB: Double {
        get { storedGainDB }
        set {
            let normalized = Self.normalizedGain(newValue)
            let changed = storedGainDB != normalized
            if changed { storedGainDB = normalized }
            if (defaults.object(forKey: Keys.gainDB) as? NSNumber)?.doubleValue != normalized {
                defaults.set(normalized, forKey: Keys.gainDB)
            }
            if changed { saveSelectedRemoteGain() }
        }
    }

    var selectedAudioDeviceUID: String { BuddyMicrophoneDevicePolicy.deviceUID }

    func setBaseBinding(_ configured: ConfiguredButtonAction, for button: RemoteButton,
                        trigger: ButtonTrigger, profileID: UUID?) {
        let configured = configured.normalizedForAction()
        AppLogger.shared.write(
            "SETTINGS MAPPING updated button=\(button.rawValue) trigger=\(trigger.rawValue) " +
                "action=\(configured.action.rawValue) profile_scoped=\(profileID != nil)"
        )

        withMappingEdit {
            if let profileID, profileID != selectedRemoteProfileID {
                if let index = remoteDeviceProfiles.firstIndex(where: { $0.id == profileID }) {
                    let mappings = remoteDeviceProfiles[index].mappings
                    var parsedBindings = mappings.parsedButtonBindings
                    var parsedShortcuts = mappings.parsedButtonShortcuts
                    var parsedDeliveryModes = mappings.parsedButtonShortcutDeliveryModes
                    var parsedSecondaryShortcuts = mappings.parsedButtonSecondaryShortcuts
                    var parsedSecondaryShortcutDelaysMs = mappings.parsedButtonSecondaryShortcutDelaysMs
                    var parsedAppIDs = mappings.parsedButtonApplicationProfileIDs
                    var parsedURLs = mappings.parsedButtonURLs
                    var parsedPhraseTexts = mappings.parsedButtonPhraseTexts
                    var parsedVoiceModeIndices = mappings.parsedButtonVoiceModeIndices
                    var parsedPassthroughKeyCodes = mappings.parsedButtonPassthroughKeyCodes
                    var parsedSecondary = mappings.parsedSecondaryButtonBindings
                    if trigger == .singleClick {
                        parsedBindings[button] = configured.action
                        parsedVoiceModeIndices[button] = configured.voiceModeIndex
                        let validPassthroughKeyCode = configured.action == .directPassthrough && button.supportsDirectPassthrough
                            ? configured.passthroughKeyCode.flatMap { DirectPassthroughKey(rawValue: $0)?.rawValue }
                            : nil
                        parsedPassthroughKeyCodes[button] = validPassthroughKeyCode
                        if let shortcut = configured.shortcut {
                            parsedShortcuts[button] = shortcut
                        } else {
                            parsedShortcuts.removeValue(forKey: button)
                        }
                        parsedDeliveryModes[button] = configured.storedShortcutDeliveryMode
                        if configured.action == .customShortcutSequence, let secondaryShortcut = configured.secondaryShortcut {
                            parsedSecondaryShortcuts[button] = secondaryShortcut
                        } else {
                            parsedSecondaryShortcuts.removeValue(forKey: button)
                        }
                        parsedSecondaryShortcutDelaysMs[button] = configured.storedSecondaryShortcutDelayMs
                        if let appID = configured.applicationProfileID {
                            parsedAppIDs[button] = appID
                        } else {
                            parsedAppIDs.removeValue(forKey: button)
                        }
                        if let url = CustomActionURLPolicy.normalizedInput(configured.urlString) {
                            parsedURLs[button] = url
                        } else {
                            parsedURLs.removeValue(forKey: button)
                        }
                        if configured.action == .textSnippet,
                           let phrase = DirectPhrasePolicy.normalizedInput(configured.phraseText) {
                            parsedPhraseTexts[button] = phrase
                        } else {
                            parsedPhraseTexts.removeValue(forKey: button)
                        }
                        if configured.action.preventsHoldRepeat,
                           var secondary = parsedSecondary[button],
                           secondary[.longPress]?.action == .repeatSingleClick {
                            secondary.removeValue(forKey: .longPress)
                            parsedSecondary[button] = secondary.isEmpty ? nil : secondary
                        }
                    } else {
                        var secondary = parsedSecondary[button] ?? [:]
                        var stored = configured
                        stored.shortcutDeliveryMode = configured.storedShortcutDeliveryMode
                        stored.secondaryShortcut = configured.action == .customShortcutSequence
                            ? configured.secondaryShortcut : nil
                        stored.secondaryShortcutDelayMs = configured.storedSecondaryShortcutDelayMs
                        stored.phraseText = configured.action == .textSnippet
                            ? DirectPhrasePolicy.normalizedInput(configured.phraseText)
                            : nil
                        secondary[trigger] = stored
                        parsedSecondary[button] = secondary
                    }
                    remoteDeviceProfiles[index].mappings = RemoteDeviceMappings(
                        buttonBindings: parsedBindings,
                        buttonShortcuts: parsedShortcuts,
                        buttonShortcutDeliveryModes: parsedDeliveryModes,
                        buttonSecondaryShortcuts: parsedSecondaryShortcuts,
                        buttonSecondaryShortcutDelaysMs: parsedSecondaryShortcutDelaysMs,
                        buttonApplicationProfileIDs: parsedAppIDs,
                        buttonURLs: parsedURLs,
                        buttonPhraseTexts: parsedPhraseTexts,
                        buttonVoiceModeIndices: parsedVoiceModeIndices,
                        buttonPassthroughKeyCodes: parsedPassthroughKeyCodes,
                        secondaryButtonBindings: parsedSecondary,
                        applicationButtonProfiles: mappings.parsedApplicationButtonProfiles
                    )
                }
            } else {
                if trigger == .singleClick {
                    buttonBindings[button] = configured.action
                    buttonVoiceModeIndices[button] = configured.voiceModeIndex
                    let validPassthroughKeyCode = configured.action == .directPassthrough && button.supportsDirectPassthrough
                        ? configured.passthroughKeyCode.flatMap { DirectPassthroughKey(rawValue: $0)?.rawValue }
                        : nil
                    buttonPassthroughKeyCodes[button] = validPassthroughKeyCode
                    if let shortcut = configured.shortcut {
                        buttonShortcuts[button] = shortcut
                    } else {
                        buttonShortcuts.removeValue(forKey: button)
                    }
                    buttonShortcutDeliveryModes[button] = configured.storedShortcutDeliveryMode
                    if configured.action == .customShortcutSequence, let secondaryShortcut = configured.secondaryShortcut {
                        buttonSecondaryShortcuts[button] = secondaryShortcut
                    } else {
                        buttonSecondaryShortcuts.removeValue(forKey: button)
                    }
                    buttonSecondaryShortcutDelaysMs[button] = configured.storedSecondaryShortcutDelayMs
                    if let appID = configured.applicationProfileID {
                        buttonApplicationProfileIDs[button] = appID
                    } else {
                        buttonApplicationProfileIDs.removeValue(forKey: button)
                    }
                    if let url = CustomActionURLPolicy.normalizedInput(configured.urlString) {
                        buttonURLs[button] = url
                    } else {
                        buttonURLs.removeValue(forKey: button)
                    }
                    if configured.action == .textSnippet,
                       let phrase = DirectPhrasePolicy.normalizedInput(configured.phraseText) {
                        buttonPhraseTexts[button] = phrase
                    } else {
                        buttonPhraseTexts.removeValue(forKey: button)
                    }
                    if configured.action.preventsHoldRepeat,
                       var secondary = secondaryButtonBindings[button],
                       secondary[.longPress]?.action == .repeatSingleClick {
                        secondary.removeValue(forKey: .longPress)
                        secondaryButtonBindings[button] = secondary.isEmpty ? nil : secondary
                    }
                } else {
                    var secondary = secondaryButtonBindings[button] ?? [:]
                    var stored = configured
                    stored.shortcutDeliveryMode = configured.storedShortcutDeliveryMode
                    stored.secondaryShortcut = configured.action == .customShortcutSequence
                        ? configured.secondaryShortcut : nil
                    stored.secondaryShortcutDelayMs = configured.storedSecondaryShortcutDelayMs
                    stored.phraseText = configured.action == .textSnippet
                        ? DirectPhrasePolicy.normalizedInput(configured.phraseText)
                        : nil
                    secondary[trigger] = stored
                    secondaryButtonBindings[button] = secondary
                }
            }
            pruneMatchingApplicationOverrides(for: button, trigger: trigger, profileID: profileID)
        }
    }

    @Published var buttonBindings: [RemoteButton: ButtonAction] {
        didSet { if oldValue != buttonBindings { mappingDidChange() } }
    }

    @Published var buttonShortcuts: [RemoteButton: CustomKeyboardShortcut] {
        didSet { if oldValue != buttonShortcuts { mappingDidChange() } }
    }

    @Published var buttonShortcutDeliveryModes: [RemoteButton: ShortcutDeliveryMode] {
        didSet { if oldValue != buttonShortcutDeliveryModes { mappingDidChange() } }
    }

    /// Second step of `.customShortcutSequence` on the single-click binding.
    @Published var buttonSecondaryShortcuts: [RemoteButton: CustomKeyboardShortcut] {
        didSet { if oldValue != buttonSecondaryShortcuts { mappingDidChange() } }
    }

    /// Optional inter-step delay (ms) for `.customShortcutSequence` on the single-click binding.
    @Published var buttonSecondaryShortcutDelaysMs: [RemoteButton: Int] {
        didSet { if oldValue != buttonSecondaryShortcutDelaysMs { mappingDidChange() } }
    }

    @Published var buttonApplicationProfileIDs: [RemoteButton: UUID] {
        didSet { if oldValue != buttonApplicationProfileIDs { mappingDidChange() } }
    }

    @Published var buttonURLs: [RemoteButton: String] {
        didSet { if oldValue != buttonURLs { mappingDidChange() } }
    }

    @Published var buttonVoiceModeIndices: [RemoteButton: Int] {
        didSet { if oldValue != buttonVoiceModeIndices { mappingDidChange() } }
    }

    @Published var buttonPassthroughKeyCodes: [RemoteButton: UInt16] {
        didSet { if oldValue != buttonPassthroughKeyCodes { mappingDidChange() } }
    }

    @Published var buttonPhraseTexts: [RemoteButton: String] {
        didSet { if oldValue != buttonPhraseTexts { mappingDidChange() } }
    }

    @Published var secondaryButtonBindings: [RemoteButton: [ButtonTrigger: ConfiguredButtonAction]] {
        didSet { if oldValue != secondaryButtonBindings { mappingDidChange() } }
    }

    @Published var applicationButtonProfiles: [String: ApplicationButtonProfile] {
        didSet { if oldValue != applicationButtonProfiles { mappingDidChange() } }
    }

    @Published private(set) var shortcutWheel: [RemoteButton: ConfiguredButtonAction] {
        didSet { encodeAndSave(shortcutWheel, forKey: Keys.shortcutWheel) }
    }

    func setWheelAction(_ value: ConfiguredButtonAction, for button: RemoteButton) {
        guard ShortcutWheel.buttons.contains(button), ShortcutWheel.allows(value.action) else { return }
        shortcutWheel[button] = value.normalizedForAction()
    }

    @Published var customApplicationProfiles: [CustomApplicationProfile] {
        didSet { saveCustomApplicationProfiles() }
    }

    @Published var catalogApplicationIntegrations: [String: CatalogApplicationIntegrationConfig] {
        didSet { saveCatalogApplicationIntegrations() }
    }

    @Published var customApplicationIntegrations: [CustomApplicationIntegration] {
        didSet { saveCustomApplicationIntegrations() }
    }

    @Published var remoteDeviceProfiles: [RemoteDeviceProfile] {
        didSet { saveRemoteDeviceProfiles() }
    }

    /// Raw JSON entries for remote profiles saved by a newer app version (for example,
    /// containing an unknown `RemoteModel` raw value). Preserved across saves so running an
    /// older build does not wipe either known remotes or the newer build's profiles.
    var preservedUnknownRemoteProfileObjects: [PreservedUnknownRemoteProfile] = []

    /// Ordered lowercased profile IDs from initial decode to keep relative order across saves.
    var preservedRemoteProfileIDOrder: [String] = []

    /// Persisted selection string when it points at a preserved future-model profile.
    var preservedSelectedRemoteProfileID: String?

    /// Prevents automatic fallback selection from overwriting a persisted selection that
    /// points to a preserved future-model profile.
    private(set) var suppressSelectedProfilePersistence = false

    @Published var selectedRemoteProfileID: UUID? {
        didSet {
            guard !suppressSelectedProfilePersistence else { return }
            preservedSelectedRemoteProfileID = nil
            defaults.set(selectedRemoteProfileID?.uuidString, forKey: Keys.selectedRemoteProfileID)
        }
    }

    func withPreservedSelectedProfilePersistence(_ block: () -> Void) {
        let previous = suppressSelectedProfilePersistence
        suppressSelectedProfilePersistence = true
        defer { suppressSelectedProfilePersistence = previous }
        block()
    }

    @Published var applicationLanguage: AppLanguage {
        didSet { defaults.set(applicationLanguage.rawValue, forKey: Keys.applicationLanguage) }
    }

    @Published var appearanceMode: AppAppearanceMode {
        didSet { defaults.set(appearanceMode.rawValue, forKey: Keys.appearanceMode) }
    }

    @Published var showDockIcon: Bool {
        didSet { defaults.set(showDockIcon, forKey: Keys.showDockIcon) }
    }

    @Published var showStatusBarIcon: Bool {
        didSet { defaults.set(showStatusBarIcon, forKey: Keys.showStatusBarIcon) }
    }

    @Published var statusItemIconStyle: StatusItemIconStyle {
        didSet { defaults.set(statusItemIconStyle.rawValue, forKey: Keys.statusItemIconStyle) }
    }

    @Published var openMainWindowAtLaunch: Bool {
        didSet { defaults.set(openMainWindowAtLaunch, forKey: Keys.openMainWindowAtLaunch) }
    }

    @Published var receiveUpdateNotifications: Bool {
        didSet {
            defaults.set(receiveUpdateNotifications, forKey: Keys.receiveUpdateNotifications)
        }
    }

    @Published var diagnosticLoggingEnabled: Bool {
        didSet {
            defaults.set(diagnosticLoggingEnabled, forKey: Keys.diagnosticLoggingEnabled)
            if defaults === UserDefaults.standard, !AppLogger.isTestProcess() {
                AppLogger.shared.setEnabled(diagnosticLoggingEnabled)
            }
        }
    }

    @Published var g9n9nBluetoothLogRecoveryEnabled: Bool {
        didSet {
            defaults.set(
                g9n9nBluetoothLogRecoveryEnabled,
                forKey: Keys.g9n9nBluetoothLogRecoveryEnabled
            )
        }
    }

    @Published var voiceTapModeEnabled: Bool {
        didSet {
            defaults.set(
                voiceTapModeEnabled,
                forKey: Keys.voiceTapModeEnabled
            )
        }
    }

    /// 语音键触发语音输入工具时发送的按键，例如 Fn/Globe、Command 或 Option。
    @Published var voiceKeyMode: VoiceKeyMode {
        didSet {
            defaults.set(voiceKeyMode.rawValue, forKey: Keys.voiceKeyMode)
        }
    }

    @Published var draftVoiceModeName: String {
        didSet { defaults.set(draftVoiceModeName, forKey: Keys.draftVoiceModeName) }
    }

    @Published var voiceInputModes = VoiceInputModes() {
        didSet {
            if let data = try? JSONEncoder().encode(voiceInputModes) {
                defaults.set(data, forKey: Keys.voiceInputModes)
            }
        }
    }
    var cancelPendingVoiceModeChange: (() -> Void)?

    /// 自动停麦安全上限（分钟），适用于 G9N9N、T1 等点按免提或硬件保活收音模式。
    @Published var voiceAutoStopDuration: VoiceAutoStopDuration {
        didSet {
            defaults.set(voiceAutoStopDuration.rawValue, forKey: Keys.voiceAutoStopMinutes)
        }
    }

    @Published var hideAllActionFeedback: Bool {
        didSet {
            defaults.set(hideAllActionFeedback, forKey: Keys.hideAllActionFeedback)
        }
    }

    @Published var hideSuccessActionFeedback: Bool {
        didSet {
            defaults.set(hideSuccessActionFeedback, forKey: Keys.hideSuccessActionFeedback)
        }
    }

    private(set) var isLoadingRemoteProfile = false
    var isEditingMappings = false
    private var mappingNeedsPersistence = false
    var profilesNeedPersistence = false

    func withLoadingRemoteProfile<T>(_ block: () throws -> T) rethrows -> T {
        isLoadingRemoteProfile = true
        defer { isLoadingRemoteProfile = false }
        return try block()
    }

    func withMappingEdit(_ block: () -> Void) {
        guard !isEditingMappings else { block(); return }
        isEditingMappings = true
        block()
        if mappingNeedsPersistence {
            mappingNeedsPersistence = false
            saveButtonMappings()
        }
        isEditingMappings = false
        if profilesNeedPersistence {
            profilesNeedPersistence = false
            saveRemoteDeviceProfiles()
        }
    }

    func mappingDidChange() {
        guard !isLoadingRemoteProfile else { return }
        if isEditingMappings {
            mappingNeedsPersistence = true
        } else {
            saveButtonMappings()
        }
    }

    // Session-only routing: a fresh launch still opens the General page.
    var completedOnboardingDestination: SettingsSection = .general

    @Published var onboardingPurpose: OnboardingPurpose {
        didSet { defaults.set(onboardingPurpose.rawValue, forKey: Keys.onboardingPurpose) }
    }

    @Published var onboardingCompletedVersion: Int {
        didSet {
            defaults.set(onboardingCompletedVersion, forKey: Keys.onboardingCompletedVersion)
        }
    }

    @Published var onboardingStep: OnboardingStep {
        didSet { defaults.set(onboardingStep.rawValue, forKey: Keys.onboardingStep) }
    }

    @Published var onboardingDevice: RemoteSetupDevice? {
        didSet { defaults.set(onboardingDevice?.rawValue, forKey: Keys.onboardingDevice) }
    }

    @Published var onboardingControlSource: OnboardingControlSource {
        didSet {
            defaults.set(onboardingControlSource.rawValue, forKey: Keys.onboardingControlSource)
        }
    }

    @Published var onboardingVoiceTool: OnboardingVoiceTool {
        didSet { defaults.set(onboardingVoiceTool.rawValue, forKey: Keys.onboardingVoiceTool) }
    }

    @Published var bypassInputSourceSwitching: Bool {
        didSet {
            defaults.set(bypassInputSourceSwitching, forKey: Keys.bypassInputSourceSwitching)
            if isOnboardingComplete, voiceInputModes.active?.binding.tool == onboardingVoiceTool,
               voiceInputModes.active?.bypassInputSourceSwitching != bypassInputSourceSwitching {
                voiceInputModes.updateBypass(bypassInputSourceSwitching)
            }
        }
    }

    @Published var onboardingPreferredGesture: VoiceGestureMode? {
        didSet {
            defaults.set(onboardingPreferredGesture?.rawValue, forKey: Keys.onboardingPreferredGesture)
        }
    }

    @Published var verifiedVoiceToolBinding: VoiceToolUserBinding? {
        didSet {
            if let verifiedVoiceToolBinding,
               let data = try? JSONEncoder().encode(verifiedVoiceToolBinding) {
                defaults.set(data, forKey: Keys.onboardingVerifiedVoiceBinding)
            } else {
                defaults.removeObject(forKey: Keys.onboardingVerifiedVoiceBinding)
            }
        }
    }

    @Published var onboardingVoiceTrigger: VoiceTriggerConfiguration? {
        didSet {
            if let onboardingVoiceTrigger, let data = try? JSONEncoder().encode(onboardingVoiceTrigger) {
                defaults.set(data, forKey: Keys.onboardingVoiceTrigger)
            } else { defaults.removeObject(forKey: Keys.onboardingVoiceTrigger) }
        }
    }

    var selectedVoiceTrigger: VoiceTriggerConfiguration {
        onboardingVoiceTrigger ?? VoiceTriggerConfiguration(
            voiceKeyMode: voiceKeyMode, voiceTapModeEnabled: voiceTapModeEnabled)
    }

    var isTestingVoiceTrigger: Bool {
        guard !isOnboardingComplete, onboardingStep == .voiceTest,
              let binding = stagedVoiceToolBinding else { return false }
        return binding.tool == onboardingVoiceTool && binding.validationState == .staged
    }

    var effectiveVoiceKeyMode: VoiceKeyMode {
        if isTestingVoiceTrigger { return stagedVoiceToolBinding?.shortcut ?? voiceKeyMode }
        return voiceKeyMode
    }

    var effectiveVoiceTapModeEnabled: Bool {
        guard isTestingVoiceTrigger, let binding = stagedVoiceToolBinding else { return voiceTapModeEnabled }
        return binding.gestureMode == .toggle
    }

    @Published var stagedVoiceToolBinding: VoiceToolUserBinding?

    var isOnboardingComplete: Bool {
        onboardingCompletedVersion >= Self.currentOnboardingVersion
    }

    /// Keys whose stored data existed but could not be decoded on the last load. Unreadable
    /// entries are discarded immediately and only tracked here for runtime diagnostics.
    @Published private(set) var corruptedSettingKeys: [String] = []

    /// Storage keys whose latest JSON encoding attempt failed. Surfaced inline in Settings
    /// and cleared once a subsequent save for that key succeeds.
    @Published private(set) var persistenceFailedSettingKeys: [String] = []

    /// Set when the user closes the inline save-failure notice; persisted so it never reappears.
    @Published private(set) var persistenceFailureNoticeDismissed: Bool

    func dismissPersistenceFailureNotice() {
        persistenceFailureNoticeDismissed = true
        defaults.set(true, forKey: Keys.persistenceFailureNoticeDismissed)
        persistenceFailedSettingKeys.removeAll()
    }

    func recordPersistenceFailure(forKey key: String) {
        if !persistenceFailedSettingKeys.contains(key) {
            persistenceFailedSettingKeys.append(key)
        }
    }

    func clearPersistenceFailure(forKey key: String) {
        persistenceFailedSettingKeys.removeAll { $0 == key }
    }

    /// Discards unreadable stored data and logs the failure category so defaults recover cleanly.
    /// Static because callers run inside `init` before the instance is fully formed.
    private static func decodeSetting<T: Decodable>(
        _ type: T.Type,
        forKey key: String,
        from defaults: UserDefaults,
        corrupted: inout [String]
    ) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            defaults.removeObject(forKey: key)
            corrupted.append(key)
            AppLogger.shared.write(
                "SETTINGS decode_failed category=\(diagnosticSettingCategory(key)) " +
                "bytes=\(data.count) reason=\(diagnosticDecodeReason(error))"
            )
            return nil
        }
    }

    static func diagnosticSettingCategory(_ key: String) -> String {
        switch key {
        case "remoteDeviceProfiles": "remote_profiles"
        case Keys.buttonMappings:
            "button_mapping"
        case "customApplicationProfiles": "custom_apps"
        case Keys.catalogApplicationIntegrations: "catalog_app_integrations"
        case Keys.customApplicationIntegrations: "custom_app_integrations"
        case "onboarding.stagedVoiceBinding": "onboarding"
        default: "other"
        }
    }

    static func diagnosticDecodeReason(_ error: Error) -> String {
        switch error {
        case DecodingError.dataCorrupted: "data_corrupted"
        case DecodingError.keyNotFound: "key_missing"
        case DecodingError.typeMismatch: "type_mismatch"
        case DecodingError.valueNotFound: "value_missing"
        default: "unknown"
        }
    }

    static func normalizedGain(_ value: Double) -> Double {
        value.isFinite ? min(24, max(0, value)) : 10
    }

    init(defaults: UserDefaults = .standard) {
        var corruptedKeys: [String] = []
        self.defaults = defaults
        persistenceFailureNoticeDismissed = defaults.bool(forKey: Keys.persistenceFailureNoticeDismissed)
        Self.discardInterruptedOnboardingTrial(in: defaults)
        remoteDeviceProfiles = []
        selectedRemoteProfileID = nil
        storedGainDB = defaults.object(forKey: Keys.gainDB) == nil
            ? 10.0
            : Self.normalizedGain(defaults.double(forKey: Keys.gainDB))

        let shouldSeedSecondaryBindings = defaults.object(forKey: Keys.buttonMappings) == nil &&
            defaults.object(forKey: Keys.remoteDeviceProfiles) == nil
        let mappings = Self.decodeSetting(RemoteDeviceMappings.self, forKey: Keys.buttonMappings,
            from: defaults, corrupted: &corruptedKeys)
        buttonBindings = Self.defaultBindings.merging(mappings?.parsedButtonBindings ?? [:]) { _, saved in saved }
        buttonShortcuts = mappings?.parsedButtonShortcuts ?? [:]
        buttonShortcutDeliveryModes = mappings?.parsedButtonShortcutDeliveryModes ?? [:]
        buttonSecondaryShortcuts = mappings?.parsedButtonSecondaryShortcuts ?? [:]
        buttonSecondaryShortcutDelaysMs = mappings?.parsedButtonSecondaryShortcutDelaysMs ?? [:]
        buttonApplicationProfileIDs = mappings?.parsedButtonApplicationProfileIDs ?? [:]
        buttonURLs = mappings?.parsedButtonURLs ?? [:]
        buttonPhraseTexts = mappings?.parsedButtonPhraseTexts ?? [:]
        buttonVoiceModeIndices = mappings?.parsedButtonVoiceModeIndices ?? [:]
        buttonPassthroughKeyCodes = mappings?.parsedButtonPassthroughKeyCodes ?? [:]
        secondaryButtonBindings = mappings?.parsedSecondaryButtonBindings ??
            (shouldSeedSecondaryBindings ? Self.defaultSecondaryBindings : [:])
        applicationButtonProfiles = mappings?.parsedApplicationButtonProfiles ?? [:]

        shortcutWheel = Self.decodeSetting(
            [RemoteButton: ConfiguredButtonAction].self, forKey: Keys.shortcutWheel,
            from: defaults, corrupted: &corruptedKeys
        ) ?? ShortcutWheel.defaults

        customApplicationProfiles = Self.decodeSetting(
            [CustomApplicationProfile].self,
            forKey: Keys.customApplicationProfiles,
            from: defaults,
            corrupted: &corruptedKeys
        ) ?? []

        let decodedCatalogIntegrations = Self.decodeSetting(
            [String: CatalogApplicationIntegrationConfig].self,
            forKey: Keys.catalogApplicationIntegrations,
            from: defaults,
            corrupted: &corruptedKeys
        ) ?? [:]
        catalogApplicationIntegrations = Self.sanitizeCatalogApplicationIntegrations(decodedCatalogIntegrations)

        let decodedCustomIntegrations = Self.decodeSetting(
            [CustomApplicationIntegration].self,
            forKey: Keys.customApplicationIntegrations,
            from: defaults,
            corrupted: &corruptedKeys
        ) ?? []
        customApplicationIntegrations = Self.sanitizeCustomApplicationIntegrations(decodedCustomIntegrations)

        applicationLanguage = AppLanguage(
            rawValue: defaults.string(forKey: Keys.applicationLanguage) ?? ""
        ) ?? .system
        appearanceMode = AppAppearanceMode(
            rawValue: defaults.string(forKey: Keys.appearanceMode) ?? ""
        ) ?? .system
        showDockIcon = defaults.bool(forKey: Keys.showDockIcon)
        showStatusBarIcon = defaults.object(forKey: Keys.showStatusBarIcon) == nil
            ? true
            : defaults.bool(forKey: Keys.showStatusBarIcon)
        statusItemIconStyle = defaults.string(forKey: Keys.statusItemIconStyle)
            .flatMap(StatusItemIconStyle.init(rawValue:)) ?? .buddy
        openMainWindowAtLaunch = defaults.object(forKey: Keys.openMainWindowAtLaunch) == nil
            ? true
            : defaults.bool(forKey: Keys.openMainWindowAtLaunch)
        receiveUpdateNotifications = defaults.object(forKey: Keys.receiveUpdateNotifications) == nil
            ? true
            : defaults.bool(forKey: Keys.receiveUpdateNotifications)
        diagnosticLoggingEnabled = defaults.object(forKey: Keys.diagnosticLoggingEnabled) == nil
            ? true
            : defaults.bool(forKey: Keys.diagnosticLoggingEnabled)
        g9n9nBluetoothLogRecoveryEnabled = defaults.bool(forKey: Keys.g9n9nBluetoothLogRecoveryEnabled)
        voiceTapModeEnabled = defaults.bool(forKey: Keys.voiceTapModeEnabled)
        voiceKeyMode = VoiceKeyMode(
            rawValue: defaults.string(forKey: Keys.voiceKeyMode) ?? ""
        ) ?? .suggestedShortcut
        let storedVoiceAutoStopMinutes = (defaults.object(forKey: Keys.voiceAutoStopMinutes) as? NSNumber)?.intValue
        voiceAutoStopDuration = storedVoiceAutoStopMinutes
            .flatMap(VoiceAutoStopDuration.init(rawValue:)) ?? .fiveMinutes
        hideAllActionFeedback = defaults.bool(forKey: Keys.hideAllActionFeedback)
        hideSuccessActionFeedback = defaults.object(forKey: Keys.hideSuccessActionFeedback) == nil
            ? true
            : defaults.bool(forKey: Keys.hideSuccessActionFeedback)
        onboardingPurpose = defaults.string(forKey: Keys.onboardingPurpose)
            .flatMap(OnboardingPurpose.init(rawValue:)) ?? .initialSetup
        onboardingCompletedVersion = defaults.integer(forKey: Keys.onboardingCompletedVersion)
        onboardingStep = defaults.string(forKey: Keys.onboardingStep)
            .flatMap(OnboardingStep.init(rawValue:)) ?? .permissions
        let persistedControlSource = defaults.string(forKey: Keys.onboardingControlSource)
            .flatMap(OnboardingControlSource.init(rawValue:))
            .flatMap { OnboardingBuildCapabilities.availableControlSources.contains($0) ? $0 : nil }
            ?? .unselected
        onboardingControlSource = persistedControlSource
        onboardingDevice = defaults.string(forKey: Keys.onboardingDevice)
            .flatMap(RemoteSetupDevice.init(rawValue:))
            ?? RemoteSetupDevice.device(for: persistedControlSource)
        draftVoiceModeName = defaults.string(forKey: Keys.draftVoiceModeName) ?? ""
        onboardingVoiceTool = defaults.string(forKey: Keys.onboardingVoiceTool)
            .flatMap(OnboardingVoiceTool.init(rawValue:)) ?? .unselected
        bypassInputSourceSwitching = defaults.bool(forKey: Keys.bypassInputSourceSwitching)
        onboardingPreferredGesture = defaults.string(forKey: Keys.onboardingPreferredGesture)
            .flatMap(VoiceGestureMode.init(rawValue:))
        verifiedVoiceToolBinding = Self.decodeSetting(
            VoiceToolUserBinding.self,
            forKey: Keys.onboardingVerifiedVoiceBinding,
            from: defaults,
            corrupted: &corruptedKeys
        )
        onboardingVoiceTrigger = Self.decodeSetting(
            VoiceTriggerConfiguration.self, forKey: Keys.onboardingVoiceTrigger,
            from: defaults, corrupted: &corruptedKeys)
        stagedVoiceToolBinding = Self.decodeSetting(
            VoiceToolUserBinding.self,
            forKey: Keys.onboardingStagedVoiceBinding,
            from: defaults,
            corrupted: &corruptedKeys
        )
        let loadedProfiles = Self.decodeRemoteDeviceProfiles(from: defaults, corrupted: &corruptedKeys)
        preservedUnknownRemoteProfileObjects = loadedProfiles.preserved
        preservedRemoteProfileIDOrder = loadedProfiles.idOrder
        let rawSavedSelection = defaults.string(forKey: Keys.selectedRemoteProfileID)
        let savedID = rawSavedSelection.flatMap(UUID.init(uuidString:))
        if let savedID,
           loadedProfiles.preserved.contains(where: { $0.id == savedID.uuidString.lowercased() }) {
            preservedSelectedRemoteProfileID = rawSavedSelection
        }
        if !loadedProfiles.profiles.isEmpty {
            var profiles = loadedProfiles.profiles
            for index in profiles.indices {
                _ = Self.seedDefaultApplicationProfilesIfNeeded(in: &profiles[index])
            }
            remoteDeviceProfiles = profiles
            AppLogger.shared.write("SETTINGS loaded category=remote_profiles count=\(profiles.count)")
            if remoteDeviceProfiles.contains(where: { $0.id == savedID }) {
                selectedRemoteProfileID = savedID
            } else if preservedSelectedRemoteProfileID != nil {
                withPreservedSelectedProfilePersistence {
                    selectedRemoteProfileID = remoteDeviceProfiles.first?.id
                }
            } else {
                selectedRemoteProfileID = remoteDeviceProfiles.first?.id
            }
            if let selectedRemoteProfileID,
               let selected = remoteDeviceProfiles.first(where: { $0.id == selectedRemoteProfileID }) {
                if let storedGain = selected.gainDB, storedGain.isFinite, (0...24).contains(storedGain) { gainDB = storedGain }
                buttonBindings = Self.defaultMappings(for: selected.model).parsedButtonBindings.merging(selected.mappings.parsedButtonBindings) {
                    _, saved in saved
                }
                buttonShortcuts = selected.mappings.parsedButtonShortcuts
                buttonShortcutDeliveryModes = selected.mappings.parsedButtonShortcutDeliveryModes
                buttonSecondaryShortcuts = selected.mappings.parsedButtonSecondaryShortcuts
                buttonSecondaryShortcutDelaysMs = selected.mappings.parsedButtonSecondaryShortcutDelaysMs
                buttonApplicationProfileIDs = selected.mappings.parsedButtonApplicationProfileIDs
                buttonURLs = selected.mappings.parsedButtonURLs
                buttonPhraseTexts = selected.mappings.parsedButtonPhraseTexts
                buttonVoiceModeIndices = selected.mappings.parsedButtonVoiceModeIndices
                buttonPassthroughKeyCodes = selected.mappings.parsedButtonPassthroughKeyCodes
                secondaryButtonBindings = selected.mappings.parsedSecondaryButtonBindings
                applicationButtonProfiles = selected.mappings.parsedApplicationButtonProfiles
            }
        }
        voiceInputModes = Self.decodeSetting(
            VoiceInputModes.self, forKey: Keys.voiceInputModes, from: defaults, corrupted: &corruptedKeys
        ) ?? VoiceInputModes()
        if isOnboardingComplete {
            if let active = voiceInputModes.active {
                applyVoiceInputMode(active)
            } else if let binding = verifiedVoiceToolBinding, binding.tool == onboardingVoiceTool {
                saveVerifiedVoiceMode(at: 0)
            }
        }
        corruptedSettingKeys = corruptedKeys
        if shouldSeedSecondaryBindings { saveButtonMappings() }
    }
}
