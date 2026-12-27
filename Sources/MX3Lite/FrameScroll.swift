import Foundation
import CoreGraphics
import CoreVideo

// Distances are in points. All input and display timestamps are uptime nanoseconds.
struct WheelMotion {
    private(set) var pending = 0.0
    private(set) var fraction = 0.0
    private(set) var last: UInt64?
    private var sign = 0.0
    private var speed = 0.0
    private var peakSpeed = 0.0
    private var openingBonus = 0.0
    private var burstStart: UInt64 = 0
    private var lastFrame: UInt64?
    private(set) var target = 0.0

    mutating func feed(_ value: Double, at now: UInt64) -> Int64 {
        let direction = value < 0 ? -1.0 : 1.0
        let gap = last.map { now >= $0 ? now - $0 : UInt64.max } ?? UInt64.max
        let resting = gap >= 200_000_000
        let fresh = resting || direction != sign
        if fresh {
            self = WheelMotion()
            burstStart = now
        }
        let x = abs(value)
        // Estimate movement over time. Blend the time estimate with magnitude
        // because macOS has already applied a gain curve to the wheel input.
        let dt = fresh ? 12.0 : max(4, Double(gap) / 1e6)
        let rate = x * 8 / dt
        let alpha = fresh ? 1 : (rate < speed ? 0.70 : 0.48)
        speed += alpha * (rate - speed)
        let v = 0.55 * x + 0.45 * speed
        let boost = v / (v + 12)
        target = value * 10 * (0.29 + 0.71 / (1 + 2.5 * x) + 0.62 * boost * boost)
        // Estimate sustained motion over several samples rather than amplifying
        // the timing noise of a single late Bluetooth packet.
        let elapsed = Double(now - burstStart) / 1e6
        let sampleSpeed = x * 8 / max(8, dt)
        let oldPeak = peakSpeed
        peakSpeed = max(sampleSpeed, peakSpeed * exp(-dt / 220))
        if oldPeak > 2 && elapsed > 50 {
            let relative = min(1, speed / oldPeak)
            target *= 0.45 + 0.55 * relative
        }
        // A single notch can arrive as just one point. Only give a full
        // starting step after a pause, never on each pulse of a spinning wheel.
        if resting {
            target = direction * max(28, abs(target))
        } else if fresh {
            target = direction * max(6, abs(target))
        } else if gap >= 90_000_000 && x <= 0.15 && oldPeak < 1 {
            target = direction * 22
        } else {
            target *= 1 + 0.28 * exp(-elapsed / 75)
        }
        // Preserve the first notch. Spread its extra half-step over the next
        // three pulses only when they arrive as part of the same quick swipe.
        if fresh {
            openingBonus = target * 0.5
        } else if gap < 90_000_000 && elapsed < 300 {
            let gain = min(1.0, (300 - elapsed) / 100)
            let portion = min(abs(openingBonus), 5.0) * direction
            openingBonus -= portion
            target += gain * (0.5 * target + portion)
        } else {
            openingBonus = 0
        }
        let immediate = fresh || lastFrame == nil || gap > 45_000_000
        last = now
        sign = direction
        pending += target
        if immediate {
            lastFrame = now
            // A first step now, with only the remainder scheduled for display.
            return emit(direction * min(abs(pending), max(1, abs(pending) * (fresh ? 0.78 : 0.62))))
        }
        return 0
    }

    mutating func frame(at now: UInt64) -> Int64 {
        guard let start = lastFrame, let last, now >= start, now >= last else { return 0 }
        let age = now - last
        let dt = Double(now - start) / 1e6
        lastFrame = now
        if age >= 25_000_000 || abs(pending) < 0.75 { return drain() }
        // Shorter interpolation when the wheel is moving quickly.
        let tau = (age > 12_000_000 ? 4.0 : 6.0) + 6.0 / (1 + speed)
        return emit(pending * (1 - exp(-dt / tau)))
    }

    mutating func drain() -> Int64 {
        lastFrame = nil
        return emit(pending)
    }

    private mutating func emit(_ distance: Double) -> Int64 {
        pending -= distance
        let exact = distance + fraction
        let output = exact.rounded()
        fraction = exact - output
        return Int64(output)
    }
}

final class FrameScroll {
    private var motion = WheelMotion()
    private var link: CVDisplayLink?
    private var sample: CGEvent?
    private var generation: UInt64 = 0
    private static let marker: Int64 = 0x4d583346524d
    private let transformer: ScrollTransformer
    private let post: (CGEvent) -> Void

    init(transformer: ScrollTransformer, post: @escaping (CGEvent) -> Void = { $0.post(tap: .cgSessionEventTap) }) {
        self.transformer = transformer
        self.post = post
    }

    static func isPostedFrame(_ event: CGEvent) -> Bool {
        event.getIntegerValueField(.eventSourceUserData) == marker
    }

    func cancel() {
        stop()
        motion = WheelMotion()
    }
    private func stop() {
        if let link {
            generation &+= 1
            CVDisplayLinkStop(link)
            self.link = nil
        }
        sample = nil
    }

    private func start(_ event: CGEvent) -> Bool {
        if link != nil { return true }
        var display = CGMainDisplayID()
        var count: UInt32 = 0
        if CGGetDisplaysWithPoint(event.location, 1, &display, &count) != .success || count == 0 {
            display = CGMainDisplayID()
        }
        var next: CVDisplayLink?
        guard CVDisplayLinkCreateWithCGDisplay(display, &next) == kCVReturnSuccess,
              let next else { return false }
        generation &+= 1
        let id = generation
        guard CVDisplayLinkSetOutputHandler(next, { [weak self] _,_,_,_,_ in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == id else { return }
                self.tick()
            }
            return kCVReturnSuccess
        }) == kCVReturnSuccess, CVDisplayLinkStart(next) == kCVReturnSuccess else { return false }
        link = next
        return true
    }

    private func tick() {
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        guard let sample, let last = motion.last, now >= last, now - last < 100_000_000 else {
            cancel()
            return
        }
        let step = motion.frame(at: now)
        if step != 0, let copy = sample.copy() {
            write(copy, step)
            copy.setIntegerValueField(.eventSourceUserData, value: Self.marker)
            copy.timestamp = mach_absolute_time()
            post(copy)
        }
        if motion.pending == 0 { stop() }
    }

    private func write(_ e: CGEvent, _ step: Int64) {
        e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        e.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: step / 10)
        e.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: Double(step) / 10)
        e.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: step)
    }

    // nil delegates to the existing mapper. true suppresses only buffered input.
    func handle(_ event: CGEvent, connected: Bool) -> Bool? {
        guard connected,
              event.getIntegerValueField(.scrollWheelEventIsContinuous) == 0,
              event.getIntegerValueField(.scrollWheelEventDeltaAxis2) == 0,
              event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2) == 0,
              event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2) == 0,
              event.flags.intersection([.maskCommand, .maskControl, .maskShift, .maskAlternate]).isEmpty,
              let value = transformer.displayPacedVerticalInput(event),
              value.isFinite, abs(value) < 1e12 else {
            cancel()
            return nil
        }
        guard value != 0 else {
            cancel()
            return true
        }
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        var step = motion.feed(value, at: now)
        if motion.pending != 0 {
            sample = event.copy()
            if sample == nil || !start(event) {
                step += motion.drain()
                stop()
            }
        } else {
            stop()
        }
        if step == 0 { return true }
        write(event, step)
        return false
    }
}
