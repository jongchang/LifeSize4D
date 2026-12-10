// SplatShaders.metal — 4D Gaussian splat evaluation and rasterization.
//
// One source file shared by the macOS harness and the visionOS app. It is compiled at run time
// with MTLDevice.makeLibrary(source:) because `swift build` does not compile .metal files.
//
// The math is a port of the web viewer shader
// (pro-cv-finalproject-cv-09/viewer/web_viewer_final/hybrid.js, lines 350-440; splaTV family).
// The covariance projection / eigen decomposition structure and the idea of a separate depth
// output follow MetalSplatter (MIT, https://github.com/scier/MetalSplatter, SplatProcessing.metal).
//
// Keep the structs in sync with ShaderTypes.swift.

#include <metal_stdlib>
using namespace metal;

struct ViewUniforms {
    float4x4 viewMatrix;        // world -> view, view space is right/up/back (camera looks down -z)
    float4x4 projectionMatrix;  // view -> clip, reverse-Z
    float4   viewport;          // xy = logical viewport size in pixels
};

struct FrameUniforms {
    ViewUniforms views[2];
    uint  drawCount;            // number of entries in the sorted index buffer
    uint  colorMode;            // 0 = blend in gamma space (web look), 1 = sRGB -> linear, blend linear
    float lowPassPx2;           // added to the 2D covariance diagonal (web: 0)
    float depthAlphaThreshold;  // depth pass keeps fragments with B >= threshold
};

struct ObjectUniforms {
    float4x4 model;             // file (object) space -> world
    float time;                 // t in [0, 1]
    uint  baseIndex;            // first splat of this object in the shared buffers
    uint  count;
    uint  objectIndex;
    uint  flags;                // bit 0: solid = ignore the temporal opacity (topacity = 1)
    // Color adjustment (ColorAdjustment in ShaderTypes.swift). Color only: alpha and depth are untouched.
    float exposure;             // multiplier, 1 = unchanged
    float temperature;          // [-1, 1]: + = warmer (R gain up, B gain down), 0 = unchanged
    float saturation;           // 0 = gray, 1 = unchanged
};

// Output of the compute pass: one per splat, in object (file) space.
struct EvalSplat {
    packed_float3 center;       // pos(t)
    float         alpha;        // rgba.a / 255 * topacity, 0 = skip
    packed_float3 covA;         // Vrk xx, xy, xz   (Vrk = 4 * Sigma, like the web shader)
    uint          rgb;          // r | g << 8 | b << 16 (sRGB 8-bit)
    packed_float3 covB;         // Vrk yy, yz, zz
    uint          objectIndex;
};

static inline float2 unpackHalf2x16(uint v) {
    return float2(float(as_type<half>(ushort(v & 0xffffu))),
                  float(as_type<half>(ushort(v >> 16))));
}

// MARK: - 4D evaluation (once per splat per frame)

// The 4D math of one splat (`w` = its 16 words, `dt` = t - trbf center), shared by evaluateSplats and
// exportSplatAttributes. Only expressions: moving the early exits in here as well changed the rounding of our own
// images (fast math), so each kernel keeps its own.

// False for padding entries (trbf_scale == 0) and fully transparent splats.
static inline bool isValidSplat(float2 trbf, float baseAlpha) { return trbf.y > 0.0 && baseAlpha > 0.0; }

static inline float temporalOpacity(float dt, float trbfScale) { return exp(-1.0 * pow(dt / trbfScale, 2.0)); }
constant float kMinTemporalOpacity = 0.02;      // the web shader skips splats below this

static inline float3 splatCenter(const device uint *w, float dt) {
    float2 m0 = unpackHalf2x16(w[8]), m1 = unpackHalf2x16(w[9]), m2 = unpackHalf2x16(w[10]),
           m3 = unpackHalf2x16(w[11]), m4 = unpackHalf2x16(w[12]);
    float3 tpos = float3(m0.xy, m1.x) * dt + float3(m1.y, m2.xy) * dt * dt + float3(m3.xy, m4.x) * dt * dt * dt;
    return float3(as_type<float>(w[0]), as_type<float>(w[1]), as_type<float>(w[2])) + tpos;
}

// Unit quaternion (w, x, y, z).
static inline float4 splatRotation(const device uint *w, float dt) {
    float4 trot = float4(unpackHalf2x16(w[13]), unpackHalf2x16(w[14])) * dt;
    float4 rot = float4(unpackHalf2x16(w[3]), unpackHalf2x16(w[4])) + trot;
    return rot / sqrt(dot(rot, rot));
}

// Standard deviation along the rotated axes.
static inline float3 splatScale(const device uint *w) {
    return float3(unpackHalf2x16(w[5]), unpackHalf2x16(w[6]).x);
}

