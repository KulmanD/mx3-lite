import CoreGraphics
import Foundation

final class ScrollDebugger {
    private let logger: DebugLogger
    private let mxMasterRegistry: MXMasterDeviceRegistry
    private let scrollTransformer: ScrollTransformer

    init(config: AppConfig, logger: DebugLogger, mxMasterRegistry: MXMasterDeviceRegistry) {
        self.scrollTransformer = ScrollTransformer(config: config)
        self.logger = logger
        self.mxMasterRegistry = mxMasterRegistry
    }

    func handle(type: CGEventType, event: CGEvent) {
        guard type == .scrollWheel else {
            return
        }

        if let result = scrollTransformer.apply(to: event, mxMasterRegistry: mxMasterRegistry, captureDebug: true) {
            logger.log(result.debugDescription(prefix: "debug-scroll"))
        }
    }
}

struct ScrollTransformResult {
    let rawAxis1: Int64
    let rawAxis2: Int64
    let afterInversionAxis1: Double
    let afterInversionAxis2: Double
    let afterMultiplierAxis1: Double
    let afterMultiplierAxis2: Double
    let afterSmoothingAxis1: Double
    let afterSmoothingAxis2: Double
    let afterClampAxis1: Double
    let afterClampAxis2: Double
    let finalAxis1: Int64
    let finalAxis2: Int64
    let sourceStateID: Int64
    let sourceUnixProcessID: Int64
    let sourceUserData: Int64
    let sourceUserID: Int64
    let sourceGroupID: Int64
    let scrollIsContinuous: Int64
    let scrollPhase: Int64
    let momentumPhase: Int64
    let scrollCount: Int64
    let instantMouser: Int64
    let invertVerticalScroll: Bool
    let invertHorizontalScroll: Bool
    let scrollMultiplier: Double
    let smoothScroll: Bool
    let smoothScrollMode: SmoothScrollMode
    let smoothScrollFactor: Double
    let scrollDeadzone: Double
    let maxScrollStep: Double
    let scrollAcceleration: Double
    let freeSpinDamping: Double
    let ratchetStepMultiplier: Double
    let allowGlobalScrollTransform: Bool
    let scrollTransformMode: ScrollTransformMode
    let classifiedAsMXMaster: Bool
    let classificationReason: String
    let connectedMXMasterDevices: [MXMasterDeviceInfo]
    let recentMXMasterSignal: MXMasterScrollSignal?
    let recentMXMasterSignalAgeMs: Double?
    let returnedModified: Bool

    func debugDescription(prefix: String) -> String {
        [
            prefix,
            "rawDeltaAxis1=\(rawAxis1)",
            "rawDeltaAxis2=\(rawAxis2)",
            "afterInversionAxis1=\(format(afterInversionAxis1))",
            "afterInversionAxis2=\(format(afterInversionAxis2))",
            "afterMultiplierAxis1=\(format(afterMultiplierAxis1))",
            "afterMultiplierAxis2=\(format(afterMultiplierAxis2))",
            "afterSmoothingAxis1=\(format(afterSmoothingAxis1))",
            "afterSmoothingAxis2=\(format(afterSmoothingAxis2))",
            "afterMaxStepClampAxis1=\(format(afterClampAxis1))",
            "afterMaxStepClampAxis2=\(format(afterClampAxis2))",
            "finalAxis1=\(finalAxis1)",
            "finalAxis2=\(finalAxis2)",
            "sourceStateID=\(sourceStateID)",
            "sourceUnixProcessID=\(sourceUnixProcessID)",
            "sourceUserData=\(sourceUserData)",
            "sourceUserID=\(sourceUserID)",
            "sourceGroupID=\(sourceGroupID)",
            "scrollIsContinuous=\(scrollIsContinuous)",
            "scrollPhase=\(scrollPhase)",
            "momentumPhase=\(momentumPhase)",
            "scrollCount=\(scrollCount)",
            "instantMouser=\(instantMouser)",
            "invertVerticalScroll=\(invertVerticalScroll)",
            "invertHorizontalScroll=\(invertHorizontalScroll)",
            "scrollMultiplier=\(String(format: "%.3f", scrollMultiplier))",
            "smoothScroll=\(smoothScroll)",
            "smoothScrollMode=\(smoothScrollMode.rawValue)",
            "smoothScrollFactor=\(String(format: "%.3f", smoothScrollFactor))",
            "scrollDeadzone=\(String(format: "%.3f", scrollDeadzone))",
            "maxScrollStep=\(String(format: "%.3f", maxScrollStep))",
            "scrollAcceleration=\(String(format: "%.3f", scrollAcceleration))",
            "freeSpinDamping=\(String(format: "%.3f", freeSpinDamping))",
            "ratchetStepMultiplier=\(String(format: "%.3f", ratchetStepMultiplier))",
            "allowGlobalScrollTransform=\(allowGlobalScrollTransform)",
            "scrollTransformMode=\(scrollTransformMode.rawValue)",
            "classifiedAsMXMaster=\(classifiedAsMXMaster)",
            "classificationReason=\"\(classificationReason)\"",
            "connectedMXMasterDevices=\"\(connectedMXMasterDevices.map(\.description).joined(separator: " | "))\"",
            "recentMXMasterSignal=\"\(recentSignalDescription())\"",
            "returned=\(returnedModified ? "modified" : "passedThroughUnchanged")"
        ].joined(separator: " ")
    }

