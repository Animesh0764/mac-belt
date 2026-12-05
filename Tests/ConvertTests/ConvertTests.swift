import AppKit
@preconcurrency import AVFoundation
import CoreText
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import XCTest
@testable import BeltKit
@testable import ConvertCore
@testable import ConvertGadget

// MARK: - Core

final class ConvertPlanTests: XCTestCase {
    private func urls(_ names: String...) -> [URL] { names.map { URL(fileURLWithPath: "/tmp/\($0)") } }

    func testKinds() {
        XCTAssertEqual(FileKind(fileExtension: "JPEG"), .image(.jpg))
        XCTAssertEqual(FileKind(fileExtension: "webp"), .image(nil))
        XCTAssertEqual(FileKind(fileExtension: "pdf"), .pdf)
        XCTAssertEqual(FileKind(fileExtension: "MOV"), .video(isMP4: false))
        XCTAssertEqual(FileKind(fileExtension: "docx"), .unsupported)
    }

    func testImageOptionsSkipTheFormatItAlreadyIs() {
        let a = ConvertPlan.actions(for: urls("a.png", "b.png"))
        XCTAssertFalse(a.contains(.toImage(.png)))
        XCTAssertTrue(a.contains(.toImage(.jpg)))
        XCTAssertEqual(a.suffix(2), [.imagesToPDF, .compressImage])
        // Mixed formats, or one macOS can't write: every format is offered.
        XCTAssertTrue(ConvertPlan.actions(for: urls("a.png", "b.jpg")).contains(.toImage(.png)))
        XCTAssertEqual(ConvertPlan.actions(for: urls("a.webp")).filter { if case .toImage = $0 { return true }; return false }.count, 6)
    }

    func testPDFAndVideoOptions() {
        XCTAssertEqual(ConvertPlan.actions(for: urls("a.pdf")), [.pdfToText])
        XCTAssertEqual(ConvertPlan.actions(for: urls("a.mov")), [.videoToMP4, .compressVideo, .extractAudio])
        XCTAssertEqual(ConvertPlan.actions(for: urls("a.mp4")), [.compressVideo, .extractAudio], "already MP4")
    }

    func testMixesAndUnknownFilesGetNothing() {
        XCTAssertEqual(ConvertPlan.actions(for: urls("a.png", "b.pdf")), [])
        XCTAssertEqual(ConvertPlan.actions(for: urls("a.zip")), [])
        XCTAssertEqual(ConvertPlan.actions(for: []), [])
    }

    func testOutputNamesNeverOverwrite() {
        let src = URL(fileURLWithPath: "/x/photo.png")
        XCTAssertEqual(ConvertPlan.output(for: src, fileExtension: "jpg", exists: { _ in false }).path, "/x/photo.jpg")
        let taken: Set<String> = ["/x/photo.jpg", "/x/photo 2.jpg"]
        XCTAssertEqual(ConvertPlan.output(for: src, fileExtension: "jpg", exists: { taken.contains($0.path) }).path, "/x/photo 3.jpg")
        XCTAssertEqual(ConvertPlan.output(for: src, fileExtension: "png", exists: { _ in false }).path, "/x/photo 2.png",
                       "never the original itself")
        XCTAssertEqual(ConvertPlan.output(for: src, fileExtension: "jpg", suffix: "(compressed)", exists: { _ in false }).path,
                       "/x/photo (compressed).jpg")
        let (first, suffix) = ConvertPlan.combinedPDFSource(for: urls("a.png", "b.png", "c.png"))
        XCTAssertEqual(first.lastPathComponent, "a.png")
        XCTAssertEqual(suffix, "and 2 more")
    }

    func testSummary() {
        let out = [URL(fileURLWithPath: "/x/photo.jpg")]
        XCTAssertEqual(ConvertPlan.summary(outputs: out, before: nil, after: nil), "Saved photo.jpg")
        let s = ConvertPlan.summary(outputs: out, before: 2_400_000, after: 310_000)
        XCTAssertTrue(s.hasPrefix("Saved photo.jpg · 2.4 MB → 310 KB"), s)
        XCTAssertEqual(ConvertPlan.summary(outputs: out + out, before: nil, after: nil), "Saved 2 files")
    }

