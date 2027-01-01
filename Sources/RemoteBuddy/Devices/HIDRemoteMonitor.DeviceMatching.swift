import AppKit
import Foundation
import IOKit.hid

extension HIDRemoteMonitor {
    func deviceDidMatch(result: IOReturn, device: IOHIDDevice) {
        guard result == kIOReturnSuccess else {
            diagnosticLogger("HID DEVICE rejected reason=match_error result=\(result)")
            updateStatus(LocalizedMessage("button_mapping.error.device_open_failed"))
            return
        }
        // HID may become visible after BLE readiness. Retry association outside the
        // matching callback because learning can restart the manager.
        DispatchQueue.main.async { [weak self] in self?.onCandidateAvailable?() }
        guard !isWaitingForMatchingServices else { return }
        let entryID = Self.registryEntryID(for: device)
        guard entryID == 0 || !failedActivationEntryIDs.contains(entryID) else {
            diagnosticLogger("HID DEVICE rejected reason=previously_failed entry_id=\(String(format: "0x%llx", entryID))")
            return
        }
        let deviceMetadata = metadata(for: device)
        guard let resolvedFamily = resolvedReportFamily(for: device, metadata: deviceMetadata) else { return }
        currentReportFamily = resolvedFamily.family
        currentReportGoogleModel = resolvedFamily.googleModel
        guard currentReportFamily == .googleATVV || Self.isLocationAllowed(
            locationID: deviceMetadata.locationID,
            allowedLocationIDs: allowedLocationIDs
        ) else {
            diagnosticLogger("HID DEVICE rejected reason=unsafe_location")
            return
        }
        switch Self.deviceMatchDecision(
            reportingFingerprint: deviceMetadata.fingerprint,
            activeFingerprint: deviceFingerprint ?? pendingActivateFingerprint,
            targetFingerprint: targetFingerprint,
            excludedFingerprints: excludedFingerprints()
        ) {
        case let .activate(fingerprint):
            _ = activateDevice(device, fingerprint: fingerprint)
        case .probe:
            probeDevice(device)
        case let .rejected(reason):
            diagnosticLogger("HID DEVICE rejected reason=\(reason)")
        }
    }

    private func authorizedCustomIdentity(for device: IOHIDDevice) -> (vendorID: Int, productID: Int) {
        guard let identity = metadata(for: device).identity,
              settings.compatibleHIDBindings.contains(where: { $0.identity == identity })
        else { return (0, 0) }
        return (Int(identity.vendorID), Int(identity.productID))
    }

    func probeDevice(_ device: IOHIDDevice) {
        let entryID = Self.registryEntryID(for: device)
        guard entryID != 0,
              probedHelperSessions[entryID] == nil,
              !probedDevices.contains(where: { CFEqual($0, device) })
        else { return }
        let token = UUID().uuidString
        let customID = authorizedCustomIdentity(for: device)
        probedHelperSessions[entryID] = (device, token)
        helperClient.openInterface(
            entryID: entryID,
            exclusive: false,
            authorizedCustomVendorID: customID.vendorID,
            authorizedCustomProductID: customID.productID,
            sessionToken: token,
            onReport: { [weak self] reportID, data, monotonicNanos in
                guard let self,
                      let session = self.probedHelperSessions[entryID],
                      session.token == token
                else { return }
                self.handleHelperReport(
                    from: session.device,
                    reportID: reportID,
                    data: data,
                    timestampNanoseconds: monotonicNanos
                )
            },
            onDisconnect: { [weak self] in
                guard let self,
                      let session = self.probedHelperSessions[entryID],
                      session.token == token
                else { return }
                self.handleProbeDisconnect(entryID: entryID, device: session.device)
            },
            completion: { [weak self] response, helperFailure in
                guard let self else { return }
                guard self.probedHelperSessions[entryID]?.token == token else {
                    if response?.status == kIOReturnSuccess {
                        self.helperClient.releaseInterface(entryID: entryID, sessionToken: token)
                    }
                    return
                }
                if let helperFailure {
                    self.probedHelperSessions.removeValue(forKey: entryID)
                    self.handleHelperUnavailable(helperFailure, context: "probe")
                    if case .unreachable = helperFailure {
                        self.recordProbeTransientFailure(entryID: entryID)
                    }
                    return
                }
                guard let response else {
                    self.probedHelperSessions.removeValue(forKey: entryID)
                    self.handleHelperUnavailable(.unreachable("missing_open_response"), context: "probe")
                    self.recordProbeTransientFailure(entryID: entryID)
                    return
                }
                guard response.status == kIOReturnSuccess else {
                    self.probedHelperSessions.removeValue(forKey: entryID)
                    if response.status == kIOReturnNotPermitted {
                        self.handleHelperUnavailable(
                            .needsInputMonitoring(bundleVersion: "unknown"),
                            context: "probe"
                        )
                    } else {
                        self.updateDeviceOpenFailureStatus(
                            result: response.status,
                            context: "probe",
                            helperMessage: response.message,
                            daemonAccessRaw: response.listenAccessRaw
                        )
                    }
                    return
                }
                self.recordProbeSuccess(entryID: entryID)
                self.probedDevices.append(device)
                self.diagnosticLogger("HID DEVICE probing mode=helper_monitored")
            }
        )
    }

    private func hidConnectionMetadataSuffix(for device: IOHIDDevice) -> String {
        let deviceMetadata = metadata(for: device)
        let fields = RemoteHIDIdentity.readHardwareInfo(
            from: device,
            metadataIdentity: deviceMetadata.identity,
            reportDescriptor: deviceMetadata.reportDescriptor
        ).logFields
        return fields.isEmpty ? "" : " \(fields)"
    }

    var isAirMouseOutputReady: Bool {
        let snapshot = permissionSnapshot()
        return snapshot.accessibilityGranted && snapshot.postEventAccessGranted
    }

    enum ProbePromotionOutcome {
        case notProbed
        case activatedSynchronously
        case activationInFlight
        case failed
    }

    @discardableResult
    func promoteProbedDevice(_ device: IOHIDDevice, fingerprint: String) -> Bool {
        switch promoteProbedDeviceOutcome(device, fingerprint: fingerprint, discoveryReport: nil) {
        case .activatedSynchronously, .activationInFlight:
            return true
        case .notProbed, .failed:
            return false
        }
    }