kernel void evaluateSplats(uint tid [[thread_position_in_grid]],
                           const device uint *raw [[buffer(0)]],
                           device EvalSplat *evalOut [[buffer(1)]],
                           constant ObjectUniforms &obj [[buffer(2)]])
{
    if (tid >= obj.count) { return; }
    uint j = obj.baseIndex + tid;
    const device uint *w = raw + 16u * j;

    EvalSplat e;
    e.objectIndex = obj.objectIndex;
    e.rgb = w[7] & 0x00ffffffu;
    e.center = float3(0.0);
    e.covA = float3(0.0);
    e.covB = float3(0.0);
    e.alpha = 0.0;

    float2 trbf = unpackHalf2x16(w[15]);
    float baseAlpha = float(w[7] >> 24) / 255.0;
    if (!isValidSplat(trbf, baseAlpha)) {
        evalOut[j] = e;
        return;
    }
    float dt = obj.time - trbf.x;
    float topacity = 1.0;
    if ((obj.flags & 1u) == 0u) {
        topacity = temporalOpacity(dt, trbf.y);
        if (topacity < kMinTemporalOpacity) {
            evalOut[j] = e;
            return;
        }
    }

    float3 p = splatCenter(w, dt);
    float4 rot = splatRotation(w, dt);
    float3 scale = splatScale(w);

    // Same constructor order as the GLSL source (both languages are column-major).
    float3x3 S = float3x3(scale.x, 0.0, 0.0, 0.0, scale.y, 0.0, 0.0, 0.0, scale.z);
    float3x3 R = float3x3(
        1.0 - 2.0 * (rot.z * rot.z + rot.w * rot.w), 2.0 * (rot.y * rot.z - rot.x * rot.w), 2.0 * (rot.y * rot.w + rot.x * rot.z),
        2.0 * (rot.y * rot.z + rot.x * rot.w), 1.0 - 2.0 * (rot.y * rot.y + rot.w * rot.w), 2.0 * (rot.z * rot.w - rot.x * rot.y),
        2.0 * (rot.y * rot.w - rot.x * rot.z), 2.0 * (rot.z * rot.w + rot.x * rot.y), 1.0 - 2.0 * (rot.y * rot.y + rot.z * rot.z));
    float3x3 M = S * R;
    float3x3 Vrk = 4.0 * transpose(M) * M;

    e.center = p;
    e.alpha = baseAlpha * topacity;
    e.covA = float3(Vrk[0][0], Vrk[0][1], Vrk[0][2]);
    e.covB = float3(Vrk[1][1], Vrk[1][2], Vrk[2][2]);
    evalOut[j] = e;
}

// MARK: - Attribute export (issue #85)

// Mirror of SplatAttributeExporter.Uniforms.
struct AttributeExportUniforms {
    float time;                 // t in [0, 1]
    uint  count;
    uint  flags;                // bit 0: solid, as in ObjectUniforms
    uint  padding;
};

constant float kHiddenSplatScale = 1e-6;       // object units, for splats written as transparent

// Bit test: the compiler may drop isfinite() under fast math.
static inline bool isFiniteBits(float v) { return (as_type<uint>(v) & 0x7f800000u) != 0x7f800000u; }
static inline bool isFiniteBits(float3 v) { return isFiniteBits(v.x) && isFiniteBits(v.y) && isFiniteBits(v.z); }
static inline bool isFiniteBits(float4 v) { return isFiniteBits(v.xyz) && isFiniteBits(v.w); }

// Writes pos(t), scale, q(t) and opacity(t) as separate tightly packed arrays, the layout RealityKit's
// GaussianSplatResource reads. A splat that is cut, or that has a non-finite value, is written as a finite
// transparent splat so that the splat count stays the same.
kernel void exportSplatAttributes(uint tid [[thread_position_in_grid]],
                                  const device uint *raw [[buffer(0)]],
                                  device packed_float3 *positionOut [[buffer(1)]],
                                  device packed_float3 *scaleOut [[buffer(2)]],
                                  device float4 *rotationOut [[buffer(3)]],
                                  device float *opacityOut [[buffer(4)]],
                                  constant AttributeExportUniforms &u [[buffer(5)]])
{
    if (tid >= u.count) { return; }
    const device uint *w = raw + 16u * tid;

    float3 center = float3(as_type<float>(w[0]), as_type<float>(w[1]), as_type<float>(w[2]));
    if (!isFiniteBits(center)) { center = float3(0.0); }
    float4 rotation = float4(1.0, 0.0, 0.0, 0.0);
    float3 scale = float3(kHiddenSplatScale);
    float alpha = 0.0;

    float2 trbf = unpackHalf2x16(w[15]);
    float baseAlpha = float(w[7] >> 24) / 255.0;
    float dt = u.time - trbf.x;
    bool isSolid = (u.flags & 1u) != 0u;
    if (isValidSplat(trbf, baseAlpha) && (isSolid || temporalOpacity(dt, trbf.y) >= kMinTemporalOpacity)) {
        float3 p = splatCenter(w, dt);
        float4 q = splatRotation(w, dt);
        float3 s = splatScale(w);
        if (isFiniteBits(p) && isFiniteBits(q) && isFiniteBits(s)) {
            center = p;
            rotation = q;
            scale = s;
            alpha = isSolid ? baseAlpha : baseAlpha * temporalOpacity(dt, trbf.y);
        }
    }
    positionOut[tid] = center;
    scaleOut[tid] = scale;
    rotationOut[tid] = rotation;
    opacityOut[tid] = alpha;
}

// MARK: - Rasterization

struct SplatVertexOut {
    float4 position [[position]];
    float2 corner;              // quad coordinate in [-2, 2]
    float4 color;               // rgb (not premultiplied), a
};

