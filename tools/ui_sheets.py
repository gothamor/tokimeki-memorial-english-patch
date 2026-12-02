"""Write app/src/pictures/ui_sheets.jai: the Image Viewer's tables for menu
sheets whose sprites each pick their own CLUT (game-internals §7 "Menu
sheets").

Usage:
  python tools/ui_sheets.py RECORDS... [--preview DIR]

RECORDS are tools/vram_match.py's per-primitive records (VRAM_MATCH_RECORDS)
of native-port frames (tkn run --dump-vram/--dump-prims), each line prefixed
with a tag: TAG FILE BASE STRIDE BPP SX SY x0 y0 x1 y1 CLUT_FILE CLUT_OFFSET.
For every sheet in SPEC this keeps the rectangles the game drew from it and
the CLUT each used; the sheet's default CLUT is the one that covered the most
texels, and texels no primitive read are drawn with it. Only offsets, sizes
and CLUT places are written: no game data.

--preview DIR also draws each picture from extracted/EN/CDROM (the English
build's files, tools/extract.py) to DIR, to look at.
"""

from __future__ import annotations

import collections
import struct
import sys
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "app" / "src" / "pictures" / "ui_sheets.jai"
EXE = "SLPM_86.053"

# (file, category, name, title, bpp, stride, columns, sheets). A sheet is
# 128 rows of `stride` bytes (stride·8/bpp texels wide): its
# offset (CLUTs from the records), or (offset, CLUT offset in the same file)
# for a sheet the game draws whole in several CLUTs (one copy each), or
# (offset, (CLUT file, CLUT offset), [((x0, y0, x1, y1), (file, offset))...])
# for sheets drawn like a recorded one.
SPEC = [
    ("FUKUTEST/TITLE.NBN", "Menus", "TITLE_LAWN", "Title screen: the lawn", 8, 128, 3,
     [0x34000, 0x38000, 0x3C000, 0x40000, 0x44000, 0x48000]),
    ("FUKUTEST/TITLE.NBN", "Menus", "TITLE_PHOTOS", "Title screen: the photos", 8, 128, 5,
     [0x0 + 0x4000 * k for k in range(13)]),
    ("FUKUTEST/TITLE.NBN", "Menus", "TITLE_SPRITES", "Title screen: Shiori, the logo and the menu", 8, 128, 5,
     [0x4E200, 0x52200, 0x56200, 0x5A200, 0x62200]),
    ("FUKUTEST/OPTION.NBN", "Menus", "OPTION", "Options page", 8, 128, 3, [0x200, 0xC200, 0x17CF0]),
    ("FUKUTEST/MAINROM.NBN", "Menus", "MAINROM", "Main screen", 4, 64, 4, [0x0, 0x8000, 0xA000, 0x12000]),
    # The goldfish game (EN_NICHI.EXN, state 0x82): the water tile (slots
    # 7-9 and 0x27-0x29 from +0xA000, CLUT row 0x1F from +0), the fish in
    # their three colours (CLUT rows 0x11-0x13), the score panel and the rest.
    ("EN_GAME/KINGYO.BIN", "Minigames", "KINGYO", "Goldfish scooping", 8, 128, 3,
     [(0xA000, 0x0), (0xE000, 0x200), (0xE000, 0x400), (0xE000, 0x600), 0x12000, 0x16000]),
    # The ending's layers (game-internals §7 "Ending pictures", from
    # ENDING.EXN's setups): the tree's leaves over the top of the screen
    # (three sheets side by side, CLUT +0x1A000), and the silhouetted tree
    # and slope (six sheets from +0x4000), in both of its CLUTs (+0, +0x200).
    ("END_OBJ/END_TREE.BIN", "Endings", "END_TREE", "Ending: the tree's leaves", 8, 128, 3,
     [(0x2000 + 0x4000 * k, 0x1A000) for k in range(3)]),
    ("END_OBJ/RUNNING.BIN", "Endings", "RUNNING", "Ending: the tree and the slope", 8, 128, 6,
     [(0x4000 + 0x4000 * k, c) for c in (0x0, 0x200) for k in range(6)]),
    # Name entry (NAME_ENT.EXN): after the label strip, a 384x256 picture of
    # Shiori, six 8bpp sheets from +0x2200 with its CLUT at +0x1A200.
    ("NAME_ENT/NAME_ENT.NBN", "Menus", "NAME_ENT_SHIORI", "Name entry: Shiori", 8, 128, 3,
     [(0x2200 + 0x4000 * k, 0x1A200) for k in range(6)]),
    # Club contest matches (the sports finals, type 0x26, and the baseball
    # tournament, 0x25): three 8bpp sheets after the file's 256-colour CLUTs
    # (5 from +0, 6 in SIAI_Y). Each recorded match drew every sheet whole in
    # one of them (B +0x200, F +0x400, S +0x800, T +0x600, Y +0x400); which
    # opponent gets which isn't known, so every CLUT gets its own copy.
] + [
    (f"SHIAI/SIAI_{k}.BIN", "Minigames", f"SIAI_{k}_{c + 1}", f"Contest match: {what} (colours {c + 1})", 8, 128, 3,
     [(first + 0x4000 * s, 0x200 * c) for s in range(3)])
    for k, what, cluts, first in (("F", "soccer", 5, 0xA00), ("B", "basketball", 5, 0xA00), ("T", "tennis", 5, 0xA00),
                                  ("S", "swimming", 5, 0xA00), ("Y", "baseball", 6, 0xC00))
    for c in range(cluts)
] + [
    # The Calendar command's month pages, April 1995 to March 1998, in the
    # order of the file's pointer table (+0, pointers to 0x801A0000 + offset).
    # Recorded for April and May 1995: each page whole in the EXE's CLUT
    # 0x859A0 and its header's month number (x 48-71, y 0-15) in 0x85980;
    # every page goes through the same drawing code.
    ("FUKUTEST/CALROM.NBN", "Menus", "CALROM", "Calendar: the month pages", 4, 64, 6,
     [(o, (EXE, 0x859A0), [((48, 0, 71, 15), (EXE, 0x85980))]) for o in (
         0x8490, 0x12990, 0x1CE90, 0x27370, 0x31870, 0x39C70, 0x42070, 0x90, 0xA590, 0x14A90, 0x1EF90, 0x29470,
         0x33970, 0x3BD70, 0x44170, 0x2190, 0xC690, 0x16B90, 0x21080, 0x2B570, 0x35A70, 0x3DE70, 0x46270, 0x4290,
         0xE790, 0x18C90, 0x23180, 0x2D670, 0x37B70, 0x3FF70, 0x48360, 0x6390, 0x10890, 0x1AD90, 0x25280, 0x2F770)]),
]


