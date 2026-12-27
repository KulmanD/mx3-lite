import CoreGraphics
import Foundation

// Compiled only by run-input-probe.sh. Observe the expected Ctrl+Arrow pair
// on the same main run loop as the mapper. Never retain or print other keys.
@main
enum ShortcutProbe {
    static var backend = ActionBackend.systemEvents
    static var hold: UInt32 = 0
    private static var pending: (key: CGKeyCode, start: UInt64, down: UInt64?)?

    static func begin(_ key: CGKeyCode) {
        if pending != nil { print("Previous gesture had no complete pair before the next action") }
        pending = (key, DispatchTime.now().uptimeNanoseconds, nil)
    }

    private static func observe(_ type: CGEventType, _ event: CGEvent) {
        guard let sample = pending, type == .keyDown || type == .keyUp,
              event.getIntegerValueField(.keyboardEventKeycode) == Int64(sample.key) else { return }
        let elapsed = DispatchTime.now().uptimeNanoseconds - sample.start
        if type == .keyDown && event.flags.contains(.maskControl) {
            if sample.down != nil { print("Duplicate key down") }
            pending?.down = elapsed
        } else if type == .keyUp, let down = sample.down {
            print(String(format: "Observed down %.3f ms, up %.3f ms", Double(down) / 1e6, Double(elapsed) / 1e6))
            pending = nil
        }
    }

    static func main() {
        do {
            try run()
        } catch {
            FileHandle.standardError.writeLine((error as? CLIError)?.message ?? String(describing: error))
            exit(1)
        }
    }

    private static func run() throws {
        let env = ProcessInfo.processInfo.environment
        guard CommandLine.arguments.dropFirst() == ["--run-foreground"],
              let choice = env["MX3_SHORTCUT"], ["systemEvents", "0", "2", "5", "10"].contains(choice)
        else { throw CLIError("Use run-input-probe.sh shortcut systemEvents|0|2|5|10") }
        // The probe has a different executable identity. Never let its CLI
        // interpret another build's PID metadata as a stale worker.
        let paths = AppPaths()
        guard !FileManager.default.fileExists(atPath: paths.pidFile.path) else {
            throw CLIError("Worker metadata exists. Stop the regular worker before probing shortcuts.")
        }
        if let ms = UInt32(choice) {
            backend = .cgEvent
            hold = ms * 1000
        }
        let mask = (CGEventMask(1) << CGEventType.keyDown.rawValue) | (CGEventMask(1) << CGEventType.keyUp.rawValue)
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
            options: .listenOnly, eventsOfInterest: mask, callback: { _, type, event, _ in
                ShortcutProbe.observe(type, event)
                return Unmanaged.passUnretained(event)
            }, userInfo: nil),
            let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        else { throw CLIError("Shortcut timing requires Input Monitoring") }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        defer { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        print("Gesture backend \(backend.rawValue), requested direct hold \(hold / 1000) ms")
        try CLI().run()
        if pending != nil { print("Last gesture had no complete pair") }
    }
}