// Depth pass culling (issue #5), fixed per pipeline (SplatRenderer.depthCullConstantIndex): true only for the
// depth pipeline used with SplatRenderer.isDepthCullEnabled. The color pipeline and the plain depth pipeline are
// built with false, so their code is the same as without this block.
constant bool kIsDepthCullEnabled [[function_constant(0)]];
// Extra quad radius, in the quad coordinate (r) units, kept around the analytic disc so that rounding never drops a
// fragment the plain depth pass would keep. Set from SplatRenderer.depthCullMargin, so there is one value.
constant float kDepthCullMargin [[function_constant(1)]];
// Half-size of the splat quad in quad coordinates (the corners below), SplatRenderer.plainQuadRadius.
constant float kQuadRadius = 2.0;

// Render quality options (issue #88), fixed per pipeline (SplatRenderer.qualityConstantIndex): the bits of SplatQuality.
// The plain pipelines are built with 0, so their code is the same as without the options.
constant uint kQualityOptions [[function_constant(2)]];
constant uint kQualityMipFilter = 1u;
// Bit 2 (SplatQuality.tangentPlane) selects splatVertexTangent and its fragments instead of setting a constant.
// Variance of the 2D Mip filter in pixels^2: 0.1, "approximating a single pixel" (Mip-Splatting, Yu et al. 2024,
// section 6.1; also the default kernel_size of its code). The 2D covariance in splatVertex is 4x the covariance of the
// drawn Gaussian (Vrk = 4 Sigma, and the quad maps corner c to c * axis / 2 pixels), so the filter adds 4x this value.
constant float kMipFilterVariancePx2 = 0.1;
constant float kVrkScale = 4.0;

static inline float3 srgbToLinear(float3 c) {
    float3 lo = c / 12.92;
    float3 hi = pow((c + 0.055) / 1.055, float3(2.4));
    return select(hi, lo, c <= float3(0.04045));
}

// R and B gains at temperature = +1 / -1, in stops (ColorAdjustment.temperatureStops in ShaderTypes.swift).
constant float kTemperatureStops = 0.5;
// Rec. 709 luma weights (linear sRGB primaries).
constant float3 kLumaWeights = float3(0.2126, 0.7152, 0.0722);

static inline bool isNeutralColorAdjustment(ObjectUniforms obj) {
    return obj.exposure == 1.0 && obj.temperature == 0.0 && obj.saturation == 1.0;
}

// Exposure and white balance gains, then saturation around luma, clamped to [0, 1]. Linear in rgb (before the
// clamp), so applying it per splat equals applying it to the blended image (blending is linear in rgb).
// Keep in sync with ColorAdjustment.apply(to:) in ShaderTypes.swift.
static inline float3 applyColorAdjustment(float3 rgb, ObjectUniforms obj) {
    float stops = kTemperatureStops * obj.temperature;
    float3 gain = obj.exposure * float3(exp2(stops), 1.0, exp2(-stops));
    float3 c = rgb * gain;
    float luma = dot(c, kLumaWeights);
    return saturate(luma + obj.saturation * (c - luma));
}

