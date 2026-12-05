// Ed25519 signature checking (RFC 8032), for the updater's manifest
// (update.jai). Only verifying: the app never signs anything, and holds
// only the public key (update_key.jai). The private key's half is
// tools/release/sign_update.py.
//
// The field and curve arithmetic is TweetNaCl's (public domain): 16 limbs
// of 16 bits in s64s. Its constants (d, 2d, sqrt(-1), the base point) are
// computed at startup from their definitions rather than written out, and
// it refuses a signature whose S isn't below the group order (RFC 8032
// 5.1.7: no second signature for the same message). Tested against RFC
// 8032's vectors and the Python signer (app/tests/update_test.jai).

ed25519_verify :: (public_key: [32] u8, message: [] u8, signature: [64] u8) -> bool {
    ed_init();
    // S < L, compared from the top byte down.
    for < i: 0..31 {
        s := cast(s64) signature[32 + i];
        if s < ED_L[i]  break;
        if s > ED_L[i]  return false;
        if i == 0  return false;   // equal
    }
    q: [4] Gf;
    if !unpackneg(*q, public_key.data)  return false;   // -A

    // h = SHA-512(R || A || M) mod L
    sh: Sha512;
    sha512_init(*sh);
    sha512_update(*sh, signature.data, 32);
    sha512_update(*sh, public_key.data, 32);
    sha512_update(*sh, message.data, message.count);
    h := sha512_final(*sh);
    sc_reduce(*h);

    // R' = [h](-A) + [S]B; the signature is good when R' encodes as R.
    p: [4] Gf;
    pt_scalarmult(*p, *q, h.data);
    b: [4] Gf;
    pt_scalarbase(*b, signature.data + 32);
    pt_add(*p, *b);
    t: [32] u8;
    pt_pack(t.data, *p);
    diff: u8 = 0;
    for 0..31  diff |= t[it] ^ signature[it];
    return diff == 0;
}

// --- SHA-512 (FIPS 180-4) ---

Sha512 :: struct {
    h:     [8] u64;
    block: [128] u8;
    used:  s64;
    total: u64;
}

sha512_init :: (s: *Sha512) {
    s.h = SHA512_H;
    s.used = 0;
    s.total = 0;
}

sha512_update :: (s: *Sha512, data: *u8, count: s64) {
    p := data;
    n := count;
    s.total += cast(u64) n;
    if s.used {
        take := min(128 - s.used, n);
        memcpy(s.block.data + s.used, p, take);
        s.used += take; p += take; n -= take;
        if s.used < 128  return;
        sha512_compress(s, s.block.data);
        s.used = 0;
    }
    while n >= 128 { sha512_compress(s, p); p += 128; n -= 128; }
    if n { memcpy(s.block.data, p, n); s.used = n; }
}

sha512_final :: (s: *Sha512) -> [64] u8 {
    bits := s.total * 8;   // (messages here are far below 2^61 bytes: the high 64 bits of the length are 0)
    pad: [144] u8;
    pad[0] = 0x80;
    pad_len := ifx s.used < 112 then 112 - s.used else 240 - s.used;
    // pad[pad_len .. +7] stay 0 (the length's high half), then the low half.
    for i: 0..7  pad[pad_len + 8 + i] = cast,trunc(u8) (bits >> cast(u64) (56 - 8 * i));
    total := s.total;
    sha512_update(s, pad.data, pad_len + 16);
    s.total = total;
    out: [64] u8;
    for i: 0..7  for j: 0..7  out[8 * i + j] = cast,trunc(u8) (s.h[i] >> cast(u64) (56 - 8 * j));
    return out;
}

#scope_file

SHA512_H :: u64.[
    0x6a09e667f3bcc908, 0xbb67ae8584caa73b, 0x3c6ef372fe94f82b, 0xa54ff53a5f1d36f1,
    0x510e527fade682d1, 0x9b05688c2b3e6c1f, 0x1f83d9abfb41bd6b, 0x5be0cd19137e2179,
];

