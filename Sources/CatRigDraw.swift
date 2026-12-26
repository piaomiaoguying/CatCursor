import Foundation

// Cat rig drawing: silhouette fills, stripes, eyes/mouth, effects.
// Ported from CatCursor `Resources/cat.js` (MIT License).

struct DecalPoint {
    var u = 0.0
    var v = 0.0
    var f = 0.0
    var ok = false
}

struct BandSample {
    var k: Double
    var s: Projected
    var q: P2
    var no: Int
}

extension CatRig {

    // Original `Nq`: append smooth contour loops as quadratic curves to the current path.
    func strokeContourPath(_ o: CGCanvas, _ y: UnsafeMutablePointer<Double>, _ f: Int) {
        if f < 4 { return }
        o.moveTo((y[f - 2] + y[0]) / 2, (y[f - 1] + y[1]) / 2)
        var j = 0
        while j < f {
            let g = (j + 2) % f
            o.quadraticCurveTo(y[j], y[j + 1], (y[j] + y[g]) / 2, (y[j + 1] + y[g + 1]) / 2)
            j += 2
        }
        o.closePath()
    }

    // Original `Lq`: ribbon band along a projected curve.
    func band(_ o: CGCanvas, _ curve: (Double) -> Projected, _ y: Double, _ steps: Int, _ depthMargin: Double, _ taper: Double = 1) {
        var samples: [BandSample] = []
        var cutObs = false
        func eval(_ p: Double) -> BandSample {
            let t = curve(p)
            let r = project(t.p)
            let no: Int
            if t.n.y * RigConstants.sinElev + t.n.z * RigConstants.cosElev < -0.12 {
                no = 1
            } else if depthAt(r.x, r.y, 0) > r.depth + depthMargin {
                no = 2
            } else {
                no = 0
            }
            return BandSample(k: p, s: t, q: r, no: no)
        }
        func bisect(_ p: BandSample, _ t: BandSample) -> (s: BandSample, cut: Bool) {
            var r = p
            var ia = t
            for _ in 0..<4 {
                let b = eval((r.k + ia.k) / 2)
                if b.no != 0 { ia = b } else { r = b }
            }
            return (r, ia.no == 2)
        }
        func flush(_ p: Bool) {
            let n = samples.count
            if n < 2 { samples = []; return }
            var acc = [Double](repeating: 0, count: n)
            for i in 1..<n {
                acc[i] = acc[i - 1] + hypot(samples[i].q.x - samples[i - 1].q.x, samples[i].q.y - samples[i - 1].q.y)
            }
            let total = acc[n - 1]
            let w = smooth(y * 1.4, y * 4, total)
            let b = y * 4
            if w > 0.05 {
                var pos: [P2] = []
                var neg: [P2] = []
                for (i, e) in samples.enumerated() {
                    var u = y * w * (taper != 0 ? pow(max(0, 1 - e.k * e.k), 0.6) : 1)
                    if taper != 0 && cutObs { u *= sqrt(min(1, acc[i] / b)) }
                    if taper != 0 && p { u *= sqrt(min(1, (total - acc[i]) / b)) }
                    let a = project(add(e.s.p, e.s.t, u))
                    let c = project(add(e.s.p, e.s.t, -u))
                    pos.append(P2(x: a.x, y: a.y, depth: a.depth))
                    neg.append(P2(x: c.x, y: c.y, depth: c.depth))
                }
                func quad(_ pts: [P2]) {
                    var s = 1
                    while s < n {
                        o.quadraticCurveTo(pts[s - 1].x, pts[s - 1].y, (pts[s - 1].x + pts[s].x) / 2, (pts[s - 1].y + pts[s].y) / 2)
                        s += 1
                    }
                    o.lineTo(pts[n - 1].x, pts[n - 1].y)
                }
                o.moveTo(pos[0].x, pos[0].y)
                quad(pos)
                let rev = Array(neg.reversed())
                o.lineTo(rev[0].x, rev[0].y)
                quad(rev)
                o.closePath()
            }
            samples = []
        }
        var h: BandSample?
        var step = 0
        while step <= steps {
            let t = eval(Double(step) / Double(steps) * 2 - 1)
            if t.no != 0 {
                if let hv = h, hv.no == 0 {
                    let r = bisect(hv, t)
                    if r.s.k != hv.k { samples.append(r.s) }
                    flush(r.cut)
                }
            } else {
                if let hv = h, hv.no != 0 {
                    let r = bisect(t, hv)
                    cutObs = r.cut
                    if r.s.k != t.k { samples.append(r.s) }
                } else if h == nil {
                    cutObs = false
                }
                samples.append(t)
            }
            h = t
            step += 1
        }
        flush(false)
    }

