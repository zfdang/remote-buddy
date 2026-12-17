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
    case builtInAlreadySupported(String)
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
        case .builtInAlreadySupported, .ownAppNotAllowed, .alreadyAdded,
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

private struct ApplicationIntegrationsContentView: View {
    @ObservedObject var model: BridgeAppModel
    @ObservedObject var settings: AppSettings
    @ObservedObject private var captureCoordinator: CustomIntegrationCaptureCoordinator
    @EnvironmentObject private var localization: LocalizationStore
    @Environment(\.colorScheme) private var colorScheme

    let accessibilityGranted: Bool
    let openAccessibilityPermission: () -> Void

    @State private var bannerState = ApplicationIntegrationBannerState()
    @State private var pendingDeleteIntegration: CustomApplicationIntegration?
    @State private var testResults: [UUID: CustomIntegrationTestResult] = [:]
    @State private var activeTestGenerations: [UUID: UInt64] = [:]
    @State private var activeTestTasks: [UUID: Task<Void, Never>] = [:]
    @State private var activeTestOperations: [UUID: ScheduledOperation] = [:]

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
        settings.enabledApplicationIntegrations == settings.bulkEnabledBuiltIns
            && settings.customApplicationIntegrations
                .filter { $0.target != nil }
                .allSatisfy(\.isEnabled)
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

            let customEntries = ApplicationIntegrationListEntry.sorted(
                builtIn: [],
                custom: settings.customApplicationIntegrations,
                using: localization
            )
            let builtInEntries = ApplicationIntegrationListEntry.sorted(
                builtIn: AppIntegrationCatalog.all,
                custom: [],
                using: localization
            )

