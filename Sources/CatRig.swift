import Foundation

// Cat renderer state and blob builder. Ported from CatCursor `Resources/cat.js`
// (MIT License, Copyright (c) 2026 CatCursor contributors).

struct RimSeg {
    var part: Int
    var a: Int
    var b: Int
    var rim: Int
}

final class CatRig {
    static let shared = CatRig()

    // Part ids
    static let bodyPart = 0
    static let tailPart = 5
    static let skullPart = 6
    static let earLPart = 7
    static let earRPart = 8

    // Blob capacities
    static let blobCap = 150
    static let ringCount = 48
    static let gridMargin = 7.0
    static let fillValue = 30.0
    static let groundFalloff = 34.0
    static let shadeL = 0.34
    static let shadeP = 0.13

    let dim = RigDim(skull: (26, 20, 21.5))
    let body = RigBody()

    let coats: [String: Coat] = [
        "black": Coat(
            label: "Black cat",
            fur: CanvasColor(hex: "#050505"),
            rim: CanvasColor(hex: "#414141"),
            eye: CanvasColor(hex: "#EAB73C"),
            lid: CanvasColor(hex: "#EAB73C"),
            pupil: nil,
            spin0: (255, 255, 255), spin1: (62, 62, 62),
            stripe: nil,
            mouth: CanvasColor(hex: "#A32A38")),
        "orange": Coat(
            label: "Orange striped cat",
            fur: CanvasColor(hex: "#EE8E35"),
            rim: CanvasColor(hex: "#B4520F"),
            eye: CanvasColor(hex: "#FFF3D6"),
            lid: CanvasColor(hex: "#4A1F06"),
            pupil: CanvasColor(hex: "#1D0D04"),
            spin0: (255, 255, 255), spin1: (190, 92, 20),
            stripe: CanvasColor(hex: "#C55F14"),
            mouth: CanvasColor(hex: "#6B1420")),
    ]
    @exclusivity(unchecked) var coatName = "black"
    var coat: String {
        get { coatName }
        set { if coats[newValue] != nil { coatName = newValue } }
    }
    @exclusivity(unchecked) var activeCoat: Coat = Coat(
        label: "Black cat", fur: RigConstants.ink, rim: RigConstants.rim,
        eye: RigConstants.amber, lid: RigConstants.amber, pupil: nil,
        spin0: (255, 255, 255), spin1: (62, 62, 62), stripe: nil,
        mouth: CanvasColor(hex: "#A32A38"))

    // MARK: Blob arrays (filled by buildBlobs)
    let part = UInt8Buf(blobCap)
    let worldY = DoubleBuf(blobCap)
    let cx = DoubleBuf(blobCap)
    let cy = DoubleBuf(blobCap)
    let cz = DoubleBuf(blobCap)
    let q00 = DoubleBuf(blobCap)
    let q01 = DoubleBuf(blobCap)
    let q11 = DoubleBuf(blobCap)
    let q02 = DoubleBuf(blobCap)
    let q12 = DoubleBuf(blobCap)
    let inv00 = DoubleBuf(blobCap)
    let inv01 = DoubleBuf(blobCap)
    let inv11 = DoubleBuf(blobCap)
    let linX = DoubleBuf(blobCap)
    let linY = DoubleBuf(blobCap)
    let core = DoubleBuf(blobCap)
    let softX = DoubleBuf(blobCap)
    let softZ = DoubleBuf(blobCap)
    let softA = DoubleBuf(blobCap)
    let softB = DoubleBuf(blobCap)
    let softC = DoubleBuf(blobCap)
    let sVal = DoubleBuf(blobCap)
    @exclusivity(unchecked) var rims: [RimSeg] = []
    @exclusivity(unchecked) var blobCount = 0

