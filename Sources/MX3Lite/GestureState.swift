import CoreGraphics

enum ButtonDownDecision: Equatable {
    case beginGesture
    case suppressSideButton
    case navigate(back: Bool)
    case passThrough
}

struct GestureState {
    static let staleHoldTimeout: CGEventTimestamp = 30_000_000_000
    static let clickTimeout: CGEventTimestamp = 500_000_000
    static let clickMovementLimit = 20.0

    private(set) var isActive = false
    private(set) var isConsumed = false
    private(set) var lastLocation: CGPoint?
    private(set) var startedAt: CGEventTimestamp?
    private(set) var accumulatedDx = 0.0
    private(set) var accumulatedDy = 0.0
    private(set) var accumulatedScrollX = 0.0
    private(set) var accumulatedScrollY = 0.0

    static func buttonDownDecision(button: Int, buttons: ButtonConfig, gestureActive: Bool) -> ButtonDownDecision {
        if button == buttons.gesture {
            return .beginGesture
        }
        if button == buttons.back {
            return gestureActive ? .suppressSideButton : .navigate(back: true)
        }
        if button == buttons.forward {
            return gestureActive ? .suppressSideButton : .navigate(back: false)
        }
        return .passThrough
    }

    mutating func begin(at location: CGPoint, timestamp: CGEventTimestamp = 0) {
        isActive = true
        isConsumed = false
        lastLocation = location
        startedAt = timestamp
        accumulatedDx = 0
        accumulatedDy = 0
        accumulatedScrollX = 0
        accumulatedScrollY = 0
    }

    mutating func end() {
        isActive = false
        isConsumed = false
        lastLocation = nil
        startedAt = nil
        accumulatedDx = 0
        accumulatedDy = 0
        accumulatedScrollX = 0
        accumulatedScrollY = 0
    }

    func isStale(at timestamp: CGEventTimestamp, timeout: CGEventTimestamp = staleHoldTimeout) -> Bool {
        guard isActive, let startedAt, timestamp >= startedAt else {
            return false
        }
        return timestamp - startedAt >= timeout
    }

    @discardableResult
    mutating func addMovement(to location: CGPoint, invertY: Bool) -> (dx: Double, dy: Double) {
        guard isActive else {
            return (0, 0)
        }

        let previousLocation = lastLocation ?? location
        let dx = Double(location.x - previousLocation.x)
        let stepDy = Double(location.y - previousLocation.y)
        let dy = invertY ? -stepDy : stepDy
        accumulatedDx += dx
        accumulatedDy += dy
        lastLocation = location
        return (dx, dy)
    }

    mutating func addScroll(axis1: Double, axis2: Double) {
        guard isActive else {
            return
        }
        accumulatedScrollY += axis1
        accumulatedScrollX += axis2
    }

    /// A short press that barely moved. An abandoned slide is not a click.
    func isClick(at timestamp: CGEventTimestamp) -> Bool {
        guard isActive, !isConsumed, let startedAt, timestamp >= startedAt else {
            return false
        }
        return timestamp - startedAt < Self.clickTimeout
            && max(abs(accumulatedDx), abs(accumulatedDy)) < Self.clickMovementLimit
            && accumulatedScrollX == 0 && accumulatedScrollY == 0
    }

    mutating func consumeDirection(threshold: Double) -> ArrowDirection? {
        guard isActive, !isConsumed else {
            return nil
        }

        let threshold = max(threshold, 1)
        let direction: ArrowDirection
        if accumulatedDx < -threshold {
            direction = .left
        } else if accumulatedDx > threshold {
            direction = .right
        } else if accumulatedDy < -threshold {
            direction = .up
        } else if accumulatedDy > threshold {
            direction = .down
        } else if accumulatedScrollX < -threshold {
            direction = .left
        } else if accumulatedScrollX > threshold {
            direction = .right
        } else if accumulatedScrollY < -threshold {
            direction = .up
        } else if accumulatedScrollY > threshold {
            direction = .down
        } else {
            return nil
        }

        isConsumed = true
        return direction
    }
}
