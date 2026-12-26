import Foundation
import Metal

// GPU compute port of the silhouette field pipeline (mergeBlobs, leg blur,
// combine, ear/tail pass and box blurs). Grids are tiny (a few thousand cells),
// so the whole pass is a handful of dispatches on shared buffers with a single
// synchronous wait and a small float->double copy back for contour extraction.

private struct GpuMergeCall {
    var p0: SIMD4<Float>
    var p1: SIMD4<Float>
    var p2: SIMD4<Float>
    var p3: SIMD4<Float>
    var box: SIMD4<Int32>
    var ids: SIMD4<Int32>
}

private struct GpuMergeParams {
    var dims: SIMD4<Int32>   // cols, rows, cap, ringStep
    var geo: SIMD4<Float>    // originX, originY, spacing, fillValue
}

private struct GpuBlurLegArgs {
    var dims: SIMD4<Int32>   // cols, rows, cap, 0
    var b0: SIMD4<Int32>
    var b1: SIMD4<Int32>
    var b2: SIMD4<Int32>
    var b3: SIMD4<Int32>
}

private struct GpuBlur1Args {
    var dims: SIMD4<Int32>   // cols, rows, 0, 0
}

private struct GpuCombineArgs {
    var dims: SIMD4<Int32>   // cols, rows, cap, filledMask
    var extra: SIMD4<Float>  // aRadius, earMelt, 0, 0
}

private struct GpuEarsTailArgs {
    var dims: SIMD4<Int32>   // cols, rows, cap, 0
    var geo: SIMD4<Float>    // originX, originY, spacing, 0
    var earL: SIMD4<Float>   // x, y, 0, 0
    var earR: SIMD4<Float>   // x, y, 0, 0
}

final class MetalCompute {
    static let shared: MetalCompute? = MetalCompute()

    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let mergePipe: MTLComputePipelineState
    private let blurLegHPipe: MTLComputePipelineState
    private let blurLegVPipe: MTLComputePipelineState
    private let blurH1Pipe: MTLComputePipelineState
    private let blurV1Pipe: MTLComputePipelineState
    private let combinePipe: MTLComputePipelineState
    private let earsTailPipe: MTLComputePipelineState

