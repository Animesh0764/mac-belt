import Foundation

/// One side of the trackpad. Left and right slide up and down; top and bottom slide sideways.
public enum TrackpadEdge: String, Codable, CaseIterable, Sendable {
    case left, right, top, bottom

    public var title: String { rawValue.capitalized + " Edge" }

    /// Which way the fingers move along this edge.
    public var slidesVertically: Bool { self == .left || self == .right }
}

public enum Corner: String, Codable, CaseIterable, Sendable {
    case topLeft, topRight, bottomLeft, bottomRight

    public var title: String {
        switch self {
        case .topLeft: return "Top Left"
        case .topRight: return "Top Right"
        case .bottomLeft: return "Bottom Left"
        case .bottomRight: return "Bottom Right"
        }
    }
}

/// What sliding along an edge does.
public enum EdgeAction: String, Codable, CaseIterable, Sendable {
    case volume, brightness, keyboardBacklight, micLevel, seek, switchTabs, undoRedo, zoom, nothing

    public var title: String {
        switch self {
        case .volume: return "Volume"
        case .brightness: return "Screen Brightness"
        case .keyboardBacklight: return "Keyboard Backlight"
        case .micLevel: return "Mic Level"
        case .seek: return "Seek Video or Song"
        case .switchTabs: return "Switch Tabs"
        case .undoRedo: return "Undo and Redo"
        case .zoom: return "Zoom"
        case .nothing: return "Nothing"
        }
    }

    public var symbol: String {
        switch self {
        case .volume: return "speaker.wave.2.fill"
        case .brightness: return "sun.max.fill"
        case .keyboardBacklight: return "light.max"
        case .micLevel: return "mic.fill"
        case .seek: return "forward.fill"
        case .switchTabs: return "square.on.square"
        case .undoRedo: return "arrow.uturn.backward"
        case .zoom: return "plus.magnifyingglass"
        case .nothing: return "minus"
        }
    }

    /// A level from 0 to 1 (shown as a bar); the others press keys in steps.
    public var isLevel: Bool {
        switch self {
        case .volume, .brightness, .keyboardBacklight, .micLevel: return true
        default: return false
        }
    }

    /// For step actions: how far (as a share of the edge) the fingers move per step, at normal speed.
    public var stepDistance: Double {
        switch self {
        case .seek: return 0.06
        case .switchTabs: return 0.14
        case .undoRedo: return 0.09
        case .zoom: return 0.12
        default: return 0
        }
    }
}

/// What holding two fingers in a corner does. The first few ask another gadget to act.
public enum CornerAction: String, Codable, CaseIterable, Sendable {
    case textGrab, mirror, clipboard, convert, shelf, awake, micMute
    case playPause, mute, lockScreen, missionControl, nothing

    public var title: String {
        switch self {
        case .textGrab: return "Text Grab"
        case .mirror: return "Mirror"
        case .clipboard: return "Clipboard History"
        case .convert: return "Convert Button"
        case .shelf: return "Drop Shelf"
        case .awake: return "Awake On or Off"
        case .micMute: return "Mute or Unmute Mic"
        case .playPause: return "Play or Pause"
        case .mute: return "Mute Sound"
        case .lockScreen: return "Lock Screen"
        case .missionControl: return "Mission Control"
        case .nothing: return "Nothing"
        }
    }

    /// The gadget that does it, for the ones that belong to another gadget.
    public var gadgetID: String? {
        switch self {
        case .textGrab: return "text-grab"
        case .mirror: return "mirror"
        case .clipboard: return "clipboard"
        case .convert: return "convert"
        case .shelf: return "shelf"
        case .awake: return "awake"
        case .micMute: return "mic-mute"
        default: return nil
        }
    }

    /// The name of that gadget, for "Turn on … first".
    public var gadgetName: String? {
        switch self {
        case .textGrab: return "Text Grab"
        case .mirror: return "Mirror"
        case .clipboard: return "Clipboard"
        case .convert: return "Convert"
        case .shelf: return "Drop Shelf"
        case .awake: return "Awake"
        case .micMute: return "Mic Mute"
        default: return nil
        }
    }
}

