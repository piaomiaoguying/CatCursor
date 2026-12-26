import Foundation

// Effects overlay and public CatRig.draw entry (original `VV`, `YV`).

struct LetterGlyph {
    let advance: Double
    let strokes: [[(Double, Double)]]
}

extension CatRig {
    static let letterGlyphs: [String: LetterGlyph] = [
        "M": LetterGlyph(advance: 10.6, strokes: [[(0.2, 10.3), (0.9, 0.1), (4.7, 6.6), (8.5, -0.3), (9.5, 10)]]),
        "E": LetterGlyph(advance: 6.6, strokes: [
            [(6.3, 0.2), (0.5, 0), (0, 9.8), (6.6, 10.1)],
            [(-0.3, 5.1), (5.3, 4.6)],
        ]),
        "O": LetterGlyph(advance: 9.4, strokes: [[(5.4, -0.2), (1.5, 0.9), (-0.1, 5.2), (1.8, 9.4), (5.2, 10.1), (8.8, 8), (9.3, 4), (7.3, 0.6), (4, 0.1)]]),
        "W": LetterGlyph(advance: 12.0, strokes: [[(0, -0.2), (2.8, 10.1), (6, 2.6), (8.9, 9.8), (12.1, -0.6)]]),
        "!": LetterGlyph(advance: 1.2, strokes: [
            [(0.9, -0.9), (0.4, 6.3)],
            [(0.1, 9.7), (0.4, 10)],
        ]),
    ]
    static let letterOffsets: [(Double, Double)] = [(-7, 0.7), (4, -0.8), (-3, 0.5), (6, -0.3), (9, -0.9)]

