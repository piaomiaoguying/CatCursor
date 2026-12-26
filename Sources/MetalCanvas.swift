import Foundation
import CoreGraphics
import Metal

// Metal backend for the Canvas 2D subset used by the renderer.
//
// Paths are flattened on the CPU into device-pixel triangles. Fills use the
// classic stencil-then-cover approach (winding increments/decrements per fan
// triangle), strokes mark a stencil mask, clipping rasterizes the clip path to
// an offscreen coverage texture, and everything is resolved from 4x MSAA into
// a transparent premultiplied BGRA texture.

private struct MAffine {
    var a = 1.0
    var b = 0.0
    var c = 0.0
    var d = 1.0
    var tx = 0.0
    var ty = 0.0

    @inline(__always) func apply(_ x: Double, _ y: Double) -> (Double, Double) {
        (a * x + c * y + tx, b * x + d * y + ty)
    }

    // Matches CGAffineTransform concatenation: apply `o` first, then `self`.
    @inline(__always) func concat(_ o: MAffine) -> MAffine {
        MAffine(
            a: a * o.a + c * o.b,
            b: b * o.a + d * o.b,
            c: a * o.c + c * o.d,
            d: b * o.c + d * o.d,
            tx: a * o.tx + c * o.ty + tx,
            ty: b * o.tx + d * o.ty + ty)
    }

    @inline(__always) var scaleEstimate: Double {
        let s = sqrt(abs(a * d - b * c))
        return s == 0 ? 1 : s
    }
}

private struct MPathElem {
    // 0 move (x0,y0), 1 line (x0,y0), 2 quadratic (control x0,y0 -> x1,y1),
    // 3 cubic (c1 x0,y0 -> c2 x1,y1 -> end x2,y2), 4 close
    var kind: Int32
    var x0 = 0.0
    var y0 = 0.0
    var x1 = 0.0
    var y1 = 0.0
    var x2 = 0.0
    var y2 = 0.0
}

private struct MPipeline {
    let state: MTLRenderPipelineState
    let depth: MTLDepthStencilState
}

final class VertexArena {
    struct Slot {
        var buffer: MTLBuffer?
        var capacity = 0
    }
    let device: MTLDevice
    var slots: [Slot] = [Slot(), Slot(), Slot(), Slot(), Slot(), Slot()]
    var index = 0
    var used = 0

    init(device: MTLDevice) {
        self.device = device
    }

    func beginFrame() {
        index = (index + 1) % slots.count
        used = 0
        if slots[index].buffer == nil {
            slots[index].capacity = 1 << 20
            slots[index].buffer = device.makeBuffer(length: slots[index].capacity, options: .storageModeShared)
        }
    }

    @inline(__always) func append(_ floats: [Float]) -> (MTLBuffer, Int)? {
        let bytes = floats.count * MemoryLayout<Float>.stride
        if bytes == 0 { return nil }
        let aligned = (used + 15) & ~15
        if aligned + bytes > slots[index].capacity {
            let cap = max(aligned + bytes, max(1 << 16, slots[index].capacity * 2))
            slots[index].capacity = cap
            slots[index].buffer = device.makeBuffer(length: cap, options: .storageModeShared)
            used = 0
        }
        let offset = (used + 15) & ~15
        guard let buf = slots[index].buffer else { return nil }
        _ = floats.withUnsafeBytes { raw in
            memcpy(buf.contents().advanced(by: offset), raw.baseAddress!, bytes)
        }
        used = offset + bytes
        return (buf, offset)
    }
}

final class MetalRenderer {
    static let shared: MetalRenderer? = MetalRenderer()

    let device: MTLDevice
    let queue: MTLCommandQueue

