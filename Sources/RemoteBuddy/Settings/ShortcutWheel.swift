import SwiftUI

enum ShortcutWheel {
    // Clockwise from twelve o'clock. Only the action is editable.
    static let buttons: [RemoteButton] = [.up, .mute, .right, .netflix, .down, .youtube, .left, .home]
    static let defaults: [RemoteButton: ConfiguredButtonAction] = [
        .up: ButtonAction.spotlight, .mute: .volumeMute, .right: .commandPaste, .netflix: .playPause,
        .down: .showDesktop, .youtube: .screenshot, .left: .commandCopy, .home: .missionControl
    ].mapValues { ConfiguredButtonAction(action: $0, shortcut: nil) }

    static func allows(_ action: ButtonAction) -> Bool {
        action != .openShortcutWheel && action != .directPassthrough && action != .repeatSingleClick
    }
}

extension AppSettings {
    func wheelAction(for button: RemoteButton) -> ConfiguredButtonAction {
        guard ShortcutWheel.buttons.contains(button), let value = shortcutWheel[button],
              ShortcutWheel.allows(value.action) else { return .init(action: .disabled, shortcut: nil) }
        return value
    }

    func wheelLabels(using localization: LocalizationStore) -> [RemoteButton: String] {
        Dictionary(uniqueKeysWithValues: ShortcutWheel.buttons.map { button in
            (button, wheelAction(for: button).mappingSummary(using: localization, settings: self, button: button))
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
    let labels: [RemoteButton: String]
    var selected: RemoteButton?
    var onSelect: ((RemoteButton) -> Void)?
    static let diameter: CGFloat = 472

    var body: some View {
        ZStack {
            Circle().fill(Color(red: 0.065, green: 0.055, blue: 0.13).opacity(0.97))
                .overlay(Circle().strokeBorder(.indigo.opacity(0.8), lineWidth: 2))
            ForEach(Array(ShortcutWheel.buttons.enumerated()), id: \.element) { index, button in
                let degrees = Double(index) * 45 - 90
                let angle = Angle.degrees(degrees)
                let sector = WheelSector(degrees: degrees)
                ZStack {
                    sector.fill(selected == button ? Color.indigo.opacity(0.8) : Color.clear)
                    sector.stroke(.white.opacity(0.14), lineWidth: 1)
                    VStack(spacing: 5) {
                        Text(button.shortLabel(using: localization))
                            .font(.system(size: 14, weight: .bold)).foregroundStyle(.mint)
                        Text(labels[button] ?? "")
                            .font(.system(size: 16, weight: .medium)).lineLimit(2)
                            .multilineTextAlignment(.center).minimumScaleFactor(0.76)
                    }
                    .frame(width: 108)
                    .offset(x: cos(angle.radians) * 161, y: sin(angle.radians) * 161)
                }
                .contentShape(sector)
                .onTapGesture { onSelect?(button) }
                .accessibilityElement(children: .combine)
                .help(labels[button] ?? "")
            }
            VStack(spacing: 8) {
                WheelIcon().foregroundStyle(.mint)
                Text(localization.text("wheel.title")).font(.headline)
                if onSelect == nil {
                    Text(localization.text("wheel.hint")).font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        .foregroundStyle(.white)
        .frame(width: Self.diameter, height: Self.diameter)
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
        path.addArc(center: center, radius: 88, startAngle: end, endAngle: start, clockwise: true)
        path.closeSubpath()
        return path
    }
}

extension SettingsView {
    func wheelEditorHeader(_ target: ShortcutEditingTarget) -> some View {
        HStack(spacing: 14) {
            Button {
                if leaveMappingEditor() { mappingEditingTarget = nil }
            } label: {
                Label(localization.text("mapping.overview"), systemImage: "chevron.left")
            }
            .compatibilityButtonStyle(.standard)
            Button { showingWheelPreview.toggle() } label: {
                HStack {
                    WheelIcon()
                    Text(localization.text("wheel.title"))
                    Image(systemName: "chevron.down")
                }
            }
            .compatibilityButtonStyle(.standard)
            .popover(isPresented: $showingWheelPreview) {
                ShortcutWheelView(labels: settings.wheelLabels(using: localization), selected: target.button) { button in
                    showingWheelPreview = false
                    if button != target.button { openMappingEditor(.init(button: button, trigger: .singleClick, isWheel: true)) }
                }.padding()
            }
            Text(localization.text("wheel.edit")).foregroundStyle(.secondary)
            Spacer()
        }
        .padding(AppTheme.contentPadding)
    }

    func wheelEditor(_ target: ShortcutEditingTarget) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            let labels = settings.wheelLabels(using: localization)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4)) {
                ForEach(ShortcutWheel.buttons) { button in
                    let active = button == target.button
                    Button {
                        if !active { openMappingEditor(.init(button: button, trigger: .singleClick, isWheel: true)) }
                    } label: {
                        VStack(spacing: 3) {
                            Text(button.shortLabel(using: localization)).font(.headline)
                            Text(labels[button] ?? "").font(.callout)
                        }
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(Color.accentColor.opacity(active ? 0.16 : 0.04), in: RoundedRectangle(cornerRadius: 8))
                        .foregroundStyle(active ? Color.accentColor : .primary)
                    }
                    .buttonStyle(.plain)
                    .help(labels[button] ?? "")
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
            }
            Button(localization.text("mapping.disabled")) { chooseMappingAction(.disabled, target: target) }
                .buttonStyle(.link)
                .disabled(settings.wheelAction(for: target.button).action == .disabled && model.mappingEditor.draft == nil)
            mappingActionBrowser(target, draft: model.mappingEditor.draft)
        }
        .padding(AppTheme.contentPadding)
        .onExitCommand {
            guard shortcutCaptureTarget == nil else { return }
            if !mappingSearch.isEmpty { mappingSearch = "" }
            else if leaveMappingEditor() { mappingEditingTarget = nil }
        }
    }
}
