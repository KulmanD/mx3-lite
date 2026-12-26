import CoreGraphics
import XCTest
@testable import MX3Lite

final class EventOriginTests: XCTestCase {
    private let master: Int64 = 1
    private let receiver: Int64 = 2
    private let otherMouse: Int64 = 3

    func testDeviceNamesDecideTheOrigin() {
        XCTAssertEqual(EventOriginResolver.classify(vendorID: 0x046D, product: "MX Master 3S"), .mxMaster)
        XCTAssertEqual(EventOriginResolver.classify(vendorID: 0x046D, product: "USB Receiver"), .receiver)
        XCTAssertEqual(EventOriginResolver.classify(vendorID: 0x046D, product: "MX Anywhere 3"), .otherDevice)
        XCTAssertEqual(EventOriginResolver.classify(vendorID: 0x05AC, product: "MX Master"), .otherDevice)
        XCTAssertEqual(EventOriginResolver.classify(vendorID: nil, product: nil), .otherDevice)
    }

    func testSendersAreLookedUpOnceAndFailuresAreRetried() throws {
        var lookups: [UInt64] = []
        var resolver = EventOriginResolver { sender in
            lookups.append(sender)
            return sender == 1 ? .mxMaster : nil
        }
        XCTAssertEqual(resolver.origin(of: try button(3, sender: 0)), .unknown)
        XCTAssertEqual(lookups, [])
        XCTAssertEqual(resolver.origin(of: try button(3, sender: 1)), .mxMaster)
        XCTAssertEqual(resolver.origin(of: try button(3, sender: 1)), .mxMaster)
        XCTAssertEqual(resolver.origin(of: try button(3, sender: 9)), .unknown)
        XCTAssertEqual(resolver.origin(of: try button(3, sender: 9)), .unknown)
        XCTAssertEqual(lookups, [1, 9, 9])
    }

    func testAnotherMouseKeepsItsButtons() throws {
        for connected in [true, false] {
            let mapper = makeMapper(connected: connected, app: "com.apple.Safari")
            for number in [3, 4, 5] {
                let down = try button(number, sender: otherMouse)
                let up = try button(number, sender: otherMouse, type: .otherMouseUp)
                XCTAssertFalse(mapper.handle(type: .otherMouseDown, event: down))
                XCTAssertFalse(mapper.gestureStateForTesting.isActive)
                XCTAssertFalse(mapper.handle(type: .otherMouseUp, event: up))
                XCTAssertEqual(down.getIntegerValueField(.mouseEventButtonNumber), Int64(number))
            }
        }
    }

    func testMasterAndReceiverStartGesturesAndUnnamedSendersNeedTheMaster() throws {
        for (sender, connected, starts) in [
            (master, false, true), (receiver, false, true), (0, true, true), (0, false, false)
        ] {
            let mapper = makeMapper(connected: connected, app: nil)
            XCTAssertEqual(mapper.handle(type: .otherMouseDown, event: try button(5, sender: sender)), starts)
            XCTAssertEqual(mapper.gestureStateForTesting.isActive, starts)
        }
    }

    func testAnotherMouseDoesNotEndAGesture() throws {
        let mapper = makeMapper(connected: true, app: nil)
        XCTAssertTrue(mapper.handle(type: .otherMouseDown, event: try button(5, sender: master)))
        XCTAssertFalse(mapper.handle(type: .otherMouseUp, event: try button(5, sender: otherMouse, type: .otherMouseUp)))
        XCTAssertTrue(mapper.gestureStateForTesting.isActive)
        XCTAssertTrue(mapper.handle(type: .otherMouseUp, event: try button(5, sender: master, type: .otherMouseUp)))
        XCTAssertFalse(mapper.gestureStateForTesting.isActive)
    }

    func testOnlyTheMasterWheelIsTransformed() throws {
        for (mode, smooth) in [(SmoothScrollMode.ema, false), (.displayPaced, true)] {
            for (sender, transformed) in [(master, true), (0, true), (otherMouse, false), (receiver, false)] {
                var config = AppConfig.default
                config.smoothScroll = smooth
                config.smoothScrollMode = mode
                let mapper = makeMapper(connected: true, app: nil, config: config)
                let event = try XCTUnwrap(CGEvent(
                    scrollWheelEvent2Source: nil, units: .line, wheelCount: 2, wheel1: 2, wheel2: 0, wheel3: 0
                ))
                setSender(sender, on: event)
                XCTAssertFalse(mapper.handle(type: .scrollWheel, event: event))
                XCTAssertEqual(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) < 0, transformed)
                mapper.cancelDisplayPacedScroll()
            }
        }
    }

    func testNavigationMethodPerApp() {
        XCTAssertEqual(SideButtonNavigation.method(for: "com.apple.Safari"), .commandBracket)
        XCTAssertEqual(SideButtonNavigation.method(for: "com.apple.finder"), .commandBracket)
        XCTAssertEqual(SideButtonNavigation.method(for: "com.apple.dt.Xcode"), .controlCommandArrow)
        XCTAssertEqual(SideButtonNavigation.method(for: "com.microsoft.VSCode"), .mouseButton)
        XCTAssertEqual(SideButtonNavigation.method(for: "com.google.Chrome"), .mouseButton)
        XCTAssertEqual(SideButtonNavigation.method(for: nil), .mouseButton)
    }

    func testOtherAppsReceiveStandardMouseButtonsOnPressAndRelease() throws {
        var config = AppConfig.default
        config.buttons = ButtonConfig(gesture: 5, back: 6, forward: 7)
        let mapper = makeMapper(connected: true, app: "com.microsoft.VSCode", config: config)
        for (configured, standard) in [(6, Int64(3)), (7, 4)] {
            for type in [CGEventType.otherMouseDown, .otherMouseUp] {
                let event = try button(configured, sender: master, type: type)
                XCTAssertFalse(mapper.handle(type: type, event: event))
                XCTAssertEqual(event.getIntegerValueField(.mouseEventButtonNumber), standard)
            }
        }
    }

    private func makeMapper(connected: Bool, app: String?, config: AppConfig = .default) -> GestureMapper {
        let logger = DebugLogger(enabled: false)
        let origins: [UInt64: EventOrigin] = [1: .mxMaster, 2: .receiver, 3: .otherDevice]
        let registry = MXMasterDeviceRegistry(
            logger: logger,
            debug: false,
            originResolver: EventOriginResolver { origins[$0] }
        )
        if connected {
            registry.setDevicesForTesting([
                MXMasterDeviceInfo(product: "MX Master 3S", vendorID: 0x046D, productID: nil)
            ])
        }
        return GestureMapper(
            config: config,
            logger: logger,
            liveEventDebug: false,
            mxMasterRegistry: registry,
            frontAppID: { app }
        )
    }

    private func button(_ number: Int, sender: Int64, type: CGEventType = .otherMouseDown) throws -> CGEvent {
        let event = try XCTUnwrap(CGEvent(
            mouseEventSource: nil, mouseType: type, mouseCursorPosition: .zero, mouseButton: .center
        ))
        event.setIntegerValueField(.mouseEventButtonNumber, value: Int64(number))
        setSender(sender, on: event)
        return event
    }

    private func setSender(_ sender: Int64, on event: CGEvent) {
        if let field = EventOriginResolver.senderField {
            event.setIntegerValueField(field, value: sender)
        }
    }
}
