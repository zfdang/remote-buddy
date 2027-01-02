import AppKit
import AVFoundation
import Combine
import CoreAudio
import CoreBluetooth
import Foundation

extension BridgeAppModel {
    func applyHIDSettings(
        allowVoiceKeyModeFallback: Bool = true,
        forceRestartMonitors: Bool = false
    ) {
        if audio.suspensionState.suspendsHIDMonitoring {
            suspendHIDMonitoring(reason: "system_suspended")
            return
        }
        let permissionSnapshot = currentPermissionSnapshot()
        let shouldSuppressPowerKey = permissionSnapshot.canMonitor
        appliedHIDPermissionSnapshot = permissionSnapshot
        if !permissionSnapshot.inputMonitoringGranted || !permissionSnapshot.accessibilityGranted {
            // Detach input filtering before system calls and the Fn-cleanup early return below.
            // The later startHIDMonitors() teardown cannot protect that early-return path.
            stopHIDMonitors()
        }
        if !permissionSnapshot.accessibilityGranted {
            _ = releaseVoiceKeyIfNeeded()
        }
        if started, permissionSnapshot.inputMonitoringGranted, permissionSnapshot.accessibilityGranted {
            preferredInputSourceMonitor.start()
        } else {
            preferredInputSourceMonitor.stop(
                preservingExplicitVoiceSession: VoiceKeySessionPreservationPolicy
                    .shouldPreserveInputSourceSession(
                        latchHeld: voiceKeyLatch.isHeld,
                        heldMode: heldVoiceKeyMode,
                        pendingMode: pendingVoiceKeyMode
                    )
            )
        }
        let requestedVoiceKeyMode = settings.effectiveVoiceKeyMode
        let accessibilityGranted = permissionSnapshot.accessibilityGranted
        let requestedTapMode = settings.effectiveVoiceTapModeEnabled
        let needsTapController = requestedTapMode || settings.hasAnyEnabledNativeVoiceToggleIntegration
        if !needsTapController, voiceTapSession.requiresCleanupBeforeMapping {
            if !shouldSuppressPowerKey {
                _ = applyVoiceFunctionMapping(
                    neutralizeVoiceKey: voiceFunctionMapper.isVoiceKeyNeutralized || shouldNeutralizeNativeVoiceKey,
                    suppressPowerKey: false
                )
            }
            voiceTapSession.setEnabled(false) { [weak self] cleaned in
                guard cleaned else { return }
                self?.applyHIDSettings(
                    allowVoiceKeyModeFallback: allowVoiceKeyModeFallback,
                    forceRestartMonitors: forceRestartMonitors
                )
            }
            return
        }
        pendingHIDServiceMappingRefresh = false

        let readyATVVRemote = hasReadyATVVRemote
        let configuredATVVRemote = hasConfiguredATVVRemote
        let canEnableTapWithoutHardwareVoiceNeutralization =
            readyATVVRemote || (configuredATVVRemote && !hasReadyHardwareVoiceKeyRemote && !hasConfiguredHardwareVoiceKeyRemote)
        let hasActiveHardwareVoiceKeyTarget: () -> Bool = {
            self.hasReadyHardwareVoiceKeyRemote
                || self.voiceFunctionMapper.matchedFamilies.contains(.xiaomi)
                || (!configuredATVVRemote && (self.hasConfiguredHardwareVoiceKeyRemote || self.settings.remoteDeviceProfiles.isEmpty))
        }

        let canFallbackVoiceKeyMode = Self.canFallbackVoiceKeyMode(
            isStreaming: isStreaming,
            allowVoiceKeyModeFallback: allowVoiceKeyModeFallback && settings.voiceInputModes.active == nil
        )
        var powerKeySuppressed: Bool
        var voiceMappingVerificationFailed = false
        if requiresOrderedVoiceFn {
            powerKeySuppressed = applyVoiceFunctionMapping(
                neutralizeVoiceKey: true,
                suppressPowerKey: shouldSuppressPowerKey,
                force: forceRestartMonitors
            )
            voiceTapSession.setEnabled(
                needsTapController && accessibilityGranted &&
                    (voiceFunctionMapper.isVoiceKeyNeutralized || canEnableTapWithoutHardwareVoiceNeutralization)
            )
            if !voiceFunctionMapper.isVoiceKeyNeutralized, hasActiveHardwareVoiceKeyTarget() {
                voiceShortcutStatus = LocalizedMessage("voice_button.status.waiting")
                AppLogger.shared.write("VOICE KEY ordered_fn waiting reason=native_key_not_neutralized")
            }
        } else if needsTapController, accessibilityGranted {
            powerKeySuppressed = applyVoiceFunctionMapping(
                neutralizeVoiceKey: true,
                suppressPowerKey: shouldSuppressPowerKey,
                force: forceRestartMonitors
            )
            if voiceFunctionMapper.isVoiceKeyNeutralized {
                voiceTapSession.setEnabled(true)
            } else if !hasActiveHardwareVoiceKeyTarget() {
                voiceTapSession.setEnabled(canEnableTapWithoutHardwareVoiceNeutralization)
            } else if !canFallbackVoiceKeyMode, isStreaming {
                AppLogger.shared.write(
                    "VOICE TAP mode_preserved reason=voice_active_mapping_failed"
                )
            } else if !canFallbackVoiceKeyMode {
                if canEnableTapWithoutHardwareVoiceNeutralization {
                    voiceTapSession.setEnabled(true)
                }
                AppLogger.shared.write(
                    "VOICE TAP mode_preserved reason=voice_start_mapping_failed"
                )
            } else if HIDMappingRecoveryPolicy.shouldPreserveTapPreferenceAfterMappingFailure(
                hasMatchingServices: voiceFunctionMapper.hasMatchingServices
            ) {
                voiceTapSession.setEnabled(canEnableTapWithoutHardwareVoiceNeutralization)
                AppLogger.shared.write(
                    "VOICE TAP mode_pending_mapping reason=no_matching_service"
                )
                scheduleHIDMappingRecoveryIfNeeded()
            } else {
                voiceMappingVerificationFailed =
                    voiceMappingVerificationFailed || voiceFunctionMapper.lastApplyFailedVerification
                voiceTapSession.setEnabled(canEnableTapWithoutHardwareVoiceNeutralization)
                powerKeySuppressed = applyVoiceFunctionMapping(
                    neutralizeVoiceKey: false,
                    suppressPowerKey: shouldSuppressPowerKey
                )
                if !voiceFunctionMapper.isApplied {
                    voiceShortcutStatus = LocalizedMessage("voice_button.status.waiting")
                }
                AppLogger.shared.write(
                    "VOICE TAP mode_preserved reason=voice_mapping_failed " +
                        "hardware_fallback=\(voiceFunctionMapper.isApplied) " +
                        "power_suppressed=\(powerKeySuppressed)"
                )
            }
        } else if requestedVoiceKeyMode != .function {
            powerKeySuppressed = applyVoiceFunctionMapping(
                neutralizeVoiceKey: true,
                suppressPowerKey: shouldSuppressPowerKey,
                force: forceRestartMonitors
            )
            if !voiceFunctionMapper.isVoiceKeyNeutralized, hasActiveHardwareVoiceKeyTarget() {
                if voiceFunctionMapper.hasMatchingServices {
                    if isStreaming {
                        voiceShortcutStatus = LocalizedMessage("voice_button.status.waiting")
                        AppLogger.shared.write(
                            "VOICE KEY mode_preserved reason=voice_active_mapping_failed " +
                                "mode=\(requestedVoiceKeyMode.rawValue)"
                        )
                    } else if canFallbackVoiceKeyMode && !settings.isTestingVoiceTrigger && !configuredATVVRemote {
                        settings.voiceKeyMode = .function
                        powerKeySuppressed = applyVoiceFunctionMapping(
                            neutralizeVoiceKey: false,
                            suppressPowerKey: shouldSuppressPowerKey
                        )
                        AppLogger.shared.write(
                            "VOICE KEY mode_fallback reason=voice_mapping_failed " +
                                "mode=\(requestedVoiceKeyMode.rawValue)"
                        )
                    } else if canFallbackVoiceKeyMode && !settings.isTestingVoiceTrigger && configuredATVVRemote {
                        voiceMappingVerificationFailed =
                            voiceMappingVerificationFailed || voiceFunctionMapper.lastApplyFailedVerification
                        powerKeySuppressed = applyVoiceFunctionMapping(
                            neutralizeVoiceKey: false,
                            suppressPowerKey: shouldSuppressPowerKey
                        )
                        voiceShortcutStatus = LocalizedMessage("voice_button.status.waiting")
                        AppLogger.shared.write(
                            "VOICE KEY mode_preserved reason=atvv_remote_configured " +
                                "mode=\(requestedVoiceKeyMode.rawValue) " +
                                "hardware_fallback=\(voiceFunctionMapper.isApplied) " +
                                "power_suppressed=\(powerKeySuppressed)"
                        )
                    } else {
                        voiceShortcutStatus = LocalizedMessage("voice_button.status.waiting")
                        AppLogger.shared.write(
                            "VOICE KEY mode_preserved reason=voice_start_mapping_failed " +
                                "mode=\(requestedVoiceKeyMode.rawValue)"
                        )
                    }
                } else if !accessibilityGranted {
                    voiceShortcutStatus = LocalizedMessage(
                        "connection.voice_key_mode.command_permission"
                    )
                    AppLogger.shared.write(
                        "VOICE KEY mode_pending_permission_and_mapping " +
                            "mode=\(requestedVoiceKeyMode.rawValue)"
                    )
                } else {
                    voiceShortcutStatus = LocalizedMessage("voice_button.status.waiting")
                    AppLogger.shared.write(
                        "VOICE KEY mode_pending_mapping reason=no_matching_service " +
                            "mode=\(requestedVoiceKeyMode.rawValue)"
                    )
                }
            } else if !accessibilityGranted {
                voiceShortcutStatus = LocalizedMessage(
                    "connection.voice_key_mode.command_permission"
                )
                AppLogger.shared.write(
                    "VOICE KEY mode_pending_permission mode=\(requestedVoiceKeyMode.rawValue)"
                )
            }
        } else {
            voiceTapSession.setEnabled(false)
            powerKeySuppressed = applyVoiceFunctionMapping(
                neutralizeVoiceKey: false,
                suppressPowerKey: shouldSuppressPowerKey,
                force: forceRestartMonitors
            )
            if needsTapController, !accessibilityGranted {
                voiceShortcutStatus = LocalizedMessage(
                    "connection.voice_key_mode.command_permission"
                )
                AppLogger.shared.write("VOICE TAP mode_pending_permission")
            }
        }
        startHIDMonitors(
            powerKeySuppressed: powerKeySuppressed,
            forceRestart: forceRestartMonitors,
            permissionSnapshot: permissionSnapshot
        )
        let verificationFailed = voiceFunctionMapper.lastApplyFailedVerification || voiceMappingVerificationFailed
        completeHIDMappingRecoveryIfNeeded(verificationFailed: verificationFailed)
        if verificationFailed {
            scheduleHIDMappingRecoveryIfNeeded(verificationFailed: true)
        } else if hasMissingNativeHIDMappingServices {
            scheduleHIDMappingRecoveryIfNeeded()
        }
        refreshVoiceKeyCompatibilityWarning()
    }

