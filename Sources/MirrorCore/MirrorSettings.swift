import CoreGraphics
import Foundation

public struct MirrorSettings: Codable, Equatable, Sendable {
    public enum Size: String, Codable, CaseIterable, Sendable {
        case small, medium, large
        public var title: String { rawValue.capitalized }
        /// Width in points.
        public var width: CGFloat {
            switch self {
            case .small: return 200
            case .medium: return 280
            case .large: return 380
            }
        }
    }

    public enum Shape: String, Codable, CaseIterable, Sendable {
        case rounded, circle
        public var title: String { self == .rounded ? "Rounded Rectangle" : "Circle" }
    }

    public var hotkeyEnabled = true
    public var hotkey = "ctrl+opt+c"
    public var size = Size.medium
    public var shape = Shape.rounded
    /// Flip left and right, like a real mirror (and like you look on a call to yourself).
    public var mirrored = true
    /// Clicking anywhere else closes it. Off: it stays until you close it.
    public var closeOnClickAway = true
    /// The chosen camera's unique ID, or nil for the Mac's default camera.
    public var cameraID: String?

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = MirrorSettings()
        hotkeyEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .hotkeyEnabled)) ?? d.hotkeyEnabled
        hotkey = (try? c.decodeIfPresent(String.self, forKey: .hotkey)) ?? d.hotkey
        size = (try? c.decodeIfPresent(Size.self, forKey: .size)) ?? d.size
        shape = (try? c.decodeIfPresent(Shape.self, forKey: .shape)) ?? d.shape
        mirrored = (try? c.decodeIfPresent(Bool.self, forKey: .mirrored)) ?? d.mirrored
        closeOnClickAway = (try? c.decodeIfPresent(Bool.self, forKey: .closeOnClickAway)) ?? d.closeOnClickAway
        cameraID = try? c.decodeIfPresent(String.self, forKey: .cameraID)
    }
}

public enum MirrorLayout {
    /// The preview's size: 4:3 for the rectangle (like most webcams), square for the circle.
    public static func size(_ size: MirrorSettings.Size, _ shape: MirrorSettings.Shape) -> CGSize {
        let w = size.width
        return shape == .circle ? CGSize(width: w, height: w) : CGSize(width: w, height: (w * 3 / 4).rounded())
    }

    /// Top-right of the screen, just under the menu bar, where the Mac Belt icon is.
    /// `visible` is the screen's visible frame (bottom-left origin, as AppKit uses).
    public static func frame(in visible: CGRect, size: CGSize, margin: CGFloat = 10) -> CGRect {
        CGRect(x: visible.maxX - size.width - margin, y: visible.maxY - size.height - margin,
               width: size.width, height: size.height)
    }

    /// Corner radius for the shape.
    public static func cornerRadius(_ shape: MirrorSettings.Shape, size: CGSize) -> CGFloat {
        shape == .circle ? min(size.width, size.height) / 2 : 16
    }
}