public struct EdgesSettings: Codable, Equatable, Sendable {
    public enum Width: String, Codable, CaseIterable, Sendable {
        case narrow, normal, wide
        public var title: String { rawValue.capitalized }
        var scale: Double {
            switch self {
            case .narrow: return 0.75
            case .normal: return 1
            case .wide: return 1.3
            }
        }
    }

    public enum Speed: String, Codable, CaseIterable, Sendable {
        case slow, normal, fast
        public var title: String { rawValue.capitalized }
        public var factor: Double {
            switch self {
            case .slow: return 0.6
            case .normal: return 1
            case .fast: return 1.6
            }
        }
    }

    public var left = EdgeAction.brightness
    public var right = EdgeAction.volume
    public var top = EdgeAction.keyboardBacklight
    public var bottom = EdgeAction.seek
    public var topLeft = CornerAction.textGrab
    public var topRight = CornerAction.mirror
    public var bottomLeft = CornerAction.clipboard
    public var bottomRight = CornerAction.playPause
    public var width = Width.normal
    public var speed = Speed.normal
    /// Slide down or left to turn things up.
    public var reversed = false
    /// Ignore the edges for a moment after a key press, so a palm can't change the volume mid-sentence.
    public var ignoreWhileTyping = true
    public var showSlider = true
    public var haptics = true

    public init() {}

    public subscript(edge: TrackpadEdge) -> EdgeAction {
        get {
            switch edge {
            case .left: return left
            case .right: return right
            case .top: return top
            case .bottom: return bottom
            }
        }
        set {
            switch edge {
            case .left: left = newValue
            case .right: right = newValue
            case .top: top = newValue
            case .bottom: bottom = newValue
            }
        }
    }

    public subscript(corner: Corner) -> CornerAction {
        get {
            switch corner {
            case .topLeft: return topLeft
            case .topRight: return topRight
            case .bottomLeft: return bottomLeft
            case .bottomRight: return bottomRight
            }
        }
        set {
            switch corner {
            case .topLeft: topLeft = newValue
            case .topRight: topRight = newValue
            case .bottomLeft: bottomLeft = newValue
            case .bottomRight: bottomRight = newValue
            }
        }
    }

    /// The zones for the recognizer.
    public var zones: EdgeZones {
        EdgeZones(side: EdgeZones.standard.side * width.scale, topBottom: EdgeZones.standard.topBottom * width.scale)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = EdgesSettings()
        func v<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { ((try? c.decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback }
        left = v(.left, d.left)
        right = v(.right, d.right)
        top = v(.top, d.top)
        bottom = v(.bottom, d.bottom)
        topLeft = v(.topLeft, d.topLeft)
        topRight = v(.topRight, d.topRight)
        bottomLeft = v(.bottomLeft, d.bottomLeft)
        bottomRight = v(.bottomRight, d.bottomRight)
        width = v(.width, d.width)
        speed = v(.speed, d.speed)
        reversed = v(.reversed, d.reversed)
        ignoreWhileTyping = v(.ignoreWhileTyping, d.ignoreWhileTyping)
        showSlider = v(.showSlider, d.showSlider)
        haptics = v(.haptics, d.haptics)
    }
}

/// How deep the edge strips are, as a share of the trackpad's width (sides) or height (top and bottom).
/// The trackpad is wider than tall, so the top and bottom strips get a bigger share to be about as deep.
public struct EdgeZones: Equatable, Sendable {
    public var side: Double
    public var topBottom: Double

    public init(side: Double, topBottom: Double) {
        self.side = side
        self.topBottom = topBottom
    }

    public static let standard = EdgeZones(side: 0.15, topBottom: 0.2)

    /// x and y from 0 to 1, origin bottom-left (as the trackpad reports them).
    public func sideEdge(x: Double) -> TrackpadEdge? {
        if x <= side { return .left }
        if x >= 1 - side { return .right }
        return nil
    }

    public func topBottomEdge(y: Double) -> TrackpadEdge? {
        if y <= topBottom { return .bottom }
        if y >= 1 - topBottom { return .top }
        return nil
    }

    public func corner(x: Double, y: Double) -> Corner? {
        switch (sideEdge(x: x), topBottomEdge(y: y)) {
        case (.left?, .top?): return .topLeft
        case (.right?, .top?): return .topRight
        case (.left?, .bottom?): return .bottomLeft
        case (.right?, .bottom?): return .bottomRight
        default: return nil
        }
    }
}
