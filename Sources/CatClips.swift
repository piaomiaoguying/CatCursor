import Foundation

// Animation clips (original CatClips module). Ported from CatCursor (MIT License).
// In this module the original helper aliases are:
//   z = sin(TAU*x), rA = cos(TAU*x), clamp(arg, lo, hi) = clamp(x, lo, hi),
//   mix(a,b,t), smooth(a,b,x), frac, bump(x,c,w), win(x,a,b,g), DEG = π/180.

final class ClipSeq {
    let times: [Double]
    let frameCount: Int
    let vals: [[Double]]
    let mi: [[Double]]
    let mo: [[Double]]
    let damp: [Int: Double]

    init(_ frames: [(t: Double, pose: Pose, hit: Bool)], _ dampNames: [String: Double] = [:]) {
        frameCount = frames.count
        times = frames.map { $0.t }
        var vv: [[Double]] = []
        var mmi: [[Double]] = []
        var mmo: [[Double]] = []
        let r = frameCount
        for f in 0..<Pose.allProps.count {
            let p = Pose.allProps[f]
            let z = frames.map { $0.pose[keyPath: p] }
            var slopes = [Double](repeating: 0, count: max(0, r - 1))
            for i in 0..<(r - 1) {
                slopes[i] = (z[i + 1] - z[i]) / (times[i + 1] - times[i])
            }
            var za = [Double](repeating: 0, count: r)
            var rq = [Double](repeating: 0, count: r)
            if r > 2 {
                for i in 1..<(r - 1) {
                    if frames[i].hit {
                        za[i] = 2 * slopes[i - 1]
                        rq[i] = 0
                        continue
                    }
                    if slopes[i - 1] * slopes[i] > 0 {
                        let vA = times[i] - times[i - 1]
                        let wa = times[i + 1] - times[i]
                        let jq = 2 * wa + vA
                        let ya = wa + 2 * vA
                        za[i] = (jq + ya) / (jq / slopes[i - 1] + ya / slopes[i])
                        rq[i] = za[i]
                    }
                }
            }
            vv.append(z)
            mmi.append(za)
            mmo.append(rq)
        }
        vals = vv
        mi = mmi
        mo = mmo
        var d: [Int: Double] = [:]
        for (name, value) in dampNames {
            if let idx = Pose.allJoints.firstIndex(of: name) { d[idx] = value }
        }
        damp = d
    }

    func eval(_ t: Double, _ yaw: Double = 0) -> Pose {
        let r = frameCount
        var jointT = [Double](repeating: 0, count: Pose.allJoints.count)
        for j in 0..<Pose.allJoints.count {
            let ia = damp[j] ?? 0
            let z = ia != 0
                ? clamp(t - ia * smooth(0, 3 * ia, t) * (1 - smooth(1 - 3 * ia, 1, t)), 0, 1)
                : t
            jointT[j] = z
        }
        var out = Pose()
        for f in 0..<Pose.allProps.count {
            let x = jointT[Pose.allJointIndex[f]]
            var seg = 0
            while seg < r - 2 && x >= times[seg + 1] { seg += 1 }
            let dt = times[seg + 1] - times[seg]
            let tt = clamp((x - times[seg]) / dt)
            let t2 = tt * tt
            let t3 = t2 * tt
            let z = vals[f]
            let value = (2 * t3 - 3 * t2 + 1) * z[seg]
                + (t3 - 2 * t2 + tt) * dt * mo[f][seg]
                + (3 * t2 - 2 * t3) * z[seg + 1]
                + (t3 - t2) * dt * mi[f][seg + 1]
            out[keyPath: Pose.allProps[f]] = value
        }
        return out
    }
}

struct Clip {
    let label: String
    let duration: Double
    let loop: Bool
    let frames: Int
    let pose: (Double, Double) -> Pose
    var next: String? = nil
    var hit: Double? = nil
    var reach: (x: Double, z: Double)? = nil
    var strideLength: Double? = nil
}

enum CatClips {
    static let TAU = 2 * Double.pi
    static let DEG = Double.pi / 180

    @inline(__always) static func sinT(_ x: Double) -> Double { sin(x * TAU) }
    @inline(__always) static func cosT(_ x: Double) -> Double { cos(x * TAU) }

    // MARK: Base poses

    static func idleBase() -> Pose {
        Pose.make { p in
            p.pelvis.y = 28; p.pelvis.z = -16.5
            p.chest.y = 29.5; p.chest.z = 14
            p.head.y = 53; p.head.z = 23
        }
    }

    static let idleRest: Pose = idleBase().with { p in
        p.tail.lift = 50 * DEG; p.tail.curlUp = 55 * DEG
        p.tail.side = 0; p.tail.curlSide = 0
    }

    static let fRest: Pose = idlePose(0)

    // MARK: Idle

    static func idlePose(_ q: Double) -> Pose {
        var v = idleRest
        let r = 0.5 - 0.5 * cosT(2 * q)
        v.chest.y += 0.9 * r
        v.pelvis.y += 0.5 * r
        v.head.y += 1.4 * (0.5 - 0.5 * cosT(2 * q - 0.08))
        v.head.x += 0.9 * sinT(q)
        v.head.yaw += 6 * DEG * bump(q, 0.62, 0.2)
        v.head.roll += 4 * DEG * bump(q, 0.62, 0.22)
        v.pelvis.x += 0.7 * sinT(q)
        v.chest.x += 0.7 * sinT(q)
        v.tail.side += 14 * DEG * sinT(q)
        v.tail.curlSide += 30 * DEG * sinT(q - 0.14)
        v.tail.curlUp += 8 * DEG * sinT(2 * q - 0.2)
        v.eyes.open = 1 - bump(q, 0.3, 0.035)
        let g = bump(q, 0.545, 0.022) + 0.7 * bump(q, 0.6, 0.022)
        v.earL.splay += 24 * DEG * g
        v.earL.pitch += 14 * DEG * g
        return v
    }

    // MARK: Walk

    static let walkStride = 40.0
    static let walkDuty = 0.62
    static let walkPhases: [(String, Double)] = [
        ("legBL", 0), ("legFL", 0.25), ("legBR", 0.5), ("legFR", 0.75),
    ]

    struct FootStep {
        var z: Double
        var y: Double
        var curl: Double
        var swing: Double
    }

    static func footCycle(_ qIn: Double, _ v: Double, _ r: Double, _ g: Double) -> FootStep {
        let q = frac(qIn)
        let c = (v * r) / 2
        if q < r {
            return FootStep(z: c - v * q, y: 0, curl: 0, swing: 0)
        }
        let w = (q - r) / (1 - r)
        let l = 1 - r
        let p = -v * l
        let ea = w * w
        let z = ea * w
        let ia = (2 * z - 3 * ea + 1) * -c
            + (z - 2 * ea + w) * p
            + (3 * ea - 2 * z) * c
            + (z - ea) * p
        let za = g * pow(sin(.pi * pow(w, 0.85)), 1.25)
        return FootStep(
            z: ia,
            y: za,
            curl: pow(sin(.pi * pow(w, 0.7)), 2),
            swing: sin(.pi * w))
    }

