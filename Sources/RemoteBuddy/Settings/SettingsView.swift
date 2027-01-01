import AppKit
import Combine
import CoreBluetooth
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class SettingsEntryPointActions {
    let setDockIconVisible: (Bool) -> Void
    let setStatusBarIconVisible: (Bool) -> Void

    init(
        setDockIconVisible: @escaping (Bool) -> Void,
        setStatusBarIconVisible: @escaping (Bool) -> Void
    ) {
        self.setDockIconVisible = setDockIconVisible
        self.setStatusBarIconVisible = setStatusBarIconVisible
    }
}

struct SettingsView: View {
    @ObservedObject var model: BridgeAppModel
    @ObservedObject var settings: AppSettings

    @ObservedObject var loginItemService: LoginItemService
    @ObservedObject var updateInformation: UpdateInformationStore
    @EnvironmentObject var localization: LocalizationStore
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.dismissUpdateCompletionToast) var dismissUpdateCompletionToast

    let installAvailableUpdate: (AvailableUpdateInformation) -> Void
    let refreshUpdateInformation: () -> Void
    let entryPointActions: SettingsEntryPointActions
    private let minimumContentSize: CGSize
    let permissionOverrides: SystemPermissionOverrides?

    @State var voiceModeToDelete: Int?
    @State var voiceModeEditingTarget: VoiceModeRenameTarget?
    @State var remoteRemovalProfile: RemoteDeviceProfile?
    @State var isRemoteRemovalPresented = false
    @State var collapsedRemotes: Set<UUID> = []
    @State var expandedSpecifications: Set<UUID> = []
    @State var expandedGuides: Set<UUID> = []
    @State var buttonSourceProfile: RemoteDeviceProfile?
    @State var remoteAliasEditingProfile: RemoteDeviceProfile?
    @State var selectedSection: SettingsSection
    @State var selectedRemoteButton: RemoteButton = .ok
    @State var showingWheelPreview = false
    @State var mappingEditingTarget: ShortcutEditingTarget?
    @State var requestedMappingProfileID: UUID?
    @State var installedPresetBundleIdentifiers: Set<String> = [PresetApplication.remoteBuddy.bundleIdentifier]
    @State private var presetInventoryRevision = 0
    @State var mappingSearch = ""
    @FocusState var mappingSearchFocused: Bool
    @State var mappingBrowsing = false
    @State var mappingSaveConflict = false
    @State var mappingActionFilter: MappingActionFilter = .basicKeys
    /// nil edits the selected remote's default mapping; a bundle ID edits that app's overrides.
    @State var mappingApplicationBundleID: String?
    @State var pendingRemoveApplicationBundleID: String?
    @State var pendingMappingCopy: PendingMappingCopy?
    @State var mappingCopyFeedback: MappingCopyFeedback?
    @State var shortcutCaptureTarget: ShortcutEditingTarget?
    @State var shortcutCaptureSecondaryStep = false
    @State var openURLTestFeedback: OpenURLTestFeedback?
    @State var bluetoothAuthorization: CBManagerAuthorization
    @State var inputMonitoringGranted: Bool
    @State var accessibilityGranted: Bool
    @State var postEventAccessGranted: Bool
    @State var integrationToolAvailability: OnboardingVoiceToolAvailability
    @State var isShowingRestoreAllDefaultsAlert = false
    @State var isPermissionRelaunchConfirmationPresented = false
    @State var isNewRemoteProbePresented = false
    @State var expandedSponsorQR: AboutSponsorQRKind?

    init(
        model: BridgeAppModel,
        updateInformation: UpdateInformationStore,
        installAvailableUpdate: @escaping (AvailableUpdateInformation) -> Void = { _ in },
        refreshUpdateInformation: @escaping () -> Void = {},
        setDockIconVisible: @escaping (Bool) -> Void = { _ in },
        setStatusBarIconVisible: @escaping (Bool) -> Void = { _ in },
        initialSection: SettingsSection? = nil,
        initialMappingEditingButton: RemoteButton? = nil,
        initialMappingEditingTrigger: ButtonTrigger = .singleClick,
        minimumContentSize: CGSize = SettingsWindowLayout.minimumCanvasSize,
        permissionOverrides: SystemPermissionOverrides? = nil
    ) {
        self.model = model
        settings = model.settings

        loginItemService = model.loginItemService
        self.updateInformation = updateInformation
        self.installAvailableUpdate = installAvailableUpdate
        self.refreshUpdateInformation = refreshUpdateInformation
        entryPointActions = SettingsEntryPointActions(
            setDockIconVisible: setDockIconVisible,
            setStatusBarIconVisible: setStatusBarIconVisible
        )
        self.minimumContentSize = minimumContentSize
        self.permissionOverrides = permissionOverrides
        _selectedSection = State(initialValue: SettingsPageBehavior.initialSection(
            requestedSection: initialSection
        ))
        _selectedRemoteButton = State(initialValue: initialMappingEditingButton ?? .ok)
        _mappingEditingTarget = State(
            initialValue: initialMappingEditingButton.map {
                ShortcutEditingTarget(button: $0, trigger: initialMappingEditingTrigger)
            }
        )
        let permissionSnapshot = model.currentPermissionSnapshot()
        _bluetoothAuthorization = State(initialValue: permissionOverrides?.bluetooth ?? CBManager.authorization)
        _inputMonitoringGranted = State(initialValue: permissionOverrides?.inputMonitoring ?? permissionSnapshot.inputMonitoringGranted)
        _accessibilityGranted = State(initialValue: permissionOverrides?.accessibility ?? permissionSnapshot.accessibilityGranted)
        _postEventAccessGranted = State(
            initialValue: permissionOverrides?.postEventAccess ?? permissionSnapshot.postEventAccessGranted
        )
        _integrationToolAvailability = State(initialValue: permissionOverrides == nil
            ? model.voiceToolAvailabilityChecker(model.settings.onboardingVoiceTool)
            : .available)
    }

    var showsPermissionStatus: Bool {
        [.general, .connection, .permissions, .applicationIntegration].contains(selectedSection)
    }

    private var permissionPollingSection: SettingsSection? {
        guard showsPermissionStatus, !SettingsVisualRenderingPolicy.isScreenshotHarness,
              SettingsPermissionPollingPolicy.needsPolling(
                bluetoothGranted: bluetoothAuthorization == .allowedAlways,
                inputMonitoringGranted: inputMonitoringGranted,
                accessibilityGranted: accessibilityGranted,
                postEventAccessGranted: postEventAccessGranted,
                hidHelperReady: hidHelperReady,
                hasRuntimeIssue: model.runtimePermissionIssue != nil)
        else { return nil }
        return selectedSection
    }

    var body: some View {
        AdaptiveSettingsViewport(minimumSize: minimumContentSize, axes: .horizontal) {
            settingsContent
        }
    }

    private var settingsContent: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: SettingsPageBehavior.sidebarWidth)
            Color(nsColor: .separatorColor)
                .frame(width: SettingsPageBehavior.sidebarDividerWidth)
                .frame(maxHeight: .infinity)
                .ignoresSafeArea(.container, edges: .top)
            selectedPage
        }
        .background(Color(nsColor: .controlBackgroundColor).ignoresSafeArea())
        .environment(\.locale, localization.locale)
        .onAppear {
            if selectedSection == .mapping {
                model.selectDefaultMappingRemoteIfAvailable()
            }
            model.refreshRemoteDeviceNames(reason: .page)
            refreshPermissionStates()
            loginItemService.refresh()
            if let requestedSection = model.requestedSettingsSection {
                selectSection(requestedSection)
                model.requestedSettingsSection = nil
            }

        }
        .onChange(of: selectedSection) { previousSection, section in
            if SettingsPageBehavior.shouldDismissUpdateCompletionToast(
                transitioningFrom: previousSection,
                to: section
            ) {
                dismissUpdateCompletionToast()
            }
            if SettingsPageBehavior.shouldSelectDefaultMappingRemote(
                transitioningFrom: previousSection,
                to: section
            ) {
                model.selectDefaultMappingRemoteIfAvailable()
            }
            if section == .connection || section == .mapping {
                model.refreshRemoteDeviceNames(reason: .page)
            }
        }
        .onChange(of: settings.onboardingVoiceTool) { _, _ in
            refreshPermissionStates(trigger: .voiceToolChange)
        }
        .onReceive(model.$requestedSettingsSection.compactMap { $0 }) { section in
            selectSection(section)
            model.requestedSettingsSection = nil
        }
        .task(id: selectedSection == .mapping ? presetInventoryRevision : nil) { @MainActor in
            guard selectedSection == .mapping, !Task.isCancelled else { return }
            let query = Task.detached(priority: .utility) { PresetApplication.installedBundleIdentifiers }
            let identifiers = await withTaskCancellationHandler {
                await query.value
            } onCancel: {
                query.cancel()
            }
            guard !Task.isCancelled else { return }
            installedPresetBundleIdentifiers = identifiers
        }
        .task(id: selectedSection) { @MainActor in
            guard showsPermissionStatus, !SettingsVisualRenderingPolicy.isScreenshotHarness else { return }
            model.refreshAudioDevices()
            refreshPermissionStates(trigger: .sectionChange)
        }
        .task(id: permissionPollingSection) { @MainActor in
            while permissionPollingSection != nil && !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) }
                catch { return }
                guard !Task.isCancelled else { return }
                refreshPermissionStates(trigger: .polling)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if selectedSection == .mapping { presetInventoryRevision &+= 1 }
            refreshPermissionStates(trigger: .applicationDidBecomeActive)
            loginItemService.refresh()
            if settings.g9n9nBluetoothLogRecoveryEnabled {
                model.refreshBluetoothLoggingProfileStatus()
            }
        }
        .confirmationDialog(
            localization.text("permission.desync.restart_confirm.title"),
            isPresented: $isPermissionRelaunchConfirmationPresented
        ) {
            Button(localization.text("permission.desync.action.restart"), role: .destructive) {
                _ = model.relaunchApplication()
            }
            Button(localization.text("common.action.cancel"), role: .cancel) {}
        } message: {
            Text(localization.text("permission.desync.restart_confirm.message"))
        }
    }
}