    // Original `nV`: orange tabby stripes.
    func drawStripes(_ o: CGCanvas, _ skel: Skeleton, _ q: Pose, _ hi: Bool) {
        let xf = skel.xform!
        let steps = hi ? 28 : 16
        o.fillColor = activeCoat.stripe ?? .clear
        o.beginPath()
        func bandAt(_ m: V3, _ d: V3, _ u: V3, _ k: Double, _ f: Double) -> (Double) -> Projected {
            let upv = nrm(add(u, d, -dot(u, d)), .up)
            let ba = cross(d, upv)
            return { uA in
                let aa = uA * f
                let n = add(V3(upv.x * cos(aa), upv.y * cos(aa), upv.z * cos(aa)), ba, sin(aa))
                return Projected(p: add(m, n, k), n: n, t: d)
            }
        }
        func tangent(_ m: V3, _ d: V3, _ u: V3, _ k: Double) -> V3 {
            nrm(bez(m, d, u, min(1, k + 0.05)) - bez(m, d, u, max(0, k - 0.05)), V3(0, 0, 1))
        }
        let a = skel.up
        let c = clamp(pow(28 / max(skel.sl, 8), 0.25), 0.93, 1.13)
        let h = mix(14.8, 19, a) * c
        let p = mix(14.4, 19, a) * c
        let t = mix(14.6, 16.4, a) * c
        for (m, d, u) in [(-0.02, 1.5, 1.9), (0.24, 1.95, 2.1), (0.49, 1.5, 2.1), (0.74, 1.95, 2.1), (0.98, 1.45, 1.9)] {
            let k = bez(skel.pelvis, skel.mid, skel.chest, m)
            let f = (1 - m) * (1 - m) * h + 2 * m * (1 - m) * p + m * m * t
            band(o, bandAt(k, tangent(skel.pelvis, skel.mid, skel.chest, clamp(m, 0, 1)), skel.back, f, d), u, steps, 4)
        }
        let legNames = ["legFL", "legFR", "legBL", "legBR"]
        for name in legNames {
            let d = name == "legFL" ? skel.legFL : name == "legFR" ? skel.legFR : name == "legBL" ? skel.legBL : skel.legBR
            let u = lerpV(d.hip, d.front ? skel.chest : skel.pelvis, 0.22)
            let k = xf.dir(V3(d.side, 0, 0.35))
            let f = V3(
                d.knee.x * 1.7 - (d.hip.x + d.paw.x) * 0.35,
                d.knee.y * 1.7 - (d.hip.y + d.paw.y) * 0.35,
                d.knee.z * 1.7 - (d.hip.z + d.paw.z) * 0.35)
            let v = d.front ? 7.4 : mix(8.6, 12, a)
            let ba = d.front ? 6.4 : mix(7.2, 9.5, a)
            for uA in [0.56, 0.86] {
                let r = (1 - uA) * (1 - uA) * v + 2 * uA * (1 - uA) * ba + uA * uA * 5.1
                band(o, bandAt(bez(u, f, d.paw, uA), tangent(u, f, d.paw, uA), k, r, 1.35), 1.35, 10, 2.5)
            }
        }
        let tail = skel.tail
        let tailN = dim.tailN
        for m in [2.5, 4.7, 6.9, 9.1] {
            let dIdx = Int(floor(m))
            let u = lerpV(tail[dIdx], tail[dIdx + 1], m - Double(dIdx))
            let k = nrm(tail[dIdx + 1] - tail[dIdx], .up)
            let f = V3(0, RigConstants.sinElev, RigConstants.cosElev)
            band(o, bandAt(u, k, f, skel.tailRadius(m), 1.75), 1.25, 10, 2, 0)
        }
        o.fill()
        do {
            let dTip = project(tail[tailN])
            if depthAt(dTip.x, dTip.y, 1 << CatRig.tailPart) < dTip.depth + 1 {
                o.beginPath()
                for u in [10.9, 11.4, 12] {
                    let k = min(tailN - 1, Int(floor(u)))
                    let f = project(lerpV(tail[k], tail[k + 1], u - Double(k)))
                    o.moveTo(f.x + 3.2, f.y)
                    o.arc(f.x, f.y, skel.tailRadius(u) + 0.9, 0, 2 * Double.pi)
                }
                o.fill()
            }
        }
        let sk = dim.skull
        let hp = skel.hp
        let axes = skel.headAxes
        let iv = [nrm(axes.x), nrm(axes.y), nrm(axes.z)]
        func headPoint(_ m: Double, _ d: Double) -> (p: V3, n: V3) {
            let u = sk.0 * sin(m)
            let k = sk.1 * cos(m) * sin(d)
            let f = sk.2 * cos(m) * cos(d)
            let v = u / (sk.0 * sk.0)
            let ba = k / (sk.1 * sk.1)
            let uA = f / (sk.2 * sk.2)
            return (
                hp(u, k, f),
                nrm(add(add(V3(iv[0].x * v, iv[0].y * v, iv[0].z * v), iv[1], ba), iv[2], uA))
            )
        }
        func headBand(_ m: Double, _ d: Double, _ u: Double, _ k: Double, _ f: Double, _ v: Int) {
            band(o, { ba in
                let uA = (ba + 1) / 2
                let aa = headPoint(mix(m, u, uA), mix(d, k, uA))
                let n2 = headPoint(mix(m, u, uA + 0.03), mix(d, k, uA + 0.03))
                return Projected(p: aa.p, n: aa.n, t: nrm(cross(n2.p - aa.p, aa.n)))
            }, f, v, 1.2)
        }
        let sp = 1 - clamp(q.spinner.alpha, 0, 1)
        let savedAlpha = o.globalAlpha
        o.beginPath()
        for m in [1.0, -1.0] {
            headBand(m * 0.98, 0.02, m * 1.5, -0.25, 1.25, 8)
            headBand(m * 0.94, -0.42, m * 1.42, -0.95, 1.2, 8)
            headBand(m * 0.36, 1.85, m * 0.42, 2.75, 1.5, 10)
        }
        headBand(0, 1.75, 0, 2.95, 1.7, 12)
        o.fill()
        if sp > 0.01 {
            o.globalAlpha = savedAlpha * sp
            o.beginPath()
            headBand(0, 0.62, 0, 1.6, 1.7, 12)
            for m in [1.0, -1.0] {
                headBand(m * 0.27, 0.68, m * 0.3, 1.5, 1.5, 12)
            }
            o.fill()
            o.globalAlpha = savedAlpha
        }
    }

