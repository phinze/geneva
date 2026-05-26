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
    float2   screenSize;
    float    time;
    float    _pad;
};

// HSV -> RGB (h, s, v all in 0..1).
static float3 hsv2rgb(float h, float s, float v) {
    float3 c = float3(abs(h * 6.0 - 3.0) - 1.0,
                      2.0 - abs(h * 6.0 - 2.0),
                      2.0 - abs(h * 6.0 - 4.0));
    c = clamp(c, 0.0, 1.0);
    c = ((c - 1.0) * s + 1.0) * v;
    return c;
}

// The backdrop tint at a given screen UV (uv.y = 1 is top of screen) and time.
// Hue cycles slowly. Saturation and value run a gentle vertical gradient so
// the backdrop has more depth than a flat color.
//
// Saturation is also hue-aware: the blue/cyan portion of the wheel pulls
// toward near-white. macOS Sonoma+ darkens the wallpaper into a translucent
// menubar tint and then picks text color against that overlay. Cool hues
// have low R+G contribution to luminance, so when darkened they fall under
// the threshold and the menubar flips to white text once per cycle. Fading
// the saturation around blue/cyan keeps the darkened overlay above threshold
// there. Magenta/purple recovers past hue 0.85 because it has enough red to
// stay readable.
static float3 phosphorBackdrop(float2 uv, float t) {
    float hueT = t * (1.0 / 60.0);
    float hue = fract(hueT + uv.y * 0.10);
    float coolWeight = smoothstep(0.40, 0.60, hue) * (1.0 - smoothstep(0.60, 0.85, hue));
    float baseSat = mix(0.30, 0.22, uv.y);
    float sat = baseSat * (1.0 - coolWeight * 0.85);
    float val = mix(0.95, 1.00, uv.y);
    return hsv2rgb(hue, sat, val);
}

vertex VertexOut pixelVertex(VertexIn in [[stage_in]],
                             constant Uniforms& u [[buffer(1)]]) {
    VertexOut out;
    out.position = u.viewProj * float4(in.position, 1.0);
    out.color = in.color;
    return out;
}

fragment float4 pixelFragment(VertexOut in [[stage_in]],
                              constant Uniforms& u [[buffer(0)]]) {
    // Recompute the backdrop tint at this fragment's screen position so the
    // pixel reads as a darker version of whatever color the bg currently is
    // behind it. [[position]].y increases downward in Metal; the bg uv.y
    // increases upward, so we flip.
    float2 uv = float2(in.position.x / u.screenSize.x,
                       1.0 - in.position.y / u.screenSize.y);
    float3 bg = phosphorBackdrop(uv, u.time);
    // Make the pixel a faint, semi-translucent overlay on the bg: same hue,
    // slightly desaturated, modestly darker. The bg's vertical gradient
    // propagates through each pixel because we sample the bg per-fragment.
    float lum = dot(bg, float3(0.299, 0.587, 0.114));
    float3 desat = mix(float3(lum), bg, 0.72);  // keep most of the bg color
    float3 lit = desat * 0.72 * in.color.r;
    return float4(lit, 1.0);
}

fragment float4 shadowFragment(VertexOut in [[stage_in]]) {
    return in.color;
}

struct BgVertexOut {
    float4 position [[position]];
    float2 uv;
};

vertex BgVertexOut backgroundVertex(uint vid [[vertex_id]]) {
    // Full-screen triangle covering NDC -1..1.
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

fragment float4 backgroundFragment(BgVertexOut in [[stage_in]],
                                    constant Uniforms& u [[buffer(0)]]) {
    return float4(phosphorBackdrop(in.uv, u.time), 1.0);
}
