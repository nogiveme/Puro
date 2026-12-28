import Foundation

/// Corners in top-left, clockwise order. Coordinates are in the supplied image or view.
struct CardOutline: Equatable, Sendable {
    let topLeft: CGPoint
    let topRight: CGPoint
    let bottomRight: CGPoint
    let bottomLeft: CGPoint

    init(topLeft: CGPoint, topRight: CGPoint, bottomRight: CGPoint, bottomLeft: CGPoint) {
        self.topLeft = topLeft
        self.topRight = topRight
        self.bottomRight = bottomRight
        self.bottomLeft = bottomLeft
    }

    init(rect: CGRect) {
        self.init(
            topLeft: CGPoint(x: rect.minX, y: rect.minY), topRight: CGPoint(x: rect.maxX, y: rect.minY),
            bottomRight: CGPoint(x: rect.maxX, y: rect.maxY), bottomLeft: CGPoint(x: rect.minX, y: rect.maxY)
        )
    }

    var corners: [CGPoint] { [topLeft, topRight, bottomRight, bottomLeft] }

    var center: CGPoint {
        let sum = corners.reduce(CGPoint.zero) { CGPoint(x: $0.x + $1.x, y: $0.y + $1.y) }
        return CGPoint(x: sum.x / 4, y: sum.y / 4)
    }

    var area: CGFloat {
        let a = topLeft.x - bottomRight.x, b = topLeft.y - bottomRight.y
        let c = topRight.x - bottomLeft.x, d = topRight.y - bottomLeft.y
        return abs(a * d - b * c) / 2
    }

    private var width: CGFloat { (distance(topLeft, topRight) + distance(bottomLeft, bottomRight)) / 2 }
    private var height: CGFloat { (distance(topLeft, bottomLeft) + distance(topRight, bottomRight)) / 2 }
    var portrait: Bool { height > width }
    var aspect: CGFloat { max(width, height) / max(1, min(width, height)) }

    func displacement(from old: CardOutline) -> CGFloat {
        zip(corners, old.corners).map { distance($0, $1) }.max() ?? 0
    }

    /// A chip or an inset decorative frame can be detected as a second
    /// rectangle. Keep overlapping cards distinct whenever any corner lies
    /// outside the larger quadrilateral.
    func contains(_ other: CardOutline) -> Bool {
        let points = corners
        return other.corners.allSatisfy { point in
            points.indices.allSatisfy { i in
                let start = points[i], end = points[(i + 1) % 4]
                let cross = (end.x - start.x) * (point.y - start.y)
                    - (end.y - start.y) * (point.x - start.x)
                return cross >= 0
            }
        }
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

    func aspectFill(from image: CGSize, into preview: CGSize) -> CardOutline {
        let scale = max(preview.width / image.width, preview.height / image.height)
        let dx = (preview.width - image.width * scale) / 2
        let dy = (preview.height - image.height * scale) / 2
        func point(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * scale + dx, y: p.y * scale + dy) }
        return CardOutline(
            topLeft: point(topLeft), topRight: point(topRight),
            bottomRight: point(bottomRight), bottomLeft: point(bottomLeft)
        )
    }

    static func guide(in viewport: CGSize, portrait: Bool) -> CGRect {
        let aspect: CGFloat = portrait ? 1 / 1.586 : 1.586
        let width = min(viewport.width, viewport.height * aspect) * 0.91
        let height = width / aspect
        return CGRect(x: (viewport.width - width) / 2, y: (viewport.height - height) / 2,
                      width: width, height: height)
    }
}

enum CardFraming {
    /// Invert the preview layer's aspect-fill transform. Vision and the edge
    /// detector both use top-left coordinates, including in rotated photos.
    static func guide(image: CGSize, viewport: CGSize, portrait: Bool) -> CGRect {
        let scale = max(viewport.width / image.width, viewport.height / image.height)
        let guide = CardOutline.guide(in: viewport, portrait: portrait)
        return CGRect(x: (image.width - guide.width / scale) / 2,
                      y: (image.height - guide.height / scale) / 2,
                      width: guide.width / scale, height: guide.height / scale)
    }

