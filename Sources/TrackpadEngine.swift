import Foundation

enum TrackpadButton: Equatable {
    case left, right
}

enum TrackpadCommand: Equatable {
    case move(TrackpadVector)
    case tap(TrackpadButton, Int)
    case press(TrackpadButton, Int)
    case release(TrackpadButton)
    case scroll(TrackpadVector)
    case endScroll(momentum: Bool)
    case interruptMomentum
    case swipe(Int, Direction)
    case pinch(PinchDirection)
}

struct TrackpadEngine {
    var tapToClick = false
    var doubleClickInterval: TimeInterval = 0.5

    private var four = FourFingerSwipe()
    private var three = FourFingerSwipe(fingerCount: 3, settleTime: 0.085)
    private var previous: TouchFrame?
    private var previousTime: TimeInterval?
    private var firstTime: TimeInterval?
    private var peak = 0
    private var motion = 0.0
    private var tapEligible = true
    private var scrollActive = false
    private var lastScrollTime: TimeInterval?
    private var scrollBuffer = TrackpadVector()
    private var heldButton: TrackpadButton?
    private var didAct = false
    private var previousClick: (button: TrackpadButton, time: TimeInterval, count: Int)?

    mutating func handle(_ frame: TouchFrame, at time: TimeInterval) -> [TrackpadCommand] {
        var commands: [TrackpadCommand] = []
        let old = previous
        let rawElapsed = previousTime.map { time - $0 } ?? 0.03
        if frame.hasContact && (firstTime == nil || rawElapsed > 0.5) {
            if firstTime != nil { commands += cancel() }
            firstTime = time
            commands.append(.interruptMomentum)
        }
        defer {
            previous = frame
            previousTime = time
        }
        guard frame.hasContact else {
            if let heldButton { commands.append(.release(heldButton)) }
            if scrollActive {
                commands.append(.endScroll(momentum: lastScrollTime.map { time - $0 < 0.09 } ?? false))
            }
            if tapToClick, tapEligible, let firstTime, time - firstTime < 0.22,
               motion < 2.3, (1...2).contains(peak) {
                let button: TrackpadButton = peak == 2 ? .right : .left
                commands.append(.tap(button, clickCount(button, time)))
            }
            resetSession()
            return commands
        }

        let contacts = frame.contacts.sorted { $0.id < $1.id }
        let oldContacts = old?.contacts.sorted { $0.id < $1.id } ?? []
        let count = contacts.count
        peak = max(peak, count)
        let matches = count > 0 && rawElapsed <= 0.5 && contacts.map(\.id) == oldContacts.map(\.id)
        let delta = matches ? TrackpadVector.centroid(contacts) - .centroid(oldContacts) : .init()
        motion += delta.length
        if motion >= 2.3 { previousClick = nil }
        tapEligible = tapEligible && !frame.untrackedTip && count <= 2

        if frame.clicked, heldButton == nil {
            if scrollActive {
                commands.append(.endScroll(momentum: false))
                scrollActive = false
            }
            let button: TrackpadButton = count == 2 || (count < 2 && peak == 2) ? .right : .left
            heldButton = button
            commands.append(.press(button, clickCount(button, time)))
        } else if !frame.clicked, let heldButton {
            commands.append(.release(heldButton))
            self.heldButton = nil
        }
        if frame.clicked {
            tapEligible = false
            didAct = true
        }

        if count > 2 && scrollActive {
            commands.append(.endScroll(momentum: false))
            scrollActive = false
        }
        if !didAct {
            let fourGesture = four.recognize(frame, at: time, allowPinch: true)
            let threeDirection = three.handle(frame, at: time)
            if let fourGesture {
                switch fourGesture {
                case .swipe(let direction): commands.append(.swipe(4, direction))
                case .pinch(let direction): commands.append(.pinch(direction))
                }
                didAct = true
            } else if peak == 3, let direction = threeDirection {
                commands.append(.swipe(3, direction))
                didAct = true
            }
        }

        guard matches, delta.length > 0 else { return commands }
        let dt = max(0.008, min(rawElapsed, 0.075))
        if heldButton != nil && count == 1 {
            commands.append(.move(pointerDelta(delta, dt)))
        } else if count == 2, peak == 2, heldButton == nil, !didAct {
            scrollBuffer = scrollBuffer + delta
            if scrollActive || scrollBuffer.length >= 0.8 {
                if !scrollActive { tapEligible = false }
                scrollActive = true
                lastScrollTime = time
                commands.append(.scroll(scrollBuffer))
                scrollBuffer = .init()
            }
        } else if count == 1, peak == 1 {
            commands.append(.move(pointerDelta(delta, dt)))
        }
        return commands
    }

    mutating func cancel() -> [TrackpadCommand] {
        var commands: [TrackpadCommand] = []
        if let heldButton { commands.append(.release(heldButton)) }
        if scrollActive { commands.append(.endScroll(momentum: false)) }
        commands.append(.interruptMomentum)
        previous = nil
        previousTime = nil
        previousClick = nil
        resetSession()
        return commands
    }

    private mutating func resetSession() {
        four.reset()
        three.reset()
        firstTime = nil
        peak = 0
        motion = 0
        tapEligible = true
        scrollActive = false
        lastScrollTime = nil
        scrollBuffer = .init()
        heldButton = nil
        didAct = false
    }

    private mutating func clickCount(_ button: TrackpadButton, _ time: TimeInterval) -> Int {
        let count: Int
        if let last = previousClick, last.button == button, time - last.time <= doubleClickInterval {
            count = min(last.count + 1, 3)
        } else {
            count = 1
        }
        previousClick = (button, time, count)
        return count
    }

    private func pointerDelta(_ vector: TrackpadVector, _ dt: TimeInterval) -> TrackpadVector {
        let speed = vector.length / dt
        let gain = 4.5 + min(16, pow(speed / 35, 0.8) * 2.8)
        return vector * gain
    }
}
