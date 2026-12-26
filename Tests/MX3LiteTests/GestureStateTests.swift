import CoreGraphics
import XCTest
@testable import MX3Lite

final class GestureStateTests: XCTestCase {
    func testNormalEventTypesSeparateContinuousMovementFromPrimaryEvents() {
        var config = AppConfig.default
        config.scrollTransformMode = .mxMasterOnly
        let mapper = GestureMapper(
            config: config,
            logger: DebugLogger(enabled: false),
            liveEventDebug: false,
            mxMasterRegistry: MXMasterDeviceRegistry(logger: DebugLogger(enabled: false), debug: false)
        )

        XCTAssertEqual(mapper.primaryEventTypes, [.otherMouseDown, .otherMouseUp])
        XCTAssertTrue(mapper.usesConnectionGatedScroll)
        XCTAssertTrue(mapper.eventTypes.contains(.scrollWheel))
        XCTAssertEqual(mapper.movementEventTypes, [.mouseMoved, .leftMouseDragged, .otherMouseDragged])

        config.buttons.gesture = nil
        XCTAssertTrue(makeMapper(config: config).movementEventTypes.isEmpty)
    }

    func testLeftDragContributesToGestureWithoutBeingSuppressed() throws {
        var config = AppConfig.default
        config.threshold = 100
        let mapper = makeMapper(config: config)
        let drag = try mouseEvent(type: .leftMouseDragged, location: CGPoint(x: 20, y: 0), timestamp: 2)

        XCTAssertTrue(mapper.handle(type: .otherMouseDown, event: try buttonEvent(type: .otherMouseDown, timestamp: 1)))
        XCTAssertFalse(mapper.handle(type: .leftMouseDragged, event: drag))
        XCTAssertEqual(mapper.gestureStateForTesting.accumulatedDx, 20)

        let otherDrag = try mouseEvent(type: .otherMouseDragged, location: CGPoint(x: 30, y: 0), timestamp: 3)
        XCTAssertTrue(mapper.handle(type: .otherMouseDragged, event: otherDrag))
        XCTAssertEqual(mapper.gestureStateForTesting.accumulatedDx, 30)
    }

    func testConnectionEdgesAndHoldControlScrollTap() {
        let registry = MXMasterDeviceRegistry(logger: DebugLogger(enabled: false), debug: false)
        let device = MXMasterDeviceInfo(product: "MX Master", vendorID: 0x046D, productID: nil)
        var state = ScrollTapState(connected: registry.hasConnectedDevice)
        var edges: [Bool] = []
        registry.onConnectionChanged = { connected in
            state.connected = connected
            edges.append(connected)
        }
        XCTAssertFalse(state.enabled)
        registry.setDevicesForTesting([device, device])
        XCTAssertTrue(state.enabled)
        registry.setDevicesForTesting([device])
        state.holding = true
        registry.setDevicesForTesting([])
        XCTAssertTrue(state.enabled)
        state.holding = false
        XCTAssertFalse(state.enabled)
        state.holding = true
        XCTAssertTrue(state.enabled)
        registry.setDevicesForTesting([device])
        state.holding = false
        XCTAssertTrue(state.enabled)
        XCTAssertEqual(edges, [true, false, true])
        var config = AppConfig.default
        config.scrollTransformMode = .global
        XCTAssertTrue(makeMapper(config: config).primaryEventTypes.contains(.scrollWheel))
        config.scrollTransformMode = .disabled
        XCTAssertFalse(makeMapper(config: config).eventTypes.contains(.scrollWheel))
    }

