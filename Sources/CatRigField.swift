import Foundation

// Metaball silhouette renderer: merge blobs on a grid and extract contours.
// Ported from CatCursor `cat.js` (MIT License).

extension CatRig {
    func ensureBuffers(_ total: Int) {
        let cap = Int(ceil(Double(total) * 1.3))
        gridCap = cap
        grids = (0..<9).map { _ in FieldBuf(cap: cap) }
        xField = FieldBuf(cap: cap)
        eField = FieldBuf(cap: cap)
        yField = FieldBuf(cap: cap)
        links = Int32Buf(cap * 2)
    }

    // Original `mA`.
    func prepareGrid(_ scale: Double) {
        var q = 1e9
        var y = 1e9
        var f = -1e9
        var j = -1e9
        for x in 0..<blobCount {
            let a = sqrt(q00[x])
            let e = sqrt(q11[x])
            q = min(q, cx[x] - a)
            f = max(f, cx[x] + a)
            y = min(y, cy[x] - e)
            j = max(j, cy[x] + e)
        }
        spacing = scale > 3 ? 0.55 : clamp(3.2 / scale, 1, 1.25)
        originX = floor((q - gridMargin) / spacing) * spacing
        originY = floor((y - gridMargin) / spacing) * spacing
        cols = Int(ceil((f + gridMargin - originX) / spacing)) + 1
        rows = Int(ceil((j + gridMargin - originY) / spacing)) + 1
        let total = cols * rows
        if total > gridCap {
            ensureBuffers(total)
        }
    }

    // Original `bA`: merge blob `i0` and `i1` along the silhouette field.
    func mergeBlobs(_ grid: FieldBuf, _ i0: Int, _ i1: Int, _ ringStep: Int, _ margin: Double, _ shrink: Double = 0) {
        let l = CatRig.ringCount
        let buf = grid.ptr
        let x0 = i0 * l
        let x1 = i1 * l
        let szP = sz.p
        let cxP = cx.p, cyP = cy.p
        let q00P = q00.p, q01P = q01.p, q11P = q11.p
        let cosP = ringCos.p, sinP = ringSin.p
        let swP = sw.p
        // sw[0..47] is reused for the per-direction support values (as in the original).
        let a = l / 8
        var d = 0
        while d < l {
            let m = max(szP[x0 + d], szP[x1 + d]) - shrink
            swP[d] = m
            d += ringStep
        }
        let c = Int(max(0, floor((-swP[l / 2] - gridMargin - originX) / spacing)))
        let h = Int(min(Double(cols - 1), ceil((swP[0] + gridMargin - originX) / spacing)))
        let p = Int(max(0, floor((-swP[(l * 3) / 4] - gridMargin - originY) / spacing)))
        let t = Int(min(Double(rows - 1), ceil((swP[l / 4] + gridMargin - originY) / spacing)))
        let r = swP[0]
        let ia = swP[a]
        let w0 = swP[2 * a]
        let b = swP[3 * a]
        let qA = swP[4 * a]
        let i = swP[5 * a]
        let i6 = swP[6 * a]
        let e7 = swP[7 * a]
        let s = (cxP[i0] + cxP[i1]) / 2
        let u0 = (cyP[i0] + cyP[i1]) / 2
        let m0 = max(
            sqrt(max(q00P[i0], q11P[i0]) + abs(q01P[i0])),
            sqrt(max(q00P[i1], q11P[i1]) + abs(q01P[i1])))
            + hypot(cxP[i0] - cxP[i1], cyP[i0] - cyP[i1]) / 2 - shrink

        let colsL = cols
        let spacingL = spacing
        let originXL = originX, originYL = originY
        let marginL = margin
        let gridMarginL = gridMargin
        var dd = p
        while dd <= t {
            let u = originYL + Double(dd) * spacingL
            let k = (u - u0) * (u - u0)
            var ff = c
            while ff <= h {
                let v = originXL + Double(ff) * spacingL
                let ba = dd * colsL + ff
                let uA = buf[ba]
                if uA < -7 {
                    ff += 1
                    continue
                }
                let aa = m0 + min(uA + marginL, gridMarginL)
                if aa < 0 || (v - s) * (v - s) + k > aa * aa {
                    ff += 1
                    continue
                }
                let n = (v + u) * 0.7071067811865476
                let o = (u - v) * 0.7071067811865476
                var hh = v - r
                var aA = 0
                var ma = n - ia
                if ma > hh { hh = ma; aA = a }
                ma = u - w0
                if ma > hh { hh = ma; aA = 2 * a }
                ma = o - b
                if ma > hh { hh = ma; aA = 3 * a }
                ma = -v - qA
                if ma > hh { hh = ma; aA = 4 * a }
                ma = -n - i
                if ma > hh { hh = ma; aA = 5 * a }
                ma = -u - i6
                if ma > hh { hh = ma; aA = 6 * a }
                ma = -o - e7
                if ma > hh { hh = ma; aA = 7 * a }
                if hh > uA + marginL || hh > gridMarginL {
                    ff += 1
                    continue
                }
                var x = aA + ringStep
                if x == l { x = 0 }
                var gA = v * cosP[x] + u * sinP[x] - swP[x]
                var tA: Double
                x = aA != 0 ? aA - ringStep : l - ringStep
                tA = v * cosP[x] + u * sinP[x] - swP[x]
                if gA > hh {
                    repeat {
                        tA = hh
                        hh = gA
                        aA = aA + ringStep == l ? 0 : aA + ringStep
                        x = aA + ringStep == l ? 0 : aA + ringStep
                        gA = v * cosP[x] + u * sinP[x] - swP[x]
                    } while gA > hh
                } else {
                    while tA > hh {
                        gA = hh
                        hh = tA
                        aA = aA != 0 ? aA - ringStep : l - ringStep
                        x = aA != 0 ? aA - ringStep : l - ringStep
                        tA = v * cosP[x] + u * sinP[x] - swP[x]
                    }
                }
                let na = 2 * hh - tA - gA
                if na > 1e-6 {
                    hh += (gA - tA) * (gA - tA) / (8 * na)
                }
                if marginL != 0 {
                    let cq = max(marginL - abs(hh - uA), 0) / marginL
                    buf[ba] = min(hh, uA) - (cq * cq * marginL) / 4
                } else if hh < uA {
                    buf[ba] = hh
                }
                ff += 1
            }
            dd += 1
        }
    }

