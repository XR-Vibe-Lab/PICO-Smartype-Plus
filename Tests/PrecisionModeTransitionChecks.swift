import Foundation
import IOKit.hid

@main
enum PrecisionModeTransitionChecks {
    static func main() throws {
        var closes: [Int] = []
        var result = kIOReturnSuccess
        var lease = MouseLease<Int>(open: { id in id == 0 ? kIOReturnExclusiveAccess : kIOReturnSuccess },
                                    close: { id in closes.append(id); return result })
        try lease.release()
        do {
            try lease.acquire(0)
            fatalError("Rejected open must not create ownership")
        } catch { }
        try lease.release()
        precondition(!lease.isHeld && closes.isEmpty, "Passive and failed starts must not release anything")

        try lease.acquire(10)
        result = kIOReturnError
        do {
            try lease.release()
            fatalError("A failed close must reach the caller")
        } catch { }
        precondition(lease.isHeld && closes == [10], "Retain the failed handle for retry")
        result = kIOReturnSuccess
        try lease.release()
        try lease.release()
        precondition(!lease.isHeld && closes == [10, 10], "Retry the same handle only until success")
        for code in [kIOReturnOffline, kIOReturnNotOpen, kIOReturnNoDevice] {
            try lease.acquire(20)
            result = code
            try lease.release()
            precondition(!lease.isHeld)
        }
        precondition(closes == [10, 10, 20, 20, 20])
        print("PASS: passive, failed open, failed close, retry, repeated release and detached devices")
    }
}
