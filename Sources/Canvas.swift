import Foundation
import CoreGraphics

struct CanvasColor: Equatable {
    var r: Double
    var g: Double
    var b: Double
    var a: Double

    static let black = CanvasColor(hex: "#000000")
    static let white = CanvasColor(hex: "#FFFFFF")
    static let clear = CanvasColor(r: 0, g: 0, b: 0, a: 0)

    init(r: Double, g: Double, b: Double, a: Double = 1) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }

    init(rgba: (Double, Double, Double, Double)) {
        self.init(r: rgba.0, g: rgba.1, b: rgba.2, a: rgba.3)
    }

    init(hex: String, alpha: Double = 1) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        if s.count == 3 {
            s = s.map { "\($0)\($0)" }.joined()
        }
        let v = UInt64(s, radix: 16) ?? 0
        self.init(
            r: Double((v >> 16) & 0xff) / 255,
            g: Double((v >> 8) & 0xff) / 255,
            b: Double(v & 0xff) / 255,
            a: alpha)
    }

    func withAlpha(_ alpha: Double) -> CanvasColor {
        CanvasColor(r: r, g: g, b: b, a: a * alpha)
    }

    var cg: CGColor {
        CGColor(srgbRed: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: CGFloat(a))
    }
}

enum CanvasLineCap { case butt, round, square }
enum CanvasLineJoin { case miter, round, bevel }

/// A small Canvas 2D compatible drawing surface. Implements exactly the subset
/// of the CanvasRenderingContext2D API used by the CatCursor renderer, backed
/// either by CoreGraphics or by the Metal rasterizer (original project is MIT licensed).
final class CGCanvas {
    let ctx: CGContext?
    let metal: MetalCanvas?

    @exclusivity(unchecked) var fillColor: CanvasColor = .black
    @exclusivity(unchecked) var strokeColor: CanvasColor = .black
    @exclusivity(unchecked) var globalAlpha: Double = 1
    @exclusivity(unchecked) var lineWidth: Double = 1
    @exclusivity(unchecked) var lineCap: CanvasLineCap = .butt
    @exclusivity(unchecked) var lineJoin: CanvasLineJoin = .miter

    @exclusivity(unchecked) private var path: CGMutablePath? = nil
    private struct State {
        var fill: CanvasColor
        var stroke: CanvasColor
        var alpha: Double
        var width: Double
        var cap: CanvasLineCap
        var join: CanvasLineJoin
    }
    private var stack: [State] = []

    init(_ ctx: CGContext) {
        self.ctx = ctx
        self.metal = nil
        self.path = CGMutablePath()
    }

    init(_ metal: MetalCanvas) {
        self.ctx = nil
        self.metal = metal
        self.path = nil
    }

    // MARK: Styles

    func save() {
        stack.append(State(fill: fillColor, stroke: strokeColor, alpha: globalAlpha, width: lineWidth, cap: lineCap, join: lineJoin))
        if let m = metal { m.save() } else { ctx!.saveGState() }
    }

    func restore() {
        if let s = stack.popLast() {
            fillColor = s.fill; strokeColor = s.stroke; globalAlpha = s.alpha
            lineWidth = s.width; lineCap = s.cap; lineJoin = s.join
        }
        if let m = metal { m.restore() } else { ctx!.restoreGState() }
    }

    // MARK: Transform

    func translate(_ x: Double, _ y: Double) {
        if let m = metal { m.translate(x, y) } else { ctx!.translateBy(x: CGFloat(x), y: CGFloat(y)) }
    }

    func scale(_ x: Double, _ y: Double) {
        if let m = metal { m.scale(x, y) } else { ctx!.scaleBy(x: CGFloat(x), y: CGFloat(y)) }
    }

    func rotate(_ a: Double) {
        if let m = metal { m.rotate(a) } else { ctx!.rotate(by: CGFloat(a)) }
    }