    private func promoteProbedDeviceOutcome(
        _ device: IOHIDDevice,
        fingerprint: String,
        discoveryReport: (reportID: UInt32, data: Data, source: String, parsed: ParsedHIDReport)?
    ) -> ProbePromotionOutcome {
        guard let selectedIndex = probedDevices.firstIndex(where: { CFEqual($0, device) }) else {
            return .notProbed
        }
        let selectedDevice = probedDevices[selectedIndex]
        let selectedEntryID = Self.registryEntryID(for: selectedDevice)
        let metadataSuffix = hidConnectionMetadataSuffix(for: selectedDevice)
        let family = resolvedReportFamily(for: selectedDevice, metadata: metadata(for: selectedDevice))?.family ?? .xiaomi
        let outputReady = isAirMouseOutputReady
        if Self.shouldAttemptSeizure(for: family, outputReady: outputReady) {
            for (entryID, session) in probedHelperSessions where entryID != selectedEntryID {
                helperClient.releaseInterface(entryID: entryID, sessionToken: session.token)
                probedHelperSessions.removeValue(forKey: entryID)
            }
            probedDevices.removeAll { !CFEqual($0, selectedDevice) }
            if let discoveryReport {
                pendingDiscoveryPromotion = PendingDiscoveryPromotion(
                    device: selectedDevice,
                    entryID: selectedEntryID,
                    fingerprint: fingerprint,
                    reportID: discoveryReport.reportID,
                    data: discoveryReport.data,
                    source: discoveryReport.source,
                    parsed: discoveryReport.parsed
                )
            }
            let started = activateDevice(selectedDevice, fingerprint: fingerprint)
            if !started {
                pendingDiscoveryPromotion = nil
                return .failed
            }
            return .activationInFlight
        }
        probedDevices.remove(at: selectedIndex)
        for (entryID, session) in probedHelperSessions where entryID != selectedEntryID {
            helperClient.releaseInterface(entryID: entryID, sessionToken: session.token)
        }
        let selectedSession = probedHelperSessions.removeValue(forKey: selectedEntryID)
        probedHelperSessions.removeAll()
        probedDevices.removeAll()
        cachedDeviceMetadata.removeAll()
        activeDevice = selectedDevice
        activeDeviceFamily = family
        activeHelperEntryID = selectedSession == nil ? nil : selectedEntryID
        activeHelperSessionToken = selectedSession?.token
        if let selectedSession {
            let promotedToken = selectedSession.token
            helperClient.updateSessionHandlers(
                entryID: selectedEntryID,
                sessionToken: promotedToken,
                onReport: { [weak self] reportID, data, monotonicNanos in
                    guard let self,
                          self.activeHelperEntryID == selectedEntryID,
                          self.activeHelperSessionToken == promotedToken,
                          let activeDevice = self.activeDevice
                    else { return }
                    self.handleHelperReport(
                        from: activeDevice,
                        reportID: reportID,
                        data: data,
                        timestampNanoseconds: monotonicNanos
                    )
                },
                onDisconnect: { [weak self] in
                    guard let self,
                          self.activeHelperEntryID == selectedEntryID,
                          self.activeHelperSessionToken == promotedToken
                    else { return }
                    self.handleActiveHelperDisconnect()
                }
            )
        }
        resetHelperReconnectState()
        failedActivationEntryIDs.removeAll()
        deviceFingerprint = fingerprint
        deviceAccessMode = .monitored(seizeError: nil)
        updateStatus(LocalizedMessage(
            eventSuppressor.isRunning
                ? "button_mapping.status.connected_fallback"
                : "button_mapping.status.connected_system_actions_may_remain"
        ))
        AppLogger.shared.write("HID CONNECTED mode=probed_helper\(metadataSuffix)")
        onDeviceConnected?(profileID, fingerprint)
        return .activatedSynchronously
    }

    nonisolated static func shouldAttemptSeizure(for family: RemoteProtocolFamily) -> Bool {
        shouldAttemptSeizure(for: family, outputReady: true)
    }

    nonisolated static func shouldAttemptSeizure(
        for family: RemoteProtocolFamily,
        outputReady: Bool
    ) -> Bool {
        if family == .g10sProBT {
            return outputReady && RemoteCatalog.allowsHIDSeizure(for: family)
        }
        return RemoteCatalog.allowsHIDSeizure(for: family)
    }

    private func handleHelperReport(
        from device: IOHIDDevice,
        reportID: UInt32,
        data: Data,
        timestampNanoseconds: UInt64
    ) {
        if activeDeviceFamily == .g10sProBT,
           deviceAccessMode == .seized,
           reportID == G10SProBTProtocol.mouseReportID,
           let mouseReport = G10SProBTProtocol.decodeMouseReport(reportID: reportID, data: data) {
            guard runtimePermissionsAreValid(), isAirMouseOutputReady else {
                diagnosticLogger("HID REPORT rejected reason=runtime_permission_revoked path=air_mouse")
                releaseForRevokedPermissions()
                return
            }
            airMouseForwarder.process(report: mouseReport)
            return
        }
        handleReport(
            from: device,
            reportID: reportID,
            data: data,
            origin: .iohid,
            timestampNanoseconds: timestampNanoseconds,
            path: .device
        )
    }

    static let helperReconnectDelaysMs: [UInt64] = [500, 1_000, 1_500, 2_000, 3_000, 5_000]

    func resetHelperReconnectState() {
        helperReconnectTask?.cancel()
        helperReconnectTask = nil
        helperReconnectAttempts = 0
        pendingProbeRetryEntryIDs.removeAll()
    }

    func recordProbeTransientFailure(entryID: UInt64) {
        if entryID != 0 {
            pendingProbeRetryEntryIDs.insert(entryID)
        }
        scheduleHelperReconnectIfNeeded()
    }

    func recordProbeSuccess(entryID: UInt64) {
        pendingProbeRetryEntryIDs.remove(entryID)
        if pendingProbeRetryEntryIDs.isEmpty {
            resetHelperReconnectState()
        }
    }

    func handleProbeDisconnect(entryID: UInt64, device: IOHIDDevice? = nil) {
        probedHelperSessions.removeValue(forKey: entryID)
        if let device {
            probedDevices.removeAll { CFEqual($0, device) }
        }
        diagnosticLogger("HID DEVICE probe_removed reason=helper_disconnected")
        recordProbeTransientFailure(entryID: entryID)
    }

    func scheduleHelperReconnectIfNeeded() {
        guard manager != nil || helperReconnectHandler != nil,
              activeDevice == nil,
              pendingActivateEntryID == nil,
              helperReconnectTask == nil
        else { return }
        let attemptIndex = helperReconnectAttempts
        guard attemptIndex < Self.helperReconnectDelaysMs.count else {
            AppLogger.shared.write("HID HELPER reconnect_exhausted attempts=\(attemptIndex)")
            return
        }
        let delayMs = Self.helperReconnectDelaysMs[attemptIndex]
        helperReconnectAttempts += 1
        AppLogger.shared.write(
            "HID HELPER reconnect_scheduled attempt=\(helperReconnectAttempts) delay_ms=\(delayMs)"
        )
        helperReconnectTask = scheduler.schedule(
            afterMilliseconds: delayMs,
            repeatingEveryMilliseconds: nil
        ) { [weak self] in
            guard let self else { return }
            self.helperReconnectTask = nil
            if let handler = self.helperReconnectHandler {
                handler()
            } else {
                self.rebindMatchedDevicesAfterHelperDisconnect()
            }
        }
    }

    private func rebindMatchedDevicesAfterHelperDisconnect() {
        guard let manager, activeDevice == nil, pendingActivateEntryID == nil else { return }
        failedActivationEntryIDs.removeAll()
        guard let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>, !devices.isEmpty else {
            return
        }
        AppLogger.shared.write("HID HELPER reconnect_rebind matched_devices=\(devices.count)")
        for device in devices {
            deviceDidMatch(result: kIOReturnSuccess, device: device)
        }
    }