    static func walkPose(_ qIn: Double) -> Pose {
        let q = frac(qIn)
        var v = idleBase()
        for (name, phase) in walkPhases {
            let isFront = name == "legFL" || name == "legFR"
            let g = footCycle(q - phase, walkStride, walkDuty, isFront ? 10.5 : 9)
            let side = name.hasSuffix("L") ? 1.0 : -1.0
            switch name {
            case "legFL":
                v.legFL.z += g.z; v.legFL.y = g.y; v.legFL.curl = 0.8 * g.curl; v.legFL.x = side * (8.6 - 1.4 * g.swing)
            case "legFR":
                v.legFR.z += g.z; v.legFR.y = g.y; v.legFR.curl = 0.8 * g.curl; v.legFR.x = side * (8.6 - 1.4 * g.swing)
            case "legBL":
                v.legBL.z += g.z; v.legBL.y = g.y; v.legBL.curl = 0.8 * g.curl; v.legBL.x = side * (8.6 - 1.4 * g.swing)
            default:
                v.legBR.z += g.z; v.legBR.y = g.y; v.legBR.curl = 0.8 * g.curl; v.legBR.x = side * (8.6 - 1.4 * g.swing)
            }
        }
        v.pelvis.y = 27.4 + 1.3 * cosT(2 * q - 0.62)
        v.chest.y = 29 + 1.3 * cosT(2 * q - 0.62 - 0.5)
        v.pelvis.x = 1.6 * cosT(q - 0.31)
        v.chest.x = 1.4 * cosT(q - 0.56)
        v.pelvis.roll = 6 * DEG * cosT(q - 0.31)
        v.chest.roll = 5 * DEG * cosT(q - 0.56)
        v.head.y = 52 + 1.2 * cosT(2 * q - 1.28)
        v.head.z = 24.5 + 0.8 * cosT(2 * q - 0.3)
        v.head.x = 1 * cosT(q - 0.62)
        v.head.pitch = 3 * DEG + 2.2 * DEG * cosT(2 * q - 0.2)
        v.head.roll = -2 * DEG * cosT(q - 0.6)
        v.earL.pitch = 5 * DEG + 3 * DEG * cosT(2 * q - 0.45)
        v.earR.pitch = v.earL.pitch
        v.tail.lift = 48 * DEG + 4 * DEG * cosT(2 * q - 0.8)
        v.tail.curlUp = 62 * DEG + 9 * DEG * cosT(2 * q - 1.05)
        v.tail.side = 12 * DEG * cosT(q - 0.45)
        v.tail.curlSide = 30 * DEG * cosT(q - 0.68)
        return v
    }

    // MARK: Run

    static let runStride = 100.0
    static let runDuty = 0.27
    static let runPhases: [(String, Double)] = [
        ("legBL", 0), ("legBR", 0.07), ("legFR", 0.43), ("legFL", 0.51),
    ]

    static func runPose(_ q: Double) -> Pose {
        var v = idleBase()
        let r = cosT(q - 0.36)
        let g = 0.5 + 0.5 * cosT(2 * q - 0.74)
        for (name, phase) in runPhases {
            let front = name.hasSuffix("R") || name == "legFR"
            let isFront = name.dropFirst(3).first == "F"
            let isLeft = name.hasSuffix("L")
            let side = isLeft ? 1.0 : -1.0
            let p = footCycle(q - phase, runStride, runDuty, isFront ? 13 : 12)
            _ = front
            let newZ = (isFront ? 22.0 : -16.0) + p.z
            switch name {
            case "legFL":
                v.legFL.z = newZ; v.legFL.y = p.y; v.legFL.curl = 0.9 * p.curl; v.legFL.x = side * (isFront ? 7.5 : 9)
            case "legFR":
                v.legFR.z = newZ; v.legFR.y = p.y; v.legFR.curl = 0.9 * p.curl; v.legFR.x = side * (isFront ? 7.5 : 9)
            case "legBL":
                v.legBL.z = newZ; v.legBL.y = p.y; v.legBL.curl = 0.9 * p.curl; v.legBL.x = side * (isFront ? 7.5 : 9)
            default:
                v.legBR.z = newZ; v.legBR.y = p.y; v.legBR.curl = 0.9 * p.curl; v.legBR.x = side * (isFront ? 7.5 : 9)
            }
        }
        v.pelvis.y = 26 + 4 * g + 4.5 * cosT(q - 0.86)
        v.chest.y = 27 + 4 * g + 4 * cosT(q - 0.3)
        v.pelvis.z = -16 - 4.5 * r
        v.chest.z = 14 + 5 * r
        v.head.y = 47 + 4 * g + 2.6 * cosT(q - 0.36)
        v.head.z = 27 + 5 * r
        v.head.pitch = 7 * DEG - 6 * DEG * cosT(q - 0.42)
        v.earL.pitch = 18 * DEG + 7 * DEG * cosT(q - 0.62)
        v.earR.pitch = v.earL.pitch
        v.earL.splay = 6 * DEG
        v.earR.splay = 6 * DEG
        v.tail.lift = 20 * DEG + 13 * DEG * cosT(q - 0.16)
        v.tail.curlUp = 12 * DEG + 28 * DEG * cosT(q - 0.42)
        v.tail.side = 5 * DEG * sinT(q)
        v.tail.curlSide = 10 * DEG * sinT(q - 0.15)
        v.tail.wave = 0.1
        v.tail.phase = -TAU * q
        v.shadow.scale = 1 - 0.1 * g
        v.shadow.alpha = 1 - 0.15 * g
        return v
    }

    // MARK: Sit

    static let sitBase: Pose = Pose.make { p in
        p.pelvis.y = 14; p.pelvis.z = -6
        p.chest.y = 33; p.chest.z = 3.5
        p.head.y = 62.5; p.head.z = 12; p.head.yaw = 0.47; p.head.roll = 0.15; p.head.pitch = -0.04
        p.legFL = LegPose(x: 7.5, y: 0, z: 18, curl: 0)
        p.legFR = LegPose(x: -7.5, y: 0, z: 18, curl: 0)
        p.legBL = LegPose(x: 16, y: 0, z: 8, curl: 0)
        p.legBR = LegPose(x: -16, y: 0, z: 8, curl: 0)
        p.tail.lift = 0; p.tail.side = 2.35; p.tail.curlUp = 0; p.tail.curlSide = -2.1
    }

    static func sitPose(_ q: Double) -> Pose {
        var v = sitBase
        let r = 0.5 - 0.5 * cosT(2 * q)
        v.chest.y += 0.9 * r
        v.head.y += 1.3 * (0.5 - 0.5 * cosT(2 * q - 0.08))
        v.head.x += 0.5 * sinT(q)
        v.head.roll += 3 * DEG * sinT(q)
        v.tail.curlSide += 16 * DEG * sinT(q - 0.1)
        v.tail.side += 4 * DEG * sinT(q)
        v.tail.curlUp += 14 * DEG * bump(q, 0.55, 0.13)
        v.eyes.open = 1 - bump(q, 0.4, 0.035)
        let g = bump(q, 0.7, 0.025)
        v.earR.splay += 22 * DEG * g
        v.earR.pitch += 12 * DEG * g
        return v
    }

    // MARK: Loading

