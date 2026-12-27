import CoreGraphics
import Foundation
import IOKit.hid

struct MXMasterDeviceInfo {
    let product: String
    let vendorID: Int
    let productID: Int?

    var description: String {
        if let productID {
            return "\(product) vendorID=0x\(String(vendorID, radix: 16, uppercase: true)) productID=0x\(String(productID, radix: 16, uppercase: true))"
        }
        return "\(product) vendorID=0x\(String(vendorID, radix: 16, uppercase: true)) productID=unknown"
    }
}

struct MXMasterScrollSignal {
    let timestamp: TimeInterval
    let product: String
    let usagePage: UInt32
    let usage: UInt32
    let value: Int
}

struct MXMasterClassification {
    let isMXMaster: Bool
    let reason: String
    let connectedDevices: [MXMasterDeviceInfo]
    let recentSignal: MXMasterScrollSignal?
    let recentSignalAgeMs: Double?
}

struct MXMasterDeviceSnapshot {
    let devices: [MXMasterDeviceInfo]
    let openResult: IOReturn
}

final class MXMasterDeviceRegistry {
    private static let logitechVendorID = EventOriginResolver.logitechVendorID
    private let logger: DebugLogger
    private let debug: Bool
    private var manager: IOHIDManager?
    var onConnectionChanged: ((Bool) -> Void)?
    var hasConnectedDevice: Bool { !connectedDevices.isEmpty }
    private var originResolver: EventOriginResolver
    private var connectedDevices: [MXMasterDeviceInfo] = [] {
        didSet {
            if oldValue.isEmpty != connectedDevices.isEmpty {
                onConnectionChanged?(hasConnectedDevice)
            }
        }
    }

    #if DEBUG || INPUT_PROBE
    func setDevicesForTesting(_ devices: [MXMasterDeviceInfo]) {
        connectedDevices = devices
    }
    #endif
    private var recentScrollSignal: MXMasterScrollSignal?

    init(logger: DebugLogger, debug: Bool, originResolver: EventOriginResolver = EventOriginResolver()) {
        self.logger = logger
        self.debug = debug
        self.originResolver = originResolver
    }

    func origin(of event: CGEvent) -> EventOrigin {
        originResolver.origin(of: event)
    }

    /// Whether a button event may be remapped. Another mouse keeps its buttons.
    func ownsButton(_ button: Int, event: CGEvent) -> Bool {
        let origin = origin(of: event)
        let owned: Bool
        switch origin {
        case .mxMaster, .receiver:
            owned = true
        case .otherDevice:
            owned = false
        case .unknown:
            // Keep the MX Master working when macOS names no sender. Leave the
            // event alone only on clear evidence that another mouse sent it.
            owned = hasConnectedDevice && !isHeldOnlyByAnotherMouse(button)
        }
        if debug {
            logger.log("button=\(button) origin=\(origin) owned=\(owned)")
        }
        return owned
    }

    /// Whether a wheel event may come from the MX Master.
    func mayOwnScroll(_ event: CGEvent) -> Bool {
        guard hasConnectedDevice else { return false }
        let origin = origin(of: event)
        return origin == .mxMaster || origin == .unknown
    }

    private func isHeldOnlyByAnotherMouse(_ button: Int) -> Bool {
        guard let manager, let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> else {
            return false
        }
        var heldByAnother = false
        for device in devices where Self.isHeld(button, on: device) {
            if Self.mxMasterInfo(for: device) != nil { return false }
            heldByAnother = true
        }
        return heldByAnother
    }

    private static func isHeld(_ button: Int, on device: IOHIDDevice) -> Bool {
        // HID numbers buttons from one, CGEvent from zero.
        let matching: [String: Any] = [
            kIOHIDElementUsagePageKey: kHIDPage_Button,
            kIOHIDElementUsageKey: button + 1
        ]
        let elements = IOHIDDeviceCopyMatchingElements(device, matching as CFDictionary, 0) as? [IOHIDElement] ?? []
        return elements.contains { element in
            let value = UnsafeMutablePointer<Unmanaged<IOHIDValue>>.allocate(capacity: 1)
            defer { value.deallocate() }
            guard IOHIDDeviceGetValue(device, element, value) == kIOReturnSuccess else { return false }
            return IOHIDValueGetIntegerValue(value.pointee.takeUnretainedValue()) != 0
        }
    }