    nonisolated static func fallbackCandidatesToAttempt<Candidate>(
        candidates: [Candidate],
        entryID: (Candidate) -> UInt64,
        failed: Set<UInt64>,
        isEligible: (Candidate) -> Bool,
        isDiscovery: Bool
    ) -> [Candidate] {
        let eligible = candidates.filter { candidate in
            let id = entryID(candidate)
            return id != 0 && !failed.contains(id) && isEligible(candidate)
        }
        if isDiscovery { return eligible }
        return eligible.first.map { [$0] } ?? []
    }

    private func isCandidateEligibleForMatch(_ device: IOHIDDevice) -> Bool {
        let deviceMetadata = metadata(for: device)
        guard let resolvedFamily = resolvedReportFamily(for: device, metadata: deviceMetadata) else {
            return false
        }
        guard resolvedFamily.family == .googleATVV || Self.isLocationAllowed(
            locationID: deviceMetadata.locationID,
            allowedLocationIDs: allowedLocationIDs
        ) else {
            return false
        }
        switch Self.deviceMatchDecision(
            reportingFingerprint: deviceMetadata.fingerprint,
            activeFingerprint: deviceFingerprint ?? pendingActivateFingerprint,
            targetFingerprint: targetFingerprint,
            excludedFingerprints: excludedFingerprints()
        ) {
        case .activate, .probe:
            return true
        case .rejected:
            return false
        }
    }

    private func tryNextMatchedCandidateAfterActivationFailure() {
        guard let manager, activeDevice == nil, pendingActivateEntryID == nil else { return }
        guard let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>, !devices.isEmpty else {
            return
        }
        let sorted = devices.sorted { Self.registryEntryID(for: $0) < Self.registryEntryID(for: $1) }
        let isDiscovery = targetFingerprint == nil
        let candidates = Self.fallbackCandidatesToAttempt(
            candidates: sorted,
            entryID: Self.registryEntryID(for:),
            failed: failedActivationEntryIDs,
            isEligible: { self.isCandidateEligibleForMatch($0) },
            isDiscovery: isDiscovery
        )
        for nextDevice in candidates {
            guard activeDevice == nil, pendingActivateEntryID == nil else { return }
            let nextID = Self.registryEntryID(for: nextDevice)
            AppLogger.shared.write("HID DEVICE fallback_candidate entry_id=\(String(format: "0x%llx", nextID))")
            deviceDidMatch(result: kIOReturnSuccess, device: nextDevice)
        }
    }

    func handleActiveHelperDisconnect() {
        airMouseForwarder.releaseAllButtons()
        activeHelperEntryID = nil
        activeHelperSessionToken = nil
        activeDevice = nil
        activeDeviceFamily = nil
        deviceFingerprint = nil
        nativeGoogleIOHIDObserved = false
        resetInputState()
        deviceAccessMode = nil
        onMonitoringInterrupted?()
        updateStatus(LocalizedMessage("button_mapping.status.disconnected"))
        AppLogger.shared.write("HID DISCONNECTED reason=helper_disconnected")
        scheduleHelperReconnectIfNeeded()
    }

    private func handleHelperUnavailable(_ status: RemoteHIDHelperStatus, context: String) {
        let token: String
        switch status {
        case .unknown: token = "unknown"
        case .notInstalled: token = "not_installed"
        case .unsignedBuild: token = "unsigned_build"
        case let .protocolMismatch(expected, actual, _): token = "protocol_mismatch(expected=\(expected),actual=\(actual))"
        case let .unreachable(reason): token = "unreachable(\(AppLogger.stableToken(reason)))"
        case .needsInputMonitoring: token = "needs_input_monitoring"
        case .ready: token = "ready"
        }
        updateStatus(LocalizedMessage("button_mapping.error.hid_helper_required"))
        AppLogger.shared.write("HID HELPER UNAVAILABLE context=\(context) status=\(token)")
        diagnosticLogger("HID HELPER unavailable context=\(context) status=\(token)")
    }

    private func updateDeviceOpenFailureStatus(
        result: IOReturn,
        context: String,
        helperMessage: String? = nil,
        daemonAccessRaw: UInt32? = nil
    ) {
        let karabinerInstalled = karabinerElementsInstalled()
        let extra = [
            helperMessage.map { " helper_message=\(AppLogger.stableToken($0))" } ?? "",
            daemonAccessRaw.map { " daemon_access=\($0)" } ?? "",
        ].joined()
        if let failureMessageKey = Self.deviceOpenFailureMessageKey(
            result: result,
            karabinerElementsInstalled: karabinerInstalled
        ) {
            let reason = Self.deviceOpenFailureLogReason(result: result) ?? "blocked"
            updateStatus(LocalizedMessage(failureMessageKey))
            AppLogger.shared.write(
                "HID DEVICE OPEN BLOCKED context=\(context) reason=\(reason) " +
                    "karabiner_installed=\(karabinerInstalled) result=\(result)\(extra)"
            )
            return
        }
        updateStatus(LocalizedMessage("button_mapping.error.device_read_failed", arguments: [String(result)]))
        AppLogger.shared.write("HID DEVICE OPEN FAILED context=\(context) result=\(result)\(extra)")
    }

    private static func shouldFallbackToMonitored(afterSeizeError status: IOReturn) -> Bool {
        status == kIOReturnExclusiveAccess || status == kIOReturnBusy || status == kIOReturnNotPrivileged
    }