# (file, category, name, title, columns): every sheet the records name.
AUTO = [
    # Sports day (TAIIKU.EXN; each race's CLUTs are in its instruction card's
    # file, the ground's drawn here with the spoon race's).
    ("TAIIKU/TAI_BG.BIN", "Sports day", "TAI_BG", "Sports day: the ground and the stands", 4),
    ("TAIIKU/SPOON.BIN", "Sports day", "SPOON", "Sports day: the spoon relay", 4),
    ("TAIIKU/KARI.BIN", "Sports day", "KARI", "Sports day: the borrowing race", 4),
    ("TAIIKU/NININ.BIN", "Sports day", "NININ", "Sports day: the three-legged race", 4),
    # The game club's shooter (TACO.EXN, state 0x90): textures of its 3D
    # models and its interface; ZK_2's CLUTs are in ENE_COL.NBN.
    ("TACO/D_IWA.NBN", "Minigames", "D_IWA", "Stardust Symphony EX: rocks", 4),
    ("TACO/TACOETC.NBN", "Minigames", "TACOETC", "Stardust Symphony EX: interface", 4),
    ("TACO/TACOTEX.NBN", "Minigames", "TACOTEX", "Stardust Symphony EX: textures", 4),
    ("TACO/ZK_2.NBN", "Minigames", "ZK_2", "Stardust Symphony EX: enemy textures", 4),
    # The shrine fair's shooting gallery (EN_NICHI.EXN, state 0x82 in 1996
    # and 1997), 8bpp, CLUTs +0 and +0x200.
    ("EN_GAME/SHATEKI.BIN", "Minigames", "SHATEKI", "Shooting gallery", 3),
    # Name entry's label strip (buttons, captions; already English), 4bpp.
    ("NAME_ENT/NAME_ENT.NBN", "Menus", "NAME_ENT", "Name entry: buttons and captions", 1),
    # TwinBee (TT.EXN, state 0xD0): map tiles and sprites, 4bpp.
    ("TWINSGD/TBTA.DAT", "Minigames", "TBTA", "TwinBee: map tiles and sprites", 4),
]


def disc_path(name: str) -> str:
    name = name.replace("../", "")
    return name if name == EXE else "CDROM/" + name


def collect(files):
    regions = collections.defaultdict(collections.Counter)   # (file, base, stride, bpp) -> {(rect, clut): n}
    for f in files:
        for line in open(f, encoding="utf-8"):
            p = line.split()
            if len(p) != 13:
                continue
            _, name, base, stride, bpp, _, _, x0, y0, x1, y1, cname, cat = p
            if cat == "-0x1":
                continue
            key = (name, int(base, 16), int(stride), int(bpp))
            regions[key][((int(x0), int(y0), int(x1), int(y1)), (disc_path(cname), int(cat, 16)))] += 1
    return regions


def expand(regions):
    """SPEC with AUTO entries filled in: every sheet the records name in the
    file, one picture per (depth, stride), sheets in file order."""
    out = list(SPEC)
    for path, category, name, title, columns in AUTO:
        kinds = sorted({(bpp, stride) for (f, base, stride, bpp) in regions if f == path})
        if not kinds:
            raise SystemExit(f"{path}: no records")
        for k, (bpp, stride) in enumerate(kinds):
            bases = sorted(base for (f, base, st, b) in regions if f == path and (b, st) == (bpp, stride))
            suffix = "" if len(kinds) == 1 else f"_{k + 1}"
            out.append((path, category, name + suffix, title + ("" if len(kinds) == 1 else f" ({k + 1})"),
                        bpp, stride, columns, bases))
    return out


