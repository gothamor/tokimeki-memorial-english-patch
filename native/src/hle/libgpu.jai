// libgpu, natively (game-internals §13, native/data/hooks.txt). VRAM is a
// native 1024x512 array of 15-bit pixels: the space the game's draw data
// addresses (texture pages, CLUTs, display area), not an emulated chip.
// DrawOTag walks the game's ordering table; environment and VRAM transfer
// commands take effect here, and the drawing primitives are collected for
// the renderers (P3: the Authentic CPU renderer and D3D11).

VRAM_W :: 1024;
VRAM_H :: 512;

LIBGPU_DRAWENV_COPY :: 0x800D_D598;   // what GetDrawEnv 0x8009CCBC copies (92 bytes)
LIBGPU_DISPENV_COPY :: 0x800D_D5F4;   // what GetDispEnv 0x8009D10C copies (20 bytes)

Rect16 :: struct { x, y, w, h: s16; }

// One entry of a frame's ordered drawing record (for the D3D11 renderer,
// which replays it at a higher resolution): a primitive, or a VRAM fill,
// copy or load (whose pixels are kept in Gpu.load_data).
Gpu_Op :: enum u8 { PRIM; FILL; COPY; LOAD; }

Gpu_Prim :: struct {
    op:    Gpu_Op;
    words: [16] u32;      // PRIM: the command and its parameters; FILL x y w h color; COPY sx sy dx dy w h; LOAD x y w h
    count: u8;
    data_offset: s64;     // LOAD: where its pixels start in Gpu.load_data
    // The drawing state it's drawn with (E1-E6 at the time).
    texpage:   u32;
    texwindow: u32;
    area_tl, area_br: u32;
    offset:    u32;
    mask:      u32;
}

Gpu :: struct {
    vram:        [] u16;
    display_on:  bool;
    // Drawing state, as the E1-E6 commands set it.
    texpage, texwindow, area_tl, area_br, offset, mask: u32;
    // Display (PutDispEnv).
    disp:        Rect16;
    screen:      Rect16;
    interlaced:  bool;
    rgb24:       bool;
    // This frame's primitives, in drawing order.
    prims:       [..] Gpu_Prim;
    load_data:   [..] u16;
    packets:     s64;    // OT entries walked since start
    reported_loop: bool;
}

gpu :: () -> *Gpu #expand { return *runtime.gpu; }

gpu_init :: () {
    g := gpu();
    if !g.vram.count  g.vram = NewArray(VRAM_W * VRAM_H, u16);
}

read_rect :: (addr: u32) -> Rect16 {
    p := guest_ptr(addr, 8);
    if !p  return .{};
    return (cast(*Rect16) p).*;
}

vram_at :: inline (x: s64, y: s64) -> *u16 { return *gpu().vram[((y & (VRAM_H - 1)) * VRAM_W) + (x & (VRAM_W - 1))]; }

// The number of words a GP0 command takes (psx-spx "GPU Render Polygon
// Commands" etc.); 0 for the variable-length polylines.
gp0_size :: (cmd: u32) -> s64 {
    op := cmd >> 24;
    if op >= 0x20 && op < 0x40 {
        quad := (op & 0x08) != 0;
        textured := (op & 0x04) != 0;
        gouraud := (op & 0x10) != 0;
        verts := ifx quad then 4 else 3;
        per := 1 + cast(s64) textured + cast(s64) gouraud;
        return 1 + verts * per - cast(s64) gouraud;   // the first color is in the command word
    }
    if op >= 0x40 && op < 0x60 {
        if op & 0x08  return 0;   // polyline: until the terminator
        return ifx op & 0x10 then 4 else 3;
    }
    if op >= 0x60 && op < 0x80 {
        size := 2;
        if op & 0x04  size += 1;           // texcoord + clut
        if (op & 0x18) == 0  size += 1;    // variable size: width/height word
        return size;
    }
    if op == 0x02  return 3;
    if op >= 0x80 && op < 0xA0  return 4;
    if op >= 0xA0 && op < 0xC0  return 3;   // + the pixel words
    if op >= 0xC0 && op < 0xE0  return 3;
    return 1;
}