    @discardableResult
    func activateDevice(
        _ device: IOHIDDevice,
        fingerprint: String,
        forceMonitoredAfterSeizeError: IOReturn? = nil
    ) -> Bool {
        let entryID = Self.registryEntryID(for: device)
        guard entryID != 0 else {
            updateStatus(LocalizedMessage("button_mapping.error.device_open_failed"))
            return false
        }
        let family = resolvedReportFamily(for: device, metadata: metadata(for: device))?.family ?? .xiaomi
        let outputReady = isAirMouseOutputReady
        let shouldSeize = forceMonitoredAfterSeizeError == nil &&
            Self.shouldAttemptSeizure(for: family, outputReady: outputReady)
        let customID = authorizedCustomIdentity(for: device)
        if forceMonitoredAfterSeizeError == nil, pendingActivateEntryID != nil {
            diagnosticLogger(
                "HID DEVICE activate_skipped reason=activation_in_flight entry_id=\(String(format: "0x%llx", entryID))"
            )
            return false
        }
        if let prevEntry = pendingActivateEntryID, let prevToken = pendingActivateToken {
            helperClient.releaseInterface(entryID: prevEntry, sessionToken: prevToken)
        }
        let token = UUID().uuidString
        pendingActivateEntryID = entryID
        pendingActivateToken = token
        pendingActivateFingerprint = fingerprint
        helperClient.openInterface(
            entryID: entryID,
            exclusive: shouldSeize,
            authorizedCustomVendorID: customID.vendorID,
            authorizedCustomProductID: customID.productID,
            sessionToken: token,
            onReport: { [weak self] reportID, data, monotonicNanos in
                guard let self,
                      self.activeHelperEntryID == entryID,
                      self.activeHelperSessionToken == token,
                      let activeDevice = self.activeDevice
                else { return }
                self.handleHelperReport(
                    from: activeDevice,
                    reportID: reportID,
                    data: data,
                    timestampNanoseconds: monotonicNanos
                )
            },
            onDisconnect: { [weak self] in
                guard let self,
                      self.activeHelperEntryID == entryID,
                      self.activeHelperSessionToken == token
                else { return }
                self.handleActiveHelperDisconnect()
            },
            completion: { [weak self] response, helperFailure in
                guard let self else { return }
                guard self.pendingActivateEntryID == entryID, self.pendingActivateToken == token else {
                    if response?.status == kIOReturnSuccess {
                        self.helperClient.releaseInterface(entryID: entryID, sessionToken: token)
                    }
                    return
                }
                self.pendingActivateEntryID = nil
                self.pendingActivateToken = nil
                self.pendingActivateFingerprint = nil
                if let helperFailure {
                    if case .unreachable = helperFailure {
                        self.pendingDiscoveryPromotion = nil
                        self.resetInputState()
                        self.handleHelperUnavailable(helperFailure, context: "activate")
                        self.scheduleHelperReconnectIfNeeded()
                        return
                    }
                    self.pendingDiscoveryPromotion = nil
                    self.resetInputState()
                    self.handleHelperUnavailable(helperFailure, context: "activate")
                    if case .protocolMismatch = helperFailure {
                        return
                    }
                    if case .needsInputMonitoring = helperFailure {
                        return
                    }
                    return
                }
                guard let response else {
                    self.pendingDiscoveryPromotion = nil
                    self.resetInputState()
                    self.handleHelperUnavailable(.unreachable("missing_open_response"), context: "activate")
                    self.scheduleHelperReconnectIfNeeded()
                    return
                }
                guard response.status == kIOReturnSuccess else {
                    if shouldSeize,
                       response.message != "device_not_in_allowlist",
                       response.message != "inactive_console_user",
                       response.message != "owned_by_other_session",
                       Self.shouldFallbackToMonitored(afterSeizeError: response.status) {
                        AppLogger.shared.write(
                            "HID HELPER seize_fallback_to_monitored entry_id=\(String(format: "0x%llx", entryID)) " +
                                AppLogger.errorFields(domain: "io_return", code: Int(response.status), fieldPrefix: "seize_error") +
                                " helper_message=\(AppLogger.stableToken(response.message)) daemon_access=\(response.listenAccessRaw)"
                        )
                        _ = self.activateDevice(
                            device,
                            fingerprint: fingerprint,
                            forceMonitoredAfterSeizeError: response.status
                        )
                        return
                    }
                    self.pendingDiscoveryPromotion = nil
                    self.probedHelperSessions.removeValue(forKey: entryID)
                    self.probedDevices.removeAll { Self.registryEntryID(for: $0) == entryID }
                    self.resetInputState()
                    if response.status == kIOReturnNotPermitted {
                        self.handleHelperUnavailable(
                            .needsInputMonitoring(bundleVersion: "unknown"),
                            context: "activate"
                        )
                    } else {
                        self.failedActivationEntryIDs.insert(entryID)
                        self.updateDeviceOpenFailureStatus(
                            result: response.status,
                            context: "activate",
                            helperMessage: response.message,
                            daemonAccessRaw: response.listenAccessRaw
                        )
                        self.tryNextMatchedCandidateAfterActivationFailure()
                    }
                    return
                }
                let promotedPending = self.pendingDiscoveryPromotion
                self.pendingDiscoveryPromotion = nil
                self.probedHelperSessions.removeValue(forKey: entryID)
                self.probedDevices.removeAll()
                self.failedActivationEntryIDs.removeAll()
                self.activeDevice = device
                self.resetHelperReconnectState()
                self.activeDeviceFamily = family
                self.activeHelperEntryID = entryID
                self.activeHelperSessionToken = token
                self.deviceFingerprint = fingerprint
                self.deviceAccessMode = shouldSeize ? .seized : .monitored(seizeError: forceMonitoredAfterSeizeError)
                let metadataSuffix = self.hidConnectionMetadataSuffix(for: device)
                if shouldSeize {
                    self.updateStatus(LocalizedMessage("button_mapping.status.connected"))
                    AppLogger.shared.write("HID CONNECTED mode=seized source=helper\(metadataSuffix)")
                } else {
                    self.updateStatus(LocalizedMessage(
                        self.eventSuppressor.isRunning
                            ? "button_mapping.status.connected_fallback"
                            : "button_mapping.status.connected_system_actions_may_remain"
                    ))
                    let reason: String
                    if let seizeError = forceMonitoredAfterSeizeError {
                        reason = "seize_error_\(seizeError)"
                    } else if family == .g10sProBT && !outputReady {
                        reason = "g10s_output_not_ready"
                    } else {
                        reason = "\(family.rawValue)_passthrough"
                    }
                    AppLogger.shared.write("HID CONNECTED mode=monitored source=helper reason=\(reason)\(metadataSuffix)")
                }
                self.onDeviceConnected?(self.profileID, fingerprint)
                if let pending = promotedPending, pending.entryID == entryID, self.runtimePermissionsAreValid() {
                    let previousFamily = self.currentReportFamily
                    let previousOrigin = self.currentReportOrigin
                    self.currentReportFamily = family
                    self.currentReportOrigin = .iohid
                    defer {
                        self.currentReportFamily = previousFamily
                        self.currentReportOrigin = previousOrigin
                    }
                    self.processParsedReport(
                        reportID: pending.reportID,
                        data: pending.data,
                        source: pending.source,
                        parsed: pending.parsed
                    )
                    if pending.observedReleaseDuringActivation {
                        self.processParsedReport(
                            reportID: pending.releaseReportID ?? pending.reportID,
                            data: pending.releaseData ?? Data(),
                            source: pending.source,
                            parsed: ParsedHIDReport(mappedUsages: [], observedPassthroughUsages: [])
                        )
                    }
                }
            }
        )
        return true
    }

    enum BTLEServerLogCandidateResolution<Device> {
        case selected(Device)
        case rejected(String)
    }

    func handlePendingActivationRemoved(entryID: UInt64) {
        guard let pendingEntry = pendingActivateEntryID, pendingEntry == entryID else { return }
        if let token = pendingActivateToken {
            helperClient.releaseInterface(entryID: pendingEntry, sessionToken: token)
        }
        pendingActivateEntryID = nil
        pendingActivateToken = nil
        pendingActivateFingerprint = nil
        pendingDiscoveryPromotion = nil
        resetInputState()
        diagnosticLogger("HID DEVICE pending_activation_removed entry_id=\(String(format: "0x%llx", entryID))")
        scheduleHelperReconnectIfNeeded()
    }