    func testRadialLayoutStartsAtTheTopClockwise() {
        let p = RadialLayout.offsets(count: 4, radius: 10)
        XCTAssertEqual(p, [CGPoint(x: 0, y: 10), CGPoint(x: 10, y: 0), CGPoint(x: 0, y: -10), CGPoint(x: -10, y: 0)])
        XCTAssertEqual(RadialLayout.offsets(count: 0, radius: 10), [])
        // Eight 52-pt bubbles need more room than the minimum.
        XCTAssertGreaterThan(RadialLayout.radius(count: 8, itemSize: 52), 70)
        XCTAssertEqual(RadialLayout.radius(count: 1, itemSize: 52), 70)
    }

    func testSettingsDecode() throws {
        let s = try JSONDecoder().decode(ConvertSettings.self, from: Data(#"{"buttonX":"oops"}"#.utf8))
        XCTAssertNil(s.buttonX)
        XCTAssertTrue(s.showButton)
    }
}

// MARK: - Real conversions, on files in a temp folder

final class ConvertEngineTests: XCTestCase {
    private var dir: URL!
    private let engine = SystemConvertEngine()

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("macbelt-convert-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    // Helpers

    private func bitmap(_ w: Int, _ h: Int, alpha: Bool = false, draw: (CGContext) -> Void) -> CGImage {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: (alpha ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue)!
        draw(ctx)
        return ctx.makeImage()!
    }

    @discardableResult
    private func save(_ image: CGImage, _ name: String, type: String, props: [CFString: Any] = [:]) throws -> URL {
        let url = dir.appendingPathComponent(name)
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return url
    }

    private func info(_ url: URL) throws -> (type: String, width: Int, height: Int) {
        let src = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let props = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any])
        return (CGImageSourceGetType(src) as String? ?? "", props[kCGImagePropertyPixelWidth] as! Int,
                props[kCGImagePropertyPixelHeight] as! Int)
    }

    private func pixel(_ url: URL, x: Int, y: Int) throws -> (r: UInt8, g: UInt8, b: UInt8) {
        let src = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let img = try XCTUnwrap(CGImageSourceCreateImageAtIndex(src, 0, nil))
        var data = [UInt8](repeating: 0, count: 4)
        let ctx = CGContext(data: &data, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(img, in: CGRect(x: -x, y: -(img.height - 1 - y), width: img.width, height: img.height))
        return (data[0], data[1], data[2])
    }

    private func photo(_ name: String, _ w: Int = 400, _ h: Int = 300) throws -> URL {
        let img = bitmap(w, h) { ctx in
            var seed: UInt64 = 42
            for y in stride(from: 0, to: h, by: 4) {
                for x in stride(from: 0, to: w, by: 4) {
                    seed = seed &* 6364136223846793005 &+ 1442695040888963407
                    let n = CGFloat(seed >> 56) / 255
                    ctx.setFillColor(CGColor(srgbRed: CGFloat(x) / CGFloat(w), green: n, blue: CGFloat(y) / CGFloat(h), alpha: 1))
                    ctx.fill(CGRect(x: x, y: y, width: 4, height: 4))
                }
            }
        }
        return try save(img, name, type: UTType.jpeg.identifier, props: [kCGImageDestinationLossyCompressionQuality: 0.95])
    }

    // Images

    func testJPGToEveryFormat() async throws {
        let src = try photo("photo.jpg")
        for format in ImageFormat.allCases where format != .jpg {
            let out = try await engine.run(.toImage(format), on: [src])
            XCTAssertEqual(out.map(\.lastPathComponent), ["photo.\(format.fileExtension)"])
            let i = try info(out[0])
            XCTAssertEqual(i.type, format.typeIdentifier, "\(format)")
            XCTAssertEqual([i.width, i.height], [400, 300], "\(format)")
        }
    }

    func testTransparentPNGToJPGGetsAWhiteBackground() async throws {
        let png = try save(bitmap(100, 100, alpha: true) { ctx in
            ctx.clear(CGRect(x: 0, y: 0, width: 100, height: 100))
            ctx.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
            ctx.fill(CGRect(x: 30, y: 30, width: 40, height: 40))
        }, "logo.png", type: UTType.png.identifier)
        let out = try await engine.run(.toImage(.jpg), on: [png])[0]
        let corner = try pixel(out, x: 2, y: 2)
        XCTAssertGreaterThan(corner.r, 240, "transparent became white, not black")
        XCTAssertGreaterThan(corner.b, 240)
        let middle = try pixel(out, x: 50, y: 50)
        XCTAssertGreaterThan(middle.r, 200)
        XCTAssertLessThan(middle.g, 60)
    }

    func testCameraRotationIsApplied() async throws {
        // Stored 40×20 with "rotate 90°" in its metadata, as phones do: it's really 20×40.
        let src = try save(bitmap(40, 20) { $0.setFillColor(.white); $0.fill(CGRect(x: 0, y: 0, width: 40, height: 20)) },
                           "rotated.jpg", type: UTType.jpeg.identifier, props: [kCGImagePropertyOrientation: 6])
        let out = try await engine.run(.toImage(.png), on: [src])[0]
        let i = try info(out)
        XCTAssertEqual([i.width, i.height], [20, 40])
    }

    func testConvertingTwiceNeverOverwrites() async throws {
        let src = try photo("photo.jpg")
        let first = try await engine.run(.toImage(.png), on: [src])[0]
        let second = try await engine.run(.toImage(.png), on: [src])[0]
        XCTAssertEqual(first.lastPathComponent, "photo.png")
        XCTAssertEqual(second.lastPathComponent, "photo 2.png")
    }

    func testCompressShrinksAndCapsTheSize() async throws {
        let src = try photo("big.jpg", 4000, 3000)
        let out = try await engine.run(.compressImage, on: [src])[0]
        XCTAssertEqual(out.lastPathComponent, "big (compressed).jpg")
        let i = try info(out)
        XCTAssertEqual([i.width, i.height], [2560, 1920])
        let before = try XCTUnwrap(src.resourceValues(forKeys: [.fileSizeKey]).fileSize)
        let after = try XCTUnwrap(out.resourceValues(forKeys: [.fileSizeKey]).fileSize)
        XCTAssertLessThan(after, before / 2)
    }

    func testCompressKeepsTransparency() async throws {
        let png = try save(bitmap(50, 50, alpha: true) { $0.clear(CGRect(x: 0, y: 0, width: 50, height: 50)) },
                           "icon.png", type: UTType.png.identifier)
        let out = try await engine.run(.compressImage, on: [png])[0]
        XCTAssertEqual(out.pathExtension, "heic")
    }

    func testImagesToOnePDF() async throws {
        let files = [try photo("a.jpg"), try photo("b.jpg", 300, 400), try photo("c.jpg")]
        let out = try await engine.run(.imagesToPDF, on: files)
        XCTAssertEqual(out.map(\.lastPathComponent), ["a and 2 more.pdf"])
        let doc = try XCTUnwrap(PDFDocument(url: out[0]))
        XCTAssertEqual(doc.pageCount, 3)
        XCTAssertEqual(doc.page(at: 1)?.bounds(for: .mediaBox).size, CGSize(width: 300, height: 400))
    }

    func testUnreadableImage() async throws {
        let bad = dir.appendingPathComponent("broken.png")
        try Data("not an image".utf8).write(to: bad)
        do {
            _ = try await engine.run(.toImage(.jpg), on: [bad])
            XCTFail("should throw")
        } catch {
            XCTAssertEqual(error.localizedDescription, "Couldn't open broken.png")
        }
    }

    // PDF

    private func pdf(_ name: String, draw: (CGContext) -> Void) throws -> URL {
        let url = dir.appendingPathComponent(name)
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        ctx.beginPDFPage(nil)
        draw(ctx)
        ctx.endPDFPage()
        ctx.closePDF()
        return url
    }

    private func drawText(_ text: String, in ctx: CGContext, size: CGFloat = 28) {
        let attr = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: size), .foregroundColor: NSColor.black])
        ctx.textPosition = CGPoint(x: 72, y: 700)
        CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
    }

    func testPDFWithTextLayer() async throws {
        let src = try pdf("notes.pdf") { drawText("Quarterly numbers look great", in: $0) }
        let out = try await engine.run(.pdfToText, on: [src])[0]
        XCTAssertEqual(out.lastPathComponent, "notes.txt")
        XCTAssertTrue(try String(contentsOf: out, encoding: .utf8).contains("Quarterly numbers look great"))
    }

    func testScannedPDFIsReadOnDevice() async throws {
        // A page that's only a picture of text, like a scan.
        let picture = bitmap(1200, 300) { ctx in
            ctx.setFillColor(.white)
            ctx.fill(CGRect(x: 0, y: 0, width: 1200, height: 300))
            let attr = NSAttributedString(string: "Scanned invoice total", attributes: [.font: NSFont.systemFont(ofSize: 72)])
            ctx.textPosition = CGPoint(x: 40, y: 120)
            CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
        }
        let src = try pdf("scan.pdf") { $0.draw(picture, in: CGRect(x: 0, y: 400, width: 612, height: 153)) }
        XCTAssertEqual(PDFDocument(url: src)?.page(at: 0)?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "", "",
                       "no text layer")
        let out = try await engine.run(.pdfToText, on: [src])[0]
        let text = try String(contentsOf: out, encoding: .utf8).lowercased()
        XCTAssertTrue(text.contains("invoice"), text)
    }

    // Video

    /// A one-second 320×240 H.264 .mov, with a tone as its sound if `withSound`.
    private func makeVideo(_ name: String, withSound: Bool) async throws -> URL {
        let silent = dir.appendingPathComponent("silent-\(name)")
        let writer = try AVAssetWriter(outputURL: silent, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 240,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 320, kCVPixelBufferHeightKey as String: 240,
        ])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<30 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, 320, 240, kCVPixelFormatType_32BGRA, nil, &buffer)
            let pb = try XCTUnwrap(buffer)
            CVPixelBufferLockBaseAddress(pb, [])
            memset(CVPixelBufferGetBaseAddress(pb), Int32(frame * 8), CVPixelBufferGetDataSize(pb))
            CVPixelBufferUnlockBaseAddress(pb, [])
            adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
        guard withSound else { return silent }

        // Add a tone as the sound track.
        let tone = dir.appendingPathComponent("tone.caf")
        let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
        let file = try AVAudioFile(forWriting: tone, settings: format.settings)
        let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44100)!
        pcm.frameLength = 44100
        for i in 0..<44100 { pcm.floatChannelData![0][i] = 0.3 * sin(Float(i) * 2 * .pi * 440 / 44100) }
        try file.write(from: pcm)

        let comp = AVMutableComposition()
        let videoAsset = AVURLAsset(url: silent), audioAsset = AVURLAsset(url: tone)
        let v = try await videoAsset.loadTracks(withMediaType: .video)[0]
        let a = try await audioAsset.loadTracks(withMediaType: .audio)[0]
        let range = CMTimeRange(start: .zero, duration: CMTime(value: 1, timescale: 1))
        try comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)!.insertTimeRange(range, of: v, at: .zero)
        try comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)!.insertTimeRange(range, of: a, at: .zero)
        let out = dir.appendingPathComponent(name)
        let export = try XCTUnwrap(AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality))
        export.outputURL = out
        export.outputFileType = .mov
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in export.exportAsynchronously { c.resume() } }
        XCTAssertEqual(export.status, .completed, export.error?.localizedDescription ?? "")
        return out
    }

    private func tracks(_ url: URL, _ type: AVMediaType) async throws -> Int {
        try await AVURLAsset(url: url).loadTracks(withMediaType: type).count
    }

    func testVideoToMP4CompressAndSound() async throws {
        let mov = try await makeVideo("clip.mov", withSound: true)

        let mp4 = try await engine.run(.videoToMP4, on: [mov])[0]
        XCTAssertEqual(mp4.lastPathComponent, "clip.mp4")
        let mp4Tracks = try await tracks(mp4, .video)
        XCTAssertEqual(mp4Tracks, 1)

        let small = try await engine.run(.compressVideo, on: [mov])[0]
        XCTAssertEqual(small.lastPathComponent, "clip (compressed).mp4")
        let smallTracks = try await tracks(small, .video)
        XCTAssertEqual(smallTracks, 1)

        let sound = try await engine.run(.extractAudio, on: [mov])[0]
        XCTAssertEqual(sound.lastPathComponent, "clip.m4a")
        let audioTracks = try await tracks(sound, .audio)
        let videoTracks = try await tracks(sound, .video)
        XCTAssertEqual(audioTracks, 1)
        XCTAssertEqual(videoTracks, 0)
    }

    func testVideoWithoutSound() async throws {
        let mov = try await makeVideo("quiet.mov", withSound: false)
        do {
            _ = try await engine.run(.extractAudio, on: [mov])
            XCTFail("should throw")
        } catch {
            XCTAssertEqual(error.localizedDescription, "silent-quiet.mov has no sound")
        }
    }
}

