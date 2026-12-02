"""Tie what a frame draws back to the disc files: which file and offset each
texture region and each CLUT the frame's primitives use came from.

Usage (the disc extracted to extracted/CDROM):
  python tools/vram_match.py VRAM.png RUN.txt FRAME [FOLDER/FILE or FOLDER ...]
  (FRAME -1: list where every 32x128-halfword block of VRAM came from)

VRAM.png and RUN.txt come from the native port:
  tkn run <cue> --frames N --screenshot x.png --dump-vram F --dump-prims F > RUN.txt
The VRAM picture keeps 15 bits of each halfword (bit 15 is lost), so the
search masks the high bit of every second byte. Matching is by content:
a block or CLUT found in more than one place lists every place (identical
copies are common).

Output, per texture page, depth and CLUT the frame uses:
  tpage (x, y) depth, CLUT (x, y): texels from FILE +offset (row stride),
  CLUT from FILE +offset
"""

import os
import re
import struct
import sys
import zlib

# The files to search: the original disc's by default; the English build's
# (python tools/extract.py <english cue> extracted/EN) with VRAM_MATCH_ROOT,
# since the native port applies the English patch.
ROOT = os.environ.get("VRAM_MATCH_ROOT") or os.path.join(os.path.dirname(__file__), "..", "extracted", "CDROM")


