import Foundation

// Skeleton solver (original CatRig `solve` / `cA`).
extension CatRig {

    /// Two-bone IK. Returns knee position and (possibly clamped) paw target.
    static func ik(_ o: V3, _ target: V3, _ yIn: Double, _ fIn: Double, _ hint: V3) -> (knee: V3, paw: V3) {
        var y = yIn
        var f = fIn
        var g = target - o
        var x = length(g)
        let aLimit = (y + f) * 0.985
        var e = target
        if x > aLimit {
            let r = min(x / aLimit, 1.7)
            y *= r
            f *= r
            if x > aLimit * 1.7 {
                e = add(o, g, (aLimit * 1.7) / x)
                g = e - o
                x = aLimit * 1.7
            }
        }
        let a = nrm(g, .down)
        let c = max(x, abs(y - f) + 0.5)
        var h = add(hint, a, -dot(hint, a))
        if length(h) < 0.05 { h = add(V3(0, 1, 0), a, -a.y) }
        h = nrm(h, V3(0, 1, 0))
        let p = clamp((y * y - f * f + c * c) / (2 * c), -y, y)
        let t = sqrt(max(0, y * y - p * p))
        return (add(add(o, a, p), h, t), e)
    }

    func solve(_ q: Pose) -> Skeleton {
        let y = RootXform(q.root)
        let fPelvis = V3(q.pelvis.x, q.pelvis.y, q.pelvis.z)
        let fChest = V3(q.chest.x, q.chest.y, q.chest.z)
        let g = fChest - fPelvis
        let xAxis = nrm(g)
        let aLen = length(g)
        let e = smooth(0.05, 0.85, xAxis.y)
        let a = nrm(V3(g.x, 0, max(g.z, -6) + 9 + 6 * e))
        let c = V3(a.z, 0, -a.x)

        func h(_ p: V3, _ ca: Double, _ sq: Double, _ vq: Double, _ mq: Double, _ jq: Double) -> V3 {
            let sV = cos(jq)
            let cV0 = sin(jq)
            let cV = ca * sq
            let uV = -vq
            let dV = cV * sV - uV * cV0
            let gV = cV * cV0 + uV * sV
            return add(add(add(p, .up, gV), c, dV), a, mq)
        }

        var pBack = V3(-a.x * e, 1 - e, -a.z * e)
        pBack = nrm(add(pBack, xAxis, -dot(pBack, xAxis)), .up)
        let tSpine = clamp(1.5 + (28 - aLen) * 0.35, -2, 7)
        let rMid = add(lerpV(fPelvis, fChest, 0.5), pBack, tSpine)
        let liftRaw = 8 - min(y.pt(fPelvis).y - q.root.y, y.pt(fChest).y - q.root.y)
        y.lift = max(0, liftRaw)

        let w = q.head
        let hb = cos(w.yaw)
        let hq = sin(w.yaw)
        let hi = cos(w.pitch)
        let hI = sin(w.pitch)
        let he = cos(w.roll)
        let hs = sin(w.roll)
        func headRot(_ p: Double, _ ca: Double, _ sq: Double) -> V3 {
            let vq = p * he - ca * hs
            let mq = p * hs + ca * he
            let jq = mq * hi - sq * hI
            let sV = mq * hI + sq * hi
            return V3(vq * hb + sV * hq, jq, -vq * hq + sV * hb)
        }
        let m = body.head
        let dAxis = y.vec(headRot(m, 0, 0))
        let uAxis = y.vec(headRot(0, m, 0))
        let kAxis = y.vec(headRot(0, 0, m))
        var fHead = y.pt(lerpV(fChest, V3(w.x, w.y, w.z), body.headPull))
        let vSkull = dim.skull
        let ba = hypot3(dAxis.y * vSkull.0, uAxis.y * vSkull.1, kAxis.y * vSkull.2)
        fHead.y += max(0, ba - (fHead.y - q.root.y))
        func hp(_ p: Double, _ ca: Double, _ sq: Double) -> V3 {
            V3(
                fHead.x + dAxis.x * p + uAxis.x * ca + kAxis.x * sq,
                fHead.y + dAxis.y * p + uAxis.y * ca + kAxis.y * sq,
                fHead.z + dAxis.z * p + uAxis.z * ca + kAxis.z * sq)
        }

        var legs: [String: LegJoints] = [:]
        func solveLeg(_ name: String, _ ca: Double, _ front: Bool, _ vq: LegPose) {
            let mq: V3
            if front {
                mq = h(fChest, ca, 8.6, 5 + 1 * e, 1 + 9.5 * e, q.chest.roll)
            } else {
                mq = h(fPelvis, ca, 9.2 + 2 * e, 5 - 4 * e, 2.5 * e, q.pelvis.roll)
            }
            let jq = smooth(4, 16, vq.y)
            let sV = clamp(vq.curl, 0, 1)
            let cV = nrm(add(V3(0.1 * ca, 0, 1), a, 0.6))
            let cTarget = V3(vq.x, vq.y + 4.6, vq.z)
            let uV = nrm(cTarget - mq, .down)
            let dV = cross(uV, c)
            let gV = front ? -1.0 : 1.0
            let fv0 = V3(dV.x * gV, dV.y * gV, dV.z * gV)
            let second = front ? V3(0, 1, 0) : a
            let fv = add(add(fv0, second, 0.7 * gV * pow(dot(uV, c), 2)), c, 0.28 * ca)
            let kv = front
                ? CatRig.ik(mq, cTarget, dim.upper, dim.fore, fv)
                : CatRig.ik(mq, cTarget, dim.thigh, dim.shin, fv)
            let lv = nrm(add(nrm(kv.paw - kv.knee, .down), a, front ? 0.9 : 0))
            var fvDir = nrm(lerpV(cV, lv, jq * 0.85), cV)
            fvDir = nrm(lerpV(fvDir, V3(0, -1, -0.25), sV * 0.8), cV)
            var tv = add(kv.paw, fvDir, 1.8)
            tv.y -= 0.2
            legs[name] = LegJoints(
                hip: y.pt(mq), knee: y.pt(kv.knee), paw: y.pt(kv.paw),
                foot: y.pt(tv), toe: y.pt(add(tv, fvDir, 6.5)),
                dir: fvDir, side: ca, front: front,
                floor: y.pt(V3(vq.x, vq.y, vq.z)))
        }
        solveLeg("legFL", 1, true, q.legFL)
        solveLeg("legFR", -1, true, q.legFR)
        solveLeg("legBL", 1, false, q.legBL)
        solveLeg("legBR", -1, false, q.legBR)

        // Tail
        let tailPose = q.tail
        let tailN = dim.tailN
        let segLen = dim.tailLen / Double(tailN)
        var tailA = V3(-a.x * cos(tailPose.lift), sin(tailPose.lift), -a.z * cos(tailPose.lift))
        var tailB = V3(a.x * sin(tailPose.lift), cos(tailPose.lift), a.z * sin(tailPose.lift))
        tailA = rot(tailA, .up, -tailPose.side)
        tailB = rot(tailB, .up, -tailPose.side)
        let tailStart = add(add(add(fPelvis, xAxis, -9 - 1 * e), a, -3 - 7 * e), pBack, 3 * (1 - e))
        tailA = y.dir(tailA)
        tailB = y.dir(tailB)
        var tailPts: [V3] = [y.pt(tailStart)]
        let groundY = q.root.y
        let groundAmt = clamp(tailPose.ground, 0, 1)
        func tailR(_ idx: Double) -> Double {
            mix(dim.tailR0, dim.tailR1, pow(idx / Double(tailN), 0.9))
        }
        if groundAmt != 0 {
            tailPts[0].y = max(tailPts[0].y, mix(tailPts[0].y, groundY + tailR(0), groundAmt))
        }
        var lastWave = 0.0
        var tailDir = (x: 0.0, z: 1.0)
        do {
            let v = y.dir(rot(V3(-a.x, 0, -a.z), .up, -tailPose.side))
            let ca = hypot(v.x, v.z)
            tailDir = ca > 0.05 ? (v.x / ca, v.z / ca) : (0, 1)
        }
        for idx in 1...tailN {
            let cr = cross(tailB, tailA)
            let s = Double(idx) / Double(tailN)
            let wave = tailPose.wave * sin(tailPose.phase - 3.6 * s) * (0.15 + 0.85 * s)
            let mq = tailPose.curlSide / Double(tailN) + (wave - lastWave)
            let jq = tailPose.curlUp / Double(tailN)
            lastWave = wave
            let sv = nrm(add(tailA, cr, -tan(clamp(mq, -1.2, 1.2))))
            let cv = add(V3(sv.x * cos(jq), sv.y * cos(jq), sv.z * cos(jq)), tailB, sin(jq))
            tailB = nrm(add(tailB, sv, -sin(jq) / max(0.2, cos(jq))))
            tailA = nrm(cv)
            tailB = nrm(add(tailB, tailA, -dot(tailB, tailA)))
            let cv0 = tailPts[idx - 1]
            var uvv = add(cv0, tailA, segLen)
            let dv = groundY + tailR(Double(idx))
            if groundAmt != 0 && uvv.y < dv {
                let gv = uvv
                let fv = tailB
                let kv = min(1, (dv - uvv.y) / segLen)
                let lv = mix(uvv.y, dv, groundAmt)
                let fvv = clamp(lv - cv0.y, -segLen, segLen)
                let tv = sqrt(max(0.05, segLen * segLen - fvv * fvv))
                let zv = max(0, 0.45 - (tailA.x * tailDir.x + tailA.z * tailDir.z))
                var zh = tailA.x + tailDir.x * zv
                var zw = tailA.z + tailDir.z * zv
                let jv = hypot(zh, zw)
                zh /= jv
                zw /= jv
                uvv = V3(cv0.x + zh * tv, lv, cv0.z + zw * tv)
                tailA = nrm(uvv - cv0)
                tailB = add(tailB, .up, 3 * kv * groundAmt)
                tailB = nrm(add(tailB, tailA, -dot(tailB, tailA)), .up)
                if groundAmt < 1 {
                    uvv = lerpV(gv, uvv, groundAmt)
                    tailA = nrm(uvv - cv0)
                    tailB = lerpV(fv, tailB, groundAmt)
                    tailB = nrm(add(tailB, tailA, -dot(tailB, tailA)), fv)
                }
            }
            do {
                let gv = hypot(tailA.x, tailA.z)
                let fv = tailDir.x * (1 - gv) + tailA.x
                let kv = tailDir.z * (1 - gv) + tailA.z
                let l = hypot(fv, kv)
                let lv = l == 0 ? 1 : l
                tailDir = (fv / lv, kv / lv)
            }
            tailPts.append(uvv)
        }

        let spinePt = y.pt(lerpV(lerpV(fPelvis, fChest, 0.5), rMid, 0.5))
        let neckK = add(fChest, xAxis, 6)
        let neckCtl = y.pt(neckK)
        let neckPt = lerpV(neckCtl, fHead, 0.45)

        func earJoints(_ side: Double, _ ear: EarPose) -> EarJoints {
            let tip = CatRig.earPoint(side, ear, 0)
            let base = CatRig.earPoint(side, ear, CatRig.earH)
            return EarJoints(
                base: hp(base.x, base.y, base.z),
                tip: hp(tip.x, tip.y, tip.z))
        }

        let hV = Skeleton()
        hV.root = V3(q.root.x, q.root.y, q.root.z)
        hV.pelvis = y.pt(fPelvis)
        hV.spine = spinePt
        hV.chest = y.pt(fChest)
        hV.neck = neckPt
        hV.head = fHead
        hV.earL = earJoints(1, q.earL)
        hV.earR = earJoints(-1, q.earR)
        hV.legFL = legs["legFL"]!
        hV.legFR = legs["legFR"]!
        hV.legBL = legs["legBL"]!
        hV.legBR = legs["legBR"]!
        hV.tail = tailPts
        hV.headAxes = (dAxis, uAxis, kAxis)
        hV.xform = y
        hV.mid = y.pt(rMid)
        hV.neckCtl = neckCtl
        hV.back = y.dir(pBack)
        hV.up = e
        hV.sl = aLen
        hV.tailRadius = tailR
        hV.hp = hp
        return hV
    }
}