vertex SplatVertexOut splatVertex(uint vertexID [[vertex_id]],
                                  ushort ampID [[amplification_id]],
                                  constant FrameUniforms &frame [[buffer(0)]],
                                  const device ObjectUniforms *objects [[buffer(1)]],
                                  const device EvalSplat *evalSplats [[buffer(2)]],
                                  const device uint *sortedIndices [[buffer(3)]])
{
    SplatVertexOut out;
    out.position = float4(0.0, 0.0, -1.0, 1.0);   // outside the clip volume
    out.corner = float2(0.0);
    out.color = float4(0.0);

    uint splatSlot = vertexID >> 2;
    if (splatSlot >= frame.drawCount) { return out; }
    EvalSplat e = evalSplats[sortedIndices[splatSlot]];
    if (e.alpha <= 0.0) { return out; }
    // The depth pass keeps B = exp(-r^2) a >= tau: nothing at all when a < tau.
    if (kIsDepthCullEnabled && e.alpha < frame.depthAlphaThreshold) { return out; }

    ViewUniforms view = frame.views[min(uint(ampID), 1u)];
    ObjectUniforms obj = objects[e.objectIndex];
    float4x4 modelView = view.viewMatrix * obj.model;
    float4 cam = modelView * float4(float3(e.center), 1.0);
    if (cam.z > -0.05) { return out; }             // behind or too close to the eye
    float4 pos = view.projectionMatrix * cam;
    float clip = 1.2 * pos.w;
    if (pos.x < -clip || pos.x > clip || pos.y < -clip || pos.y > clip) { return out; }

    float3 a = float3(e.covA), b = float3(e.covB);
    float3x3 Vrk = float3x3(a.x, a.y, a.z,
                            a.y, b.x, b.y,
                            a.z, b.y, b.z);
    float3x3 W = float3x3(modelView[0].xyz, modelView[1].xyz, modelView[2].xyz);

    // Focal lengths in logical pixels. Off-center (per-eye) projection terms vanish in the Jacobian.
    float2 focal = float2(view.projectionMatrix[0][0], view.projectionMatrix[1][1]) * view.viewport.xy * 0.5;
    float invZ = 1.0 / cam.z;
    // Rows of J for right/up/back view space, 2D output in pixels with y up (matches the web's -focal.y).
    float3 j0 = float3(-focal.x * invZ, 0.0, focal.x * cam.x * invZ * invZ);
    float3 j1 = float3(0.0, -focal.y * invZ, focal.y * cam.y * invZ * invZ);
    float3 t0 = j0 * W;   // row vector * matrix
    float3 t1 = j1 * W;
    float3 v0 = Vrk * t0;
    float3 v1 = Vrk * t1;
    float c00 = dot(t0, v0) + frame.lowPassPx2;
    float c01 = dot(t0, v1);
    float c11 = dot(t1, v1) + frame.lowPassPx2;
    float alpha = e.alpha;
    if ((kQualityOptions & kQualityMipFilter) != 0u) {
        // 2D Mip filter (Mip-Splatting eq. 10): about a pixel wider, and fainter by the same factor, so that a splat
        // smaller than a pixel fades instead of flickering. The depth cull above still uses e.alpha: it keeps more.
        float detBefore = c00 * c11 - c01 * c01;
        c00 += kVrkScale * kMipFilterVariancePx2;
        c11 += kVrkScale * kMipFilterVariancePx2;
        alpha *= sqrt(max(detBefore, 0.0) / (c00 * c11 - c01 * c01));
    }

    float mid = (c00 + c11) / 2.0;
    float radius = length(float2((c00 - c11) / 2.0, c01));
    float lambda1 = mid + radius, lambda2 = mid - radius;
    if (lambda2 < 0.0) { return out; }
    float2 diag = float2(c01, lambda1 - c00);
    float diagLen = length(diag);
    float2 diagonalVector = diagLen > 1e-20 ? diag / diagLen : float2(1.0, 0.0);
    float2 majorAxis = min(sqrt(2.0 * lambda1), 1024.0) * diagonalVector;
    float2 minorAxis = min(sqrt(2.0 * lambda2), 1024.0) * float2(diagonalVector.y, -diagonalVector.x);

    const float2 corners[4] = { float2(-2.0, -2.0), float2(2.0, -2.0), float2(-2.0, 2.0), float2(2.0, 2.0) };
    float2 corner = corners[vertexID & 3u];
    if (kIsDepthCullEnabled) {
        // Kept fragments lie in r^2 <= ln(a / tau) (r <= 1.03 at tau = 0.35): shrink the quad from r = 2 to that disc
        // plus a margin. The corner coordinate scales with the quad, so r and B of each pixel stay the same.
        float radius = min(kQuadRadius, sqrt(log(e.alpha / frame.depthAlphaThreshold)) + kDepthCullMargin);
        corner *= radius / kQuadRadius;
    }

    float3 rgb = float3(float(e.rgb & 0xffu), float((e.rgb >> 8) & 0xffu), float((e.rgb >> 16) & 0xffu)) / 255.0;
    if (frame.colorMode == 1u) { rgb = srgbToLinear(rgb); }
    // In the blend space. Skipped at the defaults so that the output stays bit-identical.
    if (!isNeutralColorAdjustment(obj)) { rgb = applyColorAdjustment(rgb, obj); }

    float2 ndcOffset = (corner.x * majorAxis + corner.y * minorAxis) / view.viewport.xy;
    out.position = float4(pos.xy + ndcOffset * pos.w, pos.z, pos.w);
    out.corner = corner;
    out.color = float4(rgb, alpha);
    return out;
}

// Color: premultiplied output, blended back-to-front with (ONE, ONE_MINUS_SRC_ALPHA).
fragment float4 splatColorFragment(SplatVertexOut in [[stage_in]])
{
    float A = -dot(in.corner, in.corner);
    if (A < -4.0) { discard_fragment(); }
    float B = exp(A) * in.color.a;
    return float4(B * in.color.rgb, B);
}

// Depth: second pass, writes the depth of the nearest "solid enough" fragment (color writes off).
fragment float4 splatDepthFragment(SplatVertexOut in [[stage_in]],
                                   constant FrameUniforms &frame [[buffer(0)]])
{
    float A = -dot(in.corner, in.corner);
    float B = exp(A) * in.color.a;
    if (A < -4.0 || B < frame.depthAlphaThreshold) { discard_fragment(); }
    return float4(0.0);
}

// MARK: - Tangent-plane projection (issue #88 T1)
//
// "Optimal projection" (Huang et al., ECCV 2024, section 5): each splat is projected onto the plane that touches the unit
// sphere around the eye at the direction of its center, instead of onto the image plane. The Jacobian is then the same
// for every splat (no stretching toward the image edges), and each pixel evaluates the Gaussian where its own ray meets
// that plane (their eq. 16-17). The quad is the same ellipse box as in splatVertex, laid in the tangent plane and
// projected to the screen. A pixel's ray r is affine in screen coordinates, so u.r, v.r and n.r interpolate linearly
// and the fragment divides: q = (u.r, v.r) / n.r. No rasterization-rate-map or viewport origin is needed. Selected
// with SplatQuality.tangentPlane.

struct TangentSplatVertexOut {
    float4 position [[position]];
    float3 planeRay [[center_no_perspective]]; // (u.r, v.r, n.r) for the pixel's ray r: n = unit center direction,
                                               // u, v = orthonormal basis of the plane
    float3 conic [[flat]];                  // xx, xy, yy of 2 C^-1 (C = Vrk-scaled covariance in the plane)
    float4 color [[flat]];                  // rgb (not premultiplied), a
};

