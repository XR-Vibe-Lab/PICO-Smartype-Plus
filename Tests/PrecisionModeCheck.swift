import AppKit
import IOKit.hid

// Run with PICO Smartype+ fully exited, first on a fresh connection, then
// after --observe-only and again after a normal full-mode session. No writes,
// no keyboard/touch access and no event injection. Use only the PICO to test.
private final class NativeInput {
    var moved = false, pressed = false, released = false, scrolled = false
    var complete: Bool { moved && pressed && released && scrolled }

    func accept(_ bytes: UnsafeBufferPointer<UInt8>) {
        // PICO mouse report 2: buttons, dx, dy, wheel, horizontal pan (16 bits).
        let start = bytes.count == 7 && bytes[0] == 2 ? 1 : 0
        guard bytes.count - start == 6 else { return }
        if bytes[start] & 1 != 0 { pressed = true } else if pressed { released = true }
        if bytes[start+1] != 0 || bytes[start+2] != 0 { moved = true }
        if bytes[start+3] != 0 || bytes[start+4] != 0 || bytes[start+5] != 0 { scrolled = true }
    }
}

@main
enum PrecisionModeCheck {
    static func main() {
        if CommandLine.arguments.contains("--self-test") {
            let sample = NativeInput()
            for report: [UInt8] in [[3,1,1,1,1,1,1], [2,0], [2,0,0,0,0,0,0]] {
                report.withUnsafeBufferPointer(sample.accept)
            }
            precondition(!sample.moved && !sample.pressed && !sample.scrolled)
            for report: [UInt8] in [[2,0,4,0,0,0,0], [1,0,0,0,0,0], [2,0,0,0,255,0,0]] {
                report.withUnsafeBufferPointer(sample.accept)
            }
            precondition(sample.complete)
            print("PASS: PICO report 2 parser only, no hardware exercised")
            return
        }
        func appRunning() -> Bool {
            !NSRunningApplication.runningApplications(withBundleIdentifier: "com.ryanzhao.smartypegestures").isEmpty
        }
        guard !appRunning() else { print("SKIP: quit PICO Smartype+ first"); exit(2) }
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, 0)
        let match: [String: Any] = ["Product":"PICO Smartype", "VendorID":0x1915, "ProductID":0xeeee,
                                    "PrimaryUsagePage":1, "PrimaryUsage":2, "MaxInputReportSize":7]
        IOHIDManagerSetDeviceMatching(manager, match as CFDictionary)
        guard let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>,
              devices.count == 1, let mouse = devices.first else {
            print("SKIP: need exactly one connected PICO Smartype mouse endpoint")
            exit(2)
        }
        let status = IOHIDDeviceOpen(mouse, 0)
        guard status == kIOReturnSuccess else {
            print(String(format: "SKIP: cannot observe PICO mouse (0x%08X)", UInt32(bitPattern: status)))
            exit(2)
        }
        let native = NativeInput()
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 7)
        IOHIDDeviceRegisterInputReportCallback(mouse, buffer, 7, { context, result, _, type, id, data, count in
            guard let context, result == kIOReturnSuccess, type == kIOHIDReportTypeInput,
                  id == 2, (6...7).contains(count) else { return }
            Unmanaged<NativeInput>.fromOpaque(context).takeUnretainedValue()
                .accept(UnsafeBufferPointer(start: data, count: count))
        }, Unmanaged.passUnretained(native).toOpaque())
        IOHIDDeviceScheduleWithRunLoop(mouse, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        func counts() -> [UInt32] {
            [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp, .scrollWheel].map {
                CGEventSource.counterForEventType(.hidSystemState, eventType: $0)
            }
        }
        let before = counts()
        print("请只使用 PICO 触控板移动指针、按下并松开左键、双指滚动。限时 20 秒。")
        fflush(stdout)
        let deadline = Date().addingTimeInterval(20)
        var system = [Bool]()
        repeat {
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            system = zip(before, counts()).map { $0 != $1 }
        } while Date() < deadline && !(native.complete && system.allSatisfy({ $0 })) && !appRunning()
        IOHIDDeviceUnscheduleFromRunLoop(mouse, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDDeviceClose(mouse, 0)
        buffer.deallocate()
        print("move, down, up, scroll | PICO:", [native.moved,native.pressed,native.released,native.scrolled],
              "| macOS:", system)
        guard !appRunning(), native.complete, system.allSatisfy({ $0 }) else {
            print("INCOMPLETE: native input not verified"); exit(1)
        }
        print("PASS: observed PICO mouse reports and corresponding system event types while App was closed")
    }
}