// MARK: - Gadget

@MainActor
private final class FakeButton: ConvertButtonPresenting {
    var isShown = false
    var center: CGPoint?
    var shownAt: [CGPoint?] = []
    var phases: [ConvertPhase] = []
    var onDrop: (([URL]) -> Void)?
    var onClick: (() -> Void)?
    var onMoved: ((CGPoint) -> Void)?
    var onChoose: ((ConvertAction) -> Void)?
    var onCancel: (() -> Void)?
    func show(at center: CGPoint?) { isShown = true; shownAt.append(center); self.center = center }
    func hide() { isShown = false }
    func update(_ phase: ConvertPhase) { phases.append(phase) }
}

private final class FakeEngine: ConvertEngine, @unchecked Sendable {
    var runs: [(ConvertAction, [URL])] = []
    var fail: Error?
    func run(_ action: ConvertAction, on files: [URL]) async throws -> [URL] {
        runs.append((action, files))
        if let fail { throw fail }
        return files.map { $0.deletingPathExtension().appendingPathExtension("out") }
    }
}

@MainActor
final class ConvertGadgetTests: XCTestCase {
    private var dir: URL!
    private var button: FakeButton!
    private var engine: FakeEngine!

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("macbelt-convertg-\(UUID().uuidString)")
        button = FakeButton()
        engine = FakeEngine()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private func makeGadget(start: Bool = true) throws -> ConvertGadget {
        let ui = BeltUI()
        ui.toastsEnabled = false
        let ctx = GadgetContext(id: "convert", store: SettingsStore(directory: dir), hotkeys: HotkeyCenter(),
                                permissions: PermissionBroker(), events: EventBus(), ui: ui)
        let g = ConvertGadget(context: ctx)
        g.button = button
        g.engine = engine
        g.chooseFiles = { [] }
        g.reveal = { _ in }
        g.fileSize = { $0.pathExtension == "out" ? 300_000 : 2_000_000 }
        if start { try g.start() }
        return g
    }