    var readyBluetoothBridges: [BluetoothRemoteBridge] {
        var candidateBridges = Array(connections.bridges.values)
        if let discoveryBridge = connections.discoveryBridge {
            candidateBridges.append(discoveryBridge)
        }
        return candidateBridges.filter { bridge in
            if case .ready = connections.states[ObjectIdentifier(bridge)] {
                return true
            }
            return false
        }
    }

    private func resolvedModel(for bridge: BluetoothRemoteBridge) -> RemoteModel? {
        if let identifiedModel = bridge.identifiedModel, identifiedModel != .unknown {
            return identifiedModel
        }
        if let profileID = remoteProfileID(for: bridge),
           let profile = settings.remoteDeviceProfiles.first(where: { $0.id == profileID }),
           profile.model != .unknown {
            return profile.model
        }
        return nil
    }

    var hasReadyATVVRemote: Bool {
        readyBluetoothBridges.contains { resolvedModel(for: $0)?.isATVVRemote == true }
    }

    private var hasConfiguredATVVRemote: Bool {
        settings.remoteDeviceProfiles.contains { $0.model.isATVVRemote }
    }

    private var hasReadyHardwareVoiceKeyRemote: Bool {
        readyBluetoothBridges.contains { bridge in
            let model = resolvedModel(for: bridge) ?? .unknown
            return RemoteCatalog.descriptor(for: model).hasHardwareVoiceKey
        }
    }

    private var hasConfiguredHardwareVoiceKeyRemote: Bool {
        settings.remoteDeviceProfiles.contains {
            RemoteCatalog.descriptor(for: $0.model).hasHardwareVoiceKey
        }
    }

    var readyNativeHIDMappingFamilies: Set<RemoteHIDMappingFamily> {
        Set(readyBluetoothBridges.compactMap(nativeHIDMappingFamily(for:)))
    }

    /// Ready native-mapping families currently absent from `IOHIDEventSystem`.
    /// Tracked per `RemoteHIDMappingFamily` rather than per-device count because one physical
    /// remote can publish multiple `IOHIDEventService` entries without exposing a CoreBluetooth UUID.
    var missingNativeHIDMappingFamilies: Set<RemoteHIDMappingFamily> {
        readyNativeHIDMappingFamilies.subtracting(voiceFunctionMapper.appliedFamilies)
    }

    var hasMissingNativeHIDMappingServices: Bool {
        !missingNativeHIDMappingFamilies.isEmpty
    }

    func nativeHIDMappingFamily(for bridge: BluetoothRemoteBridge) -> RemoteHIDMappingFamily? {
        guard let model = resolvedModel(for: bridge) else {
            return .xiaomi
        }
        return model.hidMappingFamily
    }

    /// Grants a fresh retry budget after a previous missing-service or verification-failure
    /// recovery exhausted, e.g. when a native remote becomes ready or a late HID candidate arrives.
    func resetExhaustedMissingHIDMappingRecoveryIfNeeded() {
        guard hidMappingRecoveryWorkItem == nil else { return }
        if hidMappingRecoveryAttempt >= HIDMappingRecoveryPolicy.retryDelays.count {
            hidMappingRecoveryAttempt = 0
            hidMappingRecoveryExhaustedLogged = false
        }
        if hidVerificationRecoveryAttempt >= HIDMappingRecoveryPolicy.retryDelays.count {
            hidVerificationRecoveryAttempt = 0
            hidVerificationRecoveryExhaustedLogged = false
        }
    }

