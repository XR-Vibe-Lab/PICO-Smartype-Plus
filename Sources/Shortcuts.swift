import AppKit
import Carbon.HIToolbox

struct KeyboardShortcut: Codable, Equatable {
    let keyCode: CGKeyCode
    let rawFlags: UInt64

    init(keyCode: CGKeyCode, flags: CGEventFlags) {
        self.keyCode = keyCode
        rawFlags = flags.rawValue
    }

    private var flags: CGEventFlags { CGEventFlags(rawValue: rawFlags) }

    func makeEvents() -> (down: CGEvent, up: CGEvent)? {
        let source = CGEventSource(stateID: .privateState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
        else { return nil }
        down.flags = flags
        up.flags = flags
        return (down, up)
    }

    @discardableResult
    func post() -> Bool {
        guard CGPreflightPostEventAccess(), let events = makeEvents() else { return false }
        events.down.post(tap: .cghidEventTap)
        events.up.post(tap: .cghidEventTap)
        return true
    }
}

enum GestureAction: String, CaseIterable, Codable {
    case nextSpace, previousSpace, missionControl, appExpose, showDesktop, applications, disabled, custom

    var title: String {
        switch self {
        case .nextSpace: return "下一个桌面空间"
        case .previousSpace: return "上一个桌面空间"
        case .missionControl: return "调度中心"
        case .appExpose: return "当前 App 的窗口概览"
        case .showDesktop: return "显示桌面"
        case .applications: return "打开应用列表"
        case .disabled: return "关闭此手势"
        case .custom: return "自定义快捷键"
        }
    }

    var shortcut: KeyboardShortcut? {
        let arrowFlags: CGEventFlags = [.maskControl, .maskSecondaryFn, .maskNumericPad]
        switch self {
        case .nextSpace: return KeyboardShortcut(keyCode: CGKeyCode(kVK_RightArrow), flags: arrowFlags)
        case .previousSpace: return KeyboardShortcut(keyCode: CGKeyCode(kVK_LeftArrow), flags: arrowFlags)
        case .missionControl: return KeyboardShortcut(keyCode: CGKeyCode(kVK_UpArrow), flags: arrowFlags)
        case .appExpose: return KeyboardShortcut(keyCode: CGKeyCode(kVK_DownArrow), flags: arrowFlags)
        case .showDesktop: return KeyboardShortcut(keyCode: CGKeyCode(kVK_F11), flags: [.maskSecondaryFn])
        case .applications, .disabled, .custom: return nil
        }
    }
}

struct GestureBinding: Codable, Equatable {
    let action: GestureAction
    var recorded: KeyboardShortcut?
    var shortcut: KeyboardShortcut? { action == .custom ? recorded : action.shortcut }

    static func defaultBinding(for direction: Direction) -> GestureBinding {
        switch direction {
        case .left: return GestureBinding(action: .nextSpace)
        case .right: return GestureBinding(action: .previousSpace)
        case .up: return GestureBinding(action: .missionControl)
        case .down: return GestureBinding(action: .appExpose)
        }
    }
}

extension Direction {
    var title: String {
        switch self {
        case .left: return "四指左滑"
        case .right: return "四指右滑"
        case .up: return "四指上滑"
        case .down: return "四指下滑"
        }
    }
}

enum GestureTrigger: Hashable {
    case swipe(Int, Direction)
    case pinch(PinchDirection)

    var key: String {
        switch self {
        case .swipe(4, let direction): return direction.rawValue
        case .swipe(let count, let direction): return "\(count).\(direction.rawValue)"
        case .pinch(let direction): return "pinch.\(direction.rawValue)"
        }
    }

    var title: String {
        switch self {
        case .swipe(4, let direction): return direction.title
        case .swipe(_, let direction): return "三" + direction.title.dropFirst()
        case .pinch(let direction): return direction.title
        }
    }

    var defaultBinding: GestureBinding {
        switch self {
        case .swipe(_, let direction): return .defaultBinding(for: direction)
        case .pinch(.inward): return GestureBinding(action: .applications)
        case .pinch(.outward): return GestureBinding(action: .showDesktop)
        }
    }
}

extension GestureBinding {
    func perform() -> Bool {
        if action == .applications {
            for name in ["Apps.app", "Launchpad.app"] {
                let url = URL(fileURLWithPath: "/System/Applications").appendingPathComponent(name)
                if FileManager.default.fileExists(atPath: url.path) {
                    return NSWorkspace.shared.open(url)
                }
            }
            return false
        }
        return shortcut?.post() ?? false
    }
}