    // Original `SV`: spherical decal on the head.
    func makeDecal(_ skel: Skeleton, _ azimuth: Double, _ elevation: Double, _ margin: Double = 0.3) -> (Double, Double) -> DecalPoint {
        let sk = dim.skull
        let hp = skel.hp
        let x = skel.headAxes
        let a = sin(azimuth) * cos(elevation)
        let e = sin(elevation)
        let aa = cos(azimuth) * cos(elevation)
        let c = 1 / sqrt((a / sk.0) * (a / sk.0) + (e / sk.1) * (e / sk.1) + (aa / sk.2) * (aa / sk.2))
        let h = a * c
        let p = e * c
        let t = aa * c
        let r = nrm(V3(h / (sk.0 * sk.0), p / (sk.1 * sk.1), t / (sk.2 * sk.2)))
        let ia = nrm(V3(r.z, 0, -r.x), V3(1, 0, 0))
        let w = cross(r, ia)
        let headScale = body.head
        let skullPartMask = 1 << CatRig.skullPart
        return { b, qA in
            var i = h + ia.x * b + w.x * qA
            var ii = p + ia.y * b + w.y * qA
            var ee = t + ia.z * b + w.z * qA
            let s = 1 / sqrt((i / sk.0) * (i / sk.0) + (ii / sk.1) * (ii / sk.1) + (ee / sk.2) * (ee / sk.2))
            i *= s; ii *= s; ee *= s
            let u = i / (sk.0 * sk.0)
            let m = ii / (sk.1 * sk.1)
            let d = ee / (sk.2 * sk.2)
            let len = hypot3(u, m, d)
            let k = x.x.y * u + x.y.y * m + x.z.y * d
            let f = x.x.z * u + x.y.z * m + x.z.z * d
            let v = hp(i, ii, ee)
            let ba = (k * RigConstants.sinElev + f * RigConstants.cosElev) / len / headScale
            let uA = v.x
            let aa2 = v.z * RigConstants.sinElev - v.y * RigConstants.cosElev
            let n = v.z * RigConstants.cosElev + v.y * RigConstants.sinElev
            return DecalPoint(
                u: uA, v: aa2, f: ba,
                ok: ba > 0.06 && self.depthAt(uA, aa2, skullPartMask) < n + margin)
        }
    }

