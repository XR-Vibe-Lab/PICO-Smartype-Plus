import Foundation
import IOKit.hid

final class SmartypeReader {
    enum Status: Equatable {
        case waiting, connected, unavailable(IOReturn)
    }

    var onFrame: ((TouchFrame) -> Void)?
    var onStatus: ((Status) -> Void)?
    var onReleaseFailure: ((Error) -> Void)?
    var isFullMode: Bool { mouse.isHeld }
    private(set) var selectedServiceID: UInt64?
    private(set) var pendingHandback: SmartypeConnection?
    private(set) var status = Status.waiting {
        didSet {
            if oldValue != status { onStatus?(status) }
        }
    }

    private let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    private let reportBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 20)
    private var device: IOHIDDevice?
    private var mouse = MouseLease<IOHIDDevice>(
        open: { IOHIDDeviceOpen($0, IOOptionBits(kIOHIDOptionsTypeSeizeDevice)) },
        close: { IOHIDDeviceClose($0, IOOptionBits(kIOHIDOptionsTypeSeizeDevice)) }
    )
    private var started = false

    func start() {
        guard !started else { return }
        started = true
        let matching: [String: Any] = [
            "Product": "PICO Smartype",
            "VendorID": 0x1915,
            "ProductID": 0xeeee,
            "PrimaryUsagePage": 1,
            "PrimaryUsage": 6
        ]
        IOHIDManagerSetDeviceMatching(manager, matching as CFDictionary)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, result, _, candidate in
            guard let context, result == kIOReturnSuccess else { return }
            let reader = Unmanaged<SmartypeReader>.fromOpaque(context).takeUnretainedValue()
            guard reader.started else { return }
            if let currentID = reader.selectedServiceID,
               let addedID = SmartypeReader.serviceID(for: candidate), addedID > currentID,
               IOHIDDeviceConformsTo(candidate, 0x0d, 0x05) {
                _ = reader.attach(candidate, serviceID: addedID)
            } else {
                reader.retry()
            }
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, _, _, removed in
            guard let context else { return }
            let reader = Unmanaged<SmartypeReader>.fromOpaque(context).takeUnretainedValue()
            guard reader.started else { return }
            if let current = reader.device, CFEqual(current, removed) {
                guard reader.detach() else { return }
            }
            reader.retry()
        }, context)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        retry()
    }

    func setFullMode(_ enabled: Bool) throws {
        guard enabled else { return try mouse.release() }
        guard !mouse.isHeld else { return }
        guard let device,
              let identity = IOHIDDeviceGetProperty(device, "PhysicalDeviceUniqueID" as CFString) as? String,
              let target = SmartypeConnection.connected().filter({ $0.physicalID == identity }).max(by: { $0.id < $1.id })
        else { throw MouseInterfaceError.notFound }

        let service = IOServiceGetMatchingService(kIOMainPortDefault, IORegistryEntryIDMatching(target.id))
        guard service != 0 else { throw MouseInterfaceError.notFound }
        defer { IOObjectRelease(service) }
        guard let endpoint = IOHIDDeviceCreate(kCFAllocatorDefault, service) else {
            throw MouseInterfaceError.notFound
        }
        try mouse.acquire(endpoint)

        // GET_FEATURE(8) is a mode switch on Smartype, even with input mode 2.
        // Never send it while discovering devices, observing, or after a failed seize.
        pendingHandback = target
        var capability = [UInt8](repeating: 0, count: 3)
        var length = capability.count
        let result = IOHIDDeviceGetReport(device, kIOHIDReportTypeFeature, 8, &capability, &length)
        let valid = (length == 3 && capability[0] == 8 && capability[1] == 4)
            || (length == 2 && capability[0] == 4)
        guard result == kIOReturnSuccess, valid else {
            try mouse.release()
            throw MouseInterfaceError.cannotStartTouch(result == kIOReturnSuccess ? kIOReturnBadArgument : result)
        }
    }

    func retry() {
        guard started, device == nil else { return }
        let matched = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> ?? []
        let candidates = matched.compactMap { candidate -> (id: UInt64, device: IOHIDDevice)? in
            guard IOHIDDeviceConformsTo(candidate, 0x0d, 0x05),
                  let id = Self.serviceID(for: candidate) else { return nil }
            return (id, candidate)
        }.sorted { $0.id > $1.id }

        var firstFailure: IOReturn?
        for candidate in candidates {
            let result = attach(candidate.device, serviceID: candidate.id)
            if result == kIOReturnSuccess { return }
            if firstFailure == nil { firstFailure = result }
        }
        status = firstFailure.map(Status.unavailable) ?? .waiting
    }

    private static func serviceID(for device: IOHIDDevice) -> UInt64? {
        var id: UInt64 = 0
        let service = IOHIDDeviceGetService(device)
        guard service != 0, IORegistryEntryGetRegistryEntryID(service, &id) == kIOReturnSuccess else {
            return nil
        }
        return id
    }

    private func attach(_ candidate: IOHIDDevice, serviceID: UInt64) -> IOReturn {
        let options = IOOptionBits(kIOHIDOptionsTypeNone)
        let openResult = IOHIDDeviceOpen(candidate, options)
        guard openResult == kIOReturnSuccess else { return openResult }

        guard detach() else {
            IOHIDDeviceClose(candidate, options)
            return kIOReturnBusy
        }
        device = candidate
        selectedServiceID = serviceID
        IOHIDDeviceRegisterInputReportCallback(
            candidate, reportBuffer, 20, { context, result, _, type, id, bytes, count in
                guard let context, result == kIOReturnSuccess, type == kIOHIDReportTypeInput,
                      id == TouchFrame.reportID
                else { return }
                let reader = Unmanaged<SmartypeReader>.fromOpaque(context).takeUnretainedValue()
                reader.receiveReport(id: id, bytes: bytes, count: count)
            }, Unmanaged.passUnretained(self).toOpaque()
        )
        IOHIDDeviceScheduleWithRunLoop(candidate, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        status = .connected
        return kIOReturnSuccess
    }

    private func receiveReport(id: UInt32, bytes: UnsafeMutablePointer<UInt8>, count: Int) {
        guard (19...20).contains(count),
              let frame = TouchFrame.decode(id: id, bytes: UnsafeBufferPointer(start: bytes, count: count))
        else { return }
        onFrame?(frame)
    }

    private func detach() -> Bool {
        do {
            try mouse.release()
            if let device {
                let result = IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
                guard hidLinkClosed(result) else { throw MouseInterfaceError.cannotCloseTouch(result) }
                IOHIDDeviceUnscheduleFromRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
                self.device = nil
                selectedServiceID = nil
            }
            status = .waiting
            return true
        } catch {
            onReleaseFailure?(error)
            return false
        }
    }

    @discardableResult
    func stop() -> Bool {
        guard started else { return true }
        guard detach() else { return false }
        started = false
        IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        return true
    }

    deinit {
        if !stop() {
            if let device {
                IOHIDDeviceUnscheduleFromRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            }
            IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        }
        reportBuffer.deallocate()
    }
}
