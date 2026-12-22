import AppKit
import Combine
import CoreGraphics
import SwiftUI

enum CustomIntegrationCaptureOutcome: Equatable {
    case saved(entryID: String, bundleIdentifier: String, kind: Kind)
    case saveFailed(entryID: String)
    case cancelled(entryID: String)
    case openFailed(entryID: String)
    case timedOut(entryID: String)

    enum Kind: Equatable {
        case accessibility
        case windowCoordinate
    }
}

private func customCaptureEscapeEventTapCallback(
    proxy _: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    dispatchPrecondition(condition: .onQueue(.main))
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let tap = Unmanaged<CustomCaptureEscapeEventTap>
        .fromOpaque(userInfo)
        .takeUnretainedValue()
    return tap.handle(type: type, event: event)
        ? nil
        : Unmanaged.passUnretained(event)
}

final class CustomCaptureEscapeEventTap: @unchecked Sendable {
    static let escapeKeyCode: Int64 = 53
    private static let eventMask = CGEventMask(1 << CGEventType.keyDown.rawValue)

    private let onEscape: @Sendable () -> Void
    private let accessibilityTrusted: @Sendable () -> Bool
    private let shouldHandleEscape: @Sendable () -> Bool
    private let releasePort: (CFMachPort?, CFRunLoopSource?) -> Bool
    private let revocationGuard: AccessibilityRevocationGuard
    private let recovery = EventTapRecovery()
    private let lock = NSLock()
    private var revocationGuardToken: UUID?
    private var tapGeneration: UInt64 = 0
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var tapOwner: Unmanaged<CustomCaptureEscapeEventTap>?
    private var isRunningInTestProcess = false

    var isRunning: Bool {
        lock.lock()
        let tap = eventTap
        let testRunning = isRunningInTestProcess
        lock.unlock()
        if AppLogger.isTestProcess(), tap == nil { return testRunning }
        return tap.map { CGEvent.tapIsEnabled(tap: $0) } == true
    }

    init(
        onEscape: @escaping @Sendable () -> Void,
        accessibilityTrusted: @escaping @Sendable () -> Bool = {
            AccessibilityRevocationGuard.isAccessibilityTrustedUncached()
        },
        shouldHandleEscape: @escaping @Sendable () -> Bool = { true },
        releasePort: @escaping (CFMachPort?, CFRunLoopSource?) -> Bool = EventTapPort.release,
        revocationGuard: AccessibilityRevocationGuard = .shared
    ) {
        self.onEscape = onEscape
        self.accessibilityTrusted = accessibilityTrusted
        self.shouldHandleEscape = shouldHandleEscape
        self.releasePort = releasePort
        self.revocationGuard = revocationGuard
    }

    deinit {
        stop()
    }

    static func shouldConsumeKeyDown(keyCode: Int64) -> Bool {
        keyCode == escapeKeyCode
    }

    static func shouldConsumeKeyDown(
        keyCode: Int64,
        frontmostBundleIdentifier: String?,
        targetBundleIdentifier: String?,
        ownBundleIdentifier: String? = Bundle.main.bundleIdentifier
    ) -> Bool {
        guard keyCode == escapeKeyCode,
              let frontmostBundleIdentifier,
              !frontmostBundleIdentifier.isEmpty
        else { return false }
        return frontmostBundleIdentifier == targetBundleIdentifier
            || (ownBundleIdentifier != nil && frontmostBundleIdentifier == ownBundleIdentifier)
    }

