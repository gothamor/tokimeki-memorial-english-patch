// libpress's MDEC layer, natively (docs/native-port.md "MDEC"). The game
// decodes BS stills (and, in P5, movies) through libpress: DecDCTvlc
// (0x80086870) runs on the CPU and stays recompiled; what it produces is a
// run-length stream that the MDEC chip turned into pixels. The six
// functions that drove the chip are replaced here:
//
//   MDEC_rest(mode)   0x800869EC  mode 0: MDEC_in(0x800CA380, 32), the
//                                 quantization tables, and MDEC_in(0x800CA404,
//                                 32), the IDCT table (as the original does)
//   MDEC_in(buf, n)   0x80086AE0  buf[0] is the command, n words follow
//   MDEC_out(buf, n)  0x80086B74  the next n words of decoded pixels into buf
//   MDEC_in_sync / MDEC_out_sync  0x80086C00 / 0x80086C94: 0, done
//
// Decoding follows psx-spx "MDEC" (the arithmetic DuckStation uses):
// zigzag run-length blocks with clamped dequantization, the IDCT with the
// table libpress uploads, YCbCr to RGB, 24- or 15-bit output in 16x16
// macroblocks (Cr, Cb, Y1-Y4), monochrome 8x8 blocks for 4/8-bit.

Mdec :: struct {
    quant_y: [64] u8;
    quant_c: [64] u8;
    scale:   [64] s16;
    out:     [..] u8;      // decoded pixels not yet read by MDEC_out
    out_pos: s64;
}

#scope_file

// zigzag index -> raster index
ZAGZIG :: u8.[
     0,  1,  8, 16,  9,  2,  3, 10, 17, 24, 32, 25, 18, 11,  4,  5,
    12, 19, 26, 33, 40, 48, 41, 34, 27, 20, 13,  6,  7, 14, 21, 28,
    35, 42, 49, 56, 57, 50, 43, 36, 29, 22, 15, 23, 30, 37, 44, 51,
    58, 59, 52, 45, 38, 31, 39, 46, 53, 60, 61, 54, 47, 55, 62, 63,
];

sx10 :: inline (v: u16) -> s32 { return ((cast(s32) (v & 0x3FF)) << 22) >> 22; }
sx9  :: inline (v: s64) -> s64 { return ((v & 0x1FF) << 55) >> 55; }
clamp :: inline (v: s64, lo: s64, hi: s64) -> s64 { return ifx v < lo then lo else ifx v > hi then hi else v; }

Stream :: struct { data: *u16; count: s64; pos: s64; }

next :: (s: *Stream) -> u16, bool {
    if s.pos >= s.count  return 0, false;
    v := s.data[s.pos];
    s.pos += 1;
    return v, true;
}

// One block: run-length decode and dequantize into blk (raster order), then
// the IDCT. False when the stream ends first. Coefficients are kept times
// 16 with a bias of 8 toward zero and clamped to -0x4000..0x3FFF; the DC
// coefficient isn't multiplied by the block's scale (Mednafen's model,
// which DuckStation follows).
decode_block :: (m: *Mdec, s: *Stream, blk: *[64] s16, qt: *[64] u8) -> bool {
    for * blk.*  it.* = 0;
    n: u16; ok: bool;
    while true {
        n, ok = next(s);
        if !ok  return false;
        if n != 0xFE00  break;      // padding between blocks
    }
    q_scale := cast(s64) ((n >> 10) & 0x3F);
    coefficient :: (ci: s64, q: s64, scaled: bool) -> s16 {
        tmp: s64;
        if q != 0 {
            v := ifx scaled then (ci * q) >> 3 else ci * q;
            tmp = (v << 4) + (ifx ci == 0 then 0 else ifx ci < 0 then 8 else -8);
        } else {
            tmp = (ci * 2) << 4;
        }
        return cast(s16) clamp(tmp, -0x4000, 0x3FFF);
    }
    blk.*[ZAGZIG[0]] = coefficient(sx10(n), qt.*[0], false);
    k := 1;
    while k < 64 {
        n, ok = next(s);
        if !ok  break;
        if n == 0xFE00  break;      // the rest stays zero
        k += cast(s64) (n >> 10);   // the run of zeros
        if k >= 64  break;
        blk.*[ZAGZIG[k]] = coefficient(sx10(n), q_scale * qt.*[k], true);
        k += 1;
    }
    // Columns first: the coefficients go in transposed, the pixels come out
    // transposed.
    t: [64] s16;
    for i: 0..63  t[(i & 7) * 8 + (i >> 3)] = blk.*[i];
    idct(m, *t);
    for i: 0..63  blk.*[(i & 7) * 8 + (i >> 3)] = t[i];
    return true;
}

