// A tiny PNG writer (uncompressed deflate blocks), for --screenshot.
// Takes BGRA rows as the renderer returns them.

write_png_bgra :: (path: string, width: s64, height: s64, bgra: [] u8) -> bool {
    raw: [..] u8;
    defer array_free(raw);
    array_reserve(*raw, height * (width * 4 + 1));
    for y: 0..height - 1 {
        array_add(*raw, 0);   // filter: none
        row := bgra.data + y * width * 4;
        for x: 0..width - 1 {
            p := row + x * 4;
            array_add(*raw, p[2]); array_add(*raw, p[1]); array_add(*raw, p[0]); array_add(*raw, 255);
        }
    }

    // zlib stream of stored blocks.
    z: [..] u8;
    defer array_free(z);
    array_add(*z, 0x78); array_add(*z, 0x01);
    at := 0;
    while true {
        n := min(raw.count - at, 65535);
        final := at + n >= raw.count;
        array_add(*z, cast(u8) ifx final then 1 else 0);
        array_add(*z, cast(u8) (n & 0xFF)); array_add(*z, cast(u8) (n >> 8));
        array_add(*z, cast(u8) (~n & 0xFF)); array_add(*z, cast(u8) ((~n >> 8) & 0xFF));
        for i: 0..n - 1  array_add(*z, raw[at + i]);
        at += n;
        if final  break;
    }
    a: u32 = 1;
    b: u32 = 0;
    for raw { a = (a + it) % 65521; b = (b + a) % 65521; }
    adler := (b << 16) | a;
    for i: 0..3  array_add(*z, cast(u8) ((adler >> (24 - 8 * i)) & 0xFF));

    out: String_Builder;
    append(*out, "\x89PNG\r\n\x1A\n");
    chunk :: (out: *String_Builder, kind: string, data: *u8, count: s64) {
        be32 :: (out: *String_Builder, v: u32) { for i: 0..3  append(out, cast(u8) ((v >> (24 - 8 * i)) & 0xFF)); }
        be32(out, cast(u32) count);
        append(out, kind);
        append(out, data, count);
        crc := crc32_update(0, kind.data, 4);
        crc = crc32_update(crc, data, count);
        be32(out, crc);
    }
    header: [13] u8;
    put_be :: (p: *u8, v: u32) { for i: 0..3  p[i] = cast(u8) ((v >> (24 - 8 * i)) & 0xFF); }
    put_be(header.data, cast(u32) width);
    put_be(header.data + 4, cast(u32) height);
    header[8] = 8; header[9] = 6; header[10] = 0; header[11] = 0; header[12] = 0;
    chunk(*out, "IHDR", header.data, 13);
    chunk(*out, "IDAT", z.data, z.count);
    chunk(*out, "IEND", null, 0);
    return write_entire_file(path, *out);
}
