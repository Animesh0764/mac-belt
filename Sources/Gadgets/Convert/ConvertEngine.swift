@preconcurrency import AVFoundation
import ConvertCore
import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import Vision

enum ConvertError: LocalizedError {
    case unreadable(String)
    case writeFailed(String)
    case noAudio(String)
    case exportFailed(String)

    var errorDescription: String? {
        switch self {
        case .unreadable(let name): return "Couldn't open \(name)"
        case .writeFailed(let name): return "Couldn't save \(name)"
        case .noAudio(let name): return "\(name) has no sound"
        case .exportFailed(let why): return why
        }
    }
}

/// Does the conversions. Results go next to the originals, which are never changed.
protocol ConvertEngine: Sendable {
    /// Returns the files it wrote.
    func run(_ action: ConvertAction, on files: [URL]) async throws -> [URL]
}

struct SystemConvertEngine: ConvertEngine {
    /// Compressed images are at most this many pixels on their long side.
    static let compressMaxPixels = 2560
    static let compressQuality = 0.6

    func run(_ action: ConvertAction, on files: [URL]) async throws -> [URL] {
        switch action {
        case .toImage(let format):
            return try await background { try files.map { try Self.convertImage($0, to: format) } }
        case .compressImage:
            return try await background { try files.map { try Self.compressImage($0) } }
        case .imagesToPDF:
            return try await background { [try Self.imagesToPDF(files)] }
        case .pdfToText:
            return try await background { try files.map { try Self.pdfToText($0) } }
        case .videoToMP4:
            var out: [URL] = []
            for f in files { out.append(try await Self.export(f, preset: AVAssetExportPresetHighestQuality, type: .mp4, ext: "mp4", suffix: nil)) }
            return out
        case .compressVideo:
            var out: [URL] = []
            for f in files {
                out.append(try await Self.export(f, preset: AVAssetExportPresetHEVC1920x1080, type: .mp4, ext: "mp4", suffix: "(compressed)"))
            }
            return out
        case .extractAudio:
            var out: [URL] = []
            for f in files { out.append(try await Self.extractAudio(f)) }
            return out
        }
    }