    fileprivate let stencilInc: MPipeline
    fileprivate let stencilDec: MPipeline
    fileprivate let stencilReplace: MPipeline
    fileprivate let coverNoClip: MPipeline
    fileprivate let coverClip: MPipeline
    fileprivate let clearPipe: MPipeline

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue(),
              device.supportsTextureSampleCount(4)
        else { return nil }
        let source = """
        #include <metal_stdlib>
        using namespace metal;

        struct VOut {
            float4 pos [[position]];
        };

        vertex VOut vPath(const device float2* pts [[buffer(0)]], uint vid [[vertex_id]]) {
            VOut o;
            o.pos = float4(pts[vid], 0.0, 1.0);
            return o;
        }

        vertex VOut vFull(uint vid [[vertex_id]]) {
            float2 p = float2((vid & 1) == 0 ? -1.0 : 1.0, (vid & 2) == 0 ? -1.0 : 1.0);
            VOut o;
            o.pos = float4(p, 0.0, 1.0);
            return o;
        }

        fragment float4 fEmpty() {
            return float4(0.0);
        }

        fragment float4 fCoverNoClip(VOut in [[stage_in]], constant float4 &color [[buffer(0)]]) {
            return color;
        }

        fragment float4 fCoverClip(VOut in [[stage_in]], constant float4 &color [[buffer(0)]],
                                   texture2d<float, access::read> mask [[texture(0)]]) {
            uint w = mask.get_width();
            uint h = mask.get_height();
            uint x = min(uint(max(in.pos.x, 0.0)), w - 1);
            uint y = min(uint(max(in.pos.y, 0.0)), h - 1);
            float m = mask.read(uint2(x, y)).r;
            return color * m;
        }
        """
        guard let library = try? device.makeLibrary(source: source, options: nil) else { return nil }
        guard let vPath = library.makeFunction(name: "vPath"),
              let vFull = library.makeFunction(name: "vFull"),
              let fEmpty = library.makeFunction(name: "fEmpty"),
              let fNoClip = library.makeFunction(name: "fCoverNoClip"),
              let fClip = library.makeFunction(name: "fCoverClip")
        else { return nil }

        func pipeline(
            vertex: MTLFunction, fragment: MTLFunction, stencil: MTLStencilDescriptor?,
            blend: Bool, colorWrite: MTLColorWriteMask
        ) -> MPipeline? {
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = vertex
            desc.fragmentFunction = fragment
            let ca = desc.colorAttachments[0]!
            ca.pixelFormat = .bgra8Unorm
            ca.writeMask = colorWrite
            if blend {
                ca.isBlendingEnabled = true
                ca.rgbBlendOperation = .add
                ca.alphaBlendOperation = .add
                ca.sourceRGBBlendFactor = .one
                ca.destinationRGBBlendFactor = .oneMinusSourceAlpha
                ca.sourceAlphaBlendFactor = .one
                ca.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            }
            desc.stencilAttachmentPixelFormat = .stencil8
            desc.rasterSampleCount = 4
            guard let state = try? device.makeRenderPipelineState(descriptor: desc) else { return nil }
            let dd = MTLDepthStencilDescriptor()
            dd.depthCompareFunction = .always
            dd.isDepthWriteEnabled = false
            if let s = stencil {
                dd.frontFaceStencil = s
                dd.backFaceStencil = s
            }
            guard let ds = device.makeDepthStencilState(descriptor: dd) else { return nil }
            return MPipeline(state: state, depth: ds)
        }

        func stencilDesc(
            compare: MTLCompareFunction, pass: MTLStencilOperation,
            readMask: UInt32 = 0xFF, writeMask: UInt32 = 0xFF
        ) -> MTLStencilDescriptor {
            let s = MTLStencilDescriptor()
            s.stencilCompareFunction = compare
            s.stencilFailureOperation = .keep
            s.depthFailureOperation = .keep
            s.depthStencilPassOperation = pass
            s.readMask = readMask
            s.writeMask = writeMask
            return s
        }

        guard
            let inc = pipeline(
                vertex: vPath, fragment: fEmpty,
                stencil: stencilDesc(compare: .always, pass: .incrementWrap),
                blend: false, colorWrite: MTLColorWriteMask(rawValue: 0)),
            let dec = pipeline(
                vertex: vPath, fragment: fEmpty,
                stencil: stencilDesc(compare: .always, pass: .decrementWrap),
                blend: false, colorWrite: MTLColorWriteMask(rawValue: 0)),
            let rep = pipeline(
                vertex: vPath, fragment: fEmpty,
                stencil: stencilDesc(compare: .always, pass: .replace),
                blend: false, colorWrite: MTLColorWriteMask(rawValue: 0)),
            let cover = pipeline(
                vertex: vFull, fragment: fNoClip,
                stencil: stencilDesc(compare: .notEqual, pass: .zero),
                blend: true, colorWrite: .all),
            let coverC = pipeline(
                vertex: vFull, fragment: fClip,
                stencil: stencilDesc(compare: .notEqual, pass: .zero),
                blend: true, colorWrite: .all),
            let clr = pipeline(
                vertex: vPath, fragment: fEmpty,
                stencil: stencilDesc(compare: .always, pass: .keep, writeMask: 0),
                blend: false, colorWrite: .all)
        else { return nil }

        self.device = device
        self.queue = queue
        self.stencilInc = inc
        self.stencilDec = dec
        self.stencilReplace = rep
        self.coverNoClip = cover
        self.coverClip = coverC
        self.clearPipe = clr
    }
}

final class MetalSurface {
    let renderer: MetalRenderer
    let pixelWidth: Int
    let pixelHeight: Int
    let viewWidth: Double
    let viewHeight: Double
    let baseScale: Double

