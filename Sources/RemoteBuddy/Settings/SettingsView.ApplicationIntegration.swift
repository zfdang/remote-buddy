import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension SettingsView {
    private var allIntegrationsEnabled: Bool {
        ApplicationIntegration.allCases.allSatisfy(settings.isApplicationIntegrationEnabled)
            && settings.customApplicationIntegrations
                .filter { $0.target != nil }
                .allSatisfy(\.isEnabled)
    }

    var applicationIntegrationPage: some View {
        settingsPage {
            PageHeader(
                title: localization.text("application_integration.title"),
                linkTitle: localization.text("application_integration.faq_link"),
                linkDestination: AppLinks.applicationIntegrationFAQ(for: localization.locale),
                linkAccessibilityIdentifier: "application-integration.faq-link"
            )
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                Text(localization.text("application_integration.introduction"))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(localization.text("application_integration.voice_key_note"))
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !accessibilityGranted {
                    GlassPanel {
                        VStack(alignment: .leading, spacing: 8) {
                            Label(localization.text("application_integration.permission.missing"),
                                  systemImage: "exclamationmark.shield")
                            Button(localization.text("application_integration.permission.open")) {
                                model.openPrivacyPane("Privacy_Accessibility")
                            }
                        }
                    }
                }
                if let status = model.applicationIntegrationStatus {
                    Text(localization.text(ApplicationIntegrationStatus.messageKey(status)))
                        .font(.callout).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 12) {
                    Text(localization.text("application_integration.supported")).font(.headline)
                    Spacer()
                    Button(localization.text("application_integration.enable_all")) {
                        settings.setAllApplicationIntegrations(enabled: true)
                    }
                    .disabled(allIntegrationsEnabled)
                    Button(localization.text("application_integration.disable_all")) {
                        settings.setAllApplicationIntegrations(enabled: false)
                    }
                    .disabled(!settings.hasAnyEnabledApplicationIntegration)
                }
                ForEach(AppIntegrationCatalog.sortedDefinitions(using: localization), id: \.id) { definition in
                    let application = definition.integration
                    GlassPanel {
                        VStack(alignment: .leading, spacing: 8) {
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
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }

                CustomApplicationIntegrationsSection(
                    model: model,
                    settings: settings,
                    accessibilityGranted: accessibilityGranted,
                    openAccessibilityPermission: { model.openPrivacyPane("Privacy_Accessibility") }
                )

                Label(localization.text("application_integration.accessibility_help"), systemImage: "accessibility")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private enum CustomIntegrationNotice: Equatable {
    case builtInAlreadySupported(String)
    case ownAppNotAllowed
    case alreadyAdded(String)
    case bundleIdentifierMissing
    case savedAccessibility(String)
    case savedCoordinate(String)
    case openFailed(String)
    case timedOut(String)

    var isWarning: Bool {
        switch self {
        case .savedAccessibility, .savedCoordinate:
            return false
        case .builtInAlreadySupported, .ownAppNotAllowed, .alreadyAdded,
             .bundleIdentifierMissing, .openFailed, .timedOut:
            return true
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

private struct CustomApplicationIntegrationsSection: View {
    @ObservedObject var model: BridgeAppModel
    @ObservedObject var settings: AppSettings
    @ObservedObject private var captureCoordinator: CustomIntegrationCaptureCoordinator
    @EnvironmentObject private var localization: LocalizationStore

    let accessibilityGranted: Bool
    let openAccessibilityPermission: () -> Void

    @State private var notice: CustomIntegrationNotice?
    @State private var testResults: [UUID: CustomIntegrationTestResult] = [:]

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

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Text(localization.text("application_integration.custom.title"))
                    .font(.headline)
                Spacer()
                Button {
                    addCustomIntegrationApp()
                } label: {
                    Label(localization.text("application_integration.custom.add"), systemImage: "plus")
                }
                .compatibilityButtonStyle(.standard)
            }

            if let notice {
                Label(noticeMessage(for: notice), systemImage: notice.isWarning ? "info.circle" : "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(notice.isWarning ? .orange : .green)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if settings.customApplicationIntegrations.isEmpty {
                GlassPanel {
                    Text(localization.text("application_integration.custom.empty"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                ForEach(settings.customApplicationIntegrations) { integration in
                    customIntegrationCard(integration)
                }
            }
        }
        .padding(.top, 4)
        .onChange(of: captureCoordinator.lastOutcome) { _, outcome in
            guard let outcome else { return }
            switch outcome {
            case let .saved(id, _, kind):
                let name = settings.customApplicationIntegration(id: id)?.displayName ?? ""
                notice = kind == .accessibility ? .savedAccessibility(name) : .savedCoordinate(name)
                testResults.removeValue(forKey: id)
            case let .openFailed(id):
                let name = settings.customApplicationIntegration(id: id)?.displayName ?? ""
                notice = .openFailed(name)
            case let .timedOut(id):
                let name = settings.customApplicationIntegration(id: id)?.displayName ?? ""
                notice = .timedOut(name)
            case .cancelled:
                break
            }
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
                    .foregroundStyle(integration.target == nil ? .orange : .secondary)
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
                        beginRecording(for: integration.id)
                    }
                    .compatibilityButtonStyle(integration.target == nil ? .prominent : .standard)
                    .disabled(isRecordingThis)

                    Button(localization.text("application_integration.custom.test")) {
                        testCustomIntegrationFocus(integration)
                    }
                    .compatibilityButtonStyle(.standard)
                    .disabled(integration.target == nil || testResult == .testing || isRecordingThis)

                    Button(role: .destructive) {
                        if captureCoordinator.activeIntegrationID == integration.id {
                            captureCoordinator.cancelCapture()
                        }
                        testResults.removeValue(forKey: integration.id)
                        settings.removeCustomApplicationIntegration(id: integration.id)
                    } label: {
                        Text(localization.text("common.action.delete"))
                    }
                    .compatibilityButtonStyle(.standard)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func targetKindBadge(_ target: CustomIntegrationInputTarget?) -> some View {
        let title: String
        let tint: Color
        switch target {
        case .accessibility:
            title = localization.text("application_integration.custom.badge.ax")
            tint = .green
        case .windowCoordinate:
            title = localization.text("application_integration.custom.badge.coordinate")
            tint = .orange
        case nil:
            title = localization.text("application_integration.custom.badge.unrecorded")
            tint = .secondary
        }
        return Text(title)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(tint.opacity(0.14), in: Capsule())
    }

    @ViewBuilder
    private func testResultBadge(_ result: CustomIntegrationTestResult) -> some View {
        let (key, tint): (String, Color) = switch result {
        case .testing: ("application_integration.custom.test_running", .secondary)
        case .focused: ("application_integration.custom.test_focused", .green)
        case .preserved: ("application_integration.custom.test_preserved", .green)
        case .unavailable: ("application_integration.custom.test_unavailable", .orange)
        case .openFailed: ("application_integration.custom.test_open_failed", .red)
        }
        Text(localization.text(key))
            .font(.caption)
            .foregroundStyle(tint)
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
                notice = .bundleIdentifierMissing
            }
            return
        }

        let displayName = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? url.deletingPathExtension().lastPathComponent

        if bundleID == Bundle.main.bundleIdentifier {
            notice = .ownAppNotAllowed
            return
        }
        if let builtIn = AppIntegrationCatalog.definition(matching: bundleID) {
            notice = .builtInAlreadySupported(builtIn.displayName(using: localization))
            return
        }
        if let existing = settings.customApplicationIntegration(matching: bundleID) {
            notice = .alreadyAdded(existing.displayName)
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
        notice = nil
        if accessibilityGranted && KeyboardInjector.isAccessibilityTrusted {
            beginRecording(for: createdID)
        }
    }

    private func beginRecording(for integrationID: UUID) {
        guard accessibilityGranted && KeyboardInjector.isAccessibilityTrusted else {
            openAccessibilityPermission()
            return
        }
        notice = nil
        captureCoordinator.startCapture(for: integrationID, localization: localization)
    }

    private func testCustomIntegrationFocus(_ integration: CustomApplicationIntegration) {
        guard accessibilityGranted && KeyboardInjector.isAccessibilityTrusted else {
            openAccessibilityPermission()
            return
        }
        let savedURL = URL(fileURLWithPath: integration.applicationPath)
        let appURL: URL?
        if Bundle(url: savedURL)?.bundleIdentifier == integration.bundleIdentifier {
            appURL = savedURL
        } else {
            appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: integration.bundleIdentifier)
        }
        guard let appURL else {
            testResults[integration.id] = .openFailed
            return
        }

        testResults[integration.id] = .testing
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.createsNewApplicationInstance = false
        NSWorkspace.shared.openApplication(at: appURL, configuration: configuration) { runningApp, error in
            DispatchQueue.main.async {
                guard error == nil, let pid = runningApp?.processIdentifier else {
                    testResults[integration.id] = .openFailed
                    return
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    _ = KeyboardInjector.focusCustomIntegratedApplication(integration, processIdentifier: pid) { result in
                        switch result {
                        case .focused:
                            testResults[integration.id] = .focused
                        case .preserved:
                            testResults[integration.id] = .preserved
                        case .unavailable, .aborted:
                            testResults[integration.id] = .unavailable
                        }
                    }
                }
            }
        }
    }
}
