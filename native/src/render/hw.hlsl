// The D3D11 high-resolution renderer: the game's primitives drawn into a
// VRAM-sized render target at N times the resolution (docs/native-port.md).
// Textures and CLUTs are read from the frame's VRAM (R16_UINT, the
// Authentic renderer's), so 4/8-bit textures, the texture window and
// transparency follow the PlayStation's rules; the four semi-transparency
// modes are blend states.

Texture2D<uint> vram      : register(t0);   // the frame's VRAM (texture source)
Texture2D<uint> load_tex  : register(t1);   // pixels of LoadImage writes

cbuffer PassInfo : register(b0) {
    uint pass_kind;     // 0 opaque texels, 1 semi-transparent texels, 2 load copy
    uint3 pad;
};

struct VS_In {
    float2 pos   : POSITION;    // VRAM coordinates (drawing offset applied)
    float4 color : COLOR;       // 0-255
    float2 uv    : TEXCOORD0;   // texel coordinates
    uint4  info  : INFO;        // x: clut, y: texture page, z: flags, w: texture window
};

struct VS_Out {
    float4 pos   : SV_Position;
    float4 color : COLOR;
    float2 uv    : TEXCOORD0;
    nointerpolation uint4 info : INFO;
};

VS_Out vs_main(VS_In i) {
    VS_Out o;
    o.pos = float4(i.pos.x / 512.0 - 1.0, 1.0 - i.pos.y / 256.0, 0, 1);
    o.color = i.color;
    o.uv = i.uv;
    o.info = i.info;
    return o;
}

// flags: bit 0 textured, 1 raw (no modulation), 2-3 depth, 4 semi-transparent primitive
uint fetch_texel(uint4 info, float2 uv_f) {
    int2 uv = int2(floor(uv_f + 0.0001)) & 255;
    uint mx = (info.w & 0x1F) * 8, my = ((info.w >> 5) & 0x1F) * 8;
    uint ox = ((info.w >> 10) & 0x1F) * 8, oy = ((info.w >> 15) & 0x1F) * 8;
    uint u = ((uint(uv.x) & ~mx) | (ox & mx)) & 255;
    uint v = ((uint(uv.y) & ~my) | (oy & my)) & 255;
    uint tx = info.y & 0xFFFF, ty = info.y >> 16;
    uint cx = info.x & 0xFFFF, cy = info.x >> 16;
    uint depth = (info.z >> 2) & 3;
    if (depth == 0) {
        uint w = vram.Load(int3((tx + (u >> 2)) & 1023, (ty + v) & 511, 0));
        uint index = (w >> ((u & 3) * 4)) & 15;
        return vram.Load(int3((cx + index) & 1023, cy & 511, 0));
    }
    if (depth == 1) {
        uint w = vram.Load(int3((tx + (u >> 1)) & 1023, (ty + v) & 511, 0));
        uint index = (w >> ((u & 1) * 8)) & 255;
        return vram.Load(int3((cx + index) & 1023, cy & 511, 0));
    }
    return vram.Load(int3((tx + u) & 1023, (ty + v) & 511, 0));
}

float3 color15(uint c) {
    return float3(c & 31, (c >> 5) & 31, (c >> 10) & 31) * 8.0;
}

float4 ps_main(VS_Out i) : SV_Target {
    if (pass_kind == 2) {
        uint c = load_tex.Load(int3(int2(floor(i.uv)) & int2(1023, 511), 0));
        return float4(color15(c) / 255.0, 1);
    }
    uint flags = i.info.z;
    bool textured = (flags & 1) != 0;
    bool semi = (flags & 16) != 0;
    float3 c = i.color.rgb;
    if (textured) {
        uint t = fetch_texel(i.info, i.uv);
        if (t == 0) discard;
        bool semi_texel = semi && (t & 0x8000) != 0;
        if ((pass_kind == 1) != semi_texel) discard;
        float3 tc = color15(t);
        c = (flags & 2) ? tc : min(tc * c / 128.0, 255.0);
    } else {
        if ((pass_kind == 1) != semi) discard;
    }
    // The PlayStation keeps 5 bits per channel.
    c = floor(clamp(c, 0, 255) / 8.0) * 8.0;
    return float4(c / 255.0, 1);
}
