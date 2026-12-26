@preconcurrency import CoreImage
import ImageIO
import Vision
import CoreGraphics

enum CardImaging {
    // CIContext is reusable across threads. Disabling intermediate caching keeps
    // the preview pipeline independent of any previous personal capture.
    private static let renderer = CIContext(options: [.cacheIntermediates: false])

    static func outlines(in image: CIImage) throws -> [CardOutline] {
        let request = VNDetectRectanglesRequest()
        request.minimumSize = 0.16
        request.minimumAspectRatio = 0.46
        request.maximumAspectRatio = 0.82
        request.minimumConfidence = 0.65
        request.quadratureTolerance = 19
        request.maximumObservations = 8
        try VNImageRequestHandler(ciImage: image, options: [:]).perform([request])
        let size = image.extent.size
        func point(_ p: CGPoint) -> CGPoint {
            CGPoint(x: p.x * size.width, y: (1 - p.y) * size.height)
        }
        let sorted = (request.results ?? []).map {
            CardOutline(topLeft: point($0.topLeft), topRight: point($0.topRight),
                        bottomRight: point($0.bottomRight), bottomLeft: point($0.bottomLeft))
        }.sorted { $0.area > $1.area }
        // Vision often reports both the outer edge and an inset printed border.
        var accepted: [CardOutline] = []
        for candidate in sorted {
            if accepted.contains(where: {
                $0.contains(candidate) || candidate.displacement(from: $0) < min(size.width, size.height) * 0.04
            }) { continue }
            accepted.append(candidate)
        }
        return accepted
    }

    static func straighten(_ image: CIImage, outline: CardOutline) throws -> CIImage {
        func point(_ p: CGPoint) -> CIVector {
            CIVector(x: image.extent.minX + p.x, y: image.extent.maxY - p.y)
        }
        let corrected = image.applyingFilter("CIPerspectiveCorrection", parameters: [
            "inputTopLeft": point(outline.topLeft),
            "inputTopRight": point(outline.topRight),
            "inputBottomRight": point(outline.bottomRight),
            "inputBottomLeft": point(outline.bottomLeft)
        ])
        let rect = corrected.extent
        guard !rect.isInfinite, rect.width > 0, rect.height > 0 else {
            throw ScanGuidance.invalid
        }
        return corrected.transformed(by: .init(translationX: -rect.minX, y: -rect.minY))
    }

    static func quality(_ card: CIImage, checkBack: Bool) -> ScanGuidance? {
        let horizontal = card.extent.width < card.extent.height ? card.oriented(.right) : card
        let width = CardCaptureQuality.width
        let height = CardCaptureQuality.height
        let image = horizontal.transformed(by: .init(
            scaleX: CGFloat(width) / horizontal.extent.width,
            y: CGFloat(height) / horizontal.extent.height
        ))
        var luma = [UInt8](repeating: 0, count: width * height)
        luma.withUnsafeMutableBytes { buffer in
            guard let address = buffer.baseAddress else { return }
            renderer.render(image, toBitmap: address, rowBytes: width,
                            bounds: CGRect(x: 0, y: 0, width: width, height: height),
                            format: .L8, colorSpace: CGColorSpaceCreateDeviceGray())
        }
        return CardCaptureQuality.issue(in: luma, checkBack: checkBack)
    }

    /// Decode one frame in memory, applying EXIF before re-detecting the four
    /// corners. The photo and preview can have different resolutions and crops.
    static func extract(_ data: Data, fromAlbum: Bool) throws -> CGImage {
        guard !data.isEmpty, data.count <= 40 * 1024 * 1024,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int,
              let height = info[kCGImagePropertyPixelHeight] as? Int,
              (128...16384).contains(width), (128...16384).contains(height),
              width * height <= 64_000_000 else { throw ScanGuidance.invalid }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2048,
            kCGImageSourceShouldCache: false
        ]
        guard let raw = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { throw ScanGuidance.invalid }
        let image = CIImage(cgImage: raw)
        let frame = image.extent
        let cards = try outlines(in: image)
        guard cards.count <= 1 else { throw ScanGuidance.multiple }
        let corrected: CIImage
        if let outline = cards.first, outline.area > frame.width * frame.height * 0.09 {
            guard (1.4...1.8).contains(outline.aspect) else { throw ScanGuidance.angle }
            if !fromAlbum {
                let safe = frame.insetBy(dx: 2, dy: 2)
                guard outline.corners.allSatisfy({ safe.contains($0) }) else { throw ScanGuidance.center }
            }
            corrected = try straighten(image, outline: outline)
        } else if fromAlbum && (1.5...1.68).contains(CardOutline(rect: frame).aspect) {
            // Clean bank-app exports can be a single full-bleed card.
            corrected = image
        } else {
            throw ScanGuidance.invalid
        }
        if let issue = quality(corrected, checkBack: true) { throw issue }
        let codes = VNDetectBarcodesRequest()
        try VNImageRequestHandler(ciImage: corrected, options: [:]).perform([codes])
        if codes.results?.isEmpty == false { throw ScanGuidance.back }
        guard let result = renderer.createCGImage(corrected, from: corrected.extent)
        else { throw ScanGuidance.invalid }
        return result
    }
}
