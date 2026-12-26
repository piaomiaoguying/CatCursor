import Foundation

// Cat behaviour controller (original CatController module, MIT License).

struct SwipeInfo {
    var n = 0
    var kind: String? = nil
    var x = 0.0
    var y = 0.0
    var len = 0.0
}

struct HistPoint { var x: Double; var y: Double; var t: Double }

struct PointerState {
    var x: Double
    var y: Double
    var t: Double?
    var hist: [HistPoint]
    var seen: Bool
}

final class PendingClip {
    var name: String
    var t: Double
    var full = false
    var hx: Double? = nil
    var hz: Double? = nil
    var len = 0.0
    var far = 0.0
    var v = 0.0
    var sum = 0.0
    init(name: String, t: Double) { self.name = name; self.t = t }
}

final class DashState {
    var v: Double
    var max: Double
    init(v: Double, max: Double) { self.v = v; self.max = max }
}

final class StepState {
    var u = 0.0
    var dur = 0.0
    var x = 0.0
    var z = 0.0
    var h = 0.0
    var tx: Double? = nil
    var tz: Double? = nil
}

final class FootState {
    var x = 0.0, z = 0.0, y = 0.0
    var rx = 0.0, rz = 0.0, h = 0.0
    var step: StepState? = nil
    var down = false
    var bx = 0.0, bz = 0.0, by = 0.0, curl = 0.0
    var lx = 0.0, lz = 0.0
    var wasHit = false
}

final class PawSwipeState {
    var side: String
    var t: Double
    var hit: Bool
    var now = false
    var chained = false
    var mv: Double? = nil
    var hx: Double? = nil
    var hz: Double? = nil
    var cx = 0.0
    var cz = 0.0
    init(side: String, t: Double, hit: Bool) { self.side = side; self.t = t; self.hit = hit }
}

final class MeowState {
    var t = 0.0
    var clock = 0.0
    var loud: Double
    var to: Double
    init(loud: Double) { self.loud = loud; self.to = loud }
}

final class GrabState {
    var on: Bool
    var g: Double
    var h: Double
    var dy: Double
    var off: Double
    var t: Double
    var until: Double
    var x = 0.0
    var z = 0.0
    var c = 0.0
    var s = 0.0
    init(on: Bool, g: Double, h: Double, dy: Double, off: Double, t: Double, until: Double) {
        self.on = on; self.g = g; self.h = h; self.dy = dy; self.off = off; self.t = t; self.until = until
    }
}

final class RollState {
    var d = 0.0
    var dir = 1.0
    var rate = 0.0
    var until = -1e9
    var demo = -1e9
}

final class LeapState {
    var t = 0.0
    var dur: Double
    var r: Double
    var s: Double
    var yaw: Double
    var x: Double
    var z: Double
    var px: Double
    var py: Double
    init(t: Double, dur: Double, r: Double, s: Double, yaw: Double, x: Double, z: Double, px: Double, py: Double) {
        self.t = t; self.dur = dur; self.r = r; self.s = s; self.yaw = yaw
        self.x = x; self.z = z; self.px = px; self.py = py
    }
}

final class PoseBlend {
    var dur: Double
    var t = 0.0
    var fresh = true
    init(dur: Double) { self.dur = dur }
}

struct TurnTarget {
    var to: Double
    var w: Double
}

struct GripPoint {
    var x: Double
    var y: Double
    var g: Double
    var on: Bool
}

final class CatResult {
    var pose: Pose
    var x: Double
    var y: Double
    var scale: Double
    var state: String
    var hotspot: (x: Double, y: Double)
    var grip: GripPoint?
    var away: Double
    init(pose: Pose, x: Double, y: Double, scale: Double, state: String, hotspot: (x: Double, y: Double), grip: GripPoint?, away: Double) {
        self.pose = pose; self.x = x; self.y = y; self.scale = scale; self.state = state
        self.hotspot = hotspot; self.grip = grip; self.away = away
    }
}