    // Original `VV`.
    func drawFx(_ o: CGCanvas, _ q: Pose, _ layer: String, _ view: [Double]?, _ skel: Skeleton) {
        let fx = q.fx
        if !(fx.zzz > 0.01 || fx.hearts > 0.01 || fx.stars > 0.01 || fx.impactL > 0.01 || fx.impactR > 0.01 || fx.purr > 0.01 || fx.meow > 0.01) {
            return
        }
        let e = ((fx.phase.truncatingRemainder(dividingBy: 1)) + 1).truncatingRemainder(dividingBy: 1)
        let allowFront = layer != "back"
        let allowBack = layer != "front"
        let twoPi = 2 * Double.pi
        o.save()
        let h = project(skel.head)
        let baseAlpha = o.globalAlpha

        // Stars
        if fx.stars > 0.01 {
            let radius = 24 * (0.7 + 0.3 * fx.stars)
            let cy = skel.head.y + 40
            var pts: [V3] = []
            for idx in 0..<5 {
                let s = (Double(idx) / 5 + e) * twoPi
                pts.append(V3(skel.head.x + cos(s) * radius, cy + 1.5 * sin(s * 2), skel.head.z + sin(s) * radius))
            }
            pts.sort { $0.z < $1.z }
            for p in pts {
                if p.z < skel.head.z ? !allowBack : !allowFront { continue }
                let u = project(p)
                let m = 4.1 * (0.85 + (0.15 * (p.z - skel.head.z) / radius)) * mix(0.4, 1, fx.stars)
                o.globalAlpha = baseAlpha * clamp(fx.stars * 1.5, 0, 1)
                sticker(o, {
                    o.beginPath()
                    for d in 0..<10 {
                        let ang = -Double.pi / 2 + Double(d) * Double.pi / 5
                        let k = (d & 1) != 0 ? m * 0.52 : m
                        let px = u.x + cos(ang) * k
                        let py = u.y + sin(ang) * k
                        if d != 0 { o.lineTo(px, py) } else { o.moveTo(px, py) }
                    }
                    o.closePath()
                }, fill: RigConstants.amber, stroke: nil, strokeWidth: 0)
            }
        }

        // Zzz
        if allowFront && fx.zzz > 0.01 {
            for b in 0..<3 {
                let qA = ((e + Double(b) / 3).truncatingRemainder(dividingBy: 1) + 1).truncatingRemainder(dividingBy: 1)
                let i = smooth(0, 0.18, qA) * (1 - smooth(0.72, 1, qA)) * fx.zzz
                if i < 0.02 { continue }
                let size = mix(2.4, 5.4, qA)
                let ex = h.x + 17 + qA * 17 + sin(qA * 7) * 2.2
                let sy = h.y - 20 - qA * 30
                let rot = -0.14 + 0.1 * sin(qA * 6)
                o.globalAlpha = baseAlpha * i
                o.save()
                o.translate(ex, sy)
                o.rotate(rot)
                sticker(o, {
                    o.beginPath()
                    o.moveTo(-size * 0.8, -size)
                    o.lineTo(size * 0.8, -size)
                    o.lineTo(-size * 0.8, size)
                    o.lineTo(size * 0.8, size)
                }, fill: nil, stroke: CanvasColor(hex: "#3a3a3a"), strokeWidth: mix(1.5, 2.2, qA))
                o.restore()
            }
        }

        // Hearts
        if allowFront && fx.hearts > 0.01 {
            for b in 0..<3 {
                let qA = ((e + Double(b) / 3).truncatingRemainder(dividingBy: 1) + 1).truncatingRemainder(dividingBy: 1)
                let i = smooth(0, 0.15, qA) * (1 - smooth(0.7, 1, qA)) * fx.hearts
                if i < 0.02 { continue }
                let side = b == 1 ? -1.0 : 1.0
                let size = mix(2.6, 4.8, smooth(0, 0.5, qA))
                let sx = h.x + side * (22 + 9 * qA + 2.5 * sin(qA * 9 + Double(b)))
                let sy = h.y - 14 - qA * 32
                o.globalAlpha = baseAlpha * i
                o.save()
                o.translate(sx, sy)
                o.rotate(0.16 * sin(qA * 8 + Double(b)))
                o.scale(size, size)
                let heart = {
                    o.beginPath()
                    o.moveTo(0, 1)
                    o.bezierCurveTo(-1.5, -0.05, -1.15, -1.15, -0.5, -1.05)
                    o.bezierCurveTo(-0.2, -1, 0, -0.75, 0, -0.5)
                    o.bezierCurveTo(0, -0.75, 0.2, -1, 0.5, -1.05)
                    o.bezierCurveTo(1.15, -1.15, 1.5, -0.05, 0, 1)
                    o.closePath()
                }
                o.lineJoin = .round
                o.strokeColor = RigConstants.sticker
                o.lineWidth = 2.6 / size
                heart()
                o.stroke()
                o.fillColor = RigConstants.amber
                o.fill()
                o.restore()
            }
        }

        // Meow
        if allowFront && fx.meow > 0.01 {
            drawMeowText(o, skel, fx, view, baseAlpha)
        }

        // Purr waves
        if allowBack && fx.purr > 0.01 {
            let chest = lerpV(skel.chest, skel.head, 0.15)
            let b = project(chest)
            let qA = skel.pelvis.x
            let i = skel.chest.x
            let minX = min(qA - 17, i - 18, h.x - 24)
            let maxX = max(qA + 17, i + 18, h.x + 24)
            o.lineCap = .round
            for side in [-1.0, 1.0] {
                for uIdx in 0..<3 {
                    let m = ((e * 2 + Double(uIdx) / 3).truncatingRemainder(dividingBy: 1) + 1).truncatingRemainder(dividingBy: 1)
                    let d = 29 + m * 11
                    let a = smooth(0, 0.25, m) * (1 - smooth(0.55, 1, m)) * fx.purr
                    if a < 0.02 { continue }
                    o.globalAlpha = baseAlpha * a
                    o.strokeColor = RigConstants.grey
                    o.lineWidth = 1.5
                    let k = 0.3
                    o.beginPath()
                    o.arc(side > 0 ? maxX - 24 : minX + 24, b.y, d,
                          side > 0 ? -k : Double.pi - k,
                          side > 0 ? k : Double.pi + k)
                    o.stroke()
                }
            }
        }

        // Impact lines
        let fwd = skel.xform.dir(V3(0, 0, 1))
        let r = fx.impactL
        let ia = fx.impactR
        let both = r > 0.01 && ia > 0.01
        let drawImpact = fwd.z > 0.1 ? allowFront : allowBack
        if drawImpact {
            let items: [(Double, V3)]
            if both {
                items = [(max(r, ia), lerpV(skel.legFL.foot, skel.legFR.foot, 0.5))]
            } else {
                items = [(r, skel.legFL.foot), (ia, skel.legFR.foot)]
            }
            for (b, foot) in items {
                if b < 0.01 { continue }
                let rootY = q.root.y
                let eRad = (both ? 17 : 11) + (1 - b) * 7
                let sRad = (3 + 5 * b) * (both ? 1.15 : 1)
                let att = atan2(fwd.x, fwd.z)
                o.globalAlpha = baseAlpha * clamp(b * 1.8, 0, 1)
                o.lineCap = .round
                for m in 0...1 {
                    o.beginPath()
                    for d in -2...2 {
                        let u = att + Double(d) * 0.62
                        let k = (d & 1) != 0 ? 0.6 : 1.0
                        let f = sin(u)
                        let v = cos(u)
                        o.moveTo(foot.x + f * eRad, (foot.z + v * eRad) * RigConstants.sinElev - rootY * RigConstants.cosElev)
                        o.lineTo(foot.x + f * (eRad + sRad * k), (foot.z + v * (eRad + sRad * k)) * RigConstants.sinElev - rootY * RigConstants.cosElev)
                    }
                    o.strokeColor = m == 1 ? CanvasColor(hex: "#2b2b2b") : RigConstants.sticker
                    o.lineWidth = m == 1 ? 2 : 4.4
                    o.stroke()
                }
            }
        }
        o.restore()
    }