// Two passes, each (sum + 0x4000) >> 15 with the IDCT table / 8; the result
// wrapped to 9 bits and clamped to -128..127. decode_block runs it on the
// transposed block (columns first), which matched DuckStation best: on the
// main screen's room picture 103 of 19,475 pixels still differ by one
// 5-bit step (rows first: 903).
idct :: (m: *Mdec, blk: *[64] s16) {
    tmp: [64] s64;
    for row: 0..7  for x: 0..7 {
        sum: s64;
        for u: 0..7  sum += cast(s64) blk.*[row * 8 + u] * (m.scale[u * 8 + x] >> 3);
        tmp[x * 8 + row] = (sum + 0x4000) >> 15;
    }
    for row: 0..7  for x: 0..7 {
        sum: s64;
        for u: 0..7  sum += tmp[row * 8 + u] * (m.scale[u * 8 + x] >> 3);
        blk.*[x * 8 + row] = cast(s16) clamp(sx9((sum + 0x4000) >> 15), -128, 127);
    }
}

// One 8x8 luminance block of a macroblock into its 16x16 RGB (0x00BBGGRR).
yuv_to_rgb :: (rgb: *[256] u32, bx: s64, by: s64, cr: *[64] s16, cb: *[64] s16, y_blk: *[64] s16, signed: bool) {
    add: s64 = ifx signed then 0 else 0x80;
    for y: 0..7  for x: 0..7 {
        c := ((x + bx) / 2) + ((y + by) / 2) * 8;
        Cr := cast(s64) cr.*[c]; Cb := cast(s64) cb.*[c];
        Y := cast(s64) y_blk.*[x + y * 8];
        r := ((359 * Cr) + 0x80) >> 8;
        g := ((((-88 * Cb) & ~0x1F) + ((-183 * Cr) & ~0x07)) + 0x80) >> 8;
        b := ((454 * Cb) + 0x80) >> 8;
        R := cast(u32) ((clamp(sx9(Y + r), -128, 127) + add) & 0xFF);
        G := cast(u32) ((clamp(sx9(Y + g), -128, 127) + add) & 0xFF);
        B := cast(u32) ((clamp(sx9(Y + b), -128, 127) + add) & 0xFF);
        rgb.*[(x + bx) + (y + by) * 16] = R | (G << 8) | (B << 16);
    }
}