    // Ring samples
    let ringCos = DoubleBuf(ringCount)
    let ringSin = DoubleBuf(ringCount)
    // Per blob * ring scratch bundles (x, y, depth, width)
    let bufLen = blobCap * ringCount
    let sx = DoubleBuf(blobCap * ringCount)
    let sy = DoubleBuf(blobCap * ringCount)
    let sz = DoubleBuf(blobCap * ringCount)
    let sw = DoubleBuf(blobCap * ringCount)

    // Field grid state
    @exclusivity(unchecked) var cols = 0
    @exclusivity(unchecked) var rows = 0
    @exclusivity(unchecked) var originX = 0.0
    @exclusivity(unchecked) var originY = 0.0
    @exclusivity(unchecked) var spacing = 1.0
    @exclusivity(unchecked) var gridCap = 0
    @exclusivity(unchecked) var grids: [FieldBuf] = []
    @exclusivity(unchecked) var xField = FieldBuf()
    @exclusivity(unchecked) var eField = FieldBuf()
    @exclusivity(unchecked) var yField = FieldBuf()
    var links = Int32Buf(0)
    // Reusable scratch buffers for contour extraction and rim drawing.
    let scratchA = DoubleBuf(24576)
    let scratchB = DoubleBuf(24576)
    let rimT = DoubleBuf(8192)
    let rimR = DoubleBuf(8192)
    let rimN = DoubleBuf(8192)
    let rimNext = DoubleBuf(8192)
    let gridMargin = CatRig.gridMargin
    let fillValue = CatRig.fillValue

    init() {
        for i in 0..<CatRig.ringCount {
            let a = Double(i) / Double(CatRig.ringCount) * 2 * Double.pi
            ringCos[i] = cos(a)
            ringSin[i] = sin(a)
        }
    }

    // MARK: Blob builder (original `jq`)

    private func addBlob(
        _ partId: Int, _ center: V3,
        _ y: Double, _ f: Double, _ j: Double, _ g: Double, _ x: Double, _ a: Double,
        _ ground: Double?
    ) {
        let idx = blobCount
        blobCount += 1
        var yv = y, fv = f, jv = j, gv = g, xv = x, av = a
        if let groundY = ground {
            let e = sqrt(gv)
            let s = center.y - groundY
            if s < e {
                let u = max(0.3, s / e)
                let m = pow(u, -0.22)
                fv *= u * m
                xv *= u * m
                gv *= u * u
                yv *= m * m
                jv *= m * m
                av *= m * m
            }
        }
        part[idx] = UInt8(partId)
        worldY[idx] = center.y
        cx[idx] = center.x
        cy[idx] = center.z * RigConstants.sinElev - center.y * RigConstants.cosElev
        cz[idx] = center.z * RigConstants.cosElev + center.y * RigConstants.sinElev
        let c = yv
        let h = jv * RigConstants.sinElev - fv * RigConstants.cosElev
        let p = av * RigConstants.sinElev * RigConstants.sinElev
            - 2 * xv * RigConstants.sinElev * RigConstants.cosElev
            + gv * RigConstants.cosElev * RigConstants.cosElev
        let t = jv * RigConstants.cosElev + fv * RigConstants.sinElev
        let r = av * RigConstants.sinElev * RigConstants.cosElev
            + xv * (RigConstants.sinElev * RigConstants.sinElev - RigConstants.cosElev * RigConstants.cosElev)
            - gv * RigConstants.sinElev * RigConstants.cosElev
        let ia = av * RigConstants.cosElev * RigConstants.cosElev
            + 2 * xv * RigConstants.sinElev * RigConstants.cosElev
            + gv * RigConstants.sinElev * RigConstants.sinElev
        q00[idx] = c
        q01[idx] = h
        q11[idx] = p
        q02[idx] = t
        q12[idx] = r
        let w = max(c * p - h * h, 1e-6)
        inv00[idx] = p / w
        inv01[idx] = -h / w
        inv11[idx] = c / w
        linX[idx] = inv00[idx] * t + inv01[idx] * r
        linY[idx] = inv01[idx] * t + inv11[idx] * r
        core[idx] = max(0, ia - (linX[idx] * t + linY[idx] * r))
        // Ellipse bounding radius squared (the original writes Pq twice; the
        // second assignment wins).
        _ = max(c, p) * 1.001 + 0.001
        qBounding[idx] = c + p
        boundR[idx] = sqrt(max(0, (c + p) / 2))
        let b = exp(-max(0, center.y) / CatRig.groundFalloff)
        let qA = CatRig.shadeL * b
        let i = CatRig.shadeP * b
        let ii = CatRig.groundFalloff * (1 - b)
        softX[idx] = center.x + CatRig.shadeL * ii
        softZ[idx] = center.z + CatRig.shadeP * ii
        softA[idx] = yv + 2 * qA * fv + qA * qA * gv
        softB[idx] = jv + qA * xv + i * fv + qA * i * gv
        softC[idx] = av + 2 * i * xv + i * i * gv
        do {
            let e = (softA[idx] + softC[idx]) / 2
            let s = hypot((softA[idx] - softC[idx]) / 2, softB[idx])
            sVal[idx] = sqrt(max(0, partId >= CatRig.earLPart ? e + s : e - s))
        }
    }

