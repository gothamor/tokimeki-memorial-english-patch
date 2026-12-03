// Text from the SDF atlas baked at build time (bake.jai). Glyphs scale to
// any size and DPI without re-rasterizing, so text can animate smoothly.

Font_Id :: enum u8 { REGULAR :: 0; BOLD :: 1; HEAVY :: 2; }

#scope_file
ATLAS_DATA :: #run,host -> string {   // on the compiling machine, so a cross-compile works
    #import "Basic"; #import "File";
    path := tprint("%/../../.build/gen/fonts.tkfa", #filepath);
    data, ok := read_entire_file(path);
    assert(ok, "Missing % (built by app/build.jai)", path);
    return data;
};

Glyph :: struct {
    x, y, w, h: u16;
    left, top: s16;
    advance: float32;
}

Font :: struct {
    ascender, descender, line_height: float32;
    glyphs: Table(u32, Glyph);
    ascii: [128] Glyph;          // fast path
    has_ascii: [128] bool;
    kerning: Table(u64, float32);
}

fonts: [3] Font;
atlas_w, atlas_h: s64;
base_size: float;
spread: float;

#scope_export

text_init :: () -> bool {
    data := ATLAS_DATA;
    read_u32 :: (s: *string) -> u32 { v := (cast(*u32) s.data).*; advance(s, 4); return v; }
    read_f32 :: (s: *string) -> float32 { v := (cast(*float32) s.data).*; advance(s, 4); return v; }
    read_u16 :: (s: *string) -> u16 { v := (cast(*u16) s.data).*; advance(s, 2); return v; }
    read_s16 :: (s: *string) -> s16 { v := (cast(*s16) s.data).*; advance(s, 2); return v; }
    s := data;
    if read_u32(*s) != 0x4146_4B54  return false;
    atlas_w = read_u32(*s);
    atlas_h = read_u32(*s);
    base_size = cast(float) read_u32(*s);
    spread = cast(float) read_u32(*s);
    count := read_u32(*s);
    for f: 0..count - 1 {
        font := *fonts[f];
        font.ascender = read_f32(*s);
        font.descender = read_f32(*s);
        font.line_height = read_f32(*s);
        glyph_count := read_u32(*s);
        kern_count := read_u32(*s);
        for 1..glyph_count {
            cp := read_u32(*s);
            g: Glyph;
            g.x = read_u16(*s); g.y = read_u16(*s); g.w = read_u16(*s); g.h = read_u16(*s);
            g.left = read_s16(*s); g.top = read_s16(*s);
            g.advance = read_f32(*s);
            if cp < 128 { font.ascii[cp] = g; font.has_ascii[cp] = true; }
            else table_set(*font.glyphs, cp, g);
        }
        for 1..kern_count {
            a := read_u32(*s); b := read_u32(*s); k := read_f32(*s);
            table_set(*font.kerning, (cast(u64) a << 32) | b, k);
        }
    }
    return renderer_upload_atlas(atlas_w, atlas_h, s.data);
}

#scope_file
find_glyph :: (font: *Font, cp: u32) -> *Glyph {
    if cp < 128  return ifx font.has_ascii[cp] then *font.ascii[cp] else null;
    return table_find_pointer(*font.glyphs, cp);
}

next_codepoint :: (s: *string) -> u32 {
    b0 := cast(u32) s.data[0];
    n := 1;
    cp := b0;
    if b0 >= 0xF0 && s.count >= 4 {
        cp = ((b0 & 0x07) << 18) | ((cast(u32) s.data[1] & 0x3F) << 12) | ((cast(u32) s.data[2] & 0x3F) << 6) | (cast(u32) s.data[3] & 0x3F);
        n = 4;
    } else if b0 >= 0xE0 && s.count >= 3 {
        cp = ((b0 & 0x0F) << 12) | ((cast(u32) s.data[1] & 0x3F) << 6) | (cast(u32) s.data[2] & 0x3F);
        n = 3;
    } else if b0 >= 0xC0 && s.count >= 2 {
        cp = ((b0 & 0x1F) << 6) | (cast(u32) s.data[1] & 0x3F);
        n = 2;
    }
    advance(s, n);
    return cp;
}