vertex TangentSplatVertexOut splatVertexTangent(uint vertexID [[vertex_id]],
                                                ushort ampID [[amplification_id]],
                                                constant FrameUniforms &frame [[buffer(0)]],
                                                const device ObjectUniforms *objects [[buffer(1)]],
                                                const device EvalSplat *evalSplats [[buffer(2)]],
                                                const device uint *sortedIndices [[buffer(3)]])
{
    TangentSplatVertexOut out;
    out.position = float4(0.0, 0.0, -1.0, 1.0);   // outside the clip volume
    out.planeRay = float3(0.0, 0.0, 1.0);
    out.conic = float3(0.0);
    out.color = float4(0.0);

    // Same selection as splatVertex.
    uint splatSlot = vertexID >> 2;
    if (splatSlot >= frame.drawCount) { return out; }
    EvalSplat e = evalSplats[sortedIndices[splatSlot]];
    if (e.alpha <= 0.0) { return out; }
    if (kIsDepthCullEnabled && e.alpha < frame.depthAlphaThreshold) { return out; }

    ViewUniforms view = frame.views[min(uint(ampID), 1u)];
    ObjectUniforms obj = objects[e.objectIndex];
    float4x4 modelView = view.viewMatrix * obj.model;
    float4 cam = modelView * float4(float3(e.center), 1.0);
    if (cam.z > -0.05) { return out; }
    float4 pos = view.projectionMatrix * cam;
    float clip = 1.2 * pos.w;
    if (pos.x < -clip || pos.x > clip || pos.y < -clip || pos.y > clip) { return out; }

    float3 a = float3(e.covA), b = float3(e.covB);
    float3x3 Vrk = float3x3(a.x, a.y, a.z,
                            a.y, b.x, b.y,
                            a.z, b.y, b.z);
    float3x3 W = float3x3(modelView[0].xyz, modelView[1].xyz, modelView[2].xyz);
    float3x3 viewCovariance = W * Vrk * transpose(W);

    float distance = length(cam.xyz);
    float3 n = cam.xyz / distance;
    float3 helper = abs(n.y) < 0.99 ? float3(0.0, 1.0, 0.0) : float3(1.0, 0.0, 0.0);
    float3 u = normalize(cross(helper, n));
    float3 v = cross(n, u);
    // Jacobian of x -> x / (n . x) at the center, in the (u, v) basis: rows u / distance and v / distance (eq. 14).
    float3 ju = u / distance, jv = v / distance;
    float3 vu = viewCovariance * ju, vv = viewCovariance * jv;
    float c00 = dot(ju, vu);
    float c01 = dot(ju, vv);
    float c11 = dot(jv, vv);

    // A pixel near the center, in the plane: rays r = ((ndc + offset) / scale, -1) meet the plane at r / (n . r), so one
    // pixel step is the column (2 / (viewport * scale)) of the basis times -n.z. Pixel-space filters go through it.
    float2 pixelStep = 2.0 / (view.viewport.xy * float2(view.projectionMatrix[0][0], view.projectionMatrix[1][1]));
    float2 mu = -n.z * float2(u.x, u.y) * pixelStep;    // row u of the pixel -> plane map
    float2 mv = -n.z * float2(v.x, v.y) * pixelStep;    // row v
    float p00 = dot(mu, mu), p01 = dot(mu, mv), p11 = dot(mv, mv);
    c00 += frame.lowPassPx2 * p00;
    c01 += frame.lowPassPx2 * p01;
    c11 += frame.lowPassPx2 * p11;
    float alpha = e.alpha;
    if ((kQualityOptions & kQualityMipFilter) != 0u) {
        float detBefore = c00 * c11 - c01 * c01;
        float filter = kVrkScale * kMipFilterVariancePx2;
        c00 += filter * p00;
        c01 += filter * p01;
        c11 += filter * p11;
        alpha *= sqrt(max(detBefore, 0.0) / (c00 * c11 - c01 * c01));
    }
    float det = c00 * c11 - c01 * c01;
    if (!(det > 0.0)) { return out; }

    // The ellipse box of splatVertex, in plane units: corner c maps to c * sqrt(2 lambda) / 2 along each axis.
    float mid = (c00 + c11) / 2.0;
    float radius = length(float2((c00 - c11) / 2.0, c01));
    float lambda1 = mid + radius, lambda2 = mid - radius;
    if (lambda2 < 0.0) { return out; }
    float2 diag = float2(c01, lambda1 - c00);
    float diagLen = length(diag);
    float2 diagonalVector = diagLen > 1e-20 ? diag / diagLen : float2(1.0, 0.0);
    float2 major = sqrt(2.0 * lambda1) / 2.0 * diagonalVector;
    float2 minor = sqrt(2.0 * lambda2) / 2.0 * float2(diagonalVector.y, -diagonalVector.x);

    const float2 corners[4] = { float2(-2.0, -2.0), float2(2.0, -2.0), float2(-2.0, 2.0), float2(2.0, 2.0) };
    float2 corner = corners[vertexID & 3u];
    if (kIsDepthCullEnabled) {
        float cullRadius = min(kQuadRadius, sqrt(log(e.alpha / frame.depthAlphaThreshold)) + kDepthCullMargin);
        corner *= cullRadius / kQuadRadius;
    }
    float2 offset = corner.x * major + corner.y * minor;
    float3 cornerDirection = n + offset.x * u + offset.y * v;
    if (cornerDirection.z > -1e-4) { return out; }   // the box reaches past the side of the eye
    float4 cornerClip = view.projectionMatrix * float4(cornerDirection, 1.0);

    // Same color as splatVertex.
    float3 rgb = float3(float(e.rgb & 0xffu), float((e.rgb >> 8) & 0xffu), float((e.rgb >> 16) & 0xffu)) / 255.0;
    if (frame.colorMode == 1u) { rgb = srgbToLinear(rgb); }
    if (!isNeutralColorAdjustment(obj)) { rgb = applyColorAdjustment(rgb, obj); }

    // Flat depth at the center like splatVertex; w is the same at all corners, so attributes interpolate linearly.
    out.position = float4(cornerClip.xy / cornerClip.w * pos.w, pos.z, pos.w);
    float3 ray = cornerDirection / -cornerDirection.z;
    out.planeRay = float3(dot(u, ray), dot(v, ray), dot(n, ray));
    out.conic = 2.0 / det * float3(c11, -c01, c00);
    out.color = float4(rgb, alpha);
    return out;
}

