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
        return CardCaptureQuality.issue(in: luminance(horizontal, width: width, height: height), checkBack: checkBack)
    }

    private static func luminance(_ input: CIImage, width: Int, height: Int) -> [UInt8] {
        let image = input.transformed(by: .init(translationX: -input.extent.minX, y: -input.extent.minY))
            .transformed(by: .init(scaleX: CGFloat(width) / input.extent.width,
                                   y: CGFloat(height) / input.extent.height))
        var luma = [UInt8](repeating: 0, count: width * height)
        luma.withUnsafeMutableBytes { buffer in
            guard let address = buffer.baseAddress else { return }
            renderer.render(image, toBitmap: address, rowBytes: width,
                            bounds: CGRect(x: 0, y: 0, width: width, height: height),
                            format: .L8, colorSpace: CGColorSpaceCreateDeviceGray())
        }
        return luma
    }

    static func locate(_ image: CIImage, viewport: CGSize, tracker: inout CardLocator,
                       at time: TimeInterval) throws -> CardRegion {
        let rectangles = (try? outlines(in: image)) ?? []
        return try tracker.locate(rectangles, image: image.extent.size, viewport: viewport, at: time) {
            estimatedOutline(image)
        }
    }

    static func estimatedOutline(_ image: CIImage) -> CardOutline? {
        let size = image.extent.size
        let scale = 240 / max(size.width, size.height)
        let w = Int(size.width * scale), h = Int(size.height * scale)
        // Use the same top-row-first CGImage layout as CardPixels. Edge
        // coordinates must also be comparable to Vision's converted points.
        guard min(w, h) >= 32,
              let small = rendered(image.transformed(by: .init(scaleX: scale, y: scale))) else { return nil }
        var luma = [UInt8](repeating: 0, count: w * h)
        luma.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                    bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                                    bitmapInfo: CGImageAlphaInfo.none.rawValue)
            context?.draw(small, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        guard let rect = CardEdges.estimate(luma, width: w, height: h) else { return nil }
        return CardOutline(rect: rect.applying(.init(scaleX: size.width / CGFloat(w), y: size.height / CGFloat(h))))
    }

    private static func rendered(_ image: CIImage) -> CGImage? {
        renderer.createCGImage(image, from: image.extent, format: .RGBA8,
                               colorSpace: CGColorSpace(name: CGColorSpace.sRGB), deferred: false)
    }

    private static func rejectCodes(_ image: CIImage) throws {
        let codes = VNDetectBarcodesRequest()
        try VNImageRequestHandler(ciImage: image, options: [:]).perform([codes])
        if codes.results?.isEmpty == false { throw ScanGuidance.back }
    }

    // Vision can orient the guide, but the camera always reads exactly the visible frame.
    static func crop(_ image: CIImage, viewport: CGSize, portrait: Bool) throws -> CGImage {
        let rect = CardFraming.guide(image: image.extent.size, viewport: viewport, portrait: portrait)
        let bounds = CGRect(x: image.extent.minX + rect.minX, y: image.extent.maxY - rect.maxY,
                            width: rect.width, height: rect.height).integral.intersection(image.extent)
        guard !bounds.isNull, min(bounds.width, bounds.height) >= 48 else { throw ScanGuidance.invalid }
        return try checkedImage(image.cropped(to: bounds))
    }

    private static func checkedImage(_ image: CIImage) throws -> CGImage {
        let local = image.transformed(by: .init(translationX: -image.extent.minX, y: -image.extent.minY))
        if let issue = quality(local, checkBack: true) { throw issue }
        try rejectCodes(local)
        guard let result = rendered(local) else { throw ScanGuidance.invalid }
        return result
    }

    /// Pick one region before inference. Albums have no guide to constrain the subject.
    static func extract(_ data: Data, viewport: CGSize?, portrait: Bool) throws -> CGImage {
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
        if let viewport {
            return try crop(image, viewport: viewport, portrait: portrait)
        }
        let frame = image.extent
        let cards = ((try? outlines(in: image)) ?? []).filter {
            $0.area > frame.width * frame.height * 0.09 && (1.4...1.8).contains($0.aspect)
        }
        guard cards.count <= 1 else { throw ScanGuidance.multiple }
        if let outline = cards.first, let corrected = try? straighten(image, outline: outline) {
            return try checkedImage(corrected)
        }
        if (1.5...1.68).contains(CardOutline(rect: frame).aspect) {
            return try checkedImage(image)
        }
        return try crop(image, viewport: frame.size, portrait: estimatedOutline(image)?.portrait ?? false)
    }
}
