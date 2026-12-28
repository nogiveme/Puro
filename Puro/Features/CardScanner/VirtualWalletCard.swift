import SwiftUI

/// Original Puro artwork for balances without a physical card. Coordinates
/// follow the 350 × 221 design so the header remains visible when stacked.
struct VirtualWalletCard: View {
    let kind: WalletTemplateKind

    private var palette: (UInt32, UInt32, UInt32) {
        switch kind {
        case .wechat: (0x00584b, 0x40d783, 0xeaffb6)
        case .alipay: (0x072b85, 0x01b6ff, 0x57daff)
        case .unionPay: (0x920c24, 0xeb4940, 0xffc394)
        case .cash: (0xffedcf, 0xd8bb84, 0xf6e3b9)
        }
    }

    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 350, y: size.height / 221)
            let field = Path(CGRect(x: 0, y: 0, width: 350, height: 221))
            let colors = palette
            context.fill(field, with: .linearGradient(
                Gradient(colors: [Color(hex: colors.0), Color(hex: colors.1)]),
                startPoint: .zero, endPoint: CGPoint(x: 350, y: 221)
            ))
            context.fill(field, with: .radialGradient(
                Gradient(colors: [Color(hex: colors.2).opacity(0.72), .clear]),
                center: CGPoint(x: kind == .wechat ? 246 : 310, y: 97), startRadius: 0, endRadius: 170
            ))
            switch kind {
            case .wechat: mountains(in: &context)
            case .alipay, .unionPay: ribbons(in: &context)
            case .cash: rosette(in: &context)
            }
            lines(in: &context)
        }
        .aspectRatio(350 / 221, contentMode: .fit)
        .overlay {
            GeometryReader { size in
                let factor = size.size.width / 350
                HStack(spacing: 8 * factor) {
                    if kind == .cash {
                        Image(systemName: "yensign.circle").appSymbol(.cash(factor))
                    } else {
                        InstitutionIcon(name: kind.institution, symbolName: "wallet.pass", color: .white,
                                        size: 27 * factor)
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack {
                            Text(kind.title).appFont(.listTitle)
                            Spacer()
                            Text(kind.caption).appFont(.badge).tracking(0.8)
                        }
                        Text(kind.title).appFont(.listTitle).lineLimit(1)
                    }
                }
                .padding(.horizontal, 15 * factor)
                .padding(.top, 13 * factor)
                .foregroundStyle(kind == .cash ? Color(hex: 0x60421c) : .white)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(kind.title)
    }

    private func mountains(in context: inout GraphicsContext) {
        context.fill(Path(ellipseIn: CGRect(x: 212, y: 75, width: 64, height: 64)),
                     with: .color(Color(hex: 0xffffda)))
        func ridge(_ points: [CGPoint], _ tint: UInt32) {
            var path = Path()
            path.addLines(points)
            path.addLine(to: CGPoint(x: 350, y: 221))
            path.addLine(to: CGPoint(x: 0, y: 221))
            context.fill(path, with: .color(Color(hex: tint)))
        }
        ridge([.init(x: 0, y: 147), .init(x: 85, y: 108), .init(x: 139, y: 138),
               .init(x: 195, y: 111), .init(x: 239, y: 133), .init(x: 350, y: 85)], 0x80e9a0)
        ridge([.init(x: 0, y: 113), .init(x: 66, y: 91), .init(x: 174, y: 148),
               .init(x: 213, y: 131), .init(x: 250, y: 141), .init(x: 350, y: 109)], 0x3abc88)
        func hill(_ start: CGFloat, via first: CGPoint, to middle: CGPoint, end: CGFloat, tint: UInt32) {
            var path = Path()
            path.move(to: CGPoint(x: 0, y: start))
            path.addQuadCurve(to: middle, control: first)
            path.addQuadCurve(to: CGPoint(x: 350, y: end), control: CGPoint(
                x: 2 * middle.x - first.x, y: 2 * middle.y - first.y))
            path.addLine(to: CGPoint(x: 350, y: 221))
            path.addLine(to: CGPoint(x: 0, y: 221))
            context.fill(path, with: .color(Color(hex: tint)))
        }
        hill(150, via: .init(x: 70, y: 84), to: .init(x: 181, y: 153), end: 120, tint: 0x008b67)
        hill(114, via: .init(x: 79, y: 180), to: .init(x: 169, y: 159), end: 166, tint: 0x005e50)
        hill(199, via: .init(x: 77, y: 153), to: .init(x: 167, y: 187), end: 182, tint: 0x044a42)
        var birds = Path()
        for origin in [CGPoint(x: 124, y: 88), CGPoint(x: 155, y: 72)] {
            birds.move(to: origin)
            birds.addQuadCurve(to: .init(x: origin.x + 9, y: origin.y + 4),
                               control: .init(x: origin.x + 5, y: origin.y - 1))
            birds.addQuadCurve(to: .init(x: origin.x + 19, y: origin.y - 2),
                               control: .init(x: origin.x + 12, y: origin.y - 2))
        }
        context.stroke(birds, with: .color(.white), lineWidth: 1.5)
    }

    private func ribbons(in context: inout GraphicsContext) {
        func band(_ start: CGFloat, _ first: CGPoint, _ second: CGPoint, _ end: CGPoint, _ tint: UInt32) {
            var path = Path()
            path.move(to: .init(x: -20, y: start))
            path.addCurve(to: end, control1: first, control2: second)
            path.addLine(to: .init(x: 350, y: 221))
            path.addLine(to: .init(x: 0, y: 221))
            context.fill(path, with: .color(Color(hex: tint).opacity(0.5)))
        }
        band(128, .init(x: 157, y: 172), .init(x: 221, y: 11), .init(x: 362, y: 40),
             kind == .alipay ? 0x008efe : 0xeb4d47)
        band(164, .init(x: 98, y: 81), .init(x: 259, y: 269), .init(x: 373, y: 50),
             kind == .alipay ? 0x0046d5 : 0xce092f)
        band(189, .init(x: 115, y: 276), .init(x: 205, y: 53), .init(x: 368, y: 163),
             kind == .alipay ? 0x063da9 : 0x760426)
    }

    private func rosette(in context: inout GraphicsContext) {
        var petal = Path()
        petal.move(to: .zero)
        petal.addQuadCurve(to: .init(x: 0, y: -73), control: .init(x: -75, y: -37))
        petal.addQuadCurve(to: .zero, control: .init(x: 75, y: -109))
        var stamp = context
        stamp.translateBy(x: 242, y: 125)
        for _ in 0..<82 {
            stamp.stroke(petal, with: .color(Color(hex: 0x906431).opacity(0.6)), lineWidth: 0.4)
            stamp.rotate(by: .degrees(360 / 82))
        }
    }

    private func lines(in context: inout GraphicsContext) {
        var path = Path()
        for i in 0..<43 {
            let n = CGFloat(i)
            switch kind {
            case .wechat:
                path.move(to: .init(x: -20, y: 209 + n * 1.6))
                path.addQuadCurve(to: .init(x: 400, y: 197 - n * 0.5), control: .init(x: 190, y: 107 + n * 1.75))
            case .alipay, .unionPay:
                path.move(to: .init(x: -10, y: 146 + n * 1.45))
                path.addCurve(to: .init(x: 388, y: 15 + n * 2), control1: .init(x: 122, y: 64 - n * 2),
                              control2: .init(x: 219, y: 245 + n * 3))
            case .cash:
                path.move(to: .init(x: -16, y: 115 + n * 2))
                path.addQuadCurve(to: .init(x: 372, y: 98 + n * 1.6), control: .init(x: 176, y: 236 - n))
            }
        }
        let ink = kind == .cash ? Color(hex: 0x744b23).opacity(0.2) : Color.white.opacity(kind == .wechat ? 0.14 : 0.55)
        context.stroke(path, with: .color(ink), lineWidth: 0.48)
    }
}
