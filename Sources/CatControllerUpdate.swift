import Foundation

extension CatController {

    // Original `T`: advance the controller by `dt` seconds.
    @discardableResult
    func update(_ dtIn: Double, _ nowIn: Double? = nil) -> CatResult {
        var dt = clamp(dtIn.isFinite ? dtIn : 0, 0, 0.05)
        lV = (nowIn != nil && nowIn!.isFinite) ? nowIn! : lV + dt * 1000
        if dt < 1e-4 {
            if let last = pV { return last }
            dt = 1e-4
        }
        let eSample = speedSample()
        let sampleMag = hypot(eSample.x, eSample.y)
        let pointerDist = hypot(RA.x - Sq.x, RA.y - Sq.y)
        XA += dt
        let wakeLimit = max(FA, pA.name == "sleep" || pA.name == "lieDown" ? tune.wakePx : (isSitState(pA.name) ? 3.5 : 2.5))
        let moved = pointerDist > wakeLimit

        if swipeInfo.n != 0 && lV - d > tune.quiet * 1000 { swipeInfo = SwipeInfo() }
        if lV - d > tune.quiet * 1000 && lV > DA && !isAutoClip(pA.name) {
            hA = true
            s = false
        }
        if let m = mA {
            XA = 0
            if lV > m.until { drop() }
        }
        if let queued = Y {
            Y = nil
            if !(queued == "purr360" && pA.name == "spinFall") {
                j = nil
                xA = []
                eA = nil
                Z = nil
                IA = nil
                w = nil
                setClip(queued, 0.1)
                pA.hx = eV > 0 ? MV : C.x
                pA.hz = eV > 0 ? M : C.z
                pA.len = wq(swipeInfo.len == 0 ? 40 : swipeInfo.len)
                if queued == "purr360" {
                    hA = true
                    pA.far = 0
                }
                s = true
            }
        }
        if dt > 0 {
            bA.rate += ((lV < bA.demo ? 1800 : abs(bA.d) / dt) - bA.rate) * (1 - exp(-dt / 0.14))
            bA.d = 0
        }
        let rolling = lV < bA.until
        if rolling && pA.name != "roll" && pA.name != "spinFall" && j == nil && eA == nil && mA == nil {
            IA = nil
            Z = nil
            zA = nil
            setClip("roll", 0.15)
            pA.v = 0
            pA.sum = 0
            let target = (65 * Double.pi / 180) * (sin(q) > 0 ? 1 : -1)
            if w == nil && rq < tune.walkOn { Z = TurnTarget(to: target, w: 260 / reach) }
        }
        let k = pA
        let clip = clips[k.name]!
        let v = (kA && isAutoClip(k.name)) ? 1.5 : clip.duration

        if k.name == "spinFall" {
            k.t += dt / v
            XA = 0
            Sq = (RA.x, RA.y)
            if k.t >= 1 {
                setClip("idle", 0.12)
                nA = "idle"
                WA = 0
                DA = lV + tune.cooldown * 1000
                hA = false
                if hypot(wq(RA.x) - t.x, bqY(RA.y) - t.z) > reach + 30 { kq() }
            }
        } else if k.name == "purr360" {
            k.t += dt / v
            XA = 0
            Sq = (RA.x, RA.y)
            let hx = k.hx ?? 0
            let hz = k.hz ?? 0
            k.far = hypot(wq(RA.x) - hx, bqY(RA.y) - hz) > max(80, k.len * 1.2) ? k.far + dt : 0
            let farGone = k.far > 0.14
            if k.t >= 1 || farGone {
                setClip("idle", farGone ? 0.14 : 0.1)
                nA = "idle"
                WA = 0
                n = lV + tune.cooldown * 1000
            }
        } else if k.name == "wake" {
            let partial = !k.full
            k.t += dt / (partial ? tune.fastWake / facts.riseAt : clip.duration)
            if k.full && (pointerDist > max(tune.runWakePx, FA) || (sampleMag > 260 && pointerDist > FA + 8)) {
                wakeUp(true)
            }
            if partial ? k.t >= facts.riseAt : k.t >= 1 {
                setClip("idle", partial ? 0.18 : 0.05)
                nA = "idle"
                WA = 0
                XA = 0
                Sq = (RA.x, RA.y)
                FA = 0
            }
        } else if isSitState(k.name) {
            k.t += dt / clip.duration
            if moved || (mq && j == nil) {
                wakeUp(pointerDist > tune.runWakePx || sampleMag > 260 || mq)
            } else if k.name == "lieDown" && k.t >= 1 {
                setClip("sleep", 0.05)
            } else if k.name == "sit" && XA > tune.sleepAfter {
                setClip("lieDown", 0.12, facts.sitAt)
            }
        } else if k.name == "loading" {
            k.t += dt / clip.duration
        } else if k.name == "roll" {
            XA = 0
            let sq: Double
            if rolling {
                sq = bA.dir * mix(tune.rollRates.0, tune.rollRates.1, smooth(tune.rollPx.0, tune.rollPx.1, bA.rate))
            } else {
                let sgn = k.v > 0 ? 1.0 : (k.v < 0 ? -1.0 : 1.0)
                sq = sgn * max(abs(k.v), tune.rollFinish)
            }
            k.v += (sq - k.v) * (1 - exp(-dt / 0.07))
            let before = k.t - tune.rollUp
            k.t += k.v * dt
            k.sum += abs(k.v) * dt
            let after = k.t - tune.rollUp
            let crossed = floor(before) != floor(after) || kA
            if !rolling && crossed && (k.sum > 0.6 || kA) {
                k.t = kA ? k.t : tune.rollUp
                setClip("idle", 0.26)
                nA = "idle"
                WA = 0
                Sq = (RA.x, RA.y)
                FA = 0
            }
        }

        if moved && pA.name != "wake" {
            XA = 0
            Sq = (RA.x, RA.y)
            FA = 0
            if Z != nil && pointerDist > 0 { Z = nil }
        }
        if j != nil || w != nil || IA != nil { XA = min(XA, 0.05) }
        let userLoading = mq || lV < qV
        let onSwipeHold = mA == nil && swipeInfo.n >= 2 && !isAutoClip(pA.name) && IA == nil
        if let m = mA {
            m.off += ((m.on ? m.dy : 0) - m.off) * (1 - exp(-dt / 0.06))
        }
        let nX = wq(RA.x)
        let nZ = bqY(RA.y + (mA != nil ? mA!.off : 0))
        var hVel = (x: eSample.x / GA, z: eSample.y / (GA * sinE))
        var target = (x: nX, z: nZ)
        if onSwipeHold {
            let ca = wq(swipeInfo.x)
            let sq = bqY(swipeInfo.y)
            if eV < 0.02 {
                MV = ca
                M = sq
            }
            MV += (ca - MV) * (1 - exp(-dt / 0.1))
            M += (sq - M) * (1 - exp(-dt / 0.1))
            if hypot(nX - MV, nZ - M) > wq(swipeInfo.len) * 1.25 + 40 {
                swipeInfo = SwipeInfo()
            }
        }
        eV += ((onSwipeHold ? 1 : 0) - eV) * (1 - exp(-dt / 0.05))
        if eV < 0.003 { eV = 0 }
        if eV != 0 {
            target.x = mix(target.x, MV, eV)
            target.z = mix(target.z, M, eV)
            hVel.x *= 1 - eV
            hVel.z *= 1 - eV
        }
        if pA.name == "purr360" {
            target.x = pA.hx ?? target.x
            target.z = pA.hz ?? target.z
            hVel.x = 0
            hVel.z = 0
        }
        if let ia = IA {
            ia.t += dt
            let ca = min(1, ia.t / ia.dur)
            let sq = (ca - (sin(2 * Double.pi * ca) / (2 * Double.pi)) * 0.35) * 2 * Double.pi
            let mq = ia.x + ia.s * ia.r * cos(ia.yaw)
            let jq = ia.z - ia.s * ia.r * sin(ia.yaw)
            let sv = ia.yaw - (ia.s * Double.pi) / 2
            let cv = sv + ia.s * sq
            let cp = (x: mq + ia.r * sin(cv), z: jq + ia.r * cos(cv))
            hVel = (x: (cp.x - C.x) / dt, z: (cp.z - C.z) / dt)
            target = cp
            if ca >= 1 { IA = nil }
        }
        if zA != nil && (moved || pA.name != "idle") { zA = nil }
        if let za = zA, Z == nil, hypot(nX - t.x - reach * sin(q), nZ - t.z - reach * cos(q)) < 6 {
            let ca = chooseYaw()
            if abs(wrapAngle(ca - q)) > 0.05 {
                Z = TurnTarget(to: ca, w: 150 / reach)
            } else {
                enterLieState(za)
            }
        }
        let isIdleCalm = pA.name == "idle" && mA == nil && j == nil && w == nil && eV == 0 && nA == "idle" && zA == nil
        if isIdleCalm && Z == nil && !isAutoClip(pA.name) && XA > (userLoading ? 0.2 : tune.faceAfter) {
            let ca = chooseYaw()
            if abs(wrapAngle(ca - q)) > 0.25 { Z = TurnTarget(to: ca, w: 95 / reach) }
        }
        if isIdleCalm && Z == nil, let tt = tq, tt.t < 0.5, cos(q) < 0.45 {
            Z = TurnTarget(to: chooseYaw(), w: 330 / reach)
        }
        if let zz = Z, abs(wrapAngle(zz.to - q)) < 0.03 || j != nil { Z = nil }
        if pA.name == "spinFall" && pA.t > 0.05 && pA.t < 0.4 {
            let fast = clips["spinFall"]!.duration
            q = wrapAngle(q + wrapAngle(headingDefault - q) * min(1, dt / (0.4 - pA.t) / fast))
            g = q
        }
        if pA.name != "spinFall" && !isSitState(pA.name) && !(pA.name == "wake" && pA.full) {
            let steps = max(1, ceil(dt / 0.006))
            let sub = dt / steps
            var sumVx = 0.0
            var sumVz = 0.0
            var idx = 1.0
            while idx <= steps {
                let frac = idx / steps
                steer(sub, (x: mix(C.x, target.x, frac), z: mix(C.z, target.z, frac)), hVel)
                sumVx += l.x / steps
                sumVz += l.z / steps
                idx += 1
            }
            l.x = sumVx
            l.z = sumVz
        } else {
            l.x = 0
            l.z = 0
            V *= exp(-dt / 0.05)
        }
        C = target
        let cq = cos(q)
        let sq = sin(q)
        let ta = hypot(sq, cq * 0.72)
        let na = l.x * sq + l.z * cq
        let speedMag = hypot(l.x, l.z)
        rq += (hypot(na, 0.45 * (l.x * cq - l.z * sq)) - rq) * (1 - exp(-dt / 0.045))
        if let queuedPresses = eA {
            let gap = hypot(nX - t.x, nZ - t.z) - reach
            let stopDist = w != nil ? gap / max(w!.v, 1) : 0
            if w == nil || stopDist < 0.07 {
                eA = nil
                for side in queuedPresses { F(side) }
            }
        }
        let kSpeed = rq * ta
        if pA.name == "idle" {
            let prevGait = nA
            if mA != nil && nA == "run" { nA = "walk" }
            jq = kSpeed < tune.walkOff ? jq + dt : 0
            if kA {
                nA = kSpeed > tune.walkOn ? "walk" : (jq > 0.05 ? "idle" : nA)
            } else if nA == "run" {
                if kSpeed < tune.runOff { nA = kSpeed < tune.walkOn ? "idle" : "walk" }
            } else if kSpeed > tune.runOn && mA == nil {
                YA += dt
                if YA > 0.07 * (1 - smooth(190, 290, kSpeed)) { nA = "run" }
            } else if nA == "walk" {
                if jq > 0.05 { nA = "idle" }
            } else if kSpeed > tune.walkOn && Z == nil {
                nA = "walk"
            }
            if kSpeed <= tune.runOn { YA = 0 }
            if nA != prevGait {
                if nA == "idle" {
                    WA = 0
                    startBlend(0.17)
                } else {
                    vA = strideIndex(nA)
                    startBlend(prevGait == "idle" ? 0.13 : 0.11)
                }
            }
            if nA == "idle" { WA += dt / clips["idle"]!.duration }
        }

        var stretch = 1.0
        vq = 0
        var lift = 0.0
        if pA.name == "idle" && nA != "idle" {
            let gait = facts.gait[nA]!
            let rate = nA == "walk" ? tune.walkRate : tune.runRate
            let maxStretch = mix(tune.stretch.0, tune.stretch.1, pow(cq, 4))
            stretch = clamp(rq / (gait.stride * (nA == "walk" ? tune.easeWalk : tune.easeRun)), 1, maxStretch)
            var phase = (abs(na) > 0.4 * speedMag ? na : 0) / (gait.stride * stretch)
            let limit = rate * 1.02
            vq = nA == "run" || kA ? smooth(1, 1.25, abs(phase) / limit) : 0
            if nA == "run" && vq > 0 {
                let sV = clamp(abs(phase) / limit, 1, 4)
                let cv = gait.airAt(vA)
                let sgn = phase > 0 ? 1.0 : (phase < 0 ? -1.0 : 0.0)
                phase = sgn * (cv >= 0 ? mix(limit, 2.7, smooth(1, 2, sV)) : limit * mix(1, 1.45, smooth(1, 2, sV)))
                lift = cv >= 0 ? sin(Double.pi * cv) * 9 * smooth(1, 2.4, sV) : 0
            } else {
                phase = clamp(phase, -limit, limit)
            }
            if nA == "run" && abs(phase) < 1.6 {
                phase = phase < -0.3 ? phase : 1.6
            }
            vA = frac(vA + phase * dt)
        }
        oq += (lift - oq) * (1 - exp(-dt / 0.03))
        if pA.name == "idle" && j == nil && eA == nil && w == nil && IA == nil && Z == nil && eV == 0 && nA == "idle" && zA == nil && (isIdleCalm || kA) {
            if userLoading {
                if XA > 0.22 { setClip("loading", 0.3) }
            } else if XA > tune.sitAfter {
                setClip("sit", 0.34)
            }
        }
        if pA.name == "loading" {
            if moved {
                setClip("idle", 0.16)
                nA = "idle"
                WA = 0
            } else if !userLoading {
                let t0 = pA.t
                setClip("sit", 0.2, frac(t0))
                XA = max(XA, tune.sitAfter)
            }
        }

        var pose: Pose
        let kName = pA.name
        if kName == "idle" {
            if nA == "idle" {
                pose = clips["idle"]!.pose(kA ? 0 : frac(WA), 0)
            } else if kA && vq > 0 {
                pose = clips["idle"]!.pose(0, 0)
            } else {
                pose = clips[nA]!.pose(vA, 0)
                if stretch > 1 {
                    let gait = facts.gait[nA]!
                    for legName in legNames {
                        var leg = legAt(pose, legName)
                        let mid = gait.mid[legName]!
                        leg.z = mid + (leg.z - mid) * stretch
                        setLegAt(&pose, legName, leg)
                    }
                }
            }
        } else if kA && kName == "roll" {
            pose = clips["roll"]!.pose(0.86, 0)
        } else if kA && isAutoClip(kName) {
            pose = clips[kName]!.pose(kName == "spinFall" ? 0.74 : 0.5, 0)
            if kName == "purr360" { pose.root.yaw = 0 }
        } else if let c = clips[kName] {
            pose = c.pose(c.loop ? frac(pA.t) : min(1, pA.t), q)
        } else {
            pose = clips["idle"]!.pose(0, 0)
        }

        if j != nil { applyPaw(&pose, dt) }
        if let m = mA {
            let canGrip = w == nil && hypot(nX - t.x, nZ - t.z) < reach + 34
            m.t += dt
            m.g += ((m.on && canGrip && kName == "idle" ? 1 : 0) - m.g) * (1 - exp(-dt / 0.075))
            if kName == "spinFall" || (!m.on && m.g < 0.01) {
                mA = nil
            } else {
                let stretchPose = CatClips.stretchPose(kA ? 0 : frac(m.t / clips["stretch"]!.duration), m.h)
                let weight = m.g
                pose.pelvis.x = mix(pose.pelvis.x, stretchPose.pelvis.x, weight * 0.85)
                pose.pelvis.y = mix(pose.pelvis.y, stretchPose.pelvis.y, weight * 0.85)
                pose.pelvis.z = mix(pose.pelvis.z, stretchPose.pelvis.z, weight * 0.85)
                pose.pelvis.roll = mix(pose.pelvis.roll, stretchPose.pelvis.roll, weight * 0.85)
                pose.chest.x = mix(pose.chest.x, stretchPose.chest.x, weight * 0.9)
                pose.chest.y = mix(pose.chest.y, stretchPose.chest.y, weight * 0.9)
                pose.chest.z = mix(pose.chest.z, stretchPose.chest.z, weight * 0.9)
                pose.chest.roll = mix(pose.chest.roll, stretchPose.chest.roll, weight * 0.9)
                pose.head.x = mix(pose.head.x, stretchPose.head.x, weight * 0.9)
                pose.head.y = mix(pose.head.y, stretchPose.head.y, weight * 0.9)
                pose.head.z = mix(pose.head.z, stretchPose.head.z, weight * 0.9)
                pose.head.yaw = mix(pose.head.yaw, stretchPose.head.yaw, weight * 0.9)
                pose.head.pitch = mix(pose.head.pitch, stretchPose.head.pitch, weight * 0.9)
                pose.head.roll = mix(pose.head.roll, stretchPose.head.roll, weight * 0.9)
                pose.earL.pitch = mix(pose.earL.pitch, stretchPose.earL.pitch, weight)
                pose.earL.splay = mix(pose.earL.splay, stretchPose.earL.splay, weight)
                pose.earR.pitch = mix(pose.earR.pitch, stretchPose.earR.pitch, weight)
                pose.earR.splay = mix(pose.earR.splay, stretchPose.earR.splay, weight)
                pose.tail.lift = mix(pose.tail.lift, stretchPose.tail.lift, weight * 0.9)
                pose.tail.side = mix(pose.tail.side, stretchPose.tail.side, weight * 0.9)
                pose.tail.curlUp = mix(pose.tail.curlUp, stretchPose.tail.curlUp, weight * 0.9)
                pose.tail.curlSide = mix(pose.tail.curlSide, stretchPose.tail.curlSide, weight * 0.9)
                pose.tail.wave = mix(pose.tail.wave, stretchPose.tail.wave, weight * 0.9)
                pose.tail.phase = mix(pose.tail.phase, stretchPose.tail.phase, weight * 0.9)
                pose.tail.ground = mix(pose.tail.ground, stretchPose.tail.ground, weight * 0.9)
                pose.legBL.z += -5 * weight
                pose.legBR.z += -5 * weight
                let lf = stretchPose.legFL
                pose.legFL.x = mix(pose.legFL.x, lf.x, weight)
                pose.legFL.y = mix(pose.legFL.y, lf.y, weight)
                pose.legFL.z = mix(pose.legFL.z, lf.z, weight)
                pose.legFL.curl = mix(pose.legFL.curl, lf.curl, weight)
                let rf = stretchPose.legFR
                pose.legFR.x = mix(pose.legFR.x, rf.x, weight)
                pose.legFR.y = mix(pose.legFR.y, rf.y, weight)
                pose.legFR.z = mix(pose.legFR.z, rf.z, weight)
                pose.legFR.curl = mix(pose.legFR.curl, rf.curl, weight)
            }
        }
        if let state = tq {
            state.t += dt / clips["meow"]!.duration
            state.clock += dt
            state.loud += (state.to - state.loud) * (1 - exp(-dt / 0.05))
            XA = min(XA, 0.1)
            if state.t >= 1 || kName == "spinFall" {
                tq = nil
            } else {
                CatClips.scream(&pose, CatClips.meowAt(state.t), state.loud, kA ? 0 : state.clock)
            }
        }
        let involved: [String] = j != nil ? (legsForSide[j!.side] ?? []) : ((mA != nil && mA!.g > 0.02) ? legsForSide["both"]! : [])

        readFlat(pose, &Nq)
        if let dqState = dq {
            if dqState.fresh {
                dqState.fresh = false
                for idx in 0..<flatCount {
                    var delta = Xq[idx] - Nq[idx]
                    var vel = Xq[idx] - zq[idx]
                    if Pose.flatWrapSet[idx] {
                        delta = wrapAngle(delta)
                        vel = wrapAngle(vel)
                    }
                    vel /= Lq
                    let maxStep = (3 * abs(delta)) / dqState.dur
                    Zq[idx] = delta
                    let sgn = vel > 0 ? 1.0 : (vel < 0 ? -1.0 : 0.0)
                    Aq[idx] = vel * delta > 0 ? sgn * min(abs(vel), maxStep * 0.5) : sgn * min(abs(vel), maxStep)
                }
            }
            dqState.t += dt
            let ca = easeBlend(dqState.dur, dqState.t)
            let sq = easeBlend(dqState.dur * 1.6, dqState.t)
            for idx in 0..<flatCount {
                let coeff = Pose.flatKeys[idx].0 == "tail" ? sq : ca
                Nq[idx] += Zq[idx] * coeff.0 + Aq[idx] * coeff.1
            }
            for idx in 0..<flatCount {
                pose[keyPath: Pose.flatProps[idx]] = Nq[idx]
            }
            pose.fx.zzz = clamp(pose.fx.zzz, 0, 1)
            pose.fx.hearts = clamp(pose.fx.hearts, 0, 1)
            pose.fx.stars = clamp(pose.fx.stars, 0, 1)
            pose.fx.impactL = clamp(pose.fx.impactL, 0, 1)
            pose.fx.impactR = clamp(pose.fx.impactR, 0, 1)
            pose.fx.purr = clamp(pose.fx.purr, 0, 1)
            pose.fx.meow = clamp(pose.fx.meow, 0, 1)
            pose.fx.loud = clamp(pose.fx.loud, 0, 1)
            pose.eyes.open = clamp(pose.eyes.open, 0, 1)
            pose.eyes.happy = clamp(pose.eyes.happy, 0, 1)
            pose.eyes.dizzy = clamp(pose.eyes.dizzy, 0, 1)
            for legName in legNames {
                var leg = legAt(pose, legName)
                leg.curl = clamp(leg.curl, 0, 1)
                if pose.root.roll == 0 { leg.y = max(leg.y, 0) }
                setLegAt(&pose, legName, leg)
            }
            if dqState.t >= dqState.dur * 1.6 { dq = nil }
        }
        zq = Xq
        Xq = Nq
        Lq = dt
        let autoPhase = kName == "sleep" || kName == "spinFall" || kName == "purr360"
        nV = autoPhase ? pose.fx.phase : frac(nV + dt * 0.35)
        pose.fx.phase = nV
        if kName == "spinFall" {
            SV = pose.eyes.phase
        } else {
            pose.eyes.phase = SV
        }
        yV += ((userLoading ? 1 : 0) - yV) * (1 - exp(-dt / 0.06))
        if yV < 0.004 {
            yV = 0
            uq = 0
        } else {
            uq += dt * facts.spin
        }
        pose.spinner.alpha = min(1, yV * 1.02)
        pose.spinner.phase = frac(facts.spin0 + uq)
        addBodyMotion(&pose, dt, hVel, nX, nZ, sampleMag)
        hq = max(0, hq - dt / 0.3)
        let qv = kA ? 0 : 4.5 * smooth(9, 15, abs(V)) * (kName == "idle" ? 1 : 0)
        let hv = kA ? 0 : oq + 11 * sin(Double.pi * hq) + qv
        if hv > 0 {
            pose.root.y += hv
            pose.shadow.scale *= 1 - 0.012 * hv
            pose.shadow.alpha *= 1 - 0.015 * hv
        }
        placeFeet(&pose, dt, kName, involved, hv)
        pose.root.yaw += q

        let stateName: String
        if kName == "spinFall" {
            stateName = kName
        } else if let jj = j {
            stateName = pawClipForSide[jj.side] ?? kName
        } else if let m = mA, m.on {
            stateName = "stretch"
        } else if tq != nil {
            stateName = "meow"
        } else if kName == "purr360" || kName == "roll" {
            stateName = kName
        } else if userLoading {
            stateName = "loading"
        } else if kName == "idle" {
            stateName = Z != nil ? "walk" : nA
        } else {
            stateName = kName
        }
        let grip: GripPoint? = (mA != nil && mA!.g > 0.02)
            ? GripPoint(x: toScreenX(mA!.x), y: toScreenY(mA!.z), g: mA!.g, on: mA!.on)
            : nil
        let result = CatResult(
            pose: pose,
            x: toScreenX(t.x),
            y: toScreenY(t.z),
            scale: GA,
            state: stateName,
            hotspot: (RA.x, RA.y),
            grip: grip,
            away: hypot(toScreenX(t.x + reach * sin(q)) - RA.x, toScreenY(t.z + reach * cos(q)) - RA.y))
        if stateName != yA {
            yA = stateName
        }
        if let jj = j, jj.now {
            jj.now = false
        }
        pV = result
        return result
    }
}