    fileprivate let msaaColor: MTLTexture
    fileprivate let stencilTex: MTLTexture
    private var maskPairs: [(msaa: MTLTexture, resolve: MTLTexture)] = []
    private var maskToggle = 0
    let arena: VertexArena
    private var reusableCanvas: MetalCanvas?

    init?(renderer: MetalRenderer, pixelWidth: Int, pixelHeight: Int, viewWidth: Double, viewHeight: Double) {
        guard pixelWidth > 0, pixelHeight > 0 else { return nil }
        self.renderer = renderer
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.viewWidth = viewWidth
        self.viewHeight = viewHeight
        self.baseScale = Double(pixelWidth) / viewWidth
        let dev = renderer.device

        func tex(_ format: MTLPixelFormat, _ w: Int, _ h: Int, samples: Int,
                 usage: MTLTextureUsage) -> MTLTexture? {
            let d = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: format, width: w, height: h, mipmapped: false)
            d.usage = usage
            d.storageMode = .private
            if samples > 1 {
                d.textureType = .type2DMultisample
                d.sampleCount = samples
            }
            return dev.makeTexture(descriptor: d)
        }
        guard
            let msaa = tex(.bgra8Unorm, pixelWidth, pixelHeight, samples: 4, usage: .renderTarget),
            let stencil = tex(.stencil8, pixelWidth, pixelHeight, samples: 4, usage: .renderTarget)
        else { return nil }
        self.msaaColor = msaa
        self.stencilTex = stencil
        self.arena = VertexArena(device: dev)
    }

    private func makeMaskPair() -> (msaa: MTLTexture, resolve: MTLTexture)? {
        let dev = renderer.device
        let md = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: pixelWidth, height: pixelHeight, mipmapped: false)
        md.textureType = .type2DMultisample
        md.usage = .renderTarget
        md.storageMode = .private
        md.sampleCount = 4
        let rd = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: pixelWidth, height: pixelHeight, mipmapped: false)
        rd.usage = [.renderTarget, .shaderRead]
        rd.storageMode = .private
        rd.sampleCount = 1
        guard let m = dev.makeTexture(descriptor: md), let r = dev.makeTexture(descriptor: rd) else { return nil }
        return (m, r)
    }

    fileprivate func maskPair(index: Int) -> (msaa: MTLTexture, resolve: MTLTexture)? {
        while maskPairs.count <= index {
            guard let p = makeMaskPair() else { return nil }
            maskPairs.append(p)
        }
        return maskPairs[index]
    }

    fileprivate func nextMaskIndex() -> Int {
        maskToggle = (maskToggle + 1) & 1
        return maskToggle
    }

    func begin(commandBuffer: MTLCommandBuffer, target: MTLTexture) -> (CGCanvas, MetalCanvas) {
        arena.beginFrame()
        let m: MetalCanvas
        if let c = reusableCanvas {
            c.reset(commandBuffer: commandBuffer, target: target)
            m = c
        } else {
            m = MetalCanvas(surface: self, commandBuffer: commandBuffer, target: target)
            reusableCanvas = m
        }
        return (CGCanvas(m), m)
    }
}

final class MetalCanvas {
    private let surface: MetalSurface
    private let renderer: MetalRenderer
    private var commandBuffer: MTLCommandBuffer
    private var target: MTLTexture
    private var wPx: Double
    private var hPx: Double
    private var encoder: MTLRenderCommandEncoder

    private var transform: MAffine
    private var transformStack: [MAffine] = []
    private var clipMask: MTLTexture?
    private var clipStack: [MTLTexture?] = []

    private var path: [MPathElem] = []
    private var pathEmpty = true
    private var curX = 0.0
    private var curY = 0.0
    private var startX = 0.0
    private var startY = 0.0

    private var fillPos: [Float] = []
    private var fillNeg: [Float] = []
    private var strokeVerts: [Float] = []
    private var poly: [Double] = []

    private let flattenTol = 0.12

    fileprivate init(surface: MetalSurface, commandBuffer: MTLCommandBuffer, target: MTLTexture) {
        self.surface = surface
        self.renderer = surface.renderer
        self.commandBuffer = commandBuffer
        self.target = target
        self.wPx = Double(target.width)
        self.hPx = Double(target.height)
        self.transform = MAffine(a: surface.baseScale, b: 0, c: 0, d: surface.baseScale, tx: 0, ty: 0)
        self.encoder = commandBuffer.makeRenderCommandEncoder(descriptor: Self.passDescriptor(
            color: surface.msaaColor, resolve: target, stencil: surface.stencilTex, clear: true))!
        self.encoder.setCullMode(.none)
    }

