// The CRT display (present_d3d11.jai, docs/native-port.md "CRT display"):
// the picture as a 1995 Japanese TV showed it. Presentation only: the
// Authentic frame, screenshots and VRAM are never changed.
//
// Passes, each a full-target triangle (vs_main):
//   ps_source    console grid (w x h): the shown picture.
//   ps_signal    RGB / S-Video: the video signal's bandwidth, Y and I/Q
//                low-passed separately (sigmas from the GPU's dot clock).
//   ps_encode,   composite (4x horizontal oversampling): Y + C on the NTSC
//   ps_decode    subcarrier, whose period is 15 / dot-clock divider console
//                pixels and whose phase flips each line and each frame; the
//                TV demodulates I/Q and subtracts the re-modulated chroma.
//   ps_phosphor  the CRT's gamma (linear light) and phosphor afterglow.
//   ps_blur_h/v  the glass's glow (halation and bloom), console grid.
//   ps_hline     each scanline reconstructed horizontally at the output
//                width (the beam spot).
//   ps_screen    curvature, overscan, the scanline beams (wider when
//                brighter), the phosphor mask, glow, vignette, the tube's
//                phosphors and white point to sRGB.
// Our own implementation of the published techniques (no code from GPL
// shaders).

Texture2D<float4> tex0 : register(t0);
Texture2D<float4> tex1 : register(t1);
SamplerState border_sampler : register(s0);   // linear, black outside

cbuffer Crt : register(b0) {
    float4 src;      // w: frame parity
    float4 grid;     // x, y: console w, h; z: signal width; w: signal texels per console pixel
    float4 signal;   // x: subcarrier period (console pixels); y: luma sigma (px); z: chroma sigma (px)
    float4 beam;     // x, y: beam sigma dark, bright (lines); z: spot sigma (console px); w: energy
    float4 glow;     // x: sigma (console px); y: halation; z: bloom; w: persistence
    float4 mask;     // x: kind (0 none, 1 grille 3 px, 2 grille 2 px, 3 slot 3 px, 4 slot 2 px, 5 dot 6 px, 6 dot 3 px); y: strength; z: compensation
    float4 geom;     // x, y: curvature; z: overscan; w: corner radius
    float4 view;     // x, y: picture size (output px); z: vignette; w: CRT gamma
    float4 color_r;  // the tube's RGB to linear sRGB, by rows
    float4 color_g;
    float4 color_b;
    float4 misc;     // x: noise seed
    float4 conv;     // misconvergence: xy the red beam's offset, zw the blue one's (console pixels, lines)
    float4 rf;       // RF: x ghost delay (console pixels), y ghost strength, z snow; w: game frame (snow seed)
};

// A hash in [0, 1) (snow, dithering noise).
float hash(float2 p, float seed) {
    return frac(sin(dot(p, float2(12.9898, 78.233)) + seed * 0.618) * 43758.5453);
}

static const float PI = 3.14159265;

struct VS_Out {
    float4 pos : SV_Position;
    float2 uv  : TEXCOORD0;   // 0..1 across the target (or the picture)
};

