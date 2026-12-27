import CoreGraphics
import Foundation
import IOKit
import IOKit.hid

/// The device behind a mouse event.
enum EventOrigin: Equatable {
    case mxMaster
    /// A Logitech USB receiver. It hides which mouse is paired with it.
    case receiver
    case otherDevice
    /// macOS attached no sender. This happens for events posted by software,
    /// for some Bluetooth mice, and for some button events on macOS 27.
    case unknown
}

/// Resolves the HID sender that macOS attaches to hardware mouse events.
struct EventOriginResolver {
    static let logitechVendorID = 0x046D

    // Undocumented but long-lived CGEvent field: the IORegistry ID of the HID
    // service that produced the event, or zero when there is none.
    static let senderField = CGEventField(rawValue: 87)

    private let lookup: (UInt64) -> EventOrigin?
    private var cache: [UInt64: EventOrigin] = [:]

    init(lookup: @escaping (UInt64) -> EventOrigin? = EventOriginResolver.registryOrigin) {
        self.lookup = lookup
    }

    mutating func origin(of event: CGEvent) -> EventOrigin {
        guard let field = Self.senderField else { return .unknown }
        let sender = UInt64(bitPattern: event.getIntegerValueField(field))
        guard sender != 0 else { return .unknown }
        if let known = cache[sender] { return known }
        guard let resolved = lookup(sender) else { return .unknown }
        cache[sender] = resolved
        return resolved
    }

    /// Reconnecting gives a mouse a new sender, so old entries are only clutter.
    mutating func forgetSenders() {
        cache.removeAll(keepingCapacity: true)
    }

    static func classify(vendorID: Int?, product: String?) -> EventOrigin {
        guard vendorID == logitechVendorID, let product else { return .otherDevice }
        if isMXMaster(product) { return .mxMaster }
        return product.range(of: "receiver", options: .caseInsensitive) != nil ? .receiver : .otherDevice
    }

    static func isMXMaster(_ product: String) -> Bool {
        product.range(of: "MX Master", options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    static func registryOrigin(_ sender: UInt64) -> EventOrigin? {
        let service = IOServiceGetMatchingService(0, IORegistryEntryIDMatching(sender))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }

        func property(_ key: String) -> CFTypeRef? {
            IORegistryEntrySearchCFProperty(
                service,
                kIOServicePlane,
                key as CFString,
                kCFAllocatorDefault,
                IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)
            )
        }
        return classify(
            vendorID: property(kIOHIDVendorIDKey) as? Int,
            product: property(kIOHIDProductKey) as? String
        )
    }
}
