// Decoders for the game's pictures, for the Image Viewer (pictures/extract.jai).
// Pure procedures: bytes from the disc in, straight-alpha RGBA out (heap).
// docs/game-internals.md §7 "Graphics" has the formats.

Picture :: struct {
    w, h: s64;
    rgba: [] u8;   // heap: w * h * 4
}

free_picture :: (p: *Picture) { array_free(p.rgba); p.* = .{}; }

// A PlayStation colour (BGR555, bit 15 the semi-transparency flag) as
// 0xAABBGGRR; 0x0000 is transparent, as the GPU draws it.
psx_color :: (c: u16) -> u32 {
    if c == 0  return 0;
    five :: (v: u32) -> u32 { return (v << 3) | (v >> 2); }
    r := five(c & 31); g := five((c >> 5) & 31); b := five((c >> 10) & 31);
    return 0xFF000000 | r | (g << 8) | (b << 16);
}

put_pixel :: inline (p: *Picture, x: s64, y: s64, color: u32) {
    if x < 0 || y < 0 || x >= p.w || y >= p.h  return;
    (cast(*u32) p.rgba.data)[y * p.w + x] = color;
}

new_picture :: (w: s64, h: s64) -> Picture {
    p: Picture;
    p.w = w;
    p.h = h;
    p.rgba = NewArray(w * h * 4, u8);
    return p;
}

// --- BS stills (MDEC) ---------------------------------------------------
// A BS file: u16 size of the decoded stream in words, 0x3800, the
// quantization scale, the version (1 on this disc), then the bitstream in
// little-endian 16-bit words, read most significant bit first. Each block:
// the DC coefficient in 10 raw bits, then MPEG-1's AC codes (table B.14)
// up to "10" (end of block); "000001" escapes a 6-bit run and 10-bit level.
// Version 3 (the shooter's two pictures in TACO/) codes each DC as a
// difference from the last block of its kind (Cr, Cb, Y), MPEG-1's DC size
// codes, times 4.
// The run-length stream goes to the MDEC decoder the PC version uses
// (native/src/hle/mdec.jai), with the quantization and IDCT tables read
// from the game's EXE like libpress's MDEC_rest(0) uploads them.
// The picture is macroblocks of 16x16, column by column, as the game's
// still decoder 0x800536AC reads them out (docs: game-internals §7 "BS").

Bs_Tables :: struct {
    ok:      bool;
    quant_y: [64] u8;
    quant_c: [64] u8;
    scale:   [64] s16;
}

BS_QUANT_ADDR :: 0x800C_A380;   // MDEC_in command 0x40000001, then the two 64-byte tables
BS_IDCT_ADDR  :: 0x800C_A404;   // command 0x60000000, then 64 s16

// The tables from SLPM_86.053's bytes.
bs_tables_from_exe :: (exe: [] u8) -> Bs_Tables {
    t: Bs_Tables;
    if exe.count < 0x800  return t;
    load := (cast(*u32) (exe.data + 0x18)).*;
    at :: (addr: u32) -> s64 #expand { return cast(s64) addr - cast(s64) load + 0x800; }
    q := at(BS_QUANT_ADDR) + 4;
    s := at(BS_IDCT_ADDR) + 4;
    if q < 0x800 || s < 0x800 || q + 128 > exe.count || s + 128 > exe.count  return t;
    memcpy(t.quant_y.data, exe.data + q, 64);
    memcpy(t.quant_c.data, exe.data + q + 64, 64);
    memcpy(t.scale.data, exe.data + s, 128);
    t.ok = true;
    return t;
}

// The sizes the game passes to its still decoder, by macroblock count
// (every call site, read from the EXE and overlays; game-internals §7).
BS_SIZES :: struct { blocks: s64; w: s64; h: s64; }.[
    .{120, 320,  88},   // the main screen's scene strip (EXE 0x8005758C), decoded 96 high
    .{200, 320, 160},   // dates and events (EXE, DATE/DATE2.EXN)
    .{240, 384, 160},   // the wide date scenes (DATE.EXN 0x80146514)
    .{300, 320, 240},   // full screen (ENDING, ETC, TACO, NAME_ENT.EXN)
    .{400, 640, 160},   // the prologue's pan (NAME_ENT.EXN 0x801457FC)
];

bs_decode :: (file: [] u8, tables: *Bs_Tables) -> Picture, error: string {
    if !tables.ok  return .{}, "The game's MDEC tables weren't found.";
    if file.count < 16  return .{}, "Too short for a BS picture.";
    header := cast(*u16) file.data;
    version := header[3];
    if header[1] != 0x3800 || version < 1 || version > 3  return .{}, "Not a BS picture of a known version.";
    q_scale := cast(u16) (header[2] & 0x3F);

    words := (file.count - 8) / 2;
    w16 := cast(*u16) (file.data + 8);
    total_bits := words * 16;
    pos := 0;
    peek :: (n: s64) -> u32 #expand {
        i := pos >> 4;
        a: u64 = ifx i < words then w16[i] else 0;
        b: u64 = ifx i + 1 < words then w16[i + 1] else 0;
        c: u64 = ifx i + 2 < words then w16[i + 2] else 0;
        window := (a << 32) | (b << 16) | c;
        return cast(u32) ((window >> cast(u64) (48 - (pos & 15) - n)) & (((cast(u64) 1) << cast(u64) n) - 1));
    }
    get :: (n: s64) -> u32 #expand { v := peek(n); pos += n; return v; }

    rle: [..] u16;
    rle.allocator = temp;
    array_reserve(*rle, cast(s64) header[0] * 2 + 64);
    blocks := 0;
    predict: [3] s32;   // version 3: the last DC of Cr, Cb and Y
    while pos + 10 <= total_bits {
        rest := min(32, total_bits - pos);
        if peek(rest) == 0  break;   // the zero padding after the last block
        block_start := rle.count;
        if version < 3 {
            array_add(*rle, (q_scale << 10) | cast(u16) get(10));
        } else {
            which := min(blocks % 6, 2);   // 0 Cr, 1 Cb, 2.. Y
            size := -1;
            if which == 2 {
                if peek(2) < 2       { size = cast(s64) peek(2) + 1; pos += 2; }   // 00 -> 1, 01 -> 2
                else if peek(3) == 4 { size = 0; pos += 3; }                         // 100
                else if peek(3) == 5 { size = 3; pos += 3; }                         // 101
                else {
                    n := 2;                                                           // 110 -> 4, 1110 -> 5, ...
                    while n < 8 && peek(n + 1) & 1  n += 1;
                    if n == 8  break;
                    size = n + 2; pos += n + 1;
                }
            } else {
                if peek(2) < 3 { size = cast(s64) peek(2); pos += 2; }               // 00, 01, 10 -> 0..2
                else {
                    n := 2;                                                           // 110 -> 3, 1110 -> 4, ...
                    while n < 9 && peek(n + 1) & 1  n += 1;
                    if n == 9  break;
                    size = n + 1; pos += n + 1;
                }
            }
            diff: s32;
            if size > 0 {
                bits := cast(s64) get(size);
                diff = cast(s32) ifx bits & (1 << (size - 1)) then bits else bits - ((1 << size) - 1);
            }
            predict[which] += diff * 4;
            array_add(*rle, (q_scale << 10) | cast(u16) (predict[which] & 0x3FF));
        }
        complete := false;
        while pos < total_bits {
            e := VLC_LOOKUP[peek(16)];
            kind := e >> 24;
            if kind == 0  break;
            pos += cast(s64) (e & 0x1F);
            if kind == {
              case VLC_END;
                array_add(*rle, 0xFE00);
                complete = true;
              case VLC_ESCAPE;
                run := get(6);
                level := get(10);
                array_add(*rle, cast(u16) ((run << 10) | level));
              case;
                run := (e >> 5) & 0x3F;
                level := cast(s32) ((e >> 11) & 0x3FF);
                if get(1)  level = -level;
                array_add(*rle, cast(u16) ((run << 10) | (cast(u32) level & 0x3FF)));
            }
            if complete  break;
        }
        if !complete { rle.count = block_start; break; }
        blocks += 1;
    }
    macroblocks := blocks / 6;
    w, h: s64;
    for BS_SIZES  if it.blocks == macroblocks { w = it.w; h = it.h; }
    if !w {
        if macroblocks && macroblocks % 15 == 0       { w = macroblocks / 15 * 16; h = 240; }
        else if macroblocks && macroblocks % 10 == 0  { w = macroblocks / 10 * 16; h = 160; }
        else return .{}, tprint("A BS picture of % macroblocks: its size isn't known.", macroblocks);
    }

    m: Mdec;
    m.quant_y = tables.quant_y;
    m.quant_c = tables.quant_c;
    m.scale = tables.scale;
    defer array_free(m.out);
    mdec_decode(*m, (1 << 29) | (2 << 27), rle.data, rle.count);   // decode, 24-bit, unsigned

    p := new_picture(w, h);
    column := (h + 15) / 16;
    for k: 0..macroblocks - 1 {
        if (k + 1) * 768 > m.out.count  break;
        bx := (k / column) * 16;
        by := (k % column) * 16;
        src := m.out.data + k * 768;
        for y: 0..15  for x: 0..15 {
            s := src + (y * 16 + x) * 3;
            put_pixel(*p, bx + x, by + y, 0xFF000000 | cast(u32) s[0] | ((cast(u32) s[1]) << 8) | ((cast(u32) s[2]) << 16));
        }
    }
    return p, "";
}

#scope_file

VLC_AC     :: 1;
VLC_END    :: 2;
VLC_ESCAPE :: 3;

// Every 16-bit prefix -> code length | run << 5 | level << 11 | kind << 24.
VLC_LOOKUP :: #run,stallable build_vlc_lookup();

