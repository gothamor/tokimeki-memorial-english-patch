// The CRT display on macOS: crt.hlsl translated to the Metal Shading
// Language, pass for pass (crt_metal.jai runs them). Keep the two in step:
// a change to one is a change to both. See crt.hlsl for what each pass does.
//
// Differences from the HLSL, all for the same picture:
// - D3D's Load outside a texture returns 0 (the signal is black outside the
//   picture); Metal's read() there is undefined, so ld() checks the bounds.
// - The border sampler (black outside) is clamp_to_zero.
// - The hashes use precise::sin, so the noise is the Windows version's
//   (Metal's default sin is the fast one).
// - The constant buffer and the textures are parameters (MSL has no
//   globals for them): CRT_ARGS / CRT_PASS hand them to the helpers, and
//   the field names below are macros for K's fields.

#include <metal_stdlib>
using namespace metal;

struct Crt {
    float4 src;      // w: frame parity
    float4 grid;     // x, y: console w, h; z: signal width; w: signal texels per console pixel
    float4 signal;   // x: subcarrier period (console pixels); y: luma sigma (px); z: chroma sigma (px)
    float4 beam;     // x, y: beam sigma dark, bright (lines); z: spot sigma (console px); w: energy
    float4 glow;     // x: sigma (console px); y: halation; z: bloom; w: persistence
    float4 mask;     // x: kind; y: strength; z: compensation
    float4 geom;     // x, y: curvature; z: overscan; w: corner radius
    float4 view;     // x, y: picture size (output px); z: vignette; w: CRT gamma
    float4 color_r;  // the tube's RGB to linear sRGB, by rows
    float4 color_g;
    float4 color_b;
    float4 misc;     // x: noise seed
    float4 conv;     // misconvergence: xy the red beam's offset, zw the blue one's
    float4 rf;       // RF: x ghost delay, y ghost strength, z snow; w: game frame (snow seed)
};

#define src     K.src
#define grid    K.grid
#define signal  K.signal
#define beam    K.beam
#define glow    K.glow
#define mask    K.mask
#define geom    K.geom
#define view    K.view
#define color_r K.color_r
#define color_g K.color_g
#define color_b K.color_b
#define misc    K.misc
#define conv    K.conv
#define rf      K.rf

#define CRT_ARGS constant Crt &K, texture2d<float> tex0, texture2d<float> tex1
#define CRT_PASS K, tex0, tex1
#define FRAGMENT(name) fragment float4 name(VOut i [[stage_in]], constant Crt &K [[buffer(0)]], \
                                            texture2d<float> tex0 [[texture(0)]], texture2d<float> tex1 [[texture(1)]])

constexpr sampler border_sampler(address::clamp_to_zero, filter::linear);
constant float PI = 3.14159265;

// D3D's Load: 0 outside the texture.
float4 ld(texture2d<float> t, int2 p) {
    if (p.x < 0 || p.y < 0 || p.x >= int(t.get_width()) || p.y >= int(t.get_height())) return float4(0);
    return t.read(uint2(p));
}

// A hash in [0, 1) (snow, dithering noise).
float hash(float2 p, float seed) {
    return fract(precise::sin(dot(p, float2(12.9898, 78.233)) + seed * 0.618) * 43758.5453);
}

struct VOut {
    float4 pos [[position]];
    float2 uv;   // 0..1 across the target (or the picture)
};

vertex VOut vs_main(uint id [[vertex_id]]) {
    VOut o;
    float2 p = float2((id << 1) & 2, id & 2);
    o.pos = float4(p * float2(2, -2) + float2(-1, 1), 0, 1);
    o.uv = p;
    return o;
}

float3 rgb_to_yiq(float3 c) {
    return float3(dot(c, float3(0.299, 0.587, 0.114)),
                  dot(c, float3(0.5959, -0.2746, -0.3213)),
                  dot(c, float3(0.2115, -0.5227, 0.3112)));
}

float3 yiq_to_rgb(float3 c) {
    return float3(dot(c, float3(1, 0.956, 0.619)),
                  dot(c, float3(1, -0.272, -0.647)),
                  dot(c, float3(1, -1.106, 1.703)));
}

FRAGMENT(ps_source) {
    return float4(ld(tex0, int2(i.pos.xy)).rgb, 1);
}