    fileprivate func reset(commandBuffer: MTLCommandBuffer, target: MTLTexture) {
        self.commandBuffer = commandBuffer
        self.target = target
        wPx = Double(target.width)
        hPx = Double(target.height)
        let s = surface.baseScale
        transform = MAffine(a: s, b: 0, c: 0, d: s, tx: 0, ty: 0)
        transformStack.removeAll(keepingCapacity: true)
        clipStack.removeAll(keepingCapacity: true)
        clipMask = nil
        path.removeAll(keepingCapacity: true)
        pathEmpty = true
        curX = 0; curY = 0; startX = 0; startY = 0
        fillPos.removeAll(keepingCapacity: true)
        fillNeg.removeAll(keepingCapacity: true)
        strokeVerts.removeAll(keepingCapacity: true)
        poly.removeAll(keepingCapacity: true)
        encoder = commandBuffer.makeRenderCommandEncoder(descriptor: Self.passDescriptor(
            color: surface.msaaColor, resolve: target, stencil: surface.stencilTex, clear: true))!
        encoder.setCullMode(.none)
    }

    private static func passDescriptor(
        color: MTLTexture, resolve: MTLTexture?, stencil: MTLTexture, clear: Bool
    ) -> MTLRenderPassDescriptor {
        let d = MTLRenderPassDescriptor()
        d.colorAttachments[0].texture = color
        d.colorAttachments[0].resolveTexture = resolve
        d.colorAttachments[0].loadAction = clear ? .clear : .load
        d.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        d.colorAttachments[0].storeAction = resolve != nil ? .storeAndMultisampleResolve : .store
        d.stencilAttachment.texture = stencil
        d.stencilAttachment.loadAction = .clear
        d.stencilAttachment.clearStencil = 0
        d.stencilAttachment.storeAction = .dontCare
        return d
    }

    private func restartMain() {
        encoder.endEncoding()
        encoder = commandBuffer.makeRenderCommandEncoder(descriptor: Self.passDescriptor(
            color: surface.msaaColor, resolve: target, stencil: surface.stencilTex, clear: false))!
        encoder.setCullMode(.none)
    }

    func finish() {
        encoder.endEncoding()
    }

    // MARK: State

    func save() {
        transformStack.append(transform)
        clipStack.append(clipMask)
    }

    func restore() {
        if let t = transformStack.popLast() { transform = t }
        if let c = clipStack.popLast() { clipMask = c }
    }

    func translate(_ x: Double, _ y: Double) {
        transform = transform.concat(MAffine(a: 1, b: 0, c: 0, d: 1, tx: x, ty: y))
    }

    func scale(_ x: Double, _ y: Double) {
        transform = transform.concat(MAffine(a: x, b: 0, c: 0, d: y, tx: 0, ty: 0))
    }

    func rotate(_ a: Double) {
        let c = cos(a), s = sin(a)
        transform = transform.concat(MAffine(a: c, b: s, c: -s, d: c, tx: 0, ty: 0))
    }

    func transform(_ a: Double, _ b: Double, _ c: Double, _ d: Double, _ e: Double, _ f: Double) {
        transform = transform.concat(MAffine(a: a, b: b, c: c, d: d, tx: e, ty: f))
    }

    func setTransform(_ a: Double, _ b: Double, _ c: Double, _ d: Double, _ e: Double, _ f: Double) {
        transform = MAffine(a: a, b: b, c: c, d: d, tx: e, ty: f)
    }

    func getTransform() -> CF2 {
        CF2(a: transform.a, b: transform.b, c: transform.c, d: transform.d, e: transform.tx, f: transform.ty)
    }

    // MARK: Path building

    func beginPath() {
        path.removeAll(keepingCapacity: true)
        pathEmpty = true
    }

    @inline(__always) private func setCurrent(_ x: Double, _ y: Double) {
        curX = x
        curY = y
        pathEmpty = false
    }

    func moveTo(_ x: Double, _ y: Double) {
        path.append(MPathElem(kind: 0, x0: x, y0: y))
        startX = x
        startY = y
        setCurrent(x, y)
    }

    func lineTo(_ x: Double, _ y: Double) {
        path.append(MPathElem(kind: 1, x0: x, y0: y))
        setCurrent(x, y)
    }

    func quadraticCurveTo(_ cpx: Double, _ cpy: Double, _ x: Double, _ y: Double) {
        path.append(MPathElem(kind: 2, x0: cpx, y0: cpy, x1: x, y1: y))
        setCurrent(x, y)
    }

    func bezierCurveTo(_ cp1x: Double, _ cp1y: Double, _ cp2x: Double, _ cp2y: Double, _ x: Double, _ y: Double) {
        path.append(MPathElem(kind: 3, x0: cp1x, y0: cp1y, x1: cp2x, y1: cp2y, x2: x, y2: y))
        setCurrent(x, y)
    }

