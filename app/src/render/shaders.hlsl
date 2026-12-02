// The whole UI is instanced quads drawn by this one shader pair.
// Each instance is a shape described by a signed distance function (rounded
// rect, circle, heart, petal, ...) or an SDF glyph from the font atlas.
// Compiled at build time (app/build.jai) to vs_4_0 / ps_4_0 bytecode.

cbuffer Frame : register(b0) {
    float2 screen_size;   // render target size in pixels
    float  time;          // seconds, for animated patterns
    float  pad0;
};

Texture2D    atlas    : register(t0);
Texture2D    image    : register(t1);   // a picture (kinds 2 and 3), premultiplied RGBA
SamplerState linear_s : register(s0);
SamplerState point_s  : register(s1);

struct Instance {
    float4 quad   : QUAD;     // x0 y0 x1 y1, pixels (area to cover, before rotation)
    float4 shape  : SHAPE;    // center x, y, half width, half height
    float4 params : PARAMS;   // corner radius, border width, softness, kind
    float4 c0     : COLORA;   // fill (top) or glyph color, straight alpha
    float4 c1     : COLORB;   // fill (bottom)
    float4 c2     : COLORC;   // border or outline color
    float4 uv     : UV;       // glyph atlas rect (or the picture's) u0 v0 u1 v1
    float4 extra  : EXTRA;    // rotation (radians), variant, p1, p2
    float4 clip   : CLIP;     // x0 y0 x1 y1, pixels: nothing is drawn outside
};

struct VOut {
    float4 pos : SV_Position;
    float2 local : LOCAL;      // pixel position relative to the shape's center, unrotated
    float2 uv : TEXCOORD0;
    nointerpolation float4 shape  : SHAPE;
    nointerpolation float4 params : PARAMS;
    nointerpolation float4 c0 : COLORA;
    nointerpolation float4 c1 : COLORB;
    nointerpolation float4 c2 : COLORC;
    nointerpolation float4 extra : EXTRA;
    nointerpolation float4 clip : CLIP;
};

VOut vs_main(Instance inst, uint vid : SV_VertexID) {
    float2 t = float2(vid & 1, vid >> 1);                 // triangle strip corners
    float2 corner = lerp(inst.quad.xy, inst.quad.zw, t);
    float2 center = inst.shape.xy;
    float2 local = corner - center;
    float s, c;
    sincos(inst.extra.x, s, c);
    float2 rotated = float2(local.x * c - local.y * s, local.x * s + local.y * c) + center;

    VOut o;
    o.pos = float4(rotated / screen_size * float2(2, -2) + float2(-1, 1), 0, 1);
    o.local = local;
    o.uv = lerp(inst.uv.xy, inst.uv.zw, t);
    o.shape = inst.shape;
    o.params = inst.params;
    o.c0 = inst.c0;
    o.c1 = inst.c1;
    o.c2 = inst.c2;
    o.extra = inst.extra;
    o.clip = inst.clip;
    return o;
}

// --- Signed distance functions (negative inside), in pixels ---

float sd_round_box(float2 p, float2 half_size, float r) {
    r = min(r, min(half_size.x, half_size.y));
    float2 q = abs(p) - half_size + r;
    return length(max(q, 0)) + min(max(q.x, q.y), 0) - r;
}

float dot2(float2 v) { return dot(v, v); }

// Heart (after Inigo Quilez), fitted to the box: point at the bottom.
float sd_heart(float2 p, float2 half_size) {
    float k = half_size.y * 1.0;
    float2 q = float2(abs(p.x), -p.y) / (k * 1.62) + float2(0, 0.6);
    float d;
    if (q.y + q.x > 1.0) d = sqrt(dot2(q - float2(0.25, 0.75))) - sqrt(2.0) / 4.0;
    else d = sqrt(min(dot2(q - float2(0.0, 1.0)), dot2(q - 0.5 * max(q.x + q.y, 0.0)))) * sign(q.x - q.y);
    return d * k * 1.62;
}

