import AppKit
import Testing
@testable import RemoteBuddy

@MainActor
struct HIDCompatibleShortcutSessionTests {
    private let shortcut = CustomKeyboardShortcut(keyCode: 38, modifierFlags: [.control], keyLabel: "J")
    private let leftControl = ShortcutEventSequence.modifierFlags(for: 59)

    @Test func standardShortcutFlushesHIDBeforeSamplingStaleFlags() {
        let session = HIDCompatibleShortcutSession()
        var keys: [Int64] = []
        var observed: CGEventFlags = []
        var copyFlags: CGEventFlags = []
        let capture: (CGEvent) -> Bool = { event in
            let key = event.getIntegerValueField(.keyboardEventKeycode)
            keys.append(key)
            if key == 8 { copyFlags = event.flags }
            return true
        }
        #expect(KeyboardInjector.send(.customShortcut, shortcut: shortcut, shortcutDeliveryMode: .hidCompatible,
            accessibilityTrusted: { true }, secureInputEnabled: { false }, shortcutEventPoster: { _ in false },
            hidShortcutSession: session, hidShortcutEventPoster: capture, shortcutHardwareFlags: { observed }))
        #expect(session.hasPendingRelease)
        observed = leftControl
        #expect(KeyboardInjector.send(.commandCopy, accessibilityTrusted: { true }, secureInputEnabled: { false },
            shortcutEventPoster: capture, hidShortcutSession: session, shortcutHardwareFlags: { observed }))
        #expect(keys == [59, 38, 38, 59, 55, 8, 8, 55])
        #expect(copyFlags.contains(.maskCommand))
        #expect(!copyFlags.contains(.maskControl))
        #expect(!session.hasPendingRelease)
    }

    @Test func scheduledReleaseAndBasicKeyBothFinishTheChord() {
        let session = HIDCompatibleShortcutSession()
        var release: (() -> Void)?
        var keys: [Int64] = []
        for waitForRelease in [true, false] {
            session.send(keyCode: 38, modifiers: leftControl, hardwareFlags: { [] }, eventPoster: {
                keys.append($0.getIntegerValueField(.keyboardEventKeycode))
                return true
            }, holdScheduler: { _, callback in
                release = callback
                return ScheduledOperation {}
            })
            if waitForRelease { release?() }
            #expect(KeyboardInjector.send(.escape, accessibilityTrusted: { true }, secureInputEnabled: { false },
                keyPoster: { code, _ in keys.append(Int64(code)) }, hidShortcutSession: session))
            release?()
            #expect(keys == [59, 38, 38, 59, 53])
            keys.removeAll()
        }
    }

    @Test func confirmedReleasePreservesNewPhysicalControlPress() {
        let session = HIDCompatibleShortcutSession()
        var keys: [Int64] = []
        var observed: CGEventFlags = []
        var now = 1.0
        func send() {
            session.send(keyCode: 38, modifiers: leftControl, hardwareFlags: { observed }, eventPoster: {
                keys.append($0.getIntegerValueField(.keyboardEventKeycode))
                return true
            }, holdDuration: 0, uptime: { now })
        }
        send()
        #expect(keys == [59, 38, 38, 59])
        keys.removeAll()
        observed = leftControl
        now += 0.1
        send()
        #expect(keys == [38, 38])
    }

    @Test func preemptionAndShutdownReleaseEachChordOnce() {
        let session = HIDCompatibleShortcutSession()
        var callbacks: [() -> Void] = []
        var keys: [Int64] = []
        for key: CGKeyCode in [38, 40] {
            session.send(keyCode: key, modifiers: leftControl, hardwareFlags: { [] }, eventPoster: {
                keys.append($0.getIntegerValueField(.keyboardEventKeycode))
                return true
            }, holdScheduler: { delay, release in
                #expect(delay == 0.09)
                callbacks.append(release)
                return ScheduledOperation {}
            })
        }
        callbacks.first?()
        #expect(session.hasPendingRelease)
        session.flushPendingReleaseIfNeeded()
        callbacks.last?()
        session.flushPendingReleaseIfNeeded()
        #expect(keys == [59, 38, 38, 59, 59, 40, 40, 59])
        #expect(!session.hasPendingRelease)
    }

    @Test(arguments: ButtonTrigger.allCases)
    func deliveryModeRoundTripsWithApplicationOverride(trigger: ButtonTrigger) {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let id = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
        settings.selectRemoteProfile(id)
        let hid = ConfiguredButtonAction(action: .customShortcut, shortcut: shortcut, shortcutDeliveryMode: .hidCompatible)
        let standard = ConfiguredButtonAction(action: .customShortcut, shortcut: shortcut)
        settings.setBaseBinding(hid, for: .mute, trigger: trigger, profileID: id)
        settings.setApplicationScopedAction(standard, bundleID: "test.app", button: .mute, trigger: trigger)
        let restored = AppSettings(defaults: defaults)
        #expect(restored.configuredAction(for: .mute, trigger: trigger, profileID: id) == hid)
        #expect(restored.applicationScopedAction(bundleID: "test.app", button: .mute, trigger: trigger) == standard)
    }

    @Test func staleRecoveryCannotReleaseANewChord() throws {
        let session = HIDCompatibleShortcutSession()
        var retry: (() -> Void)?
        var releases = 0
        session.send(keyCode: 38, modifiers: leftControl, hardwareFlags: { [] }, eventPoster: { event in
            if event.type == .flagsChanged && event.flags.isEmpty {
                releases += 1
                return false
            }
            return true
        }, holdDuration: 0, recoveryScheduler: { _, callback in
            retry = callback
            return ScheduledOperation {}
        }, uptime: { 1 })
        let lateCallback = try #require(retry)
        #expect(releases == 2)
        let staleFlags = leftControl
        session.send(keyCode: 40, modifiers: leftControl, hardwareFlags: { staleFlags },
                     eventPoster: { _ in true }, uptime: { 2 })
        #expect(session.activeOwnedModifiers == leftControl)
        lateCallback()
        #expect(releases == 2)
        #expect(session.hasPendingRelease)
        session.flushPendingReleaseIfNeeded()
    }

    @Test func scrollAndFocusShortcutIgnoreReleasedControl() throws {
        let session = HIDCompatibleShortcutSession()
        let control = leftControl
        var observed: CGEventFlags = []
        session.send(keyCode: 38, modifiers: control, hardwareFlags: { observed }, eventPoster: { _ in true })
        observed = control
        session.flushPendingReleaseIfNeeded()
        var scrollFlags: CGEventFlags?
        KeyboardInjector.postScrollWheel(lines: 1, session: session, hardwareFlags: { observed }) {
            scrollFlags = $0.flags
        }
        #expect(try #require(scrollFlags).isEmpty)
        var events: [CGEvent] = []
        KeyboardInjector.postKey(code: 8, flags: .maskCommand, session: session,
                                 hardwareFlags: { observed }, eventPoster: { _, event in events.append(event) })
        #expect(events.count == 4)
        #expect(events.allSatisfy { !$0.flags.contains(.maskControl) })
        #expect(events.contains { $0.type == .keyDown && $0.flags.contains(.maskCommand) })
    }

    @Test(arguments: ButtonTrigger.allCases)
    func unsupportedKeysDropHIDModeOnEditAndReload(trigger: ButtonTrigger) throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let id = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
        settings.selectRemoteProfile(id)
        for key in [CustomKeyboardShortcut(keyCode: 38, modifierFlags: [], keyLabel: "J"),
                    CustomKeyboardShortcut(keyCode: 59, modifierFlags: [.control], keyLabel: "Ctrl")] {
            let hid = ConfiguredButtonAction(action: .customShortcut, shortcut: shortcut, shortcutDeliveryMode: .hidCompatible)
            settings.setBaseBinding(hid, for: .mute, trigger: trigger, profileID: id)
            settings.setShortcut(key, for: .mute, trigger: trigger)
            #expect(settings.configuredAction(for: .mute, trigger: trigger).shortcutDeliveryMode == nil)
            var invalid = hid
            invalid.shortcut = key
            let data = try JSONEncoder().encode(invalid)
            let decoded = try JSONDecoder().decode(ConfiguredButtonAction.self, from: data)
            #expect(decoded.shortcutDeliveryMode == nil)
            settings.setBaseBinding(invalid, for: .mute, trigger: trigger, profileID: id)
            settings.setApplicationScopedAction(invalid, bundleID: "test.app", button: .home, trigger: trigger)
            let restored = AppSettings(defaults: defaults)
            #expect(restored.configuredAction(for: .mute, trigger: trigger).shortcutDeliveryMode == nil)
            let override = restored.applicationScopedAction(bundleID: "test.app", button: .home, trigger: trigger)
            #expect(override.shortcut == key)
            #expect(override.shortcutDeliveryMode == nil)
        }
    }

    @Test(arguments: [ShortcutDeliveryMode.standard, .hidCompatible])
    func injectorLogsWhyThePreviousChordEnded(mode: ShortcutDeliveryMode) {
        let session = HIDCompatibleShortcutSession()
        var completions: [String] = []
        session.send(keyCode: 40, modifiers: leftControl, hardwareFlags: { [] }, eventPoster: { _ in true },
                     logger: { if $0.contains("phase=completed") { completions.append($0) } })
        #expect(KeyboardInjector.send(.customShortcut, shortcut: shortcut, shortcutDeliveryMode: mode,
            accessibilityTrusted: { true }, secureInputEnabled: { false }, shortcutEventPoster: { _ in true },
            hidShortcutSession: session, hidShortcutEventPoster: { _ in true }, shortcutHardwareFlags: { [] }))
        session.flushPendingReleaseIfNeeded()
        let reason = mode == .hidCompatible ? "preempted" : "flushed"
        #expect(completions.count == 1)
        #expect(completions.first?.contains("reason=\(reason) ") == true)
    }
}
