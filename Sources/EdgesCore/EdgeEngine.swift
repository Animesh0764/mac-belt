import Foundation
import os

/// Thread-safe home for the recognizers: the trackpad sends frames on its own thread, while the
/// scroll blocker asks "is this ours?" on the main thread. One recognizer per trackpad, so a
/// Magic Trackpad and the built-in one don't mix up each other's fingers.
public final class EdgeEngine: @unchecked Sendable {
    private struct Shared {
        var template: EdgeRecognizer
        var recognizers: [Int: EdgeRecognizer] = [:]
        var lastKeyPress: TimeInterval = -.infinity
    }

    private let shared: OSAllocatedUnfairLock<Shared>

    public init(_ recognizer: EdgeRecognizer = EdgeRecognizer()) {
        shared = OSAllocatedUnfairLock(initialState: Shared(template: recognizer))
    }

    /// New zones or edges: applies to the next gesture on every trackpad.
    public func configure(_ change: @Sendable (inout EdgeRecognizer) -> Void) {
        shared.withLock { s in
            change(&s.template)
            for key in s.recognizers.keys { change(&s.recognizers[key]!) }
        }
    }

    public func feed(device: Int, touches: [Touch], at time: TimeInterval) -> [EdgeGesture] {
        shared.withLock { s in
            var r = s.recognizers[device] ?? {
                var fresh = s.template
                fresh.keyPressed(at: s.lastKeyPress)
                return fresh
            }()
            let out = r.update(touches, at: time)
            s.recognizers[device] = r
            return out
        }
    }

    public func keyPressed(at time: TimeInterval) {
        shared.withLock { s in
            s.lastKeyPress = time
            for key in s.recognizers.keys { s.recognizers[key]!.keyPressed(at: time) }
        }
    }

    public func isClaiming(at time: TimeInterval) -> Bool {
        shared.withLock { s in s.recognizers.values.contains { $0.isClaiming(at: time) } }
    }

    /// Forget every gesture in progress (after sleep, or when the gadget stops).
    public func reset() {
        shared.withLock { $0.recognizers = [:] }
    }
}
