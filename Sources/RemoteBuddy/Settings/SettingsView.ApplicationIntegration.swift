import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension SettingsView {
    var applicationIntegrationPage: some View {
        settingsPage {
            PageHeader(
                title: localization.text("application_integration.title"),
                linkTitle: localization.text("application_integration.faq_link"),
                linkDestination: AppLinks.applicationIntegrationFAQ(for: localization.locale),
                linkAccessibilityIdentifier: "application-integration.faq-link"
            )
        } content: {
            ApplicationIntegrationsContentView(
                model: model,
                settings: settings,
                accessibilityGranted: accessibilityGranted,
                openAccessibilityPermission: { model.openPrivacyPane("Privacy_Accessibility") }
            )
        }
    }
}

enum CustomIntegrationNotice: Equatable {
    case ownAppNotAllowed
    case alreadyAdded(String)
    case bundleIdentifierMissing
    case savedAccessibility(String)
    case savedCoordinate(String)
    case saveFailed(String)
    case openFailed(String)
    case timedOut(String)

    var isWarning: Bool {
        switch self {
        case .savedAccessibility, .savedCoordinate:
            return false
        case .ownAppNotAllowed, .alreadyAdded,
             .bundleIdentifierMissing, .saveFailed, .openFailed, .timedOut:
            return true
        }
    }
}

struct ApplicationIntegrationBannerState: Equatable {
    enum Source: Equatable {
        case notice
        case runtimeStatus
    }

    enum VisibleBanner: Equatable {
        case notice(CustomIntegrationNotice)
        case runtimeStatus(ApplicationIntegrationPreparationState)
    }

    var notice: CustomIntegrationNotice?
    var dismissedRuntimeStatus: ApplicationIntegrationPreparationState?
    var preferredSource: Source = .runtimeStatus

    static func isWarningRuntimeStatus(_ status: ApplicationIntegrationPreparationState) -> Bool {
        switch status {
        case .unavailable, .focusTimedOut, .cancelled:
            return true
        case .waiting, .ready, .preserved, .voiceTriggered, .voiceTriggeredPreserved, .voiceTriggeredWithoutFocus:
            return false
        }
    }

    mutating func showNotice(_ newNotice: CustomIntegrationNotice) {
        notice = newNotice
        preferredSource = .notice
    }

    mutating func clearNotice() {
        notice = nil
        preferredSource = .runtimeStatus
    }

    mutating func receiveRuntimeStatus(_ status: ApplicationIntegrationPreparationState?) {
        dismissedRuntimeStatus = nil
        guard status != nil else { return }
        preferredSource = .runtimeStatus
        if notice?.isWarning == false {
            notice = nil
        }
    }

    func visibleBanner(runtimeStatus: ApplicationIntegrationPreparationState?) -> VisibleBanner? {
        let visibleRuntime = runtimeStatus.flatMap { $0 == dismissedRuntimeStatus ? nil : $0 }

        if let runtime = visibleRuntime, Self.isWarningRuntimeStatus(runtime), notice?.isWarning != true {
            return .runtimeStatus(runtime)
        }

        switch preferredSource {
        case .notice:
            if let notice {
                return .notice(notice)
            }
            if let visibleRuntime {
                return .runtimeStatus(visibleRuntime)
            }
            return nil
        case .runtimeStatus:
            if let visibleRuntime {
                return .runtimeStatus(visibleRuntime)
            }
            if let notice {
                return .notice(notice)
            }
            return nil
        }
    }

    mutating func dismissVisible(runtimeStatus: ApplicationIntegrationPreparationState?) {
        switch visibleBanner(runtimeStatus: runtimeStatus) {
        case .notice:
            clearNotice()
        case let .runtimeStatus(status):
            dismissedRuntimeStatus = status
            preferredSource = .notice
        case nil:
            break
        }
    }
}

private enum CustomIntegrationTestResult: Equatable {
    case testing
    case focused
    case preserved
    case unavailable
    case openFailed
}

private struct NativeVoiceShortcutEditorRequest: Identifiable {
    let entryID: String
    let displayName: String
    let currentShortcut: CustomKeyboardShortcut?

    var id: String { entryID }
}

