import Foundation

/// One finger on the trackpad. x and y go from 0 to 1, origin bottom-left (the corner nearest you, on the left).
public struct Touch: Equatable, Sendable {
    public var id: Int
    public var x: Double
    public var y: Double

    public init(id: Int, x: Double, y: Double) {
        self.id = id
        self.x = x
        self.y = y
    }
}

/// What the recognizer saw.
public enum EdgeGesture: Equatable, Sendable {
    case slideBegan(TrackpadEdge)
    /// How far the fingers moved since the last report, as a share of the edge's length.
    /// Positive is up (left and right edges) or to the right (top and bottom edges).
    case slid(TrackpadEdge, by: Double)
    case slideEnded(TrackpadEdge)
    case cornerHeld(Corner)
}

/// Turns raw finger positions into edge slides and corner holds.
///
/// The rules, so ordinary scrolling and clicking never trigger it:
/// - Exactly two fingers, and where they land together (their midpoint) is inside an edge strip.
///   Fingers that land in the middle and slide into the edge don't count.
/// - The first few millimetres decide the direction. Up and down only counts on the left and right
///   edges, sideways only on the top and bottom. Anything else is left to macOS.
/// - In a corner, keeping still for a moment is a hold; moving is a slide along whichever edge fits.
/// - A third finger, or a key pressed just before, cancels it. After any gesture, all fingers must
///   lift before the next one starts.
public struct EdgeRecognizer: Sendable {
    public struct Tuning: Equatable, Sendable {
        /// How far (share of the trackpad) the midpoint moves before the direction is decided.
        public var lockDistance = 0.03
        /// Width ÷ height of the trackpad, so sideways and up-down movement compare fairly.
        public var aspect = 1.6
        /// How long two still fingers in a corner take to count as a hold.
        public var holdTime: TimeInterval = 0.45
        /// How far fingers may drift during a hold.
        public var holdSlop = 0.02
        /// No new gestures this soon after a key press.
        public var typingPause: TimeInterval = 0.5
        /// Keep blocking scrolling this long after a slide, so the leftover momentum doesn't scroll the page.
        public var afterglow: TimeInterval = 0.5

        public init() {}
    }

    enum State: Equatable {
        /// Waiting for two fingers.
        case idle
        /// Two fingers landed in an edge strip; the direction isn't known yet.
        case deciding(start: Point, spread: Double, startTime: TimeInterval, sides: TrackpadEdge?, topBottom: TrackpadEdge?, corner: Corner?)
        case sliding(TrackpadEdge, last: Point)
        /// Done or not ours: wait until every finger lifts.
        case waitingForLift
    }

    struct Point: Equatable {
        var x: Double
        var y: Double
    }

    public var zones: EdgeZones
    /// Edges set to do nothing are ignored, so the strip still scrolls normally there.
    public var activeEdges: Set<TrackpadEdge>
    public var activeCorners: Set<Corner>
    public var ignoreWhileTyping = true
    public var tuning = Tuning()

    private(set) var state = State.idle
    private var lastKeyPress: TimeInterval = -.infinity
    private var claimUntil: TimeInterval = -.infinity

    public init(zones: EdgeZones = .standard, activeEdges: Set<TrackpadEdge> = Set(TrackpadEdge.allCases),
                activeCorners: Set<Corner> = Set(Corner.allCases)) {
        self.zones = zones
        self.activeEdges = activeEdges
        self.activeCorners = activeCorners
    }

    /// The user pressed a key.
    public mutating func keyPressed(at time: TimeInterval) {
        lastKeyPress = time
    }

    /// True while the fingers might be (or just were) an edge gesture: scrolling should be held back.
    public func isClaiming(at time: TimeInterval) -> Bool {
        switch state {
        case .deciding, .sliding: return true
        case .idle, .waitingForLift: return time < claimUntil
        }
    }

    /// True once a slide is under way.
    public var isSliding: Bool {
        if case .sliding = state { return true }
        return false
    }

