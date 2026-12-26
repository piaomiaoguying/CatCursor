import Foundation

extension CatController {

    // Original `a`.
    func speedSample() -> (x: Double, y: Double) {
        let hist = RA.hist
        if hist.count < 2 { return (0, 0) }
        let i = max(lV, hist[hist.count - 1].t)
        let e = i - 50
        var s = hist.count - 1
        while s > 0 && hist[s].t > e { s -= 1 }
        var u = hist[s]
        if u.t < e && s + 1 < hist.count {
            let d = hist[s + 1]
            let uu = clamp((e - u.t) / max(1, d.t - u.t), 0, 1)
            if d.t - u.t > 120 {
                u = d
            } else {
                u = HistPoint(x: mix(u.x, d.x, uu), y: mix(u.y, d.y, uu), t: u.t)
            }
        }
        let m = hist[hist.count - 1]
        return ((m.x - u.x) / 0.05, (m.y - u.y) / 0.05)
    }

    // Original `c`.
    func chooseYaw() -> Double {
        let i = wrapAngle(q)
        let lo = -1.35
        let hi = -0.5
        func score(_ d: Double) -> Double {
            let u = toScreenX(wq(RA.x) - reach * sin(d))
            let k = toScreenY(bqY(RA.y) - reach * cos(d))
            let term = 0.06 * max(0, 20 - u / GA, u / GA - (PA / GA - 20))
            return term + ((k > 60 * GA && k < Uq) ? 0 : 50)
        }
        if i > lo && i < hi && score(i) == 0 { return i }
        var best = 0.0
        var bestCost = 1e9
        for d in -20...20 {
            let u = Double(d) * Double.pi / 20
            let cost = abs(wrapAngle(u - i)) + 3 * abs(wrapAngle(u - clamp(u, lo + 0.25, hi - 0.25))) + score(u)
            if cost < bestCost {
                bestCost = cost
                best = u
            }
        }
        return best
    }

