import AppKit

final class TrackpadOutput {
    var sensitivity = 1.0
    var scrollSpeed = 1.0
    var naturalScroll = true

    private let source = CGEventSource(stateID: .privateState)
    private let postEvent: (CGEvent) -> Void
    private var pointer: CGPoint?
    private var lastMove: TimeInterval = 0
    private var displays: [CGRect] = []
    private var pendingMove = TrackpadVector()
    private var pendingScroll = TrackpadVector()
    private var wheelRemainder = TrackpadVector()
    private var held: (button: TrackpadButton, count: Int)?
    private var scrolling = false
    private var wheelStarted = false
    private var velocity = TrackpadVector()
    private var lastScrollSample: TimeInterval?
    private var momentumStart: TimeInterval?
    private var momentumStarted = false
    private var timer: Timer?
    private var previousTick: TimeInterval = 0

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    init(postEvent: @escaping (CGEvent) -> Void = { $0.post(tap: .cghidEventTap) }) {
        self.postEvent = postEvent
        refreshDisplays()
    }

    func refreshDisplays() {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else {
            displays = []
            return
        }
        var ids = Array(repeating: CGDirectDisplayID(), count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return }
        displays = ids.prefix(Int(count)).map(CGDisplayBounds)
    }

    func apply(_ command: TrackpadCommand) {
        switch command {
        case .move(let vector):
            if pendingMove.length == 0, now - lastMove > 0.12 { updatePointer() }
            pendingMove = pendingMove + vector * sensitivity
            startTimer()
        case .tap(let button, let count):
            click(button, down: true, count: count)
            click(button, down: false, count: count)
        case .press(let button, let count):
            click(button, down: true, count: count)
        case .release(let button):
            click(button, down: false, count: held?.count ?? 1)
        case .scroll(let vector):
            let delta = vector * (13 * scrollSpeed * (naturalScroll ? 1 : -1))
            let time = now
            if let last = lastScrollSample, time - last < 0.15 {
                let measured = delta * (1 / max(0.008, time - last))
                velocity = velocity * 0.55 + measured * 0.45
            } else {
                velocity = delta * (1 / 0.03)
            }
            lastScrollSample = time
            pendingScroll = pendingScroll + delta
            scrolling = true
            startTimer()
        case .endScroll(let momentum):
            finishScroll(momentum: momentum)
        case .interruptMomentum:
            stopMomentum()
            if held == nil && pendingMove.length == 0 { updatePointer() }
        case .swipe, .pinch:
            break
        }
    }

    func stop() {
        if let held { click(held.button, down: false, count: held.count) }
        pendingMove = .init()
        finishScroll(momentum: false)
        stopMomentum()
        timer?.invalidate()
        timer = nil
        pointer = nil
    }

    private func click(_ button: TrackpadButton, down: Bool, count: Int) {
        flushMove()
        if pointer == nil || (held == nil && now - lastMove > 0.12) { updatePointer() }
        guard let pointer else { return }
        let type: CGEventType
        if button == .left {
            type = down ? .leftMouseDown : .leftMouseUp
        } else {
            type = down ? .rightMouseDown : .rightMouseUp
        }
        postMouse(at: pointer, type: type, button: button, count: count)
        held = down ? (button, count) : nil
    }

    private func updatePointer() {
        pointer = CGEvent(source: nil)?.location
    }