struct SpringState { var vx = 0.0; var vz = 0.0; var tx = 0.0; var tz = 0.0; var ax = 0.0; var az = 0.0 }
struct LookSpring { var yaw = 0.0; var ex = 0.0; var ey = 0.0; var w = 1.0 }
struct SpringY { var x = 0.0; var v = 0.0 }

final class CatController {
    let tune = Tune()
    let facts = CatFacts.value
    let clips = CatClips.clips
    let reach: Double

    var GA: Double
    var kA: Bool
    var PA = Double.infinity
    var Uq = Double.infinity
    var RA: PointerState
    let rV = SwipeTracker()
    var lV = 0.0
    var eV = 0.0
    var MV = 0.0
    var M = 0.0
    var swipeInfo = SwipeInfo()
    var hA = true
    var d = -1e9
    var DA = -1e9
    var n = -1e9
    var Y: String? = nil
    var s = false
    var t = (x: 0.0, z: 0.0)
    var l = (x: 0.0, z: 0.0)
    var q: Double
    var V = 0.0
    var r = 0.0
    var g: Double
    var C = (x: 0.0, z: 0.0)
    var w: DashState? = nil
    var L = 0.0
    var P = false
    var EA = 0.0
    var Z: TurnTarget? = nil
    var IA: LeapState? = nil
    var zA: String? = nil
    var rq = 0.0
    var nA = "idle"
    var vA = 0.0
    var WA = 0.0
    var jq = 0.0
    var YA = 0.0
    var vq = 0.0
    var hq = 0.0
    var oq = 0.0
    var XA = 0.0
    var Sq = (x: 0.0, y: 0.0)
    var FA = 0.0
    var pA: PendingClip
    var mq = false
    var qV = 0.0
    var uq = 0.0
    var yV = 0.0
    var j: PawSwipeState? = nil
    var xA: [String] = []
    var eA: [String]? = nil
    var yA = "idle"
    var tq: MeowState? = nil
    var mA: GrabState? = nil
    var bA = RollState()
    var Xq: [Double]
    var zq: [Double]
    var Nq: [Double]
    var Zq: [Double]
    var Aq: [Double]
    var dq: PoseBlend? = nil
    var Lq = 1.0 / 60.0
    var nV = 0.0
    var SV = 0.0
    var EV = SpringState()
    var mV = SpringY()
    var AV = LookSpring()
    var oV: [String: FootState] = [:]
    var pV: CatResult? = nil

    let sinE = RigConstants.sinElev
    let cosE = RigConstants.cosElev
    let perspective = pow(RigConstants.sinElev, 0.62)
    let headingDefault = -Double.pi / 4
    let flatCount = Pose.flatCount
    let rootYawIndex = 3

    let pawClipForSide: [String: String] = ["left": "pawLeft", "right": "pawRight", "both": "pawBoth"]
    let sideForPawClip: [String: String] = ["pawLeft": "left", "pawRight": "right", "pawBoth": "both"]
    let legsForSide: [String: [String]] = [
        "left": ["legFL"], "right": ["legFR"], "both": ["legFL", "legFR"],
    ]

    init(x: Double = 0, y: Double = 0, scale: Double = 1, reducedMotion: Bool = false, heading: Double = -Double.pi / 4) {
        GA = scale
        kA = reducedMotion
        q = heading
        g = heading
        RA = PointerState(x: x, y: y, t: nil, hist: [], seen: false)
        reach = CatFacts.value.reach
        let oA = reach
        let sinE = RigConstants.sinElev
        let dv = sinE
        t = (x / scale - oA * sin(heading), y / (scale * dv) - oA * cos(heading))
        C = (x / scale, y / (scale * dv))
        Sq = (x, y)
        pA = PendingClip(name: "idle", t: 0)
        Xq = [Double](repeating: 0, count: Pose.flatCount)
        zq = [Double](repeating: 0, count: Pose.flatCount)
        Nq = [Double](repeating: 0, count: Pose.flatCount)
        Zq = [Double](repeating: 0, count: Pose.flatCount)
        Aq = [Double](repeating: 0, count: Pose.flatCount)
        readFlat(clips["idle"]!.pose(0, 0), &Xq)
        zq = Xq
    }

    // MARK: Coordinate helpers (screen px <-> world)