SHA512_K :: u64.[
    0x428a2f98d728ae22, 0x7137449123ef65cd, 0xb5c0fbcfec4d3b2f, 0xe9b5dba58189dbbc,
    0x3956c25bf348b538, 0x59f111f1b605d019, 0x923f82a4af194f9b, 0xab1c5ed5da6d8118,
    0xd807aa98a3030242, 0x12835b0145706fbe, 0x243185be4ee4b28c, 0x550c7dc3d5ffb4e2,
    0x72be5d74f27b896f, 0x80deb1fe3b1696b1, 0x9bdc06a725c71235, 0xc19bf174cf692694,
    0xe49b69c19ef14ad2, 0xefbe4786384f25e3, 0x0fc19dc68b8cd5b5, 0x240ca1cc77ac9c65,
    0x2de92c6f592b0275, 0x4a7484aa6ea6e483, 0x5cb0a9dcbd41fbd4, 0x76f988da831153b5,
    0x983e5152ee66dfab, 0xa831c66d2db43210, 0xb00327c898fb213f, 0xbf597fc7beef0ee4,
    0xc6e00bf33da88fc2, 0xd5a79147930aa725, 0x06ca6351e003826f, 0x142929670a0e6e70,
    0x27b70a8546d22ffc, 0x2e1b21385c26c926, 0x4d2c6dfc5ac42aed, 0x53380d139d95b3df,
    0x650a73548baf63de, 0x766a0abb3c77b2a8, 0x81c2c92e47edaee6, 0x92722c851482353b,
    0xa2bfe8a14cf10364, 0xa81a664bbc423001, 0xc24b8b70d0f89791, 0xc76c51a30654be30,
    0xd192e819d6ef5218, 0xd69906245565a910, 0xf40e35855771202a, 0x106aa07032bbd1b8,
    0x19a4c116b8d2d0c8, 0x1e376c085141ab53, 0x2748774cdf8eeb99, 0x34b0bcb5e19b48a8,
    0x391c0cb3c5c95a63, 0x4ed8aa4ae3418acb, 0x5b9cca4f7763e373, 0x682e6ff3d6b2b8a3,
    0x748f82ee5defb2fc, 0x78a5636f43172f60, 0x84c87814a1f0ab72, 0x8cc702081a6439ec,
    0x90befffa23631e28, 0xa4506cebde82bde9, 0xbef9a3f7b2c67915, 0xc67178f2e372532b,
    0xca273eceea26619c, 0xd186b8c721c0c207, 0xeada7dd6cde0eb1e, 0xf57d4f7fee6ed178,
    0x06f067aa72176fba, 0x0a637dc5a2c898a6, 0x113f9804bef90dae, 0x1b710b35131c471b,
    0x28db77f523047d84, 0x32caab7b40c72493, 0x3c9ebe0a15c9bebc, 0x431d67c49c100d4c,
    0x4cc5d4becb3e42b6, 0x597f299cfc657e2a, 0x5fcb6fab3ad6faec, 0x6c44198c4a475817,
];

rotr64 :: inline (x: u64, n: u64) -> u64 { return (x >> n) | (x << (64 - n)); }

sha512_compress :: (s: *Sha512, p: *u8) {
    w: [80] u64;
    for i: 0..15 {
        v: u64 = 0;
        for j: 0..7  v = (v << 8) | cast(u64) p[8 * i + j];
        w[i] = v;
    }
    for i: 16..79 {
        s0 := rotr64(w[i - 15], 1) ^ rotr64(w[i - 15], 8) ^ (w[i - 15] >> 7);
        s1 := rotr64(w[i - 2], 19) ^ rotr64(w[i - 2], 61) ^ (w[i - 2] >> 6);
        w[i] = w[i - 16] + s0 + w[i - 7] + s1;
    }
    a, b, c, d, e, f, g, h := s.h[0], s.h[1], s.h[2], s.h[3], s.h[4], s.h[5], s.h[6], s.h[7];
    for i: 0..79 {
        S1 := rotr64(e, 14) ^ rotr64(e, 18) ^ rotr64(e, 41);
        ch := (e & f) ^ (~e & g);
        t1 := h + S1 + ch + SHA512_K[i] + w[i];
        S0 := rotr64(a, 28) ^ rotr64(a, 34) ^ rotr64(a, 39);
        maj := (a & b) ^ (a & c) ^ (b & c);
        t2 := S0 + maj;
        h = g; g = f; f = e; e = d + t1;
        d = c; c = b; b = a; a = t1 + t2;
    }
    s.h[0] += a; s.h[1] += b; s.h[2] += c; s.h[3] += d;
    s.h[4] += e; s.h[5] += f; s.h[6] += g; s.h[7] += h;
}

// --- GF(2^255 - 19) and the curve, after TweetNaCl ---

Gf :: [16] s64;