    private func startTimer() {
        guard timer == nil else { return }
        previousTick = now
        let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] _ in self?.tick() }
        timer.tolerance = 0.001
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func tick() {
        let time = now
        let dt = max(0.001, min(0.033, time - previousTick))
        previousTick = time
        // Distribute each input frame over the following display ticks.
        let fraction = 1 - exp(-78 * dt)
        let move = extract(from: &pendingMove, amount: fraction)
        if move.length > 0 { emitMove(move) }
        let scroll = extract(from: &pendingScroll, amount: fraction)
        if scroll.length > 0 { emitScroll(scroll) }
        if let momentumStart {
            let delta = velocity * dt
            let phase: Int64 = momentumStarted ? 2 : 1
            if postWheel(delta, scrollPhase: 0, momentumPhase: phase) {
                momentumStarted = true
            }
            velocity = velocity * exp(-7.5 * dt)
            if time - momentumStart >= 1.1 || velocity.length < 22 { stopMomentum() }
        }
        if pendingMove.length == 0, pendingScroll.length == 0, momentumStart == nil {
            timer?.invalidate()
            timer = nil
        }
    }

    private func extract(from pending: inout TrackpadVector, amount: Double) -> TrackpadVector {
        let piece = pending.length < 0.35 ? pending : pending * amount
        pending = pending - piece
        return piece
    }

    private func flushMove() {
        if pendingMove.length > 0 {
            emitMove(pendingMove)
            pendingMove = .init()
        }
    }

    private func emitMove(_ vector: TrackpadVector) {
        if pointer == nil { updatePointer() }
        guard let pointer else { return }
        let next = clamp(CGPoint(x: pointer.x + vector.x, y: pointer.y + vector.y))
        let button = held?.button ?? .left
        let type: CGEventType = held == nil ? .mouseMoved : (button == .left ? .leftMouseDragged : .rightMouseDragged)
        postMouse(at: next, type: type, button: button, count: held?.count ?? 0)
        self.pointer = next
        lastMove = now
    }

    private func clamp(_ target: CGPoint) -> CGPoint {
        if displays.isEmpty || displays.contains(where: { $0.contains(target) }) { return target }
        let closest = displays.map { bounds in
            CGPoint(x: min(max(target.x, bounds.minX), bounds.maxX - 1),
                    y: min(max(target.y, bounds.minY), bounds.maxY - 1))
        }
        return closest.min(by: {
            hypot($0.x - target.x, $0.y - target.y) < hypot($1.x - target.x, $1.y - target.y)
        }) ?? target
    }

    private func postMouse(at point: CGPoint, type: CGEventType, button: TrackpadButton, count: Int) {
        guard let event = CGEvent(mouseEventSource: source, mouseType: type,
                                  mouseCursorPosition: point, mouseButton: button == .left ? .left : .right)
        else { return }
        if count > 0 { event.setIntegerValueField(.mouseEventClickState, value: Int64(count)) }
        postEvent(event)
    }

    private func emitScroll(_ delta: TrackpadVector) {
        if postWheel(delta, scrollPhase: wheelStarted ? 2 : 1, momentumPhase: 0) {
            wheelStarted = true
        }
    }

    private func finishScroll(momentum: Bool) {
        guard scrolling else { return }
        if pendingScroll.length > 0 { emitScroll(pendingScroll) }
        pendingScroll = .init()
        if wheelStarted { _ = postWheel(.init(), scrollPhase: 4, momentumPhase: 0, boundary: true) }
        if momentum, wheelStarted, velocity.length > 40 {
            momentumStart = now
            momentumStarted = false
            startTimer()
        } else {
            velocity = .init()
        }
        scrolling = false
        wheelStarted = false
        lastScrollSample = nil
        wheelRemainder = .init()
    }

    private func stopMomentum() {
        guard momentumStart != nil else { return }
        if momentumStarted { _ = postWheel(.init(), scrollPhase: 0, momentumPhase: 3, boundary: true) }
        momentumStart = nil
        momentumStarted = false
        velocity = .init()
        wheelRemainder = .init()
    }

    @discardableResult
    private func postWheel(
        _ delta: TrackpadVector, scrollPhase: Int64, momentumPhase: Int64, boundary: Bool = false
    ) -> Bool {
        let total = boundary ? .init() : delta + wheelRemainder
        let x = Int32(clamping: Int64(total.x.rounded(.towardZero)))
        let y = Int32(clamping: Int64(total.y.rounded(.towardZero)))
        if !boundary { wheelRemainder = total - TrackpadVector(x: Double(x), y: Double(y)) }
        guard boundary || x != 0 || y != 0,
              let event = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2,
                                  wheel1: y, wheel2: x, wheel3: 0)
        else { return false }
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: scrollPhase)
        event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentumPhase)
        event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: Int64(y))
        event.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: Int64(x))
        postEvent(event)
        return true
    }
}