    // Pq and wq in the original (bounding circle radius squared / radius).
    let qBounding = DoubleBuf(blobCap)
    let boundR = DoubleBuf(blobCap)

    private func rimAdd(_ partId: Int, _ a: Int, _ rim: Int) {
        rims.append(RimSeg(part: partId, a: a, b: blobCount - 1, rim: rim))
    }

    /// Original `YA(skeleton, pose, hi)`.
    func buildBlobs(_ o: Skeleton, _ q: Pose, _ hi: Bool) {
        blobCount = 0
        rims.removeAll(keepingCapacity: true)
        let xf = o.xform!
        let ax = xf.vec(V3(1, 0, 0))
        let ay = xf.vec(V3(0, 1, 0))
        let az = xf.vec(V3(0, 0, 1))
        let p0 = dot(ax, ax), p1 = dot(ax, ay), p2 = dot(ax, az)
        let p3 = dot(ay, ay), p4 = dot(ay, az), p5 = dot(az, az)
        let groundY = q.root.y

        func sphere(_ partId: Int, _ center: V3, _ radius: Double, _ ground: Double?) {
            let m = radius * radius
            addBlob(partId, center, p0 * m, p1 * m, p2 * m, p3 * m, p4 * m, p5 * m, ground)
        }
        func ellipsoid(
            _ partId: Int, _ center: V3,
            _ h: V3, _ a: V3, _ m: V3,
            _ sx: Double, _ sy: Double, _ sz: Double, _ ground: Double? = nil
        ) {
            let nx = sx * sx, ny = sy * sy, nz = sz * sz
            addBlob(
                partId, center,
                h.x * h.x * nx + a.x * a.x * ny + m.x * m.x * nz,
                h.x * h.y * nx + a.x * a.y * ny + m.x * m.y * nz,
                h.x * h.z * nx + a.x * a.z * ny + m.x * m.z * nz,
                h.y * h.y * nx + a.y * a.y * ny + m.y * m.y * nz,
                h.y * h.z * nx + a.y * a.z * ny + m.y * m.z * nz,
                h.z * h.z * nx + a.z * a.z * ny + m.z * m.z * nz,
                ground)
        }
        func rimStart(_ partId: Int, _ rim: Int) -> Int {
            rimAdd(partId, blobCount, rim)
            return blobCount
        }

        // Torso
        let bodyScale = clamp(pow(28 / max(o.sl, 8), 0.25), 0.93, 1.13)
        let b = body
        let radiusPelvis = mix(b.pelvis.0, b.pelvis.1, o.up) * bodyScale
        let radiusMid = mix(b.mid.0, b.mid.1, o.up) * bodyScale
        let radiusChest = mix(b.chest.0, b.chest.1, o.up) * bodyScale
        let radiusNeck = mix(b.neck.0, b.neck.1, o.up)
        let mBody = hi ? 10 : 5
        let dNeck = hi ? 8 : 3
        let bodyStart = blobCount
        for n in 0...mBody {
            let t = Double(n) / Double(mBody)
            let r = (1 - t) * (1 - t) * radiusPelvis + 2 * t * (1 - t) * radiusMid + t * t * radiusChest
            sphere(CatRig.bodyPart, bez(o.pelvis, o.mid, o.chest, t), r, groundY)
        }
        for n in 1...dNeck {
            let t = Double(n) / Double(dNeck)
            sphere(CatRig.bodyPart, bez(o.chest, o.neckCtl, o.head, t), mix(radiusChest, radiusNeck, sqrt(t)), groundY)
        }
        rimAdd(CatRig.bodyPart, bodyStart, 0)
        o.chestAt = bodyStart + mBody

        // Legs
        let legNames = ["legFL", "legFR", "legBL", "legBR"]
        var legStart = blobCount
        for (legIdx, name) in legNames.enumerated() {
            let leg = name == "legFL" ? o.legFL : name == "legFR" ? o.legFR : name == "legBL" ? o.legBL : o.legBR
            let hipPoint = lerpV(leg.hip, leg.front ? o.chest : o.pelvis, 0.22)
            legStart = blobCount
            let kneeCtl = V3(
                leg.knee.x * 1.7 - (leg.hip.x + leg.paw.x) * 0.35,
                leg.knee.y * 1.7 - (leg.hip.y + leg.paw.y) * 0.35,
                leg.knee.z * 1.7 - (leg.hip.z + leg.paw.z) * 0.35)
            let r0 = leg.front ? b.front.0 : mix(b.back0.0, b.back0.1, o.up)
            let r1 = leg.front ? b.front.1 : mix(b.back1.0, b.back1.1, o.up)
            let rPaw = b.paw
            let steps = hi ? 8 : 4
            for s in 0...steps {
                let t = Double(s) / Double(steps)
                let r = (1 - t) * (1 - t) * r0 + 2 * t * (1 - t) * r1 + t * t * rPaw
                sphere(1 + legIdx, bez(hipPoint, kneeCtl, leg.paw, t), r, groundY)
            }
            let dirWorld = xf.vec(leg.dir)
            let k0 = b.foot.0 * b.foot.0
            let sA = b.foot.1 * b.foot.1 - k0
            let fwd = nrm(cross(V3(0, 1, 0), leg.dir), V3(1, 0, 0))
            let fwdWorld = xf.vec(fwd)
            let kA = b.foot.2 * b.foot.2 - k0
            addBlob(
                1 + legIdx, leg.foot,
                p0 * k0 + dirWorld.x * dirWorld.x * sA + fwdWorld.x * fwdWorld.x * kA,
                p1 * k0 + dirWorld.x * dirWorld.y * sA + fwdWorld.x * fwdWorld.y * kA,
                p2 * k0 + dirWorld.x * dirWorld.z * sA + fwdWorld.x * fwdWorld.z * kA,
                p3 * k0 + dirWorld.y * dirWorld.y * sA + fwdWorld.y * fwdWorld.y * kA,
                p4 * k0 + dirWorld.y * dirWorld.z * sA + fwdWorld.y * fwdWorld.z * kA,
                p5 * k0 + dirWorld.z * dirWorld.z * sA + fwdWorld.z * fwdWorld.z * kA,
                groundY)
            rimAdd(1 + legIdx, legStart, 1)
        }
        let tailStart = blobCount

        // Tail
        let tailN = dim.tailN
        for n in 0...tailN {
            sphere(CatRig.tailPart, o.tail[n], o.tailRadius(Double(n)), nil)
            if hi && n < tailN {
                let p0t = o.tail[max(0, n - 1)]
                let p1t = o.tail[n]
                let p2t = o.tail[n + 1]
                let p3t = o.tail[min(tailN, n + 2)]
                let smoothPt = V3(
                    (9 * (p1t.x + p2t.x) - p0t.x - p3t.x) / 16,
                    (9 * (p1t.y + p2t.y) - p0t.y - p3t.y) / 16,
                    (9 * (p1t.z + p2t.z) - p0t.z - p3t.z) / 16)
                sphere(CatRig.tailPart, smoothPt, o.tailRadius(Double(n) + 0.5), nil)
            }
        }
        rimAdd(CatRig.tailPart, tailStart, 1)

        // Head
        let kAxes = o.headAxes
        let sk = dim.skull
        let hx = kAxes.x, hy = kAxes.y, hz = kAxes.z
        var headStart = blobCount
        ellipsoid(CatRig.skullPart, o.head, hx, hy, hz, sk.0, sk.1, sk.2)
        func skullRim() {
            rimAdd(CatRig.skullPart, headStart, firstSkullRim ? 2 : 0)
            firstSkullRim = false
        }
        var firstSkullRim = true
        skullRim()

        // Ears
        for (partId, side, earPose) in [
            (CatRig.earLPart, 1.0, q.earL),
            (CatRig.earRPart, -1.0, q.earR),
        ] {
            headStart = blobCount
            let count = hi ? 12 : 6
            for x in 0..<count {
                let g = Double(x) / Double(count - 1)
                let t = CatRig.earH * (0.4 * g + 0.6 * g * g)
                let p = CatRig.earPoint(side, earPose, t)
                let cA = cos(p.a), kA = sin(p.a)
                let sA = cos(p.b), dA = sin(p.b)
                func earVec(_ px: Double, _ py: Double, _ pz: Double) -> V3 {
                    let qv = py * cA - pz * kA
                    let hv = py * kA + pz * cA
                    let yq = px * sA - qv * dA
                    let ca = px * dA + qv * sA
                    return V3(
                        hx.x * yq + hy.x * ca + hz.x * hv,
                        hx.y * yq + hy.y * ca + hz.y * hv,
                        hx.z * yq + hy.z * ca + hz.z * hv)
                }
                ellipsoid(
                    partId, o.hp(p.x, p.y, p.z),
                    earVec(1, 0, 0), earVec(0, 1, 0), earVec(0, 0, 1),
                    p.hw, 1 + 0.03 * t, p.th)
            }
            rimAdd(partId, headStart, 3)
            headStart = blobCount - 1
            ellipsoid(
                CatRig.skullPart, o.head, hx, hy, hz,
                sk.0 * 0.995, sk.1 * 0.995, sk.2 * 0.995)
            rimAdd(partId, headStart, 0)
        }
    }