    func scheduleHIDMappingRecoveryIfNeeded(verificationFailed: Bool = false) {
        guard !audio.suspensionState.suspendsHIDMonitoring else {
            cancelHIDMappingRecovery(reason: "system_suspended")
            return
        }
        let readyNativeFamilies = readyNativeHIDMappingFamilies
        let missingNativeFamilies = missingNativeHIDMappingFamilies
        if !verificationFailed, readyNativeFamilies.isEmpty {
            if hidVerificationRecoveryAttempt == 0 {
                cancelHIDMappingRecovery(reason: "no_native_mapping_ready_remote")
            }
            return
        }
        if verificationFailed {
            let permissions = currentPermissionSnapshot().monitoringPermissions
            guard permissions.inputMonitoringGranted, permissions.accessibilityGranted else { return }
        }
        guard hidMappingRecoveryWorkItem == nil else { return }
        let delay: TimeInterval?
        if verificationFailed {
            delay = HIDMappingRecoveryPolicy.verificationFailedRetryDelay(
                forAttempt: hidVerificationRecoveryAttempt,
                started: started
            )
        } else {
            delay = HIDMappingRecoveryPolicy.retryDelay(
                forAttempt: hidMappingRecoveryAttempt,
                started: started,
                readyBridgeCount: readyNativeFamilies.count,
                hasMatchingServices: missingNativeFamilies.isEmpty
            )
        }
        let missingFamiliesText = missingNativeFamilies.map(\.rawValue).sorted().joined(separator: ",")
        guard let delay else {
            if !verificationFailed,
               started,
               !readyNativeFamilies.isEmpty,
               !missingNativeFamilies.isEmpty,
               hidMappingRecoveryAttempt == HIDMappingRecoveryPolicy.retryDelays.count,
               !hidMappingRecoveryExhaustedLogged {
                hidMappingRecoveryExhaustedLogged = true
                AppLogger.shared.write(
                    "HID MAPPING RECOVERY exhausted attempts=\(hidMappingRecoveryAttempt) " +
                        "ready_bridges=\(readyNativeFamilies.count) " +
                        "missing_families=\(missingFamiliesText)"
                )
            } else if verificationFailed,
                      started,
                      hidVerificationRecoveryAttempt == HIDMappingRecoveryPolicy.retryDelays.count,
                      !hidVerificationRecoveryExhaustedLogged {
                hidVerificationRecoveryExhaustedLogged = true
                AppLogger.shared.write(
                    "HID MAPPING RECOVERY verification_exhausted attempts=\(hidVerificationRecoveryAttempt)"
                )
            }
            return
        }

        let attempt: Int
        if verificationFailed {
            attempt = hidVerificationRecoveryAttempt + 1
            hidVerificationRecoveryAttempt = attempt
        } else {
            attempt = hidMappingRecoveryAttempt + 1
            hidMappingRecoveryAttempt = attempt
        }
        hidMappingRecoveryGeneration &+= 1
        let generation = hidMappingRecoveryGeneration
        let workItem = DispatchWorkItem { [weak self] in
            guard let self, self.hidMappingRecoveryGeneration == generation else { return }
            self.hidMappingRecoveryWorkItem = nil
            guard self.started,
                  !self.audio.suspensionState.suspendsHIDMonitoring
            else {
                self.cancelHIDMappingRecovery(reason: "conditions_changed")
                return
            }
            if verificationFailed {
                let permissions = self.currentPermissionSnapshot().monitoringPermissions
                guard permissions.inputMonitoringGranted,
                      permissions.accessibilityGranted else {
                    self.cancelHIDMappingRecovery(reason: "conditions_changed")
                    return
                }
            } else {
                guard !self.readyNativeHIDMappingFamilies.isEmpty,
                      self.hasMissingNativeHIDMappingServices else {
                    self.cancelHIDMappingRecovery(reason: "conditions_changed")
                    return
                }
            }
            guard self.canRefreshHIDMappingsNow else {
                // Voice is active or awaiting teardown; defer catch-up until voice becomes idle.
                self.pendingHIDServiceMappingRefresh = true
                return
            }
            let currentMissing = self.missingNativeHIDMappingFamilies.map(\.rawValue).sorted().joined(separator: ",")
            AppLogger.shared.write(
                "HID MAPPING RECOVERY applying attempt=\(attempt) " +
                    "verification_failed=\(verificationFailed) " +
                    "ready_bridges=\(self.readyNativeHIDMappingFamilies.count) " +
                    "missing_families=\(currentMissing)"
            )
            self.applyHIDSettings()
            if !verificationFailed, self.hasMissingNativeHIDMappingServices {
                self.scheduleHIDMappingRecoveryIfNeeded()
            }
        }
        hidMappingRecoveryWorkItem = workItem
        AppLogger.shared.write(
            "HID MAPPING RECOVERY scheduled attempt=\(attempt) " +
                "verification_failed=\(verificationFailed) " +
                "delay_ms=\(Int(delay * 1_000)) ready_bridges=\(readyNativeFamilies.count) " +
                "missing_families=\(missingFamiliesText)"
        )
        scheduleHIDMappingRecovery(delay, workItem)
    }

    private func completeHIDMappingRecoveryIfNeeded(verificationFailed: Bool) {
        guard voiceFunctionMapper.hasMatchingServices,
              !hasMissingNativeHIDMappingServices
        else { return }
        if verificationFailed {
            if hidMappingRecoveryAttempt > 0 {
                hidMappingRecoveryAttempt = 0
                hidMappingRecoveryExhaustedLogged = false
                if hidVerificationRecoveryAttempt == 0, hidMappingRecoveryWorkItem != nil {
                    hidMappingRecoveryGeneration &+= 1
                    hidMappingRecoveryWorkItem?.cancel()
                    hidMappingRecoveryWorkItem = nil
                }
            }
            return
        }
        guard hidMappingRecoveryWorkItem != nil
            || hidMappingRecoveryAttempt > 0
            || hidVerificationRecoveryAttempt > 0
        else { return }
        let attempts = hidMappingRecoveryAttempt
        let verificationAttempts = hidVerificationRecoveryAttempt
        hidMappingRecoveryGeneration &+= 1
        hidMappingRecoveryWorkItem?.cancel()
        hidMappingRecoveryWorkItem = nil
        hidMappingRecoveryAttempt = 0
        hidMappingRecoveryExhaustedLogged = false
        hidVerificationRecoveryAttempt = 0
        hidVerificationRecoveryExhaustedLogged = false
        AppLogger.shared.write(
            "HID MAPPING RECOVERY completed attempts=\(attempts) " +
                "verification_attempts=\(verificationAttempts) " +
                "matched=\(voiceFunctionMapper.matchedServiceCount)"
        )
    }

    func cancelHIDMappingRecovery(reason: String) {
        guard hidMappingRecoveryWorkItem != nil || hidMappingRecoveryAttempt > 0 || hidVerificationRecoveryAttempt > 0 else { return }
        let attempts = hidMappingRecoveryAttempt
        hidMappingRecoveryGeneration &+= 1
        hidMappingRecoveryWorkItem?.cancel()
        hidMappingRecoveryWorkItem = nil
        hidMappingRecoveryAttempt = 0
        hidMappingRecoveryExhaustedLogged = false
        hidVerificationRecoveryAttempt = 0
        hidVerificationRecoveryExhaustedLogged = false
        AppLogger.shared.write(
            "HID MAPPING RECOVERY cancelled reason=\(reason) attempts=\(attempts)"
        )
    }

