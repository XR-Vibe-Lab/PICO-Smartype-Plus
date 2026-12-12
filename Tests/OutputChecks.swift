import AppKit

@main
enum OutputChecks {
    static func main() {
        var events: [CGEvent] = []
        let output = TrackpadOutput(postEvent: { events.append($0) })
        output.apply(.move(.init(x: 8, y: 3)))
        output.apply(.press(.left, 1))
        output.apply(.move(.init(x: 10, y: 3)))
        output.apply(.release(.left))
        output.apply(.tap(.right, 2))
        precondition(events.map(\.type) == [
            .mouseMoved, .leftMouseDown, .leftMouseDragged, .leftMouseUp, .rightMouseDown, .rightMouseUp
        ])
        precondition(events.last?.getIntegerValueField(.mouseEventClickState) == 2)
        output.apply(.scroll(.init(x: 0.5, y: 2)))
        RunLoop.current.run(until: Date().addingTimeInterval(0.04))
        output.apply(.endScroll(momentum: true))
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        output.apply(.interruptMomentum)
        let wheel = events.filter { $0.type == .scrollWheel }
        precondition(wheel.contains { $0.getIntegerValueField(.scrollWheelEventScrollPhase) == 1 })
        precondition(wheel.contains { $0.getIntegerValueField(.scrollWheelEventScrollPhase) == 4 })
        precondition(wheel.contains { $0.getIntegerValueField(.scrollWheelEventMomentumPhase) == 1 })
        precondition(wheel.last?.getIntegerValueField(.scrollWheelEventMomentumPhase) == 3)
        precondition(wheel.allSatisfy { $0.getIntegerValueField(.scrollWheelEventIsContinuous) == 1 })
        output.stop()
        print("PASS: Core Graphics mouse, drag, right-click, phased scroll and interruptible momentum events")
    }
}