    private var gridBuf: MTLBuffer?
    private var xBuf: MTLBuffer?
    private var eBuf: MTLBuffer?
    private var blurTmp: MTLBuffer?
    private var callBuf: MTLBuffer?
    private var szBuf: MTLBuffer?
    private var ringBuf: MTLBuffer?
    private var capacity = 0
    private var callCapacity = 0
    private var szCapacity = 0

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue()
        else { return nil }
        let source = """
        #include <metal_stdlib>
        using namespace metal;

        struct MergeCall {
            float4 p0; // r, ia, w0, b
            float4 p1; // qA, i, i6, e7
            float4 p2; // s, u0, m0, margin
            float4 p3; // shrink, 0, 0, 0
            int4 box;  // c, h, p, t
            int4 ids;  // i0, i1, ringStep, 0
        };
        struct MergeParams {
            int4 dims; // cols, rows, cap, ringStep
            float4 geo; // originX, originY, spacing, fillValue
        };
        struct BlurLegArgs {
            int4 dims; // cols, rows, cap, 0
            int4 b0;
            int4 b1;
            int4 b2;
            int4 b3;
        };
        struct Blur1Args {
            int4 dims; // cols, rows, 0, 0
        };
        struct CombineArgs {
            int4 dims;  // cols, rows, cap, filledMask
            float4 extra; // aRadius, earMelt, 0, 0
        };
        struct EarsTailArgs {
            int4 dims;  // cols, rows, cap, 0
            float4 geo; // originX, originY, spacing, 0
            float4 earL;
            float4 earR;
        };

        static inline float hOrig(float i, float other, float radius) {
            float s = radius - fabs(i - other);
            float m = i < other ? i : other;
            return m - (s > 0.0f ? (s * s) / radius / 4.0f : 0.0f);
        }

        static inline float swAt(constant float* sz, int4 ids, float shrink, int d) {
            return max(sz[ids.x * 48 + d], sz[ids.y * 48 + d]) - shrink;
        }

        kernel void kMerge(
            device float* grids [[buffer(0)]],
            constant MergeCall* calls [[buffer(1)]],
            constant int2* ranges [[buffer(2)]],
            constant float* sz [[buffer(3)]],
            constant float* ring [[buffer(4)]],
            constant MergeParams& a [[buffer(5)]],
            uint3 gid [[thread_position_in_grid]]
        ) {
            int cols = a.dims.x, rows = a.dims.y, cap = a.dims.z;
            int layer = int(gid.z);
            if (int(gid.x) >= cols || int(gid.y) >= rows || layer >= 9) return;
            int col = int(gid.x), row = int(gid.y);
            int idx = row * cols + col;
            float v = a.geo.x + float(col) * a.geo.z;
            float u = a.geo.y + float(row) * a.geo.z;
            float uA = a.geo.w;
            int2 range = ranges[layer];
            int k = range.x;
            int kEnd = range.x + range.y;
            for (; k < kEnd; ++k) {
                MergeCall c = calls[k];
                if (col < c.box.x || col > c.box.y || row < c.box.z || row > c.box.w) continue;
                if (uA < -7.0f) continue;
                float margin = c.p2.w;
                float aa = c.p2.z + min(uA + margin, 7.0f);
                float dv = v - c.p2.x;
                float du = u - c.p2.y;
                if (aa < 0.0f || dv * dv + du * du > aa * aa) continue;
                float n = (v + u) * 0.7071067811865476f;
                float o = (u - v) * 0.7071067811865476f;
                float hh = v - c.p0.x;
                int aA = 0;
                float ma = n - c.p0.y;
                if (ma > hh) { hh = ma; aA = 6; }
                ma = u - c.p0.z;
                if (ma > hh) { hh = ma; aA = 12; }
                ma = o - c.p0.w;
                if (ma > hh) { hh = ma; aA = 18; }
                ma = -v - c.p1.x;
                if (ma > hh) { hh = ma; aA = 24; }
                ma = -n - c.p1.y;
                if (ma > hh) { hh = ma; aA = 30; }
                ma = -u - c.p1.z;
                if (ma > hh) { hh = ma; aA = 36; }
                ma = -o - c.p1.w;
                if (ma > hh) { hh = ma; aA = 42; }
                if (hh > uA + margin || hh > 7.0f) continue;
                int step = c.ids.z;
                float shrink = c.p3.x;
                int x = aA + step;
                if (x == 48) x = 0;
                float gA = v * ring[x] + u * ring[48 + x] - swAt(sz, c.ids, shrink, x);
                int x2 = aA != 0 ? aA - step : 48 - step;
                float tA = v * ring[x2] + u * ring[48 + x2] - swAt(sz, c.ids, shrink, x2);
                if (gA > hh) {
                    do {
                        tA = hh;
                        hh = gA;
                        aA = (aA + step == 48) ? 0 : aA + step;
                        x = (aA + step == 48) ? 0 : aA + step;
                        gA = v * ring[x] + u * ring[48 + x] - swAt(sz, c.ids, shrink, x);
                    } while (gA > hh);
                } else {
                    while (tA > hh) {
                        gA = hh;
                        hh = tA;
                        aA = aA != 0 ? aA - step : 48 - step;
                        x2 = aA != 0 ? aA - step : 48 - step;
                        tA = v * ring[x2] + u * ring[48 + x2] - swAt(sz, c.ids, shrink, x2);
                    }
                }
                float na = 2.0f * hh - tA - gA;
                if (na > 1e-6f) {
                    hh += (gA - tA) * (gA - tA) / (8.0f * na);
                }
                if (margin != 0.0f) {
                    float cq = max(margin - fabs(hh - uA), 0.0f) / margin;
                    uA = min(hh, uA) - (cq * cq * margin) / 4.0f;
                } else if (hh < uA) {
                    uA = hh;
                }
            }
            grids[layer * cap + idx] = uA;
        }

        static inline int4 legBox(BlurLegArgs a, int z) {
            if (z == 0) return a.b0;
            if (z == 1) return a.b1;
            if (z == 2) return a.b2;
            return a.b3;
        }

        kernel void kBlurLegH(
            device const float* grid [[buffer(0)]],
            device float* tmp [[buffer(1)]],
            constant BlurLegArgs& a [[buffer(2)]],
            uint3 gid [[thread_position_in_grid]]
        ) {
            int cols = a.dims.x, rows = a.dims.y, cap = a.dims.z;
            int z = int(gid.z);
            if (int(gid.x) >= cols || int(gid.y) >= rows || z >= 4) return;
            int4 box = legBox(a, z);
            int x = int(gid.x), y = int(gid.y);
            if (x < box.x || x > box.z || y < box.y || y > box.w) return;
            int layer = z + 1;
            int idx = y * cols + x;
            float v = grid[layer * cap + idx];
            if (x > box.x && x < box.z) {
                v = (grid[layer * cap + idx - 1] + 2.0f * v + grid[layer * cap + idx + 1]) * 0.25f;
            }
            tmp[z * cap + idx] = v;
        }

        kernel void kBlurLegV(
            device float* grid [[buffer(0)]],
            device const float* tmp [[buffer(1)]],
            constant BlurLegArgs& a [[buffer(2)]],
            uint3 gid [[thread_position_in_grid]]
        ) {
            int cols = a.dims.x, rows = a.dims.y, cap = a.dims.z;
            int z = int(gid.z);
            if (int(gid.x) >= cols || int(gid.y) >= rows || z >= 4) return;
            int4 box = legBox(a, z);
            int x = int(gid.x), y = int(gid.y);
            if (x < box.x || x > box.z || y <= box.y || y >= box.w) return;
            int layer = z + 1;
            int idx = y * cols + x;
            int tIdx = z * cap + idx;
            grid[layer * cap + idx] = (tmp[tIdx - cols] + 2.0f * tmp[tIdx] + tmp[tIdx + cols]) * 0.25f;
        }

        kernel void kBlurH1(
            device const float* src [[buffer(0)]],
            device float* dst [[buffer(1)]],
            constant Blur1Args& a [[buffer(2)]],
            uint2 gid [[thread_position_in_grid]]
        ) {
            int cols = a.dims.x, rows = a.dims.y;
            int x = int(gid.x), y = int(gid.y);
            if (x >= cols || y >= rows) return;
            int idx = y * cols + x;
            float v = src[idx];
            if (x > 0 && x < cols - 1) {
                v = (src[idx - 1] + 2.0f * v + src[idx + 1]) * 0.25f;
            }
            dst[idx] = v;
        }

        kernel void kBlurV1(
            device const float* src [[buffer(0)]],
            device float* dst [[buffer(1)]],
            constant Blur1Args& a [[buffer(2)]],
            uint2 gid [[thread_position_in_grid]]
        ) {
            int cols = a.dims.x, rows = a.dims.y;
            int x = int(gid.x), y = int(gid.y);
            if (x >= cols || y >= rows) return;
            if (y == 0 || y == rows - 1) return;
            int idx = y * cols + x;
            dst[idx] = (src[idx - cols] + 2.0f * src[idx] + src[idx + cols]) * 0.25f;
        }

        kernel void kCombine(
            device const float* grids [[buffer(0)]],
            device float* xBuf [[buffer(1)]],
            device float* eBuf [[buffer(2)]],
            constant CombineArgs& a [[buffer(3)]],
            uint2 gid [[thread_position_in_grid]]
        ) {
            int cols = a.dims.x, rows = a.dims.y, cap = a.dims.z, mask = a.dims.w;
            int x = int(gid.x), y = int(gid.y);
            if (x >= cols || y >= rows) return;
            int idx = y * cols + x;
            float base = grids[idx];
            float skull = grids[6 * cap + idx];
            float best = hOrig(base, skull, 4.0f);
            float u;
            if (mask & 1) { u = hOrig(base, grids[1 * cap + idx], a.extra.x); if (u < best) best = u; }
            if (mask & 2) { u = hOrig(base, grids[2 * cap + idx], a.extra.x); if (u < best) best = u; }
            if (mask & 4) { u = hOrig(base, grids[3 * cap + idx], a.extra.x); if (u < best) best = u; }
            if (mask & 8) { u = hOrig(base, grids[4 * cap + idx], a.extra.x); if (u < best) best = u; }
            float earL = grids[7 * cap + idx];
            float earR = grids[8 * cap + idx];
            float v = min(best, hOrig(skull, min(earL, earR), a.extra.y));
            xBuf[idx] = v;
            eBuf[idx] = v;
        }

        kernel void kEarsTail(
            device const float* grids [[buffer(0)]],
            device float* xBuf [[buffer(1)]],
            constant float* eBuf [[buffer(2)]],
            constant EarsTailArgs& a [[buffer(3)]],
            uint2 gid [[thread_position_in_grid]]
        ) {
            int cols = a.dims.x, rows = a.dims.y, cap = a.dims.z;
            int x = int(gid.x), y = int(gid.y);
            if (x >= cols || y >= rows) return;
            int idx = y * cols + x;
            float sx = a.geo.x + float(x) * a.geo.z;
            float sy = a.geo.y + float(y) * a.geo.z;
            float mx = sx - a.earL.x, my = sy - a.earL.y;
            float dx = sx - a.earR.x, dy = sy - a.earR.y;
            float m = mx * mx + my * my;
            float d = dx * dx + dy * dy;
            float u = m < d ? m : d;
            float v = xBuf[idx];
            if (u < 144.0f) {
                float t = clamp((sqrt(u) - 4.0f) / 8.0f, 0.0f, 1.0f);
                float sm = t * t * (3.0f - 2.0f * t);
                v = eBuf[idx] + (v - eBuf[idx]) * sm;
            }
            v = hOrig(v, grids[5 * cap + idx], 5.0f);
            xBuf[idx] = v;
        }
        """
        guard let library = try? device.makeLibrary(source: source, options: nil) else { return nil }
        func pipe(_ name: String) -> MTLComputePipelineState? {
            guard let fn = library.makeFunction(name: name) else { return nil }
            return try? device.makeComputePipelineState(function: fn)
        }
        guard
            let pMerge = pipe("kMerge"), let pH = pipe("kBlurLegH"), let pV = pipe("kBlurLegV"),
            let pH1 = pipe("kBlurH1"), let pV1 = pipe("kBlurV1"),
            let pCombine = pipe("kCombine"), let pEars = pipe("kEarsTail")
        else { return nil }
        self.device = device
        self.queue = queue
        self.mergePipe = pMerge
        self.blurLegHPipe = pH
        self.blurLegVPipe = pV
        self.blurH1Pipe = pH1
        self.blurV1Pipe = pV1
        self.combinePipe = pCombine
        self.earsTailPipe = pEars

