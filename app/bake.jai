// Build-time asset baking, run by build.jai (never part of the app):
//   - an SDF glyph atlas from the subset M PLUS Rounded 1c fonts (FreeType)
//   - the HLSL shaders compiled to bytecode (d3dcompiler; SPIR-V with glslc
//     on Linux, native/shaders.jai)
// The app embeds the results, so it needs no font or shader compiler at run time.

#import "freetype";
#import "Math";
#if OS == .WINDOWS {
    #import "Windows";
    #import "d3d_compiler";
}

FONT_BASE_SIZE :: 40;   // pixels at which glyphs are rasterized
FONT_SPREAD    :: 8;    // FreeType's default SDF spread, in pixels
ATLAS_WIDTH    :: 1024;

Font_Spec :: struct {
    file: string;
    sets: [] string;    // names of character sets to include
}

ASCII_PUNCT :: " !\"#$%&'()*+,-./0123456789:;<=>?@ABCDEFGHIJKLMNOPQRSTUVWXYZ[\\]^_`abcdefghijklmnopqrstuvwxyz{|}~";
EXTRA_PUNCT :: "–—‘’“”…•·←→↑↓○×♥♡♪★☆✓✕▼▶「」『』、。～〜ー・";
KANJI       :: "英語版日本語選択完了";

codepoints_for :: (sets: [] string) -> [..] u32 {
    out: [..] u32;
    add_string :: (out: *[..] u32, s: string) {
        t := s;
        while t.count {
            cp, n := decode_utf8(t);
            array_add_if_unique(out, cp);
            advance(*t, n);
        }
    }
    for sets {
        if it == {
          case "ascii";  add_string(*out, ASCII_PUNCT);
          case "latin1"; for cp: 0xA0..0xFF  array_add_if_unique(*out, cast(u32) cp);
          case "punct";  add_string(*out, EXTRA_PUNCT);
          case "kana";
            for cp: 0x3041..0x3096  array_add_if_unique(*out, cast(u32) cp);
            for cp: 0x30A1..0x30FA  array_add_if_unique(*out, cast(u32) cp);
          case "kanji";  add_string(*out, KANJI);
        }
    }
    return out;
}

decode_utf8 :: (s: string) -> u32, s64 {
    b0 := cast(u32) s[0];
    if b0 < 0x80  return b0, 1;
    b1 := cast(u32) s[1] & 0x3F;
    if (b0 & 0xE0) == 0xC0  return ((b0 & 0x1F) << 6) | b1, 2;
    b2 := cast(u32) s[2] & 0x3F;
    if (b0 & 0xF0) == 0xE0  return ((b0 & 0x0F) << 12) | (b1 << 6) | b2, 3;
    b3 := cast(u32) s[3] & 0x3F;
    return ((b0 & 0x07) << 18) | (b1 << 12) | (b2 << 6) | b3, 4;
}

Baked_Glyph :: struct {
    codepoint: u32;
    x, y, w, h: u16;           // in the atlas
    left, top: s16;            // bitmap offset from the pen position (top is up)
    advance: float32;          // in pixels at FONT_BASE_SIZE
    pixels: [] u8;
}

