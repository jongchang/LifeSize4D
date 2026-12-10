import simd

// Swift mirrors of the structs in Shaders/SplatShaders.metal. Only 16-byte aligned members are
// used so that the Swift and Metal layouts agree; sizes are checked in SplatRenderer.init.

public struct ViewUniforms {
    /// World -> view. View space is right/up/back (camera looks down -z).
    public var viewMatrix: simd_float4x4
    /// View -> clip, reverse-Z.
    public var projectionMatrix: simd_float4x4
    /// xy = logical viewport size in pixels.
    public var viewport: SIMD4<Float>

    public init(viewMatrix: simd_float4x4, projectionMatrix: simd_float4x4, viewportSize: SIMD2<Float>) {
        self.viewMatrix = viewMatrix
        self.projectionMatrix = projectionMatrix
        self.viewport = SIMD4(viewportSize.x, viewportSize.y, 0, 0)
    }
}

struct FrameUniforms {
    var view0: ViewUniforms
    var view1: ViewUniforms
    var drawCount: UInt32
    var colorMode: UInt32
    var lowPassPx2: Float
    var depthAlphaThreshold: Float
}

struct ObjectUniforms {
    var model: simd_float4x4
    var time: Float
    var baseIndex: UInt32
    var count: UInt32
    var objectIndex: UInt32
    var flags: UInt32
    // ColorAdjustment, in the 12 bytes that used to be padding (the struct stays 96 B).
    var exposure: Float = ColorAdjustment.neutral.exposure
    var temperature: Float = ColorAdjustment.neutral.temperature
    var saturation: Float = ColorAdjustment.neutral.saturation
}

/// Mirror of EdgeDepthUniforms in Shaders/EdgeDepthShaders.metal (issue #50).
struct EdgeDepthUniforms {
    /// xyz = world point whose view depth fills the pixels (an object centroid), w = 1.
    var point: SIMD4<Float>
    /// x = alpha threshold: pixels with color alpha at or below it are left alone.
    var params: SIMD4<Float>
}

/// Per-object color grading so that an object can be matched to the room lighting (issue #1).
/// Applied to the splat color only, in the blend space (linear in the app); alpha and depth are untouched.
public struct ColorAdjustment: Equatable, Sendable {
    /// R and B gains at `temperature` = +1 / -1, in stops. Same value as kTemperatureStops in SplatShaders.metal.
    public static let temperatureStops: Float = 0.5
    /// Rec. 709 luma weights (linear sRGB primaries). Same as kLumaWeights in SplatShaders.metal.
    public static let lumaWeights = SIMD3<Float>(0.2126, 0.7152, 0.0722)
    public static let neutral = ColorAdjustment()

    /// Brightness multiplier. 1 = unchanged.
    public var exposure: Float
    /// White balance in [-1, 1]. Positive = warmer (R gain 2^(+0.5 t), B gain 2^(-0.5 t)), 0 = unchanged.
    public var temperature: Float
    /// 0 = gray, 1 = unchanged, above 1 = more saturated.
    public var saturation: Float

    public init(exposure: Float = 1, temperature: Float = 0, saturation: Float = 1) {
        self.exposure = exposure
        self.temperature = temperature
        self.saturation = saturation
    }

    /// True when the shader skips the adjustment (output bit-identical to no adjustment).
    public var isNeutral: Bool { self == .neutral }

    /// CPU mirror of applyColorAdjustment in SplatShaders.metal (used by tests): gains, then saturation around
    /// luma, clamped to [0, 1]. Returns `rgb` unchanged when neutral, like the shader.
    public func apply(to rgb: SIMD3<Float>) -> SIMD3<Float> {
        guard !isNeutral else { return rgb }
        let stops = ColorAdjustment.temperatureStops * temperature
        let gain = exposure * SIMD3<Float>(exp2(stops), 1, exp2(-stops))
        let c = rgb * gain
        let luma = simd_dot(c, ColorAdjustment.lumaWeights)
        let saturated = SIMD3(repeating: luma) + saturation * (c - SIMD3(repeating: luma))
        return simd_clamp(saturated, SIMD3(repeating: 0), SIMD3(repeating: 1))
    }
}