    func wq(_ i: Double) -> Double { i / GA }
    func bqY(_ i: Double) -> Double { i / (GA * sinE) }
    func toScreenX(_ i: Double) -> Double { i * GA }
    func toScreenY(_ i: Double) -> Double { i * GA * sinE }

    func isAutoClip(_ name: String) -> Bool { name == "spinFall" || name == "purr360" }
    func isSitState(_ name: String) -> Bool { name == "sit" || name == "lieDown" || name == "sleep" }

    // MARK: Flat pose helpers

    func readFlat(_ pose: Pose, _ target: inout [Double]) {
        for i in 0..<flatCount { target[i] = pose[keyPath: Pose.flatProps[i]] }
    }

    func easeBlend(_ dur: Double, _ time: Double) -> (Double, Double) {
        let s = min(1, time / dur)
        let z = s * s * s
        let o = z * s
        let g = o * s
        return (1 - 10 * z + 15 * o - 6 * g, (s - 6 * z + 8 * o - 3 * g) * dur)
    }

    // MARK: Clip control

    func startBlend(_ dur: Double) {
        dq = PoseBlend(dur: dur)
    }

    func setClip(_ name: String, _ dur: Double, _ time: Double = 0) {
        if isAutoClip(pA.name) || pA.name == "lieDown" {
            let s = Xq[rootYawIndex]
            q = wrapAngle(q + s)
            g = wrapAngle(g + s)
            zq[rootYawIndex] -= s
            Xq[rootYawIndex] = 0
            V = 0
        }
        pA = PendingClip(name: name, t: time)
        startBlend(dur)
    }

    // MARK: Pointer input

    func pointerMove(_ xIn: Double, _ yIn: Double, _ timeIn: Double? = nil) {
        var x = xIn
        var y = yIn
        if !x.isFinite || !y.isFinite { return }
        var time: Double
        if let tt = timeIn, tt.isFinite { time = tt } else { time = lV }
        x = clamp(x, 0, PA)
        y = clamp(y, 0, Uq)
        let dist = hypot(x - RA.x, y - RA.y)
        let dtSince = RA.t == nil ? 1e9 : time - RA.t!
        if dtSince < 0 { time = RA.t! }
        let jump = dist > tune.jumpPx && (dtSince > 70 || !RA.seen)
        RA.x = x
        RA.y = y
        RA.t = time
        RA.seen = true
        if jump {
            kq()
            rV.reset()
            RA.hist.removeAll()
        }
        RA.hist.append(HistPoint(x: x, y: y, t: time))
        if RA.hist.count > 400 { RA.hist.removeFirst(200) }
        if let ia = IA, hypot(x - ia.px, y - ia.py) > 18 { IA = nil }
        if !(jump || IA != nil) && rV.add(x, y, time) {
            nq(time)
        }
    }

    func nq(_ time: Double) {
        let info = rV.read(time)
        swipeInfo = SwipeInfo(n: info.n, kind: info.kind, x: info.x, y: info.y, len: info.len)
        if info.n >= 2 { d = time }
        if let kind = info.kind {
            if pA.name == "spinFall" || mA != nil || !hA || time < DA {
                return
            }
            if kind == "soft" && (s || time < n || pA.name == "purr360") {
                return
            }
            Y = kind == "hard" ? "spinFall" : "purr360"
            hA = false
        }
    }

    func kq() {
        let gap = hypot(wq(RA.x) - t.x, bqY(RA.y) - t.z) - reach
        w = DashState(v: 0, max: clamp(gap / tune.dash, 500, 9000))
    }

    func scroll(_ dx: Double, _ dy: Double, _ time: Double? = nil) {
        let useDy = abs(dy) >= abs(dx)
        let s = useDy ? dy : dx
        if s == 0 || !s.isFinite { return }
        bA.d += clamp(s, -600, 600)
        bA.dir = s > 0 ? 1 : (s < 0 ? -1 : 0)
        let base: Double
        if let tt = time, tt.isFinite {
            base = min(tt, lV + 100)
        } else {
            base = lV
        }
        bA.until = max(bA.until, base + tune.rollQuiet * 1000)
    }

