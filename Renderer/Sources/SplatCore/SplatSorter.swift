import Foundation
import simd

/// CPU depth sort: 16-bit counting sort on the distance from the eye to pos(t), back to front.
/// Runs synchronously once per frame for all objects together (DESIGN.md section 3).
/// The web viewer uses the same single-pass 16-bit counting sort (hybrid.js lines 61-98), but on
/// the static position; here the key uses the animated position.
final class SplatSorter {
    struct Input {
        var asset: SplatvAsset
        var baseIndex: Int
        /// Eye position in the object's file space.
        var eyeObject: SIMD3<Float>
        /// Uniform scale of the model matrix (object units -> meters), so keys of different objects compare.
        var worldScale: Float
        var t: Float
        /// Solid mode: no temporal opacity cut.
        var ignoreTemporalOpacity = false
    }

    private var keys: UnsafeMutablePointer<Float>
    private var ids: UnsafeMutablePointer<UInt32>
    private var bins: UnsafeMutablePointer<UInt16>
    private var counts: UnsafeMutablePointer<UInt32>
    private let capacity: Int
    private static let binCount = 65536

    init(capacity: Int) {
        self.capacity = max(capacity, 1)
        keys = .allocate(capacity: self.capacity)
        ids = .allocate(capacity: self.capacity)
        bins = .allocate(capacity: self.capacity)
        counts = .allocate(capacity: SplatSorter.binCount)
    }

    deinit {
        keys.deallocate()
        ids.deallocate()
        bins.deallocate()
        counts.deallocate()
    }

    /// Mean pos(t) of the visible splats of each input, in object space (filled by `sort`).
    private(set) var centroids: [SIMD3<Float>] = []

    /// Writes global splat indices (far first) into `output` and returns how many were written.
    /// Splats cut by the temporal opacity threshold are left out.
    func sort(inputs: [Input], output: UnsafeMutablePointer<UInt32>) -> Int {
        var n = 0
        centroids.removeAll(keepingCapacity: true)
        var minKey = Float.greatestFiniteMagnitude
        var maxKey = -Float.greatestFiniteMagnitude

        for input in inputs {
            let asset = input.asset
            let count = asset.count
            let t = input.t
            let eye = input.eyeObject
            let scale = input.worldScale
            let base = UInt32(input.baseIndex)
            let cutoff = input.ignoreTemporalOpacity ? Float.greatestFiniteMagnitude : SplatvAsset.temporalCutoff
            var sx: Float = 0, sy: Float = 0, sz: Float = 0
            let firstVisible = n
            asset.posPoly.withUnsafeBufferPointer { poly in
                asset.trbfCenter.withUnsafeBufferPointer { centers in
                    asset.trbfScale.withUnsafeBufferPointer { scales in
                        for i in 0..<count {
                            let dt = t - centers[i]
                            let q = dt / scales[i]
                            if q * q > cutoff { continue }
                            let dt2 = dt * dt, dt3 = dt2 * dt
                            let b = i * 12
                            let x = poly[b + 0] + poly[b + 3] * dt + poly[b + 6] * dt2 + poly[b + 9] * dt3 - eye.x
                            let y = poly[b + 1] + poly[b + 4] * dt + poly[b + 7] * dt2 + poly[b + 10] * dt3 - eye.y
                            let z = poly[b + 2] + poly[b + 5] * dt + poly[b + 8] * dt2 + poly[b + 11] * dt3 - eye.z
                            sx += x; sy += y; sz += z
                            let key = (x * x + y * y + z * z).squareRoot() * scale
                            keys[n] = key
                            ids[n] = base + UInt32(i)
                            if key < minKey { minKey = key }
                            if key > maxKey { maxKey = key }
                            n += 1
                        }
                    }
                }
            }
            let visible = Float(max(n - firstVisible, 1))
            centroids.append(SIMD3(sx / visible, sy / visible, sz / visible) + eye)
        }
        guard n > 0 else { return 0 }

        let binCount = SplatSorter.binCount
        counts.update(repeating: 0, count: binCount)
        let range = maxKey - minKey
        let toBin = range > 0 ? Float(binCount - 1) / range : 0
        // Far first: bin 0 holds the largest distance.
        for i in 0..<n {
            let bin = UInt16(truncatingIfNeeded: Int((maxKey - keys[i]) * toBin))
            bins[i] = bin
            counts[Int(bin)] &+= 1
        }
        var running: UInt32 = 0
        for b in 0..<binCount {
            let c = counts[b]
            counts[b] = running
            running &+= c
        }
        for i in 0..<n {
            let b = Int(bins[i])
            output[Int(counts[b])] = ids[i]
            counts[b] &+= 1
        }
        return n
    }
}
