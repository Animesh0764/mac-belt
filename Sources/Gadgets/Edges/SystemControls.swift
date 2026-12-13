import AppKit
import CoreAudio
import AudioToolbox
import EdgesCore

/// A key press an edge or corner sends.
enum EdgeKey: Equatable {
    case seekForward, seekBack, nextTab, previousTab, redo, undo, zoomIn, zoomOut, lockScreen
}

/// Everything Edges changes on the Mac. Tests use a fake so nothing real changes.
@MainActor
protocol EdgeSystem: AnyObject {
    /// The level from 0 to 1, or nil if this Mac can't do it (no backlit keyboard, a speaker without volume...).
    func level(_ action: EdgeAction) -> Double?
    @discardableResult func setLevel(_ action: EdgeAction, to value: Double) -> Bool
    func press(_ key: EdgeKey)
    /// Music, Spotify or QuickTime in front: move the play position directly. Returns false for other apps.
    func seekInFrontPlayer(bySeconds seconds: Double) -> Bool
    func playPause()
    func toggleMute()
    func missionControl()
    var hasKeyboardBacklight: Bool { get }
}

@MainActor
final class RealEdgeSystem: EdgeSystem {
    // MARK: Levels

    func level(_ action: EdgeAction) -> Double? {
        switch action {
        case .volume: return Audio.volume(input: false)
        case .micLevel: return Audio.volume(input: true)
        case .brightness: return Brightness.get()
        case .keyboardBacklight: return Backlight.shared?.get()
        default: return nil
        }
    }

    func setLevel(_ action: EdgeAction, to value: Double) -> Bool {
        switch action {
        case .volume:
            guard Audio.setVolume(value, input: false) else { return false }
            // Turning it up from silent should be heard; sliding to the bottom mutes, like the volume keys.
            Audio.setMuted(value <= 0, input: false)
            return true
        case .micLevel: return Audio.setVolume(value, input: true)
        case .brightness: return Brightness.set(value)
        case .keyboardBacklight: return Backlight.shared?.set(value) ?? false
        default: return false
        }
    }

    var hasKeyboardBacklight: Bool { Backlight.shared != nil }

    // MARK: Keys

    func press(_ key: EdgeKey) {
        let (code, flags): (CGKeyCode, CGEventFlags) = switch key {
        case .seekForward: (124, [])
        case .seekBack: (123, [])
        case .nextTab: (48, .maskControl)
        case .previousTab: (48, [.maskControl, .maskShift])
        case .redo: (6, [.maskCommand, .maskShift])
        case .undo: (6, .maskCommand)
        case .zoomIn: (24, .maskCommand)
        case .zoomOut: (27, .maskCommand)
        case .lockScreen: (12, [.maskControl, .maskCommand])
        }
        let source = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { continue }
            e.flags = flags
            e.post(tap: .cghidEventTap)
        }
    }

    func seekInFrontPlayer(bySeconds seconds: Double) -> Bool {
        let s = String(format: "%.1f", seconds)
        let script: String
        switch NSWorkspace.shared.frontmostApplication?.bundleIdentifier {
        case "com.apple.Music":
            script = #"tell application "Music" to set player position to ((player position) + \#(s))"#
        case "com.spotify.client":
            script = #"tell application "Spotify" to set player position to ((player position) + \#(s))"#
        case "com.apple.QuickTimePlayerX":
            script = #"tell application "QuickTime Player" to tell document 1 to set current time to ((current time) + \#(s))"#
        default:
            return false
        }
        var error: NSDictionary?
        NSAppleScript(source: script)?.executeAndReturnError(&error)
        return true
    }

    func playPause() {
        // NX_KEYTYPE_PLAY, sent the way the keyboard's play key is.
        let key = 16
        for (flags, state) in [(0xa00, 0xa), (0xb00, 0xb)] {
            let e = NSEvent.otherEvent(with: .systemDefined, location: .zero,
                                       modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(flags)),
                                       timestamp: 0, windowNumber: 0, context: nil, subtype: 8,
                                       data1: (key << 16) | (state << 8), data2: -1)
            e?.cgEvent?.post(tap: .cghidEventTap)
        }
    }

    func toggleMute() {
        Audio.setMuted(!Audio.isMuted(input: false), input: false)
    }

    func missionControl() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Mission Control.app"))
    }
}

// MARK: - Sound