            ForEach(customEntries) { entry in
                if case let .custom(integration) = entry {
                    customIntegrationCard(integration)
                }
            }

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                ForEach(builtInEntries) { entry in
                    if case let .builtIn(definition) = entry {
                        builtInIntegrationCard(definition)
                    }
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
            case let .saved(id, _, kind):
                let name = settings.customApplicationIntegration(id: id)?.displayName ?? ""
                bannerState.showNotice(kind == .accessibility ? .savedAccessibility(name) : .savedCoordinate(name))
                testResults.removeValue(forKey: id)
            case let .saveFailed(id):
                let custom = settings.customApplicationIntegration(id: id)
                if let builtIn = ApplicationIntegration.matching(custom?.bundleIdentifier),
                   settings.isApplicationIntegrationEnabled(builtIn) {
                    bannerState.showNotice(.builtInAlreadySupported(builtIn.displayName(using: localization)))
                } else {
                    bannerState.showNotice(.saveFailed(custom?.displayName ?? ""))
                }
            case let .openFailed(id):
                let name = settings.customApplicationIntegration(id: id)?.displayName ?? ""
                bannerState.showNotice(.openFailed(name))
            case let .timedOut(id):
                let name = settings.customApplicationIntegration(id: id)?.displayName ?? ""
                bannerState.showNotice(.timedOut(name))
            case .cancelled:
                break
            }
        }
        .onDisappear {
            cancelAllCustomIntegrationTests()
        }
        .confirmationDialog(
            localization.text("application_integration.custom.delete_confirm.title"),
            isPresented: Binding(
                get: { pendingDeleteIntegration != nil },
                set: { if !$0 { pendingDeleteIntegration = nil } }
            )
        ) {
            Button(localization.text("common.action.delete"), role: .destructive) {
                if let integration = pendingDeleteIntegration {
                    cancelCustomIntegrationTest(id: integration.id)
                    if captureCoordinator.activeIntegrationID == integration.id {
                        captureCoordinator.cancelCapture()
                    }
                    testResults.removeValue(forKey: integration.id)
                    settings.removeCustomApplicationIntegration(id: integration.id)
                }
                pendingDeleteIntegration = nil
            }
            Button(localization.text("common.action.cancel"), role: .cancel) {
                pendingDeleteIntegration = nil
            }
        } message: {
            if let integration = pendingDeleteIntegration {
                Text(String(
                    format: localization.text("application_integration.custom.delete_confirm.message"),
                    locale: localization.locale,
                    arguments: [integration.displayName]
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

    private func builtInIntegrationCard(_ definition: AppIntegrationDefinition) -> some View {
        let application = definition.integration
        return GlassPanel {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    let name = definition.displayName(using: localization)
                    Text(name).font(.headline)
                    Spacer()
                    Toggle(name, isOn: Binding(
                        get: { settings.isApplicationIntegrationEnabled(application) },
                        set: { settings.setApplicationIntegration(application, enabled: $0) }
                    ))
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .accessibilityLabel(name)
                }
                Text(localization.text(definition.detailKey))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func customIntegrationCard(_ integration: CustomApplicationIntegration) -> some View {
        let isRecordingThis = captureCoordinator.activeIntegrationID == integration.id
        let testResult = testResults[integration.id]

        return GlassPanel {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 8) {
                    Text(integration.displayName)
                        .font(.headline)

                    Text(localization.text("application_integration.custom.badge.custom"))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.12), in: Capsule())

                    targetKindBadge(integration.target)

                    Spacer()

                    Toggle(
                        integration.displayName,
                        isOn: Binding(
                            get: { integration.isEnabled },
                            set: { settings.setCustomApplicationIntegration(id: integration.id, enabled: $0) }
                        )
                    )
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .disabled(integration.target == nil)
                    .accessibilityLabel(integration.displayName)
                }

                Text(targetDescription(for: integration.target))
                    .font(.callout)
                    .foregroundStyle(integration.target == nil ? mutedWarningAccent : .secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    if let testResult {
                        testResultBadge(testResult)
                    }

                    Spacer()

                    Button(
                        integration.target == nil
                            ? localization.text("application_integration.custom.record")
                            : localization.text("application_integration.custom.rerecord")
                    ) {
                        if let builtIn = ApplicationIntegration.matching(integration.bundleIdentifier),
                           settings.isApplicationIntegrationEnabled(builtIn) {
                            bannerState.showNotice(.builtInAlreadySupported(builtIn.displayName(using: localization)))
                        } else {
                            beginRecording(for: integration.id)
                        }
                    }
                    .compatibilityButtonStyle(integration.target == nil ? .prominent : .standard)
                    .disabled(isRecordingThis)

                    Button(localization.text("application_integration.custom.test")) {
                        testCustomIntegrationFocus(integration)
                    }
                    .compatibilityButtonStyle(.standard)
                    .disabled(integration.target == nil || testResult == .testing || isRecordingThis)

                    Button(role: .destructive) {
                        pendingDeleteIntegration = integration
                    } label: {
                        Text(localization.text("common.action.delete"))
                    }
                    .compatibilityButtonStyle(.standard)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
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
        case let .builtInAlreadySupported(name):
            return String(
                format: localization.text("application_integration.custom.notice.built_in"),
                locale: localization.locale,
                name
            )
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
        if let builtIn = AppIntegrationCatalog.definition(matching: bundleID),
           settings.isApplicationIntegrationEnabled(builtIn.integration) {
            bannerState.showNotice(.builtInAlreadySupported(builtIn.displayName(using: localization)))
            return
        }
        if let existing = settings.customApplicationIntegration(matching: bundleID) {
            bannerState.showNotice(.alreadyAdded(existing.displayName))
            return
        }

        let created = CustomApplicationIntegration(
            displayName: displayName,
            bundleIdentifier: bundleID,
            applicationPath: url.path,
            isEnabled: false,
            target: nil
        )
        guard let createdID = settings.addCustomApplicationIntegration(created) else { return }
        bannerState.clearNotice()
        if accessibilityGranted && KeyboardInjector.isAccessibilityTrusted {
            beginRecording(for: createdID)
        }
    }

    private func beginRecording(for integrationID: UUID) {
        guard accessibilityGranted && KeyboardInjector.isAccessibilityTrusted else {
            openAccessibilityPermission()
            return
        }
        bannerState.clearNotice()
        captureCoordinator.startCapture(for: integrationID, localization: localization)
    }

    private func cancelCustomIntegrationTest(id: UUID) {
        activeTestGenerations[id, default: 0] &+= 1
        activeTestTasks.removeValue(forKey: id)?.cancel()
        activeTestOperations.removeValue(forKey: id)?.cancel()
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

    private func testCustomIntegrationFocus(_ integration: CustomApplicationIntegration) {
        guard accessibilityGranted && KeyboardInjector.isAccessibilityTrusted else {
            openAccessibilityPermission()
            return
        }
        let integrationID = integration.id
        cancelCustomIntegrationTest(id: integrationID)

        let savedURL = URL(fileURLWithPath: integration.applicationPath)
        let appURL: URL?
        if Bundle(url: savedURL)?.bundleIdentifier == integration.bundleIdentifier {
            appURL = savedURL
        } else {
            appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: integration.bundleIdentifier)
        }
        guard let appURL else {
            testResults[integrationID] = .openFailed
            return
        }

        let generation = activeTestGenerations[integrationID, default: 0]
        testResults[integrationID] = .testing
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.createsNewApplicationInstance = false
        NSWorkspace.shared.openApplication(at: appURL, configuration: configuration) { runningApp, error in
            let pid = runningApp?.processIdentifier
            let openFailed = (error != nil || pid == nil)
            Task { @MainActor in
                guard activeTestGenerations[integrationID] == generation,
                      settings.customApplicationIntegration(id: integrationID) != nil
                else { return }
                guard !openFailed, let pid else {
                    testResults[integrationID] = .openFailed
                    return
                }
                let task = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(400))
                    guard !Task.isCancelled,
                          activeTestGenerations[integrationID] == generation,
                          settings.customApplicationIntegration(id: integrationID) != nil
                    else { return }
                    let operation = KeyboardInjector.focusCustomIntegratedApplication(
                        integration,
                        processIdentifier: pid
                    ) { result in
                        guard activeTestGenerations[integrationID] == generation,
                              settings.customApplicationIntegration(id: integrationID) != nil
                        else { return }
                        activeTestTasks.removeValue(forKey: integrationID)
                        activeTestOperations.removeValue(forKey: integrationID)
                        switch result {
                        case .focused:
                            testResults[integrationID] = .focused
                        case .preserved:
                            testResults[integrationID] = .preserved
                        case .unavailable, .aborted:
                            testResults[integrationID] = .unavailable
                        }
                    }
                    activeTestOperations[integrationID] = operation
                }
                activeTestTasks[integrationID] = task
            }
        }
    }
}