    static func connectedDeviceSnapshot() -> MXMasterDeviceSnapshot {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matching: [String: Any] = [
            kIOHIDVendorIDKey as String: logitechVendorID
        ]
        IOHIDManagerSetDeviceMatching(manager, matching as CFDictionary)

        let openResult = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        defer {
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        }

        guard let deviceSet = IOHIDManagerCopyDevices(manager) else {
            return MXMasterDeviceSnapshot(devices: [], openResult: openResult)
        }

        let count = CFSetGetCount(deviceSet)
        guard count > 0 else {
            return MXMasterDeviceSnapshot(devices: [], openResult: openResult)
        }

        var values = Array<UnsafeRawPointer?>(repeating: nil, count: count)
        CFSetGetValues(deviceSet, &values)
        let devices = values.compactMap { value -> MXMasterDeviceInfo? in
            guard let value else {
                return nil
            }
            return mxMasterInfo(for: unsafeBitCast(value, to: IOHIDDevice.self))
        }
        return MXMasterDeviceSnapshot(devices: devices, openResult: openResult)
    }

    func start() {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        self.manager = manager

        // Other mice are needed only to tell whose button is down when macOS
        // attaches no sender. Everything else ignores them.
        let matching: [[String: Any]] = [
            [kIOHIDVendorIDKey: MXMasterDeviceRegistry.logitechVendorID],
            [kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop, kIOHIDDeviceUsageKey: kHIDUsage_GD_Mouse]
        ]

        IOHIDManagerSetDeviceMatchingMultiple(manager, matching as CFArray)
        IOHIDManagerRegisterDeviceMatchingCallback(manager, mxMasterDeviceMatchingCallback, Unmanaged.passUnretained(self).toOpaque())
        IOHIDManagerRegisterDeviceRemovalCallback(manager, mxMasterDeviceRemovalCallback, Unmanaged.passUnretained(self).toOpaque())
        if debug {
            IOHIDManagerRegisterInputValueCallback(manager, mxMasterInputValueCallback, Unmanaged.passUnretained(self).toOpaque())
        }
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)

        let openResult = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        if openResult != kIOReturnSuccess {
            logger.log("mx master registry hid open failed: \(openResult). Input Monitoring permission may be required.")
        }