float smin(float a, float b, float k) {
    float t = saturate(0.5 + 0.5 * (b - a) / k);
    return lerp(b, a, t) - k * t * (1.0 - t);
}
float smax(float a, float b, float k) { return -smin(-a, -b, k); }

// A cherry blossom (sakura) petal, tip up: a rounded teardrop, wide near the
// tip and narrowing to the base where it joined the flower, with the small
// V-shaped cleft in the tip that sakura petals have. `half_size` is the
// untumbled petal (about 1 : 1.3).
float sd_petal(float2 p, float2 half_size) {
    float w = half_size.x;
    float hy = half_size.y;
    float body = length(p - float2(0, -hy * 0.22)) - w * 0.98;   // the wide upper part
    float base = length(p - float2(0, hy * 0.80)) - w * 0.14;    // the narrow base
    float d = smin(body, base, w * 0.95);
    float top = -hy * 0.22 - w * 0.98;
    float cleft = (p.y - (top + w * 0.34) + abs(p.x) * 1.5) * 0.5547;   // a V: 1 / sqrt(1 + 1.5^2)
    return smax(d, -cleft, w * 0.07);
}

// Triangle pointing down, filling the box.
float sd_triangle_down(float2 p, float2 h) {
    float2 a = float2(-h.x, -h.y), b = float2(h.x, -h.y), c = float2(0, h.y);
    float2 e0 = b - a, e1 = c - b, e2 = a - c;
    float2 v0 = p - a, v1 = p - b, v2 = p - c;
    float2 pq0 = v0 - e0 * saturate(dot(v0, e0) / dot(e0, e0));
    float2 pq1 = v1 - e1 * saturate(dot(v1, e1) / dot(e1, e1));
    float2 pq2 = v2 - e2 * saturate(dot(v2, e2) / dot(e2, e2));
    float s = sign(e0.x * e2.y - e0.y * e2.x);
    float2 d = min(min(float2(dot(pq0, pq0), s * (v0.x * e0.y - v0.y * e0.x)),
                       float2(dot(pq1, pq1), s * (v1.x * e1.y - v1.y * e1.x))),
                       float2(dot(pq2, pq2), s * (v2.x * e2.y - v2.y * e2.x)));
    return -sqrt(d.x) * sign(d.y);
}

float sd_segment(float2 p, float2 a, float2 b) {
    float2 pa = p - a, ba = b - a;
    float h = saturate(dot(pa, ba) / dot(ba, ba));
    return length(pa - ba * h);
}

// A check mark stroke inside the box.
float sd_check(float2 p, float2 h, float width) {
    float2 a = float2(-0.62, 0.02) * h, b = float2(-0.15, 0.5) * h, c = float2(0.7, -0.5) * h;
    return min(sd_segment(p, a, b), sd_segment(p, b, c)) - width;
}

// An x stroke.
float sd_cross(float2 p, float2 h, float width) {
    return min(sd_segment(p, -h * 0.6, h * 0.6), sd_segment(p, float2(-h.x, h.y) * 0.6, float2(h.x, -h.y) * 0.6)) - width;
}

float coverage(float d, float softness);
float4 premultiply(float4 c);

