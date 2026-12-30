import AppKit
import SwiftUI

enum RemoteMappingLayout {
    static let arrowCardGap: CGFloat = 7

    static func remotePoint(
        for anchor: UnitPoint,
        canvasWidth: CGFloat,
        remoteSize: CGSize = XiaomiRemoteDescriptor.mappingLayout.remoteSize,
        canvasHeight: CGFloat = XiaomiRemoteDescriptor.mappingLayout.canvasHeight
    ) -> CGPoint {
        let remoteOrigin = CGPoint(
            x: canvasWidth / 2 - remoteSize.width / 2,
            y: (canvasHeight - remoteSize.height) / 2
        )
        return CGPoint(
            x: remoteOrigin.x + remoteSize.width * anchor.x,
            y: remoteOrigin.y + remoteSize.height * anchor.y
        )
    }

    static func cardWidth(for canvasWidth: CGFloat) -> CGFloat {
        min(300, max(270, (canvasWidth - 260) / 2))
    }

    static func connectionControlPoints(
        start: CGPoint,
        end: CGPoint,
        side: RemoteMappingSide
    ) -> (start: CGPoint, end: CGPoint) {
        let direction: CGFloat = side == .left ? -1 : 1
        let distance = min(70, max(34, abs(end.x - start.x) * 0.58))
        let endpointDistance = min(42, max(24, distance * 0.6))
        return (
            CGPoint(x: start.x + direction * distance, y: start.y),
            CGPoint(x: end.x - direction * endpointDistance, y: end.y)
        )
    }

    static func arrowTip(cardEdge: CGPoint, side: RemoteMappingSide) -> CGPoint {
        let direction: CGFloat = side == .left ? -1 : 1
        return CGPoint(
            x: cardEdge.x - direction * arrowCardGap,
            y: cardEdge.y
        )
    }
}

struct MappingOverrideBadge: View {
    @EnvironmentObject private var localization: LocalizationStore

    var body: some View {
        let hint = localization.text("button_mapping.app_scope.override_help")
        Image(systemName: "square.2.layers.3d")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.orange)
            .frame(width: 18, height: 16)
            .contentShape(Rectangle())
            .help(hint)
            .accessibilityLabel(hint)
    }
}

struct RemoteMappingCanvas: View {
    @EnvironmentObject private var localization: LocalizationStore
    @Environment(\.colorScheme) private var colorScheme

    @Binding var selectedButton: RemoteButton
    let remoteInput: RemoteInputPresentation
    @State var activeButtons: Set<RemoteButton> = []
    let voiceActive: Bool
    let actionSummary: (RemoteButton, ButtonTrigger) -> String
    var actionHelpSummary: ((RemoteButton, ButtonTrigger) -> String)? = nil
    let onEdit: (RemoteButton, ButtonTrigger) -> Void
    var onVoiceSettings: () -> Void = {}
    var remoteModel: RemoteModel = .rc003
    var showsGlobalOverrideBadge: (RemoteButton) -> Bool = { _ in false }
    var isOverridden: ((RemoteButton, ButtonTrigger) -> Bool)? = nil
    private var layout: RemoteMappingLayoutSpec { RemoteCatalog.mappingLayout(for: remoteModel) }
    private var placements: [RemoteMappingPlacement] { layout.placements }
    private var remoteSize: CGSize { layout.remoteSize }
    private var canvasHeight: CGFloat { layout.canvasHeight }
    private var voiceAnchor: UnitPoint { layout.voiceAnchor }
    private var voiceSide: RemoteMappingSide { layout.voiceSide }
    private var voiceTargetY: CGFloat { layout.voiceTargetY }
    private var illustrationResourceName: String { layout.illustrationResource }

    var body: some View {
        GeometryReader { geometry in
            let metrics = Metrics(width: geometry.size.width, remoteSize: remoteSize, height: canvasHeight)
            ZStack {
                RemoteCatalogPhoto(resourceName: illustrationResourceName)
                    .frame(
                        width: remoteSize.width,
                        height: remoteSize.height
                    )
                    .position(x: metrics.remoteCenterX, y: canvasHeight / 2)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                connectionLines(metrics: metrics)

                ForEach(placements) { placement in
                    mappingCard(placement.button)
                        .frame(width: metrics.cardWidth, height: metrics.cardHeight)
                        .position(
                            x: metrics.cardCenterX(for: placement.side),
                            y: canvasHeight * placement.targetY
                        )
                }

                voiceCard
                    .frame(width: metrics.cardWidth, height: metrics.cardHeight)
                    .position(
                        x: metrics.cardCenterX(for: voiceSide),
                        y: canvasHeight * voiceTargetY
                    )
            }
        }
        .frame(height: canvasHeight)
        .onReceive(remoteInput.$activeRemoteButtons.removeDuplicates()) { activeButtons = $0 }
    }