    func closePath() {
        path.append(MPathElem(kind: 4))
        curX = startX
        curY = startY
    }

    // Mirrors CGCanvas.addArc but records cubic segments in the Metal path.
    func addArc(cx: Double, cy: Double, rx: Double, ry: Double, rotation: Double, start: Double, end: Double, anticlockwise: Bool) {
        let tau = 2 * Double.pi
        var sweep = end - start
        if !anticlockwise {
            if sweep >= tau { sweep = tau } else {
                sweep = sweep.truncatingRemainder(dividingBy: tau)
                if sweep < 0 { sweep += tau }
            }
        } else {
            if sweep <= -tau { sweep = -tau } else {
                sweep = sweep.truncatingRemainder(dividingBy: tau)
                if sweep > 0 { sweep -= tau }
            }
        }
        let cr = cos(rotation), sr = sin(rotation)
        func pt(_ t: Double) -> (Double, Double) {
            let c = cos(t), s = sin(t)
            return (cx + rx * c * cr - ry * s * sr, cy + rx * c * sr + ry * s * cr)
        }
        func der(_ t: Double) -> (Double, Double) {
            let c = cos(t), s = sin(t)
            return (-rx * s * cr - ry * c * sr, -rx * s * sr + ry * c * cr)
        }
        let p0 = pt(start)
        if !pathEmpty {
            if abs(curX - p0.0) > 1e-9 || abs(curY - p0.1) > 1e-9 {
                lineTo(p0.0, p0.1)
            }
        } else {
            moveTo(p0.0, p0.1)
        }
        if abs(sweep) < 1e-12 { return }
        let segments = max(1, Int(ceil(abs(sweep) / (Double.pi / 2))))
        let dt = sweep / Double(segments)
        let h = 4.0 / 3.0 * tan(dt / 4)
        var a0 = start
        for _ in 0..<segments {
            let a1 = a0 + dt
            let q0 = pt(a0), q1 = pt(a1)
            let d0 = der(a0), d1 = der(a1)
            let c1x = q0.0 + d0.0 * h, c1y = q0.1 + d0.1 * h
            let c2x = q1.0 - d1.0 * h, c2y = q1.1 - d1.1 * h
            bezierCurveTo(c1x, c1y, c2x, c2y, q1.0, q1.1)
            a0 = a1
        }
    }

    // MARK: Flattening

    @inline(__always) private func emitVertex(_ x: Double, _ y: Double, _ out: inout [Float]) {
        out.append(Float(2 * x / wPx - 1))
        out.append(Float(1 - 2 * y / hPx))
    }

    @inline(__always) private func emitTri(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double,
                                          _ x2: Double, _ y2: Double, _ out: inout [Float]) {
        emitVertex(x0, y0, &out)
        emitVertex(x1, y1, &out)
        emitVertex(x2, y2, &out)
    }

    private func finalizePolygon() {
        let n = poly.count / 2
        if n >= 3 {
            let x0 = poly[0], y0 = poly[1]
            var i = 1
            while i < n - 1 {
                let x1 = poly[i * 2], y1 = poly[i * 2 + 1]
                let x2 = poly[(i + 1) * 2], y2 = poly[(i + 1) * 2 + 1]
                let cross = (x1 - x0) * (y2 - y0) - (y1 - y0) * (x2 - x0)
                if cross > 1e-9 {
                    emitTri(x0, y0, x1, y1, x2, y2, &fillPos)
                } else if cross < -1e-9 {
                    emitTri(x0, y0, x1, y1, x2, y2, &fillNeg)
                }
                i += 1
            }
        }
        poly.removeAll(keepingCapacity: true)
    }