    // Original `h`.
    func steer(_ dt: Double, _ target: (x: Double, z: Double), _ direction: (x: Double, z: Double)) {
        var s = target.x - t.x
        var u = target.z - t.z
        var m = hypot(s, u)
        if m == 0 { m = 1e-6 }
        let d = hypot(direction.x, direction.z * perspective)
        if !P && L > 7 && d > 110 && eV == 0 && Z == nil { P = true }
        if P && (d < 70 || eV != 0 || s * direction.x + u * direction.z > 0.3 * reach * hypot(direction.x, direction.z)) {
            P = false
        }
        let lead = mix(tune.lead.0, tune.lead.1, smooth(150, 420, d)) * (1 - eV)
        var k = direction.x * lead
        var f = direction.z * lead
        let v = hypot(k, f)
        let ba = 1.6 * reach
        if v > ba {
            k *= ba / v
            f *= ba / v
        }
        let ua = s + k
        let aa = u + f
        if let zz = Z {
            g = wrapAngle(g + clamp(wrapAngle(zz.to - g), -zz.w * dt, zz.w * dt))
        } else if P {
            g = atan2(direction.x, direction.z)
        } else if eV < 0.3 && hypot(ua, aa) > mix(0.45, 0.2, smooth(150, 420, d)) * reach {
            g = atan2(ua, aa)
        }
        var n = wrapAngle(g - q)
        if abs(n) > 2.6 && r == 0 { r = sin(q) > 0 ? -1 : 1 }
        let signN: Double = n > 0 ? 1 : (n < 0 ? -1 : 0)
        if abs(n) > 2.4 && r != 0 && signN != r {
            n += 2 * Double.pi * r
        } else {
            r = abs(n) > 0.6 ? signN : 0
        }
        let o = tune.turn
        let h = o * o * n - 2 * o * V
        V = clamp(V + h * dt, -tune.turnMax, tune.turnMax)
        q = wrapAngle(q + V * dt)
        let startX = t.x
        let startZ = t.z
        if Z != nil {
            let x = target.x - reach * sin(q) - t.x
            let gA = target.z - reach * cos(q) - t.z
            let len = hypot(x, gA)
            let ta = min(1, (700 * dt) / (len == 0 ? 1 : len))
            t.x += x * ta
            t.z += gA * ta
        } else if m > reach {
            let x = m - reach
            var gA: Double
            if let ww = w {
                ww.max = max(ww.max, x / 0.35)
                ww.v = min(ww.v + (ww.max / 0.07) * dt, ww.max, x / 0.055 + 40)
                gA = max(0, x - ww.v * dt)
                if gA < 5 { w = nil }
            } else {
                gA = min(x * exp(-dt / tune.tow), tune.towMax)
            }
            t.x += (s / m) * (x - gA)
            t.z += (u / m) * (x - gA)
        } else {
            w = nil
        }
        if Z == nil && w == nil {
            s = target.x - t.x
            u = target.z - t.z
            m = hypot(s, u)
            if m == 0 { m = 1e-6 }
            let x = sin(q)
            let gA = cos(q)
            let ta = m < 0.45 * reach ? 1 : smooth(-0.1, 0.7, (s * x + u * gA) / m)
            let na = s - reach * x
            let cq = u - reach * gA
            let kk = hypot(na, cq)
            let kp = hypot(na, cq * perspective)
            let sa = tune.back * (kk / (kp == 0 ? 1 : kp)) * ta
                * (1 - 0.92 * smooth(260, 700, d))
                * (m < reach + 0.5 ? 1 : 0.4)
                * (P ? 0.15 : 1)
            let da = smooth(4, 13, L) * (1 - smooth(95, 125, d))
            let dirDot = direction.x * x + direction.z * gA
            let ka = (1 - 0.85 * da * smooth(4, 25, -dirDot))
                * min(kk * (1 - exp(-dt / tune.backLag)), sa * dt)
            if kk > 1e-6 {
                t.x += (na / kk) * ka
                t.z += (cq / kk) * ka
            }
            if dirDot < -4 {
                L = min(60, L - dirDot * dt * hypot(x, gA * perspective))
                let dq = direction.x * gA - direction.z * x
                let cond = abs(dq) > 0.3 * d ? (L < 10) : (EA == 0)
                if cond {
                    EA = abs(dq) > 0.3 * d ? (dq > 0 ? -1 : 1) : (x > 0 ? 1 : -1)
                }
                let bq = min(5.5 * da * -dirDot, 430) * dt
                t.x += gA * bq * EA
                t.z -= x * bq * EA
            } else {
                L = max(0, L - 40 * dt - max(0, dirDot) * dt)
                if L == 0 { EA = 0 }
            }
        }
        l.x = (t.x - startX) / dt
        l.z = (t.z - startZ) / dt
    }

    // Original `p`.
    func strideIndex(_ name: String) -> Double {
        var best = 0.0
        var bestCost = 1e9
        guard let clip = clips[name] else { return 0 }
        let s = cos(q)
        let u = sin(q)
        for m in 0..<24 {
            let d = clip.pose(Double(m) / 24, q)
            var cost = 0.0
            for k in legNames {
                guard let f = oV[k] else { return 0 }
                let v = f.x - t.x
                let ba = f.z - t.z
                let ua = v * u + ba * s
                let leg = legAt(d, k)
                cost += pow(ua - leg.z, 2) + 2 * pow(f.y - leg.y, 2)
            }
            if cost < bestCost {
                bestCost = cost
                best = Double(m) / 24
            }
        }
        return best
    }