def read_png(path):
    d = open(path, "rb").read()
    i, idat, w = 8, b"", 0
    while i < len(d):
        n, t = struct.unpack(">I4s", d[i:i + 8])
        c = d[i + 8:i + 8 + n]
        i += 12 + n
        if t == b"IHDR":
            w, h, _, ct = struct.unpack(">IIBB", c[:10])
        elif t == b"IDAT":
            idat += c
    raw = zlib.decompress(idat)
    bpp = 4 if ct == 6 else 3
    st = w * bpp
    out, prev, o = bytearray(), bytearray(st), 0
    for _ in range(h):
        f, line = raw[o], bytearray(raw[o + 1:o + 1 + st])
        o += 1 + st
        for x in range(st):
            a = line[x - bpp] if x >= bpp else 0
            b = prev[x]
            c = prev[x - bpp] if x >= bpp else 0
            if f == 1:
                line[x] = (line[x] + a) & 255
            elif f == 2:
                line[x] = (line[x] + b) & 255
            elif f == 3:
                line[x] = (line[x] + (a + b) // 2) & 255
            elif f == 4:
                pa, pb, pc = abs(b - c), abs(a - c), abs(a + b - 2 * c)
                line[x] = (line[x] + (a if pa <= pb and pa <= pc else b if pb <= pc else c)) & 255
        out += line
        prev = line
    vram = [0] * (w * h)
    for k in range(w * h):
        r, g, b = out[k * bpp], out[k * bpp + 1], out[k * bpp + 2]
        vram[k] = (r >> 3) | ((g >> 3) << 5) | ((b >> 3) << 10)
    return w, h, vram


def prims(run, frame):
    """(tpage, clut) of every textured primitive of the frame, with UV boxes."""
    out, on = [], False
    for line in open(run, encoding="utf-8", errors="replace"):
        if line.startswith("== frame "):
            on = line.startswith("== frame %d:" % frame)
            continue
        if not on or not line.startswith("  ["):
            continue
        code = int(line[3:5], 16)
        words = [int(x, 16) for x in line.split("]")[1].split("tp")[0].split()]
        tp = int(re.search(r"tp ([0-9a-f]+)", line).group(1), 16)
        if code & 0xE0 == 0x20 and code & 4:  # textured polygon
            n = 4 if code & 8 else 3
            step = 3 if code & 0x10 else 2  # Gouraud: a colour word per vertex
            uvs, clut, page = [], None, None
            for k in range(n):
                w = words[2 + step * k]
                uvs.append((w & 0xFF, (w >> 8) & 0xFF))
                if k == 0:
                    clut = w >> 16
                if k == 1:
                    page = w >> 16
            # a polygon's far edge isn't sampled (u 0..128 reads texels 0..127)
            hi_u, hi_v = max(u for u, v in uvs), max(v for u, v in uvs)
            lo_u, lo_v = min(u for u, v in uvs), min(v for u, v in uvs)
            uvs.append((max(lo_u, hi_u - 1), max(lo_v, hi_v - 1)))
            uvs = [(u if u < hi_u or hi_u == lo_u else hi_u - 1, v if v < hi_v or hi_v == lo_v else hi_v - 1) for u, v in uvs]
            out.append((page, clut, uvs))
        elif code & 0xE0 == 0x60 and code & 4:  # textured sprite
            w = words[2]
            size = {0: None, 1: (1, 1), 2: (8, 8), 3: (16, 16)}[(code >> 3) & 3] or (words[3] & 0xFFFF, words[3] >> 16)
            size = (max(size[0], 1), max(size[1], 1))
            u, v = w & 0xFF, (w >> 8) & 0xFF
            out.append((tp, w >> 16, [(u, v), (u + size[0] - 1, v + size[1] - 1)]))
    return out


def masked(data):
    m = bytearray(data)
    m[1::2] = bytes(b & 0x7F for b in m[1::2])
    return bytes(m)


def files_for(names):
    out = []
    for n in names:
        p = os.path.join(ROOT, n)
        if os.path.isdir(p):
            out += [n + "/" + f for f in sorted(os.listdir(p))]
        else:
            out.append(n)
    return [(n, masked(open(os.path.join(ROOT, n), "rb").read())) for n in out]


def find_all(hay, needle):
    i = hay.find(needle)
    while i >= 0:
        yield i
        i = hay.find(needle, i + 1)


def records(primitives, W, vram, row, locate_texels, files):
    """One line per primitive and sheet it reads: FILE BASE STRIDE BPP SX SY
    x0 y0 x1 y1 CLUT_FILE CLUT_OFFSET. A sheet is the upload its texels came
    from: 128 rows of STRIDE bytes from BASE, at VRAM halfword (SX, SY), an
    SX that's a multiple of STRIDE/2; x0..y1 are the texels read, inclusive,
    in the sheet."""
    blocks = {}

    def block(bx, by):
        if (bx, by) not in blocks:
            found = locate_texels(bx, by, 32, 128)
            pick = None
            for (name, stride), ats in sorted(found.items()):
                if len(ats) == 1 and (pick is None or stride > pick[2]):
                    pick = (name, min(ats), stride)
            blocks[(bx, by)] = pick
        return blocks[(bx, by)]

    clut_hits = {}
    seen = set()
    for page, clut, uvs in primitives:
        depth = (page >> 7) & 3
        if depth >= 2:
            continue
        per = 4 if depth == 0 else 2
        bpp = 4 if depth == 0 else 8
        px, py = (page & 15) * 64, ((page >> 4) & 1) * 256
        u0, u1 = min(u for u, v in uvs), max(u for u, v in uvs)
        v0, v1 = min(v for u, v in uvs), max(v for u, v in uvs)
        n = 16 if depth == 0 else 256
        cx, cy = (clut & 63) * 16, clut >> 6
        if (cx, cy, n) not in clut_hits:
            pal = row(cx, cy, n)
            clut_hits[(cx, cy, n)] = [(name, at) for name, data in files for at in find_all(data, pal)]
        hits = clut_hits[(cx, cy, n)]
        for band in range(v0 // 128, v1 // 128 + 1):
            by = py + band * 128
            for bx in range((px + u0 // per) // 32 * 32, px + u1 // per + 1, 32):
                b = block(bx, by)
                if not b:
                    continue
                name, at, stride = b
                sheet_hw = stride // 2
                sx = bx - bx % sheet_hw
                base = at - 2 * (bx - sx)
                t0 = sx * per
                x0 = max(px * per + u0, bx * per) - t0
                x1 = min(px * per + u1, (bx + 32) * per - 1) - t0
                y0, y1 = max(py + v0, by) - by, min(py + v1, by + 127) - by
                same = [h for h in hits if h[0] == name]
                exe = [h for h in hits if h[0].endswith("SLPM_86.053")]
                c = (same or exe or hits or [("?", -1)])[0]
                key = (name, base, stride, bpp, sx, by, x0, y0, x1, y1, c)
                if key in seen:
                    continue
                seen.add(key)
                print("%s %#x %d %d %d %d %d %d %d %d %s %#x" % (name, base, stride, bpp, sx, by, x0, y0, x1, y1, c[0], c[1]))


def main():
    png, run, frame, names = sys.argv[1], sys.argv[2], int(sys.argv[3]), sys.argv[4:]
    W, H, vram = read_png(png)
    files = files_for(names)

    def row(x, y, n):
        return b"".join(struct.pack("<H", vram[y * W + x + i]) for i in range(n))

    def locate_texels(x0, y0, wh, rows):
        """File places whose rows match VRAM (x0, y0.. y0+rows) wh halfwords
        wide, for some row stride."""
        found = {}
        probe = [y for y in range(y0, y0 + rows) if any(vram[y * W + x0 + i] for i in range(wh))][:6]
        if len(probe) < 2:
            return found
        first = row(x0, probe[0], wh)
        for name, data in files:
            for at in find_all(data, first):
                for stride in (wh * 2, 64, 128, 256, 512):
                    if all(data[at + (y - probe[0]) * stride: at + (y - probe[0]) * stride + wh * 2] == row(x0, y, wh) for y in probe[1:]):
                        found.setdefault((name, stride), set()).add(at - (probe[0] - y0) * stride)
        return found

    if frame < 0:  # map every non-empty VRAM block to the files
        for by in range(0, H, 128):
            for bx in range(0, W, 32):
                for (name, stride), ats in sorted(locate_texels(bx, by, 32, 128).items()):
                    print("(%d,%d) 32x128: %s +%s stride %d" % (bx, by, name, "/".join(hex(a) for a in sorted(ats)), stride))
        return

    if os.environ.get("VRAM_MATCH_RECORDS"):
        records(prims(run, frame), W, vram, row, locate_texels, files)
        return

    used = {}
    for page, clut, uvs in prims(run, frame):
        depth = (page >> 7) & 3
        us = [u for u, v in uvs]
        vs = [v for u, v in uvs]
        key = (page & 0x1FF, clut)
        box = used.setdefault(key, [255, 255, 0, 0])
        box[0], box[1] = min(box[0], *us), min(box[1], *vs)
        box[2], box[3] = max(box[2], *us), max(box[3], *vs)

    for (page, clut), (u0, v0, u1, v1) in sorted(used.items()):
        depth = (page >> 7) & 3
        px, py = (page & 15) * 64, ((page >> 4) & 1) * 256
        cx, cy = (clut & 63) * 16, clut >> 6
        per = {0: 4, 1: 2}.get(depth, 1)  # texels per halfword
        hx0, hx1 = px + u0 // per, px + u1 // per
        print("tpage (%d,%d) %dbpp, uv %d,%d-%d,%d, CLUT (%d,%d)" % (px, py, {0: 4, 1: 8}.get(depth, 16), u0, v0, u1, v1, cx, cy))
        # texels: the 32-halfword column(s) and 128-row band the box falls in
        for bx in range(hx0 // 32 * 32, hx1 + 1, 32):
            by = py + (v0 // 128) * 128
            places = locate_texels(bx, by, 32, 128)
            for (name, stride), ats in sorted(places.items()):
                print("    texels (%d,%d) 32x128: %s +%s stride %d" % (bx, by, name, "/".join(hex(a) for a in sorted(ats)), stride))
            if not places:
                print("    texels (%d,%d): not found" % (bx, by))
        if depth >= 2:
            continue
        n = 16 if depth == 0 else 256
        pal = row(cx, cy, n)
        hits = [(name, at) for name, data in files for at in find_all(data, pal)]
        print("    CLUT: %s" % (", ".join("%s +%s" % (name, hex(at)) for name, at in hits[:6]) or "not found"))


if __name__ == "__main__":
    main()