    func start() -> Bool {
        guard accessibilityTrusted() else { return false }

        stop()

        if AppLogger.isTestProcess() {
            lock.lock()
            isRunningInTestProcess = true
            lock.unlock()
            registerRevocationGuardIfNeeded()
            return true
        }

        let owner = Unmanaged.passRetained(self)
        let context = owner.toOpaque()
        guard let eventTap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: Self.eventMask,
            callback: customCaptureEscapeEventTapCallback,
            userInfo: context
        ) else {
            owner.release()
            return false
        }
        guard let runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, eventTap, 0) else {
            let drained = releasePort(eventTap, nil)
            EventTapPort.finalizeOwnerRelease(owner, drained: drained) {
                AppLogger.shared.write(
                    "CUSTOM INTEGRATION capture_esc_tap phase=owner_retained action=start_cleanup result=fallback"
                )
            }
            return false
        }

        lock.lock()
        tapGeneration &+= 1
        self.eventTap = eventTap
        self.runLoopSource = runLoopSource
        self.tapOwner = owner
        lock.unlock()

        EventTapPort.activate(port: eventTap, source: runLoopSource)
        registerRevocationGuardIfNeeded()
        return true
    }

    private func registerRevocationGuardIfNeeded() {
        lock.lock()
        let alreadyRegistered = revocationGuardToken != nil
        lock.unlock()
        guard !alreadyRegistered else { return }
        let token = revocationGuard.registerTapReleaseHandler { [weak self] _ in
            self?.stop()
        }
        lock.lock()
        if revocationGuardToken == nil {
            revocationGuardToken = token
            lock.unlock()
        } else {
            lock.unlock()
            revocationGuard.unregisterTapReleaseHandler(token)
        }
    }

    func stop() {
        lock.lock()
        let guardToken = revocationGuardToken
        revocationGuardToken = nil
        isRunningInTestProcess = false
        tapGeneration &+= 1
        let tap = eventTap
        let source = runLoopSource
        let owner = tapOwner
        eventTap = nil
        runLoopSource = nil
        tapOwner = nil
        lock.unlock()
        revocationGuard.unregisterTapReleaseHandler(guardToken)

        let drained = releasePort(tap, source)
        EventTapPort.finalizeOwnerRelease(owner, drained: drained) {
            AppLogger.shared.write(
                "CUSTOM INTEGRATION capture_esc_tap phase=stop_deferred result=owner_retained"
            )
        }
    }

    func handle(type: CGEventType, event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            lock.lock()
            let generation = tapGeneration
            lock.unlock()
            recovery.recover(
                type: type,
                isCurrent: { [weak self] in
                    guard let self else { return false }
                    self.lock.lock()
                    defer { self.lock.unlock() }
                    return self.tapGeneration == generation && self.eventTap != nil
                },
                permissionsGranted: accessibilityTrusted,
                enable: { [weak self] in
                    guard let self else { return false }
                    self.lock.lock()
                    let tap = self.tapGeneration == generation ? self.eventTap : nil
                    self.lock.unlock()
                    guard let tap else { return false }
                    CGEvent.tapEnable(tap: tap, enable: true)
                    return CGEvent.tapIsEnabled(tap: tap)
                },
                stop: { [weak self] in
                    self?.stop()
                }
            )
            return false
        }

        guard type == .keyDown else { return false }
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        guard Self.shouldConsumeKeyDown(keyCode: keyCode), shouldHandleEscape() else { return false }

        let onEscape = self.onEscape
        DispatchQueue.main.async {
            onEscape()
        }
        return true
    }
}

@MainActor
final class CustomIntegrationCaptureCoordinator: ObservableObject {
    struct Environment {
        var isAccessibilityTrusted: @MainActor () -> Bool
        var resolveApplicationURL: @MainActor (AppIntegrationEntry) -> URL?
        var openApplication: @MainActor (URL, @escaping @Sendable (Bool) -> Void) -> Void
        var frontmostApplication: @MainActor () -> (bundleIdentifier: String?, pid: pid_t)?
        var inspectCapture: @Sendable (String, String?, pid_t?, CGPoint?) -> CustomIntegrationCaptureSnapshot
        var dispatchInspection: (@escaping @Sendable () -> Void) -> Void
        var deliverMain: @Sendable (@escaping @MainActor @Sendable () -> Void) -> Void
        var schedulePoll: @MainActor (TimeInterval, @escaping @MainActor @Sendable () -> Void) -> ScheduledOperation
        var scheduleAfter: @MainActor (TimeInterval, @escaping @MainActor @Sendable () -> Void) -> ScheduledOperation
        var enablesUIAndSystemMonitors: Bool

        private static let liveCaptureQueue = DispatchQueue(
            label: "RemoteBuddy.custom-integration-capture",
            qos: .userInitiated
        )