    private func hasAnyOverride(for button: RemoteButton) -> Bool {
        guard let isOverridden else { return false }
        return RemoteCatalog.descriptor(for: remoteModel).supportedTriggers(for: button).contains { isOverridden(button, $0) }
    }

    private func connectionLines(metrics: Metrics) -> some View {
        Canvas { context, _ in
            for placement in placements {
                drawConnection(
                    context: &context,
                    start: metrics.remotePoint(for: placement.anchor),
                    end: metrics.cardEdgePoint(side: placement.side, targetY: placement.targetY),
                    side: placement.side,
                    selected: selectedButton == placement.button,
                    highlighted: hasAnyOverride(for: placement.button),
                    showsAnchor: activeButtons.contains(placement.button)
                )
            }
            drawConnection(
                context: &context,
                start: metrics.remotePoint(for: voiceAnchor),
                end: metrics.cardEdgePoint(side: voiceSide, targetY: voiceTargetY),
                side: voiceSide,
                selected: voiceActive,
                showsAnchor: voiceActive
            )
        }
        .allowsHitTesting(false)
    }

    private func drawConnection(
        context: inout GraphicsContext,
        start: CGPoint,
        end: CGPoint,
        side: RemoteMappingSide,
        selected: Bool,
        highlighted: Bool = false,
        showsAnchor: Bool
    ) {
        let arrowTip = RemoteMappingLayout.arrowTip(cardEdge: end, side: side)
        let controls = RemoteMappingLayout.connectionControlPoints(
            start: start,
            end: arrowTip,
            side: side
        )
        var path = Path()
        path.move(to: start)
        path.addCurve(to: arrowTip, control1: controls.start, control2: controls.end)

        let idleColor = colorScheme == .dark
            ? Color(red: 0.36, green: 0.78, blue: 0.94).opacity(0.75)
            : Color(red: 0.14, green: 0.62, blue: 0.80).opacity(0.84)
        let color = highlighted
            ? Color.orange.opacity(selected ? 1.0 : 0.9)
            : (selected ? Color.accentColor : idleColor)
        context.stroke(
            path,
            with: .color(color),
            style: StrokeStyle(
                lineWidth: selected ? 1.8 : (highlighted ? 1.6 : 1.3),
                lineCap: .round,
                lineJoin: .round
            )
        )
        let anchorRadius: CGFloat = showsAnchor ? 4 : 2.5
        context.fill(
            Path(ellipseIn: CGRect(
                x: start.x - anchorRadius,
                y: start.y - anchorRadius,
                width: anchorRadius * 2,
                height: anchorRadius * 2
            )),
            with: .color(showsAnchor ? Color.orange : color)
        )

        let direction: CGFloat = side == .left ? -1 : 1
        var arrow = Path()
        arrow.move(to: arrowTip)
        arrow.addLine(to: CGPoint(x: arrowTip.x - direction * 6, y: arrowTip.y - 4))
        arrow.addLine(to: CGPoint(x: arrowTip.x - direction * 6, y: arrowTip.y + 4))
        arrow.closeSubpath()
        context.fill(arrow, with: .color(color))
    }

    private var overrideBadgeFill: Color {
        AppTheme.overrideFill(for: colorScheme)
    }