    private func format(_ value: Double) -> String {
        String(format: "%.3f", value)
    }

    private func recentSignalDescription() -> String {
        guard let recentMXMasterSignal else {
            return "none"
        }

        let age = recentMXMasterSignalAgeMs.map { String(format: "%.1fms", $0) } ?? "unknownAge"
        return "\(recentMXMasterSignal.product) usagePage=0x\(String(recentMXMasterSignal.usagePage, radix: 16)) usage=0x\(String(recentMXMasterSignal.usage, radix: 16)) value=\(recentMXMasterSignal.value) age=\(age)"
    }
}

final class ScrollTransformer {
    static let sequenceIdleGap: CGEventTimestamp = 200_000_000

    private let config: AppConfig
    private let multiplier, ratchet, acceleration, deadzone, maxStep: Double
    private let factor, incomingWeight, releaseFactor, stateLimit, knee: Double
    private let neutralAmplitude: Bool

    init(config: AppConfig) {
        self.config = config
        func finite(_ value: Double, _ fallback: Double) -> Double {
            value.isFinite ? value : fallback
        }
        multiplier = finite(config.scrollMultiplier, 1)
        ratchet = finite(config.ratchetStepMultiplier, 1)
        acceleration = finite(config.scrollAcceleration, 1)
        neutralAmplitude = multiplier == 1 && ratchet == 1 && acceleration == 1
        deadzone = max(0, finite(config.scrollDeadzone, 0))
        maxStep = max(0, finite(config.maxScrollStep, ConfigDefaults.maxScrollStep))
        let smoothing = finite(config.smoothScrollFactor, 0.35)
        factor = min(0.95, max(0, smoothing))
        incomingWeight = 1 - factor
        releaseFactor = min(1, max(0.1, 1 - smoothing))
        stateLimit = max(64, maxStep * 4)
        knee = maxStep * min(1, max(0, finite(config.freeSpinDamping, 0.75)))
    }

    private var previousAxis1 = 0.0
    private var previousAxis2 = 0.0
    private var inertiaCarryAxis1 = 0.0
    private var inertiaCarryAxis2 = 0.0
    private var lastTransformedScrollTimestamp: CGEventTimestamp?

    #if DEBUG
    var smoothingState: ScrollSmoothingState {
        ScrollSmoothingState(
            previousAxis1: previousAxis1,
            previousAxis2: previousAxis2,
            inertiaCarryAxis1: inertiaCarryAxis1,
            inertiaCarryAxis2: inertiaCarryAxis2,
            lastTransformedScrollTimestamp: lastTransformedScrollTimestamp
        )
    }
    #endif

    static func shouldTransform(mode: ScrollTransformMode, classifiedAsMXMaster: Bool) -> Bool {
        switch mode {
        case .disabled:
            return false
        case .global:
            return true
        case .mxMasterOnly:
            return classifiedAsMXMaster
        }
    }

