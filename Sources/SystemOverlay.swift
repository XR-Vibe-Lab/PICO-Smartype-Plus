import AppKit
import Carbon.HIToolbox

enum SystemOverlay {
    static func current() -> OverlaySnapshot? {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let windows = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]]
        else { return nil }

        let spotlight = processIDs(for: "com.apple.Spotlight").union(processIDs(for: "com.apple.apps.launcher"))
        let dock = processIDs(for: "com.apple.dock")
        let displayCount = max(1, NSScreen.screens.count)
        var activePanel = false
        var dockBackdropCount = 0
        var dockForegroundCount = 0
        for window in windows {
            guard let owner = window[kCGWindowOwnerPID as String] as? pid_t,
                  spotlight.contains(owner) || dock.contains(owner),
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let rectangle = CGRect(dictionaryRepresentation: bounds),
                  (window[kCGWindowAlpha as String] as? Double ?? 1) > 0.08
            else { continue }
            if spotlight.contains(owner), rectangle.width >= 240, rectangle.height >= 32 {
                activePanel = true
            } else if dock.contains(owner), rectangle.width >= 500, rectangle.height >= 350 {
                let layer = window[kCGWindowLayer as String] as? Int
                if layer == 18 { dockBackdropCount += 1 }
                if layer == 20 { dockForegroundCount += 1 }
            }
        }

        // Mission Control adds an extra foreground Dock surface. Show Desktop
        // and App Exposé share a backdrop, so the router also tracks its command.
        return OverlaySnapshot(applicationsVisible: activePanel,
                               desktopSurfaceVisible: dockBackdropCount > 0 && dockForegroundCount <= displayCount)
    }

    static func send(_ action: PinchNavigation.Action) -> Bool {
        switch action {
        case .openApplications:
            return GestureBinding(action: .applications).perform()
        case .closeApplications:
            return KeyboardShortcut(keyCode: CGKeyCode(kVK_Escape), flags: []).post()
        case .showDesktop, .restoreWindows:
            return GestureBinding(action: .showDesktop).perform()
        }
    }

    private static func processIDs(for bundleID: String) -> Set<pid_t> {
        Set(NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).map(\.processIdentifier))
    }
}