def plan(regions):
    pictures = []
    for path, category, name, title, bpp, stride, columns, bases in expand(regions):
        sheets = []
        for base in bases:
            if isinstance(base, tuple) and len(base) == 3:
                sheets.append((base[0], (disc_path(base[1][0]), base[1][1]),
                               [(r, (disc_path(f), o)) for r, (f, o) in base[2]]))
                continue
            if isinstance(base, tuple):
                sheets.append((base[0], ("CDROM/" + path, base[1]), []))
                continue
            seen = regions.get((path, base, stride, bpp))
            if not seen:
                raise SystemExit(f"{path} +{base:#x}: no records")
            area = collections.Counter()
            for (r, clut), n in seen.items():
                area[clut] += (r[2] - r[0] + 1) * (r[3] - r[1] + 1)
            default = area.most_common(1)[0][0]
            others = [(r, c) for (r, c) in seen if c != default]
            keep = []
            for (r, c), n in sorted(seen.items(), key=lambda kv: (kv[1], kv[0])):
                overlaps = any(not (r[2] < o[0] or o[2] < r[0] or r[3] < o[1] or o[3] < r[1]) for o, _ in others)
                if c != default or overlaps:
                    keep.append((r, c))
            sheets.append((base, default, keep))
        pictures.append(("CDROM/" + path, category, name, title, bpp, stride, columns, sheets))
    return pictures


def jai(pictures) -> str:
    out = [
        "// Generated by tools/ui_sheets.py from native-port VRAM records: do not edit.",
        "// (game-internals §7 \"Menu sheets\".) Offsets and CLUT places only.",
        "",
        "UI_PICTURES :: Ui_Picture.[",
    ]
    sheet_rows, region_rows = [], []
    for path, category, name, title, bpp, stride, columns, sheets in pictures:
        out.append(f'    .{{"{path}", "{category}", "{name}", "{title}", {bpp}, {stride}, {columns}, {len(sheet_rows)}, {len(sheets)}}},')
        for base, (dpath, dat), keep in sheets:
            sheet_rows.append(f'    .{{0x{base:X}, "{dpath if dpath != path else ""}", 0x{dat:X}, {len(region_rows)}, {len(keep)}}},')
            for (x0, y0, x1, y1), (cpath, cat) in keep:
                region_rows.append(f'    .{{{x0}, {y0}, {x1}, {y1}, "{cpath if cpath != path else ""}", 0x{cat:X}}},')
    out.append("];")
    out += ["", "UI_SHEETS :: Ui_Sheet.["] + sheet_rows + ["];", "", "UI_REGIONS :: Ui_Region.["] + region_rows + ["];", ""]
    return "\n".join(out)


def preview(pictures, folder: Path) -> None:
    folder.mkdir(parents=True, exist_ok=True)
    en = ROOT / "extracted" / "EN"

    def read(p):
        return (en / p).read_bytes()

    for path, category, name, title, bpp, stride, columns, sheets in pictures:
        data = read(path)
        rows = (len(sheets) + columns - 1) // columns
        width = stride * 8 // bpp
        W, H = columns * width, rows * 128
        px = bytearray(W * H * 4)
        for k, (base, (dpath, dat), keep) in enumerate(sheets):
            ox, oy = (k % columns) * width, (k // columns) * 128
            paint = [((0, 0, width - 1, 127), (dpath, dat))] + keep
            for (x0, y0, x1, y1), (cpath, cat) in paint:
                cd = read(cpath)
                n = 256 if bpp == 8 else 16
                pal = struct.unpack_from(f"<{n}H", cd, cat)
                for y in range(y0, y1 + 1):
                    for x in range(x0, x1 + 1):
                        if bpp == 8:
                            i = data[base + y * stride + x]
                        else:
                            b = data[base + y * stride + x // 2]
                            i = b >> 4 if x & 1 else b & 15
                        c = pal[i]
                        q = ((oy + y) * W + ox + x) * 4
                        px[q:q + 4] = bytes(((c & 31) << 3, ((c >> 5) & 31) << 3, ((c >> 10) & 31) << 3, 255 if c else 0))
        raw = b"".join(b"\0" + bytes(px[y * W * 4:(y + 1) * W * 4]) for y in range(H))
        chunk = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
        (folder / f"{name}.png").write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", W, H, 8, 6, 0, 0, 0))
                                            + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))


def main() -> None:
    args = sys.argv[1:]
    folder = None
    if "--preview" in args:
        i = args.index("--preview")
        folder = Path(args[i + 1])
        del args[i:i + 2]
    pictures = plan(collect(args))
    OUT.write_text(jai(pictures), encoding="utf-8", newline="\n")
    print(f"wrote {OUT.relative_to(ROOT)}: {len(pictures)} pictures, "
          f"{sum(len(s) for *_, s in pictures)} sheets, {sum(len(k) for *_, s in pictures for _, _, k in s)} regions")
    if folder:
        preview(pictures, folder)


if __name__ == "__main__":
    main()