    static func loadingPose(_ q: Double) -> Pose {
        var v = sitBase
        let r = 0.5 - 0.5 * cosT(2 * q)
        v.chest.y += 0.8 * r
        v.head.y += 1.3 * (0.5 - 0.5 * cosT(2 * q - 0.08))
        let g = win(q, 0.12, 0.46, 0.09)
        let c = win(q, 0.58, 0.92, 0.09)
        v.head.roll += 9 * DEG * g - 8 * DEG * c
        v.head.x += 1.6 * g - 1.4 * c
        v.earL.splay += 5 * DEG * g
        v.earR.splay += 5 * DEG * c
        v.eyes.lookX = 0
        v.eyes.open = 1 - bump(q, 0.53, 0.03)
        v.tail.curlSide += 16 * DEG * sinT(q - 0.1)
        v.tail.side += 4 * DEG * sinT(q)
        v.spinner.alpha = 1
        v.spinner.phase = frac(0.75 + 4 * q)
        return v
    }

    // MARK: Lie down / sleep

    static let lieBase: Pose = Pose.make { p in
        p.pelvis = PelvisPose(x: 6, y: 12, z: -15, roll: 0)
        p.chest = ChestPose(x: -2, y: 12, z: 5, roll: 0)
        p.head = HeadPose(x: 4, y: 14, z: 22, yaw: 52 * DEG, pitch: 10 * DEG, roll: 14 * DEG)
        p.earL = EarPose(pitch: 8 * DEG, splay: 6 * DEG)
        p.earR = EarPose(pitch: 8 * DEG, splay: 4 * DEG)
        p.legFL = LegPose(x: 13, y: 0, z: 9, curl: 1)
        p.legFR = LegPose(x: -4, y: 0, z: 16, curl: 1)
        p.legBL = LegPose(x: 17, y: 0, z: 1, curl: 0.6)
        p.legBR = LegPose(x: -9, y: 0, z: -10, curl: 0.6)
        p.tail.lift = -10 * DEG; p.tail.side = 84 * DEG; p.tail.curlUp = 0; p.tail.curlSide = 140 * DEG
        p.eyes.open = 0
        p.shadow.scale = 1.05
    }

    static func sleepPose(_ q: Double) -> Pose {
        var v = lieBase
        let r = 0.5 - 0.5 * cosT(q)
        v.root.squash = 1 + 0.035 * r
        v.chest.y += 1.3 * r
        v.pelvis.y += 1 * r
        v.head.y += 0.7 * (0.5 - 0.5 * cosT(q - 0.08))
        v.tail.curlSide += 5 * DEG * r
        let g = bump(q, 0.72, 0.03) + 0.6 * bump(q, 0.79, 0.03)
        v.earL.splay += 14 * DEG * g
        v.fx.zzz = 1
        v.fx.phase = q
        return v
    }

    static let sleepRest: Pose = sleepPose(0)

    static let lieDownSeq: ClipSeq = {
        let q = Pose.over(sitBase) { p in
            p.eyes.open = 1
            p.head.pitch = 3 * DEG
        }
        let v = Pose.over(sitBase) { p in
            p.pelvis.y = 11; p.pelvis.z = -12
            p.chest.y = 12; p.chest.z = 6
            p.head.y = 32; p.head.z = 16; p.head.pitch = 6 * DEG; p.head.yaw = 8 * DEG
            p.legFL.x = 8; p.legFL.z = 24
            p.legFR.x = -8; p.legFR.z = 24
            p.legBL.x = 13; p.legBL.z = -5
            p.legBR.x = -12; p.legBR.z = -6
            p.tail.side = 112 * DEG; p.tail.curlSide = 0
            p.eyes.open = 0.78
        }
        let r = Pose.over(lieBase) { p in
            p.pelvis.y = 13
            p.head.y = 22; p.head.x = 5; p.head.z = 21; p.head.yaw = 36 * DEG; p.head.roll = 5 * DEG; p.head.pitch = 2 * DEG
            p.chest.y = 13
            p.legFL.z = 19; p.legFL.curl = 0.6
            p.legFR.z = 19; p.legFR.curl = 0.6
            p.tail.curlSide = 100 * DEG
            p.eyes.open = 0.08
        }
        let g = Pose.over(sleepRest) { p in
            p.root.squash = 0.95
            p.head.y = 13.2
            p.fx.zzz = 0
        }
        return ClipSeq([
            (0, fRest, false),
            (0.26, q, false),
            (0.36, Pose.over(q) { $0.head.y = 61 }, false),
            (0.58, v, false),
            (0.78, r, false),
            (0.9, g, false),
            (1, sleepRest, false),
        ], ["tail": 0.05, "earL": 0.03, "earR": 0.03, "head": 0.02])
    }()

    static func lieDownPose(_ q: Double) -> Pose {
        var v = lieDownSeq.eval(q)
        v.eyes.open *= 1 - bump(q, 0.33, 0.045)
        v.legBL.y += 3.5 * bump(q, 0.12, 0.07)
        v.legBR.y += 3.5 * bump(q, 0.19, 0.07)
        v.legFL.y += 3 * bump(q, 0.43, 0.05)
        v.legFR.y += 3 * bump(q, 0.5, 0.05)
        v.fx.zzz = smooth(0.92, 1, q)
        v.fx.phase = 0
        return v
    }

    static let wakeSeq: ClipSeq = {
        let q = Pose.over(lieBase) { p in
            p.head.y = 24; p.head.x = 8; p.head.yaw = 26 * DEG; p.head.roll = 4 * DEG; p.head.pitch = 0
            p.eyes.open = 0.55
            p.fx.zzz = 0
        }
        let v = Pose.over(fRest) { p in
            p.pelvis.y = 21; p.pelvis.z = -14
            p.chest.y = 19; p.chest.z = 7
            p.head.y = 40; p.head.z = 18; p.head.pitch = 4 * DEG
            p.legFL.z = 20; p.legFR.z = 20
            p.tail.lift = 30 * DEG; p.tail.side = 20 * DEG; p.tail.curlSide = 30 * DEG
            p.eyes.open = 0.6
        }
        let r = Pose.over(fRest) { p in
            p.pelvis.y = 32; p.pelvis.z = -18
            p.chest.y = 13; p.chest.z = 7
            p.head.y = 27; p.head.z = 21; p.head.pitch = -8 * DEG
            p.legFL.x = 11; p.legFL.z = 38
            p.legFR.x = -11; p.legFR.z = 38
            p.legBL.x = 11; p.legBL.z = -18
            p.legBR.x = -11; p.legBR.z = -18
            p.earL.pitch = 13 * DEG; p.earL.splay = 10 * DEG
            p.earR.pitch = 13 * DEG; p.earR.splay = 10 * DEG
            p.tail.lift = 88 * DEG; p.tail.curlUp = 55 * DEG
            p.eyes.open = 0
        }
        let g = Pose.over(r) { p in
            p.pelvis.y = 33.5; p.pelvis.z = -19
            p.chest.y = 11.5
            p.head.y = 25; p.head.pitch = -14 * DEG
            p.legFL.z = 40; p.legFR.z = 40
            p.tail.lift = 96 * DEG; p.tail.curlUp = 40 * DEG
        }
        let c = Pose.over(fRest) { p in
            p.pelvis.y = 27
            p.chest.y = 31; p.chest.z = 15
            p.head.y = 55; p.head.z = 24; p.head.pitch = -3 * DEG
            p.eyes.open = 0.35
        }
        return ClipSeq([
            (0, sleepRest, false),
            (0.13, q, false),
            (0.2, Pose.over(q) { $0.head.y = 24.6 }, false),
            (0.34, v, false),
            (0.46, r, false),
            (0.6, g, false),
            (0.74, c, false),
            (0.9, fRest, false),
            (1, fRest, false),
        ], ["tail": 0.035, "earL": 0.025, "earR": 0.025])
    }()

