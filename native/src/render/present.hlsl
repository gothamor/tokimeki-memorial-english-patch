// The presenter: one full-viewport triangle showing the top-left rectangle
// of the frame texture (the Authentic frame). The viewport keeps the 4:3
// picture, letterboxed.

Texture2D    frame_texture : register(t0);
SamplerState frame_sampler : register(s0);

cbuffer Frame : register(b0) {
    float2 uv_scale;    // the shown rectangle's size, in texture coordinates
    float2 pad;
};

struct VS_Out {
    float4 pos : SV_Position;
    float2 uv  : TEXCOORD0;
};

VS_Out vs_main(uint id : SV_VertexID) {
    VS_Out o;
    float2 p = float2((id << 1) & 2, id & 2);     // (0,0) (2,0) (0,2)
    o.pos = float4(p * float2(2, -2) + float2(-1, 1), 0, 1);
    o.uv = p * uv_scale;
    return o;
}

float4 ps_main(VS_Out i) : SV_Target {
    return float4(frame_texture.Sample(frame_sampler, i.uv).rgb, 1);
}
