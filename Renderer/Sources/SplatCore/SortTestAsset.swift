import Foundation
import simd

/// Two opaque colored patches that swap places over time, to see whether a renderer sorts by the current splat positions
/// (issue #85). Seen from the front, the nearer patch must cover the other one at every t. Built as a .splatv in memory,
/// so it goes through the same 4D evaluation as a real asset.
public enum SortTestAsset {
    /// 8-bit sRGB colors of the two patches.
    public static let firstColor = SIMD3<UInt8>(220, 40, 40)
    public static let secondColor = SIMD3<UInt8>(40, 80, 220)
    /// Meters above the standing point.
    public static let heightM: Float = 0.6

    static let splatsPerSide = 21
    static let splatSpacingM: Float = 0.01
    private static let splatDeviationM: Float = 0.01
    private static let splatThicknessM: Float = 0.001
    /// The patches move between -travelM and +travelM along z.
    private static let travelM: Float = 0.1

    /// Center of a patch at `time`, in meters from the standing point (+y up, +z forward). They pass at t = 0.5.
    public static func center(isFirst: Bool, time: Float) -> SIMD3<Float> {
        let z = travelM * (2 * time - 1)
        return SIMD3(0, heightM, isFirst ? -z : z)
    }

    /// True when the first patch is the nearer one for a viewer at `eye` (meters from the standing point).
    public static func isFirstNearer(eye: SIMD3<Float>, time: Float) -> Bool {
        simd_distance(eye, center(isFirst: true, time: time)) < simd_distance(eye, center(isFirst: false, time: time))
    }

    /// The splats, in meters from the standing point. The first half belongs to the first patch.
    public static func make() throws -> SplatvAsset {
        func pack(_ a: Float, _ b: Float) -> UInt32 { UInt32(Float16(a).bitPattern) | UInt32(Float16(b).bitPattern) << 16 }
        let referenceTime: Float = 0.5      // trbf center: positions below are at this t
        let half = Float(splatsPerSide - 1) / 2
        var words: [UInt32] = []
        for (isFirst, color) in [(true, firstColor), (false, secondColor)] {
            let middle = center(isFirst: isFirst, time: referenceTime)
            let velocity = center(isFirst: isFirst, time: 1) - center(isFirst: isFirst, time: 0)
            for index in 0..<(splatsPerSide * splatsPerSide) {
                let position = middle + splatSpacingM * SIMD3(Float(index % splatsPerSide) - half,
                                                              Float(index / splatsPerSide) - half, 0)
                var w = [UInt32](repeating: 0, count: SplatvAsset.wordsPerSplat)
                w[0] = position.x.bitPattern
                w[1] = position.y.bitPattern
                w[2] = position.z.bitPattern
                w[3] = pack(1, 0)           // identity rotation (w, x, y, z)
                w[5] = pack(splatDeviationM, splatDeviationM)
                w[6] = pack(splatThicknessM, 0)
                w[7] = UInt32(color.x) | UInt32(color.y) << 8 | UInt32(color.z) << 16 | 255 << 24
                w[8] = pack(velocity.x, velocity.y)
                w[9] = pack(velocity.z, 0)
                w[15] = pack(referenceTime, 0.5)
                words += w
            }
        }
        let header = Data("[{\"type\":\"splat\",\"size\":\(words.count * 4)}]".utf8)
        var data = Data()
        for value in [SplatvAsset.magic, UInt32(header.count)] { withUnsafeBytes(of: value) { data.append(contentsOf: $0) } }
        data.append(header)
        words.withUnsafeBytes { data.append(contentsOf: $0) }
        return try SplatvAsset(data: data, name: "sort_test")
    }
}