    static func shiver(_ q: inout Pose, _ v: Double, _ r: Double, _ g: Double, _ c: Double) {
        if v <= r || v >= g { return }
        let w = (v - r) / (g - r)
        let l = pow(sin(.pi * w), 1.2)
        let p = sinT(c * w)
        let ea = sinT(c * w - 0.16)
        q.head.roll += 15 * DEG * l * p
        q.head.yaw += 13 * DEG * l * p
        q.earL.splay += 20 * DEG * l * (0.6 - ea)
        q.earR.splay += 20 * DEG * l * (0.6 + ea)
        q.chest.roll += 4 * DEG * l * sinT(c * w - 0.1)
        q.tail.curlSide -= 14 * DEG * l * sinT(c * w - 0.3)
        q.eyes.open *= 1 - 0.95 * smooth(0, 0.2, w) * (1 - smooth(0.8, 1, w))
    }

    static func wakePose(_ q: Double) -> Pose {
        var v = wakeSeq.eval(q)
        v.fx.zzz = 1 - smooth(0, 0.09, q)
        v.fx.phase = 0
        v.legFL.y += 4 * bump(q, 0.27, 0.05) + 3 * bump(q, 0.4, 0.05) + 5 * bump(q, 0.66, 0.05)
        v.legFR.y += 4 * bump(q, 0.31, 0.05) + 3 * bump(q, 0.43, 0.05) + 5 * bump(q, 0.7, 0.05)
        let r = win(q, 0.44, 0.62, 0.05) * sin(q * 230)
        v.tail.curlSide += 8 * DEG * r
        shiver(&v, q, 0.76, 0.93, 3.5)
        v.eyes.open *= 1 - bump(q, 0.17, 0.03)
        return v
    }

    // MARK: Paws

    static let hitAt = 0.4
    static let reachVec = (x: 5.0, z: 40.0)
    static let swipeAngle = -45 * DEG

    static func mirror(_ q: Pose) -> Pose {
        var v = q
        v.earL = q.earR; v.earR = q.earL
        v.legFL = q.legFR; v.legFR = q.legFL
        v.legBL = q.legBR; v.legBR = q.legBL
        v.root.x = -v.root.x; v.root.yaw = -v.root.yaw; v.root.roll = -v.root.roll
        v.pelvis.x = -v.pelvis.x; v.pelvis.roll = -v.pelvis.roll
        v.chest.x = -v.chest.x; v.chest.roll = -v.chest.roll
        v.head.x = -v.head.x; v.head.yaw = -v.head.yaw; v.head.roll = -v.head.roll
        v.legFL.x = -v.legFL.x; v.legFR.x = -v.legFR.x
        v.legBL.x = -v.legBL.x; v.legBR.x = -v.legBR.x
        v.tail.side = -v.tail.side; v.tail.curlSide = -v.tail.curlSide
        v.eyes.lookX = -v.eyes.lookX
        let tmp = v.fx.impactL
        v.fx.impactL = v.fx.impactR
        v.fx.impactR = tmp
        return v
    }

    static func pawSwipeBase(_ q: Pose, _ left: Bool) -> Pose {
        var r: Pose
        if left {
            r = Pose.over(q) { p in
                p.root.yaw = 24 * DEG
                p.pelvis.x = 0; p.pelvis.y = 21; p.pelvis.z = -13
                p.chest.x = -4; p.chest.y = 36; p.chest.z = 7; p.chest.roll = 10 * DEG
                p.head.x = -9; p.head.y = 57; p.head.z = 14; p.head.yaw = 2 * DEG; p.head.pitch = 2 * DEG; p.head.roll = -16 * DEG
                p.legFL.x = 38; p.legFL.y = 55; p.legFL.z = 10; p.legFL.curl = 0.1
            }
        } else {
            r = Pose.over(q) { p in
                p.root.yaw = 0
                p.pelvis.x = 0; p.pelvis.y = 21; p.pelvis.z = -15
                p.chest.x = -4; p.chest.y = 36; p.chest.z = 2; p.chest.roll = 10 * DEG
                p.head.x = -9; p.head.y = 57; p.head.z = 6; p.head.yaw = 4 * DEG; p.head.pitch = 2 * DEG; p.head.roll = -14 * DEG
                p.legFL.x = 27; p.legFL.y = 47; p.legFL.z = 26; p.legFL.curl = 0.15
            }
        }
        r.legFR.z = 16
        r.earL.pitch = 10 * DEG
        r.earR.pitch = 10 * DEG
        r.tail.side = -10 * DEG
        r.tail.curlSide = -24 * DEG
        return r
    }

    static func swipeGoal(_ q: Pose) -> Pose {
        Pose.over(q) { p in
            p.pelvis.x = 0; p.pelvis.y = 26.5; p.pelvis.z = -12
            p.chest.x = 2; p.chest.y = 20.5; p.chest.z = 18; p.chest.roll = 7 * DEG
            p.head.x = 0; p.head.y = 39; p.head.z = 25; p.head.yaw = 6 * DEG; p.head.pitch = 14 * DEG; p.head.roll = 5 * DEG
            p.legFL.x = reachVec.x; p.legFL.y = 0; p.legFL.z = reachVec.z; p.legFL.curl = 0
            p.legFR.z = 16
            p.earL.pitch = 24 * DEG; p.earL.splay = 6 * DEG
            p.earR.pitch = 24 * DEG; p.earR.splay = 6 * DEG
            p.tail.lift = 60 * DEG; p.tail.side = 4 * DEG; p.tail.curlSide = 4 * DEG
        }
    }

    static func swipeRecover(_ q: Pose) -> Pose {
        Pose.over(q) { p in
            p.chest.y = 28; p.chest.z = 14.5
            p.head.y = 50; p.head.z = 23.5; p.head.pitch = 4 * DEG
            p.legFL.x = 9; p.legFL.y = 7; p.legFL.z = 25; p.legFL.curl = 0.5
        }
    }

    static func swipeSeq(_ base: Pose, _ left: Bool) -> ClipSeq {
        let r = pawSwipeBase(base, left)
        let g = swipeGoal(base)
        let c = Pose.over(g) { p in p.chest.y = 19.8; p.head.y = 38; p.legFL.z = reachVec.z + 0.6 }
        let w = swipeRecover(base)
        return ClipSeq([
            (0, base, false),
            (0.24, r, false),
            (hitAt, g, true),
            (0.55, c, false),
            (0.76, w, false),
            (1, base, false),
        ], ["tail": 0.07, "earL": 0.03, "earR": 0.03])
    }

