// The CRT beam simulator on macOS: beam.hlsl in the Metal Shading Language
// (beam_metal.jai runs it); keep the two in step.
//
// The CRT beam simulator (docs/native-port.md "CRT beam simulator"): on a
// display of 120 Hz or more, each refresh lights only the band of the
// picture a CRT's beam would be drawing then, and lets what it drew fade
// like a phosphor, so motion is as clear as on a tube, not held and
// smeared over the whole frame.
//
// One pass over the finished picture (the game's frame through the TV,
// at the window's size), once per refresh. `newest` is the game frame being
// scanned this CRT frame, `older` the one before (its fading tail). `fph`
// is refreshes per CRT frame (2 at 120 Hz, 2.41 at 144 Hz), `raster` how
// far this refresh is into the CRT frame (0..1), `gain` brightness traded
// against clarity.
//
// The algorithm is Blur Busters' CRT Beam Simulator
// (https://github.com/blurbusters/crt-beam-simulator, crt-simulator.glsl,
// getPixelFromSimulatedCRT), written again here in HLSL and MSL. Please credit
// BLUR BUSTERS & TIMOTHY LOTTES. Its license:
//
// MIT License
//
// Copyright 2024 Mark Rejhon (@BlurBusters) & Timothy Lottes (@NOTimothyLottes)
//
// Permission is hereby granted, free of charge, to any person obtaining a copy
// of this software and associated documentation files (the "Software"), to deal
// in the Software without restriction, including without limitation the rights
// to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
// copies of the Software, and to permit persons to whom the Software is
// furnished to do so, subject to the following conditions:
//
// The above copyright notice and this permission notice shall be included in
// all copies or substantial portions of the Software.
//
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
// AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
// LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
// OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
// THE SOFTWARE.

#include <metal_stdlib>
using namespace metal;

struct Beam {
    float fph;      // refreshes per CRT frame
    float raster;   // this refresh's place in the CRT frame, 0..1
    float gain;     // brightness against clarity (Blur Busters' GAIN_VS_BLUR)
    float pad;
};

constant float GAMMA = 2.4;
constexpr sampler point_sampler(address::clamp_to_edge, filter::nearest);

struct VOut {
    float4 pos [[position]];
    float2 uv;
};

vertex VOut vs_main(uint id [[vertex_id]]) {
    VOut o;
    float2 p = float2((id << 1) & 2, id & 2);     // (0,0) (2,0) (0,2)
    o.pos = float4(p * float2(2, -2) + float2(-1, 1), 0, 1);
    o.uv = p;
    return o;
}

float3 to_linear(float3 c) {
    return select(c / 12.92, pow(c / 1.055 + 0.055 / 1.055, float3(GAMMA)), c > 0.04045);
}

float3 to_srgb(float3 c) {
    c = saturate(c);
    return select(c * 12.92, pow(c, float3(1.0 / GAMMA)) * 1.055 - 0.055, c > 0.0031308);
}

// How much of [a0, a1] lies in [b0, b1].
float overlap(float a0, float a1, float b0, float b1) { return max(0.0, min(a1, b1) - max(a0, b0)); }

fragment float4 ps_main(VOut i [[stage_in]], constant Beam &k [[buffer(0)]],
                        texture2d<float> newest_texture [[texture(0)]], texture2d<float> older_texture [[texture(1)]]) {
    float scale = k.fph * k.gain;
    float3 older  = to_linear(older_texture.sample(point_sampler, i.uv).rgb) * scale;
    float3 newest = to_linear(newest_texture.sample(point_sampler, i.uv).rgb) * scale;
    float tube = i.uv.y * k.fph;      // top to bottom
    float start = k.raster * k.fph;
    float3 result;
    for (int ch = 0; ch < 3; ch++) {
        result[ch] = overlap(tube - k.fph, tube - k.fph + older[ch], start, start + 1.0)
                   + overlap(tube, tube + newest[ch], start, start + 1.0);
    }
    return float4(to_srgb(result), 1);
}
