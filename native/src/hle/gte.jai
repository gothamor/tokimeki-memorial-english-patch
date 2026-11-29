// The GTE (coprocessor 2) as native math: libgte and libgs (the 3D
// shooter TACO.EXN, libgs's matrix and sprite set-up) use it. Registers,
// commands, saturation and the flag bits follow psx-spx "Geometry
// Transformation Engine (GTE)"; RTPS/RTPT divide with the hardware's
// unsigned Newton-Raphson table so results match the console's.

Gte :: struct {
    // Data registers.
    v:     [3][3] s16;     // V0..V2: x, y, z
    rgbc:  [4] u8;
    otz:   u16;
    ir:    [4] s16;        // IR0..IR3
    sx, sy: [3] s16;       // screen XY FIFO
    sz:    [4] u16;        // screen Z FIFO
    rgb:   [3][4] u8;      // color FIFO
    res1:  u32;
    mac:   [4] s32;
    lzcs:  u32;
    // Control registers.
    rt:    [3][3] s16;
    tr:    [3] s32;
    llm:   [3][3] s16;
    bk:    [3] s32;
    lcm:   [3][3] s16;
    fc:    [3] s32;
    ofx, ofy: s32;
    h:     u16;
    dqa:   s16;
    dqb:   s32;
    zsf3, zsf4: s16;
    flag:  u32;
}

#scope_file

UNR_TABLE :: #run -> [257] u8 {
    t: [257] u8;
    for i: 0..256  t[i] = cast(u8) max(0, (0x40000 / (i + 0x100) + 1) / 2 - 0x101);
    return t;
};

lo16 :: inline (v: u32) -> s16 { return cast,no_check(s16) (v & 0xFFFF); }
hi16 :: inline (v: u32) -> s16 { return cast,no_check(s16) (v >> 16); }
pack :: inline (a: s16, b: s16) -> u32 { return ((cast,no_check(u32) (cast(s32) a)) & 0xFFFF) | ((cast,no_check(u32) (cast(s32) b)) << 16); }
sx32 :: inline (v: s16) -> u32 { return cast,no_check(u32) cast(s32) v; }
ir_to_5bit :: (v: s16) -> u32 { x := cast(s32) v >> 7; return cast(u32) clamp(x, 0, 0x1F); }

matrix_get :: (m: *[3][3] s16, k: u32) -> u32 {
    // Five words: 11 12 | 13 21 | 22 23 | 31 32 | 33
    if k == {
      case 0; return pack(m.*[0][0], m.*[0][1]);
      case 1; return pack(m.*[0][2], m.*[1][0]);
      case 2; return pack(m.*[1][1], m.*[1][2]);
      case 3; return pack(m.*[2][0], m.*[2][1]);
    }
    return sx32(m.*[2][2]);
}
matrix_set :: (m: *[3][3] s16, k: u32, v: u32) {
    if k == {
      case 0; m.*[0][0] = lo16(v); m.*[0][1] = hi16(v);
      case 1; m.*[0][2] = lo16(v); m.*[1][0] = hi16(v);
      case 2; m.*[1][1] = lo16(v); m.*[1][2] = hi16(v);
      case 3; m.*[2][0] = lo16(v); m.*[2][1] = hi16(v);
      case;   m.*[2][2] = lo16(v);
    }
}

#scope_export

