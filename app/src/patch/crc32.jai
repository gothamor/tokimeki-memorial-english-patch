// CRC32 (the zlib/PNG polynomial, reflected 0xEDB88320), slicing-by-8.
// The tables are built at compile time.
//
// crc32_combine() joins the CRCs of two consecutive blocks, so a large file
// can be hashed in parallel pieces (the zlib method, via x^(8n) mod P).

CRC32_POLY :: 0xEDB88320;

crc32_tables :: #run make_crc32_tables();

make_crc32_tables :: () -> [8][256] u32 {
    t: [8][256] u32;
    for i: 0..255 {
        c := cast(u32) i;
        for 1..8  c = ifx c & 1 then (c >> 1) ^ CRC32_POLY else c >> 1;
        t[0][i] = c;
    }
    for i: 0..255 {
        c := t[0][i];
        for k: 1..7 {
            c = t[0][c & 0xFF] ^ (c >> 8);
            t[k][i] = c;
        }
    }
    return t;
}

// Continue a CRC (start with 0, like zlib.crc32).
crc32_update :: (crc: u32, data: *u8, count: s64) -> u32 {
    c := ~crc;
    p := data;
    n := count;
    t := *crc32_tables;
    while n >= 8 {
        lo := (cast(*u32) p).* ^ c;
        hi := (cast(*u32) (p + 4)).*;
        c = t.*[7][lo & 0xFF]         ^ t.*[6][(lo >> 8) & 0xFF] ^
            t.*[5][(lo >> 16) & 0xFF] ^ t.*[4][lo >> 24]         ^
            t.*[3][hi & 0xFF]         ^ t.*[2][(hi >> 8) & 0xFF] ^
            t.*[1][(hi >> 16) & 0xFF] ^ t.*[0][hi >> 24];
        p += 8;
        n -= 8;
    }
    while n > 0 {
        c = t.*[0][(c ^ p.*) & 0xFF] ^ (c >> 8);
        p += 1;
        n -= 1;
    }
    return ~c;
}

crc32 :: (data: [] u8) -> u32 { return crc32_update(0, data.data, data.count); }
crc32 :: (s: string) -> u32    { return crc32_update(0, s.data, s.count); }

// Multiply two polynomials modulo the CRC polynomial (reflected bit order).
#scope_file
gf2_multmodp :: (a: u32, b: u32) -> u32 {
    m: u32 = 0x80000000;
    p: u32 = 0;
    while true {
        if a & m {
            p ^= b;
            if (a & (m - 1)) == 0  break;
        }
        m >>= 1;
        b = ifx b & 1 then (b >> 1) ^ CRC32_POLY else b >> 1;
    }
    return p;
}

// x^(2^k) mod P for k = 0..31.
x2n_table :: #run -> [32] u32 {
    t: [32] u32;
    p: u32 = 0x40000000;   // x^1
    t[0] = p;
    for k: 1..31 {
        p = gf2_multmodp(p, p);
        t[k] = p;
    }
    return t;
};

// x^(n * 2^k) mod P
x2nmodp :: (n: s64, k: s64) -> u32 {
    p: u32 = 0x80000000;   // x^0
    while n {
        if n & 1  p = gf2_multmodp(x2n_table[k & 31], p);
        n >>= 1;
        k += 1;
    }
    return p;
}

#scope_export
// CRC of A followed by B, given crc(A), crc(B) and B's length.
crc32_combine :: (crc_a: u32, crc_b: u32, length_b: s64) -> u32 {
    return gf2_multmodp(x2nmodp(length_b, 3), crc_a) ^ crc_b;
}
