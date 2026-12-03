// overlay.hlsl's twin for Metal (overlay_metal.jai): the notifications,
// the fast-forward badge and tkn's "Paused" card, drawn over the game in
// window pixels: rounded rectangles (a signed distance, so edges and soft
// shadows are smooth at any size), text from a coverage atlas, and plain
// triangles. The output is premultiplied.

#include <metal_stdlib>
using namespace metal;

struct Vertex {                 // overlay.jai's Ov_Vertex, 52 bytes
    packed_float2 pos;          // window pixels
    packed_float2 uv;           // rectangle: offset from its centre (pixels); glyph: atlas coordinates
    packed_float4 color;        // straight alpha
    packed_float4 shape;        // rectangle: half width, half height, corner radius, edge softness (pixels)
    float kind;                 // 0 rectangle, 1 glyph, 2 solid
};

struct VS_Out {
    float4 pos [[position]];
    float2 uv;
    float4 color [[flat]];
    float4 shape [[flat]];
    float  kind  [[flat]];
};

vertex VS_Out vs_main(uint id [[vertex_id]], const device Vertex *verts [[buffer(0)]], constant float4 &screen [[buffer(1)]]) {
    Vertex i = verts[id];
    VS_Out o;
    o.pos = float4(i.pos[0] / screen.x * 2 - 1, 1 - i.pos[1] / screen.y * 2, 0, 1);
    o.uv = float2(i.uv);
    o.color = float4(i.color);
    o.shape = float4(i.shape);
    o.kind = i.kind;
    return o;
}

fragment float4 ps_main(VS_Out i [[stage_in]], texture2d<float> atlas [[texture(0)]]) {
    constexpr sampler atlas_sampler(address::clamp_to_edge, filter::nearest);   // glyphs sit on whole pixels at their own size
    float a = 1;
    if (i.kind < 0.5) {
        float r = i.shape.z;
        float2 q = abs(i.uv) - (i.shape.xy - r);
        float d = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
        a = saturate(0.5 - d / max(i.shape.w, 1.0));
    } else if (i.kind < 1.5) {
        a = atlas.sample(atlas_sampler, i.uv).r;
    }
    a *= i.color.a;
    return float4(i.color.rgb * a, a);
}
