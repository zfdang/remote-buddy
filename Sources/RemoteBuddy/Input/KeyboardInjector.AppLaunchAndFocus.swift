import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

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

    /// Opens (or re-activates) an application. Activation requested by a background app is
    /// cooperative on current macOS and can be declined, which leaves an already running
    /// target behind on its display; `ensureFrontmost` covers that case.
    static func openApplication(
        at url: URL,
        completion: @escaping @Sendable (pid_t?, Error?) -> Void
    ) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.createsNewApplicationInstance = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { runningApplication, error in
            completion(runningApplication?.processIdentifier, error)
            guard error == nil, let pid = runningApplication?.processIdentifier else { return }
            ensureFrontmost(pid: pid)
        }
    }

    static func ensureFrontmost(
        pid: pid_t,
        delay: TimeInterval = 0.2,
        isFrontmost: (@Sendable () -> Bool)? = nil,
        requestFrontmost: @escaping @Sendable (pid_t) -> Bool = { Self.requestFrontmostViaAccessibility(pid: $0) },
        schedule: @escaping @Sendable (TimeInterval, @escaping @Sendable () -> Void) -> Void = { delay, work in
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
    ) {
        let targetIsFrontmost: @Sendable () -> Bool = isFrontmost ?? {
            NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
        }
        schedule(delay) {
            guard !targetIsFrontmost() else { return }
            _ = requestFrontmost(pid)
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