// Atlas file layout (little-endian), read by render/text.jai:
//   u32 magic 'TKFA', u32 width, u32 height, u32 base size, u32 spread, u32 font count
//   per font: f32 ascender, f32 descender, f32 line height, u32 glyph count, u32 kern count
//             glyphs: u32 codepoint, u16 x, y, w, h, s16 left, top, f32 advance   (20 bytes)
//             kerns:  u32 left cp, u32 right cp, f32 amount                      (12 bytes)
//   pixels: width * height bytes (R8 SDF)
bake_font_atlas :: (fonts: [] Font_Spec, out_path: string) -> bool {
    library: FT_Library;
    if FT_Init_FreeType(*library) { log_error("FreeType init failed"); return false; }
    defer FT_Done_FreeType(library);

    all: [..] [..] Baked_Glyph;
    metrics: [..] [3] float32;
    kerns: [..] [..] [3] u32;

    for spec: fonts {
        face: FT_Face;
        if FT_New_Face(library, temp_c_string(spec.file), 0, *face) { log_error("Can't open %", spec.file); return false; }
        FT_Set_Pixel_Sizes(face, 0, FONT_BASE_SIZE);
        glyphs: [..] Baked_Glyph;
        cps := codepoints_for(spec.sets);
        for cp: cps {
            index := FT_Get_Char_Index(face, cp);
            if index == 0  continue;
            if FT_Load_Glyph(face, index, FT_LOAD_DEFAULT)  continue;
            slot := face.glyph;
            g: Baked_Glyph;
            g.codepoint = cp;
            g.advance = slot.advance.x / 64.0;
            if slot.outline.n_points > 0 && !FT_Render_Glyph(slot, .SDF) {
                bm := slot.bitmap;
                g.w = cast(u16) bm.width;
                g.h = cast(u16) bm.rows;
                g.left = cast(s16) slot.bitmap_left;
                g.top = cast(s16) slot.bitmap_top;
                g.pixels = NewArray(g.w * g.h, u8);
                for y: 0..cast(s64) g.h - 1 {
                    row := bm.buffer + y * bm.pitch;
                    memcpy(g.pixels.data + y * g.w, row, g.w);
                }
            }
            array_add(*glyphs, g);
        }
        m := face.size.metrics;
        array_add(*metrics, .[m.ascender / 64.0, m.descender / 64.0, m.height / 64.0]);

        // Kerning from the legacy 'kern' table, if the font has one, for ASCII pairs.
        pairs: [..] [3] u32;
        if face.face_flags & FT_FACE_FLAG_KERNING {
            for a: 32..126  for b: 32..126 {
                ia := FT_Get_Char_Index(face, cast(u32) a);
                ib := FT_Get_Char_Index(face, cast(u32) b);
                k: FT_Vector;
                if !FT_Get_Kerning(face, ia, ib, xx FT_Kerning_Mode.UNFITTED, *k) && k.x != 0 {
                    amount := k.x / 64.0;
                    array_add(*pairs, .[cast(u32) a, cast(u32) b, (cast(*u32) *amount).*]);
                }
            }
        }
        array_add(*kerns, pairs);
        array_add(*all, glyphs);
        FT_Done_Face(face);
    }

    // Shelf packing, tallest first.
    order: [..] *Baked_Glyph;
    for *glyphs: all  for *g: glyphs.*  if g.w  array_add(*order, g);
    quick_sort(order, (a: *Baked_Glyph, b: *Baked_Glyph) -> s64 { return cast(s64) b.h - cast(s64) a.h; });
    x, y, shelf: s64 = 1, 1, 0;
    for g: order {
        if x + g.w + 1 > ATLAS_WIDTH { x = 1; y += shelf + 1; shelf = 0; }
        g.x = cast(u16) x;
        g.y = cast(u16) y;
        x += g.w + 1;
        shelf = max(shelf, g.h);
    }
    height := (y + shelf + 1 + 3) & ~3;

    pixels := NewArray(ATLAS_WIDTH * height, u8);
    for g: order  for row: 0..cast(s64) g.h - 1
        memcpy(pixels.data + (g.y + row) * ATLAS_WIDTH + g.x, g.pixels.data + row * g.w, g.w);

    b: String_Builder;
    put_u32 :: (b: *String_Builder, v: u32) { append(b, cast(*u8) *v, 4); }
    put_f32 :: (b: *String_Builder, v: float32) { append(b, cast(*u8) *v, 4); }
    put_u16 :: (b: *String_Builder, v: u16) { append(b, cast(*u8) *v, 2); }
    put_s16 :: (b: *String_Builder, v: s16) { append(b, cast(*u8) *v, 2); }
    put_u32(*b, 0x4146_4B54);   // "TKFA"
    put_u32(*b, ATLAS_WIDTH);
    put_u32(*b, cast(u32) height);
    put_u32(*b, FONT_BASE_SIZE);
    put_u32(*b, FONT_SPREAD);
    put_u32(*b, cast(u32) all.count);
    for glyphs, font_index: all {
        m := metrics[font_index];
        put_f32(*b, m[0]); put_f32(*b, m[1]); put_f32(*b, m[2]);
        put_u32(*b, cast(u32) glyphs.count);
        put_u32(*b, cast(u32) kerns[font_index].count);
        for g: glyphs {
            put_u32(*b, g.codepoint);
            put_u16(*b, g.x); put_u16(*b, g.y); put_u16(*b, g.w); put_u16(*b, g.h);
            put_s16(*b, g.left); put_s16(*b, g.top);
            put_f32(*b, g.advance);
        }
        for k: kerns[font_index] { put_u32(*b, k[0]); put_u32(*b, k[1]); put_u32(*b, k[2]); }
    }
    append(*b, pixels.data, pixels.count);
    if !write_entire_file(out_path, *b) { log_error("Can't write %", out_path); return false; }
    print("Baked % font(s), % glyphs, atlas %x% -> %\n", all.count, order.count, ATLAS_WIDTH, height, out_path);
    return true;
}

