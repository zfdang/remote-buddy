import AppKit
import CoreGraphics
import Foundation

struct AirMouseState: Sendable {
    enum Action: Equatable, Sendable {
        case move(point: CGPoint, deltaX: Int8, deltaY: Int8)
        case leftDown(point: CGPoint, clickCount: Int64)
        case leftDrag(point: CGPoint, deltaX: Int8, deltaY: Int8, clickCount: Int64)
        case leftUp(point: CGPoint, clickCount: Int64)
        case scroll(Int32)
    }

    static let doubleClickMaxDistance: CGFloat = 5.0
    static let maxClickCount: Int64 = 3
    static let cursorCoherenceWindow: TimeInterval = 0.016
    static let externalMoveTolerance: CGFloat = 1.5

    private(set) var leftButtonPressed = false
    private(set) var clickCount: Int64 = 0
    private var lastClickDownTime: TimeInterval?
    private var lastClickDownPoint: CGPoint?

    static func resolveEffectiveOrigin(
        systemLocation: CGPoint?,
        lastOrigin: CGPoint?,
        lastTarget: CGPoint?,
        now: TimeInterval,
        lastPostedAt: TimeInterval?,
        coherenceWindow: TimeInterval = cursorCoherenceWindow
    ) -> CGPoint? {
        guard let systemLocation else {
            return lastTarget
        }
        return resolveCursorOrigin(
            systemLocation: systemLocation,
            lastOrigin: lastOrigin,
            lastTarget: lastTarget,
            now: now,
            lastPostedAt: lastPostedAt,
            coherenceWindow: coherenceWindow
        )
    }

    static func resolveCursorOrigin(
        systemLocation: CGPoint,
        lastOrigin: CGPoint?,
        lastTarget: CGPoint?,
        now: TimeInterval,
        lastPostedAt: TimeInterval?,
        coherenceWindow: TimeInterval = cursorCoherenceWindow
    ) -> CGPoint {
        guard let lastTarget,
              let lastPostedAt,
              now >= lastPostedAt,
              now - lastPostedAt <= coherenceWindow
        else {
            return systemLocation
        }
        // If macOS has not applied the prior synthetic move yet, keep integrating from
        // lastTarget so rapid consecutive reports do not drop deltas. If the cursor moved
        // somewhere unrelated (trackpad/physical mouse), follow the system position.
        if let lastOrigin,
           hypot(systemLocation.x - lastOrigin.x, systemLocation.y - lastOrigin.y) <= externalMoveTolerance {
            return lastTarget
        }
        return systemLocation
    }

    static func clampedPoint(
        current: CGPoint,
        deltaX: Int8,
        deltaY: Int8,
        displays: [CGRect]
    ) -> CGPoint {
        let candidate = CGPoint(
            x: current.x + CGFloat(deltaX),
            y: current.y + CGFloat(deltaY)
        )
        guard !displays.isEmpty else { return candidate }
        if displays.contains(where: { $0.contains(candidate) }) {
            return candidate
        }
        var bestPoint = candidate
        var bestDistance = CGFloat.greatestFiniteMagnitude
        for rect in displays where rect.width > 0 && rect.height > 0 {
            let maxX = max(rect.minX, rect.maxX - 1)
            let maxY = max(rect.minY, rect.maxY - 1)
            let clamped = CGPoint(
                x: min(max(candidate.x, rect.minX), maxX),
                y: min(max(candidate.y, rect.minY), maxY)
            )
            let dx = clamped.x - candidate.x
            let dy = clamped.y - candidate.y
            let distance = dx * dx + dy * dy
            if distance < bestDistance {
                bestDistance = distance
                bestPoint = clamped
            }
        }
        return bestPoint
    }

    mutating func actions(
        for report: G10SProBTProtocol.MouseReport,
        currentLocation: CGPoint,
        displays: [CGRect],
        now: TimeInterval = 0,
        doubleClickInterval: TimeInterval = 0.5
    ) -> [Action] {
        var result: [Action] = []
        let hasDelta = report.deltaX != 0 || report.deltaY != 0
        let target = hasDelta
            ? Self.clampedPoint(current: currentLocation, deltaX: report.deltaX, deltaY: report.deltaY, displays: displays)
            : currentLocation
        let nextLeftPressed = report.leftButtonPressed

        if nextLeftPressed && !leftButtonPressed {
            leftButtonPressed = true
            let withinTime = lastClickDownTime.map { now >= $0 && now - $0 <= doubleClickInterval } ?? false
            let withinDistance = lastClickDownPoint.map { prev in
                hypot(target.x - prev.x, target.y - prev.y) <= Self.doubleClickMaxDistance
            } ?? false
            if withinTime && withinDistance {
                clickCount = min(clickCount + 1, Self.maxClickCount)
            } else {
                clickCount = 1
            }
            lastClickDownTime = now
            lastClickDownPoint = target
            result.append(.leftDown(point: target, clickCount: clickCount))
        } else if !nextLeftPressed && leftButtonPressed {
            leftButtonPressed = false
            result.append(.leftUp(point: target, clickCount: max(1, clickCount)))
        } else if hasDelta {
            if nextLeftPressed {
                result.append(.leftDrag(point: target, deltaX: report.deltaX, deltaY: report.deltaY, clickCount: max(1, clickCount)))
            } else {
                result.append(.move(point: target, deltaX: report.deltaX, deltaY: report.deltaY))
            }
        }

        if report.wheel != 0 {
            result.append(.scroll(Int32(report.wheel)))
        }
        return result
    }