// Run the GP0 commands in `count` words at `addr` (one OT entry).
gp0_run :: (addr: u32, count: s64) {
    g := gpu();
    k := 0;
    while k < count {
        cmd := guest_u32(addr + cast(u32) (4 * k));
        op := cmd >> 24;
        size := gp0_size(cmd);
        if op >= 0xE1 && op <= 0xE6 {
            if op == {
              case 0xE1; g.texpage = cmd;
              case 0xE2; g.texwindow = cmd;
              case 0xE3; g.area_tl = cmd;
              case 0xE4; g.area_br = cmd;
              case 0xE5; g.offset = cmd;
              case 0xE6; g.mask = cmd;
            }
            k += 1;
            continue;
        }
        if op == 0x02 {   // fill a rectangle (not affected by the drawing area)
            color := cmd & 0xFF_FFFF;
            xy := guest_u32(addr + cast(u32) (4 * (k + 1)));
            wh := guest_u32(addr + cast(u32) (4 * (k + 2)));
            vram_fill(xy & 0x3F0, (xy >> 16) & 0x1FF, ((wh & 0x3FF) + 0xF) & 0x7F0, (wh >> 16) & 0x1FF, color);
            k += 3;
            continue;
        }
        if op >= 0x80 && op < 0xA0 {   // VRAM to VRAM
            src := guest_u32(addr + cast(u32) (4 * (k + 1)));
            dst := guest_u32(addr + cast(u32) (4 * (k + 2)));
            wh := guest_u32(addr + cast(u32) (4 * (k + 3)));
            vram_copy(src & 0x3FF, (src >> 16) & 0x1FF, dst & 0x3FF, (dst >> 16) & 0x1FF, xfer_w(wh), xfer_h(wh));
            k += 4;
            continue;
        }
        if op >= 0xA0 && op < 0xC0 {   // CPU to VRAM, the pixels follow in the packet
            xy := guest_u32(addr + cast(u32) (4 * (k + 1)));
            wh := guest_u32(addr + cast(u32) (4 * (k + 2)));
            w := cast(s64) xfer_w(wh); h := cast(s64) xfer_h(wh);
            vram_load(xy & 0x3FF, (xy >> 16) & 0x1FF, w, h, addr + cast(u32) (4 * (k + 3)));
            k += 3 + (w * h + 1) / 2;
            continue;
        }
        if op >= 0x20 && op < 0x80 {
            n := size;
            if n == 0 {   // polyline: until 0x5xxx5xxx
                n = 1;
                while k + n < count && n < 15 {
                    w := guest_u32(addr + cast(u32) (4 * (k + n)));
                    if (w & 0xF000_F000) == 0x5000_5000  break;
                    n += 1;
                }
            }
            p: Gpu_Prim;
            p.count = cast(u8) min(n, 16);
            for 0..p.count - 1  p.words[it] = guest_u32(addr + cast(u32) (4 * (k + it)));
            p.texpage = g.texpage; p.texwindow = g.texwindow; p.area_tl = g.area_tl; p.area_br = g.area_br;
            p.offset = g.offset; p.mask = g.mask;
            soft_draw(g, array_view(p.words, 0, p.count));   // the Authentic renderer, into VRAM now
            array_add(*g.prims, p);
            k += max(n, 1);
            continue;
        }
        k += 1;   // nop, cache clear, interrupt request ...
    }
}

// Transfer sizes as the GPU takes them: 1-1024 wide, 1-512 high (0 is the maximum).
xfer_w :: (wh: u32) -> u32 { return (((wh & 0xFFFF) - 1) & 0x3FF) + 1; }
xfer_h :: (wh: u32) -> u32 { return (((wh >> 16) - 1) & 0x1FF) + 1; }

record_op :: (op: Gpu_Op, a: u32, b: u32, c: u32, d: u32, e: u32 = 0, f: u32 = 0) {
    p: Gpu_Prim;
    p.op = op;
    p.words[0] = a; p.words[1] = b; p.words[2] = c; p.words[3] = d; p.words[4] = e; p.words[5] = f;
    p.count = 6;
    array_add(*gpu().prims, p);
}

vram_fill :: (x: u32, y: u32, w: u32, h: u32, color24: u32) {
    record_op(.FILL, x, y, w, h, color24);
    c := cast(u16) (((color24 >> 3) & 0x1F) | (((color24 >> 11) & 0x1F) << 5) | (((color24 >> 19) & 0x1F) << 10));
    for j: 0..cast(s64) h - 1  for i: 0..cast(s64) w - 1  vram_at(x + i, y + j).* = c;
}