gte_read :: (g: *Gte, reg: u32) -> u32 {
    if reg < 32 {
        if reg == {
          case 0; return pack(g.v[0][0], g.v[0][1]);
          case 1; return sx32(g.v[0][2]);
          case 2; return pack(g.v[1][0], g.v[1][1]);
          case 3; return sx32(g.v[1][2]);
          case 4; return pack(g.v[2][0], g.v[2][1]);
          case 5; return sx32(g.v[2][2]);
          case 6; return (cast(u32) g.rgbc[0]) | ((cast(u32) g.rgbc[1]) << 8) | ((cast(u32) g.rgbc[2]) << 16) | ((cast(u32) g.rgbc[3]) << 24);
          case 7; return g.otz;
          case 8; #through; case 9; #through; case 10; #through;
          case 11; return sx32(g.ir[reg - 8]);
          case 12; #through; case 13; #through;
          case 14; return pack(g.sx[reg - 12], g.sy[reg - 12]);
          case 15; return pack(g.sx[2], g.sy[2]);
          case 16; #through; case 17; #through; case 18; #through;
          case 19; return g.sz[reg - 16];
          case 20; #through; case 21; #through;
          case 22; c := g.rgb[reg - 20]; return (cast(u32) c[0]) | ((cast(u32) c[1]) << 8) | ((cast(u32) c[2]) << 16) | ((cast(u32) c[3]) << 24);
          case 23; return g.res1;
          case 24; #through; case 25; #through; case 26; #through;
          case 27; return cast,no_check(u32) g.mac[reg - 24];
          case 28; #through;
          case 29;
            return ir_to_5bit(g.ir[1]) | (ir_to_5bit(g.ir[2]) << 5) | (ir_to_5bit(g.ir[3]) << 10);
          case 30; return g.lzcs;
          case 31;
            v := g.lzcs;
            if v & 0x8000_0000  v = ~v;
            n: u32 = 0;
            while n < 32 && !(v & (cast(u32) 0x8000_0000 >> n))  n += 1;
            return n;
        }
        return 0;
    }
    c := reg - 32;
    if c <= 4   return matrix_get(*g.rt, c);
    if c <= 7   return cast,no_check(u32) g.tr[c - 5];
    if c <= 12  return matrix_get(*g.llm, c - 8);
    if c <= 15  return cast,no_check(u32) g.bk[c - 13];
    if c <= 20  return matrix_get(*g.lcm, c - 16);
    if c <= 23  return cast,no_check(u32) g.fc[c - 21];
    if c == {
      case 24; return cast,no_check(u32) g.ofx;
      case 25; return cast,no_check(u32) g.ofy;
      case 26; return sx32(cast,no_check(s16) g.h);   // the hardware sign-extends H on reads
      case 27; return sx32(g.dqa);
      case 28; return cast,no_check(u32) g.dqb;
      case 29; return sx32(g.zsf3);
      case 30; return sx32(g.zsf4);
      case 31; return g.flag;
    }
    return 0;
}

gte_write :: (g: *Gte, reg: u32, v: u32) {
    if reg < 32 {
        if reg == {
          case 0; g.v[0][0] = lo16(v); g.v[0][1] = hi16(v);
          case 1; g.v[0][2] = lo16(v);
          case 2; g.v[1][0] = lo16(v); g.v[1][1] = hi16(v);
          case 3; g.v[1][2] = lo16(v);
          case 4; g.v[2][0] = lo16(v); g.v[2][1] = hi16(v);
          case 5; g.v[2][2] = lo16(v);
          case 6; for 0..3  g.rgbc[it] = cast,trunc(u8) (v >> (8 * cast(u32) it));
          case 7; g.otz = cast,trunc(u16) v;
          case 8; #through; case 9; #through; case 10; #through;
          case 11; g.ir[reg - 8] = lo16(v);
          case 12; #through; case 13; #through;
          case 14; g.sx[reg - 12] = lo16(v); g.sy[reg - 12] = hi16(v);
          case 15;   // SXYP: push
            g.sx[0] = g.sx[1]; g.sy[0] = g.sy[1]; g.sx[1] = g.sx[2]; g.sy[1] = g.sy[2];
            g.sx[2] = lo16(v); g.sy[2] = hi16(v);
          case 16; #through; case 17; #through; case 18; #through;
          case 19; g.sz[reg - 16] = cast,trunc(u16) v;
          case 20; #through; case 21; #through;
          case 22; for 0..3  g.rgb[reg - 20][it] = cast,trunc(u8) (v >> (8 * cast(u32) it));
          case 23; g.res1 = v;
          case 24; #through; case 25; #through; case 26; #through;
          case 27; g.mac[reg - 24] = cast,no_check(s32) v;
          case 28;   // IRGB: sets IR1-3
            g.ir[1] = cast(s16) ((v & 0x1F) << 7);
            g.ir[2] = cast(s16) (((v >> 5) & 0x1F) << 7);
            g.ir[3] = cast(s16) (((v >> 10) & 0x1F) << 7);
          case 30; g.lzcs = v;
        }
        return;
    }
    c := reg - 32;
    if c <= 4  { matrix_set(*g.rt, c, v); return; }
    if c <= 7  { g.tr[c - 5] = cast,no_check(s32) v; return; }
    if c <= 12 { matrix_set(*g.llm, c - 8, v); return; }
    if c <= 15 { g.bk[c - 13] = cast,no_check(s32) v; return; }
    if c <= 20 { matrix_set(*g.lcm, c - 16, v); return; }
    if c <= 23 { g.fc[c - 21] = cast,no_check(s32) v; return; }
    if c == {
      case 24; g.ofx = cast,no_check(s32) v;
      case 25; g.ofy = cast,no_check(s32) v;
      case 26; g.h = cast,trunc(u16) v;
      case 27; g.dqa = lo16(v);
      case 28; g.dqb = cast,no_check(s32) v;
      case 29; g.zsf3 = lo16(v);
      case 30; g.zsf4 = lo16(v);
      case 31;
        g.flag = v & 0x7FFF_F000;
        if g.flag & 0x7F87_E000  g.flag |= 0x8000_0000;
    }
}