    mutating func reset() {
        leftButtonPressed = false
        clickCount = 0
        lastClickDownTime = nil
        lastClickDownPoint = nil
    }

    mutating func releaseActions(currentLocation: CGPoint) -> [Action] {
        let wasPressed = leftButtonPressed
        let activeClickCount = max(1, clickCount)
        reset()
        guard wasPressed else { return [] }
        return [.leftUp(point: currentLocation, clickCount: activeClickCount)]
    }
}

@MainActor
final class AirMouseEventForwarder {
    private var state = AirMouseState()
    private let eventSource = CGEventSource(stateID: .hidSystemState)
    private var cachedDisplayBounds: [CGRect]
    private var screenObserver: NSObjectProtocol?
    private var lastOrigin: CGPoint?
    private var lastTarget: CGPoint?
    private var lastPostedAt: TimeInterval?

    var hasPressedButtons: Bool { state.leftButtonPressed }

    init() {
        self.cachedDisplayBounds = Self.activeDisplayBounds()
        self.screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.cachedDisplayBounds = Self.activeDisplayBounds()
            }
        }
    }

    isolated deinit {
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
        }
    }

    func process(report: G10SProBTProtocol.MouseReport) {
        let now = ProcessInfo.processInfo.systemUptime
        let systemLocation = CGEvent(source: nil)?.location
        guard let origin = AirMouseState.resolveEffectiveOrigin(
            systemLocation: systemLocation,
            lastOrigin: lastOrigin,
            lastTarget: lastTarget,
            now: now,
            lastPostedAt: lastPostedAt
        ) else {
            return
        }
        let actions = state.actions(
            for: report,
            currentLocation: origin,
            displays: cachedDisplayBounds,
            now: now,
            doubleClickInterval: NSEvent.doubleClickInterval
        )
        if let target = actions.compactMap(Self.targetPoint(of:)).last {
            lastOrigin = systemLocation ?? origin
            lastTarget = target
            lastPostedAt = now
        }
        post(actions)
    }

    func releaseAllButtons() {
        let releaseLocation = state.leftButtonPressed ? (CGEvent(source: nil)?.location ?? lastTarget) : nil
        let actions: [AirMouseState.Action]
        if let releaseLocation {
            actions = state.releaseActions(currentLocation: releaseLocation)
        } else {
            state.reset()
            actions = []
        }
        lastOrigin = nil
        lastTarget = nil
        lastPostedAt = nil
        post(actions)
    }

    private static func targetPoint(of action: AirMouseState.Action) -> CGPoint? {
        switch action {
        case let .move(point, _, _),
             let .leftDown(point, _),
             let .leftDrag(point, _, _, _),
             let .leftUp(point, _):
            return point
        case .scroll:
            return nil
        }
    }

    private func post(_ actions: [AirMouseState.Action]) {
        guard !actions.isEmpty else { return }
        for action in actions {
            let event: CGEvent?
            switch action {
            case let .move(point, deltaX, deltaY):
                event = CGEvent(mouseEventSource: eventSource, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)
                event?.setIntegerValueField(.mouseEventDeltaX, value: Int64(deltaX))
                event?.setIntegerValueField(.mouseEventDeltaY, value: Int64(deltaY))
            case let .leftDown(point, clickCount):
                event = CGEvent(mouseEventSource: eventSource, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left)
                event?.setIntegerValueField(.mouseEventClickState, value: clickCount)
            case let .leftDrag(point, deltaX, deltaY, clickCount):
                event = CGEvent(mouseEventSource: eventSource, mouseType: .leftMouseDragged, mouseCursorPosition: point, mouseButton: .left)
                event?.setIntegerValueField(.mouseEventClickState, value: clickCount)
                event?.setIntegerValueField(.mouseEventDeltaX, value: Int64(deltaX))
                event?.setIntegerValueField(.mouseEventDeltaY, value: Int64(deltaY))
            case let .leftUp(point, clickCount):
                event = CGEvent(mouseEventSource: eventSource, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left)
                event?.setIntegerValueField(.mouseEventClickState, value: clickCount)
            case let .scroll(delta):
                event = CGEvent(scrollWheelEvent2Source: eventSource, units: .line, wheelCount: 1, wheel1: delta, wheel2: 0, wheel3: 0)
            }
            guard let event else { continue }
            event.setIntegerValueField(.eventSourceUserData, value: KeyboardInjector.syntheticEventMarker)
            event.post(tap: .cghidEventTap)
        }
    }

    private static func activeDisplayBounds() -> [CGRect] {
        var count: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &count)
        guard count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return [] }
        return ids.prefix(Int(count)).map { CGDisplayBounds($0) }
    }
}
