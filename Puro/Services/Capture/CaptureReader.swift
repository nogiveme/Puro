import Foundation
import CryptoKit
import ImageIO
import Vision

enum CaptureReader {
    /// The image and full OCR output never become part of the persisted draft.
    static func read(_ data: Data) async throws -> CaptureDraft {
        try Task.checkCancellation()
        guard !data.isEmpty, data.count <= 20 * 1024 * 1024 else { throw CaptureError.size }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) == 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { throw CaptureError.invalidImage }
        guard (1...16_384).contains(width), (1...16_384).contains(height),
              width * height <= 50_000_000 else { throw CaptureError.size }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 3000
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw CaptureError.invalidImage
        }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        try Task.checkCancellation()

        let boxes = (request.results ?? []).flatMap(cells)
        let fingerprint = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return try CaptureParser.parse(boxes, fingerprint: fingerprint)
    }

    /// Vision can return adjacent headers or prices as one line. Ask for actual
    /// word positions rather than assigning the same width to each field.
    private static func cells(_ observation: VNRecognizedTextObservation) -> [CaptureBox] {
        guard let candidate = observation.topCandidates(1).first else { return [] }
        let text = candidate.string
        let words = text.split(whereSeparator: \.isWhitespace)
        let original = [box(text, observation.boundingBox)]
        guard (2...12).contains(words.count) else { return original }
        var result: [CaptureBox] = []
        for word in words {
            guard let rect = try? candidate.boundingBox(for: word.startIndex..<word.endIndex),
                  rect.boundingBox.midX > (result.last?.bounds.midX ?? -1) else { return original }
            result.append(box(String(word), rect.boundingBox))
        }
        return result
    }

    private static func box(_ text: String, _ rect: CGRect) -> CaptureBox {
        CaptureBox(text: text, bounds: CGRect(
            x: rect.minX, y: 1 - rect.maxY, width: rect.width, height: rect.height
        ))
    }
}