    // Original `Xq`: separable box blur with radius 1, repeated.
    func blurField(_ field: FieldBuf, _ passes: Double, _ box: (Int, Int, Int, Int)? = nil) {
        var remaining = passes
        let o = field.ptr
        let y = yField.ptr
        let colsL = cols
        while remaining > 0 {
            let (fx, fy, gx, gy) = box ?? (0, 0, colsL - 1, rows - 1)
            var a = fy
            while a <= gy {
                let e = a * colsL + fx
                let end = a * colsL + gx
                y[e] = o[e]
                if end > e {
                    y[end] = o[end]
                    var c = e + 1
                    while c < end {
                        y[c] = (o[c - 1] + 2 * o[c] + o[c + 1]) * 0.25
                        c += 1
                    }
                }
                a += 1
            }
            a = fy + 1
            while a < gy {
                let e = a * colsL + fx
                let end = a * colsL + gx
                var c = e
                while c <= end {
                    o[c] = (y[c - colsL] + 2 * y[c] + y[c + colsL]) * 0.25
                    c += 1
                }
                a += 1
            }
            remaining -= 1
        }
    }

    // Original `zq`: marching squares contour extraction from a field. Calls
    // `handle` for each smoothed contour (interleaved x, y coordinates in scratch memory).
    func extractContoursRaw(_ field: FieldBuf, _ threshold: Double, _ iterations: Int, _ box: (Int, Int, Int, Int)? = nil, _ handle: (UnsafeMutablePointer<Double>, Int) -> Void) {
        let o = field.ptr
        let colsL = cols
        let total = colsL * rows
        let linksP = links.p
        linksP.update(repeating: -1, count: total * 2)
        let (fx, fy, gx, gy) = box ?? (0, 0, colsL - 1, rows - 1)
        var c = fy
        while c < gy {
            var h = c * colsL + fx
            let pEnd = c * colsL + gx
            while h < pEnd {
                let t = (o[h] < threshold ? 1 : 0)
                    | (o[h + 1] < threshold ? 2 : 0)
                    | (o[h + colsL + 1] < threshold ? 4 : 0)
                    | (o[h + colsL] < threshold ? 8 : 0)
                if t != 0 && t != 15 {
                    let r2 = h * 2
                    let ia = (h + 1) * 2 + 1
                    let w2 = (h + colsL) * 2
                    let b2 = h * 2 + 1
                    switch t {
                    case 1: linksP[b2] = Int32(r2)
                    case 2: linksP[r2] = Int32(ia)
                    case 3: linksP[b2] = Int32(ia)
                    case 4: linksP[ia] = Int32(w2)
                    case 6: linksP[r2] = Int32(w2)
                    case 7: linksP[b2] = Int32(w2)
                    case 8: linksP[w2] = Int32(b2)
                    case 9: linksP[w2] = Int32(r2)
                    case 11: linksP[w2] = Int32(ia)
                    case 12: linksP[ia] = Int32(b2)
                    case 13: linksP[ia] = Int32(r2)
                    case 14: linksP[r2] = Int32(b2)
                    case 5: linksP[b2] = Int32(r2); linksP[ia] = Int32(w2)
                    case 10: linksP[r2] = Int32(ia); linksP[w2] = Int32(b2)
                    default: break
                    }
                }
                h += 1
            }
            c += 1
        }
        let originXL = originX, originYL = originY, spacingL = spacing
        let aP = scratchA.p, bP = scratchB.p
        var start = fy * colsL * 2
        let endIdx = min(total, (gy + 1) * colsL) * 2
        while start < endIdx {
            if linksP[start] >= 0 {
                var n = 0
                var t = start
                while t >= 0 && linksP[t] >= 0 {
                    let r = t >> 1
                    let ia = t & 1
                    let w = o[r]
                    let b = o[ia != 0 ? r + colsL : r + 1]
                    let qA = clamp((threshold - w) / (b - w), 0, 1)
                    let i = r % colsL
                    let ii = (r - i) / colsL
                    aP[n] = originXL + (Double(i) + (ia != 0 ? 0 : qA)) * spacingL
                    aP[n + 1] = originYL + (Double(ii) + (ia != 0 ? qA : 0)) * spacingL
                    n += 2
                    let next = Int(linksP[t])
                    linksP[t] = -1
                    t = next
                }
                if n >= 12 {
                    var src = aP
                    var dst = bP
                    var iter = 0
                    while iter < iterations {
                        var w = 0
                        while w < n {
                            dst[w] = (src[(w - 2 + n) % n] + 2 * src[w] + src[(w + 2) % n]) * 0.25
                            w += 1
                        }
                        swap(&src, &dst)
                        iter += 1
                    }
                    handle(src, n)
                }
            }
            start += 1
        }
    }