    static func zoom(_ requested: CGFloat, minimum: CGFloat, maximum: CGFloat, wide: CGFloat) -> CGFloat {
        max(minimum, min(requested, maximum, wide * 3))
    }

    static func zoomOut(for card: CardOutline, viewport: CGSize, current: CGFloat, minimum: CGFloat) -> CGFloat? {
        let guide = CardOutline.guide(in: viewport, portrait: card.portrait)
        let fill = sqrt(card.area / (guide.width * guide.height))
        guard fill > 1.06, current > minimum + 0.01 else { return nil }
        return max(minimum, current * 0.94 / fill)
    }
}

enum ScanGuidance: String, Sendable, Error {
    case align = "对准银行卡正面即可自动识别"
    case multiple = "请只放一张银行卡"
    case dark = "光线太暗，请移到明亮处"
    case glare = "卡面有反光，请避开直射光"
    case focusing = "正在对焦"
    case blur = "卡面模糊，请轻点卡面或稍微拉远"
    case back = "请翻到银行卡正面"
    case hold = "正在识别卡面"
    case capturing = "正在核对卡面"
    case invalid = "请露出银行标志和主要图案"
}

struct CardCaptureProgress: Sendable, Equatable {
    let guidance: ScanGuidance
    var fraction: Double = 0
    var portrait = false

    var ready: Bool { guidance == .capturing }
}

/// Only agreement between independent video frames can open the review screen.
/// Once a card is stable, an uncertain result ends the scan without another capture.
struct CardCaptureGate {
    enum Decision: Equatable {
        case scanning(CardCaptureProgress)
        case review
        case unmatched
    }

    static func canReview(_ match: CardArtMatch) -> Bool {
        !match.choices.isEmpty && match.similarity >= CardIndex.minimumSimilarity
    }

    private var previousID: String?
    private var previousStrong = false
    private var consistentFrames = 0
    private var reviewableFrames = 0
    private var last = -Double.infinity
    private var anchor: CardOutline?
    private var stableFrames = 0
    private var stableSince = 0.0

    mutating func sample(_ match: CardArtMatch, at time: TimeInterval,
                         card: CardOutline?, detected: Bool, viewport: CGSize) -> Decision {
        if time <= last || time - last > 1.2 { self = Self() }
        last = time
        let portrait = card?.portrait ?? false
        let guide = CardOutline.guide(in: viewport, portrait: portrait)
        if let card {
            if let anchor, card.displacement(from: anchor) < min(guide.width, guide.height) * 0.05 {
                stableFrames += 1
            } else {
                anchor = card
                stableFrames = 1
                stableSince = time
            }
        } else {
            anchor = nil
            stableFrames = 0
        }

        // Agreement replaces the need for a visible border. A weak frame
        // never contributes to the streak of reviewable observations.
        let id = match.choices.first?.artworkID
        let repeated = id != nil && id == previousID
        let reviewable = Self.canReview(match)
        let strong = reviewable && (card != nil || match.similarity >= 0.75)
        consistentFrames = id == nil ? 0 : (repeated ? consistentFrames + 1 : 1)
        reviewableFrames = reviewable ? (repeated ? reviewableFrames + 1 : 1) : 0
        if (repeated && strong && previousStrong) || reviewableFrames >= 3 { return .review }

        previousID = id
        previousStrong = strong
        if consistentFrames >= 4 || (stableFrames >= 4 && time - stableSince >= 0.8) {
            return .unmatched
        }
        let guidance: ScanGuidance = reviewable || detected ? .hold : .align
        let progress = max(strong ? 0.5 : 0, Double(reviewableFrames) / 3)
        return .scanning(CardCaptureProgress(guidance: guidance, fraction: progress, portrait: portrait))
    }
}