    /// Feed every frame the trackpad sends (about 90 a second while touched). Returns what happened.
    public mutating func update(_ touches: [Touch], at time: TimeInterval) -> [EdgeGesture] {
        switch state {
        case .idle:
            guard touches.count == 2 else { return [] }
            return begin(touches, at: time)

        case .waitingForLift:
            if touches.isEmpty { state = .idle }
            return []

        case let .deciding(start, spread, startTime, sides, topBottom, corner):
            guard touches.count == 2 else {
                // A quick two-finger tap (a right-click) or a third finger: not ours.
                state = touches.isEmpty ? .idle : .waitingForLift
                return []
            }
            let p = midpoint(touches)
            let dx = (p.x - start.x) * tuning.aspect
            let dy = p.y - start.y
            let moved = max(abs(dx), abs(dy))

            // Fingers spreading or closing (a pinch or a rotate) more than moving together: not ours.
            let spreadChange = abs(self.spread(touches) - spread)
            if spreadChange >= tuning.lockDistance, spreadChange > moved {
                state = .waitingForLift
                return []
            }
            if moved >= tuning.lockDistance {
                let edge = abs(dy) >= abs(dx) ? sides : topBottom
                guard let edge else {
                    state = .waitingForLift
                    return []
                }
                state = .sliding(edge, last: start)
                return [.slideBegan(edge)] + slide(edge, to: p)
            }
            if let corner, moved <= tuning.holdSlop, time - startTime >= tuning.holdTime {
                state = .waitingForLift
                claimUntil = time + tuning.afterglow
                return [.cornerHeld(corner)]
            }
            return []

        case let .sliding(edge, _):
            guard touches.count == 2 else {
                state = touches.isEmpty ? .idle : .waitingForLift
                claimUntil = time + tuning.afterglow
                return [.slideEnded(edge)]
            }
            return slide(edge, to: midpoint(touches))
        }
    }

    private mutating func begin(_ touches: [Touch], at time: TimeInterval) -> [EdgeGesture] {
        if ignoreWhileTyping, time - lastKeyPress < tuning.typingPause {
            state = .waitingForLift
            return []
        }
        let p = midpoint(touches)
        let sides = zones.sideEdge(x: p.x).flatMap { activeEdges.contains($0) ? $0 : nil }
        let topBottom = zones.topBottomEdge(y: p.y).flatMap { activeEdges.contains($0) ? $0 : nil }
        let corner = zones.corner(x: p.x, y: p.y).flatMap { activeCorners.contains($0) ? $0 : nil }
        guard sides != nil || topBottom != nil || corner != nil else {
            state = .waitingForLift
            return []
        }
        state = .deciding(start: p, spread: spread(touches), startTime: time, sides: sides, topBottom: topBottom, corner: corner)
        return []
    }

    private mutating func slide(_ edge: TrackpadEdge, to p: Point) -> [EdgeGesture] {
        guard case let .sliding(_, last) = state else { return [] }
        state = .sliding(edge, last: p)
        let delta = edge.slidesVertically ? p.y - last.y : p.x - last.x
        return delta == 0 ? [] : [.slid(edge, by: delta)]
    }

    /// How far apart the two fingers are, with sideways distance scaled like `aspect`.
    private func spread(_ touches: [Touch]) -> Double {
        guard touches.count == 2 else { return 0 }
        let dx = (touches[0].x - touches[1].x) * tuning.aspect
        let dy = touches[0].y - touches[1].y
        return (dx * dx + dy * dy).squareRoot()
    }

    private func midpoint(_ touches: [Touch]) -> Point {
        Point(x: touches.map(\.x).reduce(0, +) / Double(touches.count),
              y: touches.map(\.y).reduce(0, +) / Double(touches.count))
    }
}

/// Turns slide distance into a new level (volume, brightness...) and says when to tick.
public enum LevelSlider {
    /// Sliding about 70% of the edge goes from off to full at normal speed.
    public static let fullRange = 0.7
    /// A tick every 5%.
    public static let tickStep = 0.05

    /// The new level after sliding `delta`, kept between 0 and 1.
    public static func apply(_ delta: Double, to level: Double, speed: Double, reversed: Bool) -> Double {
        let change = delta / fullRange * speed * (reversed ? -1 : 1)
        return min(1, max(0, level + change))
    }

    /// How many 5% marks were crossed going from `old` to `new`, and whether it hit the end.
    public static func ticks(from old: Double, to new: Double) -> (count: Int, hitEnd: Bool) {
        let a = Int((old / tickStep).rounded(.down))
        let b = Int((new / tickStep).rounded(.down))
        let hitEnd = old != new && (new == 0 || new == 1)
        return (abs(b - a), hitEnd)
    }
}

/// Turns slide distance into whole steps (one key press each), keeping the remainder.
public struct StepCounter: Equatable, Sendable {
    public var stepDistance: Double
    private(set) var carried = 0.0

    public init(stepDistance: Double) {
        self.stepDistance = stepDistance
    }

    /// Positive steps forward (up or right), negative back.
    public mutating func add(_ delta: Double, speed: Double, reversed: Bool) -> Int {
        guard stepDistance > 0 else { return 0 }
        carried += delta * speed * (reversed ? -1 : 1)
        let steps = Int((carried / stepDistance).rounded(.towardZero))
        carried -= Double(steps) * stepDistance
        return steps
    }
}