        @MainActor
        static let live = Environment(
            isAccessibilityTrusted: { AccessibilityRevocationGuard.isAccessibilityTrustedUncached() },
            resolveApplicationURL: { entry in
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
            },
            openApplication: { applicationURL, completion in
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.activates = true
                configuration.createsNewApplicationInstance = false
                NSWorkspace.shared.openApplication(at: applicationURL, configuration: configuration) { _, error in
                    completion(error == nil)
                }
            },
            frontmostApplication: {
                NSWorkspace.shared.frontmostApplication.map { ($0.bundleIdentifier, $0.processIdentifier) }
            },
            inspectCapture: { targetBundleIdentifier, frontmostBundleIdentifier, frontmostPID, lastWindowClickQuartzPoint in
                KeyboardInjector.inspectCustomCapture(
                    targetBundleIdentifier: targetBundleIdentifier,
                    frontmostBundleIdentifier: frontmostBundleIdentifier,
                    frontmostPID: frontmostPID,
                    lastWindowClickQuartzPoint: lastWindowClickQuartzPoint
                )
            },
            dispatchInspection: { work in
                liveCaptureQueue.async(execute: work)
            },
            deliverMain: { work in
                Task { @MainActor in
                    work()
                }
            },
            schedulePoll: { interval, tick in
                let timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { _ in
                    Task { @MainActor in
                        tick()
                    }
                }
                RunLoop.main.add(timer, forMode: .common)
                nonisolated(unsafe) let scheduledTimer = timer
                return ScheduledOperation.mainQueueCancellation {
                    scheduledTimer.invalidate()
                }
            },
            scheduleAfter: { delay, action in
                ScheduledOperation.mainQueue(after: delay) {
                    MainActor.assumeIsolated {
                        action()
                    }
                }
            },
            enablesUIAndSystemMonitors: true
        )
    }

    private static let captureTimeoutSeconds: TimeInterval = 60

    @Published private(set) var activeEntryID: String?
    @Published private(set) var targetAppName: String = ""
    @Published private(set) var inspection: CustomIntegrationCaptureInspection = .waitingForTargetApp
    @Published private(set) var lastOutcome: CustomIntegrationCaptureOutcome?

    var isCapturing: Bool { activeEntryID != nil }

    private let settings: AppSettings
    private var localization: LocalizationStore
    private let environment: Environment
    private var sessionGeneration: UInt64 = 0
    private var clickGeneration: UInt64 = 0
    private var publishedInspectionClickGeneration: UInt64 = 0
    private var isInspectionInFlight = false
    private var pendingImmediateReinspect = false
    private var activeBundleIdentifier: String?
    private var activeForegroundBundleIdentifiers: Set<String> = []
    private var lastWindowClickQuartzPoint: CGPoint?
    private var recordedClickWindowSignature: CustomCaptureWindowSignature?
    private var pollOperation: ScheduledOperation?
    private var timeoutOperation: ScheduledOperation?
    private var clickInspectOperation: ScheduledOperation?
    private var workspaceActivationObserver: NSObjectProtocol?
    private var mouseMonitor: Any?
    private var escapeEventTap: CustomCaptureEscapeEventTap?
    private var globalKeyMonitor: Any?
    private var localKeyMonitor: Any?
    private var panel: CustomIntegrationCapturePanel?
    private var hostingView: NSHostingView<AnyView>?

    init(
        settings: AppSettings,
        localization: LocalizationStore? = nil,
        environment: Environment? = nil
    ) {
        self.settings = settings
        self.localization = localization ?? LocalizationStore(settings: settings)
        self.environment = environment ?? .live
    }

    isolated deinit {
        stopCaptureSession(restoreMainApp: false)
    }

    static func resolvedEventQuartzPoint(
        eventQuartzPoint: CGPoint?,
        appKitPoint: CGPoint,
        primaryScreenHeight: CGFloat
    ) -> CGPoint? {
        if let eventQuartzPoint, eventQuartzPoint.x.isFinite, eventQuartzPoint.y.isFinite {
            return eventQuartzPoint
        }
        let converted = KeyboardInjector.quartzPoint(
            fromAppKitPoint: appKitPoint,
            primaryScreenHeight: primaryScreenHeight
        )
        guard converted.x.isFinite, converted.y.isFinite else { return nil }
        return converted
    }

    static func shouldResetRecordedClick(
        previousWindowSignature: CustomCaptureWindowSignature?,
        nextWindowSignature: CustomCaptureWindowSignature?
    ) -> Bool {
        if nextWindowSignature == nil {
            return previousWindowSignature != nil
        }
        guard let previousWindowSignature, let nextWindowSignature else { return false }
        return previousWindowSignature.pid != nextWindowSignature.pid
            || previousWindowSignature.frame != nextWindowSignature.frame
    }