    static let pawFqRight: ClipSeq = swipeSeq(fRest, false)
    static let pawFqLeft: ClipSeq = swipeSeq(fRest, true)
    static let pawMirrorRight: ClipSeq = swipeSeq(mirror(fRest), false)
    static let pawMirrorLeft: ClipSeq = swipeSeq(mirror(fRest), true)

    static func lqFq(_ g: Double, _ c: Double) -> Pose {
        Pose.lerp(pawFqRight.eval(g), pawFqLeft.eval(g), c)
    }
    static func lqMirror(_ g: Double, _ c: Double) -> Pose {
        Pose.lerp(pawMirrorRight.eval(g), pawMirrorLeft.eval(g), c)
    }

    static func GA(_ yaw: Double, _ v: Double) -> Double {
        max(smooth(-0.6, 0.6, -v * sin(yaw)), smooth(-0.1, 0.6, -cos(yaw)))
    }

    static func oAPaw(_ q: Double, _ v: Double, _ r: Double) -> Pose {
        var g = r > 0 ? lqFq(q, v) : lqMirror(q, v)
        let c = cos(g.root.yaw)
        let w = sin(g.root.yaw)
        func rot(_ x: inout Double, _ z: inout Double) {
            let x0 = x, z0 = z
            x = x0 * c - z0 * w
            z = z0 * c + x0 * w
        }
        rot(&g.legFR.x, &g.legFR.z)
        rot(&g.legBL.x, &g.legBL.z)
        rot(&g.legBR.x, &g.legBR.z)
        g.fx.impactL = q < hitAt ? 0 : pow(clamp(1 - (q - hitAt) / 0.36, 0, 1), 1.4)
        if q >= hitAt {
            g.fx.phase = q < 1 ? clamp((q - hitAt) / 0.36, 0, 1) : 0
        }
        return r > 0 ? g : mirror(g)
    }

    static func pawLeftPose(_ q: Double, _ yaw: Double) -> Pose {
        oAPaw(q, GA(yaw, 1), 1)
    }
    static func pawRightPose(_ q: Double, _ yaw: Double) -> Pose {
        oAPaw(q, GA(yaw, -1), -1)
    }

    static let pawBothSeq: ClipSeq = {
        func legs(_ p: LegPose) -> (LegPose, LegPose) {
            (p, LegPose(x: -p.x, y: p.y, z: p.z, curl: p.curl))
        }
        func both(_ build: (inout Pose) -> Void, _ leg: LegPose) -> Pose {
            var p = fRest
            build(&p)
            let (l, r) = legs(leg)
            p.legFL = l; p.legFR = r
            return p
        }
        let v = both({ p in
            p.pelvis.y = 22; p.pelvis.z = -15
            p.chest.y = 25; p.chest.z = 9
            p.head.x = 0; p.head.y = 46; p.head.z = 19; p.head.pitch = 6 * DEG
            p.earL.pitch = 8 * DEG; p.earR.pitch = 8 * DEG
        }, LegPose(x: 11, y: 4, z: 19, curl: 0.5))
        let r = both({ p in
            p.pelvis.x = 0; p.pelvis.y = 21; p.pelvis.z = -13
            p.chest.x = 0; p.chest.y = 43; p.chest.z = 0
            p.head.x = 0; p.head.y = 65; p.head.z = 6; p.head.yaw = 0; p.head.pitch = -4 * DEG; p.head.roll = 0
            p.earL.pitch = 10 * DEG; p.earL.splay = 8 * DEG
            p.earR.pitch = 10 * DEG; p.earR.splay = 8 * DEG
            p.tail.lift = 25 * DEG; p.tail.curlUp = 50 * DEG; p.tail.side = 0; p.tail.curlSide = 0
            p.eyes.open = 1.12
        }, LegPose(x: 39, y: 58, z: 9, curl: 0.1))
        let g = both({ p in
            p.pelvis.x = 0; p.pelvis.y = 28; p.pelvis.z = -11
            p.chest.x = 0; p.chest.y = 19.5; p.chest.z = 18
            p.head.x = 0; p.head.y = 37; p.head.z = 26; p.head.yaw = 0; p.head.pitch = 16 * DEG; p.head.roll = 0
            p.earL.pitch = 28 * DEG; p.earL.splay = 10 * DEG
            p.earR.pitch = 28 * DEG; p.earR.splay = 10 * DEG
            p.tail.lift = 72 * DEG; p.tail.side = 0; p.tail.curlSide = 0
        }, LegPose(x: 7.5, y: 0, z: reachVec.z, curl: 0))
        let c = Pose.over(g) { p in p.chest.y = 18.6; p.head.y = 35.5 }
        let w = both({ p in
            p.chest.y = 28; p.chest.z = 14.5
            p.head.x = 0; p.head.y = 50; p.head.z = 23.5; p.head.pitch = 4 * DEG
        }, LegPose(x: 9.5, y: 6, z: 25, curl: 0.5))
        return ClipSeq([
            (0, fRest, false),
            (0.07, v, false),
            (0.27, r, false),
            (hitAt, g, true),
            (0.56, c, false),
            (0.78, w, false),
            (1, fRest, false),
        ], ["tail": 0.07, "earL": 0.03, "earR": 0.03])
    }()

    static func pawBothPose(_ q: Double, _ yaw: Double) -> Pose {
        var r = pawBothSeq.eval(q)
        let g = -38 * DEG * sin(yaw) * smooth(0.04, 0.24, q) * (1 - smooth(0.28, hitAt, q))
        r.root.yaw += g
        let c = cos(g)
        let s = sin(g)
        do {
            let x = r.legBL.x, z = r.legBL.z
            r.legBL.x = x * c - z * s
            r.legBL.z = z * c + x * s
        }
        do {
            let x = r.legBR.x, z = r.legBR.z
            r.legBR.x = x * c - z * s
            r.legBR.z = z * c + x * s
        }
        r.fx.impactL = q < hitAt ? 0 : pow(clamp(1 - (q - hitAt) / 0.36, 0, 1), 1.4)
        r.fx.impactR = r.fx.impactL
        if q >= hitAt {
            r.fx.phase = q < 1 ? clamp((q - hitAt) / 0.36, 0, 1) : 0
        }
        return r
    }

    // MARK: Spin & fall

    static let spinPhases: [(String, Double)] = [
        ("legFL", 0), ("legBR", 0.04), ("legFR", 0.5), ("legBL", 0.54),
    ]

    static let purr360Seq: ClipSeq = {
        let q = Pose.over(fRest) { p in
            p.chest.y = 27
            p.head.y = 49; p.head.pitch = 6 * DEG
            p.pelvis.y = 26
            p.tail.lift = 60 * DEG
        }
        let v = Pose.over(fRest) { p in
            p.chest.y = 32; p.chest.z = 14
            p.pelvis.y = 29.5
            p.head.y = 57; p.head.z = 22; p.head.pitch = -7 * DEG
            p.tail.lift = 90 * DEG; p.tail.curlUp = 6 * DEG
        }
        return ClipSeq([
            (0, fRest, false),
            (0.07, q, false),
            (0.17, v, false),
            (0.84, v, false),
            (0.93, Pose.over(fRest) { $0.chest.y = 28.5; $0.head.y = 51 }, false),
            (1, fRest, false),
        ], ["tail": 0.03, "earL": 0.02, "earR": 0.02])
    }()

