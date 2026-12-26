import CoreGraphics
import Darwin
import Dispatch
import Foundation

final class DebugLogger {
    let isEnabled: Bool

    init(enabled: Bool) {
        self.isEnabled = enabled
    }

    func log(_ message: @autoclosure () -> String) {
        guard isEnabled else {
            return
        }
        let timestamp = ISO8601DateFormatter().string(from: Date())
        print("[\(timestamp)] \(message())")
        fflush(stdout)
    }
}

final class SignalController {
    private var sources: [DispatchSourceSignal] = []

    func start(_ handler: @escaping () -> Void) {
        [SIGINT, SIGTERM].forEach { signalNumber in
            signal(signalNumber, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: signalNumber, queue: .main)
            source.setEventHandler(handler: handler)
            source.resume()
            sources.append(source)
        }
    }
}

struct CLIError: Error {
    /// EX_NOPERM: macOS has not allowed this build to control the mouse.
    static let permissionExitCode = 77

    let message: String
    let exitCode: Int

    init(_ message: String, exitCode: Int = 1) {
        self.message = message
        self.exitCode = exitCode
    }
}

extension CLIError {
    /// macOS ties the permission to one build unless the app has a signing
    /// certificate, so a rebuilt app can look allowed and still be refused.
    static func workerExited(accessibilityGranted: Bool) -> CLIError {
        guard !accessibilityGranted else {
            return CLIError("worker exited immediately. Run mx3-lite run --debug to see why.")
        }
        return CLIError(
            """
            macOS is not allowing mx3-lite to control the mouse, so the worker stopped.
            Open System Settings > Privacy & Security > Accessibility and turn on mx3-lite.
            If it is already on, the permission belongs to an older build: remove mx3-lite from the list, then add it again. Do the same under Input Monitoring.
            """,
            exitCode: permissionExitCode
        )
    }
}

struct CLIExit: Error {
    let exitCode: Int32
}

extension Array where Element == String {
    mutating func removeFlag(_ flag: String) -> Bool {
        guard let index = firstIndex(of: flag) else {
            return false
        }
        remove(at: index)
        return true
    }
}

extension FileHandle {
    func writeLine(_ line: String) {
        if let data = (line + "\n").data(using: .utf8) {
            write(data)
        }
    }
}

extension CGEventType {
    var label: String {
        switch self {
        case .leftMouseDown:
            return "leftMouseDown"
        case .leftMouseUp:
            return "leftMouseUp"
        case .rightMouseDown:
            return "rightMouseDown"
        case .rightMouseUp:
            return "rightMouseUp"
        case .otherMouseDown:
            return "otherMouseDown"
        case .otherMouseUp:
            return "otherMouseUp"
        case .mouseMoved:
            return "mouseMoved"
        case .leftMouseDragged:
            return "leftMouseDragged"
        case .rightMouseDragged:
            return "rightMouseDragged"
        case .otherMouseDragged:
            return "otherMouseDragged"
        case .scrollWheel:
            return "scrollWheel"
        default:
            return "type-\(rawValue)"
        }
    }

    var isMouseButtonEvent: Bool {
        switch self {
        case .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp:
            return true
        default:
            return false
        }
    }

    var isMouseMoveEvent: Bool {
        switch self {
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            return true
        default:
            return false
        }
    }
}

extension CGPoint {
    var compactDescription: String {
        "(\(Int(x)),\(Int(y)))"
    }
}
