import CoreGraphics
import XCTest
@testable import MX3Lite

final class ScrollHandlingTests: XCTestCase {
    private let logger = DebugLogger(enabled: false)

    func testTransformModeDecision() {
        XCTAssertFalse(ScrollTransformer.shouldTransform(mode: .disabled, classifiedAsMXMaster: true))
        XCTAssertTrue(ScrollTransformer.shouldTransform(mode: .global, classifiedAsMXMaster: false))
        XCTAssertTrue(ScrollTransformer.shouldTransform(mode: .mxMasterOnly, classifiedAsMXMaster: true))
        XCTAssertFalse(ScrollTransformer.shouldTransform(mode: .mxMasterOnly, classifiedAsMXMaster: false))
    }

    func testDisplayPacedFirstNotchAndReversal() {
        var motion = WheelMotion()
        XCTAssertEqual(motion.feed(0.1, at: 0), 22)
        var isolatedNotch = motion
        XCTAssertEqual(isolatedNotch.drain(), 6)
        XCTAssertEqual(motion.feed(0.9, at: 20_000_000), 0)
        XCTAssertGreaterThan(motion.pending, 0)
        XCTAssertLessThan(motion.feed(-0.9, at: 40_000_000), 0)
        XCTAssertLessThanOrEqual(motion.pending, 0)
    }