    // Original `Zq`: grid bounds of a part.
    func partBounds(_ partId: Int) -> (Int, Int, Int, Int) {
        var q = 1e9
        var y = 1e9
        var f = -1e9
        var j = -1e9
        for g in 0..<blobCount
        where Int(part[g]) == partId || (partId >= CatRig.earLPart && Int(part[g]) == CatRig.skullPart) {
            let x = boundR[g] * 1.5 + 4
            q = min(q, cx[g] - x)
            f = max(f, cx[g] + x)
            y = min(y, cy[g] - x)
            j = max(j, cy[g] + x)
        }
        return (
            Int(max(0, floor((q - originX) / spacing))),
            Int(max(0, floor((y - originY) / spacing))),
            Int(min(Double(cols - 1), ceil((f - originX) / spacing))),
            Int(min(Double(rows - 1), ceil((j - originY) / spacing))))
    }

    // Original `Aq`: build the combined silhouette field.
    func buildSilhouette(_ scale: Double, _ ringStep: Int, _ skel: Skeleton, _ q: Pose, useGPU: Bool = false) {
        if useGPU, let mc = MetalCompute.shared,
           mc.buildSilhouette(self, scale, ringStep, skel, q) {
            return
        }
        prepareGrid(scale)
        let total = cols * rows
        var filled = [Bool](repeating: false, count: 9)
        for rim in rims where !filled[rim.part] {
            filled[rim.part] = true
            grids[rim.part].fill(fillValue, 0, total)
        }
        for rim in rims {
            let grid = grids[rim.part]
            let end = max(rim.b, rim.a + 1)
            let isRim1 = rim.rim == 1 && rim.part != CatRig.tailPart
            var u = rim.a
            while u < end {
                mergeBlobs(grid, u, min(u + 1, rim.b), ringStep, isRim1 && u == end - 1 ? 2.5 : 0)
                u += 1
            }
        }
        let rootY = q.root.y
        let up = skel.up
        let e = (1 - smooth(17, 24, skel.pelvis.y - rootY)) * (1 - smooth(0.2, 0.6, abs(q.root.roll)))
        if e > 0.02 {
            var items: [(i: Int, up: Double)] = []
            for rim in rims where rim.rim == 1 && rim.part != CatRig.tailPart {
                items.append((rim.b, max(0, worldY[rim.b] - rootY - 5)))
            }
            if items.count >= 4 {
                for i in 0..<4 {
                    var j = i + 1
                    while j < 4 {
                        mergeBlobs(grids[0], items[i].i, items[j].i, ringStep, 0, 14 * (1 - e) + 1.2 * max(items[i].up, items[j].up))
                        j += 1
                    }
                    if i < 2 && up > 0.05 {
                        mergeBlobs(grids[0], skel.chestAt, items[i].i, ringStep, 0, 14 * (1 - e * up) + 1.2 * items[i].up)
                    }
                }
            }
        }
        let a = 0.5 + 4.5 * (1 - e)
        let bodyP = grids[0].ptr
        let xP = xField.ptr
        func hOrig(_ i: Double, _ other: Double, _ radius: Double) -> Double {
            let s = radius - abs(i - other)
            return (i < other ? i : other) - (s > 0 ? (s * s) / radius / 4 : 0)
        }
        func blurPasses(_ v: Double) -> Double {
            Double(Int((2 * v * v / (spacing * spacing)).rounded()))
        }
        for i in 1...4 where filled[i] {
            blurField(grids[i], blurPasses(1.1), partBounds(i))
        }
        let skullP = grids[CatRig.skullPart].ptr
        let earLP = grids[CatRig.earLPart].ptr
        let earRP = grids[CatRig.earRPart].ptr
        let tailP = grids[CatRig.tailPart].ptr
        let g1 = grids[1].ptr, g2 = grids[2].ptr, g3 = grids[3].ptr, g4 = grids[4].ptr
        let earMelt = self.body.earMelt
        for i in 0..<total {
            let base = bodyP[i]
            var best = hOrig(base, skullP[i], 4)
            var u = hOrig(base, g1[i], a)
            if u < best { best = u }
            u = hOrig(base, g2[i], a)
            if u < best { best = u }
            u = hOrig(base, g3[i], a)
            if u < best { best = u }
            u = hOrig(base, g4[i], a)
            if u < best { best = u }
            xP[i] = min(best, hOrig(skullP[i], min(earLP[i], earRP[i]), earMelt))
        }
        // Remember the pre-blended silhouette for ear anti-aliasing.
        let eP = eField.ptr
        eP.update(from: xP, count: total)
        blurField(xField, blurPasses(1.7))
        let earL2 = project(skel.earL.tip)
        let earR2 = project(skel.earR.tip)
        var idx = 0
        for i in 0..<rows {
            let sy = originY + Double(i) * spacing
            for ex in 0..<cols {
                let sxv = originX + Double(ex) * spacing
                let m = (sxv - earL2.x) * (sxv - earL2.x) + (sy - earL2.y) * (sy - earL2.y)
                let d = (sxv - earR2.x) * (sxv - earR2.x) + (sy - earR2.y) * (sy - earR2.y)
                let u = m < d ? m : d
                if u < 144 {
                    xP[idx] = mix(eP[idx], xP[idx], smooth(4, 12, sqrt(u)))
                }
                xP[idx] = hOrig(xP[idx], tailP[idx], 5)
                idx += 1
            }
        }
        blurField(xField, 1)
    }