private struct ApplicationIntegrationsContentView: View {
    @ObservedObject var model: BridgeAppModel
    @ObservedObject var settings: AppSettings
    @ObservedObject private var captureCoordinator: CustomIntegrationCaptureCoordinator
    @EnvironmentObject private var localization: LocalizationStore
    @Environment(\.colorScheme) private var colorScheme

    let accessibilityGranted: Bool
    let openAccessibilityPermission: () -> Void

    @State private var bannerState = ApplicationIntegrationBannerState()
    @State private var pendingDeleteEntry: AppIntegrationEntry?
    @State private var editingShortcutRequest: NativeVoiceShortcutEditorRequest?
    @State private var testResults: [String: CustomIntegrationTestResult] = [:]
    @State private var activeTestGenerations: [String: UInt64] = [:]
    @State private var activeTestTasks: [String: Task<Void, Never>] = [:]
    @State private var activeTestOperations: [String: ScheduledOperation] = [:]

    private var mutedSuccessAccent: Color {
        AppTheme.successAccent(for: colorScheme)
    }

    private var mutedWarningAccent: Color {
        AppTheme.warningAccent(for: colorScheme)
    }

    private var mutedErrorAccent: Color {
        AppTheme.errorAccent(for: colorScheme)
    }

    init(
        model: BridgeAppModel,
        settings: AppSettings,
        accessibilityGranted: Bool,
        openAccessibilityPermission: @escaping () -> Void
    ) {
        self.model = model
        self.settings = settings
        self.captureCoordinator = model.customIntegrationCaptureCoordinator
        self.accessibilityGranted = accessibilityGranted
        self.openAccessibilityPermission = openAccessibilityPermission
    }

