// The Authentic renderer: draws the game's GPU primitives into the native
// VRAM on the CPU, by the PlayStation's rules (psx-spx "GPU"): 15-bit
// pixels, textures through CLUTs and the texture window, the four
// semi-transparency modes, dithering, the mask bit, the drawing area and
// offset, the size limits. It runs on the game thread as each ordering
// table entry is processed, so VRAM is exact for the game's own reads
// (StoreImage, render-to-texture) and is the reference for the D3D11
// renderer.

#scope_file

Draw_State :: struct {
    tex_x, tex_y: s64;       // texture page base
    tex_depth:    s64;       // 0 4-bit, 1 8-bit, 2 15-bit
    semi_mode:    s64;
    dither:       bool;
    clut_x, clut_y: s64;
    win_mask_x, win_mask_y, win_off_x, win_off_y: u32;
    clip_x0, clip_y0, clip_x1, clip_y1: s64;   // inclusive
    off_x, off_y: s64;
    set_mask, check_mask: bool;
}

DITHER :: s32.[
    -4,  0, -3,  1,
     2, -2,  3, -1,
    -3,  1, -4,  0,
     3, -1,  2, -2,
];

iabs :: inline (v: s64) -> s64 { return ifx v < 0 then -v else v; }
sx11 :: inline (v: u32) -> s64 { return ((cast(s64) v & 0x7FF) << 53) >> 53; }

state_from :: (g: *Gpu) -> Draw_State {
    s: Draw_State;
    tp := g.texpage;
    s.tex_x = cast(s64) (tp & 0xF) * 64;
    s.tex_y = cast(s64) ((tp >> 4) & 1) * 256;
    s.semi_mode = cast(s64) ((tp >> 5) & 3);
    s.tex_depth = cast(s64) ((tp >> 7) & 3);
    s.dither = ((tp >> 9) & 1) != 0;
    tw := g.texwindow;
    s.win_mask_x = (tw & 0x1F) * 8;
    s.win_mask_y = ((tw >> 5) & 0x1F) * 8;
    s.win_off_x = ((tw >> 10) & 0x1F) * 8;
    s.win_off_y = ((tw >> 15) & 0x1F) * 8;
    s.clip_x0 = cast(s64) (g.area_tl & 0x3FF);
    s.clip_y0 = cast(s64) ((g.area_tl >> 10) & 0x1FF);
    s.clip_x1 = cast(s64) (g.area_br & 0x3FF);
    s.clip_y1 = cast(s64) ((g.area_br >> 10) & 0x1FF);
    s.off_x = sx11(g.offset);
    s.off_y = sx11(g.offset >> 11);
    s.set_mask = (g.mask & 1) != 0;
    s.check_mask = (g.mask & 2) != 0;
    return s;
}

// A texture page from a polygon's texpage halfword (it replaces E1's page,
// depth and semi-transparency mode).
apply_poly_page :: (s: *Draw_State, page: u32) {
    s.tex_x = cast(s64) (page & 0xF) * 64;
    s.tex_y = cast(s64) ((page >> 4) & 1) * 256;
    s.semi_mode = cast(s64) ((page >> 5) & 3);
    s.tex_depth = cast(s64) ((page >> 7) & 3);
}

texel :: inline (s: *Draw_State, u_in: u32, v_in: u32) -> u16 {
    u := ((u_in & ~s.win_mask_x) | (s.win_off_x & s.win_mask_x)) & 0xFF;
    v := ((v_in & ~s.win_mask_y) | (s.win_off_y & s.win_mask_y)) & 0xFF;
    y := s.tex_y + cast(s64) v;
    if s.tex_depth == {
      case 0;
        word := vram_at(s.tex_x + cast(s64) (u >> 2), y).*;
        index := (word >> ((u & 3) * 4)) & 0xF;
        return vram_at(s.clut_x + cast(s64) index, s.clut_y).*;
      case 1;
        word := vram_at(s.tex_x + cast(s64) (u >> 1), y).*;
        index := (word >> ((u & 1) * 8)) & 0xFF;
        return vram_at(s.clut_x + cast(s64) index, s.clut_y).*;
    }
    return vram_at(s.tex_x + cast(s64) u, y).*;
}

