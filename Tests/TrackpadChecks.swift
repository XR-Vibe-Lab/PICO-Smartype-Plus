import Foundation

@main
enum TrackpadChecks {
    static func main() {
        var checks = 0
        func expect(_ condition: @autoclosure () -> Bool, _ name: String) {
            guard condition() else { fatalError(name) }
            checks += 1
        }
        func f(_ count: Int, _ dx: Int = 0, _ dy: Int = 0, click: Bool = false) -> TouchFrame {
            TouchFrame(contacts: (0..<count).map { Touch(id: $0, x: 900 + 100 * $0 + dx, y: 800 + dy) },
                       scanTime: 0, clicked: click)
        }
        var engine = TrackpadEngine()
        expect(!engine.tapToClick, "tap-to-click defaults to off")
        engine.tapToClick = true
        _ = engine.handle(f(1), at: 1)
        expect(engine.handle(f(1, 36, 18), at: 1.03).contains { if case .move = $0 { return true }; return false }, "one finger moves")
        expect(engine.handle(f(0), at: 1.05).contains(.tap(.left, 1)), "one-finger tap")
        _ = engine.handle(f(1), at: 1.11)
        expect(engine.handle(f(0), at: 1.15).contains(.tap(.left, 2)), "double tap")
        _ = engine.handle(f(1), at: 1.22)
        expect(engine.handle(f(0), at: 1.26).contains(.tap(.left, 3)), "triple tap")
        _ = engine.handle(f(1), at: 2)
        expect(engine.handle(f(1, click: true), at: 2.02).contains(.press(.left, 1)), "physical left")
        expect(engine.handle(f(1, 100, click: true), at: 2.07).contains { if case .move = $0 { return true }; return false }, "physical drag")
        expect(engine.handle(f(0), at: 2.1).contains(.release(.left)), "drag release")
        _ = engine.handle(f(2), at: 3)
        expect(engine.handle(f(0), at: 3.1).contains(.tap(.right, 1)), "two-finger tap")
        _ = engine.handle(f(2), at: 4)
        expect(engine.handle(f(2, click: true), at: 4.01).contains(.press(.right, 1)), "two-finger press")
        expect(engine.handle(f(0), at: 4.08).contains(.release(.right)), "secondary release")
        _ = engine.handle(f(2), at: 5)
        let scroll = engine.handle(f(2, 60, 125), at: 5.03)
        expect(scroll.contains { if case .scroll = $0 { return true }; return false }, "two-finger scroll")
        expect(!engine.handle(f(1, 150, 225), at: 5.05).contains { if case .move = $0 { return true }; return false }, "no pointer drift from two to one")
        expect(engine.handle(f(0), at: 5.065).contains(.endScroll(momentum: true)), "inertia on lift")
        expect(engine.handle(f(1), at: 5.08).contains(.interruptMomentum), "touch cancels inertia")
        _ = engine.handle(f(0), at: 5.09)

        engine.tapToClick = false
        _ = engine.handle(f(1), at: 6)
        expect(!engine.handle(f(0), at: 6.1).contains { if case .tap = $0 { return true }; return false }, "tap preference")
        _ = engine.handle(f(3), at: 7)
        expect(!engine.handle(f(3, 280), at: 7.03).contains(.swipe(3, .right)), "allow fourth finger to land")
        expect(engine.handle(f(3, 330), at: 7.11).contains(.swipe(3, .right)), "three finger swipe")
        _ = engine.handle(f(0), at: 7.13)
        _ = engine.handle(f(3), at: 8)
        _ = engine.handle(f(4), at: 8.03)
        expect(engine.handle(f(4, 0, -310), at: 8.1).contains(.swipe(4, .up)), "four finger swipe")
        expect(!engine.handle(f(3, 400), at: 8.15).contains(.swipe(3, .right)), "no three-finger action on four-finger release")
        _ = engine.handle(f(0), at: 8.2)
        _ = engine.handle(f(3), at: 9)
        let threeMovement = engine.handle(f(3, 90), at: 9.12)
        expect(threeMovement.isEmpty, "three-finger movement below the swipe threshold does not start dragging")
        _ = engine.handle(f(0), at: 9.14)
        _ = engine.handle(f(1, click: true), at: 9.2)
        expect(engine.cancel().contains(.release(.left)), "cancel releases a physically pressed button")
        func radial(_ halfWidth: Int) -> TouchFrame {
            TouchFrame(contacts: [(1, 1), (1, -1), (-1, -1), (-1, 1)].enumerated().map { index, axis in
                Touch(id: index, x: 1300 + axis.0 * halfWidth, y: 1000 + axis.1 * halfWidth)
            }, scanTime: 0, clicked: false)
        }
        _ = engine.handle(radial(310), at: 10)
        expect(engine.handle(radial(160), at: 10.08).contains(.pinch(.inward)), "four point grasp")
        expect(engine.handle(radial(330), at: 10.14).isEmpty, "one action per grasp session")
        _ = engine.handle(f(0), at: 10.19)
        _ = engine.handle(radial(160), at: 11)
        expect(engine.handle(radial(310), at: 11.08).contains(.pinch(.outward)), "four point spread")
        print("PASS: full trackpad engine (\(checks) assertions)")
    }
}