        // Ring cos/sin (same values as CatRig.init, rounded to float).
        let ringLen = 96 * MemoryLayout<Float>.stride
        guard let rb = device.makeBuffer(length: ringLen, options: .storageModeShared) else { return nil }
        let rp = rb.contents().bindMemory(to: Float.self, capacity: 96)
        for i in 0..<48 {
            let a = Double(i) / 48.0 * 2.0 * Double.pi
            rp[i] = Float(cos(a))
            rp[48 + i] = Float(sin(a))
        }
        self.ringBuf = rb
    }

    private func ensureBuffers(cap: Int) -> Bool {
        if cap > capacity {
            let n = max(cap, 8192)
            guard
                let g = device.makeBuffer(length: 9 * n * MemoryLayout<Float>.stride, options: .storageModeShared),
                let x = device.makeBuffer(length: n * MemoryLayout<Float>.stride, options: .storageModeShared),
                let e = device.makeBuffer(length: n * MemoryLayout<Float>.stride, options: .storageModeShared),
                let t = device.makeBuffer(length: 4 * n * MemoryLayout<Float>.stride, options: .storageModeShared)
            else { return false }
            gridBuf = g
            xBuf = x
            eBuf = e
            blurTmp = t
            capacity = n
        }
        return true
    }

    private func ensureCalls(_ count: Int) -> Bool {
        if count > callCapacity {
            let n = max(count, 256)
            guard let b = device.makeBuffer(length: n * MemoryLayout<GpuMergeCall>.stride, options: .storageModeShared) else { return false }
            callBuf = b
            callCapacity = n
        }
        return true
    }

    private func ensureSZ(_ count: Int) -> Bool {
        if count > szCapacity {
            let n = max(count, 150 * 48)
            guard let b = device.makeBuffer(length: n * MemoryLayout<Float>.stride, options: .storageModeShared) else { return false }
            szBuf = b
            szCapacity = n
        }
        return true
    }

    // Returns true when the GPU path ran and wrote rig.grids / rig.xField.
    func buildSilhouette(_ rig: CatRig, _ scale: Double, _ ringStep: Int, _ skel: Skeleton, _ q: Pose) -> Bool {
        rig.prepareGrid(scale)
        let cols = rig.cols, rows = rig.rows
        let total = cols * rows
        let cap = rig.gridCap
        guard total > 0, cap >= total, ensureBuffers(cap: cap) else { return false }
        let szCount = rig.blobCount * 48
        guard ensureSZ(max(szCount, 1)), let ringBuf = ringBuf, let gridBuf = gridBuf,
              let xBuf = xBuf, let eBuf = eBuf, let blurTmp = blurTmp, let szBuf = szBuf
        else { return false }

        // Upload ring supports as floats.
        do {
            let sp = szBuf.contents().bindMemory(to: Float.self, capacity: szCapacity)
            let src = rig.sz.p
            let n = rig.blobCount * 48
            var i = 0
            while i < n {
                sp[i] = Float(src[i])
                i += 1
            }
        }

        // Build per-part merge call lists (same order as buildSilhouette/mergeBlobs).
        var partCalls: [[GpuMergeCall]] = Array(repeating: [], count: 9)
        var filled = [Bool](repeating: false, count: 9)
        for rim in rig.rims where !filled[rim.part] { filled[rim.part] = true }

        let l = CatRig.ringCount
        let aIdx = l / 8
        let spacing = rig.spacing, originX = rig.originX, originY = rig.originY
        let marginConst = rig.gridMargin

        func makeCall(_ i0: Int, _ i1: Int, _ margin: Double, _ shrink: Double) -> GpuMergeCall? {
            let x0 = i0 * l, x1 = i1 * l
            let szP = rig.sz.p
            @inline(__always) func sw(_ d: Int) -> Double {
                max(szP[x0 + d], szP[x1 + d]) - shrink
            }
            let s0 = sw(0), s1 = sw(aIdx), s2 = sw(2 * aIdx), s3 = sw(3 * aIdx)
            let s4 = sw(4 * aIdx), s5 = sw(5 * aIdx), s6 = sw(6 * aIdx), s7 = sw(7 * aIdx)
            let c = Int(max(0, floor((-s4 - marginConst - originX) / spacing)))
            let h = Int(min(Double(cols - 1), ceil((s0 + marginConst - originX) / spacing)))
            let p = Int(max(0, floor((-s6 - marginConst - originY) / spacing)))
            let t = Int(min(Double(rows - 1), ceil((s2 + marginConst - originY) / spacing)))
            if c > h || p > t { return nil }
            let cxP = rig.cx.p, cyP = rig.cy.p, q00P = rig.q00.p, q01P = rig.q01.p, q11P = rig.q11.p
            let s = (cxP[i0] + cxP[i1]) / 2
            let u0 = (cyP[i0] + cyP[i1]) / 2
            let m0 = max(
                sqrt(max(q00P[i0], q11P[i0]) + abs(q01P[i0])),
                sqrt(max(q00P[i1], q11P[i1]) + abs(q01P[i1])))
                + hypot(cxP[i0] - cxP[i1], cyP[i0] - cyP[i1]) / 2 - shrink
            return GpuMergeCall(
                p0: SIMD4<Float>(Float(s0), Float(s1), Float(s2), Float(s3)),
                p1: SIMD4<Float>(Float(s4), Float(s5), Float(s6), Float(s7)),
                p2: SIMD4<Float>(Float(s), Float(u0), Float(m0), Float(margin)),
                p3: SIMD4<Float>(Float(shrink), 0, 0, 0),
                box: SIMD4<Int32>(Int32(c), Int32(h), Int32(p), Int32(t)),
                ids: SIMD4<Int32>(Int32(i0), Int32(i1), Int32(ringStep), 0))
        }

        for rim in rig.rims {
            let end = max(rim.b, rim.a + 1)
            let isRim1 = rim.rim == 1 && rim.part != CatRig.tailPart
            var u = rim.a
            while u < end {
                let margin = isRim1 && u == end - 1 ? 2.5 : 0
                if let call = makeCall(u, min(u + 1, rim.b), margin, 0) {
                    partCalls[rim.part].append(call)
                }
                u += 1
            }
        }

        // Extra torso merges (grid 0) for tucked legs.
        let rootY = q.root.y
        let up = skel.up
        let eVal = (1 - smooth(17, 24, skel.pelvis.y - rootY)) * (1 - smooth(0.2, 0.6, abs(q.root.roll)))
        if eVal > 0.02 {
            var items: [(i: Int, up: Double)] = []
            for rim in rig.rims where rim.rim == 1 && rim.part != CatRig.tailPart {
                let b = rim.b
                items.append((b, max(0, rig.worldY[b] - rootY - 5)))
            }
            if items.count >= 4 {
                for i in 0..<4 {
                    var j = i + 1
                    while j < 4 {
                        let shrink = 14 * (1 - eVal) + 1.2 * max(items[i].up, items[j].up)
                        if let call = makeCall(items[i].i, items[j].i, 0, shrink) {
                            partCalls[0].append(call)
                        }
                        j += 1
                    }
                    if i < 2 && up > 0.05 {
                        let shrink = 14 * (1 - eVal * up) + 1.2 * items[i].up
                        if let call = makeCall(skel.chestAt, items[i].i, 0, shrink) {
                            partCalls[0].append(call)
                        }
                    }
                }
            }
        }

        // Flatten calls and ranges.
        let callTotal = partCalls.reduce(0) { $0 + $1.count }
        guard ensureCalls(max(callTotal, 1)), let callBuf = callBuf else { return false }
        let cp = callBuf.contents().bindMemory(to: GpuMergeCall.self, capacity: callCapacity)
        var ranges = [SIMD2<Int32>](repeating: SIMD2<Int32>(0, 0), count: 9)
        var off = 0
        for part in 0..<9 {
            let arr = partCalls[part]
            ranges[part] = SIMD2<Int32>(Int32(off), Int32(arr.count))
            for k in 0..<arr.count { cp[off + k] = arr[k] }
            off += arr.count
        }

        guard let cb = queue.makeCommandBuffer(), let enc = cb.makeComputeCommandEncoder() else { return false }
        let tgW = MTLSize(width: 16, height: 16, depth: 1)
        func dispatch2D(_ pipe: MTLComputePipelineState, _ w: Int, _ h: Int, _ d: Int) {
            enc.setComputePipelineState(pipe)
            let g = MTLSize(width: (w + 15) / 16, height: (h + 15) / 16, depth: max(d, 1))
            enc.dispatchThreadgroups(g, threadsPerThreadgroup: tgW)
            enc.memoryBarrier(scope: .buffers)
        }

        // 1) Fused merge.
        enc.setComputePipelineState(mergePipe)
        enc.setBuffer(gridBuf, offset: 0, index: 0)
        enc.setBuffer(callBuf, offset: 0, index: 1)
        var rangeArg = ranges
        enc.setBytes(&rangeArg, length: MemoryLayout<SIMD2<Int32>>.stride * 9, index: 2)
        enc.setBuffer(szBuf, offset: 0, index: 3)
        enc.setBuffer(ringBuf, offset: 0, index: 4)
        var mparams = GpuMergeParams(
            dims: SIMD4<Int32>(Int32(cols), Int32(rows), Int32(cap), Int32(ringStep)),
            geo: SIMD4<Float>(Float(originX), Float(originY), Float(spacing), Float(rig.fillValue)))
        enc.setBytes(&mparams, length: MemoryLayout<GpuMergeParams>.stride, index: 5)
        enc.dispatchThreadgroups(
            MTLSize(width: (cols + 15) / 16, height: (rows + 15) / 16, depth: 9),
            threadsPerThreadgroup: tgW)
        enc.memoryBarrier(scope: .buffers)

        // 2) Blur leg grids (1...4) with per-part boxes.
        func blurPasses(_ v: Double, _ spacing: Double) -> Int {
            Int((2 * v * v / (spacing * spacing)).rounded())
        }
        let pLeg = blurPasses(1.1, spacing)
        if pLeg > 0 {
            var boxes = [SIMD4<Int32>](repeating: SIMD4<Int32>(0, 0, -1, -1), count: 4)
            for i in 1...4 where filled[i] {
                let b = rig.partBounds(i)
                boxes[i - 1] = SIMD4<Int32>(Int32(b.0), Int32(b.1), Int32(b.2), Int32(b.3))
            }
            var bargs = GpuBlurLegArgs(dims: SIMD4<Int32>(Int32(cols), Int32(rows), Int32(cap), 0),
                                       b0: boxes[0], b1: boxes[1], b2: boxes[2], b3: boxes[3])
            var pass = 0
            while pass < pLeg {
                enc.setComputePipelineState(blurLegHPipe)
                enc.setBuffer(gridBuf, offset: 0, index: 0)
                enc.setBuffer(blurTmp, offset: 0, index: 1)
                enc.setBytes(&bargs, length: MemoryLayout<GpuBlurLegArgs>.stride, index: 2)
                enc.dispatchThreadgroups(
                    MTLSize(width: (cols + 15) / 16, height: (rows + 15) / 16, depth: 4),
                    threadsPerThreadgroup: tgW)
                enc.memoryBarrier(scope: .buffers)
                enc.setComputePipelineState(blurLegVPipe)
                enc.setBuffer(gridBuf, offset: 0, index: 0)
                enc.setBuffer(blurTmp, offset: 0, index: 1)
                enc.setBytes(&bargs, length: MemoryLayout<GpuBlurLegArgs>.stride, index: 2)
                enc.dispatchThreadgroups(
                    MTLSize(width: (cols + 15) / 16, height: (rows + 15) / 16, depth: 4),
                    threadsPerThreadgroup: tgW)
                enc.memoryBarrier(scope: .buffers)
                pass += 1
            }
        }

        // 3) Combine.
        var legMask: Int32 = 0
        for i in 1...4 where filled[i] { legMask |= Int32(1 << (i - 1)) }
        var cargs = GpuCombineArgs(
            dims: SIMD4<Int32>(Int32(cols), Int32(rows), Int32(cap), legMask),
            extra: SIMD4<Float>(Float(0.5 + 4.5 * (1 - eVal)), Float(rig.body.earMelt), 0, 0))
        enc.setComputePipelineState(combinePipe)
        enc.setBuffer(gridBuf, offset: 0, index: 0)
        enc.setBuffer(xBuf, offset: 0, index: 1)
        enc.setBuffer(eBuf, offset: 0, index: 2)
        enc.setBytes(&cargs, length: MemoryLayout<GpuCombineArgs>.stride, index: 3)
        enc.dispatchThreadgroups(
            MTLSize(width: (cols + 15) / 16, height: (rows + 15) / 16, depth: 1),
            threadsPerThreadgroup: tgW)
        enc.memoryBarrier(scope: .buffers)

        // 4) Blur xField (1.7), ear/tail pass, blur 1.
        var b1args = GpuBlur1Args(dims: SIMD4<Int32>(Int32(cols), Int32(rows), 0, 0))
        func blurX(_ passes: Int) {
            var i = 0
            while i < passes {
                enc.setComputePipelineState(blurH1Pipe)
                enc.setBuffer(xBuf, offset: 0, index: 0)
                enc.setBuffer(blurTmp, offset: 0, index: 1)
                enc.setBytes(&b1args, length: MemoryLayout<GpuBlur1Args>.stride, index: 2)
                enc.dispatchThreadgroups(
                    MTLSize(width: (cols + 15) / 16, height: (rows + 15) / 16, depth: 1),
                    threadsPerThreadgroup: tgW)
                enc.memoryBarrier(scope: .buffers)
                enc.setComputePipelineState(blurV1Pipe)
                enc.setBuffer(blurTmp, offset: 0, index: 0)
                enc.setBuffer(xBuf, offset: 0, index: 1)
                enc.setBytes(&b1args, length: MemoryLayout<GpuBlur1Args>.stride, index: 2)
                enc.dispatchThreadgroups(
                    MTLSize(width: (cols + 15) / 16, height: (rows + 15) / 16, depth: 1),
                    threadsPerThreadgroup: tgW)
                enc.memoryBarrier(scope: .buffers)
                i += 1
            }
        }
        blurX(blurPasses(1.7, spacing))
        let earL2 = project(skel.earL.tip)
        let earR2 = project(skel.earR.tip)
        var eargs = GpuEarsTailArgs(
            dims: SIMD4<Int32>(Int32(cols), Int32(rows), Int32(cap), 0),
            geo: SIMD4<Float>(Float(originX), Float(originY), Float(spacing), 0),
            earL: SIMD4<Float>(Float(earL2.x), Float(earL2.y), 0, 0),
            earR: SIMD4<Float>(Float(earR2.x), Float(earR2.y), 0, 0))
        enc.setComputePipelineState(earsTailPipe)
        enc.setBuffer(gridBuf, offset: 0, index: 0)
        enc.setBuffer(xBuf, offset: 0, index: 1)
        enc.setBuffer(eBuf, offset: 0, index: 2)
        enc.setBytes(&eargs, length: MemoryLayout<GpuEarsTailArgs>.stride, index: 3)
        enc.dispatchThreadgroups(
            MTLSize(width: (cols + 15) / 16, height: (rows + 15) / 16, depth: 1),
            threadsPerThreadgroup: tgW)
        enc.memoryBarrier(scope: .buffers)
        blurX(1)

        enc.endEncoding()
        cb.commit()
        cb.waitUntilCompleted()
        if cb.status != .completed { return false }

        // Copy results back (float -> double).
        let gp = gridBuf.contents().bindMemory(to: Float.self, capacity: 9 * cap)
        for part in 0..<9 {
            let dst = rig.grids[part].ptr
            let base = part * cap
            var i = 0
            while i < total {
                dst[i] = Double(gp[base + i])
                i += 1
            }
        }
        let xp = xBuf.contents().bindMemory(to: Float.self, capacity: cap)
        let xdst = rig.xField.ptr
        var i = 0
        while i < total {
            xdst[i] = Double(xp[i])
            i += 1
        }
        return true
    }
}
