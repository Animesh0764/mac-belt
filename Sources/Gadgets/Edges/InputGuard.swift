import AppKit
import EdgesCore

/// Holds back scrolling and swipes while an edge slide is under way, so the page under the pointer
/// doesn't move while you change the volume. Also notes key presses (only that one happened, never
/// which key), so a palm resting on the trackpad while you type is ignored.
@MainActor
protocol InputGuarding: AnyObject {
    /// False without the Accessibility permission.
    func start(engine: EdgeEngine) -> Bool
    func stop()
    var isRunning: Bool { get }
}

@MainActor
final class EventTapGuard: InputGuarding {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var box: Unmanaged<Box>?

    /// What the C callback can reach.
    private final class Box: @unchecked Sendable {
        let engine: EdgeEngine
        var tap: CFMachPort?
        init(engine: EdgeEngine) { self.engine = engine }
    }

    var isRunning: Bool { tap != nil }

    func start(engine: EdgeEngine) -> Bool {
        if tap != nil { return true }
        guard AXIsProcessTrusted() else { return false }
        // Scroll wheel (22), key down (10), and trackpad gestures: gesture (29), magnify (30), swipe (31).
        let types: [UInt64] = [10, 22, 29, 30, 31]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1) }
        let box = Unmanaged.passRetained(Box(engine: engine))
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: mask, callback: Self.callback,
                                          userInfo: box.toOpaque()) else {
            box.release()
            return false
        }
        box.takeUnretainedValue().tap = tap
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        self.source = source
        self.box = box
        return true
    }

    func stop() {
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        box?.release()
        tap = nil
        source = nil
        box = nil
    }

    private static let callback: CGEventTapCallBack = { _, type, event, userInfo in
        guard let userInfo else { return Unmanaged.passUnretained(event) }
        let box = Unmanaged<Box>.fromOpaque(userInfo).takeUnretainedValue()
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            // macOS switches a slow tap off; switch it back on.
            if let tap = box.tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        case .keyDown:
            box.engine.keyPressed(at: ProcessInfo.processInfo.systemUptime)
            return Unmanaged.passUnretained(event)
        default:
            // Scrolls and swipes: drop them while the fingers belong to an edge.
            return box.engine.isClaiming(at: ProcessInfo.processInfo.systemUptime) ? nil : Unmanaged.passUnretained(event)
        }
    }
}