    // Canvas transform(a, b, c, d, e, f): x' = a*x + c*y + e, y' = b*x + d*y + f.
    func transform(_ a: Double, _ b: Double, _ c: Double, _ d: Double, _ e: Double, _ f: Double) {
        if let m = metal {
            m.transform(a, b, c, d, e, f)
        } else {
            ctx!.concatenate(CGAffineTransform(a: CGFloat(a), b: CGFloat(b), c: CGFloat(c), d: CGFloat(d), tx: CGFloat(e), ty: CGFloat(f)))
        }
    }

    func setTransform(_ a: Double, _ b: Double, _ c: Double, _ d: Double, _ e: Double, _ f: Double) {
        if let m = metal {
            m.setTransform(a, b, c, d, e, f)
        } else {
            let target = CGAffineTransform(a: CGFloat(a), b: CGFloat(b), c: CGFloat(c), d: CGFloat(d), tx: CGFloat(e), ty: CGFloat(f))
            ctx!.concatenate(ctx!.ctm.inverted())
            ctx!.concatenate(target)
        }
    }

    func getTransform() -> CF2 {
        if let m = metal { return m.getTransform() }
        let t = ctx!.ctm
        return CF2(a: Double(t.a), b: Double(t.b), c: Double(t.c), d: Double(t.d), e: Double(t.tx), f: Double(t.ty))
    }

    // MARK: Path building

    func beginPath() {
        if let m = metal {
            m.beginPath()
        } else {
            path = CGMutablePath()
        }
    }

    func moveTo(_ x: Double, _ y: Double) {
        if let m = metal { m.moveTo(x, y) } else { path!.move(to: CGPoint(x: x, y: y)) }
    }

    func lineTo(_ x: Double, _ y: Double) {
        if let m = metal { m.lineTo(x, y) } else { path!.addLine(to: CGPoint(x: x, y: y)) }
    }

    func quadraticCurveTo(_ cpx: Double, _ cpy: Double, _ x: Double, _ y: Double) {
        if let m = metal {
            m.quadraticCurveTo(cpx, cpy, x, y)
        } else {
            path!.addQuadCurve(to: CGPoint(x: x, y: y), control: CGPoint(x: cpx, y: cpy))
        }
    }

    func bezierCurveTo(_ cp1x: Double, _ cp1y: Double, _ cp2x: Double, _ cp2y: Double, _ x: Double, _ y: Double) {
        if let m = metal {
            m.bezierCurveTo(cp1x, cp1y, cp2x, cp2y, x, y)
        } else {
            path!.addCurve(
                to: CGPoint(x: x, y: y),
                control1: CGPoint(x: cp1x, y: cp1y),
                control2: CGPoint(x: cp2x, y: cp2y))
        }
    }

    func closePath() {
        if let m = metal { m.closePath() } else { path!.closeSubpath() }
    }

    func arc(_ cx: Double, _ cy: Double, _ r: Double, _ start: Double, _ end: Double, _ anticlockwise: Bool = false) {
        addArc(cx: cx, cy: cy, rx: r, ry: r, rotation: 0, start: start, end: end, anticlockwise: anticlockwise)
    }

    func ellipse(_ cx: Double, _ cy: Double, _ rx: Double, _ ry: Double, _ rotation: Double, _ start: Double, _ end: Double, _ anticlockwise: Bool = false) {
        addArc(cx: cx, cy: cy, rx: rx, ry: ry, rotation: rotation, start: start, end: end, anticlockwise: anticlockwise)
    }