    // MARK: Sampling / depth field (original `vq`, `hq`)

    func sampleRings(_ step: Int) {
        for q in 0..<blobCount {
            let y = q00[q], f = q01[q], j = q11[q]
            let g = cx[q], x = cy[q]
            let base = q * CatRig.ringCount
            for e in stride(from: 0, to: CatRig.ringCount, by: step) {
                let a = ringCos[e], c = ringSin[e]
                let h = y * a + f * c
                let p = f * a + j * c
                let t = sqrt(max(0, h * a + p * c))
                sx[base + e] = g + h / t
                sy[base + e] = x + p / t
                sz[base + e] = g * a + x * c + t
            }
        }
    }

    @inline(__always)
    func depthAt(_ ox: Double, _ oy: Double, _ skipMask: Int) -> Double {
        let partP = part.p
        let cxP = cx.p, cyP = cy.p, inv00P = inv00.p, inv01P = inv01.p, inv11P = inv11.p
        let czP = cz.p, linXP = linX.p, linYP = linY.p, coreP = core.p, qbP = qBounding.p
        var best = -1e9
        var j = 0
        let n = blobCount
        while j < n {
            if (skipMask >> Int(partP[j])) & 1 == 0 {
                let g = ox - cxP[j]
                let x = oy - cyP[j]
                if g * g + x * x <= qbP[j] {
                    let a = 1 - (g * g * inv00P[j] + 2 * g * x * inv01P[j] + x * x * inv11P[j])
                    if a > 0 {
                        let e = czP[j] + linXP[j] * g + linYP[j] * x + sqrt(max(0, a * coreP[j]))
                        if e > best { best = e }
                    }
                }
            }
            j += 1
        }
        return best
    }

