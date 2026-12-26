import Foundation

// Fixed-size numeric buffers backed by raw memory: no copy-on-write, no bounds
// checks and no dynamic exclusivity checks in the per-frame renderer hot paths.

struct DoubleBuf {
    let p: UnsafeMutablePointer<Double>
    let n: Int
    init(_ count: Int) {
        n = count
        let c = max(count, 1)
        p = UnsafeMutablePointer<Double>.allocate(capacity: c)
        p.initialize(repeating: 0, count: c)
    }
    @inline(__always) subscript(i: Int) -> Double {
        get { p[i] }
        nonmutating set { p[i] = newValue }
    }
}

struct UInt8Buf {
    let p: UnsafeMutablePointer<UInt8>
    let n: Int
    init(_ count: Int) {
        n = count
        let c = max(count, 1)
        p = UnsafeMutablePointer<UInt8>.allocate(capacity: c)
        p.initialize(repeating: 0, count: c)
    }
    @inline(__always) subscript(i: Int) -> UInt8 {
        get { p[i] }
        nonmutating set { p[i] = newValue }
    }
}

struct Int32Buf {
    let p: UnsafeMutablePointer<Int32>
    let n: Int
    init(_ count: Int) {
        n = count
        let c = max(count, 1)
        p = UnsafeMutablePointer<Int32>.allocate(capacity: c)
        p.initialize(repeating: -1, count: c)
    }
    @inline(__always) subscript(i: Int) -> Int32 {
        get { p[i] }
        nonmutating set { p[i] = newValue }
    }
}

final class FieldBuf {
    let cap: Int
    let ptr: UnsafeMutablePointer<Double>
    init(cap: Int = 0) {
        self.cap = cap
        let c = max(cap, 1)
        ptr = UnsafeMutablePointer<Double>.allocate(capacity: c)
        ptr.initialize(repeating: 0, count: c)
    }
    deinit { ptr.deallocate() }
    func fill(_ value: Double, _ from: Int, _ to: Int) {
        if from < to { ptr.advanced(by: from).update(repeating: value, count: to - from) }
    }
    @inline(__always) subscript(i: Int) -> Double {
        get { ptr[i] }
        set { ptr[i] = newValue }
    }
}
