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

    private(set) var leftButtonPressed = false
    private(set) var clickCount: Int64 = 0
    private var lastClickDownTime: TimeInterval?
    private var lastClickDownPoint: CGPoint?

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

    mutating func releaseActions(currentLocation: CGPoint) -> [Action] {
        guard leftButtonPressed else { return [] }
        leftButtonPressed = false
        return [.leftUp(point: currentLocation, clickCount: max(1, clickCount))]
    }
}

@MainActor
final class AirMouseEventForwarder {
    private var state = AirMouseState()

    var hasPressedButtons: Bool { state.leftButtonPressed }

    func process(report: G10SProBTProtocol.MouseReport) {
        let current = CGEvent(source: nil)?.location ?? .zero
        let displays = Self.activeDisplayBounds()
        let actions = state.actions(
            for: report,
            currentLocation: current,
            displays: displays,
            now: ProcessInfo.processInfo.systemUptime,
            doubleClickInterval: NSEvent.doubleClickInterval
        )
        post(actions)
    }

    func releaseAllButtons() {
        guard state.leftButtonPressed else { return }
        let current = CGEvent(source: nil)?.location ?? .zero
        let actions = state.releaseActions(currentLocation: current)
        post(actions)
    }

    private func post(_ actions: [AirMouseState.Action]) {
        guard !actions.isEmpty else { return }
        let source = CGEventSource(stateID: .hidSystemState)
        for action in actions {
            let event: CGEvent?
            switch action {
            case let .move(point, deltaX, deltaY):
                event = CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)
                event?.setIntegerValueField(.mouseEventDeltaX, value: Int64(deltaX))
                event?.setIntegerValueField(.mouseEventDeltaY, value: Int64(deltaY))
            case let .leftDown(point, clickCount):
                event = CGEvent(mouseEventSource: source, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left)
                event?.setIntegerValueField(.mouseEventClickState, value: clickCount)
            case let .leftDrag(point, deltaX, deltaY, clickCount):
                event = CGEvent(mouseEventSource: source, mouseType: .leftMouseDragged, mouseCursorPosition: point, mouseButton: .left)
                event?.setIntegerValueField(.mouseEventClickState, value: clickCount)
                event?.setIntegerValueField(.mouseEventDeltaX, value: Int64(deltaX))
                event?.setIntegerValueField(.mouseEventDeltaY, value: Int64(deltaY))
            case let .leftUp(point, clickCount):
                event = CGEvent(mouseEventSource: source, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left)
                event?.setIntegerValueField(.mouseEventClickState, value: clickCount)
            case let .scroll(delta):
                event = CGEvent(scrollWheelEvent2Source: source, units: .line, wheelCount: 1, wheel1: delta, wheel2: 0, wheel3: 0)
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