// A compact disc, seen from its shiny data side. Everything stays inside the
// disc: the colour comes from where a pixel is on it.
//  - a silver mirror surface, lit from the top left, with faint grooves;
//  - two horizontal light beams that widen from the hub to the edge, soft
//    pink to lilac to blue across each, with a white glint along the middle,
//    fixed by the light: they don't turn with the disc, only a little as it
//    tilts (`tilt`);
//  - a clear plastic hub with a stacking ring and printed marks, which do
//    turn with the disc (`spin`), and a hole through the middle.
float4 shade_disc(float2 p, float R, float spin, float tilt, float alpha) {
    float rr = length(p);
    float r = rr / R;
    float outer = rr - R;
    float hole = R * 0.13 - rr;                  // > 0 inside the hole
    float d = max(outer, hole);
    float cover = coverage(d, 0);
    if (cover <= 0.0) discard;

    float a = atan2(p.y, p.x);
    float3 pink  = float3(1.00, 0.60, 0.82);
    float3 lilac = float3(0.78, 0.68, 1.00);
    float3 blue  = float3(0.52, 0.80, 1.00);

    // Mirror: bright silver, a little darker towards the rim, lit from above-left.
    float3 col = lerp(float3(0.96, 0.96, 0.99), float3(0.80, 0.82, 0.89), smoothstep(0.35, 1.0, r));
    col *= 1.0 + 0.06 * dot(normalize(p + 1e-4), float2(-0.6, -0.8)) * r;

    float data = smoothstep(R * 0.37, R * 0.37 + 1.0, rr);   // the recorded area

    // Light beams: two horizontal wedges, left and right, starting narrow at
    // the hub and widening towards the edge (their angular width is fixed,
    // so they fan out). Across each beam the colour runs from soft pink on
    // its upper side through lilac to blue on its lower side; a thin white
    // glint runs along its middle. Fixed by the light, not the spin; they
    // turn a little as the disc tilts.
    float la = a - tilt * 0.35;
    float across = sin(la);                                       // signed: -1 up .. 1 down
    float beam = pow(abs(cos(la)), 7.0);                          // the wedge
    float grow = smoothstep(0.37, 0.80, r) * (1.0 - 0.35 * smoothstep(0.85, 1.0, r));
    float3 soft_pink = float3(1.00, 0.74, 0.87);
    float side = smoothstep(-0.30, 0.30, across);                 // 0 upper .. 1 lower
    float3 beam_col = side < 0.5 ? lerp(soft_pink, lilac, side * 2.0) : lerp(lilac, blue, side * 2.0 - 1.0);
    col = lerp(col, beam_col, beam * grow * 0.78 * data);

    // Grooves: very faint rings.
    col *= 1.0 - 0.008 * data * (0.5 + 0.5 * sin(rr * 3.1));

    float glint = exp(-pow(across / 0.045, 2.0)) * smoothstep(0.40, 0.85, r) * (1.0 - smoothstep(0.88, 1.0, r));
    col = lerp(col, float3(1, 1, 1), glint * 0.75 * data);

    // The hub: clear plastic between the hole and the recorded area.
    if (r < 0.37) {
        float3 hub = lerp(float3(0.86, 0.88, 0.93), float3(0.95, 0.96, 0.99), smoothstep(0.13, 0.37, r));
        hub = lerp(hub, float3(1.0, 0.84, 0.92), 0.25);              // a hint of pink in the plastic
        float stack = 1.0 - smoothstep(0.0, 1.1, abs(rr - R * 0.27));
        hub *= 1.0 - 0.16 * stack;                                   // the stacking ring
        // Printed marks on the hub turn with the disc.
        float sa = a - spin;
        float mark = (1.0 - smoothstep(0.0, 1.0, abs(rr - R * 0.32) - R * 0.015))
                   * step(0.92, abs(cos(sa * 1.5)));
        hub = lerp(hub, float3(0.62, 0.64, 0.72), mark * 0.6);
        col = hub;
    }

    // Edges: the rim, the edge of the recorded area, the edge of the hole.
    col = lerp(col, float3(0.58, 0.60, 0.70), smoothstep(-1.6, 0.0, outer) * 0.7);
    col = lerp(col, float3(0.70, 0.72, 0.80), (1.0 - smoothstep(0.0, 1.2, abs(rr - R * 0.37))) * 0.5);
    col = lerp(col, float3(0.55, 0.57, 0.66), smoothstep(-1.6, 0.0, hole) * 0.8);
    return premultiply(float4(col, alpha * cover));
}

float coverage(float d, float softness) {
    if (softness > 0.5) return 1.0 - smoothstep(-softness, softness, d);
    return saturate(0.5 - d);
}

float4 premultiply(float4 c) { return float4(c.rgb * c.a, c.a); }

