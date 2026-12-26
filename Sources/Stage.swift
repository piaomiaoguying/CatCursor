import Foundation
import AppKit
import Metal
import QuartzCore

// Per-frame drawing surface: a small layer-backed view that renders through
// CGCanvas (Metal by default, Core Graphics when CAT_RENDERER=cg).
final class CanvasLayerView: NSView {
    var render: ((CGCanvas) -> Void)?
    private let useMetal: Bool
    private var metalSurface: MetalSurface?

    override var isOpaque: Bool { false }
    override var acceptsFirstResponder: Bool { false }

    override func makeBackingLayer() -> CALayer {
        if useMetal, let r = MetalRenderer.shared {
            let l = CAMetalLayer()
            l.device = r.device
            l.pixelFormat = .bgra8Unorm
            l.framebufferOnly = false
            l.isOpaque = false
            l.backgroundColor = NSColor.clear.cgColor
            return l
        }
        return super.makeBackingLayer()
    }

    override init(frame frameRect: NSRect) {
        useMetal = MetalRenderer.shared != nil && ProcessInfo.processInfo.environment["CAT_RENDERER"] != "cg"
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.isOpaque = false
        layer?.backgroundColor = NSColor.clear.cgColor
        if useMetal {
            layerContentsRedrawPolicy = .never
            if let ml = layer as? CAMetalLayer {
                ml.device = MetalRenderer.shared?.device
                ml.pixelFormat = .bgra8Unorm
                ml.framebufferOnly = false
                ml.isOpaque = false
                ml.backgroundColor = NSColor.clear.cgColor
            }
        } else {
            layerContentsRedrawPolicy = .onSetNeedsDisplay
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(bounds)
        guard let render = render else { return }
        ctx.saveGState()
        // Canvas-style user space: origin at the top-left, Y grows downwards.
        ctx.translateBy(x: 0, y: bounds.height)
        ctx.scaleBy(x: 1, y: -1)
        let canvas = CGCanvas(ctx)
        render(canvas)
        ctx.restoreGState()
    }

    func present() {
        if useMetal {
            renderMetal()
        } else {
            needsDisplay = true
        }
    }

    private func renderMetal() {
        guard !isHidden, let win = window, win.isVisible, bounds.width > 0, bounds.height > 0 else { return }
        guard let ml = layer as? CAMetalLayer, let r = MetalRenderer.shared else {
            needsDisplay = true
            return
        }
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        let pw = max(1, Int((bounds.width * scale).rounded()))
        let ph = max(1, Int((bounds.height * scale).rounded()))
        if ml.drawableSize.width != CGFloat(pw) || ml.drawableSize.height != CGFloat(ph)
            || metalSurface?.pixelWidth != pw || metalSurface?.pixelHeight != ph
        {
            ml.contentsScale = scale
            ml.drawableSize = CGSize(width: pw, height: ph)
            metalSurface = MetalSurface(
                renderer: r, pixelWidth: pw, pixelHeight: ph,
                viewWidth: Double(bounds.width), viewHeight: Double(bounds.height))
        }
        guard let surface = metalSurface, let drawable = ml.nextDrawable(),
              let cb = r.queue.makeCommandBuffer()
        else { return }
        let (canvas, mc) = surface.begin(commandBuffer: cb, target: drawable.texture)
        if let render = render { render(canvas) }
        mc.finish()
        cb.present(drawable)
        cb.commit()
    }
}

// Transparent full-screen host for the two 300x300 canvas layers.
final class StageView: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

// Native counterpart of desktop.js: owns the controller, the yarn ball and both views.
final class Stage {
    let rig = CatRig.shared
    let stageView = StageView()
    let catView = CanvasLayerView(frame: NSRect(x: 0, y: 0, width: 300, height: 300))
    let ballView = CanvasLayerView(frame: NSRect(x: 0, y: 0, width: 300, height: 300))

    private(set) var controller: CatController?
    private(set) var lastResult: CatResult?
    private var last = 0.0
    private var lastMove: (x: Double, y: Double)?
    private var yarn: Yarn?
    private var held = false
    private var released = 0.0
    private var gripTime = 0.0
    private var grabbed = false

    private(set) var viewWidth = 0.0
    private(set) var viewHeight = 0.0
    var onFirstDraw: (() -> Void)?
    var onFpsReport: ((String) -> Void)?
    private var firstDrawReported = false

    // Frame pacing stats (same accounting as desktop.js).
    private var frameCount = 0
    private var statsStarted = 0.0
    private var worst = 0.0
    var statsEnabled = false

    private let sinE = RigConstants.sinElev
    private let cosE = RigConstants.cosElev

    init() {
        stageView.addSubview(catView)
        stageView.addSubview(ballView)
        catView.isHidden = true
        ballView.isHidden = true
    }

    func resize(width: Double, height: Double) {
        viewWidth = width
        viewHeight = height
    }