// The exponent A of exp(A) where the pixel's ray meets the splat's plane: -1/2 q^T Sigma^-1 q with Sigma = C / 4.
static inline float tangentExponent(TangentSplatVertexOut in) {
    float2 q = in.planeRay.xy / in.planeRay.z;
    return -(in.conic.x * q.x * q.x + 2.0 * in.conic.y * q.x * q.y + in.conic.z * q.y * q.y);
}

fragment float4 splatColorFragmentTangent(TangentSplatVertexOut in [[stage_in]])
{
    float A = tangentExponent(in);
    if (A < -4.0) { discard_fragment(); }
    float B = exp(A) * in.color.a;
    return float4(B * in.color.rgb, B);
}

fragment float4 splatDepthFragmentTangent(TangentSplatVertexOut in [[stage_in]],
                                          constant FrameUniforms &frame [[buffer(0)]])
{
    float A = tangentExponent(in);
    float B = exp(A) * in.color.a;
    if (A < -4.0 || B < frame.depthAlphaThreshold) { discard_fragment(); }
    return float4(0.0);
}

// MARK: - Translucent layer (issue #9)
//
// The sorted list is split on the CPU into [other objects | layer], each part still back to front, and the
// layer's part is drawn first into the target cleared to transparent black, blended with the same
// premultiplied "over" as all splats, so the target holds the layer L (premultiplied rgb, alpha). A full-screen
// pass then multiplies the whole target by the layer opacity o with the blend state (source factor zero,
// destination factor = blend color o): the target becomes o * L, the layer composited at opacity o. Everything
// drawn afterwards goes over (or, for floor decals, under) it.

struct FullscreenVertexOut {
    float4 position [[position]];
};

// One triangle that covers the viewport (clip space -1..3). With vertex amplification it is drawn once per view.
vertex FullscreenVertexOut fullscreenVertex(uint vertexID [[vertex_id]])
{
    float2 uv = float2(float((vertexID << 1u) & 2u), float(vertexID & 2u));
    FullscreenVertexOut out;
    out.position = float4(uv * 2.0 - 1.0, 0.0, 1.0);
    return out;
}

// The output is ignored (source blend factor zero); the blend state does the multiply.
fragment float4 scaleTargetFragment()
{
    return float4(0.0);
}

// MARK: - Room light (issue #15)

// Threads of the one threadgroup (EnvironmentCubeAverager.threadCount in AmbientLight.swift).
constant uint kEnvironmentAverageThreads = 256;

// Solid-angle weighted mean of the six faces of an environment cube at mip level `lod`. Each thread sums a strided
// share of the texels, then a tree reduction in threadgroup memory. out[0] = (sum of rgb * w, sum of w).
kernel void averageEnvironmentCube(texturecube<float, access::read> cube [[texture(0)]],
                                   device float4 *out [[buffer(0)]],
                                   constant uint &lod [[buffer(1)]],
                                   uint tid [[thread_index_in_threadgroup]],
                                   uint threadCount [[threads_per_threadgroup]])
{
    // The reduction below needs exactly kEnvironmentAverageThreads threads: anything else gives weight 0 (no mean).
    if (threadCount != kEnvironmentAverageThreads) {
        if (tid == 0u) { out[0] = float4(0.0); }
        return;
    }
    threadgroup float4 partial[kEnvironmentAverageThreads];
    uint size = cube.get_width(lod);
    uint perFace = size * size;
    float4 sum = float4(0.0);
    for (uint i = tid; i < 6u * perFace; i += kEnvironmentAverageThreads) {
        uint face = i / perFace;
        uint texel = i - face * perFace;
        uint2 xy = uint2(texel % size, texel / size);
        float2 uv = (float2(xy) + 0.5) / float(size) * 2.0 - 1.0;
        // Solid angle of a texel at (u, v) on a unit cube face, up to the common factor (2 / size)^2.
        float w = 1.0 / pow(1.0 + dot(uv, uv), 1.5);
        sum += float4(cube.read(xy, face, lod).rgb * w, w);
    }
    partial[tid] = sum;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint stride = kEnvironmentAverageThreads / 2u; stride > 0u; stride /= 2u) {
        if (tid < stride) { partial[tid] += partial[tid + stride]; }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    if (tid == 0u) { out[0] = partial[0]; }
}

