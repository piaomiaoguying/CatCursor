import Foundation
import CoreGraphics
import ImageIO
import Metal

// Headless harness: replays a scenario deterministically through the native engine
// and writes pose dumps + PNG snapshots so results can be compared with the
// original JS implementation.

final class OffscreenTarget {
    let useMetal: Bool
    let pixelWidth: Int
    let pixelHeight: Int
    let cgCtx: CGContext?
    let metalSurface: MetalSurface?
    let metalTarget: MTLTexture?
    let metalRenderer: MetalRenderer?
    var canvas: CGCanvas
    private var metalCanvas: MetalCanvas?
    private var metalCmd: MTLCommandBuffer?

    init(pointsW: Double, pointsH: Double, dpr: Double, useMetal: Bool) {
        self.useMetal = useMetal
        let pw = Int(pointsW * dpr), ph = Int(pointsH * dpr)
        self.pixelWidth = pw
        self.pixelHeight = ph
        if useMetal, let r = MetalRenderer.shared,
           let surf = MetalSurface(renderer: r, pixelWidth: pw, pixelHeight: ph, viewWidth: pointsW, viewHeight: pointsH)
        {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: pw, height: ph, mipmapped: false)
            d.usage = .renderTarget
            d.storageMode = .private
            let tex = r.device.makeTexture(descriptor: d)!
            self.metalRenderer = r
            self.metalSurface = surf
            self.metalTarget = tex
            self.cgCtx = nil
            self.canvas = CGCanvas(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!)
        } else {
            self.metalRenderer = nil
            self.metalSurface = nil
            self.metalTarget = nil
            let cs = CGColorSpace(name: CGColorSpace.sRGB)!
            let ctx = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: pw * 4,
                space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.translateBy(x: 0, y: CGFloat(ph))
            ctx.scaleBy(x: CGFloat(dpr), y: CGFloat(-dpr))
            self.cgCtx = ctx
            self.canvas = CGCanvas(ctx)
        }
    }

    func beginFrame() {
        guard useMetal, let surface = metalSurface, let r = metalRenderer, let target = metalTarget else { return }
        let cb = r.queue.makeCommandBuffer()!
        let (cv, mc) = surface.begin(commandBuffer: cb, target: target)
        canvas = cv
        metalCanvas = mc
        metalCmd = cb
    }

    func endFrame(readback: Bool) -> CGImage? {
        if useMetal {
            guard let mc = metalCanvas, let cb = metalCmd else { return nil }
            mc.finish()
            var buf: MTLBuffer? = nil
            var rowBytes = 0
            if readback {
                rowBytes = ((pixelWidth * 4 + 255) / 256) * 256
                buf = metalRenderer!.device.makeBuffer(length: rowBytes * pixelHeight, options: .storageModeShared)
                if let enc = cb.makeBlitCommandEncoder(), let b = buf, let tex = metalTarget {
                    enc.copy(from: tex, sourceSlice: 0, sourceLevel: 0,
                             sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                             sourceSize: MTLSize(width: pixelWidth, height: pixelHeight, depth: 1),
                             to: b, destinationOffset: 0, destinationBytesPerRow: rowBytes,
                             destinationBytesPerImage: rowBytes * pixelHeight)
                    enc.endEncoding()
                }
            }
            cb.commit()
            cb.waitUntilCompleted()
            metalCanvas = nil
            metalCmd = nil
            guard readback, let b = buf else { return nil }
            let data = Data(bytes: b.contents(), count: rowBytes * pixelHeight)
            guard let provider = CGDataProvider(data: data as CFData) else { return nil }
            let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
            return CGImage(
                width: pixelWidth, height: pixelHeight, bitsPerComponent: 8, bitsPerPixel: 32,
                bytesPerRow: rowBytes, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: info, provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        }
        guard readback else { return nil }
        return cgCtx?.makeImage()
    }
}

@main
struct RenderTest {
    static func doubleValue(_ any: Any?) -> Double {
        if let n = any as? NSNumber { return n.doubleValue }
        if let s = any as? String { return Double(s) ?? 0 }
        return 0
    }