public enum SplatColorMode: UInt32 {
    /// Blend the file's sRGB values as they are (what the web viewer does).
    case gamma = 0
    /// Convert sRGB -> linear, then blend (what a linear rgba16Float drawable expects).
    case linear = 1
}

public enum SplatMath {
    /// Reverse-Z, infinite far plane projection for right/up/back view space.
    /// depth = near / distance: 1 at the near plane, 0 at infinity.
    public static func reverseZProjection(focalPx: SIMD2<Float>, sizePx: SIMD2<Float>, near: Float = 0.1) -> simd_float4x4 {
        simd_float4x4(SIMD4(2 * focalPx.x / sizePx.x, 0, 0, 0),
                      SIMD4(0, 2 * focalPx.y / sizePx.y, 0, 0),
                      SIMD4(0, 0, 0, -1),
                      SIMD4(0, 0, near, 0))
    }

    /// The same image as `projection`, with the depth of `reverseZProjection(focalPx:sizePx:near:)`. For projections made
    /// elsewhere (ARKit), whose depth convention then does not matter.
    public static func reverseZProjection(imageOf projection: simd_float4x4, near: Float) -> simd_float4x4 {
        var result = projection
        for column in 0..<3 { result[column].z = 0 }
        result[3].z = near
        return result
    }

    /// View matrix from a camera given in the web viewer's convention: `rotation` columns are the
    /// camera's x (right), y (down), z (forward) axes in world space.
    public static func viewMatrixFromOpenCVCamera(rotation r: simd_float3x3, position p: SIMD3<Float>) -> simd_float4x4 {
        let rt = r.transpose
        let t = -(rt * p)
        // Flip y and z to go from right/down/forward to right/up/back.
        let rows = [SIMD4<Float>(rt.columns.0.x, rt.columns.1.x, rt.columns.2.x, t.x),
                    SIMD4<Float>(-rt.columns.0.y, -rt.columns.1.y, -rt.columns.2.y, -t.y),
                    SIMD4<Float>(-rt.columns.0.z, -rt.columns.1.z, -rt.columns.2.z, -t.z),
                    SIMD4<Float>(0, 0, 0, 1)]
        return simd_float4x4(rows: rows)
    }

    /// Same orbit camera as tools/ref_render.py: yaw = elev = 0, dist = 3 is the json camera.
    public static func orbitCamera(yawDeg: Float, elevDeg: Float, dist: Float) -> (rotation: simd_float3x3, position: SIMD3<Float>) {
        let yaw = yawDeg * .pi / 180, elev = elevDeg * .pi / 180
        let cy = cos(yaw), sy = sin(yaw), ce = cos(elev), se = sin(elev)
        let ry = simd_float3x3(rows: [SIMD3(cy, 0, sy), SIMD3(0, 1, 0), SIMD3(-sy, 0, cy)])
        let rx = simd_float3x3(rows: [SIMD3(1, 0, 0), SIMD3(0, ce, -se), SIMD3(0, se, ce)])
        let r = ry * rx
        return (r, r * SIMD3(0, 0, -dist))
    }

    public static func translation(_ t: SIMD3<Float>) -> simd_float4x4 {
        simd_float4x4(SIMD4(1, 0, 0, 0), SIMD4(0, 1, 0, 0), SIMD4(0, 0, 1, 0), SIMD4(t, 1))
    }

    public static func rotationY(_ radians: Float) -> simd_float4x4 {
        let c = cos(radians), s = sin(radians)
        return simd_float4x4(SIMD4(c, 0, -s, 0), SIMD4(0, 1, 0, 0), SIMD4(s, 0, c, 0), SIMD4(0, 0, 0, 1))
    }

    /// Right/up/back view matrix looking from `eye` to `target`.
    public static func lookAt(eye: SIMD3<Float>, target: SIMD3<Float>, up: SIMD3<Float> = SIMD3(0, 1, 0)) -> simd_float4x4 {
        let back = simd_normalize(eye - target)
        let right = simd_normalize(simd_cross(up, back))
        let u = simd_cross(back, right)
        let rows = [SIMD4<Float>(right, -simd_dot(right, eye)),
                    SIMD4<Float>(u, -simd_dot(u, eye)),
                    SIMD4<Float>(back, -simd_dot(back, eye)),
                    SIMD4<Float>(0, 0, 0, 1)]
        return simd_float4x4(rows: rows)
    }
}