// MARK: - Scene extras: real-world occluders (room mesh), floor decals (contact shadow, debug grid)

struct OccluderUniforms {
    float4x4 model;       // mesh anchor -> world
    float4   params;      // x = bias in meters: pushes the occluder away from the eye
    float4   debugColor;  // premultiplied; used only by the debug pipeline
};

struct OccluderVertexIn {
    float3 position [[attribute(0)]];
};

struct OccluderVertexOut {
    float4 position [[position]];
};

// Depth-only draw of real geometry so that furniture hides virtual content behind it.
// The bias keeps the noisy reconstructed floor from cutting off feet and the contact shadow.
vertex OccluderVertexOut occluderVertex(OccluderVertexIn in [[stage_in]],
                                        ushort ampID [[amplification_id]],
                                        constant FrameUniforms &frame [[buffer(0)]],
                                        constant OccluderUniforms &u [[buffer(1)]])
{
    ViewUniforms view = frame.views[min(uint(ampID), 1u)];
    float4 cam = view.viewMatrix * (u.model * float4(in.position, 1.0));
    float d = length(cam.xyz);
    cam.xyz *= (d + u.params.x) / max(d, 1e-4);
    OccluderVertexOut out;
    out.position = view.projectionMatrix * cam;
    return out;
}

fragment float4 occluderFragment(constant OccluderUniforms &u [[buffer(1)]])
{
    return u.debugColor;
}

struct DecalUniforms {
    float4 center;   // xyz = world position on the floor
    float4 params;   // x, z half extents in meters, mode (0 = soft shadow, 1 = grid), grid spacing in meters
    float4 color;    // rgb, a = strength
};

struct DecalVertexOut {
    float4 position [[position]];
    float2 local;    // meters from the center
};

vertex DecalVertexOut decalVertex(uint vertexID [[vertex_id]],
                                  ushort ampID [[amplification_id]],
                                  constant FrameUniforms &frame [[buffer(0)]],
                                  constant DecalUniforms &u [[buffer(1)]])
{
    ViewUniforms view = frame.views[min(uint(ampID), 1u)];
    float2 c = float2((vertexID & 1u) ? 1.0 : -1.0, (vertexID & 2u) ? 1.0 : -1.0);
    float3 world = u.center.xyz + float3(c.x * u.params.x, 0.0, c.y * u.params.y);
    DecalVertexOut out;
    out.position = view.projectionMatrix * (view.viewMatrix * float4(world, 1.0));
    out.local = c * u.params.xy;
    return out;
}

fragment float4 decalFragment(DecalVertexOut in [[stage_in]],
                              constant DecalUniforms &u [[buffer(1)]])
{
    float2 n = in.local / u.params.xy;
    float r2 = dot(n, n);
    float a;
    if (u.params.z < 0.5) {
        // Soft contact shadow: Gaussian blob that reaches zero at the edge of the quad.
        a = u.color.a * exp(-3.0 * r2) * saturate(1.0 - r2);
    } else {
        float spacing = max(u.params.w, 1e-3);
        float2 cell = abs(fract(in.local / spacing + 0.5) - 0.5) * spacing;   // distance to the nearest line
        float2 width = max(fwidth(in.local), float2(1e-5));
        float line = 1.0 - saturate(min(cell.x / width.x, cell.y / width.y) - 0.5);
        a = u.color.a * line * saturate(1.0 - r2);
    }
    if (a <= 0.001) { discard_fragment(); }
    return float4(u.color.rgb * a, a);
}

// MARK: - Splat floor shadow (issue #88 T5)
//
// The object's own opacity seen straight from above, over a square of floor. Two maps, filled in one pass without
// sorting: the transmittance T (every splat multiplies it by 1 - B, B = alpha times its Gaussian footprint, the x-z
// marginal of its covariance) and the sums of B * height and B. Blurring each splat by its height before multiplying
// made a 1.6 m black disk: the many layers inside the body compounded. So the maps stay sharp and the floor decal blurs
// instead: it reads the B-weighted mean height of what is above the area around the pixel and samples 1 - T from the
// mip level whose texels are penumbraSlope * height wide (light from the whole sky: the higher, the softer). The mean
// is over the whole column, so under a body the feet get the body's blur too.

struct ShadowMapUniforms {
    float2 center;          // world x, z of the middle of the map
    float halfExtent;       // meters from the middle to an edge
    float floorY;           // world height of the floor
    uint  objectIndex;      // only this object's splats cast the shadow
    uint  splatCount;       // entries of the EvalSplat buffer
    float2 padding;
};

struct ShadowVertexOut {
    float4 position [[position]];
    float2 offset [[center_no_perspective]];   // meters from the splat center on the floor (x, z)
    float3 conic [[flat]];                      // xx, xz, zz of the footprint covariance inverse
    float alpha [[flat]];
    float height [[flat]];                      // meters above the floor
};

