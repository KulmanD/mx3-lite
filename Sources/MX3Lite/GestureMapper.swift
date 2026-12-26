import CoreGraphics
import Foundation

final class GestureMapper {
    /// What happened to a button's press, so that its release matches.
    private enum HeldButton {
        case suppressed
        case passedAs(Int64)
    }

    private let config: AppConfig
    private let logger: DebugLogger
    private let liveEventDebug: Bool
    private let mxMasterRegistry: MXMasterDeviceRegistry
    private let scrollTransformer: ScrollTransformer
    private let frameScroll: FrameScroll?
    private let frontAppID: () -> String?
    private var gestureState = GestureState()
    private var heldButtons: [Int: HeldButton] = [:]
    var onGestureActivityChanged: ((Bool) -> Void)?

    init(
        config: AppConfig,
        logger: DebugLogger,
        liveEventDebug: Bool,
        mxMasterRegistry: MXMasterDeviceRegistry,
        frontAppID: @escaping () -> String? = SideButtonNavigation.frontAppID
    ) {
        self.config = config
        let transformer = ScrollTransformer(config: config)
        self.scrollTransformer = transformer
        self.frameScroll = config.smoothScroll && config.smoothScrollMode == .displayPaced
            && config.scrollTransformMode == .mxMasterOnly ? FrameScroll(transformer: transformer) : nil
        self.logger = logger
        self.liveEventDebug = liveEventDebug
        self.mxMasterRegistry = mxMasterRegistry
        self.frontAppID = frontAppID
    }

    var eventTypes: [CGEventType] {
        if liveEventDebug {
            return [
                .leftMouseDown,
                .leftMouseUp,
                .rightMouseDown,
                .rightMouseUp,
                .otherMouseDown,
                .otherMouseUp,
                .mouseMoved,
                .leftMouseDragged,
                .rightMouseDragged,
                .otherMouseDragged,
                .scrollWheel
            ]
        }

        return primaryEventTypes + movementEventTypes + (usesConnectionGatedScroll ? [.scrollWheel] : [])
    }

    var usesConnectionGatedScroll: Bool {
        config.scrollTransformMode == .mxMasterOnly && !logger.isEnabled && !liveEventDebug
    }

    var primaryEventTypes: [CGEventType] {
        var types: [CGEventType] = []
        if config.buttons.gesture != nil || config.buttons.back != nil || config.buttons.forward != nil {
            types.append(contentsOf: [.otherMouseDown, .otherMouseUp])
        }

        if config.scrollTransformMode != .disabled && !usesConnectionGatedScroll {
            types.append(.scrollWheel)
        }

        return types
    }

    var movementEventTypes: [CGEventType] {
        config.buttons.gesture == nil ? [] : [.mouseMoved, .leftMouseDragged, .otherMouseDragged]
    }

    func handle(type: CGEventType, event: CGEvent) -> Bool {
        if type.isMouseButtonEvent { cancelDisplayPacedScroll() }
        let suppressed: Bool
        switch type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            suppressed = handleButtonDown(event: event)
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            suppressed = handleButtonUp(event: event)
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            suppressed = handleMovement(type: type, event: event)
        case .scrollWheel:
            suppressed = handleScroll(event: event)
        default:
            suppressed = false
        }

        if liveEventDebug {
            logEvent(type: type, event: event, suppressed: suppressed)
        }

        return suppressed
    }

    func cancelGestureForEventTapInterruption() {
        cancelDisplayPacedScroll()
        guard gestureState.isActive else {
            return
        }

        gestureState.end()
        onGestureActivityChanged?(false)
    }

    func cancelDisplayPacedScroll() {
        frameScroll?.cancel()
    }

#if DEBUG
    var gestureStateForTesting: GestureState {
        gestureState
    }