build_vlc_lookup :: () -> [65536] u32 {
    // MPEG-1 table B.14 without its sign bit, in the order of RUNS (as ffmpeg's ff_mpeg1_vlc_table).
    CODES :: u16.[
        0x3,0x4,0x5,0x6,0x26,0x21,0xa,0x1d,0x18,0x13,0x10,0x1a,0x19,0x18,0x17,0x1f,0x1e,0x1d,0x1c,0x1b,
        0x1a,0x19,0x18,0x17,0x16,0x15,0x14,0x13,0x12,0x11,0x10,0x18,0x17,0x16,0x15,0x14,0x13,0x12,0x11,0x10,
        0x3,0x6,0x25,0xc,0x1b,0x16,0x15,0x1f,0x1e,0x1d,0x1c,0x1b,0x1a,0x19,0x13,0x12,0x11,0x10,
        0x5,0x4,0xb,0x14,0x14,0x7,0x24,0x1c,0x13,0x6,0xf,0x12,0x7,0x9,0x12,0x5,0x1e,0x14,0x4,0x15,
        0x7,0x11,0x5,0x11,0x27,0x10,0x23,0x1a,0x22,0x19,0x20,0x18,0xe,0x17,0xd,0x16,0x8,0x15,
        0x1f,0x1a,0x19,0x17,0x16,0x1f,0x1e,0x1d,0x1c,0x1b,0x1f,0x1e,0x1d,0x1c,0x1b,
    ];
    LENGTHS :: u8.[
        2,4,5,7,8,8,10,12,12,12,12,13,13,13,13,14,14,14,14,14,
        14,14,14,14,14,14,14,14,14,14,14,15,15,15,15,15,15,15,15,15,
        3,6,8,10,12,13,13,15,15,15,15,15,15,15,16,16,16,16,
        4,7,10,12,13,5,8,12,13,5,10,12,6,10,13,6,12,16,6,12,
        7,12,7,13,8,13,8,16,8,16,8,16,10,16,10,16,10,16,
        12,12,12,12,12,13,13,13,13,13,16,16,16,16,16,
    ];
    RUNS :: u8.[
        0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,
        1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,
        2,2,2,2,2,3,3,3,3,4,4,4,5,5,5,6,6,6,
        7,7,8,8,9,9,10,10,11,11,12,12,13,13,14,14,15,15,16,16,
        17,18,19,20,21,22,23,24,25,26,27,28,29,30,31,
    ];
    #assert CODES.count == 111 && LENGTHS.count == 111 && RUNS.count == 111;
    table: [65536] u32;
    fill :: (table: *[65536] u32, code: u32, length: s64, value: u32) {
        first := code << cast(u32) (16 - length);
        for i: 0..(1 << (16 - length)) - 1  table.*[first + cast(u32) i] = value | cast(u32) length;
    }
    level: u32 = 0;
    for i: 0..110 {
        level = ifx i == 0 || RUNS[i] != RUNS[i - 1] then 1 else level + 1;
        fill(*table, CODES[i], LENGTHS[i], (VLC_AC << 24) | (level << 11) | ((cast(u32) RUNS[i]) << 5));
    }
    fill(*table, 0x2, 2, VLC_END << 24);
    fill(*table, 0x1, 6, VLC_ESCAPE << 24);
    return table;
}

#scope_export

// --- TIM files --------------------------------------------------------------
// 0x10, flags (bits 0-2: 0 4-bit, 1 8-bit, 2 15-bit, 3 24-bit; bit 3: a
// CLUT follows), then blocks of u32 size, u16 x, y, w, h, data. A 4/8-bit
// picture is shown with its first CLUT row.
tim_decode :: (file: [] u8) -> Picture, error: string {
    BAD :: "Not a TIM picture this viewer knows.";
    if file.count < 8 || (cast(*u32) file.data).* != 0x10  return .{}, BAD;
    flags := (cast(*u32) (file.data + 4)).*;
    mode := flags & 7;
    at := 8;
    clut: [256] u32;
    if flags & 8 {
        if at + 12 > file.count  return .{}, BAD;
        size := cast(s64) (cast(*u32) (file.data + at)).*;
        colors := (size - 12) / 2;
        for i: 0..min(colors, 256) - 1  clut[i] = psx_color((cast(*u16) (file.data + at + 12))[i]);
        at += size;
    }
    if at + 12 > file.count  return .{}, BAD;
    block := cast(*u16) (file.data + at + 4);
    halfwords := cast(s64) block[2];
    h := cast(s64) block[3];
    data := file.data + at + 12;
    w: s64;
    if mode == {
      case 0; w = halfwords * 4;
      case 1; w = halfwords * 2;
      case 2; w = halfwords;
      case 3; w = halfwords * 2 / 3;
      case; return .{}, BAD;
    }
    if w <= 0 || h <= 0 || at + 12 + halfwords * 2 * h > file.count  return .{}, BAD;
    p := new_picture(w, h);
    for y: 0..h - 1 {
        row := data + y * halfwords * 2;
        for x: 0..w - 1 {
            c: u32;
            if mode == {
              case 0; c = clut[(row[x / 2] >> ((x & 1) * 4)) & 15];
              case 1; c = clut[row[x]];
              case 2; c = psx_color((cast(*u16) row)[x]);
              case 3; c = 0xFF000000 | cast(u32) row[x * 3] | ((cast(u32) row[x * 3 + 1]) << 8) | ((cast(u32) row[x * 3 + 2]) << 16);
            }
            put_pixel(*p, x, y, c);
        }
    }
    return p, "";
}

// --- The sports day's instruction cards (TAIIKU/*SETU.BIN) ------------------
// A tile picture, 320x256 8bpp, its CLUT at file 0 (game-internals §7
// "Sports day instruction cards"; tools/make_sports_cards.py decodes the same).
Tile_Card :: struct { file: string; title: string; tiles: s64; screen: s64; pages: [2] s64; }

SPORTS_CARDS :: Tile_Card.[
    .{"CDROM/TAIIKU/SPSETU.BIN",  "Spoon Relay",                  0xE000,  0xF190,  .[0x2000, 0x6000]},
    .{"CDROM/TAIIKU/KASETU.BIN",  "Borrowing Race",               0xE008,  0xF218,  .[0x2000, 0x6000]},
    .{"CDROM/TAIIKU/TASETU.BIN",  "Ball Rolling",                 0x12008, 0x13198, .[0x2000, 0x6000]},
    .{"CDROM/TAIIKU/NINSETU.BIN", "Three-Legged Race",            0x1E008, 0x201B0, .[0xE000, 0x12000]},
    .{"CDROM/TAIIKU/NINSETU.BIN", "Three-Legged Race (polite)",   0x1F020, 0x239EC, .[0x16000, 0x1A000]},
];

tile_card_decode :: (file: [] u8, card: Tile_Card) -> Picture, error: string {
    BAD :: "The card's tile picture isn't where it should be.";
    u32_at :: (o: s64) -> u32 #expand { if o < 0 || o + 4 > file.count  return,invoker .{}, BAD; return (cast(*u32) (file.data + o)).*; }
    if card.screen + 0x14 > file.count || card.tiles + 16 > file.count || file.count < 512  return .{}, BAD;
    if memcmp(file.data + card.screen + 4, "\x20\x20\x04\x04".data, 4) != 0 || memcmp(file.data + card.tiles + 4, "\x08\x08\x04\x04".data, 4) != 0  return .{}, BAD;
    clut: [256] u32;
    for i: 0..255  clut[i] = psx_color((cast(*u16) file.data)[i]);
    blocks := cast(s64) u32_at(card.tiles + 12);
    maps := card.tiles + 16;
    rows0 := card.screen + 0x14;
    stride := cast(s64) file[card.screen + 9] * 0x20;
    p := new_picture(320, 256);
    for r: 0..7  for c: 0..9 {
        block := cast(s64) u32_at(rows0 + r * stride + 4 * c);
        if block >= blocks  continue;
        for k: 0..15 {
            e := u32_at(maps + 64 * block + 4 * k);
            flip := e & 0xFF;
            index := cast(s64) ((e >> 16) & 0xFF);
            page := cast(s64) (e >> 24);
            if page > 1  continue;
            origin := card.pages[page] + (index / 16) * 8 * 128 + (index % 16) * 8;
            x0 := c * 32 + (k % 4) * 8;
            y0 := r * 32 + (k / 4) * 8;
            for y: 0..7  for x: 0..7 {
                sx := ifx flip & 2 then 7 - x else x;
                sy := ifx flip & 1 then 7 - y else y;
                o := origin + sy * 128 + sx;
                if o >= file.count  continue;
                put_pixel(*p, x0 + x, y0 + y, clut[file[o]]);
            }
        }
    }
    return p, "";
}

// --- The memory card icons (in the EXE) -------------------------------------
// 13 icons of three 16x16 4-bit frames: the CLUT at 0x800B4390 + 32k, the
// frames through the pointer 0x800B58B0[k] (game-internals §15). Drawn as
// one 48x16 strip.
SAVE_ICON_COUNT :: 13;
SAVE_ICON_CLUTS :: 0x800B_4390;
SAVE_ICON_TABLE :: 0x800B_58B0;

save_icon_decode :: (exe: [] u8, k: s64) -> Picture, error: string {
    BAD :: "The icon isn't in the EXE where it should be.";
    if exe.count < 0x800  return .{}, BAD;
    load := (cast(*u32) (exe.data + 0x18)).*;
    at :: (addr: u32) -> s64 #expand { return cast(s64) addr - cast(s64) load + 0x800; }
    clut_at := at(cast(u32) (SAVE_ICON_CLUTS + 32 * k));
    table_at := at(cast(u32) (SAVE_ICON_TABLE + 4 * k));
    if clut_at < 0x800 || table_at < 0x800 || clut_at + 32 > exe.count || table_at + 4 > exe.count  return .{}, BAD;
    pixels_at := at((cast(*u32) (exe.data + table_at)).*);
    if pixels_at < 0x800 || pixels_at + 0x180 > exe.count  return .{}, BAD;
    clut: [16] u32;
    for i: 0..15  clut[i] = psx_color((cast(*u16) (exe.data + clut_at))[i]);
    p := new_picture(48, 16);
    for frame: 0..2  for y: 0..15  for x: 0..15 {
        byte := exe[pixels_at + frame * 128 + y * 8 + x / 2];
        put_pixel(*p, frame * 16 + x, y, clut[(byte >> ((x & 1) * 4)) & 15]);
    }
    return p, "";
}

