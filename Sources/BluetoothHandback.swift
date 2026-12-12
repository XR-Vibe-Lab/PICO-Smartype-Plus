import AppKit
import ApplicationServices

// Only used on a deliberate quit. IOBluetoothDevice.closeConnection() returned
// success without changing this BLE keyboard's HID services on macOS 26.
enum BluetoothHandback {
    private static let settingsID = "com.apple.systempreferences"
    private static let pane = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings")!

    static func restore(_ original: SmartypeConnection, completion: @escaping (Bool) -> Void) {
        let devices = SmartypeConnection.connected()
        if original.isRestored(devices) { completion(true); return }
        guard original.needsCycle(devices), AXIsProcessTrusted() else { completion(false); return }
        let settingsWasVisible = settingsWindow() != nil
        guard NSWorkspace.shared.open(pane) else { completion(false); return }

        DispatchQueue.global(qos: .userInitiated).async {
            let restored = cycle(original)
            RunLoop.main.perform(inModes: [.common]) {
                if restored, !settingsWasVisible, let window = bluetoothWindow(),
                   let button = attribute(window, kAXCloseButtonAttribute) {
                    AXUIElementPerformAction(button as! AXUIElement, kAXPressAction as CFString)
                }
                completion(restored)
            }
        }
    }

    private static func cycle(_ original: SmartypeConnection) -> Bool {
        guard wait(5, until: { deviceRow() != nil }),
              original.needsCycle(SmartypeConnection.connected()),
              press(["断开连接", "Disconnect"], onlyIf: { original.needsCycle(SmartypeConnection.connected()) })
        else { return original.isRestored(SmartypeConnection.connected()) }

        // The Smartype normally reconnects itself. Never click Disconnect twice.
        if wait(5, until: { original.isRestored(SmartypeConnection.connected()) }) { return true }
        if SmartypeConnection.connected().isEmpty {
            _ = press(["连接", "Connect"], onlyIf: { SmartypeConnection.connected().isEmpty })
        }
        return wait(5, until: { original.isRestored(SmartypeConnection.connected()) })
    }

    private static func wait(_ seconds: TimeInterval, until done: () -> Bool) -> Bool {
        let deadline = ProcessInfo.processInfo.systemUptime + seconds
        repeat {
            if done() { return true }
            Thread.sleep(forTimeInterval: 0.15)
        } while ProcessInfo.processInfo.systemUptime < deadline
        return false
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    private static func children(_ element: AXUIElement) -> [AXUIElement] {
        attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }

    private static func descendants(_ element: AXUIElement, depth: Int = 14) -> [AXUIElement] {
        guard depth > 0 else { return [] }
        return [element] + children(element).flatMap { descendants($0, depth: depth - 1) }
    }

    private static func settingsWindow() -> AXUIElement? {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: settingsID).first
        else { return nil }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.5)
        return (attribute(root, kAXWindowsAttribute) as? [AXUIElement])?.first
    }

    private static func bluetoothWindow() -> AXUIElement? {
        guard let window = settingsWindow(),
              let title = attribute(window, kAXTitleAttribute) as? String,
              ["蓝牙", "Bluetooth"].contains(title) else { return nil }
        return window
    }

    private static func deviceRow() -> AXUIElement? {
        guard let window = bluetoothWindow() else { return nil }
        let rows = descendants(window).filter {
            attribute($0, kAXRoleAttribute) as? String == kAXStaticTextRole &&
                attribute($0, kAXValueAttribute) as? String == "PICO Smartype"
        }
        return rows.count == 1 ? rows.first : nil
    }

    private static func press(_ titles: [String], onlyIf ready: () -> Bool) -> Bool {
        guard let window = bluetoothWindow(), let row = deviceRow(),
              !descendants(window).contains(where: { attribute($0, kAXRoleAttribute) as? String == kAXMenuRole })
        else { return false }
        AXUIElementSetMessagingTimeout(row, 0.25)
        // AXShowMenu can time out while the contextual menu is tracking.
        _ = AXUIElementPerformAction(row, kAXShowMenuAction as CFString)
        var menu: AXUIElement?
        guard wait(1, until: {
            let menus = descendants(window).filter { attribute($0, kAXRoleAttribute) as? String == kAXMenuRole }
            menu = menus.count == 1 ? menus.first : nil
            return menu != nil
        }), let menu else { return false }
        let items = children(menu).filter {
            attribute($0, kAXRoleAttribute) as? String == kAXMenuItemRole &&
            titles.contains(attribute($0, kAXTitleAttribute) as? String ?? "")
        }
        guard items.count == 1, ready(), bluetoothWindow() != nil,
              AXUIElementPerformAction(items[0], kAXPressAction as CFString) == .success else {
            AXUIElementPerformAction(menu, kAXCancelAction as CFString)
            return false
        }
        return true
    }
}