    static func resolveClickWindowTracking(
        inspectionClickGeneration: UInt64,
        currentClickGeneration: UInt64,
        hasRecordedClick: Bool,
        recordedClickWindowSignature: CustomCaptureWindowSignature?,
        nextWindowSignature: CustomCaptureWindowSignature?
    ) -> (shouldClearClick: Bool, nextRecordedClickWindowSignature: CustomCaptureWindowSignature?) {
        guard hasRecordedClick, inspectionClickGeneration == currentClickGeneration else {
            return (false, recordedClickWindowSignature)
        }
        if let recordedClickWindowSignature {
            if shouldResetRecordedClick(
                previousWindowSignature: recordedClickWindowSignature,
                nextWindowSignature: nextWindowSignature
            ) {
                return (true, nil)
            }
            return (false, recordedClickWindowSignature)
        }
        guard let nextWindowSignature else {
            return (true, nil)
        }
        return (false, nextWindowSignature)
    }

    func startCapture(for entryID: String, localization: LocalizationStore? = nil) {
        if let localization {
            self.localization = localization
        }
        guard let entry = settings.applicationIntegrationEntry(
            id: entryID,
            using: { self.localization.text($0) }
        ) else { return }
        if !environment.isAccessibilityTrusted() {
            return
        }

        stopCaptureSession(restoreMainApp: false)

        sessionGeneration &+= 1
        clickGeneration &+= 1
        publishedInspectionClickGeneration = clickGeneration
        activeEntryID = entry.id
        activeBundleIdentifier = entry.bundleIdentifier
        activeForegroundBundleIdentifiers = Set(entry.foregroundBundleIdentifiers)
        targetAppName = entry.displayName
        lastWindowClickQuartzPoint = nil
        recordedClickWindowSignature = nil
        inspection = .waitingForTargetApp
        lastOutcome = nil

        showOrUpdatePanel()
        installMonitors()
        startPollingAndTimeout()

        guard let applicationURL = environment.resolveApplicationURL(entry) else {
            stopCaptureSession(restoreMainApp: true)
            lastOutcome = .openFailed(entryID: entry.id)
            return
        }

        let capturedEntryID = entry.id
        let generation = sessionGeneration
        let deliverMain = environment.deliverMain
        environment.openApplication(applicationURL) { [weak self] opened in
            let coordinator = self
            deliverMain {
                guard let coordinator,
                      coordinator.sessionGeneration == generation,
                      coordinator.activeEntryID == capturedEntryID
                else { return }
                if !opened {
                    coordinator.stopCaptureSession(restoreMainApp: true)
                    coordinator.lastOutcome = .openFailed(entryID: capturedEntryID)
                    return
                }
                coordinator.refreshInspection(prioritizeImmediate: true)
            }
        }
    }

    func confirmCapture() {
        guard let entryID = activeEntryID,
              publishedInspectionClickGeneration == clickGeneration,
              let entry = settings.applicationIntegrationEntry(
                id: entryID,
                using: { self.localization.text($0) }
              )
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

        guard settings.saveRecordedCustomFocusTarget(target, for: entryID) else {
            lastOutcome = .saveFailed(entryID: entryID)
            AppLogger.shared.write(
                "CUSTOM INTEGRATION save_failed bundle=\(entry.bundleIdentifier)"
            )
            return
        }

        stopCaptureSession(restoreMainApp: true)
        lastOutcome = .saved(
            entryID: entryID,
            bundleIdentifier: entry.bundleIdentifier,
            kind: kind
        )
        AppLogger.shared.write(
            "CUSTOM INTEGRATION recorded bundle=\(entry.bundleIdentifier) kind=\(kind == .accessibility ? "ax" : "coordinate")"
        )
    }

    func cancelCapture() {
        guard let entryID = activeEntryID else { return }
        stopCaptureSession(restoreMainApp: true)
        lastOutcome = .cancelled(entryID: entryID)
    }

    func stop() {
        stopCaptureSession(restoreMainApp: false)
    }

    private func startPollingAndTimeout() {
        pollOperation?.cancel()
        pollOperation = environment.schedulePoll(0.25) { [weak self] in
            self?.refreshInspection()
        }

        timeoutOperation?.cancel()
        let generation = sessionGeneration
        timeoutOperation = environment.scheduleAfter(Self.captureTimeoutSeconds) { [weak self] in
            guard let self,
                  self.sessionGeneration == generation,
                  let entryID = self.activeEntryID
            else { return }
            self.stopCaptureSession(restoreMainApp: true)
            self.lastOutcome = .timedOut(entryID: entryID)
        }
    }

