// PNG files: a writer (--screenshot, the Image Viewer's pictures) and a
// reader (the Image Viewer). Compression is DEFLATE with fixed Huffman
// codes and an LZ77 hash chain: well under the raw size for game art, and
// short. Reading accepts what ordinary tools write too: 8-bit grey, grey +
// alpha, RGB, RGBA, and palettes of 1-8 bits, not interlaced; it inflates
// with the decoder the build tools use (native/src/toolchain/inflate.jai).

// BGRA rows as the renderer returns them (screenshots: always opaque).
write_png_bgra :: (path: string, width: s64, height: s64, bgra: [] u8) -> bool {
    rgba := NewArray(width * height * 4, u8);
    defer array_free(rgba);
    for i: 0..width * height - 1 {
        rgba[i * 4] = bgra[i * 4 + 2];
        rgba[i * 4 + 1] = bgra[i * 4 + 1];
        rgba[i * 4 + 2] = bgra[i * 4];
        rgba[i * 4 + 3] = 255;
    }
    return write_png_rgba(path, width, height, rgba);
}

// Straight-alpha RGBA; stored as RGB when every pixel is opaque.
write_png_rgba :: (path: string, width: s64, height: s64, rgba: [] u8) -> bool {
    data := png_encode_rgba(width, height, rgba);
    defer array_free(data);
    return write_entire_file(path, data.data, data.count);
}

png_encode_rgba :: (width: s64, height: s64, rgba: [] u8) -> [] u8 {
    opaque := true;
    for i: 0..width * height - 1  if rgba[i * 4 + 3] != 255 { opaque = false; break; }
    channels := ifx opaque then 3 else 4;
    stride := width * channels;
    pixels := NewArray(height * stride, u8);
    defer array_free(pixels);
    for i: 0..width * height - 1  for c: 0..channels - 1  pixels[i * channels + c] = rgba[i * 4 + c];
    return png_encode(width, height, cast(u8) ifx opaque then 2 else 6, channels, pixels, .[]);
}

// One byte a pixel, indexes into `palette` (straight-alpha RGBA, up to 256).
write_png_indexed :: (path: string, width: s64, height: s64, indexes: [] u8, palette: [] u32) -> bool {
    data := png_encode(width, height, 3, 1, indexes, palette);
    defer array_free(data);
    return write_entire_file(path, data.data, data.count);
}