    private func addArc(cx: Double, cy: Double, rx: Double, ry: Double, rotation: Double, start: Double, end: Double, anticlockwise: Bool) {
        if let m = metal {
            m.addArc(cx: cx, cy: cy, rx: rx, ry: ry, rotation: rotation, start: start, end: end, anticlockwise: anticlockwise)
            return
        }
        let tau = 2 * Double.pi
        var sweep = end - start
        if !anticlockwise {
            if sweep >= tau { sweep = tau } else {
                sweep = sweep.truncatingRemainder(dividingBy: tau)
                if sweep < 0 { sweep += tau }
            }
        } else {
            if sweep <= -tau { sweep = -tau } else {
                sweep = sweep.truncatingRemainder(dividingBy: tau)
                if sweep > 0 { sweep -= tau }
            }
        }
        let cr = cos(rotation), sr = sin(rotation)
        func pt(_ t: Double) -> (Double, Double) {
            let c = cos(t), s = sin(t)
            return (cx + rx * c * cr - ry * s * sr, cy + rx * c * sr + ry * s * cr)
        }
        func der(_ t: Double) -> (Double, Double) {
            let c = cos(t), s = sin(t)
            return (-rx * s * cr - ry * c * sr, -rx * s * sr + ry * c * cr)
        }
        let p0 = pt(start)
        if !path!.isEmpty {
            let cur = path!.currentPoint
            if abs(Double(cur.x) - p0.0) > 1e-9 || abs(Double(cur.y) - p0.1) > 1e-9 {
                path!.addLine(to: CGPoint(x: p0.0, y: p0.1))
            }
        } else {
            path!.move(to: CGPoint(x: p0.0, y: p0.1))
        }
        if abs(sweep) < 1e-12 { return }
        let segments = max(1, Int(ceil(abs(sweep) / (Double.pi / 2))))
        let dt = sweep / Double(segments)
        let h = 4.0 / 3.0 * tan(dt / 4)
        var a0 = start
        for _ in 0..<segments {
            let a1 = a0 + dt
            let q0 = pt(a0), q1 = pt(a1)
            let d0 = der(a0), d1 = der(a1)
            let c1 = (q0.0 + d0.0 * h, q0.1 + d0.1 * h)
            let c2 = (q1.0 - d1.0 * h, q1.1 - d1.1 * h)
            path!.addCurve(
                to: CGPoint(x: q1.0, y: q1.1),
                control1: CGPoint(x: c1.0, y: c1.1),
                control2: CGPoint(x: c2.0, y: c2.1))
            a0 = a1
        }
    }

    // MARK: Painting

    func fill() {
        if let m = metal {
            m.fill(color: fillColor, alpha: globalAlpha)
            return
        }
        let ctx = ctx!
        ctx.saveGState()
        ctx.setAlpha(CGFloat(clamp(globalAlpha)))
        ctx.setFillColor(fillColor.cg)
        ctx.addPath(path!)
        ctx.fillPath(using: .winding)
        ctx.restoreGState()
    }

    func stroke() {
        if let m = metal {
            m.stroke(color: strokeColor, alpha: globalAlpha, width: lineWidth, cap: lineCap, join: lineJoin)
            return
        }
        let ctx = ctx!
        ctx.saveGState()
        ctx.setAlpha(CGFloat(clamp(globalAlpha)))
        ctx.setStrokeColor(strokeColor.cg)
        ctx.setLineWidth(CGFloat(lineWidth))
        switch lineCap {
        case .butt: ctx.setLineCap(.butt)
        case .round: ctx.setLineCap(.round)
        case .square: ctx.setLineCap(.square)
        }
        switch lineJoin {
        case .miter: ctx.setLineJoin(.miter)
        case .round: ctx.setLineJoin(.round)
        case .bevel: ctx.setLineJoin(.bevel)
        }
        ctx.addPath(path!)
        ctx.strokePath()
        ctx.restoreGState()
    }

    func clip() {
        if let m = metal {
            m.clip()
            return
        }
        let ctx = ctx!
        ctx.addPath(path!)
        ctx.clip()
    }

    func clearRect(_ x: Double, _ y: Double, _ w: Double, _ h: Double) {
        if let m = metal {
            m.clearRect(x, y, w, h)
            return
        }
        let ctx = ctx!
        ctx.saveGState()
        ctx.setBlendMode(.clear)
        ctx.fill(CGRect(x: x, y: y, width: w, height: h))
        ctx.restoreGState()
    }

    func draw(operations: (CGCanvas) -> Void) {
        operations(self)
    }
}
