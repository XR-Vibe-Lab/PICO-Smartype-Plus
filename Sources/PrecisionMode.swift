import Foundation
import IOKit.hid

enum MouseInterfaceError: LocalizedError {
    case notFound, cannotOpen(IOReturn), cannotStartTouch(IOReturn), cannotClose(IOReturn), cannotCloseTouch(IOReturn)

    var errorDescription: String? {
        switch self {
        case .notFound: return "等待 Smartype 的鼠标接口"
        case .cannotStartTouch(let code):
            return String(format: "启动 Smartype 多指输入失败（0x%08X）", UInt32(bitPattern: code))
        case .cannotOpen(let code):
            return String(format: "接管 Smartype 鼠标接口失败（0x%08X）", UInt32(bitPattern: code))
        case .cannotClose(let code):
            return String(format: "释放 Smartype 鼠标接口失败（0x%08X）", UInt32(bitPattern: code))
        case .cannotCloseTouch(let code):
            return String(format: "关闭 Smartype 触控接口失败（0x%08X）", UInt32(bitPattern: code))
        }
    }
}

func hidLinkClosed(_ result: IOReturn) -> Bool {
    result == kIOReturnSuccess || result == kIOReturnNotOpen ||
        result == kIOReturnOffline || result == kIOReturnNoDevice
}

// The only state we change is the exclusive open on the relative mouse.
// Never replay firmware reports from an earlier connection or a different unit.
struct MouseLease<Device> {
    private var held: Device?
    private let open: (Device) -> IOReturn
    private let close: (Device) -> IOReturn

    init(open: @escaping (Device) -> IOReturn, close: @escaping (Device) -> IOReturn) {
        self.open = open
        self.close = close
    }

    var isHeld: Bool { held != nil }

    mutating func acquire(_ device: Device) throws {
        guard held == nil else { return }
        let result = open(device)
        guard result == kIOReturnSuccess else { throw MouseInterfaceError.cannotOpen(result) }
        held = device
    }

    mutating func release() throws {
        guard let held else { return }
        let result = close(held)
        guard hidLinkClosed(result) else { throw MouseInterfaceError.cannotClose(result) }
        self.held = nil
    }
}

struct PrecisionStartupPolicy {
    private var attempted = false
    private var enabled = true

    mutating func shouldAttempt(ready: Bool) -> Bool {
        guard enabled, ready, !attempted else { return false }
        attempted = true
        return true
    }

    mutating func resetAttempt() { attempted = false }

    mutating func disable() {
        enabled = false
        attempted = false
    }

    mutating func enable() {
        enabled = true
        attempted = false
    }
}

// A PICO stops emitting mouse reports after the touch capability query. A new
// Bluetooth connection creates a new mouse service on the same physical device.
struct SmartypeConnection: Equatable {
    let id: UInt64
    let physicalID: String

    func needsCycle(_ current: [Self]) -> Bool { !physicalID.isEmpty && current == [self] }

    func isRestored(_ current: [Self]) -> Bool {
        current.count == 1 && current[0].physicalID == physicalID && current[0].id != id
    }

    static func connected() -> [Self] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOHIDUserDevice"),
                                           &iterator) == kIOReturnSuccess else { return [] }
        defer { IOObjectRelease(iterator) }
        var result: [Self] = []
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            func property(_ key: CFString) -> CFTypeRef? {
                IORegistryEntryCreateCFProperty(service, key, kCFAllocatorDefault, 0)?.takeRetainedValue()
            }
            var id: UInt64 = 0
            guard property("PrimaryUsagePage" as CFString) as? Int == 1,
                  property("PrimaryUsage" as CFString) as? Int == 2,
                  property("VendorID" as CFString) as? Int == 0x1915,
                  property("ProductID" as CFString) as? Int == 0xeeee,
                  property("Product" as CFString) as? String == "PICO Smartype",
                  property("MaxInputReportSize" as CFString) as? Int == 7,
                  let identity = property("PhysicalDeviceUniqueID" as CFString) as? String, !identity.isEmpty,
                  IORegistryEntryGetRegistryEntryID(service, &id) == kIOReturnSuccess else { continue }
            result.append(Self(id: id, physicalID: identity))
        }
        return result
    }
}