    func deviceDidRemove(device: IOHIDDevice) {
        cachedDeviceMetadata.removeValue(forKey: ObjectIdentifier(device))
        let entryID = Self.registryEntryID(for: device)
        if let activeDevice, CFEqual(activeDevice, device) {
            airMouseForwarder.releaseAllButtons()
            if let helperEntry = activeHelperEntryID, let token = activeHelperSessionToken {
                helperClient.releaseInterface(entryID: helperEntry, sessionToken: token)
            }
            activeHelperEntryID = nil
            activeHelperSessionToken = nil
            self.activeDevice = nil
            self.activeDeviceFamily = nil
            deviceFingerprint = nil
            nativeGoogleIOHIDObserved = false
            resetInputState()
            deviceAccessMode = nil
            updateStatus(LocalizedMessage("button_mapping.status.disconnected"))
            AppLogger.shared.write("HID DISCONNECTED")
            return
        }
        if let pendingEntry = pendingActivateEntryID, pendingEntry == entryID {
            if let probeSession = probedHelperSessions.removeValue(forKey: entryID) {
                helperClient.releaseInterface(entryID: entryID, sessionToken: probeSession.token)
            }
            pendingProbeRetryEntryIDs.remove(entryID)
            probedDevices.removeAll { CFEqual($0, device) }
            handlePendingActivationRemoved(entryID: entryID)
            return
        }
        if let probeSession = probedHelperSessions.removeValue(forKey: entryID) {
            helperClient.releaseInterface(entryID: entryID, sessionToken: probeSession.token)
        }
        pendingProbeRetryEntryIDs.remove(entryID)
        guard let probeIndex = probedDevices.firstIndex(where: { CFEqual($0, device) }) else {
            return
        }
        probedDevices.remove(at: probeIndex)
        diagnosticLogger("HID DEVICE probe_removed")
    }

    nonisolated static func resolveBTLEServerLogCandidate<Device>(
        candidates: [(device: Device, fingerprint: String?)],
        activeFingerprint: String?,
        targetFingerprint: String?,
        excludedFingerprints: Set<String>
    ) -> BTLEServerLogCandidateResolution<Device> {
        var unique: [(device: Device, fingerprint: String)] = []
        var seenFingerprints: Set<String> = []
        for candidate in candidates {
            guard case let .accepted(fingerprint) = reportRoutingDecision(
                reportingFingerprint: candidate.fingerprint,
                activeFingerprint: activeFingerprint,
                targetFingerprint: targetFingerprint,
                excludedFingerprints: excludedFingerprints
            ) else { continue }
            if seenFingerprints.insert(fingerprint).inserted {
                unique.append((candidate.device, fingerprint))
            }
        }
        guard !unique.isEmpty else {
            return .rejected("no_google_device")
        }
        guard unique.count == 1 else {
            return .rejected("ambiguous_google_device")
        }
        return .selected(unique[0].device)
    }

    /// Feeds a report recovered from the BTLEServer log through the normal IOHID path,
    /// attributed strictly to a bound and unambiguous matching G9N9N HID device.
    func handleBTLEServerLogReport(reportID: UInt32, data: Data) {
        guard let manager else { return }
        guard targetFingerprint != nil || deviceFingerprint != nil else {
            diagnosticLogger("HID BTLE_LOG report_unrouted reason=unbound_monitor id=\(reportID)")
            return
        }
        let rawCandidates: [IOHIDDevice]
        if let activeDevice {
            rawCandidates = [activeDevice] + probedDevices
        } else if let matched = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> {
            rawCandidates = probedDevices + Array(matched)
        } else {
            rawCandidates = probedDevices
        }
        let googleCandidates = rawCandidates
            .filter { enabledFamilies.contains(.googleATVV) && isGoogleDevice($0) }
            .map { ($0, metadata(for: $0).fingerprint) }
        switch Self.resolveBTLEServerLogCandidate(
            candidates: googleCandidates,
            activeFingerprint: deviceFingerprint,
            targetFingerprint: targetFingerprint,
            excludedFingerprints: excludedFingerprints()
        ) {
        case let .rejected(reason):
            diagnosticLogger("HID BTLE_LOG report_unrouted reason=\(reason) id=\(reportID)")
        case let .selected(device):
            handleReport(from: device, reportID: reportID, data: data, origin: .btleServerLog)
        }
    }

    /// Feeds a BLE-attributed BTLEServer log report for a configured Google remote that does
    /// not expose an IOHIDDevice on macOS (so `deviceFingerprint` and `manager` are nil).
    func handleBluetoothOnlyBTLEServerLogReport(
        reportID: UInt32,
        data: Data,
        model: RemoteModel
    ) {
        guard profileID != nil else {
            diagnosticLogger("HID BTLE_LOG report_unrouted reason=unbound_monitor id=\(reportID)")
            return
        }
        guard runtimePermissionsAreValid() else {
            diagnosticLogger("HID REPORT rejected reason=runtime_permission_revoked source=btle_log")
            releaseForRevokedPermissions()
            return
        }
        let previousFamily = currentReportFamily
        let previousModel = currentReportGoogleModel
        let previousDescriptor = currentReportDescriptor
        let previousOrigin = currentReportOrigin
        defer {
            currentReportFamily = previousFamily
            currentReportGoogleModel = previousModel
            currentReportDescriptor = previousDescriptor
            currentReportOrigin = previousOrigin
        }
        currentReportFamily = RemoteCatalog.descriptor(for: model).protocolFamily ?? .googleATVV
        currentReportGoogleModel = model
        currentReportDescriptor = nil
        currentReportOrigin = .btleServerLog
        if data.count == G9N9NProtocol.paddedLogReportLength {
            guard model == .chromecastVoiceRemote, deviceFingerprint == nil, targetFingerprint == nil,
                  let payload = G9N9NProtocol.unpadBluetoothLogReport(reportID: reportID, data: data)
            else { return }
            parseAndProcess(reportID: reportID, data: payload, source: "btle_log")
        } else {
            parseAndProcess(reportID: reportID, data: data, source: "btle_log")
        }
    }

    /// Feeds a single vendor GATT button press/release (e.g. G9N9N D343BFC5 TV-control keys)
    /// into the standard mapping and gesture pipeline without arming native HID suppression.
    func handleVendorGATTButtonEvent(
        _ button: RemoteButton,
        isDown: Bool,
        model: RemoteModel? = nil
    ) {
        guard let profileID else {
            diagnosticLogger("HID GATT button_unrouted reason=unbound_monitor button=\(button.rawValue)")
            return
        }
        guard runtimePermissionsAreValid() else {
            diagnosticLogger("HID REPORT rejected reason=runtime_permission_revoked source=gatt")
            releaseForRevokedPermissions()
            return
        }
        let previousFamily = currentReportFamily
        let previousModel = currentReportGoogleModel
        let previousOrigin = currentReportOrigin
        defer {
            currentReportFamily = previousFamily
            currentReportGoogleModel = previousModel
            currentReportOrigin = previousOrigin
        }
        currentReportFamily = model.flatMap { RemoteCatalog.descriptor(for: $0).protocolFamily } ?? .googleATVV
        currentReportGoogleModel = model ?? currentReportGoogleModel
        currentReportOrigin = .gatt
        if isDown {
            gattActiveUsages.insert(button.hidUsage)
            onButtonOrigins?(profileID, [button], .gatt)
        } else {
            gattActiveUsages.remove(button.hidUsage)
            if currentReportFamily == .googleTVG10 {
                // Google TV G10 (B21) mirrors mute on both D343BFC5 GATT and IOHID Report ID 1
                // without always emitting an IOHID release report; clear any mirrored HID hold
                // on GATT release so the union cannot stay stuck and trigger a false longPress.
                hidActiveUsages.remove(button.hidUsage)
                googleTVG10Adapter?.removeActiveUsage(button.hidUsage)
            }
        }
        diagnosticLogger("HID GATT button=\(button.rawValue) down=\(isDown)")
        process(usages: hidActiveUsages.union(gattActiveUsages))
    }