// One half of a gel link: from its end `e` along `dir` for `len` pixels,
// its radius going from `r_end` to `r_neck` (curving in like a meniscus),
// with a round drop of radius `r_drop` at its tip, melted on with `k`.
// Returns the distance; `off` and `r` are for shading.
float link_half(float2 p, float2 e, float2 dir, float len, float r_end, float r_neck, float r_drop, float k, out float2 off, out float r) {
    float2 q = p - e;
    float s = clamp(dot(q, dir), 0.0, len);
    float u = s / max(len, 1e-3);
    r = lerp(r_end, r_neck, 1.0 - (1.0 - u) * (1.0 - u));
    off = q - dir * s;
    float d = length(off) - r;
    if (s > 0.0 && s < len) {
        // Along a steep waist the distance is too short: scale it back to
        // a pixel's so its edge stays sharp.
        float slope = (r_neck - r_end) * 2.0 * (1.0 - u) / max(len, 1e-3);
        d /= sqrt(1.0 + slope * slope);
    }
    float2 tip = q - dir * len;
    float dd = length(tip) - r_drop;
    if (dd < d) { off = tip; r = r_drop; }
    return k > 0.01 ? smin(d, dd, k) : min(d, dd);
}

// A gel link (13) between two points, a = -h and b = h (h signed), like
// water between the windows: from each end a half curves in from `r_end`
// to `r_neck`. Joined (`reach` 0.5), the two halves meet in the middle: an
// hourglass. Parting (`reach` below 0.5: how far each half still reaches,
// as a part of the length), each half's tip rounds into a drop and draws
// back. Shaded as a glossy tube in c0 (middle) and c1 (sides), outlined in
// c2; with softness, a shadow in c0.
float4 shade_link(float2 p, float2 h, float r_end, float r_neck, float reach, float border, float softness, float4 c0, float4 c1, float4 c2) {
    float2 ba = 2.0 * h;
    float L = max(length(ba), 1e-3);
    float2 dir = ba / L;
    float part = saturate(1.0 - 2.0 * reach);          // 0 joined .. 1 drawn back
    float round_up = saturate(part * 5.0);             // the drops round up quickly once it parts
    // Each half pulls together into a blunt finger with a round drop at its
    // tip, a little fuller than the finger, as water does.
    float r_drop = lerp(r_neck, max(r_neck, 0.62 * r_end), round_up);
    float r_tip = lerp(r_neck, 0.9 * r_drop, round_up);
    float k = 0.6 * r_drop * round_up;
    float2 off1, off2;
    float r1, r2;
    float d1 = link_half(p, -h, dir, reach * L, r_end, r_tip, r_drop, k, off1, r1);
    float d2 = link_half(p, h, -dir, reach * L, r_end, r_tip, r_drop, k, off2, r2);
    float d = min(d1, d2);
    float2 off = d1 < d2 ? off1 : off2;
    float r = d1 < d2 ? r1 : r2;
    float cover = coverage(d, softness);
    if (cover <= 0.0) discard;
    if (softness > 0.5) return premultiply(float4(c0.rgb, c0.a * cover));

    // Across the tube: -1 .. 1, the highlight towards the top left.
    float2 n = float2(-dir.y, dir.x);
    if (n.x + n.y > 0.0) n = -n;
    float across = clamp(dot(off, n) / max(r, 1.0), -1.4, 1.4);   // by its thickness there
    float body = saturate(1.0 - across * across);
    float3 col = lerp(c1.rgb, c0.rgb, smoothstep(0.0, 1.0, body));
    col = lerp(col, float3(1, 1, 1), 0.75 * exp(-pow((across - 0.45) / 0.22, 2.0)));   // the gloss
    col = lerp(col, c1.rgb * 0.92, 0.35 * smoothstep(0.55, 1.0, -across));             // the shaded side
    float edge = 1.0 - coverage(d + border, 0.0);
    float4 color = lerp(float4(col, c0.a), c2, edge * c2.a);
    color.a = c0.a;
    return premultiply(float4(color.rgb, color.a * cover));
}