// --- Portraits (BUSTUP/*.BIN) ------------------------------------------------
// A bust-up: six parts over five 128x128 8bpp sheets with one CLUT
// (game-internals §7 "Portraits"). Part 0 is the head, 1 the body under it,
// 2 and 3 strips beside them (often empty), 4 the 48x32 face and 5 the
// 16x16 talking mouth. Each expression is a face tile in the top two rows
// of sheets 2-4 (columns 0 and 64); drawn without the mouth, as the face
// shows when the character isn't talking.
PORTRAIT_BYTES  :: 0x160AC;   // header, CLUT block, five sheets
PORTRAIT_CLUT   :: 0xAC;
PORTRAIT_SHEETS :: 0x20AC;

Portrait_Part :: struct { x, y, code, w, h: s64; }

portrait_parts :: (file: [] u8) -> [6] Portrait_Part, ok: bool {
    parts: [6] Portrait_Part;
    if file.count < PORTRAIT_BYTES || (cast(*u16) file.data).* != 6  return parts, false;
    for * parts {
        s := cast(*s16) (file.data + 8 + 14 * it_index);
        it.* = .{s[0], s[1], s[2], s[5], s[6]};
        if it.code < 0 || it.code >= 5 * 64 || it.w <= 0 || it.h <= 0 || it.w > 128 || it.h > 128  return parts, false;
    }
    return parts, true;
}

// The byte at (x, y) of the rectangle starting at cell `code` (16x16 cells,
// eight to a sheet row); 0 outside the sheet.
portrait_texel :: inline (file: [] u8, code: s64, x: s64, y: s64) -> u8 {
    sx := (code % 8) * 16 + x;
    sy := ((code % 64) / 8) * 16 + y;
    if sx >= 128 || sy >= 128  return 0;
    return file[PORTRAIT_SHEETS + 0x4000 * (code / 64) + sy * 128 + sx];
}

portrait_empty :: (file: [] u8, code: s64, w: s64, h: s64) -> bool {
    for y: 0..h - 1  for x: 0..w - 1  if portrait_texel(file, code, x, y)  return false;
    return true;
}

// The face tiles of a portrait: the one it opens with first, then the
// others in sheet order, without repeats. Empty when the file isn't one.
portrait_faces :: (file: [] u8) -> [..] s64 {
    faces: [..] s64;
    parts, ok := portrait_parts(file);
    if !ok  return faces;
    // Two tiles are the same face when they leave the same colours on the
    // pose: the bytes may differ where the CLUT repeats a colour, or where
    // one is transparent over the same colour of the head.
    same :: (file: [] u8, parts: [6] Portrait_Part, a: s64, b: s64) -> bool {
        clut := cast(*u16) (file.data + PORTRAIT_CLUT);
        drawn :: (code: s64, x: s64, y: s64) -> u32 #expand {
            c := psx_color(clut[portrait_texel(file, code, x, y)]);
            if c  return c;
            // Under the face: the last part drawn there (0, 1, 2, 3 in order).
            px, py := parts[4].x + x, parts[4].y + y;
            for < k: 0..3 {
                part := parts[k];
                if px < part.x || py < part.y || px >= part.x + part.w || py >= part.y + part.h  continue;
                under := psx_color(clut[portrait_texel(file, part.code, px - part.x, py - part.y)]);
                if under  return under;
            }
            return 0;
        }
        for y: 0..31  for x: 0..47  if drawn(a, x, y) != drawn(b, x, y)  return false;
        return true;
    }
    candidates: [..] s64;
    candidates.allocator = temp;
    array_add(*candidates, parts[4].code);
    for sheet: 2..4  for row: 0..1  for column: 0..1  array_add(*candidates, sheet * 64 + row * 16 + column * 4);
    for code: candidates {
        if portrait_empty(file, code, 48, 32)  continue;
        seen := false;
        for faces  if same(file, parts, it, code) { seen = true; break; }
        if !seen  array_add(*faces, code);
    }
    return faces;
}

// The parts a still draws (not the mouth, nor an empty strip) and the
// rectangle around them, the same for every face of the pose.
portrait_frame :: (file: [] u8, parts: [6] Portrait_Part) -> shown: [6] bool, x0: s64, y0: s64, x1: s64, y1: s64 {
    shown: [6] bool;
    for k: 0..3  shown[k] = !portrait_empty(file, parts[k].code, parts[k].w, parts[k].h);
    shown[4] = true;
    x0, y0, x1, y1 := 1 << 30, 1 << 30, -(1 << 30), -(1 << 30);
    for parts  if shown[it_index] {
        x0 = min(x0, it.x); y0 = min(y0, it.y);
        x1 = max(x1, it.x + it.w); y1 = max(y1, it.y + it.h);
    }
    return shown, x0, y0, x1, y1;
}

portrait_decode :: (file: [] u8, face: s64) -> Picture, error: string {
    parts, ok := portrait_parts(file);
    if !ok  return .{}, "This isn't a portrait file.";
    parts[4].code = face;
    shown, x0, y0, x1, y1 := portrait_frame(file, parts);
    clut: [256] u32;
    for i: 0..255  clut[i] = psx_color((cast(*u16) (file.data + PORTRAIT_CLUT))[i]);
    p := new_picture(x1 - x0, y1 - y0);
    for parts  if shown[it_index] {
        part := it;
        for y: 0..part.h - 1  for x: 0..part.w - 1 {
            c := clut[portrait_texel(file, part.code, x, y)];
            if c  put_pixel(*p, part.x - x0 + x, part.y - y0 + y, c);
        }
    }
    return p, "";
}

// Where a cell starts in the file.
portrait_offset :: (code: s64) -> s64 {
    return PORTRAIT_SHEETS + 0x4000 * (code / 64) + ((code % 64) / 8) * 16 * 128 + (code % 8) * 16;
}

// Who a portrait (BUSTUP: HU for Shiori) or event picture (EVENT/EV_xx: FU)
// shows, by the two letters of its name.
PORTRAIT_NAMES :: struct { prefix: string; name: string; }.[
    .{"AS", "Yuko"}, .{"HI", "Yuina"}, .{"HU", "Shiori"}, .{"FU", "Shiori"}, .{"IJ", "Ijuin"},
    .{"KA", "Ayako"}, .{"KG", "Mira"}, .{"KI", "Mio"}, .{"KO", "Yukari"},
    .{"KY", "Nozomi"}, .{"MI", "Megumi"}, .{"NI", "Saki"}, .{"SA", "Yumi"},
    .{"SO", "Sotoi"}, .{"TA", "Miharu"}, .{"YO", "Yoshio"},
];

portrait_who :: (name: string) -> string {
    for PORTRAIT_NAMES  if begins_with(name, it.prefix)  return it.name;
    return "";
}

// --- Event pictures (EVENT/*.BIN) --------------------------------------------
// A 320x160 8bpp picture in six 128x128 sheets, three to a row (the game
// uploads each with LoadImage and draws sheet k at column k % 3, row k / 3,
// cut to the 320x160 window: 0x80084E90), its 256-colour CLUT at the file's
// start, the sheets from 0x2000; the eyes and mouths that animate follow
// (game-internals §7 "Event pictures"). EV_KG10 and EV_KI10 hold two: a
// summer picture (CLUT 0, sheets from 0x4000) and a winter one (CLUT 0x2000,
// sheets from 0x20000). Files with fewer than six sheets (EV_HI06,
// UFOCATCH, KATA_KAR) are sprite sets for other code, not pictures.
EVENT_W :: 320;
EVENT_H :: 160;

Event_Picture :: struct { clut: s64; sheets: s64; title: string; }

event_pictures :: (name: string, file: [] u8) -> [] Event_Picture {
    SEASONS :: Event_Picture.[.{0, 0x4000, "summer"}, .{0x2000, 0x2_0000, "winter"}];
    ONE :: Event_Picture.[.{0, 0x2000, ""}];
    if begins_with(name, "EV_KG10") || begins_with(name, "EV_KI10") {
        if file.count >= 0x2_0000 + 6 * 0x4000  return SEASONS;
        return .[];
    }
    if file.count >= 0x2000 + 6 * 0x4000  return ONE;
    return .[];
}

// The prologue's cut-ins (PROLODIR/CUT_xx.NBN): the same six sheets from
// +0, their CLUT after them at +0x18000 (game-internals §7 "Event pictures").
PROLOGUE_CUT :: Event_Picture.{0x1_8000, 0, ""};

event_decode :: (file: [] u8, pic: Event_Picture) -> Picture, error: string {
    if pic.clut + 512 > file.count || pic.sheets + 6 * 0x4000 > file.count  return .{}, "This isn't an event picture.";
    clut: [256] u32;
    for i: 0..255  clut[i] = psx_color((cast(*u16) (file.data + pic.clut))[i]);
    p := new_picture(EVENT_W, EVENT_H);
    for y: 0..EVENT_H - 1  for x: 0..EVENT_W - 1 {
        sheet := (y / 128) * 3 + x / 128;
        put_pixel(*p, x, y, clut[file[pic.sheets + sheet * 0x4000 + (y % 128) * 128 + x % 128]]);
    }
    return p, "";
}

// --- Scene animations (MAIN_SD, CLUB_SD, HOLI_SD, ETC_SD) --------------------
// The little scenes the main screen plays for a week's command: the player
// (and the girl who joins in) as small sprites (game-internals §7 "Scene
// animations"). A file is loaded to 0x801E0000: a 256-colour CLUT at its
// start, frames (the EXE's frame format), scripts and lists of pointers, then
// 128x128 8bpp sheets. The EXE knows where each file's lists are: a table of
// three offsets per file (sheets, frames, scripts), found through the file's
// LBA in the game's tables. A script is a count, then (frame, duration)
// pairs; it plays once and holds its last frame. The player runs script v
// (v = 0 or 1, the outcome) and the girl script v + 2, 0x38 to his right.
// The launcher draws each outcome as a storyboard: a panel each time a frame
// changes, four to a row.
SD_BASE   :: 0x801E_0000;   // where the game loads the file
ETC_BASE  :: 0x8013_2000;   // where ETC.EXN is loaded (no header)
SD_GIRL_X :: 0x38;          // the girl's object right of the player's (EXE 0x80074540, 0x80074630)

