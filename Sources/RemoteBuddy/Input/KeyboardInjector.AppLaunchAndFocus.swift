import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// Tracks the most recent launch request so a delayed fallback cannot supersede it.
final class ApplicationActivationRequests: @unchecked Sendable {
    struct Request: Sendable {
        let generation: UInt64
        let originalFrontmostPID: pid_t?
        let focusRevision: UInt64
    }

    private let lock = NSLock()
    private var generation: UInt64 = 0
    private var focusRevision: UInt64 = 0
    private var lastFrontmostPID: pid_t?
    private var activationObserver: NSObjectProtocol?
    private var activationCenter: NotificationCenter?

    @MainActor
    func observeFrontmostChanges() {
        guard activationObserver == nil else { return }
        let center = NSWorkspace.shared.notificationCenter
        activationCenter = center
        activationObserver = center.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            else { return }
            self?.recordFrontmostPID(app.processIdentifier)
        }
    }

    func recordFrontmostPID(_ pid: pid_t?) {
        lock.lock()
        defer { lock.unlock() }
        if lastFrontmostPID != pid {
            lastFrontmostPID = pid
            focusRevision &+= 1
        }
    }

    deinit {
        if let activationObserver {
            activationCenter?.removeObserver(activationObserver)
        }
    }

    func begin(frontmostPID: pid_t?) -> Request {
        lock.lock()
        defer { lock.unlock() }
        generation &+= 1
        if lastFrontmostPID != frontmostPID {
            lastFrontmostPID = frontmostPID
            focusRevision &+= 1
        }
        return Request(
            generation: generation,
            originalFrontmostPID: frontmostPID,
            focusRevision: focusRevision
        )
    }

    func isCurrent(_ request: Request) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return generation == request.generation && focusRevision == request.focusRevision
    }
}

private let applicationActivationRequests = ApplicationActivationRequests()