// Decodes a PNG into straight-alpha RGBA (heap). error is "" on success.
read_png :: (file: [] u8) -> width: s64, height: s64, rgba: [] u8, error: string {
    NOT_SUPPORTED :: "This picture's format isn't supported.";
    if file.count < 8 || memcmp(file.data, "\x89PNG\r\n\x1A\n".data, 8) != 0  return 0, 0, .[], "It isn't a PNG file.";
    be32 :: (p: *u8) -> u32 { return ((cast(u32) p[0]) << 24) | ((cast(u32) p[1]) << 16) | ((cast(u32) p[2]) << 8) | p[3]; }
    width, height: s64;
    depth, color, interlace: u8;
    palette: [256] u32;
    for * palette  it.* = 0xFF000000;
    idat: [..] u8;
    idat.allocator = temp;
    have_header := false;
    at := 8;
    while at + 12 <= file.count {
        count := cast(s64) be32(file.data + at);
        kind := to_string(file.data + at + 4, 4);
        body := file.data + at + 8;
        if count < 0 || at + 12 + count > file.count  return 0, 0, .[], "The file is damaged.";
        if kind == {
          case "IHDR";
            if count < 13  return 0, 0, .[], "The file is damaged.";
            width = be32(body); height = be32(body + 4);
            depth = body[8]; color = body[9]; interlace = body[12];
            have_header = true;
          case "PLTE";
            for i: 0..min(count / 3, 256) - 1
                palette[i] = 0xFF000000 | cast(u32) body[i * 3] | ((cast(u32) body[i * 3 + 1]) << 8) | ((cast(u32) body[i * 3 + 2]) << 16);
          case "tRNS";
            if color == 3  for i: 0..min(count, 256) - 1  palette[i] = (palette[i] & 0x00FFFFFF) | ((cast(u32) body[i]) << 24);
          case "IDAT";
            array_add(*idat, ..array_view_of(body, count));
          case "IEND";
            break;
        }
        at += 12 + count;
    }
    if !have_header || width <= 0 || height <= 0 || width > 16384 || height > 16384  return 0, 0, .[], "The file is damaged.";
    if interlace != 0  return 0, 0, .[], NOT_SUPPORTED;
    channels: s64;
    if color == {
      case 0; channels = 1;
      case 2; channels = 3;
      case 3; channels = 1;
      case 4; channels = 2;
      case 6; channels = 4;
      case; return 0, 0, .[], NOT_SUPPORTED;
    }
    if depth != 8 && !(color == 3 && (depth == 1 || depth == 2 || depth == 4))  return 0, 0, .[], NOT_SUPPORTED;
    if idat.count < 6 || (idat[0] & 0x0F) != 8 || idat[1] & 0x20  return 0, 0, .[], "The file is damaged.";
    stride := (width * channels * depth + 7) / 8;
    raw := NewArray(height * (stride + 1), u8,, temp);
    problem := inflate(array_view(idat, 2, idat.count - 2), raw);
    if problem  return 0, 0, .[], "The file is damaged.";
    bpp := max(1, channels * depth / 8);
    lines := NewArray(height * stride, u8,, temp);
    prior: *u8;
    for y: 0..height - 1 {
        filter := raw[y * (stride + 1)];
        src := raw.data + y * (stride + 1) + 1;
        line := lines.data + y * stride;
        for x: 0..stride - 1 {
            a := ifx x >= bpp then cast(s32) line[x - bpp] else 0;
            b := ifx prior then cast(s32) prior[x] else 0;
            c := ifx prior && x >= bpp then cast(s32) prior[x - bpp] else 0;
            v := cast(s32) src[x];
            if filter == {
              case 1; v += a;
              case 2; v += b;
              case 3; v += (a + b) / 2;
              case 4; v += paeth(a, b, c);
            }
            line[x] = cast(u8) (v & 0xFF);
        }
        prior = line;
    }
    rgba := NewArray(width * height * 4, u8);
    for y: 0..height - 1 {
        line := lines.data + y * stride;
        for x: 0..width - 1 {
            out := rgba.data + (y * width + x) * 4;
            if color == {
              case 0; g := line[x]; out[0] = g; out[1] = g; out[2] = g; out[3] = 255;
              case 4; g := line[x * 2]; out[0] = g; out[1] = g; out[2] = g; out[3] = line[x * 2 + 1];
              case 2; for c: 0..2  out[c] = line[x * 3 + c]; out[3] = 255;
              case 6; for c: 0..3  out[c] = line[x * 4 + c];
              case 3;
                bit := x * depth;
                index := (line[bit / 8] >> (8 - depth - (bit % 8))) & ((1 << depth) - 1);
                p := palette[index];
                out[0] = cast,trunc(u8) p; out[1] = cast,trunc(u8) (p >> 8); out[2] = cast,trunc(u8) (p >> 16); out[3] = cast,trunc(u8) (p >> 24);
            }
        }
    }
    return width, height, rgba, "";
}

