import Foundation
import Testing
@testable import RemoteBuddy

@Suite("G9N9N 0110 padded input")
@MainActor
struct G9N9NPaddedTests {
    typealias Log = BTLEServerReportLog
    private nonisolated static let buttonsByIndex: [UInt8: RemoteButton] = [
        1: .power, 3: .up, 4: .down, 5: .left, 6: .right, 7: .ok, 8: .mute,
        10: .home, 11: .back, 12: .volumeUp, 13: .volumeDown, 14: .youtube, 15: .netflix, 17: .input
    ]
    let id = UUID()
    let other = UUID()

    private func padded(_ value: UInt8) -> Data { Data([value, 0, 0, 0, 0, 0, 0, 0]) }
    private func report(_ value: UInt8, _ t: Double) -> Log.Line {
        .report(.init(reportID: 1, data: padded(value)), timestamp: t)
    }

    @Test func preciselyFourteenKeysPlusRelease() {
        for b in UInt8.min...UInt8.max {
            let data = G9N9NProtocol.unpadBluetoothLogReport(reportID: 1, data: padded(b))
            if let button = Self.buttonsByIndex[b] {
                #expect(data == Data([b, 0]))
                let usages = G9N9NProtocol.usages(reportID: 1, data: data ?? Data(),
                    descriptor: G9N9NProtocol.indexedConsumerDescriptor, payloadOnly: true, model: .chromecastVoiceRemote)
                #expect(usages == [button.hidUsage])
            } else if b == 0 {
                #expect(data == Data([0, 0]))
            } else {
                #expect(data == nil)
            }
        }
        for i in 1..<8 {
            var d = padded(7)
            d[i] = 1
            #expect(G9N9NProtocol.unpadBluetoothLogReport(reportID: 1, data: d) == nil)
        }
        for size in 0...16 where size != 8 {
            #expect(G9N9NProtocol.unpadBluetoothLogReport(reportID: 1, data: Data(repeating: 0, count: size)) == nil)
        }
        #expect(G9N9NProtocol.unpadBluetoothLogReport(reportID: 2, data: padded(3)) == nil)
    }