    private func flattenFill() {
        fillPos.removeAll(keepingCapacity: true)
        fillNeg.removeAll(keepingCapacity: true)
        poly.removeAll(keepingCapacity: true)
        let m = transform
        let tol = flattenTol
        var cx = 0.0, cy = 0.0
        var sx = 0.0, sy = 0.0
        func appendQuad(_ c: (Double, Double), _ p: (Double, Double), _ p0: (Double, Double)) {
            let dd = hypot(p0.0 - 2 * c.0 + p.0, p0.1 - 2 * c.1 + p.1) * 0.25
            var n = Int(ceil(sqrt(dd / tol)))
            if n < 1 { n = 1 }
            if n > 96 { n = 96 }
            let inv = 1.0 / Double(n)
            var i = 1
            while i <= n {
                let t = Double(i) * inv
                let w0 = (1 - t) * (1 - t), w1 = 2 * t * (1 - t), w2 = t * t
                poly.append(w0 * p0.0 + w1 * c.0 + w2 * p.0)
                poly.append(w0 * p0.1 + w1 * c.1 + w2 * p.1)
                i += 1
            }
        }
        func appendCubic(_ c1: (Double, Double), _ c2: (Double, Double), _ p: (Double, Double), _ p0: (Double, Double)) {
            let d2a = hypot(p0.0 - 2 * c1.0 + c2.0, p0.1 - 2 * c1.1 + c2.1)
            let d2b = hypot(c1.0 - 2 * c2.0 + p.0, c1.1 - 2 * c2.1 + p.1)
            var n = Int(ceil(sqrt(max(d2a, d2b) / tol)))
            if n < 1 { n = 1 }
            if n > 128 { n = 128 }
            let inv = 1.0 / Double(n)
            var i = 1
            while i <= n {
                let t = Double(i) * inv
                let mt = 1 - t
                let b0 = mt * mt * mt
                let b1 = 3 * mt * mt * t
                let b2 = 3 * mt * t * t
                let b3 = t * t * t
                poly.append(b0 * p0.0 + b1 * c1.0 + b2 * c2.0 + b3 * p.0)
                poly.append(b0 * p0.1 + b1 * c1.1 + b2 * c2.1 + b3 * p.1)
                i += 1
            }
        }
        for e in path {
            switch e.kind {
            case 0:
                finalizePolygon()
                let p = m.apply(e.x0, e.y0)
                poly.append(p.0); poly.append(p.1)
                cx = p.0; cy = p.1; sx = p.0; sy = p.1
            case 1:
                let p = m.apply(e.x0, e.y0)
                poly.append(p.0); poly.append(p.1)
                cx = p.0; cy = p.1
            case 2:
                let c = m.apply(e.x0, e.y0)
                let p = m.apply(e.x1, e.y1)
                appendQuad(c, p, (cx, cy))
                cx = p.0; cy = p.1
            case 3:
                let c1 = m.apply(e.x0, e.y0)
                let c2 = m.apply(e.x1, e.y1)
                let p = m.apply(e.x2, e.y2)
                appendCubic(c1, c2, p, (cx, cy))
                cx = p.0; cy = p.1
            default:
                cx = sx; cy = sy
            }
        }
        finalizePolygon()
    }

    // MARK: Stroke tessellation

    private func addCircle(_ x: Double, _ y: Double, _ r: Double) {
        if r <= 0 { return }
        let tol = flattenTol
        let ratio = max(-1.0, min(1.0, 1 - tol / r))
        var n = Int(ceil(Double.pi / acos(ratio)))
        if n < 8 { n = 8 }
        if n > 48 { n = 48 }
        let step = 2 * Double.pi / Double(n)
        var px = x + r, py = y
        var i = 1
        while i <= n {
            let a = Double(i) * step
            let nx = x + cos(a) * r
            let ny = y + sin(a) * r
            emitTri(x, y, px, py, nx, ny, &strokeVerts)
            px = nx; py = ny
            i += 1
        }
    }

    private func finalizeStroke(_ closed: Bool, _ half: Double, _ cap: CanvasLineCap, _ join: CanvasLineJoin) {
        let n = poly.count / 2
        if n == 0 { return }
        if n == 1 {
            if cap == .round { addCircle(poly[0], poly[1], half) }
            poly.removeAll(keepingCapacity: true)
            return
        }
        let segs = closed ? n : n - 1
        var i = 0
        while i < segs {
            let j = (i + 1) % n
            var x0 = poly[i * 2], y0 = poly[i * 2 + 1]
            var x1 = poly[j * 2], y1 = poly[j * 2 + 1]
            if !closed {
                if i == 0 && cap == .square {
                    let dx = x1 - x0, dy = y1 - y0
                    let len = hypot(dx, dy)
                    if len > 1e-9 { x0 -= dx / len * half; y0 -= dy / len * half }
                }
                if i == segs - 1 && cap == .square {
                    let dx = x1 - x0, dy = y1 - y0
                    let len = hypot(dx, dy)
                    if len > 1e-9 { x1 += dx / len * half; y1 += dy / len * half }
                }
            }
            let dx = x1 - x0, dy = y1 - y0
            let len = hypot(dx, dy)
            if len > 1e-9 {
                let nx = -dy / len * half, ny = dx / len * half
                let ax = x0 + nx, ay = y0 + ny
                let bx = x0 - nx, by = y0 - ny
                let cx = x1 + nx, cy = y1 + ny
                let dx2 = x1 - nx, dy2 = y1 - ny
                emitTri(ax, ay, bx, by, cx, cy, &strokeVerts)
                emitTri(bx, by, dx2, dy2, cx, cy, &strokeVerts)
            }
            i += 1
        }
        if join == .round {
            var k = 0
            while k < n {
                addCircle(poly[k * 2], poly[k * 2 + 1], half)
                k += 1
            }
        }
        if !closed && cap == .round {
            addCircle(poly[0], poly[1], half)
            addCircle(poly[(n - 1) * 2], poly[(n - 1) * 2 + 1], half)
        }
        poly.removeAll(keepingCapacity: true)
    }