#scope_file

// --- Saturation and flags ---

MAC_POS :: u32.[0, 30, 29, 28];
MAC_NEG :: u32.[0, 27, 26, 25];
IR_SAT  :: u32.[12, 24, 23, 22];

// A 44-bit accumulator step: flags MAC overflow, keeps the 44-bit wrap.
acc :: inline (g: *Gte, i: s64, v: s64) -> s64 {
    if v > 0x7FF_FFFF_FFFF  g.flag |= cast(u32) 1 << MAC_POS[i];
    else if v < -0x800_0000_0000  g.flag |= cast(u32) 1 << MAC_NEG[i];
    return (v << 20) >> 20;   // sign-extend from 44 bits
}

set_mac :: inline (g: *Gte, i: s64, v: s64, shift: s64) -> s64 {
    acc(g, i, v);
    r := v >> shift;
    g.mac[i] = cast,no_check(s32) r;
    return r;
}

set_mac0 :: inline (g: *Gte, v: s64) -> s64 {
    if v > 0x7FFF_FFFF  g.flag |= 1 << 16;
    else if v < -0x8000_0000  g.flag |= 1 << 15;
    g.mac[0] = cast,no_check(s32) v;
    return v;
}

set_ir :: inline (g: *Gte, i: s64, v: s64, lm: bool) {
    lo: s64 = ifx lm then 0 else -0x8000;
    r := v;
    if r < lo { r = lo; g.flag |= cast(u32) 1 << IR_SAT[i]; }
    else if r > 0x7FFF { r = 0x7FFF; g.flag |= cast(u32) 1 << IR_SAT[i]; }
    g.ir[i] = cast(s16) r;
}

set_ir0 :: inline (g: *Gte, v: s64) {
    r := v;
    if r < 0 { r = 0; g.flag |= 1 << 12; }
    else if r > 0x1000 { r = 0x1000; g.flag |= 1 << 12; }
    g.ir[0] = cast(s16) r;
}

push_sz :: inline (g: *Gte, v: s64) {
    r := v;
    if r < 0 { r = 0; g.flag |= 1 << 18; }
    else if r > 0xFFFF { r = 0xFFFF; g.flag |= 1 << 18; }
    g.sz[0] = g.sz[1]; g.sz[1] = g.sz[2]; g.sz[2] = g.sz[3];
    g.sz[3] = cast(u16) r;
}

push_sxy :: inline (g: *Gte, x: s64, y: s64) {
    cx := x; cy := y;
    if cx < -0x400 { cx = -0x400; g.flag |= 1 << 14; } else if cx > 0x3FF { cx = 0x3FF; g.flag |= 1 << 14; }
    if cy < -0x400 { cy = -0x400; g.flag |= 1 << 13; } else if cy > 0x3FF { cy = 0x3FF; g.flag |= 1 << 13; }
    g.sx[0] = g.sx[1]; g.sy[0] = g.sy[1]; g.sx[1] = g.sx[2]; g.sy[1] = g.sy[2];
    g.sx[2] = cast(s16) cx; g.sy[2] = cast(s16) cy;
}