// A zlib stream (DEFLATE, fixed Huffman codes) of `data`.
zlib_compress :: (data: [] u8) -> [] u8 {
    out: [..] u8;
    array_reserve(*out, data.count / 2 + 64);
    array_add(*out, 0x78, 0x01);
    w := Bit_Writer.{out = *out};
    put_bits(*w, 1, 1);   // the last block
    put_bits(*w, 1, 2);   // fixed codes

    WINDOW :: 32768;
    HASH :: 1 << 15;
    MAX_CHAIN :: 48;
    head := NewArray(HASH, s32,, temp);
    for * head  it.* = -1;
    prev := NewArray(WINDOW, s32,, temp);
    hash_at :: (data: [] u8, i: s64) -> s64 #expand {
        return (((cast(s64) data[i]) << 10) ^ ((cast(s64) data[i + 1]) << 5) ^ data[i + 2]) & (HASH - 1);
    }
    insert :: (i: s64) #expand {
        if i + 2 >= data.count  return;
        h := hash_at(data, i);
        prev[i & (WINDOW - 1)] = head[h];
        head[h] = cast(s32) i;
    }

    i := 0;
    while i < data.count {
        best_len, best_dist := 0, 0;
        if i + 2 < data.count {
            candidate := cast(s64) head[hash_at(data, i)];
            chain := 0;
            limit := min(258, data.count - i);
            while candidate >= 0 && i - candidate <= WINDOW && chain < MAX_CHAIN {
                if data[candidate + best_len] == data[i + best_len] {
                    n := 0;
                    while n < limit && data[candidate + n] == data[i + n]  n += 1;
                    if n > best_len { best_len = n; best_dist = i - candidate; if n == limit  break; }
                }
                candidate = prev[candidate & (WINDOW - 1)];
                chain += 1;
            }
        }
        if best_len >= 3 {
            put_length(*w, best_len);
            put_distance(*w, best_dist);
            for k: 0..best_len - 1  insert(i + k);
            i += best_len;
        } else {
            put_literal(*w, data[i]);
            insert(i);
            i += 1;
        }
    }
    put_literal(*w, 256);
    if w.count  array_add(w.out, cast(u8) (w.bits & 0xFF));

    a: u32 = 1;
    b: u32 = 0;
    for data { a = (a + it) % 65521; b = (b + a) % 65521; }
    adler := (b << 16) | a;
    for k: 0..3  array_add(*out, cast(u8) ((adler >> (24 - 8 * k)) & 0xFF));
    return out;
}

#scope_file

// (No Math: tkn loads this file too.)
magnitude :: inline (v: s32) -> s32 { return ifx v < 0 then -v else v; }

paeth :: (a: s32, b: s32, c: s32) -> s32 {
    p := a + b - c;
    pa := magnitude(p - a); pb := magnitude(p - b); pc := magnitude(p - c);
    if pa <= pb && pa <= pc  return a;
    if pb <= pc  return b;
    return c;
}