Sd_Group :: struct { in_etc: bool; lbas: u32; offsets: u32; count: s64; title: string; }

// The game's tables: the files' LBAs, and the three offsets for each (EXE
// 0x8007C560, 0x8007C5CC, 0x8007C638, 0x8007C6A8 read them). HOLI's table
// has a 13th entry, MAIN_SD/SD_P06 again; ETC_SD's LBAs are in ETC.EXN.
SD_GROUPS :: Sd_Group.[
    .{false, 0x800B_67AC, 0x800C_9F60, 25, "Weekday"},
    .{false, 0x800B_6810, 0x800C_A048, 32, "Club"},
    .{false, 0x800B_69E0, 0x800C_9FF8, 12, "Holiday"},
    .{true,  0x8015_071C, 0x800C_A108,  3, "Other"},
];

SD_MAX_SHEETS  :: 8;
SD_MAX_FRAMES  :: 64;
SD_MAX_SCRIPTS :: 8;
SD_MAX_STEPS   :: 64;

Sd_Anim :: struct {
    group:        s64;   // index into SD_GROUPS
    sheets:       [SD_MAX_SHEETS] s64;    // file offsets
    sheet_count:  s64;
    frames:       [SD_MAX_FRAMES] s64;
    frame_count:  s64;
    scripts:      [SD_MAX_SCRIPTS] s64;
    script_count: s64;
}

// The EXE's bytes at a RAM address (its header gives the load address).
exe_bytes_at :: (exe: [] u8, addr: u32, count: s64) -> *u8 {
    if exe.count < 0x800  return null;
    load := (cast(*u32) (exe.data + 0x18)).*;
    if addr < load  return null;
    o := cast(s64) (addr - load) + 0x800;
    if o + count > exe.count  return null;
    return exe.data + o;
}

// Which group a scene file belongs to, and its three offsets, by its LBA.
sd_lookup :: (exe: [] u8, etc: [] u8, lba: s64) -> found: bool, group: s64, offsets: [3] s64 {
    offsets: [3] s64;
    for g, gi: SD_GROUPS  for k: 0..g.count - 1 {
        word: *u32;
        if g.in_etc {
            o := cast(s64) (g.lbas - ETC_BASE) + 4 * k;
            if o + 4 > etc.count  break;
            word = cast(*u32) (etc.data + o);
        } else {
            word = cast(*u32) exe_bytes_at(exe, g.lbas + cast(u32) (4 * k), 4);
            if !word  break;
        }
        if word.* != cast(u32) lba  continue;
        h := cast(*u16) exe_bytes_at(exe, g.offsets + cast(u32) (6 * k), 6);
        if !h  return false, 0, offsets;
        for i: 0..2  offsets[i] = h[i];
        return true, gi, offsets;
    }
    return false, 0, offsets;
}

sd_parse :: (file: [] u8, group: s64, offsets: [3] s64) -> Sd_Anim, ok: bool {
    a: Sd_Anim;
    a.group = group;
    word :: (o: s64) -> s64 #expand {
        if o < 0 || o + 4 > file.count  return,invoker a, false;
        return cast(s64) (cast(*u32) (file.data + o)).* - SD_BASE;
    }
    half :: (o: s64) -> s64 #expand {
        if o < 0 || o + 2 > file.count  return,invoker a, false;
        return (cast(*s16) (file.data + o)).*;
    }
    sp, fp, cp := offsets[0], offsets[1], offsets[2];
    if !(sp < fp && fp < cp)  return a, false;
    a.sheet_count = (fp - sp) / 4;
    a.frame_count = (cp - fp) / 4;
    if a.sheet_count > SD_MAX_SHEETS || a.frame_count > SD_MAX_FRAMES  return a, false;
    for k: 0..a.sheet_count - 1 {
        a.sheets[k] = word(sp + 4 * k);
        if a.sheets[k] < 0x200 || a.sheets[k] + 0x4000 > file.count  return a, false;
    }
    for k: 0..a.frame_count - 1 {
        a.frames[k] = word(fp + 4 * k);
        if a.frames[k] < 0x200  return a, false;
        parts := half(a.frames[k]);
        if parts < 0 || a.frames[k] + 8 + 14 * parts > file.count  return a, false;
    }
    // The scripts' pointers run until the first word that isn't one.
    while a.script_count < SD_MAX_SCRIPTS {
        s := word(cp + 4 * a.script_count);
        if s < 0x200 || s >= a.sheets[0]  break;
        steps := half(s);
        if steps < 1 || steps > SD_MAX_STEPS || s + 2 + 4 * steps > file.count  return a, false;
        for i: 0..steps - 1 {
            frame := half(s + 2 + 4 * i);
            if frame < 0 || frame >= a.frame_count  return a, false;
        }
        a.scripts[a.script_count] = s;
        a.script_count += 1;
    }
    return a, a.script_count > 0;
}

// The outcomes a file plays: scripts 0 and 1 (the player's), or the one.
sd_takes :: (a: Sd_Anim) -> s64 { return min(a.script_count, 2); }

// The byte at (x, y) of a part starting at cell `cell`: 16x16 cells, eight
// to a row, the sheets one under the other.
sd_texel :: inline (file: [] u8, a: *Sd_Anim, cell: s64, x: s64, y: s64) -> u8 {
    sx := (cell % 8) * 16 + x;
    sy := (cell / 8) * 16 + y;
    sheet := sy / 128;
    if cell < 0 || sx >= 128 || sheet >= a.sheet_count  return 0;
    return file[a.sheets[sheet] + (sy % 128) * 128 + sx];
}

// Each opaque pixel of a frame, part 0 last (on top): `body` sees x, y and
// the byte v.
sd_frame_pixels :: (file: [] u8, a: *Sd_Anim, frame: s64, $body: Code) #expand {
    f := a.frames[frame];
    parts := cast(s64) (cast(*s16) (file.data + f)).*;
    for < k: 0..parts - 1 {
        s := cast(*s16) (file.data + f + 8 + 14 * k);
        px, py, cell := cast(s64) s[0], cast(s64) s[1], cast(s64) s[2];
        flags, w, h := s[4], cast(s64) s[5], cast(s64) s[6];
        for ty: 0..h - 1  for tx: 0..w - 1 {
            v := sd_texel(file, a, cell, tx, ty);
            if !v  continue;
            x := px + ifx flags & 2 then w - 1 - tx else tx;
            y := py + ifx flags & 1 then h - 1 - ty else ty;
            pixels :: #scope_make(#scope_parent(body));
            #scope_bind(pixels)(x, y, v);
            #insert,scope(pixels) body;
        }
    }
}

sd_board :: (file: [] u8, anim: Sd_Anim, take: s64) -> Picture, error: string {
    a := anim;
    if take < 0 || take >= a.script_count  return .{}, "This scene has no such version.";
    Object :: struct { script: s64; dx: s64; }
    objects: [2] Object;
    object_count := 1;
    objects[0] = .{a.scripts[take], 0};
    if a.script_count >= take + 3 { objects[1] = .{a.scripts[take + 2], SD_GIRL_X}; object_count = 2; }

    step :: (file: [] u8, script: s64, i: s64) -> frame: s64, duration: s64 {
        pair := cast(*s16) (file.data + script + 2 + 4 * i);
        return pair[0], pair[1];
    }
    step_count :: (file: [] u8, script: s64) -> s64 { return (cast(*s16) (file.data + script)).*; }
    // The frame an object shows at time t: the last step started by then.
    frame_at :: (file: [] u8, script: s64, t: s64) -> s64 {
        frame, start := step(file, script, 0);
        start = 0;
        for i: 0..step_count(file, script) - 1 {
            if start > t  break;
            f, d := step(file, script, i);
            frame = f;
            start += d;
        }
        return frame;
    }
    // A panel at every time a step starts, unless nothing changed.
    times: [..] s64;
    times.allocator = temp;
    for o: 0..object_count - 1 {
        t: s64;
        for i: 0..step_count(file, objects[o].script) - 1 {
            array_add_if_unique(*times, t);
            _, d := step(file, objects[o].script, i);
            t += d;
        }
    }
    for i: 1..times.count - 1  for < j: i..1 {
        if times[j - 1] <= times[j]  break;
        times[j - 1], times[j] = times[j], times[j - 1];
    }
    Panel :: struct { frame: [2] s64; }
    panels: [..] Panel;
    panels.allocator = temp;
    for t: times {
        p: Panel;
        for o: 0..object_count - 1  p.frame[o] = frame_at(file, objects[o].script, t);
        if panels.count {
            last := panels[panels.count - 1];
            if last.frame[0] == p.frame[0] && last.frame[1] == p.frame[1]  continue;
        }
        array_add(*panels, p);
    }

    // One frame of reference for every panel: the box around all they draw.
    x0, y0, x1, y1 := 1 << 30, 1 << 30, -(1 << 30), -(1 << 30);
    for p: panels  for o: 0..object_count - 1 {
        dx := objects[o].dx;
        sd_frame_pixels(file, *a, p.frame[o], #code {
            x0 = min(x0, x + dx);     y0 = min(y0, y);
            x1 = max(x1, x + dx + 1); y1 = max(y1, y + 1);
        });
    }
    if x1 <= x0  return .{}, "This scene draws nothing.";

    GAP :: 24;   // between panels: wide enough to tell one panel's pair from the next
    columns := min(4, panels.count);
    rows := (panels.count + columns - 1) / columns;
    pw, ph := x1 - x0 + GAP, y1 - y0 + GAP;
    clut: [256] u32;
    for i: 0..255  clut[i] = psx_color((cast(*u16) file.data)[i]);
    pic := new_picture(columns * pw - GAP, rows * ph - GAP);
    for p, n: panels  for o: 0..object_count - 1 {
        ox := (n % columns) * pw - x0 + objects[o].dx;
        oy := (n / columns) * ph - y0;
        sd_frame_pixels(file, *a, p.frame[o], #code { put_pixel(*pic, ox + x, oy + y, clut[v]); });
    }
    return pic, "";
}

