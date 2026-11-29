// Raw DEFLATE (RFC 1951) decoding, for the zip members of the build tools.
// Huffman codes are decoded through a 15-bit lookup table per code.

#scope_file

MAX_BITS :: 15;
TABLE_SIZE :: 1 << MAX_BITS;

Huffman :: struct {
    table: [] u32;   // (symbol << 4) | code length; 0 = no code
}

Inflater :: struct {
    src:     [] u8;
    pos:     s64;
    bitbuf:  u64;
    bitcnt:  s64;
    out:     [] u8;
    written: s64;
    overrun: bool;
}

fill :: inline (z: *Inflater, n: s64) {
    while z.bitcnt < n {
        byte: u64 = 0;
        if z.pos < z.src.count  byte = z.src[z.pos];
        else if z.pos > z.src.count + 8  z.overrun = true;
        z.pos += 1;
        z.bitbuf |= byte << cast(u64) z.bitcnt;
        z.bitcnt += 8;
    }
}

bits :: inline (z: *Inflater, n: s64) -> u32 {
    if n == 0  return 0;
    fill(z, n);
    v := cast(u32) (z.bitbuf & ((cast(u64) 1 << cast(u64) n) - 1));
    z.bitbuf >>= cast(u64) n;
    z.bitcnt -= n;
    return v;
}

build :: (h: *Huffman, lengths: [] u8) -> bool {
    count: [MAX_BITS + 1] s32;
    for lengths  count[it] += 1;
    count[0] = 0;
    left := 1;
    for len: 1..MAX_BITS {
        left = left * 2 - count[len];
        if left < 0  return false;   // over-subscribed
    }
    next: [MAX_BITS + 2] u32;
    code: u32 = 0;
    for len: 1..MAX_BITS {
        code = (code + cast(u32) count[len - 1]) << 1;
        next[len] = code;
    }
    memset(h.table.data, 0, h.table.count * size_of(u32));
    for sym: 0..lengths.count - 1 {
        len := cast(s64) lengths[sym];
        if !len  continue;
        c := next[len];
        next[len] += 1;
        // Codes are stored most significant bit first; reverse for the LSB-first bit buffer.
        r: u32 = 0;
        for 0..len - 1 { r = (r << 1) | (c & 1); c >>= 1; }
        step := 1 << len;
        i := cast(s64) r;
        while i < TABLE_SIZE { h.table[i] = (cast(u32) sym << 4) | cast(u32) len; i += step; }
    }
    return true;
}

decode :: inline (z: *Inflater, h: *Huffman) -> s32 {
    fill(z, MAX_BITS);
    e := h.table[z.bitbuf & (TABLE_SIZE - 1)];
    len := cast(s64) (e & 15);
    if !len  return -1;
    z.bitbuf >>= cast(u64) len;
    z.bitcnt -= len;
    return cast(s32) (e >> 4);
}

LENGTH_BASE  :: u16.[3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258];
LENGTH_EXTRA :: u8.[0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0];
DIST_BASE    :: u16.[1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073,
                     4097, 6145, 8193, 12289, 16385, 24577];
DIST_EXTRA   :: u8.[0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13];
CL_ORDER     :: u8.[16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15];

codes :: (z: *Inflater, lit: *Huffman, dist: *Huffman) -> string {
    while true {
        sym := decode(z, lit);
        if sym < 0  return "bad literal/length code";
        if sym < 256 {
            if z.written >= z.out.count  return "more data than expected";
            z.out[z.written] = cast(u8) sym;
            z.written += 1;
            continue;
        }
        if sym == 256  return "";
        sym -= 257;
        if sym >= 29  return "bad length symbol";
        length := cast(s64) LENGTH_BASE[sym] + bits(z, LENGTH_EXTRA[sym]);
        ds := decode(z, dist);
        if ds < 0 || ds >= 30  return "bad distance code";
        distance := cast(s64) DIST_BASE[ds] + bits(z, DIST_EXTRA[ds]);
        if distance > z.written  return "distance too far back";
        if z.written + length > z.out.count  return "more data than expected";
        from := z.written - distance;
        for 0..length - 1  z.out[z.written + it] = z.out[from + it];   // may overlap: byte by byte
        z.written += length;
        if z.overrun  return "truncated data";
    }
    return "";
}

#scope_export

// Decode `src` into `out`, which must be exactly the uncompressed size.
inflate :: (src: [] u8, out: [] u8) -> error: string {
    z: Inflater;
    z.src = src;
    z.out = out;
    lit, dist: Huffman;
    lit.table = NewArray(TABLE_SIZE, u32,, temp);
    dist.table = NewArray(TABLE_SIZE, u32,, temp);
    lengths: [320] u8;

    last := false;
    while !last {
        last = bits(*z, 1) == 1;
        type := bits(*z, 2);
        if type == 0 {
            // Stored: skip to a byte boundary, LEN, NLEN, then the bytes.
            z.bitbuf = 0;
            z.pos -= z.bitcnt / 8;
            z.bitcnt = 0;
            if z.pos + 4 > src.count  return "truncated data";
            len  := cast(s64) src[z.pos] | ((cast(s64) src[z.pos + 1]) << 8);
            nlen := cast(s64) src[z.pos + 2] | ((cast(s64) src[z.pos + 3]) << 8);
            z.pos += 4;
            if len != (~nlen & 0xFFFF)  return "bad stored block";
            if z.pos + len > src.count || z.written + len > out.count  return "truncated data";
            memcpy(out.data + z.written, src.data + z.pos, len);
            z.pos += len;
            z.written += len;
        } else if type == 1 {
            for 0..143    lengths[it] = 8;
            for 144..255  lengths[it] = 9;
            for 256..279  lengths[it] = 7;
            for 280..287  lengths[it] = 8;
            build(*lit, array_view(lengths, 0, 288));
            for 0..29  lengths[it] = 5;
            build(*dist, array_view(lengths, 0, 30));
            problem := codes(*z, *lit, *dist);
            if problem  return problem;
        } else if type == 2 {
            nlen  := cast(s64) bits(*z, 5) + 257;
            ndist := cast(s64) bits(*z, 5) + 1;
            ncode := cast(s64) bits(*z, 4) + 4;
            if nlen > 286 || ndist > 30  return "bad code counts";
            cl: [19] u8;
            for i: 0..ncode - 1  cl[CL_ORDER[i]] = cast(u8) bits(*z, 3);
            if !build(*lit, cl)  return "bad code length code";
            k := 0;
            while k < nlen + ndist {
                sym := decode(*z, *lit);
                if sym < 0  return "bad code length symbol";
                if sym < 16 { lengths[k] = cast(u8) sym; k += 1; continue; }
                repeat: s64;
                value: u8 = 0;
                if sym == 16 {
                    if k == 0  return "repeat with no previous length";
                    value = lengths[k - 1];
                    repeat = 3 + bits(*z, 2);
                } else if sym == 17  repeat = 3 + bits(*z, 3);
                else                 repeat = 11 + bits(*z, 7);
                if k + repeat > nlen + ndist  return "too many code lengths";
                for 1..repeat { lengths[k] = value; k += 1; }
            }
            if !build(*lit, array_view(lengths, 0, nlen))  return "bad literal/length code lengths";
            dl: [30] u8;
            for i: 0..ndist - 1  dl[i] = lengths[nlen + i];
            if !build(*dist, array_view(dl, 0, ndist))  return "bad distance code lengths";
            problem := codes(*z, *lit, *dist);
            if problem  return problem;
        } else {
            return "bad block type";
        }
        if z.overrun  return "truncated data";
    }
    if z.written != out.count  return "less data than expected";
    return "";
}