    private func installMonitors() {
        removeMonitors()
        guard environment.enablesUIAndSystemMonitors else { return }

        mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            let appKitPoint = event.locationInWindow
            let quartzPoint = event.cgEvent?.location
            Task { @MainActor [weak self] in
                self?.handleGlobalMouseDown(appKitPoint: appKitPoint, quartzPoint: quartzPoint)
            }
        }
        let targetBundleIdentifiers = activeForegroundBundleIdentifiers
        let escapeTap = CustomCaptureEscapeEventTap(
            onEscape: { [weak self] in
                Task { @MainActor [weak self] in
                    self?.cancelCapture()
                }
            },
            accessibilityTrusted: { AccessibilityRevocationGuard.isAccessibilityTrustedUncached() },
            shouldHandleEscape: {
                MainActor.assumeIsolated {
                    let frontmostBundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
                    let matchedTarget = frontmostBundleID.flatMap { targetBundleIdentifiers.contains($0) ? $0 : nil }
                    return CustomCaptureEscapeEventTap.shouldConsumeKeyDown(
                        keyCode: CustomCaptureEscapeEventTap.escapeKeyCode,
                        frontmostBundleIdentifier: frontmostBundleID,
                        targetBundleIdentifier: matchedTarget
                    )
                }
            }
        )
        if escapeTap.start() {
            escapeEventTap = escapeTap
        } else {
            globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard event.keyCode == UInt16(CustomCaptureEscapeEventTap.escapeKeyCode) else { return }
                Task { @MainActor [weak self] in
                    guard let self, self.isCapturing else { return }
                    let frontmostBundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
                    let matchedTarget = frontmostBundleID.flatMap {
                        self.activeForegroundBundleIdentifiers.contains($0) ? $0 : nil
                    }
                    guard CustomCaptureEscapeEventTap.shouldConsumeKeyDown(
                        keyCode: CustomCaptureEscapeEventTap.escapeKeyCode,
                        frontmostBundleIdentifier: frontmostBundleID,
                        targetBundleIdentifier: matchedTarget
                    ) else { return }
                    self.cancelCapture()
                }
            }
            localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard event.keyCode == UInt16(CustomCaptureEscapeEventTap.escapeKeyCode),
                      let self,
                      self.isCapturing
                else { return event }
                self.cancelCapture()
                return nil
            }
        }
        workspaceActivationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isCapturing else { return }
                self.clickGeneration &+= 1
                self.lastWindowClickQuartzPoint = nil
                self.recordedClickWindowSignature = nil
                self.clickInspectOperation?.cancel()
                self.clickInspectOperation = nil
                self.refreshInspection(prioritizeImmediate: true)
            }
        }
    }

    private func removeMonitors() {
        escapeEventTap?.stop()
        escapeEventTap = nil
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
        if let workspaceActivationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(workspaceActivationObserver)
            self.workspaceActivationObserver = nil
        }
    }

    private func handleGlobalMouseDown(appKitPoint: CGPoint, quartzPoint: CGPoint?) {
        guard isCapturing, !activeForegroundBundleIdentifiers.isEmpty else { return }
        if let panel, panel.frame.contains(appKitPoint) {
            return
        }
        guard let frontmost = environment.frontmostApplication(),
              !AXSelfTargetPolicy.isOwnProcess(frontmost.pid),
              let frontmostBundleID = frontmost.bundleIdentifier,
              activeForegroundBundleIdentifiers.contains(frontmostBundleID)
        else { return }

        let primaryScreenHeight = NSScreen.screens.first(where: { $0.frame.origin == .zero })?.frame.height
            ?? NSScreen.screens.first?.frame.height
            ?? 0
        if let resolved = Self.resolvedEventQuartzPoint(
            eventQuartzPoint: quartzPoint,
            appKitPoint: appKitPoint,
            primaryScreenHeight: primaryScreenHeight
        ) {
            lastWindowClickQuartzPoint = resolved
            recordedClickWindowSignature = nil
            clickGeneration &+= 1
        }

        clickInspectOperation?.cancel()
        let generation = sessionGeneration
        clickInspectOperation = environment.scheduleAfter(0.14) { [weak self] in
            guard let self, self.sessionGeneration == generation else { return }
            self.refreshInspection(prioritizeImmediate: true)
        }
    }

    func refreshInspection(prioritizeImmediate: Bool = false) {
        guard isCapturing, let bundleID = activeBundleIdentifier else { return }
        if isInspectionInFlight {
            if prioritizeImmediate {
                pendingImmediateReinspect = true
            }
            return
        }

        let generation = sessionGeneration
        let inspectionClickGeneration = clickGeneration
        let clickPoint = lastWindowClickQuartzPoint
        let frontmost = environment.frontmostApplication()
        let frontmostBundleID = frontmost?.bundleIdentifier
        let frontmostPID = frontmost?.pid
        let inspectTargetBundleID = frontmostBundleID.flatMap {
            activeForegroundBundleIdentifiers.contains($0) ? $0 : nil
        } ?? bundleID
        let inspectCapture = environment.inspectCapture
        let deliverMain = environment.deliverMain

        isInspectionInFlight = true
        environment.dispatchInspection { [weak self] in
            let coordinator = self
            let snapshot = inspectCapture(
                inspectTargetBundleID,
                frontmostBundleID,
                frontmostPID,
                clickPoint
            )
            deliverMain {
                guard let coordinator,
                      coordinator.sessionGeneration == generation,
                      coordinator.isCapturing
                else { return }
                coordinator.isInspectionInFlight = false

                guard inspectionClickGeneration == coordinator.clickGeneration else {
                    coordinator.pendingImmediateReinspect = false
                    coordinator.refreshInspection(prioritizeImmediate: true)
                    return
                }

                var nextInspection = snapshot.inspection
                let tracking = Self.resolveClickWindowTracking(
                    inspectionClickGeneration: inspectionClickGeneration,
                    currentClickGeneration: coordinator.clickGeneration,
                    hasRecordedClick: coordinator.lastWindowClickQuartzPoint != nil,
                    recordedClickWindowSignature: coordinator.recordedClickWindowSignature,
                    nextWindowSignature: snapshot.windowSignature
                )
                coordinator.recordedClickWindowSignature = tracking.nextRecordedClickWindowSignature
                if tracking.shouldClearClick {
                    coordinator.lastWindowClickQuartzPoint = nil
                    if case .nonAccessibleClickReady = nextInspection {
                        nextInspection = snapshot.windowSignature == nil ? .waitingForTargetApp : .waitingForInput
                    }
                }

                coordinator.publishedInspectionClickGeneration = inspectionClickGeneration
                if nextInspection != coordinator.inspection {
                    coordinator.inspection = nextInspection
                    coordinator.showOrUpdatePanel()
                }
                if coordinator.pendingImmediateReinspect {
                    coordinator.pendingImmediateReinspect = false
                    coordinator.refreshInspection()
                }
            }
        }
    }

    private func stopCaptureSession(restoreMainApp: Bool) {
        sessionGeneration &+= 1
        clickGeneration &+= 1
        isInspectionInFlight = false
        pendingImmediateReinspect = false

        pollOperation?.cancel()
        pollOperation = nil
        timeoutOperation?.cancel()
        timeoutOperation = nil
        clickInspectOperation?.cancel()
        clickInspectOperation = nil
        removeMonitors()

        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
        hostingView = nil

        activeEntryID = nil
        activeBundleIdentifier = nil
        activeForegroundBundleIdentifiers = []
        lastWindowClickQuartzPoint = nil
        recordedClickWindowSignature = nil
        inspection = .waitingForTargetApp

        if restoreMainApp, environment.enablesUIAndSystemMonitors {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func showOrUpdatePanel() {
        guard environment.enablesUIAndSystemMonitors else { return }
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
        let contentPadding = ActionFeedbackLayout.contentPadding
        var size = host.fittingSize
        size.width = max(size.width, 540 + contentPadding * 2)
        size.height = max(size.height, 84 + contentPadding * 2)

        guard let visibleFrame = ActionFeedbackScreenResolver.preferredScreen()?.visibleFrame else { return }
        let origin = CGPoint(
            x: visibleFrame.midX - size.width / 2,
            y: visibleFrame.maxY - size.height - max(0, 16 - contentPadding)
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