// --- Endings (END_OBJ, LASTPHOT, STAFF2) ----------------------------------
// (game-internals §7 "Ending pictures".) Most are grids of 128x128 8bpp
// sheets with a 256-colour CLUT, sheet k at column k % columns, row
// k / columns, cut to what the screen shows:
// - END_xx.BIN (ENDING.EXN): the girl at the tree, 12 sheets from 0x2000 as
//   12 sprites three to a row (0x801364xx-0x801365F8), CLUT at 0: 384x512.
// - END_AL.BIN: the ending alone, six sheets from 0xA000 as the event
//   pictures' drawer 0x80084E90 places them (from (-160, -120)), shown on
//   the whole 320x240 screen; its CLUTs at 0 and 0x22000 are the same.
// - LASTPHOT/LASTP_xx.NBN (ETC.EXN): the last photo, 2x2 sheets from 0 at
//   (-128, -120) through 0x8004A1A0, CLUT at 0x10000: 256x240 on screen.
//   ALL_C.NBN, the all-clear picture: 3x2 at (-160, -120), CLUT at 0x18000.
// The staff roll's pictures (END_OBJ/STAFTXxx.BIN, STAFF2/STAF2xx.NBN) are
// 4bpp instead: three 128x128 sheets 0x2000 bytes apart (0x80048514 mode 2:
// 32 halfwords x 128 rows), drawn here side by side, with the one 16-colour
// CLUT of STAFFCOL.BIN (+0x20) or STAF2COL.NBN (+0).
Sheet_Grid :: struct { clut: s64; sheets: s64; columns: s64; rows: s64; w: s64; h: s64; }

ENDING_GIRL :: Sheet_Grid.{0,       0x2000, 3, 4, 384, 512};
ENDING_ALONE :: Sheet_Grid.{0,       0xA000, 3, 2, 320, 240};
LAST_PHOTO  :: Sheet_Grid.{0x1_0000, 0,     2, 2, 256, 240};
ALL_CLEAR   :: Sheet_Grid.{0x1_8000, 0,     3, 2, 320, 240};

grid_decode :: (file: [] u8, g: Sheet_Grid) -> Picture, error: string {
    if g.clut + 512 > file.count || g.sheets + g.columns * g.rows * 0x4000 > file.count  return .{}, "This file is shorter than its picture.";
    if g.w > g.columns * 128 || g.h > g.rows * 128  return .{}, "The picture is larger than its sheets.";
    clut: [256] u32;
    for i: 0..255  clut[i] = psx_color((cast(*u16) (file.data + g.clut))[i]);
    p := new_picture(g.w, g.h);
    for y: 0..g.h - 1  for x: 0..g.w - 1 {
        sheet := (y / 128) * g.columns + x / 128;
        put_pixel(*p, x, y, clut[file[g.sheets + sheet * 0x4000 + (y % 128) * 128 + x % 128]]);
    }
    return p, "";
}

STAFF_SHEETS :: 3;

staff_decode :: (file: [] u8, colors: [] u8, clut_at: s64) -> Picture, error: string {
    if file.count < STAFF_SHEETS * 0x2000  return .{}, "This file is shorter than its picture.";
    if clut_at + 32 > colors.count  return .{}, "The staff roll's colours aren't there.";
    clut: [16] u32;
    for i: 0..15  clut[i] = psx_color((cast(*u16) (colors.data + clut_at))[i]);
    p := new_picture(STAFF_SHEETS * 128, 128);
    for y: 0..127  for x: 0..STAFF_SHEETS * 128 - 1 {
        b := file[(x / 128) * 0x2000 + y * 64 + (x % 128) / 2];
        put_pixel(*p, x, y, clut[ifx x & 1 then b >> 4 else b & 15]);
    }
    return p, "";
}

// Who the ending files show, by their letters (the portraits' and more:
// LASTPHOT's IZ and YU, STAFF2's KS, KT, MK and NZ, matched by comparing
// each with its STAFTX twin).
ending_who :: (code: string) -> string {
    MORE :: struct { prefix: string; name: string; }.[
        .{"IZ", "Ijuin"}, .{"YU", "Yumi"}, .{"KS", "Mio"}, .{"KT", "Ayako"}, .{"MK", "Megumi"}, .{"NZ", "Saki"},
    ];
    for MORE  if code == it.prefix  return it.name;
    for PORTRAIT_NAMES  if code == it.prefix  return it.name;
    return "";
}

// The title of an ending picture by its file's name; empty for the files
// that aren't one (END_TREE, RUNNING, the staff roll's colours).
ending_title :: (name: string) -> string {
    who :: (code: string) -> string #expand {
        w := ending_who(code);
        return ifx w then w else code;
    }
    if name == "END_AL"  return "Ending, alone";
    if name == "ALL_C"  return "All clear";
    if name == "EBD_KY"  return "Nozomi's ending (unused)";
    if name == "END_KI2"  return "Mio's ending (without glasses)";
    if name == "END_KY2"  return "Nozomi's ending (2)";
    if begins_with(name, "END_") && name.count == 6 && name != "END_AL" {
        code := slice(name, 4, 2);
        if ending_who(code)  return tprint("%'s ending", ending_who(code));
    }
    if begins_with(name, "LASTP_") && name.count == 8  return tprint("Last photo: %", who(slice(name, 6, 2)));
    if begins_with(name, "STAFTX") && name.count == 8  return tprint("Staff roll: %", who(slice(name, 6, 2)));
    if begins_with(name, "STAF2") && name.count == 7 && name != "STAF2COL"  return tprint("Staff roll: % (2)", who(slice(name, 5, 2)));
    return "";
}

// --- Sprite sheets (BUNKASD, TARA_OBJ, FUKUTEST) ---------------------------
// (game-internals §7 "Sprite sheets".) Files whose 128x128 8bpp sheets the
// game uploads one by one (0x80048514 mode 1, the event pictures' drawer
// 0x80084E90, LoadImage), drawn here as they are, `columns` to a row, with
// a CLUT from the file. Where the file's sprite parts (14 bytes: x, y,
// cell, texture word, 0, w, h) name a CLUT for a sheet (the texture word's
// high byte: a per-file high nibble, the CLUT in the low one), the sheet
// gets the CLUT its parts use most; otherwise the first. Offsets are from
// the overlays' upload code (tools/vram_uploads.py) and were checked by
// drawing every sheet.
Sheet_Set :: struct {
    path:       string;
    title:      string;
    category:   string;
    clut:       s64;    // the first 256-colour CLUT; CLUT k is 512·k after it
    first:      s64;    // a run of sheets 0x4000 apart
    count:      s64;
    more:       s64;    // a second run (0: none)
    more_count: s64;
    columns:    s64;
}

SHEET_SETS :: Sheet_Set.[
    .{"CDROM/BUNKASD/B_BUNGEI.BIN", "Festival stage: literature club", "Sprite sheets", 0, 0x2000, 9, 0, 0, 4},
    .{"CDROM/BUNKASD/B_DENNOU.BIN", "Festival stage: computer club", "Sprite sheets", 0, 0x2000, 15, 0, 0, 4},
    .{"CDROM/BUNKASD/B_JIKKEN.BIN", "Festival stage: science experiment", "Sprite sheets", 0, 0x2000, 9, 0x2B31C, 3, 4},
    .{"CDROM/BUNKASD/B_KARUTO.BIN", "Festival stage: Quiz Squadron Cultman", "Sprite sheets", 0x66D58, 0x2D58, 25, 0, 0, 4},
    .{"CDROM/BUNKASD/B_KINTA.BIN",  "Festival stage: Kintaro Samurai", "Sprite sheets", 0x3AA8, 0x5AA8, 21, 0, 0, 4},
    .{"CDROM/BUNKASD/B_LASER.BIN",  "Festival stage: laser show", "Sprite sheets", 0, 0x2000, 8, 0x242B0, 3, 4},
    .{"CDROM/BUNKASD/B_ROMEO.BIN",  "Festival stage: Romeo and Julietta", "Sprite sheets", 0xDE4, 0x2DE4, 13, 0, 0, 4},
    .{"CDROM/BUNKASD/B_SUISOU.BIN", "Festival stage: brass band", "Sprite sheets", 0, 0x2000, 10, 0, 0, 4},
    .{"CDROM/BUNKASD/B_TENSOU.BIN", "Festival stage: teleporter", "Sprite sheets", 0, 0x200, 8, 0x2A5D4, 3, 4},
    .{"CDROM/TARA_OBJ/BUS.BIN",      "Bus (school trip)", "Sprite sheets", 0x200, 0x2000, 1, 0, 0, 4},
    .{"CDROM/TARA_OBJ/CLUBMAST.BIN", "Contest effects", "Sprite sheets", 0, 0x2000, 13, 0, 0, 4},
    .{"CDROM/TARA_OBJ/HANA.BIN",     "Petals (dates)", "Sprite sheets", 0, 0x4000, 3, 0, 0, 4},
    .{"CDROM/TARA_OBJ/HOSI.BIN",     "Stars (New Year)", "Sprite sheets", 0, 0x2000, 1, 0, 0, 4},
    .{"CDROM/TARA_OBJ/KANRAN.BIN",   "Roller coaster (dates)", "Sprite sheets", 0x18000, 0, 6, 0, 0, 3},
    .{"CDROM/TARA_OBJ/NI_PARA.BIN",  "Light displays (dates)", "Sprite sheets", 0, 0x2000, 3, 0, 0, 4},
    .{"CDROM/TARA_OBJ/OMIKUJI.BIN",  "Fortune slips (New Year)", "Sprite sheets", 0, 0x4000, 2, 0, 0, 4},
    .{"CDROM/TARA_OBJ/XMAS_PRE.BIN", "Christmas presents", "Sprite sheets", 0, 0x2000, 9, 0, 0, 4},
    .{"CDROM/TARA_OBJ/XMASTREE.BIN", "Christmas tree lights", "Sprite sheets", 0, 0x200, 1, 0, 0, 4},
    .{"CDROM/TARA_OBJ/YUKI.BIN",     "Windows (snow)", "Sprite sheets", 0x4000, 0, 1, 0, 0, 4},
    .{"CDROM/EVENT/EV_HI06.BIN",     "School trip: standing parts", "Sprite sheets", 0, 0x2000, 4, 0, 0, 4},
    .{"CDROM/FUKUTEST/CLUBMAST.NBN", "Contest effects (2)", "Sprite sheets", 0, 0x2000, 13, 0, 0, 4},
    .{"CDROM/FUKUTEST/FILESEL.NBN",  "Album screen", "Sprite sheets", 0, 0x2000, 8, 0, 0, 4},
    .{"CDROM/FUKUTEST/JOHO.NBN",     "Info card faces", "Sprite sheets", 0x10200, 0, 4, 0, 0, 4},
    .{"CDROM/FUKUTEST/OPEN.NBN",     "Opening", "Sprite sheets", 0, 0x4000, 20, 0, 0, 4},
    .{"CDROM/FUKUTEST/O_31_01.NBN",  "Prologue picture 1", "Prologue", 0x20000, 0, 8, 0, 0, 4},
    .{"CDROM/FUKUTEST/O_31_02.NBN",  "Prologue picture 2", "Prologue", 0x20000, 0, 8, 0, 0, 4},
    .{"CDROM/FUKUTEST/O_31_03.NBN",  "Prologue picture 3", "Prologue", 0x20000, 0, 8, 0, 0, 4},
    .{"CDROM/FUKUTEST/O_31_04.NBN",  "Prologue picture 4", "Prologue", 0x18000, 0, 6, 0, 0, 3},
    .{"CDROM/FUKUTEST/O_31_05L.NBN", "Prologue picture 5 (left)", "Prologue", 0x10000, 0, 4, 0, 0, 4},
    .{"CDROM/FUKUTEST/O_31_05R.NBN", "Prologue picture 5 (right)", "Prologue", 0x10000, 0, 4, 0, 0, 4},
    .{"CDROM/FUKUTEST/O_31_06.NBN",  "Prologue picture 6", "Prologue", 0x18000, 0, 6, 0, 0, 3},
    .{"CDROM/FUKUTEST/O_31_07.NBN",  "Prologue picture 7", "Prologue", 0x10000, 0, 4, 0, 0, 4},
];

