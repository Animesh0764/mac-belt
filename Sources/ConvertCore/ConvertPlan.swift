import CoreGraphics
import Foundation

/// An image format Mac Belt can write (all built into macOS).
public enum ImageFormat: String, CaseIterable, Codable, Sendable {
    case jpg, png, heic, tiff, gif, avif

    public var title: String { rawValue.uppercased() }
    public var fileExtension: String { rawValue }

    /// The UTType identifier ImageIO writes.
    public var typeIdentifier: String {
        switch self {
        case .jpg: return "public.jpeg"
        case .png: return "public.png"
        case .heic: return "public.heic"
        case .tiff: return "public.tiff"
        case .gif: return "com.compuserve.gif"
        case .avif: return "public.avif"
        }
    }

    /// Can it store transparency? (JPG can't: transparent parts are filled with white.)
    public var supportsAlpha: Bool { self != .jpg }
}

/// What a dropped file is.
public enum FileKind: Equatable, Sendable {
    /// `format` is nil for images macOS can read but not write (WebP, BMP, HEIF variants).
    case image(ImageFormat?)
    case pdf
    case video(isMP4: Bool)
    case unsupported

    public init(fileExtension ext: String) {
        switch ext.lowercased() {
        case "jpg", "jpeg": self = .image(.jpg)
        case "png": self = .image(.png)
        case "heic": self = .image(.heic)
        case "tif", "tiff": self = .image(.tiff)
        case "gif": self = .image(.gif)
        case "avif": self = .image(.avif)
        case "webp", "bmp", "heif": self = .image(nil)
        case "pdf": self = .pdf
        case "mp4": self = .video(isMP4: true)
        case "mov", "m4v": self = .video(isMP4: false)
        default: self = .unsupported
        }
    }

    var isImage: Bool { if case .image = self { return true } else { return false } }
    var isVideo: Bool { if case .video = self { return true } else { return false } }
}

/// One option shown around the Convert button.
public enum ConvertAction: Hashable, Sendable {
    case toImage(ImageFormat)
    /// All the images, in the order dropped, as one PDF.
    case imagesToPDF
    case compressImage
    case pdfToText
    case videoToMP4
    case compressVideo
    case extractAudio

    public var title: String {
        switch self {
        case .toImage(let f): return f.title
        case .imagesToPDF: return "PDF"
        case .compressImage, .compressVideo: return "Compress"
        case .pdfToText: return "Text"
        case .videoToMP4: return "MP4"
        case .extractAudio: return "Audio"
        }
    }

    public var symbol: String {
        switch self {
        case .toImage: return "photo"
        case .imagesToPDF: return "doc.richtext"
        case .compressImage, .compressVideo: return "arrow.down.right.and.arrow.up.left"
        case .pdfToText: return "text.alignleft"
        case .videoToMP4: return "film"
        case .extractAudio: return "waveform"
        }
    }
}

public enum ConvertPlan {
    /// The options for what was dropped. Empty if it's a mix of kinds or nothing usable.
    public static func actions(for files: [URL]) -> [ConvertAction] {
        let kinds = files.map { FileKind(fileExtension: $0.pathExtension) }
        guard !kinds.isEmpty, !kinds.contains(.unsupported) else { return [] }

        if kinds.allSatisfy(\.isImage) {
            // Don't offer "PNG" when every file already is one.
            let formats = Set(kinds.compactMap { if case .image(let f) = $0 { return f } else { return nil } })
            let same: ImageFormat? = formats.count == 1 && !kinds.contains(.image(nil)) ? formats.first : nil
            return ImageFormat.allCases.filter { $0 != same }.map(ConvertAction.toImage) + [.imagesToPDF, .compressImage]
        }
        if kinds.allSatisfy({ $0 == .pdf }) {
            return [.pdfToText]
        }
        if kinds.allSatisfy(\.isVideo) {
            let allMP4 = kinds.allSatisfy { $0 == .video(isMP4: true) }
            return (allMP4 ? [] : [.videoToMP4]) + [.compressVideo, .extractAudio]
        }
        return []
    }

    /// Where a result goes: next to the original, never over an existing file.
    /// "photo.png" → "photo.jpg"; if taken, "photo 2.jpg", "photo 3.jpg"…
    public static func output(for source: URL, fileExtension ext: String, suffix: String? = nil,
                              exists: (URL) -> Bool) -> URL {
        let folder = source.deletingLastPathComponent()
        let base = source.deletingPathExtension().lastPathComponent + (suffix.map { " \($0)" } ?? "")
        var candidate = folder.appendingPathComponent(base).appendingPathExtension(ext)
        var n = 2
        while exists(candidate) || candidate.standardizedFileURL == source.standardizedFileURL {
            candidate = folder.appendingPathComponent("\(base) \(n)").appendingPathExtension(ext)
            n += 1
        }
        return candidate
    }

    /// The name for a combined PDF of several images: "<first> and 3 more.pdf".
    public static func combinedPDFSource(for images: [URL]) -> (URL, String?) {
        guard let first = images.first else { return (URL(fileURLWithPath: "Images"), nil) }
        return (first, images.count > 1 ? "and \(images.count - 1) more" : nil)
    }

    /// "Saved photo.jpg · 2.4 MB → 310 KB" style summary.
    public static func summary(outputs: [URL], before: Int64?, after: Int64?) -> String {
        let name = outputs.count == 1 ? outputs[0].lastPathComponent : "\(outputs.count) files"
        guard let before, let after, before > 0 else { return "Saved \(name)" }
        let f = ByteCountFormatter()
        f.countStyle = .file
        return "Saved \(name) · \(f.string(fromByteCount: before)) → \(f.string(fromByteCount: after))"
    }
}

/// Where the options sit around the button.
public enum RadialLayout {
    /// Offsets from the centre for `count` items on a circle, starting at the top and going
    /// clockwise. AppKit coordinates (y up).
    public static func offsets(count: Int, radius: CGFloat) -> [CGPoint] {
        guard count > 0 else { return [] }
        return (0..<count).map { i in
            let angle = CGFloat.pi / 2 - CGFloat(i) * 2 * .pi / CGFloat(count)
            let x = (radius * cos(angle) * 1000).rounded() / 1000
            let y = (radius * sin(angle) * 1000).rounded() / 1000
            return CGPoint(x: x == 0 ? 0 : x, y: y == 0 ? 0 : y)
        }
    }

    /// A radius that keeps `count` items of `itemSize` from overlapping (at least `minimum`).
    public static func radius(count: Int, itemSize: CGFloat, minimum: CGFloat = 70) -> CGFloat {
        guard count > 1 else { return minimum }
        let needed = (itemSize + 8) / (2 * sin(.pi / CGFloat(count)))
        return max(minimum, needed.rounded(.up))
    }
}

public struct ConvertSettings: Codable, Equatable, Sendable {
    /// The button's centre on screen (AppKit coordinates), or nil for the default spot.
    public var buttonX: Double?
    public var buttonY: Double?
    public var showButton = true

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        buttonX = try? c.decodeIfPresent(Double.self, forKey: .buttonX)
        buttonY = try? c.decodeIfPresent(Double.self, forKey: .buttonY)
        showButton = (try? c.decodeIfPresent(Bool.self, forKey: .showButton)) ?? true
    }
}