    func testConsumedHoldSuppressesMovementPassesScrollAndStillExpires() throws {
        var config = transformedScrollConfig()
        config.gestures.down = .disabled
        let mapper = makeMapper(config: config)
        let down = try buttonEvent(type: .otherMouseDown, timestamp: 1)
        let move = try movementEvent(location: CGPoint(x: 0, y: 300), timestamp: 2)
        XCTAssertTrue(mapper.handle(type: .otherMouseDown, event: down))
        XCTAssertTrue(mapper.handle(type: .mouseMoved, event: move))
        XCTAssertTrue(mapper.gestureStateForTesting.isConsumed)
        let extra = try movementEvent(location: CGPoint(x: 500, y: 0), timestamp: 3)
        XCTAssertTrue(mapper.handle(type: .mouseMoved, event: extra))
        XCTAssertEqual(mapper.gestureStateForTesting.accumulatedDx, 0)
        let scroll = try scrollEvent(axis1: 4, timestamp: 4)
        XCTAssertFalse(mapper.handle(type: .scrollWheel, event: scroll))
        XCTAssertEqual(scroll.getIntegerValueField(.scrollWheelEventDeltaAxis1), 4)
        XCTAssertEqual(mapper.gestureStateForTesting.accumulatedScrollY, 0)
        let up = try buttonEvent(type: .otherMouseUp, timestamp: 5)
        XCTAssertTrue(mapper.handle(type: .otherMouseUp, event: up))
        assertInactiveAndCleared(mapper.gestureStateForTesting)
        XCTAssertTrue(mapper.handle(type: .otherMouseDown, event: down))
        XCTAssertTrue(mapper.handle(type: .mouseMoved, event: move))
        scroll.timestamp = 1 + GestureState.staleHoldTimeout
        XCTAssertFalse(mapper.handle(type: .scrollWheel, event: scroll))
        XCTAssertEqual(scroll.getIntegerValueField(.scrollWheelEventDeltaAxis1), -4)
        assertInactiveAndCleared(mapper.gestureStateForTesting)
    }

    func testLeftDragKeepsReachingMacOSBeforeAndAfterTheGestureFires() throws {
        var config = AppConfig.default
        config.gestures.right = .disabled
        let mapper = makeMapper(config: config)
        func drag(_ type: CGEventType, _ x: Double, _ time: CGEventTimestamp) throws -> Bool {
            let event = try mouseEvent(type: type, location: CGPoint(x: x, y: 0), timestamp: time)
            return mapper.handle(type: type, event: event)
        }
        XCTAssertTrue(mapper.handle(type: .otherMouseDown, event: try buttonEvent(type: .otherMouseDown, timestamp: 1)))
        XCTAssertFalse(try drag(.leftMouseDragged, 20, 2))
        XCTAssertFalse(mapper.gestureStateForTesting.isConsumed)
        XCTAssertFalse(try drag(.leftMouseDragged, 300, 3))
        XCTAssertTrue(mapper.gestureStateForTesting.isConsumed)
        XCTAssertFalse(try drag(.leftMouseDragged, 320, 4))
        XCTAssertTrue(try drag(.otherMouseDragged, 340, 5))
    }

    func testDebugWorkerRetainsConsumedGestureDiagnostics() throws {
        var config = AppConfig.default
        config.gestures.down = .disabled
        let logger = DebugLogger(enabled: true)
        let mapper = GestureMapper(config: config, logger: logger, liveEventDebug: false,
                                   mxMasterRegistry: connectedRegistry(logger: logger, debug: true))
        XCTAssertTrue(mapper.primaryEventTypes.contains(.scrollWheel))
        XCTAssertFalse(mapper.usesConnectionGatedScroll)
        let down = try buttonEvent(type: .otherMouseDown, timestamp: 1)
        let move = try movementEvent(location: CGPoint(x: 0, y: 300), timestamp: 2)
        let extra = try movementEvent(location: CGPoint(x: 5, y: 330), timestamp: 3)
        let scroll = try scrollEvent(axis1: 4, timestamp: 4)
        XCTAssertTrue(mapper.handle(type: .otherMouseDown, event: down))
        XCTAssertTrue(mapper.handle(type: .mouseMoved, event: move))
        XCTAssertTrue(mapper.gestureStateForTesting.isConsumed)
        XCTAssertTrue(mapper.handle(type: .mouseMoved, event: extra))
        XCTAssertFalse(mapper.handle(type: .scrollWheel, event: scroll))
        XCTAssertEqual(mapper.gestureStateForTesting.accumulatedDx, 5)
        XCTAssertEqual(mapper.gestureStateForTesting.accumulatedDy, 330)
        XCTAssertEqual(mapper.gestureStateForTesting.accumulatedScrollY, 4)
    }

