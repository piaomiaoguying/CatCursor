import Foundation

// Small math helpers shared by the ported animation engine. The names mirror the
// original CatCursor (MIT) helpers so the ported code can be compared line by line.

@inline(__always) func clamp(_ x: Double, _ lo: Double = 0, _ hi: Double = 1) -> Double {
    x < lo ? lo : (x > hi ? hi : x)
}

@inline(__always) func mix(_ a: Double, _ b: Double, _ t: Double) -> Double {
    a + (b - a) * t
}

@inline(__always) func frac(_ x: Double) -> Double {
    x - floor(x)
}

@inline(__always) func smooth(_ a: Double, _ b: Double, _ x: Double) -> Double {
    let t = clamp((x - a) / (b - a))
    return t * t * (3 - 2 * t)
}

@inline(__always) func bump(_ x: Double, _ c: Double, _ w: Double) -> Double {
    let g = abs(x - c) / w
    return g >= 1 ? 0 : (1 + cos(g * .pi)) / 2
}

@inline(__always) func win(_ x: Double, _ a: Double, _ b: Double, _ g: Double) -> Double {
    smooth(a, a + g, x) * (1 - smooth(b - g, b, x))
}

@inline(__always) func wrapAngle(_ a: Double) -> Double {
    atan2(sin(a), cos(a))
}

@inline(__always) func hypot3(_ x: Double, _ y: Double, _ z: Double) -> Double {
    sqrt(x * x + y * y + z * z)
}

struct V3: Equatable {
    var x: Double
    var y: Double
    var z: Double

    init(_ x: Double, _ y: Double, _ z: Double) {
        self.x = x
        self.y = y
        self.z = z
    }

    static let zero = V3(0, 0, 0)
    static let up = V3(0, 1, 0)
    static let down = V3(0, -1, 0)

    static func + (a: V3, b: V3) -> V3 { V3(a.x + b.x, a.y + b.y, a.z + b.z) }
    static func - (a: V3, b: V3) -> V3 { V3(a.x - b.x, a.y - b.y, a.z - b.z) }
    static func * (a: V3, s: Double) -> V3 { V3(a.x * s, a.y * s, a.z * s) }
    static func * (s: Double, a: V3) -> V3 { V3(a.x * s, a.y * s, a.z * s) }
    static prefix func - (a: V3) -> V3 { V3(-a.x, -a.y, -a.z) }
}

@inline(__always) func add(_ a: V3, _ b: V3, _ s: Double = 1) -> V3 {
    V3(a.x + b.x * s, a.y + b.y * s, a.z + b.z * s)
}

@inline(__always) func sub(_ a: V3, _ b: V3) -> V3 {
    V3(a.x - b.x, a.y - b.y, a.z - b.z)
}

@inline(__always) func dot(_ a: V3, _ b: V3) -> Double {
    a.x * b.x + a.y * b.y + a.z * b.z
}

@inline(__always) func length(_ a: V3) -> Double {
    hypot3(a.x, a.y, a.z)
}

@inline(__always) func nrm(_ a: V3, _ fallback: V3 = V3(0, 0, 1)) -> V3 {
    let l = length(a)
    return l > 1e-6 ? V3(a.x / l, a.y / l, a.z / l) : fallback
}

@inline(__always) func lerpV(_ a: V3, _ b: V3, _ t: Double) -> V3 {
    V3(mix(a.x, b.x, t), mix(a.y, b.y, t), mix(a.z, b.z, t))
}

@inline(__always) func cross(_ a: V3, _ b: V3) -> V3 {
    V3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
}

@inline(__always) func bez(_ a: V3, _ b: V3, _ c: V3, _ t: Double) -> V3 {
    let u = 1 - t
    let uu = u * u
    let ut = 2 * u * t
    let tt = t * t
    return V3(
        a.x * uu + b.x * ut + c.x * tt,
        a.y * uu + b.y * ut + c.y * tt,
        a.z * uu + b.z * ut + c.z * tt)
}

// Rotate `v` around `axis` by angle `a` (Rodrigues).
@inline(__always) func rot(_ v: V3, _ axis: V3, _ a: Double) -> V3 {
    let c = cos(a)
    let s = sin(a)
    let d = dot(v, axis) * (1 - c)
    let cr = cross(axis, v)
    return V3(
        v.x * c + cr.x * s + axis.x * d,
        v.y * c + cr.y * s + axis.y * d,
        v.z * c + cr.z * s + axis.z * d)
}

// Screen projection. Screen Y grows downwards, depth grows towards the viewer.
struct P2 {
    var x: Double
    var y: Double
    var depth: Double = 0
}

@inline(__always) func project(_ p: V3) -> P2 {
    P2(
        x: p.x,
        y: p.z * RigConstants.sinElev - p.y * RigConstants.cosElev,
        depth: p.z * RigConstants.cosElev + p.y * RigConstants.sinElev)
}

@inline(__always) func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }

struct Projected {
    var p: V3
    var n: V3
    var t: V3
}

struct Point2 {
    var x: Double
    var y: Double
}

struct CF2 {
    // 2x3 affine transform, same layout as CanvasRenderingContext2D transform(a,b,c,d,e,f).
    var a: Double
    var b: Double
    var c: Double
    var d: Double
    var e: Double
    var f: Double
}