    @Test func requiresTargetDispatchForBothEdges() {
        var a = Log.Attributor()
        a.paddedPeripherals = [id]
        #expect(a.accept(report(12, 1), peripherals: [id]) == nil)
        _ = a.accept(.indication(peripheral: other, timestamp: 2), peripherals: [id])
        #expect(a.accept(report(12, 2.001), peripherals: [id]) == nil)
        _ = a.accept(.indication(peripheral: id, timestamp: 3), peripherals: [id])
        _ = a.accept(.indication(peripheral: other, timestamp: 3.01), peripherals: [id])
        #expect(a.accept(report(12, 3.02), peripherals: [id]) == nil)
        _ = a.accept(.indication(peripheral: id, timestamp: 4), peripherals: [id])
        #expect(a.accept(report(12, 4.101), peripherals: [id]) == nil)
        _ = a.accept(.indication(peripheral: id, timestamp: 5), peripherals: [id])
        #expect(a.accept(report(12, 5.001), peripherals: [id]) == .report(.init(peripheral: id, reportID: 1, data: padded(12))))
        #expect(a.accept(.report(.init(reportID: 1, data: Data([0])), timestamp: 5.21), peripherals: [id]) == nil)
        #expect(a.accept(report(0, 5.45), peripherals: [id]) == .report(.init(
            peripheral: id, reportID: 1, data: padded(0), isAmbiguousReleaseCancellation: true
        )))
        #expect(a.accept(report(0, 5.46), peripherals: [id]) == nil)
        _ = a.accept(.indication(peripheral: id, timestamp: 6), peripherals: [id])
        #expect(a.accept(report(0, 6.001), peripherals: [id]) == .report(.init(peripheral: id, reportID: 1, data: padded(0))))
    }

    @Test func rejectedPaddedPressCannotReplaceShortHold() {
        var a = Log.Attributor()
        func submit(_ data: Data, at time: Double) -> Log.AttributedEvent? {
            _ = a.accept(.indication(peripheral: id, timestamp: time), peripherals: [id])
            return a.accept(.report(.init(reportID: 1, data: data), timestamp: time + 0.001), peripherals: [id])
        }
        let down = submit(Data([7]), at: 1)
        #expect(down != nil)
        let unsupported = submit(padded(12), at: 1.15)
        #expect(unsupported == nil)
        let up = submit(Data([0]), at: 1.3)
        #expect(up == .report(.init(peripheral: id, reportID: 1, data: Data([0]))))
    }

    @Test func releaseCannotCrossFormatsOrAmbiguousDevices() {
        var attribution = Log.Attributor()
        attribution.paddedPeripherals = [id]
        let shortRelease = Log.Line.report(.init(reportID: 1, data: Data([0, 0])), timestamp: 1.21)
        _ = attribution.accept(.indication(peripheral: id, timestamp: 1), peripherals: [id])
        #expect(attribution.accept(report(7, 1.01), peripherals: [id]) != nil)
        _ = attribution.accept(.indication(peripheral: id, timestamp: 1.2), peripherals: [id])
        #expect(attribution.accept(shortRelease, peripherals: [id]) == nil)
        _ = attribution.accept(.indication(peripheral: id, timestamp: 1.4), peripherals: [id])
        _ = attribution.accept(.indication(peripheral: other, timestamp: 1.41), peripherals: [id])
        #expect(attribution.accept(report(0, 1.42), peripherals: [id]) == .report(.init(
            peripheral: id, reportID: 1, data: padded(0), isAmbiguousReleaseCancellation: true
        )))
    }

    @Test func onlySelectedUnboundChromecastCanStartRecoveryAfterSetup() throws {
        let settings = makeProfile()
        let profile = try #require(settings.selectedRemoteProfile)
        func targets(_ candidate: RemoteDeviceProfile, selected: UUID?) -> Set<UUID> {
            BridgeAppModel.btleLogRecoveryTargetPeripherals(
                profiles: [candidate], isOnboardingComplete: true,
                onboardingControlSource: .chromecastRemote, selectedProfileID: selected
            )
        }
        #expect(targets(profile, selected: profile.id) == [id])
        #expect(targets(profile, selected: other).isEmpty)
        #expect(targets(profile, selected: nil).isEmpty)
        var candidate = profile
        candidate.hidFingerprint = "native"
        #expect(targets(candidate, selected: profile.id).isEmpty)
        candidate = profile
        candidate.compatibleHIDBinding = .init(identity: .chromecast, fingerprint: "manual")
        #expect(targets(candidate, selected: profile.id).isEmpty)
        candidate = profile
        candidate.model = .googleStreamerVoiceRemote
        #expect(targets(candidate, selected: profile.id).isEmpty)
        candidate = profile
        candidate.hidInputMode = .full
        #expect(targets(candidate, selected: profile.id).isEmpty)
    }

    private func makeProfile() -> AppSettings {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let profileID = settings.registerBluetoothRemote(identifier: id, model: .chromecastVoiceRemote)
        settings.selectRemoteProfile(profileID)
        settings.completeOnboarding()
        settings.frontmostApplicationBundleIdentifier = { nil }
        settings.setBaseBinding(.init(action: .space, shortcut: nil), for: .ok, trigger: .singleClick, profileID: profileID)
        return settings
    }

    @Test func optInAndPermissionsGateCompletedProfile() throws {
        let settings = makeProfile()
        let profileID = try #require(settings.selectedRemoteProfileID)
        var granted = false
        let model = BridgeAppModel(settings: settings, initialAudioDevices: [],
            permissionSnapshotProvider: { HIDPermissionSnapshot(inputMonitoringGranted: granted, accessibilityGranted: true) })
        model.started = true
        defer {
            model.started = false
            model.stopBTLEServerLogSource(clearingRedactedObservation: true)
        }
        model.btleServerReportLogSourceFactory = { ids, _, _, _ in
            BTLEServerReportLogSource(peripherals: ids, diagnosticLogger: { _ in }, onReport: { _ in },
                makeProcess: {
                    let p = Process()
                    p.executableURL = URL(fileURLWithPath: "/usr/bin/true")
                    return p
                }, maxConsecutiveQuickFailures: 1)
        }
        model.bluetoothLoggingProfileStatus = .installed
        settings.g9n9nBluetoothLogRecoveryEnabled = true
        model.synchronizeBTLEServerLogSource()
        #expect(model.btleServerReportLogSource == nil)
        granted = true
        settings.g9n9nBluetoothLogRecoveryEnabled = false
        model.synchronizeBTLEServerLogSource()
        #expect(model.btleServerReportLogSource == nil)
        settings.g9n9nBluetoothLogRecoveryEnabled = true
        model.bluetoothLoggingProfileStatus = .unknown
        model.synchronizeBTLEServerLogSource()
        #expect(model.btleServerReportLogSource == nil)
        model.bluetoothLoggingProfileStatus = .installed
        model.synchronizeBTLEServerLogSource()
        #expect(model.btleLogMonitors[profileID] != nil)
        #expect(settings.hidInputMode(for: profileID) == .full)

        let secondary = settings.registerBluetoothRemote(identifier: other, model: .googleStreamerVoiceRemote)
        model.selectRemoteProfile(secondary)
        #expect(model.btleLogMonitors[profileID] == nil)
        #expect(model.btleServerReportLogSource == nil)
        model.selectRemoteProfileAutomatically(profileID)
        #expect(model.btleLogMonitors[profileID] != nil)
        #expect(model.btleServerReportLogSource != nil)

        var actions = [ButtonAction]()
        let monitor = HIDRemoteMonitor(settings: settings, enabledFamilies: .allSupported,
            profileID: profileID, targetFingerprint: nil, runtimePermissions: { true },
            nativeSuppressionAvailable: { true }, actionPerformer: { _, _, config in
                actions.append(config.action)
                return true
            }, diagnosticLogger: { _ in })
        monitor.onObservedButtonReport = { p, _ in _ = settings.recordBluetoothLogRecoveryIntegration(for: p) }
        model.btleLogMonitors[profileID] = monitor
        monitor.handleBluetoothOnlyBTLEServerLogReport(reportID: 1, data: padded(3), model: .googleStreamerVoiceRemote)
        model.handleAttributedBTLEServerReport(.init(peripheral: other, reportID: 1, data: padded(3)))
        #expect(actions.isEmpty && monitor.activeUsages.isEmpty)
        func submit(_ index: UInt8) {
            model.handleAttributedBTLEServerReport(.init(peripheral: id, reportID: 1, data: padded(index)))
        }
        submit(0)
        submit(9)
        #expect(settings.selectedRemoteProfile?.hidInputMode == nil)
        submit(7)
        #expect(monitor.activeUsages == [RemoteButton.ok.hidUsage])
        #expect(settings.hidInputMode(for: profileID) == .bluetoothLogRecovery)
        submit(7)
        submit(9)
        #expect(actions.isEmpty)
        submit(0)
        submit(0)
        #expect(actions == [.space])
        submit(3)
        submit(0)
        #expect(actions == [.space, .arrowUp])
        #expect(monitor.activeUsages.isEmpty)
        model.setG9N9NBluetoothLogRecoveryEnabled(false)
        submit(3)
        #expect(actions == [.space, .arrowUp])
        #expect(model.btleLogMonitors.isEmpty)
    }
}

