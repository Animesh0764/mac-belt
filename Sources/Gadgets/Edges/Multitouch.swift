import EdgesCore
import Foundation
import os

/// Where finger positions come from. Tests use a fake; the app reads the real trackpad.
public protocol TouchSource: AnyObject {
    /// Called on a background thread for every frame: which trackpad, the fingers touching it right now, when.
    var onFrame: (@Sendable (Int, [Touch], TimeInterval) -> Void)? { get set }
    /// False if this Mac has no trackpad Mac Belt can read.
    func start() -> Bool
    func stop()
}

/// Reads the trackpad through Apple's private MultitouchSupport framework, the same way every
/// trackpad-gesture app does. Loaded at run time, so if a future macOS removes it, the gadget
/// says so instead of crashing.
///
/// It only reads where fingers are. It sees nothing on the screen and no key presses.
final class MultitouchSource: TouchSource, @unchecked Sendable {
    var onFrame: (@Sendable (Int, [Touch], TimeInterval) -> Void)?

    private typealias CreateList = @convention(c) () -> Unmanaged<CFArray>?
    private typealias Callback = @convention(c) (UnsafeMutableRawPointer?, UnsafeRawPointer?, Int32, Double, Int32) -> Int32
    private typealias Register = @convention(c) (UnsafeMutableRawPointer, Callback) -> Void
    private typealias DeviceCall = @convention(c) (UnsafeMutableRawPointer, Int32) -> Int32
    private typealias DeviceStop = @convention(c) (UnsafeMutableRawPointer) -> Int32

    private struct API {
        let createList: CreateList
        let register: Register
        let unregister: Register
        let start: DeviceCall
        let stop: DeviceStop
    }

    private static let api: API? = {
        guard let h = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_NOW),
              let a = dlsym(h, "MTDeviceCreateList"),
              let b = dlsym(h, "MTRegisterContactFrameCallback"),
              let c = dlsym(h, "MTUnregisterContactFrameCallback"),
              let d = dlsym(h, "MTDeviceStart"),
              let e = dlsym(h, "MTDeviceStop") else { return nil }
        return API(createList: unsafeBitCast(a, to: CreateList.self),
                   register: unsafeBitCast(b, to: Register.self),
                   unregister: unsafeBitCast(c, to: Register.self),
                   start: unsafeBitCast(d, to: DeviceCall.self),
                   stop: unsafeBitCast(e, to: DeviceStop.self))
    }()

    static var isAvailable: Bool { api != nil }

    /// The C callback can't capture anything, so it finds the running source here.
    private static let current = OSAllocatedUnfairLock<MultitouchSource?>(initialState: nil)

    private var devices: CFArray?

    func start() -> Bool {
        guard let api = Self.api, let list = api.createList()?.takeRetainedValue(), CFArrayGetCount(list) > 0 else {
            return false
        }
        Self.current.withLock { $0 = self }
        devices = list
        for i in 0..<CFArrayGetCount(list) {
            let device = UnsafeMutableRawPointer(mutating: CFArrayGetValueAtIndex(list, i)!)
            api.register(device, Self.frameCallback)
            _ = api.start(device, 0)
        }
        return true
    }

    func stop() {
        if let api = Self.api, let list = devices {
            for i in 0..<CFArrayGetCount(list) {
                let device = UnsafeMutableRawPointer(mutating: CFArrayGetValueAtIndex(list, i)!)
                api.unregister(device, Self.frameCallback)
                _ = api.stop(device)
            }
        }
        devices = nil
        Self.current.withLock { if $0 === self { $0 = nil } }
    }

    deinit { stop() }

    // MTTouch is 96 bytes on 64-bit Macs. Fields used: identifier at 16, state at 20,
    // normalized position x and y (floats) at 32 and 36.
    private static let stride = 96
    /// Touch states 3 (finger landing) and 4 (touching): on the surface, not just hovering near it.
    private static let touchingStates: ClosedRange<Int32> = 3...4

    private static let frameCallback: Callback = { device, data, count, _, _ in
        guard let source = MultitouchSource.current.withLock({ $0 }), let onFrame = source.onFrame else { return 0 }
        var touches: [Touch] = []
        if let data, count > 0 {
            touches.reserveCapacity(Int(count))
            for i in 0..<Int(count) {
                let t = data.advanced(by: i * stride)
                let state = t.load(fromByteOffset: 20, as: Int32.self)
                guard touchingStates.contains(state) else { continue }
                touches.append(Touch(id: Int(t.load(fromByteOffset: 16, as: Int32.self)),
                                     x: Double(t.load(fromByteOffset: 32, as: Float.self)),
                                     y: Double(t.load(fromByteOffset: 36, as: Float.self))))
            }
        }
        onFrame(Int(bitPattern: device), touches, ProcessInfo.processInfo.systemUptime)
        return 0
    }
}
