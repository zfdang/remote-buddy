import AppKit
import Combine
import CoreGraphics
import SwiftUI

enum CustomIntegrationCaptureOutcome: Equatable {
    case saved(integrationID: UUID, bundleIdentifier: String, kind: Kind)
    case cancelled(integrationID: UUID)
    case openFailed(integrationID: UUID)
    case timedOut(integrationID: UUID)

    enum Kind: Equatable {
        case accessibility
        case windowCoordinate
    }
}

@MainActor
final class CustomIntegrationCaptureCoordinator: ObservableObject {
    private static let captureTimeoutSeconds: TimeInterval = 60

    @Published private(set) var activeIntegrationID: UUID?
    @Published private(set) var targetAppName: String = ""
    @Published private(set) var inspection: CustomIntegrationCaptureInspection = .waitingForTargetApp
    @Published private(set) var lastOutcome: CustomIntegrationCaptureOutcome?

    var isCapturing: Bool { activeIntegrationID != nil }

    private let settings: AppSettings
    private var localization: LocalizationStore
    private var activeBundleIdentifier: String?
    private var lastWindowClickQuartzPoint: CGPoint?
    private var pollTimer: Timer?
    private var timeoutWorkItem: DispatchWorkItem?
    private var clickInspectWorkItem: DispatchWorkItem?
    private var mouseMonitor: Any?
    private var globalKeyMonitor: Any?
    private var localKeyMonitor: Any?
    private var panel: CustomIntegrationCapturePanel?
    private var hostingView: NSHostingView<AnyView>?

    init(
        settings: AppSettings,
        localization: LocalizationStore? = nil
    ) {
        self.settings = settings
        self.localization = localization ?? LocalizationStore(settings: settings)
    }

    func startCapture(for integrationID: UUID, localization: LocalizationStore? = nil) {
        if let localization {
            self.localization = localization
        }
        guard let integration = settings.customApplicationIntegration(id: integrationID) else { return }
        if !KeyboardInjector.isAccessibilityTrusted {
            return
        }

        stopCaptureSession(restoreMainApp: false)

        activeIntegrationID = integration.id
        activeBundleIdentifier = integration.bundleIdentifier
        targetAppName = integration.displayName
        lastWindowClickQuartzPoint = nil
        inspection = .waitingForTargetApp
        lastOutcome = nil

        showOrUpdatePanel()
        installMonitors()
        startPollingAndTimeout()

        guard let applicationURL = resolveApplicationURL(for: integration) else {
            stopCaptureSession(restoreMainApp: true)
            lastOutcome = .openFailed(integrationID: integration.id)
            return
        }

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.createsNewApplicationInstance = false
        let integrationID = integration.id
        NSWorkspace.shared.openApplication(at: applicationURL, configuration: configuration) { _, error in
            let openFailed = (error != nil)
            Task { @MainActor [weak self] in
                guard let self, self.activeIntegrationID == integrationID else { return }
                if openFailed {
                    self.stopCaptureSession(restoreMainApp: true)
                    self.lastOutcome = .openFailed(integrationID: integrationID)
                    return
                }
                self.refreshInspection()
            }
        }
    }

    func confirmCapture() {
        guard let integrationID = activeIntegrationID,
              var integration = settings.customApplicationIntegration(id: integrationID)
        else { return }

        let target: CustomIntegrationInputTarget
        let kind: CustomIntegrationCaptureOutcome.Kind
        switch inspection {
        case let .accessibilityTarget(axTarget):
            target = .accessibility(axTarget)
            kind = .accessibility
        case let .nonAccessibleClickReady(coordTarget):
            target = .windowCoordinate(coordTarget)
            kind = .windowCoordinate
        case .waitingForTargetApp, .waitingForInput, .sensitiveFieldBlocked:
            return
        }

        integration.target = target
        integration.isEnabled = true
        settings.updateCustomApplicationIntegration(integration)

        stopCaptureSession(restoreMainApp: true)
        lastOutcome = .saved(
            integrationID: integration.id,
            bundleIdentifier: integration.bundleIdentifier,
            kind: kind
        )
        AppLogger.shared.write(
            "CUSTOM INTEGRATION recorded bundle=\(integration.bundleIdentifier) kind=\(kind == .accessibility ? "ax" : "coordinate")"
        )
    }

    func cancelCapture() {
        guard let integrationID = activeIntegrationID else { return }
        stopCaptureSession(restoreMainApp: true)
        lastOutcome = .cancelled(integrationID: integrationID)
    }

