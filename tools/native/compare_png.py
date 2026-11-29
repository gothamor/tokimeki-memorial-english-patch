"""Compare two screenshots pixel by pixel (the native port's Authentic
renderer against DuckStation's software renderer at 1x, docs/native-port.md).

Usage:
  python tools/native/compare_png.py A.png B.png [--diff OUT.png] [--tolerance N]

Prints the number of differing pixels, their bounding box and the regions
(a coarse 16x16 grid); --diff writes an image with matching pixels dimmed
and differing ones in red. Standard library only (zlib). Screenshots are
game data: keep them and the diff out of the repo.
"""

from __future__ import annotations

import argparse
import struct
import sys
import zlib


def read_png(path: str):
    data = open(path, "rb").read()
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError(f"{path}: not a PNG")
    pos = 8
    width = height = depth = ctype = None
    idat = bytearray()
    while pos < len(data):
        length, kind = struct.unpack(">I4s", data[pos:pos + 8])
        body = data[pos + 8:pos + 8 + length]
        pos += 12 + length
        if kind == b"IHDR":
            width, height, depth, ctype = struct.unpack(">IIBB", body[:10])
        elif kind == b"IDAT":
            idat += body
        elif kind == b"IEND":
            break
    if depth != 8 or ctype not in (2, 6):
        raise ValueError(f"{path}: only 8-bit RGB/RGBA PNGs")
    bpp = 3 if ctype == 2 else 4
    raw = zlib.decompress(bytes(idat))
    stride = width * bpp
    rows = []
    prev = bytearray(stride)
    i = 0
    for _ in range(height):
        f = raw[i]
        line = bytearray(raw[i + 1:i + 1 + stride])
        i += 1 + stride
        for x in range(stride):
            a = line[x - bpp] if x >= bpp else 0
            b = prev[x]
            c = prev[x - bpp] if x >= bpp else 0
            if f == 1:
                line[x] = (line[x] + a) & 0xFF
            elif f == 2:
                line[x] = (line[x] + b) & 0xFF
            elif f == 3:
                line[x] = (line[x] + (a + b) // 2) & 0xFF
            elif f == 4:
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                pred = a if pa <= pb and pa <= pc else (b if pb <= pc else c)
                line[x] = (line[x] + pred) & 0xFF
        rows.append([tuple(line[x * bpp:x * bpp + 3]) for x in range(width)])
        prev = line
    return width, height, rows


def write_png(path: str, width: int, height: int, rows) -> None:
    raw = b"".join(b"\x00" + bytes(v for px in row for v in px) for row in rows)

    def chunk(kind, body):
        return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body) & 0xFFFFFFFF)

    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n")
        f.write(chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)))
        f.write(chunk(b"IDAT", zlib.compress(raw, 9)))
        f.write(chunk(b"IEND", b""))


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("a")
    ap.add_argument("b")
    ap.add_argument("--diff")
    ap.add_argument("--tolerance", type=int, default=0, help="largest channel difference still counted as equal")
    ap.add_argument("--region", help="X0,Y0,X1,Y1 (inclusive): compare only this rectangle")
    args = ap.parse_args()
    wa, ha, ra = read_png(args.a)
    wb, hb, rb = read_png(args.b)
    if (wa, ha) != (wb, hb):
        print(f"sizes differ: {wa}x{ha} vs {wb}x{hb}")
        return 1
    rx0, ry0, rx1, ry1 = 0, 0, wa - 1, ha - 1
    if args.region:
        rx0, ry0, rx1, ry1 = (int(v) for v in args.region.split(","))
    diff = 0
    box = [wa, ha, -1, -1]
    cells = {}
    out = []
    for y in range(ha):
        line = []
        for x in range(wa):
            pa, pb = ra[y][x], rb[y][x]
            inside = rx0 <= x <= rx1 and ry0 <= y <= ry1
            if inside and max(abs(pa[i] - pb[i]) for i in range(3)) > args.tolerance:
                diff += 1
                box = [min(box[0], x), min(box[1], y), max(box[2], x), max(box[3], y)]
                cells[(x // 16, y // 16)] = cells.get((x // 16, y // 16), 0) + 1
                line.append((255, 0, 0))
            else:
                line.append(tuple(v // 3 for v in pa))
        out.append(line)
    area = (rx1 - rx0 + 1) * (ry1 - ry0 + 1)
    print(f"{rx1 - rx0 + 1}x{ry1 - ry0 + 1}: {diff} differing pixels ({100.0 * diff / area:.2f}%)")
    if diff:
        print(f"bounding box x {box[0]}-{box[2]}, y {box[1]}-{box[3]}")
        print("16x16 cells with differences (x, y: count): " +
              ", ".join(f"{cx * 16},{cy * 16}: {n}" for (cx, cy), n in sorted(cells.items(), key=lambda kv: (kv[0][1], kv[0][0]))))
    if args.diff:
        write_png(args.diff, wa, ha, out)
    return 0 if diff == 0 else 2


if __name__ == "__main__":
    sys.exit(main())