    static let spinFallSeq: ClipSeq = {
        let legsBase: (inout Pose) -> Void = { p in
            p.legFL = LegPose(x: 14, y: 0, z: 19, curl: 0)
            p.legFR = LegPose(x: -14, y: 0, z: 19, curl: 0)
            p.legBL = LegPose(x: 14, y: 0, z: -19, curl: 0)
            p.legBR = LegPose(x: -14, y: 0, z: -19, curl: 0)
        }
        func withLegs(_ build: (inout Pose) -> Void) -> Pose {
            Pose.over(fRest) { p in
                legsBase(&p)
                build(&p)
            }
        }
        let v = Pose.over(fRest) { p in
            p.root.yaw = -26 * DEG
            p.chest.y = 22
            p.pelvis.y = 21
            p.head.y = 42; p.head.yaw = -14 * DEG
            p.tail.side = 20 * DEG; p.tail.curlSide = 40 * DEG
            p.earL.pitch = 8 * DEG; p.earR.pitch = 8 * DEG
        }
        let r = withLegs { p in
            p.chest.y = 26
            p.pelvis.y = 24
            p.head.y = 48; p.head.pitch = -2 * DEG
            p.earL.pitch = 8 * DEG; p.earL.splay = 14 * DEG
            p.earR.pitch = 8 * DEG; p.earR.splay = 14 * DEG
            p.tail.lift = 30 * DEG; p.tail.curlUp = 10 * DEG; p.tail.side = -25 * DEG; p.tail.curlSide = -95 * DEG
            p.eyes.dizzy = 0.7
        }
        let g = withLegs { p in
            p.root.roll = -10 * DEG
            p.chest.x = 6; p.chest.y = 24
            p.pelvis.x = 3; p.pelvis.y = 22
            p.head.x = 12; p.head.y = 44; p.head.roll = -18 * DEG; p.head.pitch = 4 * DEG
            p.tail.lift = 45 * DEG; p.tail.side = 25 * DEG; p.tail.curlSide = 60 * DEG
            p.eyes.dizzy = 1
            p.legFR = LegPose(x: -14, y: 9, z: 21, curl: 0.3)
            p.legBR.y = 4
        }
        let c = withLegs { p in
            p.root.roll = 13 * DEG; p.root.yaw = -10 * DEG
            p.chest.x = -6; p.chest.y = 25
            p.pelvis.x = -4; p.pelvis.y = 22
            p.head.x = -14; p.head.y = 45; p.head.roll = 20 * DEG; p.head.pitch = -6 * DEG
            p.tail.lift = 60 * DEG; p.tail.side = -20 * DEG; p.tail.curlSide = -50 * DEG
            p.eyes.dizzy = 1
            p.legFL = LegPose(x: 18, y: 17, z: 22, curl: 0.2)
            p.legBL = LegPose(x: 17, y: 9, z: -19, curl: 0)
        }
        let w = Pose.over(fRest) { p in
            p.root.roll = 90 * DEG; p.root.yaw = -30 * DEG; p.root.x = 24; p.root.z = 6; p.root.y = 7
            p.chest.y = 25; p.chest.z = 11
            p.pelvis.y = 25
            p.head.x = -2; p.head.y = 38; p.head.z = 27; p.head.yaw = 8 * DEG; p.head.pitch = 40 * DEG
            p.legFL = LegPose(x: 12, y: -6, z: 18, curl: 0)
            p.legFR = LegPose(x: -6, y: -8, z: 23, curl: 0)
            p.legBL = LegPose(x: 12, y: -6, z: -18, curl: 0)
            p.legBR = LegPose(x: -6, y: -8, z: -23, curl: 0)
            p.tail.lift = 25 * DEG; p.tail.side = -10 * DEG; p.tail.curlUp = 25 * DEG; p.tail.curlSide = 0
            p.eyes.dizzy = 1
        }
        let l = Pose.over(w) { p in
            p.root.roll = 150 * DEG; p.root.yaw = -35 * DEG; p.root.x = 12; p.root.z = 9; p.root.y = 9
            p.head.y = 34; p.head.yaw = -25 * DEG; p.head.pitch = 62 * DEG
            p.legFL.x = 24; p.legFL.y = -13; p.legFL.z = 13
            p.legFR.x = -24; p.legFR.y = -9; p.legFR.z = 12
            p.legBL.x = 26; p.legBL.y = -8; p.legBL.z = -22
            p.legBR.x = -18; p.legBR.y = -13; p.legBR.z = -22
            p.tail.side = 0; p.tail.curlUp = -20 * DEG; p.tail.curlSide = -55 * DEG
        }
        let pf = Pose.over(l) { p in
            p.root.roll = 162 * DEG; p.root.y = 13
            p.head.pitch = 50 * DEG
            p.legFL.x = 28; p.legFL.y = -14; p.legFL.z = 18
            p.legBL.x = 30; p.legBL.y = -8; p.legBL.z = -28
            p.legFR.x = -23; p.legFR.y = -10
            p.legBR.x = -21; p.legBR.y = -14
            p.tail.curlUp = 20 * DEG
        }
        let ea = Pose.over(fRest) { p in
            p.root.roll = 34 * DEG; p.root.yaw = -14 * DEG; p.root.x = 8; p.root.y = 3
            p.chest.y = 18
            p.pelvis.y = 17
            p.head.x = 5; p.head.y = 37; p.head.z = 21; p.head.pitch = 14 * DEG; p.head.roll = -16 * DEG
            p.eyes.dizzy = 0.5
            p.legFL.x = 15; p.legFL.z = 20
            p.legFR.x = -6; p.legFR.z = 17
            p.legBL.x = 14
            p.legBR.x = -7
        }
        let z = withLegs { p in
            p.chest.y = 25
            p.pelvis.y = 23.5
            p.head.y = 46; p.head.pitch = 5 * DEG
        }
        return ClipSeq([
            (0, fRest, false),
            (0.05, v, false),
            (0.13, r, false),
            (0.34, r, false),
            (0.43, g, false),
            (0.51, c, false),
            (0.57, w, true),
            (0.61, pf, false),
            (0.65, l, false),
            (0.82, l, false),
            (0.885, ea, false),
            (0.925, z, false),
            (1, fRest, false),
        ], ["tail": 0.02, "earL": 0.012, "earR": 0.012])
    }()

    static let spinAccum: [Double] = {
        var r = [0.0]
        for g in 0..<200 {
            let x = Double(g)
            let v = min(1, (x + 0.5) / 200 / 0.14) * pow(1 - (x + 0.5) / 200, 0.75)
            r.append(r[g] + v)
        }
        return r
    }()

    static func spinAngle(_ g: Double) -> Double {
        let c = clamp((g - 0.05) / (0.4 - 0.05)) * 200
        let w = min(199, Int(floor(c)))
        return (3 * TAU * mix(spinAccum[w], spinAccum[w + 1], c - Double(w))) / spinAccum[200]
    }

