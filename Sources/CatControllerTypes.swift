import Foundation

// Controller constants, tuning, caches and gesture recognition
// (original CatController module, MIT License).

struct Tune {
    let tow = 0.026
    let towMax = 34.0
    let back = 200.0
    let backLag = 0.06
    let lead = (0.045, 0.115)
    let look = 0.12
    let turn = 21.0
    let turnMax = 17.0
    let dash = 0.3
    let jumpPx = 150.0
    let walkOn = 20.0
    let walkOff = 9.0
    let runOn = 185.0
    let runOff = 130.0
    let walkRate = 3.5
    let runRate = 4.6
    let stretch = (1.32, 1.8)
    let easeWalk = 2.4
    let easeRun = 2.9
    let stepAt = 9.0
    let stepMax = 17.0
    let settleAt = 2.2
    let sitAfter = 1.0
    let sleepAfter = 2.2
    let faceAfter = 0.5
    let wakePx = 5.0
    let runWakePx = 26.0
    let fastWake = 0.26
    let hardStrokes = 4
    let hardWithin = 1.0
    let hardLen = 55.0
    let hardSpeed = 1100.0
    let hardEach = 420.0
    let hardEven = 0.25
    let softStrokes = 3
    let softMin = 0.45
    let softWithin = 2.6
    let softLenMin = 7.0
    let softLenMax = 200.0
    let softDurMin = 0.06
    let softDur = 0.36
    let softSpeedMin = 40.0
    let softSpeed = 1100.0
    let softEven = 0.3
    let softGrow = 1.5
    let straight = 1.27
    let cooldown = 1.2
    let quiet = 0.35
    let rollRates = (1.15, 3.0)
    let rollPx = (250.0, 4500.0)
    let rollQuiet = 0.16
    let rollFinish = 3.3
    let rollUp = 0.9
    let rollDemo = 1.6
    let touchLift = 44.0
    let tapMs = 260.0
    let longPressMs = 480.0
    let slop = 10.0
}

final class SwipeTracker {
    struct Point { var x: Double; var y: Double; var t: Double }
    struct Stroke {
        var len: Double
        var dur: Double
        var path: Double
        var ux: Double
        var uy: Double
        var t0: Double
        var t: Double
        var mx: Double
        var my: Double
    }
    struct Cur {
        var px: Double; var py: Double; var pt: Double
        var ex: Double; var ey: Double; var et: Double
        var path: Double; var pathE: Double
    }
    struct ReadResult {
        var kind: String?
        var n: Int
        var x: Double
        var y: Double
        var len: Double
    }

    let tune = Tune()
    var strokes: [Stroke] = []
    var last: Point?
    var cur: Cur?

    func reset() {
        strokes = []
        last = nil
        cur = nil
    }

    @discardableResult
    func add(_ x: Double, _ y: Double, _ t: Double) -> Bool {
        guard let o = last, var k = cur else {
            last = Point(x: x, y: y, t: t)
            cur = Cur(px: x, py: y, pt: t, ex: x, ey: y, et: t, path: 0, pathE: 0)
            return false
        }
        let ga = hypot(x - o.x, y - o.y)
        if ga < 2.5 {
            if hypot(k.ex - k.px, k.ey - k.py) < 4 { k.pt = t; cur = k }
            return false
        }
        last = Point(x: x, y: y, t: t)
        k.path += ga
        let pa = k.ex - k.px
        let uq = k.ey - k.py
        let pq = hypot(pa, uq)
        if pq < 4 {
            k.ex = x; k.ey = y; k.et = t; k.pathE = k.path
            cur = k
            return false
        }
        let pqv = ((x - k.ex) * pa + (y - k.ey) * uq) / pq
        if pqv >= 0 {
            k.ex = x; k.ey = y; k.et = t; k.pathE = k.path
            cur = k
            return false
        }
        if -pqv < max(5, 0.1 * pq) {
            cur = k
            return false
        }
        strokes.append(Stroke(
            len: pq, dur: max(0.004, (k.et - k.pt) / 1000), path: k.pathE,
            ux: pa / pq, uy: uq / pq, t0: k.pt, t: k.et,
            mx: (k.ex + k.px) / 2, my: (k.ey + k.py) / 2))
        if strokes.count > 24 { strokes.removeFirst() }
        cur = Cur(
            px: k.ex, py: k.ey, pt: k.et, ex: x, ey: y, et: t,
            path: hypot(x - k.ex, y - k.ey), pathE: hypot(x - k.ex, y - k.ey))
        return true
    }