    func testMapperSignalsMovementTapForGestureHold() throws {
        let logger = DebugLogger(enabled: false)
        let mapper = GestureMapper(
            config: AppConfig.default,
            logger: logger,
            liveEventDebug: false,
            mxMasterRegistry: connectedRegistry(logger: logger, debug: false)
        )
        var activityChanges: [Bool] = []
        mapper.onGestureActivityChanged = { activityChanges.append($0) }

        let down = try XCTUnwrap(CGEvent(
            mouseEventSource: nil,
            mouseType: .otherMouseDown,
            mouseCursorPosition: .zero,
            mouseButton: .center
        ))
        down.setIntegerValueField(.mouseEventButtonNumber, value: 5)
        XCTAssertTrue(mapper.handle(type: .otherMouseDown, event: down))

        let up = try XCTUnwrap(CGEvent(
            mouseEventSource: nil,
            mouseType: .otherMouseUp,
            mouseCursorPosition: .zero,
            mouseButton: .center
        ))
        up.setIntegerValueField(.mouseEventButtonNumber, value: 5)
        XCTAssertTrue(mapper.handle(type: .otherMouseUp, event: up))

        XCTAssertEqual(activityChanges, [true, false])
    }

    func testInterruptionWhileIdleIsIdempotent() throws {
        let mapper = makeMapper()
        var activityChanges: [Bool] = []
        mapper.onGestureActivityChanged = { activityChanges.append($0) }

        mapper.cancelGestureForEventTapInterruption()
        mapper.cancelGestureForEventTapInterruption()

        XCTAssertEqual(activityChanges, [])
        XCTAssertFalse(mapper.gestureStateForTesting.isActive)
        XCTAssertFalse(mapper.handle(
            type: .mouseMoved,
            event: try mouseEvent(type: .mouseMoved, location: CGPoint(x: 50, y: 0))
        ))
    }

    func testInterruptionAfterGestureDownClearsStateAndDisablesMovement() throws {
        let mapper = makeMapper()
        var activityChanges: [Bool] = []
        mapper.onGestureActivityChanged = { activityChanges.append($0) }

        XCTAssertTrue(mapper.handle(
            type: .otherMouseDown,
            event: try buttonEvent(type: .otherMouseDown, button: 5)
        ))
        XCTAssertTrue(mapper.gestureStateForTesting.isActive)

        mapper.cancelGestureForEventTapInterruption()

        XCTAssertEqual(activityChanges, [true, false])
        assertInactiveAndCleared(mapper.gestureStateForTesting)
        XCTAssertFalse(mapper.handle(
            type: .mouseMoved,
            event: try mouseEvent(type: .mouseMoved, location: CGPoint(x: 500, y: 0))
        ))
    }

    func testInterruptionClearsBelowThresholdMovementAndRepeatedNotificationIsSafe() throws {
        var config = AppConfig.default
        config.threshold = 220
        let mapper = makeMapper(config: config)
        var activityChanges: [Bool] = []
        mapper.onGestureActivityChanged = { activityChanges.append($0) }

        XCTAssertTrue(mapper.handle(
            type: .otherMouseDown,
            event: try buttonEvent(type: .otherMouseDown, button: 5)
        ))
        XCTAssertTrue(mapper.handle(
            type: .mouseMoved,
            event: try mouseEvent(type: .mouseMoved, location: CGPoint(x: 100, y: 40))
        ))
        XCTAssertEqual(mapper.gestureStateForTesting.accumulatedDx, 100)
        XCTAssertEqual(mapper.gestureStateForTesting.accumulatedDy, 40)

        mapper.cancelGestureForEventTapInterruption()
        mapper.cancelGestureForEventTapInterruption()

        XCTAssertEqual(activityChanges, [true, false])
        assertInactiveAndCleared(mapper.gestureStateForTesting)
    }