VS_Out vs_main(uint id : SV_VertexID) {
    VS_Out o;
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

// Out-of-range Loads return 0: outside the picture the signal is black.
float4 ps_source(VS_Out i) : SV_Target {
    return float4(tex0.Load(int3(int2(i.pos.xy), 0)).rgb, 1);
}

float4 ps_signal(VS_Out i) : SV_Target {
    int2 p = int2(i.pos.xy);
    float ky = -0.5 / max(signal.y * signal.y, 1e-4);
    float kc = -0.5 / max(signal.z * signal.z, 1e-4);
    float3 sum = 0;
    float2 ws = 0;
    [unroll] for (int k = -6; k <= 6; k++) {
        float3 yiq = rgb_to_yiq(tex0.Load(int3(p.x + k, p.y, 0)).rgb);
        float wy = exp(ky * k * k), wc = exp(kc * k * k);
        sum += yiq * float3(wy, wc, wc);
        ws += float2(wy, wc);
    }
    return float4(yiq_to_rgb(sum / float3(ws.x, ws.y, ws.y)), 1);
}

// The subcarrier's phase at a signal texel position: the cycles so far on
// the line, plus half a cycle per line and per frame (227.5 cycles a line).
float carrier_phase(float x, float row) {
    float cycles = x / grid.w / signal.x + 0.5 * (row + src.w);
    return 2 * PI * frac(cycles);
}

// The composite signal at signal texel x of a row: Y and I/Q band-limited,
// C on the subcarrier.
float composite_at(float x, int row) {
    float xc = x / grid.w - 0.5;           // in console pixels, centres at integers
    float x0 = floor(xc);
    float ky = -0.5 / max(signal.y * signal.y, 1e-4);
    float kc = -0.5 / max(signal.z * signal.z, 1e-4);
    float3 sum = 0;
    float2 ws = 0;
    [unroll] for (int k = -4; k <= 5; k++) {
        float d = x0 + k - xc;
        float3 yiq = rgb_to_yiq(tex0.Load(int3(int(x0) + k, row, 0)).rgb);
        float wy = exp(ky * d * d), wc = exp(kc * d * d);
        sum += yiq * float3(wy, wc, wc);
        ws += float2(wy, wc);
    }
    float3 yiq = sum / float3(ws.x, ws.y, ws.y);
    float ph = carrier_phase(x, row);
    return yiq.x + yiq.y * cos(ph) + yiq.z * sin(ph);
}

float4 ps_encode(VS_Out i) : SV_Target {
    int row = int(i.pos.y);
    float s = composite_at(i.pos.x, row);
    // RF (the aerial socket): a reflection arriving a little later (the
    // ghost, its level kept), and snow from the tuner's noise.
    if (rf.y > 0)
        s = (s + rf.y * composite_at(i.pos.x - rf.x * grid.w, row)) / (1 + rf.y);
    if (rf.z > 0) {
        float n = hash(i.pos.xy, rf.w) + hash(i.pos.yx + 17.0, rf.w) - 1;   // triangular, -1..1
        s += rf.z * n;
    }
    return float4(s, 0, 0, 1);
}

float box_weight(float k, float width) { return saturate(width * 0.5 + 0.5 - abs(k)); }

float4 ps_decode(VS_Out i) : SV_Target {
    int2 p = int2(i.pos.xy);
    float period = signal.x * grid.w;      // in signal texels
    float2 iq = 0;
    float ws = 0;
    [unroll] for (int k = -16; k <= 16; k++) {
        float w = box_weight(k, 2 * period);   // zeros at half the subcarrier and its multiples
        float ph = carrier_phase(p.x + k + 0.5, p.y);
        iq += w * tex0.Load(int3(p.x + k, p.y, 0)).r * float2(cos(ph), sin(ph));
        ws += w;
    }
    iq *= 2 / ws;
    float ph0 = carrier_phase(i.pos.x, p.y);
    float y = tex0.Load(int3(p, 0)).r - (iq.x * cos(ph0) + iq.y * sin(ph0));
    return float4(yiq_to_rgb(float3(y, iq)), 1);
}

float4 ps_phosphor(VS_Out i) : SV_Target {
    int3 p = int3(int2(i.pos.xy), 0);
    float3 c = pow(saturate(tex0.Load(p).rgb), view.w);
    return float4(max(c, tex1.Load(p).rgb * glow.w), 1);
}

float4 ps_blur_h(VS_Out i) : SV_Target {
    float kk = -0.5 / (glow.x * glow.x);
    float3 sum = 0;
    float ws = 0;
    [unroll] for (int k = -8; k <= 8; k++) {
        float w = exp(kk * k * k);
        sum += w * tex0.SampleLevel(border_sampler, float2((i.pos.x + k) / grid.x, i.pos.y / grid.y), 0).rgb;
        ws += w;
    }
    return float4(sum / ws, 1);
}

float4 ps_blur_v(VS_Out i) : SV_Target {
    float kk = -0.5 / (glow.x * glow.x);
    float3 sum = 0;
    float ws = 0;
    [unroll] for (int k = -8; k <= 8; k++) {
        float w = exp(kk * k * k);
        sum += w * tex0.SampleLevel(border_sampler, float2(i.pos.x / grid.x, (i.pos.y + k) / grid.y), 0).rgb;
        ws += w;
    }
    return float4(sum / ws, 1);
}

float4 ps_hline(VS_Out i) : SV_Target {
    int row = int(i.pos.y);
    float xs = i.uv.x * grid.z - 0.5;      // in signal texels
    float x0 = floor(xs), fx = xs - x0;
    float sigma = beam.z * grid.w;
    float kk = -0.5 / max(sigma * sigma, 1e-4);
    float3 sum = 0;
    float ws = 0;
    [unroll] for (int k = -5; k <= 6; k++) {
        float d = k - fx;
        float w = exp(kk * d * d);
        sum += w * tex0.Load(int3(int(x0) + k, row, 0)).rgb;
        ws += w;
    }
    return float4(sum / max(ws, 1e-6), 1);
}

float2 warp(float2 uv) {
    float2 c = uv * 2 - 1;
    c *= 1 + float2(c.y * c.y * geom.x, c.x * c.x * geom.y);
    return c * 0.5 + 0.5;
}

// The tube's edge: a rounded rectangle, antialiased over one output pixel.
float tube_edge(float2 uv) {
    float2 q = abs(uv * 2 - 1) - (1 - geom.w);
    float dist = length(max(q, 0)) + min(max(q.x, q.y), 0) - geom.w;
    return saturate(0.5 - dist * view.y * 0.5);
}

float3 mask_at(float2 pos) {
    int kind = int(mask.x);
    if (kind == 0) return 1;
    int x = int(pos.x), y = int(pos.y);
    float3 m;
    float mean;
    if (kind >= 5) {
        // Dot (delta) mask, a shadow mask of round holes: rows of R G B
        // dots, each row shifted by half a triad against the last.
        int width = kind == 5 ? 2 : 1;      // pixels per phosphor dot, and per row of dots
        int shift = ((y / width) % 2) * (3 * width / 2);
        int k = ((x + shift) / width) % 3;
        m = float3(k == 0, k == 1, k == 2);
        float dark = 1 - mask.y;
        return lerp(dark, 1, m) / lerp(1, lerp(dark, 1, 1.0 / 3), mask.z);
    }
    if (kind == 1 || kind == 3) {
        int k = x % 3;
        m = float3(k == 0, k == 1, k == 2);
        mean = 1.0 / 3;
    } else {
        m = (x % 2 == 0) ? float3(1, 0, 1) : float3(0, 1, 0);
        mean = 0.5;
    }
    if (kind >= 3) {   // slot mask: a dark row every 4, staggered between neighbouring triads
        int width = kind == 3 ? 3 : 2;
        int col = (x / width) % 2;
        if ((y + col * 2) % 4 == 0) m = 0;
        mean *= 0.75;
    }
    float dark = 1 - mask.y;
    return lerp(dark, 1, m) / lerp(1, lerp(dark, 1, mean), mask.z);
}

float3 srgb_encode(float3 c) {
    return lerp(12.92 * c, 1.055 * pow(c, 1 / 2.4) - 0.055, step(0.0031308, c));
}

// The scanline beams at uv (console picture 0..1): the four nearest
// scanlines, already reconstructed horizontally, as Gaussian beams of
// constant energy, wider when brighter, averaged over three points of the
// output pixel (dy lines apart) so no beat pattern appears.
float3 beams(float2 uv, float dy) {
    float ys = uv.y * grid.y - 0.5;
    float l0 = floor(ys);
    float3 lines[4];
    [unroll] for (int k = 0; k < 4; k++) {
        float r = l0 - 1 + k;
        lines[k] = (r >= 0 && r < grid.y) ? tex0.SampleLevel(border_sampler, float2(uv.x, (r + 0.5) / grid.y), 0).rgb : 0;
    }
    float3 c = 0;
    [unroll] for (int s = -1; s <= 1; s++) {
        float y = ys + s * dy / 3;
        [unroll] for (int k = 0; k < 4; k++) {
            float d = y - (l0 - 1 + k);
            float3 sigma = lerp(beam.x, beam.y, sqrt(lines[k]));
            c += lines[k] * exp(-0.5 * d * d / (sigma * sigma)) / (sigma * 2.5066283);
        }
    }
    return c * beam.w / 3;
}

float4 ps_screen(VS_Out i) : SV_Target {
    float2 tube = warp(i.uv);
    float2 uv = 0.5 + (tube - 0.5) * (1 - geom.z);
    float dy = abs(ddy(uv.y * grid.y));    // lines per output pixel
    float3 c = beams(uv, dy);
    // Misconvergence (a worn set): the red and blue beams land a little
    // off the green one, so edges get colour fringes.
    if (any(conv != 0)) {
        float2 px = 1 / grid.xy;
        c.r = beams(uv + conv.xy * px, dy).r;
        c.b = beams(uv + conv.zw * px, dy).b;
    }

    // Halation moves light around in the glass (it doesn't add any); bloom
    // spills the brightest light past the mask.
    float3 g = tex1.SampleLevel(border_sampler, uv, 0).rgb;
    c = lerp(c, g, glow.y);
    c *= mask_at(i.pos.xy);
    c += g * g * glow.z;

    c = max(float3(dot(color_r.xyz, c), dot(color_g.xyz, c), dot(color_b.xyz, c)), 0);
    float2 v = tube * (1 - tube);
    c *= pow(saturate(16 * v.x * v.y), view.z) * tube_edge(tube);
    c = srgb_encode(saturate(c));
    float noise = frac(sin(dot(i.pos.xy, float2(12.9898, 78.233)) + misc.x) * 43758.5453);
    return float4(c + (noise - 0.5) / 255, 1);
}