    // Original `iA`: body inertia, breathing bob and head look.
    func addBodyMotion(_ pose: inout Pose, _ dt: Double, _ dirV: (x: Double, z: Double), _ targetX: Double, _ targetZ: Double, _ sampleSpeed: Double) {
        let name = pA.name
        let u = name == "idle" && !kA
        AV.w += ((u ? 1 : (name == "sit" || name == "loading" ? 0.25 : 0)) - AV.w) * (1 - exp(-dt / 0.09))
        let f = dt / 4
        var iter = 0
        while iter < 4 {
            EV.vx += (l.x - EV.vx) * (1 - exp(-f / 0.03))
            EV.vz += (l.z - EV.vz) * (1 - exp(-f / 0.03))
            EV.ax += ((EV.vx - EV.tx) * 300 - EV.ax * 17) * f
            EV.az += ((EV.vz - EV.tz) * 300 - EV.az * 17) * f
            EV.tx += EV.ax * f
            EV.tz += EV.az * f
            mV.v += ((clamp(V, -9, 9) * 0.075 - mV.x) * 210 - mV.v * 13) * f
            mV.x += mV.v * f
            iter += 1
        }
        if kA { return }
        let v = cos(q)
        let ba = sin(q)
        let ua = EV.tx - EV.vx
        let aa = EV.tz - EV.vz
        let n = AV.w
        let o = 6 * tanh(((ua * ba + aa * v) * 0.02) / 6) * n
        let h = 4 * tanh(((ua * v - aa * ba) * 0.016) / 4) * n
        pose.pelvis.z += o * 0.4
        pose.chest.z += o * 0.8
        pose.head.z += o * 1.35
        pose.head.y -= abs(o) * 0.3
        pose.chest.y -= abs(o) * 0.15
        pose.head.pitch += o * 0.022
        pose.pelvis.x += h * 0.3
        pose.chest.x += h * 0.6
        pose.head.x += h * 1.1
        pose.head.roll -= h * 0.02
        pose.earL.pitch += max(0, -o) * 0.02
        pose.earR.pitch += max(0, -o) * 0.02
        let aA = 0.75 * tanh(mV.x / 0.75) * n
        pose.tail.side -= aA * 0.6
        pose.tail.curlSide -= aA * 1.5
        pose.tail.curlUp += 0.3 * tanh((o * 0.05) / 0.3)
        let ma = targetX + dirV.x * tune.look - t.x
        let x = targetZ + dirV.z * tune.look - t.z
        let ga = hypot(ma, x)
        var ta = 0.0
        var na = 0.0
        var cq = 0.0
        if u && ga > 0.5 * reach {
            let sa = wrapAngle(atan2(ma, x) - q)
            ta = clamp(sa, -0.85, 0.85) * (abs(sa) > 2.6 ? 0.3 : 1)
            na = clamp(sa * 1.4, -1, 1)
            cq = -clamp((reach - ga) / reach, 0, 0.6) + 0.35 * (j != nil ? 1 : 0) * -1
        }
        let k = 1 - exp(-dt / 0.055)
        AV.yaw += (ta * 0.8 - AV.yaw) * k
        AV.ex += (na - AV.ex) * k
        AV.ey += (cq - AV.ey) * k
        pose.head.yaw += AV.yaw * n
        pose.head.roll -= AV.yaw * 0.12 * n
        pose.eyes.lookX = clamp(pose.eyes.lookX + AV.ex * n, -1, 1)
        pose.eyes.lookY = clamp(pose.eyes.lookY + AV.ey * n, -1, 1)
    }

