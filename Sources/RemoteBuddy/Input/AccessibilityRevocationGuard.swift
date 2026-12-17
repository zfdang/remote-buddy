import ApplicationServices
import Foundation

/// Immediately releases all active `.defaultTap` CGEventTap ports when macOS posts
/// `com.apple.accessibility.api` (Accessibility TCC change) or before opening
/// System Settings → Accessibility.
///
/// On macOS 15, deleting an app's Accessibility entry while it holds an active
/// `.defaultTap` leaves WindowServer rejecting `kTCCServicePostEvent` on every
/// subsequent trackpad/keyboard event and freezing system input until the Mach port
/// is invalidated. `AXIsProcessTrusted()` and `CGPreflightPostEventAccess()` can
/// also keep returning cached `true` after revocation, so tap creation and recovery
/// additionally verify live AX API availability.
final class AccessibilityRevocationGuard: NSObject, @unchecked Sendable {
    static let accessibilityAPINotificationName = Notification.Name("com.apple.accessibility.api")
    static let shared = AccessibilityRevocationGuard()

    private let lock = NSLock()
    private var tapReleaseHandlers: [UUID: (String) -> Void] = [:]
    private var accessibilityChangeHandlers: [UUID: (String) -> Void] = [:]
    private let notificationCenter: DistributedNotificationCenter?

    init(
        notificationCenter: DistributedNotificationCenter? = nil,
        observeSystemNotifications: Bool = !AppLogger.isTestProcess()
    ) {
        if let notificationCenter {
            self.notificationCenter = notificationCenter
        } else if observeSystemNotifications {
            self.notificationCenter = .default()
        } else {
            self.notificationCenter = nil
        }
        super.init()

        if let center = self.notificationCenter {
            center.addObserver(
                self,
                selector: #selector(didReceiveAccessibilityNotification(_:)),
                name: Self.accessibilityAPINotificationName,
                object: nil,
                suspensionBehavior: .deliverImmediately
            )
        }
    }

    deinit {
        notificationCenter?.removeObserver(self)
    }

    /// Live AX probe that bypasses `AXIsProcessTrusted()` / `CGPreflightPostEventAccess()`
    /// process-lifetime caching after macOS 15 Accessibility revocation.
    ///
    /// Checks `!= .apiDisabled` rather than `== .success` because macOS can legitimately
    /// return `.noValue` / `.cannotComplete` (e.g., on the desktop or during Mission Control)
    /// while Accessibility is still granted, whereas `.apiDisabled` specifically indicates
    /// the calling process lacks Accessibility authorization.
    static func isAccessibilityAPIEnabled() -> Bool {
        if AppLogger.isTestProcess() {
            return true
        }
        AccessibilityMessaging.prepareQueries()
        var focused: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(
            AXUIElementCreateSystemWide(),
            kAXFocusedApplicationAttribute as CFString,
            &focused
        )
        return status != .apiDisabled
    }

    /// Combines the fast `AXIsProcessTrusted()` pre-check (short-circuiting when never granted)
    /// with the live `isAccessibilityAPIEnabled()` probe (catching macOS 15 stale cached `true`
    /// after runtime revocation).
    static func isAccessibilityTrustedUncached() -> Bool {
        KeyboardInjector.isAccessibilityTrusted && isAccessibilityAPIEnabled()
    }

    @discardableResult
    func registerTapReleaseHandler(_ handler: @escaping (String) -> Void) -> UUID {
        let token = UUID()
        lock.lock()
        tapReleaseHandlers[token] = handler
        lock.unlock()
        return token
    }

    func unregisterTapReleaseHandler(_ token: UUID?) {
        guard let token else { return }
        lock.lock()
        tapReleaseHandlers.removeValue(forKey: token)
        lock.unlock()
    }

    @discardableResult
    func registerAccessibilityChangeHandler(_ handler: @escaping (String) -> Void) -> UUID {
        let token = UUID()
        lock.lock()
        accessibilityChangeHandlers[token] = handler
        lock.unlock()
        return token
    }

    func unregisterAccessibilityChangeHandler(_ token: UUID?) {
        guard let token else { return }
        lock.lock()
        accessibilityChangeHandlers.removeValue(forKey: token)
        lock.unlock()
    }

    func releaseAllActiveTaps(reason: String) {
        lock.lock()
        let handlers = Array(tapReleaseHandlers.values)
        lock.unlock()
        guard !handlers.isEmpty else { return }
        AppLogger.shared.write("EVENT TAP GUARD release_all count=\(handlers.count) reason=\(reason)")
        for handler in handlers {
            handler(reason)
        }
    }

    func handleAccessibilityChange(reason: String = "accessibility_api_notification") {
        releaseAllActiveTaps(reason: reason)
        lock.lock()
        let changeHandlers = Array(accessibilityChangeHandlers.values)
        lock.unlock()
        for handler in changeHandlers {
            handler(reason)
        }
    }

    @objc private func didReceiveAccessibilityNotification(_ notification: Notification) {
        handleAccessibilityChange(reason: "accessibility_api_notification")
    }
}
