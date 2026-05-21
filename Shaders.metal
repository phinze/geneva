#include <metal_stdlib>
using namespace metal;

struct VertexIn {
    float3 position [[attribute(0)]];
    float4 color    [[attribute(1)]];
};

struct VertexOut {
    float4 position [[position]];
    float4 color;
};

struct Uniforms {
    float4x4 viewProj;
    float    time;
};

vertex VertexOut pixelVertex(VertexIn in [[stage_in]],
                             constant Uniforms& u [[buffer(1)]]) {
    VertexOut out;
    out.position = u.viewProj * float4(in.position, 1.0);
    out.color = in.color;
    return out;
}

fragment float4 pixelFragment(VertexOut in [[stage_in]]) {
    return in.color;
}

fragment float4 shadowFragment(VertexOut in [[stage_in]]) {
    return in.color;
}

struct BgVertexOut {
    float4 position [[position]];
    float2 uv;
};

vertex BgVertexOut backgroundVertex(uint vid [[vertex_id]]) {
    // Full-screen triangle covering NDC -1..1
    float2 positions[3] = {
        float2(-1.0, -1.0),
        float2( 3.0, -1.0),
        float2(-1.0,  3.0),
    };
    BgVertexOut out;
    // z = 1.0 places the background at the far plane in Metal's [0, 1] clip-space
    // depth range, so it never paints over the pixel geometry.
    out.position = float4(positions[vid], 1.0, 1.0);
    out.uv = (positions[vid] + 1.0) * 0.5;
    return out;
}

// HSV -> RGB (h in 0..1, s/v in 0..1)
static float3 hsv2rgb(float h, float s, float v) {
    float3 c = float3(abs(h * 6.0 - 3.0) - 1.0,
                      2.0 - abs(h * 6.0 - 2.0),
                      2.0 - abs(h * 6.0 - 4.0));
    c = clamp(c, 0.0, 1.0);
    c = ((c - 1.0) * s + 1.0) * v;
    return c;
}

fragment float4 backgroundFragment(BgVertexOut in [[stage_in]],
                                    constant Uniforms& u [[buffer(0)]]) {
    // Gentle hue rotation: full cycle every ~60 seconds.
    // Vertical gradient adds a soft top-to-bottom hue shift so the backdrop
    // doesn't look like a flat color.
    float t = u.time * (1.0 / 60.0);
    float hue = fract(t + in.uv.y * 0.18);
    // Pastel: low saturation, high value.
    float3 c = hsv2rgb(hue, 0.42, 0.98);
    return float4(c, 1.0);
}