    func input(x: Double, y: Double, coat: String, scale: Double, action: String, dx: Double, dy: Double, now: Double) {
        rig.coat = coat
        if controller == nil {
            let c = CatController(x: x, y: y, scale: scale)
            c.setBounds(viewWidth, viewHeight)
            controller = c
            last = now - 16
            catView.isHidden = false
        }
        guard let cat = controller else { return }
        cat.setScale(scale)
        if lastMove == nil || x != lastMove!.x || y != lastMove!.y {
            cat.pointerMove(x, y, now)
            lastMove = (x, y)
        }
        if action == "drag" && !held { beginYarn(x, y, scale) }
        if action == "drop" && held { releaseYarn(now) }
        if action == "drag" || action == "drop" { return }
        if action == "scroll" { cat.scroll(dx, dy, now) }
        else if !action.isEmpty { cat.press(action, x, y, now) }
    }

    private func beginYarn(_ x: Double, _ y: Double, _ scale: Double) {
        let yv = Yarn()
        yarn = yv
        yv.bounds(0, viewWidth, 0, viewHeight, scale, true)
        let b = yv.b
        yv.b.x = x
        yv.b.z = (y + b.r * cosE) / sinE
        for i in 0..<yv.b.tail.count {
            yv.b.tail[i].x = x + Double(i) * yv.b.r * 0.2
            yv.b.tail[i].z = yv.b.z + sin(Double(i) * 0.62) * yv.b.r * 0.42
        }
        held = true
        gripTime = 0
        grabbed = controller?.grab(height: (yv.b.r * 1.45) / scale, dy: yv.b.r * cosE) ?? false
    }

    private func releaseYarn(_ now: Double) {
        controller?.drop()
        held = false
        released = now
        guard let yv = yarn else { return }
        let speed = hypot(yv.b.vx, yv.b.vz)
        let factor = speed < 60 ? 0 : min(1, 1100 / speed)
        yv.b.vx *= factor
        yv.b.vz *= factor
    }

    func tick(now: Double) {
        guard let cat = controller else { return }
        if statsEnabled {
            if statsStarted == 0 { statsStarted = now }
            if now > statsStarted + 500 {
                frameCount += 1
                worst = max(worst, now - last)
                if now > statsStarted + 3500 {
                    let fps = 1000 * Double(frameCount) / (now - statsStarted - 500)
                    let msg = String(format: "fps %.1f worstMs %.1f", fps, worst)
                    onFpsReport?(msg)
                    statsStarted = 0
                    frameCount = 0
                    worst = 0
                }
            }
        }
        let dt = min(0.05, max(0.001, (now - last) / 1000))
        last = now
        let p = cat.update(dt, now)
        lastResult = p
        let x = p.x.rounded(.toNearestOrAwayFromZero) - 150
        let y = p.y.rounded(.toNearestOrAwayFromZero) - 190
        catView.frame.origin = CGPoint(x: x, y: y)
        let w = viewWidth, h = viewHeight
        let pose = p.pose
        let px = p.x, py = p.y, pscale = p.scale
        catView.render = { [rig] canvas in
            canvas.clearRect(0, 0, 300, 300)
            canvas.save()
            canvas.translate(-x, -y)
            rig.draw(canvas, pose, x: px, y: py, scale: pscale, view: [0, 0, w, h])
            canvas.restore()
        }
        catView.present()
        drawYarn(p, dt, now)
        if !firstDrawReported {
            firstDrawReported = true
            onFirstDraw?()
        }
    }

    private func drawYarn(_ p: CatResult, _ dt: Double, _ now: Double) {
        guard let yv = yarn else {
            if !ballView.isHidden {
                ballView.isHidden = true
                ballView.render = nil
            }
            return
        }
        if held {
            let b = yv.b
            if !grabbed {
                grabbed = controller?.grab(height: (b.r * 1.45) / p.scale, dy: b.r * cosE) ?? false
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
            ballView.isHidden = true
            ballView.render = nil
            return
        }
        yv.step(dt, held)
        let bx = (yv.b.x).rounded(.toNearestOrAwayFromZero) - 150
        let by = (yv.b.z * sinE).rounded(.toNearestOrAwayFromZero) - 150
        ballView.isHidden = false
        ballView.alphaValue = CGFloat(held ? 1 : min(1, (900 - now + released) / 500))
        ballView.frame.origin = CGPoint(x: bx, y: by)
        ballView.render = { [yv] canvas in
            canvas.clearRect(0, 0, 300, 300)
            canvas.save()
            canvas.translate(-bx, -by)
            yv.draw(canvas)
            canvas.restore()
        }
        ballView.present()
    }

    var hasHeldYarn: Bool { held && yarn != nil && !ballView.isHidden }
    var yarnActive: Bool { yarn != nil }
    var ballHidden: Bool { ballView.isHidden }

    func stop() {
        controller = nil
        lastMove = nil
        held = false
        yarn = nil
        grabbed = false
        firstDrawReported = false
        catView.isHidden = true
        ballView.isHidden = true
        catView.render = { canvas in canvas.clearRect(0, 0, 300, 300) }
        ballView.render = nil
        catView.present()
        ballView.present()
    }
}