#scope_export

Text_Style :: struct {
    font:      Font_Id = .REGULAR;
    size:      float = 16;         // pixel size (already scaled)
    color:     Color = .{1, 1, 1, 1};
    outline:   float;              // 0..0.4 in SDF units
    outline_color: Color;
    bold:      float;              // 0..0.15, extra weight
    tracking:  float;              // extra pixels between letters
}

// Whether the atlas has a character (it has a subset of kanji).
font_has_glyph :: (font: Font_Id, cp: u32) -> bool { return find_glyph(*fonts[font], cp) != null; }

text_width :: (text: string, style: Text_Style) -> float {
    w: float = 0;
    s := text;
    prev: u32 = 0;
    while s.count {
        cp := next_codepoint(*s);
        w += char_advance(prev, cp, style);
        prev = cp;
    }
    return w;
}

// How far the pen moves for `cp` after `prev` (0 at a line's start): its
// advance plus the pair's kerning. A line's width is the sum of these.
char_advance :: (prev: u32, cp: u32, style: Text_Style) -> float {
    font := *fonts[style.font];
    scale := style.size / base_size;
    w: float = 0;
    g := find_glyph(font, cp);
    if !g  g = find_glyph(font, #char "?");
    if prev && prev < 128 && cp < 128 {
        k := table_find_pointer(*font.kerning, (cast(u64) prev << 32) | cp);
        if k  w += k.* * scale;
    }
    if g  w += g.advance * scale + style.tracking;
    return w;
}

// The first character of `s` (UTF-8), and its length in bytes.
peek_codepoint :: (s: string) -> u32, s64 {
    t := s;
    cp := next_codepoint(*t);
    return cp, s.count - t.count;
}

// Ascender at this size: the distance from the top of a line to the baseline.
text_ascent :: (style: Text_Style) -> float {
    return fonts[style.font].ascender * style.size / base_size;
}

text_line_height :: (style: Text_Style) -> float {
    return fonts[style.font].line_height * style.size / base_size;
}

// Draws `text` with its top-left at (x, y) (y = top of the line box). Returns the width.
// `reveal` limits how many characters are visible (typewriter effect), -1 = all.
draw_text :: (text: string, x: float, y: float, style: Text_Style, reveal: s64 = -1) -> float {
    font := *fonts[style.font];
    scale := style.size / base_size;
    baseline := y + font.ascender * scale;
    pen := x;
    s := text;
    prev: u32 = 0;
    count := 0;
    color := with_alpha(style.color, global_alpha);
    outline_color := with_alpha(style.outline_color, global_alpha);
    while s.count {
        if reveal >= 0 && count >= reveal  break;
        cp := next_codepoint(*s);
        count += 1;
        g := find_glyph(font, cp);
        if !g  g = find_glyph(font, #char "?");
        if !g  continue;
        if prev && prev < 128 && cp < 128 {
            k := table_find_pointer(*font.kerning, (cast(u64) prev << 32) | cp);
            if k  pen += k.* * scale;
        }
        prev = cp;
        if g.w {
            x0 := pen + g.left * scale;
            y0 := baseline - g.top * scale;
            x1 := x0 + g.w * scale;
            y1 := y0 + g.h * scale;
            inst: Instance;
            inst.quad = .[x0, y0, x1, y1];
            inst.shape = .[(x0 + x1) / 2, (y0 + y1) / 2, (x1 - x0) / 2, (y1 - y0) / 2];
            inst.params = .[0, 0, 0, 1];
            inst.c0 = color;
            inst.c2 = outline_color;
            inst.uv = .[cast(float) g.x / atlas_w, cast(float) g.y / atlas_h,
                        cast(float) (g.x + g.w) / atlas_w, cast(float) (g.y + g.h) / atlas_h];
            inst.extra = .[0, 0, style.outline, style.bold];
            inst.clip = clip_of(clip_rect);
            array_add(*draw_list, inst);
        }
        pen += g.advance * scale + style.tracking;
    }
    return pen - x;
}

// Text turned by `angle` (radians) around its center (cx, cy): the label
// of a collapsed pane, read along its edge.
draw_text_rotated :: (text: string, cx: float, cy: float, style: Text_Style, angle: float) {
    first := draw_list.count;
    draw_text(text, cx - text_width(text, style) / 2, cy - text_line_height(style) / 2, style);
    c := cos(angle);
    s := sin(angle);
    for i: first..draw_list.count - 1 {
        inst := *draw_list[i];
        x := inst.shape[0] - cx;
        y := inst.shape[1] - cy;
        dx := cx + x * c - y * s - inst.shape[0];
        dy := cy + x * s + y * c - inst.shape[1];
        inst.shape[0] += dx; inst.shape[1] += dy;
        inst.quad[0] += dx; inst.quad[2] += dx;
        inst.quad[1] += dy; inst.quad[3] += dy;
        inst.extra[0] = angle;
    }
}

draw_text_centered :: (text: string, cx: float, y: float, style: Text_Style) -> float {
    w := text_width(text, style);
    draw_text(text, cx - w / 2, y, style);
    return w;
}

// Shortens a path in the middle with "..." to fit `max_width`. One pass over
// the characters' advances, keeping about as much of the start as of the end
// (it runs for several paths every frame, so it must stay cheap).
ellipsize_middle :: (text: string, max_width: float, style: Text_Style) -> string {
    if text_width(text, style) <= max_width  return text;
    font := *fonts[style.font];
    scale := style.size / base_size;
    starts: [..] s64;
    starts.allocator = temp;
    advances: [..] float;
    advances.allocator = temp;
    s := text;
    while s.count {
        array_add(*starts, text.count - s.count);
        g := find_glyph(font, next_codepoint(*s));
        if !g  g = find_glyph(font, #char "?");
        array_add(*advances, (ifx g then g.advance * scale else 0.0) + style.tracking);
    }
    array_add(*starts, text.count);

    n := advances.count;
    budget := max_width - text_width("...", style);
    front, back := 0, 0;
    used: float = 0;
    while front + back < n {
        take_front := front <= back;
        w := ifx take_front then advances[front] else advances[n - 1 - back];
        if used + w > budget {
            // That side is full; the other may still have room for one more.
            take_front = !take_front;
            w = ifx take_front then advances[front] else advances[n - 1 - back];
            if used + w > budget  break;
        }
        if take_front  front += 1; else back += 1;
        used += w;
    }
    tail := starts[n - back];
    return tprint("%...%", slice(text, 0, starts[front]), slice(text, tail, text.count - tail));
}

// Greedy word wrap into lines that fit `max_width`. Explicit "\n" breaks too.
wrap_text :: (text: string, max_width: float, style: Text_Style) -> [] string {
    lines: [..] string;
    lines.allocator = temp;
    paragraphs := split(text, "\n",, allocator = temp);
    for para: paragraphs {
        line_start := 0;
        last_break := -1;
        i := 0;
        while i <= para.count {
            at_end := i == para.count;
            if at_end || para[i] == #char " " {
                candidate := slice(para, line_start, i - line_start);
                if text_width(candidate, style) > max_width && last_break > line_start {
                    array_add(*lines, slice(para, line_start, last_break - line_start));
                    line_start = last_break + 1;
                    continue;   // re-test the rest from the new line start
                }
                last_break = i;
            }
            i += 1;
        }
        array_add(*lines, slice(para, line_start, para.count - line_start));
    }
    return lines;
}