    // Original `EV`: stroke a decal polyline with variable width.
    func strokeDecal(_ o: CGCanvas, _ pts: [DecalPoint], _ closed: Bool, _ width: Double, _ maxWidth: Double) {
        let g = pts.count
        var sum = 0.0
        var cnt = 0
        for e in pts where e.ok { sum += e.f; cnt += 1 }
        if cnt < 2 { return }
        o.lineWidth = max(maxWidth, width * (0.45 + 0.55 * clamp((sum / Double(cnt)) * 1.15, 0, 1)))
        o.beginPath()
        if closed && cnt == g {
            for (idx, e) in pts.enumerated() {
                if idx != 0 { o.lineTo(e.u, e.v) } else { o.moveTo(e.u, e.v) }
            }
            o.closePath()
        } else {
            var e = 0
            if closed {
                while e < g && pts[e].ok { e += 1 }
                if e >= g { e = 0 }
            }
            var down = false
            for c in 0..<g {
                let h = pts[(e + c) % g]
                if h.ok {
                    if down { o.lineTo(h.u, h.v) } else { o.moveTo(h.u, h.v) }
                    down = true
                } else {
                    down = false
                }
            }
        }
        o.stroke()
    }

    // Original `mV`: eyes, mouth and loading spinner.
    func drawFace(_ o: CGCanvas, _ skel: Skeleton, _ q: Pose, _ scale: Double, _ hi: Bool) {
        let eyes = q.eyes
        let eyeAz = dim.eyeAz
        let minW = 0.95 / scale
        o.lineCap = .round
        o.lineJoin = .round
        let baseAlpha = o.globalAlpha
        let open = clamp(eyes.open, 0, 1.25)
        let happy = clamp(eyes.happy, 0, 1)
        let dizzy = clamp(eyes.dizzy, 0, 1)
        for side in [1.0, -1.0] {
            let decal = makeDecal(skel, side * eyeAz + clamp(eyes.lookX, -1, 1) * 0.09, dim.eyeEl + clamp(eyes.lookY, -1, 1) * 0.09)
            let vis = smooth(0.08, 0.26, decal(0, 0).f)
            if vis <= 0 { continue }
            o.globalAlpha = baseAlpha * vis
            var pts: [DecalPoint] = []
            let lidClose = max(happy, 1 - smooth(0.3, 0.55, open))
            o.strokeColor = (dizzy > 0.5 || lidClose > 0.5) ? activeCoat.lid : activeCoat.eye
            if dizzy > 0.5 {
                let k = hi ? 44 : 30
                let phase = eyes.phase * side
                let v = dim.eyeR + 0.5
                for ba in 0...k {
                    let uA = Double(ba) / Double(k)
                    let aa = uA * 2 * Double.pi * 2.15 + phase
                    let n = v * (0.06 + 0.94 * uA)
                    pts.append(decal(cos(aa) * n * side, sin(aa) * n))
                }
                strokeDecal(o, pts, false, dim.eyeW * 0.92, minW)
                continue
            }
            let iRadius = dim.eyeR * mix(1, 0.75, dizzy * 2)
            let nPts = hi ? 40 : 26
            let s = min(open, 1)
            var u = s > 0.12 ? mix(0.3, 1, (s - 0.12) / 0.88) : mix(-0.5, 0.3, s / 0.12)
            var m = mix(-0.5, -1, min(1, s / 0.3))
            let cut = 0.16 * smooth(0, 0.3, s) * (1 - smooth(0.45, 0.95, s)) * (1 - happy) * side
            if open > 1 {
                u = open
                m = -open
            }
            u = mix(u, 0.62, happy)
            m = mix(m, 0.62, happy)
            let centerY = mix(mix(1.2, 0, s), -2, happy)
            for k in 0..<nPts {
                let f = Double(k) / Double(nPts) * 2 * Double.pi
                let v = sin(f)
                pts.append(decal(
                    cos(f) * iRadius * mix(1, 1.04, max(happy, 1 - s)),
                    centerY + iRadius * ((v > 0 ? u * v : -m * v) - (v > 0 ? cut * cos(f) * v : 0))))
            }
            if let pupil = activeCoat.pupil, lidClose <= 0.5 {
                let okPts = pts.filter { $0.ok }
                if okPts.count > 5 {
                    o.fillColor = pupil
                    o.beginPath()
                    for (idx, p) in okPts.enumerated() {
                        if idx != 0 { o.lineTo(p.u, p.v) } else { o.moveTo(p.u, p.v) }
                    }
                    o.closePath()
                    o.fill()
                }
            }
            strokeDecal(o, pts, true, dim.eyeW * mix(1, 1.12, happy), minW)
        }
        o.globalAlpha = baseAlpha
        let mouthOpen = clamp(q.mouth.open, 0, 1.15)
        if mouthOpen > 0.03 {
            let decal = makeDecal(skel, 0, -0.3, 0.6)
            let vis = smooth(0.06, 0.24, decal(0, 0).f)
            let b = mix(2.8, 8, sqrt(min(1, mouthOpen)))
            let qA = 12.5 * mouthOpen
            func fillShape(_ pairs: [(Double, Double)], _ color: CanvasColor) {
                let pts = pairs.map { decal($0.0, $0.1) }.filter { $0.ok }
                if pts.count < 3 { return }
                o.fillColor = color
                o.beginPath()
                for (idx, p) in pts.enumerated() {
                    if idx != 0 { o.lineTo(p.u, p.v) } else { o.moveTo(p.u, p.v) }
                }
                o.closePath()
                o.fill()
            }
            let iBase = 3.2
            func mouthPt(_ m: Double, _ d: Double) -> (Double, Double) {
                let u = sin(m)
                return (
                    cos(m) * b * d * (u < 0 ? 1 - 0.1 * u * u : 1),
                    iBase - 1.6 * mouthOpen + u * (u > 0 ? 2.2 * mouthOpen : qA) * d
                )
            }
            let steps = hi ? 36 : 22
            let us = (0..<steps).map { Double($0) / Double(steps) * 2 * Double.pi }
            if vis > 0 {
                o.globalAlpha = baseAlpha * vis
                fillShape(us.map { mouthPt($0, 1) }, activeCoat.mouth)
                fillShape(us.map { m in
                    let d = sin(m)
                    let u = iBase - 1.6 * mouthOpen - qA * 0.72 + d * qA * (d > 0 ? 0.26 : 0.2)
                    return (cos(m) * b * 0.62, u)
                }, CanvasColor(hex: "#F2878C"))
                if mouthOpen > 0.35 {
                    for m in [1.0, -1.0] {
                        fillShape([
                            (m * b * 0.74, iBase - 0.5 * mouthOpen),
                            (m * b * 0.34, iBase + 0.3 * mouthOpen),
                            (m * b * 0.52, iBase - 4.2 * mouthOpen),
                        ], .white)
                    }
                }
                o.globalAlpha = baseAlpha
            }
        }
        let spinner = q.spinner
        let rAmt = clamp(spinner.alpha, 0, 1) * smooth(-0.5, -0.15, skel.headAxes.z.y * RigConstants.sinElev + skel.headAxes.z.z * RigConstants.cosElev)
        if rAmt > 0.01 {
            let decal = makeDecal(skel, 0, dim.spinEl, 5)
            let w = dim.spinR
            let b = (dim.spokeL - dim.spokeW) / 2
            let qA = dim.spokeW / 2
            let phase = ((spinner.phase.truncatingRemainder(dividingBy: 1)) + 1).truncatingRemainder(dividingBy: 1)
            for i in 0..<8 {
                let e = Double(i) / 8 * 2 * Double.pi
                let s = sin(e), u = cos(e)
                func spoke(_ ba: Double, _ uA: Double) -> DecalPoint {
                    decal(-(s * ba) - u * uA, u * ba - s * uA)
                }
                let d = spoke(w, 0)
                let vis = d.ok ? smooth(0.16, 0.42, d.f) : 0
                if vis < 0.02 { continue }
                let k = ((phase - Double(i) / 8).truncatingRemainder(dividingBy: 1) + 1).truncatingRemainder(dividingBy: 1)
                let f = smooth(0.12, 0.98, k)
                let v0 = mix(activeCoat.spin0.0, activeCoat.spin1.0, f).rounded() / 255
                let v1 = mix(activeCoat.spin0.1, activeCoat.spin1.1, f).rounded() / 255
                let v2 = mix(activeCoat.spin0.2, activeCoat.spin1.2, f).rounded() / 255
                o.fillColor = CanvasColor(r: v0, g: v1, b: v2, a: rAmt * vis)
                o.beginPath()
                for ba in 0..<14 {
                    let uA = ba < 7 ? 1.0 : -1.0
                    let aa = Double(ba % 7) / 6 * Double.pi - Double.pi / 2 + (uA < 0 ? Double.pi : 0)
                    let n = spoke(w + uA * b + cos(aa) * qA, sin(aa) * qA)
                    if ba != 0 { o.lineTo(n.u, n.v) } else { o.moveTo(n.u, n.v) }
                }
                o.closePath()
                o.fill()
            }
        }
    }

