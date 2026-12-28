import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

enum CardPixels {
    static let edge = 224

    #if canImport(CoreGraphics)
    static func prepare(_ image: CGImage, reversed: Bool) throws -> [UInt8] {
        let w = image.width, h = image.height
        guard w > 0, h > 0, w <= 32_000_000 / h,
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: colorSpace,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue |
                                        CGBitmapInfo.byteOrder32Big.rawValue)
        else { throw CardArtFailure.picture }
        let bounds = CGRect(x: 0, y: 0, width: w, height: h)
        context.setFillColor(red: 127.0 / 255, green: 127.0 / 255, blue: 127.0 / 255, alpha: 1)
        context.fill(bounds)
        context.draw(image, in: bounds)
        guard let address = context.data else { throw CardArtFailure.picture }
        return withExtendedLifetime(context) {
            let bytes = UnsafeBufferPointer(start: address.assumingMemoryBound(to: UInt8.self), count: w * h * 4)
            return prepare(rgba: bytes, width: w, height: h, reversed: reversed)
        }
    }
    #endif

    // Pixel centers, rotation and rounding must match the bundled index preprocessing.
    static func prepare(rgba: UnsafeBufferPointer<UInt8>, width w: Int, height h: Int,
                        reversed: Bool) -> [UInt8] {
        let clockwise = h > w
        let width = max(w, h), height = min(w, h)
        func source(_ x: Int, _ y: Int) -> Int {
            let i = clockwise ? (h - 1 - x) * w + y : y * w + x
            return (reversed ? w * h - 1 - i : i) * 4
        }
        func sample(_ index: Int, length: Int, count: Int) -> (Int, Int, Double) {
            let point = (Double(index) + 0.5) * Double(length) / Double(count) - 0.5
            let p = max(0, min(Double(length - 1), point))
            return (Int(p), min(Int(p) + 1, length - 1), p - Double(Int(p)))
        }
        var canvas = [UInt8](repeating: 0, count: edge * edge * 3)
        for y in 0..<edge {
            let (a, b, ty) = sample(y, length: height, count: edge)
            for x in 0..<edge {
                let (l, r, tx) = sample(x, length: width, count: edge)
                let dst = (y * edge + x) * 3
                let tl = source(l, a), tr = source(r, a), bl = source(l, b), br = source(r, b)
                for channel in 0..<3 {
                    let first = Double(rgba[tl + channel]) * (1 - tx) + Double(rgba[tr + channel]) * tx
                    let last = Double(rgba[bl + channel]) * (1 - tx) + Double(rgba[br + channel]) * tx
                    canvas[dst + channel] = UInt8(first * (1 - ty) + last * ty + 0.5)
                }
            }
        }
        return canvas
    }
}