// color: PNG colour type; channels: bytes a pixel in `pixels` (rows packed).
png_encode :: (width: s64, height: s64, color: u8, channels: s64, pixels: [] u8, palette: [] u32) -> [] u8 {
    stride := width * channels;
    raw := NewArray(height * (stride + 1), u8,, temp);
    // Each row with the filter that leaves the smallest sum of magnitudes
    // (the usual choice); palette pictures unfiltered.
    trial: [5] [] u8;
    for * trial  it.* = NewArray(stride, u8,, temp);
    for y: 0..height - 1 {
        line := pixels.data + y * stride;
        prior := ifx y > 0 then pixels.data + (y - 1) * stride else null;
        best := 0;
        best_sum := 0x7FFF_FFFF_FFFF_FFFF;
        for f: 0..(ifx color == 3 then 0 else 4) {
            sum := 0;
            for x: 0..stride - 1 {
                a := ifx x >= channels then cast(s32) line[x - channels] else 0;
                b := ifx prior then cast(s32) prior[x] else 0;
                c := ifx prior && x >= channels then cast(s32) prior[x - channels] else 0;
                v := cast(s32) line[x];
                if f == {
                  case 1; v -= a;
                  case 2; v -= b;
                  case 3; v -= (a + b) / 2;
                  case 4; v -= paeth(a, b, c);
                }
                byte := cast(u8) (v & 0xFF);
                trial[f][x] = byte;
                sum += ifx byte < 128 then byte else 256 - byte;
            }
            if sum < best_sum { best_sum = sum; best = f; }
        }
        raw[y * (stride + 1)] = cast(u8) best;
        memcpy(raw.data + y * (stride + 1) + 1, trial[best].data, stride);
    }
    z := zlib_compress(raw);
    defer array_free(z);

    out: [..] u8;
    append_bytes :: (out: *[..] u8, s: string) { for i: 0..s.count - 1  array_add(out, s[i]); }
    append_bytes(*out, "\x89PNG\r\n\x1A\n");
    chunk :: (out: *[..] u8, kind: string, data: *u8, count: s64) {
        be32 :: (out: *[..] u8, v: u32) { for i: 0..3  array_add(out, cast(u8) ((v >> (24 - 8 * i)) & 0xFF)); }
        be32(out, cast(u32) count);
        append_bytes(out, kind);
        array_add(out, ..array_view_of(data, count));
        crc := crc32_update(0, kind.data, 4);
        crc = crc32_update(crc, data, count);
        be32(out, crc);
    }
    header: [13] u8;
    put_be :: (p: *u8, v: u32) { for i: 0..3  p[i] = cast(u8) ((v >> (24 - 8 * i)) & 0xFF); }
    put_be(header.data, cast(u32) width);
    put_be(header.data + 4, cast(u32) height);
    header[8] = 8; header[9] = color;
    chunk(*out, "IHDR", header.data, 13);
    if color == 3 {
        plte: [768] u8;
        trns: [256] u8;
        transparent := false;
        for p, i: palette {
            if i >= 256  break;
            plte[i * 3] = cast,trunc(u8) p; plte[i * 3 + 1] = cast,trunc(u8) (p >> 8); plte[i * 3 + 2] = cast,trunc(u8) (p >> 16);
            trns[i] = cast(u8) (p >> 24);
            if trns[i] != 255  transparent = true;
        }
        n := min(palette.count, 256);
        chunk(*out, "PLTE", plte.data, n * 3);
        if transparent  chunk(*out, "tRNS", trns.data, n);
    }
    chunk(*out, "IDAT", z.data, z.count);
    chunk(*out, "IEND", null, 0);
    return out;
}

array_view_of :: (p: *u8, count: s64) -> [] u8 {
    v: [] u8;
    v.data = p;
    v.count = count;
    return v;
}

Bit_Writer :: struct {
    out:   *[..] u8;
    bits:  u64;
    count: s64;
}

put_bits :: inline (w: *Bit_Writer, value: u64, count: s64) {
    w.bits |= value << cast(u64) w.count;
    w.count += count;
    while w.count >= 8 {
        array_add(w.out, cast(u8) (w.bits & 0xFF));
        w.bits >>= 8;
        w.count -= 8;
    }
}

// Huffman codes go most significant bit first.
put_code :: inline (w: *Bit_Writer, code: u64, count: s64) {
    r: u64;
    for 0..count - 1  r |= ((code >> cast(u64) it) & 1) << cast(u64) (count - 1 - it);
    put_bits(w, r, count);
}

put_literal :: (w: *Bit_Writer, symbol: s64) {
    if symbol < 144       put_code(w, cast(u64) (0x30 + symbol), 8);
    else if symbol < 256  put_code(w, cast(u64) (0x190 + symbol - 144), 9);
    else if symbol < 280  put_code(w, cast(u64) (symbol - 256), 7);
    else                  put_code(w, cast(u64) (0xC0 + symbol - 280), 8);
}

LENGTH_BASE  :: u16.[3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258];
LENGTH_EXTRA :: u8.[0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0];
DIST_BASE    :: u16.[1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577];
DIST_EXTRA   :: u8.[0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13];

put_length :: (w: *Bit_Writer, length: s64) {
    k := LENGTH_BASE.count - 1;
    while LENGTH_BASE[k] > length  k -= 1;
    put_literal(w, 257 + k);
    put_bits(w, cast(u64) (length - LENGTH_BASE[k]), LENGTH_EXTRA[k]);
}

put_distance :: (w: *Bit_Writer, distance: s64) {
    k := DIST_BASE.count - 1;
    while DIST_BASE[k] > distance  k -= 1;
    put_code(w, cast(u64) k, 5);
    put_bits(w, cast(u64) (distance - DIST_BASE[k]), DIST_EXTRA[k]);
}
