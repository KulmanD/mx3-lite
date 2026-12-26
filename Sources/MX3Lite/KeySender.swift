import CoreGraphics
import Foundation

enum ArrowDirection: Equatable {
    case left
    case right
    case up
    case down

    var label: String {
        switch self {
        case .left:
            return "left"
        case .right:
            return "right"
        case .up:
            return "up"
        case .down:
            return "down"
        }
    }
}

enum KeySender {
    private static let leftArrowKey: CGKeyCode = 0x7B
    private static let rightArrowKey: CGKeyCode = 0x7C
    private static let downArrowKey: CGKeyCode = 0x7D
    private static let upArrowKey: CGKeyCode = 0x7E
    private static let leftBracketKey: CGKeyCode = 0x21
    private static let rightBracketKey: CGKeyCode = 0x1E
    private static let controlKey: CGKeyCode = 0x3B
    private static let f11Key: CGKeyCode = 0x67

    // macOS registers the Spaces and Mission Control shortcuts as Control + Fn,
    // because hardware arrow keys always carry the Fn and keypad flags.
    // Control alone does not match them.
    static let controlArrowFlags: CGEventFlags = [.maskControl, .maskSecondaryFn, .maskNumericPad]

    static func perform(_ action: GestureAction, backend: ActionBackend, logger: DebugLogger) {
        switch action {
        case .desktopLeft: sendControlArrow(.left, backend: backend, logger: logger)
        case .desktopRight: sendControlArrow(.right, backend: backend, logger: logger)
        case .missionControl: sendControlArrow(.up, backend: backend, logger: logger)
        case .appWindows: sendControlArrow(.down, backend: backend, logger: logger)
        case .showDesktop: sendShowDesktop(backend: backend, logger: logger)
        case .disabled: break
        }
    }

    // macOS assigns Show Desktop to F11, which carries the Fn flag.
    private static func sendShowDesktop(backend: ActionBackend, logger: DebugLogger) {
        logger.log("posting \(backend.rawValue) F11")
        switch backend {
        case .cgEvent:
            sendKey(f11Key, flags: .maskSecondaryFn)
        case .systemEvents:
            DispatchQueue.global(qos: .userInitiated).async {
                runSystemEvents("key code \(f11Key)", logger: logger)
            }
        }
    }

    static func sendControlArrow(
        _ direction: ArrowDirection,
        backend: ActionBackend,
        logger: DebugLogger,
        waitForSystemEvents: Bool = false
    ) {
        let key: CGKeyCode
        switch direction {
        case .left: key = leftArrowKey
        case .right: key = rightArrowKey
        case .up: key = upArrowKey
        case .down: key = downArrowKey
        }

        #if SHORTCUT_PROBE
        ShortcutProbe.begin(key)
        let backend = ShortcutProbe.backend
        #endif
        switch backend {
        case .cgEvent:
            logger.log("posting HID ctrl+\(direction.label) keyCode=\(hexKeyCode(key))")
            postControlArrow(key)
        case .systemEvents:
            logger.log("posting System Events ctrl+\(direction.label) keyCode=\(key)")
            let command = "key code \(key) using control down"
            if waitForSystemEvents {
                runSystemEvents(command, logger: logger)
            } else {
                DispatchQueue.global(qos: .userInitiated).async {
                    runSystemEvents(command, logger: logger)
                }
            }
        }
    }

    static func sendCommandBracket(left: Bool) {
        sendKey(left ? leftBracketKey : rightBracketKey, flags: .maskCommand)
    }

    static func sendControlCommandArrow(left: Bool) {
        sendKey(left ? leftArrowKey : rightArrowKey, flags: controlArrowFlags.union(.maskCommand))
    }

    // The complete chord a keyboard produces. Releasing Control explicitly
    // keeps the modifier from sticking to the next click or scroll.
    static func controlArrowEvents(_ key: CGKeyCode) -> [CGEvent] {
        let source = CGEventSource(stateID: .hidSystemState)
        let chord: [(key: CGKeyCode, down: Bool, flags: CGEventFlags)] = [
            (controlKey, true, .maskControl),
            (key, true, controlArrowFlags),
            (key, false, controlArrowFlags),
            (controlKey, false, [])
        ]
        let events = chord.compactMap { step -> CGEvent? in
            let event = CGEvent(keyboardEventSource: source, virtualKey: step.key, keyDown: step.down)
            event?.flags = step.flags
            return event
        }
        // Never post a partial chord: it could leave Control held down.
        return events.count == chord.count ? events : []
    }

    private static func postControlArrow(_ key: CGKeyCode) {
        for event in controlArrowEvents(key) {
            event.post(tap: .cghidEventTap)
            #if SHORTCUT_PROBE
            if event.type == .keyDown && ShortcutProbe.hold > 0 {
                usleep(ShortcutProbe.hold)
            }
            #endif
        }
    }

    private static func sendKey(_ key: CGKeyCode, flags: CGEventFlags) {
        let source = CGEventSource(stateID: .hidSystemState)
        guard
            let down = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true),
            let up = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false)
        else {
            return
        }

        down.flags = flags
        up.flags = flags
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }

    private static func runSystemEvents(_ command: String, logger: DebugLogger) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = [
            "-e",
            "tell application \"System Events\" to \(command)"
        ]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            logger.log("System Events backend failed: \(error)")
        }
    }

    private static func hexKeyCode(_ key: CGKeyCode) -> String {
        "0x" + String(key, radix: 16, uppercase: true)
    }
}