    static func makeContext(width: Int, height: Int, dpr: Double) -> CGContext {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: CGFloat(dpr), y: CGFloat(-dpr))
        return ctx
    }

    static func savePNG(_ image: CGImage, to url: URL) {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
    }

    static func main() {
        let args = CommandLine.arguments
        guard args.count >= 3 else {
            print("usage: RenderTest scenario.json outDir")
            exit(1)
        }
        let scenarioURL = URL(fileURLWithPath: args[1])
        let outDir = URL(fileURLWithPath: args[2])
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        guard let data = try? Data(contentsOf: scenarioURL),
              let scenario = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            print("cannot read scenario")
            exit(1)
        }
        let W = doubleValue(scenario["width"])
        let H = doubleValue(scenario["height"])
        let dpr = doubleValue(scenario["dpr"])
        let coat = scenario["coat"] as? String ?? "black"
        let scale = doubleValue(scenario["scale"])
        let fps = doubleValue(scenario["fps"])
        let durationMs = doubleValue(scenario["durationMs"])
        let snapList = (scenario["snapshots"] as? [Any] ?? []).map { Int(doubleValue($0)) }
        let snapSet = Set(snapList)
        let events = scenario["events"] as? [[String: Any]] ?? []

        let rig = CatRig.shared
        let useMetal = ProcessInfo.processInfo.environment["CAT_RENDERER"] == "metal"
        let mainTarget = OffscreenTarget(pointsW: 300, pointsH: 300, dpr: dpr, useMetal: useMetal)
        let ballTarget = OffscreenTarget(pointsW: 300, pointsH: 300, dpr: dpr, useMetal: useMetal)
        var mainCanvas = mainTarget.canvas
        var ballCanvas = ballTarget.canvas
        var ballSnapshotImg: CGImage? = nil
        let sinE = RigConstants.sinElev
        let cosE = RigConstants.cosElev

        var clock = 0.0
        var cat: CatController? = nil
        var last = 0.0
        var lastMove: (x: Double, y: Double)? = nil
        var held = false
        var yarn: Yarn? = nil
        var released = 0.0
        var gripTime = 0.0
        var grabbed = false

        func beginYarn(_ x: Double, _ y: Double, _ sc: Double) {
            let yv = Yarn()
            yarn = yv
            yv.bounds(0, W, 0, H, sc, true)
            yv.b.x = x
            yv.b.z = (y + yv.b.r * cosE) / sinE
            for i in 0..<yv.b.tail.count {
                yv.b.tail[i].x = x + Double(i) * yv.b.r * 0.2
                yv.b.tail[i].z = yv.b.z + sin(Double(i) * 0.62) * yv.b.r * 0.42
            }
            held = true
            gripTime = 0
            grabbed = cat?.grab(height: (yv.b.r * 1.45) / sc, dy: yv.b.r * cosE) ?? false
        }

        func releaseYarn(_ now: Double) {
            cat?.drop()
            held = false
            released = now
            guard let yv = yarn else { return }
            let speed = hypot(yv.b.vx, yv.b.vz)
            let factor = speed < 60 ? 0 : min(1, 1100 / speed)
            yv.b.vx *= factor
            yv.b.vz *= factor
        }

        func input(_ x: Double, _ y: Double, _ action: String, _ dx: Double, _ dy: Double) {
            let now = clock
            rig.coat = coat
            if cat == nil {
                cat = CatController(x: x, y: y, scale: scale)
                cat!.setBounds(W, H)
                last = now - 16
            }
            cat!.setScale(scale)
            if lastMove == nil || x != lastMove!.x || y != lastMove!.y {
                cat!.pointerMove(x, y, now)
                lastMove = (x, y)
            }
            if action == "drag" && !held { beginYarn(x, y, scale) }
            if action == "drop" && held { releaseYarn(now) }
            if action == "drag" || action == "drop" { return }
            if action == "scroll" { cat!.scroll(dx, dy, now) }
            else if action != "" { cat!.press(action, x, y, now) }
        }

        func drawYarn(_ p: CatResult, _ dt: Double, _ now: Double, snapshot: Bool) {
            guard let yv = yarn else { return }
            if held {
                let b = yv.b
                if !grabbed {
                    grabbed = cat?.grab(height: (b.r * 1.45) / p.scale, dy: b.r * cosE) ?? false
                }
                gripTime += dt
                let g = p.grip?.g ?? 0
                let angle = p.pose.root.yaw
                let x = p.hotspot.x
                let y = p.hotspot.y + b.r * cosE
                let gx = p.grip?.x ?? 0
                let gy = p.grip?.y ?? 0
                let tx = x + g * (gx + sin(angle) * b.r * 0.85 - x)
                let ty = y + g * (gy + cos(angle) * b.r * 0.85 * sinE - y)
                let blend = max(1 - exp(-dt / 0.035), min(1, gripTime / 0.3))
                yv.carry(b.x + (tx - b.x) * blend, b.z + (ty / sinE - b.z) * blend, dt)
            } else if now - released >= 900 {
                yarn = nil
                return
            }
            ballTarget.beginFrame()
            ballCanvas = ballTarget.canvas
            yv.step(dt, held)
            let bx = yv.b.x, bz = yv.b.z
            let x = (bx - 150).rounded(.toNearestOrAwayFromZero)
            let y = (bz * sinE - 150).rounded(.toNearestOrAwayFromZero)
            ballCanvas.clearRect(0, 0, 300, 300)
            ballCanvas.save()
            ballCanvas.translate(-x, -y)
            yv.draw(ballCanvas)
            ballCanvas.restore()
            ballSnapshotImg = ballTarget.endFrame(readback: snapshot)
        }

        let bench = ProcessInfo.processInfo.environment["CAT_BENCH"] != nil
        var benchTimes: [Double] = []
        var benchUpdate: [Double] = []
        var benchDraw: [Double] = []
        var benchYarn: [Double] = []
        var frames: [[String: Any]] = []
        let totalFrames = Int((durationMs / 1000 * fps).rounded())
        let sortedEvents = events.sorted { a, b in doubleValue(a["t"]) < doubleValue(b["t"]) }
        var evIdx = 0
        for f in 0..<totalFrames {
            let now = Double(f) * (1000 / fps)
            while evIdx < sortedEvents.count && doubleValue(sortedEvents[evIdx]["t"]) <= now + 1e-6 {
                let ev = sortedEvents[evIdx]
                evIdx += 1
                clock = doubleValue(ev["t"])
                let x = doubleValue(ev["x"])
                let y = doubleValue(ev["y"])
                let type = ev["type"] as? String ?? "move"
                if type == "move" {
                    input(x, y, "", 0, 0)
                } else if type == "press" {
                    input(x, y, ev["side"] as? String ?? "left", 0, 0)
                } else if type == "scroll" {
                    input(x, y, "scroll", doubleValue(ev["dx"]), doubleValue(ev["dy"]))
                } else if type == "drag" {
                    input(x, y, "drag", 0, 0)
                } else if type == "drop" {
                    input(x, y, "drop", 0, 0)
                }
            }
            clock = now
            let dt = min(0.05, max(0.001, (now - last) / 1000))
            last = now
            let t0 = CFAbsoluteTimeGetCurrent()
            guard let p = cat?.update(dt, now) else { continue }
            let t1 = CFAbsoluteTimeGetCurrent()
            if ProcessInfo.processInfo.environment["CAT_DEBUG"] != nil && f == 24 {
                let pa = CatClips.clips["pawLeft"]!
                for tt in [0.0, 0.0396825] {
                    let pp = pa.pose(tt, cat!.q)
                    print("PAWSW", tt, "root.yaw", pp.root.yaw, "pelvis.y", pp.pelvis.y, "legFL.z", pp.legFL.z)
                }
            }
            if ProcessInfo.processInfo.environment["CAT_DEBUG"] != nil && [107,108,109,110].contains(f) {
                let c = cat!
                print("DBG", f, p.state, "gait", c.nA, "speed", String(format: "%.5f", c.rq), "yaw", String(format: "%.6f", c.q), "hold", String(format: "%.6f", c.eV), "root", "(x: \(c.t.x), z: \(c.t.z))", "P", c.P, "g", String(format: "%.5f", c.g), "V", String(format: "%.5f", c.V), "l", c.l, "j", c.j != nil, "swipeN", c.swipeInfo.n, "IAM", c.IA != nil, "eA", c.eA as Any)
            }
            let x = (p.x).rounded(.toNearestOrAwayFromZero) - 150
            let y = (p.y).rounded(.toNearestOrAwayFromZero) - 190
            let snapshotFrame = !bench && snapSet.contains(f)
            mainTarget.beginFrame()
            mainCanvas = mainTarget.canvas
            mainCanvas.clearRect(0, 0, 300, 300)
            mainCanvas.save()
            mainCanvas.translate(-x, -y)
            rig.draw(mainCanvas, p.pose, x: p.x, y: p.y, scale: p.scale, view: [0, 0, W, H])
            mainCanvas.restore()
            let tD = CFAbsoluteTimeGetCurrent()
            let mainImg = mainTarget.endFrame(readback: snapshotFrame)
            ballSnapshotImg = nil
            drawYarn(p, dt, now, snapshot: snapshotFrame)
            let t2 = CFAbsoluteTimeGetCurrent()
            if bench {
                benchTimes.append((t2 - t0) * 1000)
                benchUpdate.append((t1 - t0) * 1000)
                benchDraw.append((tD - t1) * 1000)
                benchYarn.append((t2 - tD) * 1000)
            }
            if f == 60 {
                let n = rig.cols * rig.rows
                let dump: [String: Any] = [
                    "xA": Array(UnsafeBufferPointer(start: rig.xField.ptr, count: n)),
                    "cols": rig.cols, "rows": rig.rows,
                    "originX": rig.originX, "originY": rig.originY, "spacing": rig.spacing,
                ]
                if let d = try? JSONSerialization.data(withJSONObject: dump) {
                    try? d.write(to: outDir.appendingPathComponent("xA_dump.json"))
                }
                let gdump: [String: Any] = [
                    "g": rig.grids.map { Array(UnsafeBufferPointer(start: $0.ptr, count: n)) },
                    "cols": rig.cols, "rows": rig.rows,
                ]
                if let d = try? JSONSerialization.data(withJSONObject: gdump) {
                    try? d.write(to: outDir.appendingPathComponent("grids_dump.json"))
                }
            }

            let sk = rig.solve(p.pose)
            func v3arr(_ v: V3) -> [Double] { [v.x, v.y, v.z] }
            let skelDict: [String: Any] = [
                "head": v3arr(sk.head),
                "pelvis": v3arr(sk.pelvis),
                "chest": v3arr(sk.chest),
                "earLbase": v3arr(sk.earL.base),
                "earLtip": v3arr(sk.earL.tip),
                "earRbase": v3arr(sk.earR.base),
                "earRtip": v3arr(sk.earR.tip),
                "tail": sk.tail.map { v3arr($0) },
                "legFL": v3arr(sk.legFL.foot),
                "legFR": v3arr(sk.legFR.foot),
                "legBL": v3arr(sk.legBL.foot),
                "legBR": v3arr(sk.legBR.foot),
            ]
            var frame: [String: Any] = [
                "skel": skelDict,
                "frame": f,
                "time": now,
                "state": p.state,
                "x": p.x, "y": p.y, "scale": p.scale,
                "hotspot": ["x": p.hotspot.x, "y": p.hotspot.y],
                "away": p.away,
                "pose": Pose.allProps.map { p.pose[keyPath: $0] },
                "held": held,
            ]
            if let g = p.grip {
                frame["grip"] = ["x": g.x, "y": g.y, "g": g.g, "on": g.on]
            } else {
                frame["grip"] = NSNull()
            }
            if let yv = yarn {
                frame["yarn"] = ["x": yv.b.x, "z": yv.b.z, "y": yv.b.y, "vx": yv.b.vx, "vz": yv.b.vz, "r": yv.b.r, "tail": yv.b.tail.map { [$0.x, $0.z] }, "m": yv.b.m]
            } else {
                frame["yarn"] = NSNull()
            }
            frames.append(frame)

            if !bench && f == 60, let ballImg = ballSnapshotImg {
                savePNG(ballImg, to: outDir.appendingPathComponent("ball_060.png"))
                if let m = mainImg { savePNG(m, to: outDir.appendingPathComponent("main_060.png")) }
            }
            if !bench && snapSet.contains(f), let mainImg = mainImg {
                let comp = CGContext(
                    data: nil, width: Int(300 * dpr), height: Int(300 * dpr), bitsPerComponent: 8,
                    bytesPerRow: Int(300 * dpr) * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                comp.draw(mainImg, in: CGRect(x: 0, y: 0, width: 300 * dpr, height: 300 * dpr))
                if let ballImg = ballSnapshotImg, yarn != nil {
                    let op = held ? 1 : min(1, (900 - now + released) / 500)
                    comp.setAlpha(op)
                    comp.draw(ballImg, in: CGRect(x: 0, y: 0, width: 300 * dpr, height: 300 * dpr))
                    comp.setAlpha(1)
                }
                if let composed = comp.makeImage() {
                    savePNG(composed, to: outDir.appendingPathComponent(String(format: "frame_%03d.png", f)))
                }
            }
        }
        if bench {
            let sorted = benchTimes.sorted()
            let avg = sorted.reduce(0, +) / Double(sorted.count)
            let p50 = sorted[sorted.count / 2]
            let p95 = sorted[Int(Double(sorted.count) * 0.95)]
            let maxT = sorted.last ?? 0
            print(String(format: "bench frames %d avg %.3f ms p50 %.3f ms p95 %.3f ms max %.3f ms", sorted.count, avg, p50, p95, maxT))
            func meanOf(_ a: [Double]) -> Double { a.isEmpty ? 0 : a.reduce(0, +) / Double(a.count) }
            print(String(format: "  update %.3f ms  rig.draw %.3f ms  yarn %.3f ms", meanOf(benchUpdate), meanOf(benchDraw), meanOf(benchYarn)))
            return
        }
        let stateSet = Set(frames.compactMap { $0["state"] as? String })
        print("frames \(frames.count) states \(stateSet.sorted().joined(separator: ","))")
        let out: [String: Any] = ["scenario": scenario["name"] as? String ?? "", "frames": frames]
        if let json = try? JSONSerialization.data(withJSONObject: out, options: []) {
            try? json.write(to: outDir.appendingPathComponent("frames.json"))
        }
    }
}