push_color :: inline (g: *Gte) {
    c :: (g: *Gte, v: s32, bit: u32) -> u8 {
        x := v >> 4;
        if x < 0 { g.flag |= cast(u32) 1 << bit; return 0; }
        if x > 0xFF { g.flag |= cast(u32) 1 << bit; return 0xFF; }
        return cast(u8) x;
    }
    g.rgb[0] = g.rgb[1]; g.rgb[1] = g.rgb[2];
    g.rgb[2] = .[c(g, g.mac[1], 21), c(g, g.mac[2], 20), c(g, g.mac[3], 19), g.rgbc[3]];
}

// H / SZ3 as the hardware computes it.
divide :: (g: *Gte, h: u32, sz: u32) -> s64 {
    if h >= sz * 2 { g.flag |= 1 << 17; return 0x1FFFF; }
    z: u32 = 0;
    while z < 16 && !((sz << z) & 0x8000)  z += 1;
    n := cast(s64) (h << z);
    d := cast(s64) (sz << z);
    u := cast(s64) UNR_TABLE[(d - 0x7FC0) >> 7] + 0x101;
    d = (0x200_0080 - d * u) >> 8;
    d = (0x000_0080 + d * u) >> 8;
    return min(0x1FFFF, (n * d + 0x8000) >> 16);
}

// One RTP: vector v through RT and TR, projected; the last does depth cueing.
rtp :: (g: *Gte, v: s64, sf: s64, lm: bool, last: bool) {
    vx, vy, vz := cast(s64) g.v[v][0], cast(s64) g.v[v][1], cast(s64) g.v[v][2];
    m: [4] s64;
    for i: 0..2 {
        r := g.rt[i];
        a := acc(g, i + 1, (cast(s64) g.tr[i] << 12) + r[0] * vx);
        a = acc(g, i + 1, a + r[1] * vy);
        a = acc(g, i + 1, a + r[2] * vz);
        m[i + 1] = set_mac(g, i + 1, a, sf * 12);
        if i == 2 {
            sz := a >> 12;
            // IR3: saturated from MAC3, but with sf=0 its flag comes from MAC3 >> 12.
            if sf == 0 {
                flag := g.flag;
                set_ir(g, 3, sz, false);
                g.flag = flag;
                r3 := m[3];
                lo: s64 = ifx lm then 0 else -0x8000;
                g.ir[3] = cast(s16) clamp(r3, lo, 0x7FFF);
                if sz < -0x8000 || sz > 0x7FFF  g.flag |= 1 << 22;
            } else {
                set_ir(g, 3, m[3], lm);
            }
            push_sz(g, sz);
        } else {
            set_ir(g, i + 1, m[i + 1], lm);
        }
    }
    q := divide(g, g.h, g.sz[3]);
    x := set_mac0(g, q * g.ir[1] + g.ofx);
    y := set_mac0(g, q * g.ir[2] + g.ofy);
    push_sxy(g, x >> 16, y >> 16);
    if last {
        d := set_mac0(g, q * g.dqa + g.dqb);
        set_ir0(g, d >> 12);
    }
}

// MAC = (base << 12 + M * vector) >> sf, IR = MAC.
mul_add :: (g: *Gte, m: *[3][3] s16, vec: [3] s64, base: [3] s64, sf: s64, lm: bool) {
    for i: 0..2 {
        a := acc(g, i + 1, (base[i] << 12) + m.*[i][0] * vec[0]);
        a = acc(g, i + 1, a + m.*[i][1] * vec[1]);
        a = acc(g, i + 1, a + m.*[i][2] * vec[2]);
        set_ir(g, i + 1, set_mac(g, i + 1, a, sf * 12), lm);
    }
}

ir_vec :: (g: *Gte) -> [3] s64 { return .[g.ir[1], g.ir[2], g.ir[3]]; }
v_vec :: (g: *Gte, k: s64) -> [3] s64 { return .[g.v[k][0], g.v[k][1], g.v[k][2]]; }
bk_vec :: (g: *Gte) -> [3] s64 { return .[g.bk[0], g.bk[1], g.bk[2]]; }
ZERO3 :: s64.[0, 0, 0];

// MAC = MAC + (FC - MAC) * IR0 (before the final shift).
interpolate :: (g: *Gte, mac: [3] s64, sf: s64) -> [3] s64 {
    out: [3] s64;
    for i: 0..2 {
        t := set_mac(g, i + 1, acc(g, i + 1, (cast(s64) g.fc[i] << 12) - mac[i]), sf * 12);
        set_ir(g, i + 1, t, false);
    }
    for i: 0..2  out[i] = acc(g, i + 1, cast(s64) g.ir[i + 1] * g.ir[0] + mac[i]);
    return out;
}

