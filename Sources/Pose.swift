import Foundation

// Skeleton pose, matching the original CatPose module (MIT, CatCursor contributors).

struct RootPose { var x = 0.0; var y = 0.0; var z = 0.0; var yaw = 0.0; var pitch = 0.0; var roll = 0.0; var pivotY = 0.0; var squash = 1.0 }
struct PelvisPose { var x = 0.0; var y = 25.0; var z = -15.0; var roll = 0.0 }
struct ChestPose { var x = 0.0; var y = 27.0; var z = 13.0; var roll = 0.0 }
struct HeadPose { var x = 0.0; var y = 50.0; var z = 22.0; var yaw = 0.0; var pitch = 0.0; var roll = 0.0 }
struct EarPose { var pitch = 0.0; var splay = 0.0 }
struct LegPose { var x = 0.0; var y = 0.0; var z = 0.0; var curl = 0.0 }
struct TailPose {
    var lift = 35.0 * (Double.pi / 180)
    var side = 0.0
    var curlUp = 40.0 * (Double.pi / 180)
    var curlSide = 0.0
    var wave = 0.0
    var phase = 0.0
    var ground = 1.0
}
struct EyesPose { var open = 1.0; var lookX = 0.0; var lookY = 0.0; var happy = 0.0; var dizzy = 0.0; var phase = 0.0 }
struct MouthPose { var open = 0.0 }
struct SpinnerPose { var alpha = 0.0; var phase = 0.0 }
struct ShadowPose { var alpha = 1.0; var scale = 1.0 }
struct FxPose {
    var zzz = 0.0; var hearts = 0.0; var stars = 0.0
    var impactL = 0.0; var impactR = 0.0
    var purr = 0.0; var meow = 0.0; var loud = 1.0; var boil = 0.0; var phase = 0.0
}

struct Pose {
    var root = RootPose()
    var pelvis = PelvisPose()
    var chest = ChestPose()
    var head = HeadPose()
    var earL = EarPose()
    var earR = EarPose()
    var legFL = LegPose(x: 10, y: 0, z: 17, curl: 0)
    var legFR = LegPose(x: -10, y: 0, z: 17, curl: 0)
    var legBL = LegPose(x: 10, y: 0, z: -17, curl: 0)
    var legBR = LegPose(x: -10, y: 0, z: -17, curl: 0)
    var tail = TailPose()
    var eyes = EyesPose()
    var mouth = MouthPose()
    var spinner = SpinnerPose()
    var shadow = ShadowPose()
    var fx = FxPose()

    static func rest() -> Pose { Pose() }
    static func make(_ build: (inout Pose) -> Void) -> Pose {
        var p = Pose()
        build(&p)
        return p
    }
    static func over(_ base: Pose, _ build: (inout Pose) -> Void) -> Pose {
        var p = base
        build(&p)
        return p
    }

    static func lerp(_ a: Pose, _ b: Pose, _ t: Double) -> Pose {
        var out = Pose()
        for i in 0..<flatCount {
            let x = a[keyPath: flatProps[i]]
            let y = b[keyPath: flatProps[i]]
            if flatWrapSet[i] {
                out[keyPath: flatProps[i]] = x + wrapAngle(y - x) * t
            } else {
                out[keyPath: flatProps[i]] = x + (y - x) * t
            }
        }
        return out
    }

    // Fields that participate in pose blending (excludes the phase/alpha fields
    // of eyes, fx and spinner, exactly like the original controller).
    static let flatProps: [WritableKeyPath<Pose, Double>] = {
        var list: [WritableKeyPath<Pose, Double>] = [
            \.root.x, \.root.y, \.root.z, \.root.yaw, \.root.pitch, \.root.roll, \.root.pivotY, \.root.squash,
            \.pelvis.x, \.pelvis.y, \.pelvis.z, \.pelvis.roll,
            \.chest.x, \.chest.y, \.chest.z, \.chest.roll,
            \.head.x, \.head.y, \.head.z, \.head.yaw, \.head.pitch, \.head.roll,
            \.earL.pitch, \.earL.splay, \.earR.pitch, \.earR.splay,
            \.legFL.x, \.legFL.y, \.legFL.z, \.legFL.curl,
            \.legFR.x, \.legFR.y, \.legFR.z, \.legFR.curl,
            \.legBL.x, \.legBL.y, \.legBL.z, \.legBL.curl,
            \.legBR.x, \.legBR.y, \.legBR.z, \.legBR.curl,
            \.tail.lift, \.tail.side, \.tail.curlUp, \.tail.curlSide, \.tail.wave, \.tail.phase, \.tail.ground,
            \.eyes.open, \.eyes.lookX, \.eyes.lookY, \.eyes.happy, \.eyes.dizzy,
            \.mouth.open,
            \.shadow.alpha, \.shadow.scale,
            \.fx.zzz, \.fx.hearts, \.fx.stars, \.fx.impactL, \.fx.impactR, \.fx.purr, \.fx.meow, \.fx.loud, \.fx.boil,
        ]
        return list
    }()
    static let flatCount = flatProps.count
    static let flatWrapSet: [Bool] = {
        // Indices of wrapped fields in the list above.
        var w = Array(repeating: false, count: flatProps.count)
        let idx = [
            3, 4, 5,        // root.yaw, root.pitch, root.roll
            19,             // head.yaw
            47,             // tail.phase
        ]
        for i in idx { w[i] = true }
        return w
    }()