// One pixel. r, g, b are 8-bit (vertex color, or 128 = neutral for raw
// textures); textured: the texel to modulate.
plot :: inline (s: *Draw_State, x: s64, y: s64, r: s32, g: s32, b: s32, textured: bool, tex: u16, raw: bool, semi: bool, dither: bool) {
    dst := vram_at(x, y);
    if s.check_mask && (dst.* & 0x8000)  return;
    cr, cg, cb: s32;
    mask_bit: u16 = 0;
    blend := semi;
    if textured {
        if tex == 0  return;   // fully transparent texel
        tr := cast(s32) (tex & 0x1F);
        tg := cast(s32) ((tex >> 5) & 0x1F);
        tb := cast(s32) ((tex >> 10) & 0x1F);
        mask_bit = tex & 0x8000;
        blend = semi && mask_bit != 0;
        if raw {
            cr, cg, cb = tr << 3, tg << 3, tb << 3;
        } else {
            cr = ((tr << 3) * r) >> 7;   // shifts bind tighter than * in Jai
            cg = ((tg << 3) * g) >> 7;   // shifts bind tighter than * in Jai
            cb = ((tb << 3) * b) >> 7;   // shifts bind tighter than * in Jai
        }
    } else {
        cr, cg, cb = r, g, b;
    }
    if dither {
        d := DITHER[(y & 3) * 4 + (x & 3)];
        cr += d; cg += d; cb += d;
    }
    r5 := clamp(cr, 0, 255) >> 3;
    g5 := clamp(cg, 0, 255) >> 3;
    b5 := clamp(cb, 0, 255) >> 3;
    if blend {
        old := dst.*;
        br := cast(s32) (old & 0x1F); bg := cast(s32) ((old >> 5) & 0x1F); bb := cast(s32) ((old >> 10) & 0x1F);
        if s.semi_mode == {
          case 0; r5 = (br + r5) >> 1; g5 = (bg + g5) >> 1; b5 = (bb + b5) >> 1;
          case 1; r5 = min(cast(s32) 31, br + r5); g5 = min(cast(s32) 31, bg + g5); b5 = min(cast(s32) 31, bb + b5);
          case 2; r5 = max(cast(s32) 0, br - r5); g5 = max(cast(s32) 0, bg - g5); b5 = max(cast(s32) 0, bb - b5);
          case 3; r5 = min(cast(s32) 31, br + (r5 >> 2)); g5 = min(cast(s32) 31, bg + (g5 >> 2)); b5 = min(cast(s32) 31, bb + (b5 >> 2));
        }
    }
    out := cast(u16) (r5 | (g5 << 5) | (b5 << 10)) | mask_bit;
    if s.set_mask  out |= 0x8000;
    dst.* = out;
}

Vertex :: struct {
    x, y: s64;
    r, g, b: s32;
    u, v: s32;
}