    static func rotateLegs(_ q: inout Pose, _ amount: Double, _ rate: Double, _ duty: Double, _ lift: Double, _ weight: Double, _ phases: [(String, Double)]) {
        for (name, phase) in phases {
            let ea = frac(amount / rate - phase)
            var ia: Double
            var za = 0.0
            var rq = 0.0
            if ea < duty {
                ia = rate * (duty / 2 - ea)
            } else {
                let wa = (ea - duty) / (1 - duty)
                ia = rate * duty * (smooth(0, 1, wa) - 0.5)
                za = sin(.pi * wa)
                rq = za * za
            }
            ia *= weight
            func apply(_ x: inout Double, _ y: inout Double, _ z: inout Double, _ curl: inout Double) {
                let n = x, v = z
                x = n * cos(ia) + v * sin(ia)
                z = v * cos(ia) - n * sin(ia)
                y += lift * weight * za
                curl = max(curl, 0.9 * weight * rq)
            }
            switch name {
            case "legFL": withUnsafeMutablePointer(to: &q.legFL) { p in apply(&p.pointee.x, &p.pointee.y, &p.pointee.z, &p.pointee.curl) }
            case "legFR": withUnsafeMutablePointer(to: &q.legFR) { p in apply(&p.pointee.x, &p.pointee.y, &p.pointee.z, &p.pointee.curl) }
            case "legBL": withUnsafeMutablePointer(to: &q.legBL) { p in apply(&p.pointee.x, &p.pointee.y, &p.pointee.z, &p.pointee.curl) }
            default: withUnsafeMutablePointer(to: &q.legBR) { p in apply(&p.pointee.x, &p.pointee.y, &p.pointee.z, &p.pointee.curl) }
            }
        }
    }

    static func purr360Pose(_ q: Double) -> Pose {
        var v = purr360Seq.eval(q)
        let r = win(q, 0.07, 0.95, 0.1)
        let g = clamp((q - 0.09) / 0.8)
        let c = 0.16
        let w = (TAU * (g < c ? g * g / (2 * c) : (g > 1 - c ? 1 - c - (1 - g) * (1 - g) / (2 * c) : g - c / 2))) / (1 - c)
        v.root.yaw = q >= 0.89 ? TAU : w
        let l = 6.0
        let p = (v.root.yaw / TAU) * l
        rotateLegs(&v, v.root.yaw, TAU / l, 0.56, 12, win(q, 0.08, 0.92, 0.07), spinPhases)
        let ea = 0.5 - 0.5 * cosT(2 * p - 0.05)
        v.chest.y += 1.9 * r * ea
        v.pelvis.y += 1.6 * r * (0.5 - 0.5 * cosT(2 * p - 0.12))
        v.head.y += 2 * r * (0.5 - 0.5 * cosT(2 * p - 0.16))
        v.head.roll += 7 * DEG * r * sinT(p - 0.1)
        v.head.yaw += 14 * DEG * r
        v.chest.roll += 4 * DEG * r * sinT(p)
        v.pelvis.roll -= 4 * DEG * r * sinT(p)
        v.tail.wave += 0.1 * r
        v.tail.phase = -TAU * 9 * q
        v.tail.curlSide += 9 * DEG * r * sin(TAU * 17 * q) - 10 * DEG * r * win(q, 0.1, 0.9, 0.15)
        v.eyes.happy = smooth(0.09, 0.14, q) * (1 - smooth(0.9, 0.95, q))
        v.fx.purr = r
        v.fx.hearts = win(q, 0.16, 0.97, 0.1)
        v.fx.phase = q < 1 ? frac(q * 2) : 0
        return v
    }

    static func redistributeRoot(_ qIn: Pose) -> Pose {
        var q = qIn
        let vx = q.root.x
        let rz = q.root.z
        let c = cos(q.root.roll)
        let s = sin(q.root.roll)
        q.root.x = 0
        q.root.z = 0
        q.pelvis.x += vx * c; q.pelvis.y -= vx * s; q.pelvis.z += rz
        q.chest.x += vx * c; q.chest.y -= vx * s; q.chest.z += rz
        q.head.x += vx * c; q.head.y -= vx * s; q.head.z += rz
        for _ in 0..<1 {
            q.legFL.x += vx * c; q.legFL.y -= vx * s; q.legFL.z += rz
            q.legFR.x += vx * c; q.legFR.y -= vx * s; q.legFR.z += rz
            q.legBL.x += vx * c; q.legBL.y -= vx * s; q.legBL.z += rz
            q.legBR.x += vx * c; q.legBR.y -= vx * s; q.legBR.z += rz
        }
        return q
    }

    static func spinFallPose(_ q: Double) -> Pose {
        var v = redistributeRoot(spinFallSeq.eval(q))
        let r = clamp((q - 0.05) / (0.4 - 0.05))
        let g = spinAngle(q)
        let c = win(q, 0.07, 0.43, 0.05)
        v.root.yaw += g
        rotateLegs(&v, g, TAU * 0.42, 0.5, 12, c, spinPhases)
        v.root.x += 3.5 * c * sinT(g / TAU)
        v.root.z += 3.5 * c * cosT(g / TAU)
        v.root.roll += 6 * DEG * c * sinT(r * 3)
        v.head.roll += 9 * DEG * c * sinT(r * 3 - 0.12)
        let w = win(q, 0.64, 0.85, 0.05)
        let l = (q - 0.64) / 0.115
        v.legFL.z += 3.5 * w * sinT(l)
        v.legBL.z += 3 * w * sinT(l - 0.3)
        v.legFR.z += 2 * w * sinT(l - 0.5)
        v.legBR.y += 2 * w * sinT(l - 0.2)
        v.head.roll += 7 * DEG * w * sinT(l * 0.5)
        v.tail.curlUp += 40 * DEG * bump(q, 0.745, 0.05)
        v.eyes.dizzy = smooth(0.12, 0.2, q) * (1 - smooth(0.885, 0.9, q))
        shiver(&v, q, 0.885, 0.985, 3)
        v.eyes.phase = q < 0.92 ? 3 * q * TAU : 0
        v.fx.stars = smooth(0.52, 0.6, q) * (1 - smooth(0.85, 0.9, q))
        v.fx.phase = q < 0.95 ? frac(q * 3) : 0
        return v
    }

    // MARK: Stretch

    static func stretchPose(_ q: Double, _ height: Double) -> Pose {
        let r = clamp(height / 34)
        let g = 0.5 - 0.5 * cosT(2 * q)
        let c = 0.5 - 0.5 * cosT(q)
        var w = Pose.over(fRest) { p in
            p.pelvis.x = 0; p.pelvis.y = 32 - 2 * r; p.pelvis.z = -20 - 1.5 * c
            p.chest.x = 0; p.chest.y = 15.5 + 8 * r + 0.6 * g; p.chest.z = 11 - c
            p.head.x = 0; p.head.y = 32 + 27 * r + 0.8 * g; p.head.z = 21 - 9 * r - c
            p.head.yaw = 0; p.head.roll = 3 * DEG * sinT(q); p.head.pitch = (4 - 2 * r) * DEG
            p.earL.pitch = 14 * DEG; p.earL.splay = 8 * DEG
            p.earR.pitch = 14 * DEG; p.earR.splay = 8 * DEG
            p.tail.lift = 74 * DEG; p.tail.curlUp = 34 * DEG
            p.tail.side = 12 * DEG * sinT(q); p.tail.curlSide = 34 * DEG * sinT(q - 0.14)
        }
        for side in [1.0, -1.0] {
            let x = side * (6.5 - r)
            let y = height
            let z = reachVec.z
            if side > 0 {
                w.legFL.x = x; w.legFL.y = y; w.legFL.z = z; w.legFL.curl = 0
                w.legBL.z = -22
            } else {
                w.legFR.x = x; w.legFR.y = y; w.legFR.z = z; w.legFR.curl = 0
                w.legBR.z = -22
            }
        }
        w.eyes.open = 1 - bump(q, 0.5, 0.05)
        return w
    }

