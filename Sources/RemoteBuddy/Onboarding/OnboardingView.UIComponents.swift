import AppKit
import Combine
import CoreBluetooth
import SwiftUI

extension OnboardingView {
    @ViewBuilder
    var sideStatusPanel: some View {
        switch settings.onboardingStep {
        case .permissions:
            let needsMicrophone = settings.onboardingPurpose.requiresMicrophoneSetup
            sidePanel(titleKey: needsMicrophone ? "onboarding.side.permissions" : "onboarding.side.permissions_only") {
                ForEach(setupPermissionRows) { row in
                    sideCheck(row.titleKey, isComplete: row.granted)
                }
                sideCheck("onboarding.side.hid_helper", isComplete: hidHelperReady)
                if needsMicrophone {
                    sideCheck("onboarding.side.microphone", isComplete: onboardingAudioReady)
                }
            }
        case .remote:
            sidePanel(titleKey: "onboarding.side.remote") {
                sideCheck(
                    selectedControlConnectedKey,
                    isComplete: selectedControlConnected
                )
                sideCheck("onboarding.side.button_received", isComplete: !observedRemoteButtons.isEmpty)
            }
        case .voiceTest:
            let checks = voiceTestChecks
            sidePanel(titleKey: "onboarding.side.voice_test") {
                sideCheck("onboarding.side.voice_key", state: checks.recordingCompleted ? .complete : .pending)
                sideCheck("onboarding.side.samples", state: checks.samplesReceived ? .complete : .pending)
                voiceAudioDeliveryCheck(checks.audioDelivery)
                virtualMicReadCheck(checks.virtualMicRead)
                sideCheck("onboarding.side.recognition_verified", state: checks.recognitionVerified
                    ? .complete : (checks.runtimePermissionFailure == nil ? .pending : .failed))
            }
        case .controls:
            sidePanel(titleKey: "onboarding.side.controls") {
                sideCheck(
                    "onboarding.side.three_buttons",
                    isComplete: testedControlButtons.count >= 3
                )
            }
        default:
            EmptyView()
        }
    }