FRAGMENT(ps_signal) {
    int2 p = int2(i.pos.xy);
    float ky = -0.5 / max(signal.y * signal.y, 1e-4);
    float kc = -0.5 / max(signal.z * signal.z, 1e-4);
    float3 sum = float3(0);
    float2 ws = float2(0);
    for (int k = -6; k <= 6; k++) {
        float3 yiq = rgb_to_yiq(ld(tex0, int2(p.x + k, p.y)).rgb);
        float wy = exp(ky * k * k), wc = exp(kc * k * k);
        sum += yiq * float3(wy, wc, wc);
        ws += float2(wy, wc);
    }
    return float4(yiq_to_rgb(sum / float3(ws.x, ws.y, ws.y)), 1);
}

float carrier_phase(CRT_ARGS, float x, float row) {
    float cycles = x / grid.w / signal.x + 0.5 * (row + src.w);
    return 2 * PI * fract(cycles);
}

float composite_at(CRT_ARGS, float x, int row) {
    float xc = x / grid.w - 0.5;
    float x0 = floor(xc);
    float ky = -0.5 / max(signal.y * signal.y, 1e-4);
    float kc = -0.5 / max(signal.z * signal.z, 1e-4);
    float3 sum = float3(0);
    float2 ws = float2(0);
    for (int k = -4; k <= 5; k++) {
        float d = x0 + k - xc;
        float3 yiq = rgb_to_yiq(ld(tex0, int2(int(x0) + k, row)).rgb);
        float wy = exp(ky * d * d), wc = exp(kc * d * d);
        sum += yiq * float3(wy, wc, wc);
        ws += float2(wy, wc);
    }
    float3 yiq = sum / float3(ws.x, ws.y, ws.y);
    float ph = carrier_phase(CRT_PASS, x, row);
    return yiq.x + yiq.y * cos(ph) + yiq.z * sin(ph);
}

FRAGMENT(ps_encode) {
    int row = int(i.pos.y);
    float s = composite_at(CRT_PASS, i.pos.x, row);
    if (rf.y > 0)
        s = (s + rf.y * composite_at(CRT_PASS, i.pos.x - rf.x * grid.w, row)) / (1 + rf.y);
    if (rf.z > 0) {
        float n = hash(i.pos.xy, rf.w) + hash(i.pos.yx + 17.0, rf.w) - 1;
        s += rf.z * n;
    }
    return float4(s, 0, 0, 1);
}

float box_weight(float k, float width) { return saturate(width * 0.5 + 0.5 - abs(k)); }

FRAGMENT(ps_decode) {
    int2 p = int2(i.pos.xy);
    float period = signal.x * grid.w;
    float2 iq = float2(0);
    float ws = 0;
    for (int k = -16; k <= 16; k++) {
        float w = box_weight(k, 2 * period);
        float ph = carrier_phase(CRT_PASS, p.x + k + 0.5, p.y);
        iq += w * ld(tex0, int2(p.x + k, p.y)).r * float2(cos(ph), sin(ph));
        ws += w;
    }
    iq *= 2 / ws;
    float ph0 = carrier_phase(CRT_PASS, i.pos.x, p.y);
    float y = ld(tex0, p).r - (iq.x * cos(ph0) + iq.y * sin(ph0));
    return float4(yiq_to_rgb(float3(y, iq)), 1);
}

FRAGMENT(ps_phosphor) {
    int2 p = int2(i.pos.xy);
    float3 c = pow(saturate(ld(tex0, p).rgb), view.w);
    return float4(max(c, ld(tex1, p).rgb * glow.w), 1);
}

FRAGMENT(ps_blur_h) {
    float kk = -0.5 / (glow.x * glow.x);
    float3 sum = float3(0);
    float ws = 0;
    for (int k = -8; k <= 8; k++) {
        float w = exp(kk * k * k);
        sum += w * tex0.sample(border_sampler, float2((i.pos.x + k) / grid.x, i.pos.y / grid.y), level(0)).rgb;
        ws += w;
    }
    return float4(sum / ws, 1);
}

FRAGMENT(ps_blur_v) {
    float kk = -0.5 / (glow.x * glow.x);
    float3 sum = float3(0);
    float ws = 0;
    for (int k = -8; k <= 8; k++) {
        float w = exp(kk * k * k);
        sum += w * tex0.sample(border_sampler, float2(i.pos.x / grid.x, (i.pos.y + k) / grid.y), level(0)).rgb;
        ws += w;
    }
    return float4(sum / ws, 1);
}

FRAGMENT(ps_hline) {
    int row = int(i.pos.y);
    float xs = i.uv.x * grid.z - 0.5;
    float x0 = floor(xs), fx = xs - x0;
    float sigma = beam.z * grid.w;
    float kk = -0.5 / max(sigma * sigma, 1e-4);
    float3 sum = float3(0);
    float ws = 0;
    for (int k = -5; k <= 6; k++) {
        float d = k - fx;
        float w = exp(kk * d * d);
        sum += w * ld(tex0, int2(int(x0) + k, row)).rgb;
        ws += w;
    }
    return float4(sum / max(ws, 1e-6), 1);
}

