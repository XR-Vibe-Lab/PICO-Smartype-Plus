import Foundation

enum Direction: String, CaseIterable, Hashable {
    case left, right, up, down
}

struct Touch: Equatable {
    let id: Int
    let x: Int
    let y: Int
}

struct TouchFrame: Equatable {
    static let reportID: UInt32 = 6

    let contacts: [Touch]
    let scanTime: UInt16
    let clicked: Bool
    var untrackedTip = false

    var hasContact: Bool { !contacts.isEmpty || untrackedTip || clicked }

    static func decode<Bytes: RandomAccessCollection>(
        id: UInt32, bytes: Bytes
    ) -> TouchFrame? where Bytes.Element == UInt8, Bytes.Index == Int {
        guard id == reportID else { return nil }
        let start = bytes.startIndex
        let payloadStart: Int
        switch bytes.count {
        case 19:
            payloadStart = start
        case 20 where bytes[start] == UInt8(reportID):
            payloadStart = start + 1
        default:
            return nil
        }

        let flags = bytes[payloadStart + 18]
        guard flags & 0x7f <= 4 else { return nil }

        var contacts: [Touch] = []
        var contactIDs = Set<Int>()
        var untrackedTip = false
        for offset in stride(from: payloadStart, to: payloadStart + 16, by: 4) {
            let state = bytes[offset]
            guard state & 0x02 != 0 else { continue }
            guard state & 0x01 != 0 else {
                untrackedTip = true
                continue
            }

            let id = Int((state >> 2) & 0x07)
            let x = Int(bytes[offset + 1]) | (Int(bytes[offset + 2] & 0x0f) << 8)
            let y = Int(bytes[offset + 2] >> 4) | (Int(bytes[offset + 3]) << 4)
            guard x <= 3100, y <= 2144, contactIDs.insert(id).inserted else { return nil }
            contacts.append(Touch(id: id, x: x, y: y))
        }

        let scanTime = UInt16(bytes[payloadStart + 16]) | (UInt16(bytes[payloadStart + 17]) << 8)
        return TouchFrame(contacts: contacts, scanTime: scanTime,
                          clicked: flags & 0x80 != 0, untrackedTip: untrackedTip)
    }
}

enum PinchDirection: String, CaseIterable {
    case inward, outward

    var title: String { self == .inward ? "四指抓合" : "四指张开" }
}

enum MultiTouchGesture: Equatable {
    case swipe(Direction)
    case pinch(PinchDirection)
}

struct FourFingerSwipe {
    var fingerCount = 4
    var settleTime: TimeInterval = 0
    private var anchor: [Touch] = []
    private var anchorTime: TimeInterval = 0
    private var previousTime: TimeInterval?
    private var waitingForRelease = false
    private var pinch = PinchTracking()

    init(fingerCount: Int = 4, settleTime: TimeInterval = 0) {
        self.fingerCount = fingerCount
        self.settleTime = settleTime
    }

    mutating func reset(waitForRelease: Bool = false) {
        anchor.removeAll(keepingCapacity: true)
        previousTime = nil
        pinch = PinchTracking()
        waitingForRelease = waitForRelease
    }

    mutating func handle(_ frame: TouchFrame, at time: TimeInterval) -> Direction? {
        guard case .swipe(let direction) = recognize(frame, at: time) else { return nil }
        return direction
    }

    mutating func recognize(
        _ frame: TouchFrame, at time: TimeInterval, allowPinch: Bool = false
    ) -> MultiTouchGesture? {
        guard frame.hasContact else {
            reset()
            return nil
        }
        if frame.clicked || frame.contacts.count > fingerCount {
            reset(waitForRelease: true)
        }
        guard !waitingForRelease else { return nil }
        let contacts = frame.contacts.sorted { $0.id < $1.id }
        if allowPinch, let direction = pinch.recognize(contacts, at: time) {
            waitingForRelease = true
            return .pinch(direction)
        }
        guard contacts.count == fingerCount else {
            anchor.removeAll(keepingCapacity: true)
            previousTime = nil
            return nil
        }

        let elapsed = previousTime.map { time - $0 }
        previousTime = time
        guard let elapsed, elapsed >= 0, elapsed <= 0.5,
              anchor.map(\.id) == contacts.map(\.id) else {
            anchor = contacts
            anchorTime = time
            return nil
        }
        guard time - anchorTime >= settleTime else { return nil }

        let delta = TrackpadVector.centroid(contacts) - TrackpadVector.centroid(anchor)
        let dx = delta.x
        let dy = delta.y
        let horizontal = abs(dx) >= 10 && abs(dx) >= abs(dy) * 1.35
        let vertical = abs(dy) >= 10 && abs(dy) >= abs(dx) * 1.35
        guard horizontal || vertical else { return nil }

        waitingForRelease = true
        return .swipe(horizontal ? (dx < 0 ? .left : .right) : (dy < 0 ? .up : .down))
    }

}

private struct PinchTracking {
    private var reference: [Touch] = []
    private var previousTime: TimeInterval?

    mutating func recognize(_ contacts: [Touch], at time: TimeInterval) -> PinchDirection? {
        guard contacts.count >= 3 else {
            reference.removeAll(keepingCapacity: true)
            previousTime = nil
            return nil
        }
        let elapsed = previousTime.map { time - $0 } ?? .infinity
        previousTime = time
        let old = reference.filter { start in contacts.contains { $0.id == start.id } }
        guard elapsed >= 0, elapsed <= 0.5, old.count >= 3 else {
            reference = contacts.count == 4 ? contacts : []
            return nil
        }

        // A missing or replaced contact must not introduce movement into the
        // pinch. Keep the original positions of the three continuous tracks.
        reference = old
        let current = contacts.filter { end in old.contains { $0.id == end.id } }
        let before = pairDistances(old)
        let after = pairDistances(current)
        let changes = zip(before, after).map { $1 - $0 }
        let span = before.reduce(0, +) / Double(before.count)
        let radial = changes.reduce(0, +) / Double(changes.count)
        let centerShift = (TrackpadVector.centroid(current) - .centroid(old)).length
        guard abs(radial) >= max(2.7, span * 0.07, centerShift * 0.36) else { return nil }

        let inward = radial < 0
        let minimumChange = max(0.9, abs(radial) * 0.35)
        let agreeing = changes.count { (inward ? -$0 : $0) >= minimumChange }
        guard agreeing >= old.count - 1 else { return nil }
        return inward ? .inward : .outward
    }

    private func pairDistances(_ contacts: [Touch]) -> [Double] {
        let points = contacts.map(TrackpadVector.point)
        var pairs: [Double] = []
        for (index, point) in points.enumerated() {
            for other in points.dropFirst(index + 1) {
                pairs.append((point - other).length)
            }
        }
        return pairs
    }
}

struct TrackpadVector: Equatable {
    var x = 0.0
    var y = 0.0

    var length: Double { hypot(x, y) }

    static func + (lhs: Self, rhs: Self) -> Self { Self(x: lhs.x + rhs.x, y: lhs.y + rhs.y) }
    static func - (lhs: Self, rhs: Self) -> Self { Self(x: lhs.x - rhs.x, y: lhs.y - rhs.y) }
    static func * (lhs: Self, rhs: Double) -> Self { Self(x: lhs.x * rhs, y: lhs.y * rhs) }

    static func point(_ touch: Touch) -> Self {
        Self(x: Double(touch.x) * 129 / 3100, y: Double(touch.y) * 89 / 2144)
    }

    static func centroid(_ touches: [Touch]) -> Self {
        touches.map(point).reduce(Self(), +) * (1 / Double(touches.count))
    }
}
