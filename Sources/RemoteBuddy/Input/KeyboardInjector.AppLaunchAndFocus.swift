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

    @discardableResult
    static func focusFrontmostComposer(completion: @escaping @Sendable (Bool) -> Void) -> Bool {
        guard isAccessibilityTrusted,
              let application = NSWorkspace.shared.frontmostApplication
        else { return false }
        let requestID = frontmostFocusRequests.begin()
        scheduleAccessibilityComposerFocus(
            bundleIdentifier: application.bundleIdentifier ?? "unknown",
            processIdentifier: application.processIdentifier,
            requestID: requestID,
            requestGate: frontmostFocusRequests,
            attempt: 0,
            completion: completion
        )
        return true
    }

    private static func scheduleAccessibilityComposerFocus(
        bundleIdentifier: String,
        processIdentifier: pid_t,
        requestID: UInt64,
        requestGate: ApplicationFocusRequestGate,
        attempt: Int,
        completion: (@Sendable (Bool) -> Void)? = nil
    ) {
        let delay: DispatchTimeInterval = attempt == 0
            ? .milliseconds(0)
            : .milliseconds(composerFocusRetryMilliseconds)
        focusQueue.asyncAfter(deadline: .now() + delay) {
            guard requestGate.isCurrent(requestID) else { return }

            if applicationIsFrontmost(processIdentifier), !isAccessibilityTrusted {
                AppLogger.shared.write(
                    "APP FOCUS skipped bundle=\(bundleIdentifier) method=accessibility reason=not_trusted"
                )
                completeComposerFocus(
                    false,
                    requestID: requestID,
                    requestGate: requestGate,
                    completion: completion
                )
                return
            }
            if isAccessibilityTrusted {
                announceManualAccessibility(
                    processIdentifier: processIdentifier,
                    bundleIdentifier: bundleIdentifier,
                    attempt: attempt
                )
            }
            if applicationIsFrontmost(processIdentifier), isAccessibilityTrusted {
                if focusComposer(
                    processIdentifier: processIdentifier,
                    emitDiagnostics: attempt == 0 || attempt + 1 == composerFocusMaximumAttempts
                ) {
                    AppLogger.shared.write(
                        "APP FOCUS succeeded bundle=\(bundleIdentifier) method=accessibility"
                    )
                    completeComposerFocus(
                        true,
                        requestID: requestID,
                        requestGate: requestGate,
                        completion: completion
                    )
                    return
                }
            }
            if attempt == 0,
               usesWeChatComposerFallback(bundleIdentifier: bundleIdentifier),
               applicationIsFrontmost(processIdentifier),
               focusWeChatComposer(processIdentifier: processIdentifier) {
                AppLogger.shared.write(
                    "APP FOCUS succeeded bundle=\(bundleIdentifier) method=wechat_window_click"
                )
                completeComposerFocus(
                    true,
                    requestID: requestID,
                    requestGate: requestGate,
                    completion: completion
                )
                return
            }

            let nextAttempt = attempt + 1
            if nextAttempt < composerFocusMaximumAttempts {
                scheduleAccessibilityComposerFocus(
                    bundleIdentifier: bundleIdentifier,
                    processIdentifier: processIdentifier,
                    requestID: requestID,
                    requestGate: requestGate,
                    attempt: nextAttempt,
                    completion: completion
                )
            } else if requestGate.isCurrent(requestID) {
                AppLogger.shared.write(
                    "APP FOCUS failed bundle=\(bundleIdentifier) method=accessibility reason=composer_not_found"
                )
                completeComposerFocus(
                    false,
                    requestID: requestID,
                    requestGate: requestGate,
                    completion: completion
                )
            }
        }
    }

    private static func completeComposerFocus(
        _ focused: Bool,
        requestID: UInt64,
        requestGate: ApplicationFocusRequestGate,
        completion: (@Sendable (Bool) -> Void)?
    ) {
        guard let completion else { return }
        DispatchQueue.main.async {
            guard requestGate.isCurrent(requestID) else { return }
            completion(focused)
        }
    }
}