        refreshDevices()
    }

    func stop() {
        guard let manager else {
            return
        }

        IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
    }

    func classify(_ event: CGEvent, isContinuous: Bool) -> MXMasterClassification {
        guard !connectedDevices.isEmpty else {
            return MXMasterClassification(
                isMXMaster: false,
                reason: "no connected Logitech MX Master HID device",
                connectedDevices: [],
                recentSignal: recentScrollSignal,
                recentSignalAgeMs: recentSignalAgeMs()
            )
        }

        if isContinuous {
            return MXMasterClassification(
                isMXMaster: false,
                reason: "continuous scroll event, likely trackpad",
                connectedDevices: connectedDevices,
                recentSignal: recentScrollSignal,
                recentSignalAgeMs: recentSignalAgeMs()
            )
        }

        let origin = origin(of: event)
        if origin != .unknown {
            return MXMasterClassification(
                isMXMaster: origin == .mxMaster,
                reason: origin == .mxMaster ? "event sender is the MX Master" : "event sender is another device",
                connectedDevices: connectedDevices,
                recentSignal: recentScrollSignal,
                recentSignalAgeMs: recentSignalAgeMs()
            )
        }

        if let ageMs = recentSignalAgeMs(), ageMs <= 150 {
            return MXMasterClassification(
                isMXMaster: true,
                reason: "recent MX Master HID wheel signal ageMs=\(String(format: "%.1f", ageMs))",
                connectedDevices: connectedDevices,
                recentSignal: recentScrollSignal,
                recentSignalAgeMs: ageMs
            )
        }

        return MXMasterClassification(
            isMXMaster: true,
            reason: "non-continuous scroll while MX Master is connected; macOS attached no sender",
            connectedDevices: connectedDevices,
            recentSignal: recentScrollSignal,
            recentSignalAgeMs: recentSignalAgeMs()
        )
    }

    fileprivate func refreshDevices() {
        originResolver.forgetSenders()
        guard let manager, let deviceSet = IOHIDManagerCopyDevices(manager) else {
            connectedDevices = []
            return
        }

        let count = CFSetGetCount(deviceSet)
        guard count > 0 else {
            connectedDevices = []
            return
        }

        var values = Array<UnsafeRawPointer?>(repeating: nil, count: count)
        CFSetGetValues(deviceSet, &values)

        connectedDevices = values.compactMap { value in
            guard let value else {
                return nil
            }
            let device = unsafeBitCast(value, to: IOHIDDevice.self)
            return MXMasterDeviceRegistry.mxMasterInfo(for: device)
        }

        if debug {
            let devices = connectedDevices.map(\.description).joined(separator: " | ")
            logger.log("mx master devices: \(devices.isEmpty ? "none" : devices)")
        }
    }

    fileprivate func handle(value: IOHIDValue) {
        let element = IOHIDValueGetElement(value)
        let device = IOHIDElementGetDevice(element)

        guard let deviceInfo = MXMasterDeviceRegistry.mxMasterInfo(for: device) else {
            return
        }

        let usagePage = IOHIDElementGetUsagePage(element)
        let usage = IOHIDElementGetUsage(element)
        let intValue = IOHIDValueGetIntegerValue(value)

        guard MXMasterDeviceRegistry.isScrollUsage(usagePage: usagePage, usage: usage), intValue != 0 else {
            return
        }

        recentScrollSignal = MXMasterScrollSignal(
            timestamp: CFAbsoluteTimeGetCurrent(),
            product: deviceInfo.product,
            usagePage: usagePage,
            usage: usage,
            value: intValue
        )

        if debug {
            logger.log("mx master hid scroll product=\"\(deviceInfo.product)\" usagePage=0x\(String(usagePage, radix: 16)) usage=0x\(String(usage, radix: 16)) value=\(intValue)")
        }
    }

    private func recentSignalAgeMs() -> Double? {
        guard let recentScrollSignal else {
            return nil
        }
        return (CFAbsoluteTimeGetCurrent() - recentScrollSignal.timestamp) * 1000
    }

    private static func mxMasterInfo(for device: IOHIDDevice) -> MXMasterDeviceInfo? {
        guard let vendorID = intProperty(kIOHIDVendorIDKey as CFString, device: device), vendorID == logitechVendorID else {
            return nil
        }

        let product = stringProperty(kIOHIDProductKey as CFString, device: device) ?? "unknown"
        guard EventOriginResolver.isMXMaster(product) else {
            return nil
        }

        return MXMasterDeviceInfo(
            product: product,
            vendorID: vendorID,
            productID: intProperty(kIOHIDProductIDKey as CFString, device: device)
        )
    }

    private static func isScrollUsage(usagePage: UInt32, usage: UInt32) -> Bool {
        if usagePage == kHIDPage_GenericDesktop && usage == UInt32(kHIDUsage_GD_Wheel) {
            return true
        }

        // Consumer AC Pan is commonly used by horizontal wheels.
        if usagePage == 0x0C && usage == 0x0238 {
            return true
        }

        return false
    }

    private static func intProperty(_ key: CFString, device: IOHIDDevice) -> Int? {
        guard let value = IOHIDDeviceGetProperty(device, key) else {
            return nil
        }

        if let number = value as? NSNumber {
            return number.intValue
        }

        return nil
    }

    private static func stringProperty(_ key: CFString, device: IOHIDDevice) -> String? {
        IOHIDDeviceGetProperty(device, key) as? String
    }
}

private let mxMasterDeviceMatchingCallback: IOHIDDeviceCallback = { context, result, sender, device in
    guard result == kIOReturnSuccess, let context else {
        return
    }
    let registry = Unmanaged<MXMasterDeviceRegistry>.fromOpaque(context).takeUnretainedValue()
    registry.refreshDevices()
}

private let mxMasterDeviceRemovalCallback: IOHIDDeviceCallback = { context, result, sender, device in
    guard result == kIOReturnSuccess, let context else {
        return
    }
    let registry = Unmanaged<MXMasterDeviceRegistry>.fromOpaque(context).takeUnretainedValue()
    registry.refreshDevices()
}

private let mxMasterInputValueCallback: IOHIDValueCallback = { context, result, sender, value in
    guard result == kIOReturnSuccess, let context else {
        return
    }
    let registry = Unmanaged<MXMasterDeviceRegistry>.fromOpaque(context).takeUnretainedValue()
    registry.handle(value: value)
}