#if OS == .WINDOWS {
compile_shader :: (source_path: string, entry: string, target: string, out_path: string) -> bool {
    source, ok := read_entire_file(source_path);
    if !ok { log_error("Can't read %", source_path); return false; }
    flags := D3DCOMPILE.ENABLE_STRICTNESS | .OPTIMIZATION_LEVEL3;
    defines: [] string;
    bytecode, errors, hr := D3DCompile(source, source_path, defines, null, entry, target, xx flags, 0);
    if FAILED(hr) {
        log_error("Shader % (%) failed:\n%", entry, target, errors);
        return false;
    }
    return write_entire_file(out_path, bytecode);
}
}

// --- The app icon: a pink rounded square with a cream heart, drawn here
// from SDFs (supersampled) and written as a multi-size .ico (32-bit BMPs).

make_icon :: (out_path: string) -> bool {
    sizes :: s32.[16, 20, 24, 32, 40, 48, 64, 128, 256];
    images: [sizes.count] [] u8;
    for size, n: sizes  images[n] = render_icon(size);

    b: String_Builder;
    put16 :: (b: *String_Builder, v: u16) { append(b, cast(*u8) *v, 2); }
    put32 :: (b: *String_Builder, v: u32) { append(b, cast(*u8) *v, 4); }
    put16(*b, 0); put16(*b, 1); put16(*b, cast(u16) sizes.count);
    offset := 6 + 16 * sizes.count;
    entry_bytes :: (size: s32) -> s64 {
        mask_row := ((size + 31) / 32) * 4;
        return 40 + size * size * 4 + mask_row * size;
    }
    for size: sizes {
        dim := cast(u8) (ifx size >= 256 then 0 else size);
        append(*b, dim); append(*b, dim); append(*b, 0); append(*b, 0);
        put16(*b, 1); put16(*b, 32);
        put32(*b, cast(u32) entry_bytes(size));
        put32(*b, cast(u32) offset);
        offset += entry_bytes(size);
    }
    for size, n: sizes {
        put32(*b, 40); put32(*b, cast(u32) size); put32(*b, cast(u32) (size * 2));
        put16(*b, 1); put16(*b, 32);
        for 1..6  put32(*b, 0);
        // Bottom-up BGRA rows.
        for y: 0..size - 1 {
            row := images[n].data + (size - 1 - y) * size * 4;
            for x: 0..size - 1 {
                p := row + x * 4;
                append(*b, p[2]); append(*b, p[1]); append(*b, p[0]); append(*b, p[3]);
            }
        }
        mask_row := ((size + 31) / 32) * 4;
        for 1..mask_row * size  append(*b, 0);
    }
    return write_entire_file(out_path, *b);
}

#if OS == .MACOS || OS == .LINUX {
#load "src/render/png.jai";                     // the icon's PNGs
#load "../native/src/toolchain/inflate.jai";    // (png.jai's reader needs it)
#load "src/patch/crc32.jai";                    // (and its chunks' CRCs)
}

#if OS == .LINUX {
// The icon as PNGs for the freedesktop icon theme (hicolor/NxN/apps), the
// same heart as Windows' .ico, full-bleed like Windows'. Written to
// `out_dir`/icon-N.png; the release and "Install on this PC" copy them.
LINUX_ICON_SIZES :: s32.[16, 24, 32, 48, 64, 128, 256, 512];

make_png_icons :: (out_dir: string) -> bool {
    for size: LINUX_ICON_SIZES {
        png := png_encode_rgba(size, size, render_icon(size));
        if !write_entire_file(tprint("%/icon-%.png", out_dir, size), png.data, png.count)  return false;
    }
    return true;
}
}

#if OS == .MACOS {
// The icon as an .icns of PNGs: the same heart as Windows' .ico
// (bake.jai, render_icon), drawn at 80% of the square with a margin, as
// macOS's icons are (824 of 1024).
make_icns :: (out_path: string) -> bool {
    Entry :: struct { type: string; size: s32; }
    entries :: Entry.[.{"icp4", 16}, .{"icp5", 32}, .{"icp6", 64}, .{"ic07", 128}, .{"ic08", 256}, .{"ic09", 512}, .{"ic10", 1024}];
    b: String_Builder;
    put32 :: (b: *String_Builder, v: u32) {
        be := u8.[cast,trunc(u8) (v >> 24), cast,trunc(u8) (v >> 16), cast,trunc(u8) (v >> 8), cast,trunc(u8) v];
        append(b, be.data, 4);
    }
    pngs: [entries.count] [] u8;
    total := 8;
    for e, n: entries {
        inner := cast(s32) (e.size * 824 / 1024);
        icon := render_icon(inner);
        canvas := NewArray(e.size * e.size * 4, u8);
        off := (e.size - inner) / 2;
        for y: 0..inner - 1  memcpy(canvas.data + ((y + off) * e.size + off) * 4, icon.data + y * inner * 4, inner * 4);
        pngs[n] = png_encode_rgba(e.size, e.size, canvas);
        total += 8 + pngs[n].count;
    }
    append(*b, "icns");
    put32(*b, cast(u32) total);
    for e, n: entries {
        append(*b, e.type);
        put32(*b, cast(u32) (8 + pngs[n].count));
        append(*b, pngs[n].data, pngs[n].count);
    }
    return write_entire_file(out_path, *b);
}
}