float4 ps_main(VOut i) : SV_Target {
    if (i.pos.x < i.clip.x || i.pos.y < i.clip.y || i.pos.x >= i.clip.z || i.pos.y >= i.clip.w) discard;
    float kind = i.params.w;
    float softness = i.params.z;

    if (kind > 1.5) {
        // A picture, premultiplied; c0 tints it (straight alpha). 3 keeps
        // its pixels square (no filtering).
        float4 texel = kind > 2.5 ? image.Sample(point_s, i.uv) : image.Sample(linear_s, i.uv);
        return texel * float4(i.c0.rgb * i.c0.a, i.c0.a);
    }

    if (kind > 0.5) {
        // SDF glyph. 0.5 is the outline; the atlas stores 8 px of spread
        // at its base size, so the screen-space width keeps edges crisp.
        float sd = atlas.Sample(linear_s, i.uv).r;
        float w = max(fwidth(sd) * 0.7, 0.002);
        float bias = i.extra.w;                       // > 0 makes the glyph bolder
        float alpha = smoothstep(0.5 - bias - w, 0.5 - bias + w, sd);
        float4 color = i.c0;
        float outline = i.extra.z;                    // outline width in SDF units
        if (outline > 0) {
            float o = smoothstep(0.5 - bias - outline - w, 0.5 - bias - outline + w, sd);
            color = lerp(i.c2, i.c0, alpha);
            alpha = o;
        }
        return premultiply(float4(color.rgb, color.a * alpha));
    }

    float2 p = i.local;
    float2 h = i.shape.zw;
    float radius = i.params.x;
    float border = i.params.y;
    float variant = i.extra.y;

    if (variant > 9.5 && variant < 10.5) return shade_disc(p, h.x, i.extra.z, i.extra.w, i.c0.a);
    if (variant > 12.5 && variant < 13.5) return shade_link(p, h, radius, i.extra.z, i.extra.w, border, softness, i.c0, i.c1, i.c2);

    float d;
    if      (variant < 0.5) d = sd_round_box(p, h, radius);
    else if (variant < 1.5) d = length(p / h) * min(h.x, h.y) - min(h.x, h.y);   // ellipse (approx.)
    else if (variant < 2.5) d = sd_heart(p, h);
    else if (variant < 3.5) {
        // Tumbling: p2 squashes the petal across its axis (|cos| of the tumble).
        float squash = i.extra.w > 0.0 ? max(i.extra.w, 0.08) : 1.0;   // 0 = not tumbling
        d = sd_petal(float2(p.x / squash, p.y), h) * min(1.0, squash + 0.25);
    }
    else if (variant < 4.5) d = sd_triangle_down(p, h);
    else if (variant < 5.5) d = sd_check(p, h, i.extra.z);
    else if (variant < 6.5) d = sd_cross(p, h, i.extra.z);
    else                    d = sd_round_box(p, h, radius);

    float shape_a = coverage(d, softness);
    if (shape_a <= 0.0) discard;

    if (variant > 2.5 && variant < 3.5) {
        // Petal shading, along its own axis (the rotation happened in the vertex
        // shader): pale at the tip, pinker towards the base, a faint vein down
        // the middle, a lighter translucent rim, and the paler back side
        // showing when it has tumbled over (p1).
        float squash = i.extra.w > 0.0 ? max(i.extra.w, 0.08) : 1.0;   // 0 = not tumbling
        float2 q = float2(p.x / squash, p.y);
        float along = saturate((q.y + h.y) / (2.0 * h.y));          // 0 tip .. 1 base
        float3 col = lerp(i.c0.rgb, i.c1.rgb, smoothstep(0.30, 1.0, along));
        float vein = (1.0 - smoothstep(0.0, h.x * 0.08, abs(q.x))) * smoothstep(0.35, 0.95, along);
        col = lerp(col, i.c1.rgb * 0.88, vein * 0.35);
        float rim = smoothstep(-h.x * 0.40, 0.0, sd_petal(q, h));
        col = lerp(col, float3(1.0, 0.98, 0.99), rim * 0.32);
        col = lerp(col, float3(1.0, 0.96, 0.97), i.extra.z);
        // A thin rose line just inside the outline gives it definition on
        // the pale pink backdrop.
        // (Faded out as it turns edge-on, where a line that thin would alias.)
        float edge = smoothstep(-1.6, -0.2, d) * (softness > 0.5 ? 0.4 : 1.0) * smoothstep(0.12, 0.45, squash);
        col = lerp(col, i.c1.rgb * float3(0.97, 0.80, 0.87), edge * 0.5);
        return premultiply(float4(col, i.c0.a * shape_a));
    }

    // Vertical gradient between c0 (top) and c1 (bottom).
    float g = saturate((p.y + h.y) / max(2.0 * h.y, 1.0));
    float4 fill = lerp(i.c0, i.c1, g);

    if (variant > 6.5 && variant < 7.5) {
        // Moving diagonal stripes (progress bar).
        float stripe = frac((p.x - p.y) / i.extra.z - time * i.extra.w);
        fill.rgb = lerp(fill.rgb, i.c2.rgb, i.c2.a * smoothstep(0.45, 0.5, stripe) * (1 - smoothstep(0.95, 1.0, stripe)));
        return premultiply(float4(fill.rgb, fill.a * shape_a));
    }
    if (variant > 7.5 && variant < 8.5) {
        // Checker pattern (cell size p1).
        float2 cell = floor((p + h) / i.extra.z);
        float k = fmod(cell.x + cell.y, 2.0);
        fill = lerp(i.c0, i.c1, k);
        return premultiply(float4(fill.rgb, fill.a * shape_a));
    }
    if (variant > 10.5 && variant < 11.5) {
        // Scanlines: a 1-pixel line of c2 every p1 pixels, drifting down p2 px/s.
        float y = (p.y + h.y) - time * i.extra.w;
        float dist = abs(frac(y / i.extra.z) - 0.5) * i.extra.z;
        float line_a = saturate(1.0 - dist) * i.c2.a;
        float3 rgb = lerp(fill.rgb, i.c2.rgb, line_a / max(fill.a + line_a, 1e-4));
        return premultiply(float4(rgb, (fill.a + line_a * (1 - fill.a)) * shape_a));
    }
    if (variant > 11.5 && variant < 12.5) {
        // A floor grid in perspective, the horizon at the top edge, moving
        // towards the viewer (p1 cells across, p2 speed). Lines of c2 over
        // the fill, fading into the horizon where they'd crowd.
        float v = saturate((p.y + h.y) / (2.0 * h.y));
        float depth = 1.0 / (v + 0.04);
        float2 g2 = float2(p.x / h.x * depth * i.extra.z * 0.5, depth * i.extra.z * 0.35 + time * i.extra.w);
        float2 w = max(fwidth(g2), 1e-4);
        float2 a = abs(frac(g2 - 0.5) - 0.5) / (w * 1.2);
        float lines = (1.0 - min(min(a.x, a.y), 1.0)) * smoothstep(0.0, 0.45, v);
        float la = lines * i.c2.a;
        float3 rgb = lerp(fill.rgb, i.c2.rgb, la / max(fill.a + la, 1e-4));
        return premultiply(float4(rgb, (fill.a + la * (1 - fill.a)) * shape_a));
    }
    if (variant > 8.5 && variant < 9.5) {
        // Dashed border only, marching (dash length p1, speed p2).
        float inner = coverage(d + border, softness);
        float ring = shape_a * (1 - inner);
        float dash = step(0.5, frac((p.x + p.y) / i.extra.z + time * i.extra.w));
        return premultiply(float4(i.c2.rgb, i.c2.a * ring * dash) + float4(0, 0, 0, 0)) + premultiply(float4(fill.rgb, fill.a * inner));
    }

    if (border > 0) {
        float inner = coverage(d + border, softness);
        float4 color = lerp(i.c2, fill, inner);
        return premultiply(float4(color.rgb, color.a * shape_a));
    }
    return premultiply(float4(fill.rgb, fill.a * shape_a));
}