    // Original `R`: overlay paw swipe clip onto the active pose.
    func applyPaw(_ i: inout Pose, _ dt: Double) {
        guard let jj = j else { return }
        let side = jj.side
        let clipName = pawClipForSide[side] ?? "pawLeft"
        let s = xA.isEmpty ? 1.0 : 1.7
        jj.t += (dt / clips[clipName]!.duration) * (jj.t < facts.hit ? s : s * 1.25)
        if jj.t >= facts.hit && !jj.hit {
            jj.hit = true
            jj.now = true
            jj.hx = C.x
            jj.hz = C.z
        }
        if !xA.isEmpty && jj.hit && !jj.now && jj.t > facts.hit + 0.08 {
            let next = xA.removeFirst()
            j = PawSwipeState(side: next, t: 0.1, hit: false)
            j!.chained = true
            startBlend(0.07)
        }
        guard let j2 = j else { return }
        if j2.t >= 1 {
            j = nil
            XA = 0
            return
        }
        let u = clips[clipName]!
        let m = u.pose(j2.t, q)
        let d = u.pose(0, q)
        let involved = legsForSide[j2.side] ?? []
        let k = nA == "idle" ? 0.0 : 1.0
        j2.mv = j2.mv == nil ? k : j2.mv! + (k - j2.mv!) * (1 - exp(-dt / 0.05))
        let f = (j2.chained ? 1 : smooth(0, 0.1, j2.t)) * (1 - smooth(0.76, 1, j2.t))
        let v = j2.mv!
        let lastField = Pose.allProps.count - 1
        for idx in 0..<Pose.allProps.count {
            let joint = Pose.allJoints[Pose.allJointIndex[idx]]
            if joint == "spinner" || joint == "shadow" { continue }
            let key = Pose.allProps[idx]
            if involved.contains(joint) {
                i[keyPath: key] = mix(i[keyPath: key], m[keyPath: key], f)
                continue
            }
            let ua: Double
            switch joint {
            case "fx": ua = 1
            case "legFL", "legFR", "legBL", "legBR": ua = 1 - v
            case "pelvis": ua = 1 - 0.55 * v
            case "root": ua = 1 - 0.6 * v
            case "chest": ua = 1 - 0.3 * v
            default: ua = 1 - 0.15 * v
            }
            if joint == "fx" && idx == lastField { continue }
            i[keyPath: key] += (m[keyPath: key] - d[keyPath: key]) * ua
        }
    }