float2 warp(CRT_ARGS, float2 uv) {
    float2 c = uv * 2 - 1;
    c *= 1 + float2(c.y * c.y * geom.x, c.x * c.x * geom.y);
    return c * 0.5 + 0.5;
}

float tube_edge(CRT_ARGS, float2 uv) {
    float2 q = abs(uv * 2 - 1) - (1 - geom.w);
    float dist = length(max(q, float2(0))) + min(max(q.x, q.y), 0.0) - geom.w;
    return saturate(0.5 - dist * view.y * 0.5);
}

float3 mask_at(CRT_ARGS, float2 pos) {
    int kind = int(mask.x);
    if (kind == 0) return float3(1);
    int x = int(pos.x), y = int(pos.y);
    float3 m;
    float mean;
    if (kind >= 5) {
        int width = kind == 5 ? 2 : 1;
        int shift = ((y / width) % 2) * (3 * width / 2);
        int k = ((x + shift) / width) % 3;
        m = float3(float(k == 0), float(k == 1), float(k == 2));
        float dark = 1 - mask.y;
        return mix(float3(dark), float3(1), m) / mix(1.0, mix(dark, 1.0, 1.0 / 3), mask.z);
    }
    if (kind == 1 || kind == 3) {
        int k = x % 3;
        m = float3(float(k == 0), float(k == 1), float(k == 2));
        mean = 1.0 / 3;
    } else {
        m = (x % 2 == 0) ? float3(1, 0, 1) : float3(0, 1, 0);
        mean = 0.5;
    }
    if (kind >= 3) {
        int width = kind == 3 ? 3 : 2;
        int col = (x / width) % 2;
        if ((y + col * 2) % 4 == 0) m = float3(0);
        mean *= 0.75;
    }
    float dark = 1 - mask.y;
    return mix(float3(dark), float3(1), m) / mix(1.0, mix(dark, 1.0, mean), mask.z);
}

float3 srgb_encode(float3 c) {
    return mix(12.92 * c, 1.055 * pow(c, float3(1 / 2.4)) - 0.055, step(float3(0.0031308), c));
}

float3 beams(CRT_ARGS, float2 uv, float dy) {
    float ys = uv.y * grid.y - 0.5;
    float l0 = floor(ys);
    float3 lines[4];
    for (int k = 0; k < 4; k++) {
        float r = l0 - 1 + k;
        lines[k] = (r >= 0 && r < grid.y) ? tex0.sample(border_sampler, float2(uv.x, (r + 0.5) / grid.y), level(0)).rgb : float3(0);
    }
    float3 c = float3(0);
    for (int s = -1; s <= 1; s++) {
        float y = ys + s * dy / 3;
        for (int k = 0; k < 4; k++) {
            float d = y - (l0 - 1 + k);
            float3 sigma = mix(float3(beam.x), float3(beam.y), sqrt(lines[k]));
            c += lines[k] * exp(-0.5 * d * d / (sigma * sigma)) / (sigma * 2.5066283);
        }
    }
    return c * beam.w / 3;
}

FRAGMENT(ps_screen) {
    float2 tube = warp(CRT_PASS, i.uv);
    float2 uv = 0.5 + (tube - 0.5) * (1 - geom.z);
    float dy = abs(dfdy(uv.y * grid.y));
    float3 c = beams(CRT_PASS, uv, dy);
    if (any(conv != 0)) {
        float2 px = 1 / grid.xy;
        c.r = beams(CRT_PASS, uv + conv.xy * px, dy).r;
        c.b = beams(CRT_PASS, uv + conv.zw * px, dy).b;
    }
    float3 g = tex1.sample(border_sampler, uv, level(0)).rgb;
    c = mix(c, g, glow.y);
    c *= mask_at(CRT_PASS, i.pos.xy);
    c += g * g * glow.z;

    c = max(float3(dot(color_r.xyz, c), dot(color_g.xyz, c), dot(color_b.xyz, c)), float3(0));
    float2 v = tube * (1 - tube);
    c *= pow(saturate(16 * v.x * v.y), view.z) * tube_edge(CRT_PASS, tube);
    c = srgb_encode(saturate(c));
    float noise = fract(precise::sin(dot(i.pos.xy, float2(12.9898, 78.233)) + misc.x) * 43758.5453);
    return float4(c + (noise - 0.5) / 255, 1);
}
