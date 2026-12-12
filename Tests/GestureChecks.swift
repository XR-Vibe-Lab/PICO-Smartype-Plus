import Foundation

@main
enum GestureChecks {
    static func main() {
        let payload: [UInt8] = [
            0b00000111, 0x1c, 0xcc, 0x85,
            0b00001011, 0x96, 0x00, 0x19,
            0b00001110, 0x00, 0x00, 0x00,
            0b00010001, 0x00, 0x00, 0x00,
            0x34, 0x12, 0x84
        ]
        let expected = TouchFrame(
            contacts: [Touch(id: 1, x: 3100, y: 2140), Touch(id: 2, x: 150, y: 400)],
            scanTime: 0x1234, clicked: true, untrackedTip: true
        )
        check(TouchFrame.decode(id: 6, bytes: payload) == expected, "decode naked report")
        check(TouchFrame.decode(id: 6, bytes: [6] + payload) == expected, "decode prefixed report")
        check(TouchFrame.decode(id: 1, bytes: payload) == nil, "discard keyboard data")
        check(TouchFrame.decode(id: 6, bytes: [1] + payload) == nil, "discard wrong prefix")
        check(TouchFrame.decode(id: 6, bytes: Array(payload.dropLast())) == nil, "discard short report")

        var invalid = payload
        invalid[18] = 5
        check(TouchFrame.decode(id: 6, bytes: invalid) == nil, "discard too many contacts")
        invalid = payload
        invalid[4] = payload[0]
        check(TouchFrame.decode(id: 6, bytes: invalid) == nil, "discard duplicate contact IDs")

        for (direction, dx, dy) in [
            (Direction.left, -350, 0), (.right, 350, 0),
            (.up, 0, -350), (.down, 0, 350)
        ] {
            var swipe = FourFingerSwipe()
            check(swipe.handle(frame(4), at: 1) == nil, "start of four finger swipe")
            check(swipe.handle(frame(4, dx: dx, dy: dy), at: 1.1) == direction, "swipe \(direction)")
            check(swipe.handle(frame(4, dx: dx * 2, dy: dy * 2), at: 1.2) == nil, "one action")
            check(swipe.handle(frame(3), at: 1.3) == nil, "release to three")
            check(swipe.handle(frame(4), at: 1.4) == nil, "recontact")
            check(swipe.handle(frame(4, dx: dx, dy: dy), at: 1.5) == nil, "no rearm before full release")
            _ = swipe.handle(frame(0), at: 1.6)
            _ = swipe.handle(frame(4), at: 1.7)
            check(swipe.handle(frame(4, dx: dx, dy: dy), at: 1.8) == direction, "rearm on release")
        }

        var basic = FourFingerSwipe()
        _ = basic.handle(frame(1), at: 1)
        check(basic.handle(frame(1, dx: 500), at: 1.1) == nil, "ordinary move")
        check(basic.handle(frame(2, dx: 600), at: 1.2) == nil, "ordinary scroll")
        check(basic.handle(frame(3, dx: 700), at: 1.3) == nil, "three fingers")
        check(basic.handle(frame(4, dx: 700), at: 1.4) == nil, "anchor on fourth finger")
        check(basic.handle(frame(4, dx: 900), at: 1.5) == nil, "short move")
        check(basic.handle(frame(4, dx: 1050, dy: 350), at: 1.6) == nil, "diagonal")
        check(basic.handle(frame(4, dx: 1100), at: 1.7) == .right, "recognize axial motion")

        var interrupted = FourFingerSwipe()
        _ = interrupted.handle(frame(4), at: 1)
        check(interrupted.handle(frame(4, dx: 350, baseID: 1), at: 1.1) == nil, "reset on changed IDs")
        check(interrupted.handle(frame(4, dx: 700, baseID: 1), at: 1.8) == nil, "reset on report gap")
        check(interrupted.handle(frame(4, dx: 1050, clicked: true, baseID: 1), at: 1.9) == nil, "click cancels")
        check(interrupted.handle(frame(4, dx: 1400, baseID: 1), at: 2.0) == nil, "no swipe after click")
        interrupted.reset()
        _ = interrupted.handle(frame(4), at: 2.1)
        check(interrupted.handle(frame(4, dx: 350), at: 2.2) == .right, "reset clears session")
        var waking = FourFingerSwipe()
        waking.reset(waitForRelease: true)
        _ = waking.handle(frame(4), at: 3)
        check(waking.handle(frame(4, dx: 350), at: 3.1) == nil, "ignore remainder of paused gesture")
        _ = waking.handle(frame(0), at: 3.2)
        _ = waking.handle(frame(4), at: 3.3)
        check(waking.handle(frame(4, dx: 350), at: 3.4) == .right, "resume after release")
        print("PASS: HID report decoding and four-finger gesture checks (\(assertions) assertions)")
    }

    private static var assertions = 0

    private static func frame(
        _ count: Int, dx: Int = 0, dy: Int = 0, clicked: Bool = false, baseID: Int = 0
    ) -> TouchFrame {
        TouchFrame(
            contacts: (0..<count).map { Touch(id: baseID + $0, x: 1500 + $0 * 50 + dx, y: 1100 + dy) },
            scanTime: 0, clicked: clicked
        )
    }

    private static func check(_ condition: Bool, _ description: String) {
        guard condition else {
            FileHandle.standardError.write(Data("FAIL: \(description)\n".utf8))
            exit(1)
        }
        assertions += 1
    }
}
