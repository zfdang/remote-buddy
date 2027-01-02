import SwiftUI

enum ShortcutWheel {
    static func buttons(for model: RemoteModel) -> [RemoteButton] {
        ringButtons(for: model) + [.ok]
    }

    // Clockwise from twelve o'clock. Overrides follow physical keys.
    private static func ringButtons(for model: RemoteModel) -> [RemoteButton] {
        switch model {
        case .chromecastVoiceRemote, .googleStreamerVoiceRemote, .unknown:
            [.up, .mute, .right, .netflix, .down, .youtube, .left, .home]
        case .g10sProBT:
            [.up, .volumeUp, .right, .volumeDown, .down, .pageDown, .left, .pageUp]
        case .rc001, .rc003:
            [.up, .volumeUp, .right, .volumeDown, .down, .menu, .left, .home]
        case .googleTVG10:
            [.up, .primeVideo, .right, .googlePlay, .down, .netflix, .left, .youtube]
        case .t1Remote:
            [.up, .home, .right, .menu, .down, .power, .left, .mute]
        }
    }

    static func defaults(for model: RemoteModel) -> [RemoteButton: ConfiguredButtonAction] {
        let actions: [ButtonAction] = [
            .volumeUp, .appSwitcher, .brightnessDown, .commandQuit,
            .volumeDown, .openCommonPhrases, .brightnessUp, .openFinder
        ]
        var defaults = Dictionary(uniqueKeysWithValues: zip(ringButtons(for: model), actions))
            .mapValues { ConfiguredButtonAction(action: $0, shortcut: nil) }
        defaults[.ok] = ConfiguredButtonAction(action: .openURL, shortcut: nil, urlString: "https://remote.zfdang.com")
        return defaults
    }

    static func allows(_ action: ButtonAction) -> Bool {
        action != .openShortcutWheel && action != .directPassthrough && action != .repeatSingleClick
    }
}

extension RemoteDeviceProfile {
    var wheelActions: [RemoteButton: ConfiguredButtonAction] {
        var actions = ShortcutWheel.defaults(for: model)
        for button in actions.keys {
            if let value = wheelOverrides?[button.rawValue], ShortcutWheel.allows(value.action) {
                actions[button] = value
            }
        }
        return actions
    }
}

extension AppSettings {
    func wheelAction(for button: RemoteButton) -> ConfiguredButtonAction {
        selectedRemoteProfile?.wheelActions[button] ?? .init(action: .disabled, shortcut: nil)
    }

    func setWheelAction(_ value: ConfiguredButtonAction, for button: RemoteButton) {
        guard ShortcutWheel.allows(value.action),
              let index = remoteDeviceProfiles.firstIndex(where: { $0.id == selectedRemoteProfileID }),
              let defaultAction = ShortcutWheel.defaults(for: remoteDeviceProfiles[index].model)[button] else { return }
        var overrides = remoteDeviceProfiles[index].wheelOverrides ?? [:]
        let normalized = value.normalizedForAction()
        overrides[button.rawValue] = normalized == defaultAction ? nil : normalized
        remoteDeviceProfiles[index].wheelOverrides = overrides.isEmpty ? nil : overrides
    }

    func wheelLabels(for actions: [RemoteButton: ConfiguredButtonAction],
                     using localization: LocalizationStore) -> [RemoteButton: String] {
        Dictionary(uniqueKeysWithValues: actions.map { button, action in
            let label = switch action.action {
            case .openCommonPhrases: localization.text("common_phrases.title")
            case .volumeUp: localization.text("wheel.volume_up")
            case .volumeDown: localization.text("wheel.volume_down")
            case .brightnessUp: localization.text("wheel.brightness_up")
            case .brightnessDown: localization.text("wheel.brightness_down")
            default: action.mappingSummary(using: localization, settings: self, button: button)
            }
            return (button, label)
        })
    }
}

struct WheelIcon: View {
    var body: some View {
        ZStack {
            Circle().stroke(lineWidth: 1.4)
            ForEach(0..<8) { i in
                Rectangle().frame(width: 1.2, height: 5)
                    .offset(y: -5.5).rotationEffect(.degrees(Double(i) * 45 + 22.5))
            }
            Circle().stroke(lineWidth: 1.2).frame(width: 6, height: 6)
        }
        .frame(width: 16, height: 16)
        .accessibilityHidden(true)
    }
}

struct ShortcutWheelView: View {
    @EnvironmentObject var localization: LocalizationStore
    let buttons: [RemoteButton]
    let labels: [RemoteButton: String]
    var selected: RemoteButton?
    var size: CGFloat = Self.diameter
    var onSelect: ((RemoteButton) -> Void)?
    nonisolated static let diameter: CGFloat = 472

    private var scale: CGFloat { size / Self.diameter }
    nonisolated static let centerRadius: CGFloat = 88