GF0 :: s64.[0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
GF1 :: s64.[1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];

// The group order L, little-endian bytes.
ED_L :: s64.[0xed, 0xd3, 0xf5, 0x5c, 0x1a, 0x63, 0x12, 0x58, 0xd6, 0x9c, 0xf7, 0xa2, 0xde, 0xf9, 0xde, 0x14,
             0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x10];

ed: struct {
    ready: bool;
    d, d2, sqrt_m1: Gf;
    base: [4] Gf;
}

// d = -121665/121666, 2d, sqrt(-1) = 2^((p-1)/4), and the base point
// (y = 4/5, x even), from the standard encoding 0x58 0x66 ... 0x66.
// (Two threads may both do it; they write the same values.)
ed_init :: () {
    if ed.ready  return;
    num, den, inv: Gf;
    num[0] = 121665 & 0xFFFF; num[1] = 121665 >> 16;
    den[0] = 121666 & 0xFFFF; den[1] = 121666 >> 16;
    fsub(*num, GF0, num);
    inv25519(*inv, den);
    fmul(*ed.d, num, inv);
    fadd(*ed.d2, ed.d, ed.d);
    two: Gf;
    two[0] = 2;
    // (p - 1) / 4 = 2^253 - 5, little-endian.
    e: [32] u8;
    e[0] = 0xFB;
    for 1..30  e[it] = 0xFF;
    e[31] = 0x1F;
    gf_pow(*ed.sqrt_m1, two, e);
    enc: [32] u8;
    enc[0] = 0x58;
    for 1..31  enc[it] = 0x66;
    neg: [4] Gf;
    unpackneg(*neg, enc.data);   // -B
    ed.base[1] = neg[1];
    ed.base[2] = neg[2];
    fsub(*ed.base[0], GF0, neg[0]);
    fsub(*ed.base[3], GF0, neg[3]);
    ed.ready = true;
}

car25519 :: (o: *Gf) {
    for i: 0..15 {
        o.*[i] += 1 << 16;
        c := o.*[i] >> 16;
        if i < 15  o.*[i + 1] += c - 1;
        else       o.*[0] += 38 * (c - 1);
        o.*[i] -= c << 16;
    }
}

sel25519 :: (p: *Gf, q: *Gf, b: s64) {
    c := ~(b - 1);
    for i: 0..15 {
        t := c & (p.*[i] ^ q.*[i]);
        p.*[i] ^= t;
        q.*[i] ^= t;
    }
}

pack25519 :: (o: *u8, n: Gf) {
    t := n;
    car25519(*t); car25519(*t); car25519(*t);
    m: Gf;
    for 0..1 {
        m[0] = t[0] - 0xffed;
        for i: 1..14 {
            m[i] = t[i] - 0xffff - ((m[i - 1] >> 16) & 1);
            m[i - 1] &= 0xffff;
        }
        m[15] = t[15] - 0x7fff - ((m[14] >> 16) & 1);
        b := (m[15] >> 16) & 1;
        m[14] &= 0xffff;
        sel25519(*t, *m, 1 - b);
    }
    for i: 0..15 {
        o[2 * i]     = cast,trunc(u8) (t[i] & 0xff);
        o[2 * i + 1] = cast,trunc(u8) (t[i] >> 8);
    }
}

neq25519 :: (a: Gf, b: Gf) -> bool {
    c, d: [32] u8;
    pack25519(c.data, a);
    pack25519(d.data, b);
    diff: u8 = 0;
    for 0..31  diff |= c[it] ^ d[it];
    return diff != 0;
}

par25519 :: (a: Gf) -> s64 {
    d: [32] u8;
    pack25519(d.data, a);
    return d[0] & 1;
}

unpack25519 :: (o: *Gf, n: *u8) {
    for i: 0..15  o.*[i] = (cast(s64) n[2 * i]) + ((cast(s64) n[2 * i + 1]) << 8);   // (cast binds looser than <<)
    o.*[15] &= 0x7fff;
}

fadd :: (o: *Gf, a: Gf, b: Gf) { for i: 0..15  o.*[i] = a[i] + b[i]; }
fsub :: (o: *Gf, a: Gf, b: Gf) { for i: 0..15  o.*[i] = a[i] - b[i]; }

fmul :: (o: *Gf, a: Gf, b: Gf) {
    t: [31] s64;
    for i: 0..15  for j: 0..15  t[i + j] += a[i] * b[j];
    for i: 0..14  t[i] += 38 * t[i + 16];
    for i: 0..15  o.*[i] = t[i];
    car25519(o);
    car25519(o);
}

fsq :: (o: *Gf, a: Gf) { fmul(o, a, a); }

inv25519 :: (o: *Gf, i: Gf) {
    c := i;
    for < a: 0..253 {
        fsq(*c, c);
        if a != 2 && a != 4  fmul(*c, c, i);
    }
    o.* = c;
}

pow2523 :: (o: *Gf, i: Gf) {
    c := i;
    for < a: 0..250 {
        fsq(*c, c);
        if a != 1  fmul(*c, c, i);
    }
    o.* = c;
}

// x^e, e little-endian (not constant time: only public values here).
gf_pow :: (o: *Gf, x: Gf, e: [32] u8) {
    r := GF1;
    for < bit: 0..255 {
        fsq(*r, r);
        if (cast(s64) e[bit / 8] >> (bit % 8)) & 1  fmul(*r, r, x);
    }
    o.* = r;
}

pt_add :: (p: *[4] Gf, q: *[4] Gf) {
    a, b, c, d, t, e, f, g, h: Gf;
    fsub(*a, p.*[1], p.*[0]);
    fsub(*t, q.*[1], q.*[0]);
    fmul(*a, a, t);
    fadd(*b, p.*[0], p.*[1]);
    fadd(*t, q.*[0], q.*[1]);
    fmul(*b, b, t);
    fmul(*c, p.*[3], q.*[3]);
    fmul(*c, c, ed.d2);
    fmul(*d, p.*[2], q.*[2]);
    fadd(*d, d, d);
    fsub(*e, b, a);
    fsub(*f, d, c);
    fadd(*g, d, c);
    fadd(*h, b, a);
    fmul(*p.*[0], e, f);
    fmul(*p.*[1], h, g);
    fmul(*p.*[2], g, f);
    fmul(*p.*[3], e, h);
}

pt_cswap :: (p: *[4] Gf, q: *[4] Gf, b: s64) {
    for i: 0..3  sel25519(*p.*[i], *q.*[i], b);
}

pt_pack :: (r: *u8, p: *[4] Gf) {
    tx, ty, zi: Gf;
    inv25519(*zi, p.*[2]);
    fmul(*tx, p.*[0], zi);
    fmul(*ty, p.*[1], zi);
    pack25519(r, ty);
    r[31] ^= cast,trunc(u8) (par25519(tx) << 7);
}

pt_scalarmult :: (p: *[4] Gf, q: *[4] Gf, s: *u8) {
    p.*[0] = GF0; p.*[1] = GF1; p.*[2] = GF1; p.*[3] = GF0;
    for < i: 0..255 {
        b := (cast(s64) s[i / 8] >> (i & 7)) & 1;
        pt_cswap(p, q, b);
        pt_add(q, p);
        pt_add(p, p);
        pt_cswap(p, q, b);
    }
}

pt_scalarbase :: (p: *[4] Gf, s: *u8) {
    q := ed.base;
    pt_scalarmult(p, *q, s);
}

sc_modL :: (r: *u8, x: *[64] s64) {
    for < i: 32..63 {
        carry: s64 = 0;
        j := i - 32;
        while j < i - 12 {
            x.*[j] += carry - 16 * x.*[i] * ED_L[j - (i - 32)];
            carry = (x.*[j] + 128) >> 8;
            x.*[j] -= carry << 8;
            j += 1;
        }
        x.*[j] += carry;
        x.*[i] = 0;
    }
    carry: s64 = 0;
    for j: 0..31 {
        x.*[j] += carry - (x.*[31] >> 4) * ED_L[j];
        carry = x.*[j] >> 8;
        x.*[j] &= 255;
    }
    for j: 0..31  x.*[j] -= carry * ED_L[j];
    for i: 0..31 {
        x.*[i + 1] += x.*[i] >> 8;
        r[i] = cast,trunc(u8) (x.*[i] & 255);
    }
}

sc_reduce :: (r: *[64] u8) {
    x: [64] s64;
    for i: 0..63  x[i] = cast(s64) r.*[i];
    for i: 0..63  r.*[i] = 0;
    sc_modL(r.data, *x);
}

// -P from P's encoding; false if it isn't a point on the curve.
unpackneg :: (r: *[4] Gf, p: *u8) -> bool {
    t, chk, num, den, den2, den4, den6: Gf;
    r.*[2] = GF1;
    unpack25519(*r.*[1], p);
    fsq(*num, r.*[1]);
    fmul(*den, num, ed.d);
    fsub(*num, num, r.*[2]);
    fadd(*den, r.*[2], den);
    fsq(*den2, den);
    fsq(*den4, den2);
    fmul(*den6, den4, den2);
    fmul(*t, den6, num);
    fmul(*t, t, den);
    pow2523(*t, t);
    fmul(*t, t, num);
    fmul(*t, t, den);
    fmul(*t, t, den);
    fmul(*r.*[0], t, den);
    fsq(*chk, r.*[0]);
    fmul(*chk, chk, den);
    if neq25519(chk, num)  fmul(*r.*[0], r.*[0], ed.sqrt_m1);
    fsq(*chk, r.*[0]);
    fmul(*chk, chk, den);
    if neq25519(chk, num)  return false;
    if par25519(r.*[0]) == cast(s64) (p[31] >> 7)  fsub(*r.*[0], GF0, r.*[0]);
    fmul(*r.*[3], r.*[0], r.*[1]);
    return true;
}