    func handleReport(
        from device: IOHIDDevice,
        reportID: UInt32,
        data: Data,
        origin: HIDReportOrigin = .iohid,
        timestampNanoseconds: UInt64 = HIDReportClock.uptimeNanoseconds(),
        path: HIDReportCallbackPath = .manager
    ) {
        if origin == .iohid, path != .simulated, usesDeviceReportCallback {
            let dedupKey = HIDReportDeduplicationKey(
                devicePointer: UInt(bitPattern: Unmanaged.passUnretained(device).toOpaque()),
                reportID: reportID,
                data: data
            )
            let duplicate = reportDeduplicationCache.shouldDrop(
                key: dedupKey,
                path: path,
                timestampNanoseconds: timestampNanoseconds
            )
            recordPathReport(
                path: path,
                duplicate: duplicate,
                nowNanoseconds: timestampNanoseconds
            )
            if duplicate { return }
        }
        let previousOrigin = currentReportOrigin
        currentReportOrigin = origin
        defer { currentReportOrigin = previousOrigin }
        let reportSource = origin == .btleServerLog ? "btle_log" : "device"
        guard manager != nil else {
            diagnosticLogger("HID REPORT rejected reason=monitor_inactive path=\(path.logName)")
            return
        }
        guard !isWaitingForMatchingServices else { return }
        let deviceMetadata = metadata(for: device)
        guard let resolvedFamily = resolvedReportFamily(for: device, metadata: deviceMetadata) else { return }
        currentReportFamily = resolvedFamily.family
        currentReportGoogleModel = resolvedFamily.googleModel
        currentReportDescriptor = deviceMetadata.reportDescriptor
        guard currentReportFamily == .googleATVV || Self.isLocationAllowed(
            locationID: deviceMetadata.locationID,
            allowedLocationIDs: allowedLocationIDs
        ) else {
            diagnosticLogger("HID REPORT rejected reason=unsafe_location path=\(path.logName)")
            return
        }
        let routing = Self.reportRoutingDecision(
            reportingFingerprint: deviceMetadata.fingerprint,
            activeFingerprint: deviceFingerprint,
            targetFingerprint: targetFingerprint,
            excludedFingerprints: excludedFingerprints()
        )
        let fingerprint: String
        switch routing {
        case let .accepted(value):
            fingerprint = value
        case let .rejected(reason):
            diagnosticLogger("HID REPORT rejected reason=\(reason) path=\(path.logName)")
            return
        }
        if let rejectReason = shouldRejectBTLEServerLogGoogleReport(reportID: reportID, data: data) {
            diagnosticLogger("HID GOOGLE report dropped reason=\(rejectReason) source=\(reportSource)")
            return
        }
        if deviceFingerprint == nil, targetFingerprint == nil, pendingDiscoveryPromotion != nil {
            if let parsed = parseReport(reportID: reportID, data: data, source: reportSource),
               parsed.allObservedUsages.isEmpty {
                pendingDiscoveryPromotion?.observedReleaseDuringActivation = true
                pendingDiscoveryPromotion?.releaseReportID = reportID
                pendingDiscoveryPromotion?.releaseData = data
                diagnosticLogger("HID REPORT deferred reason=release_during_promotion")
            }
            return
        }
        let discoveryReport: ParsedHIDReport?
        if deviceFingerprint == nil, targetFingerprint == nil {
            // Keep the probe passive until setup starts. Decoding can itself trigger voice actions.
            guard allowsDiscoveryInput() else { return }
            guard let parsed = parseReport(reportID: reportID, data: data, source: reportSource) else {
                return
            }
            recordNativeGoogleIOHIDIfNeeded(usages: parsed.mappedUsages, origin: origin)
            if isDuplicateGoogleReport(reportID: reportID, usages: parsed.mappedUsages, origin: origin) {
                if origin == .iohid && !activeDeviceIsSeized {
                    for button in RemoteButton.buttons(for: parsed.mappedUsages) {
                        eventSuppressor.arm(button: button, edge: .down)
                    }
                }
                diagnosticLogger("HID GOOGLE report dropped reason=duplicate source=\(origin.rawValue)")
                return
            }
            let observedUsages = parsed.allObservedUsages
            guard Self.shouldPromoteDiscoveryReport(usages: observedUsages) else {
                diagnosticLogger(
                    "HID REPORT deferred reason=discovery_no_known_button source=\(reportSource) " +
                        "id=\(reportID) bytes=\(data.count) usage_count=\(observedUsages.count) path=\(path.logName)"
                )
                return
            }
            discoveryReport = parsed
        } else {
            discoveryReport = nil
        }
        if deviceFingerprint == nil {
            if pendingActivateFingerprint != nil {
                diagnosticLogger("HID REPORT deferred reason=activation_in_flight path=\(path.logName)")
                return
            }
            let pendingPayload = discoveryReport.map {
                (reportID: reportID, data: data, source: reportSource, parsed: $0)
            }
            switch promoteProbedDeviceOutcome(
                device,
                fingerprint: fingerprint,
                discoveryReport: pendingPayload
            ) {
            case .activatedSynchronously:
                break
            case .activationInFlight:
                return
            case .failed:
                t1Adapter?.resetReportState()
                g10sAdapter?.resetReportState()
                googleTVG10Adapter?.resetReportState()
                clearT1PassthroughTracking()
                diagnosticLogger("HID REPORT rejected reason=device_promotion_failed path=\(path.logName)")
                return
            case .notProbed:
                guard activateDevice(device, fingerprint: fingerprint) else {
                    t1Adapter?.resetReportState()
                    g10sAdapter?.resetReportState()
                    googleTVG10Adapter?.resetReportState()
                    clearT1PassthroughTracking()
                    diagnosticLogger("HID REPORT rejected reason=device_activation_failed path=\(path.logName)")
                    return
                }
                return
            }
        }
        guard runtimePermissionsAreValid() else {
            diagnosticLogger("HID REPORT rejected reason=runtime_permission_revoked path=\(path.logName)")
            releaseForRevokedPermissions()
            return
        }
        if let discoveryReport {
            processParsedReport(
                reportID: reportID,
                data: data,
                source: reportSource,
                parsed: discoveryReport
            )
        } else {
            parseAndProcess(reportID: reportID, data: data, source: reportSource)
        }
    }