#scope_file

sd_round_box_cpu :: (px: float, py: float, hx: float, hy: float, r: float) -> float {
    qx := abs(px) - hx + r;
    qy := abs(py) - hy + r;
    outside := sqrt(max(qx, 0) * max(qx, 0) + max(qy, 0) * max(qy, 0));
    return outside + min(max(qx, qy), 0) - r;
}

sd_heart_cpu :: (px: float, py: float, k: float) -> float {
    // Same fit as the shader's sd_heart: point at the bottom, k = half height.
    s := k * 1.62;
    qx := abs(px) / s;
    qy := -py / s + 0.6;
    d: float;
    if qy + qx > 1.0 {
        dx := qx - 0.25; dy := qy - 0.75;
        d = sqrt(dx * dx + dy * dy) - sqrt(2.0) / 4.0;
    } else {
        ax := qx; ay := qy - 1.0;
        m := 0.5 * max(qx + qy, 0.0);
        bx := qx - m; by := qy - m;
        d = sqrt(min(ax * ax + ay * ay, bx * bx + by * by)) * (ifx qx - qy < 0 then -1.0 else 1.0);
    }
    return d * s;
}

lerp_color :: (a: [4] float, b: [4] float, t: float) -> [4] float {
    return .[a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, a[3] + (b[3] - a[3]) * t];
}

// Straight-alpha "over".
over :: (dst: [4] float, src: [4] float, coverage: float) -> [4] float {
    a := src[3] * coverage;
    out_a := a + dst[3] * (1 - a);
    if out_a <= 0  return .[0, 0, 0, 0];
    result: [4] float;
    for i: 0..2  result[i] = (src[i] * a + dst[i] * dst[3] * (1 - a)) / out_a;
    result[3] = out_a;
    return result;
}

render_icon :: (size: s32) -> [] u8 {
    out := NewArray(size * size * 4, u8);
    SS :: 4;
    pink_top    :: float.[1.00, 0.62, 0.74, 1];
    pink_bottom :: float.[0.93, 0.33, 0.52, 1];
    rim         :: float.[0.55, 0.20, 0.10, 1];
    cream       :: float.[1.00, 0.97, 0.91, 1];
    gold        :: float.[1.00, 0.84, 0.25, 1];
    s := cast(float) size;
    for y: 0..size - 1  for x: 0..size - 1 {
        acc: [4] float;
        for sy: 0..SS - 1  for sx: 0..SS - 1 {
            // Coordinates in a 0..1 box, centered.
            u := (x + (sx + 0.5) / SS) / s - 0.5;
            v := (y + (sy + 0.5) / SS) / s - 0.5;
            c: [4] float = .[0, 0, 0, 0];
            pad := ifx size <= 20 then 0.02 else 0.04;
            box := sd_round_box_cpu(u, v, 0.5 - pad, 0.5 - pad, 0.22);
            if box < 0 {
                c = over(c, rim, 1);
                inner := sd_round_box_cpu(u, v, 0.5 - pad - 0.035, 0.5 - pad - 0.035, 0.19);
                if inner < 0  c = over(c, lerp_color(pink_top, pink_bottom, clamp(v + 0.5, 0, 1)), 1);
                heart := sd_heart_cpu(u, v + 0.02, 0.27);
                if heart < 0  c = over(c, cream, 1);
                // A little gold sparkle, top right (not at the smallest sizes).
                if size >= 32 {
                    sxp := u - 0.25; syp := v + 0.25;
                    star := min(abs(sxp) * 4.0 + abs(syp), abs(sxp) + abs(syp) * 4.0) - 0.12;
                    if star < 0  c = over(c, gold, 1);
                }
            }
            for i: 0..3  acc[i] += c[i] * (ifx i < 3 then c[3] else 1.0);
        }
        n := cast(float) (SS * SS);
        a := acc[3] / n;
        p := out.data + (y * size + x) * 4;
        for i: 0..2  p[i] = cast(u8) clamp(ifx a > 0 then acc[i] / n / a * 255 + 0.5 else 0, 0, 255);
        p[3] = cast(u8) clamp(a * 255 + 0.5, 0, 255);
    }
    return out;
}