    // Original `dq`: rim highlight strokes around parts.
    func drawRim(_ o: CGCanvas, _ scale: Double, _ skel: Skeleton) {
        let f = max(0.85, 1 / scale)
        o.fillColor = RigConstants.rim
        o.beginPath()
        let xP = xField.ptr
        let colsL = cols, rowsL = rows
        let spacingL = spacing, originXL = originX, originYL = originY
        let tP = rimT.p
        let rP = rimR.p
        let nP = rimN.p
        let nextP = rimNext.p
        for seg in rims {
            if seg.rim == 0 { continue }
            let g = seg.rim
            let x = 1 << seg.part
            let aMask = g == 1 ? x : (g == 2 ? x | (1 << CatRig.earLPart) | (1 << CatRig.earRPart) : x | (1 << CatRig.skullPart))
            let e = g == 3 ? 5.0 : (g == 2 ? 0.8 : 0.6)
            let a = g == 3 ? 14.0 : (g == 2 ? 5.0 : 3.6)
            let c: P2? = g == 3 ? project((seg.part == CatRig.earLPart ? skel.earL : skel.earR).tip) : nil
            let cxP = cx.p, cyP = cy.p, czP = cz.p, linXP = linX.p, linYP = linY.p, boundRP = boundR.p
            let segA = seg.a, segB = seg.b
            let colScale = 1 / spacingL
            extractContoursRaw(grids[seg.part], 0, 3, partBounds(seg.part)) { h, nDoubles in
                let p = nDoubles / 2
                var any = false
                tP.update(repeating: 0, count: p)
                var i = 0
                while i < p {
                    let eIdx = (i - 2 + p) % p
                    let sIdx = (i + 2) % p
                    let ux = h[sIdx * 2] - h[eIdx * 2]
                    let uy = h[sIdx * 2 + 1] - h[eIdx * 2 + 1]
                    let d = hypot(ux, uy)
                    let dd = d == 0 ? 1 : d
                    rP[i] = uy / dd
                    nP[i] = -ux / dd
                    let u = h[i * 2]
                    let k = h[i * 2 + 1]
                    var fSum = 0.0
                    var vSum = 0.0
                    var aa = segA
                    while aa <= segB {
                        let nx = u - cxP[aa]
                        let ny = k - cyP[aa]
                        let hDist = sqrt(nx * nx + ny * ny) - boundRP[aa]
                        if hDist <= 12 {
                            let w = hDist > 0 ? exp(-hDist / 1.5) : 1
                            fSum += w * (czP[aa] + linXP[aa] * nx + linYP[aa] * ny)
                            vSum += w
                        }
                        aa += 1
                    }
                    if vSum >= 1e-9 {
                        fSum /= vSum
                        let ba = depthAt(u + rP[i] * 0.6, k + nP[i] * 0.6, aMask)
                        let col = Int(clamp((k - originYL) * colScale, 0, Double(rowsL - 1)).rounded())
                        let row = Int(clamp((u - originXL) * colScale, 0, Double(colsL - 1)).rounded())
                        let uA = -xP[col * colsL + row]
                        if ba > -1e8 && ba < fSum + 0.4 {
                            var factor = smooth(e, a, fSum - ba) * smooth(0.8, 2.6, uA)
                            if let cc = c {
                                factor *= 1 - smooth(7, 15, hypot(u - cc.x, k - cc.y))
                            }
                            tP[i] = factor
                            if factor > 0 { any = true }
                        }
                    }
                    i += 1
                }
                if !any {
                    return
                }
                let b = max(1, Int((2.6 / spacingL).rounded()))
                var srcT = tP
                var dstT = nextP
                var passIdx = 0
                while passIdx < 4 {
                    let isMax = passIdx == 0 || passIdx == 3
                    var s = 0
                    while s < p {
                        var u = srcT[s]
                        var m = -b
                        while m <= b {
                            let v = srcT[(s + m + p) % p]
                            u = isMax ? max(u, v) : min(u, v)
                            m += 1
                        }
                        dstT[s] = u
                        s += 1
                    }
                    swap(&srcT, &dstT)
                    passIdx += 1
                }
                var avgIdx = 0
                while avgIdx < 2 {
                    var s = 0
                    while s < p {
                        var sum = 0.0
                        var m = -b
                        while m <= b {
                            sum += srcT[(s + m + p) % p]
                            m += 1
                        }
                        dstT[s] = sum / Double(2 * b + 1)
                        s += 1
                    }
                    swap(&srcT, &dstT)
                    avgIdx += 1
                }
                var start = 0
                while start < p && srcT[start] > 0.04 { start += 1 }
                if start == p { start = 0 }
                var i2 = 0
                while i2 < p {
                    if srcT[(start + i2) % p] <= 0.04 {
                        i2 += 1
                        continue
                    }
                    var eIdx = i2
                    var dist = 0.0
                    var peak = 0.0
                    while eIdx < p && srcT[(start + eIdx) % p] > 0.04 {
                        let m = (start + eIdx) % p
                        let d = (m + 1) % p
                        dist += hypot(h[d * 2] - h[m * 2], h[d * 2 + 1] - h[m * 2 + 1])
                        peak = max(peak, srcT[m])
                        eIdx += 1
                    }
                    if dist > 9 && peak > 0.45 {
                        var m = i2
                        while m < eIdx {
                            let d = (start + m) % p
                            if m == i2 {
                                o.moveTo(h[d * 2], h[d * 2 + 1])
                            } else {
                                o.lineTo(h[d * 2], h[d * 2 + 1])
                            }
                            m += 1
                        }
                        m = eIdx - 1
                        while m >= i2 {
                            let d = (start + m) % p
                            let u = srcT[d] * f
                            o.lineTo(h[d * 2] - rP[d] * u, h[d * 2 + 1] - nP[d] * u)
                            m -= 1
                        }
                        o.closePath()
                    }
                    i2 = eIdx
                }
            }
        }
        o.fill()
    }
}
