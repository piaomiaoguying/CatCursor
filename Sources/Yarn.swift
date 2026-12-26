import Foundation

// Yarn ball simulation and drawing (original `yarn.js`, MIT License).

struct YarnTailPoint {
    var x: Double
    var z: Double
}

struct YarnBall {
    var x = 0.0
    var z = 0.0
    var y = 0.0
    var vx = 0.0
    var vz = 0.0
    var vy = 0.0
    var r = 20.0
    var tail: [YarnTailPoint] = []
    var m: [Double] = [0.8, 0.36, 0.48, -0.6, 0.48, 0.64, 0, -0.8, 0.6]
}

struct YarnBox {
    var x0 = 0.0
    var x1 = 1.0
    var z0 = 0.0
    var z1 = 1.0
}

final class Yarn {
    let sinE = RigConstants.sinElev
    let cosE = RigConstants.cosElev
    let tau = 2 * Double.pi
    var b = YarnBall()
    var box = YarnBox()
    private var placed = false
    private var lines: [[[Double]]] = []

    init() {
        var c: [[[Double]]] = []
        for e in 0..<3 {
            for s in [1.0, -1.0] {
                for uIdx in -2...2 {
                    let m = (e + 1) % 3
                    let d = Double(uIdx) * 0.27
                    let u = sqrt(1 - d * d)
                    var k: [[Double]] = []
                    for f in -9...9 {
                        let v = Double(f) / 9 * 0.86
                        var ba = [0.0, 0.0, 0.0]
                        ba[m] = d
                        ba[e] = s * u * cos(v)
                        ba[3 - e - m] = u * sin(v)
                        if abs(ba[e]) >= max(abs(ba[m]), abs(ba[3 - e - m])) - 0.03 {
                            k.append(ba)
                        }
                    }
                    if k.count > 1 { c.append(k) }
                }
            }
        }
        lines = c
    }

    func bounds(_ ex: Double, _ sx: Double, _ uz: Double, _ mz: Double, _ d: Double, _ reset: Bool) {
        b.r = 17 * d
        if reset {
            placed = false
            b.tail = []
            b.vx = 0; b.vz = 0; b.vy = 0; b.y = 0
        }
        let k = b.r + 8
        box.x0 = ex + k
        box.x1 = ex + sx - k - b.r * 0.4
        box.z0 = (uz + k * 1.2) / sinE
        box.z1 = (mz - b.r * 0.6) / sinE
        if !placed {
            placed = true
            b.x = ex + sx * (sx < 560 ? 0.8 : 0.74)
            b.z = (uz + (mz - uz) * (sx < 560 ? 0.88 : 0.78)) / sinE
            for f in 0..<15 {
                b.tail.append(YarnTailPoint(
                    x: b.x + b.r * 0.2 + Double(f) * b.r * 0.2,
                    z: b.z + b.r * 0.5 + sin(Double(f) * 0.62) * b.r * 0.42))
            }
        }
        b.x = clamp(b.x, box.x0, box.x1)
        b.z = clamp(b.z, box.z0, box.z1)
    }

    private func rotateMatrix(_ ex: Double, _ sx: Double) {
        let u = hypot(ex, sx)
        if u < 1e-4 { return }
        let m = u / b.r
        let dd = sx / u
        let uu = -ex / u
        let k = cos(m)
        let f = sin(m)
        let v = 1 - k
        let ba: [Double] = [
            v * dd * dd + k,
            -f * uu,
            v * dd * uu,
            f * uu,
            k,
            -f * dd,
            v * dd * uu,
            f * dd,
            v * uu * uu + k,
        ]
        let uA = b.m
        var aa = [Double](repeating: 0, count: 9)
        for n in 0..<3 {
            for o in 0..<3 {
                aa.append(0)
                aa.removeLast()
                let val = ba[n * 3] * uA[o] + ba[n * 3 + 1] * uA[3 + o] + ba[n * 3 + 2] * uA[6 + o]
                aa[n * 3 + o] = val
            }
        }
        b.m = aa
    }

    func push(_ ex: Double, _ sx: Double, _ up: Double) {
        b.vx += ex
        b.vz += sx
        b.vy = max(b.vy, up)
        let m = hypot(b.vx, b.vz)
        let d = 1500.0
        if m > d {
            b.vx *= d / m
            b.vz *= d / m
        }
    }

    func carry(_ ex: Double, _ sx: Double, _ dt: Double) {
        let m = ex - b.x
        let d = sx - b.z
        let u = 1 - exp(-dt / 0.06)
        let k = 1 / max(dt, 0.004)
        b.x = ex
        b.z = sx
        b.y = 0
        b.vy = 0
        rotateMatrix(m, d)
        b.vx += (m * k - b.vx) * u
        b.vz += (d * k - b.vz) * u
    }

