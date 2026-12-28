import Foundation

/// Coordinates are in the source frame, before preview cropping.
struct CardRegion {
    let outline: CardOutline?
    let detected: Bool

    init(outline: CardOutline?, detected: Bool = false) {
        self.outline = outline
        self.detected = detected
    }
}

struct CardLocator {
    private var last: (outline: CardOutline, time: TimeInterval, image: CGSize)?

    mutating func locate(_ rectangles: [CardOutline], image: CGSize, viewport: CGSize, at time: TimeInterval,
                         estimate: () -> CardOutline?) throws -> CardRegion {
        let candidates = rectangles.filter { card in
            let view = card.aspectFill(from: image, into: viewport)
            let guide = CardOutline.guide(in: viewport, portrait: view.portrait)
            return (1.30...1.96).contains(card.aspect) && view.area >= guide.width * guide.height * 0.20
                && CGRect(origin: .zero, size: viewport).contains(view.center)
        }
        guard candidates.count <= 1 else {
            last = nil
            throw ScanGuidance.multiple
        }
        if let card = candidates.first {
            let view = card.aspectFill(from: image, into: viewport)
            let guide = CardOutline.guide(in: viewport, portrait: view.portrait)
            if abs(view.center.x - guide.midX) <= guide.width * 0.25,
               abs(view.center.y - guide.midY) <= guide.height * 0.25 {
                last = (card, time, image)
                return CardRegion(outline: card, detected: true)
            }
        }
        // Reuse geometry only, never a previous frame's pixels or match.
        if let last, last.image == image, time >= last.time, time - last.time <= 0.55 {
            return CardRegion(outline: last.outline)
        }
        last = nil
        let card = estimate()
        if let card { last = (card, time, image) }
        return CardRegion(outline: card)
    }
}

/// Look for long parallel edges across the middle of the image. A finger
/// obscuring an end of an edge doesn't affect its middle. Three sides are
/// sufficient to infer the fourth for a roughly front-facing ID-1 card.
enum CardEdges {
    static func estimate(_ pixels: [UInt8], width: Int, height: Int) -> CGRect? {
        guard width >= 32, height >= 32, pixels.count == width * height else { return nil }
        func side(vertical: Bool, sign: Int) -> Int? {
            let length = vertical ? width : height
            let cross = vertical ? height : width
            let span = min(width, height) / 6
            var best = 0, position: Int?
            for offset in (min(width, height) / 9)..<(length / 2 - 2) {
                let axis = length / 2 + sign * offset
                var hits = 0
                for i in (cross / 2 - span)..<(cross / 2 + span) {
                    let index = vertical ? i * width + axis : axis * width + i
                    let step = vertical ? 1 : width
                    if abs(Int(pixels[index + 2 * step]) - Int(pixels[index - 2 * step])) >= 30 {
                        hits += 1
                    }
                }
                if hits > best {
                    best = hits
                    position = axis
                }
            }
            return best >= span ? position : nil
        }
        var left = side(vertical: true, sign: -1), right = side(vertical: true, sign: 1)
        var top = side(vertical: false, sign: -1), bottom = side(vertical: false, sign: 1)
        func infer(_ low: inout Int?, _ high: inout Int?, span: Int, midpoint: Int) {
            guard let edge = low ?? high else { return }
            let target = abs(edge - midpoint) * 2
            let long = Int(Double(span) * 1.586), short = Int(Double(span) / 1.586)
            let length = abs(long - target) < abs(short - target) ? long : short
            if low == nil { low = edge - length }
            if high == nil { high = edge + length }
        }
        if let l = left, let r = right { infer(&top, &bottom, span: r - l, midpoint: height / 2) }
        if let t = top, let b = bottom { infer(&left, &right, span: b - t, midpoint: width / 2) }
        guard let left, let right, let top, let bottom else { return nil }
        let rect = CGRect(x: left, y: top, width: right - left, height: bottom - top)
        guard (1.28...2.0).contains(CardOutline(rect: rect).aspect),
              abs(rect.midX - CGFloat(width) / 2) <= rect.width * 0.25,
              abs(rect.midY - CGFloat(height) / 2) <= rect.height * 0.25 else { return nil }
        return rect
    }
}
