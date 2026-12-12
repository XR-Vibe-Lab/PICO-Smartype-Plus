import CoreGraphics
import Foundation

@main
enum ShortcutChecks {
    static func main() throws {
        let left = GestureBinding.defaultBinding(for: .left)
        precondition(left.action == .nextSpace)
        let up = GestureBinding.defaultBinding(for: .up)
        let mission = up.shortcut!
        precondition(mission.keyCode == 126)
        let pair = mission.makeEvents()!
        precondition(pair.down.type == .keyDown && pair.up.type == .keyUp)
        precondition(pair.down.flags.contains(.maskControl))
        precondition(pair.down.flags.contains(.maskNumericPad))
        precondition(pair.up.getIntegerValueField(.keyboardEventKeycode) == 126)
        precondition(GestureBinding(action: .disabled).shortcut == nil)

        let shortcut = KeyboardShortcut(keyCode: 2, flags: [.maskCommand, .maskShift])
        let custom = GestureBinding(action: .custom, recorded: shortcut)
        let encoded = try JSONEncoder().encode(custom)
        let decoded = try JSONDecoder().decode(GestureBinding.self, from: encoded)
        precondition(decoded == custom && decoded.shortcut == shortcut)
        print("PASS: default bindings, keyboard event pairs and custom shortcut round trip")
    }
}