    func flatValues() -> [Double] { Pose.flatProps.map { self[keyPath: $0] } }
}

extension Pose {
    // Every field (including phase/alpha fields) — used by clip keyframe interpolation.
    static let allProps: [WritableKeyPath<Pose, Double>] = [
        \.root.x, \.root.y, \.root.z, \.root.yaw, \.root.pitch, \.root.roll, \.root.pivotY, \.root.squash,
        \.pelvis.x, \.pelvis.y, \.pelvis.z, \.pelvis.roll,
        \.chest.x, \.chest.y, \.chest.z, \.chest.roll,
        \.head.x, \.head.y, \.head.z, \.head.yaw, \.head.pitch, \.head.roll,
        \.earL.pitch, \.earL.splay, \.earR.pitch, \.earR.splay,
        \.legFL.x, \.legFL.y, \.legFL.z, \.legFL.curl,
        \.legFR.x, \.legFR.y, \.legFR.z, \.legFR.curl,
        \.legBL.x, \.legBL.y, \.legBL.z, \.legBL.curl,
        \.legBR.x, \.legBR.y, \.legBR.z, \.legBR.curl,
        \.tail.lift, \.tail.side, \.tail.curlUp, \.tail.curlSide, \.tail.wave, \.tail.phase, \.tail.ground,
        \.eyes.open, \.eyes.lookX, \.eyes.lookY, \.eyes.happy, \.eyes.dizzy, \.eyes.phase,
        \.mouth.open,
        \.spinner.alpha, \.spinner.phase,
        \.shadow.alpha, \.shadow.scale,
        \.fx.zzz, \.fx.hearts, \.fx.stars, \.fx.impactL, \.fx.impactR, \.fx.purr, \.fx.meow, \.fx.loud, \.fx.boil, \.fx.phase,
    ]
    static let allJoints: [String] = [
        "root", "pelvis", "chest", "head", "earL", "earR",
        "legFL", "legFR", "legBL", "legBR", "tail", "eyes", "mouth", "spinner", "shadow", "fx",
    ]
    // Joint index for each allProps entry.
    static let allJointIndex: [Int] = [
        0, 0, 0, 0, 0, 0, 0, 0,
        1, 1, 1, 1,
        2, 2, 2, 2,
        3, 3, 3, 3, 3, 3,
        4, 4, 5, 5,
        6, 6, 6, 6, 7, 7, 7, 7, 8, 8, 8, 8, 9, 9, 9, 9,
        10, 10, 10, 10, 10, 10, 10,
        11, 11, 11, 11, 11, 11,
        12,
        13, 13,
        14, 14,
        15, 15, 15, 15, 15, 15, 15, 15, 15, 15,
    ]
}

extension Pose {
    // Order of joints / key names used by the flat pose blending (same nesting order
    // as the original rest pose object).
    static let flatKeys: [(String, String)] = [
        ("root", "x"), ("root", "y"), ("root", "z"), ("root", "yaw"), ("root", "pitch"), ("root", "roll"), ("root", "pivotY"), ("root", "squash"),
        ("pelvis", "x"), ("pelvis", "y"), ("pelvis", "z"), ("pelvis", "roll"),
        ("chest", "x"), ("chest", "y"), ("chest", "z"), ("chest", "roll"),
        ("head", "x"), ("head", "y"), ("head", "z"), ("head", "yaw"), ("head", "pitch"), ("head", "roll"),
        ("earL", "pitch"), ("earL", "splay"), ("earR", "pitch"), ("earR", "splay"),
        ("legFL", "x"), ("legFL", "y"), ("legFL", "z"), ("legFL", "curl"),
        ("legFR", "x"), ("legFR", "y"), ("legFR", "z"), ("legFR", "curl"),
        ("legBL", "x"), ("legBL", "y"), ("legBL", "z"), ("legBL", "curl"),
        ("legBR", "x"), ("legBR", "y"), ("legBR", "z"), ("legBR", "curl"),
        ("tail", "lift"), ("tail", "side"), ("tail", "curlUp"), ("tail", "curlSide"), ("tail", "wave"), ("tail", "phase"), ("tail", "ground"),
        ("eyes", "open"), ("eyes", "lookX"), ("eyes", "lookY"), ("eyes", "happy"), ("eyes", "dizzy"),
        ("mouth", "open"),
        ("shadow", "alpha"), ("shadow", "scale"),
        ("fx", "zzz"), ("fx", "hearts"), ("fx", "stars"), ("fx", "impactL"), ("fx", "impactR"), ("fx", "purr"), ("fx", "meow"), ("fx", "loud"), ("fx", "boil"),
    ]
}