    func pointerLeave() {
        rV.reset()
        swipeInfo = SwipeInfo()
        RA.seen = false
    }

    func press(_ sideIn: String, _ x: Double?, _ y: Double?, _ time: Double? = nil) {
        let side = pawClipForSide[sideIn] != nil ? sideIn : "left"
        if let xx = x, let yy = y, xx.isFinite, yy.isFinite {
            pointerMove(xx, yy, time)
        }
        IA = nil
        zA = nil
        XA = 0
        Sq = (RA.x, RA.y)
        FA = 0
        if pA.name == "spinFall" || (mA != nil && mA!.on) { return }
        if eA != nil {
            eA!.append(side)
            if eA!.count > 3 { eA!.removeFirst() }
            return
        }
        if w != nil {
            wakeUp(true)
            eA = [side]
            return
        }
        F(side)
    }

    func wakeUp(_ full: Bool) {
        let name = pA.name
        func rest(_ dur: Double) {
            setClip("idle", dur)
            nA = "idle"
            WA = 0
        }
        if name == "sit" || name == "loading" || name == "roll"
            || (name == "lieDown" && pA.t < facts.sitAt + 0.12) {
            rest(0.17)
        } else if name == "purr360" {
            rest(0.14)
        } else if name == "lieDown" || name == "sleep" {
            setClip("wake", name == "sleep" ? 0.05 : 0.12)
            pA.full = !full
            if full && !kA { hq = 1 }
        } else if name == "wake" && full && pA.full {
            if pA.t > facts.riseAt {
                rest(0.16)
            } else {
                pA.full = false
            }
        }
    }

    func F(_ side: String) {
        if pA.name == "purr360" { setClip("idle", 0.12) }
        if isSitState(pA.name) || pA.name == "wake" || pA.name == "loading" || pA.name == "roll" {
            setClip("idle", 0.13)
            WA = 0
            nA = "idle"
        }
        if j == nil {
            j = PawSwipeState(side: side, t: 0, hit: false)
            xA = []
            return
        }
        if xA.count < 3 { xA.append(side) } else { xA[2] = side }
    }

    func meow(_ loudIn: Double? = nil) {
        if pA.name == "spinFall" { return }
        let loud: Double
        if let l = loudIn, l.isFinite { loud = clamp(l, 0, 1) } else { loud = 1 }
        XA = 0
        FA = 0
        Sq = (RA.x, RA.y)
        if pA.name == "lieDown" || pA.name == "sleep" || pA.name == "wake" {
            setClip("idle", 0.16)
            WA = 0
            nA = "idle"
        }
        guard let state = tq else {
            tq = MeowState(loud: loud)
            return
        }
        state.to = loud
        let curve = CatClips.meowAtCurve
        let meowAt = CatClips.meowAt
        if state.t > curve.down {
            let current = meowAt(state.t)
            var lo = 0.05
            var hi = curve.up
            for _ in 0..<12 {
                let mid = (lo + hi) / 2
                if meowAt(mid) < current { lo = mid } else { hi = mid }
            }
            state.t = lo
        } else if state.t > curve.up {
            state.t = curve.up
        }
    }

    @discardableResult
    func grab(height: Double, dy: Double, until: Double? = nil) -> Bool {
        if pA.name == "spinFall" { return false }
        IA = nil
        Z = nil
        zA = nil
        eA = nil
        j = nil
        xA = []
        FA = 0
        if pA.name != "idle" {
            setClip("idle", 0.16)
            WA = 0
            nA = "idle"
        }
        let prev = mA
        mA = GrabState(
            on: true, g: prev?.g ?? 0, h: height, dy: dy, off: prev?.off ?? 0,
            t: prev?.t ?? 0, until: until ?? .infinity)
        return true
    }

    func drop() {
        if let m = mA { m.on = false }
    }