    @ViewBuilder
    private func slot<S: Shape, Content: View>(_ button: RemoteButton, shape: S,
                                              @ViewBuilder content: () -> Content) -> some View {
        let segment = ZStack {
            shape.fill(selected == button ? Color.indigo.opacity(0.8) : Color.clear)
            shape.stroke(.white.opacity(0.14), lineWidth: 1)
            content()
        }
        .contentShape(shape)
        if let onSelect {
            Button { onSelect(button) } label: { segment }
                .buttonStyle(.plain)
                .contentShape(shape)
                .accessibilityLabel(button.displayName(using: localization))
                .accessibilityValue(labels[button] ?? "")
                .accessibilityAddTraits(selected == button ? .isSelected : [])
                .help(labels[button] ?? "")
        } else {
            segment.accessibilityElement(children: .combine)
        }
    }

    private func actionLabel(_ button: RemoteButton) -> some View {
        VStack(spacing: 5 * scale) {
            Text(button == .volumeUp || button == .volumeDown
                 ? button.displayName(using: localization) : button.shortLabel(using: localization))
                .lineLimit(1).minimumScaleFactor(0.8)
                .font(.system(size: max(11, 14 * scale), weight: .bold)).foregroundStyle(.mint)
            Text(labels[button] ?? "")
                .font(.system(size: max(12, 16 * scale), weight: .medium)).lineLimit(2)
                .multilineTextAlignment(.center).minimumScaleFactor(0.76)
        }
        .frame(width: (button == .ok ? 148 : 108) * scale)
    }

    var body: some View {
        ZStack {
            Circle().fill(Color(red: 0.065, green: 0.055, blue: 0.13).opacity(0.97))
                .overlay(Circle().strokeBorder(.indigo.opacity(0.8), lineWidth: 2))
            ForEach(Array(buttons.filter { $0 != .ok }.enumerated()), id: \.element) { index, button in
                let degrees = Double(index) * 45 - 90
                let angle = Angle.degrees(degrees)
                slot(button, shape: WheelSector(degrees: degrees)) {
                    actionLabel(button)
                        .offset(x: cos(angle.radians) * 161 * scale, y: sin(angle.radians) * 161 * scale)
                }
            }
            let centerSize = Self.centerRadius * 2 * scale
            slot(.ok, shape: Circle()) {
                VStack(spacing: 8) {
                    actionLabel(.ok)
                    if onSelect == nil {
                        Text(localization.text("wheel.hint")).font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
            .frame(width: centerSize, height: centerSize)
        }
        .foregroundStyle(.white)
        .frame(width: size, height: size)
    }
}

private struct WheelSector: Shape {
    let degrees: Double
    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let start = Angle.degrees(degrees - 22.5)
        let end = Angle.degrees(degrees + 22.5)
        var path = Path()
        path.addArc(center: center, radius: rect.width / 2 - 1, startAngle: start, endAngle: end, clockwise: false)
        path.addArc(center: center, radius: rect.width * ShortcutWheelView.centerRadius / ShortcutWheelView.diameter, startAngle: end, endAngle: start, clockwise: true)
        path.closeSubpath()
        return path
    }
}

extension SettingsView {
    var wheelEditorHeader: some View {
        HStack(alignment: .center, spacing: 12) {
            Button {
                if leaveMappingEditor() { mappingEditingTarget = nil }
            } label: {
                Label(localization.text("common_phrases.return_to_buttons"), systemImage: "chevron.left")
            }
            .compatibilityButtonStyle(.standard)
            .accessibilityIdentifier("mapping.back")

            PageHeader(title: localization.text("wheel.edit"))
            Text(localization.text("wheel.scope"))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer(minLength: 0)

            if let profile = settings.selectedRemoteProfile {
                let modelName = remoteBaseModelName(profile)
                let name = remoteDisplayName(profile)
                Text(String(
                    format: localization.text("common_phrases.selected_remote"),
                    locale: localization.locale,
                    name == modelName ? modelName : "\(name) (\(modelName))"
                ))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .accessibilityIdentifier("wheel-selected-remote")
            }
        }
        .frame(minHeight: 28)
        .padding(.horizontal, AppTheme.contentPadding)
        .padding(.top, 12)
        .padding(.bottom, 14)
    }

    func wheelEditor(_ target: ShortcutEditingTarget) -> some View {
        VStack(spacing: 12) {
            let actions = settings.selectedRemoteProfile?.wheelActions ?? [:]
            ShortcutWheelView(buttons: ShortcutWheel.buttons(for: mappingModel),
                              labels: settings.wheelLabels(for: actions, using: localization),
                              selected: target.button, size: 316) { button in
                if button != target.button {
                    openMappingEditor(.init(button: button, trigger: .singleClick, isWheel: true))
                }
            }
            mappingActionBrowser(target, draft: model.mappingEditor.draft)
        }
        .padding(.horizontal, AppTheme.contentPadding)
        .padding(.vertical, 12)
        .onExitCommand {
            guard shortcutCaptureTarget == nil else { return }
            if !mappingSearch.isEmpty {
                mappingSearch = ""
            } else if let draft = model.mappingEditor.draft, draft.isPending {
                if model.mappingEditor.confirmDiscard(using: localization) { cancelMappingDraft(draft) }
            } else if leaveMappingEditor() {
                mappingEditingTarget = nil
            }
        }
    }
}