    static func stretchDefault(_ q: Double) -> Pose { stretchPose(q, 0) }

    // MARK: Meow

    static let meowAtCurve = (up: 0.17, down: 0.72, end: 0.95)

    static func meowAt(_ q: Double) -> Double {
        smooth(0.03, meowAtCurve.up, q) * (1 - smooth(meowAtCurve.down, meowAtCurve.end, q))
            - 0.16 * bump(q, 0.03, 0.05)
    }

    static func scream(_ pose: inout Pose, _ v: Double, _ r: Double, _ g: Double) {
        let c = v * (0.6 + 0.4 * r)
        let w = clamp(v, 0, 1)
        let l = max(0, v) * r
        pose.pelvis.y += -1.5 * c
        pose.chest.y += 3 * c; pose.chest.z += 1.5 * c
        pose.head.y += 6 * c; pose.head.z += 3 * c; pose.head.pitch += -19 * DEG * c
        pose.earL.pitch += 20 * DEG * c; pose.earL.splay += 16 * DEG * c
        pose.earR.pitch += 20 * DEG * c; pose.earR.splay += 16 * DEG * c
        pose.tail.lift += 16 * DEG * c; pose.tail.curlUp += -22 * DEG * c
        pose.mouth.open = max(pose.mouth.open, w * (0.62 + 0.38 * r) * (1 + 0.07 * sin(g * 41)))
        pose.head.x += 0.5 * l * sin(g * 67)
        pose.head.roll += 1.6 * DEG * l * sin(g * 53)
        pose.eyes.happy = max(pose.eyes.happy, smooth(0.3, 0.7, v))
        pose.fx.meow = max(pose.fx.meow, w)
        pose.fx.loud = r
        pose.fx.boil = Double(Int(floor(g * 7)) % 3)
    }

    static func meowPose(_ q: Double) -> Pose {
        var p = fRest
        scream(&p, meowAt(q), 1, q * 1.1)
        return p
    }

    // MARK: Roll

    static let rollBase: Pose = Pose.make { p in
        p.root.pivotY = 22
        p.pelvis = PelvisPose(x: 0, y: 18, z: -10, roll: 0)
        p.chest = ChestPose(x: 0, y: 26, z: 0, roll: 0)
        p.head = HeadPose(x: 0, y: 21, z: 14, yaw: 0, pitch: 32 * DEG, roll: 0)
        p.legFL = LegPose(x: 7, y: 3, z: 6, curl: 1)
        p.legFR = LegPose(x: -7, y: 3, z: 6, curl: 1)
        p.legBL = LegPose(x: 9, y: 2, z: -2, curl: 1)
        p.legBR = LegPose(x: -9, y: 2, z: -2, curl: 1)
        p.tail = TailPose(lift: -115 * DEG, side: 0, curlUp: -120 * DEG, curlSide: 0, wave: 0, phase: 0, ground: 0)
    }

    static func rollPose(_ q: Double) -> Pose {
        var v = rollBase
        let r = TAU * q
        v.root.pitch = r
        let g = pow(0.5 + 0.5 * cos(r - 130 * DEG), 1.5)
        v.earL.pitch = (10 + 85 * g) * DEG
        v.earR.pitch = v.earL.pitch
        v.root.y = 2 * g
        v.shadow.scale = 1 - 0.06 * g
        return v
    }

    // MARK: Registry

    static let names: [String] = [
        "idle", "walk", "run", "sit", "loading", "lieDown", "sleep", "wake",
        "pawLeft", "pawRight", "pawBoth", "spinFall", "purr360", "stretch", "meow", "roll",
    ]

    static let clips: [String: Clip] = [
        "idle": Clip(label: "Idle", duration: 4, loop: true, frames: 32, pose: { q, _ in idlePose(q) }),
        "walk": Clip(label: "Walk", duration: 0.72, loop: true, frames: 16, pose: { q, _ in walkPose(q) }, strideLength: walkStride),
        "run": Clip(label: "Run", duration: 0.44, loop: true, frames: 12, pose: { q, _ in runPose(q) }, strideLength: runStride),
        "sit": Clip(label: "Sit", duration: 4, loop: true, frames: 32, pose: { q, _ in sitPose(q) }),
        "loading": Clip(label: "Loading", duration: 3.2, loop: true, frames: 32, pose: { q, _ in loadingPose(q) }),
        "lieDown": Clip(label: "Lie down", duration: 2.1, loop: false, frames: 32, pose: { q, _ in lieDownPose(q) }, next: "sleep"),
        "sleep": Clip(label: "Sleep", duration: 3.6, loop: true, frames: 32, pose: { q, _ in sleepPose(q) }),
        "wake": Clip(label: "Wake up", duration: 2.8, loop: false, frames: 42, pose: { q, _ in wakePose(q) }, next: "idle"),
        "pawLeft": Clip(label: "Left paw", duration: 0.42, loop: false, frames: 16, pose: { q, yaw in pawLeftPose(q, yaw) }, next: "idle", hit: hitAt, reach: (x: 5, z: 40)),
        "pawRight": Clip(label: "Right paw", duration: 0.42, loop: false, frames: 16, pose: { q, yaw in pawRightPose(q, yaw) }, next: "idle", hit: hitAt, reach: (x: -5, z: 40)),
        "pawBoth": Clip(label: "Both paws", duration: 0.52, loop: false, frames: 20, pose: { q, yaw in pawBothPose(q, yaw) }, next: "idle", hit: hitAt, reach: (x: 0, z: 40)),
        "spinFall": Clip(label: "Spin and fall", duration: 3.6, loop: false, frames: 48, pose: { q, _ in spinFallPose(q) }, next: "idle"),
        "purr360": Clip(label: "Purr and turn", duration: 2.6, loop: false, frames: 40, pose: { q, _ in purr360Pose(q) }, next: "idle"),
        "stretch": Clip(label: "Stretch", duration: 2.8, loop: true, frames: 24, pose: { q, _ in stretchDefault(q) }),
        "meow": Clip(label: "Meow", duration: 1.1, loop: false, frames: 28, pose: { q, _ in meowPose(q) }, next: "idle"),
        "roll": Clip(label: "Roll", duration: 0.64, loop: true, frames: 24, pose: { q, _ in rollPose(q) }),
    ]

    static let strideLengths: [String: Double] = ["walk": walkStride, "run": runStride]
}

extension Pose {
    func with(_ build: (inout Pose) -> Void) -> Pose {
        var p = self
        build(&p)
        return p
    }
}
