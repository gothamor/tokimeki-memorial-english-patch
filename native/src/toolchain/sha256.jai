// SHA-256 (FIPS 180-4), for checking downloaded build tools.

Sha256 :: struct {
    h:      [8] u32;
    block:  [64] u8;
    used:   s64;
    total:  u64;
}

sha256_init :: (s: *Sha256) {
    s.h = .[0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19];
    s.used = 0;
    s.total = 0;
}

#scope_file
K :: u32.[
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
];

rotr :: inline (x: u32, n: u32) -> u32 { return (x >> n) | (x << (32 - n)); }

compress :: (s: *Sha256, p: *u8) {
    w: [64] u32;
    for i: 0..15 {
        w[i] = ((cast(u32) p[4 * i]) << 24) | ((cast(u32) p[4 * i + 1]) << 16) | ((cast(u32) p[4 * i + 2]) << 8) | cast(u32) p[4 * i + 3];
    }
    for i: 16..63 {
        s0 := rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >> 3);
        s1 := rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >> 10);
        w[i] = w[i - 16] + s0 + w[i - 7] + s1;
    }
    a, b, c, d, e, f, g, h := s.h[0], s.h[1], s.h[2], s.h[3], s.h[4], s.h[5], s.h[6], s.h[7];
    for i: 0..63 {
        S1 := rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25);
        ch := (e & f) ^ (~e & g);
        t1 := h + S1 + ch + K[i] + w[i];
        S0 := rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22);
        maj := (a & b) ^ (a & c) ^ (b & c);
        t2 := S0 + maj;
        h = g; g = f; f = e; e = d + t1; d = c; c = b; b = a; a = t1 + t2;
    }
    s.h[0] += a; s.h[1] += b; s.h[2] += c; s.h[3] += d;
    s.h[4] += e; s.h[5] += f; s.h[6] += g; s.h[7] += h;
}
#scope_export

sha256_update :: (s: *Sha256, data: *u8, count: s64) {
    s.total += cast(u64) count;
    p := data;
    n := count;
    if s.used {
        take := min(64 - s.used, n);
        memcpy(s.block.data + s.used, p, take);
        s.used += take; p += take; n -= take;
        if s.used < 64  return;
        compress(s, s.block.data);
        s.used = 0;
    }
    while n >= 64 { compress(s, p); p += 64; n -= 64; }
    if n { memcpy(s.block.data, p, n); s.used = n; }
}

sha256_final :: (s: *Sha256) -> [32] u8 {
    bits := s.total * 8;
    pad: [72] u8;
    pad[0] = 0x80;
    pad_len := ifx s.used < 56 then 56 - s.used else 120 - s.used;
    for i: 0..7  pad[pad_len + i] = cast,trunc(u8) (bits >> cast(u64) (56 - 8 * i));
    total := s.total;
    sha256_update(s, pad.data, pad_len + 8);
    s.total = total;
    out: [32] u8;
    for i: 0..7 {
        out[4 * i]     = cast(u8) (s.h[i] >> 24);
        out[4 * i + 1] = cast,trunc(u8) (s.h[i] >> 16);
        out[4 * i + 2] = cast,trunc(u8) (s.h[i] >> 8);
        out[4 * i + 3] = cast,trunc(u8) s.h[i];
    }
    return out;
}

sha256_hex :: (data: *u8, count: s64) -> string {
    s: Sha256;
    sha256_init(*s);
    sha256_update(*s, data, count);
    digest := sha256_final(*s);
    hex :: "0123456789abcdef";
    out := talloc_string(64);
    for i: 0..31 {
        out[2 * i]     = hex[digest[i] >> 4];
        out[2 * i + 1] = hex[digest[i] & 15];
    }
    return out;
}