    // Original `W`: foot plant / step placement.
    func placeFeet(_ pose: inout Pose, _ dt: Double, _ stateName: String, _ involved: [String], _ bump: Double) {
        let m = q + pose.root.yaw
        let dx = cos(m)
        let dz = sin(m)
        let kx = t.x + pose.root.x
        let kz = t.z + pose.root.z
        let calm = stateName == "idle" || stateName == "sit" || stateName == "loading"
        let lifting = bump > 1.2 || !calm
        let wasStepping = legNames.filter { oV[$0] != nil && oV[$0]!.step != nil }
        let settle = rq < 14 && abs(V) < 0.6
        let nMove = hypot(l.x, l.z * perspective) + abs(V) * 20
        let durStep = clamp(0.17 - nMove * 2e-4, 0.09, 0.17)
        var candidates: [(Double, String, FootState)] = []

        for name in legNames {
            let leg = legAt(pose, name)
            let cq = kx + leg.x * dx + leg.z * dz
            let k = kz - leg.x * dz + leg.z * dx
            let sA: FootState
            if let existing = oV[name] {
                sA = existing
            } else {
                let fresh = FootState()
                fresh.x = cq
                fresh.z = k
                fresh.y = leg.y
                fresh.down = true
                oV[name] = fresh
                sA = fresh
            }
            sA.bx = cq
            sA.bz = k
            sA.curl = leg.curl
            sA.by = leg.y
            if lifting || leg.y > 0.9 || involved.contains(name) {
                sA.step = nil
                sA.down = false
                let factor = exp(-dt / (involved.contains(name) ? 0.03 : (lifting ? 0.05 : 0.04)))
                sA.rx *= factor
                sA.rz *= factor
                sA.h *= factor
            } else if let step = sA.step {
                step.u = min(1, step.u + dt / step.dur)
                let ka = smooth(0, 1, step.u)
                let dq = step.tx == nil ? 1.0 : 1 - smooth(0.35, 0.7, step.u)
                let bq = cq + clamp(l.x * step.dur * 0.6, -14, 14)
                let qv = k + clamp(l.z * step.dur * 0.6, -14, 14)
                step.tx = dq == 1 ? bq : mix(step.tx!, bq, dq)
                step.tz = dq == 1 ? qv : mix(step.tz!, qv, dq)
                sA.rx = mix(step.x, step.tx!, ka) - cq
                sA.rz = mix(step.z, step.tz!, ka) - k
                sA.h = step.h * sin(Double.pi * step.u)
                sA.curl = max(sA.curl, 0.5 * sin(Double.pi * step.u))
                if step.u >= 1 {
                    sA.step = nil
                    sA.down = true
                    sA.h = 0
                }
            } else {
                if sA.down {
                    sA.rx = sA.x - cq
                    sA.rz = sA.z - k
                } else {
                    sA.down = true
                }
                sA.h *= exp(-dt / 0.03)
                if vq > 0 && nA != "idle" {
                    let factor = exp((-dt / 0.05) * vq)
                    sA.rx *= factor
                    sA.rz *= factor
                }
                candidates.append((hypot(sA.rx, sA.rz * perspective), name, sA))
            }
        }
        candidates.sort { $0.0 > $1.0 }
        let opposite: [String: String] = ["legFL": "legFR", "legFR": "legFL", "legBL": "legBR", "legBR": "legBL"]
        let threshold = settle && nA == "idle" ? tune.settleAt : tune.stepAt
        let maxStep = tune.stepMax * (nA == "run" ? 1.4 : 1)
        var activeCount = wasStepping.count
        for (dist, name, foot) in candidates {
            if dist > maxStep || (dist > threshold && activeCount < 2 && oV[opposite[name]!]?.step == nil) {
                let step = StepState()
                step.u = 0
                step.dur = dist > maxStep ? durStep * 0.75 : durStep
                step.x = foot.x
                step.z = foot.z
                step.h = clamp(3 + dist * 0.35, 3, 9)
                foot.step = step
                activeCount += 1
            }
        }
        for name in legNames {
            guard let na = oV[name] else { continue }
            var leg = legAt(pose, name)
            var k = na.bx + na.rx
            var sA = na.bz + na.rz
            var dA = 0.0
            if let mm = mA, j == nil, involved.contains(name) {
                let dq = cos(q)
                let bq = sin(q)
                let qv = mm.g
                var hx = C.x - (t.x + reach * bq)
                var hz = C.z - (t.z + reach * dq)
                let len = hypot(hx, hz)
                let maxR = 26.0
                if len > maxR {
                    hx *= maxR / len
                    hz *= maxR / len
                }
                mm.x = t.x + reach * bq + hx
                mm.z = t.z + reach * dq + hz
                k += hx * qv
                sA += hz * qv
                pose.chest.x += (hx * dq - hz * bq) * 0.15 * qv
                pose.chest.z += (hx * bq + hz * dq) * 0.15 * qv
            } else if involved.contains(name), let jj = j {
                let clipName = pawClipForSide[jj.side] ?? "pawLeft"
                let hitPose = clips[clipName]!.pose(facts.hit, q)
                let bq = legAt(hitPose, name)
                let qvx = involved.count > 1 ? 0.0 : bq.x
                let qvz = bq.z
                let hf = 0.25 / Double(involved.count)
                let yq = smooth(0.12, facts.hit, jj.t) * (1 - smooth(0.56, 0.86, jj.t))
                let ca = cos(q)
                let sa = sin(q)
                let vq2 = qvz + 1.8
                let mx = jj.hit ? (jj.hx ?? C.x) : C.x
                let mz = jj.hit ? (jj.hz ?? C.z) : C.z
                var sx = mx - (t.x + qvx * ca + vq2 * sa)
                var sz = mz - (t.z - qvx * sa + vq2 * ca)
                let len = hypot(sx, sz)
                let maxR = 26.0
                if len > maxR {
                    sx *= maxR / len
                    sz *= maxR / len
                }
                jj.cx = sx * yq
                jj.cz = sz * yq
                k += jj.cx
                sA += jj.cz
                dA = 0
                pose.chest.x += (jj.cx * ca - jj.cz * sa) * hf
                pose.chest.z += (jj.cx * sa + jj.cz * ca) * hf
                na.lx = k
                na.lz = sA
                na.wasHit = true
            } else if na.wasHit {
                na.wasHit = false
            }
            na.x = k
            na.z = sA
            na.y = leg.y + na.h + dA
            let rx = k - kx
            let rz = sA - kz
            leg.x = rx * dx - rz * dz
            leg.z = rx * dz + rz * dx
            leg.y = na.y
            leg.curl = na.curl
            setLegAt(&pose, name, leg)
        }
    }
}