    // Original `YV` (public draw).
    @discardableResult
    func draw(
        _ o: CGCanvas, _ pose: Pose,
        x: Double = 0, y: Double = 0, scale: Double = 1, view: [Double]? = nil,
        shadow: Bool = true, outline: Bool = true, rim: Bool = true, fx: Bool = true,
        coat explicitCoat: String? = nil
    ) -> Skeleton {
        if let c = explicitCoat, let coat = coats[c] {
            activeCoat = coat
        } else if let coat = coats[coatName] {
            activeCoat = coat
        }
        let q = pose
        var g = scale
        let t = o.getTransform()
        let s = hypot(t.a, t.b)
        g *= s == 0 ? 1 : s
        let hi = g > 3
        let step = hi ? 1 : 2
        let skel = solve(q)
        buildBlobs(skel, q, false)
        if !hi {
            sampleRings(step)
            buildSilhouette(g, step, skel, q, useGPU: o.metal != nil)
        }
        o.save()
        o.translate(x, y)
        o.scale(scale, scale)
        if shadow { drawShadow(o, q, hi) }
        if fx { drawFx(o, q, "back", nil, skel) }
        if hi {
            buildBlobs(skel, q, true)
            sampleRings(step)
            buildSilhouette(g, step, skel, q, useGPU: false)
        }
        if outline {
            o.fillColor = RigConstants.sticker
            o.beginPath()
            extractContoursRaw(xField, dim.outline, 6) { p, n in self.strokeContourPath(o, p, n) }
            o.fill()
        }
        o.fillColor = activeCoat.fur
        o.beginPath()
        extractContoursRaw(xField, 0, 1) { p, n in self.strokeContourPath(o, p, n) }
        o.fill()
        if activeCoat.stripe != nil {
            o.save()
            o.clip()
            drawStripes(o, skel, q, hi)
            o.restore()
            o.beginPath()
            extractContoursRaw(xField, 0, 1) { p, n in self.strokeContourPath(o, p, n) }
        }
        drawFace(o, skel, q, g, hi)
        if rim { drawRim(o, g, skel) }
        if fx {
            var fv: [Double]?
            if let v = view {
                fv = [
                    (v[0] - x) / scale, (v[1] - y) / scale,
                    (v[2] - x) / scale, (v[3] - y) / scale,
                ]
            }
            drawFx(o, q, "front", fv, skel)
        }
        o.restore()
        return skel
    }
}
