// The four menu-bar drawings: one tent, more or less lit. Vector, 18 pt, template.
import AppKit
import BivouacCore

enum TentIcon {
    static let side: CGFloat = 18

    static func image(_ state: Overall) -> NSImage {
        let image = NSImage(size: NSSize(width: side, height: side), flipped: true) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            draw(state, in: ctx)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = words(state)
        return image
    }

    /// The state in words, for the tooltip and VoiceOver.
    static func words(_ state: Overall) -> String {
        switch state {
        case .waits: "Une session t’attend"
        case .works: "Au travail, rien ne t’attend"
        case .calm: "Tout est calme"
        case .unknown: "État inconnu"
        }
    }

    // Front gable, then the long side running back to the right. y grows downwards.
    private static let apex = CGPoint(x: 6.25, y: 3.5), left = CGPoint(x: 1, y: 14.4), front = CGPoint(x: 11.5, y: 14.4)
    private static let ridge = CGPoint(x: 13, y: 4), back = CGPoint(x: 17, y: 13)

    static func draw(_ state: Overall, in ctx: CGContext) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)
        ctx.setFillColor(.black)
        ctx.setStrokeColor(.black)
        switch state {
        case .calm:
            outline(ctx)
        case .works:
            outline(ctx)
            // The flap is open and the light is on inside.
            polygon(ctx, [CGPoint(x: 6.25, y: 7.4), CGPoint(x: 9.1, y: 14.4), CGPoint(x: 3.4, y: 14.4)])
            ctx.fillPath()
        case .waits:
            // A solid mass, a touch larger; only the open door is cut out.
            polygon(ctx, [CGPoint(x: 6, y: 2.6), CGPoint(x: 13.5, y: 3.2), CGPoint(x: 17.8, y: 13.6), CGPoint(x: 12, y: 15), CGPoint(x: 0.2, y: 15)])
            polygon(ctx, [CGPoint(x: 6.1, y: 8), CGPoint(x: 8.6, y: 15), CGPoint(x: 3.6, y: 15)])
            ctx.fillPath(using: .evenOdd)
        case .unknown:
            // Never read: the tent is only pegged out, dot by dot, around a question whose own dot is one of the pegs.
            for (x, y) in pegs { dot(ctx, CGPoint(x: x, y: y), 0.85) }
            ctx.setLineWidth(1.5)
            ctx.addArc(center: CGPoint(x: 9, y: 8.5), radius: 1.75, startAngle: .pi * 1.02, endAngle: .pi * 2.33, clockwise: false)
            ctx.addLine(to: CGPoint(x: 9, y: 11.2))
            ctx.strokePath()
            dot(ctx, CGPoint(x: 9, y: 14), 1)
        }
    }

    private static func outline(_ ctx: CGContext) {
        ctx.setLineWidth(1.2)
        polygon(ctx, [left, apex, front])
        ctx.strokePath()
        ctx.addLines(between: [apex, ridge, back, front])
        ctx.strokePath()
    }

    private static func polygon(_ ctx: CGContext, _ points: [CGPoint]) {
        ctx.addLines(between: points)
        ctx.closePath()
    }

    private static let pegs: [(CGFloat, CGFloat)] = [
        (1, 14), (2.5, 11), (4, 8), (5, 5.5), (6.5, 3), (10, 3.5), (13, 4), (14.5, 7), (16, 10), (17, 13), (12.5, 14), (5, 14),
    ]

    private static func dot(_ ctx: CGContext, _ c: CGPoint, _ r: CGFloat) {
        ctx.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
    }
}