// A triangle with the hardware's top-left fill rule (pixel centers at
// integer coordinates; the right and bottom edges are left out).
triangle :: (s: *Draw_State, a: Vertex, b: Vertex, c: Vertex, gouraud: bool, textured: bool, raw: bool, semi: bool) {
    // Size limits: the GPU skips polygons wider than 1023 or taller than 511.
    min_x := min(min(a.x, b.x), c.x); max_x := max(max(a.x, b.x), c.x);
    min_y := min(min(a.y, b.y), c.y); max_y := max(max(a.y, b.y), c.y);
    if max_x - min_x >= 1024 || max_y - min_y >= 512  return;
    area := (b.x - a.x) * (c.y - a.y) - (c.x - a.x) * (b.y - a.y);
    if area == 0  return;
    // Orient counter-clockwise.
    p0, p1, p2 := a, b, c;
    if area < 0 { p1, p2 = c, b; area = -area; }

    x0 := max(min_x, s.clip_x0); x1 := min(max_x, s.clip_x1);
    y0 := max(min_y, s.clip_y0); y1 := min(max_y, s.clip_y1);
    if x0 > x1 || y0 > y1  return;

    // Edge function E(p) for the edge from u to v; a pixel is inside when
    // all three are positive, or zero on a top-left edge.
    bias :: (u: Vertex, v: Vertex) -> s64 {
        dy := v.y - u.y; dx := v.x - u.x;
        top_left := (dy < 0) || (dy == 0 && dx > 0);
        return ifx top_left then 0 else -1;
    }
    b0 := bias(p1, p2); b1 := bias(p2, p0); b2 := bias(p0, p1);

    // Attributes: value at (x, y) = a + dx * (x - x0) + dy * (y - y0), with
    // gradients in 16.16 fixed point from the plane through the vertices.
    FRAC :: 16;
    grad :: (q0: s64, q1: s64, q2: s64, p0: Vertex, p1: Vertex, p2: Vertex, area: s64) -> s64, s64 {
        dx := ((q1 - q0) * (p2.y - p0.y) - (q2 - q0) * (p1.y - p0.y)) << FRAC;
        dy := ((q2 - q0) * (p1.x - p0.x) - (q1 - q0) * (p2.x - p0.x)) << FRAC;
        return dx / area, dy / area;
    }
    rdx, rdy := grad(p0.r, p1.r, p2.r, p0, p1, p2, area);
    gdx, gdy := grad(p0.g, p1.g, p2.g, p0, p1, p2, area);
    bdx, bdy := grad(p0.b, p1.b, p2.b, p0, p1, p2, area);
    udx, udy := grad(p0.u, p1.u, p2.u, p0, p1, p2, area);
    vdx, vdy := grad(p0.v, p1.v, p2.v, p0, p1, p2, area);
    HALF :: 1 << (FRAC - 1);
    dither := s.dither && (gouraud || (textured && !raw));

    for y: y0..y1 {
        for x: x0..x1 {
            e0 := (p2.x - p1.x) * (y - p1.y) - (p2.y - p1.y) * (x - p1.x);
            e1 := (p0.x - p2.x) * (y - p2.y) - (p0.y - p2.y) * (x - p2.x);
            e2 := (p1.x - p0.x) * (y - p0.y) - (p1.y - p0.y) * (x - p0.x);
            if e0 + b0 < 0 || e1 + b1 < 0 || e2 + b2 < 0  continue;
            ddx := x - p0.x; ddy := y - p0.y;
            r, g, bl: s32 = p0.r, p0.g, p0.b;
            if gouraud {
                r  = cast(s32) (((cast(s64) p0.r << FRAC) + rdx * ddx + rdy * ddy + HALF) >> FRAC);
                g  = cast(s32) (((cast(s64) p0.g << FRAC) + gdx * ddx + gdy * ddy + HALF) >> FRAC);
                bl = cast(s32) (((cast(s64) p0.b << FRAC) + bdx * ddx + bdy * ddy + HALF) >> FRAC);
            }
            tex: u16;
            if textured {
                u := ((cast(s64) p0.u << FRAC) + udx * ddx + udy * ddy + HALF) >> FRAC;
                v := ((cast(s64) p0.v << FRAC) + vdx * ddx + vdy * ddy + HALF) >> FRAC;
                tex = texel(s, cast,no_check(u32) u, cast,no_check(u32) v);
            }
            plot(s, x, y, r, g, bl, textured, tex, raw, semi, dither);
        }
    }
}

read_vertex :: (w: u32, s: *Draw_State) -> s64, s64 {
    return sx11(w) + s.off_x, sx11(w >> 16) + s.off_y;
}

draw_polygon :: (g: *Gpu, words: [] u32) {
    cmd := words[0];
    op := cmd >> 24;
    gouraud := (op & 0x10) != 0;
    quad := (op & 0x08) != 0;
    textured := (op & 0x04) != 0;
    semi := (op & 0x02) != 0;
    raw := (op & 0x01) != 0;
    s := state_from(g);
    n := ifx quad then 4 else 3;
    v: [4] Vertex;
    k := 1;
    for i: 0..n - 1 {
        c := ifx i == 0 || !gouraud then cmd else words[k];
        if i > 0 && gouraud  k += 1;
        v[i].r = cast(s32) (c & 0xFF); v[i].g = cast(s32) ((c >> 8) & 0xFF); v[i].b = cast(s32) ((c >> 16) & 0xFF);
        v[i].x, v[i].y = read_vertex(words[k], *s);
        k += 1;
        if textured {
            uv := words[k];
            v[i].u = cast(s32) (uv & 0xFF); v[i].v = cast(s32) ((uv >> 8) & 0xFF);
            if i == 0 { s.clut_x = cast(s64) ((uv >> 16) & 0x3F) * 16; s.clut_y = cast(s64) ((uv >> 22) & 0x1FF); }
            if i == 1  apply_poly_page(*s, uv >> 16);
            k += 1;
        }
    }
    if raw && textured { for * v { it.r = 128; it.g = 128; it.b = 128; } }
    triangle(*s, v[0], v[1], v[2], gouraud, textured, raw, semi);
    if quad  triangle(*s, v[1], v[2], v[3], gouraud, textured, raw, semi);
}