    func startHIDMonitors(
        powerKeySuppressed: Bool,
        forceRestart: Bool = false,
        permissionSnapshot: HIDPermissionSnapshot? = nil
    ) {
        guard !audio.suspensionState.suspendsHIDMonitoring else {
            stopHIDMonitors()
            hidMonitoringInterrupted = true
            return
        }
        let permissions = permissionSnapshot ?? currentPermissionSnapshot()
        let allowedLocationIDs: Set<UInt32>? = voiceFunctionMapper.powerSuppressedLocationIDs
        let targets = settings.remoteDeviceProfiles.compactMap { profile -> HIDMonitorTargetConfiguration? in
            guard let fingerprint = profile.hidFingerprint else { return nil }
            return HIDMonitorTargetConfiguration(
                profileID: profile.id,
                fingerprint: fingerprint,
                model: profile.model
            )
        }
        let desiredConfiguration = HIDMonitoringConfiguration(
            powerKeySuppressed: powerKeySuppressed,
            waitForMatchingServices: !voiceFunctionMapper.hasMatchingServices,
            allowedLocationIDs: allowedLocationIDs,
            targets: targets,
            compatibleHIDIdentities: settings.compatibleHIDIdentities(for: .allSupported),
            // Re-enumerate already connected devices when the wizard changes the shared-ID policy.
            sharedHIDSetupFamily: settings.sharedHIDSetupFamily,
            monitoringPermissions: permissions.monitoringPermissions
        )
        if canReuseRunningHIDMonitors(for: desiredConfiguration, forceRestart: forceRestart) {
            hidPowerKeySuppressed = powerKeySuppressed
            hidAllowedLocationIDs = allowedLocationIDs
            synchronizeBTLEServerLogSource()
            return
        }

        stopHIDMonitors()
        hidPowerKeySuppressed = powerKeySuppressed
        hidAllowedLocationIDs = allowedLocationIDs
        let filterStarted = permissions.canMonitor ? hidEventSuppressor.start() : false
        hidFilterFailureState = (permissions.canMonitor && !filterStarted && hidEventSuppressor.didTapCreationFailDespitePermissions)
            ? .tapCreateFailed
            : .none
        if permissions.canMonitor, !filterStarted {
            AppLogger.shared.write(
                "HID FILTER start_failed tap_create_denied=\(hidEventSuppressor.didTapCreationFailDespitePermissions) " +
                    "input_monitoring=\(permissions.inputMonitoringGranted) " +
                    "accessibility=\(permissions.accessibilityGranted)"
            )
        }
        for target in targets {
            vendorGATTMonitors.removeValue(forKey: target.profileID)?.stop()
            let monitor = makeHIDMonitor(
                profileID: target.profileID,
                targetFingerprint: target.fingerprint
            )
            hidMonitors[target.fingerprint] = monitor
            monitor.start(
                powerKeySuppressed: powerKeySuppressed,
                allowedLocationIDs: allowedLocationIDs,
                waitForMatchingServices: desiredConfiguration.waitForMatchingServices
            )
        }
        startHIDDiscoveryIfNeeded()
        let monitors = Array(hidMonitors.values) + (discoveryHIDMonitor.map { [$0] } ?? [])
        let allMonitorsHealthy = !monitors.isEmpty && monitors.allSatisfy { $0.isMonitoring }
        let suppressorHealthy = hidEventSuppressor.isRunning
        if allMonitorsHealthy, suppressorHealthy {
            hidMonitoringInterrupted = false
            appliedHIDMonitoringConfiguration = desiredConfiguration
        }
        synchronizeBTLEServerLogSource()
        refreshRuntimePermissionDiagnosis(trigger: "hid_monitors_started")
    }

    private func canReuseRunningHIDMonitors(
        for desiredConfiguration: HIDMonitoringConfiguration,
        forceRestart: Bool
    ) -> Bool {
        guard !forceRestart,
              !hidMonitoringInterrupted,
              appliedHIDMonitoringConfiguration == desiredConfiguration
        else { return false }
        let expectedFingerprints = Set(desiredConfiguration.targets.map(\.fingerprint))
        guard Set(hidMonitors.keys) == expectedFingerprints,
              let discoveryHIDMonitor
        else { return false }
        let monitors = Array(hidMonitors.values) + [discoveryHIDMonitor]
        let suppressorHealthy = hidEventSuppressor.isRunning
        return monitors.allSatisfy { $0.isMonitoring } && suppressorHealthy
    }