    private func sidePanel<Content: View>(
        titleKey: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(localization.text(titleKey))
                .font(.system(size: 14, weight: .semibold))
            content()
        }
        .padding(16)
        .frame(maxWidth: 300, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color.primary.opacity(0.10), lineWidth: 1)
        }
    }

    private func voiceAudioDeliveryCheck(_ delivery: OnboardingVoiceTestChecks.AudioDelivery) -> some View {
        let state: SideCheckState
        switch delivery {
        case .pending:
            state = .pending
        case .delivered:
            state = .complete
        case .interrupted, .incomplete:
            state = .failed
        }
        return sideCheck(
            "onboarding.side.audio_delivered",
            state: state,
            accessibilityValueKey: delivery == .interrupted ? "onboarding.voice_test.audio_interrupted" : nil
        )
    }

    private func virtualMicReadCheck(_ readState: OnboardingVoiceTestChecks.VirtualMicRead) -> some View {
        let state: SideCheckState
        switch readState {
        case .pending:
            state = .pending
        case .read:
            state = .complete
        case .notRead:
            state = .optionalNotice
        }
        return sideCheck("onboarding.side.virtual_mic_read", state: state)
    }

    private enum SideCheckState {
        case pending
        case complete
        case failed
        case optionalNotice

        var symbol: String {
            switch self {
            case .pending: "circle"
            case .complete: "checkmark.circle.fill"
            case .failed: "exclamationmark.circle.fill"
            case .optionalNotice: "exclamationmark.triangle.fill"
            }
        }

        var tint: Color {
            switch self {
            case .pending: .accentColor.opacity(0.65)
            case .complete: .green
            case .failed, .optionalNotice: .orange
            }
        }

        var accessibilityValueKey: String {
            switch self {
            case .pending: "onboarding.side.check.pending"
            case .complete: "onboarding.side.check.complete"
            case .failed: "onboarding.side.check.failed"
            case .optionalNotice: "onboarding.side.check.optional_warning"
            }
        }
    }

    private func sideCheck(_ titleKey: String, isComplete: Bool) -> some View {
        sideCheck(
            titleKey,
            state: isComplete ? .complete : .pending,
            accessibilityValueKey: isComplete ? "permission.status.enabled" : "permission.status.pending"
        )
    }

    private func sideCheck(_ titleKey: String, state: SideCheckState, accessibilityValueKey: String? = nil) -> some View {
        HStack(spacing: 9) {
            Image(systemName: state.symbol)
                .font(.system(size: 16))
                .foregroundStyle(state.tint)
                .accessibilityHidden(true)
            Text(localization.text(titleKey))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
        .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 9))
        .accessibilityElement(children: .combine)
        .accessibilityValue(localization.text(accessibilityValueKey ?? state.accessibilityValueKey))
    }

    func onboardingActionButton<Label: View>(
        id: String,
        action: @escaping () -> Void,
        @ViewBuilder label: () -> Label
    ) -> some View {
        let wrappedAction = {
            action()
        }
        interactionProbe?.registerAction(id, action: wrappedAction)
        return Button(action: wrappedAction, label: label)
    }

    func onboardingLink<Label: View>(
        id: String,
        destination: URL,
        @ViewBuilder label: () -> Label
    ) -> some View {
        interactionProbe?.registerAction(id) {
            self.openOnboardingURL(destination)
        }
        return Link(destination: destination, label: label)
    }

    var rightPaneGradientColors: [Color] {
        if colorScheme == .dark {
            return [
                Color(red: 0.10, green: 0.13, blue: 0.18),
                Color(red: 0.13, green: 0.15, blue: 0.20)
            ]
        }
        return [
            Color(red: 0.91, green: 0.96, blue: 1.0),
            Color(red: 0.97, green: 0.98, blue: 1.0)
        ]
    }

    var rightPaneHighlightColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.055) : Color.white.opacity(0.55)
    }

    func onboardingTitle(_ key: String) -> some View {
        Text(localization.text(key))
            .accessibilityAddTraits(.isHeader)
            .accessibilityFocused($focusedStepTitle, equals: settings.onboardingStep)
            .font(.system(size: 30, weight: .bold))
            .tracking(-0.5)
            .fixedSize(horizontal: false, vertical: true)
    }

    func onboardingTitle(_ key: String, faqID: String, faqTitleKey: String, faqDestination: URL) -> some View {
        HStack(alignment: .firstTextBaseline) {
            onboardingTitle(key)
            Spacer(minLength: 12)
            onboardingLink(id: faqID, destination: faqDestination) {
                Text(localization.text(faqTitleKey))
                    .font(.system(size: 12))
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
    }

    func permissionRow(
        id: String,
        icon: String,
        titleKey: String,
        detailKey: String,
        granted: Bool,
        action: @escaping () -> Void
    ) -> some View {
        onboardingActionButton(id: id, action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(granted ? Color.green : Color.accentColor)
                    .frame(width: 32, height: 32)
                    .background((granted ? Color.green : Color.accentColor).opacity(0.10), in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text(localization.text(titleKey))
                        .font(.system(size: 14, weight: .semibold))
                    Text(localization.text(detailKey))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 10)
                if !granted {
                    Text(localization.text("onboarding.permission.not_enabled"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Image(systemName: granted ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 19))
                    .foregroundStyle(granted ? Color.green : Color.secondary)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(13)
            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityValue(localization.text(granted ? "permission.status.enabled" : "permission.status.pending"))
    }

    func statusCard(
        icon: String,
        title: String,
        detail: String,
        isComplete: Bool,
        pendingColor: Color? = nil,
        compact: Bool = false
    ) -> some View {
        let statusColor = isComplete ? Color.green : (pendingColor ?? Color.accentColor)
        return HStack(spacing: compact ? 10 : 13) {
            Image(systemName: icon)
                .font(.system(size: compact ? 18 : 20, weight: .medium))
                .foregroundStyle(statusColor)
                .frame(width: compact ? 32 : 36, height: compact ? 32 : 36)
                .background(statusColor.opacity(0.10), in: Circle())
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
        }
        .padding(compact ? 10 : 14)
        .background(
            (pendingColor?.opacity(0.08) ?? Color.primary.opacity(0.035)),
            in: RoundedRectangle(cornerRadius: 12)
        )
    }
}