draw_rect :: (g: *Gpu, words: [] u32) {
    cmd := words[0];
    op := cmd >> 24;
    textured := (op & 0x04) != 0;
    semi := (op & 0x02) != 0;
    raw := (op & 0x01) != 0;
    s := state_from(g);
    x, y := read_vertex(words[1], *s);
    k := 2;
    u0, v0: s32;
    if textured {
        uv := words[k];
        u0 = cast(s32) (uv & 0xFF); v0 = cast(s32) ((uv >> 8) & 0xFF);
        s.clut_x = cast(s64) ((uv >> 16) & 0x3F) * 16; s.clut_y = cast(s64) ((uv >> 22) & 0x1FF);
        k += 1;
    }
    w, h: s64;
    if (op >> 3) & 3 == {
      case 0; wh := words[k]; w = cast(s64) (wh & 0x3FF); h = cast(s64) ((wh >> 16) & 0x1FF);
      case 1; w, h = 1, 1;
      case 2; w, h = 8, 8;
      case 3; w, h = 16, 16;
    }
    r := cast(s32) (cmd & 0xFF); gg := cast(s32) ((cmd >> 8) & 0xFF); b := cast(s32) ((cmd >> 16) & 0xFF);
    // The raw bit only matters for a textured rectangle: TwinBee's ranking
    // screen (TT.EXN) draws its backdrop and panel as 0x61/0x63, flat with
    // the bit set, and they came out grey (128) instead of cyan.
    if raw && textured { r, gg, b = 128, 128, 128; }
    for j: 0..h - 1 {
        py := y + j;
        if py < s.clip_y0 || py > s.clip_y1  continue;
        for i: 0..w - 1 {
            px := x + i;
            if px < s.clip_x0 || px > s.clip_x1  continue;
            tex: u16;
            if textured  tex = texel(*s, cast,no_check(u32) (u0 + cast(s32) i), cast,no_check(u32) (v0 + cast(s32) j));
            plot(*s, px, py, r, gg, b, textured, tex, raw, semi, false);   // rectangles never dither
        }
    }
}

draw_line :: (g: *Gpu, words: [] u32) {
    cmd := words[0];
    op := cmd >> 24;
    gouraud := (op & 0x10) != 0;
    poly := (op & 0x08) != 0;
    semi := (op & 0x02) != 0;
    s := state_from(g);
    pts: [16] Vertex;
    count := 0;
    k := 1;
    c := cmd;
    while k < words.count && count < 16 {
        if poly && count >= 2 && (words[k] & 0xF000_F000) == 0x5000_5000  break;
        if count > 0 && gouraud { c = words[k]; k += 1; if k >= words.count  break; }
        pts[count].r = cast(s32) (c & 0xFF); pts[count].g = cast(s32) ((c >> 8) & 0xFF); pts[count].b = cast(s32) ((c >> 16) & 0xFF);
        pts[count].x, pts[count].y = read_vertex(words[k], *s);
        k += 1;
        count += 1;
        if !poly && count == 2  break;
    }
    dither := s.dither && gouraud;
    for i: 0..count - 2 {
        a, b := pts[i], pts[i + 1];
        dx := b.x - a.x; dy := b.y - a.y;
        if iabs(dx) >= 1024 || iabs(dy) >= 512  continue;
        steps := max(iabs(dx), iabs(dy));
        for t: 0..steps {
            px := a.x + (ifx steps then dx * t / steps else 0);
            py := a.y + (ifx steps then dy * t / steps else 0);
            if px < s.clip_x0 || px > s.clip_x1 || py < s.clip_y0 || py > s.clip_y1  continue;
            r, gg, bb := a.r, a.g, a.b;
            if gouraud && steps {
                r  = a.r + cast(s32) ((b.r - a.r) * t / steps);
                gg = a.g + cast(s32) ((b.g - a.g) * t / steps);
                bb = a.b + cast(s32) ((b.b - a.b) * t / steps);
            }
            plot(*s, px, py, r, gg, bb, false, 0, false, semi, dither);
        }
    }
}

#scope_export

soft_draw :: (g: *Gpu, words: [] u32) {
    op := words[0] >> 24;
    if op >= 0x20 && op < 0x40       draw_polygon(g, words);
    else if op >= 0x40 && op < 0x60  draw_line(g, words);
    else if op >= 0x60 && op < 0x80  draw_rect(g, words);
}
