// The presenter (macOS): present.hlsl's twin. One full-viewport triangle
// showing the top-left rectangle of the frame texture (the Authentic
// frame); the viewport keeps the 4:3 picture, letterboxed.

#include <metal_stdlib>
using namespace metal;

struct Constants {
    float2 uv_scale;   // the shown rectangle's size, in texture coordinates
    float2 pad;
};

struct VOut {
    float4 pos [[position]];
    float2 uv;
};

vertex VOut vs_main(uint id [[vertex_id]], constant Constants &c [[buffer(0)]]) {
    VOut o;
    float2 p = float2((id << 1) & 2, id & 2);     // (0,0) (2,0) (0,2)
    o.pos = float4(p * float2(2, -2) + float2(-1, 1), 0, 1);
    o.uv = p * c.uv_scale;
    return o;
}

fragment float4 ps_main(VOut i [[stage_in]], texture2d<float> frame [[texture(0)]], sampler point_s [[sampler(0)]]) {
    return float4(frame.sample(point_s, i.uv).rgb, 1);
}