// The end of every color command: MAC >> sf to the color FIFO and IR.
finish_color :: (g: *Gte, mac: [3] s64, sf: s64, lm: bool) {
    for i: 0..2  set_ir(g, i + 1, set_mac(g, i + 1, mac[i], sf * 12), lm);
    push_color(g);
}

// The color steps after the lighting matrix: NC (plain), NCC (times
// RGB), NCD (times RGB, then fog toward FC).
Color_Tail :: enum { NC; NCC; NCD; }

light :: (g: *Gte, vec: [3] s64, tail: Color_Tail, sf: s64, lm: bool) {
    mul_add(g, *g.llm, vec, ZERO3, sf, lm);
    color_from_ir(g, tail, sf, lm);
}

color_from_ir :: (g: *Gte, tail: Color_Tail, sf: s64, lm: bool) {
    mul_add(g, *g.lcm, ir_vec(g), bk_vec(g), sf, lm);
    if tail == .NC {
        for i: 0..2  g.mac[i + 1] = g.mac[i + 1];   // MAC already = IR source
        push_color(g);
        return;
    }
    rgb := s64.[g.rgbc[0], g.rgbc[1], g.rgbc[2]];
    mac: [3] s64;
    for i: 0..2  mac[i] = (rgb[i] * g.ir[i + 1]) << 4;
    if tail == .NCD  mac = interpolate(g, mac, sf);
    finish_color(g, mac, sf, lm);
}

#scope_export

