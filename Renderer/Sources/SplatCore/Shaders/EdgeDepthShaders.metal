// EdgeDepthShaders.metal — edge depth (issue #50, DESIGN.md section 5 'Edge depth').
//
// The splat depth pass writes depth only where a splat is at least depthAlphaThreshold (0.35) opaque. Fainter pixels
// (the soft Gaussian rim, the translucent ghost layer) keep the clear depth 0 unless a room mesh is behind them, and the
// system compositor drops depth-0 pixels in square blocks. These shaders give every pixel with color a depth without
// touching pixels that already have one:
//   - mark: after the translucent layer, set a stencil bit where the layer left color;
//   - fill: at the end of the pass, write the view depth of an object centroid where the stencil says "no depth yet"
//     and the color has alpha.
// Both read the color attachment (programmable blending). That is not available on every Metal device, so this file is
// compiled on its own (SplatRenderer.makeEdgeDepthResources): if it fails, edge depth is reported unsupported and the
// rest of the renderer is unaffected.
//
// Keep ViewUniforms / FrameUniforms in sync with SplatShaders.metal and ShaderTypes.swift, and EdgeDepthUniforms with
// ShaderTypes.swift.

#include <metal_stdlib>
using namespace metal;

struct ViewUniforms {
    float4x4 viewMatrix;        // world -> view, view space is right/up/back (camera looks down -z)
    float4x4 projectionMatrix;  // view -> clip, reverse-Z
    float4   viewport;          // xy = logical viewport size in pixels
};

struct FrameUniforms {
    ViewUniforms views[2];
    uint  drawCount;
    uint  colorMode;
    float lowPassPx2;
    float depthAlphaThreshold;
};

struct EdgeDepthUniforms {
    float4 point;               // xyz = world point whose view depth fills the pixels (an object centroid)
    float4 params;              // x = alpha threshold: pixels with color alpha <= x are left alone
};

struct EdgeDepthVertexOut {
    float4 position [[position]];
};

// One triangle that covers the viewport, at the view depth of `point`. With vertex amplification it is drawn once per
// view, so each eye gets the depth of the point in its own view.
vertex EdgeDepthVertexOut edgeDepthVertex(uint vertexID [[vertex_id]],
                                          ushort ampID [[amplification_id]],
                                          constant FrameUniforms &frame [[buffer(0)]],
                                          constant EdgeDepthUniforms &u [[buffer(1)]])
{
    ViewUniforms view = frame.views[min(uint(ampID), 1u)];
    float4 clip = view.projectionMatrix * (view.viewMatrix * float4(u.point.xyz, 1.0));
    // Reverse-Z: larger is nearer, 1 at the near plane. A point at or behind the eye gets the near plane; the value is
    // kept above 0, which the compositor reads as "nothing here".
    float depth = clip.w > 0.0 ? clamp(clip.z / clip.w, FLT_MIN, 1.0) : 1.0;
    float2 uv = float2(float((vertexID << 1u) & 2u), float(vertexID & 2u));
    EdgeDepthVertexOut out;
    out.position = float4(uv * 2.0 - 1.0, depth, 1.0);
    return out;
}

// Keeps the pixels whose color alpha (what the pass has blended so far) is above the threshold. The pipeline writes no
// color; the depth-stencil state decides what kept fragments do (mark the stencil, or write depth).
fragment float4 edgeDepthFragment(float4 color [[color(0)]],
                                  constant EdgeDepthUniforms &u [[buffer(1)]])
{
    if (color.a <= u.params.x) { discard_fragment(); }
    return color;
}