extension G9N9NPaddedTests {
    // All three bindings are set simultaneously, on the same key, on a completed profile.
    // Route through the actual log parser and app router. Replace only time and OS output.
    @Test(arguments: G9N9NPaddedTests.buttonsByIndex.keys.sorted())
    func paddedClickDoubleAndLongPress(index: UInt8) throws {
        let button = try #require(Self.buttonsByIndex[index])
        let settings = makeProfile()
        settings.g9n9nBluetoothLogRecoveryEnabled = true
        let profile = try #require(settings.selectedRemoteProfileID)
        for (trigger, action) in [(ButtonTrigger.singleClick, ButtonAction.space),
                                  (.doubleClick, .escape), (.longPress, .returnKey)] {
            settings.setBaseBinding(.init(action: action, shortcut: nil), for: button, trigger: trigger, profileID: profile)
        }
        let clock = ControlledTestScheduler()
        var triggers = [ButtonTrigger]()
        var actions = [ButtonAction]()
        let model = BridgeAppModel(settings: settings, initialAudioDevices: [],
            permissionSnapshotProvider: { HIDPermissionSnapshot(inputMonitoringGranted: true, accessibilityGranted: true) })
        model.started = true
        model.bluetoothLoggingProfileStatus = .installed
        // Inert source: no process or Bluetooth session is started.
        model.btleServerReportLogSource = BTLEServerReportLogSource(peripherals: [id],
            diagnosticLogger: { _ in }, onReport: { _ in })
        let monitor = HIDRemoteMonitor(settings: settings, enabledFamilies: .allSupported,
            profileID: profile, targetFingerprint: nil, scheduler: clock, runtimePermissions: { true },
            nativeSuppressionAvailable: { true }, actionPerformer: { actual, trigger, config in
                #expect(actual == button)
                triggers.append(trigger)
                actions.append(config.action)
                return true
            }, frontmostBundleIdentifier: { nil }, diagnosticLogger: { _ in })
        monitor.onObservedButtonReport = { p, _ in _ = settings.recordBluetoothLogRecoveryIntegration(for: p) }
        model.btleLogMonitors[profile] = monitor
        defer {
            model.started = false
            model.stopBTLEServerLogSource(clearingRedactedObservation: true)
        }
        var attributor = Log.Attributor()
        attributor.paddedPeripherals = [id]
        func send(_ pressed: Bool, at ms: UInt64) throws {
            clock.advance(to: ms)
            let time = Double(ms) / 1000
            let dispatch = try #require(Log.parse(message: "Dispatching GATT notification for device \"\(id.uuidString)\" to session \"com.apple.BTLEServer-central-1\"", timestamp: time))
            let code = String(format: "%02x", pressed ? index : 0)
            let report = try #require(Log.parse(message: "Updated input report for ID #1: {length = 8, bytes = 0x\(code)00000000000000}", timestamp: time + 0.00035))
            _ = attributor.accept(dispatch, peripherals: [id])
            guard case let .report(event) = attributor.accept(report, peripherals: [id]) else {
                Issue.record("Missing attributed report")
                return
            }
            model.handleAttributedBTLEServerReport(event)
        }
        // One click waits for the double-click window.
        try send(true, at: 0)
        try send(false, at: 85)
        clock.advance(to: 85 + HIDRemoteTiming.doubleClickMilliseconds - 1)
        #expect(triggers.isEmpty)
        clock.advance(to: 85 + HIDRemoteTiming.doubleClickMilliseconds)
        #expect(triggers == [.singleClick])
        #expect(actions == [.space])
        // Two taps separated by 95 ms, with a duplicate down report.
        try send(true, at: 1000)
        try send(false, at: 1070)
        try send(true, at: 1165)
        try send(true, at: 1180)
        try send(false, at: 1240)
        clock.advance(to: 1900)
        #expect(triggers == [.singleClick, .doubleClick])
        #expect(actions == [.space, .escape])
        // Long press fires while held. Duplicate frames and release produce no extra action.
        try send(true, at: 2000)
        try send(true, at: 2210)
        clock.advance(to: 2000 + HIDRemoteTiming.longPressMilliseconds - 1)
        #expect(triggers.count == 2)
        clock.advance(to: 2000 + HIDRemoteTiming.longPressMilliseconds)
        #expect(triggers == [.singleClick, .doubleClick, .longPress])
        try send(true, at: 2700)
        try send(false, at: 3020)
        try send(false, at: 3030)
        clock.advance(to: 12_000)
        #expect(triggers == [.singleClick, .doubleClick, .longPress])
        #expect(actions == [.space, .escape, .returnKey])
        #expect(monitor.activeUsages.isEmpty)
        #expect(!monitor.gestureRecognizer.isTracking(button))

        // A missing release dispatch must never turn a tap into a long press.
        try send(true, at: 13_000)
        clock.advance(to: 13_085)
        let release = attributor.accept(report(0, 13.085), peripherals: [id])
        guard case let .report(cancel) = release else {
            Issue.record("Expected cancellation")
            return
        }
        #expect(cancel.isAmbiguousReleaseCancellation)
        model.handleAttributedBTLEServerReport(cancel)
        #expect(monitor.activeUsages.isEmpty)
        #expect(!monitor.gestureRecognizer.isTracking(button))
        clock.advance(to: 13_600)
        #expect(triggers == [.singleClick, .doubleClick, .longPress])
    }