#endif

    private func handleButtonDown(event: CGEvent) -> Bool {
        let button = Int(event.getIntegerValueField(.mouseEventButtonNumber))
        if gestureState.isActive {
            _ = cancelGestureIfStale(event: event)
        }

        let decision = GestureState.buttonDownDecision(
            button: button,
            buttons: config.buttons,
            gestureActive: gestureState.isActive
        )
        guard decision != .passThrough, mxMasterRegistry.ownsButton(button, event: event) else {
            return false
        }

        heldButtons[button] = .suppressed
        switch decision {
        case .beginGesture:
            gestureState.begin(at: event.location, timestamp: event.timestamp)
            onGestureActivityChanged?(true)
            logger.log("gesture start button=\(button) startLocation=\(event.location.compactDescription)")
            return true
        case .suppressSideButton:
            logger.log("side button suppressed during gesture hold button=\(button)")
            return true
        case .navigate(let back):
            return navigate(back: back, button: button, event: event)
        case .passThrough:
            return false
        }
    }

    private func navigate(back: Bool, button: Int, event: CGEvent) -> Bool {
        let app = frontAppID()
        let method = SideButtonNavigation.method(for: app)
        logger.log("\(back ? "back" : "forward") button=\(button) app=\(app ?? "unknown") -> \(method)")
        switch method {
        case .commandBracket:
            KeySender.sendCommandBracket(left: back)
            return true
        case .controlCommandArrow:
            KeySender.sendControlCommandArrow(left: back)
            return true
        case .mouseButton:
            // The app handles the button itself, so let the real event through.
            let standard = back ? SideButtonNavigation.backButton : SideButtonNavigation.forwardButton
            heldButtons[button] = .passedAs(standard)
            event.setIntegerValueField(.mouseEventButtonNumber, value: standard)
            return false
        }
    }

    private func handleButtonUp(event: CGEvent) -> Bool {
        let button = Int(event.getIntegerValueField(.mouseEventButtonNumber))
        let staleGestureCancelled = gestureState.isActive && cancelGestureIfStale(event: event)

        // Another mouse can release the same button while this one is held.
        guard let held = heldButtons[button], mxMasterRegistry.origin(of: event) != .otherDevice else {
            return false
        }
        heldButtons[button] = nil

        if button == config.buttons.gesture, gestureState.isActive, !staleGestureCancelled {
            logger.log("gesture end button=\(button) final accumulatedDx=\(format(gestureState.accumulatedDx)) accumulatedDy=\(format(gestureState.accumulatedDy)) accumulatedScrollX=\(format(gestureState.accumulatedScrollX)) accumulatedScrollY=\(format(gestureState.accumulatedScrollY))")
            let clicked = gestureState.isClick(at: event.timestamp)
            gestureState.end()
            onGestureActivityChanged?(false)
            if clicked {
                perform(config.gestures.click, source: "click")
            }
        }

        switch held {
        case .suppressed:
            return true
        case .passedAs(let standard):
            event.setIntegerValueField(.mouseEventButtonNumber, value: standard)
            return false
        }
    }

    private func handleMovement(type: CGEventType, event: CGEvent) -> Bool {
        guard gestureState.isActive else {
            return false
        }
        guard !cancelGestureIfStale(event: event) else {
            return false
        }

        // A left drag must keep reaching macOS, or a dragged window stops
        // following the pointer across Spaces.
        let suppressed = type != .leftMouseDragged

        // Keep suppressing movement until release, even after the one allowed action.
        if gestureState.isConsumed && !logger.isEnabled {
            return suppressed
        }
        let step = gestureState.addMovement(to: event.location, invertY: config.invertY)

        logger.log("gesture move type=\(type.label) stepDx=\(format(step.dx)) stepDy=\(format(step.dy)) accumulatedDx=\(format(gestureState.accumulatedDx)) accumulatedDy=\(format(gestureState.accumulatedDy))")

        evaluateGesture(source: "pointer")

        return suppressed
    }

    private func handleScroll(event: CGEvent) -> Bool {
        if frameScroll != nil && FrameScroll.isPostedFrame(event) { return false }
        guard gestureState.isActive else {
            return transformInactiveScroll(event: event)
        }
        guard !cancelGestureIfStale(event: event) else {
            return transformInactiveScroll(event: event)
        }

        if gestureState.isConsumed && !logger.isEnabled {
            return false
        }
        let axis1 = Double(event.getIntegerValueField(.scrollWheelEventDeltaAxis1))
        let axis2 = Double(event.getIntegerValueField(.scrollWheelEventDeltaAxis2))

        gestureState.addScroll(axis1: axis1, axis2: axis2)

        logger.log("gesture scroll axis1=\(format(axis1)) axis2=\(format(axis2)) accumulatedScrollX=\(format(gestureState.accumulatedScrollX)) accumulatedScrollY=\(format(gestureState.accumulatedScrollY))")

        evaluateGesture(source: "scroll")

        return false
    }

    private func cancelGestureIfStale(event: CGEvent) -> Bool {
        guard gestureState.isStale(at: event.timestamp) else {
            return false
        }

        logger.log("stale gesture cancelled")
        gestureState.end()
        onGestureActivityChanged?(false)
        return true
    }

    private func transformInactiveScroll(event: CGEvent) -> Bool {
        if let suppressed = frameScroll?.handle(event, connected: mxMasterRegistry.mayOwnScroll(event)) {
            return suppressed
        }
        if let result = scrollTransformer.apply(
            to: event,
            mxMasterRegistry: mxMasterRegistry,
            captureDebug: liveEventDebug
        ) {
            logger.log(result.debugDescription(prefix: "scroll transform"))
        }
        return false
    }

    private func evaluateGesture(source: String) {
        guard let direction = gestureState.consumeDirection(threshold: config.threshold) else {
            return
        }

        logger.log("gesture direction=\(direction.label) source=\(source) accumulatedDx=\(format(gestureState.accumulatedDx)) accumulatedDy=\(format(gestureState.accumulatedDy)) accumulatedScrollX=\(format(gestureState.accumulatedScrollX)) accumulatedScrollY=\(format(gestureState.accumulatedScrollY))")
        perform(config.gestures.action(for: direction), source: direction.label)
    }

    private func perform(_ action: GestureAction, source: String) {
        logger.log("gesture action=\(action.rawValue) source=\(source)")
        KeySender.perform(action, backend: config.actionBackend, logger: logger)
    }

    private func logEvent(type: CGEventType, event: CGEvent, suppressed: Bool) {
        var fields = [
            "event type=\(type.label)",
            "locationX=\(format(Double(event.location.x)))",
            "locationY=\(format(Double(event.location.y)))",
            "gestureActive=\(gestureState.isActive)",
            "gestureConsumed=\(gestureState.isConsumed)",
            "suppressed=\(suppressed)"
        ]

        if type.isMouseButtonEvent {
            let button = event.getIntegerValueField(.mouseEventButtonNumber)
            fields.append("button=\(button)")
        }

        if type.isMouseMoveEvent {
            let deltaX = event.getIntegerValueField(.mouseEventDeltaX)
            let deltaY = event.getIntegerValueField(.mouseEventDeltaY)
            fields.append("deltaX=\(deltaX)")
            fields.append("deltaY=\(deltaY)")
            fields.append("accumulatedDx=\(format(gestureState.accumulatedDx))")
            fields.append("accumulatedDy=\(format(gestureState.accumulatedDy))")
        }

        if type == .scrollWheel {
            let axis1 = event.getIntegerValueField(.scrollWheelEventDeltaAxis1)
            let axis2 = event.getIntegerValueField(.scrollWheelEventDeltaAxis2)
            let pointAxis1 = event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)
            let pointAxis2 = event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2)
            fields.append("scrollAxis1=\(axis1)")
            fields.append("scrollAxis2=\(axis2)")
            fields.append("scrollPointAxis1=\(pointAxis1)")
            fields.append("scrollPointAxis2=\(pointAxis2)")
            fields.append("accumulatedScrollX=\(format(gestureState.accumulatedScrollX))")
            fields.append("accumulatedScrollY=\(format(gestureState.accumulatedScrollY))")
        }

        logger.log(fields.joined(separator: " "))
    }

    private func format(_ value: Double) -> String {
        String(format: "%.1f", value)
    }
}
