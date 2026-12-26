import CoreGraphics
import Foundation

// Development only. Events never leave the mapper. A disabled downward action
// consumes the gesture without dispatching a keyboard shortcut.
@main
struct InputProbe {
    static let logger = DebugLogger(enabled: false)
    static let device = MXMasterDeviceInfo(product: "MX Master", vendorID: 0x046D, productID: nil)
    static let count = 100_000

    static func run(_ label: String, mapper: GestureMapper, type: CGEventType, events: [CGEvent]) {
        let start = clock()
        var suppressed = 0
        for event in events {
            if mapper.handle(type: type, event: event) { suppressed += 1 }
        }
        let micros = Double(clock() - start) * 1_000_000 / Double(CLOCKS_PER_SEC)
        precondition(suppressed == (type == .mouseMoved ? events.count : 0))
        var checksum: UInt64 = 0
        if type == .scrollWheel {
            let fields: [CGEventField] = [
                .scrollWheelEventDeltaAxis1, .scrollWheelEventDeltaAxis2,
                .scrollWheelEventFixedPtDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis2,
                .scrollWheelEventPointDeltaAxis1, .scrollWheelEventPointDeltaAxis2
            ]
            for event in events {
                for field in fields {
                    let bits = event.getDoubleValueField(field).bitPattern
                    checksum = (checksum ^ bits ^ (bits >> 32)) &* 1_099_511_628_211
                }
            }
        }
        print(label, String(format: "%.3f", micros * 1000 / Double(events.count)), "CPU ns/event", checksum)
    }

    static func main() {
        let registry = MXMasterDeviceRegistry(logger: logger, debug: false)
        var config = AppConfig.default
        config.maxScrollStep = 5
        // Display-paced scrolling buffers events, so time the in-place modes.
        config.smoothScrollMode = .ema
        config.gestures.down = .disabled
        func mapper() -> GestureMapper {
            GestureMapper(config: config, logger: logger, liveEventDebug: false, mxMasterRegistry: registry)
        }
        func wheel(_ vertical: Int32, _ horizontal: Int32, _ units: CGScrollEventUnit = .line) -> CGEvent {
            CGEvent(scrollWheelEvent2Source: nil, units: units, wheelCount: 2,
                    wheel1: vertical, wheel2: horizontal, wheel3: 0)!
        }
        func scroll(_ name: String, units: CGScrollEventUnit = .line, mixed: Bool = false) {
            let events = (0..<count).map { i in
                let vertical: Int32 = mixed ? Int32(i % 33) - 16 : 2
                let event = wheel(vertical, mixed ? Int32(i % 9) - 4 : 0, units)
                event.timestamp = UInt64(i) * 1_000_000 + UInt64(i / 64) * 200_000_000
                return event
            }
            run(name, mapper: mapper(), type: .scrollWheel, events: events)
        }
        scroll("disconnected")
        registry.setDevicesForTesting([device])
        scroll("trackpad", units: .pixel)
        scroll("vertical")
        scroll("mixed-ema", mixed: true)
        config.smoothScrollMode = .inertia
        scroll("mixed-inertia", mixed: true)
        config.smoothScrollMode = .dampenSpikes
        scroll("mixed-damping", mixed: true)
        config.scrollTransformMode = .global
        config.scrollAcceleration = 1.3
        config.scrollMultiplier = 1.7
        config.ratchetStepMultiplier = 0.9
        config.scrollDeadzone = 0.4
        scroll("global-pixel", units: .pixel, mixed: true)

        let held = mapper()
        let down = CGEvent(mouseEventSource: nil, mouseType: .otherMouseDown,
                           mouseCursorPosition: .zero, mouseButton: .center)!
        down.setIntegerValueField(.mouseEventButtonNumber, value: 5)
        let move = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved,
                           mouseCursorPosition: CGPoint(x: 0, y: 300), mouseButton: .left)!
        let scrollEvent = wheel(1, 0)
        down.timestamp = 1
        move.timestamp = 2
        scrollEvent.timestamp = 3
        precondition(held.handle(type: .otherMouseDown, event: down))
        precondition(held.handle(type: .mouseMoved, event: move))
        run("consumed-movement", mapper: held, type: .mouseMoved, events: Array(repeating: move, count: count))
        run("consumed-scroll", mapper: held, type: .scrollWheel, events: Array(repeating: scrollEvent, count: count))
    }
}