extension KeyboardInjector {
    static func defaultPresetApplicationURL(_ bundleIdentifier: String) -> URL? {
        if bundleIdentifier == PresetApplication.remoteBuddy.bundleIdentifier {
            return Bundle.main.bundleURL
        }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier)
    }

    static func resolvePresetApplicationURL(
        _ application: PresetApplication,
        applicationURL: (String) -> URL? = defaultPresetApplicationURL
    ) -> (bundleID: String, url: URL)? {
        for bundleID in application.bundleIdentifiers {
            if let url = applicationURL(bundleID) {
                return (bundleID, url)
            }
        }
        return nil
    }

    @discardableResult
    static func open(
        _ application: PresetApplication,
        applicationURL: (String) -> URL?,
        applicationOpener: ApplicationOpener,
        completion: (@Sendable (Bool) -> Void)? = nil
    ) -> Bool {
        guard let resolved = resolvePresetApplicationURL(
            application,
            applicationURL: applicationURL
        ) else {
            AppLogger.shared.write("APP ACTION unavailable bundle=\(application.bundleIdentifier)")
            return false
        }

        applicationOpener(resolved.url, application) { _, error in
            if let error {
                AppLogger.shared.write(
                    "APP ACTION failed bundle=\(resolved.bundleID) " +
                        AppLogger.errorFields(error)
                )
                completion?(false)
            } else {
                AppLogger.shared.write("APP ACTION opened bundle=\(resolved.bundleID)")
                completion?(true)
            }
        }
        return true
    }

    static func openApplication(
        at url: URL,
        application: PresetApplication,
        completion: @escaping @Sendable (pid_t?, Error?) -> Void
    ) {
        openApplication(at: url, completion: completion)
    }

    /// Opens or re-activates an application, with a delayed frontmost fallback.
    static func openApplication(
        at url: URL,
        completion: @escaping @Sendable (pid_t?, Error?) -> Void
    ) {
        DispatchQueue.main.async {
            applicationActivationRequests.observeFrontmostChanges()
            let request = applicationActivationRequests.begin(
                frontmostPID: NSWorkspace.shared.frontmostApplication?.processIdentifier
            )
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            configuration.createsNewApplicationInstance = false
            NSWorkspace.shared.openApplication(at: url, configuration: configuration) { runningApplication, error in
                completion(runningApplication?.processIdentifier, error)
                guard error == nil, let pid = runningApplication?.processIdentifier else { return }
                ensureFrontmost(pid: pid, request: request, requests: applicationActivationRequests)
            }
        }
    }

    static func ensureFrontmost(
        pid: pid_t,
        request: ApplicationActivationRequests.Request,
        requests: ApplicationActivationRequests,
        frontmostPID: @escaping @Sendable () -> pid_t? = {
            NSWorkspace.shared.frontmostApplication?.processIdentifier
        },
        requestFrontmost: @escaping @Sendable (pid_t) -> Bool = { Self.requestFrontmostViaAccessibility(pid: $0) },
        schedule: @escaping @Sendable (TimeInterval, @escaping @Sendable () -> Void) -> Void = { delay, work in
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        },
        runInBackground: @escaping @Sendable (@escaping @Sendable () -> Void) -> Void = { work in
            DispatchQueue.global(qos: .userInitiated).async(execute: work)
        }
    ) {
        schedule(0.2) {
            guard requests.isCurrent(request) else { return }
            let currentPID = frontmostPID()
            // The target is already active, or the user has switched to another app.
            guard currentPID != pid, currentPID == request.originalFrontmostPID else { return }
            // Accessibility messaging may wait for an unresponsive target.
            runInBackground {
                guard requests.isCurrent(request) else { return }
                _ = requestFrontmost(pid)
            }
        }
    }

    /// Accessibility frontmost requests are carried out by the target app itself, so the
    /// system honours them even when it would decline Remote Buddy's own activation request.
    static func requestFrontmostViaAccessibility(pid: pid_t) -> Bool {
        guard AXIsProcessTrusted() else {
            AppLogger.shared.write("APP ACTION frontmost_fallback skipped reason=accessibility")
            return false
        }
        let element = AXUIElementCreateApplication(pid)
        let result = AXUIElementSetAttributeValue(element, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        if result != .success {
            AppLogger.shared.write("APP ACTION frontmost_fallback failed ax_error=\(result.rawValue)")
            return false
        }
        AppLogger.shared.write("APP ACTION frontmost_fallback ax=accepted")
        return true
    }

    @discardableResult
    static func open(
        _ application: CustomApplicationProfile,
        applicationURL: (CustomApplicationProfile) -> URL?,
        applicationOpener: CustomApplicationOpener,
        completion: (@Sendable (Bool) -> Void)? = nil
    ) -> Bool {
        guard let url = applicationURL(application) else {
            AppLogger.shared.write(
                "APP ACTION unavailable bundle=\(application.bundleIdentifier) custom=true"
            )
            return false
        }

        applicationOpener(url, application) { _, error in
            if let error {
                AppLogger.shared.write(
                    "APP ACTION failed bundle=\(application.bundleIdentifier) custom=true " +
                        AppLogger.errorFields(error)
                )
                completion?(false)
                return
            }
            AppLogger.shared.write(
                "APP ACTION opened bundle=\(application.bundleIdentifier) custom=true"
            )
            completion?(true)
        }
        return true
    }

    static func resolveCustomApplicationURL(
        _ application: CustomApplicationProfile
    ) -> URL? {
        let savedURL = URL(fileURLWithPath: application.applicationPath)
        if Bundle(url: savedURL)?.bundleIdentifier == application.bundleIdentifier {
            return savedURL
        }
        return NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: application.bundleIdentifier
        )
    }

    static func openCustomApplication(
        at url: URL,
        application: CustomApplicationProfile,
        completion: @escaping @Sendable (pid_t?, Error?) -> Void
    ) {
        openApplication(at: url, completion: completion)
    }
}