vertex ShadowVertexOut splatShadowVertex(uint vertexID [[vertex_id]],
                                         constant ShadowMapUniforms &u [[buffer(0)]],
                                         const device ObjectUniforms *objects [[buffer(1)]],
                                         const device EvalSplat *evalSplats [[buffer(2)]])
{
    ShadowVertexOut out;
    out.position = float4(0.0, 0.0, -1.0, 1.0);   // outside the clip volume
    out.offset = float2(0.0);
    out.conic = float3(0.0);
    out.alpha = 0.0;
    out.height = 0.0;

    uint index = vertexID >> 2;
    if (index >= u.splatCount) { return out; }
    EvalSplat e = evalSplats[index];
    if (e.alpha <= 0.0 || e.objectIndex != u.objectIndex) { return out; }

    float4x4 model = objects[e.objectIndex].model;
    float3 world = (model * float4(float3(e.center), 1.0)).xyz;
    float3 a = float3(e.covA), b = float3(e.covB);
    float3x3 Vrk = float3x3(a.x, a.y, a.z,
                            a.y, b.x, b.y,
                            a.z, b.y, b.z);
    float3x3 linear = float3x3(model[0].xyz, model[1].xyz, model[2].xyz);
    float3x3 sigma = linear * Vrk * transpose(linear) / kVrkScale;
    float s00 = sigma[0][0], s01 = sigma[0][2], s11 = sigma[2][2];
    float det = s00 * s11 - s01 * s01;
    if (!(det > 0.0)) { return out; }

    // Box of the ellipse where B falls to exp(-4) of its peak, as in splatVertex: corner c -> c * sqrt(2 lambda).
    float mid = (s00 + s11) / 2.0;
    float radius = length(float2((s00 - s11) / 2.0, s01));
    float lambda1 = mid + radius, lambda2 = max(mid - radius, 0.0);
    float2 diag = float2(s01, lambda1 - s00);
    float diagLen = length(diag);
    float2 diagonalVector = diagLen > 1e-20 ? diag / diagLen : float2(1.0, 0.0);
    const float2 corners[4] = { float2(-2.0, -2.0), float2(2.0, -2.0), float2(-2.0, 2.0), float2(2.0, 2.0) };
    float2 corner = corners[vertexID & 3u];
    float2 offset = corner.x * sqrt(2.0 * lambda1) * diagonalVector
                  + corner.y * sqrt(2.0 * lambda2) * float2(diagonalVector.y, -diagonalVector.x);
    float2 onFloor = world.xz + offset - u.center;

    // Texture (u, v) = onFloor / (2 halfExtent) + 0.5; v = 0 is the top row (NDC y = +1).
    out.position = float4(onFloor.x / u.halfExtent, -onFloor.y / u.halfExtent, 0.0, 1.0);
    out.offset = offset;
    out.conic = float3(s11, -s01, s00) / det;
    out.alpha = e.alpha;
    out.height = max(world.y - u.floorY, 0.0);
    return out;
}

struct ShadowMapOut {
    float4 occlusion [[color(0)]];   // B; the blend state does T *= 1 - B
    float4 heightSums [[color(1)]];  // (B * height, B), added
};

fragment ShadowMapOut splatShadowFragment(ShadowVertexOut in [[stage_in]])
{
    float2 d = in.offset;
    float A = -0.5 * (in.conic.x * d.x * d.x + 2.0 * in.conic.y * d.x * d.y + in.conic.z * d.y * d.y);
    if (A < -4.0) { discard_fragment(); }
    float B = in.alpha * exp(A);
    ShadowMapOut out;
    out.occlusion = float4(B);
    out.heightSums = float4(B * in.height, B, 0.0, 0.0);
    return out;
}

// Mip level whose texels average the B-weighted height: about this many meters across.
constant float kShadowHeightAreaM = 0.2;

// A floor decal (decalVertex) over the maps' square. u.params.z = penumbraSlope. Darkens by strength * (1 - T), with T
// read from the mip level that matches the blur for the local height.
fragment float4 splatShadowDecalFragment(DecalVertexOut in [[stage_in]],
                                         constant DecalUniforms &u [[buffer(1)]],
                                         texture2d<float> transmittance [[texture(0)]],
                                         texture2d<float> heightSums [[texture(1)]])
{
    constexpr sampler trilinear(filter::linear, mip_filter::linear, address::clamp_to_edge);
    float2 uv = in.local / (2.0 * u.params.xy) + 0.5;
    float texelM = 2.0 * u.params.x / float(transmittance.get_width());
    float maxLevel = float(transmittance.get_num_mip_levels() - 1);
    float2 sums = heightSums.sample(trilinear, uv, level(clamp(log2(kShadowHeightAreaM / texelM), 0.0, maxLevel))).rg;
    float height = sums.y > 1e-4 ? sums.x / sums.y : 0.0;
    float blurM = u.params.z * height;
    float lod = clamp(log2(max(blurM / texelM, 1.0)), 0.0, maxLevel);
    float a = u.color.a * (1.0 - transmittance.sample(trilinear, uv, level(lod)).r);
    if (a <= 0.001) { discard_fragment(); }
    return float4(u.color.rgb * a, a);
}