gte_command :: (g: *Gte, cmd: u32) -> bool {
    op := cmd & 0x3F;
    sf := cast(s64) ((cmd >> 19) & 1);
    lm := ((cmd >> 10) & 1) != 0;
    g.flag = 0;
    if op == {
      case 0x01; rtp(g, 0, sf, lm, true);                                       // RTPS
      case 0x30; rtp(g, 0, sf, lm, false); rtp(g, 1, sf, lm, false); rtp(g, 2, sf, lm, true);   // RTPT
      case 0x06;                                                                 // NCLIP
        x0, y0, x1, y1, x2, y2 := cast(s64) g.sx[0], cast(s64) g.sy[0], cast(s64) g.sx[1], cast(s64) g.sy[1], cast(s64) g.sx[2], cast(s64) g.sy[2];
        set_mac0(g, x0 * y1 + x1 * y2 + x2 * y0 - x0 * y2 - x1 * y0 - x2 * y1);
      case 0x0C;                                                                 // OP
        d1, d2, d3 := cast(s64) g.rt[0][0], cast(s64) g.rt[1][1], cast(s64) g.rt[2][2];
        i1, i2, i3 := cast(s64) g.ir[1], cast(s64) g.ir[2], cast(s64) g.ir[3];
        set_ir(g, 1, set_mac(g, 1, i3 * d2 - i2 * d3, sf * 12), lm);
        set_ir(g, 2, set_mac(g, 2, i1 * d3 - i3 * d1, sf * 12), lm);
        set_ir(g, 3, set_mac(g, 3, i2 * d1 - i1 * d2, sf * 12), lm);
      case 0x28;                                                                 // SQR
        for i: 1..3  set_ir(g, i, set_mac(g, i, cast(s64) g.ir[i] * g.ir[i], sf * 12), lm);
      case 0x2D;                                                                 // AVSZ3
        v := set_mac0(g, cast(s64) g.zsf3 * (cast(s64) g.sz[1] + g.sz[2] + g.sz[3]));
        o := v >> 12;
        if o < 0 { o = 0; g.flag |= 1 << 18; } else if o > 0xFFFF { o = 0xFFFF; g.flag |= 1 << 18; }
        g.otz = cast(u16) o;
      case 0x2E;                                                                 // AVSZ4
        v := set_mac0(g, cast(s64) g.zsf4 * (cast(s64) g.sz[0] + g.sz[1] + g.sz[2] + g.sz[3]));
        o := v >> 12;
        if o < 0 { o = 0; g.flag |= 1 << 18; } else if o > 0xFFFF { o = 0xFFFF; g.flag |= 1 << 18; }
        g.otz = cast(u16) o;
      case 0x12;                                                                 // MVMVA
        mx := (cmd >> 17) & 3;
        vsel := (cmd >> 15) & 3;
        cv := (cmd >> 13) & 3;
        vec := ifx vsel == 3 then ir_vec(g) else v_vec(g, vsel);
        m: [3][3] s16;
        if mx == {
          case 0; m = g.rt;
          case 1; m = g.llm;
          case 2; m = g.lcm;
          case;   // the "garbage" matrix
            r := cast(s16) ((cast(s32) g.rgbc[0]) << 4);
            m = .[.[-r, r, g.ir[0]], .[g.rt[0][2], g.rt[0][2], g.rt[0][2]], .[g.rt[1][1], g.rt[1][1], g.rt[1][1]]];
        }
        base: [3] s64;
        if cv == {
          case 0; base = .[g.tr[0], g.tr[1], g.tr[2]];
          case 1; base = bk_vec(g);
          case 2; base = .[g.fc[0], g.fc[1], g.fc[2]];
          case;   base = ZERO3;
        }
        if cv == 2 {
            // FC is bugged: its first column only sets flags.
            for i: 0..2 {
                t := acc(g, i + 1, (base[i] << 12) + m[i][0] * vec[0]);
                set_ir(g, i + 1, t >> (sf * 12), false);
                a := acc(g, i + 1, m[i][1] * vec[1]);
                a = acc(g, i + 1, a + m[i][2] * vec[2]);
                set_ir(g, i + 1, set_mac(g, i + 1, a, sf * 12), lm);
            }
        } else {
            mul_add(g, *m, vec, base, sf, lm);
        }
      case 0x1E; light(g, v_vec(g, 0), .NC, sf, lm);                             // NCS
      case 0x20; for k: 0..2  light(g, v_vec(g, k), .NC, sf, lm);                // NCT
      case 0x1B; light(g, v_vec(g, 0), .NCC, sf, lm);                            // NCCS
      case 0x3F; for k: 0..2  light(g, v_vec(g, k), .NCC, sf, lm);               // NCCT
      case 0x13; light(g, v_vec(g, 0), .NCD, sf, lm);                            // NCDS
      case 0x16; for k: 0..2  light(g, v_vec(g, k), .NCD, sf, lm);               // NCDT
      case 0x1C; color_from_ir(g, .NCC, sf, lm);                                 // CC
      case 0x14; color_from_ir(g, .NCD, sf, lm);                                 // CDP
      case 0x10;                                                                 // DPCS
        mac := s64.[cast(s64) g.rgbc[0] << 16, cast(s64) g.rgbc[1] << 16, cast(s64) g.rgbc[2] << 16];
        finish_color(g, interpolate(g, mac, sf), sf, lm);
      case 0x2A;                                                                 // DPCT
        for 0..2 {
            c := g.rgb[0];
            mac := s64.[cast(s64) c[0] << 16, cast(s64) c[1] << 16, cast(s64) c[2] << 16];
            finish_color(g, interpolate(g, mac, sf), sf, lm);
        }
      case 0x11;                                                                 // INTPL
        mac := s64.[cast(s64) g.ir[1] << 12, cast(s64) g.ir[2] << 12, cast(s64) g.ir[3] << 12];
        finish_color(g, interpolate(g, mac, sf), sf, lm);
      case 0x29;                                                                 // DCPL
        mac: [3] s64;
        for i: 0..2  mac[i] = (cast(s64) g.rgbc[i] * g.ir[i + 1]) << 4;
        finish_color(g, interpolate(g, mac, sf), sf, lm);
      case 0x3D;                                                                 // GPF
        mac: [3] s64;
        for i: 0..2  mac[i] = cast(s64) g.ir[i + 1] * g.ir[0];
        finish_color(g, mac, sf, lm);
      case 0x3E;                                                                 // GPL
        mac: [3] s64;
        for i: 0..2  mac[i] = acc(g, i + 1, ((cast(s64) g.mac[i + 1]) << (sf * 12)) + cast(s64) g.ir[i + 1] * g.ir[0]);
        finish_color(g, mac, sf, lm);
      case;
        return false;
    }
    if g.flag & 0x7F87_E000  g.flag |= 0x8000_0000;
    return true;
}