vram_copy :: (sx: u32, sy: u32, dx: u32, dy: u32, w: u32, h: u32) {
    if !w || !h  return;
    record_op(.COPY, sx, sy, dx, dy, w, h);
    tmp := NewArray(cast(s64) w * h, u16,, temp);
    for j: 0..cast(s64) h - 1  for i: 0..cast(s64) w - 1  tmp[j * w + i] = vram_at(sx + i, sy + j).*;
    for j: 0..cast(s64) h - 1  for i: 0..cast(s64) w - 1  vram_at(dx + i, dy + j).* = tmp[j * w + i];
}

vram_load :: (x: u32, y: u32, w: s64, h: s64, src: u32) {
    g := gpu();
    record_op(.LOAD, x, y, cast(u32) w, cast(u32) h);
    g.prims[g.prims.count - 1].data_offset = g.load_data.count;
    for j: 0..h - 1  for i: 0..w - 1 {
        p := guest_ptr(src + cast(u32) (2 * (j * w + i)), 2);
        if p  vram_at(x + i, y + j).* = (cast(*u16) p).*;
        array_add(*g.load_data, vram_at(x + i, y + j).*);
    }
}

// --- Hooks ---

hle_reset_graph :: (t: *Tk) {
    gpu_init();
    g := gpu();
    if hle_arg(t, 0) == 0 { g.display_on = false; g.texpage = 0; g.texwindow = 0; g.offset = 0; g.mask = 0; }
    hle_ret(t, 0);
}

hle_set_disp_mask :: (t: *Tk) { gpu().display_on = hle_arg(t, 0) != 0; hle_ret(t, 0); }

hle_draw_sync :: (t: *Tk) { hle_ret(t, 0); }   // drawing is done when DrawOTag returns

// RECT sizes as the GPU takes them: wrapped into VRAM, like the coordinates
// (libgpu's own RECT check 0x8009C6D8 only prints a debug message).
rect_size :: (v: s16, limit: s64) -> u32 { return cast(u32) (((cast(s64) v - 1) & (limit - 1)) + 1); }
rect_pos :: (v: s16, limit: s64) -> u32 { return cast(u32) (cast(s64) v & (limit - 1)); }

hle_clear_image :: (t: *Tk) {
    r := read_rect(hle_arg(t, 0));
    color := (hle_arg(t, 1) & 0xFF) | ((hle_arg(t, 2) & 0xFF) << 8) | ((hle_arg(t, 3) & 0xFF) << 16);
    if r.w > 0 && r.h > 0  vram_fill(rect_pos(r.x, VRAM_W), rect_pos(r.y, VRAM_H), rect_size(r.w, VRAM_W), rect_size(r.h, VRAM_H), color);
    hle_ret(t, 0);
}

hle_load_image :: (t: *Tk) {
    r := read_rect(hle_arg(t, 0));
    vram_load(rect_pos(r.x, VRAM_W), rect_pos(r.y, VRAM_H), rect_size(r.w, VRAM_W), rect_size(r.h, VRAM_H), hle_arg(t, 1));
    hle_ret(t, 0);
}

hle_store_image :: (t: *Tk) {
    r := read_rect(hle_arg(t, 0));
    dst := hle_arg(t, 1);
    w := cast(s64) rect_size(r.w, VRAM_W); h := cast(s64) rect_size(r.h, VRAM_H);
    for j: 0..h - 1  for i: 0..w - 1 {
        p := guest_ptr(dst + cast(u32) (2 * (j * w + i)), 2);
        if p { (cast(*u16) p).* = vram_at(r.x + i, r.y + j).*; }
    }
    hle_ret(t, 0);
}

hle_move_image :: (t: *Tk) {
    r := read_rect(hle_arg(t, 0));
    vram_copy(rect_pos(r.x, VRAM_W), rect_pos(r.y, VRAM_H), hle_arg(t, 1) & 0x3FF, hle_arg(t, 2) & 0x1FF, rect_size(r.w, VRAM_W), rect_size(r.h, VRAM_H));
    hle_ret(t, 0);
}

// ClearOTagR(ot, n): a reverse-linked empty ordering table; ot[0] ends it.
hle_clear_otag_r :: (t: *Tk) {
    ot := hle_arg(t, 0);
    n := cast(s64) hle_arg(t, 1);
    for i: 0..n - 1 {
        a := ot + cast(u32) (4 * i);
        guest_set_u32(a, ifx i == 0 then cast(u32) 0x00FF_FFFF else ((a - 4) & 0xFF_FFFF));
    }
    hle_ret(t, ot);
}

