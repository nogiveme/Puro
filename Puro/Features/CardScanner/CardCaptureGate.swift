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
    /// The format field of view is measured along the sensor's native horizontal
    /// axis. Account for the preview's aspect-fill crop and both card orientations.
    static func zoom(minimumFocusMM: Int, horizontalFOV: CGFloat, sensor: CGSize,
                     viewport: CGSize, rotated: Bool, maximumZoom: CGFloat) -> CGFloat {
        guard minimumFocusMM > 0, horizontalFOV > 0, horizontalFOV < 180,
              sensor.width > 0, sensor.height > 0, viewport.width > 0, viewport.height > 0,
              maximumZoom > 1 else { return 1 }
        let width = rotated ? sensor.height : sensor.width
        let height = rotated ? sensor.width : sensor.height
        let projectedWidth = sensor.width * max(viewport.width / width, viewport.height / height)
        let guideLength = max(CardOutline.guide(in: viewport, portrait: false).width,
                              CardOutline.guide(in: viewport, portrait: true).height)
        // Keep a standard 85.6 mm card within the guide at least 15% beyond near focus.
        let fieldWidth = 2 * CGFloat(minimumFocusMM) * 1.15 * tan(horizontalFOV * .pi / 360)
        let zoom = fieldWidth / 85.6 * (guideLength * 0.88 / projectedWidth)
        return min(max(1, zoom), maximumZoom, 3)
    }
}

enum ScanGuidance: String, Sendable, Error {
    case align = "请将卡片正面放入框内，露出四角"
    case center = "请将卡片移到框中央，露出四角"
    case closer = "请将镜头靠近一些"
    case farther = "请将镜头稍微移远"
    case multiple = "请只放一张银行卡"
    case angle = "请将镜头对正卡片"
    case dark = "光线太暗，请移到明亮处"
    case glare = "卡面有反光，请避开直射光"
    case focusing = "正在对焦，请保持稳定"
    case blur = "卡面模糊，请稍微拉远或轻点卡面"
    case back = "请翻到银行卡正面"
    case hold = "保持不动，即将自动拍摄"
    case capturing = "已拍摄，正在检查卡面"
    case invalid = "未能读取完整卡面，请重新选择或拍摄"
}

struct CardCaptureProgress: Sendable, Equatable {
    let guidance: ScanGuidance
    var fraction: Double = 0
    var portrait = false

    var ready: Bool { guidance == .capturing }
}

/// All timestamps come from the monotonic video clock. One gate per camera session.
/// Only explicit retry/rotation can re-arm a fired gate.
struct CardCaptureGate {
    private var anchor: CardOutline?
    private var started: TimeInterval = 0
    private var last: TimeInterval = 0
    private var samples = 0
    private(set) var fired = false
    private var portrait = false

    mutating func sample(
        outlines: [CardOutline], viewport: CGSize, at time: TimeInterval,
        focusStable: Bool, manual: Bool = false,
        quality: () -> ScanGuidance?
    ) -> CardCaptureProgress? {
        guard !fired else { return nil }
        guard let card = outlines.first else { return reset(.align) }
        guard outlines.count == 1 else { return reset(.multiple) }
        guard (1.40...1.80).contains(card.aspect) else { return reset(.angle) }
        portrait = card.portrait
        let frame = CardOutline.guide(in: viewport, portrait: portrait)
        guard frame.width > 0, frame.height > 0 else { return reset(.align) }
        let areaFraction = card.area / (frame.width * frame.height)
        guard areaFraction <= 0.95 else { return reset(.farther) }
        guard abs(card.center.x - frame.midX) <= frame.width * 0.08,
              abs(card.center.y - frame.midY) <= frame.height * 0.08,
              card.corners.allSatisfy({ frame.contains($0) }) else { return reset(.center) }
        guard focusStable else { return reset(.focusing) }
        if let issue = quality() { return reset(issue) }
        guard areaFraction >= 0.36 else { return reset(.closer) }

        let threshold = min(frame.width, frame.height) * 0.02
        if let anchor, time > last, time - last <= 0.25,
           card.displacement(from: anchor) < threshold {
            samples += 1
        } else {
            anchor = card
            started = time
            samples = 1
        }
        last = time
        let progress = min(1, (time - started) / 0.5, Double(samples) / 5)
        fired = manual || progress >= 1
        return CardCaptureProgress(guidance: fired ? .capturing : .hold,
                                   fraction: fired ? 1 : progress, portrait: portrait)
    }

    private mutating func reset(_ guidance: ScanGuidance) -> CardCaptureProgress {
        anchor = nil
        samples = 0
        return CardCaptureProgress(guidance: guidance, portrait: portrait)
    }
}