    func testEMAReducesJitterWithoutHistoryBuffer() throws {
        var config = AppConfig.default
        config.scrollTransformMode = .global
        config.invertVerticalScroll = false
        config.smoothScroll = true
        config.smoothScrollMode = .ema
        config.smoothScrollFactor = 0.35
        config.maxScrollStep = 100

        let result = try apply(axis1: 10, transformer: ScrollTransformer(config: config))

        XCTAssertEqual(result.afterSmoothingAxis1, 6.5, accuracy: 0.0001)
        XCTAssertEqual(result.finalAxis1, 7)

        let event = try makeEvent(units: .line, axis1: 10)
        _ = try apply(event: event, transformer: ScrollTransformer(config: config))
        XCTAssertEqual(event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1), 6.5, accuracy: 0.0001)
        XCTAssertEqual(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1), 65)
    }

    func testEMAContinuesWithinOneScrollSequence() throws {
        let config = emaConfig()
        let transformer = ScrollTransformer(config: config)

        _ = try apply(axis1: 10, timestamp: 1, transformer: transformer)
        let result = try apply(
            axis1: 10,
            timestamp: 1 + ScrollTransformer.sequenceIdleGap - 1,
            transformer: transformer
        )

        XCTAssertEqual(result.afterSmoothingAxis1, 8.775, accuracy: 0.0001)
    }

    func testEMADirectionReversalResetsOnlyTheReversedAxis() throws {
        let config = emaConfig()
        let transformer = ScrollTransformer(config: config)

        _ = try apply(axis1: 10, axis2: 10, timestamp: 1, transformer: transformer)
        let result = try apply(
            axis1: 10,
            axis2: -10,
            timestamp: 2,
            transformer: transformer
        )

        XCTAssertEqual(result.afterSmoothingAxis1, 8.775, accuracy: 0.0001)
        XCTAssertEqual(result.afterSmoothingAxis2, -6.5, accuracy: 0.0001)
    }

    func testEMAIdleGapStartsAnIndependentSequence() throws {
        let config = emaConfig()
        let transformer = ScrollTransformer(config: config)

        _ = try apply(axis1: 10, timestamp: 1, transformer: transformer)
        let result = try apply(
            axis1: 10,
            timestamp: 1 + ScrollTransformer.sequenceIdleGap,
            transformer: transformer
        )

        XCTAssertEqual(result.afterSmoothingAxis1, 6.5, accuracy: 0.0001)
    }

    func testDisabledSmoothingDoesNotRetainSequenceTimestamp() throws {
        var config = emaConfig()
        config.smoothScroll = false
        let transformer = ScrollTransformer(config: config)

        let result = try apply(axis1: 10, timestamp: 123, transformer: transformer)

        XCTAssertEqual(result.afterSmoothingAxis1, 10)
        XCTAssertNil(transformer.smoothingState.lastTransformedScrollTimestamp)
    }

    func testDampenSpikesCompressesBothDirectionsWithoutADrop() throws {
        var config = AppConfig.default
        config.scrollTransformMode = .global
        config.invertVerticalScroll = false
        config.smoothScroll = true
        config.smoothScrollMode = .dampenSpikes
        config.freeSpinDamping = 0.75
        config.maxScrollStep = 8
        let transformer = ScrollTransformer(config: config)

        let beforeKnee = try apply(axis1: 6, axis2: -6, transformer: transformer)
        XCTAssertEqual(beforeKnee.afterSmoothingAxis1, 6)
        XCTAssertEqual(beforeKnee.afterSmoothingAxis2, -6)

        let atCap = try apply(axis1: 8, axis2: -8, transformer: transformer)
        let overCap = try apply(axis1: 9, axis2: -9, transformer: transformer)
        let largeSpike = try apply(axis1: 100, axis2: -100, transformer: transformer)
        XCTAssertEqual(atCap.afterSmoothingAxis1, 7, accuracy: 0.0001)
        XCTAssertEqual(overCap.afterSmoothingAxis1, 7.2, accuracy: 0.0001)
        XCTAssertEqual(overCap.afterSmoothingAxis2, -7.2, accuracy: 0.0001)
        XCTAssertGreaterThan(largeSpike.afterSmoothingAxis1, overCap.afterSmoothingAxis1)
        XCTAssertLessThanOrEqual(largeSpike.afterSmoothingAxis1, config.maxScrollStep)
        XCTAssertEqual(largeSpike.afterClampAxis1, largeSpike.afterSmoothingAxis1)
        XCTAssertNil(transformer.smoothingState.lastTransformedScrollTimestamp)
    }

    func testDampenSpikesRangeKeepsSmallInputsAndAllowsHardCap() throws {
        var config = AppConfig.default
        config.scrollTransformMode = .global
        config.invertVerticalScroll = false
        config.smoothScroll = true
        config.smoothScrollMode = .dampenSpikes
        config.maxScrollStep = 8
        config.freeSpinDamping = 0
        let strongest = try apply(axis1: 1, transformer: ScrollTransformer(config: config))
        XCTAssertEqual(strongest.finalAxis1, 1)

        config.freeSpinDamping = 1
        let hardCap = try apply(axis1: 9, axis2: -7, transformer: ScrollTransformer(config: config))
        XCTAssertEqual(hardCap.afterSmoothingAxis1, 8)
        XCTAssertEqual(hardCap.afterSmoothingAxis2, -7)
    }

    func testInertiaStateRemainsBounded() throws {
        var config = AppConfig.default
        config.scrollTransformMode = .global
        config.invertVerticalScroll = false
        config.smoothScroll = true
        config.smoothScrollMode = .inertia
        config.maxScrollStep = 8
        let transformer = ScrollTransformer(config: config)

        for _ in 0..<100 {
            _ = try apply(axis1: 1_000, transformer: transformer)
        }

        let state = transformer.smoothingState
        XCTAssertLessThanOrEqual(abs(state.previousAxis1), 64)
        XCTAssertLessThanOrEqual(abs(state.previousAxis2), 64)
        XCTAssertLessThanOrEqual(abs(state.inertiaCarryAxis1), 64)
        XCTAssertLessThanOrEqual(abs(state.inertiaCarryAxis2), 64)
    }

    func testInertiaDirectionReversalClearsCarry() throws {
        var config = emaConfig()
        config.smoothScrollMode = .inertia
        let transformer = ScrollTransformer(config: config)

        _ = try apply(axis1: 10, timestamp: 1, transformer: transformer)
        let result = try apply(axis1: -10, timestamp: 2, transformer: transformer)

        XCTAssertEqual(result.afterSmoothingAxis1, -6.5, accuracy: 0.0001)
        XCTAssertEqual(transformer.smoothingState.inertiaCarryAxis1, -3.5, accuracy: 0.0001)
    }

    func testVerticalAndHorizontalRepresentationsTransformTogether() throws {
        var config = identityConfig()
        config.invertVerticalScroll = true
        config.invertHorizontalScroll = true
        config.scrollMultiplier = 2
        let event = try makeEvent(units: .pixel, axis1: 15, axis2: -5)

        _ = try apply(event: event, transformer: ScrollTransformer(config: config))

        XCTAssertEqual(event.getIntegerValueField(.scrollWheelEventDeltaAxis1), -3)
        XCTAssertEqual(event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1), -3, accuracy: 0.0001)
        XCTAssertEqual(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1), -30)
        XCTAssertEqual(event.getIntegerValueField(.scrollWheelEventDeltaAxis2), 1)
        XCTAssertEqual(event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2), 1, accuracy: 0.0001)
        XCTAssertEqual(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2), 10)
    }

    func testFractionalHorizontalDeltaIsPreserved() throws {
        var config = identityConfig()
        config.invertHorizontalScroll = true
        let event = try makeEvent(units: .pixel, axis1: 0, axis2: 3)
        let rawFixed = event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2)

        _ = try apply(event: event, transformer: ScrollTransformer(config: config))

        XCTAssertEqual(event.getIntegerValueField(.scrollWheelEventDeltaAxis2), -1)
        XCTAssertEqual(event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2), -rawFixed, accuracy: 0.0001)
        XCTAssertEqual(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2), -3)
    }

    func testAccelerationAndClampUpdateEveryRepresentation() throws {
        var config = identityConfig()
        config.scrollMultiplier = 2
        config.scrollAcceleration = 2
        config.maxScrollStep = 8
        let event = try makeEvent(units: .line, axis1: 4)

        _ = try apply(event: event, transformer: ScrollTransformer(config: config))

        XCTAssertEqual(event.getIntegerValueField(.scrollWheelEventDeltaAxis1), 8)
        XCTAssertEqual(event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1), 8, accuracy: 0.0001)
        XCTAssertEqual(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1), 80)
    }

    func testScrollPhaseMetadataIsPreserved() throws {
        let config = identityConfig()
        let event = try makeEvent(units: .line, axis1: 2)
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: 2)
        event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 8)
        event.setIntegerValueField(.scrollWheelEventScrollCount, value: 7)

        _ = try apply(event: event, transformer: ScrollTransformer(config: config))

        XCTAssertEqual(event.getIntegerValueField(.scrollWheelEventScrollPhase), 2)
        XCTAssertEqual(event.getIntegerValueField(.scrollWheelEventMomentumPhase), 8)
        XCTAssertEqual(event.getIntegerValueField(.scrollWheelEventScrollCount), 7)
    }

    func testIdleResetKeepsEveryVerticalDeltaRepresentationConsistent() throws {
        let config = emaConfig()
        let transformer = ScrollTransformer(config: config)
        let first = try makeEvent(units: .pixel, axis1: 10)
        first.timestamp = 1
        _ = try apply(event: first, transformer: transformer)

        let next = try makeEvent(units: .pixel, axis1: 10)
        next.timestamp = 1 + ScrollTransformer.sequenceIdleGap
        let expectedFixed = next.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1) * 0.65
        let expectedPoint = Int64((expectedFixed * 10).rounded())
        let result = try apply(event: next, transformer: transformer)

        XCTAssertEqual(result.afterSmoothingAxis1, expectedFixed, accuracy: 0.0001)
        XCTAssertEqual(next.getIntegerValueField(.scrollWheelEventDeltaAxis1), 1)
        XCTAssertEqual(next.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1), expectedFixed, accuracy: 0.0001)
        XCTAssertEqual(next.getIntegerValueField(.scrollWheelEventPointDeltaAxis1), expectedPoint)
    }

    func testDirectionResetKeepsEveryHorizontalDeltaRepresentationConsistent() throws {
        let config = emaConfig()
        let transformer = ScrollTransformer(config: config)
        let first = try makeEvent(units: .line, axis1: 0, axis2: 10)
        first.timestamp = 1
        _ = try apply(event: first, transformer: transformer)

        let reversed = try makeEvent(units: .line, axis1: 0, axis2: -10)
        reversed.timestamp = 2
        let result = try apply(event: reversed, transformer: transformer)

        XCTAssertEqual(result.afterSmoothingAxis2, -6.5, accuracy: 0.0001)
        XCTAssertEqual(reversed.getIntegerValueField(.scrollWheelEventDeltaAxis2), -7)
        XCTAssertEqual(reversed.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2), -6.5, accuracy: 0.0001)
        XCTAssertEqual(reversed.getIntegerValueField(.scrollWheelEventPointDeltaAxis2), -65)
    }

    func testDisabledAndUnclassifiedMXMasterOnlyEventsPassThrough() throws {
        var disabled = AppConfig.default
        disabled.scrollTransformMode = .disabled
        let disabledEvent = try makeEvent(units: .pixel, axis1: 7, axis2: -3)
        let rawFixedAxis1 = disabledEvent.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1)
        let rawPointAxis2 = disabledEvent.getIntegerValueField(.scrollWheelEventPointDeltaAxis2)
        let disabledResult = try apply(event: disabledEvent, transformer: ScrollTransformer(config: disabled))
        XCTAssertFalse(disabledResult.returnedModified)
        XCTAssertEqual(disabledEvent.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1), rawFixedAxis1)
        XCTAssertEqual(disabledEvent.getIntegerValueField(.scrollWheelEventPointDeltaAxis2), rawPointAxis2)

        var mxMasterOnly = AppConfig.default
        mxMasterOnly.scrollTransformMode = .mxMasterOnly
        let mxOnlyTransformer = ScrollTransformer(config: mxMasterOnly)
        let mxOnlyEvent = try makeEvent(units: .pixel, axis1: 7, axis2: -3)
        let mxOnlyFixedAxis2 = mxOnlyEvent.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2)
        let mxOnlyResult = try apply(event: mxOnlyEvent, transformer: mxOnlyTransformer)
        XCTAssertFalse(mxOnlyResult.classifiedAsMXMaster)
        XCTAssertFalse(mxOnlyResult.returnedModified)
        XCTAssertEqual(mxOnlyEvent.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2), mxOnlyFixedAxis2)
        XCTAssertNil(mxOnlyTransformer.smoothingState.lastTransformedScrollTimestamp)
    }

    func testWorkerAndDebugFieldsAgreeAcrossSmoothingModes() throws {
        let registry = MXMasterDeviceRegistry(logger: logger, debug: false)
        registry.setDevicesForTesting([MXMasterDeviceInfo(product: "MX Master", vendorID: 0x046D, productID: nil)])
        for mode in [ScrollTransformMode.mxMasterOnly, .global, .disabled] {
            for smoothing in [SmoothScrollMode.ema, .inertia, .dampenSpikes] {
                var config = emaConfig()
                config.scrollTransformMode = mode
                config.smoothScrollMode = smoothing
                let worker = ScrollTransformer(config: config)
                let debug = ScrollTransformer(config: config)
                for (index, units) in [CGScrollEventUnit.line, .pixel, .line, .line].enumerated() {
                    let event = try makeEvent(units: units, axis1: index == 3 ? -9 : 7, axis2: index == 0 ? 4 : 0)
                    event.timestamp = UInt64(index + 1)
                    let original = try XCTUnwrap(event.copy())
                    let diagnostic = try XCTUnwrap(event.copy())
                    let before = worker.smoothingState
                    XCTAssertNil(worker.apply(to: event, mxMasterRegistry: registry, captureDebug: false))
                    let result = try XCTUnwrap(debug.apply(to: diagnostic, mxMasterRegistry: registry, captureDebug: true))
                    let accepted = mode == .global || (mode == .mxMasterOnly && units == .line)
                    XCTAssertEqual(result.returnedModified, accepted)
                    XCTAssertEqual(fields(event), fields(diagnostic))
                    XCTAssertEqual(worker.smoothingState, debug.smoothingState)
                    if !accepted {
                        XCTAssertEqual(fields(event), fields(original))
                        XCTAssertEqual(worker.smoothingState, before)
                    } else if index == 2 && smoothing == .ema && mode == .mxMasterOnly {
                        XCTAssertEqual(event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2), 0.91, accuracy: 0.0001)
                    }
                }
            }
        }
    }

    func testDisconnectedWorkerLeavesScrollUntouched() throws {
        let registry = MXMasterDeviceRegistry(logger: logger, debug: false)
        let transformer = ScrollTransformer(config: .default)
        let event = try makeEvent(units: .line, axis1: 7, axis2: -3)
        let before = fields(event)
        XCTAssertNil(transformer.apply(to: event, mxMasterRegistry: registry, captureDebug: false))
        XCTAssertEqual(fields(event), before)
        XCTAssertNil(transformer.smoothingState.lastTransformedScrollTimestamp)
    }

    private func fields(_ event: CGEvent) -> [Double] {
        let fields: [CGEventField] = [
            .scrollWheelEventDeltaAxis1, .scrollWheelEventDeltaAxis2,
            .scrollWheelEventPointDeltaAxis1, .scrollWheelEventPointDeltaAxis2,
            .scrollWheelEventFixedPtDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis2,
            .scrollWheelEventScrollPhase, .scrollWheelEventMomentumPhase, .scrollWheelEventIsContinuous
        ]
        return fields.map { event.getDoubleValueField($0) }
    }

    private func emaConfig() -> AppConfig {
        var config = AppConfig.default
        config.scrollTransformMode = .global
        config.invertVerticalScroll = false
        config.invertHorizontalScroll = false
        config.smoothScroll = true
        config.smoothScrollMode = .ema
        config.smoothScrollFactor = 0.35
        config.maxScrollStep = 100
        return config
    }

    private func apply(
        axis1: Int32,
        axis2: Int32 = 0,
        timestamp: CGEventTimestamp = 0,
        transformer: ScrollTransformer
    ) throws -> ScrollTransformResult {
        let event = try makeEvent(units: .line, axis1: axis1, axis2: axis2)
        event.timestamp = timestamp
        return try apply(event: event, transformer: transformer)
    }

    private func apply(event: CGEvent, transformer: ScrollTransformer) throws -> ScrollTransformResult {
        let registry = MXMasterDeviceRegistry(logger: logger, debug: false)
        guard let result = transformer.apply(
            to: event,
            mxMasterRegistry: registry,
            captureDebug: true
        ) else {
            throw TestError.missingResult
        }
        return result
    }

    private func makeEvent(units: CGScrollEventUnit, axis1: Int32, axis2: Int32 = 0) throws -> CGEvent {
        guard let event = CGEvent(
            scrollWheelEvent2Source: nil,
            units: units,
            wheelCount: 2,
            wheel1: axis1,
            wheel2: axis2,
            wheel3: 0
        ) else {
            throw TestError.missingEvent
        }
        return event
    }

    private func identityConfig() -> AppConfig {
        var config = AppConfig.default
        config.scrollTransformMode = .global
        config.invertVerticalScroll = false
        config.invertHorizontalScroll = false
        config.scrollMultiplier = 1
        config.ratchetStepMultiplier = 1
        config.scrollAcceleration = 1
        config.scrollDeadzone = 0
        config.smoothScroll = false
        config.maxScrollStep = 100
        return config
    }

    private enum TestError: Error {
        case missingEvent
        case missingResult
    }
}
