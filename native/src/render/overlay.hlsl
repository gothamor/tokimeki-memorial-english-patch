// The settings page and notifications (overlay.jai), drawn over the game in
// window pixels: rounded rectangles (a signed distance, so edges and soft
// shadows are smooth at any size), text from a coverage atlas, and plain
// triangles. The output is premultiplied.

cbuffer Screen : register(b0) {
    float4 screen;    // xy: the window's size in pixels
};

Texture2D<float> atlas : register(t0);
SamplerState atlas_sampler : register(s0);

struct VS_In {
    float2 pos   : POSITION;   // window pixels
    float2 uv    : TEXCOORD0;  // rectangle: offset from its centre (pixels); glyph: atlas coordinates
    float4 color : COLOR;      // straight alpha
    float4 shape : SHAPE;      // rectangle: half width, half height, corner radius, edge softness (pixels)
    float  kind  : KIND;       // 0 rectangle, 1 glyph, 2 solid
};

struct VS_Out {
    float4 pos   : SV_Position;
    float2 uv    : TEXCOORD0;
    nointerpolation float4 color : COLOR;
    nointerpolation float4 shape : SHAPE;
    nointerpolation float  kind  : KIND;
};

VS_Out vs_main(VS_In i) {
    VS_Out o;
    o.pos = float4(i.pos.x / screen.x * 2 - 1, 1 - i.pos.y / screen.y * 2, 0, 1);
    o.uv = i.uv;
    o.color = i.color;
    o.shape = i.shape;
    o.kind = i.kind;
    return o;
}

float4 ps_main(VS_Out i) : SV_Target {
    float a = 1;
    if (i.kind < 0.5) {
        float r = i.shape.z;
        float2 q = abs(i.uv) - (i.shape.xy - r);
        float d = length(max(q, 0)) + min(max(q.x, q.y), 0) - r;
        a = saturate(0.5 - d / max(i.shape.w, 1));
    } else if (i.kind < 1.5) {
        a = atlas.Sample(atlas_sampler, i.uv);
    }
    a *= i.color.a;
    return float4(i.color.rgb * a, a);
}