    func chain(_ minLen: Double, _ maxDur: Double) -> [Stroke] {
        var out: [Stroke] = []
        var i = strokes.count - 1
        while i >= 0 {
            let ga = strokes[i]
            if ga.len < minLen || ga.dur > maxDur
                || ga.path / ga.len > tune.straight + (ga.len < 32 ? 4.5 : 1.5) / ga.len {
                break
            }
            if let k = out.last, ga.ux * k.ux + ga.uy * k.uy > -0.78 || k.t0 - ga.t > 60 {
                break
            }
            out.append(ga)
            i -= 1
        }
        return out
    }

    func read(_ now: Double) -> ReadResult {
        let hard = tune
        let soft = tune
        let chainAll = chain(soft.softLenMin, 0.6)
        guard let g = cur else { return ReadResult(kind: nil, n: 0, x: 0, y: 0, len: 0) }
        let ka = (!chainAll.isEmpty && now - chainAll[0].t < 420) ? chainAll : []
        var pa = ReadResult(kind: nil, n: ka.count, x: 0, y: 0, len: 0)
        if ka.isEmpty { return pa }
        let uq = Array(ka.prefix(2))
        for b in uq {
            pa.x += b.mx / Double(uq.count)
            pa.y += b.my / Double(uq.count)
            pa.len = max(pa.len, b.len)
        }
        func sum(_ arr: ArraySlice<Stroke>, _ f: (Stroke) -> Double) -> Double {
            arr.reduce(0) { $0 + f($1) }
        }
        func evenness(_ arr: [Stroke]) -> Double {
            let lens = arr.map { $0.len }
            return lens.max()! / lens.min()!
        }
        if ka.count >= hard.hardStrokes {
            let bq = Array(ka.prefix(hard.hardStrokes))
            let sq = sum(bq[...]) { $0.len }
            let xq = sum(bq[...]) { $0.dur }
            if xq <= hard.hardWithin
                && sq / Double(bq.count) >= hard.hardLen
                && sq / xq >= hard.hardSpeed
                && bq.allSatisfy({ $0.len / $0.dur >= hard.hardEach })
                && evenness(bq) >= hard.hardEven {
                pa.kind = "hard"
                return pa
            }
        }
        let filtered = ka.enumerated().filter { _, b in
            now - b.t0 < soft.softWithin * 1000 && b.len <= soft.softLenMax && b.dur >= soft.softDurMin
        }
        let wq = filtered.map { $0.element }
        if wq.count >= soft.softStrokes && filtered.last?.offset == wq.count - 1 {
            let bq = sum(wq[...]) { $0.len }
            let sq = sum(wq[...]) { $0.dur }
            let xq = Double(wq.count)
            func rate(_ arr: ArraySlice<Stroke>) -> Double {
                let lens = arr.reduce(0) { $0 + $1.len }
                let durs = arr.reduce(0) { $0 + $1.dur }
                return lens / durs
            }
            let rv = Array(wq.prefix(soft.softStrokes))
            let lv = hypot(rv[0].mx - rv[rv.count - 1].mx, rv[0].my - rv[rv.count - 1].my)
            let rvDur = max(0.03, (g.et - g.pt) / 1000)
            let ev = hypot(g.ex - g.px, g.ey - g.py)
            let mv = rate(wq.prefix(2)) > soft.softGrow * rate(wq.dropFirst(2))
                || (ev > 0.6 * wq[0].len && ev / rvDur > (soft.softGrow * 1.25 * bq) / sq)
            let lastT0 = wq[wq.count - 1].t0
            if (now - lastT0) / 1000 >= soft.softMin
                && sq / xq <= soft.softDur
                && bq / sq >= soft.softSpeedMin
                && bq / sq < soft.softSpeed
                && rate(wq.prefix(2)) < soft.softSpeed
                && evenness(rv) >= soft.softEven
                && lv < (1.1 * bq) / xq
                && !mv {
                pa.kind = "soft"
            }
        }
        return pa
    }
}

struct Gait {
    var stride = 60.0
    var mid: [String: Double] = [:]
    var air: [Double] = []
    var airAt: (Double) -> Double = { _ in -1 }
}