// DrawOTag(p): every entry of the linked list, in order.
//
// A list that loops is drawn once round the loop. The console's DMA would
// keep sending it until the next ResetGraph while the CPU goes on (DrawOTag
// only starts the transfer), so the picture is the same. The shooter makes
// one when it exits (TACO.EXN 0x801428DC): its re-init 0x8005907C resets
// libgs's active buffer mid-frame, and one time in two the frame end then
// adds GsSortClear's packet a second time to the ordering table it already
// heads (0x800E6110 -> itself). Drawn synchronously that was a 5 s freeze.
// Brent's cycle detection: O(1) per entry.
hle_draw_otag :: (t: *Tk) {
    start := hle_arg(t, 0);
    addr := start;
    g := gpu();
    entries := 0;
    tortoise := addr;
    power := 1;
    steps := 0;
    while true {
        hdr := guest_u32(addr);
        size := cast(s64) (hdr >> 24);
        if size  gp0_run(addr + 4, size);
        g.packets += 1;
        entries += 1;
        next := hdr & 0xFF_FFFF;
        if next == 0xFF_FFFF  break;
        addr = 0x8000_0000 | next;
        steps += 1;
        if addr == tortoise || entries > 200_000 {
            if !g.reported_loop {
                g.reported_loop = true;
                print("[gpu] DrawOTag(%): the list loops at % (drawn once round; reported once)\n", hex32(start), hex32(addr));
                debugger_dump_trace();
            }
            break;
        }
        if steps == power { tortoise = addr; power *= 2; steps = 0; }
    }
    hle_ret(t, 0);
}

// PutDrawEnv(env): the environment; isbg clears the drawing area.
// DRAWENV: RECT clip, s16 ofs[2], RECT tw, u16 tpage, u8 dtd, dfe, isbg, r0, g0, b0.
hle_put_draw_env :: (t: *Tk) {
    env := hle_arg(t, 0);
    p := guest_ptr(env, 92);
    d := guest_ptr(LIBGPU_DRAWENV_COPY, 92);
    if !p { hle_ret(t, env); return; }
    if d  memcpy(d, p, 92);
    g := gpu();
    clip := (cast(*Rect16) p).*;
    ofs_x := (cast(*s16) (p + 8)).*;
    ofs_y := (cast(*s16) (p + 10)).*;
    tpage := cast(u32) (cast(*u16) (p + 20)).*;
    dtd := cast(u32) p[22];
    dfe := cast(u32) p[23];
    // As this libgpu's get_cs 0x8009D5E4 / get_ce 0x8009D6B0: a coordinate
    // <= 0 becomes 1 (so an area at x 0 or y 0 starts at 1; DuckStation
    // shows the same undrawn column 0), others are clamped to VRAM.
    area :: (v: s64, limit: s64) -> u32 { return cast(u32) ifx v <= 0 then 1 else min(v, limit - 1); }
    g.area_tl = 0xE300_0000 | area(clip.x, VRAM_W) | (area(clip.y, VRAM_H) << 10);
    g.area_br = 0xE400_0000 | area(clip.x + clip.w - 1, VRAM_W) | (area(clip.y + clip.h - 1, VRAM_H) << 10);
    g.offset  = 0xE500_0000 | (cast,no_check(u32) ofs_x & 0x7FF) | ((cast,no_check(u32) ofs_y & 0x7FF) << 11);
    g.texpage = 0xE100_0000 | (tpage & 0x1FF) | (dtd << 9) | (dfe << 10);
    if p[24] {   // isbg
        if clip.w > 0 && clip.h > 0  vram_fill(rect_pos(clip.x, VRAM_W), rect_pos(clip.y, VRAM_H), rect_size(clip.w, VRAM_W), rect_size(clip.h, VRAM_H),
                  cast(u32) p[25] | ((cast(u32) p[26]) << 8) | ((cast(u32) p[27]) << 16));
    }
    hle_ret(t, env);
}

// PutDispEnv(env): which part of VRAM is shown.
// DISPENV: RECT disp, RECT screen, u8 isinter, isrgb24.
hle_put_disp_env :: (t: *Tk) {
    env := hle_arg(t, 0);
    p := guest_ptr(env, 20);
    d := guest_ptr(LIBGPU_DISPENV_COPY, 20);
    if p {
        if d  memcpy(d, p, 20);
        g := gpu();
        g.disp = (cast(*Rect16) p).*;
        g.screen = (cast(*Rect16) (p + 8)).*;
        g.interlaced = p[16] != 0;
        g.rgb24 = p[17] != 0;
    }
    hle_ret(t, env);
}