    // Original `AV`: outlined sticker shape.
    func sticker(_ o: CGCanvas, _ pathBuilder: () -> Void, fill: CanvasColor?, stroke: CanvasColor?, strokeWidth: Double) {
        o.lineJoin = .round
        o.lineCap = .round
        o.strokeColor = RigConstants.sticker
        o.lineWidth = (stroke != nil ? strokeWidth : 0) + 2.6
        pathBuilder()
        o.stroke()
        if let fill = fill {
            o.fillColor = fill
            pathBuilder()
            o.fill()
        }
        if let stroke = stroke {
            o.strokeColor = stroke
            o.lineWidth = strokeWidth
            pathBuilder()
            o.stroke()
        }
    }

    // Original `BV`: tapered ink stroke along a polyline.
    func inkPolygon(_ o: CGCanvas, _ pts: [(Double, Double)], _ width: (Double) -> Double) {
        let f = pts.count
        var left: [(Double, Double)] = []
        var right: [(Double, Double)] = []
        for (idx, x) in pts.enumerated() {
            let e = pts[max(0, idx - 1)]
            let a = pts[min(f - 1, idx + 1)]
            let len = hypot(a.0 - e.0, a.1 - e.1)
            let c = len == 0 ? 1 : len
            let h = width(Double(idx) / Double(f - 1)) / 2
            let p = (-(a.1 - e.1) / c) * h
            let t = ((a.0 - e.0) / c) * h
            left.append((x.0 + p, x.1 + t))
            right.append((x.0 - p, x.1 - t))
        }
        o.beginPath()
        let all = left + right.reversed()
        for (idx, x) in all.enumerated() {
            if idx != 0 { o.lineTo(x.0, x.1) } else { o.moveTo(x.0, x.1) }
        }
        o.closePath()
        o.fill()
        for (x, a) in [(pts[0], 0.0), (pts[f - 1], 1.0)] {
            o.beginPath()
            o.arc(x.0, x.1, width(a) / 2, 0, 2 * Double.pi)
            o.fill()
        }
    }