    private var allIntegrationsEnabled: Bool {
        settings.allFocusIntegrationsEnabled
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(localization.text("application_integration.introduction"))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !accessibilityGranted {
                GlassPanel {
                    VStack(alignment: .leading, spacing: 8) {
                        Label(localization.text("application_integration.permission.missing"),
                              systemImage: "exclamationmark.shield")
                        Button(localization.text("application_integration.permission.open")) {
                            openAccessibilityPermission()
                        }
                        .compatibilityButtonStyle(.standard)
                    }
                }
            }
            HStack(spacing: 8) {
                Text(localization.text("application_integration.supported")).font(.title3.weight(.semibold))
                Spacer()
                Button {
                    addCustomIntegrationApp()
                } label: {
                    Label(localization.text("application_integration.custom.add"), systemImage: "plus")
                }
                .compatibilityButtonStyle(.standard)
                Button(localization.text("application_integration.enable_all")) {
                    settings.setAllApplicationIntegrations(enabled: true)
                }
                .compatibilityButtonStyle(.standard)
                .disabled(allIntegrationsEnabled)
                Button(localization.text("application_integration.disable_all")) {
                    settings.setAllApplicationIntegrations(enabled: false)
                }
                .compatibilityButtonStyle(.standard)
                .disabled(!settings.hasAnyEnabledApplicationIntegration)
            }

            unifiedNotificationBanner

            let entries = settings.sortedApplicationIntegrationEntries(using: localization)
            VStack(spacing: 12) {
                ForEach(entries) { entry in
                    applicationIntegrationCard(entry)
                }
            }

            Label(localization.text("application_integration.accessibility_help"), systemImage: "accessibility")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onChange(of: model.applicationIntegrationStatus) { _, status in
            bannerState.receiveRuntimeStatus(status)
        }
        .onChange(of: captureCoordinator.lastOutcome) { _, outcome in
            guard let outcome else { return }
            switch outcome {
            case let .saved(entryID, _, kind):
                let name = settings.applicationIntegrationEntry(
                    id: entryID,
                    using: { localization.text($0) }
                )?.displayName ?? ""
                bannerState.showNotice(kind == .accessibility ? .savedAccessibility(name) : .savedCoordinate(name))
                testResults.removeValue(forKey: entryID)
            case let .saveFailed(entryID):
                let name = settings.applicationIntegrationEntry(
                    id: entryID,
                    using: { localization.text($0) }
                )?.displayName ?? ""
                bannerState.showNotice(.saveFailed(name))
            case let .openFailed(entryID):
                let name = settings.applicationIntegrationEntry(
                    id: entryID,
                    using: { localization.text($0) }
                )?.displayName ?? ""
                bannerState.showNotice(.openFailed(name))
            case let .timedOut(entryID):
                let name = settings.applicationIntegrationEntry(
                    id: entryID,
                    using: { localization.text($0) }
                )?.displayName ?? ""
                bannerState.showNotice(.timedOut(name))
            case .cancelled:
                break
            }
        }
        .onDisappear {
            cancelAllCustomIntegrationTests()
        }
        .sheet(item: $editingShortcutRequest) { request in
            VStack(alignment: .leading, spacing: 12) {
                Text(String(
                    format: localization.text("application_integration.voice_mode.sheet_title"),
                    locale: localization.locale,
                    request.displayName
                ))
                .font(.headline)
                Text(localization.text("application_integration.voice_mode.sheet_subtitle"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                KeyboardShortcutEditor(
                    shortcut: request.currentShortcut,
                    purpose: .voice,
                    onSelect: { shortcut in
                        if let current = settings.applicationIntegrationEntry(
                            id: request.entryID,
                            using: { localization.text($0) }
                        ) {
                            var updated = current.nativeVoice
                            updated.shortcut = shortcut
                            settings.setApplicationNativeVoice(updated, for: request.entryID)
                        }
                        editingShortcutRequest = nil
                    },
                    onCancel: {
                        editingShortcutRequest = nil
                    }
                )
            }
            .padding(20)
            .frame(minWidth: 680)
        }
        .confirmationDialog(
            localization.text("application_integration.custom.delete_confirm.title"),
            isPresented: Binding(
                get: { pendingDeleteEntry != nil },
                set: { if !$0 { pendingDeleteEntry = nil } }
            )
        ) {
            Button(localization.text("common.action.delete"), role: .destructive) {
                if let entry = pendingDeleteEntry {
                    cancelCustomIntegrationTest(entryID: entry.id)
                    if captureCoordinator.activeEntryID == entry.id {
                        captureCoordinator.cancelCapture()
                    }
                    testResults.removeValue(forKey: entry.id)
                    settings.removeApplicationIntegration(id: entry.id)
                }
                pendingDeleteEntry = nil
            }
            Button(localization.text("common.action.cancel"), role: .cancel) {
                pendingDeleteEntry = nil
            }
        } message: {
            if let entry = pendingDeleteEntry {
                Text(String(
                    format: localization.text("application_integration.custom.delete_confirm.message"),
                    locale: localization.locale,
                    arguments: [entry.displayName]
                ))
            }
        }
    }

    @ViewBuilder
    private var unifiedNotificationBanner: some View {
        switch bannerState.visibleBanner(runtimeStatus: model.applicationIntegrationStatus) {
        case let .notice(notice):
            notificationBannerView(
                symbol: notice.isWarning ? "exclamationmark.triangle.fill" : "checkmark.circle.fill",
                tint: notice.isWarning ? mutedWarningAccent : mutedSuccessAccent,
                text: noticeMessage(for: notice),
                tintOpacity: 0.08
            ) {
                bannerState.dismissVisible(runtimeStatus: model.applicationIntegrationStatus)
            }
        case let .runtimeStatus(status):
            let presentation = runtimeStatusPresentation(for: status)
            notificationBannerView(
                symbol: presentation.symbol,
                tint: presentation.tint,
                text: localization.text(ApplicationIntegrationStatus.messageKey(status)),
                tintOpacity: 0.08
            ) {
                bannerState.dismissVisible(runtimeStatus: model.applicationIntegrationStatus)
            }
        case nil:
            EmptyView()
        }
    }

    private func notificationBannerView(
        symbol: String,
        tint: Color,
        text: String,
        tintOpacity: Double,
        onDismiss: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 13))
                .foregroundStyle(tint)
            Text(text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(localization.text("notice.accessibility.dismiss"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            tint.opacity(tintOpacity),
            in: RoundedRectangle(cornerRadius: AppTheme.controlCornerRadius, style: .continuous)
        )
    }

    private func runtimeStatusPresentation(
        for status: ApplicationIntegrationPreparationState
    ) -> (symbol: String, tint: Color) {
        switch status {
        case .ready, .preserved, .voiceTriggered, .voiceTriggeredPreserved:
            return ("checkmark.circle.fill", mutedSuccessAccent)
        case .unavailable, .focusTimedOut, .cancelled:
            return ("exclamationmark.triangle.fill", mutedWarningAccent)
        case .waiting, .voiceTriggeredWithoutFocus:
            return ("info.circle.fill", Color.accentColor)
        }
    }

    private func applicationIntegrationCard(_ entry: AppIntegrationEntry) -> some View {
        GlassPanel {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 8) {
                    Text(entry.displayName)
                        .font(.headline)

                    if entry.isFocusActive {
                        statusPill(
                            entry.focusMode == .builtIn
                                ? localization.text("application_integration.focus.mode.built_in")
                                : localization.text("application_integration.focus.mode.custom"),
                            tint: .secondary
                        )
                    }

                    if entry.isNativeVoiceActive {
                        statusPill(
                            localization.text("application_integration.voice_mode.section_title"),
                            tint: .accentColor
                        )
                    }

                    Spacer()

                    if entry.isRemovable {
                        Button(role: .destructive) {
                            pendingDeleteEntry = entry
                        } label: {
                            Text(localization.text("common.action.delete"))
                        }
                        .compatibilityButtonStyle(.standard)
                    }
                }

                Divider()

                focusSection(for: entry)

                Divider()

                nativeVoiceSection(for: entry)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func statusPill(_ title: String, tint: Color) -> some View {
        Text(title)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(tint.opacity(0.12), in: Capsule())
    }

    private func focusSection(for entry: AppIntegrationEntry) -> some View {
        let isRecordingThis = captureCoordinator.activeEntryID == entry.id
        let testResult = testResults[entry.id]

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 12) {
                Text(localization.text("application_integration.focus.section_title"))
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Picker(
                    localization.text("application_integration.focus.section_title"),
                    selection: Binding(
                        get: { entry.focusMode },
                        set: { settings.setApplicationFocusMode($0, for: entry.id) }
                    )
                ) {
                    Text(localization.text("application_integration.focus.mode.off"))
                        .tag(AppFocusMode.off)
                    if entry.hasBuiltInFocus {
                        Text(localization.text("application_integration.focus.mode.built_in"))
                            .tag(AppFocusMode.builtIn)
                    }
                    Text(localization.text("application_integration.focus.mode.custom"))
                        .tag(AppFocusMode.custom)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: entry.hasBuiltInFocus ? 280 : 190)
                .accessibilityLabel(
                    "\(entry.displayName) \(localization.text("application_integration.focus.section_title"))"
                )
            }

            switch entry.focusMode {
            case .off:
                Text(localization.text("application_integration.focus.detail.off"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            case .builtIn:
                if let detailKey = entry.builtInFocusDetailKey {
                    Text(localization.text(detailKey))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            case .custom:
                Text(targetDescription(for: entry.customFocusTarget))
                    .font(.caption)
                    .foregroundStyle(entry.customFocusTarget == nil ? mutedWarningAccent : .secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    targetKindBadge(entry.customFocusTarget)

                    if let testResult {
                        testResultBadge(testResult)
                    }

                    Spacer()

                    Button(
                        entry.customFocusTarget == nil
                            ? localization.text("application_integration.custom.record")
                            : localization.text("application_integration.custom.rerecord")
                    ) {
                        beginRecording(for: entry.id)
                    }
                    .compatibilityButtonStyle(entry.customFocusTarget == nil ? .prominent : .standard)
                    .disabled(isRecordingThis)

                    Button(localization.text("application_integration.custom.test")) {
                        testCustomFocus(for: entry)
                    }
                    .compatibilityButtonStyle(.standard)
                    .disabled(entry.customFocusTarget == nil || testResult == .testing || isRecordingThis)
                }
            }
        }
    }

    private func nativeVoiceSection(for entry: AppIntegrationEntry) -> some View {
        let config = entry.nativeVoice
        let preset = entry.defaultNativeVoicePreset
        let showsShortcutControls = config.isEnabled || preset != nil || config.shortcut != nil
        let differsFromPreset = preset.map {
            config.shortcut != $0.shortcut || config.gestureMode != $0.gestureMode
        } ?? false

        return VStack(alignment: .leading, spacing: 8) {
            Text(localization.text("application_integration.voice_mode.section_title"))
                .font(.subheadline.weight(.semibold))

            Text(localization.text(
                config.isEnabled
                    ? "application_integration.voice_mode.mic_hint"
                    : "application_integration.voice_mode.description_off"
            ))
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            if showsShortcutControls {
                HStack(alignment: .center, spacing: 8) {
                    Text(localization.text("application_integration.voice_mode.shortcut_label"))
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Text(shortcutSummaryText(for: config.shortcut))
                        .font(.caption.monospaced().weight(.medium))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            Color.primary.opacity(0.07),
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                        )

                    Button(
                        config.shortcut == nil
                            ? localization.text("application_integration.voice_mode.set_shortcut")
                            : localization.text("application_integration.voice_mode.change_shortcut")
                    ) {
                        editingShortcutRequest = NativeVoiceShortcutEditorRequest(
                            entryID: entry.id,
                            displayName: entry.displayName,
                            currentShortcut: config.shortcut
                        )
                    }
                    .compatibilityButtonStyle(.standard)

                    if config.shortcut != nil {
                        Picker(
                            localization.text("application_integration.voice_mode.shortcut_label"),
                            selection: Binding(
                                get: { config.gestureMode },
                                set: { nextGesture in
                                    var updated = config
                                    updated.gestureMode = nextGesture
                                    settings.setApplicationNativeVoice(updated, for: entry.id)
                                }
                            )
                        ) {
                            Text(localization.text("application_integration.voice_mode.gesture.toggle"))
                                .tag(AppNativeVoiceGestureMode.toggle)
                            Text(localization.text("application_integration.voice_mode.gesture.hold"))
                                .tag(AppNativeVoiceGestureMode.hold)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(maxWidth: 160)

                        Button(localization.text("application_integration.voice_mode.use_audio_only")) {
                            var updated = config
                            updated.shortcut = nil
                            settings.setApplicationNativeVoice(updated, for: entry.id)
                        }
                        .compatibilityButtonStyle(.standard)
                    }

                    if let preset, differsFromPreset {
                        Button(localization.text("application_integration.voice_mode.reset_default")) {
                            var updated = config
                            updated.shortcut = preset.shortcut
                            updated.gestureMode = preset.gestureMode
                            settings.setApplicationNativeVoice(updated, for: entry.id)
                        }
                        .compatibilityButtonStyle(.standard)
                    }

                    Spacer(minLength: 0)
                }
            }

            HStack {
                Text(localization.text("application_integration.voice_mode.toggle_label"))
                    .font(.callout)
                Spacer()
                Toggle(
                    localization.text("application_integration.voice_mode.toggle_label"),
                    isOn: Binding(
                        get: { config.isEnabled },
                        set: { enabled in
                            var updated = config
                            updated.isEnabled = enabled
                            settings.setApplicationNativeVoice(updated, for: entry.id)
                        }
                    )
                )
                .toggleStyle(.switch)
                .labelsHidden()
                .accessibilityLabel(
                    "\(entry.displayName) \(localization.text("application_integration.voice_mode.toggle_label"))"
                )
            }
        }
    }

    private func shortcutSummaryText(for shortcut: CustomKeyboardShortcut?) -> String {
        guard let shortcut else {
            return localization.text("application_integration.voice_mode.shortcut_audio_only")
        }
        return shortcut.detailedDisplayName(using: localization, showsModifierSymbols: true)
    }

    private func targetKindBadge(_ target: CustomIntegrationInputTarget?) -> some View {
        let title: String
        let foreground: Color
        let background: Color
        switch target {
        case .accessibility:
            title = localization.text("application_integration.custom.badge.ax")
            foreground = .secondary
            background = Color.primary.opacity(0.07)
        case .windowCoordinate:
            title = localization.text("application_integration.custom.badge.coordinate")
            foreground = .secondary
            background = Color.primary.opacity(0.07)
        case nil:
            title = localization.text("application_integration.custom.badge.unrecorded")
            foreground = mutedWarningAccent
            background = mutedWarningAccent.opacity(0.12)
        }
        return Text(title)
            .font(.caption2.weight(.medium))
            .foregroundStyle(foreground)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(background, in: Capsule())
    }

    @ViewBuilder
    private func testResultBadge(_ result: CustomIntegrationTestResult) -> some View {
        HStack(spacing: 5) {
            switch result {
            case .testing:
                ProgressView()
                    .controlSize(.mini)
                Text(localization.text("application_integration.custom.test_running"))
            case .focused:
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(mutedSuccessAccent)
                Text(localization.text("application_integration.custom.test_focused"))
            case .preserved:
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(mutedSuccessAccent)
                Text(localization.text("application_integration.custom.test_preserved"))
            case .unavailable:
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(mutedWarningAccent)
                Text(localization.text("application_integration.custom.test_unavailable"))
            case .openFailed:
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(mutedErrorAccent)
                Text(localization.text("application_integration.custom.test_open_failed"))
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private func targetDescription(for target: CustomIntegrationInputTarget?) -> String {
        switch target {
        case let .accessibility(ax):
            if let summary = ax.summaryLabel {
                return String(
                    format: localization.text("application_integration.custom.detail.ax_named"),
                    locale: localization.locale,
                    ax.role,
                    summary
                )
            }
            return String(
                format: localization.text("application_integration.custom.detail.ax_geometry"),
                locale: localization.locale,
                ax.role
            )
        case let .windowCoordinate(coord):
            return String(
                format: localization.text("application_integration.custom.detail.coordinate"),
                locale: localization.locale,
                Int((coord.horizontalRatio * 100).rounded()),
                Int((coord.verticalRatio * 100).rounded())
            )
        case nil:
            return localization.text("application_integration.custom.detail.unrecorded")
        }
    }

    private func noticeMessage(for notice: CustomIntegrationNotice) -> String {
        switch notice {
        case .ownAppNotAllowed:
            return localization.text("application_integration.custom.notice.own_app")
        case let .alreadyAdded(name):
            return String(
                format: localization.text("application_integration.custom.notice.duplicate"),
                locale: localization.locale,
                name
            )
        case .bundleIdentifierMissing:
            return localization.text("application_integration.custom.notice.invalid_bundle")
        case let .savedAccessibility(name):
            return String(
                format: localization.text("application_integration.custom.notice.saved_ax"),
                locale: localization.locale,
                name
            )
        case let .savedCoordinate(name):
            return String(
                format: localization.text("application_integration.custom.notice.saved_coordinate"),
                locale: localization.locale,
                name
            )
        case let .saveFailed(name):
            return String(
                format: localization.text("application_integration.custom.notice.save_failed"),
                locale: localization.locale,
                name
            )
        case let .openFailed(name):
            return String(
                format: localization.text("application_integration.custom.notice.open_failed"),
                locale: localization.locale,
                name
            )
        case let .timedOut(name):
            return String(
                format: localization.text("application_integration.custom.notice.timed_out"),
                locale: localization.locale,
                name
            )
        }
    }

    private func addCustomIntegrationApp() {
        let panel = NSOpenPanel()
        panel.title = localization.text("application_integration.custom.picker.title")
        panel.prompt = localization.text("common.action.choose")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.resolvesAliases = true
        guard panel.runModal() == .OK, let url = panel.url,
              let bundle = Bundle(url: url),
              let bundleID = bundle.bundleIdentifier,
              !bundleID.isEmpty
        else {
            if panel.url != nil {
                bannerState.showNotice(.bundleIdentifierMissing)
            }
            return
        }

        let displayName = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? url.deletingPathExtension().lastPathComponent

        if bundleID == Bundle.main.bundleIdentifier {
            bannerState.showNotice(.ownAppNotAllowed)
            return
        }
        if let existing = settings.applicationIntegrationEntry(
            matching: bundleID,
            using: { localization.text($0) }
        ) {
            bannerState.showNotice(.alreadyAdded(existing.displayName))
            return
        }

        let created = CustomApplicationIntegration(
            displayName: displayName,
            bundleIdentifier: bundleID,
            applicationPath: url.path,
            focusMode: .off,
            target: nil,
            nativeVoice: AppNativeVoiceConfiguration()
        )
        guard settings.addCustomApplicationIntegration(created) != nil else { return }
        bannerState.clearNotice()
    }

    private func beginRecording(for entryID: String) {
        guard accessibilityGranted && KeyboardInjector.isAccessibilityTrusted else {
            openAccessibilityPermission()
            return
        }
        bannerState.clearNotice()
        captureCoordinator.startCapture(for: entryID, localization: localization)
    }

    private func cancelCustomIntegrationTest(entryID: String) {
        activeTestGenerations[entryID, default: 0] &+= 1
        activeTestTasks.removeValue(forKey: entryID)?.cancel()
        activeTestOperations.removeValue(forKey: entryID)?.cancel()
    }

    private func cancelAllCustomIntegrationTests() {
        for id in Set(activeTestGenerations.keys)
            .union(activeTestTasks.keys)
            .union(activeTestOperations.keys) {
            activeTestGenerations[id, default: 0] &+= 1
        }
        for task in activeTestTasks.values { task.cancel() }
        activeTestTasks.removeAll()
        for operation in activeTestOperations.values { operation.cancel() }
        activeTestOperations.removeAll()
    }

    private func resolveApplicationURL(for entry: AppIntegrationEntry) -> URL? {
        if let appPath = entry.applicationPath {
            let savedURL = URL(fileURLWithPath: appPath)
            if Bundle(url: savedURL)?.bundleIdentifier == entry.bundleIdentifier {
                return savedURL
            }
        }
        for bundleID in entry.launchBundleIdentifiers + entry.foregroundBundleIdentifiers {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                return url
            }
        }
        return nil
    }

    private func testCustomFocus(for entry: AppIntegrationEntry) {
        guard accessibilityGranted && KeyboardInjector.isAccessibilityTrusted else {
            openAccessibilityPermission()
            return
        }
        guard let target = entry.customFocusTarget else { return }
        let entryID = entry.id
        cancelCustomIntegrationTest(entryID: entryID)

        guard let appURL = resolveApplicationURL(for: entry) else {
            testResults[entryID] = .openFailed
            return
        }

        let generation = activeTestGenerations[entryID, default: 0]
        testResults[entryID] = .testing
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.createsNewApplicationInstance = false
        NSWorkspace.shared.openApplication(at: appURL, configuration: configuration) { runningApp, error in
            let pid = runningApp?.processIdentifier
            let resolvedBundleID = runningApp?.bundleIdentifier ?? entry.bundleIdentifier
            let openFailed = (error != nil || pid == nil)
            Task { @MainActor in
                guard activeTestGenerations[entryID] == generation,
                      settings.applicationIntegrationEntry(id: entryID, using: { localization.text($0) }) != nil
                else { return }
                guard !openFailed, let pid else {
                    testResults[entryID] = .openFailed
                    return
                }
                let task = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(400))
                    guard !Task.isCancelled,
                          activeTestGenerations[entryID] == generation,
                          settings.applicationIntegrationEntry(id: entryID, using: { localization.text($0) }) != nil
                    else { return }
                    let operation = KeyboardInjector.focusCustomIntegratedApplication(
                        bundleIdentifier: resolvedBundleID,
                        target: target,
                        processIdentifier: pid
                    ) { result in
                        guard activeTestGenerations[entryID] == generation,
                              settings.applicationIntegrationEntry(id: entryID, using: { localization.text($0) }) != nil
                        else { return }
                        activeTestTasks.removeValue(forKey: entryID)
                        activeTestOperations.removeValue(forKey: entryID)
                        switch result {
                        case .focused:
                            testResults[entryID] = .focused
                        case .preserved:
                            testResults[entryID] = .preserved
                        case .unavailable, .aborted:
                            testResults[entryID] = .unavailable
                        }
                    }
                    activeTestOperations[entryID] = operation
                }
                activeTestTasks[entryID] = task
            }
        }
    }
}
