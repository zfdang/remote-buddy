// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import CoreBluetooth
import SwiftUI
import UniformTypeIdentifiers

struct NewRemoteProbeWizardView: View {
    @ObservedObject var model: BridgeAppModel
    @StateObject private var controller = NewRemoteProbeController()
    @EnvironmentObject var localization: LocalizationStore
    @Environment(\.dismiss) private var dismiss

    @State private var didCopyReport = false
    @State private var saveFeedback: String?
    @State private var shouldResumeModelOnDismiss = false
    @State private var isBTLEServerDisclosureExpanded = false

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            stepIndicatorBar
            Divider()
            if controller.step == .reviewAndExport {
                stepBody
                    .padding(20)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        stepBody
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Divider()
            footerBar
        }
        .frame(minWidth: 660, idealWidth: 760, maxWidth: 820, minHeight: 460, idealHeight: 620, maxHeight: 720)
        .onAppear {
            if model.started {
                shouldResumeModelOnDismiss = true
                model.stop()
            }
            controller.startSession()
        }
        .onDisappear {
            controller.stopAll()
            if shouldResumeModelOnDismiss {
                shouldResumeModelOnDismiss = false
                model.startIfNeeded()
            }
        }
        .onChange(of: controller.noResponseStandardButtonCount) { _, count in
            if count > 0 && !controller.btleLogCaptureEnabled {
                isBTLEServerDisclosureExpanded = true
            }
        }
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "antenna.radiowaves.left.and.right")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(localization.text("new_remote_probe.wizard.title"))
                    .font(.headline)
                Text(localization.text("new_remote_probe.wizard.subtitle"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(localization.text("common.action.close")) {
                controller.stopAll()
                dismiss()
            }
            .compatibilityButtonStyle(.standard)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private var stepIndicatorBar: some View {
        HStack(spacing: 8) {
            ForEach(NewRemoteProbeStep.allCases) { item in
                let isCurrent = item == controller.step
                let isDone = item.rawValue < controller.step.rawValue
                HStack(spacing: 6) {
                    Image(systemName: isDone ? "checkmark.circle.fill" : "\(item.rawValue + 1).circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(isCurrent ? Color.accentColor : (isDone ? Color.green : Color.secondary))
                    Text(localization.text(item.titleKey))
                        .font(.system(size: 12, weight: isCurrent ? .semibold : .regular))
                        .foregroundStyle(isCurrent ? .primary : .secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if item != NewRemoteProbeStep.allCases.last {
                    Spacer(minLength: 4)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(Color.primary.opacity(0.03))
    }

    @ViewBuilder
    private var stepBody: some View {
        switch controller.step {
        case .selectDevice:
            selectDeviceStep
        case .probeBluetooth:
            probeBluetoothStep
        case .captureStandardButtons:
            captureStandardButtonsStep
        case .captureCustomButtons:
            captureCustomButtonsStep
        case .captureVoice:
            captureVoiceStep
        case .reviewAndExport:
            reviewAndExportStep
        }
    }

    // MARK: - Step 1: Select Device

    private var selectDeviceStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(localization.text("new_remote_probe.select.instructions"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 12) {
                permissionBadge(
                    title: localization.text("permission.bluetooth.title"),
                    granted: controller.bluetoothAuthorization == .allowedAlways,
                    settingsURLString: "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth"
                )
                permissionBadge(
                    title: localization.text("permission.input_monitoring.title"),
                    granted: controller.inputMonitoringGranted,
                    settingsURLString: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
                )
                Spacer()
                Button(localization.text("new_remote_probe.action.refresh_devices")) {
                    controller.refreshPermissionsAndCandidates()
                }
                .compatibilityButtonStyle(.standard)
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(localization.text("new_remote_probe.select.brand_label"))
                            .font(.subheadline.weight(.semibold))
                        TextField(
                            localization.text("new_remote_probe.select.brand_placeholder"),
                            text: $controller.userBrandName
                        )
                        .textFieldStyle(.roundedBorder)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(localization.text("new_remote_probe.select.model_label"))
                            .font(.subheadline.weight(.semibold))
                        TextField(
                            localization.text("new_remote_probe.select.model_placeholder"),
                            text: $controller.userModelLabel
                        )
                        .textFieldStyle(.roundedBorder)
                    }
                }

                Text(localization.text("new_remote_probe.select.notes_label"))
                    .font(.subheadline.weight(.semibold))
                    .padding(.top, 4)
                TextField(
                    localization.text("new_remote_probe.select.notes_placeholder"),
                    text: $controller.userNotes,
                    axis: .vertical
                )
                .lineLimit(2...4)
                .textFieldStyle(.roundedBorder)
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text(localization.text("new_remote_probe.select.ble_devices"))
                    .font(.subheadline.weight(.semibold))
                if controller.bleCandidates.isEmpty {
                    Text(localization.text("new_remote_probe.select.ble_empty"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                } else {
                    ForEach(controller.bleCandidates) { candidate in
                        candidateRow(
                            title: candidate.name,
                            detail: "Services: \(candidate.matchedServiceUUIDs.joined(separator: ", "))",
                            isSelected: controller.selectedBLEID == candidate.id
                        ) {
                            controller.selectedBLEID = candidate.id
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(localization.text("new_remote_probe.select.hid_devices"))
                    .font(.subheadline.weight(.semibold))
                if controller.hidCandidates.isEmpty {
                    Text(localization.text("new_remote_probe.select.hid_empty"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                } else {
                    ForEach(controller.hidCandidates) { candidate in
                        let versionText = candidate.versionNumber.map { String(format: " · HID 0x%04X", $0) } ?? ""
                        candidateRow(
                            title: candidate.name,
                            detail: "VID/PID \(candidate.vidPidLabel)\(versionText)",
                            isSelected: controller.selectedHIDID == candidate.id
                        ) {
                            controller.selectedHIDID = candidate.id
                        }
                    }
                }
            }
        }
    }

    private func permissionBadge(title: String, granted: Bool, settingsURLString: String) -> some View {
        Button {
            if !granted, let url = URL(string: settingsURLString) {
                NSWorkspace.shared.open(url)
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(granted ? .green : .orange)
                Text(title)
                    .font(.caption.weight(.medium))
                if !granted {
                    Image(systemName: "arrow.up.forward.app")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color.primary.opacity(0.04), in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(granted)
    }

    private func candidateRow(
        title: String,
        detail: String,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(10)
            .background(
                isSelected ? Color.accentColor.opacity(0.1) : Color.primary.opacity(0.03),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(isSelected ? Color.accentColor.opacity(0.5) : Color.primary.opacity(0.08), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Step 2: BLE / GATT / ATVV Probe

    private var probeBluetoothStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                if controller.isProbingBluetooth {
                    ProgressView()
                        .controlSize(.small)
                    Text(localization.text("new_remote_probe.ble.probing"))
                        .font(.subheadline.weight(.medium))
                } else {
                    Image(systemName: controller.bleProbeError == nil ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(controller.bleProbeError == nil ? .green : .orange)
                    Text(localization.text(
                        controller.bleProbeError == nil
                            ? "new_remote_probe.ble.completed"
                            : "new_remote_probe.ble.failed"
                    ))
                    .font(.subheadline.weight(.medium))
                }
                Spacer()
                Button(localization.text("new_remote_probe.ble.retry")) {
                    controller.startBluetoothProbe()
                }
                .compatibilityButtonStyle(.standard)
                .disabled(controller.isProbingBluetooth)
            }

            if let error = controller.bleProbeError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            VStack(alignment: .leading, spacing: 6) {
                infoRow(label: "BLE Name", value: controller.bleMetadata.bleName ?? "-")
                infoRow(label: "PnP ID (2A50)", value: {
                    if let vid = controller.bleMetadata.pnpVID, let pid = controller.bleMetadata.pnpPID {
                        return "\(vid):\(pid)"
                    }
                    return controller.bleMetadata.pnpIDRawHex ?? "-"
                }())
                infoRow(label: "Firmware (2A26)", value: controller.bleMetadata.firmwareRevision ?? "-")
                infoRow(label: "Manufacturer (2A29)", value: controller.bleMetadata.manufacturerName ?? "-")
                infoRow(label: "GATT Services", value: "\(controller.gattServices.count)")
                infoRow(
                    label: "ATVV Service",
                    value: controller.atvvSummary.serviceDetected
                        ? (controller.atvvSummary.parsedVersion.map { "ATVV \($0) (\(controller.atvvSummary.parsedSampleRateHz ?? 0) Hz · interaction=\(controller.atvvSummary.parsedInteractionHex ?? "?"))" } ?? "Detected")
                        : "Not detected"
                )
            }
            .padding(12)
            .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private func infoRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.caption.monospaced())
                .textSelection(.enabled)
        }
    }

    // MARK: - Step 3: Standard Buttons Capture

    private var captureStandardButtonsStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(localization.text("new_remote_probe.buttons.instructions"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let error = controller.hidCaptureError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            HStack {
                Text(localization.text("new_remote_probe.buttons.standard_section"))
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Label(
                    String(
                        format: localization.text("new_remote_probe.buttons.progress"),
                        locale: localization.locale,
                        arguments: [controller.completedStandardButtonCount, controller.standardButtonRecords.count]
                    ),
                    systemImage: controller.allStandardButtonsResolved ? "checkmark.circle.fill" : "clock"
                )
                .font(.caption.weight(.medium))
                .foregroundStyle(controller.allStandardButtonsResolved ? .green : .orange)
            }

            if !controller.isCapturingFreeformButton, let activeRecord = controller.activeButtonRecord {
                HStack(spacing: 8) {
                    Text(String(
                        format: localization.text("new_remote_probe.buttons.current_target"),
                        locale: localization.locale,
                        arguments: [buttonTitle(for: activeRecord)]
                    ))
                    .font(.headline)
                    Spacer()
                    if activeRecord.slot != nil {
                        Button(localization.text("new_remote_probe.buttons.no_response")) {
                            controller.markActiveButtonNoIOHIDEvent()
                        }
                        .compatibilityButtonStyle(.standard)
                        Button(localization.text("new_remote_probe.buttons.not_present")) {
                            controller.markActiveButtonNotPresent()
                        }
                        .compatibilityButtonStyle(.standard)
                    }
                    Button(localization.text("common.action.clear")) {
                        controller.clearActiveButton()
                    }
                    .compatibilityButtonStyle(.standard)
                }
                .padding(12)
                .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 155), spacing: 8)], spacing: 8) {
                ForEach(controller.standardButtonRecords) { record in
                    buttonSlotCard(record)
                }
            }

            if !controller.isCapturingFreeformButton,
               let activeRecord = controller.activeButtonRecord,
               activeRecord.slot != nil {
                capturedEventsPreviewBox(
                    hidEvents: activeRecord.events,
                    macOSKeyEvents: activeRecord.macOSKeyEvents,
                    btleEvents: activeRecord.btleServerEvents
                )
            }

            btleServerLogRecoveryCard
        }
    }

    // MARK: - Step 4: Extra / Custom Buttons Capture

    private var captureCustomButtonsStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            freeformExtraButtonSection
        }
    }

    private func buttonSlotCard(_ record: NewRemoteProbeButtonRecord) -> some View {
        let isSelected = !controller.isCapturingFreeformButton && record.id == controller.activeButtonID
        return Button {
            controller.cancelFreeformButtonCapture()
            controller.selectButtonID(record.id)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Image(systemName: buttonStatusSymbol(record.status))
                        .foregroundStyle(buttonStatusColor(record.status))
                        .font(.caption)
                    Text(buttonTitle(for: record))
                        .font(.caption.weight(isSelected ? .semibold : .regular))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer()
                }
                if let badge = compactCapturedCodeBadge(for: record) {
                    Text(badge)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                isSelected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.03),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(isSelected ? Color.accentColor : Color.primary.opacity(0.08), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private func compactCapturedCodeBadge(for record: NewRemoteProbeButtonRecord) -> String? {
        if let firstReport = record.events.first(where: { $0.kind == "report" }), let hex = firstReport.rawHex {
            return "HID \(hex)"
        }
        if let firstBTLE = record.btleServerEvents.first(where: { !$0.isRedacted }) {
            return firstBTLE.compactSummary
        }
        if let firstKey = record.macOSKeyEvents.first {
            return firstKey.compactSummary
        }
        if let firstVal = record.events.first(where: { $0.kind == "value" }),
           let page = firstVal.usagePage, let usage = firstVal.usage {
            return String(format: "HID 0x%02X/0x%02X", page, usage)
        }
        switch record.status {
        case .notPresent: return localization.text("new_remote_probe.buttons.not_present")
        case .noIOHIDEvent: return localization.text("new_remote_probe.buttons.no_response")
        default: return nil
        }
    }

    private var btleServerLogRecoveryCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    isBTLEServerDisclosureExpanded.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isBTLEServerDisclosureExpanded ? 90 : 0))
                        .frame(width: 12)
                    Image(systemName: controller.shouldSuggestBTLEServerLogRecovery ? "exclamationmark.triangle.fill" : "waveform.badge.magnifyingglass")
                        .foregroundStyle(controller.shouldSuggestBTLEServerLogRecovery ? .orange : Color.accentColor)
                    Text(localization.text(
                        controller.shouldSuggestBTLEServerLogRecovery
                            ? "new_remote_probe.btle_log.prompt_detected"
                            : "new_remote_probe.btle_log.disclosure"
                    ))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isBTLEServerDisclosureExpanded {
                VStack(alignment: .leading, spacing: 8) {
                    Text(localization.text("new_remote_probe.btle_log.detail"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    Toggle(isOn: Binding(
                        get: { controller.btleLogCaptureEnabled },
                        set: { controller.setBTLELogCaptureEnabled($0) }
                    )) {
                        Text(localization.text("new_remote_probe.btle_log.toggle"))
                            .font(.caption.weight(.semibold))
                    }
                    .toggleStyle(.checkbox)

                    HStack(spacing: 8) {
                        let statusTextKey: String = switch controller.btleLogProfileStatus {
                        case .installed: "g9n9n.btle_log.status.installed"
                        case .notInstalled: "g9n9n.btle_log.status.not_installed"
                        case .unknown: "g9n9n.btle_log.status.unknown"
                        }
                        Image(systemName: controller.btleLogProfileStatus == .installed ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                            .foregroundStyle(controller.btleLogProfileStatus == .installed ? .green : .orange)
                        Text(localization.text(statusTextKey))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if controller.btleLogRedactedObserved {
                        Label(localization.text("g9n9n.btle_log.redacted_warning"), systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    HStack(spacing: 8) {
                        Button(localization.text("g9n9n.btle_log.action.install_profile")) {
                            _ = BluetoothLoggingProfileService.openBundledProfileForInstallation()
                            BluetoothLoggingProfileService.openDeviceManagementSettings()
                        }
                        .compatibilityButtonStyle(.standard)
                        .controlSize(.small)

                        Button(localization.text("g9n9n.btle_log.action.open_device_management")) {
                            BluetoothLoggingProfileService.openDeviceManagementSettings()
                        }
                        .compatibilityButtonStyle(.standard)
                        .controlSize(.small)

                        Button(localization.text("g9n9n.btle_log.action.recheck")) {
                            controller.refreshBTLELogProfileStatus()
                        }
                        .compatibilityButtonStyle(.standard)
                        .controlSize(.small)
                    }
                }
                .padding(.top, 2)
                .padding(.leading, 18)
            }
        }
        .padding(10)
        .background(
            controller.shouldSuggestBTLEServerLogRecovery ? Color.orange.opacity(0.08) : Color.primary.opacity(0.03),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(controller.shouldSuggestBTLEServerLogRecovery ? Color.orange.opacity(0.45) : Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private var freeformExtraButtonSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !controller.customButtonRecords.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(localization.text("new_remote_probe.buttons.custom_recorded_title"))
                        .font(.subheadline.weight(.semibold))
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 155), spacing: 8)], spacing: 8) {
                        ForEach(controller.customButtonRecords) { record in
                            buttonSlotCard(record)
                                .overlay(alignment: .topTrailing) {
                                    Button {
                                        controller.removeCustomButton(id: record.id)
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .foregroundStyle(.secondary)
                                            .font(.system(size: 13))
                                            .padding(4)
                                    }
                                    .buttonStyle(.plain)
                                    .help(localization.text("common.action.delete"))
                                    .accessibilityLabel(localization.text("common.action.delete"))
                                }
                        }
                    }
                }

                if !controller.isCapturingFreeformButton,
                   let activeRecord = controller.activeButtonRecord,
                   activeRecord.slot == nil {
                    capturedEventsPreviewBox(
                        hidEvents: activeRecord.events,
                        macOSKeyEvents: activeRecord.macOSKeyEvents,
                        btleEvents: activeRecord.btleServerEvents
                    )
                }

                Divider()
            }

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(localization.text("new_remote_probe.buttons.freeform.title"))
                        .font(.subheadline.weight(.semibold))
                    Text(localization.text("new_remote_probe.buttons.freeform.detail"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if !controller.isCapturingFreeformButton {
                    Button(localization.text("new_remote_probe.buttons.freeform.start")) {
                        controller.beginFreeformButtonCapture()
                    }
                    .compatibilityButtonStyle(.standard)
                }
            }

            if controller.isCapturingFreeformButton {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "record.circle")
                            .foregroundStyle(Color.accentColor)
                        Text(localization.text("new_remote_probe.buttons.freeform.waiting"))
                            .font(.caption.weight(.medium))
                        Spacer()
                        Button(localization.text("common.action.clear")) {
                            controller.clearFreeformButtonCapture()
                        }
                        .compatibilityButtonStyle(.standard)
                    }

                    capturedEventsPreviewBox(
                        hidEvents: controller.freeformButtonEvents,
                        macOSKeyEvents: controller.freeformButtonMacOSKeyEvents,
                        btleEvents: controller.freeformButtonBTLEEvents
                    )

                    HStack(spacing: 8) {
                        TextField(
                            localization.text("new_remote_probe.buttons.freeform.placeholder"),
                            text: $controller.freeformButtonLabel
                        )
                        .textFieldStyle(.roundedBorder)

                        Button(localization.text("common.action.save")) {
                            controller.commitFreeformButtonAndPrepareNext()
                        }
                        .compatibilityButtonStyle(.prominent)
                        .disabled(controller.freeformButtonLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        Button(localization.text("common.action.cancel")) {
                            controller.cancelFreeformButtonCapture()
                        }
                        .compatibilityButtonStyle(.standard)
                    }
                }
                .padding(12)
                .background(Color.accentColor.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Color.accentColor.opacity(0.35), lineWidth: 1)
                )
            }
        }
    }

    @ViewBuilder
    private func capturedEventsPreviewBox(
        hidEvents: [NewRemoteProbeHIDEventSample],
        macOSKeyEvents: [NewRemoteProbeMacOSKeyEvent],
        btleEvents: [NewRemoteProbeBTLEServerEvent] = []
    ) -> some View {
        if !hidEvents.isEmpty || !macOSKeyEvents.isEmpty || !btleEvents.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(localization.text("new_remote_probe.buttons.recent_events"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(Array(hidEvents.suffix(4).enumerated()), id: \.offset) { _, event in
                    Text("HID \(formatHIDEventLine(event))")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.primary)
                }
                ForEach(Array(btleEvents.suffix(4).enumerated()), id: \.offset) { _, btleEvent in
                    Text("BTLE_LOG +\(btleEvent.elapsedMilliseconds)ms \(btleEvent.compactSummary)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(btleEvent.isRedacted ? .orange : .primary)
                }
                ForEach(Array(macOSKeyEvents.suffix(4).enumerated()), id: \.offset) { _, keyEvent in
                    Text("MACOS_KEY +\(keyEvent.elapsedMilliseconds)ms \(keyEvent.compactSummary)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    private func buttonTitle(for record: NewRemoteProbeButtonRecord) -> String {
        if let slot = record.slot {
            return localization.text(slot.titleKey)
        }
        return record.customLabel ?? record.id
    }

    private func buttonStatusSymbol(_ status: NewRemoteProbeButtonStatus) -> String {
        switch status {
        case .pending: "circle"
        case .captured: "checkmark.circle.fill"
        case .noIOHIDEvent: "exclamationmark.circle.fill"
        case .notPresent: "minus.circle"
        }
    }

    private func buttonStatusColor(_ status: NewRemoteProbeButtonStatus) -> Color {
        switch status {
        case .pending: .secondary
        case .captured: .green
        case .noIOHIDEvent: .orange
        case .notPresent: .secondary
        }
    }

    private func formatHIDEventLine(_ event: NewRemoteProbeHIDEventSample) -> String {
        if event.kind == "report" {
            return "+\(event.elapsedMilliseconds)ms REPORT id=\(event.reportID) bytes=\(event.byteCount ?? 0) hex=\(event.rawHex ?? "")"
        }
        let page = event.usagePage.map { String(format: "0x%02X", $0) } ?? "?"
        let usage = event.usage.map { String(format: "0x%02X", $0) } ?? "?"
        return "+\(event.elapsedMilliseconds)ms VALUE id=\(event.reportID) page=\(page) usage=\(usage) val=\(event.integerValue ?? 0)"
    }

    // MARK: - Step 4: Voice Trigger Mode Detection (Tap Mode vs Hold Mode)

    private var captureVoiceStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(localization.text("new_remote_probe.voice.instructions"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Label(localization.text("new_remote_probe.voice.privacy_note"), systemImage: "lock.shield")
                .font(.caption)
                .foregroundStyle(.secondary)

            voiceModeCard(
                mode: .tapMode,
                titleKey: "new_remote_probe.voice.tap.title",
                detailKey: "new_remote_probe.voice.tap.detail",
                attempt: controller.tapVoiceAttempt
            )

            voiceModeCard(
                mode: .holdMode,
                titleKey: "new_remote_probe.voice.hold.title",
                detailKey: "new_remote_probe.voice.hold.detail",
                attempt: controller.holdVoiceAttempt
            )

            voiceModeCard(
                mode: .hostInitiatedMicOpen,
                titleKey: "new_remote_probe.voice.host_open.title",
                detailKey: "new_remote_probe.voice.host_open.detail",
                attempt: controller.hostInitiatedVoiceAttempt
            )
        }
    }

    private func voiceModeCard(
        mode: NewRemoteProbeVoiceTestMode,
        titleKey: String,
        detailKey: String,
        attempt: NewRemoteProbeVoiceModeAttempt
    ) -> some View {
        let isActive = controller.activeVoiceTestMode == mode
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(localization.text(titleKey))
                        .font(.subheadline.weight(.semibold))
                    Text(localization.text(detailKey))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                if isActive {
                    Button(localization.text("new_remote_probe.voice.stop")) {
                        controller.stopVoiceCapture()
                    }
                    .compatibilityButtonStyle(.prominent)
                } else {
                    Button(localization.text(
                        attempt.tested
                            ? "new_remote_probe.voice.retest"
                            : "new_remote_probe.voice.start"
                    )) {
                        controller.startVoiceCapture(mode: mode)
                    }
                    .compatibilityButtonStyle(.standard)
                }
            }

            HStack(spacing: 12) {
                if isActive {
                    ProgressView().controlSize(.small)
                    Text(localization.text("new_remote_probe.voice.listening"))
                        .font(.caption)
                        .foregroundStyle(Color.accentColor)
                } else {
                    Text(voiceResultLabel(attempt.result))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(voiceResultColor(attempt.result))
                }
                Spacer()
                Text(String(
                    format: localization.text("new_remote_probe.voice.stats_summary"),
                    locale: localization.locale,
                    arguments: [
                        attempt.audioStreamStats.packetCount,
                        attempt.audioStreamStats.streamDurationMilliseconds,
                        attempt.controlEvents.count,
                    ]
                ))
                .font(.caption2.monospaced())
                .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(
            isActive ? Color.accentColor.opacity(0.08) : Color.primary.opacity(0.03),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(isActive ? Color.accentColor.opacity(0.5) : Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private func voiceResultLabel(_ result: NewRemoteProbeVoiceModeResult) -> String {
        switch result {
        case .notTested: localization.text("new_remote_probe.voice.result.not_tested")
        case .supported: localization.text("new_remote_probe.voice.result.supported")
        case .stopsImmediately: localization.text("new_remote_probe.voice.result.stops_immediately")
        case .controlOnlyNoAudio: localization.text("new_remote_probe.voice.result.control_only")
        case .noSignal: localization.text("new_remote_probe.voice.result.no_signal")
        }
    }

    private func voiceResultColor(_ result: NewRemoteProbeVoiceModeResult) -> Color {
        switch result {
        case .notTested: .secondary
        case .supported: .green
        case .stopsImmediately, .controlOnlyNoAudio, .noSignal: .orange
        }
    }

    // MARK: - Step 5: Review & Export Log

    private var reviewAndExportStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(localization.text("new_remote_probe.export.instructions"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                Button(localization.text(didCopyReport ? "common.status.copied" : "new_remote_probe.export.copy_log")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(controller.renderedReportText, forType: .string)
                    didCopyReport = true
                }
                .compatibilityButtonStyle(.prominent)

                Button(localization.text("new_remote_probe.export.save_file")) {
                    saveReportLogFile()
                }
                .compatibilityButtonStyle(.standard)

                Button(localization.text("new_remote_probe.export.open_github")) {
                    let report = controller.buildReport()
                    NSWorkspace.shared.open(report.githubNewIssueURL)
                }
                .compatibilityButtonStyle(.standard)

                Spacer()
            }

            if let saveFeedback {
                Text(saveFeedback)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            ScrollView([.vertical, .horizontal]) {
                Text(controller.renderedReportText)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Color.primary.opacity(0.1), lineWidth: 1)
            )
        }
    }

    private func saveReportLogFile() {
        let report = controller.buildReport()
        let panel = NSSavePanel()
        panel.nameFieldStringValue = report.suggestedFilename
        panel.allowedContentTypes = [.plainText, .log]
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try controller.renderedReportText.write(to: url, atomically: true, encoding: .utf8)
                saveFeedback = String(
                    format: localization.text("new_remote_probe.export.saved_to"),
                    locale: localization.locale,
                    arguments: [url.lastPathComponent]
                )
            } catch {
                saveFeedback = error.localizedDescription
            }
        }
    }

    // MARK: - Footer Navigation

    private var footerBar: some View {
        HStack {
            if controller.step != .selectDevice {
                Button(localization.text("onboarding.action.back")) {
                    goBack()
                }
                .compatibilityButtonStyle(.standard)
            }
            Spacer()
            switch controller.step {
            case .selectDevice:
                Button(localization.text("common.action.continue")) {
                    controller.advanceFromDeviceSelection()
                }
                .compatibilityButtonStyle(.prominent)
                .disabled(!controller.canProceedFromDeviceSelection)
            case .probeBluetooth:
                Button(localization.text("common.action.continue")) {
                    controller.advanceToStandardButtons()
                }
                .compatibilityButtonStyle(.prominent)
                .disabled(controller.isProbingBluetooth)
            case .captureStandardButtons:
                if !controller.allStandardButtonsResolved {
                    Text(String(
                        format: localization.text("new_remote_probe.buttons.remaining_hint"),
                        locale: localization.locale,
                        arguments: [controller.remainingStandardButtonCount]
                    ))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Button(localization.text("common.action.continue")) {
                    controller.advanceToCustomButtons()
                }
                .compatibilityButtonStyle(.prominent)
                .disabled(!controller.canProceedFromStandardButtons)
            case .captureCustomButtons:
                Button(localization.text("common.action.continue")) {
                    controller.advanceToVoiceCapture()
                }
                .compatibilityButtonStyle(.prominent)
                .disabled(!controller.canProceedFromCustomButtons)
            case .captureVoice:
                Button(localization.text("new_remote_probe.action.generate_log")) {
                    controller.advanceToReviewAndExport()
                }
                .compatibilityButtonStyle(.prominent)
            case .reviewAndExport:
                Button(localization.text("update.dialog.done")) {
                    controller.stopAll()
                    dismiss()
                }
                .compatibilityButtonStyle(.prominent)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private func goBack() {
        controller.goBack()
    }
}