    func testInterruptionAfterConsumedGestureAllowsImmediateNewGesture() throws {
        var config = AppConfig.default
        config.threshold = 10
        config.gestures.down = .disabled
        let mapper = makeMapper(config: config)
        var activityChanges: [Bool] = []
        mapper.onGestureActivityChanged = { activityChanges.append($0) }

        XCTAssertTrue(mapper.handle(
            type: .otherMouseDown,
            event: try buttonEvent(type: .otherMouseDown, button: 5)
        ))
        XCTAssertTrue(mapper.handle(
            type: .mouseMoved,
            event: try mouseEvent(type: .mouseMoved, location: CGPoint(x: 0, y: 11))
        ))
        XCTAssertTrue(mapper.gestureStateForTesting.isConsumed)

        mapper.cancelGestureForEventTapInterruption()
        assertInactiveAndCleared(mapper.gestureStateForTesting)

        XCTAssertTrue(mapper.handle(
            type: .otherMouseDown,
            event: try buttonEvent(
                type: .otherMouseDown,
                button: 5,
                location: CGPoint(x: 25, y: 25)
            )
        ))
        XCTAssertTrue(mapper.handle(
            type: .mouseMoved,
            event: try mouseEvent(type: .mouseMoved, location: CGPoint(x: 25, y: 36))
        ))
        XCTAssertTrue(mapper.gestureStateForTesting.isActive)
        XCTAssertTrue(mapper.gestureStateForTesting.isConsumed)
        XCTAssertEqual(activityChanges, [true, false, true])
    }

    func testRepeatedRecoveryWorkloadRemainsBounded() throws {
        let mapper = makeMapper()
        let down = try buttonEvent(type: .otherMouseDown, button: 5)
        let movement = try mouseEvent(type: .mouseMoved, location: CGPoint(x: 1, y: 1))
        var activationCount = 0
        var cancellationCount = 0
        mapper.onGestureActivityChanged = { isActive in
            if isActive {
                activationCount += 1
            } else {
                cancellationCount += 1
            }
        }

        for _ in 0..<12_000 {
            _ = mapper.handle(type: .otherMouseDown, event: down)
            _ = mapper.handle(type: .mouseMoved, event: movement)
            mapper.cancelGestureForEventTapInterruption()
        }

        XCTAssertEqual(activationCount, 12_000)
        XCTAssertEqual(cancellationCount, 12_000)
        assertInactiveAndCleared(mapper.gestureStateForTesting)
    }

    func testSlideReportsItsPhysicalDirection() {
        let slides: [(CGPoint, ArrowDirection)] = [
            (CGPoint(x: -221, y: 0), .left),
            (CGPoint(x: 221, y: 0), .right),
            (CGPoint(x: 0, y: -221), .up),
            (CGPoint(x: 0, y: 221), .down)
        ]
        for (location, direction) in slides {
            var state = GestureState()
            state.begin(at: .zero)
            state.addMovement(to: location, invertY: false)
            XCTAssertEqual(state.consumeDirection(threshold: 220), direction)
            XCTAssertTrue(state.isConsumed)
        }
    }

    func testClickIsShortAndStill() {
        var state = GestureState()
        XCTAssertFalse(state.isClick(at: 1))

        state.begin(at: .zero, timestamp: 1)
        state.addMovement(to: CGPoint(x: 3, y: -4), invertY: false)
        XCTAssertTrue(state.isClick(at: 2))
        XCTAssertFalse(state.isClick(at: 1 + GestureState.clickTimeout))

        // An abandoned slide is not a click, even below the slide threshold.
        state.addMovement(to: CGPoint(x: 100, y: 0), invertY: false)
        XCTAssertFalse(state.isClick(at: 2))

        state.begin(at: .zero, timestamp: 1)
        state.addScroll(axis1: 1, axis2: 0)
        XCTAssertFalse(state.isClick(at: 2))
    }

    func testGestureTriggersOnlyOnceUntilReleaseThenResets() {
        var state = GestureState()
        state.begin(at: .zero)
        state.addMovement(to: CGPoint(x: 221, y: 0), invertY: false)

        XCTAssertEqual(state.consumeDirection(threshold: 220), .right)
        state.addMovement(to: CGPoint(x: -500, y: 0), invertY: false)
        XCTAssertNil(state.consumeDirection(threshold: 220))

        state.end()
        XCTAssertFalse(state.isActive)
        XCTAssertFalse(state.isConsumed)
        XCTAssertEqual(state.accumulatedDx, 0)

        state.begin(at: .zero)
        state.addMovement(to: CGPoint(x: 0, y: -221), invertY: false)
        XCTAssertEqual(state.consumeDirection(threshold: 220), .up)
    }