    func scheduleHIDFilterRetry(
        after delay: TimeInterval = 30,
        schedule: (TimeInterval, DispatchWorkItem) -> Void = { delay, work in
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
    ) {
        cancelHIDFilterRetry()
        let token = UUID()
        hidFilterRetryToken = token
        let retry = DispatchWorkItem { [weak self] in
            guard let self, self.hidFilterRetryToken == token else { return }
            self.hidFilterRetryToken = nil
            self.hidFilterRetryWorkItem = nil
            guard self.started,
                  self.hidMonitoringInterrupted,
                  self.hidFilterFailureState == .systemDisabled
            else { return }
            self.refreshHIDAfterPermissionChange()
        }
        hidFilterRetryWorkItem = retry
        schedule(delay, retry)
    }

    func cancelHIDFilterRetry() {
        hidFilterRetryToken = nil
        hidFilterRetryWorkItem?.cancel()
        hidFilterRetryWorkItem = nil
    }

    func stopHIDMonitors() {
        // Detach the blocking event tap before any synchronous IOKit close.
        cancelHIDFilterRetry()
        appliedHIDMonitoringConfiguration = nil
        appSwitcherCoordinator.cancelAll()
        hidEventSuppressor.stop()
        hidMonitors.values.forEach { $0.stop() }
        btleLogMonitors.values.forEach { $0.stop() }
        vendorGATTMonitors.values.forEach { $0.stop() }
        discoveryHIDMonitor?.stop()
        hidMonitors.removeAll()
        btleLogMonitors.removeAll()
        vendorGATTMonitors.removeAll()
        activeVendorGATTButtonMonitors.removeAll()
        discoveryHIDMonitor = nil
        hidStatusByProfileID.removeAll()
        remoteInput.activeRemoteButtons = []
        remoteInput.lastObservedRemoteButtonReport = nil
        synchronizeBTLEServerLogSource()
    }

    func applyBluetoothLoggingProfileStatus(_ status: BluetoothLoggingProfileStatus) {
        bluetoothLoggingProfileStatus = status
        synchronizeBTLEServerLogSource()
    }

    func refreshBluetoothLoggingProfileStatus(coalescingIfInFlight: Bool = true) {
        if coalescingIfInFlight,
           bluetoothLoggingProfileRefreshTask != nil,
           bluetoothLoggingProfileRefreshInFlightGeneration == bluetoothLoggingProfileStatusGeneration {
            return
        }
        bluetoothLoggingProfileRefreshTask?.cancel()
        bluetoothLoggingProfileStatusGeneration &+= 1
        let generation = bluetoothLoggingProfileStatusGeneration
        bluetoothLoggingProfileRefreshInFlightGeneration = generation
        let provider = bluetoothLoggingProfileStatusProvider
        bluetoothLoggingProfileRefreshTask = Task { [weak self] in
            let status = await provider()
            await MainActor.run {
                guard let self,
                      !Task.isCancelled,
                      self.bluetoothLoggingProfileStatusGeneration == generation
                else { return }
                self.bluetoothLoggingProfileRefreshTask = nil
                self.bluetoothLoggingProfileRefreshInFlightGeneration = nil
                self.applyBluetoothLoggingProfileStatus(status)
            }
        }
    }

    private enum BTLEServerLogRedactionPolicy {
        static let unattributedRefreshInterval: TimeInterval = 10.0
    }

    func startBluetoothLoggingProfileMonitorIfNeeded() {
        guard bluetoothLoggingProfileMonitorTask == nil else { return }
        let interval = bluetoothLoggingProfileCheckIntervalNanoseconds
        bluetoothLoggingProfileMonitorTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: interval)
                guard !Task.isCancelled else { break }
                let shouldContinue = await MainActor.run { [weak self] () -> Bool in
                    guard let self, self.isBTLEServerLogSourceActive(for: nil) else {
                        return false
                    }
                    self.refreshBluetoothLoggingProfileStatus(coalescingIfInFlight: true)
                    return true
                }
                if !shouldContinue { break }
            }
            await MainActor.run { [weak self] in
                self?.bluetoothLoggingProfileMonitorTask = nil
            }
        }
    }

    func stopBluetoothLoggingProfileMonitor() {
        bluetoothLoggingProfileMonitorTask?.cancel()
        bluetoothLoggingProfileMonitorTask = nil
    }

    func recheckBluetoothLoggingProfile() {
        btleServerLogRedactedObserved = false
        lastUnattributedRedactionProfileRefreshAt = nil
        bluetoothLoggingProfileStatus = .unknown
        stopBTLEServerLogSource(clearingRedactedObservation: true)
        for bridge in connections.bridges.values {
            learnSelectedRemoteHIDIdentity(bridge)
        }
        refreshBluetoothLoggingProfileStatus(coalescingIfInFlight: false)
    }

    func setG9N9NBluetoothLogRecoveryEnabled(_ enabled: Bool) {
        guard settings.g9n9nBluetoothLogRecoveryEnabled != enabled else {
            synchronizeBTLEServerLogSource()
            return
        }
        settings.g9n9nBluetoothLogRecoveryEnabled = enabled
        AppLogger.shared.write("SETTINGS G9N9N_BTLE_LOG enabled=\(enabled)")
        if enabled {
            btleServerLogRedactedObserved = false
            lastUnattributedRedactionProfileRefreshAt = nil
            bluetoothLoggingProfileStatus = .unknown
            stopBTLEServerLogSource(clearingRedactedObservation: true)
            for bridge in connections.bridges.values {
                learnSelectedRemoteHIDIdentity(bridge)
            }
            refreshBluetoothLoggingProfileStatus(coalescingIfInFlight: false)
        } else {
            bluetoothLoggingProfileStatusGeneration &+= 1
            bluetoothLoggingProfileRefreshTask?.cancel()
            bluetoothLoggingProfileRefreshTask = nil
            bluetoothLoggingProfileRefreshInFlightGeneration = nil
            stopBTLEServerLogSource(clearingRedactedObservation: true)
        }
    }

    enum BTLEServerLogDispatchTarget: Equatable {
        case boundMonitor(fingerprint: String, profileID: UUID)
        case btleLogMonitor(profileID: UUID, model: RemoteModel)
        case drop(reason: String)
    }

    static func btleLogRecoveryTargetPeripherals(
        profiles: [RemoteDeviceProfile],
        isOnboardingComplete: Bool,
        onboardingControlSource: OnboardingControlSource,
        selectedProfileID: UUID?
    ) -> Set<UUID> {
        var targets = Set(
            profiles
                .filter {
                    ($0.model == .googleTVG10 && $0.bluetoothIdentifier != nil) ||
                        (RemoteCatalog.descriptor(for: $0.model).supportsBluetoothLogKeyRecovery &&
                            ($0.effectiveHIDInputMode == .bluetoothLogRecovery ||
                                (isOnboardingComplete && $0.canTryChromecastLogRecovery(selectedProfileID: selectedProfileID))))
                }
                .compactMap(\.bluetoothIdentifier)
        )
        if !isOnboardingComplete,
           RemoteCatalog.descriptor(for: onboardingControlSource)?.supportsBluetoothLogKeyRecovery == true,
           let selectedProfileID,
           let selected = profiles.first(where: {
               $0.id == selectedProfileID &&
                   RemoteCatalog.descriptor(for: $0.model).supportsBluetoothLogKeyRecovery
           }),
           let bluetoothID = selected.bluetoothIdentifier {
            targets.insert(bluetoothID)
        }
        return targets
    }

    static func resolveBTLEServerLogDispatchTarget(
        peripheral: UUID,
        profiles: [RemoteDeviceProfile],
        boundMonitorFingerprints: Set<String>,
        btleLogMonitorProfileIDs: Set<UUID> = [],
        isOnboardingComplete: Bool,
        onboardingControlSource: OnboardingControlSource,
        selectedProfileID: UUID?
    ) -> BTLEServerLogDispatchTarget {
        guard let profile = profiles.first(where: {
            RemoteCatalog.descriptor(for: $0.model).supportsBluetoothLogKeyRecovery &&
                $0.bluetoothIdentifier == peripheral
        }) else {
            return .drop(reason: "no_matching_profile")
        }
        let eligible = profile.model == .googleTVG10 ||
            profile.effectiveHIDInputMode == .bluetoothLogRecovery ||
            (isOnboardingComplete && profile.canTryChromecastLogRecovery(selectedProfileID: selectedProfileID)) ||
            (!isOnboardingComplete &&
                RemoteCatalog.descriptor(for: onboardingControlSource)?.supportsBluetoothLogKeyRecovery == true &&
                profile.id == selectedProfileID)
        guard eligible else {
            return .drop(reason: "native_full_mode")
        }
        if let fingerprint = profile.hidFingerprint {
            guard boundMonitorFingerprints.contains(fingerprint) else {
                return .drop(reason: "bound_monitor_unavailable")
            }
            return .boundMonitor(fingerprint: fingerprint, profileID: profile.id)
        }
        guard btleLogMonitorProfileIDs.contains(profile.id) else {
            return .drop(reason: "unbound_hid_profile")
        }
        return .btleLogMonitor(profileID: profile.id, model: profile.model)
    }

    func stopBTLEServerLogSource(clearingRedactedObservation: Bool) {
        btleServerReportLogGeneration &+= 1
        stopBluetoothLoggingProfileMonitor()
        if btleServerReportLogSource != nil {
            btleServerReportLogSource?.stop()
            btleServerReportLogSource = nil
            AppLogger.shared.write("HID BTLE_LOG source=stopped")
        }
        hidMonitors.values.forEach { $0.cancelBTLEServerLogInteractions() }
        btleLogMonitors.values.forEach {
            $0.cancelBTLEServerLogInteractions()
            $0.stop()
        }
        btleLogMonitors.removeAll()
        if clearingRedactedObservation {
            btleServerLogRedactedObserved = false
        }
    }

    private func synchronizeBTLEServerLogMonitors(targetPeripherals: Set<UUID>) {
        let eligibleProfileIDs = Set(
            settings.remoteDeviceProfiles.compactMap { profile -> UUID? in
                guard RemoteCatalog.descriptor(for: profile.model).supportsBluetoothLogKeyRecovery,
                      profile.hidFingerprint == nil,
                      let bleID = profile.bluetoothIdentifier,
                      targetPeripherals.contains(bleID)
                else { return nil }
                return profile.id
            }
        )
        for profileID in Array(btleLogMonitors.keys) where !eligibleProfileIDs.contains(profileID) {
            btleLogMonitors.removeValue(forKey: profileID)?.stop()
        }
        for profileID in eligibleProfileIDs where btleLogMonitors[profileID] == nil {
            btleLogMonitors[profileID] = makeHIDMonitor(
                profileID: profileID,
                targetFingerprint: nil
            )
        }
    }

    func isBTLEServerLogSourceActive(for sourceGeneration: UInt64?) -> Bool {
        guard started,
              settings.g9n9nBluetoothLogRecoveryEnabled,
              !audio.suspensionState.suspendsHIDMonitoring,
              btleServerReportLogSource != nil
        else { return false }
        if let sourceGeneration {
            return sourceGeneration == btleServerReportLogGeneration
        }
        return true
    }

    func synchronizeBTLEServerLogSource() {
        let permissions = currentPermissionSnapshot()
        let chromecastPeripherals = Self.btleLogRecoveryTargetPeripherals(
            profiles: settings.remoteDeviceProfiles,
            isOnboardingComplete: settings.isOnboardingComplete,
            onboardingControlSource: settings.onboardingControlSource,
            selectedProfileID: settings.selectedRemoteProfileID
        )
        let shouldRun = started &&
            settings.g9n9nBluetoothLogRecoveryEnabled &&
            !audio.suspensionState.suspendsHIDMonitoring &&
            permissions.inputMonitoringGranted &&
            permissions.accessibilityGranted &&
            bluetoothLoggingProfileStatus == .installed &&
            !btleServerLogRedactedObserved &&
            !chromecastPeripherals.isEmpty
        guard shouldRun else {
            let shouldClearRedacted = !started || !settings.g9n9nBluetoothLogRecoveryEnabled
            stopBTLEServerLogSource(clearingRedactedObservation: shouldClearRedacted)
            return
        }
        synchronizeBTLEServerLogMonitors(targetPeripherals: chromecastPeripherals)
        let padded = Set(settings.remoteDeviceProfiles.compactMap { profile -> UUID? in
            guard profile.model == .chromecastVoiceRemote, btleLogMonitors[profile.id] != nil else { return nil }
            return profile.bluetoothIdentifier
        })
        let googleTVG10Peripherals = Set(settings.remoteDeviceProfiles.compactMap { profile -> UUID? in
            guard profile.model == .googleTVG10,
                  let bluetoothID = profile.bluetoothIdentifier,
                  chromecastPeripherals.contains(bluetoothID)
            else { return nil }
            return bluetoothID
        })
        if let existing = btleServerReportLogSource {
            existing.updatePeripherals(chromecastPeripherals, padded: padded, googleTVG10: googleTVG10Peripherals)
            startBluetoothLoggingProfileMonitorIfNeeded()
            return
        }
        btleServerReportLogGeneration &+= 1
        let generation = btleServerReportLogGeneration
        let source = btleServerReportLogSourceFactory(
            chromecastPeripherals,
            { message in
                DispatchQueue.main.async {
                    AppLogger.shared.write(message)
                }
            },
            { [weak self] attributed in
                MainActor.assumeIsolated {
                    self?.handleAttributedBTLEServerReport(attributed, sourceGeneration: generation)
                }
            },
            { [weak self] observation in
                MainActor.assumeIsolated {
                    self?.handleRedactedBTLEServerReport(observation, sourceGeneration: generation)
                }
            }
        )
        btleServerReportLogSource = source
        source.updatePeripherals(chromecastPeripherals, padded: padded, googleTVG10: googleTVG10Peripherals)
        source.start()
        startBluetoothLoggingProfileMonitorIfNeeded()
    }

    func handleAttributedBTLEServerReport(
        _ attributed: BTLEServerReportLog.AttributedReport,
        sourceGeneration: UInt64? = nil
    ) {
        guard isBTLEServerLogSourceActive(for: sourceGeneration) else { return }
        let dispatchTarget = Self.resolveBTLEServerLogDispatchTarget(
            peripheral: attributed.peripheral,
            profiles: settings.remoteDeviceProfiles,
            boundMonitorFingerprints: Set(hidMonitors.keys),
            btleLogMonitorProfileIDs: Set(btleLogMonitors.keys),
            isOnboardingComplete: settings.isOnboardingComplete,
            onboardingControlSource: settings.onboardingControlSource,
            selectedProfileID: settings.selectedRemoteProfileID
        )
        switch dispatchTarget {
        case let .boundMonitor(fingerprint, _):
            guard attributed.data.count != G9N9NProtocol.paddedLogReportLength else {
                AppLogger.shared.write("HID BTLE_LOG report_unrouted reason=padded_report_bound_hid id=\(attributed.reportID)")
                return
            }
            guard let targetMonitor = hidMonitors[fingerprint] else { return }
            btleServerLogRedactedObserved = false
            if bluetoothLoggingProfileStatus != .installed {
                bluetoothLoggingProfileStatus = .installed
            }
            if attributed.isAmbiguousReleaseCancellation {
                targetMonitor.cancelBTLEServerLogInteractions()
                AppLogger.shared.write("HID BTLE_LOG ambiguous_release_cancelled id=\(attributed.reportID)")
            } else {
                targetMonitor.handleBTLEServerLogReport(reportID: attributed.reportID, data: attributed.data)
            }
        case let .btleLogMonitor(profileID, model):
            guard attributed.data.count != G9N9NProtocol.paddedLogReportLength || model == .chromecastVoiceRemote else {
                AppLogger.shared.write(
                    "HID BTLE_LOG report_unrouted reason=padded_report_unsupported_model " +
                        "id=\(attributed.reportID) model=\(model.rawValue)"
                )
                return
            }
            guard let targetMonitor = btleLogMonitors[profileID] else { return }
            btleServerLogRedactedObserved = false
            if bluetoothLoggingProfileStatus != .installed {
                bluetoothLoggingProfileStatus = .installed
            }
            if attributed.isAmbiguousReleaseCancellation {
                targetMonitor.cancelBTLEServerLogInteractions()
                AppLogger.shared.write("HID BTLE_LOG ambiguous_release_cancelled id=\(attributed.reportID)")
            } else {
                targetMonitor.handleBluetoothOnlyBTLEServerLogReport(
                    reportID: attributed.reportID,
                    data: attributed.data,
                    model: model
                )
            }
        case let .drop(reason):
            if reason == "unbound_hid_profile", let bridge = connections.bridges[attributed.peripheral] {
                learnSelectedRemoteHIDIdentity(bridge)
            }
            AppLogger.shared.write("HID BTLE_LOG report_unrouted reason=\(reason) id=\(attributed.reportID)")
        }
    }

    func handleRedactedBTLEServerReport(
        _ observation: BTLEServerReportLog.RedactedObservation,
        sourceGeneration: UInt64? = nil,
        now: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) {
        guard isBTLEServerLogSourceActive(for: sourceGeneration) else { return }
        guard shouldPauseOnRedactedBTLEServerReport(observation, now: now) else {
            return
        }
        btleServerLogRedactedObserved = true
        stopBTLEServerLogSource(clearingRedactedObservation: false)
        if bluetoothLoggingProfileStatus != .notInstalled {
            refreshBluetoothLoggingProfileStatus(coalescingIfInFlight: true)
        }
        if now - lastBTLEServerLogRedactedAt >= 10 {
            lastBTLEServerLogRedactedAt = now
            let attribution = observation.peripheral == nil ? "unattributed" : "peripheral"
            AppLogger.shared.write(
                "HID BTLE_LOG redacted_report_observed id=\(observation.reportID) attribution=\(attribution) action=paused"
            )
        }
    }

    private func shouldPauseOnRedactedBTLEServerReport(
        _ observation: BTLEServerReportLog.RedactedObservation,
        now: TimeInterval
    ) -> Bool {
        if observation.peripheral != nil {
            return true
        }
        let shouldRefresh = lastUnattributedRedactionProfileRefreshAt.map {
            now - $0 >= BTLEServerLogRedactionPolicy.unattributedRefreshInterval
        } ?? true
        if shouldRefresh {
            lastUnattributedRedactionProfileRefreshAt = now
            refreshBluetoothLoggingProfileStatus(coalescingIfInFlight: true)
        }
        // Unrelated BLE HID traffic can emit unattributed `<private>` lines even after the user
        // installs the Bluetooth profile; ignore them while `.installed` remains confirmed.
        return bluetoothLoggingProfileStatus != .installed
    }

    /// Releases HID monitors, event taps, input-source observers, and pending recovery work
    /// while the system is sleeping or the console session is inactive.
    func suspendHIDMonitoring(reason: String) {
        cancelHIDMappingRecovery(reason: reason)
        stopHIDMonitors()
        preferredInputSourceMonitor.stop(preservingExplicitVoiceSession: false)
        hidFilterFailureState = .none
        hidMonitoringInterrupted = true
        refreshRuntimePermissionDiagnosis(trigger: "hid_suspended:\(reason)")
    }

    func startHIDDiscoveryIfNeeded() {
        guard discoveryHIDMonitor == nil else { return }
        guard !audio.suspensionState.suspendsHIDMonitoring else {
            hidMonitoringInterrupted = true
            return
        }
        let monitor = makeHIDMonitor(
            profileID: nil,
            targetFingerprint: nil,
            excludedFingerprints: { [weak self] in
                guard let self else { return [] }
                return Set(self.hidMonitors.keys)
            }
        )
        discoveryHIDMonitor = monitor
        monitor.start(
            powerKeySuppressed: hidPowerKeySuppressed,
            allowedLocationIDs: hidAllowedLocationIDs
        )
    }

    private func scheduleRemoteWakeRecovery(profileID: UUID, reason: String) {
        // Reconnection can publish readiness and rebuild HID monitors. Leave the input callback first.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.started,
                  let identifier = self.settings.remoteDeviceProfiles.first(where: { $0.id == profileID })?.bluetoothIdentifier
            else { return }
            self.connections.bridges[identifier]?.recoverAfterRemoteActivity(reason: reason)
        }
    }

    private func scheduleHIDServiceMappingRefreshIfNeeded() {
        guard started, !isTerminating else { return }
        guard !pendingHIDServiceMappingRefresh else { return }
        pendingHIDServiceMappingRefresh = true
        guard canRefreshHIDMappingsNow else { return }
        let generation = hidServiceMappingRefreshGeneration
        // Defer outside IOHIDManager callbacks before probing/reapplying IOHIDEventSystem mappings.
        _ = scheduleHIDServiceMappingRefresh(0) { [weak self] in
            guard let self,
                  self.started,
                  !self.isTerminating,
                  self.hidServiceMappingRefreshGeneration == generation
            else { return }
            self.flushPendingHIDServiceMappingRefreshIfNeeded()
        }
    }

    func flushPendingHIDServiceMappingRefreshIfNeeded(applyMappings: (() -> Void)? = nil) {
        guard pendingHIDServiceMappingRefresh, canRefreshHIDMappingsNow else { return }
        pendingHIDServiceMappingRefresh = false
        let requiresReapply = voiceFunctionMapper.needsReapply(
            suppressPowerKey: currentPermissionSnapshot().canMonitor,
            neutralizeVoiceKey: shouldNeutralizeNativeVoiceKey
        )
        if requiresReapply {
            if let applyMappings {
                applyMappings()
            } else {
                resetExhaustedMissingHIDMappingRecoveryIfNeeded()
                applyHIDSettings()
            }
        } else if applyMappings == nil, hasMissingNativeHIDMappingServices {
            resetExhaustedMissingHIDMappingRecoveryIfNeeded()
            scheduleHIDMappingRecoveryIfNeeded()
        }
    }

    private func resolveProfileIDForMonitor(
        _ monitor: HIDRemoteMonitor,
        profileID: UUID?,
        fingerprint: String,
        registerIfMissing: Bool
    ) -> UUID? {
        let existingProfileID = profileID ?? settings.profileID(forHIDFingerprint: fingerprint)
        guard let resolvedProfileID = existingProfileID
            ?? (registerIfMissing
                ? settings.registerHIDRemote(fingerprint: fingerprint, model: monitor.reportedModel)
                : nil)
        else { return nil }
        if existingProfileID == nil {
            appliedHIDMonitoringConfiguration = nil
            vendorGATTMonitors.removeValue(forKey: resolvedProfileID)?.stop()
            monitor.assignProfileID(resolvedProfileID)
            hidMonitors[fingerprint] = monitor
            if discoveryHIDMonitor === monitor {
                discoveryHIDMonitor = nil
                startHIDDiscoveryIfNeeded()
            }
        }
        return resolvedProfileID
    }

    func hidAccessMode(for profile: RemoteDeviceProfile) -> HIDDeviceAccessMode? {
        liveHIDMonitor(for: profile)?.deviceAccessMode
    }

    private func liveHIDMonitor(for profile: RemoteDeviceProfile) -> HIDRemoteMonitor? {
        guard let fingerprint = profile.hidFingerprint,
              let monitor = hidMonitors[fingerprint] ?? discoveryHIDMonitor,
              monitor.deviceFingerprint == fingerprint,
              monitor.profileID == nil || monitor.profileID == profile.id
        else { return nil }
        return monitor
    }

    func makeHIDMonitor(
        profileID: UUID?,
        targetFingerprint: String?,
        excludedFingerprints: @escaping () -> Set<String> = { [] },
        runtimePermissions: (() -> Bool)? = nil
    ) -> HIDRemoteMonitor {
        let monitorOwnerID = UUID()
        let monitor = HIDRemoteMonitor(
            settings: settings,
            enabledFamilies: .allSupported,
            profileID: profileID,
            targetFingerprint: targetFingerprint,
            excludedFingerprints: excludedFingerprints,
            eventSuppressor: hidEventSuppressor,
            ownsEventSuppressor: false,
            permissionSnapshot: { [weak self] in self?.currentPermissionSnapshot() ?? .current },
            runtimePermissions: runtimePermissions ?? { [weak self] in
                self?.currentPermissionSnapshot().canMonitor ?? false
            },
            actionPerformer: { [weak self] _, _, configured in
                self?.performExternalConfiguredAction(configured, sequenceOwnerID: monitorOwnerID) ?? false
            },
            appSwitcherCoordinator: appSwitcherCoordinator,
            switcherOwnerToken: monitorOwnerID
        )
        monitor.allowsDiscoveryInput = { [weak self, weak monitor] in
            guard let self, let monitor else { return false }
            return self.shouldDiscoverNewBluetoothRemotes ||
                (!self.settings.isOnboardingComplete && monitor.currentReportFamily == .xiaomi)
        }
        monitor.onboardingWindowIsActive = { [weak self] in
            self?.onboardingWindowIsActive() ?? true
        }
        monitor.onCandidateAvailable = { [weak self] in
            guard let self else { return }
            self.scheduleHIDServiceMappingRefreshIfNeeded()
            for bridge in self.connections.bridges.values {
                self.learnSelectedRemoteHIDIdentity(bridge)
                bridge.recoverSystemConnectedRemote(reason: "hid_candidate")
            }
        }
        monitor.onDeviceAccessModeWillChange = { [weak self, weak monitor] mode in
            self?.devicePresentation.objectWillChange.send()
            if mode == nil, let profileID = monitor?.profileID {
                self?.devicePresentation.hidDeviceClosed(for: profileID)
            }
        }
        monitor.onDeviceConnected = { [weak self] profileID, fingerprint in
            guard let self else { return }
            self.hidVerificationRecoveryAttempt = 0
            self.hidVerificationRecoveryExhaustedLogged = false
            self.scheduleHIDServiceMappingRefreshIfNeeded()
            guard let resolvedProfileID = profileID
                ?? self.settings.profileID(forHIDFingerprint: fingerprint) else { return }
            self.scheduleRemoteWakeRecovery(profileID: resolvedProfileID, reason: "hid_connected")
        }
        monitor.claimsRuntimeButton = { [weak self] profileID, button in
            self?.commonPhrases.claims(button, source: Self.commonPhraseHIDSource(profileID)) == true
        }
        monitor.onRuntimeButton = { [weak self] profileID, button, phase in
            self?.commonPhrases.handle(button, phase: phase, source: Self.commonPhraseHIDSource(profileID)) == true
        }
        monitor.onMonitoringInterrupted = { [weak self] in self?.hidMonitoringInterrupted = true }
        monitor.onInputReset = { [weak self] profileID in
            self?.commonPhrases.reset(source: Self.commonPhraseHIDSource(profileID))
        }
        monitor.onStatus = { [weak self, weak monitor] value in
            guard let self, let monitor else { return }
            if let profileID = monitor.profileID {
                self.hidStatusByProfileID[profileID] = value
            }
            let isReadyBridgeMonitor = monitor.profileID.map { profileID in
                self.readyBluetoothBridges.contains { self.remoteProfileID(for: $0) == profileID }
            } ?? false
            let isSelectedOrDiscovery = monitor.profileID == self.settings.selectedRemoteProfileID ||
                monitor.profileID == nil
            if isSelectedOrDiscovery {
                self.hidStatus = value
            }
            if isSelectedOrDiscovery || isReadyBridgeMonitor {
                self.refreshVoiceKeyCompatibilityWarning()
                self.refreshRuntimePermissionDiagnosis(trigger: "hid_status")
            }
        }
        monitor.onActiveButtons = { [weak self] profileID, buttons in
            guard let self, profileID == self.settings.selectedRemoteProfileID else { return }
            self.remoteInput.activeRemoteButtons = buttons
        }
        monitor.onButtonOrigins = { [weak self, weak monitor] profileID, buttons, origin in
            guard let self else { return }
            if self.isRemoteConnected(profileID) {
                self.devicePresentation.recordButtonOrigins(buttons, from: origin, for: profileID)
                return
            }
            // IOHID can wake up before the BLE voice connection. Only a live monitor
            // bound to this profile can attribute input during that interval.
            guard origin == .iohid, let monitor, monitor.deviceAccessMode != nil,
                  let profile = self.settings.remoteDeviceProfiles.first(where: { $0.id == profileID }),
                  self.liveHIDMonitor(for: profile) === monitor else { return }
            self.devicePresentation.recordButtonOrigins(buttons, from: origin, for: profileID, hasLiveHID: true)
        }
        monitor.onObservedButtonReport = { [weak self, weak monitor] profileID, buttons in
            guard let self, !buttons.isEmpty else { return }
            let origin = monitor?.currentReportOrigin ?? .iohid
            if let profileID, buttons.count == 1 {
                if origin == .btleServerLog {
                    if self.settings.recordBluetoothLogRecoveryIntegration(for: profileID) {
                        self.synchronizeBTLEServerLogSource()
                        AppLogger.shared.write(
                            "REMOTE HID input_mode=bluetooth_log_recovery reason=btle_log_observed profile=\(profileID.uuidString)"
                        )
                    }
                } else if origin == .iohid,
                          self.settings.recordNativeIOHIDIntegration(for: profileID) {
                    self.synchronizeBTLEServerLogSource()
                    AppLogger.shared.write(
                        "REMOTE HID input_mode=full reason=native_iohid_observed profile=\(profileID.uuidString)"
                    )
                }
            }
            self.remoteInput.lastObservedRemoteButtonReport = RemoteButtonObservation(
                profileID: profileID,
                buttons: buttons,
                origin: origin
            )
        }
        monitor.onNativeGoogleIOHIDVerified = { [weak self] profileID in
            guard let self else { return }
            if let profileID, self.settings.recordNativeIOHIDIntegration(for: profileID) {
                AppLogger.shared.write(
                    "REMOTE HID input_mode=full reason=native_iohid_verified profile=\(profileID.uuidString)"
                )
            }
            self.synchronizeBTLEServerLogSource()
        }
        monitor.onButtonPressed = { [weak self, weak monitor] profileID, fingerprint, button in
            guard let self, let monitor else {
                return profileID.map { ($0, true) }
            }
            let resolvedProfileID: UUID
            if let fingerprint {
                guard let resolved = self.resolveProfileIDForMonitor(
                    monitor,
                    profileID: profileID,
                    fingerprint: fingerprint,
                    registerIfMissing: monitor.allowsDiscoveryInput()
                ) else { return nil }
                resolvedProfileID = resolved
            } else {
                guard let profileID,
                      self.settings.remoteDeviceProfiles.contains(where: { $0.id == profileID })
                else { return nil }
                resolvedProfileID = profileID
            }
            self.scheduleRemoteWakeRecovery(profileID: resolvedProfileID, reason: "hid_button")
            self.selectRemoteProfileAutomatically(resolvedProfileID)
            self.remoteInput.lastRemoteButtonPress = button
            let reportingModel = self.settings.remoteDeviceProfiles
                .first(where: { $0.id == resolvedProfileID })?.model ?? monitor.reportedModel
            let suppressConfiguredAction = OnboardingControlValidationPolicy
                .suppressConfiguredActions(
                    at: self.settings.onboardingStep,
                    source: self.settings.onboardingControlSource,
                    reportingModel: reportingModel,
                    onboardingWindowIsActive: self.onboardingWindowIsActive()
                )
            if suppressConfiguredAction {
                AppLogger.shared.write(
                    "ONBOARDING CONTROLS button=\(button.rawValue) action=suppressed"
                )
            }
            return (
                resolvedProfileID,
                !suppressConfiguredAction
            )
        }
        monitor.onPassthroughButtonObserved = { [weak self, weak monitor] profileID, fingerprint, button in
            guard let self, let monitor else { return profileID }
            let inT1OrG10ControlOnboarding = !self.settings.isOnboardingComplete &&
                (self.settings.onboardingStep == .remote || self.settings.onboardingStep == .controls) &&
                (self.settings.onboardingControlSource == .t1Remote || self.settings.onboardingControlSource == .g10sProBT)
            guard let resolvedProfileID = self.resolveProfileIDForMonitor(
                monitor,
                profileID: profileID,
                fingerprint: fingerprint,
                registerIfMissing: inT1OrG10ControlOnboarding
            ) else { return nil }
            if inT1OrG10ControlOnboarding {
                self.scheduleRemoteWakeRecovery(profileID: resolvedProfileID, reason: "hid_button")
                self.selectRemoteProfileAutomatically(resolvedProfileID)
                self.remoteInput.lastRemoteButtonPress = button
            } else if resolvedProfileID == self.settings.selectedRemoteProfileID {
                self.scheduleRemoteWakeRecovery(profileID: resolvedProfileID, reason: "hid_button")
                self.remoteInput.lastRemoteButtonPress = button
            }
            return resolvedProfileID
        }
        monitor.onInternalAction = { [weak self] profileID, action in
            guard let self else { return }
            if let profileID { self.selectRemoteProfileAutomatically(profileID) }
            self.performInternalAction(
                action,
                source: Self.commonPhraseHIDSource(profileID),
                ownerID: monitorOwnerID
            )
        }
        monitor.onT1VoiceHoldChanged = { _, isPressed in
            AppLogger.shared.write("HID T1 voice_hold changed pressed=\(isPressed) mode=toggle")
        }
        monitor.onHIDVoiceSearchPressed = { [weak self, weak monitor] profileID in
            // AC Search can arrive while probing, before any button has established ownership.
            guard let self, let profileID, let fingerprint = monitor?.deviceFingerprint,
                  let profile = self.settings.remoteDeviceProfiles.first(where: { $0.id == profileID }),
                  profile.model == .g10sProBT || profile.model == .t1Remote,
                  profile.hidFingerprint == fingerprint,
                  let identifier = profile.bluetoothIdentifier,
                  let bridge = self.connections.bridges[identifier],
                  bridge.deviceIdentifier == identifier, bridge.identifiedModel == profile.model
            else { return }
            bridge.handleHIDVoiceSearchFallback()
        }
        monitor.onButtonPressProcessed = { [weak self] resolvedProfileID, button in
            self?.stopG9N9NHandsFreeOnHIDButton(profileID: resolvedProfileID, button: button)
        }
        return monitor
    }
}