    private func flattenStroke(width: Double, cap: CanvasLineCap, join: CanvasLineJoin) {
        strokeVerts.removeAll(keepingCapacity: true)
        poly.removeAll(keepingCapacity: true)
        let half = max(0.0, width * transform.scaleEstimate * 0.5)
        if half <= 0 { return }
        let m = transform
        let tol = flattenTol
        var cx = 0.0, cy = 0.0
        var sx = 0.0, sy = 0.0
        func appendQuad(_ c: (Double, Double), _ p: (Double, Double), _ p0: (Double, Double)) {
            let dd = hypot(p0.0 - 2 * c.0 + p.0, p0.1 - 2 * c.1 + p.1) * 0.25
            var n = Int(ceil(sqrt(dd / tol)))
            if n < 1 { n = 1 }
            if n > 96 { n = 96 }
            let inv = 1.0 / Double(n)
            var i = 1
            while i <= n {
                let t = Double(i) * inv
                let w0 = (1 - t) * (1 - t), w1 = 2 * t * (1 - t), w2 = t * t
                poly.append(w0 * p0.0 + w1 * c.0 + w2 * p.0)
                poly.append(w0 * p0.1 + w1 * c.1 + w2 * p.1)
                i += 1
            }
        }
        func appendCubic(_ c1: (Double, Double), _ c2: (Double, Double), _ p: (Double, Double), _ p0: (Double, Double)) {
            let d2a = hypot(p0.0 - 2 * c1.0 + c2.0, p0.1 - 2 * c1.1 + c2.1)
            let d2b = hypot(c1.0 - 2 * c2.0 + p.0, c1.1 - 2 * c2.1 + p.1)
            var n = Int(ceil(sqrt(max(d2a, d2b) / tol)))
            if n < 1 { n = 1 }
            if n > 128 { n = 128 }
            let inv = 1.0 / Double(n)
            var i = 1
            while i <= n {
                let t = Double(i) * inv
                let mt = 1 - t
                let b0 = mt * mt * mt
                let b1 = 3 * mt * mt * t
                let b2 = 3 * mt * t * t
                let b3 = t * t * t
                poly.append(b0 * p0.0 + b1 * c1.0 + b2 * c2.0 + b3 * p.0)
                poly.append(b0 * p0.1 + b1 * c1.1 + b2 * c2.1 + b3 * p.1)
                i += 1
            }
        }
        for e in path {
            switch e.kind {
            case 0:
                finalizeStroke(false, half, cap, join)
                let p = m.apply(e.x0, e.y0)
                poly.append(p.0); poly.append(p.1)
                cx = p.0; cy = p.1; sx = p.0; sy = p.1
            case 1:
                let p = m.apply(e.x0, e.y0)
                poly.append(p.0); poly.append(p.1)
                cx = p.0; cy = p.1
            case 2:
                let c = m.apply(e.x0, e.y0)
                let p = m.apply(e.x1, e.y1)
                appendQuad(c, p, (cx, cy))
                cx = p.0; cy = p.1
            case 3:
                let c1 = m.apply(e.x0, e.y0)
                let c2 = m.apply(e.x1, e.y1)
                let p = m.apply(e.x2, e.y2)
                appendCubic(c1, c2, p, (cx, cy))
                cx = p.0; cy = p.1
            default:
                let n = poly.count / 2
                if n > 1 {
                    let lx = poly[(n - 1) * 2], ly = poly[(n - 1) * 2 + 1]
                    if abs(lx - sx) > 1e-9 || abs(ly - sy) > 1e-9 {
                        poly.append(sx); poly.append(sy)
                    }
                }
                finalizeStroke(true, half, cap, join)
                cx = sx; cy = sy
            }
        }
        finalizeStroke(false, half, cap, join)
    }

    // MARK: Encoding

    private func coverColor(_ c: CanvasColor, _ alpha: Double) -> SIMD4<Float> {
        let a = Float(max(0.0, min(1.0, c.a * alpha)))
        return SIMD4<Float>(Float(c.r) * a, Float(c.g) * a, Float(c.b) * a, a)
    }