    func reportCallbackRejected(
        reason: String,
        result: IOReturn,
        reportLength: CFIndex,
        path: HIDReportCallbackPath = .manager
    ) {
        diagnosticLogger(
            "HID REPORT callback_rejected reason=\(reason) result=\(result) " +
                "bytes=\(max(0, reportLength)) path=\(path.logName)"
        )
    }

    nonisolated static func reportRoutingDecision(
        reportingFingerprint: String?,
        activeFingerprint: String?,
        targetFingerprint: String?,
        excludedFingerprints: Set<String>
    ) -> HIDReportRoutingDecision {
        guard let reportingFingerprint else { return .rejected("fingerprint_unavailable") }
        if let activeFingerprint {
            return reportingFingerprint == activeFingerprint
                ? .accepted(activeFingerprint)
                : .rejected("active_fingerprint_mismatch")
        }
        guard !excludedFingerprints.contains(reportingFingerprint) else {
            return .rejected("excluded_fingerprint")
        }
        if let targetFingerprint {
            return reportingFingerprint == targetFingerprint
                ? .accepted(targetFingerprint)
                : .rejected("target_fingerprint_mismatch")
        }
        return .accepted(reportingFingerprint)
    }

    nonisolated static func deviceMatchDecision(
        reportingFingerprint: String?,
        activeFingerprint: String?,
        targetFingerprint: String?,
        excludedFingerprints: Set<String>
    ) -> HIDDeviceMatchDecision {
        guard let reportingFingerprint else {
            return .rejected("fingerprint_unavailable")
        }
        guard activeFingerprint == nil else {
            return .rejected("active_device_exists")
        }
        guard !excludedFingerprints.contains(reportingFingerprint) else {
            return .rejected("excluded_fingerprint")
        }
        if let targetFingerprint {
            return reportingFingerprint == targetFingerprint
                ? .activate(targetFingerprint)
                : .rejected("target_mismatch")
        }
        return .probe
    }

    nonisolated static func deviceMatchingCriteria(
        enabledFamilies: Set<RemoteProtocolFamily>,
        additionalIdentities: [RemoteHIDIdentity] = []
    ) -> [[String: Any]] {
        // IOHIDManager does not constrain matching by Product name. A name-only
        // dictionary acts as a wildcard and can open unrelated keyboards that
        // another remapper owns, failing the entire manager with exclusive access.
        let standardIdentities = RemoteCatalog.standardHIDIdentities(for: enabledFamilies)
        var included = Set<RemoteHIDIdentity>()
        var matches: [[String: Any]] = []
        for identity in standardIdentities where identity.vendorID != 0 && included.insert(identity).inserted {
            matches.append(identity.matchingDictionary)
        }
        for identity in additionalIdentities where identity.vendorID != 0 && included.insert(identity).inserted {
            matches.append(identity.matchingDictionary)
        }
        return matches
    }

    nonisolated static func monitoredFamilies(
        targetModel: RemoteModel?,
        powerKeySuppressed: Bool,
        enabledFamilies: Set<RemoteProtocolFamily>
    ) -> Set<RemoteProtocolFamily> {
        var result: Set<RemoteProtocolFamily> = []
        for family in enabledFamilies {
            let requiresSuppression: Bool
            if let targetModel {
                let descriptor = RemoteCatalog.descriptor(for: targetModel)
                let targetFamily = descriptor.protocolFamily
                if family == .xiaomi {
                    guard targetModel == .unknown || targetFamily == .xiaomi else { continue }
                } else {
                    guard targetFamily == family else { continue }
                }
                requiresSuppression = descriptor.requiresPowerKeySuppressionForHIDMonitoring
            } else {
                requiresSuppression = RemoteCatalog.requiresPowerKeySuppressionForHIDMonitoring(for: family)
            }
            if requiresSuppression && !powerKeySuppressed {
                continue
            }
            result.insert(family)
        }
        return result
    }

    nonisolated static func sharedHIDProductFamily(_ name: String?) -> RemoteProtocolFamily? {
        if G10SProBTProtocol.isCandidateName(name) { return .g10sProBT }
        if T1RemoteProtocol.isCandidateName(name) { return .t1Remote }
        return nil
    }

    nonisolated static func matchesProtocolFamily(
        _ family: RemoteProtocolFamily,
        identity: RemoteHIDIdentity,
        fingerprint: String,
        productName: String? = nil,
        setupFamily: RemoteProtocolFamily? = nil,
        profiles: [RemoteDeviceProfile]
    ) -> Bool {
        let profilesForFingerprint = profiles.filter { $0.hidFingerprint == fingerprint }
        if !profilesForFingerprint.isEmpty {
            return profilesForFingerprint.contains { profile in
                guard RemoteCatalog.descriptor(for: profile.model).protocolFamily == family else {
                    return false
                }
                return (profile.compatibleHIDBinding?.identity == identity &&
                    profile.compatibleHIDBinding?.fingerprint == fingerprint) ||
                    (profile.compatibleHIDBinding == nil &&
                        RemoteCatalog.descriptor(for: profile.model).standardHIDIdentity == identity)
            }
        }
        guard RemoteCatalog.standardHIDIdentities(for: [family]).contains(identity) else {
            return false
        }
        guard identity == .t1Remote else { return true }
        if let namedFamily = sharedHIDProductFamily(productName) { return namedFamily == family }

        // Only an explicit setup choice may disambiguate an unnamed 620A:0407.
        // Never override a known product or guess between pending BLE profiles.
        guard setupFamily == family,
              !ForeignVoiceRemoteProduct.isExcludedFromT1CloneFallback(productName),
              !XiaomiVoiceRemoteNameMatcher.matches(productName)
        else { return false }
        let pending = profiles.filter {
            $0.bluetoothIdentifier != nil && $0.hidFingerprint == nil &&
                RemoteCatalog.descriptor(for: $0.model).standardHIDIdentity == identity
        }
        return pending.isEmpty || (pending.count == 1 &&
            RemoteCatalog.descriptor(for: pending[0].model).protocolFamily == family)
    }

    func resolvedReportFamily(
        for device: IOHIDDevice,
        metadata: CachedDeviceMetadata
    ) -> (family: RemoteProtocolFamily, googleModel: RemoteModel?)? {
        if enabledFamilies.contains(.googleATVV), isGoogleDevice(device, metadata: metadata) {
            return (.googleATVV, metadata.identity?.googleRemoteModel)
        }
        guard !isGoogleCandidateIdentity(device, metadata: metadata) else { return nil }
        if enabledFamilies.contains(.g10sProBT), isG10SProBTDevice(device, metadata: metadata) {
            return (.g10sProBT, nil)
        }
        if enabledFamilies.contains(.googleTVG10), isGoogleTVG10Device(device, metadata: metadata) {
            return (.googleTVG10, nil)
        }
        if enabledFamilies.contains(.t1Remote), isT1Device(device, metadata: metadata) {
            return (.t1Remote, nil)
        }
        guard !isT1CandidateIdentity(device, metadata: metadata),
              !isG10SProBTCandidateIdentity(device, metadata: metadata),
              !isGoogleTVG10CandidateIdentity(device, metadata: metadata) else { return nil }
        return (.xiaomi, nil)
    }