    func stop() {
        stopCaptureSession(restoreMainApp: false)
    }

    private func resolveApplicationURL(for integration: CustomApplicationIntegration) -> URL? {
        let savedURL = URL(fileURLWithPath: integration.applicationPath)
        if Bundle(url: savedURL)?.bundleIdentifier == integration.bundleIdentifier {
            return savedURL
        }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: integration.bundleIdentifier)
    }

    private func startPollingAndTimeout() {
        pollTimer?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshInspection()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer

        timeoutWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, let integrationID = self.activeIntegrationID else { return }
            self.stopCaptureSession(restoreMainApp: true)
            self.lastOutcome = .timedOut(integrationID: integrationID)
        }
        timeoutWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.captureTimeoutSeconds, execute: item)
    }

    private func installMonitors() {
        removeMonitors()
        mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleGlobalMouseDown()
            }
        }
        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53 else { return }
            Task { @MainActor [weak self] in
                self?.cancelCapture()
            }
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53, let self, self.isCapturing else { return event }
            self.cancelCapture()
            return nil
        }
    }

    private func removeMonitors() {
        if let mouseMonitor {
            NSEvent.removeMonitor(mouseMonitor)
            self.mouseMonitor = nil
        }
        if let globalKeyMonitor {
            NSEvent.removeMonitor(globalKeyMonitor)
            self.globalKeyMonitor = nil
        }
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
    }

    private func handleGlobalMouseDown() {
        guard isCapturing, let bundleID = activeBundleIdentifier else { return }
        if let panel, panel.frame.contains(NSEvent.mouseLocation) {
            return
        }
        guard let frontmost = NSWorkspace.shared.frontmostApplication,
              !AXSelfTargetPolicy.isOwnProcess(frontmost.processIdentifier),
              frontmost.bundleIdentifier == bundleID
        else { return }

        if let quartzLocation = CGEvent(source: nil)?.location {
            lastWindowClickQuartzPoint = quartzLocation
        }
        clickInspectWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.refreshInspection()
        }
        clickInspectWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14, execute: item)
    }

    private func refreshInspection() {
        guard let bundleID = activeBundleIdentifier else { return }
        let next = KeyboardInjector.inspectFrontmostCustomCapture(
            bundleIdentifier: bundleID,
            lastWindowClickQuartzPoint: lastWindowClickQuartzPoint
        )
        if next != inspection {
            inspection = next
            showOrUpdatePanel()
        }
    }

    private func stopCaptureSession(restoreMainApp: Bool) {
        pollTimer?.invalidate()
        pollTimer = nil
        timeoutWorkItem?.cancel()
        timeoutWorkItem = nil
        clickInspectWorkItem?.cancel()
        clickInspectWorkItem = nil
        removeMonitors()

        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
        hostingView = nil

        activeIntegrationID = nil
        activeBundleIdentifier = nil
        lastWindowClickQuartzPoint = nil
        inspection = .waitingForTargetApp

        if restoreMainApp {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func showOrUpdatePanel() {
        let hudView = CustomIntegrationCaptureHUDView(
            targetAppName: targetAppName,
            inspection: inspection,
            onCancel: { [weak self] in self?.cancelCapture() },
            onConfirm: { [weak self] in self?.confirmCapture() }
        )
        .environmentObject(localization)

        let host = NSHostingView(rootView: AnyView(hudView))
        host.sizingOptions = [.intrinsicContentSize]
        host.layoutSubtreeIfNeeded()
        var size = host.fittingSize
        size.width = max(size.width, 480)
        size.height = max(size.height, 84)

        guard let visibleFrame = ActionFeedbackScreenResolver.preferredScreen()?.visibleFrame else { return }
        let origin = CGPoint(
            x: visibleFrame.midX - size.width / 2,
            y: visibleFrame.maxY - size.height - 16
        )

        let panel = ensurePanel()
        hostingView = host
        panel.contentView = host
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        host.frame = NSRect(origin: .zero, size: size)
        panel.orderFrontRegardless()
    }

    private func ensurePanel() -> CustomIntegrationCapturePanel {
        if let panel { return panel }
        let panel = CustomIntegrationCapturePanel(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 88),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = false
        panel.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .ignoresCycle,
        ]
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.becomesKeyOnlyIfNeeded = true
        panel.isMovable = false
        self.panel = panel
        return panel
    }
}
