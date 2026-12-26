import Foundation

// Cat rig core: constants, coat/body configuration, root transform, skeleton solver.
// Ported from the original CatCursor `Resources/cat.js` (MIT License,
// Copyright (c) 2026 CatCursor contributors).

enum RigConstants {
    static let elevDeg = 22.0
    static let elev = elevDeg * Double.pi / 180
    static let sinElev = sin(elev)
    static let cosElev = cos(elev)
    static let headScale = 0.8
    static let headPull = 0.85

    static let ink = CanvasColor(hex: "#050505")
    static let sticker = CanvasColor(hex: "#F6F6F3")
    static let rim = CanvasColor(hex: "#414141")
    static let amber = CanvasColor(hex: "#EAB73C")
    static let grey = CanvasColor(hex: "#8d8d8d")
}

struct Coat {
    let label: String
    let fur: CanvasColor
    let rim: CanvasColor
    let eye: CanvasColor
    let lid: CanvasColor
    let pupil: CanvasColor?
    let spin0: (Double, Double, Double)
    let spin1: (Double, Double, Double)
    let stripe: CanvasColor?
    let mouth: CanvasColor
}

struct RigDim {
    let skull: (Double, Double, Double)
    let thigh = 11.5
    let shin = 11.0
    let upper = 10.5
    let fore = 10.5
    let tailN = 12
    let tailLen = 52.0
    let tailR0 = 4.5
    let tailR1 = 1.7
    let outline = 3.1
    let eyeAz = 0.485
    let eyeEl = 0.12
    let eyeR = 5.6
    let eyeW = 1.5
    let spinEl = 0.99
    let spinR = 7.4
    let spokeL = 5.4
    let spokeW = 3.5
}

struct RigBody {
    let head = RigConstants.headScale
    let headPull = RigConstants.headPull
    let scale = 1.0
    let pelvis: (Double, Double) = (14.8, 19)
    let mid: (Double, Double) = (14.4, 19)
    let chest: (Double, Double) = (14.6, 16.4)
    let neck: (Double, Double) = (10.6, 12.6)
    let front: (Double, Double) = (7.4, 6.4)
    let back0: (Double, Double) = (8.6, 12)
    let back1: (Double, Double) = (7.2, 9.5)
    let paw = 5.1
    let foot: (Double, Double, Double) = (4.5, 7, 5.2)
    let earMelt = 2.0
    let word = "MEOW"
    // For cats, Eq.face / Eq.skull / Eq.lumps / Eq.ears / Eq.paint are not defined.
}

struct EarPoint {
    var x = 0.0
    var y = 0.0
    var z = 0.0
    var hw = 0.0
    var th = 0.0
    var a = 0.0
    var b = 0.0
}

final class RootXform {
    let x: Double
    let y: Double
    let z: Double
    let pivotY: Double
    let squash: Double
    let kx: Double
    let jYaw: Double
    let gYaw: Double
    let xPitch: Double
    let aPitch: Double
    let eRoll: Double
    let aRoll: Double
    var lift = 0.0

    init(_ root: RootPose) {
        x = root.x
        y = root.y
        z = root.z
        let q = clamp(root.squash, 0.4, 2)
        squash = q
        kx = 1 / sqrt(q)
        pivotY = root.pivotY
        jYaw = cos(root.yaw)
        gYaw = sin(root.yaw)
        xPitch = cos(root.pitch)
        aPitch = sin(root.pitch)
        eRoll = cos(root.roll)
        aRoll = sin(root.roll)
    }

    private func c(_ p: Double, _ t: Double, _ r: Double) -> V3 {
        let iA = p * eRoll - t * aRoll
        let w = p * aRoll + t * eRoll
        let b = w * xPitch - r * aPitch
        let qA = w * aPitch + r * xPitch
        return V3(iA * jYaw + qA * gYaw, b, -iA * gYaw + qA * jYaw)
    }

    func dir(_ p: V3) -> V3 { c(p.x, p.y, p.z) }

    func vec(_ p: V3) -> V3 { c(p.x * kx, p.y * squash, p.z * kx) }

    func pt(_ p: V3) -> V3 {
        let t = c(p.x * kx, p.y * squash - pivotY, p.z * kx)
        return V3(t.x + x, t.y + pivotY + y + lift, t.z + z)
    }
}

struct LegJoints {
    var hip = V3.zero
    var knee = V3.zero
    var paw = V3.zero
    var foot = V3.zero
    var toe = V3.zero
    var dir = V3.zero
    var side = 0.0
    var front = false
    var floor = V3.zero
}

struct EarJoints {
    var base = V3.zero
    var tip = V3.zero
}

final class Skeleton {
    var root = V3.zero
    var pelvis = V3.zero
    var spine = V3.zero
    var chest = V3.zero
    var neck = V3.zero
    var head = V3.zero
    var earL = EarJoints()
    var earR = EarJoints()
    var legFL = LegJoints()
    var legFR = LegJoints()
    var legBL = LegJoints()
    var legBR = LegJoints()
    var tail: [V3] = []
    var headAxes: (x: V3, y: V3, z: V3) = (V3.zero, V3.zero, V3.zero)

    // Internal controls consumed by the renderer (original `_` property).
    var xform: RootXform! = nil
    var mid = V3.zero
    var neckCtl = V3.zero
    var back = V3.zero
    var up = 0.0
    var sl = 0.0
    var chestAt = 0
    var tailRadius: (Double) -> Double = { _ in 0 }
    var hp: (Double, Double, Double) -> V3 = { _, _, _ in V3.zero }
}

extension CatRig {
    static let earTipX = 15.5
    static let earTipY = 41.0
    static let earTipZ = -2.5
    static let earH = 25.0

    static func earProfile(_ y: Double) -> (o: Double, i: Double, th: Double) {
        func grow(_ v: Double, _ q: Double, _ e: Double) -> Double {
            q * pow(1 - pow(1 - min(v / 34, 1), e), 0.86)
        }
        return (
            o: 1 + grow(y, 10.4, 1.9),
            i: 1 + grow(y, 12.5, 1.6),
            th: 1 + grow(y, 9.5, 1.5)
        )
    }

    /// Ear curve point. `side` is +1 for the left ear, -1 for the right one.
    static func earPoint(_ side: Double, _ ear: EarPose, _ y: Double) -> EarPoint {
        let f = earProfile(y)
        let j = smooth(-34, -10, -y)
        let g = earTipX + (f.o - f.i) / 2
        let x = earTipY - y
        let a = earTipZ + 0.06 * y
        let e = 15.0
        let ay = 13.0
        let c = -2.0
        let h = -ear.pitch * j
        let p = -ear.splay * j
        var t = g - e
        var r = x - ay
        var iA = a - c
        var w = r * cos(h) - iA * sin(h)
        iA = r * sin(h) + iA * cos(h)
        r = w
        w = t * cos(p) - r * sin(p)
        r = t * sin(p) + r * cos(p)
        t = w
        return EarPoint(
            x: side * (e + t), y: ay + r, z: c + iA,
            hw: (f.o + f.i) / 2, th: f.th, a: h, b: side * p)
    }
}