    func metadata(for device: IOHIDDevice) -> CachedDeviceMetadata {
        let key = ObjectIdentifier(device)
        if let cached = cachedDeviceMetadata[key] {
            return cached
        }
        let resolved = CachedDeviceMetadata(
            fingerprint: Self.fingerprint(for: device),
            identity: RemoteHIDIdentity.read(from: device),
            locationID: Self.locationID(for: device),
            reportDescriptor: IOHIDDeviceGetProperty(device, kIOHIDReportDescriptorKey as CFString) as? Data,
            productName: RemoteHIDIdentity.readProductName(from: device)
        )
        cachedDeviceMetadata[key] = resolved
        return resolved
    }

    func isGoogleCandidateIdentity(_ device: IOHIDDevice, metadata: CachedDeviceMetadata? = nil) -> Bool {
        guard let identity = (metadata ?? self.metadata(for: device)).identity else { return false }
        return identity.isGoogleRemote || settings.compatibleHIDIdentities(for: [.googleATVV]).contains(identity)
    }

    func isGoogleDevice(_ device: IOHIDDevice, metadata: CachedDeviceMetadata? = nil) -> Bool {
        let resolved = metadata ?? self.metadata(for: device)
        guard let fingerprint = resolved.fingerprint,
              let identity = resolved.identity else { return false }
        return Self.matchesProtocolFamily(
            .googleATVV,
            identity: identity,
            fingerprint: fingerprint,
            productName: resolved.productName,
            profiles: settings.remoteDeviceProfiles
        )
    }

    func isG10SProBTCandidateIdentity(_ device: IOHIDDevice, metadata: CachedDeviceMetadata? = nil) -> Bool {
        guard let identity = (metadata ?? self.metadata(for: device)).identity else { return false }
        return identity == .g10sProBT || settings.compatibleHIDIdentities(for: [.g10sProBT]).contains(identity)
    }

    func isG10SProBTDevice(_ device: IOHIDDevice, metadata: CachedDeviceMetadata? = nil) -> Bool {
        let resolved = metadata ?? self.metadata(for: device)
        guard let fingerprint = resolved.fingerprint,
              let identity = resolved.identity else { return false }
        return Self.matchesProtocolFamily(
            .g10sProBT,
            identity: identity,
            fingerprint: fingerprint,
            productName: resolved.productName,
            setupFamily: settings.sharedHIDSetupFamily,
            profiles: settings.remoteDeviceProfiles
        )
    }

    func isGoogleTVG10CandidateIdentity(_ device: IOHIDDevice, metadata: CachedDeviceMetadata? = nil) -> Bool {
        guard let identity = (metadata ?? self.metadata(for: device)).identity else { return false }
        return identity == .googleTVG10 || settings.compatibleHIDIdentities(for: [.googleTVG10]).contains(identity)
    }

    func isGoogleTVG10Device(_ device: IOHIDDevice, metadata: CachedDeviceMetadata? = nil) -> Bool {
        let resolved = metadata ?? self.metadata(for: device)
        guard let fingerprint = resolved.fingerprint,
              let identity = resolved.identity else { return false }
        return Self.matchesProtocolFamily(
            .googleTVG10,
            identity: identity,
            fingerprint: fingerprint,
            productName: resolved.productName,
            profiles: settings.remoteDeviceProfiles
        )
    }

    func isT1CandidateIdentity(_ device: IOHIDDevice, metadata: CachedDeviceMetadata? = nil) -> Bool {
        guard let identity = (metadata ?? self.metadata(for: device)).identity else { return false }
        return identity == .t1Remote || settings.compatibleHIDIdentities(for: [.t1Remote]).contains(identity)
    }

    func isT1Device(_ device: IOHIDDevice, metadata: CachedDeviceMetadata? = nil) -> Bool {
        let resolved = metadata ?? self.metadata(for: device)
        guard let fingerprint = resolved.fingerprint,
              let identity = resolved.identity else { return false }
        return Self.matchesProtocolFamily(
            .t1Remote,
            identity: identity,
            fingerprint: fingerprint,
            productName: resolved.productName,
            setupFamily: settings.sharedHIDSetupFamily,
            profiles: settings.remoteDeviceProfiles
        )
    }

    nonisolated static func shouldPromoteDiscoveryReport(usages: Set<UInt16>) -> Bool {
        !RemoteButton.buttons(for: usages).isEmpty
    }

    nonisolated static func deviceOpenFailureMessageKey(
        result: IOReturn,
        karabinerElementsInstalled: Bool
    ) -> String? {
        if result == kIOReturnExclusiveAccess {
            return karabinerElementsInstalled
                ? "button_mapping.error.exclusive_access.karabiner"
                : "button_mapping.error.exclusive_access"
        }
        if result == kIOReturnNotPermitted {
            return HIDStatusKeys.notPermitted
        }
        return nil
    }

    nonisolated static func deviceOpenFailureLogReason(result: IOReturn) -> String? {
        if result == kIOReturnExclusiveAccess { return "exclusive_access" }
        if result == kIOReturnNotPermitted { return "not_permitted" }
        return nil
    }

    nonisolated static func isKarabinerElementsInstalled(
        applicationURL: URL? = NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: "org.pqrs.Karabiner-Elements"
        ),
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> Bool {
        if applicationURL != nil { return true }
        return [
            "/Applications/Karabiner-Elements.app",
            "/Library/Application Support/org.pqrs.Karabiner-Elements",
        ].contains(where: fileExists)
    }

    nonisolated static func isKarabinerElementsRunning(
        bundleIdentifiers: [String] = NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)
    ) -> Bool {
        bundleIdentifiers.contains { identifier in
            let normalized = identifier.lowercased()
            return normalized == "org.pqrs.karabiner-elements" ||
                normalized == "org.pqrs.karabiner-eventviewer" ||
                normalized.hasPrefix("org.pqrs.karabiner.")
        }
    }

    nonisolated static func deviceOpenFailureMessage(
        result: IOReturn,
        karabinerElementsInstalled: Bool
    ) -> LocalizedMessage {
        if let key = deviceOpenFailureMessageKey(
            result: result,
            karabinerElementsInstalled: karabinerElementsInstalled
        ) {
            return LocalizedMessage(key)
        }
        return LocalizedMessage(
            "button_mapping.error.device_read_failed",
            arguments: [String(result)]
        )
    }

    nonisolated static func buttonList(for usages: Set<UInt16>) -> String {
        let buttons = usages.compactMap { RemoteButton.usageMap[$0]?.rawValue }.sorted()
        return buttons.isEmpty ? "none" : buttons.joined(separator: ",")
    }
}

extension HIDRemoteMonitor.BTLEServerLogCandidateResolution: Equatable where Device: Equatable {}