    private func mappingCard(_ button: RemoteButton) -> some View {
        let selected = selectedButton == button
        let active = activeButtons.contains(button)
        let hasOverride = hasAnyOverride(for: button)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                MappingKeyIcon(button: button)
                    .frame(width: 14)
                    .foregroundStyle(hasOverride ? Color.orange : .primary)
                Text(button.displayName(using: localization))
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 0)
                if showsGlobalOverrideBadge(button) {
                    MappingOverrideBadge()
                } else if hasOverride {
                    Circle()
                        .fill(Color.orange)
                        .frame(width: 7, height: 7)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { onEdit(button, .singleClick) }

            HStack(spacing: 4) {
                ForEach(RemoteCatalog.descriptor(for: remoteModel).supportedTriggers(for: button)) { trigger in
                    let overridden = isOverridden?(button, trigger) ?? false
                    Button {
                        selectedButton = button
                        onEdit(button, trigger)
                    } label: {
                        VStack(spacing: 1) {
                            Text(trigger.displayName(using: localization))
                                .font(.system(size: 12, weight: overridden ? .semibold : .medium))
                                .foregroundStyle(
                                    overridden
                                        ? Color.white.opacity(0.92)
                                        : .secondary
                                )
                            Text(actionSummary(button, trigger))
                                .font(.system(
                                    size: 12,
                                    weight: overridden ? .bold : (trigger == .singleClick ? .semibold : .regular)
                                ))
                                .foregroundStyle(
                                    overridden
                                        ? Color.white
                                        : .primary
                                )
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background(
                            overridden ? AnyShapeStyle(overrideBadgeFill) : AnyShapeStyle(.quaternary),
                            in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)
                    .help(
                        "\(button.displayName(using: localization)) · \(trigger.displayName(using: localization))\n\(actionHelpSummary?(button, trigger) ?? actionSummary(button, trigger))"
                    )
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .background(
            active
                ? Color.orange.opacity(0.24)
                : hasOverride
                    ? Color.orange.opacity(selected ? 0.18 : 0.11)
                    : selected
                        ? Color.accentColor.opacity(0.10)
                        : Color.primary.opacity(0.035),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(
                    active
                        ? Color.orange.opacity(0.95)
                        : hasOverride
                            ? Color.orange.opacity(selected ? 0.90 : 0.70)
                            : selected
                                ? Color.accentColor.opacity(0.45)
                                : Color.secondary.opacity(0.15),
                    lineWidth: active ? 2.0 : (hasOverride ? 1.5 : 1.0)
                )
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(button.displayName(using: localization)))
    }

    private var voiceCard: some View {
        Button(action: onVoiceSettings) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Image(systemName: "mic.fill")
                        .frame(width: 14)
                    Text(localization.text("button_mapping.voice_button.title"))
                        .font(.system(size: 13, weight: .semibold))
                    Spacer(minLength: 0)
                    Text(localization.text("button_mapping.voice_button.fixed"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(voiceActive ? Color.orange : Color.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            (voiceActive ? Color.orange : Color.secondary).opacity(0.12),
                            in: Capsule()
                        )
                }
                Text(localization.text("button_mapping.voice_button.configure"))
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(
                voiceActive ? Color.orange.opacity(0.12) : Color.primary.opacity(0.035),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(voiceActive ? Color.orange.opacity(0.65) : Color.secondary.opacity(0.15))
            }
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(.plain)
    }

    private struct Metrics {
        let width: CGFloat
        let remoteSize: CGSize
        let height: CGFloat
        let cardWidth: CGFloat
        let cardHeight: CGFloat = 78

        init(width: CGFloat, remoteSize: CGSize, height: CGFloat) {
            self.width = width
            self.remoteSize = remoteSize
            self.height = height
            cardWidth = RemoteMappingLayout.cardWidth(for: width)
        }

        var remoteCenterX: CGFloat { width / 2 }

        func cardCenterX(for side: RemoteMappingSide) -> CGFloat {
            side == .left ? cardWidth / 2 : width - cardWidth / 2
        }

        func cardEdgePoint(side: RemoteMappingSide, targetY: CGFloat) -> CGPoint {
            CGPoint(x: side == .left ? cardWidth : width - cardWidth, y: height * targetY)
        }

        func remotePoint(for anchor: UnitPoint) -> CGPoint {
            RemoteMappingLayout.remotePoint(
                for: anchor,
                canvasWidth: width,
                remoteSize: remoteSize,
                canvasHeight: height
            )
        }
    }
}

struct MappingKeyIcon: View {
    let button: RemoteButton
    var size: CGFloat = 13

    var body: some View {
        if button == .input {
            RemoteInputGlyph(size: size)
        } else {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
        }
    }

    private var symbol: String {
        switch button {
        case .power: return "power"
        case .up: return "chevron.up"
        case .left: return "chevron.left"
        case .ok: return "circle.circle"
        case .right: return "chevron.right"
        case .down: return "chevron.down"
        case .back: return "arrow.uturn.backward"
        case .volumeUp: return "speaker.plus"
        case .home: return "house"
        case .volumeDown: return "speaker.minus"
        case .menu: return "line.3.horizontal"
        case .tv: return "tv"
        case .playPause: return "playpause.fill"
        case .pageUp: return "chevron.up.square"
        case .pageDown: return "chevron.down.square"
        case .delete: return "delete.left"
        case .mute: return "speaker.slash"
        // 这三颗键只属于 Chromecast 遥控器，由它自己的画布渲染；小米画布的卡片集合是
        // `RemoteButton.xiaomiCases`，不会出现它们，这里只是满足枚举穷尽性。
        case .youtube, .netflix: return "play.rectangle"
        case .input: return "rectangle.on.rectangle"
        case .star: return "star"
        }
    }
}