    func step(_ ex: Double, _ held: Bool) {
        let u0 = held ? 0 : hypot(b.vx, b.vz)
        let m = 1 - exp(-ex / 0.09)
        if !held {
            for (axis, lo, hi) in [("x", box.x0, box.x1), ("z", box.z0, box.z1)] {
                let val = axis == "x" ? b.x : b.z
                let delta = val < lo ? lo - val : (val > hi ? hi - val : 0)
                if delta != 0 {
                    let change = abs(delta) < 0.5 ? delta : delta * m
                    if axis == "x" { b.x += change; b.vx = 0 } else { b.z += change; b.vz = 0 }
                }
            }
        }
        if u0 > 0 {
            let f = max(0, u0 * exp(-1.05 * ex) - 46 * ex)
            let v = f / u0
            b.vx *= v
            b.vz *= v
            let ba = b.vx * ex
            let ua = b.vz * ex
            b.x += ba
            b.z += ua
            rotateMatrix(ba, ua)
            if b.x < box.x0 && b.vx < 0 { b.x = box.x0; b.vx = abs(b.vx) * 0.72 }
            if b.x > box.x1 && b.vx > 0 { b.x = box.x1; b.vx = -abs(b.vx) * 0.72 }
            if b.z < box.z0 && b.vz < 0 { b.z = box.z0; b.vz = abs(b.vz) * 0.72 }
            if b.z > box.z1 && b.vz > 0 { b.z = box.z1; b.vz = -abs(b.vz) * 0.72 }
        }
        if b.y > 0 || b.vy > 0 {
            b.vy -= 1500 * ex
            b.y += b.vy * ex
            if b.y <= 0 {
                b.y = 0
                b.vy = b.vy < -90 ? -b.vy * 0.42 : 0
            }
        }
        var d = b.x
        var u = b.z
        var k = b.r * 0.55
        for f in 0..<b.tail.count {
            let v = b.tail[f]
            let ba = v.x - d
            let ua = v.z - u
            let aa = hypot(ba, ua)
            let len = aa == 0 ? 1 : aa
            if aa > k {
                let n = ba / len
                let o = ua / len
                let h = min(aa - k, k) * 0.5 * sin(Double(f) * 0.75)
                b.tail[f].x = d + n * k - o * h
                b.tail[f].z = u + o * k + n * h
            }
            d = b.tail[f].x
            u = b.tail[f].z
            k = b.r * 0.24
        }
    }

    private func strokeCurve(_ o: CGCanvas, _ pts: [Point2]) {
        o.beginPath()
        o.moveTo(pts[0].x, pts[0].y)
        var m = 1
        while m < pts.count - 1 {
            o.quadraticCurveTo(pts[m].x, pts[m].y, (pts[m].x + pts[m + 1].x) / 2, (pts[m].y + pts[m + 1].y) / 2)
            m += 1
        }
        let u = pts[pts.count - 1]
        o.lineTo(u.x, u.y)
    }

    private func centerPoint() -> Point2 {
        Point2(x: b.x, y: b.z * sinE - (b.y + b.r) * cosE)
    }

    private func drawShadow(_ o: CGCanvas) {
        let s = b.r
        let u = b.x + s * 0.5 + b.y * 0.34
        let m = b.z * sinE + s * 0.1 + b.y * 0.08
        o.fillColor = CanvasColor(r: 0, g: 0, b: 0, a: 0.03)
        for d in 0..<6 {
            let r = s * (1.22 - Double(d) * 0.12)
            o.beginPath()
            o.ellipse(u, m, r, r * sinE, 0, 0, tau)
            o.fill()
        }
    }

    func draw(_ o: CGCanvas) {
        let s = b.r
        let u = centerPoint()
        o.save()
        o.lineCap = .round
        o.lineJoin = .round
        drawShadow(o)
        var m: [Point2] = [Point2(x: b.x, y: b.z * sinE - 2)]
        for t in b.tail {
            m.append(Point2(x: t.x, y: t.z * sinE - 1.5))
        }
        strokeCurve(o, m)
        o.strokeColor = CanvasColor(hex: "#F6F6F3")
        o.lineWidth = s * 0.135 + 5
        o.stroke()
        o.beginPath()
        o.arc(u.x, u.y, s + 3.4, 0, tau)
        o.fillColor = CanvasColor(hex: "#F6F6F3")
        o.fill()
        strokeCurve(o, m)
        o.strokeColor = CanvasColor(hex: "#E9B53A")
        o.lineWidth = s * 0.135
        o.stroke()
        o.beginPath()
        o.arc(u.x, u.y, s, 0, tau)
        o.fillColor = CanvasColor(hex: "#E9B53A")
        o.fill()
        o.clip()
        o.strokeColor = CanvasColor(hex: "#B98717")
        o.lineWidth = max(1.3, s * 0.085)
        o.beginPath()
        let d = b.m
        for line in lines {
            var k = false
            for f in line {
                let v = d[0] * f[0] + d[1] * f[1] + d[2] * f[2]
                let ba = d[3] * f[0] + d[4] * f[1] + d[5] * f[2]
                let ua = d[6] * f[0] + d[7] * f[1] + d[8] * f[2]
                if ua * cosE + ba * sinE < 0 {
                    k = false
                    continue
                }
                let aa = u.x + v * s
                let n = u.y + (ua * sinE - ba * cosE) * s
                if k { o.lineTo(aa, n) } else { o.moveTo(aa, n) }
                k = true
            }
        }
        o.stroke()
        o.restore()
    }

    func box2() -> [Double] {
        var e = b.x - b.r * 1.5
        var s = b.x + b.r * 2 + b.y * 0.4
        var u = b.z * sinE - (b.y + b.r * 2) * cosE - 8
        var m = b.z * sinE + b.r * 1.3
        for d in b.tail {
            e = min(e, d.x)
            s = max(s, d.x)
            u = min(u, d.z * sinE)
            m = max(m, d.z * sinE)
        }
        return [e - 8, u - 8, s + 8, m + 8]
    }
}