    func trigger(_ nameIn: String) {
        if let m = mA, m.until < .infinity { drop() }
        guard let clip = clips[nameIn] else { return }
        _ = clip
        IA = nil
        w = nil
        Z = nil
        zA = nil
        func reset() {
            XA = 0
            Sq = (RA.x, RA.y)
            FA = 24
        }
        if let side = sideForPawClip[nameIn] {
            if pA.name != "spinFall" {
                F(side)
                XA = 0
            }
            return
        }
        j = nil
        xA = []
        eA = nil
        if isAutoClip(nameIn) {
            Y = nameIn
            hA = false
            reset()
            return
        }
        if nameIn == "meow" {
            meow(1)
            return
        }
        if nameIn == "stretch" {
            reset()
            _ = grab(height: 0, dy: 0, until: lV + 2400)
            return
        }
        if nameIn == "roll" {
            bA.dir = 1
            bA.rate = 1800
            bA.demo = lV + tune.rollDemo * 1000
            bA.until = bA.demo
            reset()
            return
        }
        if nameIn == "loading" {
            qV = lV + 4000
            reset()
            return
        }
        if nameIn == "walk" || nameIn == "run" {
            let run = nameIn == "run" && !kA
            let u = run ? 135.0 : 46.0
            let m = run ? 340.0 : 105.0
            let dx = PA.isFinite ? wq(PA / 2) - t.x : 1
            let dz = Uq.isFinite ? bqY(Uq / 2) - t.z : 0
            let kSide = dx * cos(q) - dz * sin(q) >= 0 ? 1.0 : -1.0
            wakeUp(true)
            if pA.name == "spinFall" { return }
            IA = LeapState(
                t: 0, dur: (2 * Double.pi * u) / m, r: u, s: kSide, yaw: q,
                x: wq(RA.x), z: bqY(RA.y), px: RA.x, py: RA.y)
            reset()
            return
        }
        reset()
        if isSitState(nameIn) {
            if abs(wrapAngle(chooseYaw() - q)) > 0.05 || pA.name == "spinFall" {
                if pA.name != "idle" {
                    setClip("idle", 0.16)
                    WA = 0
                }
                nA = "idle"
                zA = nameIn
                return
            }
            enterLieState(nameIn)
        } else if nameIn == "idle" {
            setClip("idle", 0.16)
            WA = 0
            nA = "idle"
        } else {
            setClip(nameIn, 0.32)
            pA.full = true
        }
    }

    func enterLieState(_ name: String) {
        zA = nil
        XA = name == "sleep" ? tune.sleepAfter : tune.sitAfter
        setClip(name, name == "lieDown" ? 0.16 : 0.32)
    }

    func setLoading(_ on: Bool) {
        mq = on
        if !on { qV = 0 }
    }

    func setBounds(_ w: Double, _ h: Double) {
        PA = w > 0 ? w : .infinity
        Uq = h > 0 ? h : .infinity
        let x = clamp(RA.x, 0, PA)
        let y = clamp(RA.y, 0, Uq)
        if x != RA.x || y != RA.y {
            RA.x = x
            RA.y = y
            RA.hist.removeAll()
            rV.reset()
            kq()
        }
    }

    func setScale(_ s: Double) {
        if !(s > 0) || s == GA { return }
        let wx = wq(RA.x)
        let wz = bqY(RA.y)
        GA = s
        let dx = wq(RA.x) - wx
        let dz = bqY(RA.y) - wz
        t.x += dx; t.z += dz
        C.x += dx; C.z += dz
        MV += dx; M += dz
        if let hx = pA.hx, let hz = pA.hz { pA.hx = hx + dx; pA.hz = hz + dz }
        if let m = mA { m.x += dx; m.z += dz }
        if let ia = IA { ia.x += dx; ia.z += dz }
        if let jj = j, let hx = jj.hx, let hz = jj.hz { jj.hx = hx + dx; jj.hz = hz + dz }
        for (_, d) in oV {
            d.x += dx; d.z += dz
            if let st = d.step {
                st.x += dx; st.z += dz
                if let tx = st.tx, let tz = st.tz { st.tx = tx + dx; st.tz = tz + dz }
            }
        }
    }

    func setReducedMotion(_ on: Bool) {
        if kA != on {
            kA = on
            startBlend(0.15)
        }
    }

    var state: String { yA }
}
