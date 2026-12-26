import Foundation

/// Luminance only. The small buffer is discarded with the frame; no text recognition.
enum CardCaptureQuality {
    static let width = 160
    static let height = 100

    static func issue(in luma: [UInt8], checkBack: Bool) -> ScanGuidance? {
        guard luma.count == width * height else { return .invalid }
        let total = luma.reduce(0) { $0 + Int($1) }
        guard total / luma.count > 26 else { return .dark }

        // Ignore the rim. A white or silver printed card should not, on its own,
        // count as glare. Look for a contiguous blown-out patch on a darker image.
        var edges = 0
        var blown = 0
        var clipped = 0
        var darkBand = 0
        var previousLight = false
        for y in 3..<(height - 3) {
            var whiteRun = 0
            var dark = 0
            var light = 0
            for x in 3..<(width - 3) {
                let i = y * width + x
                let pixel = Int(luma[i])
                if pixel < 45 { dark += 1 }
                if pixel > 105 { light += 1 }
                if pixel >= 250 {
                    whiteRun += 1
                    clipped += 1
                    if whiteRun >= 16 { blown += 1 }
                } else {
                    whiteRun = 0
                }
                let contrast = abs(4 * pixel - Int(luma[i - 1]) - Int(luma[i + 1])
                                   - Int(luma[i - width]) - Int(luma[i + width]))
                if contrast >= 44 { edges += 1 }
            }
            if checkBack {
                // A stripe has contrasting print on both sides. A uniformly
                // dark front or a dark top/bottom border does not qualify.
                if dark >= width - 15 {
                    darkBand += 1
                } else if light > width / 3 {
                    if previousLight, (9...31).contains(darkBand) { return .back }
                    darkBand = 0
                    previousLight = true
                } else if dark < width / 2 {
                    darkBand = 0
                    previousLight = false
                }
            }
        }
        if blown > 750, clipped < luma.count / 2, total / luma.count < 175 {
            return .glare
        }
        if edges < 44 { return .blur }
        return nil
    }
}
