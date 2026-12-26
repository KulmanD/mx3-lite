import CoreGraphics
import XCTest
@testable import MX3Lite

final class KeySenderTests: XCTestCase {
    func testControlArrowPostsCompleteChordAndReleasesControl() {
        for key in [0x7B, 0x7C, 0x7D, 0x7E] as [CGKeyCode] {
            let events = KeySender.controlArrowEvents(key)

            XCTAssertEqual(events.map(\.type), [.flagsChanged, .keyDown, .keyUp, .flagsChanged])
            XCTAssertEqual(
                events.map { $0.getIntegerValueField(.keyboardEventKeycode) },
                [0x3B, Int64(key), Int64(key), 0x3B]
            )
            XCTAssertTrue(events.first?.flags.contains(.maskControl) ?? false)
            XCTAssertFalse(events.last?.flags.contains(.maskControl) ?? true)
        }
    }

    func testArrowCarriesModifiersOfSystemSpacesShortcuts() {
        // Control + Fn, the modifiers macOS assigns to these shortcuts.
        let shortcut: UInt64 = 0x840000
        for event in KeySender.controlArrowEvents(0x7B)[1...2] {
            XCTAssertEqual(event.flags.rawValue & shortcut, shortcut)
            XCTAssertFalse(event.flags.contains(.maskShift))
            XCTAssertFalse(event.flags.contains(.maskCommand))
            XCTAssertFalse(event.flags.contains(.maskAlternate))
        }
    }
}