decode :: (m: *Mdec, cmd: u32, data: *u16, halfwords: s64) {
    array_reset_keeping_memory(*m.out);
    m.out_pos = 0;
    s := Stream.{data = data, count = halfwords};
    depth := (cmd >> 27) & 3;          // 0 4-bit, 1 8-bit, 2 24-bit, 3 15-bit
    signed := (cmd & (1 << 26)) != 0;
    bit15 := (cmd & (1 << 25)) != 0;
    if depth >= 2 {
        cr, cb, yb: [64] s16;
        rgb: [256] u32;
        while true {
            if !decode_block(m, *s, *cr, *m.quant_c)  break;
            if !decode_block(m, *s, *cb, *m.quant_c)  break;
            complete := true;
            for corner: 0..3 {
                if !decode_block(m, *s, *yb, *m.quant_y) { complete = false; break; }
                yuv_to_rgb(*rgb, (corner & 1) * 8, (corner >> 1) * 8, *cr, *cb, *yb, signed);
            }
            if !complete  break;
            if depth == 3 {
                a: u16 = ifx bit15 then cast(u16) 0x8000 else 0;
                // 8 to 5 bits rounded: truncating made a third of the
                // channels one step darker than DuckStation's.
                to5 :: (v: u32) -> u32 { return min((v + 4) >> 3, 31); }
                for c: rgb {
                    p := cast(u16) (to5(c & 0xFF) | (to5((c >> 8) & 0xFF) << 5) | (to5((c >> 16) & 0xFF) << 10) | cast(u32) a);
                    array_add(*m.out, cast(u8) (p & 0xFF), cast(u8) (p >> 8));
                }
            } else {
                for c: rgb  array_add(*m.out, cast(u8) (c & 0xFF), cast(u8) ((c >> 8) & 0xFF), cast(u8) ((c >> 16) & 0xFF));
            }
        }
    } else {
        // Monochrome: 8x8 luminance blocks, 4 or 8 bits a pixel.
        yb: [64] s16;
        add: s64 = ifx signed then 0 else 0x80;
        while decode_block(m, *s, *yb, *m.quant_y) {
            if depth == 1 {
                for yb  array_add(*m.out, cast(u8) ((cast(s64) it + add) & 0xFF));
            } else {
                for i: 0..31 {
                    lo := cast(u8) (((cast(s64) yb[2 * i] + add) & 0xFF) >> 4);
                    hi := cast(u8) (((cast(s64) yb[2 * i + 1] + add) & 0xFF) >> 4);
                    array_add(*m.out, lo | (hi << 4));
                }
            }
        }
    }
}

mdec_in :: (buf: u32, words: s64) {
    m := *runtime.mdec;
    cmd := guest_u32(buf);
    data := guest_ptr(buf + 4, words * 4);
    if !data  return;
    if cmd >> 29 == {
      case 1;   // decode
        decode(m, cmd, cast(*u16) data, words * 2);
      case 2;   // quantization tables: luminance, then chrominance when bit 0 is set
        memcpy(m.quant_y.data, data, 64);
        if cmd & 1  memcpy(m.quant_c.data, data + 64, 64);
      case 3;   // the IDCT table
        memcpy(m.scale.data, data, 128);
    }
}

#scope_export

hle_mdec_reset :: (t: *Tk) {
    if hle_arg(t, 0) == 0 {
        mdec_in(0x800C_A380, 32);   // as MDEC_rest(0): command 0x40000001 and the two tables
        mdec_in(0x800C_A404, 32);   // command 0x60000000 and the IDCT table
    }
    array_reset_keeping_memory(*runtime.mdec.out);
    runtime.mdec.out_pos = 0;
}

hle_mdec_in :: (t: *Tk) {
    mdec_in(hle_arg(t, 0), cast(s64) hle_arg(t, 1));
    dma_complete(0);   // DMA0 (to the MDEC) done: DecDCTinCallback
}

hle_mdec_out :: (t: *Tk) {
    m := *runtime.mdec;
    words := (cast(s64) hle_arg(t, 1) >> 5) << 5;    // the DMA moves 32-word blocks
    dest := guest_ptr(hle_arg(t, 0), words * 4);
    if !dest  return;
    available := min(words * 4, m.out.count - m.out_pos);
    if available > 0  memcpy(dest, m.out.data + m.out_pos, available);
    if available < words * 4  memset(dest + max(available, 0), 0, words * 4 - max(available, 0));
    m.out_pos += max(available, 0);
    dma_complete(1);   // DMA1 (from the MDEC) done: DecDCToutCallback
}

hle_mdec_sync :: (t: *Tk) { hle_ret(t, 0); }
