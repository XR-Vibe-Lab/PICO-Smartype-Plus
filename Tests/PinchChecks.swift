import Foundation

@main
enum PinchChecks {
    static func main() {
        let square: [(Double, Double)] = [(15, 15), (35, 15), (35, 35), (15, 35)]
        func frame(scale: Double = 1, dx: Double = 0, dy: Double = 0, ids: [Int] = [0, 1, 2, 3]) -> TouchFrame {
            let points = zip(ids, square).map { id, point -> Touch in
                let x = 25.0 + (point.0 - 25.0) * scale + dx
                let y = 25.0 + (point.1 - 25.0) * scale + dy
                return Touch(id: id, x: Int(x * (3100.0 / 129.0)), y: Int(y * (2144.0 / 89.0)))
            }
            return TouchFrame(contacts: points, scanTime: 0, clicked: false)
        }
        func changed(_ frame: TouchFrame, x: Int, for contact: Int) -> TouchFrame {
            let contacts = frame.contacts.map {
                $0.id == contact ? Touch(id: contact, x: $0.x + x, y: $0.y) : $0
            }
            return TouchFrame(contacts: contacts, scanTime: 0, clicked: false)
        }
        func expect(_ result: MultiTouchGesture?, _ expected: MultiTouchGesture?, _ name: String) {
            guard result == expected else {
                FileHandle.standardError.write(Data("FAIL: \(name) was \(String(describing: result))\n".utf8))
                exit(1)
            }
        }
        let release = frame(ids: [])
        var gesture = FourFingerSwipe()
        _ = gesture.recognize(frame(), at: 1, allowPinch: true)
        expect(gesture.recognize(frame(scale: 0.85, dy: 3), at: 1.05, allowPinch: true),
               .pinch(.inward), "short grasp with hand drift")
        expect(gesture.recognize(frame(scale: 1.3), at: 1.09, allowPinch: true),
               nil, "one action until release")
        _ = gesture.recognize(release, at: 1.15, allowPinch: true)
        _ = gesture.recognize(frame(scale: 0.85), at: 1.2, allowPinch: true)
        expect(gesture.recognize(frame(), at: 1.26, allowPinch: true),
               .pinch(.outward), "short spread")

        _ = gesture.recognize(release, at: 2, allowPinch: true)
        _ = gesture.recognize(frame(), at: 2.1, allowPinch: true)
        _ = gesture.recognize(frame(scale: 0.94, ids: [0, 1, 2]), at: 2.14, allowPinch: true)
        expect(gesture.recognize(frame(scale: 0.82, ids: [0, 1, 2, 4]), at: 2.19, allowPinch: true),
               .pinch(.inward), "keep three shared tracks when the fourth ID changes")

        _ = gesture.recognize(release, at: 3, allowPinch: true)
        _ = gesture.recognize(frame(ids: [0, 1, 2]), at: 3.1, allowPinch: true)
        expect(gesture.recognize(frame(scale: 0.6, ids: [0, 1, 2]), at: 3.15, allowPinch: true),
               nil, "a session reporting only three contacts is still a three-finger gesture")

        _ = gesture.recognize(release, at: 4, allowPinch: true)
        _ = gesture.recognize(frame(), at: 4.1, allowPinch: true)
        expect(gesture.recognize(changed(frame(ids: [0, 1, 2, 4]), x: 475, for: 4),
                                 at: 4.15, allowPinch: true),
               nil, "replacing a finger without moving the others does not pinch")
        expect(gesture.recognize(frame(ids: [0, 1, 2, 4]), at: 4.22, allowPinch: true),
               nil, "replacement finger settling alone does not swipe")

        for (direction, x, y) in [(Direction.left, -14.0, 0.0), (.right, 14, 0), (.up, 0, -14), (.down, 0, 14)] {
            _ = gesture.recognize(release, at: 5, allowPinch: true)
            _ = gesture.recognize(frame(), at: 5.1, allowPinch: true)
            expect(gesture.recognize(frame(scale: 0.95, dx: x, dy: y), at: 5.2, allowPinch: true),
                   .swipe(direction), "four-finger swipe \(direction) with natural shape drift")
        }
        print("PASS: short grasp and spread, reported-contact changes, and four-direction swipe protection")
    }
}