SHEET_MAX :: 32;

sheet_offset :: (s: Sheet_Set, k: s64) -> s64 {
    if k < s.count  return s.first + 0x4000 * k;
    return s.more + 0x4000 * (k - s.count);
}

// The CLUT each sheet's parts use most, -1 where no part names one.
sheet_part_cluts :: (file: [] u8, sheets: s64) -> [SHEET_MAX] s64 {
    result: [SHEET_MAX] s64;
    for * result  it.* = -1;
    nibbles: [16] s64;
    counts: [SHEET_MAX][16][16] s64;   // [sheet][high nibble][CLUT]
    p := 0;
    while p + 14 <= file.count {
        defer p += 2;
        part := cast(*u16) (file.data + p);
        cell, tex, flags, w, h := part[2], part[3], part[4], part[5], part[6];
        if flags || !tex || tex & 0xFF || !w || !h || w > 0x80 || h > 0x80 || w % 16 || h % 16 || cell >= 0x800  continue;
        nibbles[tex >> 12] += 1;
        sheet := cell / 64;
        if sheet < sheets && sheet < SHEET_MAX  counts[sheet][tex >> 12][(tex >> 8) & 15] += 1;
    }
    high := 0;
    for nibbles  if it > nibbles[high]  high = it_index;
    if nibbles[high] < 20  return result;
    for k: 0..min(sheets, SHEET_MAX) - 1 {
        best, most := -1, 0;
        for c: 0..15  if counts[k][high][c] > most { best = c; most = counts[k][high][c]; }
        result[k] = best;
    }
    return result;
}

sheet_set_decode :: (file: [] u8, s: Sheet_Set) -> Picture, error: string {
    total := s.count + s.more_count;
    if total > SHEET_MAX || s.columns <= 0  return .{}, "Too many sheets.";
    for k: 0..total - 1  if sheet_offset(s, k) + 0x4000 > file.count  return .{}, "This file is shorter than its sheets.";
    if s.clut + 512 > file.count  return .{}, "This file is shorter than its colours.";
    cluts := sheet_part_cluts(file, total);
    columns := min(s.columns, total);
    rows := (total + columns - 1) / columns;
    p := new_picture(columns * 128, rows * 128);
    for k: 0..total - 1 {
        at := s.clut + 512 * max(cluts[k], 0);
        if at + 512 > file.count  at = s.clut;
        clut: [256] u32;
        for i: 0..255  clut[i] = psx_color((cast(*u16) (file.data + at))[i]);
        o := sheet_offset(s, k);
        ox, oy := (k % columns) * 128, (k / columns) * 128;
        for y: 0..127  for x: 0..127  put_pixel(*p, ox + x, oy + y, clut[file[o + y * 128 + x]]);
    }
    return p, "";
}

// --- Menu and minigame sheets (TITLE, OPTION, MAINROM, KINGYO) --------------
// (game-internals §7 "Menu sheets".) Sheets whose sprites each pick their own
// CLUT, some from the EXE. The tables (ui_sheets.jai) come from the native
// port's VRAM and primitive dumps (tools/ui_sheets.py): for each sheet, the
// CLUT that covered most of what the game drew from it, and the rectangles
// drawn with another. Texels nothing drew use the sheet's CLUT.
Ui_Picture :: struct {
    path:     string;
    category: string;
    name:     string;
    title:   string;
    bpp:     s64;     // 4 or 8
    stride:  s64;     // bytes per row; a sheet is 128 rows, stride·8/bpp texels wide
    columns: s64;
    first:   s64;     // into UI_SHEETS
    count:   s64;
}

Ui_Sheet :: struct {
    base:          s64;
    clut_path:     string;   // "": the sheet's own file; else another disc file (the EXE, a card)
    clut:          s64;
    first_region:  s64;      // into UI_REGIONS
    region_count:  s64;
}

Ui_Region :: struct {
    x0, y0, x1, y1: s64;     // texels of the sheet, inclusive
    clut_path:      string;
    clut:           s64;
}

#load "ui_sheets.jai";

Clut_File :: struct {
    path: string;
    data: [] u8;
}

// The other files a picture's CLUTs come from (each once).
ui_clut_paths :: (u: Ui_Picture) -> [..] string /* temp */ {
    paths: [..] string;
    paths.allocator = temp;
    for k: 0..u.count - 1 {
        s := UI_SHEETS[u.first + k];
        if s.clut_path  array_add_if_unique(*paths, s.clut_path);
        for r: 0..s.region_count - 1 {
            g := UI_REGIONS[s.first_region + r];
            if g.clut_path  array_add_if_unique(*paths, g.clut_path);
        }
    }
    return paths;
}

ui_picture_decode :: (file: [] u8, sources: [] Clut_File, u: Ui_Picture) -> Picture, error: string {
    if u.count <= 0 || u.columns <= 0 || (u.bpp != 4 && u.bpp != 8)  return .{}, "This picture's table is wrong.";
    colors := ifx u.bpp == 8 then 256 else 16;
    width := u.stride * 8 / u.bpp;
    if width <= 0 || width > 1024  return .{}, "This picture's table is wrong.";
    for k: 0..u.count - 1  if UI_SHEETS[u.first + k].base + 128 * u.stride > file.count  return .{}, "This file is shorter than its sheets.";
    columns := min(u.columns, u.count);
    rows := (u.count + columns - 1) / columns;
    p := new_picture(columns * width, rows * 128);
    for k: 0..u.count - 1 {
        s := UI_SHEETS[u.first + k];
        ox, oy := (k % columns) * width, (k / columns) * 128;
        for r: -1..s.region_count - 1 {
            x0, y0, x1, y1, clut_path, at := 0, 0, width - 1, 127, s.clut_path, s.clut;
            if r >= 0 {
                g := UI_REGIONS[s.first_region + r];
                x0, y0, x1, y1, clut_path, at = g.x0, g.y0, g.x1, g.y1, g.clut_path, g.clut;
            }
            source := file;
            if clut_path {
                found := false;
                for sources  if it.path == clut_path { source = it.data; found = true; break; }
                if !found { free_picture(*p); return .{}, tprint("Its colours are in %, which wasn't read.", clut_path); }
            }
            if at < 0 || at + 2 * colors > source.count { free_picture(*p); return .{}, "A sprite's colours are past the end of their file."; }
            clut: [256] u32;
            for i: 0..colors - 1  clut[i] = psx_color((cast(*u16) (source.data + at))[i]);
            for y: max(y0, 0)..min(y1, 127)  for x: max(x0, 0)..min(x1, width - 1) {
                index: u8;
                if u.bpp == 8  index = file[s.base + y * u.stride + x];
                else {
                    b := file[s.base + y * u.stride + x / 2];
                    index = ifx x & 1 then b >> 4 else b & 15;
                }
                put_pixel(*p, ox + x, oy + y, clut[index]);
            }
        }
    }
    return p, "";
}