    func testSideButtonsAreSuppressedDuringGestureHold() {
        let buttons = ButtonConfig(gesture: 5, back: 3, forward: 4)

        XCTAssertEqual(
            GestureState.buttonDownDecision(button: 3, buttons: buttons, gestureActive: true),
            .suppressSideButton
        )
        XCTAssertEqual(
            GestureState.buttonDownDecision(button: 4, buttons: buttons, gestureActive: true),
            .suppressSideButton
        )
        XCTAssertEqual(
            GestureState.buttonDownDecision(button: 3, buttons: buttons, gestureActive: false),
            .navigate(back: true)
        )
    }

    func testStaleHoldUsesMonotonicEventTimestamp() {
        let startedAt: CGEventTimestamp = 1_000
        var state = GestureState()
        state.begin(at: .zero, timestamp: startedAt)

        XCTAssertFalse(state.isStale(at: startedAt - 1))
        XCTAssertFalse(state.isStale(
            at: startedAt + GestureState.staleHoldTimeout - 1
        ))
        XCTAssertTrue(state.isStale(
            at: startedAt + GestureState.staleHoldTimeout
        ))

        state.end()
        XCTAssertFalse(state.isStale(
            at: startedAt + GestureState.staleHoldTimeout
        ))
        XCTAssertNil(state.startedAt)
    }

    func testStaleMovementCancelsWithoutConsumingTheEvent() throws {
        let mapper = makeMapper()
        var activityChanges: [Bool] = []
        mapper.onGestureActivityChanged = { activityChanges.append($0) }
        let startedAt: CGEventTimestamp = 1_000

        XCTAssertTrue(mapper.handle(
            type: .otherMouseDown,
            event: try buttonEvent(type: .otherMouseDown, timestamp: startedAt)
        ))
        XCTAssertFalse(mapper.handle(
            type: .mouseMoved,
            event: try movementEvent(
                location: CGPoint(x: 10, y: 10),
                timestamp: startedAt + GestureState.staleHoldTimeout
            )
        ))

        XCTAssertEqual(activityChanges, [true, false])
        assertInactiveAndCleared(mapper.gestureStateForTesting)

        XCTAssertFalse(mapper.handle(
            type: .mouseMoved,
            event: try movementEvent(location: CGPoint(x: 20, y: 20), timestamp: startedAt)
        ))
        XCTAssertEqual(activityChanges, [true, false])
    }

    func testStaleScrollCancelsAndReturnsToInactiveScrollHandling() throws {
        var config = AppConfig.default
        config.scrollTransformMode = .disabled
        let mapper = makeMapper(config: config)
        var activityChanges: [Bool] = []
        mapper.onGestureActivityChanged = { activityChanges.append($0) }
        let startedAt: CGEventTimestamp = 10_000

        _ = mapper.handle(
            type: .otherMouseDown,
            event: try buttonEvent(type: .otherMouseDown, timestamp: startedAt)
        )
        let scroll = try XCTUnwrap(CGEvent(
            scrollWheelEvent2Source: nil,
            units: .line,
            wheelCount: 2,
            wheel1: 1,
            wheel2: 0,
            wheel3: 0
        ))
        scroll.timestamp = startedAt + GestureState.staleHoldTimeout

        XCTAssertFalse(mapper.handle(type: .scrollWheel, event: scroll))
        XCTAssertEqual(activityChanges, [true, false])
        assertInactiveAndCleared(mapper.gestureStateForTesting)
    }