    private func encodeStencilPass(_ pos: [Float], _ neg: [Float], encoder enc: MTLRenderCommandEncoder) {
        if !pos.isEmpty, let (buf, off) = surface.arena.append(pos) {
            enc.setRenderPipelineState(renderer.stencilInc.state)
            enc.setDepthStencilState(renderer.stencilInc.depth)
            enc.setVertexBuffer(buf, offset: off, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: pos.count / 2)
        }
        if !neg.isEmpty, let (buf, off) = surface.arena.append(neg) {
            enc.setRenderPipelineState(renderer.stencilDec.state)
            enc.setDepthStencilState(renderer.stencilDec.depth)
            enc.setVertexBuffer(buf, offset: off, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: neg.count / 2)
        }
    }

    private func encodeCover(_ color: SIMD4<Float>, clip: MTLTexture?, encoder enc: MTLRenderCommandEncoder) {
        let p = clip != nil ? renderer.coverClip : renderer.coverNoClip
        enc.setRenderPipelineState(p.state)
        enc.setDepthStencilState(p.depth)
        var c = color
        enc.setFragmentBytes(&c, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
        enc.setStencilReferenceValue(0)
        if let m = clip { enc.setFragmentTexture(m, index: 0) }
        enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    }

    private func encodeFill(_ pos: [Float], _ neg: [Float], color: SIMD4<Float>) {
        if pos.isEmpty && neg.isEmpty { return }
        encodeStencilPass(pos, neg, encoder: encoder)
        encodeCover(color, clip: clipMask, encoder: encoder)
    }

    func fill(color: CanvasColor, alpha: Double) {
        flattenFill()
        if fillPos.isEmpty && fillNeg.isEmpty { return }
        encodeFill(fillPos, fillNeg, color: coverColor(color, alpha))
    }

    func stroke(color: CanvasColor, alpha: Double, width: Double, cap: CanvasLineCap, join: CanvasLineJoin) {
        flattenStroke(width: width, cap: cap, join: join)
        if strokeVerts.isEmpty { return }
        guard let (buf, off) = surface.arena.append(strokeVerts) else { return }
        encoder.setRenderPipelineState(renderer.stencilReplace.state)
        encoder.setDepthStencilState(renderer.stencilReplace.depth)
        encoder.setStencilReferenceValue(1)
        encoder.setVertexBuffer(buf, offset: off, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: strokeVerts.count / 2)
        encodeCover(coverColor(color, alpha), clip: clipMask, encoder: encoder)
    }

    func clip() {
        flattenFill()
        let idx = surface.nextMaskIndex()
        guard let pair = surface.maskPair(index: idx) else { return }
        encoder.endEncoding()
        let d = MTLRenderPassDescriptor()
        d.colorAttachments[0].texture = pair.msaa
        d.colorAttachments[0].resolveTexture = pair.resolve
        d.colorAttachments[0].loadAction = .clear
        d.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        d.colorAttachments[0].storeAction = .multisampleResolve
        d.stencilAttachment.texture = surface.stencilTex
        d.stencilAttachment.loadAction = .clear
        d.stencilAttachment.clearStencil = 0
        d.stencilAttachment.storeAction = .dontCare
        let mEnc = commandBuffer.makeRenderCommandEncoder(descriptor: d)!
        mEnc.setCullMode(.none)
        encodeStencilPass(fillPos, fillNeg, encoder: mEnc)
        encodeCover(SIMD4<Float>(1, 1, 1, 1), clip: clipMask, encoder: mEnc)
        mEnc.endEncoding()
        clipMask = pair.resolve
        encoder = commandBuffer.makeRenderCommandEncoder(descriptor: Self.passDescriptor(
            color: surface.msaaColor, resolve: target, stencil: surface.stencilTex, clear: false))!
        encoder.setCullMode(.none)
    }

    func clearRect(_ x: Double, _ y: Double, _ w: Double, _ h: Double) {
        if x <= 0 && y <= 0 && x + w >= surface.viewWidth && y + h >= surface.viewHeight {
            return
        }
        let m = transform
        let p0 = m.apply(x, y)
        let p1 = m.apply(x + w, y)
        let p2 = m.apply(x + w, y + h)
        let p3 = m.apply(x, y + h)
        var v: [Float] = []
        v.reserveCapacity(12)
        emitVertex(p0.0, p0.1, &v)
        emitVertex(p1.0, p1.1, &v)
        emitVertex(p2.0, p2.1, &v)
        emitVertex(p0.0, p0.1, &v)
        emitVertex(p2.0, p2.1, &v)
        emitVertex(p3.0, p3.1, &v)
        guard let (buf, off) = surface.arena.append(v) else { return }
        encoder.setRenderPipelineState(renderer.clearPipe.state)
        encoder.setDepthStencilState(renderer.clearPipe.depth)
        encoder.setVertexBuffer(buf, offset: off, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
    }
}