// --- Battle backgrounds (BATTLE/*.BIN) --------------------------------------
// (game-internals §7 "BATTLE".) RPG_BAT.EXN fills a descriptor per battle
// (0x8014D380, by the kind in 0x8015EB98) with constant addresses into the
// file it loaded: 0x8015EE8C a list of five sheet pointers (uploaded to
// texture slots 0x15-0x19), 0x8015EEA4 the frame table, 0x8015EED4 a bank
// of 256-colour CLUTs. Frame 0 is the background: parts (x, y, cell,
// texture word, 0, w, h) whose cell c is 8x8 tile c % 256 (16 to a row) of
// sheet c / 256 in that list, and whose texture word's high byte is the
// CLUT row, uploaded from the bank + 512 * (row - 0x10). The Boss's battle
// (kind 0x10) has its background in VS_PARK or VS_UTYU, read to 0x801B1000,
// and its CLUTs in VS_BAN, read to 0x80180000 with it.
Battle_Background :: struct {
    path:      string;
    title:     string;
    base:      u32;     // where RPG_BAT reads the file
    sheets:    s64;     // file offset of the sheet list
    frames:    s64;     // file offset of the frame table
    clut_path: string;  // the file with the CLUT bank
    bank:      s64;     // its offset there
}

BATTLE_BACKGROUNDS :: Battle_Background.[
    .{"CDROM/BATTLE/VS_HABU.BIN", "Battle: the habu snake", 0x8018_0000, 0x35758, 0x3576C, "CDROM/BATTLE/VS_HABU.BIN", 0x3D94C},
    .{"CDROM/BATTLE/VS_SIKA.BIN", "Battle: the deer", 0x8018_0000, 0x2D620, 0x2D634, "CDROM/BATTLE/VS_SIKA.BIN", 0x35814},
    .{"CDROM/BATTLE/VS_KUMA.BIN", "Battle: the bear", 0x8018_0000, 0x2D638, 0x2D64C, "CDROM/BATTLE/VS_KUMA.BIN", 0x3582C},
    .{"CDROM/BATTLE/VS_ROBO.BIN", "Battle: the robot", 0x8018_0000, 0x3FFA0, 0x3FFB4, "CDROM/BATTLE/VS_ROBO.BIN", 0x48194},
    .{"CDROM/BATTLE/VS_UFO.BIN",  "Battle: the UFO", 0x8018_0000, 0x420A4, 0x420B8, "CDROM/BATTLE/VS_UFO.BIN", 0x4A298},
    .{"CDROM/BATTLE/VS_PARK.BIN", "Battle: the Boss (park)", 0x801B_1000, 0x14DC8, 0x14DDC, "CDROM/BATTLE/VS_BAN.BIN", 0x2EB90},
    .{"CDROM/BATTLE/VS_UTYU.BIN", "Battle: the Boss (space)", 0x801B_1000, 0x14DC8, 0x14DDC, "CDROM/BATTLE/VS_BAN.BIN", 0x2EB90},
];

battle_decode :: (file: [] u8, colors: [] u8, b: Battle_Background) -> Picture, error: string {
    pointer :: (at: s64) -> s64 #expand {
        if at < 0 || at + 4 > file.count  return,invoker .{}, "A pointer leaves the file.";
        return cast(s64) (cast(*u32) (file.data + at)).* - cast(s64) b.base;
    }
    sheets: [5] s64;
    for * sheets  it.* = pointer(b.sheets + 4 * it_index);
    frame := pointer(b.frames);
    if frame < 0 || frame + 8 > file.count  return .{}, "The frame table leaves the file.";
    parts := cast(s64) (cast(*s16) (file.data + frame)).*;
    if parts <= 0 || parts > 32 || frame + 8 + 14 * parts > file.count  return .{}, "The background frame isn't there.";
    w, h := 0, 0;
    for k: 0..parts - 1 {
        part := cast(*s16) (file.data + frame + 8 + 14 * k);
        w = max(w, cast(s64) part[0] + part[5]);
        h = max(h, cast(s64) part[1] + part[6]);
    }
    if w <= 0 || h <= 0 || w > 512 || h > 512  return .{}, "The background has no size.";
    p := new_picture(w, h);
    for k: 0..parts - 1 {
        part := cast(*s16) (file.data + frame + 8 + 14 * k);
        x0, y0 := cast(s64) part[0], cast(s64) part[1];
        cell, tex := cast(s64) cast(u16) part[2], cast(s64) cast(u16) part[3];
        pw, ph := cast(s64) part[5], cast(s64) part[6];
        if cell / 256 >= sheets.count || (tex >> 8) < 0x10 || x0 < 0 || y0 < 0 { free_picture(*p); return .{}, "A part names no sheet or CLUT."; }
        sheet := sheets[cell / 256];
        cx, cy := (cell % 16) * 8, ((cell % 256) / 16) * 8;
        if sheet < 0 || sheet + 0x4000 > file.count || cx + pw > 128 || cy + ph > 128 { free_picture(*p); return .{}, "A part leaves its sheet."; }
        at := b.bank + 512 * ((tex >> 8) - 0x10);
        if at + 512 > colors.count { free_picture(*p); return .{}, "The CLUT isn't there."; }
        clut: [256] u32;
        for i: 0..255  clut[i] = psx_color((cast(*u16) (colors.data + at))[i]);
        for y: 0..ph - 1  for x: 0..pw - 1
            put_pixel(*p, x0 + x, y0 + y, clut[file[sheet + (cy + y) * 128 + cx + x]]);
    }
    return p, "";
}

// --- Battle sprites (BATTLE/*.BIN) ------------------------------------------
// (game-internals §7 "BATTLE".) Besides the background, RPG_BAT's descriptor
// names sprite sets: a sheet list, a frame table, and the table after it
// (where the frames end). 0x8015EE90/EEA8/EEC0 the enemy, EE94/EEAC/EEC4
// the helper, EE98/EEB0/EEC8 the hero, all in the enemy's file; EE9C/EEB4/
// EECC the player's club skill (VS_BUN ... VS_HOME at 0x801D8000, by club)
// and EEA0/EEB8/EED0 the companion (VS_HUJI ... VS_YOSI at 0x801C7000).
// Their sprite objects carry a CLUT row in byte +0x43 (0x12, 0x18, 0x1E,
// 0x1D, 0x1C), which the EXE's drawer (0x80047C24) uses instead of the
// parts' texture word; RPG_BAT uploads those rows from the enemy file's
// banks (0x8015EED8, EEDC, EEE4, EEE4, EEE0) + 512 * k, k by battle, club
// or companion. The party's banks are the same in every enemy file (the
// UFO's companion bank aside), so they're read from VS_HABU. A part's
// cell c is 8x8 tile c % 256 of sheet c / 256 of the object's list
// (0x80048C84 reads it from the object's list, +0x34). Each frame is
// cropped to its parts and laid out in a grid.
Battle_Sprites :: struct {
    path:    string;
    title:   string;
    name:    string;
    base:    u32;
    sheets:  s64;   // file offset of the sheet list
    count:   s64;   // its length
    frames:  s64;   // file offset of the frame table
    frame_count: s64;
    clut_path: string;  // the file with the CLUT ("": this one)
    clut:    s64;   // offset of the 256-colour CLUT there
}