struct Facts {
    var sitAt = 0.0
    var riseAt = 0.35
    var gait: [String: Gait] = [:]
    var hit = 0.4
    var reach = 0.0
    var spin = 0.0
    var spin0 = 0.0
}

let legNames = ["legFL", "legFR", "legBL", "legBR"]

func legAt(_ p: Pose, _ name: String) -> LegPose {
    switch name {
    case "legFL": return p.legFL
    case "legFR": return p.legFR
    case "legBL": return p.legBL
    default: return p.legBR
    }
}

func setLegAt(_ p: inout Pose, _ name: String, _ v: LegPose) {
    switch name {
    case "legFL": p.legFL = v
    case "legFR": p.legFR = v
    case "legBL": p.legBL = v
    default: p.legBR = v
    }
}

func jointAt(_ p: Pose, _ name: String) -> (Double, Double, Double) {
    switch name {
    case "pelvis": return (p.pelvis.x, p.pelvis.y, p.pelvis.z)
    case "chest": return (p.chest.x, p.chest.y, p.chest.z)
    default: return (p.head.x, p.head.y, p.head.z)
    }
}

enum CatFacts {
    static let value: Facts = {
        var facts = Facts()
        let clips = CatClips.clips
        func sitAt(_ clipName: String, _ a: Double, _ b: Double, _ target: Pose) -> Double {
            var pq = a
            var best = 1e9
            for wq in 0...80 {
                let t = mix(a, b, Double(wq) / 80)
                let pose = clips[clipName]!.pose(t, 0)
                var xq = 0.0
                for joint in ["pelvis", "chest", "head"] {
                    let p0 = jointAt(pose, joint)
                    let p1 = jointAt(target, joint)
                    xq += pow(p0.0 - p1.0, 2) + pow(p0.1 - p1.1, 2) + pow(p0.2 - p1.2, 2)
                }
                if xq < best {
                    best = xq
                    pq = t
                }
            }
            return pq
        }
        facts.sitAt = sitAt("lieDown", 0, 0.6, clips["sit"]!.pose(0, 0))
        let idle0 = clips["idle"]!.pose(0, 0)
        facts.riseAt = 0.35
        for ga in 0...100 {
            if clips["wake"]!.pose(Double(ga) / 100, 0).pelvis.y > 0.8 * idle0.pelvis.y {
                facts.riseAt = Double(ga) / 100
                break
            }
        }
        for ga in ["walk", "run"] {
            var pa = Gait()
            pa.stride = clips[ga]!.strideLength ?? CatClips.strideLengths[ga] ?? 60
            var mid: [String: (Double, Double)] = [:]
            for name in legNames { mid[name] = (1e9, -1e9) }
            var air: [Bool] = []
            var poses: [Pose] = []
            for step in 0..<72 {
                let pose = clips[ga]!.pose(Double(step) / 72, 0)
                poses.append(pose)
                var wq = 1e9
                for name in legNames {
                    let leg = legAt(pose, name)
                    wq = min(wq, leg.y)
                    mid[name]!.0 = min(mid[name]!.0, leg.z)
                    mid[name]!.1 = max(mid[name]!.1, leg.z)
                }
                air.append(wq > 0.4)
            }
            for name in legNames { pa.mid[name] = (mid[name]!.0 + mid[name]!.1) / 2 }
            for step in 0..<72 {
                if !air[step] {
                    pa.air.append(-1)
                    continue
                }
                var before = 0
                var after = 0
                while before < 72 && air[(step - before - 1 + 72 * 4) % 72] { before += 1 }
                while after < 72 && air[(step + after + 1) % 72] { after += 1 }
                pa.air.append((Double(before) + 0.5) / Double(before + after + 1))
            }
            let airCopy = pa.air
            pa.airAt = { pq in
                airCopy[Int(floor(frac(pq) * 72)) % 72]
            }
            facts.gait[ga] = pa
        }
        let oa = clips["pawLeft"]!
        facts.hit = oa.hit ?? 0.4
        facts.reach = ((oa.reach?.z) ?? oa.pose(facts.hit, 0).legFL.z) + 1.8
        let l0 = clips["loading"]!.pose(0, 0)
        let l1 = clips["loading"]!.pose(0.02, 0)
        var diff = l1.spinner.phase - l0.spinner.phase + 1
        diff = diff - floor(diff)
        facts.spin = diff / 0.02 / clips["loading"]!.duration
        facts.spin0 = l0.spinner.phase
        return facts
    }()
}