    @discardableResult
    func apply(
        to event: CGEvent,
        mxMasterRegistry: MXMasterDeviceRegistry,
        captureDebug: Bool
    ) -> ScrollTransformResult? {
        let mode = config.scrollTransformMode
        let connected = (captureDebug || mode == .mxMasterOnly) && mxMasterRegistry.mayOwnScroll(event)
        if !captureDebug && (mode == .disabled || (mode == .mxMasterOnly && !connected)) {
            return nil
        }
        let continuousField = event.getIntegerValueField(.scrollWheelEventIsContinuous)
        let isContinuous = continuousField != 0
        let shouldTransform = Self.shouldTransform(mode: mode, classifiedAsMXMaster: connected && !isContinuous)
        guard shouldTransform || captureDebug else { return nil }

        let rawAxis1 = event.getIntegerValueField(.scrollWheelEventDeltaAxis1)
        let rawAxis2 = event.getIntegerValueField(.scrollWheelEventDeltaAxis2)
        if !shouldTransform {
            let classification = mxMasterRegistry.classify(event, isContinuous: isContinuous)
            let passThroughReason = mode == .disabled ? "scrollTransformMode disabled" : classification.reason
            let unchangedAxis1 = Double(rawAxis1)
            let unchangedAxis2 = Double(rawAxis2)
            return makeResult(
                event: event,
                rawAxis1: rawAxis1,
                rawAxis2: rawAxis2,
                afterInversionAxis1: unchangedAxis1,
                afterInversionAxis2: unchangedAxis2,
                afterMultiplierAxis1: unchangedAxis1,
                afterMultiplierAxis2: unchangedAxis2,
                afterSmoothingAxis1: unchangedAxis1,
                afterSmoothingAxis2: unchangedAxis2,
                afterClampAxis1: unchangedAxis1,
                afterClampAxis2: unchangedAxis2,
                finalAxis1: rawAxis1,
                finalAxis2: rawAxis2,
                continuousField: continuousField,
                classification: classification,
                classificationReasonOverride: passThroughReason,
                returnedModified: false
            )
        }

        let rawFixedAxis1 = event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1)
        let rawFixedAxis2 = event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2)
        let inputAxis1 = canonicalDelta(integer: rawAxis1, fixed: rawFixedAxis1)
        let inputAxis2 = canonicalDelta(integer: rawAxis2, fixed: rawFixedAxis2)

        var afterInversionAxis1 = inputAxis1
        var afterInversionAxis2 = inputAxis2

        if config.invertVerticalScroll {
            afterInversionAxis1 *= -1
        }

        if config.invertHorizontalScroll {
            afterInversionAxis2 *= -1
        }

        let afterMultiplierAxis1 = applyAmplitudeControls(to: afterInversionAxis1)
        let afterMultiplierAxis2 = applyAmplitudeControls(to: afterInversionAxis2)

        let smoothingInputAxis1 = applyDeadzone(to: afterMultiplierAxis1)
        let smoothingInputAxis2 = applyDeadzone(to: afterMultiplierAxis2)
        var afterSmoothingAxis1 = smoothingInputAxis1
        var afterSmoothingAxis2 = smoothingInputAxis2
        if config.smoothScroll {
            if config.smoothScrollMode == .dampenSpikes {
                lastTransformedScrollTimestamp = nil
            } else {
                prepareSmoothingState(
                    axis1: smoothingInputAxis1,
                    axis2: smoothingInputAxis2,
                    timestamp: event.timestamp
                )
            }
            (afterSmoothingAxis1, afterSmoothingAxis2) = applySmoothing(
                axis1: smoothingInputAxis1,
                axis2: smoothingInputAxis2
            )
        } else {
            previousAxis1 = smoothingInputAxis1
            previousAxis2 = smoothingInputAxis2
            inertiaCarryAxis1 = 0
            inertiaCarryAxis2 = 0
            lastTransformedScrollTimestamp = nil
        }

        let afterClampAxis1 = clampStep(afterSmoothingAxis1)
        let afterClampAxis2 = clampStep(afterSmoothingAxis2)
        var roundedAxis1: Int64 = 0
        var roundedAxis2: Int64 = 0
        // CoreGraphics uses ten points per fixed delta unit.
        // Retained smoothing can produce output even when the current input is zero.
        if inputAxis1 != 0 || afterClampAxis1 != 0 {
            roundedAxis1 = integerDelta(afterClampAxis1, continuous: isContinuous)
            event.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: roundedAxis1)
            event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: afterClampAxis1)
            event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: roundedInt64(afterClampAxis1 * 10))
        }
        if inputAxis2 != 0 || afterClampAxis2 != 0 {
            roundedAxis2 = integerDelta(afterClampAxis2, continuous: isContinuous)
            event.setIntegerValueField(.scrollWheelEventDeltaAxis2, value: roundedAxis2)
            event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: afterClampAxis2)
            event.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: roundedInt64(afterClampAxis2 * 10))
        }

        guard captureDebug else {
            return nil
        }

        return makeResult(
            event: event,
            rawAxis1: rawAxis1,
            rawAxis2: rawAxis2,
            afterInversionAxis1: afterInversionAxis1,
            afterInversionAxis2: afterInversionAxis2,
            afterMultiplierAxis1: afterMultiplierAxis1,
            afterMultiplierAxis2: afterMultiplierAxis2,
            afterSmoothingAxis1: afterSmoothingAxis1,
            afterSmoothingAxis2: afterSmoothingAxis2,
            afterClampAxis1: afterClampAxis1,
            afterClampAxis2: afterClampAxis2,
            finalAxis1: roundedAxis1,
            finalAxis2: roundedAxis2,
            continuousField: continuousField,
            classification: mxMasterRegistry.classify(event, isContinuous: isContinuous),
            classificationReasonOverride: nil,
            returnedModified: true
        )
    }

    func displayPacedVerticalInput(_ event: CGEvent) -> Double? {
        let vertical = canonicalDelta(
            integer: event.getIntegerValueField(.scrollWheelEventDeltaAxis1),
            fixed: event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1)
        )
        guard vertical != 0 else { return nil }
        let directed = config.invertVerticalScroll ? -vertical : vertical
        return applyDeadzone(to: applyAmplitudeControls(to: directed))
    }

    private func applyAmplitudeControls(to value: Double) -> Double {
        guard !neutralAmplitude, value != 0 else { return value }
        let adjusted = value * multiplier * ratchet
        guard acceleration > 0, acceleration != 1, adjusted != 0 else {
            return adjusted
        }

        let magnitude = pow(abs(adjusted), acceleration)
        return adjusted < 0 ? -magnitude : magnitude
    }

    private func canonicalDelta(integer: Int64, fixed: Double) -> Double {
        if fixed.isFinite, fixed != 0 {
            return fixed
        }
        return Double(integer)
    }

    private func integerDelta(_ value: Double, continuous: Bool) -> Int64 {
        guard value.isFinite, value != 0 else {
            return 0
        }
        // Match CoreGraphics pixel events while retaining the existing nearest-line behavior.
        let rounded = roundedInt64(continuous ? value.rounded(.towardZero) : value.rounded())
        if continuous, rounded == 0 {
            return value < 0 ? -1 : 1
        }
        return rounded
    }

    private func roundedInt64(_ value: Double) -> Int64 {
        guard value.isFinite else {
            return 0
        }
        if value >= Double(Int64.max) {
            return Int64.max
        }
        if value <= Double(Int64.min) {
            return Int64.min
        }
        return Int64(value.rounded())
    }

    private func applySmoothing(axis1: Double, axis2: Double) -> (Double, Double) {
        switch config.smoothScrollMode {
        case .displayPaced, .ema:
            previousAxis1 = factor * previousAxis1 + incomingWeight * axis1
            previousAxis2 = factor * previousAxis2 + incomingWeight * axis2
            boundSmoothingState()
            return (previousAxis1, previousAxis2)
        case .dampenSpikes:
            let axis1 = dampenSpike(axis1)
            let axis2 = dampenSpike(axis2)
            previousAxis1 = axis1
            previousAxis2 = axis2
            boundSmoothingState()
            return (axis1, axis2)
        case .inertia:
            inertiaCarryAxis1 += axis1
            inertiaCarryAxis2 += axis2
            boundSmoothingState()
            let outputAxis1 = inertiaCarryAxis1 * releaseFactor
            let outputAxis2 = inertiaCarryAxis2 * releaseFactor
            inertiaCarryAxis1 -= outputAxis1
            inertiaCarryAxis2 -= outputAxis2
            previousAxis1 = outputAxis1
            previousAxis2 = outputAxis2
            boundSmoothingState()
            return (outputAxis1, outputAxis2)
        }
    }

    private func prepareSmoothingState(
        axis1: Double,
        axis2: Double,
        timestamp: CGEventTimestamp
    ) {
        if let previousTimestamp = lastTransformedScrollTimestamp {
            if timestamp < previousTimestamp || timestamp - previousTimestamp >= Self.sequenceIdleGap {
                resetSmoothingState()
            }
        }

        if reversesDirection(previous: previousAxis1, current: axis1) {
            previousAxis1 = 0
            inertiaCarryAxis1 = 0
        }
        if reversesDirection(previous: previousAxis2, current: axis2) {
            previousAxis2 = 0
            inertiaCarryAxis2 = 0
        }

        lastTransformedScrollTimestamp = timestamp
    }

    private func resetSmoothingState() {
        previousAxis1 = 0
        previousAxis2 = 0
        inertiaCarryAxis1 = 0
        inertiaCarryAxis2 = 0
    }

    private func reversesDirection(previous: Double, current: Double) -> Bool {
        previous * current < 0
    }

    private func boundSmoothingState() {
        let limit = stateLimit
        previousAxis1 = clamp(previousAxis1, min: -limit, max: limit)
        previousAxis2 = clamp(previousAxis2, min: -limit, max: limit)
        inertiaCarryAxis1 = clamp(inertiaCarryAxis1, min: -limit, max: limit)
        inertiaCarryAxis2 = clamp(inertiaCarryAxis2, min: -limit, max: limit)
    }

    private func applyDeadzone(to value: Double) -> Double {
        guard deadzone > 0 else {
            return value
        }
        return abs(value) <= deadzone ? 0 : value
    }

    private func dampenSpike(_ value: Double) -> Double {
        let excess = abs(value) - knee
        guard maxStep > 0, excess > 0 else {
            return value
        }

        // Above the knee, smoothly approach the cap as the input grows.
        let headroom = maxStep - knee
        let dampedMagnitude = maxStep - headroom * (headroom / (headroom + excess))
        return value < 0 ? -dampedMagnitude : dampedMagnitude
    }

    private func clampStep(_ value: Double) -> Double {
        guard maxStep > 0 else {
            return value
        }
        return clamp(value, min: -maxStep, max: maxStep)
    }

    private func clamp(_ value: Double, min minimum: Double, max maximum: Double) -> Double {
        Swift.min(Swift.max(value, minimum), maximum)
    }

    private func makeResult(
        event: CGEvent,
        rawAxis1: Int64,
        rawAxis2: Int64,
        afterInversionAxis1: Double,
        afterInversionAxis2: Double,
        afterMultiplierAxis1: Double,
        afterMultiplierAxis2: Double,
        afterSmoothingAxis1: Double,
        afterSmoothingAxis2: Double,
        afterClampAxis1: Double,
        afterClampAxis2: Double,
        finalAxis1: Int64,
        finalAxis2: Int64,
        continuousField: Int64,
        classification: MXMasterClassification,
        classificationReasonOverride: String?,
        returnedModified: Bool
    ) -> ScrollTransformResult {
        ScrollTransformResult(
            rawAxis1: rawAxis1,
            rawAxis2: rawAxis2,
            afterInversionAxis1: afterInversionAxis1,
            afterInversionAxis2: afterInversionAxis2,
            afterMultiplierAxis1: afterMultiplierAxis1,
            afterMultiplierAxis2: afterMultiplierAxis2,
            afterSmoothingAxis1: afterSmoothingAxis1,
            afterSmoothingAxis2: afterSmoothingAxis2,
            afterClampAxis1: afterClampAxis1,
            afterClampAxis2: afterClampAxis2,
            finalAxis1: finalAxis1,
            finalAxis2: finalAxis2,
            sourceStateID: event.getIntegerValueField(.eventSourceStateID),
            sourceUnixProcessID: event.getIntegerValueField(.eventSourceUnixProcessID),
            sourceUserData: event.getIntegerValueField(.eventSourceUserData),
            sourceUserID: event.getIntegerValueField(.eventSourceUserID),
            sourceGroupID: event.getIntegerValueField(.eventSourceGroupID),
            scrollIsContinuous: continuousField,
            scrollPhase: event.getIntegerValueField(.scrollWheelEventScrollPhase),
            momentumPhase: event.getIntegerValueField(.scrollWheelEventMomentumPhase),
            scrollCount: event.getIntegerValueField(.scrollWheelEventScrollCount),
            instantMouser: event.getIntegerValueField(.scrollWheelEventInstantMouser),
            invertVerticalScroll: config.invertVerticalScroll,
            invertHorizontalScroll: config.invertHorizontalScroll,
            scrollMultiplier: config.scrollMultiplier,
            smoothScroll: config.smoothScroll,
            smoothScrollMode: config.smoothScrollMode,
            smoothScrollFactor: config.smoothScrollFactor,
            scrollDeadzone: config.scrollDeadzone,
            maxScrollStep: config.maxScrollStep,
            scrollAcceleration: config.scrollAcceleration,
            freeSpinDamping: config.freeSpinDamping,
            ratchetStepMultiplier: config.ratchetStepMultiplier,
            allowGlobalScrollTransform: config.allowGlobalScrollTransform,
            scrollTransformMode: config.scrollTransformMode,
            classifiedAsMXMaster: classification.isMXMaster,
            classificationReason: classificationReasonOverride ?? classification.reason,
            connectedMXMasterDevices: classification.connectedDevices,
            recentMXMasterSignal: classification.recentSignal,
            recentMXMasterSignalAgeMs: classification.recentSignalAgeMs,
            returnedModified: returnedModified
        )
    }
}

#if DEBUG
struct ScrollSmoothingState: Equatable {
    let previousAxis1: Double
    let previousAxis2: Double
    let inertiaCarryAxis1: Double
    let inertiaCarryAxis2: Double
    let lastTransformedScrollTimestamp: CGEventTimestamp?
}
#endif