BATTLE_SPRITES :: Battle_Sprites.[
    .{"CDROM/BATTLE/VS_HABU.BIN", "Battle sprites: the habu snake", "VS_HABU_SPRITES", 0x8018_0000, 0x148E0, 3, 0x148EC, 24, "", 0x3594C},
    .{"CDROM/BATTLE/VS_SIKA.BIN", "Battle sprites: the deer", "VS_SIKA_SPRITES", 0x8018_0000, 0xC7E4, 3, 0xC7F0, 21, "", 0x2DA14},
    .{"CDROM/BATTLE/VS_KUMA.BIN", "Battle sprites: the bear", "VS_KUMA_SPRITES", 0x8018_0000, 0xC810, 3, 0xC81C, 16, "", 0x2DC2C},
    .{"CDROM/BATTLE/VS_ROBO.BIN", "Battle sprites: the robot", "VS_ROBO_SPRITES", 0x8018_0000, 0x9030, 7, 0x904C, 74, "", 0x40994},
    .{"CDROM/BATTLE/VS_UFO.BIN",  "Battle sprites: the UFO", "VS_UFO_SPRITES", 0x8018_0000, 0x21234, 3, 0x21240, 29, "", 0x42C98},
    .{"CDROM/BATTLE/VS_BAN.BIN",  "Battle sprites: the Boss", "VS_BAN_SPRITES", 0x8018_0000, 0x8AC0, 7, 0x8ADC, 29, "", 0x27190},
    .{"CDROM/BATTLE/VS_HABU.BIN", "Battle sprites: the hero", "HERO_SPRITES", 0x8018_0000, 0x3F9A4, 2, 0x14598, 29, "", 0x3B94C},
    .{"CDROM/BATTLE/VS_HABU.BIN", "Battle sprites: helper (habu battle)", "VS_HABU_HELPER", 0x8018_0000, 0xC1F8, 3, 0xC204, 18, "", 0x3994C},
    .{"CDROM/BATTLE/VS_SIKA.BIN", "Battle sprites: helper (deer battle)", "VS_SIKA_HELPER", 0x8018_0000, 0x3781C, 1, 0x4160, 12, "", 0x31A14},
    .{"CDROM/BATTLE/VS_KUMA.BIN", "Battle sprites: helper (bear battle)", "VS_KUMA_HELPER", 0x8018_0000, 0x37864, 1, 0x41FC, 16, "", 0x31C2C},
    .{"CDROM/BATTLE/VS_UFO.BIN", "Battle sprites: Yuina (UFO battle)", "VS_UFO_YUINA", 0x8018_0000, 0x790, 6, 0x7A8, 47, "", 0x46898},
    .{"CDROM/BATTLE/VS_HUJI.BIN", "Battle sprites: Shiori", "VS_HUJI", 0x801C_7000, 0x4164, 1, 0x114, 9, "CDROM/BATTLE/VS_HABU.BIN", 0x3794C},
    .{"CDROM/BATTLE/VS_KISA.BIN", "Battle sprites: Mio", "VS_KISA", 0x801C_7000, 0x82CC, 2, 0x8250, 16, "CDROM/BATTLE/VS_HABU.BIN", 0x37B4C},
    .{"CDROM/BATTLE/VS_HIMO.BIN", "Battle sprites: Yuina", "VS_HIMO", 0x801C_7000, 0x1076C, 4, 0x1077C, 46, "CDROM/BATTLE/VS_HABU.BIN", 0x37D4C},
    .{"CDROM/BATTLE/VS_KATA.BIN", "Battle sprites: Ayako", "VS_KATA", 0x801C_7000, 0xC1F0, 3, 0xC1FC, 16, "CDROM/BATTLE/VS_HABU.BIN", 0x37F4C},
    .{"CDROM/BATTLE/VS_NIJI.BIN", "Battle sprites: Saki", "VS_NIJI", 0x801C_7000, 0x8380, 2, 0x82EC, 24, "CDROM/BATTLE/VS_HABU.BIN", 0x3814C},
    .{"CDROM/BATTLE/VS_KOSI.BIN", "Battle sprites: Yukari", "VS_KOSI", 0x801C_7000, 0x8228, 2, 0x81B8, 15, "CDROM/BATTLE/VS_HABU.BIN", 0x3834C},
    .{"CDROM/BATTLE/VS_KIYO.BIN", "Battle sprites: Nozomi", "VS_KIYO", 0x801C_7000, 0xC2F4, 3, 0xC300, 22, "CDROM/BATTLE/VS_HABU.BIN", 0x3854C},
    .{"CDROM/BATTLE/VS_KAGA.BIN", "Battle sprites: Mira", "VS_KAGA", 0x801C_7000, 0xC348, 2, 0xC2AC, 22, "CDROM/BATTLE/VS_HABU.BIN", 0x3874C},
    .{"CDROM/BATTLE/VS_ASA.BIN", "Battle sprites: Yuko", "VS_ASA", 0x801C_7000, 0x82B0, 2, 0x230, 18, "CDROM/BATTLE/VS_HABU.BIN", 0x3894C},
    .{"CDROM/BATTLE/VS_MIKI.BIN", "Battle sprites: Megumi", "VS_MIKI", 0x801C_7000, 0x41FC, 1, 0x418C, 11, "CDROM/BATTLE/VS_HABU.BIN", 0x38B4C},
    .{"CDROM/BATTLE/VS_YUMI.BIN", "Battle sprites: Yumi", "VS_YUMI", 0x801C_7000, 0x82EC, 2, 0x8254, 20, "CDROM/BATTLE/VS_HABU.BIN", 0x38D4C},
    .{"CDROM/BATTLE/VS_YOSI.BIN", "Battle sprites: Yoshio", "VS_YOSI", 0x801C_7000, 0xC2C8, 3, 0xC2D4, 22, "CDROM/BATTLE/VS_HABU.BIN", 0x3934C},
    .{"CDROM/BATTLE/VS_BUN.BIN", "Battle sprites: club skill (Literature)", "VS_BUN", 0x801D_8000, 0x106C0, 4, 0x106D0, 42, "CDROM/BATTLE/VS_HABU.BIN", 0x3C54C},
    .{"CDROM/BATTLE/VS_ACT.BIN", "Battle sprites: club skill (Drama)", "VS_ACT", 0x801D_8000, 0x2A0, 4, 0x2B0, 17, "CDROM/BATTLE/VS_HABU.BIN", 0x3C74C},
    .{"CDROM/BATTLE/VS_SCIE.BIN", "Battle sprites: club skill (Science)", "VS_SCIE", 0x801D_8000, 0x868, 4, 0x878, 45, "CDROM/BATTLE/VS_HABU.BIN", 0x3CB4C},
    .{"CDROM/BATTLE/VS_DENN.BIN", "Battle sprites: club skill (Computer)", "VS_DENN", 0x801D_8000, 0x14528, 5, 0x1453C, 24, "CDROM/BATTLE/VS_HABU.BIN", 0x3C94C},
    .{"CDROM/BATTLE/VS_ARTS.BIN", "Battle sprites: club skill (Art)", "VS_ARTS", 0x801D_8000, 0x268, 5, 0x27C, 16, "CDROM/BATTLE/VS_HABU.BIN", 0x3CD4C},
    .{"CDROM/BATTLE/VS_BLOW.BIN", "Battle sprites: club skill (Band)", "VS_BLOW", 0x801D_8000, 0x814, 4, 0x824, 33, "CDROM/BATTLE/VS_HABU.BIN", 0x3CF4C},
    .{"CDROM/BATTLE/VS_YAKY.BIN", "Battle sprites: club skill (Baseball)", "VS_YAKY", 0x801D_8000, 0xC308, 3, 0xC314, 20, "CDROM/BATTLE/VS_HABU.BIN", 0x3BB4C},
    .{"CDROM/BATTLE/VS_SOCC.BIN", "Battle sprites: club skill (Soccer)", "VS_SOCC", 0x801D_8000, 0xC9B0, 3, 0xC9BC, 44, "CDROM/BATTLE/VS_HABU.BIN", 0x3BD4C},
    .{"CDROM/BATTLE/VS_TENN.BIN", "Battle sprites: club skill (Tennis)", "VS_TENN", 0x801D_8000, 0x1458C, 5, 0x145A0, 36, "CDROM/BATTLE/VS_HABU.BIN", 0x3C14C},
    .{"CDROM/BATTLE/VS_SWIM.BIN", "Battle sprites: club skill (Swimming)", "VS_SWIM", 0x801D_8000, 0x15374, 5, 0x15388, 126, "CDROM/BATTLE/VS_HABU.BIN", 0x3C34C},
    .{"CDROM/BATTLE/VS_BASK.BIN", "Battle sprites: club skill (Basketball)", "VS_BASK", 0x801D_8000, 0xC3C8, 3, 0xC3D4, 27, "CDROM/BATTLE/VS_HABU.BIN", 0x3BF4C},
    .{"CDROM/BATTLE/VS_HOME.BIN", "Battle sprites: club skill (no club)", "VS_HOME", 0x801D_8000, 0x1370, 6, 0x1388, 114, "CDROM/BATTLE/VS_HABU.BIN", 0x3D14C},
];

BATTLE_SPRITE_COLUMNS :: 8;

battle_sprites_decode :: (file: [] u8, colors: [] u8, s: Battle_Sprites) -> Picture, error: string {
    word :: (at: s64) -> s64 #expand {
        if at < 0 || at + 4 > file.count  return,invoker .{}, "A pointer leaves the file.";
        return cast(s64) (cast(*u32) (file.data + at)).* - cast(s64) s.base;
    }
    Box :: struct { at: s64; parts: s64; x0, y0, w, h: s64; }
    if s.count <= 0 || s.count > 16 || s.frame_count <= 0 || s.frame_count > 256  return .{}, "The sprite set has no size.";
    if s.clut < 0 || s.clut + 512 > colors.count  return .{}, "The CLUT isn't there.";
    sheets: [16] s64;
    for k: 0..s.count - 1  sheets[k] = word(s.sheets + 4 * k);
    boxes: [256] Box;
    cell_w, cell_h, drawn := 0, 0, 0;
    for f: 0..s.frame_count - 1 {
        b := *boxes[f];
        b.at = word(s.frames + 4 * f);
        if b.at < 0 || b.at + 8 > file.count  return .{}, "A frame leaves the file.";
        b.parts = cast(s64) (cast(*s16) (file.data + b.at)).*;
        if b.parts < 0 || b.parts > 64 || b.at + 8 + 14 * b.parts > file.count  return .{}, "A frame's parts leave the file.";
        x1, y1 := 0, 0;
        for k: 0..b.parts - 1 {
            part := cast(*s16) (file.data + b.at + 8 + 14 * k);
            px, py, pw, ph := cast(s64) part[0], cast(s64) part[1], cast(s64) part[5], cast(s64) part[6];
            cell := cast(s64) cast(u16) part[2];
            if pw <= 0 || ph <= 0 || pw > 256 || ph > 256 || cell / 256 >= s.count  return .{}, "A part names no sheet.";
            sheet := sheets[cell / 256];
            if sheet < 0 || sheet + 0x4000 > file.count  return .{}, "A sheet leaves the file.";
            if k == 0 || px < b.x0  b.x0 = px;
            if k == 0 || py < b.y0  b.y0 = py;
            if k == 0 || px + pw > x1  x1 = px + pw;
            if k == 0 || py + ph > y1  y1 = py + ph;
        }
        if b.parts == 0  continue;
        b.w, b.h = x1 - b.x0, y1 - b.y0;
        if b.w > 512 || b.h > 512  return .{}, "A frame is too big.";
        cell_w, cell_h = max(cell_w, b.w), max(cell_h, b.h);
        drawn += 1;
    }
    if !drawn  return .{}, "No frame has parts.";
    PAD :: 4;
    cell_w += PAD; cell_h += PAD;
    columns := min(BATTLE_SPRITE_COLUMNS, drawn);
    rows := (drawn + columns - 1) / columns;
    clut: [256] u32;
    for i: 0..255  clut[i] = psx_color((cast(*u16) (colors.data + s.clut))[i]);
    p := new_picture(columns * cell_w - PAD, rows * cell_h - PAD);
    slot := 0;
    for f: 0..s.frame_count - 1 {
        b := boxes[f];
        if !b.parts  continue;
        ox, oy := (slot % columns) * cell_w - b.x0, (slot / columns) * cell_h - b.y0;
        slot += 1;
        for k: 0..b.parts - 1 {
            part := cast(*s16) (file.data + b.at + 8 + 14 * k);
            px, py, pw, ph := cast(s64) part[0], cast(s64) part[1], cast(s64) part[5], cast(s64) part[6];
            cell := cast(s64) cast(u16) part[2];
            sheet := sheets[cell / 256];
            cx, cy := (cell % 16) * 8, ((cell % 256) / 16) * 8;
            for y: 0..ph - 1  for x: 0..pw - 1 {
                if cx + x >= 128 || cy + y >= 128  continue;
                c := clut[file[sheet + (cy + y) * 128 + cx + x]];
                if c >> 24  put_pixel(*p, ox + px + x, oy + py + y, c);
            }
        }
    }
    return p, "";
}