    @Test func connectionSettingsBluetoothLogCardVisibilityMatchesEligibility() throws {
        let settings = makeProfile()
        let unbound = try #require(settings.selectedRemoteProfile)
        #expect(SettingsView.showsBluetoothLogRecoverySection(profiles: [unbound], selectedProfileID: unbound.id, recoveryEnabled: false))

        #expect(!SettingsView.showsBluetoothLogRecoverySection(
            profiles: [unbound], selectedProfileID: other, recoveryEnabled: false
        ))
        #expect(SettingsView.showsBluetoothLogRecoverySection(
            profiles: [unbound], selectedProfileID: other, recoveryEnabled: true
        ))

        var manualCompatible = unbound
        manualCompatible.compatibleHIDBinding = .init(identity: .chromecast, fingerprint: "manual")
        #expect(!SettingsView.showsBluetoothLogRecoverySection(profiles: [manualCompatible], selectedProfileID: unbound.id, recoveryEnabled: false))
        #expect(SettingsView.showsBluetoothLogRecoverySection(profiles: [manualCompatible], selectedProfileID: unbound.id, recoveryEnabled: true))

        var nativeBound = unbound
        nativeBound.hidFingerprint = "native"
        #expect(!SettingsView.showsBluetoothLogRecoverySection(profiles: [nativeBound], selectedProfileID: unbound.id, recoveryEnabled: false))
        #expect(SettingsView.showsBluetoothLogRecoverySection(profiles: [nativeBound], selectedProfileID: unbound.id, recoveryEnabled: true))

        // A remote previously confirmed in Bluetooth log recovery stays visible after toggling off.
        var confirmedRecovery = nativeBound
        confirmedRecovery.hidInputMode = .bluetoothLogRecovery
        #expect(SettingsView.showsBluetoothLogRecoverySection(profiles: [confirmedRecovery], selectedProfileID: unbound.id, recoveryEnabled: false))

        var xiaomi = unbound
        xiaomi.model = .rc003
        #expect(!SettingsView.showsBluetoothLogRecoverySection(profiles: [xiaomi], selectedProfileID: unbound.id, recoveryEnabled: true))
    }
}
