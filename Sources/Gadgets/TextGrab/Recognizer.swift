import CoreGraphics
import Foundation
import TextGrabCore
import Vision

/// What OCR found in an image.
struct OCRResult: Equatable, Sendable {
    var lines: [RecognizedLine]
    /// QR code / barcode payloads.
    var codes: [String]
    /// Apple's newest text model failed or was very slow, so it's best skipped on this macOS build.
    var newestModelTrouble = false
}

protocol TextRecognizer: Sendable {
    /// `skipNewestModel`: go straight to the older, reliable model (see `VisionRecognizer`).
    func recognize(_ image: CGImage, readCodes: Bool, skipNewestModel: Bool) async throws -> OCRResult
}

/// Apple's on-device text recognition (Vision). Nothing leaves your Mac.
///
/// On some macOS builds (seen on 27.0.1) Vision's newest text model recompiles for about a
/// minute in every new process, then fails on every request after the first. The previous
/// model version works and is cached, so we fall back to it, and the gadget remembers to
/// skip the newest one until macOS is updated.
struct VisionRecognizer: TextRecognizer {
    enum Model: CaseIterable {
        /// The newest model (revision 3 today), with automatic language detection.
        case newest
        /// Revision 2: English and the main European languages, Chinese.
        case revision2
        /// Quick, less accurate. Last resort.
        case fast
    }

    /// Slower than this counts as trouble (normally it's well under a second).
    static let slowSeconds: TimeInterval = 10

    func recognize(_ image: CGImage, readCodes: Bool, skipNewestModel: Bool) async throws -> OCRResult {
        try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                cont.resume(with: Result { try Self.recognizeNow(image, readCodes: readCodes, skipNewestModel: skipNewestModel) })
            }
        }
    }

    static func recognizeNow(_ image: CGImage, readCodes: Bool, skipNewestModel: Bool) throws -> OCRResult {
        var trouble = false
        var lastError: Error?
        for model in Model.allCases where !(model == .newest && skipNewestModel) {
            let start = Date()
            do {
                var result = try run(image, readCodes: readCodes, model: model)
                if model == .newest, Date().timeIntervalSince(start) > slowSeconds { trouble = true }
                result.newestModelTrouble = trouble
                return result
            } catch {
                if model == .newest { trouble = true }
                lastError = error
            }
        }
        throw lastError ?? CocoaError(.featureUnsupported)
    }

    static func run(_ image: CGImage, readCodes: Bool, model: Model) throws -> OCRResult {
        let text = VNRecognizeTextRequest()
        switch model {
        case .newest:
            text.recognitionLevel = .accurate
            text.usesLanguageCorrection = true
            text.automaticallyDetectsLanguage = true
        case .revision2:
            text.revision = VNRecognizeTextRequestRevision2
            text.recognitionLevel = .accurate
            text.usesLanguageCorrection = true
        case .fast:
            text.recognitionLevel = .fast
        }
        var requests: [VNRequest] = [text]
        let barcodes = VNDetectBarcodesRequest()
        if readCodes { requests.append(barcodes) }

        try VNImageRequestHandler(cgImage: image, options: [:]).perform(requests)

        let lines: [RecognizedLine] = (text.results ?? []).compactMap { obs in
            guard let s = obs.topCandidates(1).first?.string else { return nil }
            let b = obs.boundingBox  // normalised, origin bottom-left
            return RecognizedLine(s, x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height)
        }
        var codes: [String] = []
        if readCodes {
            for obs in barcodes.results ?? [] {
                if let p = obs.payloadStringValue, !p.isEmpty, !codes.contains(p) { codes.append(p) }
            }
        }
        // A QR code's payload sometimes also shows up as OCR "text" (e.g. printed under it); keep one.
        let filtered = lines.filter { !codes.contains($0.text) }
        return OCRResult(lines: filtered, codes: codes)
    }
}