    private func background<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async { cont.resume(with: Result { try work() }) }
        }
    }

    private static func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    // MARK: - Images

    /// The first frame, upright (EXIF rotation applied), optionally scaled down.
    static func loadImage(_ url: URL, maxPixels: Int? = nil) throws -> CGImage {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(src) > 0 else {
            throw ConvertError.unreadable(url.lastPathComponent)
        }
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        let w = props?[kCGImagePropertyPixelWidth] as? Int ?? 0
        let h = props?[kCGImagePropertyPixelHeight] as? Int ?? 0
        let longSide = max(w, h, 1)
        var options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: min(maxPixels ?? longSide, longSide),
        ]
        options[kCGImageSourceShouldCacheImmediately] = true
        guard let image = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) else {
            throw ConvertError.unreadable(url.lastPathComponent)
        }
        return image
    }

    static func hasAlpha(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return false
        default: return true
        }
    }

    /// JPG can't be transparent: put the picture on white so transparent parts don't turn black.
    static func flattenedOnWhite(_ image: CGImage) -> CGImage {
        let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return ctx.makeImage() ?? image
    }

    static func write(_ image: CGImage, as format: ImageFormat, to url: URL, quality: Double? = nil) throws {
        let img = (!format.supportsAlpha && hasAlpha(image)) ? flattenedOnWhite(image) : image
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, format.typeIdentifier as CFString, 1, nil) else {
            throw ConvertError.writeFailed(url.lastPathComponent)
        }
        var props: [CFString: Any] = [:]
        if let quality { props[kCGImageDestinationLossyCompressionQuality] = quality }
        CGImageDestinationAddImage(dest, img, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            try? FileManager.default.removeItem(at: url)
            throw ConvertError.writeFailed(url.lastPathComponent)
        }
    }

    static func convertImage(_ url: URL, to format: ImageFormat) throws -> URL {
        let image = try loadImage(url)
        let out = ConvertPlan.output(for: url, fileExtension: format.fileExtension, exists: exists)
        try write(image, as: format, to: out, quality: format == .jpg || format == .heic || format == .avif ? 0.9 : nil)
        return out
    }

    /// Smaller file: long side at most 2560 px, re-saved at 60% quality. Keeps transparency
    /// (as HEIC) when the picture has any; otherwise saves JPG.
    static func compressImage(_ url: URL) throws -> URL {
        let image = try loadImage(url, maxPixels: compressMaxPixels)
        let format: ImageFormat = hasAlpha(image) ? .heic : .jpg
        let out = ConvertPlan.output(for: url, fileExtension: format.fileExtension, suffix: "(compressed)", exists: exists)
        try write(image, as: format, to: out, quality: compressQuality)
        return out
    }

    /// One page per image, each page the size of its image.
    static func imagesToPDF(_ urls: [URL]) throws -> URL {
        let (source, suffix) = ConvertPlan.combinedPDFSource(for: urls)
        let out = ConvertPlan.output(for: source, fileExtension: "pdf", suffix: suffix, exists: exists)
        var box = CGRect.zero
        guard let ctx = CGContext(out as CFURL, mediaBox: &box, nil) else { throw ConvertError.writeFailed(out.lastPathComponent) }
        for url in urls {
            let image = try loadImage(url)
            var page = CGRect(x: 0, y: 0, width: image.width, height: image.height)
            ctx.beginPage(mediaBox: &page)
            ctx.draw(image, in: page)
            ctx.endPage()
        }
        ctx.closePDF()
        return out
    }

    // MARK: - PDF

    /// The PDF's text. Pages with no text layer (scans, photos of pages) are read with
    /// Apple's on-device text recognition.
    static func pdfToText(_ url: URL) throws -> URL {
        guard let doc = PDFDocument(url: url) else { throw ConvertError.unreadable(url.lastPathComponent) }
        var pages: [String] = []
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i) else { continue }
            let text = (page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            pages.append(text.isEmpty ? ocr(page) : text)
        }
        let out = ConvertPlan.output(for: url, fileExtension: "txt", exists: exists)
        do {
            try pages.joined(separator: "\n\n").write(to: out, atomically: true, encoding: .utf8)
        } catch {
            throw ConvertError.writeFailed(out.lastPathComponent)
        }
        return out
    }

    static func ocr(_ page: PDFPage) -> String {
        let bounds = page.bounds(for: .mediaBox)
        let scale: CGFloat = 2
        let w = Int(bounds.width * scale), h = Int(bounds.height * scale)
        guard w > 0, h > 0,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return "" }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.scaleBy(x: scale, y: scale)
        page.draw(with: .mediaBox, to: ctx)
        guard let image = ctx.makeImage() else { return "" }
        // The older model first: the newest one is broken on some macOS builds (see Text Grab).
        for level in [VNRequestTextRecognitionLevel.accurate, .fast] {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = level
            if level == .accurate { request.revision = VNRecognizeTextRequestRevision2 }
            request.usesLanguageCorrection = true
            if (try? VNImageRequestHandler(cgImage: image, options: [:]).perform([request])) != nil {
                // Top to bottom.
                let lines = (request.results ?? []).sorted { $0.boundingBox.maxY > $1.boundingBox.maxY }
                return lines.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
            }
        }
        return ""
    }

    // MARK: - Video

    static func export(_ url: URL, preset: String, type: AVFileType, ext: String, suffix: String?) async throws -> URL {
        let asset = AVURLAsset(url: url)
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
            throw ConvertError.unreadable(url.lastPathComponent)
        }
        let out = ConvertPlan.output(for: url, fileExtension: ext, suffix: suffix, exists: exists)
        session.outputURL = out
        session.outputFileType = type
        session.shouldOptimizeForNetworkUse = true
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously { cont.resume() }
        }
        guard session.status == .completed else {
            try? FileManager.default.removeItem(at: out)
            throw ConvertError.exportFailed(session.error?.localizedDescription ?? "Couldn't convert \(url.lastPathComponent)")
        }
        return out
    }

    static func extractAudio(_ url: URL) async throws -> URL {
        let asset = AVURLAsset(url: url)
        let audio = try await asset.loadTracks(withMediaType: .audio)
        guard !audio.isEmpty else { throw ConvertError.noAudio(url.lastPathComponent) }
        return try await export(url, preset: AVAssetExportPresetAppleM4A, type: .m4a, ext: "m4a", suffix: nil)
    }
}