private enum Audio {
    static func device(input: Bool) -> AudioDeviceID? {
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id) == noErr,
              id != kAudioObjectUnknown else { return nil }
        return id
    }

    static func scope(_ input: Bool) -> AudioObjectPropertyScope {
        input ? kAudioDevicePropertyScopeInput : kAudioDevicePropertyScopeOutput
    }

    /// The overall level, the one the volume keys change.
    static func volumeAddress(input: Bool) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                                   mScope: scope(input), mElement: kAudioObjectPropertyElementMain)
    }

    static func volume(input: Bool) -> Double? {
        guard let id = device(input: input) else { return nil }
        var addr = volumeAddress(input: input)
        guard AudioObjectHasProperty(id, &addr) else { return nil }
        var value = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr else { return nil }
        return Double(value)
    }

    static func setVolume(_ value: Double, input: Bool) -> Bool {
        guard let id = device(input: input) else { return false }
        var addr = volumeAddress(input: input)
        var settable = DarwinBoolean(false)
        guard AudioObjectHasProperty(id, &addr),
              AudioObjectIsPropertySettable(id, &addr, &settable) == noErr, settable.boolValue else { return false }
        var v = Float32(min(1, max(0, value)))
        return AudioObjectSetPropertyData(id, &addr, 0, nil, UInt32(MemoryLayout<Float32>.size), &v) == noErr
    }

    static func muteAddress(input: Bool) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: scope(input),
                                   mElement: kAudioObjectPropertyElementMain)
    }

    static func isMuted(input: Bool) -> Bool {
        guard let id = device(input: input) else { return false }
        var addr = muteAddress(input: input)
        var value = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectHasProperty(id, &addr),
              AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr else { return false }
        return value != 0
    }

    static func setMuted(_ muted: Bool, input: Bool) {
        guard let id = device(input: input) else { return }
        var addr = muteAddress(input: input)
        guard AudioObjectHasProperty(id, &addr), isMuted(input: input) != muted else { return }
        var v = UInt32(muted ? 1 : 0)
        AudioObjectSetPropertyData(id, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &v)
    }
}

// MARK: - Screen brightness

/// The built-in display's brightness, through Apple's private DisplayServices framework
/// (what the brightness keys use). External monitors aren't supported yet.
private enum Brightness {
    typealias Get = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
    typealias Set = @convention(c) (UInt32, Float) -> Int32

    static let api: (get: Get, set: Set)? = {
        guard let h = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW),
              let g = dlsym(h, "DisplayServicesGetBrightness"),
              let s = dlsym(h, "DisplayServicesSetBrightness") else { return nil }
        return (unsafeBitCast(g, to: Get.self), unsafeBitCast(s, to: Set.self))
    }()

    static var builtInDisplay: CGDirectDisplayID? {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count = UInt32(0)
        guard CGGetOnlineDisplayList(16, &ids, &count) == .success else { return nil }
        return ids.prefix(Int(count)).first { CGDisplayIsBuiltin($0) != 0 }
    }

    static func get() -> Double? {
        guard let api, let display = builtInDisplay else { return nil }
        var value = Float(0)
        guard api.get(display, &value) == 0 else { return nil }
        return Double(value)
    }

    static func set(_ value: Double) -> Bool {
        guard let api, let display = builtInDisplay else { return false }
        return api.set(display, Float(min(1, max(0, value)))) == 0
    }
}

// MARK: - Keyboard backlight

/// The keyboard backlight, through Apple's private CoreBrightness framework (what Control Center uses).
/// nil on Macs without a backlit keyboard.
private final class Backlight {
    private typealias Get = @convention(c) (AnyObject, Selector, UInt64) -> Float
    private typealias Set = @convention(c) (AnyObject, Selector, Float, UInt64) -> Bool

    @MainActor static let shared: Backlight? = Backlight()

    private let client: NSObject
    private let keyboard: UInt64
    private let getIMP: Get
    private let setIMP: Set
    private let getSel = NSSelectorFromString("brightnessForKeyboard:")
    private let setSel = NSSelectorFromString("setBrightness:forKeyboard:")

    private init?() {
        guard dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_NOW) != nil,
              let cls = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type else { return nil }
        let client = cls.init()
        guard client.responds(to: getSel), client.responds(to: setSel),
              let ids = client.perform(NSSelectorFromString("copyKeyboardBacklightIDs"))?.takeRetainedValue() as? [NSNumber],
              let first = ids.first,
              let g = class_getMethodImplementation(cls, getSel),
              let s = class_getMethodImplementation(cls, setSel) else { return nil }
        self.client = client
        self.keyboard = first.uint64Value
        self.getIMP = unsafeBitCast(g, to: Get.self)
        self.setIMP = unsafeBitCast(s, to: Set.self)
    }

    func get() -> Double { Double(getIMP(client, getSel, keyboard)) }
    func set(_ value: Double) -> Bool { setIMP(client, setSel, Float(min(1, max(0, value))), keyboard) }
}
