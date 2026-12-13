import AppKit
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
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.createsNewApplicationInstance = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { runningApplication, error in
            completion(runningApplication?.processIdentifier, error)
        }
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
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.createsNewApplicationInstance = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { runningApplication, error in
            completion(runningApplication?.processIdentifier, error)
        }
    }
}