    private let images = [URL(fileURLWithPath: "/x/a.png"), URL(fileURLWithPath: "/x/b.png")]

    func testButtonShowsWhenOnAndHidesWhenOff() throws {
        let g = try makeGadget()
        XCTAssertTrue(button.isShown)
        g.stop()
        XCTAssertFalse(button.isShown)
        XCTAssertNil(button.onDrop)
    }

    func testDropOffersOptionsAndChoosingConverts() async throws {
        let g = try makeGadget()
        button.onDrop?(images)
        XCTAssertEqual(g.phase, .choosing(ConvertPlan.actions(for: images)))
        await g.convert(.toImage(.jpg), images)
        XCTAssertEqual(engine.runs.first?.0, .toImage(.jpg))
        XCTAssertEqual(engine.runs.first?.1, images)
        XCTAssertEqual(g.phase, .idle)
        XCTAssertEqual(g.lastMessage, "Saved 2 files")
        XCTAssertTrue(g.menuItems().contains { $0.title == "Show Last Result in Finder" })
        g.stop()
    }

    func testChoosingFromTheRingRunsInTheBackground() async throws {
        let g = try makeGadget()
        button.onDrop?([images[0]])
        button.onChoose?(.compressImage)
        if case .working = g.phase {} else { XCTFail("shows it's working") }
        for _ in 0..<50 where g.phase != .idle { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(g.phase, .idle)
        XCTAssertTrue(g.lastMessage?.hasPrefix("Saved a.out · 2 MB → 300 KB") ?? false, g.lastMessage ?? "")
        g.stop()
    }

    func testMixedDropExplains() throws {
        let g = try makeGadget()
        button.onDrop?([images[0], URL(fileURLWithPath: "/x/doc.pdf")])
        XCTAssertEqual(g.phase, .idle)
        XCTAssertEqual(g.lastMessage, "Convert works with images, PDFs and videos, one kind at a time")
        g.stop()
    }

    func testCancelForgetsTheFiles() throws {
        let g = try makeGadget()
        button.onDrop?(images)
        button.onCancel?()
        XCTAssertEqual(g.phase, .idle)
        button.onChoose?(.imagesToPDF)
        XCTAssertTrue(engine.runs.isEmpty)
        g.stop()
    }

    func testErrorsAreShown() async throws {
        engine.fail = ConvertError.noAudio("clip.mov")
        let g = try makeGadget()
        await g.convert(.extractAudio, [URL(fileURLWithPath: "/x/clip.mov")])
        XCTAssertEqual(g.lastMessage, "clip.mov has no sound")
        XCTAssertEqual(g.phase, .idle)
        g.stop()
    }

    func testClickingPicksFiles() throws {
        let g = try makeGadget()
        g.chooseFiles = { [URL(fileURLWithPath: "/x/v.mov")] }
        button.onClick?()
        XCTAssertEqual(g.phase, .choosing([.videoToMP4, .compressVideo, .extractAudio]))
        g.stop()
    }

    func testButtonPositionAndVisibilityAreRemembered() throws {
        let g = try makeGadget()
        button.onMoved?(CGPoint(x: 500, y: 300))
        g.setButtonVisible(false)
        XCTAssertFalse(button.isShown)
        g.stop()

        button = FakeButton()
        let g2 = try makeGadget()
        XCTAssertFalse(button.isShown, "stays hidden")
        g2.setButtonVisible(true)
        XCTAssertEqual(button.shownAt.last, CGPoint(x: 500, y: 300))
        g2.stop()
    }

    func testOffMeansOff() throws {
        let g = try makeGadget()
        g.stop()
        g.dropped(images)
        g.pickFiles()
        XCTAssertEqual(g.phase, .idle)
        XCTAssertTrue(engine.runs.isEmpty)
    }

    func testStartStopHundredTimesLeavesNothingBehind() throws {
        for _ in 0..<100 {
            let g = try makeGadget()
            _ = g.menuItems()
            g.stop()
            XCTAssertFalse(button.isShown)
            XCTAssertNil(button.onChoose)
        }
        XCTAssertTrue(engine.runs.isEmpty)
    }
}
