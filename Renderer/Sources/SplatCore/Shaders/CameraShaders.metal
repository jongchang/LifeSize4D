// Camera image and real-world depth for the phone renderer (issue #87). Compiled at run time like SplatShaders.metal.
#include <metal_stdlib>
using namespace metal;

// Mirror of CameraBackground.Uniforms.
struct CameraUniforms {
    float3x2 viewToImage;       // view position (0..1, y down, 1) -> position in the camera image (0..1, y down)
    float nearM;                // near plane of the reverse-Z projection
    float occlusionBiasM;       // the real world is pushed this far away from the camera
    uint isImageHidden;
    float farthestPersonM;      // people farther away than this never cover the splats
};

// Measured depth this close to a person's distance belongs to the person.
constant float personDepthRangeM = 0.3;

struct CameraVertexOut {
    float4 position [[position]];
    float2 imagePosition;
};

// One triangle that covers the view.
vertex CameraVertexOut cameraVertex(uint vertexID [[vertex_id]], constant CameraUniforms &u [[buffer(0)]])
{
    float2 viewPosition = float2((vertexID << 1) & 2, vertexID & 2);
    CameraVertexOut out;
    out.position = float4(viewPosition.x * 2.0 - 1.0, 1.0 - viewPosition.y * 2.0, 0.0, 1.0);
    out.imagePosition = u.viewToImage * float3(viewPosition, 1.0);
    return out;
}

static inline float3 srgbToLinear(float3 c)
{
    return select(pow((c + 0.055) / 1.055, float3(2.4)), c / 12.92, c <= float3(0.04045));
}

// 1 / distance, which is linear across the image of a flat surface. 0 (infinitely far) where there is no measurement.
static inline float inverseDistance(texture2d<float> distances, int2 texel)
{
    int2 last = int2(distances.get_width(), distances.get_height()) - 1;
    float distanceM = distances.read(uint2(clamp(texel, int2(0), last))).r;
    return distanceM > 0.0 ? 1.0 / distanceM : 0.0;
}

// The camera image in linear light, from full-range BT.601 Y'CbCr.
static inline float3 cameraColor(texture2d<float> luma, texture2d<float> chroma, float2 imagePosition, uint isImageHidden)
{
    constexpr sampler linearSampler(filter::linear, address::clamp_to_edge);
    float y = luma.sample(linearSampler, imagePosition).r;
    float2 cbcr = chroma.sample(linearSampler, imagePosition).rg - 128.0 / 255.0;
    float3 rgb = float3(y + 1.402 * cbcr.y, y - 0.344136 * cbcr.x - 0.714136 * cbcr.y, y + 1.772 * cbcr.x);
    return isImageHidden != 0u ? float3(0.0) : srgbToLinear(saturate(rgb));
}

// Distance to the person at this place of the image, 0 without one.
static inline float personDistance(texture2d<float> personDistances, float2 imagePosition)
{
    int2 size = int2(personDistances.get_width(), personDistances.get_height());
    return personDistances.read(uint2(clamp(int2(imagePosition * float2(size)), int2(0), size - 1))).r;
}

struct CameraFragmentOut {
    float4 color [[color(0)]];
    float depth [[depth(any)]];
};

fragment CameraFragmentOut cameraFragment(CameraVertexOut in [[stage_in]],
                                          constant CameraUniforms &u [[buffer(0)]],
                                          texture2d<float> luma [[texture(0)]],
                                          texture2d<float> chroma [[texture(1)]],
                                          texture2d<float> distances [[texture(2)]],
                                          texture2d<float> personDistances [[texture(3)]])
{
    CameraFragmentOut out;
    // Alpha 0: what is drawn next adds its alpha, so the target's alpha says how much of a pixel is virtual.
    out.color = float4(cameraColor(luma, chroma, in.imagePosition, u.isImageHidden), 0.0);

    // Bilinear by hand: 32-bit float textures are not filterable on every GPU.
    float2 position = in.imagePosition * float2(distances.get_width(), distances.get_height()) - 0.5;
    int2 texel = int2(floor(position));
    float2 weight = position - floor(position);
    float top = mix(inverseDistance(distances, texel), inverseDistance(distances, texel + int2(1, 0)), weight.x);
    float bottom = mix(inverseDistance(distances, texel + int2(0, 1)), inverseDistance(distances, texel + int2(1, 1)), weight.x);
    float inverse = mix(top, bottom, weight.y);
    // People are left out here: peopleFragment covers the splats with their finer outline.
    float personM = personDistance(personDistances, in.imagePosition);
    if (personM > 0.0 && inverse > 0.0 && abs(1.0 / inverse - personM) < personDepthRangeM) { inverse = 0.0; }
    out.depth = saturate(u.nearM * inverse / (1.0 + u.occlusionBiasM * inverse));     // near / (distance + bias)
    return out;
}

// The people in front of the splats, drawn over them. `matte` is how much of the pixel a person covers.
fragment CameraFragmentOut peopleFragment(CameraVertexOut in [[stage_in]],
                                          constant CameraUniforms &u [[buffer(0)]],
                                          texture2d<float> luma [[texture(0)]],
                                          texture2d<float> chroma [[texture(1)]],
                                          texture2d<float> matte [[texture(2)]],
                                          texture2d<float> personDistances [[texture(3)]])
{
    constexpr sampler linearSampler(filter::linear, address::clamp_to_edge);
    float coverage = matte.sample(linearSampler, in.imagePosition).r;
    float personM = personDistance(personDistances, in.imagePosition);
    if (coverage <= 0.0 || personM <= 0.0 || personM > u.farthestPersonM) { discard_fragment(); }
    CameraFragmentOut out;
    out.color = float4(cameraColor(luma, chroma, in.imagePosition, u.isImageHidden) * coverage, coverage);
    out.depth = saturate(u.nearM / max(personM, u.nearM));
    return out;
}

// Mirror of CameraBackground.GrainUniforms.
struct GrainUniforms {
    float2 tileCount;           // noise tiles across the camera image
    float2 offset;              // moves the noise every frame
    float layer;                // 0..1 through the 3D texture
    float padding;
};

static inline float3 linearToSRGB(float3 c)
{
    return select(1.055 * pow(c, float3(1.0 / 2.4)) - 0.055, c * 12.92, c <= float3(0.0031308));
}

// Adds camera noise to the virtual part of every pixel, in the encoding of the camera image.
fragment float4 grainFragment(CameraVertexOut in [[stage_in]], float4 target [[color(0)]],
                              constant GrainUniforms &grain [[buffer(1)]], texture3d<float> noise [[texture(0)]])
{
    constexpr sampler noiseSampler(filter::linear, s_address::repeat, t_address::repeat, r_address::clamp_to_edge);
    if (target.a <= 0.0) { discard_fragment(); }
    float3 value = noise.sample(noiseSampler, float3(in.imagePosition * grain.tileCount + grain.offset, grain.layer)).rgb;
    return float4(srgbToLinear(saturate(linearToSRGB(saturate(target.rgb)) + value * target.a)), target.a);
}