    // MARK: Ground shadow (original `oq`)

    func drawShadow(_ o: CGCanvas, _ q: Pose, _ hi: Bool) {
        let f = clamp(q.shadow.alpha, 0, 1) * 0.16
        if f <= 0.002 { return }
        let scale = q.shadow.scale
        let gCount = hi ? 11 : 8
        let x0 = q.root.x
        let a0 = q.root.z
        let step = 4
        let sxP = sx.p, syP = sy.p, szP = sz.p, swP = sw.p
        let cosP = ringCos.p, sinP = ringSin.p
        let softXP = softX.p, softZP = softZ.p
        let softAP = softA.p, softBP = softB.p, softCP = softC.p
        let worldYP = worldY.p, sValP = sVal.p
        o.save()
        o.transform(1, 0, 0, RigConstants.sinElev, 0, 0)
        for a in 0..<blobCount {
            let c = a * CatRig.ringCount
            let h = x0 + (softXP[a] - x0) * scale
            let p = a0 + (softZP[a] - a0) * scale
            let t = softAP[a] * scale * scale
            let r = softBP[a] * scale * scale
            let ia = softCP[a] * scale * scale
            var w = 0
            while w < CatRig.ringCount {
                let b = cosP[w], qA = sinP[w]
                let i = t * b + r * qA
                let ii = r * b + ia * qA
                let e = sqrt(max(0, i * b + ii * qA))
                sxP[c + w] = h + i / e
                syP[c + w] = p + ii / e
                szP[c + w] = h * b + p * qA + e
                swP[c + w] = e * 0.95
                w += step
            }
        }
        let alpha = 1 - pow(1 - f, 1 / Double(gCount))
        let color = CanvasColor(r: 0, g: 0, b: 0, a: alpha).cg
        let ctx = o.ctx
        ctx.saveGState()
        ctx.setAlpha(CGFloat(clamp(o.globalAlpha)))
        ctx.setFillColor(color)
        let rimsL = rims
        for a in 0..<gCount {
            let c = mix(-4.5, 4.5, Double(a) / Double(gCount - 1))
            ctx.beginPath()
            for h in rimsL {
                let p = h.part >= CatRig.earLPart && h.b > h.a
                    ? h.b - h.a
                    : (h.a == h.b ? 1 : (h.part == CatRig.tailPart ? 2 : 1))
                let t = max(h.b, h.a + 1)
                var r = h.a
                while r < t {
                    let iA = min(r + p, h.b)
                    let wA = r * CatRig.ringCount
                    let bA = iA * CatRig.ringCount
                    let qA = c * (0.55 + max(0, worldYP[r]) / 38)
                    let i = c * (0.55 + max(0, worldYP[iA]) / 38)
                    if !(qA < -sValP[r] && i < -sValP[iA]) {
                        var w = 0
                        while w < CatRig.ringCount {
                            let e = cosP[w], s = sinP[w]
                            let u = szP[wA + w], m = szP[bA + w]
                            let d = max(qA, -swP[wA + w])
                            let uu = max(i, -swP[bA + w])
                            let k = u + d >= m + uu
                            let f2 = (k ? wA : bA) + w
                            let v = k ? d : uu
                            let px = sxP[f2] + e * v, py = syP[f2] + s * v
                            if w == 0 {
                                ctx.move(to: CGPoint(x: px, y: py))
                            } else {
                                ctx.addLine(to: CGPoint(x: px, y: py))
                            }
                            w += step
                        }
                        ctx.closePath()
                    }
                    r += p
                }
            }
            ctx.fillPath(using: .winding)
        }
        ctx.restoreGState()
        o.restore()
    }
}