    // Original `kV`: "MEOW!" comic lettering.
    func drawMeowText(_ o: CGCanvas, _ skel: Skeleton, _ fx: FxPose, _ view: [Double]?, _ alpha: Double) {
        let g = clamp(fx.loud, 0, 1)
        let x = clamp(fx.meow, 0, 1)
        let word = body.word + (g > 0.5 ? "!" : "")
        let e = 3.1
        let a = fx.boil * 31
        let c = mix(0.72, 1, g) * mix(0.35, 1, x)
        let letters = CatRig.letterGlyphs
        let h = word.reduce(-e) { $0 + (letters[String($1)]?.advance ?? 0) + e }
        let p = (h / 2 + 10.5) * c
        let t = 13.6 * c
        let r = project(skel.head)
        let ia = clamp((skel.headAxes.z.x / body.head) * 1.5, -1, 1)
        var w = r.x + ia * 24
        var b = r.y - 53.5 - 4 * g
        if let view = view {
            w = clamp(w, view[0] + p + 5, view[2] - p - 5)
            b = clamp(b, view[1] + t + 4.5, view[3])
        }
        func blobPoint(_ d: Double, _ u: Double, _ k: Double, _ f: Double, _ v: Double, _ ba: Double, _ uA: Double) -> (Double, Double) {
            let aa = cos(v), n = sin(v)
            let o2 = 1 + uA * (sin(2 * v + ba) * 0.5 + sin(3 * v + ba * 1.7) * 0.35 + sin(5 * v + ba * 2.3) * 0.18)
            let hh = k > 9 * c ? 0.86 : 1
            return (
                d + (aa < 0 ? -1 : 1) * pow(abs(aa), hh) * k * o2,
                u + (n < 0 ? -1 : 1) * pow(abs(n), hh) * f * o2
            )
        }
        func blob(_ d: Double, _ u: Double, _ k: Double, _ f: Double, _ v: Double, _ ba: Double, _ uA: Double, _ aa: Double) {
            let n: (Double) -> (Double, Double) = { blobPoint(d, u, k, f, $0, v, ba) }
            let o2 = k > 9 * c ? 64 : 24
            let hh = -2.2
            o.fillColor = .white
            o.beginPath()
            for ma in 0..<o2 {
                let pt = n(hh + Double(ma) / Double(o2) * 2 * Double.pi)
                if ma != 0 { o.lineTo(pt.0, pt.1) } else { o.moveTo(pt.0, pt.1) }
            }
            o.closePath()
            o.fill()
            var outline: [(Double, Double)] = []
            for ma in 0...o2 {
                let xx = Double(ma) / Double(o2)
                let gA = hh + xx * (2 * Double.pi + uA)
                let ta = n(gA)
                let na = 1 + ba * 1.5 * (smooth(0.8, 1, xx) - smooth(0.86, 1, 1 - xx) * 0.5)
                outline.append((d + (ta.0 - d) * na, u + (ta.1 - u) * na))
            }
            if k < 9 * c {
                o.strokeColor = .white
                o.lineWidth = aa + 3 * c
                o.stroke()
            }
            o.fillColor = RigConstants.ink
            inkPolygon(o, outline) { ma in
                aa * (0.8 + 0.3 * sin(ma * 9 + v) * sin(ma * 4 + 1))
                    * (0.45 + 0.55 * smooth(0, 0.09, min(ma, 1 - ma)))
            }
        }
        o.globalAlpha = alpha * smooth(0.05, 0.4, x)
        o.lineJoin = .round
        o.lineCap = .round
        let i = r.x + ia * 5
        let eCenter = w + clamp((i - w) * 0.55, -p * 0.62, p * 0.62)
        let s = t * sqrt(1 - pow((eCenter - w) / p, 2)) + 1.2 * c
        let u = clamp(i - eCenter, -8, 8) * c
        blob(eCenter + u * 0.35, b + s + 4.6 * c, 3.9 * c, 3 * c, 1.3 + a, 0.1, 0.4, 1.7 * c)
        blob(eCenter + u, b + s + 11.2 * c, 2.2 * c, 1.8 * c, 4.1 + a, 0.1, 0.4, 1.4 * c)
        blob(w, b, p, t, 0.6 + a * 0.4, 0.045, 0.3, 3 * c)
        o.strokeColor = RigConstants.ink
        var mx = w - (h / 2) * c
        for (idx, ch) in word.enumerated() {
            guard let glyph = letters[String(ch)] else { continue }
            let k = glyph.advance
            let strokes = glyph.strokes
            let v = CatRig.letterOffsets[idx % CatRig.letterOffsets.count]
            let ba = (v.0 + 1.6 * CatRig.noise(Double(idx) + a)) * Double.pi / 180
            let uA = cos(ba), aa = sin(ba)
            for (oIdx, stroke) in strokes.enumerated() {
                let pts: [(Double, Double)] = stroke.enumerated().map { xIdx, pt in
                    let gA = Double(idx) * 40 + Double(oIdx) * 9 + Double(xIdx) + a
                    let ta = (pt.0 - k / 2 + CatRig.noise(gA) * 0.32) * c
                    let na = (pt.1 - 5 + CatRig.noise(gA + 0.5) * 0.32) * c
                    return (
                        mx + (k / 2) * c + ta * uA - na * aa,
                        b + v.1 * c + ta * aa + na * uA
                    )
                }
                o.lineWidth = (2.45 + 0.35 * CatRig.noise(Double(idx) * 3 + Double(oIdx))) * c
                o.beginPath()
                o.moveTo(pts[0].0, pts[0].1)
                var aA = 1
                while aA < pts.count {
                    let ma = pts[aA - 1]
                    let xx = pts[aA]
                    if ch == "O" {
                        if aA + 1 < pts.count {
                            let gA = pts[aA + 1]
                            o.quadraticCurveTo(xx.0, xx.1, (xx.0 + gA.0) / 2, (xx.1 + gA.1) / 2)
                        } else {
                            o.lineTo(xx.0, xx.1)
                        }
                    } else {
                        let gA = 0.045 * CatRig.noise(Double(idx) * 7 + Double(oIdx) * 3 + Double(aA))
                        o.quadraticCurveTo(
                            (ma.0 + xx.0) / 2 - (xx.1 - ma.1) * gA,
                            (ma.1 + xx.1) / 2 + (xx.0 - ma.0) * gA,
                            xx.0, xx.1)
                    }
                    aA += 1
                }
                o.stroke()
            }
            mx += (k + e) * c
        }
    }

    static func noise(_ o: Double) -> Double {
        let q = sin(o * 127.1 + 3.7) * 43758.5453
        return (q - floor(q)) * 2 - 1
    }
}
