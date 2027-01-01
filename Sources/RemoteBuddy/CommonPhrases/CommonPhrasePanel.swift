import AppKit
import Combine
import SwiftUI

private final class CommonPhrasePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class CommonPhraseController: ObservableObject {
    let store: CommonPhraseStore
    @Published private(set) var messageKey = "common_phrases.panel_hint"
    @Published private(set) var isVisible = false
    @Published private(set) var extraRows: [[RemoteButton?]] = []
    var onWillOpen: (() -> Void)?
    private var routing = CommonPhraseRouting()
    private var wheelSelection: ((RemoteButton) -> Void)?
    private var panel: NSPanel?
    private var feedbackPanel: NSPanel?
    private var feedbackGeneration: UInt64 = 0
    private let inserter: CommonPhraseInserter
    private let frontmostProcessID: () -> pid_t?
    private var targetPID: pid_t?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var generation: UInt64 = 0
    private var localization: LocalizationSnapshot?

    init(
        store: CommonPhraseStore,
        inserter: CommonPhraseInserter = CommonPhraseInserter(),
        frontmostProcessID: @escaping () -> pid_t? = { NSWorkspace.shared.frontmostApplication?.processIdentifier }
    ) {
        self.store = store
        self.inserter = inserter
        self.frontmostProcessID = frontmostProcessID
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        let activated = workspaceCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] notification in
            let processIdentifier = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?
                .processIdentifier
            MainActor.assumeIsolated {
                guard let self, self.isVisible,
                      let processIdentifier,
                      processIdentifier != self.targetPID else { return }
                self.close(reason: "frontmost_changed")
            }
        }
        observers.append((workspaceCenter, activated))
        let resigned = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.close(reason: "app_background") }
        }
        observers.append((.default, resigned))
        let slept = workspaceCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.close(reason: "system_sleep") }
        }
        observers.append((workspaceCenter, slept))
        let locked = workspaceCenter.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.close(reason: "session_inactive") }
        }
        observers.append((workspaceCenter, locked))
    }

    isolated deinit { for (center, observer) in observers { center.removeObserver(observer) } }

    @discardableResult
    @MainActor func open(source: String, model: RemoteModel? = nil, localization: LocalizationStore) -> Bool {
        guard store.isAvailable else {
            AppLogger.shared.write("COMMON_PHRASES PANEL phase=failed reason=resource_unavailable")
            return false
        }
        if isVisible, wheelSelection == nil, routing.owner == source {
            close(reason: "toggle_button")
            return true
        }
        close(reason: "superseded")
        onWillOpen?()
        self.localization = localization.snapshot
        generation &+= 1
        targetPID = frontmostProcessID()
        let buttons = CommonPhraseStore.buttons(for: model)
        let rows = CommonPhraseStore.extraButtonRows(for: model)
        routing.open(source: source, buttons: buttons)
        extraRows = rows
        messageKey = buttons.contains(.power)
            ? "common_phrases.panel_hint_back_voice"
            : "common_phrases.panel_hint"
        isVisible = true
        let baseSize = CommonPhrasePanelView.size(forRows: rows)
        let hosting = NSHostingView(rootView: CommonPhrasePanelView(controller: self).environmentObject(localization))
        hosting.layoutSubtreeIfNeeded()
        let size = CGSize(width: baseSize.width, height: max(baseSize.height, hosting.fittingSize.height))
        present(hosting, size: size)
        return true
    }

    func openWheel(source: String, model: RemoteModel, localization: LocalizationStore, labels: [RemoteButton: String],
                   onSelect: @escaping (RemoteButton) -> Void) -> Bool {
        if isVisible, wheelSelection != nil, routing.owner == source {
            close(reason: "toggle_button")
            return true
        }
        close(reason: "superseded")
        onWillOpen?()
        generation &+= 1
        targetPID = frontmostProcessID()
        wheelSelection = onSelect
        let buttons = ShortcutWheel.buttons(for: model)
        routing.open(source: source, buttons: buttons)
        isVisible = true
        let hosting = NSHostingView(rootView: ShortcutWheelView(buttons: buttons, labels: labels).environmentObject(localization))
        let diameter = ShortcutWheelView.diameter
        present(hosting, size: CGSize(width: diameter, height: diameter))
        return true
    }

    private func present(_ hosting: NSView, size: CGSize) {
        let window = CommonPhrasePanel(contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.level = .floating
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.ignoresMouseEvents = wheelSelection != nil
        window.contentView = hosting
        if let frame = NSScreen.main?.frame {
            window.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2))
        }
        panel = window
        window.orderFrontRegardless()
        let source = routing.owner?.hasPrefix("hid:") == true ? "remote" : "host"
        AppLogger.shared.write("\(panelLogName) operation_id=\(generation) phase=opened result=visible source=\(source)")
    }

    private var panelLogName: String {
        wheelSelection == nil ? "COMMON_PHRASES PANEL" : "SHORTCUT_WHEEL PANEL"
    }

    func close(reason: String) {
        let logName = panelLogName
        wheelSelection = nil
        routing.close()
        inserter.cancelPending()
        guard isVisible || feedbackPanel != nil else { return }
        feedbackPanel?.orderOut(nil)
        feedbackPanel?.contentView = nil
        feedbackPanel = nil
        isVisible = false
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
        AppLogger.shared.write("\(logName) operation_id=\(generation) phase=closed reason=\(reason)")
        generation &+= 1
    }

    func reset(source: String) {
        if routing.owner == source { close(reason: "input_reset") }
        routing.reset(source: source)
    }

    @MainActor
    func handle(_ button: RemoteButton, phase: RemoteButtonPhase, source: String) -> Bool {
        switch routing.handle(button, phase: phase, source: source) {
        case .unhandled: return false
        case .consumed: return true
        case .close: close(reason: button.rawValue)
        case let .insert(button):
            if let wheelSelection {
                let sameTarget = targetPID == frontmostProcessID()
                close(reason: "wheel_selection")
                if sameTarget { wheelSelection(button) }
            } else {
                insert(button)
            }
        }
        return true
    }

    func claims(_ button: RemoteButton, source: String) -> Bool { routing.claims(button, source: source) }

    /// The owner's voice key closes a visible panel like Back; it does not start voice input.
    func closeForVoiceKey(source: String) -> Bool {
        guard isVisible, routing.owner == source else { return false }
        close(reason: "voice_key")
        return true
    }

    @MainActor
    func insert(_ button: RemoteButton) {
        guard isVisible, let targetPID else { return }
        let phrase = store.phrase(for: button)
        // End the one-shot panel before submitting. Its held release remains
        // claimed, and the new insertion survives the panel's cancellation.
        close(reason: "selection")
        guard let phrase else {
            AppLogger.shared.write("COMMON_PHRASES INSERT operation_id=\(generation) phase=failed result=failed reason=no_phrase")
            showFailure("common_phrases.error.no_phrase")
            return
        }
        let current = generation
        inserter.insert(phrase.insertionText, into: targetPID) { [weak self] key in
            guard let self, self.generation == current, key.hasPrefix("common_phrases.error.") else { return }
            self.showFailure(key)
        }
    }

    @MainActor
    func insertDirectText(
        _ text: String,
        completion: @escaping @MainActor @Sendable (String) -> Void
    ) -> Bool {
        // An open panel stays modal for its owning remote; this closes a panel owned by another source.
        if isVisible {
            close(reason: "direct_phrase")
        }
        guard let targetPID = frontmostProcessID() else { return false }
        inserter.insert(text, into: targetPID, completion: completion)
        return true
    }

    static func feedbackToastView(text: String) -> some View {
        Text(text)
            .font(.system(size: 16, weight: .medium))
            .multilineTextAlignment(.center)
            .foregroundStyle(.white)
            .fixedSize(horizontal: false, vertical: true)
            .padding(16)
            .frame(width: 300)
            .frame(minHeight: 100)
            .background(Color(white: 0.075).opacity(0.92), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    static func feedbackToastSize(for text: String) -> CGSize {
        let hosting = NSHostingView(rootView: feedbackToastView(text: text))
        hosting.layoutSubtreeIfNeeded()
        return CGSize(width: 300, height: max(100, ceil(hosting.fittingSize.height)))
    }

    private func showFailure(_ key: String) {
        guard let localization else { return }
        feedbackPanel?.close()
        feedbackPanel = nil
        feedbackGeneration &+= 1
        let feedbackToken = feedbackGeneration
        messageKey = key
        let hosting = NSHostingView(rootView: Self.feedbackToastView(text: localization.text(key)))
        hosting.layoutSubtreeIfNeeded()
        let size = CGSize(width: 300, height: max(100, ceil(hosting.fittingSize.height)))
        let window = CommonPhrasePanel(contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.level = .floating
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.contentView = hosting
        if let screen = ActionFeedbackScreenResolver.preferredScreen() {
            let origin = ActionFeedbackLayout.origin(
                visibleFrame: screen.visibleFrame,
                panelSize: size,
                contentPadding: 0
            )
            window.setFrameOrigin(origin)
        }
        feedbackPanel = window
        window.orderFrontRegardless()
        AppLogger.shared.write("COMMON_PHRASES FEEDBACK operation_id=\(generation) phase=shown result=visible reason=insertion_failed")
        let current = generation
        let duration: TimeInterval = [
            "common_phrases.error.input_unavailable",
            "common_phrases.error.clipboard_sensitive_content",
            "common_phrases.error.clipboard_permission_required",
        ].contains(key) ? 5 : 3
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            guard let self, self.generation == current,
                  self.feedbackGeneration == feedbackToken else { return }
            self.close(reason: "failure_hint_timeout")
        }
    }
}

struct CommonPhrasePanelView: View {
    static func size(forRows rows: [[RemoteButton?]]) -> CGSize {
        guard !rows.isEmpty else { return CGSize(width: 348, height: 376) }
        let height: CGFloat = switch rows.count {
        case 1: 476
        case 2: 566
        case 3: 656
        default: 656 + CGFloat(rows.count - 3) * 90
        }
        return CGSize(width: 348, height: height)
    }
    @ObservedObject var controller: CommonPhraseController
    @EnvironmentObject private var localization: LocalizationStore

    var body: some View {
        VStack(spacing: 12) {
            Text(localization.text(controller.messageKey))
                .font(.system(size: 14, weight: .medium))
                .lineSpacing(4)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 32)
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .top)
            CommonPhrasePad(store: controller.store, diameter: 272, onSelect: controller.insert)
            if !controller.extraRows.isEmpty {
                CommonPhraseKeyGrid(store: controller.store, rows: controller.extraRows, keyDiameter: 44,
                                    onSelect: controller.insert)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(width: Self.size(forRows: controller.extraRows).width)
        .frame(minHeight: Self.size(forRows: controller.extraRows).height)
        .overlay(alignment: .topTrailing) {
            Button { controller.close(reason: "close_button") } label: {
                Image(systemName: "xmark").font(.system(size: 16, weight: .semibold))
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(14)
            .accessibilityLabel(localization.text("common_phrases.close"))
        }
        .foregroundStyle(.white)
        .background(
            RoundedRectangle(cornerRadius: 22)
                .fill(Color(white: 0.11).opacity(0.93))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22)
                .stroke(Color.white.opacity(0.18), lineWidth: 1)
        )
        .environment(\.colorScheme, .dark)
    }
}

enum CommonPhrasePadSurface {
    case overlayDark
    case adaptive
}

/// The panel and the editor share the same layout; callers decide whether a
/// press inserts text or merely selects the assignment position.
struct CommonPhrasePad: View {
    @ObservedObject var store: CommonPhraseStore
    var diameter: CGFloat
    var selectedButton: RemoteButton? = nil
    var surfaceStyle: CommonPhrasePadSurface = .overlayDark
    var onSelect: (RemoteButton) -> Void
    @EnvironmentObject private var localization: LocalizationStore
    @Environment(\.colorScheme) private var colorScheme

    private var usesDarkSurface: Bool {
        surfaceStyle == .overlayDark || colorScheme == .dark
    }

    private var padForeground: Color {
        usesDarkSurface ? .white : .primary
    }

    private var outerGradient: LinearGradient {
        usesDarkSurface
            ? LinearGradient(colors: [Color(white: 0.16), Color(white: 0.065)], startPoint: .topLeading, endPoint: .bottomTrailing)
            : LinearGradient(colors: [Color(white: 0.96), Color(white: 0.90)], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    private var innerGradient: LinearGradient {
        usesDarkSurface
            ? LinearGradient(colors: [Color(white: 0.19), Color(white: 0.085)], startPoint: .topLeading, endPoint: .bottomTrailing)
            : LinearGradient(colors: [Color(white: 0.99), Color(white: 0.93)], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    private var idleStrokeColor: Color {
        usesDarkSurface ? Color.white.opacity(0.22) : Color.primary.opacity(0.16)
    }

    var body: some View {
        ZStack {
            Circle()
                .fill(outerGradient)
                .overlay(Circle().stroke(idleStrokeColor, lineWidth: 1))
                .shadow(color: .black.opacity(usesDarkSurface ? 0.25 : 0.08), radius: 5, y: 3)
            ForEach([RemoteButton.up, .right, .down, .left]) { button in
                direction(button)
            }
            Button { onSelect(.ok) } label: {
                VStack(spacing: 5) {
                    Text(RemoteButton.ok.shortLabel(using: localization)).font(.system(size: diameter > 300 ? 22 : 17, weight: .semibold))
                    phraseLabel(.ok)
                }
                .frame(width: diameter * 0.38, height: diameter * 0.38)
                .background(innerGradient, in: Circle())
                .overlay(Circle().stroke(selectedButton == .ok ? Color.accentColor : idleStrokeColor,
                                         lineWidth: selectedButton == .ok ? 2 : 1))
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(RemoteButton.ok.shortLabel(using: localization)))
            .accessibilityValue(store.phrase(for: .ok)?.label ?? localization.text("common_phrases.unassigned"))
            .accessibilityIdentifier("common-phrases-position-ok")
            .accessibilityAddTraits(selectedButton == .ok ? .isSelected : [])
        }
        .foregroundStyle(padForeground)
        .frame(width: diameter, height: diameter)
    }

    private func direction(_ button: RemoteButton) -> some View {
        let vertical = button == .up || button == .down
        let position: CGPoint = switch button {
        case .up: CGPoint(x: 0.5, y: 0.17)
        case .down: CGPoint(x: 0.5, y: 0.84)
        case .left: CGPoint(x: 0.15, y: 0.5)
        default: CGPoint(x: 0.85, y: 0.5)
        }
        let symbol: String = switch button {
        case .up: "chevron.up"
        case .down: "chevron.down"
        case .left: "chevron.left"
        default: "chevron.right"
        }
        let sector = CommonPhraseDirectionSector(button: button)
        return Button { onSelect(button) } label: {
            ZStack {
                sector.fill(selectedButton == button ? Color.accentColor.opacity(0.25) : .clear)
                if selectedButton == button {
                    sector.stroke(Color.accentColor, lineWidth: 2)
                }
                VStack(spacing: 6) {
                    Image(systemName: symbol)
                        .font(.system(size: diameter > 300 ? 23 : 18, weight: .semibold))
                    phraseLabel(button)
                }
                .frame(width: diameter * (vertical ? 0.52 : 0.27))
                .position(x: diameter * position.x, y: diameter * position.y)
            }
            .frame(width: diameter, height: diameter)
            .contentShape(sector)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(localization.text("common_phrases.key.\(button.rawValue)"))
        .accessibilityValue(store.phrase(for: button)?.label ?? localization.text("common_phrases.unassigned"))
        .accessibilityIdentifier("common-phrases-position-\(button.rawValue)")
        .accessibilityAddTraits(selectedButton == button ? .isSelected : [])
    }

    private func phraseLabel(_ button: RemoteButton) -> some View {
        Text(store.phrase(for: button)?.label ?? localization.text("common_phrases.unassigned"))
            .font(.system(size: diameter > 300 ? 15 : 12))
            .lineLimit(2).multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct CommonPhraseDirectionSector: Shape {
    let button: RemoteButton

    func path(in rect: CGRect) -> Path {
        let start: Double = switch button {
        case .up: 225
        case .right: 315
        case .down: 45
        default: 135
        }
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let outer = min(rect.width, rect.height) / 2
        let inner = outer * 0.38
        var path = Path()
        path.addArc(center: center, radius: outer, startAngle: .degrees(start),
                    endAngle: .degrees(start + 90), clockwise: false)
        path.addLine(to: CGPoint(x: center.x + inner * cos((start + 90) * .pi / 180),
                                y: center.y + inner * sin((start + 90) * .pi / 180)))
        path.addArc(center: center, radius: inner, startAngle: .degrees(start + 90),
                    endAngle: .degrees(start), clockwise: true)
        path.closeSubpath()
        return path
    }
}
