import AppKit
import SwiftUI

final class CustomIntegrationCapturePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

struct CustomIntegrationCaptureHUDView: View {
    @EnvironmentObject private var localization: LocalizationStore
    @Environment(\.colorScheme) private var colorScheme

    private var mutedSuccessAccent: Color {
        colorScheme == .dark
            ? Color(red: 0.36, green: 0.76, blue: 0.50)
            : Color(red: 0.14, green: 0.50, blue: 0.28)
    }

    let targetAppName: String
    let inspection: CustomIntegrationCaptureInspection
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            statusIcon
                .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 3) {
                Text(headlineText)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .lineLimit(2)

                Text(detailText)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 8) {
                Button(localization.text("common.action.cancel"), action: onCancel)
                    .compatibilityButtonStyle(.standard)

                Button(confirmButtonTitle, action: onConfirm)
                    .compatibilityButtonStyle(.prominent)
                    .disabled(!canConfirm)
            }
            .fixedSize()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(width: 540)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(borderColor, lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.22), radius: 16, y: 6)
        .padding(ActionFeedbackLayout.contentPadding)
    }

    private var canConfirm: Bool {
        switch inspection {
        case .accessibilityTarget, .nonAccessibleClickReady:
            return true
        case .waitingForTargetApp, .waitingForInput, .sensitiveFieldBlocked:
            return false
        }
    }

    private var borderColor: Color {
        switch inspection {
        case .accessibilityTarget:
            return mutedSuccessAccent.opacity(0.45)
        case .nonAccessibleClickReady:
            return Color.orange.opacity(0.45)
        case .sensitiveFieldBlocked:
            return Color.red.opacity(0.45)
        case .waitingForTargetApp, .waitingForInput:
            return Color.primary.opacity(0.14)
        }
    }

    @ViewBuilder
    private var statusIcon: some View {
        switch inspection {
        case .waitingForTargetApp, .waitingForInput:
            Image(systemName: "viewfinder")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Color.accentColor)
        case .sensitiveFieldBlocked:
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.red)
        case .accessibilityTarget:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(mutedSuccessAccent)
        case .nonAccessibleClickReady:
            Image(systemName: "cursorarrow.click.2")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.orange)
        }
    }

    private var headlineText: String {
        switch inspection {
        case .waitingForTargetApp:
            return String(
                format: localization.text("application_integration.capture.waiting_app"),
                locale: localization.locale,
                targetAppName
            )
        case .waitingForInput:
            return String(
                format: localization.text("application_integration.capture.waiting_input"),
                locale: localization.locale,
                targetAppName
            )
        case .sensitiveFieldBlocked:
            return localization.text("application_integration.capture.sensitive_blocked")
        case .accessibilityTarget:
            return localization.text("application_integration.capture.ax_ready")
        case .nonAccessibleClickReady:
            return localization.text("application_integration.capture.coordinate_ready")
        }
    }

    private var detailText: String {
        switch inspection {
        case .waitingForTargetApp:
            return localization.text("application_integration.capture.waiting_app_detail")
        case .waitingForInput:
            return localization.text("application_integration.capture.waiting_input_detail")
        case .sensitiveFieldBlocked:
            return localization.text("application_integration.capture.sensitive_blocked_detail")
        case let .accessibilityTarget(target):
            if let summary = target.summaryLabel {
                return String(
                    format: localization.text("application_integration.capture.ax_detail_named"),
                    locale: localization.locale,
                    target.role,
                    summary
                )
            }
            return String(
                format: localization.text("application_integration.capture.ax_detail_geometry"),
                locale: localization.locale,
                target.role
            )
        case let .nonAccessibleClickReady(coord):
            return String(
                format: localization.text("application_integration.capture.coordinate_detail"),
                locale: localization.locale,
                Int((coord.horizontalRatio * 100).rounded()),
                Int((coord.verticalRatio * 100).rounded())
            )
        }
    }

    private var confirmButtonTitle: String {
        switch inspection {
        case .nonAccessibleClickReady:
            return localization.text("application_integration.capture.confirm_coordinate")
        default:
            return localization.text("application_integration.capture.confirm")
        }
    }
}