    func testStaleScrollCancellationTransformsEveryDeltaRepresentation() throws {
        let config = transformedScrollConfig()
        let mapper = makeMapper(config: config)
        let startedAt: CGEventTimestamp = 10_000

        _ = mapper.handle(
            type: .otherMouseDown,
            event: try buttonEvent(type: .otherMouseDown, timestamp: startedAt)
        )
        let scroll = try scrollEvent(axis1: 2, timestamp: startedAt + GestureState.staleHoldTimeout)

        XCTAssertFalse(mapper.handle(type: .scrollWheel, event: scroll))
        assertInactiveAndCleared(mapper.gestureStateForTesting)
        XCTAssertEqual(scroll.getIntegerValueField(.scrollWheelEventDeltaAxis1), -2)
        XCTAssertEqual(scroll.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1), -2, accuracy: 0.0001)
        XCTAssertEqual(scroll.getIntegerValueField(.scrollWheelEventPointDeltaAxis1), -20)
    }

    func testInterruptionRecoveryReturnsScrollToInactiveTransformPath() throws {
        let config = transformedScrollConfig()
        let mapper = makeMapper(config: config)

        _ = mapper.handle(type: .otherMouseDown, event: try buttonEvent(type: .otherMouseDown))
        mapper.cancelGestureForEventTapInterruption()
        let scroll = try scrollEvent(axis1: 3, timestamp: 1)

        XCTAssertFalse(mapper.handle(type: .scrollWheel, event: scroll))
        assertInactiveAndCleared(mapper.gestureStateForTesting)
        XCTAssertEqual(scroll.getIntegerValueField(.scrollWheelEventDeltaAxis1), -3)
        XCTAssertEqual(scroll.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1), -3, accuracy: 0.0001)
        XCTAssertEqual(scroll.getIntegerValueField(.scrollWheelEventPointDeltaAxis1), -30)
    }

    func testStaleGestureButtonDownStartsANewGestureImmediately() throws {
        var config = AppConfig.default
        config.threshold = 10
        config.gestures.down = .disabled
        let mapper = makeMapper(config: config)
        var activityChanges: [Bool] = []
        mapper.onGestureActivityChanged = { activityChanges.append($0) }
        let firstTimestamp: CGEventTimestamp = 100
        let secondTimestamp = firstTimestamp + GestureState.staleHoldTimeout

        _ = mapper.handle(
            type: .otherMouseDown,
            event: try buttonEvent(type: .otherMouseDown, timestamp: firstTimestamp)
        )
        XCTAssertTrue(mapper.handle(
            type: .otherMouseDown,
            event: try buttonEvent(
                type: .otherMouseDown,
                location: CGPoint(x: 25, y: 25),
                timestamp: secondTimestamp
            )
        ))

        XCTAssertEqual(activityChanges, [true, false, true])
        XCTAssertTrue(mapper.gestureStateForTesting.isActive)
        XCTAssertEqual(mapper.gestureStateForTesting.startedAt, secondTimestamp)

        XCTAssertTrue(mapper.handle(
            type: .mouseMoved,
            event: try movementEvent(
                location: CGPoint(x: 25, y: 36),
                timestamp: secondTimestamp + 1
            )
        ))
        XCTAssertTrue(mapper.gestureStateForTesting.isConsumed)
    }

    func testStaleGestureButtonUpCancelsOnlyOnce() throws {
        let mapper = makeMapper()
        var activityChanges: [Bool] = []
        mapper.onGestureActivityChanged = { activityChanges.append($0) }
        let startedAt: CGEventTimestamp = 1_000

        _ = mapper.handle(
            type: .otherMouseDown,
            event: try buttonEvent(type: .otherMouseDown, timestamp: startedAt)
        )
        XCTAssertTrue(mapper.handle(
            type: .otherMouseUp,
            event: try buttonEvent(
                type: .otherMouseUp,
                timestamp: startedAt + GestureState.staleHoldTimeout
            )
        ))

        XCTAssertEqual(activityChanges, [true, false])
        assertInactiveAndCleared(mapper.gestureStateForTesting)
    }

    func testRepeatedStaleCancellationWorkloadRemainsBounded() throws {
        let mapper = makeMapper()
        let startedAt: CGEventTimestamp = 1_000
        let down = try buttonEvent(type: .otherMouseDown, timestamp: startedAt)
        let staleMovement = try movementEvent(
            location: CGPoint(x: 1, y: 1),
            timestamp: startedAt + GestureState.staleHoldTimeout
        )
        var activationCount = 0
        var cancellationCount = 0
        mapper.onGestureActivityChanged = { isActive in
            if isActive {
                activationCount += 1
            } else {
                cancellationCount += 1
            }
        }

        for _ in 0..<12_000 {
            _ = mapper.handle(type: .otherMouseDown, event: down)
            _ = mapper.handle(type: .mouseMoved, event: staleMovement)
        }

        XCTAssertEqual(activationCount, 12_000)
        XCTAssertEqual(cancellationCount, 12_000)
        assertInactiveAndCleared(mapper.gestureStateForTesting)
    }

    private func makeMapper(config: AppConfig = .default) -> GestureMapper {
        let logger = DebugLogger(enabled: false)
        return GestureMapper(
            config: config,
            logger: logger,
            liveEventDebug: false,
            mxMasterRegistry: connectedRegistry(logger: logger, debug: false)
        )
    }

    private func connectedRegistry(logger: DebugLogger, debug: Bool) -> MXMasterDeviceRegistry {
        let registry = MXMasterDeviceRegistry(logger: logger, debug: debug)
        registry.setDevicesForTesting([
            MXMasterDeviceInfo(product: "MX Master 3S", vendorID: 0x046D, productID: nil)
        ])
        return registry
    }

    private func buttonEvent(
        type: CGEventType,
        button: Int = 5,
        location: CGPoint = .zero,
        timestamp: CGEventTimestamp? = nil
    ) throws -> CGEvent {
        let event = try XCTUnwrap(CGEvent(
            mouseEventSource: nil,
            mouseType: type,
            mouseCursorPosition: location,
            mouseButton: .center
        ))
        event.setIntegerValueField(.mouseEventButtonNumber, value: Int64(button))
        if let timestamp {
            event.timestamp = timestamp
        }
        return event
    }

    private func mouseEvent(
        type: CGEventType,
        location: CGPoint,
        timestamp: CGEventTimestamp? = nil
    ) throws -> CGEvent {
        let event = try XCTUnwrap(CGEvent(
            mouseEventSource: nil,
            mouseType: type,
            mouseCursorPosition: location,
            mouseButton: .left
        ))
        if let timestamp {
            event.timestamp = timestamp
        }
        return event
    }

    private func movementEvent(location: CGPoint, timestamp: CGEventTimestamp) throws -> CGEvent {
        try mouseEvent(type: .mouseMoved, location: location, timestamp: timestamp)
    }

    private func scrollEvent(axis1: Int32, timestamp: CGEventTimestamp) throws -> CGEvent {
        let event = try XCTUnwrap(CGEvent(
            scrollWheelEvent2Source: nil,
            units: .line,
            wheelCount: 2,
            wheel1: axis1,
            wheel2: 0,
            wheel3: 0
        ))
        event.timestamp = timestamp
        return event
    }

    private func transformedScrollConfig() -> AppConfig {
        var config = AppConfig.default
        config.scrollTransformMode = .global
        config.invertVerticalScroll = true
        config.invertHorizontalScroll = false
        config.scrollMultiplier = 1
        config.ratchetStepMultiplier = 1
        config.scrollAcceleration = 1
        config.scrollDeadzone = 0
        config.smoothScroll = false
        config.maxScrollStep = 100
        return config
    }

    private func assertInactiveAndCleared(
        _ state: GestureState,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertFalse(state.isActive, file: file, line: line)
        XCTAssertFalse(state.isConsumed, file: file, line: line)
        XCTAssertNil(state.lastLocation, file: file, line: line)
        XCTAssertNil(state.startedAt, file: file, line: line)
        XCTAssertEqual(state.accumulatedDx, 0, file: file, line: line)
        XCTAssertEqual(state.accumulatedDy, 0, file: file, line: line)
        XCTAssertEqual(state.accumulatedScrollX, 0, file: file, line: line)
        XCTAssertEqual(state.accumulatedScrollY, 0, file: file, line: line)
    }
}
