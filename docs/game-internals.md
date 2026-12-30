# Game internals — Tokimeki Memorial: forever with you (PS1, SLPM-86053)

Everything here was found on the *PlayStation the Best* disc (SLPM-86053),
using `tools/extract.py`, `tools/find_text.py`, `tools/mipsdis.py` and the
emulator tools in `tools/emu/` (see [testing.md](testing.md)). Addresses are
KSEG0 RAM addresses unless noted. "File offset" means an offset inside a file
on the disc.

Each section says how a fact was established, so it can be re-checked.

---

## 1. Disc image

| | |
|---|---|
| Track 1 | MODE2/2352 data, 298,500 sectors (702,072,000 bytes) |
| Track 2 | CD-DA audio, 45,151,344 bytes, INDEX 00 at 00:00:00, INDEX 01 at 00:02:00 |
| Volume ID | `VX009J2` (system ID `PLAYSTATION`) |
| SYSTEM.CNF | `BOOT = cdrom:SLPM_86.053;1`, `TCB = 8`, `EVENT = 32`, `STACK = 801FFF00` |

Sector layout (MODE2/2352): 12 sync, 4 header (BCD MSF + mode 02), 8 subheader
(4 bytes repeated), 2048 data, 4 EDC, 276 ECC. The patcher only touches Form 1
sectors and regenerates EDC/ECC (`tokipatch/cd.py`). Our EDC/ECC code
reproduces the stored values on untouched sectors byte for byte, so it's
known correct.

**Quirk:** LBA 14515, the first sector of the `/CDROM` directory, has a mangled
subheader (`30 00 80 38 00 00 80 00`), and its directory records start at byte
0x10 instead of 0x18. The game never reads it (it uses hard-coded LBAs), but
our ISO walker does. `Track.read_data` falls back to offset 0x10 when the two
subheader copies differ.

Filesystem: ISO 9660, root holds `SYSTEM.CNF` (LBA 23), `SLPM_86.053` (LBA 24),
`KONAMIC3.STR` (LBA 400), `OPENXA.STR` (LBA 2080) and `/CDROM/` with 31
subdirectories (~1,370 files). `CDROM/DADIR/TR02.DA` points at LBA 298650,
which is the audio track (track 1 length + 150-sector pregap).
`tools/extract.py` writes a full LBA listing to `files.tsv`.

**Unused sectors** (checked 2026-11-28 by sorting `files.tsv` and reading the
original Track 1 BIN): files are packed back to back except for two gaps.
LBA **350–399** (50 sectors, right after `SLPM_86.053`, which ends at 349)
are Mode 2 **Form 2**, all zero, subheader `00 00 20 00`. LBA
**298350–298499** (150 sectors, after `XA_G/YUMI.XA`, the end of track 1)
are Form 1, all zero, subheader 0. Nothing is known to read either range.
The never-loaded `EVENT.EXN`, `GYOZI.EXN` and `O.BIN` (§3) are another 288
sectors. Moving or growing a file into any of these needs the
file-relocation support that rule 4 of AGENTS.md asks for, and Form 2
sectors would have to be rewritten as Form 1. Grown files (§12) go to the
three dead files' extents, or after the segment. **LBA 298350 onwards now holds
the extension segment** (§10, up to 20 of the 150 sectors): not a file, so
no directory record changes; the sectors stay Form 1 with their zero
subheader, only the user data is written (and EDC/ECC regenerated).

## 2. Main executable `SLPM_86.053`

| | |
|---|---|
| Header | PS-X EXE, 0x800 bytes |
| Load address | `0x80041000` (t_size `0xA2800`) |
| Entry point | `0x800420D0` |
| File offset → RAM | `RAM = offset + 0x80040800` |

It contains system/UI text (see §6), the CD loader, and the overlay loader.

## 3. Code overlays (`CDROM/EXEDIR/*.EXN`)

- 27 files, each exactly 196,608 bytes (96 sectors). They're MIPS code plus data,
  uncompressed (the first bytes are instructions).
- Loaded to **`0x80132000`** (pointer stored at `*(0x800B6D3C)`).
  `RAM = 0x80132000 + file offset`. Confirmed by a pointer table in
  `NAME_ENT.EXN` at 0x1AD28, whose pointers (`0x8014B150`…) land on strings at
  0x19150.
- Each game mode has its own overlay. `NAME_ENT.EXN` holds the new-game flow:
  memory card prompts, prologue narration and script, name/birthday entry.
  It's loaded as the title screen comes up. When its checksum failed, the game
  stuck on the white transition before the title menu appeared.

### Overlay loader (in `SLPM_86.053`)

A switch around `0x80078DC0`–`0x80078F84` picks a hard-coded LBA per mode, then:

```
a2 = LBA ; *(u8*)0x800B6D38 = 0x60 (sectors)
if (current == a2) state = 3            ; already loaded
else { *(u32*)0x800B6D40 = a2; CdRead(0x60, *(0x800B6D3C), a2); state = 1 }
```

Loader state lives at `0x800B6D34` (u8): 0 = idle, 1 = reading, 2 = read done
(set by `0x80078FE0` when the sync function `0x800460CC` returns bit 0),
3 = loaded and verified. The current LBA is at `0x800B6D40`.

`0x80079014` verifies the read with the checksum routine (§4):
on success state = 3 and it calls `0x80042458`. On failure it sets state = 0 and
LBA = 0, so the load is requested again: **an infinite reload loop**.

Hard-coded overlay LBAs (instruction address → LBA → file):

| Insn | LBA | File | | Insn | LBA | File |
|---|---|---|---|---|---|---|
| 80078dc0 | 38570 | OLH.EXN | | 80078e9c | 39434 | TEL.EXN |
| 80078dd4 | 37706 | EN_NICHI.EXN | | 80078eb0 | 37610 | ENDING.EXN |
| 80078de8 | 38282 | MASTER.EXN | | 80078ec4 | 37802 | ETC.EXN |
| 80078dfc | 38954 | RPG_BAT.EXN | | 80078ed8 | 37418 | DATE.EXN |
| 80078e10 | 37322 | BUNKA_SD.EXN | | 80078eec | 37514 | DATE2.EXN |
| 80078e24 | 39338 | TAIIKU.EXN | | 80078f00 | 38666 | OMIMAI.EXN |
| 80078e38 | 38186 | KANGEI.EXN | | 80078f14 | 37994 | GEKO.EXN |
| 80078e4c | 38858 | RENSYU.EXN | | 80078f28 | 39146 | SHUGAKU.EXN |
| 80078e60 | 37226 | BUNKASAI.EXN | | 80078f3c | 39626 | VALEN.EXN |
| 80078e74 | 37130 | BUNKAKEN.EXN | | 80078f50 | 39050 | SHOUGATU.EXN |
| 80078e88 | 38378 | NAME_ENT.EXN | | 80078f64 | 38762 | OPTION.EXN |
| | | | | 80078f74 | 39530 | TT.EXN |
| | | | | 80078f84 | 39242 | TACO.EXN |

Not in this switch: `EVENT.EXN`, `GYOZI.EXN`, `O.BIN`. Checked 2026-10-11: no
instruction in the EXE or any overlay builds their LBA (37898, 38090,
38474), no data word holds it and no code names them, so they're **never
loaded**: old copies (a gift table, date banners, the help menu header).
They're left untranslated and `tools/progress.py` skips them. Their
extents are where grown files go (§12).

**Consequence:** files can't be moved or resized without patching these
constants (and any other LBA tables for data files) as well as the ISO 9660
directory.

## 4. CD read and file checksum

| Address | Function |
|---|---|
| `0x80046318` | `read(a0 = sector count, a1 = RAM buffer, a2 = LBA)`, used for every file load seen so far |
| `0x800460CC` | returns the read status byte at `0x8012512A` |
| `0x8004636C` | `checksum_ok(a0 = sector count, a1 = buffer)` |

`checksum_ok` sums every byte of the first `count*2048 - 4` bytes into a
16-bit total, then compares it with the **big-endian u16** at
`buffer + count*2048 - 4`. The two bytes after it are always `12 10`.

So a file's last 4 bytes are `[sum16 hi][sum16 lo][0x12][0x10]`, where the sum
covers everything before them. This holds for every file whose size is a
whole number of sectors. All files with a valid trailer were.

Files with a valid trailer, by directory (from a scan of the extracted disc):
all 27 `EXEDIR` overlays, all 45 `SERIFU` dialogue files, 45/46 `BUNKA`,
all 164 `BUSTUP`, 76/78 `EVENT`, 12/12 `SPEAKTST`, most of `TACO`, `TAIIKU`,
`TARA_OBJ`, `FUKUTEST` (incl. `TITLE.NBN`), `END_OBJ`, `PROLODIR`, `*_SD`,
`MASTER`, `LASTPHOT`, `STAFF2`. None in `BS` (MDEC stills), `VAB_SE`, `VAB_SEQ`.

Only the overlay loader's call to the check has been confirmed. Assume
every file with a trailer is checked: the patcher fixes any trailer that
was valid in the original (`patcher.has_checksum`).

**`read` itself also checks the marker (2026-11-28).** `read` queues a
ReadN command in the CD task's 48-entry ring (`0x80125130`, 24 bytes an
entry; tail `0x80125128`, head `0x80125129`; the entry holds the LBA and
`buffer | count << 24`) and sets `0x800B3D60 = 1`. When `CdReadSync`
(`0x80087E4C`) reports the read done, the task (`0x80045D6C`-`0x80045D98`)
reads the buffer's last word (pointer at `0x801255BC`) and accepts the read
only if its upper half is `0x1012`, i.e. the data ends in `12 10`. Then it
advances the ring and sets bit 0 of the status `0x8012512A`. Otherwise it
clears the status, counts a failure (`0x800B3D64`; every fourth one also
sends CdlInit), and reads again: **forever**, if the sectors simply don't
end in `12 10`. Found when the first extension segment had no trailer: its
data arrived, but the loader waited on a white screen (§10). Anything read
with `read` must end in a trailer, checksum or not.

## 5. Boot sequence

From `tools/emu/trace_reads.py` (breakpoint on `0x80046318`), unpatched game:

| Order | File | Sectors | Buffer |
|---|---|---|---|
| 1 | `FUKUTEST/MAINROM.NBN` | 53 | 0x80180000 |
| 2 | `TMD/DUM.TMD` | 1 | 0x801F0000 |
| 3 | `FUKUTEST/TITLE.NBN` (title logo, menu, CLUTs) | 214 | 0x80180000 |
| 4 | `EXEDIR/NAME_ENT.EXN` | 96 | 0x80132000 |
| 5+ | `FUKUTEST/O_31_*.NBN` (opening/prologue images) | 33–65 | 0x80180000 / 0x801B0000 |

The opening movie plays from `OPENXA.STR`. Pressing Start skips to a white
fade, then the title. Left idle, the title returns to the attract loop
within roughly 10 seconds (not measured exactly).

**Controls follow the Japanese convention: ○ (Circle) confirms, × (Cross)
cancels/goes back.** This applies on the title menu and elsewhere. In the test
harness, ○ is the `C` key and × is the `X` key. (Confirmed by the user playing
the game.)

## 6. Text

- **Encoding:** plain Shift-JIS (JIS X 0208 double-byte), uncompressed,
  NUL-terminated.
- **In the EXE and overlays:** C string literals, 4-byte aligned, padded with NULs,
  reached through pointer tables (e.g. `NAME_ENT.EXN` 0x1AD28).
  An in-place replacement may use the original's bytes + NUL + padding to the
  next 4-byte boundary.
- **In dialogue** (`SERIFU/*.BIN`, the prologue in `NAME_ENT.EXN` 0x1B1D0–, and
  probably `BUNKA/`, `SPEAKTST/`, `EVENT/`): NUL-terminated strings with
  1-byte ASCII control codes mixed in (`0x20` = line break, `P` = player's
  name, ...), reached through tables of absolute RAM pointers. There is no
  separate bytecode for the text itself. `find_text.py` shows these as capacity
  `-` because the control bytes break its runs; use `tools/dump_dialogue.py`.
  Full details in §6e.
- **Where things are:**

| Location | Content |
|---|---|
| `SLPM_86.053` 0x6EB40–0x76000 | system/UI: memory card, save/load, options screen, calendar, places, weekday/holiday command prompts, club names |
| `EXEDIR/NAME_ENT.EXN` 0x19150– | kana tables for name entry, memory-card/album prompts, prologue narration, name-entry questions (0x1ACE4 surname, 0x1AD04 name, 0x1AD10 nickname), default nicknames, prologue script |
| `EXEDIR/OPTION.EXN` 0xA880–0xA8EF | Options page items (title ▸ OPTIONS), one string per item |
| `SLPM_86.053` 0x6FA08–0x70290 | in-game system settings screen: item list, choices, help lines and confirmation messages (`translation/system_settings.json`, included in normal builds). The user reports all submenus translated; main list and Text Speed choices/help are screenshot-verified. Individual confirmation/conditional-path coverage is not itemized (§6i). **Not** used by the title Options sub-screens. |
| `EXEDIR/*.EXN` | per-mode UI text |
| `SERIFU/`, `BUNKA/`, `SPEAKTST/`, `EVENT/` | dialogue (thousands of lines) |

- The title menu text is **not** text. It's graphics (§7).
- **Strings aren't always referenced by data pointers.** No 32-bit pointer to
  the `OPTION.EXN` items exists, so the code builds their addresses in
  instructions. Relocating such strings means patching code, not a table.

### 6c. Options page sub-screens (title ▸ OPTIONS ▸ item)

`OPTION.EXN` runs the page and loads `FUKUTEST/OPTION.NBN` (61 sectors →
0x801B0000, checksum trailer) for its graphics. The sub-screens split into
**text** (drawn with the game font via `add_text`, translatable now) and
**graphics** (pre-drawn glyph cells, not yet translatable):

| Item | Contents | Source | Status |
|---|---|---|---|
| Text Speed | 遅い / 普通 / 速い | **graphics** (OPTION.NBN frames) | English (Slow / Norm / Fast) |
| Icon Mode | ＴＹＰＥ‐Ａ / ＴＹＰＥ‐Ｂ / フリー + icon preview | **graphics** | English (Free; Init/Edit) |
| Mouse | (disabled without a PlayStation Mouse) | ? | not reachable in DuckStation testing; the native port has a PlayStation Mouse (below, "The PlayStation Mouse"), but the sub-screen isn't looked at yet |
| Menu Mode | 4 choices + 3-line description box | text: `OPTION.EXN` 0xB30C– (choices), 0xA8F0–0xAA6B (descriptions, 3 lines per choice) | English, verified |
| Cursor Speed | 超遅い / 遅い / 普通 / 速い / 超速い | **graphics** | English (V.Slow … V.Fast) |
| Voice Mode | ＯＮ / ＯＦＦ / ×ボタンでカット | **graphics** | English (Skip X) |
| Extras | フリートーク / エンディング (`OPTION.EXN` 0xAA6C/0xAA7C) | text | translated, box is empty until unlocked |

- `OPTION.EXN` 0xAC10–0xAFFF holds a debug menu's strings (XA/VAB/SEQ test
  calls, "設定メニュー１…Ｆ"). It's not reachable normally and isn't translated.
- **The OPTION.NBN glyph sheet:** 8bpp, 128 px wide rows, 16×16 cells, 8 per
  row, starting at file offset **0xC000** (row 0 = the yellow highlight bar).
  It's a *deduplicated* character set (Y T P E A B ビ O / 左 右 初 期 状 態 N F / …)
  covering every character used by the graphical labels, apparently
  pre-rendered from the game font with outline + gradient. Labels are drawn
  as one 16×16 sprite per character, 14 px apart, twice (shadow at +1,+1 with
  CLUT 0x7E10, text with 0x7E11; the highlighted item uses 0x7E50/0x7E51).
- **The labels are sprite frames in OPTION.NBN** (found 2026-10-11 by
  reading the live sprite objects, stride 0x44 from `0x80120650`: offset
  0x0C points at a frame table, 0x18 holds the frame number). The table is
  at file `0x132D8` (RAM `0x801C32D8`), 130 frames of `s16 parts, x, y, 0`
  + 14-byte parts `x, y, cell, attr, 0, w, h`, the same layout as the EXE's
  frames (§7). `cell` counts 8×8 tiles of a 128 px wide 8bpp strip: rows
  0–127 are file `0x0000`–`0x3FFF`, rows 128–255 file `0xC000`–`0xFFFF`.
  Label frames come in pairs (attr 0x2000 normal, 0x2100 highlighted): 11/12
  超遅い, 13 遅い, 15 普通, 17 速い, 19 超速い, 21/23 TYPE-A/B, 25 フリー,
  27–39 the Mouse sub-screen, 41 初期状態, 43 変更, 45/47 ON/OFF, 49 ×ボタン
  でカット, 51–61 and 117 the graphic Extras entries, 63–115 and 122–129
  Extras name lists.
- **Translated** (`translation/option_labels.json`, generated by
  `tools/make_option_labels.py`): the Text Speed, Cursor Speed, Icon Mode
  and Voice Mode words, drawn with the pair font in the sheet's style
  (index 0x37→0x31 by row, shadow 0xE2) into the tiles of the replaced glyphs
  and blank tiles, each frame's parts rewritten; V.Slow/V.Fast share the
  Slow/Fast strips as 超遅い shares 遅い. **Don't reuse glyph cells no frame
  references:** the Icon Mode screen draws cell 36 from code, under the
  フリー label; overwriting it put a stray line there. Runs must start on
  even tile rows (two 16 px runs mustn't share a tile row). The strip has
  only ~1 tile column left, so the Mouse sub-screen and the graphic Extras
  entries stay Japanese.

#### The PlayStation Mouse (found 2026-12-02, for the native port)

The game reads a PlayStation Mouse as well as a pad, in the **first
port**, and switches between them by itself whenever the port's type
changes (read from `extracted/exe_all.asm`; used by the native port,
docs/native-port.md "Saved settings, remapping, fullscreen and the mouse").
All in `SLPM_86.053`:

- `0x80042C30` calls InitPad (`0x800AF1B0`, B0:12) with two 8-byte
  buffers: port 1 at `0x800E8BF0`, port 2 at `0x800E8C30`; then StartPad
  and ChangeClearPad(0).
- `0x80042AC8`, once a frame: port 1's status byte (`+0`) and type
  (`+1`). Type `0x1X` (a mouse, `0x12`) makes `0x800E71F4` 0; any other
  connected type 1; a bad status 0xFF. When `0x800E71F4` changes, it calls
  InitPad again (`0x80042C30`), clears the pointer and the button words
  (`0x80042C74`), and for a mouse sets up the pointer's library
  (`0x80042BD4`: `0x800597A0` with both buffers, a 3/4 scale, centre
  160,120, a 320x240 range; all game code, no hardware).
- `0x80042CB0`, the mouse's frame: X and Y movement are the signed bytes at
  `+4`/`+5`, times the mouse speed `0x800E71EF` (u8, 3 at first: the
  Options page's Mouse sub-screen), divided by 3, added to the pointer
  `0x800E71FA`/`0x800E71FC` (s16, around the screen's middle, clamped to
  -150..140 and -100..100) and copied to `0x8011ECF6`/`0x8011ECFA`. The
  menus draw the hand there (its fingertip at 160+x, 120+y) and hit-test
  it; a left click on the main screen's Study icon chose it.
- Buttons: `+3`, active low, `0x08` left and `0x04` right. They become
  the pad's ○ (`0x20` of the low byte) and × (`0x40`), swapped when
  `0x800E71F5` is set; `0x800E71F0` turns on a double-click timer
  (`0x800E71F1`–`F3`; 0 in the states seen). The game's button words:
  `0x800E7200` held, `0x7204` the frame before, `0x7208` pressed this
  frame, `0x720C` released; `0x800E71F8` the mouse's buttons the frame
  before. `0x80043010` reads the held buttons for the mouse or the pad.
- Port 2: a digital pad there (type `0x4X`) adds its buttons above the
  first port's, in the word's upper half.
- **The Yes/No prompts' button labels**: `0x8006CA9C` (Yes) and
  `0x8006CAE0` (No) return the label drawn on the prompt lines' icon cell
  (`0x8005C238` etc.): with a pad (`0x800E71F4` ≠ 0) ○ `0x800B6724` and ×
  `0x800B6728`; with the mouse the button, 右 `0x800B672C` or 左
  `0x800B6730` (file `0x75F2C`/`0x75F30`; Yes is the left one unless
  `0x800E71F5` swaps them). ETC.EXN has its own pair of functions
  (`0x80140F50`, `0x80140F94`) and labels (file `0x1E128` 右, `0x1E12C`
  左). They are only drawn: now R and L (`translation/common.json`,
  `etc_words.json`). The label is picked when the prompt is drawn, so it
  stays as it was if the port changes while it's open.

### 6d. New game: album screen and name entry (`NAME_ENT.EXN`)

After GAME START, about 15 s pass, then the **album (save slot) screen**:
- **Message box: text.** `NAME_ENT.EXN` 0x197B4–0x1A14B, ~88 strings
  (memory-card checks, create/copy/erase/restart album, system-file prompts).
  - Lines starting with a full-width space leave room for an icon (○ before
    ボタン…) or for indentation.
  - `番アルバム…` lines follow an album number that the game draws in front.
- **Yes/No.** The no-save prompt uses `NAME_ENT.EXN` 0x19A0C (○ at cell 5,
  × at cell 11). Other prompts use the shared lines in `SLPM_86.053` 0x73470 /
  0x73488 (`　はい……　　ボタン`; ○/× drawn at cell 6).
- **Graphics: `FUKUTEST/FILESEL.NBN`** (loaded to 0x80180000, 8bpp,
  uploaded in 128×128 px blocks; found 2026-10-11 by logging the upload
  routine 0x8004435C): the panel is file `0x24000`/`0x28000`/`0x2C000` (VRAM
  x 640/704/768, y 0) over `0x30000`/`0x34000`/`0x38000` (y 128): buttons
  コピー/ニュー/クリア/ロード (fill 0xA6, outline 0x3A on a gradient), システム
  (ink 0xDB, shadow 0x86), 年 月 日, 名前, あだ名, 所属部, クリア人数, 人 (ink 2
  on row-striped backgrounds). The sprite strip is `0x1A000`/`0x3C000`/
  `0x1E000`/`0x40550` (VRAM x 320–512): the highlighted buttons (fill 0xB1,
  outline 0xB2), the parameter page's stat names, the girls' ratings page's
  13 surnames, パラメータ/女の子の評価/クリア回数 titles (ink 0xDB) and the
  有/無 system-file badges (ink 0xE3). The slot number's 番 is text
  (`NAME_ENT.EXN` 0x19660/0x19664). Translated in `album_screen.json`
  (`tools/redraw_labels.py`, which redraws a label in place: erase its ink to
  the row background, draw the pair font in the same ink) and `album.json`.
  `SLPM_86.053` 0x70790–0x70853 holds similar labels (名前…, あだ名…), but
  changing them does not affect this screen.
- **Navigation:** the default Mouse-like menu mode moves the hand freely with
  the D-pad. To pick album 1 from the "Which album" prompt, hold ←, ↑, then
  nudge ↓/→ (see testing.md for exact timings).

Then **name entry**:
- **Questions: text.** `NAME_ENT.EXN` 0x1ACE4 / 0x1AD04 / 0x1AD10, then
  birthday/blood type 0x194C0, 0x19510, 0x19534, 0x1955C.
- **Graphics:** the side buttons かな/カナ/記号/漢字/終了 and every pink/white
  label word are 4bpp cells in `NAME_ENT/NAME_ENT.NBN`. The label strip is
  128 px wide (64-byte rows) from file **`0x200`** (the first 0x200 bytes
  are not pixels; an earlier note that a probe on 名 "changed nothing" most
  likely missed this offset). The file loads at `0x80190000`; the frame
  table is at file `0x1AF58` (registered once, `0x80138F00`, nothing else in
  the overlay touches it), same frame/part layout as OPTION.NBN (§6c), `cell`
  = 8×8 tile of the strip, 16 per row. Frames (found 2026-10-25 by parsing
  the table and comparing with screenshots):
  - **1** name page: 名前 (part 15, cell 166) + ':' (cell 13), あだ名 (17,
    cell 162) + ':'.
  - **2** birthday page: header 誕生日: 月 日 血液型: 型 (parts 19–25, 月 日
    型 in blue, attr 0x5090), row labels 誕生 + 月 / 誕生日 / 血液型 (26–29),
    the month list 1月…12月 (30–56, digits cells 128–142, 160, 10–12 from
    8 px cells 44/14/45) and A型 B型 AB型 O型 (57–64). The day list 1–31 and
    all the selected values are drawn by code (values in the font).
  - **3** the player's "Is this OK?" summary: 名前 あだ名 誕生日 血液型
    (24–27), はい / い + いえ (28–30), 月 日 型 after the values (31–33).
    The green box under the selected answer is drawn separately; the words
    stay frame parts.
  - **15** Shiori's summary: as 3 without the nickname row (20–28).
  - Cells: 9 あ だ 名 前 月 AB O at 160–174, 誕 生 日 血 液 型 A B at 192–206,
    は い え at 224–228 (16×16 each), ink 9 with a shadow 10 down-right.
    Tiles 230–239/246–255 (an X pattern) and the keypad digits right of the
    buttons (tile rows 4–7, cols 12–14) are used by no frame; left alone as
    possibly code-drawn.
  - **Translated** in `name_entry_labels.json` by `tools/make_name_labels.py`:
    the glyph tiles only these labels use (28 tile columns) hold Name,
    Nickname, Birthday, Blood type, Yes, No and "/"; parts are rewritten in
    place, count and order kept, dropped parts drawing one transparent texel
    (8×1 from tile 13's empty top row). No room for "Month"/"Day": the
    birthday page's month row is labelled "Birthday" and the day row has none.
- **Kana grid:** strings at 0x19150– (rows like あいうえお) plus conversion
  tables (0x192D8–). These are the characters the player can type on the
  かな/カナ pages.
- **ABC** reuses the original 記号 page. Tracing the draw and pick paths in
  `NAME_ENT.EXN` and checking native RAM showed both use the same table.
  The load at `0x80132300` reads `CDROM/FUKUTEST/NAME_KAN.NBN` (LBA 40383,
  six sectors) at `0x801E0000`. The count at file `0x4C` is 453. The pointer
  at `0x8014CE68` leads to the relocated pointer array at `0x801E2B2C`.
  Entry 38 (+0x98) points to `0x801E2548`. Drawing at `0x80133684` skips
  32 bytes per scrolled row and displays six rows of 16. Selection at
  `0x801347B0` uses the same row offset plus the picked row and column.
  `name_entry.json` permutes the first 170 two-byte codes at file `0x2548`,
  moving the original digits (108–117), capitals (118–143), lowercase
  (144–169) and !? into the first four rows. The other symbols retain
  their relative order. The byte sum, pointers and trailer stay intact.
  - Page `0x8014CCC8` indexes Hira, Kata, ABC, Kanji, Done (0–4).
    ABC and Kanji share the scroll row at `0x8014CCAC`. Family name
    (overlay offset `0x33A4`) sets page 2 and calls `0x80133510`.
    Given name and nickname (`0x3AAC`, `0x3E6C`) branch to their existing
    page 2 handlers at `0x80135B28` and `0x80135EE8`. All three clear
    scroll, as do explicit ABC clicks (`0x39C8`, `0x3D88`, `0x414C`).

  Fields hold 3 (family) + 3 (given) + 5 (nickname) characters. A typed
  letter is a full-width character (2 bytes, drawn with the font's own wide
  Latin glyph). × moves the input cursor back a slot.
  - The kana pages keep the hidden cheat names reachable.
  - Longer or narrower names would need the ASCII/narrow-letter renderer
    change (open question 2).
- **Data, not UI:** the default names 藤崎/詩織 (0x1956C/0x19574) and the
  cheat-name list (0x19590–).
- **Keep the 16 px advance** set at `0x801321B4` (delay slot at file
  `0x1B8`, LBA 38378). Disassembling NAME_ENT and checking cursor positions
  in PCSX ReARMed RAM (2026-12-30) showed why the old 14 px override made
  the rightmost letters select the wrong character. The picker reads the
  hand's signed x/y at `0x8011ECF6` / `0x8011ECFA` relative to (160,120).
  At `0x80133DDC` and `0x80133DF0` it shifts (x + 120) and (y + 48)
  right by four. The column and row land at `0x8014CCC0` / `0x8014CCC4`.
  The grid thus starts at screen (40,72) with 16×16 cells. Kana restarts
  every six columns (draw calls from `0x80133124`). ABC draws 16 glyphs
  per row from x = −120 (`0x80133824` onwards). Column 15 starts at
  screen x = 280. With 14 px spacing it appeared at 250, in column 13.
  The side buttons use separate rectangles (`0x80133E54`, y table at
  `0x8014CCD0`). Their hovered index is at `0x8014CCCC`.
- The creation form holds the family, given and nickname strings at
  `0x8014CC74`, `0x8014CC7C` and `0x8014CC84`. RAM comparisons after
  each confirmation showed zero-based month, day and blood type as three
  words at `0x8014CC90` for the player and `0x8014CC9C` for Shiori.

### 6e. Dialogue

Found by dumping the prologue strings, disassembling the EXE code that compares
bytes against them, and stepping through the prologue in the emulator
(testing.md, "Reaching the prologue"). Everything here was checked on screen
with English text unless marked otherwise.

**String format.** NUL-terminated. A byte that is one of the control codes
below takes 1 byte; anything else is a 2-byte Shift-JIS character (the
renderer doesn't check lead-byte ranges, it just skips 2). The patcher writes
these as `\n` and `{X}` in translation files (`tokipatch/script.py`).

| Byte | Meaning |
|---|---|
| `0x20` | end of display line |
| `q` (0x71) | end of a choice option (also ends the line) |
| `P` | player's full name, family + given with no space (on screen: "My name's みみ.") |
| `G` | the girl's name with its honorific (RAM **0x800FCCA0** in the patched game, 24 bytes; 0x800CA190 in the original, 12 bytes). Written only by `0x80051438(buf, girl)` (girl 0: the fixed 詩織 `0x800AFB7C`; 10: table entry 15 優美 + ちゃん `0x800AFB84`; 12: 伊集院, no suffix; others: the short-name table `0x800B35F4` + さん `0x800AFB8C`), called from set_girl `0x80084838` and SHUGAKU `0x801397F8`, and by literal strcpy's in GEKO (`0x80141488`: 館林さん, Miharu) and SHOUGATU (`0x8013DFA8`: 伊集院). In English (2026-11-29) the family name + "-san" as in the Japanese: Shiori, Kisaragi-san, ..., Yumi-chan, Ijuin; at most "Tatebayashi-san" (16 cells, 85 px): `TOKEN_CELLS["G"]` = 16, `TOKEN_TEXT["G"]` (was 10 while the table held bare given names). The buffer was moved because it no longer fit ("Speaker-label source" below, §10) |
| `p`, `m` | RAM 0x800CA16C / 0x800CA174 (likely family / given name; unverified) |
| `F` | `sprintf("%s%s", p-buffer, 0x800CA174)` (unverified) |
| `Y` | the fixed string 好雄 (Yoshio) at 0x800B2240; a parallel expansion path uses 0x800B2250 |
| `S`, `O`, `W`, `A`, `M` | RAM 0x800CA23C / 0x800CA248 / 0x800CA250 / 0x800CA25C / 0x800CA280 (place, item, ...? unverified) |

Unpatched dynamic names are inserted as full-width Shift-JIS, 14 px per
character. Fixed names and name-table entries translated with `pairs` retain
their pair encoding when the renderer inserts them.

**Renderer:** `0x80081190` (EXE), called with (x, y, attr, string, ...). It
copies the string to a 512-byte stack buffer, splits it at `0x20`/`q`, copies
each line into a 64-byte buffer (`strncpy`, so a line must stay under 64 bytes
after name expansion), expands the name codes, and draws each line with
`add_text` (§6a) at 16 px line spacing. So dialogue uses the same font, glyph
cache and 14 px advance as the UI, and **letter-pair English works unchanged**.
- The speaker label and an opening bracket are drawn by the game before the
  first line: `「` for other characters, `『` for the player, `（` for the
  player's thoughts. In the prologue, thought strings end with `）` but never
  start with `（`; in English, end them with `)` only. In `EVENT_FU.BIN`
  the game draws **both** brackets: its thought strings contain neither, and
  an English `)` showed up doubled on screen (§6j). The patcher therefore
  requires the English to end with `)` exactly when the original ends with
  `）`.
- **Speaker-label source** (corrected 2026-11-29; the earlier note had the
  label and `{G}` as one string). set_girl `0x800847B8(girl)` fills five
  buffers in a row: `strcpy(0x800CA16C, family)` and `(0x800CA174, given)`
  (`{p}`/`{m}`), `0x80051508(0x800CA17C, girl)` (`{P}`, 12 bytes),
  `strcpy(0x800CA188, table[girl])`, **the speaker label**: the bare
  short-name table entry, 8 bytes in the original, and
  `0x80051438(0x800CA190, girl)`, `{G}`. speak `0x8007EF48` draws the label
  with `sprintf(sp+0x68, "%s ", 0x800CA188)` (formats `0x800B2110`–`0x800B2150`,
  `0x800B2218`) at x = −0x68 − 4·strlen, then 「 at −0x56 and the text at
  −0x48, proportionally (§6f). So the Japanese label is the bare family name
  (如月, 朝日奈, 早乙女 for Yumi, 藤崎 for Shiori) and `{G}` the family name +
  さん; the two share only the table. Overlays write their own labels into
  `0x800CA188` (30 sites: Yuko's 女の子, SHUGAKU's 外国人, GEKO's 館林 for
  Miharu, ...). Found statically: the `jal`s to both functions (EXE
  `0x80051178`, `0x80061584`, `0x800757F0`, `0x80076D24`, set_girl, SHUGAKU,
  TEL ×5 for `0x80051438`), every `lui`/low-half pair building the two
  buffers, and the code around each.
- **Family names in English (2026-11-29, the user's decision).**
  `character_names.json` puts the family names in the table (Fujisaki,
  Kisaragi, Himoo, Katagiri, Nijino, Koshiki, Kiyokawa, Kagami, Asahina,
  Mikihara, Saotome, Tatebayashi, Ijuin, Yoshio, Sotoi, Yumi; the
  pooled strings overflow, "Tatebayashi" goes to the bank), the suffixes
  "-san"/"-chan", and "Fujisaki" in the four special Shiori label literals
  (each moved to the bank by CodeBank: their slots are 8 bytes, every
  reference is a strlen or an add_text). Neither buffer had room: the label
  fits 6 letters (8 bytes, "Tatebayashi#" needs 13) and `{G}` a 6-letter
  name + "-san" (12 bytes, then the banner buffer `0x800CA19C`;
  "Kisaragi-san" needs 13, "Tatebayashi#-san" 17). So `{G}` moved to
  `0x800FCCA0` (§10) and the label owns `0x800CA188`–`0x800CA19B` (20
  bytes). The move rewrites every pair that builds `0x800CA190` (13: EXE
  `0x800816C8/D0`, `0x800816D8/DC`, `0x8008172C/34`, `0x80081744/50`,
  `0x80082000/08`, `0x80082010/1C` (an indexed `lbu` after `addu`, which
  coderefs can't attribute), `0x80082028/2C`, `0x80082068/70`,
  `0x80082080/8C`, `0x8008482C/38`; GEKO `0x80141478/88`; SHOUGATU
  `0x8013DF98/A8`; SHUGAKU `0x801397F0/F8`) as `bytes` patches;
  `tests/test_name_buffer.py` rescans the EXE and every loaded overlay for
  any instruction with a low half in `0x800CA190`–`0x800CA19B` under a
  `lui 0x800D` (directly or through an `addu`) and fails unless the patch
  list is exactly those, and checks that no data word points into either
  buffer. Room checked for the longer strings: speak's `sp+0x68` label
  buffer is 12 bytes (`sp+0x74` follows, a scratch label only the code-07
  branch uses), so "Tatebayashi# " spills 2 bytes into it, harmless; the
  builder's stack callers have 16–32 bytes (`0x80061584` loops girls 0–10,
  13 bytes at most); GEKO's 館林/館林さん literals moved to the bank with
  `copy_limit` 20/24. On screen (`.emu/names/`, testing.md "Names as in
  Japanese"): labels Fujisaki, Kisaragi, Kiyokawa, Saotome, Himoo,
  Tatebayashi (it starts at x −152, over the box's left frame: 63 px in the
  46 px between the frame and 「; accepted for now), `{G}` "Kiyokawa-san",
  "Himoo-san", "Shiori", and "Tatebayashi-san" in RAM after GEKO's strcpy.
- **The label's x, right-aligned (2026-12-06, `tokipatch/labels.py`).**
  speak's formula x = −0x68 − 4·strlen suits Japanese (7 px a byte) but
  not English (about 5 px a letter; strlen counts the `#` pad of an odd
  name): every 8-byte name ("Fujisaki", "Kiyokawa", "Asahina#") started at
  −136, its first letter on the box's left frame (the green starts at about
  −131; the user's screenshot, 2026-12-06), with 9–15 px before 「.
  No linear formula fits both: SHUGAKU copies the player's Japanese name
  (ま) into the same buffer (trace `trip_okinawa`, return address
  `0x800801B8`). Ten sites draw a girl's label this way (found with
  capstone: every `addiu rX, zero, -0x68` in speak whose strlen reads
  `0x800CA188` or a special literal): six read the strlen saved at
  `sp+0x286` after sprintf'ing the label to `sp+0x68` (`0x8007FBA8`,
  `0x8007FC68`, `0x8007FE6C`, `0x800800C4`, `0x80080184`, `0x8008105C`),
  four call strlen on a literal (Shiori `0x800807C0`, `0x80080864`; Yoshio
  `0x80080A94`, `0x80080B38`). Each now calls `label_x` (region B, §6f):
  it adds up each letter's advance (ink + 1, a space 3, `#` 0, from a
  table in the segment) and 14 px for a Japanese code, and returns the x
  that ends the ink at −85, 5 px before 「's ink (columns 6–9 of its cell
  at −0x56). "Fujisaki" now starts at −126, "Kiyokawa" at −130, "Ijuin"
  at −108, ま at −98; "Tatebayashi" (63 px) still starts at −148, on the
  frame. Nothing branches into the replaced instructions, and no register
  label_x writes is read before it's written again up to the add_text
  call. The player's own label (`0x800CA16C`, formats `0x800B20E0`–`0x2100`,
  `0x21F0`) keeps the old formula. `tools/check_renderer.py` runs label_x
  against `labels.label_x` and checks every family name ends at −85.
- **Other readers of the short-name table** (`lw` from `0x800B35F4`
  indexed, or a fixed entry): TEL (~120 sites, almost all `label_c`
  `0x80050DFC`, the second renderer's speaker label; Yoshio's lookup
  "Fujisaki, Fujisaki...hmm." builds entry + ", " + entry + "...hmm." into a
  44-byte stack buffer, 35 bytes at most), NAME_ENT (`label_c`, the
  prologue's labels), BUNKAKEN/BUNKASAI (the PC fortune, §6ab), RPG_BAT
  (strcat into its 40-byte message buffer `0x8015E878`: player + ": " +
  partner + " covered", 24 bytes; and the partner's name at (0x11, 0x4B)),
  EXE `0x80051C74` (a girl grid, 64 px columns), `0x800602C4` (add_text at
  positions from two tables) and `0x80084930` (Yoshio's girl list: strcpy
  into an 8-byte stack buffer at `sp+0x64`; an 8-letter name's NUL lands on
  `sp+0x6C`, which the loop stores after the draw; "Tatebayashi" isn't in
  its girls 0–10). `label_c` centred 2/4/6-byte Japanese labels on x −107
  and put anything else at −0x80, monospaced, so "Fujisaki" ran into the
  bracket ("Fujisak「i"): `character_names.json` rewrites it (2 and 4 bytes
  as before, up to 8 at −0x80, longer at −0x58 − 5·len) and the hook now
  treats its `add_text` as dialogue (§6f), so these labels are
  proportional. Seen: the phone ("Fujisaki 「Hello, Fujisaki here.", Yoshio's
  labels, the girl list, the lookup line), the prologue's Ijuin / Fujisaki /
  Yoshio labels, the PC fortune. Not seen: RPG_BAT's "covered" line and its
  partner name, the grid at `0x80051C74`, the screen of `0x800602C4`.
- **Name tables:** the adjacent full-name strings occupy file offsets
  `0x72C80`–`0x72D37` (Shiori's at `0x72C80`), with their 16-entry pointer table
  beginning at `0x72D38`.
  The 16 short speaker names occupy `0x72D78`–`0x72DF3`, followed immediately
  by their pointer table at `0x72DF4` (`0x800B35F4` in RAM). Both string areas
  are pooled and repointed by the dialogue patcher. The English full-name pool
  uses all 184 available bytes (with Shiori's "S. Fujisaki", §6m), so several given names have to be initials;
  the family names need more than the short-name pool's 124 bytes, so the
  patcher moves "Tatebayashi" to the bank (2026-11-29).
- Four special Shiori literals and four special Yoshio literals live at file
  offsets `0x71980`–`0x719DC` (RAM `0x800B2180`–`0x800B21DC`) and bypass the
  normal short-name table. The fixed `{Y}` expansions are at file offsets
  `0x71A40` and `0x71A50` (RAM `0x800B2240`/`0x800B2250`). These all need to be
  translated along with the two name tables for names to be consistent across
  normal dialogue and special paths.
- Lines that start with `（` are outdented by 14 px.
- A first pass (0x800812D4) sets `*(u32*)0x80122D1C = 0` unless every
  character is one of `…‥「。、`. Purpose unknown (silent lines?). English
  never matches, like normal Japanese text. Keep pure-punctuation lines in
  Japanese punctuation to be safe.
- String helpers it uses are BIOS A-functions (`0x800AE0F0` strcpy,
  `0x800AE090` strncpy, `0x800AE0E0` strlen), all byte-wise, so **strings need
  no alignment**.

**Text box:** shows **3 lines**. Strings with 4 or 5 lines (both occur) scroll
up one line at a time as the typewriter reaches them. Width: measured ≈29
letters after the speaker label, so the patcher limits a line to **28 cells**
(1 per letter, 2 per full-width character; `script.MAX_CELLS`).
"Hey, she just looked at you!" (28) reaches the right edge.

**Typewriter** (EXE, used by the prologue; probably by all dialogue):
`0x800B3F60` text-list entry count, `0x3F62` total glyphs, `0x3F64` first
dialogue entry, `0x3F66` speed, `0x3F68` glyphs revealed. `0x8004EC24` reveals
one glyph every speed+1 frames and returns 1 when all are shown;
`0x8004ECF0` returns the text-list entry (display line) currently being typed.

**Scene scripts time events to display lines.** The prologue is hand-written
code in `NAME_ENT.EXN`: step machines indexed by `0x800E738D`, each step
calling *start line* `0x80144B44` (line index in `*(u8*)0x8014D180`) and
*run line* `0x80144C8C` every frame. Rei's step (0x80148380) waits until
`0x8004ECF0() == 0x800E71E1 + 3`, i.e. until his **4th** display line starts,
then plays his entrance. With a 3-line translation it waited forever (a clean
hang with no error, the box just stays up). So the prologue's strings keep
the original's display lines (`tokipatch/timing.py`); the scan below shows
this is one of only two such places, and other strings have a free line
count (AGENTS.md rule 10).

**Who asks for the typed line (static scan, 2026-11-28).** `0x8004ECF0` has
exactly 15 `jal` call sites in the EXE and all overlays, and no data word
holds its address. Nothing outside the EXE's own text functions reads the
typewriter state `0x800B3F60`–`0x800B3F6A` (scan for `lui 0x800b` + a
load/store with that offset). The call sites:

| Where | Function | What it does with the line |
|---|---|---|
| EXE `0x80051DC4`, `0x80051E04`, `0x80051F5C` | `0x80051DBC` | the box's run-line: compares the line with `*(u8*)0x800E71E1` + 2 / + 3 and scrolls (`0x800E71E1` += 1, `0x8004E93C`) |
| EXE `0x80052164`, `0x800521A4`, `0x8005235C` | `0x8005215C` | a second run-line of the same shape |
| EXE `0x8007EE10` | `0x8007EDF8` | gets the line's text entry and the next one (`0x8004E970`) and reads their position: the page icon |
| ENDING `0x80132F30`, `0x8013B53C`, `0x8013B64C` | `0x80132F18`, `0x8013B52C`–, `0x8013B640` | the same entry lookups (`0x8004E970`), ENDING's own page icon |
| NAME_ENT `0x80144C94`, `0x80144CD4`, `0x80144E2C` | run line `0x80144C8C` | the prologue's copy of the run-line |
| NAME_ENT `0x80148380` | Rei's step | waits for line `0x800E71E1` + 3 (above) |
| SHOUGATU `0x80141AF4` | `0x80141AE8` | counts `0x800E7384` up only once line ≥ 2 is typing (the voice auto-advance counter, above); not traced further |

So scene code times something to a line in two places (Rei, and possibly
SHOUGATU's counter); the other sites are the text box's own scrolling and
page icon, which work for any line count. The relaxed line rule
(`tokipatch/timing.py`) rests on this. Line indices count **entries**, and the speaker label and
bracket are entries of their own, so SHOUGATU's "line ≥ 2" at `0x80141AE8`
(a step function listed at `0x80146874`) most likely means "the first text
line has started". At the Christmas party (played by SHOUGATU.EXN) English
strings cut to a single line played normally (testing.md, "Reflowed English
strings"), which fits that reading.

**Who else touches entries by index** (callers of `0x8004E970` / `0x8004E93C`,
2026-11-28): the EXE's run-line and page-icon code above; NAME_ENT, OPTION
and RPG_BAT menus (show/hide by index); TAIIKU positions entries 0 and 1 of
its menu; ENDING loops over all entries from its own count. **ETC.EXN
(`0x8014B41C`, `0x8014B520`, `0x8014B57C`, `0x8014B600`) and TEL.EXN
(`0x8013B240`)** draw a string with `0x80050E8C` and then set **entry 3's
colour byte** to 1: for those strings a different line layout would colour
a different line (cosmetic, no hang). Strings: ETC `0x1F778`, `0x1F794`,
`0x1F7F4`, `0x1F810` (file offsets of the addresses passed), TEL the
`strcat` buffer built at `0x8013B218`.

**The second dialogue renderer `0x80050E8C(string, line, colour)`** (ETC,
TEL, EXE callers): `strncpy`s at most **256 bytes** to the stack, records
line starts at each `0x20` in a stack array (room for about 28 before it
reaches the saved arguments; no bound check), stores the entry count before
and after in `0x800E71E1` / `0x800E71E0` and sets `0x800E71E2` = 0x80, then
draws each line with `0x80051010` (a 64-byte `strncpy` per line). So its
limits are 255 bytes per string and the 52 entries, not a line count.

**More lines than the original, tested (2026-11-28, unpatched game).**
`tools/emu/long_line.py` swaps one script string for a Japanese test string
of N lines as it reaches the speak function `0x8007EF48` (testing.md, "Long
strings"):
- Forced Theme Park date, the player's one-line "遅れなくてよかった。" →
  **8 lines**: typed, scrolled one line at a time to lines 6–8, page icon
  shown, and the date went on (Shiori's reply, the ride choice).
- Same date, a one-line string → **20 lines** (about 200 glyphs, so the
  second 128-slot VRAM column was used): scrolled to lines 18–20, every glyph
  drawn, the date went on.
- Forced Christmas party (SHOUGATU), the butler's line → **12 lines**:
  scrolled through, and the rest of the evening and the next day played.

So in these flows the line count of a string is free, up to the ceilings
below. Then with English pair text, in a patched build (testing.md,
"Reflowed English strings"): at the Christmas party, a 4-line string as 8
lines and 2–3-line strings as 1–2 lines all played normally. Not tested:
fewer lines in a date's boxes, the ETC/TEL renderer `0x80050E8C`, choice
and reply strings (kept fixed: the choice box splits options on line
breaks too).

**Consecutive strings can share a box.** When the same speaker says several
strings in a row, the next one's lines are added below the previous one's
and the box keeps scrolling (no new label): Ijuin's welcome speech, the
guard's. An 8-line string followed by a 2-line one scrolled through
normally.

**Overall ceilings for one box** (static): 52 `add_text` entries on screen
(`add_text` returns −1 when full, `0x8004E79C`), up to 384 glyph slots
(§6a), 64 bytes per line after name expansion (`0x80051010`), and the
string copies: speak `0x8007EF48` `strcpy`s the string to `sp+0x7C` of its
`0x290`-byte frame (532 bytes before it overwrites the arguments it saved
at `sp+0x294` and reads back), the renderer `0x80081190` to `sp+0x8C` of a
`0x2F8` frame (536 bytes before its own line buffer at `sp+0x2A4`; ENDING.EXN
calls it directly, §6ac "535 bytes a string"), and `0x80050E8C` `strncpy`s
256. The patcher's limits (`tokipatch/timing.py`) stay at what was tested:
20 lines, 220 glyphs and 440 bytes per string, 255 bytes for the second
renderer's files, 40 lines and 535 bytes for ENDING/EPILOG.

**Voiced lines advance by themselves** (`0x80144E34`–): once the XA clip
reaches its end sector and the text is fully typed, a counter at
`0x800E7384` runs to 61 frames (~1 s) and the scene moves on. Pressing ○
also advances. Per prologue line `i`: speaker/voice byte at
`NAME_ENT.EXN` 0x1BA04+i (low nibble 0xF = no voice), XA position at
0x1BA30+8i, a second table at 0x1BB88+8i. Read against the lines
themselves (2026-11-29, static, for `tools/scene_script.py`), the byte also
says who speaks: `0F` the player, `1F` the player's thought (line 21 ends
in its `）`), `0D` Yoshio, `0C` Ijuin, `00` Shiori, `1E`/`2E` two
classmate girls ("Oh, here he comes!", "So dreamy!"). Not traced in the
code.

**Pointers and relocation.** Every dialogue string found so far is reached
only through 32-bit pointers in its own file, as absolute RAM addresses
(file offset + load address). So strings can be repacked freely inside the
space of the strings they replace, if every pointer is updated
(`patcher.apply_dialogue`). The patcher refuses strings that code builds
addresses for (`lui`/`addiu`), and pointers into the middle of a string.

| File | Load address (from its pointers) |
|---|---|
| `EXEDIR/NAME_ENT.EXN` prologue | 0x80132000 (overlay); 43 strings 0x1B1D0–0x1B957, table 0x1B958 |
| `SERIFU/DATE_*`, `EVENT_*` | 0x80198000 (`DATE_FU` and `EVENT_FU` confirmed at runtime; §6j, §6k) |
| `SERIFU/SERIFU, G_APPEAR, G_INVITE, GASSHUKU, GEKO, GROUP_D, HAGEMASI, NYUBU, OMIMAI, SHOGATU, SHUGAKU, VALEN, WHITE, XMAS` | 0x80197000 |
| `SERIFU/G_BIRTH, KARADATA, P_BIRTH, ZAKOSEN` | 0x801B0000 |
| `SERIFU/GASSH_FU` | 0x801B4400 (not on the 0x800 grid; see below) |
| `SERIFU/EPILOG` | 0x80180000 |
| `SERIFU/ENDING` | 0x801F0000 |
| `BUNKA/*` (46 files) | 0x801E8000 |
| `SPEAKTST/TEST_*` (12 files) | 0x80180000 |

(The table is from a scan for the base that makes the most pointers land on
string starts. Only the prologue has been verified in the game.) Sizes, from
`tools/dump_dialogue.py` after the 2026-10-07 extraction fix below (Japanese
bytes, excluding NULs): `SERIFU/` 16,727 strings / ~652 KB, `BUNKA/` 12,898 /
~454 KB, `SPEAKTST/` 16,340 / ~629 KB. The earlier figures (~9,000 / ~9,100
strings) missed every string that follows a pointer table. `EVENT/` has no
dialogue strings.
A few strings (mostly `SPEAKTST`) also contain bytes such as `<`, `>`, `-`,
`n` that the renderer doesn't treat as control codes; `script.decode`
rejects them, so `dump_dialogue.py` leaves them out. Find out what reads them
before translating those files.

**Strings directly after pointer tables (extraction fix, 2026-10-07).** Script
files interleave short pointer lists with the strings they list, so many
strings start right after an aligned pointer word, not after a NUL. In
`SERIFU/EVENT_FU.BIN` the word at `0x648` points at `0x62C` and is
immediately followed by the string at `0x64C`; `0x69C`–`0x6A7` holds three
pointers followed by the string at `0x6A8`. Some words point at other lists
rather than at strings (`0x6F4` → the list at `0x648`, `0x6F8` → the list at
`0x69C`), so scene mapping has to decode a nested table structure; that
structure isn't understood yet.

The old dumper accepted a pointer target only if the byte before it was NUL,
which dropped all of these. `dump_dialogue.starts_string()` now also accepts
an aligned target preceded by a word that points into the same file. That is
a safe boundary: such a word's third byte is below 0x20 for every base in the
table above (0x13–0x1F), which is neither a Shift-JIS byte nor a control
code, so no decodable string can run through it. Effect: `DATE_FU` 186 → 474 strings,
`EVENT_FU` 119 → 157, `GEKO` 615 → 1,011, `TEST_FU` 2,473 → 2,474. All the
pilot offsets below are now dumped. Synthetic regression tests are in
`tests/test_dialogue_extraction.py`.

Method: for every aligned word, take the target `word − base`; if it decodes
as dialogue, classify the byte before it. Across all SERIFU, SPEAKTST and
BUNKA files, 10,658 targets with a non-NUL preceding byte follow an in-file
pointer word. Apart from `GASSH_FU` (wrong base, next paragraph), **no
Japanese-text target is rejected as an interior pointer**. The dumper still
reports left-out targets on stderr (`--rejected` lists them): 691, all
"no Japanese text". The sampled ones are 4-byte binary records
(`code, 0, 0, n`, e.g. `DATE_FU.BIN` `0x548C`, `0x6E38`, `0x6FA0`) whose first
byte happens to be a name-code letter (`A`, `P`, `p`); they are data, not lines.
The patcher's guard against pointers into the middle of translated text is
unchanged and tested.

**`GASSH_FU.BIN` loads at `0x801B4400`**, not `0x801BE000`. Its first pointer
list (file `0x4C`) holds `0x801B4400` and `0x801B441C`, matching the strings at
file offsets 0 and `0x1C`. At that base it has 1,207 strings and no rejected
Japanese targets; at the old base, 183 strings and 969 Japanese targets
that land mid-string. The old search only tried 0x800-aligned bases; `guess_base()` now
also votes on candidates from pointer value minus string start. Every other
SERIFU, SPEAKTST and BUNKA file keeps the base it had before. Static only;
the load address hasn't been traced in the game.

**Character-pack planning inventory (2026-10-07).** With the fixed dumper,
`SERIFU/DATE_FU.BIN` (47,104 file bytes) has 474 pointer-target strings
(25,417 Japanese bytes), `SERIFU/EVENT_FU.BIN` (12,288 bytes) has 157
(4,831 bytes), both at inferred base `0x80198000`; `SPEAKTST/TEST_FU.BIN`
(186,368 bytes) has 2,474 (94,496 bytes) at `0x80180000`. There are 11
`SERIFU/DATE_*` files. These are string counts, including choices and player
replies, not display-line or scene counts. Japanese bytes approximate the
repack pool only for the strings actually translated (each slot also gets its
NUL and alignment padding). The user has selected Shiori for the first pack;
per-scene consumers and runtime load addresses still need tracing. The staged
plan is in `NEXT_STEPS.md`; this inventory doesn't establish full-file or
full-route coverage.

**Early Shiori pilot candidates (2026-10-07, static inspection only).**
`SERIFU/EVENT_FU.BIN` contains a short early-morning school-walk exchange:
file offsets `0x62C`, `0x64C`, `0x668`, `0x6A8` (inferred RAM `0x8019862C`,
`0x8019864C`, `0x80198668`, `0x801986A8`). The entries cover getting up early,
a greeting, the player addressing Shiori, and a thought after walking to
school; they have 2/2/3/3 display lines with no choices or name codes.
Each has exactly one pointer, at file `0x648`, `0x6A0`, `0x6A4`, `0x6F0`
respectively, and no code references. A dry run of `patcher.apply_dialogue`
with placeholder English on the extracted file accepted all four, rewrote
only those pointers, and reported a 180-byte pool for those four; with the
scene's fifth string `0x2AA8` (§6j) the pool is **188 bytes**. This is a
compact candidate, but **not an early-game event**: §6j decodes its trigger
(Shiori affection ≥ 61 plus another score ≥ 50, nonzero interaction counters,
about a 1% roll per check, once per game). The scene also includes the string
at `0x2AA8`.

A fallback is the shared `SERIFU/GEKO.BIN` Shiori walk-home dialogue (inferred
base `0x80197000`): candidate clusters start at file `0x1A24` (her invitation),
`0x1B50` (accepting a player invitation), `0x1C54` (declining it). The last
contains the two-choice prompt at `0x1C9C` and response at `0x1CD0`. Some of
these strings follow pointer tables; the fixed dumper now includes all five.
Ownership is supported by explicit Shiori references in the exchange, not
just a filename. Actual early-game availability, relationship thresholds,
scene boundaries and shared consumers remain unverified. These candidates
were found by enumerating aligned pointer values in the inferred file range,
decoding their targets and inspecting the local text; no script dumps or
screenshots are committed. Prefer whichever scene is naturally encountered
and replayable near the start, then trace its real loader and scene driver.

**Budgets: the two limits for translating the whole script.**
1. **Space.** English pair text costs 1 byte per letter, Japanese 2 bytes per
   character, and English needs ~2× the characters, so a translation uses
   about as many bytes as the original. The prologue fits (1912 of 1928
   bytes) only after tightening the English. The zero tail of `NAME_ENT.EXN`
   (0x1BCD0–) is **not** free: code references reach 0x253A4 (BSS). Other
   files may have slack; check each.
2. **Pair glyphs: solved.** Pre-drawn pair glyphs needed one free kanji per
   distinct pair (the UI plus the prologue used 383 of 993; prose passes
   ~1,000 distinct pairs after ~80,000 letters). The renderer now composes
   every pair on the fly (§6f), so vocabulary no longer costs anything.

### 6a. Text renderer (all in `SLPM_86.053`, shared by every screen seen so far)

Found by arming a GDB read watchpoint on an Options string *before* opening
the page (`tools/emu/watch_reads.py`). The text is laid out once, when the
screen opens, not every frame.

| Address | Role |
|---|---|
| `0x8004E788` | `add_text(a0 = x, a1 = y, a2 = colour/attr byte, a3 = string, [sp+0x38] = extra byte)`. Appends an 8-byte entry to the text list at `0x800B3DC0` (x s16, y s16, attr u8, glyph count u8, extra u8, 1). Entry count is at `0x800B3F60` (max 52 = 0x34). Called e.g. from `OPTION.EXN` at `0x80132CF0`. **A NULL or empty string** (first or second byte 0) only clears the entry's visible byte (byte 7) and increments the count (`0x8004E7BC`–`0x8004E808`): x, y, attr and the glyph count stay whatever the previous screen left in that entry, and the drawer below still counts that stale glyph count, so every later entry draws from the wrong glyph slots (2026-12-04, RAM dump of the help screen: a hidden stale "『Menu Mode 2』" entry of 8 glyphs in place of an empty line shifted the rest of the answer by 8 slots; translation-guide "Blank lines must not be empty"). |
| `0x8004F268` | `layout_string(string)`. Reads **2 bytes per character, always**, combining them into a 16-bit code; stops at a NUL in either byte. Codes `< 0x8140` go to an error routine (`0x800AE0B0`) and the rest of the string is dropped. Other codes go through the range table to a glyph index. Returns the number of glyphs used. **Patched:** codes ≥ 0xA000 are English letter pairs, drawn by the renderer hook, proportionally in dialogue (§6f). |
| `0x8004F364` | `render_glyph(index)`. Decodes the glyph (`0x8004F4F0`) into 16×12 4bpp and uploads it to a VRAM glyph-cache slot: x = 0x320 + (slot & 7)·4, y = 0x100 + (slot & 0x78)·2, 4×12 halfwords (`0x8004435C` = LoadImage). The slot counter is at `0x800B3F62`. **Three 128-slot columns:** slots 0x00–0x7F go to VRAM x 0x320, 0x80–0xFF to x 0x360 (`0x8004F410`–), 0x100 and up to x 0x3A0 (`0x8004F478`–), all at y = 0x100 + (slot & 0x78)·2; slots from 0x180 on reuse the third column's places. The drawer switches texture page to match (below). Whether other graphics share the second and third columns on every screen isn't known (static, 2026-11-28); the ending's epilogue lays its text out up to slot 226 and shows whole on screen (2026-11-29), so the second column works there. |
| `0x8004F4F0` | Expands one 18-byte 1bpp glyph into nibbles, into the upload buffer `0x801255F0` + (slot & 15)·0x60 (16×12 4bpp, 8 bytes a row). |
| `0x8004EE10` | **The drawer**, every frame (2026-11-28, static). For each revealed glyph (index `s4` < `0x800B3F68`) it walks the entries (8 bytes: x, y, attr, glyph count, byte 6, byte 7 = visible), skipping entries whose byte 7 isn't 1. Per glyph it takes 16 bytes from the primitive allocator `0x800490F0` and builds a **`SPRT_16`** (code `0x7C`, a fixed 16×16 textured sprite): x = screen origin + entry x + `s7` × advance (`s7` = glyph index within the entry), y = origin + entry y, u = (slot & 7)·16 + 0x80, v = (slot & 0x78)·2, CLUT from attr (`GetClut(0x100 + (attr & 8)·4, 0x1F8 + (attr & 7))`), colour from `0x800E62BA`. Then a second `SPRT_16` at +1,+1 in black with CLUT x 0x110: the drop shadow. Both go through `AddPrim` (0x8009EED0), which prepends, so the GPU draws an entry's glyphs from last to first and each glyph's shadow lands over the *next* glyph's text (§6f, split glyphs). It switches the texture page at slots 0x80 and 0x100. Byte 6 (add_text's 5th argument) selects the ordering-table layer (`0x800E8CA0` + buffer·0x400 + 4·layer; 0 means 1). |
| `0x8004E970` / `0x8004E93C` / `0x8004ECE0` / `0x8004ECB4` | entry pointer by index (index ≥ 0x35 → a dummy at `0x800B3F58`) / set an entry's visible byte / entry count / "all glyphs revealed". |

**Room in a glyph slot.** A slot is a 16×16 sprite placed `advance` (14) px
after the previous one, but the font only fills its left 12×12. Writing the
4bpp upload buffer directly (instead of going through the 1bpp expander) can
fill all 16 columns; consecutive slots overlap by 2. The renderer hook uses
this for proportional dialogue (§6f): no change to the drawer or the advance.

**Glyph advance:** cached glyphs are placed `index × advance` px apart (the
`multu` at `0x8004EF30` / `0x8004F030`). The advance is a global byte at
**`0x800B3F6A`**, set by `0x8004E750(a0)` to 16 if a0 == 16, else 14. The
text-system reset at `0x8004E708` forces anything other than 14/16 back to 14.
Calls seen: `OPTION.EXN` 0x80132CA0 (14), `NAME_ENT.EXN` 0x801321B4 (16),
0x80139724 (14), 0x8013BCFC (14). The monospaced path in the renderer
hook reads the same byte and starts the second letter at half the advance.
This keeps English spacing even while preserving the 16 px picker in §6d.

`add_text`'s fifth argument (entry byte 6) is 0 at every call site seen; its
purpose is unknown.

### 6b. Font

- **There is no BIOS font use.** No `Krom2RawAdd` (B0:51) stub exists among the
  EXE's 208 BIOS call stubs. The font is the game's own data.
- **Location:** RAM `0x800B6D50` = `SLPM_86.053` file offset `0x76550`.
  3,418 glyphs × 18 bytes (to `0x855A4`).
- **Format:** 12×12 pixels, 1 bpp, MSB first, rows packed back to back
  (12 bits per row). Latin letters use rows 1–9 for capitals (baseline row 9),
  rows 4–9 for lowercase x-height, and row 10+ for descenders.
- **Code → glyph range table:** RAM `0x800B402C`–`0x800B40E3`, 46 × (u16 first
  code, u16 first glyph index), sorted. Glyph = base + (code − first) of the
  last range with first ≤ code (CRC32 of the table: `0x3CC19FF3`).

  | Codes | Glyphs | Content |
  |---|---|---|
  | 0x8140–0x84BE | 0–452 | punctuation, digits, Ａ–Ｚ, ａ–ｚ, hiragana, katakana, Greek, Cyrillic |
  | 0x889F–0x9872 | 453–3417 | JIS level-1 kanji (亜 … 蓮) |
  | ≥ 0x9873 | none | JIS level-2 kanji aren't in the font; not drawn |

- **ASCII is not supported:** plain ASCII bytes produce codes < 0x8140 and draw
  nothing (tested: the Options item rendered blank). Full-width Ａ–Ｚ works but
  takes 2 bytes and 12 px per letter.
- **English solution in use: letter pairs composed by a renderer hook** (§6f).
  English costs 1 byte and 7 px per letter, any pair of letters is available,
  and the font itself is left untouched.
- **Unused kanji.** `tools/find_free_glyphs.py` → `translation/font/free_glyphs.txt`
  lists 993 level-1 kanji that never appear in the game's text (the heuristic
  is described in that tool). Earlier builds redrew them as pre-drawn letter
  pairs; that pool ran out after a few scenes, which is why the hook replaced
  it. The list isn't used by the patcher any more. It's kept as spare font
  slots (18 bytes each, in runs of at most 11) for future renderer work.

### 6f. Renderer hook: English drawn on the fly, proportionally in dialogue (`tokipatch/renderer.py`)

**Why hooks in layout_string are enough.** A scan of the EXE and every
overlay for calls and address constants found exactly one path into the
font: `add_text` (`jal` at 0x8004E82C) → `layout_string` → `render_glyph`
(`jal` at 0x8004F32C) → glyph expander (`jal` at 0x8004F390), which is the
only code that builds the font address (0x8004F4FC) or the range table
address (0x8004F2CC, 0x8004F304). Dialogue goes through the same path (§6e).

**Encoding.** English is ASCII with the top bit set (0x20–0x7E → 0xA0–0xFE),
1 byte per letter, read by `layout_string` two at a time as a code
0xA0A0–0xFEFE. An odd run of letters ends with the pad byte `#` (0xA3),
which is blank and takes no room in proportional text. Characters outside
ASCII take a spare ASCII code (`pairfont.STAND_INS`, 2026-11-29): the long
dash `—` (U+2014) is the backtick 0x60, byte **0xE0**, font entry 0x40 (row
5, all 5 columns: `0x1F << 25` in the entry's first word). 0xE0 was picked
over `~` (0xFE) because it lies inside 0xA1–0xFA, the bytes English had
already put on screen, while no build had ever drawn a byte above `z`
(0xFA); and `~` means `〜` in the fullwidth encoder. The hook needed no
change: its table already covers 0x20–0x7F, so the dash only changes the
font bytes in the extension segment (§10; the normal build differs from
the one before only in LBA 298350, the dash's entry and the payload sum,
and LBA 298351, the segment's trailer sum). Seen on screen in Yuko's staff
room (scratch build with two dashed lines, testing.md "Long dash"). These
codes are free:
- No game text uses a lead byte ≥ 0xA0. The font ends at 0x9872 and the
  original lookup draws nothing for higher codes (the range loop at
  0x8004F30C falls off the end of the table without calling `render_glyph`).
- The dialogue renderer (0x80081190) only compares bytes against its ASCII
  control codes (0x20, `q`, `P`, ...) and specific `0x81xx` punctuation;
  every other lead byte is a 2-byte character. Bytes ≥ 0x80 never match.
- `"  "` (two spaces) is still written as 0x8140, the font's own blank, so the
  icon cells on Yes/No lines are unchanged (translation-guide, patterns).

**What the hook draws (2026-11-28).** Every code still takes exactly one
glyph slot and one 16×16 sprite, `advance` (14 or 16) px after the previous one,
so glyph counts, the typewriter, scrolling and the page icon are unchanged.
What goes into each sprite depends on who called `add_text`:
- **Dialogue** (the caller's return address is in speak/the dialogue
  renderer 0x8007EF48–0x80082760, or in the second renderer's speaker
  label `label_c` and per-line function 0x80050DFC–0x8005142C; the range
  started at 0x80051010 until 2026-11-29, when the labels became family
  names, §6e): a *run* starts at a letter-pair code and
  continues through letter pairs and Japanese codes 0x8141–0x9872; it ends at
  the string's end, at 0x8140 (which keeps its own slot) or at anything else.
  The run is laid out proportionally and slot k shows the k-th 14 px slice of
  it. Glyphs are trimmed to their ink; a letter advances ink + 1 px, a
  Japanese glyph ink + 2 px, a space 3 px, the pad 0 px. Japanese before
  the first letter of a string, and strings with no English, take the
  game's own path untouched.
- **Everything else** (menus, labels, panels, the message helper
  0x80050D78 that centres text by byte count): monospaced pairs, letter 1
  in columns 0–4 and letter 2 in 7–11 (8–12 during character creation).

`tokipatch/vwf.py` is the reference layout; `tools/check_renderer.py` runs
the patched EXE's real `layout_string`, `render_glyph` and expander in a MIPS
interpreter and compares every sprite with it.

**Sprites, shadows and split glyphs.** The drawer (§6a) adds each glyph's
text sprite and then its black shadow sprite (+1,+1) with `AddPrim`
(0x8009EED0), which prepends to the ordering-table entry, so the GPU draws a
line's glyphs **from last to first**, each glyph's shadow under its own text
but *over* the next glyph's text. Sprites are 16 px wide and 14 px apart, so
a glyph may use a sprite's columns 14–15. A glyph that would cross the
sprite's edge is split: its columns up to sprite column 13, 14 or 15 go into
this slice and the rest into the next. The split column is chosen so that
the previous slice's shadow can't land on the next slice's ink: no ink pixel
at the split column may have an ink pixel diagonally down-right of it
(`vwf.split_column`). For the diagonal strokes of K N R X k x & no column
works (14 of the 124 letter/position cases); they take a column where
exactly one pixel gets shaded, invisible at normal size. A first build moved
every crossing glyph to the next slice, and a second still moved these 14
cases; their 2–3 px gaps read like spaces on screen ("Wh at'll", "ne xt",
"Fujisa ki"), so no glyph is moved any more.

**The patch sites.**

| Address | Original | Now |
|---|---|---|
| `0x8004F28C` (layout_string start) | `sw t6,0x34(sp); move v0,s1` | `j entry; sw t6,0x34(sp)`: reads add_text's return address at `sp+0x64` (add_text's frame is 0x28 with ra at +0x14, layout_string's 0x50), sets the dialogue flag, forgets the last run |
| `0x8004F2CC` (the range lookup) | `lui t1,0x800b; lhu t1,0x402c(t1)` | `j hook; andi t0,v1,0xffff`: a letter pair, or in dialogue a Japanese code right after the run, calls `render_glyph(-1)` and goes back to the loop top 0x8004F294 with `v0 = s1`; anything else runs the two replaced instructions and returns to 0x8004F2D8 |
| `0x8004F390` (render_glyph's expander call) | `jal 0x8004F4F0` | `jal expand`: index −1 writes the 16×12 4bpp sprite into the upload buffer itself (14+2 columns usable, nibble 1 = ink, as the expander writes); any other index branches to the game's expander with a0/a1 untouched |

The sprite writer resumes each slice where the previous one stopped (code
pointer, letter of the pair, pen slice and column), so a run costs one pass.

**Where it lives.** Three functions in the EXE that nothing calls, and
(since 2026-11-28) the extension segment (§10) for the font:

| Address | Size | Was | Now holds |
|---|---|---|---|
| `0x8004443C` | 708 | a leaf-ish routine reading 0x800B3D10– (GPU state?) | hooks and the sprite writer's main loop (692 bytes) |
| `0x8004B778` | 948 | a leaf routine masking bytes at stride 0x40 | the letter reader, the monospaced path, the end-of-slice code, the segment loader (§10), the strcat wrapper (§11), `label_x` (the speaker label's x, §6e, 2026-12-06), variables, glyph rows (188 bytes free) |
| `0x80054C74` | 504 | a file-loading routine by name (BIOS file calls), unreferenced | ink measuring, split choice, Japanese glyph reader, drawing (504 bytes) |
| extension segment | 864 | (§10) | the 5×12 font, all 96 entries 0x20–0x7F; before it, `label_x`'s 96-byte advance table |

Until 2026-11-28 the font (91 entries) sat at the start of `0x8004B778`, with
the end-of-slice code in the entries of `[ \ ] ^ _ \``. Font entry format:
two little-endian words, rows 0–5 then rows 6–11, row `r` at bits
`5r…5r+4`, bit 4 = leftmost pixel (`renderer.narrow_font()`). The font is
only read while English is drawn, which happens after the first overlay
load has brought the segment in. `install` refuses to patch unless the
three sites hold the original instructions and the three functions their
original CRC32 (0x95CF8D48, 0xC57F80EA, 0x14A0A54A).

**How "unused" was established** (redo this before using any other region):
- *Static:* no `jal`/`j` to any of the three addresses in the EXE or any
  `EXEDIR/*.EXN`; no aligned 32-bit word equal to them in **any file on the
  disc** (unaligned matches only, inside XA audio); no `lui`+`addiu/ori/load`
  pair building them, with the low half up to 200 instructions after the
  `lui`, in any file.
- *Runtime, the first two:* `tools/emu/watch_exec.py` with execution
  breakpoints on both entry points (and 0x80044700) for 15 minutes of the
  **unpatched** game: boot, title, Options page and sub-screens, album load,
  name entry, the whole prologue, several weeks of the main loop, and a SERIFU
  dialogue event (meeting 如月). 0 hits.
- *Runtime, `0x80054C74` (2026-11-28):* 0 hits through a forced Theme Park
  date and the weeks after it, a forced festival day, school trip and
  Christmas party, 330 s of a real boot (movie, attract loop, title, album
  load) (Phase 0), then on the Phase 1 build: the album screen, loading an
  album, a week of the main loop, the in-game save screen up to the file
  list, a phone call to Yoshio through his menu and the girls' ratings
  (TEL.EXN), name entry (state 0x14) with all fields and both summaries, the
  whole prologue to the first in-game screen, and the title Options page with
  every sub-screen (testing.md, "Proportional text").
- *Patched:* the patched game boots and played three in-game weeks of
  natural events, a forced date, the save screen and a phone call (below).
  A call into any region would now run hook code or font data and crash.

Other unreferenced functions in the game's own code (static scan): 0x80049140
(616 bytes, non-leaf), 0x8008EFE4 (368), 0x8008D8A0 (364), 0x8005A410 (336),
0x8008F934 (280), 0x80058DA0 (272). The scan treats each `jr ra` + delay slot
as a function end and each `jal` target as a start; 0x8009xxxx and above
looks like PsyQ library code and was left alone. **Runtime check (2026-11-28,
unpatched game, `tools/emu/deadcode_run.ps1`):** execution breakpoints on all
seven candidates (0x80054C74 included), 0 hits through a forced Theme Park
date and the weeks after it (with a 如月 meeting), a forced festival day, a
forced school trip, a forced Christmas party, and 330 s of a real boot.
**Not covered for these six:** the title Options page, name entry and the
prologue, the memory-card save screen, the remaining overlays (ETC, OLH,
MASTER, TAIIKU, RPG_BAT, EN_NICHI, TEL, OMIMAI, DATE2, BUNKA_SD, VALEN,
KANGEI, RENSYU). Before using any of them, also run the disc-wide static
scan above.

**Checks.** `tokipatch/mips.py` is a small assembler for the hook source.
`tools/check_renderer.py` (and `tests/test_vwf.py`, which runs it when
`extracted/` exists) runs the patched text path in a MIPS interpreter with
load delay slots modelled, over 139 strings in both contexts, and compares
every uploaded sprite with `vwf.py`. Run it after changing the hook or a font.

**Verified on screen** (2026-11-28, visible emulator, `.emu/vwf/`): see
testing.md "Proportional text": monospaced screens unchanged (Options list
and sub-screens, album panel, save screen and its overwrite prompt with the
○/× icons, phone book, Yoshio's menus, the info card); proportional
dialogue in the main screen's thought lines, a whole forced date (scrolling,
choice box, `{P}` in a line, thoughts), natural events (Mio, Yuina, a walk
home with Shiori, sports day prompt and menus), the phone's dialogue
(the second renderer), and the whole prologue, where Rei's line-timed
entrance still plays (glyph counts are unchanged); the ending from the
classroom through the tree scene's captions and the 33-line epilogue to the
credits; ETC.EXN's career counselling (dialogue proportional, its option
menu monospaced). Diagonal letters split with one shaded pixel showed no
visible damage, and the old gaps are gone.

### 6g. Main game loop screen (`translation/main_screen.json`)

The weekly command screen: stat panel, vertical calendar, command icons and
the player's thought line in the message box.

- **What's text:** only the speaker name and the thought line (the live
  `add_text` list had 3 entries: a hidden 8-glyph one, the name, the
  13-glyph line). The stat labels, numbers, calendar and icons are sprites
  (§7, "Sprite frames" and `MAINROM.NBN`). A read watchpoint on the 体調
  string at `SLPM_86.053` 0x72AD0 never fired while the panel redrew, so the
  stat-name strings there are used elsewhere (now translated in `outings.json`,
  but their consuming screens remain unverified).
- **Thought lines** are EXE strings reached from code (`lui`/`addiu`), so each
  must fit its own slot. They contain `0x20` line breaks and go through the
  dialogue renderer. The game draws `（`, so they end with `）` and the English
  ends with `)`:
  - **Weekday screen** (Sunday night, "plans for the week"):
    `SLPM_86.053` 0x6F624–0x6F754 (明日から何をしようかな？） and the variants
    for exams, the baseball tournament, summer camp, the school festival,
    the school trip, make-up classes, illness).
  - **Holiday screen** (Sundays and holidays during the day): 0x70DA4–0x70EF8
    (今日は何をしようかな？）, date day, club practice, meeting place, phone).
    Some lines are built from pieces with a name in between, e.g.
    今日は、 + girl + とデートだ）, and それじゃ、⏎ + place + で、⏎ + girl +
    を待つか。）. The English keeps each piece's line breaks and reads with
    the inserted word at the same spot ("Well then," / "<place> it is" /
    "<girl> will come.)").
  - 0x6F610 平日コマンド画面 / 0x70D90 休日コマンド画面 look like debug labels
    and aren't translated.
- **In-game Save/Load (memory card icon, Sunday night only):** 0x6F76C–0x6F9E4.
  The slot panel's labels (名前…, あだ名…, 所属部‥, クリア人数‥) are
  `translation/album_panel_exe.json` (included in normal builds). The user has
  verified English labels, dates and values on populated Load slots 1/2
  (None/Soccer); Save-mode and empty/error/System branches remain unverified (§6i).
- **Date in RAM:** 0x800E62BE year (95), 0x800E62BF month, 0x800E62C0 day,
  0x800E62C1 weekday (0 = Monday … 6 = Sunday). Found by diffing RAM dumps
  of two Sundays. The calendar code at 0x80064CA0– sets the weekday sprite's
  frame to `0x52 + weekday`, and its colour byte to 0x43 (Saturday) or 0x44
  (Sunday or a holiday from the table at 0x800E62C4 + day).

### 6h. Main-loop EXE text tables

The remaining main-loop text in `SLPM_86.053` is not one screen-sized block.
It includes ordinary in-place strings plus several contiguous, pointer-backed
string pools. The latter are declared as `dialogue` blocks even when they are
short labels, so all pointers can be relocated within the original pool:

| File offsets | Contents | Translation |
|---|---|---|
| `0x6F3FC`–`0x71A50` | system title fragments; recurring club, term/holiday, health, Christmas/New Year and sound-effect text; phone/news labels; special name paths | `main_events.json`, `character_names.json` |
| `0x72AD0`–`0x72B1B` | nine textual stat names (not the sprite-based main stat panel) | `outings.json` |
| `0x72B4C`–`0x72C2B` | 20 outing-place names | `outings.json` |
| `0x72C8C`–`0x72DF3` | full and short character-name pools (§6e) | `character_names.json` |
| `0x730A4`–`0x73107` | 11 clubs plus None, including Literature at the start | `clubs.json` |
| `0x751F8`–`0x75FFC` | memory-card check, concert/movie listings, town-news copy and magazine reactions | `town_news.json` |

The stat-name strings at `0x72AD0` still do not drive the main screen's stat
panel: that panel is graphics (§6g/§7). Their exact consumer remains to be
confirmed on screen. Likewise, the place and club tables are identified by
their contents and pointer structure, but every screen that consumes them has
not yet been reached.

The club-list screen is a confirmed consumer of the pool at
`0x730A4`–`0x73107`. The user's original screenshots show ten translated club
names, untranslated Literature, Cancel, a successful Soccer selection and the
“Soccer club joined.” result. Literature at `0x730A4` was omitted when the
pool started at `0x730AC`; it is now included. The complete pool uses 94/100
bytes, and all 12 relocated pointers were checked against the encoded text.
Disassembly of `0x8006B648` confirms that the menu draws only the first eleven
entries from the pointer table at `0x800B3908` (file `0x73108`); None is the
twelfth table entry and Cancel is a separate literal at file `0x70860`.

**Club Day notice: fixed coordinates, not concatenation.** Disassembling
`0x800607E0`–`0x800608B4` shows six separate calls to `add_text` with these
positions (game pixels relative to the text origin):

| String file offset | x | y | Current English |
|---|---:|---:|---|
| `0x7029C` | -86 | 50 | ` Each ` |
| `0x702A4` | -44 | 50 | `3rd Sunday` |
| `0x702B0` | 26 | 50 | ` is` |
| `0x702B8` | -72 | 66 | ` Club Day, so` |
| `0x702CC` | -72 | 82 | `don't   ` (three trailing spaces) |
| `0x702D8` | -16 | 82 | `miss it.` |

At 7 px per English letter, the last two fragments have only eight letters
between their starting positions. The previous `don't miss` used ten encoded
cells including padding, so the final fragment overprinted it. Repartitioning
the words respects that eight-cell limit. The speaker label is drawn through
`0x80050DFC`; a six-byte name starts at x = -128 and ends at -86, immediately
before the first fragment. `Capt.` plus the leading space in ` Each ` gives
the label a visible gap. The old claim that a leading pair-space was dropped
was not established; fixed-position overlap explains the screenshot.

The user's follow-up screenshots and play test verify both corrections:
Literature fits its list column and joining Soccer reaches the captain's
notice without overlapping text. The Literature label extends slightly beyond
the green selector rectangle; the fixed-position notice retains a wide gap
between “don't” and “miss it.”. The user accepts these cosmetic issues for now
and explicitly requests leaving both unchanged. This verifies the corrected
list and notice, not every other consumer of the club-name table.

Not every Shift-JIS-looking run in these regions is player-facing text. The
main-loop translation deliberately leaves the debug labels at `0x6F610`,
`0x70940`, `0x709AC` and `0x70D90`, obsolete album fragments at
`0x6EB40`–`0x6EB67`, renderer punctuation/control literals around
`0x71804`–`0x71A3F`, fixed-width blank town-news rows, and unreferenced
single-kanji data unchanged. These exclusions are also recorded in the JSON
descriptions so a later audit does not repeatedly rediscover them.

### 6i. Save/Load panel and in-game settings (review and user verification, 2026-10-07)

These are `translation/album_panel_exe.json` and `system_settings.json`, now
included in normal builds after testing in the combined `.emu/review_settings/`
candidate. The user reports successful translation of the panel and all
in-game settings submenus. Screenshots show
the main settings list, Text Speed choices/help, and populated Load slots 1/2
with dates and None/Soccer club values. No overlap or clipping was reported.
Detailed coverage and remaining checks are in `testing.md` under the settings
handoff. Promotion changes file discovery only, not the tested patch contents.
The static findings below come from string-reference searches and Capstone
disassembly of the original `extracted/SLPM_86.053`, mapped at `0x80040800`.
They do not establish untested branch behavior or unlock title Options graphics.

**Save/Load panel (`album_panel_exe.json`, 21 strings).** The two literal
groups at file `0x70790`–`0x707F7` and `0x707F8`–`0x70853` are consumed by
the panel code around RAM `0x80069758`–`0x80069F94`. The first branch reads
card metadata indexed by `*(u8*)0x800E7D36`; the second uses the index at
`0x800E7397` into records at `0x80123120`, stride `0xF00`.

- Names and labels are **concatenated**, not independently positioned.
  `strcpy` (`0x800AE0F0`) copies a label into a stack buffer, followed by
  `strncat` (`0x800AE110`) or `strcat` for the value. The buffers are 32 bytes
  apart: date `sp+0xC8`, name `sp+0xA8`, nickname `sp+0x88`, club `sp+0x68`,
  cleared count `sp+0x48`. Name appends are bounded at 6 + 6 bytes, nickname
  at 13; clubs come from the table at `0x800B3908` (current English maximum
  10 bytes), cleared count uses one or two full-width digits (up to 4 bytes).
  `Name: ` / `Nickname: ` / `Club: ` / `Cleared: ` therefore preserve a visible
  separator while using at most 19 / 24 / 17 / 15 bytes including NUL.
  These byte bounds do not prove the fields fit their on-screen panel.
- The number heading appends **only two bytes** from file `0x70790` or
  `0x7080C`. See RAM `0x80069770`–`0x80069784` and
  `0x80069C48`–`0x80069C58`: the latter calls `strncat` with `a2 = 2`.
  The former draft `: Album` would show only `: `; the translation now
  explicitly stores that suffix. The heading is the existing full-width
  slot number plus a colon, not a promised full English "Album" heading.
- Year/month/day suffixes are also two-byte appends, in the date builders
  around `0x80069848` onward and `0x80069CB0`–`0x80069E30`.
  The year/month replacements `/` each encode as one two-byte `/ ` pair;
  the empty day replacement starts with NUL, so it appends nothing.
  No copy lengths, date digits or code instructions are changed.
- The fields share an x origin and draw at y = -64 (date), -48 (name),
  -32 (nickname), -16 (club), 0 (cleared count); the heading is at y = -80,
  x = field origin + 12. Empty/error slots and the System entry use separate
  paths. Test both Save and Load: two copies do not imply both were exercised.

**In-game settings (`system_settings.json`, 114 strings).** Initialization
at RAM `0x8005DC4C` uses file `0x6FA08`–`0x70290`; the main title is passed
to `0x8006612C`. Choices, help and confirmations use the shared text drawer
`0x8004E788`, not title Options' pre-rendered choice graphics.

- Icon Mode confirmations use two distinct rows, x = -128, y = 50 and 66
  (Type A references at `0x8005E660` and `0x8005E67C`; B/Free follow the
  same layout). Cursor Speed and Voice Mode confirmations likewise use
  separate rows (around `0x8005FABC`–`0x8005FD90`, and `0x80060000` onward).
  Their drafts already read correctly across those rows.
- Menu Mode descriptions occupy three rows at y = 50, 66, 82 (around
  `0x8005F380`). Its confirmations also occupy three rows, not a concatenated
  sentence: first x = -128, second x = -86 with color attribute 1, third
  x = -128. The first choice's references are `0x8005F518`, `0x8005F534`,
  `0x8005F550`; the other choices repeat the arrangement. All four now use
  `Menu mode:` / `<mode>` / `selected.`, preserving all three visible pieces.
  The longest mode, `Mouse-like + Menu A`, is 18 bytes / 126 px and fits the
  row's static bounds. The user reports submenu translation success, but
  individual confirmation states and selection rectangles were not itemized.
- Menu Mode confirmation code writes values 0–3 to `0x800E7312`, corresponding
  to Mouse-like, Menu A, Menu B, and Mouse-like + Menu A. This is a static
  mapping, not a runtime identification of the old 95/4/23 test card's mode.
- Cursor Speed has **two label sets**, file `0x6FFEC`–`0x7000C` and
  `0x70014`–`0x7003C`. The branch around `0x8005F7FC` checks bytes at
  `0x800E7D2C` (threshold 9) and `0x800E67C4` (threshold 2) to choose a set.
  The meaning of those input/device conditions remains unverified; do not
  assume one set is dead because only the other appears with a controller.
- Help/confirmation lines retain their separate draws and fit within a
  256 px row at the normal 14 px pair-cell advance. Padding-using labels
  are screenshot-verified for Text Speed (`Normal` fits) and the main list
  with Icon Mode highlighted. Every highlight state was not individually
  documented; the user's broader report covers all submenus' translations.
  No navigation, settings values, selector sizes or coordinates were patched.

### 6j. Girl special events (`SERIFU/EVENT_*.BIN`) and how they're triggered

Found 2026-10-07 by static disassembly (capstone, `tools/mipsdis.py`) of the
original `SLPM_86.053` and overlays, then a GDB run of the **unpatched** game
from the 95/4/23 test card to 95/5/17 (`tools/emu/watch_events.py`). Shiori
is girl id 0 throughout. Nothing here has been patched.

**Scene data in an EVENT file.** A scene is a *master* list of pointers to
string lists, one list per part; a parallel list points at one byte list per
part (one byte per string, `FF`-terminated; probably speaker/expression codes,
not decoded), and a third pointer per scene leads to further per-scene records
(not decoded). In `EVENT_FU.BIN`, scene 2 (the early-morning walk) is master
`0x6F4` → lists `0x648` {`0x62C`}, `0x69C` {`0x2AA8`, `0x64C`, `0x668`},
`0x6F0` {`0x6A8`}; byte lists via `0x70C` → `06` / `0C 0D 00` / `06`. The
string at `0x2AA8` lies far from the rest and is part of the scene too.
Scene 1 is master `0x390`, byte lists via `0x3C0`.

**Event table.** GEKO, DATE, GYOZI, SHOUGATU and SHUGAKU each contain the
same 237-word table (GEKO: `0x80145EC0`, written by code at
`0x8013799C`–`0x80138828`): 79 masters, then 79 byte-list pointers, then 79
third pointers. Shiori's events are entries **6–13**. Each event has a setup
function that copies entry k of the three tables to the current-event slots
`0x80146274/78/7C`; entry 7 (scene 2) is set up at `0x8013AA1C`, which also
sets girl id `0x800E71DF = 0`. `EVENT.EXN` contains a similar per-girl table,
but its offsets don't match the disc's `EVENT_FU.BIN` (e.g. `0x6F8` for
`0x6F4`) and its code calls addresses outside the main EXE, so it looks like
a stale build; the overlay loader never loads it (§3).

**Loading.** GEKO's `0x80138F7C` switches on girl id `*(u8*)0x800E71DF`
(14 cases) and reads that girl's EVENT file: Shiori's case reads LBA 44581
(`EVENT_FU.BIN`), 6 sectors, to `0x80198000`. This confirms the
`0x80198000` base statically; DATE, SHOUGATU and SHUGAKU have the same loader
(immediates `0x8014C840`, `0x8013D3F8`, `0x80137744`).

**Dispatch.** `*(u32*)0x80122CD4` = girl id, `*(u32*)0x80122CD0` = scene.
GEKO's `0x80138840` jumps through `0x80144910` on the girl id; Shiori's
handler `0x80139A8C` runs scene 1 → `0x80139B08`, scene 2 → `0x8013A144`,
scene 8 → `0x8013A230`. Each scene is a step machine: a copied list of
function pointers indexed by the step byte `0x800E738A` (scene 2's list is at
`0x801464BC`, starting with the setup above and later the EVENT loader).

**Main-loop event queue.** The EXE's main state is set by `0x80042878(state)`
(`0x800E7388`). Each day's event is a 4-byte record `type, girl, scene, flags`
in a queue starting at `0x800E691C`, current index `0x800E699C`. The day
handler around `0x800714D0`–`0x800722B8` switches on the record type: case
`0x800721B0` copies girl/scene into `0x80122CD4/CD0` (special events), case
`0x80072210` sets the girl id and enters state `0x5B` (meeting scenes). In
the test run, type-`0x48` records produced meetings with girl 1 (95/5/10) and
girl 8 (95/5/17); no Shiori special event occurred.

**Why the walk is rare: `0x8006FB4C`.** The queue builder (`0x80070B80`)
asks this selector for a (girl, scene) pair and writes it as a type-`0x45`
record. The selector loops over girls 0–10 and, for each, requires:
the met flag (bit 1 of `0x800E6448 + 0x38·g`), rank `0x80051B48(g) < 2`,
a nonzero sum of 20 per-girl counters (`0x800E6451 + 0x38·g`; all were 0 at
95/5/17), and `rand() & 15 < 5`, then jumps through `0x800B1314` by girl.
Shiori's case `0x8006FC70` requires `rand() % 100 < 3`; then if bit 0 of
`0x800E7378` is 1 it may pick scene 1 (needs `0x80066ACC() == 1`,
`0x80051A68(0) & 0x7F < 2` and flag `0x800E67EC == 0`), otherwise **scene 2,
once, if flag `0x800E67ED == 0`** (the flag is then set).

The rank function returns 4 if A < 10, 3 if A < 50, 2 if B < 50, 1 if
B < 80, else 0, with A = `0x80052C88(g)` = weight × affection / 100, clamped
to 0–100 (weight byte at `0x800B41A0 + g`, Shiori 83; affection = s16 at
`0x800E6442 + 0x38·g`) and B = `0x80052648(g)` (another score, not decoded).
So scene 2 needs **A ≥ 50 (Shiori's affection ≥ 61) and B ≥ 50**, the
counters above, and a roll of about 1% per check. On the test card at 95/5/17
her affection was 47 (A = 39). **The walk is not an early-game event.**

Other Shiori scenes found on the way: scene 8 is chosen by the EXE directly
(`0x80075628`) when `0x800754C0()` returns 1: two packed month/day fields
(`0x800E6378` vs `0x800E644C`, probably birthdays) must match, in March or
early April, among other checks. The injury message step machine
(`0x80073198`, string file `0x709D0`) can start a one-shot event for girl
`0x0B` scene 2 when `0x800E7378 & 0xFF < 0x19`, flag `0x800E6837 == 0` and
`0x800E62BD == 0`.

**Forced in the emulator (2026-10-07, unpatched).** The day handler's
record-type switch is the jump table at `0x800B1340`, indexed by the type
itself (`type < 0x4B`): type `0x45` → `0x800721B0`, type `0x48` →
`0x80072210`. `tools/emu/force_event.py 0 2 --clear-flag 0x800E67ED` stops
at `0x80071DD0` (index already advanced, record about to be read) and turns
the next type-`0x00` record into `45 00 02 00`. From the 95/4/23 test card
that was Tuesday 95/4/25; the scene played in full and the rest of the week
ran normally, twice. `trace_reads.py` during the replay showed
`EVENT_FU.BIN` (LBA 44581, 6 sectors) read to **`0x80198000`** from
`ra = 0x80138FC4` (the GEKO loader above), then Shiori's portrait
`BUSTUP/HU02.BIN` to `0x80180000`. That confirms the load address at
runtime. What the screen showed, in order:
1. `0x62C`: the player's thought (`（`), 2 lines, over a morning street.
2. `0x2AA8` + `0x64C` **in one box**: label 藤崎 and `「`, then
   "あっ、{P}" as line 1 and the two-line greeting as lines 2–3. The part's
   byte list gives these two strings `0C` and `0D`.
3. `0x668`: the player speaking (`『`, code `00`), 3 lines.
4. `0x6A8`: the player's thought (code `06`), 3 lines.
With this test save `{P}` displayed as ま君 in both the unpatched and the
English build; whether the 君 comes from a name field or the code isn't
established. A translation of `0x2AA8` + `0x64C` must still fit
the 3-line box together, since they share it.

**All of `EVENT_FU.BIN` (2026-10-07, static).** Every one of the file's
157 strings belongs to exactly one of Shiori's eight table entries; a part's
string count is the length of its `FF`-terminated byte list (string lists
can be back to back). Per-string codes: `00` player (『), `01` Shiori (「),
`06` thought (both brackets drawn by the game), `0C` + `0D` two Shiori
strings sharing one box, `07` and `10` sound-effect lines (a click, a phone
ringing). Short one-word strings are stored together at `0x2AA8`–`0x2AF0`;
each still belongs to one scene. Who runs each entry (setup function found by its table
loads, then its scene step list, then the dispatcher):

| Entry | Master | Overlay, selector | Strings | Content | Trigger (static) |
|---|---|---|---:|---|---|
| 6 | `0x390` | GEKO, scene 1 | 21 | sudden rain on the way home, Shiori without an umbrella | selector `0x8006FB4C` (bit 0 of `0x800E7378` set): `0x80066ACC() == 1` (a date-window check), rank `0x80051A68(0) & 0x7F < 2`, flag `0x800E67EC` |
| 7 | `0x6F4` | GEKO, scene 2 | 5 | morning walk (translated) | see above |
| 8 | `0xA78` | DATE, scene 3 | 19 | "do you remember this place?" | `0x800CA2F8 == 0`, months 9–11, both ranks best, flag `0x800E67EE`, date step `0x800E7389/738A == 1/1` |
| 9 | `0xFFC` | DATE, scene 4 | 18 | park date in spring | place 1 (Kirameki Park), months 3–5, flag `0x800E67EF`, date step `0x738A == 13` |
| 10 | `0x14DC` | DATE, scene 5 | 15 | theme park in winter, stuck on the Ferris wheel | place 12 (Theme Park), months 12–2, both ranks best plus bit `0x80` of `0x80051A68`, flag `0x800E67F0`, `*(u32*)0x80122CDC == 2`, step `1/0x23` |
| 11 | `0x18FC` | DATE, scene 6 | 16 | pool in summer, Shiori goes missing | place 16 (Pool), year ≥ 96, months 6–8, `0x80051A68 & 0x7F < 3`, rank < 2, flag `0x800E67F1`, girl byte `0x800E646D`, step `1/10` |
| 12 | `0x1D78` | SHOUGATU, Christmas party stage 6 | 21 | walking home after the Christmas party, white Christmas | Christmas-party flow (state `0x52`); stage 3's girl selector `0x80140030` picks stage 6 when `*(u8*)0x80145FE4 == 0` (set in stage 2), writes girl 0 / scene id 7 and counts up flag `0x800E67F2` |
| 13 | `0x2584` | GEKO, scene 8 | 42 | Shiori phones the player | EXE `0x800754C0` (two packed month/day fields equal, March or early April) |

DATE's top-level switch (`0x8014C0C8`, table `0x8015B3D0`) is on the girl id
in `0x80122CD4` too; case 0 runs Shiori's dispatcher `0x8014F370`, which maps
scene ids 3/4/5/6 to step machines `0x8014FAE0`/`FBA0`/`FC80`/`FE90`. Date
events are chosen by `0x8013272C` (girl id first) through the helper
`0x801326B0(scene, one_shot, flag_index)`, which sets `0x80122CD0`, sets the
one-shot byte `0x800E67EC + flag_index` and enters state `0x5E`. Flags come
in blocks of 7 per girl; Shiori's are indices 0–6 (`0x800E67EC`–`F2`).
**Place ids are 1-based** indexes of the outing-name table (file
`0x72C30`): the scene texts match (park, Ferris wheel, swimming). Place 0
(entry 8) is the neighborhood park (近所の公園, seen on screen); its name isn't in the outing table. GYOZI.EXN does not run any Shiori event: its
read at `0x80135BC8` takes index 8 of its own scene tables, and the third
word only coincides with the event table.

**On screen (2026-10-07, forced, unpatched and English).** Sound lines
(codes `07`, `10`) are drawn at the box's left edge in light blue with no
label or bracket. Strings with 4 lines scroll and the label scrolls away
with the first line; a `0C` + `0D` pair longer than 3 lines scrolls the same
way. In the English build `{G}` showed "Shiori" in the player's line, so it
expands from the translated name table; `{p}` showed the test save's ま and
Shiori's `{P}` showed ま君. The rain scene starts in the classroom, the phone
call moves to Shiori's room.

**Dates and the other event flows (2026-10-07, traced and forced).**
- **Appointments.** Eight slots at `0x800E67CC + 4·i`: bits 0–4 place
  (1-based; 0 = neighborhood park), 12–15 month, 16–20 day, 24 a flag,
  25–28 girl, 29 active. `0x8006AEC4(year, month, day)` checks the slots
  against today's date; on a match the holiday screen says "today I have a
  date with <girl>" and the heart icon starts it. The launcher `0x80076DA0`
  copies slot 0's girl/place into a `[0x80, girl, place]` queue record and
  enters state `0x50` (DATE.EXN). Writing slot 0 on the 95/4/23 test save
  (`tools/emu/force_date.py`) gives a real date with Shiori on 4/30.
- **Date-event chooser.** DATE.EXN calls `0x8013272C` at each date step
  (`0x800E7389`/`738A`); the steps seen were 0/15, 0/41, then 1/x. A park
  date reached 1/13 and picked scene 4 by itself. The other three need a
  season and affection ranks the test save lacks, so the tool jumps to the
  scene's call (PC write through the GDB stub) at its step: 1/1 (scene 3,
  place 0), 1/35 (scene 5, theme park), 1/10 (scene 6, pool). The scene
  plays and the date ends normally. The theme-park date asks which ride
  first (DATE_FU text); the forced Ferris-wheel scene doesn't follow that
  choice.
- **SHOUGATU flows.** State `0x52` runs the Christmas-party flow through
  the stage dispatcher `0x8013D180` (stage in `0x800E7389`; stages 6/7/8 are
  Shiori/KG/MI's after-party scenes, their entries 12/36/60). The day-record
  type `0x30` runs White Day (state `0x55`; Ijuin in the hallway, then a
  reply event when a girl gave chocolate; §6u), and type `0x31`
  Valentine's Day (state `0x54`, VALEN.EXN, §6v). A forced type-`0x48` record
  (meeting) with girl 0 returned the game to the title screen: don't force
  it for Shiori. `tools/emu/force_christmas.py` swaps the next weekday's
  state `0x40` for `0x52` and sets stage 6 / girl 0 / scene id 7; with
  `--party` it starts the party itself (stages 0–4, XMAS.BIN, §6t).
- **Overlay entry points** (GEKO `0x8013882C`, DATE `0x8014C0A0`,
  SHOUGATU `0x8013D180`) aren't referenced by any `jal`, data word or
  `lui`/`addiu` pair in the EXE or overlays; how the EXE calls them isn't
  known yet.

**Overlay selection.** The loader switch (§3) is indexed by
`*(u8*)0x800E738E − 0x11` through the jump table at `0x800B19E8`
(0x81 entries). GEKO.EXN is loaded for values `0x45`, `0x46`, `0x48`, `0x49`,
`0x4C` of that index (mapped by following each case to its LBA constant;
cases falling through to a shared default weren't separated).

### 6k. Regular dates (`SERIFU/DATE_FU.BIN`) and choices

Found 2026-10-07 by static disassembly of `DATE.EXN` and the EXE, then forced
museum dates in DuckStation (unpatched and English; testing.md "Testing date
conversations"). All 27 sections are translated in
`translation/shiori_dates.json` (2026-10-08; 471 of 476 strings, the five
pure-punctuation pause lines stay Japanese). Yuko's `DATE_AS.BIN` is in
`translation/yuko_dates.json` (456 of 460; see "Other girls' date files").

**Section table.** `DATE.EXN` holds three parallel 27-entry tables at
`0x8015BDC0` (masters), `0x8015BE2C` (byte lists) and `0x8015BE98` (third
pointers), statically holding Shiori's `DATE_FU.BIN` offsets (code from
`0x80141050` on rewrites them for other girls, like GEKO's event table).
Each section has the EVENT_FU layout (§6j): master → one string list per
part, a parallel `FF`-terminated code byte per string. **All 474 strings are
reached from these 27 sections, each exactly once, and each string has
exactly one pointer.** A section's setup copies its entry to
`0x800CA160/164/168`.

**Places.** The date setup switches on the place `*(u8*)0x800CA2F8` − 1
through the jump table at `0x8015B060` (20 cases, `0x80144A70`–`0x80144BA0`),
each storing one setup function. Place ids are the 1-based outing ids (§6j):

| Section | File range | Strings | Place / use | Setup |
|---:|---|---:|---|---|
| 0 | `0x0`–`0x6A8` | 30 | 7 Art Museum | `0x80134C64` |
| 1 | `0xB48`–`0xD50` | 10 | 10 Bowling Alley | `0x80135620` |
| 2 | `0xF44`–`0x1168` | 8 | 15 Concert Hall | `0x80136340` |
| 3 | `0x1330`–`0x166C` | 15 | 4 Zoo | `0x801344C8` |
| 4 | `0x2414`–`0x26AC` | 17 | 18 Shrine (festival, yukata) | `0x80136A74` |
| 5 | `0x2A78`–`0x2E44` | 15 | 9 Arcade | `0x801353F8` |
| 6 | `0x3B10`–`0x3D38` | 10 | 11 Karaoke | `0x80135804` |
| 7 | `0x3F40`–`0x4178` | 12 | 0 Neighborhood park: talk, ask about her hobbies or favorite places | `0x80133DE8` |
| 8 | `0x4B0C`–`0x4D68` | 8 | 14 Cinema | `0x80135E7C` |
| 9 | `0x4F40`–`0x5020` | 6 | parade invitation, inside the Theme Park date's flow | `0x8013BBF0` |
| 10 | `0x5130`–`0x5324` | 10 | 16 Pool | `0x801366A4` |
| 11 | `0x5514`–`0x5984` | 16 | 6 Planetarium | `0x801349A0` |
| 12 | `0x5E08`–`0x5FB4` | 8 | 17 Beach | `0x80136870` |
| 13 | `0x6170`–`0x6354` | 10 | 5 Botanical Garden | `0x801347B8` |
| 14 | `0x6534`–`0x6C9C` | 30 | 2 Shopping | `0x80135B4C` |
| 15 | `0x71A0`–`0x73BC` | 10 | 19 Skating Rink | `0x80136B70` |
| 16 | `0x7594`–`0x7764` | 10 | 20 Ski Resort | `0x80136D3C` |
| 17 | `0x7958`–`0x7E60` | 21 | 13 Stadium | `0x80135C14` |
| 18 | `0x81F0`–`0x84F0` | 15 | 3 Aquarium | `0x8013426C` |
| 19 | `0x8774`–`0x8964` | 10 | 8 Library | `0x8013518C` |
| 20 | `0x8B4C`–`0xA25C` | 85 | 12 Theme Park | `0x80135A34` |
| 21 | `0xAF94`–`0xB348` | 18 | 1 Kirameki Park (walk) | `0x80133EA0` |
| 22 | `0x18F4`–`0x1EDC` | 36 | end of every date (her verdict, the player's answer) | `0x8013B488`, `0x80140CE0` |
| 23 | `0x3104`–`0x3630` | 35 | meeting at the place (waiting, her being late) | `0x8013AE5C` |
| 24 | `0x4368`–`0x449C` | 10 | seasonal small talk | `0x8013AF1C` |
| 25 | `0x461C`–`0x4900` | 13 | "found out that her hobby is ..." notes (code `04`) | `0x8013B884` |
| 26 | `0x5CCC`–`0x5D3C` | 4 | "let's go home, {P}" | `0x8013B7B0` |

(The place switch, sections 0, 4, 7, 21 and 17, and the part selection of
22, 23, 24 and 26 below were confirmed by forcing them; 9 and 25 statically.) A date runs 23 → 24 (on
certain days) → the place's section → 22 → 26, with an impression thought
after each choice (below). `tools/date_sections.py` prints this table with
part/choice counts and each place's forcing address.

**The date's step machine.** DATE.EXN runs a date as a list of step
functions indexed by the step byte `0x800E738A` (`0x8004284C` advances it;
`0x8007C784` waits for a CD read, then advances). The runner `0x801449D4`
copies the list for the place — jump table `0x8015B0B0` on the place byte
`0x800CA2F8` (0–20) picks one of 21 lists; place 0's is at `0x8015BF50`,
the Theme Park's (104 steps) at `0x8015C738` — and replaces the placeholder
entry `0x80133DE8` with the place's setup for places 1–20. Place 0 keeps it,
so **section 7 is the neighborhood-park date**. The first steps load the
files: step 3 `SERIFU.BIN` (LBA 44870) to `0x80197000`, step 5 the girl's
`DATE_xx.BIN` (`DATE_FU` LBA 44329, 23 sectors) to `0x80198000` and fills the
section tables (`0x80141004` for Shiori), step 7 `TAKU3.BIN` (LBA 44969) to
`0x801A4000` (the impression tables at `0x801A427C`/`0x801A4D2C` are in
it). The parade setup `0x8013BBF0` sits at steps 61, 72 and 74 of the Theme
Park list, so **section 9 is a Theme Park sub-scene** (not forced yet).

**Kirameki Park in spring.** On 4/30 a Kirameki Park date reaches date step
13 right after the "let's go" exchange and plays EVENT_FU scene 4 instead
of the version's remark and choice. Setting its one-shot flag
`*(u8*)0x800E67EF` = 1 before then lets the section-21 part play (seen with
the pond version). **Shopping (section 14)** with the clothes option ran:
part 0 → reply → part 4 ("can I go look?") → pause (part 5) → part 6
(sorry + waiting choice) → reply → ending; which of the later parts
(carrying, cute item, necklace, junk shop) follow other first choices
wasn't traced.

**Arcade and Theme Park, seen 2026-10-08.** The Arcade's version byte picks
its part directly (version 0 → part 2, the "I don't come here much" choice;
1 → part 4, which games); the video/medal action choice (part 1) did not
come up with either. A forced Theme Park date on 4/30 went straight to
"where to next?" (part 9: roller coaster / Ghost House / Ferris wheel), one
ride with its remark, choice and reply, then the ending; the hero show
(parts 1–8) and the parade (section 9) did not come up, and their
conditions weren't traced.

**Neighborhood park (section 7, place 0).** Seen on screen: Shiori's
remark, an unlabelled narration line (`07`), a two-option action choice
(`08`: ask about her hobbies / find out places she likes), a centered
"・・・" pause (`07`), then the hobby note (`04`) as a thought with brackets
drawn by the game, then the ending. The part is 2·mood, set by
`0x8013A898` (a step of the park list): force with
`--at 0x8013A8B0 --reg v0=RANK`.

**Versions of a place.** Fifteen places pick a version byte `0x800CA2FC` in
their setup and the parts-per-version byte `0x8015B658`; `0x801324DC` then
adds version × parts-per-version to the part index `*(s16*)0x800CA148`. The
first read of `0x800CA2FC` in each setup is where `force_date.py --version N`
writes it (`date_sections.py` lists the addresses; checked for places 7, 1
and 13). Shopping, Theme Park, Cinema, Concert Hall and Shrine have no
version byte: they branch on choices.

**Shared sections: which part plays** (found statically, then forced on
screen with `tools/emu/break_set.py` rules; mood = `(r ≥ 2) + (r ≥ 3)` and
band = `(r ≥ 2) + (r ≥ 3) + (r ≥ 4)` for `r = 0x80051A68(girl) & 0x7F`,
lower is better):
- **23 meeting.** At date start `0x801447C4` sets the arrival byte
  `*(u8*)0x8015B654` = 1 (both on time), or 0 (she's late) when
  `*(u32*)0x800E7378 & 3 == 0` and the girl isn't 2; the flow at
  `0x8013F214` sets 2 (the player is late) when the meeting place doesn't
  match (`0x800E69A4`/`69A5`; not traced further). `0x80132564` computes the
  part into `*(s16*)0x8015BF04`: arrival 0 → 2·mood (player waits) then +1
  (her apology); arrival 1 → 6 + mood; arrival 2 → 9 + mood. If the s16 at
  `0x800E6396` (probably the player's Looks) is below 30 (35 for girl 7),
  `0x8013F544` uses part 12 (silence) then 13 (she runs off, the player goes
  home) and the date ends. Forced: arrival 2 / mood 1 → part 10, arrival 0 /
  mood 2 → parts 4–5, `0x800E6396` = 10 → parts 12–13.
- **24 small talk.** `0x8013AF1C`, at the date's first step, by calendar
  day only: part 0 on 3/21 (3/20 in 96), part 1 on 7/23 (95), 7/28 (96) or
  7/27 (97), part 2 or 3 at random on 9/23 (9/22 in 96), part 4 on 12/23;
  other days have none (`0x8013B0D4`). Forced part 0 by jumping from
  `0x8013B0D4` to `0x8013B0E4` with `0x8015BF0C` = 0.
- **22 ending.** `0x8013B488`: part = 3·band + the date's result (s16 at
  `0x800CA234 + 2·*(u32*)0x80122CDC`, 0–2, from the choices) via
  `0x800CA158`; special cases set 10 (`0x800E69DC` ≠ 0), 11 (a repeat of the
  last place), 18/19 (girl 6). The value lives at `sp+0x3A` and is
  recomputed every frame up to `0x8013B6F8`. Parts 12–17 (thanks for the
  anthology the player gave her) come from `0x80140C84`: 12 + mood + 3 if
  year ≥ 96. Forced part 9 (rewriting `sp+0x3A` at every hit).
- **26 going home.** `0x8013B7B0`: part = band (0–3) in `0x8015BF14`.
  Forced band 3 and band 1.
- **25 hobby notes.** Shown after section 7's choice: part = the choice
  (`*(u32*)0x80122CDC` → `0x8015BF1C`), line = `rand % count` in
  `0x8015BF20` (`0x8013AA4C`–); part 4 (she likes a boy) needs the best
  rank and bit 5 of the girl's byte at `+0x1C8`. Seen after a park date
  (place 0) choosing "ask about her hobbies": a part-0 note.

**Code bytes** (per string, as in EVENT_FU): `00` player (『), `01` Shiori
(「), `02` Shiori's reply to the last choice, `03` player choice (a spoken
line), `04` narration, `06` thought, `07` sound or narration line, `08`
action choice (e.g. "praise her yukata / don't"). **`n` marks an empty
option**: in section 4 the player's compliment `0x2450` ends in `nn` and
Shiori's reply `0x2478` is "thanks{q}nn". Seen on screen at the Shrine:
choosing to praise shows the compliment (no trace of `nn`) and her thanks;
choosing not to skips both lines. The picker skips an option that starts
with `n` (`0x80081024`); the renderer drops `nn` as an invalid code. Seven of
the eleven DATE files have the same pair (FU, KA, KG, KI, KY, MI, NI, and
their SPEAKTST copies); AS, HI, KO and SA have no yukata exchange and no
`n` at all (checked 2026-10-08 by searching for 浴衣 and `nn`). No other
script uses `n`. `script.py` decodes it as `{n}` only as a run ending an option,
and the structure check keeps it there.

**Speaking a part: EXE `0x8007EF48(string, code, option, ...)`.** It
`strcpy`s the string to a stack buffer (`sp+0x7C`) and switches on the code
through `0x800B22A8` (20 cases). For a reply (`02`) the loop at
`0x80080F48`–`0x80081020` walks the copy, stepping 1 byte over control codes
(space, `m M A W O F Y p G P S`) and 2 bytes over anything else, and cuts it
at the option-th `q` (or NUL); an option whose first byte is `n` is skipped
(`0x80081024`). The chosen option is then drawn with the label and bracket
by the dialogue renderer `0x80081190`. **The script string itself is never
written**, so several pointers may share one copy of identical text
(`share_identical`, translation-guide). Pair-encoded English is 2 bytes per
pair, both ≥ `0xA0`, so the walk stays in step.

**Choices on screen.** A `03` string's options are shown in a full-width box
without a label, each wrapped in `『』` drawn by the game, **in a shuffled
order** (seen 3-1-2, 1-2-3, ...). The reply is the option *chosen*, not its
position. Option widths: Japanese uses up to 17 characters; the box is about
33 letters wide, so the 28-cell dialogue limit is safe. An option with an
odd letter count shows its pair padding as a space before `』`, so keep
options even.

**Museum (section 0) flow.** 19 parts: five exhibitions × (`01 00` going in,
`01 03` remark + choice, `02` reply), then variant 5 (part 15 going in, then
one of parts 16–18). Setup `0x80134C64` sets the exhibition byte
`0x800CA2FC`: year 97 (`0x800E62BE == 0x61`) months 9–11 → 2, year 97
months 3–5 → 3, year 95 months 9–11 → 4, otherwise 0 or 1 by bit 0 of
`0x800E645B + 0x38·girl`; 2–4 become 5 if that girl's per-exhibition seen
byte (`0x800E645C/D/E + 0x38·girl`) is set. `0x801324DC` adds
variant × parts-per-variant (byte `0x8015B658`, 3 here) to the part index
`*(s16*)0x800CA148`. Variant 5's line is part 16 + mood, added at `0x801392F0` (rank call just
before): affection 48 → `0x6A8`, 200 → `0x688`; forcing `v0 = 0` at
`0x801392F0` showed `0x660`. (`0x80132570` is the meeting's mood, not
this.) The talk runner is EXE `0x80082764`. The
tables `*(0x8015B520)` = `0x801A427C` and `*(0x8015B524)` = `0x801A4D2C`
(15 bytes per girl, loaded from another file) give each choice's
impression level, copied to `0x800CA21C`–`0x800CA230`.

**Other girls' date files (checked 2026-10-08, static).** DATE.EXN's step
that loads the girl's file (`0x8013E7B0`) switches on the date's girl byte
`*(u8*)0x800E69DD` (jump table `0x8015AFE4`, girls 0–9; girl 10 is the
default case `0x8013E94C`). Each case calls a **fill function** that writes
all 81 section-table words as `lui`/`ori` immediates (`0x80141004`
Shiori, `0x80141518` Mio, `0x801419FC` Yuina, `0x80141EE0` Ayako,
`0x801423C4` Saki, `0x801428D8` Yukari, `0x80142DEC` Nozomi, `0x80143300`
Mira, `0x80143814` Yuko, `0x80143D28` Megumi, `0x8014420C` Yumi), then
reads her `DATE_xx.BIN` (FU, KI, HI, KA, NI, KO, KY, KG, AS, MI, SA) to
`0x80198000` by LBA. All files use the same 27-section layout and the same
place setups; `tools/date_sections.py --girl N` simulates the fill
function and lists that girl's sections.

- **Yuko (`DATE_AS.BIN`, girl 8):** all 27 sections valid; they reach
  exactly the 460 strings `dump_dialogue.py` finds, each once. Part counts
  match Shiori's except the Shrine (13 parts vs 15; no yukata pair),
  Shopping (11 vs 20), Library (5 vs 6) and Theme Park (55 vs 57).
  Translated 2026-10-08 (`translation/yuko_dates.json`).
  - **Library version 1 reads past her list.** The setup still assumes 2
    versions of 3 parts. Seen on screen, unpatched and English alike
    (`--version 1`): part 3 (going in), part 4 ("I'm done with the
    library, I'm going home"), then "part 5", which is the word after her
    5-entry master (`0x00FF0001`, code bytes at `0x7798`) with byte list
    `0x1700001C`: an **empty choice box**; ○ on it gives the bad-impression
    thought and the date ends normally. Those words are code-list and table
    bytes the translation never changes, so the English build behaves the
    same. Not checked on real hardware, where such a read could fault.
  - **Her date events (EVENT_AS)** are picked in the date-event chooser
    (`0x8013272C`, Yuko's block at `0x80133618`, girl `0x800E71DF` = 8);
    each fires once at its date step (`0x800E738A`) and sub-step 1:
    Arcade (place 9) in months 3–5, flag `0x800E6823`, step 12 → scene 2
    (a crane-game scene; it took over a forced 4/30 Arcade date, and
    setting the flag to 1 in the meeting rule let the regular part play);
    Theme Park (12) months 6–8 with `*(u8*)0x8015B680` = 1, flag `0x6824`,
    step `0x3C` → scene 3; Concert Hall (15) months 9–11 with
    `*(u8*)0x8015B688` = 10, flag `0x6825`, step `0x11` → scene 4; Skating
    Rink (19) in months 12, 1, 2, flag `0x6826`, step 8 → scene 5; Library
    (8) on 95/12/10, 96/12/8 or 97/12/7 with bit 17 of `0x800E6374`, step
    0 → scene 6. The Arcade case also checks `*(u8*)0x8015B670` and
    `*(u32*)0x80122CDC`; the rank values (`sp+0x31`/`0x33`) some cases test
    weren't decoded. (Shiori's flags are `0x800E67EE`–`0x800E67F1`.)
    The Library's one-shot flag is index `0x3B` (`0x800E6827`). The
    chooser's call sites (each loads the scene into `a0`, then calls
    `0x801326B0`): scene 2 `0x80133684`, 3 `0x801336FC`, 4 `0x80133760`,
    5 `0x801337BC`, 6 `0x80133860`; `force_date.py 8 PLACE … --scene N`
    jumps there. A Theme Park date that takes one ride ends at step
    `0x38` without reaching `0x3C` (the parade steps follow later rides),
    so the parade scene was forced with `--any-step`.
  - **EVENT_AS.BIN** (LBA 44577, 4 sectors, base `0x80198000`, checksum
    trailer, 89 strings) is entries **0–5** of the shared event table (§6j;
    Shiori's are 6–13). Entries 1–5 are scenes 2–6 above (DATE reads them
    at `0x8014D0A4` ff.); entry 0, the staff room, is GEKO's girl-8 scene 1
    (handler `0x80139470`, setup `0x80139640`; a `45 08 01 00` day record
    plays it). SHOUGATU and SHUGAKU load EVENT_AS with their generic
    per-girl loader but read none of entries 0–5 (they use 12/36/60 and
    19/29/48/66). Entry 0 has the in-string label `{>先生}` (§6p).
    Translated in `translation/yuko_events.json` (2026-10-08).
- **The other nine girls** (checked while translating them, 2026-10-10).
  Mio, Yuina, Ayako and Megumi have no Ski Resort date: section 16 is a
  null entry (master and code lists 0) in their fill functions
  (`date_sections.py` reports it as "outside the file, not read"). The 4–9
  strings per girl that the tables reach but `dump_dialogue.py` misses (Mio,
  Yuina, Nozomi, Mira, Megumi, Yumi) are empty placeholder strings: there is
  nothing to translate in them. Their place banners are DATE.EXN's own
  strings (below). Translated in `translation/{mio,yuina,ayako,saki,yukari,
  nozomi,mira,megumi,yumi}_dates.json`; the few pure-punctuation pause
  lines stay Japanese, as in Shiori's and Yuko's files.
- **Location banners** during dates (the spot inside a place, e.g. 並木道
  "Tree-lined Path"; not the 21 place names of §6l, which `date_shared.json`
  patches in their slots): 73 strings, 47 distinct, in DATE.EXN
  `0x28B20`–`0x28E90`, each built once by a `lui`/`addiu` pair and
  `strcpy`'d into a buffer of about 20 bytes. They are too
  short in place, so `tools/repack_words.py` lays the English out again in
  the same region (pair-encoded, NUL-terminated, 2-byte aligned, identical
  names shared) and rewrites each `addiu` immediate: one `bytes` patch for
  the region plus one per reference (`translation/date_banners.json`). The
  tool refuses a region that a data word points into, a string with no
  reader, an address in the middle of a string, or a region crossing a
  `lui` boundary.

**Impression thoughts** after each choice (the player's thought, in levels
from a great impression to a bad one) are not in `DATE_FU`: they are in the
shared `SERIFU/SERIFU.BIN` (§6l), with copies in `SPEAKTST/TEST_OT.BIN`.

### 6l. Shared date lines (`SERIFU/SERIFU.BIN`)

Found 2026-10-08 by dumping the file and statically tracing `DATE.EXN`,
then forced in DuckStation (testing.md, "SERIFU.BIN"). Translated in
`translation/date_shared.json`.

**File.** 4,096 bytes (2 sectors, LBA 44870), checksum trailer, loaded by
DATE step 3 to `0x80197000` for every girl's date (§6k). 48 strings, each
with exactly one pointer; 2,324 bytes of string space in 12 gaps. The rest
is section lists, code bytes and zeroed work areas (`0x300`–`0x44F`,
`0x79C`–`0x9B7`, `0xB14`–`0xBDB`, `0xEB8`–`0xFFB`: 24-byte records filled at
run time; the pointer runs at `0x420`, `0x94C`, `0xBBC`, `0xFC0` point into
them, not at text). Other `SERIFU` files load at the same address, so words
in other overlays that point into `0x80197xxx` belong to those files.

**Section table.** `DATE.EXN` holds three parallel 4-entry tables at
`0x8015BD90` (masters), `0x8015BDA0` (code-byte lists) and `0x8015BDB0`
(third pointers, into the work areas), the same layout as DATE_FU's (§6k):

| Sec | Strings (file) | Count | Codes | Content | Setup / selector |
|---:|---|---:|---|---|---|
| 0 | `0x0`–`0x260` | 12 | `06` | concert blurbs ("X is a ... band"), one per concert, in the order of the EXE concert-name table (`town_news.json`: KNM Symphony, Chisa Morita, Chage & Aska, WIZARD, Riko Kodama, XeXeX, KNM Symphony, Bees, SNACK, KNM Symphony, prf, Rinsu) | `0x8013BAD4`: line = byte `0x8015B688`, set by the Concert Hall setup `0x80136340` (by date); confirmed by forcing 0 and 11 |
| 1 | `0x454`–`0x6EC` | 18 | `00 06 08 03 07` | the player alone at the meeting place: she's late, "did I get the place wrong?", the choice of where to go, or she never comes | `0x8013EFA0` (below); part in s16 `0x8015BF3C` |
| 2 | `0x9B8`–`0xAA8` | 7 | `04` | impression thoughts after a choice, levels 0–4 (great → bad), then two "but my lie was exposed: I can't really swim / skate" lines | `0x8013B174`: line = s16 at `0x800CA22C + 2·choice` (the impression level copied from `TAKU3.BIN`, §6k); forcing all three to N there once shows level N (seen 0 and 1). The swim lie line followed the Pool boast option on screen; `0x8013B208` is a second caller, presumably the lie lines (not traced) |
| 3 | `0xBDC`–`0xE40` | 11 | `06` | movie blurbs, one per film, in the order of the EXE movie-name table (`town_news.json`: I'm Doing It, Forrest Gump, Summer Saw, Fungaa, Kanpanman, Sleep Fist II, Love Melody, Speed King, BANPO, The Mask, Love and Youth) | `0x8013B964`: line = byte `0x8015B684`, set by the Cinema setup `0x80135E7C` (by date); confirmed by forcing 3 and 6 |

Codes `04` and `06` are drawn as the player's thought with **both brackets
drawn by the game** (seen on screen in the English dates: `（…。）` around
strings that contain neither), so English gets no parentheses. An odd
letter count on the last line shows its pair padding as a space before the
game's `）` ("a bad impression. )", seen), so thoughts end on an even run. Each blurb
and impression section is a single part whose line is chosen by the value
above; all four go through the talk runner `0x80082764`, which copies the
string before cutting it (`share_identical` is safe, as in §6k).

**Section 1, the missed meeting** (`0x8013EFA0`, a step of every date).
Parts and codes:

| Part | Strings | Content |
|---:|---|---|
| 0 | `0x454` `00`, `0x474` `06`, `0x4A4` `08` | "{G} isn't here yet" / "late… did I get the place wrong?" / action choice: "it was here" or `{A}` |
| 1 | `0x4D4` `00` | "no, it was here; I'll wait" |
| 2 | `0x508` `00` | "let's go to `{A}`" |
| 3 | `0x520` `00`, `0x540` `06`, `0x570` `03` | as part 0 with three options: here, `{A}`, `{M}` |
| 4–6 | `0x5B0`, `0x5E4`, `0x5FC` `00` | wait here / go to `{A}` / go to `{M}` |
| 7 | `0x614` `06`, `0x630` `00` | "{G} never came" / "oh well, home" |
| 8 | `0x650` `00`, `0x670` `06`, `0x694` `07`, `0x6D0` `06`, `0x6EC` `00` | stood up: waiting, the centered "・・・" pause, she never came, home |

The function copies a 21 × 33-byte place-name table from `DATE.EXN`
`0x8015B9DC` (file offset `0x299DC`; index = place id 0–20 as in §6k:
近所の公園 … スキー場) to the stack (the `0x2D6`-byte loop at `0x8013EFB8`),
then:
- If the girl's rank (`0x80051A68(girl) & 0x7F`, read at `0x8013F008`) is
  4, part 8 plays (stood up) and the step skips ahead (`0x738A` += `0x24`).
- Otherwise it reads the meeting bytes: `0x800E69A4` = **where the player
  went**, `0x800E69A5` = **the agreed place**, `0x800E69A6`/`69A7` = the
  other places the player half-remembers (`0xFF` = none; the main loop asks
  "where were we meeting?" on the date day, `main_screen.json`). If the
  player is at the agreed place (and the arrival byte `0x8015B654` is 1),
  or `69A6` is `0xFF`, the normal meeting runs (`0x738A` += `0x11`).
- On a mismatch, `{A}` (`0x800CA25C`) gets `69A6`'s name and, when `69A7`
  isn't `0xFF`, `{M}` (`0x800CA280`) gets `69A7`'s and part 3 (three
  options) replaces part 0. A candidate equal to where the player stands is
  replaced by the agreed place, so the right answer is always offered.
  Names are `strcpy`'d from the table (stride 33, `0x8013F0C0`).

Forced on screen (2026-10-08, testing.md "SERIFU.BIN"; this corrects the
first, static reading, which had `69A4`/`69A5` swapped): staying ("it was
here") or a wrong place leads to part 1/4 or 2/5/6, then part 7 ("she never
came"). Back home **an answering-machine message** from the girl follows
("ひどい事するのね…"); it is in `EXEDIR/TEL.EXN` (§6m), not here. Being stood up (part 8) ends the same way.
Choosing the agreed place goes there and continues as the player-late
meeting (§6k arrival 2), and **the date then takes place at the agreed
place**, not the appointment's original one (a forced museum date became a
Kirameki Park walk).

**The place-name table is the only source of `{A}`/`{M}` here.** It's read
only by this function (the one reference to `0x8015B9DC`). Every slot is the
Japanese name followed by NULs up to 33 bytes, so the in-place budget
(original + NUL + padding to 4 bytes, AGENTS rule 5) is often below the
English: 海 allows 2 letters, 神社 4, 遊園地/図書館/動物園/プール 6. Fitting
"Beach" or "Theme Park" needs the whole 33-byte record (the bytes after each
name are NUL up to the next record, and `strcpy` stops at the first NUL):
`date_shared.json` writes them with `"slot": 33` (translation-guide). The same function family at `0x80149D04` copies a second
93 × 33-byte table at `0x8015D108`: birthday-present item names, a separate
job.

`{A}` and `{M}` are inserted by the renderer from those buffers; a
pair-encoded name keeps its pairs (§6e), and an odd-length name ends in its
padding space.

### 6m. Phone calls (`EXEDIR/TEL.EXN`)

Found 2026-10-08 by dumping the overlay, listing its code's string
references (`tools/code_strings.py`), and calling Shiori, Yoshio and Ijuin
in DuckStation. Translated in `translation/phone_calls.json`.

**File.** Overlay, 196,608 bytes at LBA 39434, base `0x80132000`, checksum
trailer. Opened from the main loop's phone icon (holiday screen; Down
×8 from the first icon). Its text sits in two areas that work differently:

- **Data area `0xE5F0`–`0x14F0C`** (470 strings): the call scripts. Strings
  are followed by lists of pointers to them, one list per exchange; a
  12-entry list is indexed by girl (Shiori, Mio, Yuina, Ayako, Saki, Yukari,
  Nozomi, Mira, Yuko, Megumi, Yumi, then Ijuin), an 11-entry list by girl
  without Ijuin, and 13-entry lists probably by mood or day. Between the
  lists are tables of 4-byte records (`xx 0x 00 yy`, e.g. `5a 00 00 02`),
  and some strings start right after such a record, without a NUL.
  `dump_dialogue.py` treats a byte below `0x40` (other than the `0x20` line
  break), or an aligned word ending `00 00 xx`, as a string start for this
  reason. Every one of these strings has a pointer and none is addressed by
  code, so the block is repacked like a SERIFU file; 8 strings have two
  pointers (shared answers).
- **Code area `0xC430`–`0xE4F4`** (219 strings): addressed directly by the
  code (`lui` + `addiu`), so they stay in their own slots (the patcher keeps
  code-referenced strings in place). They're printed one line at a time
  (`0x80051010(text, line, speaker)`; speaker `13` = the callee, `15` the
  player, `31` a thought, `47` a sound, `10` Yumi), a whole box at a time
  (`0x80050E8C`), or are **fragments the code concatenates** with
  `strcpy`/`strcat` (`0x800AE0F0`/`0x800AE100`) into a stack buffer:
  - the player's greeting to Yoshio: "もしもし、" + player name + "ですけど。";
    Yoshio's reply "おっ、" + name + "か。";
  - the invitation (`0x80136A80`–): month digits (EXE table `0x800B3288`,
    full-width) + 月 + day digits + 日 + "に、 " + place name (EXE table
    `0x800B342C`, already English via `outings.json`) + "へ 行かない？";
    the confirmation adds "の前で 待ち合わせということで。" and the
    player's "やったー。 " + date + "が、楽しみだぜ。 ";
  - Yoshio's girl info: name + "、" + name + "‥‥と。"; the request
    name + "の" + "ことについて"; the missed-date thoughts
    "しまった！！今日は、 " + name + "と デートの約束があったんだ。）" and
    "そうかっ！ " + name + "は、 怒って来なかったのか。）".

  In English the fragments are written as pieces of one sentence ("4／30, would
  ⏎Theme Park⏎work for you?"). 月 became "／" and 日 ", ".
- `0x80050DFC(text)` sets a custom speaker label: 留さん (Tome, the
  fireworks man), 部長 (the club captain), and Yoshio's label for his own
  lines. 自宅 ("Home") is a location banner.
- The Yoshio menu ("ask about the girls / date spots") is drawn by
  `0x80050D78`; the girl-info card labels (`0xE478`–`0xE4BC`) by
  `0x8004E788` at fixed x positions. The card's label column is narrow:
  "BWH." and "Notes" overlapped the colon the game draws, so they became
  "B W H" and "Memo". The card's values (sign, blood type, club, notes) come
  from `FUKUTEST/JOHO.NBN` and are still Japanese.
- `0xCED4` ("くそ、次こそ絶対 誘ってみせるぜ。）") has no reference
  anywhere: unused, translated anyway.

**The phone book** lists full names from the EXE table at `0x72C80`
(§6e). That table's first entry, 藤崎詩織 at `0x72C80`, wasn't in
`character_names.json` (the pointer table at `0x72D38` starts one entry
earlier than documented before); it's now "S. Fujisaki", and the full-name
pool is 184 of 184 bytes. Only a fresh boot shows EXE changes: a save state
keeps the EXE it was made with in RAM.

**Calls seen** (2026-10-08): Shiori answers, the player introduces himself
("Um...⏎This is {P}."), her greeting by mood, then the date picker ("Choose
a day / place for the date.", the date-spot book), the assembled
invitation, her answer, the confirmation and goodbye, "Click.", then the
player's thoughts. A missed date (§6l) is followed at home by the
answering-machine message (data area, one list per girl × 3 moods) and
the player's realization.

### 6n. Walking home from school (`SERIFU/GEKO.BIN`)

Found 2026-10-08 by tracing `GEKO.EXN` and the EXE's day handler, then
forced in DuckStation (`tools/emu/force_walk.py`, testing.md "Walking
home"). Translated in `translation/walk_home.json`.

**Trigger.** Day record type `0x44` (`44 GIRL 00 00`, the girl in byte 1)
in the event queue (§6j): the handler `0x80072030` enters state `0x59`
(GEKO.EXN) if the girl has been met (bit 1 of `0x800E6448 + 0x38·girl`),
unless the previous record was type `0x28`/`0x47` or `0x800E6375 & 0xF ==
3`. GEKO.EXN serves several states: `0x5A` (record type `0x46`) is a girl
asking the player out for Sunday, from `SERIFU/G_INVITE.BIN` (§6o); `0x5D` (type `0x45`) the special events (§6j). The weekly picker
`0x80070850` writes the type-`0x46` records; who writes type `0x44` wasn't
traced. The walk's entry is `0x80132244`: substate `0x800E7389` 0 runs the
step list `0x80144C5C` (the walk), 1 the list `0x80144D40` (the talk on the
way).

**File.** 73,728 bytes at LBA 44744 (36 sectors), base `0x80197000`,
checksum trailer. 1,011 strings (492 distinct texts: the same lines recur
across girls), all reached from 12 sections. Three parallel 12-entry tables
in GEKO.EXN at `0x80144BA0` (masters), `0x80144BD0` (code-byte lists),
`0x80144C00` (third pointers), the EVENT_FU layout (§6j). The section isn't
the girl id: the switch at `0x801327AC` (jump table `0x80144724`) maps
girls 0–10 to sections **1, 5, 2, 3, 9, 6, 7, 4, 0, 8, 11** (Shiori, Mio,
Yuina, Ayako, Saki, Yukari, Nozomi, Mira, Yuko, Megumi, Yumi), and section
10 is the player's own thoughts (set up for every walk at `0x801326D4`).
`tools/geko_sections.py --strings [--girl S]` lists them.

**Parts** (each girl's section, ~40 parts; s16 part index at `0x80144C3C`,
read through `0x800CA134` like DATE's):

| Parts | Content |
|---|---|
| 0 | (section 10) "Phew, what a long day" thought |
| 1–5 | she waited for the player: invitation + action choice (`08`), accepted (2, 3 "{G} and I had a nice walk home"), turned down (4, 5 / section 10 regret thoughts) |
| 6–11 | the player spots her and calls out; `0C`+`0D` "Oh, {P}." + "Heading home?" share one box; his choice; she agrees (8) |
| 12–17 | same, but she has other plans (14) |
| 18–21 | she runs off ("‥‥‥‥‥。"), the player wonders if he hurt her |
| 22 | "And then..." (code `07`) |
| 23–38 | the talk on the way, one per topic: exams, culture festival (24–27 by club), sports day, school trip (29–30), New Year, her birthday, summer/winter/spring break, moving up to 2nd/3rd year, graduation |
| 39 | "We talked about things like that on our walk home" |
| 40–42 | Saki only: Koshien / National Stadium / future (club manager lines), Mira only: she parts at a corner (40–41) |

The opening is chosen by the girl's rank (`0x80051A68`, §6j) at
`0x801331A0`: base part 0 for rank 0/1, +6 for rank 2, +12 for rank 3,
+18 for rank 4 (or flag byte `0x80144C58`). The talk on the way only runs
when a topic is pending: byte `0x80144C50` (0 = none) is proposed from the
calendar by `0x80132A4C(topic)`; the talk's part is 22 + the topic id
(`0x80133F94`). Forced: ranks 0, 2, 3, 4 and topics 1 (exams) and 12
(winter break) by `force_walk.py --rank R --topic P`.

Code bytes as in EVENT_FU: `00` player, `01` girl, `03`/`08` choices, `06`
thought (the game draws both brackets), `07` narration, `0C`/`0D` two girl
strings in one box, `09` and some empty strings (`0x11CC8`–`0x11EB8`) are
placeholders. `{M}` in the culture-festival lines is the player's club.
Oddities: Mira's part-7 choice (`0x68F0`) separates its two options with a
line break instead of `{q}`; on screen it shows as two normal options like
the others (the choice box splits on line breaks too), so the English keeps
the line break. Shiori's lines use 詩織 instead of `{G}` in three places.

### 6o. A girl asks the player out (`SERIFU/G_INVITE.BIN`)

Found 2026-10-08 the same way as §6n. Translated in
`translation/invitations.json`.

**Trigger.** Day record type `0x46` (`46 GIRL ...`): the handler
`0x80072164` enters state `0x5A` (GEKO.EXN) unless appointment slot 0
(`0x800E67CC`) is already active. The weekly picker `0x80070850` writes
these records (once a week at most). `force_event.py GIRL 0 --type 0x46`
forces one; no met check was seen.

**File.** 32,768 bytes at LBA 44835 (16 sectors), base `0x80197000`,
checksum trailer, 351 strings in 13 sections from GEKO.EXN's three
parallel 13-entry tables at `0x80147630` (masters), `0x80147664` (code
bytes), `0x80147698` (third pointers). The switch at `0x80143804` (jump
table `0x80144B68`) maps girls 0–10 to sections **1, 5, 2, 3, 10, 6, 8, 4,
0, 9, 12** (note Saki 10, Nozomi 8, Megumi 9, unlike GEKO.BIN); section 11
is the player's thoughts after turning her down (loaded at `0x80143FB0`),
and section 7 isn't selected by any girl id (its strings are mostly shared;
translated anyway). `tools/geko_sections.py --invite` lists them.

**Parts** (each girl): 0 her greeting, "are you free this Sunday?" and the
player's choice (free / busy); 1–19 her invitation for place 2–20 (the
outing ids of §6j: shopping, aquarium, zoo, botanical garden, planetarium,
art museum, library, arcade, bowling, karaoke, theme park, baseball,
wrestling, cinema, concert, pool, beach, skating, skiing); 20 the
player's yes/no; 21 her reply and "Meet at {M}?"; 22 the player's "this
Sunday" thought; 23 her reaction when refused. Some girls have no line for
some places (they don't invite there). Yukari's parts 16 and 17 are the
beach and the pool, swapped against everyone else's (original data, left
as is).

**`{M}` here is the meeting place**, from a 19 × 33-byte table in GEKO.EXN
at `0x80147988` (file `0x15988`: ショッピング街, 水族館の前 … スキー場の前,
place 2–20), copied whole (`0x273` = 19 × 33 bytes) at `0x80142E0C`.
Translated with `"slot": 33` ("the zoo gate", "the arcade", ...).

### 6p. First meetings (`SERIFU/G_APPEAR.BIN`)

Found 2026-10-08 by static tracing of `SHOUGATU.EXN` and the EXE, then
forced in DuckStation (`tools/emu/meet_run.ps1`, testing.md "First
meetings"). Translated in `translation/meetings.json`.

**Trigger.** Day record type `0x48` (`48 GIRL SCENE 00`): the EXE's handler
`0x80072210` enters state `0x5B`, served by **SHOUGATU.EXN**. Its loaders
`0x80137A04`/`0x80137A5C` read `G_APPEAR.BIN` (LBA 44797, 16 sectors,
32,768 bytes, checksum trailer) to `0x80197000` and store the record's girl
in `*(u8*)0x80144E10`; the scene byte (`*(u32*)0x80122CD0`) is copied to
`*(u8*)0x80144E14` (`0x801376F8`) and picks the girl's **variant**.
`force_event.py GIRL SCENE --type 0x48` forces one. The switch at
`0x80137204` (jump table `0x80143730`) maps girl ids 1–8 and 10 to a
handler (`0x801398F0` Mio, `0x80137FF0` Yuina, `0x80138B40` Ayako,
`0x8013A950` Saki, `0x8013A190` Yukari, `0x8013A500` Nozomi, `0x801391D4`
Mira, `0x80137BB0` Yuko, `0x8013AF10` Yumi); Shiori (0) and Megumi (9) go to
a stub (`0x80046500`), and a forced Shiori meeting returns to the title
(§6j). Yuko's handler: variants 0–2 run one step list with part =
variant × 3 (the three collisions, `0x80137F70`), variant ≥ 3 another (Yoshio
introduces her). Other girls' variant logic wasn't traced; in the forced
runs Ayako's variant 0 played parts 6–7 and Yuina's variant 2 the lab with
the Computer Club branch (presumably by the player's club).

**Sections.** A fill function (`0x80136F90`, the same values as the static
table) writes three parallel 9-entry tables at `0x80144D90` (masters),
`0x80144DB4` (code-byte lists), `0x80144DD8` (third pointers), the EVENT_FU
layout (§6j). Section = 0 Yuko, 1 Yuina, 2 Ayako, 3 Mira, 4 Mio, 5 Yukari,
6 Nozomi, 7 Saki, 8 Yumi (each confirmed by a forced meeting). The nine
sections reach 416 strings, each once; `dump_dialogue.py` used to find 408
(below). `tools/geko_sections.py --appear [--strings]` lists them. No
choices in this file. Codes: `00` player, `01` girl, `06` thought (both
brackets drawn by the game), `07` narration or sound, `09` the collision
sound (ドン), `0A` Yoshio (his own label), `0C`/`0D` two girl strings in one
box. `{F}` is the player's full name (まま for the test save), `{p}` the
short name and `{P}` the name with a suffix; in Yumi's scene `{P}` uses
SHOUGATU's format `%sさん` (`0x11890`, `sprintf` at `0x8013B0C0`), elsewhere
君. `{m}` (Yoshio to the player) showed ま.

**Speaker labels inside a code-07 string.** The EXE's speak function
(`0x8007EF48`, code-07 case `0x8007F030`) checks the string's first byte:
`>` copies the next 4 bytes as a label (`sprintf "%s "`, drawn by
`0x8004E788` at x −0x78), draws 「 at −0x56 and the text from byte 5 at
−0x48; `<` the same with （ and ）(`0x800B2034`); `-` takes 6 bytes (label
at −0x80, text from byte 7); `+` takes 2 bytes (label at −0x70). G_APPEAR
uses `>部長` (the drama-club captain, Mio's section) and `-？？？` (Yumi
before she gives her name). `dump_dialogue.py` rejected these 8 strings
until `script.py` learned the prefix (2026-10-08): it's written `{>部長}` /
`{-？？？}` at the start of the string, and the English label is padded to
the same byte count (`{>Capt}`, `{-???}`, one byte per letter); the label
takes no room on the text's line. Other files may have the same prefixes
(EVENT_OT.BIN has `-女生徒`); re-dump before translating them.

**Fixed sound strings.** After the prefixes, the code-07 case compares the
whole text with fixed strings: そして… and ピンポーン are drawn lower and
indented (x −0x28); ガチャ, カチャ, ガラッ, ごそごそ get colour argument 2,
ジロジロ and ドン colour 1; anything else the caller's colour at the same
x. The code-09 case (`0x8007F6A8`) does the same for ドン. So a translated
sound keeps its place but may change colour (on screen "Bonk!" showed in
the default pink; the original ボカ isn't special either). Earlier files
already translate these sounds ("Click.", "And then...").

**Words in SHOUGATU.EXN.** The meeting code `strcpy`s a speaker label and
a **location banner** (shown top left as the scene opens; the box sizes to
the text) from in-place strings at file `0x11760`–`0x118A0`: 女生徒 (Yuko's
label before her introduction, to `0x800CA188`) and 廊下, 教室, 実験室, 中庭,
美術室, 音楽室, 図書室, 演劇部, グランド, 近所の公園, プール, 学校前 (to
`0x800CA19C`), one copy per use. Translated in place in `meetings.json`
(4- and 6-byte originals allow 6 letters, グランド and 近所の公園 10).
`tools/code_strings.py SHOUGATU.EXN --range 0x11600 0x11a00` lists them
with their callers.

### 6q. A girl welcomes the player to her club (`SERIFU/NYUBU.BIN`)

Found 2026-10-08 by static tracing of `KANGEI.EXN` and the EXE, then forced
in DuckStation (`tools/emu/force_club_welcome.py`, testing.md "Club
welcome"). Translated in `translation/club_welcome.json`.

**KANGEI.EXN serves three main states** with different entry points (the
EXE's overlay-entry switch, jump table `0x800B1BEC` indexed by state −
0x11): `0x60` → `0x80132000` (this scene), `0x5F` → `0x80132FF8` (the
training camp: GASSHUKU.BIN / GASSH_FU.BIN and the NOZOKI peeking event),
`0x72` → `0x80141280`. The day handler enters `0x5F` for record type
`0x42` (a forced one on 4/25 started the camp: "合宿所に着いたぞ") and
`0x72` for type `0x20` (a forced one started the sports day, 体育祭).
KANGEI also has loaders for G_BIRTH.BIN and P_BIRTH.BIN (`0x80138CE4`,
`0x80138D1C`), not traced to a state. (The older "loader switch at
`0x800B19E8`", §3, is the overlay-load table; the entry table is separate.)

**Trigger.** State `0x60` is set in `0x80077908` (reached through a
function table at `0x80076FAC`, not by `jal`): on a weekly club day with
the player in a club (`*(u16*)0x800E6374 >> 12` ≠ 11), `0x80053564(club)`
returns the girl in that club, stored as the scene's girl `0x800E69DD`, and
her byte `0x800E6280 + 0x38·girl + 0x1CA` gets bit 2 (seen once). Other
conditions there (a byte `0x800E62C1` = 6, a day-record girl of 4, the
day count `0x800E62C2` < `0x2DA`) weren't decoded.

**File and sections.** 6,144 bytes at LBA 44860 (3 sectors), base
`0x80197000`, checksum trailer, 93 strings, no choices. The step list at
`0x801399B0` (21 steps) loads it at step 3 (`0x801324D8`), and `0x80132090`
fills three parallel 8-entry tables at `0x80139950` (masters, code lists,
third pointers; the EVENT_FU layout, §6j). `0x8013260C` picks the entry by
girl (jump table `0x80139668`): girls 0–6 (Shiori, Mio, Yuina, Ayako, Saki,
Yukari, Nozomi) → sections 0, 3, 1, 2, 6, 4, 5; any other girl → section 7,
a basketball-team line ("バスケ部に入部してくれたんですね"). Which girl, if
any, reaches section 7 in normal play wasn't found; forced with girl 10 the
label showed Yumi. `tools/geko_sections.py --nyubu` lists the sections.
The part (`*(s16*)0x800CA148`) is chosen at `0x80132A00`–`0x80132C0C` from
the player's club and the girl's flags (`0x800E6448 + 0x38·girl` bit 2:
whether he already knew she was in the club, giving "so you joined" vs.
"so you're in this club").

**Backgrounds by club.** Step 9 (`0x80132C24`) picks the background's LBA
for the girl; Shiori's and three other cases index a table by the
player's club. With no club (11) Shiori's lookup reads past her 11-entry
table, step 10 waits forever for a CD read, and the box stays empty
(unpatched too). Natural play can't reach that (the scene needs a club),
so the forcer has `--club`.

**Codes.** `00` player, `01` girl, `0C`/`0D` "Oh, {P}" and her greeting in
one box. `{P}` is the name plus the girl's suffix (君 or さん).

### 6r. The player's birthday (`SERIFU/P_BIRTH.BIN`)

Found 2026-10-08 by static tracing and a natural trigger in DuckStation
(`tools/emu/force_birthday.py`, testing.md "The player's birthday").
Translated in `translation/birthday.json`.

**Trigger.** The player's birthday is bits 0–3 (month) and 4–8 (day) of
the u32 at `0x800E6378` (1/1 on the test save; Shiori's is the same format
at `0x800E644C`, §6j). Writing 4/25 on the Sunday 95/4/23 state makes the
scene play by itself on Monday, in **GEKO.EXN** (main state `0x56`). It is
not only KANGEI's: GEKO, KANGEI, DATE and SHOUGATU each contain a P_BIRTH
loader (GEKO `0x8013448C`, KANGEI `0x80138D08`) and their own copy of the
section tables (filled by GEKO `0x80134F84`, KANGEI `0x80137B90`), so the
scene runs in whichever overlay serves that day. All copies point into the
same file; the translation only moves strings inside it.

**File.** 6,144 bytes at LBA 44867 (3 sectors), loaded to **`0x801B0000`**
(G_BIRTH.BIN loads to the same address), checksum trailer, 79 strings.
13 sections: 13 masters, 13 code lists and 12 third pointers. Girl →
section through each overlay's switch (KANGEI's jump table `0x80139928`):
0 Shiori → 1, 1 Mio → 6, 2 Yuina → 3, 3 Ayako → 4, 4 Saki → 10, 5 Yukari
→ 7, 6 Nozomi → 8, 7 Mira → 5, 8 Yuko → 0, 9 Megumi → 9, any other girl
→ 12 (Yumi's lines); section 11 is "nobody gave me a present". Section 2,
a classmate calling "おーい、{p}、女の子が来てるぜ" (code `07`), is read
only by KANGEI's flow (`0x801389AC`), probably a birthday during the
training camp; not seen.

**Who brings a present.** The selector (GEKO `0x80134840`–`0x80134950`,
KANGEI `0x80138F88`) loops over met girls (bit 1 of `0x800E6448 +
0x38·girl`) and keeps the one with the best rank (`0x80051A68(g) & 0x7F`,
ties by the scores `0x80052C88`/`0x80052648`); she comes only if that rank
is below 2 (GEKO also needs bit 3 of `0x800E699E` clear), else section 11.
The forcer sets the girl and rank at the check (GEKO `0x80134930`: `fp`,
`t7`; KANGEI `0x8013907C`: `s7`, `t5`). Both addresses are other code in
the main-screen overlay, so it polls RAM for the overlay's code bytes
before arming the breakpoint. Note: `0x800B6D40` is the LBA of the **last
CD read**, not of the loaded overlay; right after an overlay loads a data
file it no longer identifies the overlay.

### 6s. The girls' birthdays (`SERIFU/G_BIRTH.BIN`) and the gift names

Found 2026-10-08 by static tracing and DuckStation runs
(`force_birthday.py --her/--as`, testing.md "The girls' birthdays").
Translated in `translation/girl_birthdays.json`.

**Trigger.** A girl's birthday (u32 at `0x800E644C + 0x38·girl`, bits 0–3
month, 4–8 day; Shiori 2/3 on the test save, `0xE2`) set to an upcoming
school day makes her birthday scene play that day in GEKO.EXN, for a girl
the save has met. Setting only the met bit (bit 1 of `0x800E6448 +
0x38·girl`) for an unmet girl didn't: the game queued her first-meeting
scene (G_APPEAR, §6p) instead, and no birthday. The birthday check isn't in
GEKO (no read of `0x644C` there); the EXE, DATE, KANGEI, SHOUGATU and
SHUGAKU read the field (`0x80052DA4(who, month, day)` is the EXE's
"is it this person's birthday" test, who 0xF = the player). Not traced.

**File.** 45,056 bytes at LBA 44813 (22 sectors), base `0x801B0000` (same
as P_BIRTH, §6r), checksum trailer. 13 sections from GEKO's fill
`0x80134D10` (tables `0x80144F10`: 13 masters, 13 code lists, 12 third
pointers); they reach 584 pointers, 582 strings the dumper finds plus two
empty `09` placeholders (`0xAC60`, `0xAC64`, parts 27 and 30 of section 11).
GEKO's switch `0x801361D4` (jump table `0x801448A0`): girl 0 Shiori → 1,
1 Mio → 5, 2 Yuina → 2, 3 Ayako → 3, 4 Saki → 10, 5 Yukari → 6, 6 Nozomi →
8, 7 Mira → 4, 8 Yuko → 0, 9 Megumi → 9, 10 Yumi → 12; section 11 is the
gift choice lists and section 7 a copy of Nozomi's (no girl id maps to it).
Each girl's parts: 0 "today is {G}'s birthday", the give/skip action choice
(`08`); 1 skip; 2–3 "what should I get her?" and "I'll go with {A}"; 4–12
the meeting by rank (four greetings); 13/15/17 her reaction (loved / fine /
disliked) with 14/16/18 the player's thought; Shiori, Yuina and Nozomi
also have 19–35: calling her out on a holiday (no number known, three
answers by rank, "Click.", meeting at home or the park, the hand-over), the
phone greeting by rank, and "she's not home". The gift choice is one part
of section 11 (three options, shown shuffled; which part each girl gets
wasn't traced: Shiori's run listed CD/handkerchief/earrings, part 0, and
Yuina's perfume/CPU book/whip, part 6).

**`{A}` is the chosen gift's name**, from a 99-record × 33-byte table
(`クラシックのＣＤ`, `ハンカチ` …; records 90–92 empty) that six overlays
carry identically: DATE `0x2B108`, DATE2 `0x8878`, GEKO `0x131FC`, KANGEI
`0x8570`, SHOUGATU `0x120C0`, SHUGAKU `0x91AC` (file offsets). All six are
translated with `"slot": 33`, using the same English as the gift options.
BUNKAKEN, BUNKASAI and GYOZI have **different** tables at the same layout
(only the first 9 or 42 records match; e.g. GYOZI's 料理の鉄人ビデオ全４巻
without お); they belong to other events and are left for those files.

**Location banners** in GEKO (`0x12710`–`0x12864`, strcpy'd like
SHOUGATU's, §6p): 校門前, 近所の公園, 玄関, 廊下, 自宅前, the club rooms,
グランド, プール, 体育館, and two プルルルルル (phone ringing) strings
drawn by `0x8004E788`. Translated in place in `girl_birthdays.json`; they
also show in walk-home and other GEKO scenes.

### 6t. The Christmas party (`SERIFU/XMAS.BIN`)

Found 2026-10-08/09 by static disassembly of SHOUGATU.EXN and forced
parties in DuckStation (`force_christmas.py --party`, testing.md "The
Christmas party"). Translated in `translation/christmas.json`.

**File.** 28,672 bytes at LBA 44988 (14 sectors), base `0x80197000`,
checksum trailer. SHOUGATU loads it at `0x8013D7BC` (`0x80046318(0xE,
0x80197000, 44988)`) and fills the section tables at `0x8013C070`: 13
masters at `0x80145AD0`, 13 code lists at `0x80145B04`, 13 third pointers
at `0x80145B38` (the dumper's six rejected "no Japanese text" targets are
those third records). Sections (EVENT_FU layout, §6j): 0 Yuko, 1 Shiori,
2 Yuina, 3 Ayako, 4 Mira, 5 Mio, 6 Yukari, 7 Nozomi, 8 Megumi, 9 Saki, 10
the present exchange, 11 the arrival, Ijuin's speeches and the lonely
evening at home, 12 Yumi (`tools/geko_sections.py --xmas`). They reach 359
pointers: the 358 dumped strings plus an empty string at `0x6C44`
(section 10 part 32, Yumi's 1995 present: she isn't at school yet).

**Flow.** Main state `0x52`; SHOUGATU's stage dispatcher `0x8013D180`
(jump table `0x801438E0`, stage `0x800E7389`, step `0x800E738A`):
- **Stage 0, arrival** (`0x8013D660`; section 11 parts 0–8). The count of
  earlier parties is bits 9–11 of `0x800E66E8`. The butler (label 黒服,
  the first year; 外井 Sotoi later, strcpy'd from SHOUGATU `0x1194C` /
  `0x11954` into the label buffer `0x800CA188`, girl id 12) lets the player
  in politely when `0x800E6396` (probably Looks, §6k) ≥ 70 + 30·count
  (−10 from the third party). Otherwise, when the stat `0x800E638E` ≥
  150 + 25·count, Sotoi is "dazzled by the physique" (parts 4–5, the first
  time) or "you've come again" (part 7, when bits 9–11 of `0x800E6758`,
  the times he did this, are nonzero; `0x8013D92C` counts them up).
  Otherwise the player is turned away (part 3) and spends the evening
  alone (parts 19–21).
- **Stage 1, Ijuin's speech** (`0x8013DDD0`): part 9 + 3·count of
  section 11 (welcome, "did you say something?", the cocktail glass). The
  label 伊集院 comes from SHOUGATU `0x11960`/`0x11968`; the banners
  伊集院邸 (`0x11940`) and パーティー会場 (`0x11970`) go to `0x800CA19C` /
  `0x800CA1DC`.
- **Stage 2, mingling** (`0x8013E330`): Shiori first (section 1; part 0,
  or 4 when the mood call `0x80051A68` returns 4), then two random girls
  1–10 (`(*(u32*)0x800E7378 + i) % 10 + 1`, written to `0x800E71DF` and
  kept at `0x80146054` / `0x80146058`; unmet girls only while fewer than
  two/three are met; Mio needs `0x800E644A >> 4 != 8`, Yukari `!= 9`).
  The girl switch `0x8013EE30` (table `0x80143990`) maps girls 1 Mio → 5,
  2 Yuina → 2, 3 Ayako → 3, 4 Saki → 9, 5 Yukari → 6, 6 Nozomi → 7, 7 Mira
  → 4, 8 Yuko → 0, 9 Megumi → 8, 10 Yumi → 12. Part 0 is the chat ("talked
  to {G}"), part 1 her brush-off (mood 4; Nozomi: mood ≥ 2 → part 1, 4 →
  part 2), then "we haven't even talked"; an unmet girl plays her first
  meeting instead (later parts) and is marked met (bit 1 of `0x800E6448 +
  0x38·girl`). When `0x80146050` is set (Megumi unmet, her `+0x1BE` field ≥
  20, and a coin flip) Shiori says she'll introduce a friend (section 1
  parts 2–3) and the first girl is Megumi.
- **Stage 3, present exchange** (`0x8013F224`; section 10): four boxes
  hold Shiori, Ijuin (11) and the two girls; the opened box gives part
  3·girl + (year − 1995) + 2 (`0x80145F2C`, stored at `0x8013FEBC`). Parts
  with two strings are alternatives (Shiori's score: "I can't read it"
  when `0x800E638A` < 100). Then the closing thought (part 38, or 39 after
  Ijuin's present) and the girl selector `0x80140030` for stages 6–8.
- **Stage 4, turned away** (`0x801407C0`; also loads file `0xD` to
  `0x801B0000`, LBA 48315): the evening at home, section 11 parts 19–21.
  Before it, at `0x80140AD8`, Megumi visits with a present (section 8
  parts 5–7, she's marked met) under the same conditions as Shiori's
  introduction: Megumi unmet, `0x800E6636` ≥ 20, `*(u32*)0x800E7378`
  odd.
- **Stages 6–8**: a girl's walk home after the party (EVENT_FU etc., §6j).

In the forced runs the player's "we haven't even talked" part after a
brush-off (e.g. section 0 part 2) didn't play; it's reached some other
way, not traced.

### 6u. White Day (`SERIFU/WHITE.BIN`)

Found 2026-10-09 by static disassembly of SHOUGATU.EXN and forced White
Days in DuckStation (`force_white.py`, testing.md "White Day and
Valentine's Day"). Translated in `translation/white_day.json`.

**Trigger.** Day-record type `0x30` (EXE record switch: jump table
`0x800B1340` indexed by the type, case `0x80071FC8`) enters main state
`0x55`, which loads SHOUGATU.EXN. Writing `30 00 00 00` over an ordinary
record (`force_event.py --type 0x30`, or `force_white.py`) gives White Day
the next school day, from any date.

**File.** 18,432 bytes at LBA 44979 (9 sectors), base `0x80197000`,
checksum trailer. SHOUGATU loads it at `0x8013B71C` (`0x80046318(9,
0x80197000, 44979)`) and fills the tables at `0x8013B210`: 13 masters at
`0x80145960`, 13 code lists at `0x80145994`, 13 third pointers at
`0x801459C8`; the current section's three pointers go to `0x801459FC`–
`0x80145A04`, the part to `0x80145A08`. 251 strings, all reached (the
dumper's 3 rejected targets are third records). Sections
(`tools/geko_sections.py --white`): 0 Yuko, 1 Shiori, 2 Yuina, 3 Ijuin,
4 Ayako, 5 Mira, 6 Mio, 7 Yukari, 8 Nozomi, 9 Megumi, 10 Saki, 11 the
player's thoughts, 12 Yumi.

**Flow.** The hallway banner is SHOUGATU's 廊下 (`0x118A0`, already
"Hall", §6p). Ijuin (section 3, label from the EXE's name table, girl id
12) talks first: parts 0–3, or 4–7 when the year byte `0x800E62BE` is 97
(`0x8013B900`). The player's answer is part 1 ("of course") when any girl
has bit 0 of `0x800E6449 + 0x38·girl` set (she gave him chocolate on
Valentine's Day; the flag is collected into `0x80145A10` at `0x8013B85C`),
otherwise part 2 ("no") and Ijuin's jab; part 3 is the player's grumble.
Then section 11 part 0 ("I splurged on one special gift; who gets it?")
and a menu of the girls with the flag (flags copied to `0x800CA2B0`, names
from the EXE's table). The chosen girl goes to `0x800E71DF` at
`0x8013BD00` (delay slot of `0x8013BCFC`); part 1 of section 11 ("there's
{G}") and the girl switch `0x8013BDE0` (jump table `0x801438B0`): girls
0 Shiori → 1, 1 Mio → 6, 2 Yuina → 2, 3 Ayako → 4, 4 Saki → 10, 5 Yukari →
7, 6 Nozomi → 8, 7 Mira → 5, 8 Yuko → 0, 9 Megumi → 9, 10 Yumi → 12. Her
part comes from her mood (`0x80051A68`, returning at `0x8013BD44`): mood
0–1 parts 1–2 (delighted), 2 → 3–4, 3 → 5–6, 4 → 7–8 (cold); part 0 is the
player greeting her. Afterwards every flagged girl's bit is cleared and
her `+0x1C2` field goes up by 1; the chosen one also gets `+0x1BE` +8,
`+0x1C2` +8 and `+0x1C6` −10 (`0x8013BB24`).

### 6v. Valentine's Day (`SERIFU/VALEN.BIN`, `EXEDIR/VALEN.EXN`)

Found 2026-10-09 the same way (`force_valen.py`). Translated in
`translation/valentine.json`.

**Trigger.** Day-record type `0x31` (case `0x80071FB8`) enters main state
`0x54`, which loads VALEN.EXN (LBA 39626, at `0x80132000`).

**File.** 14,336 bytes at LBA 44972 (7 sectors), base `0x80197000`,
checksum trailer. VALEN.EXN loads it at `0x8013253C` (`0x80046318(7,
0x80197000, 44972)`) and fills its tables at `0x80132000`: masters
`0x801343F0`, code lists `0x80134424`, third pointers `0x80134458`;
current section `0x8013448C`–`0x80134494`, part `0x80134498`. 187
strings plus an empty placeholder at `0x362C` (section 2 part 6, code 09).
Sections (`geko_sections.py --valen`): 0 Yuko, 1 the player's count, 2
Shiori, 3 Yuina, 4 Ijuin, 5 Ayako, 6 Mira, 7 Mio, 8 Yukari, 9 Nozomi, 10
Megumi, 11 Saki, 12 Yumi. Speaker code **`0B`** is a second girl in the
scene: Shiori's lines inside Megumi's section (shown with Shiori's label).
Several girls' boxes are a `0C` "あっ、" plus a `0D` string starting
with `{P}`.

**Flow.**
- **Ijuin** (section 4): part 4·year − 0x180 + base, from the year byte
  read at `0x80132718`; in February that's 96–98, giving parts 0–3, 4–7
  and 8–12 for the first, second and third Valentine's Day. Forced on
  another date (April 1995) the part would be negative, so
  `force_valen.py` always sets the year.
- **Who gives chocolate** (`0x80132834`): a list of girl ids at
  `0x80134524` (a byte every 2), count `0x8013453C`, index `0x80134520`,
  built from met girls (bit 1 of `+0x1C8`) whose `0x80052648(girl)` is at
  least 70, ranked by `+0x1BE` + `+0x1C2` (the top three kept in
  `0x80134540`–`0x80134542`; not traced further). The per-girl step
  `0x80132D0C` takes the next one into `0x800E71DF`; her part
  (`0x80134498`, `0x80132D68`–`0x80132E0C`) is 1 (heartfelt) when
  `0x80052648(girl)` ≥ 70, else 0 (courtesy); for Shiori the test is her
  `0x800E643E` ≥ 70. The girl switch `0x80132E10` (jump table
  `0x8013437C`) maps 0 Shiori → 2, 1 Mio → 7, 2 Yuina → 3, 3 Ayako → 5,
  4 Saki → 11, 5 Yukari → 8, 6 Nozomi → 9, 7 Mira → 6, 8 Yuko → 0, 9 Megumi
  → 10, 10 Yumi → 12.
- **Megumi's introduction**: the flag `0x80134544` is set (at
  `0x801328A4`) when Megumi is unmet and `0x800E6636` ≥ 20. Then Megumi's
  part is 3 (Shiori calls the player behind the school and introduces her,
  sections 10 parts 3–12, Shiori speaking with code `0B`) and Shiori's own
  part is 3 (heartfelt, "sorry about earlier, my friend asked me") or 5
  (courtesy, sorry).
- **Banners** VALEN.EXN strcpy's into `0x800CA1DC` (`0x2320`–`0x23B8`):
  廊下, 教室, 校舎裏, 屋上, 校門前, 自宅前 (one string per scene place).
- **The count** (section 1): the closing thought by how many chocolates
  the player got (5 parts, "so many" … "not a single one").
- **Part 2 of each girl** (the player's afterthought: Yuko's "I'm really
  happy", Mio's poem found in the box, Saki's "until morning", …) never
  played in the forced runs, where the girl list is written directly and
  the ranking `0x80134540`–`0x80134542` stays `0xFF`. They're probably the
  later scene for the top-ranked giver (the 自宅前 "Home" banners are
  copied at `0x80133A5C`/`0x80133A84`); not traced.

### 6w. New Year's Day (`SERIFU/SHOGATU.BIN`)

Found 2026-10-09 by static disassembly of SHOUGATU.EXN and forced New
Year's Days in DuckStation (`force_newyear.py`, testing.md "New Year's
Day"). Translated in `translation/new_year.json`.

**Trigger.** Main state `0x53` (entered by the calendar code at
`0x80061100` / `0x801615FC`), one of the four SHOUGATU states (loader case
`0x80078F40`: `0x52` party, `0x53` New Year, `0x55` White Day, `0x5B`
meetings). Swapping a weekday's `set_state(0x40)` for `0x53` plays it on
any date; the year byte `0x800E62BE` (95–97) picks the year's lines.

**File.** 106,496 bytes at LBA 44872 (52 sectors), base `0x80197000`,
checksum trailer; loaded at `0x801326BC` (`0x80046318(0x34, 0x80197000,
44872)`). The fill `0x80132000` writes three 15-entry tables: masters
`0x80143A40`, code lists `0x80143A7C`, third pointers `0x80143AB8`
(current section `0x80143AF4`–`0x80143AFC`, part `0x80143B00`). 1,483
strings (638 distinct); 8 more table slots are empty `09` placeholders
(`0x1967C`–`0x19694`, `0x196D8`), and the dumper's 64 rejected targets are
all non-text. Sections (`geko_sections.py --newyear`): 0 going alone, 1
Yuko, 2 Shiori, 3 Yuina, 4 Ayako, 5 Mira, 6 Mio, 7 Yukari, 8 and 9 Nozomi
(near-identical copies), 10 Megumi, 11 Saki, 12 "something else?", 13
Yumi, 14 "I don't know her number". The girl switch `0x80132A34` (jump
table `0x80143568`) maps girls 0 Shiori → 2, 1 Mio → 6, 2 Yuina → 3, 3
Ayako → 4, 4 Saki → 11, 5 Yukari → 7, 6 Nozomi → **9**, 7 Mira → 5, 8 Yuko →
1, 9 Megumi → 10, 10 Yumi → 13: **section 8 is never selected** (like
G_BIRTH's spare Nozomi copy, §6s); it's translated with section 9's
English.

**Flow (each girl's section).** Part 0–5: she rings the doorbell, the
invitation (`08` choice) and her answer, the regret thought. The visit
happens when the met girl with the best mood (`0x80051A68` < 2, ties
broken by `0x80052C88` + `0x80052648`; loop `0x801328D4`) exists:
`0x8013296C`. Otherwise (or after refusing) part 6: "what now?", go with
a girl or alone; part 7 the girl menu (choice at `0x80122CDC`, 0xB =
Stop; the girl's phone number needs bit 3 of her flags `0x800E6448 +
0x38·girl`, else section 14), part 8 "I just turned her down", part 9 the
call, 10 nobody home, 11 she answers, 12–14 her three phone answers (by
mood), 15 "she isn't here yet", 16 her arrival, 17 going in, 18–22 the
wish (`03` choice; the wish names come from SHOUGATU `0x11D88`, 9-byte
slots, and `{W}` inserts the chosen one), 23–26 "what did you wish for?",
27–30 the fortune and the player's reaction, 31–34 hers by result, 35–38
going home (35/37 the usual endings, 36/38 the "we graduate this year"
ones; forcing the year byte to 97 still gave 37, so the third-year choice
reads something else, not traced), and
for some girls extra parts (Shiori 39–46: the kimono at her door; Yukari
the kimono compliment, `02` reply).

**Fortune drawing** (`0x801350F8`): an in-place announcement in SHOUGATU
(おみくじを引きます。 `0x11640`, うおりゃあああ〜・・・ `0x11658`, こ、これは！！
`0x11670`) then one of three sprintf formats around the result name:
`%sだ・・・` (`0x11680`, bad), `おっ、%sだ。` (`0x1168C`, middling),
`ラッキー！%sだ！！` (`0x1169C`, good). The names are two 7-entry tables of
5-byte slots (`0x11E5C`, `0x11E80`): 大吉, 中吉, 吉, 凶, 大凶, 小吉, 末吉;
`{O}` inserts the drawn one. The formats are patched with `bytes` entries:
pair-encoded English around the raw `%s` (`0x25 0x73`), which works
because every English name is exactly 4 letters (Best, Good, Fair, Poor,
Doom, Okay, Late), so the name's pairs line up with the text around it.

**Banners**: 正月 (four copies, strcpy'd at `0x80132744`, `0x80132DC0`,
`0x80133620`, `0x801336BC`), 初詣 (`0x11630`), and the narration
それじゃ、神社に行くか。 (`0x11600`).

### 6x. The summer training camp (`SERIFU/GASSHUKU.BIN`, `GASSH_FU.BIN`)

Found 2026-10-09 by static disassembly of KANGEI.EXN and forced camps in
DuckStation (`force_camp.py`, testing.md "The training camp"). Translated
in `translation/training_camp.json`.

**Trigger.** Day-record type `0x42` enters main state `0x5F`, KANGEI.EXN's
camp entry `0x80132FF8` (§6q). The camp runs one stage per camp day
(stage `0x800E7389`, 33 stages, jump table `0x801396F0`; the trace of a
forced camp: arrival, then day after day 4/25–4/30 with the date advancing,
then the last day). It goes on only while **the week's first record**
(`0x800E691C`) is a camp day too: the EXE's day-advance step
(`0x800752DC`) calls `next_stage` when that byte is `0x42`, else
`set_stage(1)`, which replays the arrival forever (the first forcing
attempts sat on 合宿所に着いたぞ). `force_camp.py` writes both records.

**Files.** GASSHUKU.BIN: 120,832 bytes at LBA 44640, base `0x80197000`,
loaded at `0x80133CB0`; 8 sections, tables filled at `0x80132E74`
(masters `0x80139A5C`, code lists `0x80139A7C`, third pointers
`0x80139A9C`). GASSH_FU.BIN: 92,160 bytes at LBA 44699, base
**`0x801B4400`**, loaded at `0x80133CEC`; one section (Shiori, 195
parts), tables at `0x80132E40` (`0x80139A50`/`54`/`58`). Current section
`0x80139AD0`–`D8`, part `0x80139ADC`. 1,587 + 1,207 strings, all reached
(GASSHUKU has 3 more empty placeholders, `0x1D2C8`–`0x1D2D8`); the dumper's
rejected targets are all non-text.

**Sections** (switch `0x801349EC` on `0x800E71DF`, jump table
`0x8013984C`): girl 0 Shiori → GASSH_FU, 1 Mio → 2, 2 Yuina → 0, 3 Ayako →
1, 4 Saki → 5, 5 Yukari → 3, 6 Nozomi → 4, others → 7 (Yumi). Section 6
is shared: the arrival line, the last day's bath (peek or not; the three
windows: a girl's scream, the boys' bath, Ijuin's tacky statue) and the
technique box. Each girl's section covers both of her clubs (Yuina:
Science/Computer, Ayako: Art/Band, Mio: Literature/Drama, Saki:
Baseball/Soccer), Shiori's every club.

**The camp's girl** is the first girl (by id) whose club nibble
(`0x800E644A + 0x38·girl`, high 4 bits) equals the player's club
(`0x800E6374 >> 12`), chosen at `0x80133DC8` into `0x800E71DF` (and
`0x800E69DD`); for Basketball from 1996 it can be Yumi. Stage 9
(`0x80134120`) plays her scene: a chat when she's met, else her first
meeting (`0x80134DB0`: food poisoning, the test of courage with lot No.
15, fainting at practice; not for Yumi or in 1997). The chat's part
(`0x80134724`–`0x801349B0`) comes from her mood (`0x80051A68`) and the
club stat `0x800E68EC + 4·club` (< 100, < 200, < 356, more), so it
follows the player's progress through the years.

**Technique box** (section 6 parts 13): `{A}奥義` / `{M}` / `をマスターした。`
— `{A}` and `{M}` are filled from two fixed-record tables KANGEI copies
to the stack at `0x8013769C`: club names, 11 × 20 bytes at file `0x7FAC`
(→ `0x800CA25C`), and technique names, 11 × 21 bytes at `0x8088` (→
`0x800CA280`), indexed by club. Both are translated with `"slot"` 20/21.

**Banners** strcpy'd by the camp: 合宿所 (`0x7780`), the club rooms
(`0x7790`–`0x77F0`), ロビー (`0x77F8`, `0x78B0`), グランド (`0x7800`),
肝試し (`0x780C`), のぞき (`0x78E0`). The club-name strings at
`0x7600`–`0x765C` are copied by code near the club welcome
(`0x80132834`…) and were left alone (8-byte slots: "Baseball" doesn't
fit; not seen on screen).

### 6y. The school trip (`SERIFU/SHUGAKU.BIN`, `EXEDIR/SHUGAKU.EXN`)

Found 2026-10-09 by static disassembly of SHUGAKU.EXN and forced trips in
DuckStation (`force_trip.py`, testing.md "The school trip"). Translated in
`translation/school_trip.json`.

**Trigger.** Day-record type `0x41` (the EXE's switch, case `0x80071FF0`)
enters main state `0x51`; the overlay-load table maps `0x51` to
SHUGAKU.EXN (LBA 39146, case `0x80078F18`) and the entry table to
`0x80137490`. Stage dispatcher there (stage `0x800E7389`, 12 stages, jump
table `0x8013ADB0`). The trip lasts six days (the date advances). One
forced `0x41` record, with the week's first record also `0x41` as for the
camp (§6x), played the whole trip; then the week went on normally (a
meeting scene, then the holiday and weekly prompts). Making the following
records `0x41` too (`--week`) replays the trip from the start after day
6. Where the game writes the real records wasn't traced.

**File.** 92,160 bytes at LBA 44924, base `0x80197000`, 1,111 strings
(1,236 reached: the rest are empty placeholders `0x163F4`–`0x16690`; the
dumper's 8 rejected targets are non-text). Thirteen sections, static
tables at `0x8013C420` (masters), `0x8013C454` (code lists), `0x8013C488`
(third pointers), also written by `0x80136380`; current section
`0x800CA2D0`/`D4`/`D8`, part `0x800CA2DC` (u16). After them, at
`0x8013C4BC`, the 237-word event table GEKO/DATE/SHOUGATU share (§6j):
the trip plays girls' special events from their `EVENT_*.BIN` (Ayako's
Okinawa day ended in her EVENT_KA scene: lost, asking a foreigner the way,
label 外国人 from SHUGAKU `0x8D70` → `0x800CA188`). Those scenes and the
label belong to the EVENT files and are still Japanese.

**Sections** (switch `0x801399F4` on `0x800E71DF`, jump table
`0x8013AF38`): girl 0 Shiori → 1, 1 Mio → 5, 2 Yuina → 2, 3 Ayako → 3,
4 Saki → 10, 5 Yukari → 6, 6 Nozomi → 8 (7 when `0x80051A68(6)` & 0x7F <
2: a softer Nozomi), 7 Mira → 4, 8 Yuko → 0, 9 Megumi → 9. Section 11 is
the default (no girl yet; the opening, destination choice and day
narration), 12 Yoshio (girl `0x0D`). Yumi (a year below) has none.
`tools/geko_sections.py --trip` lists them. Each girl's section has the
same 46 parts: 7–9 she invites the player, 11 go with a girl or alone,
13–25 asking her (15, 18, 21 by mood; 24–25 she refuses), 26/27/28 the
first free day in Kyoto/Okinawa/Sapporo, 29 the way back and the promise,
33–34 the second free day, 35/36/37 the danger (deer, habu, bear) with
"run together / leave this to me", 38 escaped, 39–40 after the fight,
41–45 the last day.

**Flow** (as forced; stage numbers not mapped one by one): day 1
destination choice (京都・奈良 / 沖縄 / 北海道, a three-line choice; the
index, read from `0x80122CDC`, is in v0 at `0x801381D0` and stored to
`0x800CA2CC` in that branch's delay slot; `force_trip.py --dest`) and arrival; day 2 group tour; day 3 free
time: a girl with mood < 2 may ask him first (loop `0x80139164` over girls
0–9: the best mood below 4, ties by two stat calls; `0x80139200`), else he
chooses: a girl from the menu of met girls (pick in a0 at `0x801399C8`) or
alone (Yoshio, section 12). Her answer follows her mood at `0x80139628`:
0–1 → part +0, 2 → +3, 3 → +6, else +9 (refusal). Day 4 group tour; day 5
the promised free time, the danger choice; "leave this to me" starts an
RPG-style battle (`EXEDIR/RPG_BAT.EXN`, its own text, e.g. ハブ・ロード;
not part of this file); day 6 home. When the player is ill (low nibble of
`0x800E6375`), step `0x8013799C` blanks the opening line and draws four
add_text lines (くぅー、/体の調子が、最悪だぜ。/…).

**Words in SHUGAKU.EXN** (`code_strings.py SHUGAKU.EXN`), translated in
place: banners ホテル・廊下 (`0x8D80`–`0x8DA0`), 修学旅行 (`0x8E78`,
`0x8E84`), ホテル・ロビー (`0x8EF0`, `0x8F60`), 社寺巡り, 守礼門, 時計台前,
土産屋, 浜辺, クラーク像前 (to `0x800CA19C`); the destination as banner
(`0x8E9C`/`0x8EB0`/`0x8EC0` → `0x800CA1DC`) and as `{S}` (`0x800CA23C`:
`0x8E90`… on day 1, 京都/沖縄/北海道 `0x8EC8`–`0x8ED8` after arriving, the
cities 京都/那覇/札幌 `0x8F20`–`0x8F30` on day 3, `0x8FB0`–`0x8FC0`
later); 【団体行動中】 (`0x8EE0`, add_text) and the four sick-day lines
(`0x8E24`–`0x8E60`, add_text).

**Repacked destination names.** "Okinawa", "Hokkaido" and "Sapporo" need
9 bytes with the NUL; their slots hold 8. The 56 bytes `0x8EA8`–`0x8EDF`
(only these strcpy sources use them: no data word or other immediate
points there) are rewritten as Okinawa `0x8EA8`, Hokkaido `0x8EB4`, Kyoto
`0x8EC0`, Sapporo `0x8EC8`, and the `addiu $a1` of each strcpy that read
them (`0x80138240`, `…258`, `…26C`, `…2CC`, `…2E4`, `…2FC`, `0x8013AB40`,
`…B58`, and 札幌's `0x80139474`) points at the new place: ten `bytes`
patches, each checking the original instruction. The old 札幌/沖縄/北海道
at `0x8F30`/`0x8FB8`/`0x8FC0` are then unused and left as they were.
`{S}` counts 18 cells in the width check; an odd-length place name ends in
its padding space, so the dialogue ends a line on `{S}`.

### 6z. The other girls' special events (`SERIFU/EVENT_*.BIN`)

Found 2026-10-10 by walking the shared event table (§6j) against each
file and tracing its readers in GEKO, DATE, SHOUGATU and SHUGAKU; forced
in DuckStation (testing.md "The other girls' special events"). Translated
in `translation/<girl>_events.json` (Yuina, Ayako, Mira, Mio, Yukari,
Nozomi, Megumi, Saki, Yumi, `other_events.json`) and the overlays'
in-place words in `event_words.json`.

**Files and entries.** All load at `0x80198000` (§6j "Loading": GEKO's
loader `0x80138F7C` maps girl ids 0–13 to FU, KI, HI, KA, NI, KO, KY, KG,
AS, MI, SA, then OT for 11–13; DATE, SHOUGATU and SHUGAKU have the same
loader). Each file's strings are reached exactly by one block of the
79-entry table, and every string of every file is reached:

| File | Girl id | Entries | Strings | Readers |
|---|---|---|---:|---|
| EVENT_HI (Yuina) | 2 | 14–20 | 98 | GEKO 14, 20; DATE 15–18; SHUGAKU 19 (Hokkaido, trip stage 8) |
| EVENT_KA (Ayako) | 3 | 24–29 | 108 | GEKO 24; DATE 25–28; SHUGAKU 29 (Okinawa, stage 9) |
| EVENT_KG (Mira) | 7 | 30–36 | 116 | GEKO 30, 36; DATE 31–35; SHOUGATU 36 (walk after the Christmas party, stage 7) |
| EVENT_KI (Mio) | 1 | 37–41 | 75 | GEKO 37; DATE 38–41 |
| EVENT_KO (Yukari) | 5 | 42–48 | 118 | GEKO 42, 43; DATE 44–47; SHUGAKU 48 (trip stage 11) |
| EVENT_KY (Nozomi) | 6 | 49–53 | 147 | GEKO 49; DATE 50–53 |
| EVENT_MI (Megumi) | 9 | 54–60 | 140 | GEKO 54, 55; DATE 56–59; SHOUGATU 60 (walk after the party, stage 8) |
| EVENT_NI (Saki) | 4 | 61–66 | 169 | GEKO 61; DATE 62–65; SHUGAKU 66 (trip stage 10) |
| EVENT_SA (Yumi) | 10 | 67–73 | 160 | GEKO 67, 68, 73; DATE 69–72 |
| EVENT_OT | 11 Miharu, 12 Ijuin, 13 Yoshio | 21–23, 74–78 | 190 | GEKO 21–23 (Ijuin), 74, 75, 77 (Miharu), 78 (Yoshio); DATE 76 (Miharu's mix-up) |

A few other entries' pointers also land inside these files when read with
the wrong file (12, 18, 20, 1, 39, 23 overlap strings by chance); they
belong to the files in the table.
Nozomi's entries carry two versions of most scenes (soft and tomboyish
parts in the same entry, picked by her mood).

**Where each kind plays.**
- **GEKO (school days):** a day record `45 GIRL SCENE 00`
  (`force_event.py GIRL SCENE`). Handler table `0x80144910` (girl id →
  scene switch): Yuina scenes 1, 7; Ayako 1; Nozomi 1, 8; Mio 1; Yukari
  1, 2; Megumi 1, 2; Saki 1; Mira 1; Yumi 1, 2, 7; Miharu (11) 1, 2, 4;
  Ijuin (12) 1–3; Yoshio (13) one scene. Miharu's scenes set the `{G}`
  buffer to 館林さん and the label to 館林 (GEKO `0x12B1C`/`0x12B24`).
- **DATE (dates):** the date-event chooser (`0x8013272C`, §6k) calls
  `0x801326B0(scene, flag?, flag index)`, which stores the scene in
  `0x80122CD0` and enters main state `0x5E`; DATE then reads the date
  girl's entry for that scene (scene 2 = her first DATE entry, …) at
  `0x8014D0A4` ff., whatever the place. `force_date.py --event N` jumps
  there with a0 = N. The place's banner still shows the date's place.
  Miharu's mix-up (entry 76) belongs to girl 11 inside a date with another
  girl (`--event 3 --event-girl 11`, not run).
- **SHOUGATU (Christmas party):** stages 7 and 8 of the party flow
  (`0x80142500` Mira, `0x801430A0` Megumi) are the walks home, like
  Shiori's stage 6; `force_christmas.py --girl 7|9`.
- **SHUGAKU (school trip):** stages 8–11 (§6y). The checks after the free
  days pick them: stage 8 Yuina when the destination is Hokkaido, 9 Ayako
  for Okinawa (both at `0x80138828` ff. with the girl in `0x800E71DF`),
  11 Yukari and 10 Saki when their mood (`0x80051A68`) is below 2; Saki's
  also needs `0x800E69DD` = 4, set in `0x801388D8` only when a birthday
  check (`0x800E62BF`/`0x800E62C0` against her record) passes, so the
  forcer didn't reach it. `force_trip.py --event-mood` sets the moods.
  Yuina's crop-circle scene ends in an RPG battle (`RPG_BAT.EXN`, an
  "alien" 宇宙人, still Japanese).

**Speaker labels.** In-string labels as in §6p: `{>先生}` → `{>Tchr}`,
`{>幹部}` → `{>Boss}`, `{>迷子}` → `{>Tyke}`, `{-戦闘員}` → `{-Minion}`,
`{-女生徒}` → `{-Girl}`, `{-謎の女}` → `{-???}`, and the 2-byte `{+犬}`
(Megumi's dog) → `{+Mu}` (Muku; two letters is all a `+` label holds).
The overlays' own labels: 外国人 (SHUGAKU `0x8D70` → "Expat"), 男子１/２,
先生, 謎の女 (GEKO, DATE).

**Words in the overlays** (`event_words.json`): GEKO's banners and labels
`0x12984`–`0x12B60` (only those the event code uses; Shiori's room is
"Her Room"); DATE's event words at `0x29440`–`0x29510`. Three DATE words
are 4–6 bytes with 8–10 bytes of NUL after them up to the next string or
pointer (観覧車 `0x29470`, 遊園地 `0x294F0`, 池 `0x29500`); only the one
`addiu` that reads each points into that stretch, so `bytes` patches use
the padding for "Ferris Wheel", "Theme Park", "Pond". DATE's place banners
for regular dates (`0x28B20`–`0x28E84`) are still Japanese (out of scope;
they show on every date).

**`{G}` width.** Every writer of the `{G}` buffer is known (§6e table):
since 2026-11-29 its longest English value is "Tatebayashi-san", 16 cells
or 85 px (`TOKEN_CELLS`/`TOKEN_TEXT`; it was 8 letters, 10 cells, while
the table held given names). Text after an odd-length name shows its
pair padding ("Yuina ,"), so these files end lines on `{G}` for Yuina, Mio,
Rei (Ijuin) and the other odd names.

### 6aa. Map of the remaining script files, states and day records

Surveyed 2026-10-10 with `tools/script_survey.py --all` (loaders, base,
section tables of every untranslated script file) and
`tools/exn_words.py --all` (in-place overlay words), for the whole-game plan
in NEXT_STEPS.md. All of these follow the layouts of §6j/§6k: one
`dialogue` block per file, sections in the EVENT_FU layout.

**Main state → overlay** (overlay-load table `0x800B19E8`, indexed by
state − 0x11; each case loads one EXN by LBA):

| Overlay | States | What |
|---|---|---|
| BUNKASAI.EXN | 0x70 | culture festival day (girl's exhibit, own club) |
| BUNKAKEN.EXN | 0x71 | festival tour with a girl, invitations |
| BUNKA_SD.EXN | 0x80 | festival stage shows (BUNKASD/*.BIN) |
| ENDING.EXN | 0x63 | graduation: confession (ENDING.BIN), epilogue (EPILOG.BIN) |
| MASTER.EXN | 0x74, 0x75, 0x76 | club contests and tournaments (MASTER/*.BIN) |
| OMIMAI.EXN | 0x61, 0x62 | sickbed visits (OMIMAI.BIN), encouragement (HAGEMASI.BIN) |
| DATE2.EXN | 0x58, 0x5C | group dates (GROUP_D.BIN, KARADATA.BIN) |
| RENSYU.EXN | 0x73 | practice matches (SHIAI/SIAI_TX.BIN) |
| TAIIKU.EXN | 0x72 | sports day (TAIIKU/*.BIN) |
| RPG_BAT.EXN | 0x81 | the trip's battles (BATTLE/*.BIN) |
| ETC.EXN | 0x35–0x37, 0x91 | exams and other one-day screens |
| OLH.EXN | 0x3A | (not identified yet) |
| EN_NICHI.EXN | 0x82 | the shrine fair minigames |
| DATE.EXN 0x50/0x5E, GEKO 0x56/57/59/5A/5D, KANGEI 0x5F/60, SHOUGATU 0x52/53/55/5B, SHUGAKU 0x51, TEL 0x43/45, VALEN 0x54, NAME_ENT 0x11/13–15, OPTION 0x20–22 | | translated areas |

**Day-record type → state** (the main loop's switch `0x800B1340`, §6j;
`tools/emu/force_event.py G S --type T [--first]` writes one): 0x10 →
0x46, 0x20 → 0x72 (sports day), 0x24 → 0x70 (culture festival: forced on
4/25 it played the whole day, BUN_PC.BIN's lines, the girl menu, the club
menu, Shiori's exhibit, and the week went on), 0x25/0x26/0x27 → 0x74/0x75/
0x76 (MASTER; 0x25 with the test card's club played the baseball
tournament, MASTER/KOSIEN.BIN, and its technique box; 0x26 and 0x27 went
back to the title screen on the 95/4 card, so they need more set-up),
0x28 → 0x42, 0x2C → 0x41 (it played New Year's Day), 0x30 → 0x55 (White
Day), 0x31 → 0x54 (Valentine), 0x32 → 0x57, 0x33 → 0x56, 0x40 → 0x35
(nothing visible on the test card), 0x41 → 0x51 (trip), 0x42 → 0x5F
(camp), 0x43 → 0x36 (the third year's start and the career counselling:
ETC.EXN's own text, a 先生 label), 0x45 → 0x5D (special events), 0x47 →
0x61 (a girl's encouragement, HAGEMASI.BIN, girl in the record; state 0x62 is
the sickbed visit, OMIMAI.BIN, 2026-10-11),
0x48 meetings (§6p), 0x49 → 0x58 (Yoshio's group date at the theme park:
GROUP_D.BIN, with ride choices between two girls), 0x4A → 0x37 (the
university exam day: ETC.EXN's text and menus), 0x20 → 0x72 (sports day:
an event menu, then a spoon-race minigame that needs input), 0x10 → 0x46
(nothing visible). Probes `pb1`–`pb12` (testing.md). `force_state.py
0x63` from the Sunday state played the ending with nobody waiting
(graduation-day lines with Yoshio, then the epilogue narration over the
room and the bad-ending song's lyrics on a black screen): run `fs1`. Main states
without a record (the ending 0x63, BUNKAKEN 0x71, ...) can be entered with
`tools/emu/force_state.py STATE [--stage N]`.

**Files** (load base; who loads them; tables `script_survey.py` found,
covering every dumped string unless noted):
- **Festival, `BUNKA/` (base 0x801E8000):** per girl `XX_S6` (at her
  exhibit) and `XX_S6B`, `XX_S6O` (her exhibit, other versions), the club
  variants `KT_S61–63` (Ayako), `KS_S61–62` (Mio), `XX_S6W` (touring the
  festival with her), `XX_S6S`/`XX_S6I` (her invitation to the festival /
  to her club); `BUN_PC` (the player), `BUN_FU` (a birthday on the
  festival), `TWINBEE`, `URANAI`. XX: AS Yuko, FU Shiori, HI Yuina, KG Mira,
  KO Yukari, KY Nozomi, MI Megumi, NI Saki, SA Yumi, KT Ayako
  (Katagiri), KS Mio (Kisaragi). S6/S6B/S61–63 are loaded by BUNKASAI,
  S6O/S6W and the invitations by BUNKAKEN (the invitations through an LBA
  table at BUNKAKEN `0x80155F0C`); all section tables are built by code
  (`lui`/`ori` pairs) in those overlays. 217,000 characters, very
  repetitive: the translation memory (`tools/draft.py`) fills shared lines.
- **Dates, `SERIFU/DATE_*` (0x80198000, DATE.EXN):** the code-built
  tables reach 85–98% of each file; the rest are the strings §6k lists as
  missed or out-of-file (check with `tools/date_sections.py`).
- **Ending:** ENDING.BIN (0x801F0000; ENDING.EXN table `0x8013C280`, 17
  sections, all 410 strings), EPILOG.BIN (0x80180000; table `0x8013CAC0`,
  15 sections).
- **SERIFU, other:** GROUP_D (DATE2 `0x8013A380`, 11), KARADATA
  (0x801B0000, DATE2 `0x8013B540`, 11), OMIMAI (OMIMAI.EXN `0x80134A60`,
  12), HAGEMASI (`0x80134C30`, 13), ZAKOSEN (0x801B0000, DATE.EXN
  `0x8015B644`, 2).
- **Club contests:** `MASTER/*.BIN` (0x801E8000, MASTER.EXN code-built
  tables): TAI_MAS (309 strings), SUI_CON, EN_GP, G_CON, MOKUTEN, NOBEL,
  UEKI, KOSIEN; `SHIAI/SIAI_TX.BIN` (RENSYU.EXN).
- **Sports day:** `TAIIKU/` F_DANCE, KISA23, KIYOTAI, TAI_TX, KARI
  (TAIIKU.EXN).
- **Not text** (the scan's false positives in `progress.py`): `CLUB_SD/`,
  `MAIN_SD/` (animation data), `BS/`, `XA_G/`, `VAB_SEQ/`, most of
  `BATTLE/` and `TAIIKU/` (graphics), `FUKUTEST/NAME_KAN.NBN` (the
  name-entry kanji grid). `TARA_OBJ/KARAKASI.BIN` is song lyrics (rule 9:
  not reproduced, left alone). `FUKUTEST/JOHO.NBN` holds the girls' info
  card values (sizes, birthdays).

**Overlay words** (`exn_words.py --all`, untranslated in-place strings):
RPG_BAT 319, OLH 290, ETC 200, BUNKA_SD 207, NAME_ENT 126, DATE 76 (the
date place banners), BUNKAKEN 55, BUNKASAI 46, MASTER 36, the EXE 34,
TAIIKU 28, ENDING 25, OPTION 20, OMIMAI 16, a few elsewhere.

### 6ab. The culture festival (`BUNKA/*.BIN`, BUNKASAI.EXN, BUNKAKEN.EXN)

Found 2026-10-10 by forcing the day with `tools/emu/force_festival.py`
(day record `24 00 00 00`, main state 0x70) from the Sunday state.

**Flow without an exhibiting club** (club 11): BUN_PC's opening ("Festival
day!"), "ask a girl / go alone", the girl menu (only girls whose met bit,
bit 1 of `0x800E6448 + 0x38·girl`, is set, then Stop), the meeting and
"Look around with me?", then her answer from her invitation file.
BUNKAKEN loads it through the LBA table at `0x80155F0C` (12 words) indexed
by the girl byte `0x80122EBC` (readers `0x8013B5F0`, `0x801440D8`; the
sector counts are bytes at `0x80155F00`): entries 0–3 are the club girls'
`FU/KS/HI/KT_S6I` (Shiori, Mio, Yuina, Ayako: she's busy with her club
and asks him to visit it), 4–10 the other girls' `XX_S6S` (she comes
along), 11 Shiori's `FU_S6S`. The club menu follows (Literature, Drama,
Science, Computers, Art, Band; the cursor moves **linearly**, any arrow
key is +1). With a girl along, her tour file `XX_S6W` plays the chosen
exhibit and the way home. Alone, Yoshio stops by, and at a club girl's
exhibit her `XX_S6O` file plays (Mio after the Drama play, in the
dressing room); at another exhibit, "Nobody I know here" and the show.

**Flow with an exhibiting club** (clubs 0–5): BUN_PC names the club's
exhibit, Shiori visits (`FU_S6`), the club's own scene (the Science
explosion, the Art portrait, the Computer Club's PC fortune), then the
festival ends and Shiori is met on the way home (GEKO). The Drama play,
the Band concert and the Literature speech contest are BUNKA_SD.EXN's
stage shows (state 0x80, phase B13), still Japanese.

**PC fortune** (BUNKASAI `0x8015B308`, BUNKAKEN `0x80152A18`): draws
the girl's family name from the EXE table `0x800B35F4` at x −0x80 and then
her given name from a stack table at −0x48 (monospaced). While
`character_names.json` mapped that table to given names the screen read
"Shiori Shiori" and a `nop` hid the second name; since the table holds the
family names (2026-11-29) the nops are gone and it reads "Fujisaki Shiori",
as the Japanese. An 8-letter family name fills its 56 px exactly
("FujisakiShiori" on screen), so both given names, the girl's and the
player's (BUNKASAI `0x8015B370`/`0x8015B544`, BUNKAKEN
`0x80152A80`/`0x80152C54`), start at −0x40 (`festival_words.json`
`bytes`); "Blood" at −0x10 still leaves 6 px after a 6-letter name.
Seen on the Computer Club's festival day. The player's line takes the
family name and the name the player typed.

**Stage shows** (BUNKA_SD.EXN, state 0x80; translated in
`stage_shows.json`): the text is file `0x7910`–`0x9670`, one string per
displayed line, each starting with a prefix byte: `' '` (more lines
follow), `'g'` (end of page: wait for a press) or `'E'` (end of the show),
padded with full-width spaces that pace the scroll. Ten pointer tables at
`0x9670`–`0xB140` reach the 286 lines and speaker labels (one label
string per use, unprefixed); code-built addresses reach the speech
titles, the 題目 "Topic" header, the speakers' names and the 「 drawn
before each line. Jump tables sit inside the text run (`0x7FD8`,
`0x8994`, `0x8A40`, `0x8D94`, `0x9524`, `0x95F0`), and two lines follow
one with no NUL in between (`0x8090`, `0x8AD0`). The lines are drawn
through `add_text` at x = −72 in **monospaced** pairs (14 px per 2
letters, not proportional), so 28 letters (14 cells, the Japanese
maximum) reach the screen edge and anything longer runs off it (found in
the 2026-11-30 rewrite review); `prefixed_lines.py` refuses wider lines
(`--max-letters`, default 28). The box scrolls line by line.
Which show plays: the Drama Club's by year (95 Kintaro Samurai, 96
Cultman, 97 Romeo and Julietta), the Literature Club's speech contest in
97 (95 poems, 96 essays), the Band's concert (no text). `tools/
prefixed_lines.py` writes one `bytes` patch per line, keeping the prefix.

**Megumi's tour** returns to the title screen right after the club menu,
in the unpatched game too (run `fu09b`, Japanese text): her `MI_S6W` is
never reached from this forcing. Not investigated further.

`FU_S6.BIN`'s checksum trailer doesn't match its contents in the
original disc (sum `0x9467`, trailer `0x9584`), so `has_checksum` is
false and the patcher leaves the trailer alone; the game loads the
patched file fine (runs `fb0`–`fb5`).

### 6ac. The ending (ENDING.EXN, ENDING.BIN, EPILOG.BIN)

Found 2026-10-11 with `tools/emu/force_ending.py` (state 0x63 from the
Sunday state).

**Who waits.** ENDING.EXN sets the girl byte `0x800E71DF` to 13 (nobody),
then 12 in a special case (a score at `sp+0x58` under 500, `0x800E66EB`
≥ 70 and `0x800E683B` == 2), else the met girl (bit of `0x800E6448 +
0x38·g + 0x1C8`) with the highest score above 499 (`0x801331B0`–). The
result is read back at `0x80133224`; `force_ending.py` overwrites it
there. 13 plays Yoshio's "shall we go home?" and the bad epilogue over the
player's room, then the song (title in place at `0xA260`, lyrics from
`0xAC48` and `TARA_OBJ/KARAKASI.BIN`, left in Japanese), the credits and
ETC.EXN's save prompt.

**What is drawn.** The classroom part uses the normal dialogue box. At
the tree, text is drawn straight over the art and **only the player's
lines appear**; the girls' confessions (codes `0C`/`0D`/`0F`, up to 20
full-width characters a line) play as voice only, unpatched as well
(voice mode `0x800E62BC` makes no difference: ENDING.EXN never reads it).
Their English is kept within 28 cells anyway. ENDING.BIN is also loaded
by OPTION.EXN (`0x8013878C`, the Extras "Ending" replay).
**Why the confessions show no text (2026-11-29, emulator probe):** their
lines do go through `add_text` (caller `0x80081DD0`/`0x8008272C`,
attribute 1, x −130, a bracket entry at −144), are typed (the reveal
counter 0x800B3F68 climbs) and scroll (entry y moves up 16 per line), but
every one of their entries has the visible byte (byte 7) at 0, so the
drawer (§6a) skips them. Entries added in the same screen for the
player's lines have 1. add_text writes 1, so something clears the byte
after the lines are added; the writer isn't traced (a write watchpoint on
0x800B3DC0–0x800B3F5F during the confession would find it). Setting it to 1
there would show the text; not tried. It isn't the glyph slots: the
screen's counter passes 128 in the same scene and in the epilogue, which
shows whole (§6a's three columns).

**Epilogue** (EPILOG.BIN): a narrow column (about 22 cells) scrolling
over the tree art, with the girl's name and ENDING.EXN's career words
(`{M}`) inserted.

**Line counts (2026-12-04, read from ENDING.EXN and traced).** Nothing in
ENDING.EXN depends on how many lines a string has:
- The renderer `0x80081190` ends by setting the y cursor `0x800CA2C0` to
  the last line's y + 16 (`0x800826C8`). ENDING places each next epilogue
  string at the cursor + 16 (`0x8013A810`–`0x8013A854`), so the column
  stacks by the real line counts.
- The epilogue scroller `0x8013B510` moves every entry up 1 px each 4th
  frame (`0x800E7378 & 3`), shows an entry while −0x50 ≤ y ≤ 0x50,
  lowers the cursor with it, and steps on (`0x8004284C`) once the cursor
  is above −0x40: a longer column just scrolls longer. `0x8013B640` hides
  entries 0 to the typed line after each string.
- At the tree, `0x80132F18` (every frame, from `0x801373EC`) moves
  entries up 16 once the typed one reaches y 0x68 (flag `0x800CA2BC`),
  hiding the one leaving y 0x48: the girls' (hidden) lines scroll this way
  for any count. The player's lines don't move: they're drawn from y 72
  (0x48), 16 px a line, and a 4-line string's last line at y 120 is the
  lowest on screen (seen 2026-12-04); a 5th would be below it.
- No caller of the typed-line query (`0x8004ECF0`, §6e) is in
  ENDING.EXN; the classroom part is the normal box (§6e's scrolling).

The limits: 52 `add_text` entries a screen (§6e "Overall ceilings"), the
glyph cache's 384 slots, 535 bytes a string (below), and 4 lines for the
player's strings. The epilogue lays out all its strings at once (the normal
Shiori column: 30 lines, slots up to about 249), so the whole column must
fit; from slot 384 the third column's places would be reused and earlier
letters overwritten. Ijuin's ending has the longest column (one long string
plus the shared ones). `tests/test_ending_layout.py` checks every girl's
worst case and the player's line counts. The girls' hidden confessions pass
384 slots in Ijuin's long one (386 traced); nothing visible is on that
screen. Played with more and fewer lines than the Japanese: testing.md
"Free line counts in the ending".

**535 bytes a string.** The renderer copies the string to `sp+0x8C` of its
`0x2F8` frame and each display line, after names are inserted, to its line
buffer at `sp+0x2A4` (`0x80081530`, `0x80081D68`, `0x8008269C`): 536 bytes
later. A longer string's tail is overwritten by each copied line. ENDING.EXN
calls the renderer directly (not through speak's 532-byte copy), so this is
its cap. Found 2026-12-04: Ijuin's epilogue string (0xCA4), 594 bytes after
the natural-English rewrite, drew "I'llI'llI'll…" on screen after its first
536 bytes (its last line, "I'll go on believing…", copied over the tail
again and again), and a 589-byte test version repeated its last line the same way.
The rewrite of 2026-12-04 brought it to 481 bytes.

### 6ad. Club contests (MASTER.EXN, MASTER/*.BIN)

Found 2026-10-11 by forcing the day records (`force_event.py 0 0 --type T
--club C`, club in the top 4 bits of the u16 `0x800E6374`):
- **0x25** → state 0x74: the baseball tournament, KOSIEN.BIN (whatever
  the club), with its secret-move box.
- **0x26** → 0x75: a sports club's nationals final, TAI_MAS.BIN (soccer,
  swimming, basketball seen; the "Caster" label); with a culture club it
  returns to the title screen.
- **0x27** → 0x76: a culture club's contest; MASTER.EXN switches on the
  club (`0x80132478`, jump table `0x8013BA68`): 0 Literature UEKI, 1
  Drama EN_GP, 2 Science NOBEL, 3 Computers G_CON (then its shoot-'em-up
  minigame), 4 Art MOKUTEN (目展, the game's Nitten parody: "Meten"), 5
  Band SUI_CON. With a sports club it returns to the title screen.

Practice matches (RENSYU.EXN, state 0x73, `SHIAI/SIAI_TX.BIN`): forcing
the state alone returns to the title; their record isn't found yet, so
`practice_matches.json` was promoted unverified.

**Which girl speaks which part (found 2026-11-30 for the rewrite, from
the code).** These files have no per-girl section tables, so
`scene_script.py` can't name the speaker:
- `SIAI_TX.BIN`: RENSYU.EXN reads each girl's first part from a table
  on its stack (sp+0x30, indexed by the girl at `0x801342D0`), in game
  girl order: parts 41–44 Shiori, 45–48 Mio, 49–52 Yuina, 53–56 Ayako,
  57–62 Saki, 63–66 Yukari, 67–71 Nozomi, 72–75 Mira, 76–79 Yuko, 80–83
  Megumi, 84–87 Yumi, 88–89 Miharu, 90–93 Ijuin. Part 94 (the player
  calling after a girl as she leaves) is set only for girl 11, Miharu
  (`0x80132BE4`–`0x80132C0C`).
- `TAIIKU/F_DANCE.BIN` (folk dance): TAIIKU.EXN `0x8013268C`–`0x80132708`
  computes the part as `girl * 3 + 5/6/7`, the 5/6/7 from a 5-level rank
  (`0x8008667C`): parts 5–37 are girls 0–10, three moods each.

## 7. Graphics

### General
- Most graphics are **raw pixel data with separate palettes**, not TIM files.
- Uploads go through `0x8004435C(x, y, w, h, [sp+0x10] = source)` (x and w
  in halfwords). `TITLE.NBN` comes in 64×128-halfword blocks (16 KiB: 128 px
  at 8bpp, 256 px at 4bpp); `MAINROM.NBN` in **32×128-halfword chunks**
  (8 KiB, 64-byte rows). Palettes are uploaded as 256×1 (256-colour CLUTs).
  Log the uploads to learn a file's layout (testing.md, "Does this code ever
  run?", `--stack 6`).
- **Texture slots and queued uploads** (2026-12-02): most code doesn't call
  LoadImage itself but queues uploads that run later (`0x80043A84`):
  `0x80048514(slot, src, mode)` uploads one 128×128-texel sheet to texture
  slot `slot` (VRAM x = 64·(slot & 15), y = 16·(slot & 16), 128 rows) at
  128 >> `mode` halfwords wide: **mode 1 is 8bpp (`0x4000` bytes), mode 2
  4bpp (`0x2000` bytes, 64-byte rows)**. `0x80043914(src, row, a2, a3,
  [sp+0x10] k)` queues a CLUT from src + 512·k (`0x80043B74`): rows below
  `0x20` are 256-colour CLUTs at VRAM (0, `0x1E0` + row); a3 picks how the
  STP bits are treated. `tools/vram_uploads.py` lists every read and upload
  in the EXE and the overlays with their constant arguments resolved,
  through descriptors, the overlay's own data and the file's own pointer
  lists, by file.
- **Get the row width right before reading anything into the art.** Rendering
  64-byte rows as 128-byte rows interleaves two rows: every glyph looks half
  height and the sheet looks like two copies side by side.
- To tell 8bpp from 4bpp: render a region as 4bpp. If shapes show vertical
  1-pixel striping, it's really 8bpp.
- `*.BS` are MDEC-compressed stills (next section); `*.STR` are movies in
  the same bitstream, not yet handled.

### BS stills (`BS/`, `PROLODIR/`, `NAME_ENT/`, `FUKUTEST/`, `TACO/`; 2026-12-02)

The scene pictures behind the dialogue, the dates and events, the prologue.
313 files on the disc; all decode with the launcher's decoder
(`app/src/pictures/decode.jai`, checked by `app/tests/pictures_test.jai`).

- **Header** (8 bytes, little-endian u16s): the run-length stream's size
  in 32-bit words (once decoded), `0x3800`, the quantization scale (low 6
  bits), the version (1 or 2; **3** in `TACO/3D_0.BS` and `3D_1.BS`, the
  shooter's two pictures).
- **Bitstream:** little-endian 16-bit words, each read from its top bit.
  Per 8×8 block: the DC, then MPEG-1 AC codes (table B.14) until `10`, the
  end of block; `000001` escapes a 6-bit run and a 10-bit level.
  - Versions 1 and 2: the DC is 10 raw bits.
  - Version 3: the DC is a difference from the last block of its kind (Cr,
    Cb, Y), coded with MPEG-1's DC size codes (luma and chroma tables), the
    value times 4.
  - Blocks come six to a macroblock (Cr, Cb, Y1–Y4). The data ends with
    zero padding: 32 zero bits where a block would start mark the end.
- **Decoding:** DecDCTvlc (`0x80086870`) builds the run-length stream and
  the MDEC turns it into pixels with the tables libpress's MDEC_rest(0)
  uploads: quantization at `0x800CA380` (command word, then 64 luma and 64
  chroma bytes), IDCT at `0x800CA404` (command word, then 64 s16). The
  launcher reads them from the EXE and shares the PC version's MDEC
  decoder (`native/src/hle/mdec_decode.jai`).
- **Layout:** 16×16 macroblocks **column by column** (top to bottom, then
  the next column), as the still decoder `0x800536AC(x, y, w, h)` reads
  them out.
- **Size:** not in the file. It's what the call site passes to
  `0x800536AC`, so it's known from the macroblock count:

| Macroblocks | Size | Used for (call site) |
|---|---|---|
| 120 | 320×88 (96 decoded) | the main screen's scene strip, `BS/C_*` (EXE `0x8005758C`) |
| 200 | 320×160 | dates and events, `BS/D_*`, `BS/I_*` (EXE, DATE/DATE2.EXN) |
| 240 | 384×160 | four wide date scenes (DATE.EXN `0x80146514`) |
| 300 | 320×240 | full screen: `BS/X_*`, `TACO/*`, the ending (ENDING, ETC, TACO, NAME_ENT.EXN) |
| 400 | 640×160 | the prologue's pan, `BS/P_*`, `PROLODIR/` (NAME_ENT.EXN `0x801457FC`) |

- **Prefixes** in `BS/`: `C_` the main screen (31), `D_` dates (181), `I_`
  events (81), `P_` the prologue, `X_` two full-screen specials. Plus
  `PROLODIR/` (8), `NAME_ENT/NAME_SAK.BS`, `FUKUTEST/TOKIMEKI.BS`.
- `FUKUTEST/EFONT162.TIM` is the only TIM file: a 256×256 sheet holding a
  small Latin font (italic capitals, digits, lowercase) in its top rows.
  Which screen uses it isn't known.

### Sprite frames (`SLPM_86.053`)

Most UI sprites (the main-screen stat panel, calendar, ...) aren't drawn
from coordinates in code. Sprite objects (e.g. at 0x8011F2xx) hold a **frame
number**, and the renderer (`0x80047804`–) looks the frame up in a pointer
table at **`0x800C975C`** (190 entries, static data in the EXE, file offset
= address − 0x80040800). Found with a read watchpoint on an object's frame
field while the screen was showing.

Frame data: `s16 part count, x offset, y offset, 0`, then one 14-byte part
each: `s16 x, y, cell, attr, 0, w, h`. `cell` counts 8×8 tiles in a 128 px
wide strip: tile `c` is at x = (c % 16)·8, y = (c / 16)·8. For the main-screen
sheet the strip is `MAINROM.NBN` chunk 4 (rows 0–127) followed by chunk 9
(rows 128–255). `attr` selects texture page/CLUT (0x3100 for the calendar
characters and labels, 0x3080/0x308D/0x30Fx for frame art); not decoded
further.

Changing a part's `cell` is a 2-byte patch (`translation/main_screen.json`),
which is how cells shared by two meanings get separated.

| Frame | What |
|---|---|
| `0x3C` | vertical calendar: parts 3/4/5 = 年/月/日 suffixes (cells 44/14/42), part 6 = the `( )` around the weekday (cell 98), plus borders |
| `0x3D` | stat panel: parts 25/26/27 = the three 32×40 label columns (cells 268/348/428), parts 14–24 the dashes (cell 100) and borders |
| `0x44`–`0x4D` | digits 0–9 (8×16) |
| `0x52`–`0x58` | weekday Monday…Sunday (cells 14, 32, 34, 36, 38, 40, 42). Monday **shares** the 月 cell and Sunday the 日 cell with the calendar suffixes |

### `FUKUTEST/MAINROM.NBN` (108,544 bytes, no checksum trailer)

Main-screen and command-screen art: command icons, stat panel, calendar
characters, girl-info labels, town-news banners. Loaded at boot to
0x80180000 (53 sectors, before the title) and uploaded once, so a change
needs a reboot to show (a save state keeps the old VRAM). 4bpp, 13 chunks of
8 KiB = 128×128 px, **64 bytes per row**. Uploads (file offset → VRAM
halfword x, y): 0x00000 → (0x380,0x180), 0x04000 → (0x380,0x100),
0x06000 → (0x2C0,0x100), 0x08000 → (0x300,0x180), 0x0A000 → (0x3C0,0x180),
0x0C000 → (0x3E0,0x180), 0x0E000 → (0x340,0x100), 0x10000 → (0x2C0,0x180),
0x12000 → (0x340,0x180), 0x16000 → (0x3C0,0x100), 0x18000 → (0x300,0x100).

- **Chunk 4 (0x8000):** row 0: digits 0–9 (8 px each), ● × ▲ ?, 月 (x112);
  row 16: 火 水 木 金 土 日 年 (16 px cells, x 0–96); row 48: the `( )`
  weekday bracket cell (x16) and the stat dash (x32). Glyph fill index 9,
  drop shadow index 10 at (+1,+1).
- **Chunk 9 (0x12000):** x 96–127, rows 0–119: the stat labels, one 40-row
  block per panel column (体調 芸術 容姿 / 文系 運動 根性 / 理系 雑学 ストレス),
  a label every 14 rows. The dash sprite starts ~27 px into the label, so
  that's the usable width. x < 96: panel frame art.
- Chunk 0 is the command icons, chunk 1 girl-info labels (星座, B.W.H, 電話,
  血液型). **The info card doesn't use them**: checked on screen 2026-10-11
  (Yoshio, "Ask girls' views", Shiori). Its labels are add_text strings
  (`phone_calls.json`) and its values come from JOHO.NBN (`info_card.json`).
  No screen showing these cells has been found, so they're left as they
  are. Chunk 11 the date-spot magazine art (メモリアルスポット masthead and
  issue labels; left as they are, like the title logo).
- **Town News headlines** (found 2026-10-11): EXE frames 126–133 (table
  `0x800C975C`) draw the eight banners 中央公園紹介 … プラネタリウム特集, each a
  24-row strip: part 1 up to 128 px plus a tail part. Their cells use one
  texture page: cells 2048–2303 = chunk 2, 2304–2559 = chunk 7, 1792–2047 =
  chunk 11 (confirmed by rendering the frames). Headlines 1–5 are chunk 2
  rows 0/24/48/72/96 (widths 128/120/112/128/112), 6–8 chunk 7 rows 0/24/48;
  the tails sit at chunk 2 x 120–127 y 24–47 and x 112–127 y 48–71 and
  96–119, and chunk 11 x 0–47 y 104–127. Each banner has its own colours
  (ink 2/7/12 with shadow 4/9/14). Translated in `town_news_banners.json`
  (`tools/redraw_labels.py`, big bold letters, tails cleared).

`FUKUTEST/EXAMINE.NBN` (loaded by ETC.EXN for the end-of-term exam
results) is 4bpp with 64-byte rows: file `0x0000`–`0x1FFF` and `0x2000`–
`0x3FFF` are byte-identical copies of MAINROM chunks 4 and 9, so
`exam_results.json` applies the same image patches there; rows 314–325
hold the board title 期末試験結果発表 (ink 9, shadow 0xA down-right).
`NAME_ENT/NAME_ENT.NBN` is the same 4bpp/64-byte layout (render it at
128-byte rows and it looks like two half-height copies) for its first
sheet only (the label strip, +0x200, 16-colour CLUTs from +0). From
+0x2200 come six 8bpp 128x128 sheets (3 columns, 2 rows: a 384x256
picture of Shiori in uniform), with their 256-colour CLUT right after them
at +0x1A200; the frame table follows at +0x1AF58. The Image Viewer shows
both (2026-12-02; the strip's CLUTs from a native dump of the forced name
entry, whose screen came out scrambled natively, so only the records were
used).

`CALROM.NBN` (loaded at 0x801A0000 on the main screen) holds the Calendar
command's month pages, which are already in English (MON TUE …). The file
starts with 36 pointers (to 0x801A0000 + offset), one per month from April
1995 to March 1998; each points to a 128-texel-wide 4bpp page (64-byte
rows, about 0x2100 bytes, not row-aligned in the file: the first is at
+0x90). Recorded natively (2026-12-02, the calendar icon on the main
screen, frame 3700 of a `tkn run` from the mainloop card): April and May
1995 are drawn as two sprites each, the whole page in the EXE's CLUT
0x859A0 and the month number (x 48-71, y 0-15) in 0x85980; the Image
Viewer draws all 36 pages that way.

### Portraits (`BUSTUP/*.BIN`; 2026-12-02)

The characters' bust-ups beside the dialogue: 164 files of 92,160 bytes
(45 sectors, checksum trailer), named by character and pose: `AS` Yuko,
`HI` Yuina, `HU` Shiori, `IJ` Ijuin, `KA` Ayako, `KG` Mira, `KI` Mio, `KO`
Yukari, `KY` Nozomi, `MI` Megumi, `NI` Saki, `SA` Yumi, `SO` Sotoi, `TA`
Miharu, `YO` Yoshio. The file is loaded whole to **`0x80180000`**, and the
pointers in it are absolute for that address. Found from the file and the
EXE code that uses it (2026-12-02); decoded by the launcher
(`app/src/pictures/decode.jai`, `portrait_*`), with every file checked by
`app/tests/pictures_test.jai`.

| File offset | What |
|---|---|
| `0x00` | u16 part count (6 in every file), then 3 u16 (varies, `0x50` in all but one, 0; not needed to draw) |
| `0x08` | 6 parts of 7 s16: x, y, cell, `0x1000`, 0, w, h |
| `0x5C`, `0x70` | two tables of 5 u32 (e.g. 4,1,1,1,2): the blink and lip-flap timing, by their use |
| `0x84` | 5 pointers to the sheets (`0x801820AC` + `0x4000`·k), then `0x80180000`, `0x8018005C`, `0x80180070` |
| `0xA4` | u16 5, 1, 2, 0 (the same in every file) |
| `0xAC` | CLUT block, 16 × 256 BGR555; only the first CLUT holds colours |
| `0x20AC` | 5 sheets, 128×128 8bpp each (`0x4000` bytes) |
| `0x160AC` | a byte 2 (every file), zero padding, then the `[sum16][12 10]` trailer |

- **Cells:** a part's `cell` is sheet × 64 + the 16×16 cell in it (eight
  to a row), and the part is the w×h rectangle starting at that cell.
  Colour 0 (`0x0000`) is transparent.
- **The parts:** 0 the head (128×128, sheet 0), 1 the body under it
  (128×32 at y 128, sheet 1), 2 and 3 strips beside them (e.g. 16×96 at
  x 128: an arm, a bag, a racket; 16×16 and empty in most files), 4 the
  **face** (48×32), 5 the **mouth** (16×16). x can be negative (−8) or 8:
  the pose isn't always flush with the head's cell.
- **Faces:** sheets 2–4 each hold 2 × 4 tiles of 64×32: a 48×32 face and,
  to its right, a 16-wide column of two mouth tiles (the lip flap, more
  and more open). Rows 0–1 are the expressions, rows 2–3 the same faces
  with the eyes half-closed or closed (the blink). Part 4 names the face
  the pose opens with; the head (part 0) already has nearly the same face
  drawn in, so the pose reads whole without the face part.
  Most files have 10 different expressions; the minor characters and
  special poses repeat one face into several slots, down to 1–4
  different ones (1,436 different in all, of 1,690 non-empty tiles).
- **The code:** the overlay that shows a portrait checks the pointers at
  `0x80180084`… (e.g. `0x80083474`, `0x800866E8`) to see whether the file
  is the one already loaded, then calls `0x80062DBC(CLUT, sheets, header,
  tables, …)`. It uploads the five sheets and the CLUT (`0x80048514` per
  sheet), then makes the face and mouth sprites at
  `0x801217F4`/`0x801217D0` from parts 4 and 5 (UV 0,0 and 48,0 in the
  face sheet), and parts 2 and 3 when the count is above 3. Bit 31 of the
  face and mouth sprites' first word is set at setup and by `0x80062D14`,
  and cleared by `0x80063668`, always for both together (by its use, set
  means not drawn). The code around `0x80063560` moves both sprites' U by
  `0x40`, to the next column's face.
- **The launcher's stills** draw parts 0–3 and each expression's face tile,
  without the mouth tile (the face's own mouth is the closed one; the
  mouth tiles are the talking frames). Not compared with the game on
  screen yet.

### Event pictures (`EVENT/*.BIN`; 2026-12-02)

The pictures of the girls' special events (`EV_xx##`, `xx` as the
portraits' letters but `FU` for Shiori) and the camp bath (`NOZOKI1`–`5`):
78 files with checksum trailers, loaded to **`0x801B0000`** (`EV_KI10` to
`0x801AE000`) by GEKO, DATE, SHOUGATU, SHUGAKU and KANGEI. Worked out from
the files and the overlays' code (2026-12-02); decoded by the launcher
(`event_pictures`, `event_decode`), every file checked by
`app/tests/pictures_test.jai`.

- **Layout:** the 256-colour CLUT at file `0x0` (BGR555, colour 0
  transparent), then 128×128 8bpp sheets of `0x4000` bytes from `0x2000`.
  Sheets 0–5 are the picture: 320×160, sheet k at column k % 3, row k / 3,
  cut to 320×160 (sheets 2 and 5 use their left 64 columns, sheets 3–5
  their top 32 rows; the rest of them holds other tiles). Most pictures
  are transparent around the figures; `EV_FU01` and `EV_NI06` paint a
  background.
- **After the picture:** more sheets with the tiles that animate (eyes,
  mouths, a hand, an alternate pose), a few small tables (records like the
  portraits' parts: a count, then x, y, cell, a word, 0, w, h), and lists of
  absolute pointers into them. Not decoded further: the launcher shows the
  picture as it is first drawn.
- **The code:** each scene's overlay fills a descriptor with constant
  addresses before drawing, e.g. GEKO `0x801393C0` for `EV_AS01`: the
  animation lists (`0x801CE0FC`, `0x801CE100`, `0x801CE120`), a halfword
  from the file, the CLUT `0x801B0000`, and the six sheets `0x801B2000` +
  `0x4000`·k. `0x80084E90(six sheets)` uploads each with LoadImage
  (`0x8004435C`: x = `0x140` + `0x40`·k, y = `0x80`, 64 halfwords × 128)
  and makes the six 128×128 sprites. A scan of the overlays' constant
  stores finds 141 such descriptors (GEKO, DATE, SHOUGATU, SHUGAKU, ETC);
  all follow this layout (some add one pointer more: `EV_FU01`'s second
  CLUT at `0x26000`) except DATE `0x801461B0` (`TARA_OBJ/KANRAN.BIN`, read
  to `0x801AE000`, not an event file) and these two:
- **`EV_KG10` and `EV_KI10`** hold two pictures: a CLUT at `0x0` with
  sheets from `0x4000` and a CLUT at `0x2000` with sheets from `0x20000`.
  SHOUGATU `0x8013961C` draws the first while the month byte `0x800E62BF`
  is 6–9 and the second otherwise: the summer and the winter uniform.
- **The prologue's cut-ins** (`PROLODIR/CUT_05`…`CUT_16.NBN`, 8 files,
  the entrance ceremony, NAME_ENT.EXN): the same six-sheet 320×160
  picture, sheets from `0x0` and the CLUT after them at `0x18000`
  (recorded natively on `CUT_05` at frame 5100 of the `prologue` scene,
  2026-12-02); the Image Viewer shows them under Prologue. The `O_xx.NBN`
  files beside them are the cut-ins' animation tiles: a frame table
  (count, then parts: x, y, cell, attribute, w, h), one 8bpp sheet (from
  `0xD0`/`0xA0`) and CLUTs, some drawn with another file's (`O_05` with
  `O_01`'s `0x4890`); not decoded, like the events' tiles.
- **`FUKUTEST/NOZOKI.NBN`** has the cut-ins' layout too (six sheets, CLUT
  `0x18000`): a camp-bath picture of the girls in gym clothes, drawn whole
  by that CLUT (seen only in the viewer; which overlay loads it wasn't
  looked into).
- **`EV_HI06`** isn't a picture but 4 sheets of standing parts for the
  school trip (SHUGAKU.EXN, through the same six-sheet drawer: CLUT +0
  row 0x11, sheets from +0x2000); the Image Viewer shows them with the
  sprite sheets. **Not pictures:** `UFOCATCH.BIN` (DATE, to `0x801D0000`, the crane game) and
  `KATA_KAR.BIN` (1 sector, to `0x801E4000`) are sprite sets for their own
  code. A native dump of Yuko's crane game (2026-12-02, the
  `date_yuko_arcade` scene at frame 8600) shows the crane and the prizes
  are `EV_AS02`'s picture; from `UFOCATCH.BIN` only a 48×16 strip of light
  dots (+0x2094, CLUT +0x200) was drawn. `KATA_KAR.BIN` starts with
  halfword triples (a table), not pixels.
- **ETC.EXN** has a table of the event files' LBAs at
  `0x8014F6C0` (−1 for none) and their sector counts at `0x8014F828`
  (bytes); `0x8013EB90` reads entry k to `0x801B0000` (in its mode 2;
  KG10 and KI10 by reads of their own in mode 8). What shows the pictures
  there wasn't looked into.

### Scene animations (`MAIN_SD`, `CLUB_SD`, `HOLI_SD`, `ETC_SD`; 2026-12-02)

The little sprite scenes the main screen plays after a week's command:
the player studying, training with his club, sleeping in, and the girl
who joins in beside him. 72 `SD_Pxx.NBN` files (MAIN_SD 25, CLUB_SD 32,
HOLI_SD 12 of 83,968 bytes; ETC_SD 3 of 18,432), no checksum trailer.
Worked out from the files and the EXE's code (2026-12-02); drawn by the
launcher (`sd_lookup`, `sd_parse`, `sd_board`), every file checked by
`app/tests/pictures_test.jai`.

- **Loading:** the EXE reads the file (`0x29` sectors) to **`0x801E0000`**
  (`0x80074268`, `0x8007429C`; HOLI `0x80074FD4`; ETC_SD from ETC.EXN, its
  LBAs at `0x8015071C`, and `SD_P31` by the EXE at `0x80074218`). The LBA
  tables: MAIN_SD then CLUB_SD at `0x800B67AC` (57 words, index in
  `0x801230D0`; the 19 `C_01_*` stills of the scene strip are just before,
  from `0x800B6760`), HOLI_SD at `0x800B69E0` (13: the 13th is
  `MAIN_SD/SD_P06` again).
- **Where things are:** the file has no header. Four setup functions
  (`0x8007C560` MAIN, `0x8007C5CC` HOLI, `0x8007C638` CLUB, `0x8007C6A8`
  ETC) take the file's entry in a table of three u16 offsets (MAIN
  `0x800C9F60`, HOLI `0x800C9FF8`, CLUB `0x800CA048`, ETC `0x800CA108`;
  6 bytes an entry, in LBA-table order) and store `0x801E0000` + each:
  the list of sheet pointers (`0x80125CB0`), the list of frame pointers
  (`0x80125CA8`) and the list of script pointers (`0x80125CAC`); the CLUT
  is `0x80125CA4` = the file's start. The sheet list ends where the frame
  list starts, the frame list where the script list starts; the script
  list runs until a word that isn't a pointer below the first sheet.
- **Layout:** the 256-colour CLUT at `0x0` (512 bytes; the pixels use the
  whole range), frames from `0x200`, then the scripts and the pointer
  lists, then 1–5 sheets of 128×128 8bpp (`0x4000` bytes each, e.g. from
  `0x4E0`); the rest of the file is zero.
- **Frames** are the EXE's sprite frames (§7 "Sprite frames": `s16 parts,
  x, y, 0`, then 14-byte parts), 4-byte aligned, but the parts here read
  `x, y, cell, texture word, flags, w, h` (the renderer `0x80047804` reads
  the flags at +8: bit 1 flips x, bit 0 flips y; no file uses them).
  **`cell` counts 16×16 cells, eight to a 128-px row, the sheets one under
  the other** (cell 64 is sheet 1's first): checked by drawing every frame,
  which joins seamlessly that way (heads on bodies) and not with the 8×8
  tiles of the EXE's own frames.
- **Scripts:** an `s16` step count, then `(frame, duration)` pairs. The
  renderer takes the frame from `script[obj+0x16][obj+0x18]`; the stepper
  (`0x80047FC0`–`0x80048248`) moves on when the object's timer passes the
  step's duration, and what happens after the last step is the object's
  flags (byte 2): these objects get 5, so the scene plays once and holds
  its last frame.
- **The two objects** (sprite objects at `0x80120650` and `0x80120694`,
  stride 0x44; e.g. `0x8007437C`): the player at (−0x50, −0x40) runs
  script v, and a second object at (−0x18, −0x40), 0x38 to his right, runs
  script v + 2. v is 0 or 1 (from the command's record at
  `0x800E6280 + 4·k + 0x69E`; its parity picks sound `0x501` or `0x502`
  at the end: the two outcomes, ending in different thought bubbles). The
  second object is skipped when the record's byte `+0x69F` is `0xF` or a
  few other conditions hold: it's the girl who joins in. Files with two
  scripts (HOLI_SD, ETC_SD's `SD_P30`) have no girl; `SD_P09`, `SD_P27`
  and `SD_P31` have one script. CLUB_SD `SD_P14`–`SD_P17` have six:
  scripts 4 and 5 are more of the girl's, with other last frames; no code
  read so far runs them, and the launcher doesn't draw them.
- **`W` files** (`SD_P00W` …) are the same scene in the winter uniform
  (same scripts, a few frame timings differ).
- **Not decoded:** which command each file belongs to (the index comes
  from tables at `0x800B6890`–), the screen position of the window, the
  draw order of the two objects where they overlap (the launcher draws the
  girl over the player), and the thought bubbles in the sheets no frame
  uses (Shiori's hearts in `SD_P00`).

### Ending pictures (`END_OBJ`, `LASTPHOT`, `STAFF2`; 2026-12-02)

The pictures of the ending (ENDING.EXN) and of the staff roll and last
photo after it (ETC.EXN). Worked out from the files and the overlays' code
(2026-12-02, listings of ENDING.EXN at base `0x80132000` and ETC.EXN);
decoded by the launcher (`grid_decode`, `staff_decode`), every file checked
by `app/tests/pictures_test.jai`. Most are grids of 128×128 8bpp sheets
(`0x4000` bytes, sheet k at column k % columns, row k / columns) with a
256-colour CLUT.

- **The girl at the tree** (`END_xx.BIN`, letters as the portraits'):
  ENDING.EXN switches on the girl byte `0x800E71DF` (table `0x8013C040`),
  reads her file to **`0x801A0000`** (Shiori's at `0x80136F20`) and calls a
  setup per girl (`0x80134DE0` Shiori … `0x80135AA0` Ijuin) that fills a
  descriptor: three animation lists, a halfword, the CLUT (the file's
  start) and 12 sheets from file `0x2000`. `0x801362E0`–`0x80136470`
  uploads the CLUT (`0x80043914`) and the sheets (0–5 to VRAM y `0x80`,
  6–11 to y `0x100`, x `0x140` + `0x40`·k); `0x80136514` makes 12 sprites,
  sprite k at x = (k % 3)·128 − `0xA0`, y = (k / 3)·128 − `0x188`: **one
  384×512 picture**, transparent around her, taller than the screen. The sheets after
  the twelfth hold the tiles that animate (eyes at (112, 104), 48×32),
  not decoded further. Two girls have a second file: **`END_KI2`** (Mio
  without her glasses, setup `0x80135BB0`) when bit 14 of `0x800E6480` is
  set, and **`END_KY2`** (Nozomi, `0x80135CC0`, differing only by a lock
  of hair behind her neck) by bit 0 of `0x800E67C2`. `END_IJ` is Ijuin's
  secret ending (the blonde girl). **`EBD_KY`** is a third Nozomi that no
  code read so far loads.
- **`END_AL.BIN`**, the ending alone (the player sitting in a spotlight):
  read at `0x8013B8F4` to `0x801A0000`, setup `0x8013B6A0`; two CLUTs at
  file `0x0` and `0x22000` (the same colours) and six sheets from `0xA000`
  drawn by the event pictures' `0x80084E90`, which places sprite k at
  ((k % 3)·128 − `0xA0`, (k / 3)·128 − `0x78`): the whole 320×240 screen.
- **Not pictures by themselves:** `END_TREE.BIN` (read `0x80137138` to
  `0x80180000`, setup `0x80134D20`; a CLUT at `0x1A000` and three sheets
  from `0x2000` uploaded side by side at VRAM y 0 make a 384×128 strip of
  the tree's leaves that hangs over the top of the screen, and sprites
  with a second CLUT at `0x0`) and `RUNNING.BIN` (read `0x801349B8` to
  `0x80180000`, setup `0x80133C10`; CLUTs at `0x0` and `0x200`, six sheets
  from `0x4000` at VRAM y `0x80`: a tree in silhouette and a slope). Both are layers over other pictures; the launcher
  shows END_TREE's three leaf sheets (the other three are empty) and
  RUNNING's six sheets in a row, once in each CLUT (they differ in the
  rim's colour, red or white; which shows when wasn't looked into).
- **The staff roll** (`END_OBJ/STAFTXxx.BIN`, `STAFF2/STAF2xx.NBN`, 14 each:
  the 13 girls and Yoshio): ETC.EXN reads five at a time (`0x80142F74`…,
  to `0x801C8000`–`0x801E8000`) and uploads each as three 128×128 4bpp
  sheets `0x2000` bytes apart (`0x801436E4`, `0x80048514` mode 2; §7
  "General"): **three portraits** of the girl (e.g. in uniform, in
  casual clothes, dressed up). The colours are one 16-colour
  CLUT uploaded to 14 CLUT rows: `STAFFCOL.BIN` + `0x20` for `STAFTX`,
  `STAF2COL.NBN` + `0` for `STAF2` (`0x80142EE8`–`0x80142F4C`). The word
  `0x8015014C` picks the set; what sets it isn't known. `STAF2` uses other
  letters for four girls: `KS` (Mio), `KT` (Ayako), `MK` (Megumi), `NZ`
  (Saki), matched by comparing each with its `STAFTX` twin (the two sets
  are redrawn, not copies).
- **The last photo** (`LASTPHOT/LASTP_xx.NBN`, 13: `IZ` is Ijuin's, `YU`
  Yumi's): ETC.EXN's LBA table `0x80150390` (in the order of the endings' girl
  table), read at
  `0x80145DCC` to `0x80180000`; `0x8004A1A0(sheets, …, columns 2, rows 2,
  x −0x80, y −0x78)` uploads and places four sheets from file `0x0`, CLUT
  at `0x10000`: 256×256, of which the screen shows 256×240. `ALL_C.NBN`
  (LBA `0x801503C4`, read at `0x80145CD0` when bit 11 of `0x800E7200` is
  set) is the all-clear picture, 3×2 sheets at
  (−`0xA0`, −`0x78`), CLUT at `0x18000`: 320×240.

### Sprite sheets (`BUNKASD`, `TARA_OBJ`, `FUKUTEST`; 2026-12-02)

The sheets of the culture festival's stage shows (`BUNKASD/B_*.BIN`, read
by BUNKA_SD.EXN to `0x80180000`), the props and effects scenes load from
`TARA_OBJ` (each file read by one or two overlays: SHUGAKU, KANGEI, MASTER,
DATE, DATE2, SHOUGATU) and the prologue's pictures and some menus in
`FUKUTEST`. Offsets from `tools/vram_uploads.py`; every sheet drawn and
looked at; drawn by the launcher from the table `SHEET_SETS`
(`app/src/pictures/decode.jai`), checked by `app/tests/pictures_test.jai`.
All are 128×128 8bpp sheets with 256-colour CLUTs in the file.

- **Stage shows:** 16 CLUTs uploaded at once (rows `0x10`–`0x1F`, from a
  pointer in BUNKA_SD's own data, `0x8013B804` for the first show), sheets
  uploaded by `0x80048514` mode 1 from a pointer list inside the file (e.g.
  B_BUNGEI's at file `0x288C8`). Two layouts: CLUTs at `0x0` and sheets
  from `0x2000` (or `0x200` for B_TENSOU, which has one CLUT), or a table
  header first: B_KINTA CLUTs at `0x3AA8` and sheets from `0x5AA8`, B_ROMEO
  `0xDE4`/`0x2DE4`, B_KARUTO sheets from `0x2D58` and CLUTs after them at
  `0x66D58`. Only the first few of the 16 CLUT slots are real palettes;
  the rest are fades or whatever bytes follow.
- **Which CLUT a sheet uses:** the files' sprite parts (14 bytes: x, y,
  cell, texture word, 0, w, h; cell 64·sheet + 8·row + column in 16-px
  cells) name it in the texture word's high byte: the high nibble is the
  same for the whole file (B_BUNGEI `0x5`, B_DENNOU `0x3`, B_ROMEO `0xB`,
  OPTION.NBN `0x2`, …), the low nibble the CLUT. B_BUNGEI's curtains use
  CLUT 1, its students CLUT 0. B_KINTA's parts use another encoding
  (`0x60A0`, `0x60B0`, …, not read); it draws everything with CLUT 0 (its
  CLUT 1 is a darker copy).
- **`TARA_OBJ`:** `BUS` (CLUT `0x200`, one sheet at `0x2000`), `CLUBMAST`
  (the contests' flames, CLUT 0, 13 sheets from `0x2000`, KANGEI/MASTER),
  `HANA` (petals, sheets from `0x4000`), `HOSI` (stars), `KANRAN` (a
  roller coaster drawn by the event pictures' six-sheet drawer: sheets from
  `0x0`, CLUT `0x18000`), `NI_PARA` (dotted light displays, drawn with
  colour-cycling CLUTs; shown with CLUT 0), `OMIKUJI` (the fortune slips,
  sheets `0x4000` and `0x8000`), `XMAS_PRE` (24 present icons, CLUTs 0–7 by
  the parts), `XMASTREE` (tree lights), `YUKI` (windows, CLUT `0x4000`).
  **Not drawn:** `HANABI` (fireworks: a 5-colour CLUT at 0 and another at
  `0x1A000`, bursts at offsets no plain sheet grid explains), `KIRAKIRA`,
  `HOUCHOU`, `OTAMA` (nearly empty particle sprites without a CLUT in the
  file), `OMIKUJI`'s other blocks (they aren't 8bpp sheets), `VIR_IWA` (one
  sector), `KARAKASI` (karaoke lyrics, text).
- **`FUKUTEST`:** `O_31_01`–`03` (8 sheets, CLUT `0x20000`), `O_31_04`/`06`
  (6, CLUT `0x18000`) and `O_31_05L`/`05R`/`07` (4, CLUT `0x10000`) are the
  prologue's pictures (NAME_ENT.EXN), sheets in reading order;
  `CLUBMAST.NBN` (a second set of contest effects), `FILESEL.NBN`'s first 8
  sheets (the album screen), `JOHO.NBN` (the info card's faces, CLUT
  `0x10200`), `OPEN.NBN` (the opening's close-ups, 20 sheets from `0x4000`,
  CLUT 0). `TITLE`, `OPTION` and `MAINROM` are in "Menu and minigame sheets" below.
  **Not drawn:** `EXAMINE` (a copy of MAINROM's chunks 4 and 9),
  `ALBUM`, `GIRLINFO`, `STAFF_R`, `STAFF_T`, `MEMCARD`, `XA` (not reached in
  a recorded run, so their CLUTs aren't known; `NAME_KAN` and `XA` start
  with tables; the main screen's Save/Load pages draw MAINROM's pieces,
  not `MEMCARD`; the `ending_shiori` scene stops before the staff roll),
  `NOZOKI` (in "Event pictures");
  `EFONT162.TIM` and `TOKIMEKI.BS` are drawn elsewhere (TIM, BS stills).

### Menu and minigame sheets (`TITLE`, `OPTION`, `MAINROM`, `KINGYO`, `TAIIKU`, `TACO`, `TBTA`, `NAME_ENT`, `CALROM`, `SHIAI`, `SHATEKI`; 2026-12-02)
Sheets whose sprites each pick their own CLUT, some from the EXE, so no
single CLUT draws a sheet. The pairing comes from the native port: `tkn
run <cue> --dump-vram F --dump-prims F` (VRAM as a PNG, every primitive of
frame F), then `tools/vram_match.py` finds where each 32x128-halfword VRAM
block came from (searching the files with bit 15 masked, since the PNG
drops it; against the English build's files, `tools/extract.py <english
cue> extracted/EN`, because the native port applies the patch) and which
file holds each primitive's CLUT. With `VRAM_MATCH_RECORDS=1` it prints a
record per primitive and sheet (file, base, stride, depth, VRAM place, the
texel rectangle read, the CLUT's file and offset), and `tools/ui_sheets.py`
turns the records into `app/src/pictures/ui_sheets.jai`: per sheet, the
CLUT that covered the most texels (texels nothing drew use it too) and the
rectangles drawn with another. Recorded runs (no state needed, the card
`.emu/memcard_backup/mainloop_…_1.mcd` in `--saves`): the attract loop
(frames 650–1950), the title menu (Start at 2000), the album and the main
screen (Circle at 2200, 2500, …), and each Options sub-screen (Start, Down,
Circle at 2000/2150/2250, then Down × item, Circle).
- **`TITLE.NBN`:** sheets 0x0–0x30000 (13, 8bpp, 128-byte rows) are the
  attract loop's photos, sheet k with CLUT 0x4C400 + 0x200·k; 0x34000–
  0x48000 (6) the lawn behind Shiori, 384x256 at VRAM (832, 0), CLUT
  0x4C000; from 0x4E200 (after the CLUT bank) the sprite sheets: Shiori's
  parts (CLUT 0x4DE00), the logo, copyright line and menu words (0x4E000).
  0x5E200 and 0x66200 weren't drawn in the recorded frames.
- **`OPTION.NBN`:** 8bpp sheets 0x200, 0xC200 (the background and the
  glyph strip, CLUTs 0x134F0/0x136F0) and 0x17CF0 (the logo, 0x1BEF0/
  0x1C0F0).
- **`MAINROM.NBN`:** the 4bpp chunks 0x0, 0x8000, 0xA000 and 0x12000 (64-byte
  rows) at VRAM (896/768/960/832, 384), each sprite with a 16-colour CLUT
  from the EXE (file offsets 0x85840–0x86160).
- **`EN_GAME/KINGYO.BIN`** (the shrine fair's goldfish scooping,
  EN_NICHI.EXN, state 0x82; recorded natively through
  `tools/emu/scene.py`'s `goldfish` scene with `tkn play --dump-vram`): CLUTs
  at +0 (rows 0x10-0x13 from +0, +0x200, +0x400, +0x600; row 0x1F from +0),
  8bpp sheets +0xA000 (a 64-texel water tile, repeated: slots 7-9 and
  0x27-0x29, CLUT +0), +0xE000 (the fish, drawn whole in CLUTs +0x200,
  +0x400 and +0x600: red, blue and gold), +0x12000 (the score panel) and
  +0x16000 (turtles and the scoop). `KINGYO.NBN` is a near copy (577 bytes
  differ) that nothing reads. EN_NICHI.EXN's entry (`0x80132000`) runs the
  goldfish game when the year byte `0x800E62BE` is 0x5F (1995) and the
  shooting gallery (`0x80136B10`) otherwise. **`SHATEKI.BIN`** (the
  shooting gallery, read to `0x801B0000`; recorded natively with the year
  set to 1996 in the same stop as the state swap, `extracted/` probe
  script: set one frame later, the goldfish game's set-up runs first and
  leaves its CLUTs in VRAM): CLUTs at +0 and +0x200, 8bpp sheets from
  +0x400 (prizes, the girls as targets, the stall, the shelves).
- **Sports day** (TAIIKU.EXN; the `sports_spoon`, `sports_borrow` and
  `sports_3leg` scenes, dumped at a frame mid-race): `TAI_BG.BIN` (the
  ground and the stands), `SPOON.BIN`, `KARI.BIN` and `NININ.BIN` (each
  race's runners, girls' faces and props) are 8bpp sheets read to
  0x8018F000, and each race's CLUTs are in its instruction card's file
  (`SPSETU`, `KASETU`, `NINSETU` +0 and +0x200), so the same ground is
  drawn in each race's colours (the viewer uses the spoon race's).
  `KARI.BIN` +0x48000 is a near copy of `TAI_BG.BIN` +0x8000, so the dumps
  are matched against only the files each race loads. `TAOPD`, `TAMA`
  (ball rolling) and the event files `T_KIS_EV`/`T_KIY_EV` weren't drawn in
  the dumped frames. Undrawn parts of a sheet keep its main CLUT (the
  borrowing race's green silhouettes may be shadow masks drawn blended).
- **The shooter** (Stardust Symphony EX, TACO.EXN, state 0x90; frames
  3800, 4500 and 6500 of the `shooter` scene): `D_IWA.NBN` (8bpp from
  +0x200, CLUT +0: the rocks' texture), `TACOETC.NBN` (4bpp chunks from +0,
  16-colour CLUTs from +0x8880: the score font, gauges, the Japanese
  instructions), `TACOTEX.NBN` (4bpp +0 and +0xA200, CLUTs from +0xA000:
  explosions and shots) and `ZK_2.NBN` (one 256x128 8bpp sheet from +0x8000,
  256-byte rows, its CLUT in `ENE_COL.NBN` +0xA00). The other textures
  (`T_*.NBN`, `ZK_0`/`ZK_1`, `JIMEN`, `BS00`/`BS01`, …) belong to models and
  stages that weren't on screen in the dumped frames; the `.TMD` files are
  3D models.
- **TwinBee** (TT.EXN, state 0xD0; frames 4300, 4500, 6800): `TBTA.DAT`
  holds 16-colour CLUTs from +0 and 4bpp chunks: the font, sprites and
  explosions (+0x4000–0x14000) and the map tiles and title backdrop
  (+0x42000, +0x44000). Some sheets (the sea, +0x46000, +0x50000,
  +0x52000) are drawn with CLUTs the game computes (colour cycling), found
  in no file, so they're left out; +0x4000's water parts use its file CLUT.
- **Club contest matches** (`SHIAI/SIAI_F`, `_B`, `_T`, `_S`, `_Y`: soccer,
  basketball, tennis, swimming, baseball; the sports finals, event type
  0x26 by club, and the baseball tournament, 0x25; dumped natively
  mid-match, 2026-12-02): 256-colour CLUTs from +0 (five; six in
  `SIAI_Y`), then three 8bpp sheets (from +0xA00; +0xC00 in `SIAI_Y`): the
  player, the opponents, the ball and effects. Each recorded match drew
  every sheet whole in one CLUT (B +0x200, F +0x400, S +0x800, T +0x600,
  Y +0x400), the others recolouring the opponents (and some effects):
  probably the other teams, but which one is drawn when wasn't looked
  into, so the viewer shows each CLUT as a numbered colour set. The rest of
  each file (from +0xCA00/+0xCC00) holds tables. `SIAI_TX.BIN` is the
  practice matches' text (§6).

### `FUKUTEST/TITLE.NBN` (438,272 bytes, checksum trailer)
- Holds the title logo, copyright line, the GAME START/OPTIONS menu cells,
  character art and 16 CLUTs. Loaded to 0x80180000 and uploaded from there.
- Pixel data in 16 KiB blocks, 128 bytes per row (8bpp). The layout of every
  block isn't fully mapped. The parts used so far:
  - **Menu cells:** block at file offset **0x60000**, rows 68–115, 16×16 cells:

    | Row y | Cells (x=0…127) |
    |---|---|
    | 68 | ゲームスタート *selected* (x 0–111), オ (x 112–127) |
    | 84 | ゲームスタート *unselected* (x 0–111), プ (x 112–127) |
    | 100 | シ (0–15) ョ (16–31) ン (32–47); x ≥ 48 is unrelated art, **don't touch** |

    The game draws each item's cells next to each other on screen, so a word
    drawn as one strip and sliced into the same cells displays seamlessly.
    The オプション cells here are the **unselected** (grey) version only.
  - **Highlighted OPTIONS:** a separate, contiguous 80×16 strip in the block
    at file offset **0x5C000**, rows 52–67, x 48–127 (オ プ シ ョ ン at x = 48,
    64, 80, 96, 112), in the blue selected style. On those rows **x < 48 is the
    pointing-hand cursor; don't touch it.** Found by shape-matching the grey
    オ/プ/シ cells (zero/non-zero pixel masks) against every 16×16 window of
    the file. A colour-index search missed it.
  - **Styles in the menu CLUT:** selected = outline index 8, fill gradient
    2,3,4,5,6,7,7,6,5,4,3,2 on cell rows 2–13. Unselected = outline 24, gradient
    18–23 the same way. Indices 10–15 and 25–31 are anti-aliasing blends.
  - **CLUTs:** 16 × 512 bytes in 0x4C000–0x4E1FF, **not stored in upload order**.
    VRAM upload # → file offset: 0→0x4C400, 1→0x4C600, 2→0x4C800, 3→0x4CA00,
    4→0x4CC00, 5→0x4CE00, 6→0x4D000, 7→0x4D200, 8→0x4D400, 9→0x4D600,
    10→0x4D800, 11→0x4DA00, 12→0x4DC00, **13→0x4E000 (menu)**, 14→0x4DE00,
    15→0x4C000.
- Colours are 15-bit BGR (`r = c & 31`, `g = c>>5 & 31`, `b = c>>10 & 31`; bit 15 = STP).
  Index 0 / colour 0x0000 is transparent.

### `BATTLE/*.BIN` (school-trip RPG battles, `RPG_BAT.EXN`)
- RPG_BAT loads one file per battle at 0x80180000 (e.g. `VS_HABU.BIN`, LBA
  14934, file name list at `0x8013A074`–`0x8013DCD0`). The file carries its own
  sprite frame table (VS_HABU: `0x801B576C` = file 0x3576C; frames as in
  the EXE: `s16 parts,x,y,0` + 14-byte parts `x,y,cell,attr,0,w,h`) and its
  pixel chunks. Sprite objects are the usual 0x44-byte ones from 0x80120650.
- **Frame cells count 8×8 tiles of 128×128 8bpp chunks**: cells 0–255 are
  the UI chunk, 256+ the background (frame 0, 320×168) and the rest.
- **The UI chunk isn't 0x4000-aligned.** VS_HABU's starts at **0x20A10**
  (128-byte rows from there): checked against the window gradient (cell 48),
  the highlight bar (cell 144) and the digits (cells 224–233). Every battle
  file with a command menu has a copy: PARK, UTYU, VS_PARK, VS_UTYU at 0x80;
  VS_KUMA 0x188F0, VS_SIKA 0x188D8, VS_ROBO 0x2B258, VS_UFO 0x2D35C. They
  differ by 0–177 pixels outside the labels. The other `VS_*.BIN` (read to
  `0x801C7000`/`0x801D8000`, below) have no such chunk.
- **Command menu** (frames 4–7): 32×16 cells. The bright versions are cell 60
  攻撃 (96,24), cell 92 防御 (96,40) and cell 12 奥義 (96,0), in ink 0x18 with
  a 0x1A shade. They sit on a 40×16 bar (cell 144) that the CLUT turns red
  when highlighted. The dim versions are cells 151 (32×32, 攻撃+防御 at
  (56,72)) and 234 (奥義 at (80,112)), in 0x10/0x12. ミス (miss) is cell 149
  (40,72), 16×8 in 0x10/0x12, and cell 165 (40,80) in 0xEE/0xEF (frames 64/65).
  All of these are redrawn as Fight/Guard/Skill/Miss in `battle_menu.json`
  (`tools/redraw_labels.py`). "Attack" is 32 px and leaves no room for the
  shadow inside a 32 px cell; Miss is a hand-drawn 6-row bitmap.
- The menu words aren't text, so a search of RAM for 攻撃 finds nothing.
  The battle's names and lines are RPG_BAT's own text (`trip_battles.json`).
- **The files have no header; RPG_BAT knows their layout** (2026-12-02,
  listing of RPG_BAT.EXN at base `0x80132000`). The battle kind in
  `0x8015EB98` (1 habu, 2 deer, 4 bear, `0x10` the thugs' Boss, `0x800`
  robot, `0x80000000` UFO) picks a case of `0x8014D380`, which fills a
  descriptor with constant addresses into the loaded file: `0x8015EE8C`
  a list of five sheet pointers, `0x8015EEA4` the frame table,
  `0x8015EED4`/`EED8`/`EEDC` CLUT banks (more slots for the sprites).
  `0x80141170` uploads the five sheets to texture slots `0x15`–`0x19`
  (`0x80048514` mode 1) and `0x80142F70` the CLUTs (`0x80043914`, per
  kind; row `0x10 + n` from the `EED4` bank + 512·n).
- **The background is frame 0** of that table: six parts making
  **320×168**, each cell c is 8×8 tile c % 256 of sheet c / 256 in the
  list, its texture word's high byte the CLUT row. Per file (file offsets
  of the sheet list, frame table and CLUT bank): VS_HABU `0x35758`,
  `0x3576C`, `0x3D94C` (a beach at sunset); VS_SIKA `0x2D620`, `0x2D634`,
  `0x35814` (a souvenir shop); VS_KUMA `0x2D638`, `0x2D64C`, `0x3582C`
  (a statue on a plain); VS_ROBO `0x3FFA0`, `0x3FFB4`, `0x48194` (the
  same beach); VS_UFO `0x420A4`, `0x420B8`, `0x4A298` (a field at night).
  The Boss's battle (kind `0x10`, `0x8013A0CC`) reads VS_BAN to
  `0x80180000` and VS_PARK or VS_UTYU to **`0x801B1000`**: their sheet
  list is at file `0x14DC8` and frame table at `0x14DDC`, and their
  colours come from VS_BAN's bank at `0x2EB90` (a park with a slide, and
  a galaxy in space). Decoded by the launcher (`battle_decode`,
  `BATTLE_BACKGROUNDS`), every one checked by `app/tests/pictures_test.jai`
  and looked at whole. **Not drawn:** `PARK.BIN` and `UTYU.BIN` (the same
  backgrounds as VS_PARK/VS_UTYU, files differing elsewhere; no read of
  them was found) and the other `VS_*.BIN`
  (below).
- **Sprite sets** (2026-12-02). The descriptor has one triple per set:
  a sheet list, the set's frame table (in the enemy files right after
  the list), and a third table where the frames end (EE8C/EEA4/EEBC the
  UI and background above, 66 frames; **EE90/EEA8/EEC0 the enemy**;
  **EE94/EEAC/EEC4 the helper**; **EE98/EEB0/EEC8 the hero**;
  **EE9C/EEB4/EECC the club skill**; **EEA0/EEB8/EED0 the companion**).
  The per-battle switch's first store of each case takes its `lui` from
  the branch delay slot before the case (`0x8014D390`–`0x8014D3CC`):
  e.g. SIKA's EE94 is `0x801B781C` (`lui t3` at `0x8014D3A8`, `ori` at
  `0x8014D4E8`). `0x801410DC`…`0x801419A4` put them into sprite objects: the
  sheet list at object +0x34, the frame table at +0x0C, and a **CLUT row
  in byte +0x43** (0 for the UI, `0x12` the enemy, `0x18` the helper,
  `0x1E` the hero, `0x1D` the club skill, `0x1C` the companion). The EXE's drawer (`0x80047C24`) uses that
  row (VRAM y `0x1E0` + byte & `0x1F`) instead of the part's texture word
  when it's nonzero; with 0 the row is `0x10` + bits 8–11 of the word
  (object +5 bit 7 set). It finds the part's sheet in the object's own
  list by cell / 256 (`0x80048C84`, uploading it to a free slot if it isn't
  in one), so the texture slots don't matter for decoding. Row `0x12` is
  uploaded from the EED8 bank + 512·n (habu 0, deer 1, bear 2, Boss 3,
  robot 4, UFO 5), row `0x1E` from EEE4 + 0 (`0x80142F94`). File offsets
  (sheet list and count, frame table and count, CLUT): VS_HABU enemy
  `0x148E0`×3, `0x148EC`×24, `0x3594C`; VS_SIKA `0xC7E4`×3, `0xC7F0`×21,
  `0x2DA14`; VS_KUMA `0xC810`×3, `0xC81C`×16, `0x2DC2C`; VS_ROBO
  `0x9030`×7, `0x904C`×74, `0x40994`; VS_UFO `0x21234`×3, `0x21240`×29,
  `0x42C98`; the Boss in VS_BAN (`0x8018_8AC0`, kind `0x10`) `0x8AC0`×7,
  `0x8ADC`×29, `0x27190`; the hero in
  VS_HABU `0x3F9A4`×2, `0x14598`×29, `0x3B94C` (identical copies in
  VS_SIKA, VS_KUMA, VS_UFO `0x188CC`/`0x1C8CC` (list `0x4C360`), VS_ROBO
  (list `0x4A1CC`) and VS_BAN (list `0x30BC8`)). The **helper** (row
  `0x18`, from EEDC + 512·k, k = 0/1/2): VS_HABU `0xC1F8`×3, `0xC204`×18,
  `0x3994C` (a mongoose); VS_SIKA `0x3781C`×1, `0x4160`×12, `0x31A14` (a
  monk in a basket hat); VS_KUMA `0x37864`×1, `0x41FC`×16, `0x31C2C` (the
  hunter with a rifle). Decoded by
  the launcher (`battle_sprites_decode`, `BATTLE_SPRITES`) as a grid of
  every frame, each cropped to its parts; checked by
  `app/tests/pictures_test.jai` and looked at whole.
- **The party** (2026-12-02). `0x8015EBA4` picks it: when it's 1,
  `0x8015EBA0`, the player's club (0–11 in the club table's order:
  Literature, Drama, Science, Computer, Art, Band, Baseball, Soccer,
  Tennis, Swimming, Basketball, none), gives his club skill; otherwise
  `0x8015EB9C` the companion (0–10, 13). Reads: `0x8013DE5C` (jump table `0x8015BD0C`)
  reads the club's file to **`0x801D8000`** (VS_BUN, VS_ACT, VS_SCIE,
  VS_DENN, VS_ARTS, VS_BLOW, VS_YAKY, VS_SOCC, VS_TENN, VS_SWIM, VS_BASK,
  VS_HOME), `0x8013E094` (table `0x8015BD3C`) the companion's to
  **`0x801C7000`** (VS_HUJI Shiori, VS_KISA Mio, VS_HIMO Yuina, VS_KATA
  Ayako, VS_NIJI Saki, VS_KOSI Yukari, VS_KIYO Nozomi, VS_KAGA Mira,
  VS_ASA Yuko, VS_MIKI Megumi, VS_YUMI Yumi, VS_YOSI Yoshio; 11, 12 and 14
  read nothing). In the UFO battle Yuina's file isn't read (`0x8013E114`):
  her set (with her robot) is in VS_UFO, EEA0 `0x80180790`. Descriptors:
  `0x8014D9E4` (table `0x8015CEA0`) fills EE9C/EEB4/EECC per club,
  `0x8014DCB0` (table `0x8015CED0`) EEA0/EEB8/EED0 per companion, all
  constants into those files. Colours: row `0x1D` from the EEE4 bank +
  512·k, k per club 6, 7, 9, 8, 10, 11, 1, 2, 4, 5, 3, 12 (`0x80143374`,
  table `0x8015C3B0`); row `0x1C` from EEE0 + 512·k, k = the companion's
  number, except Yuina in the UFO battle, 3 (`0x801435D8`, table
  `0x8015C3E0`). Both banks are the same in every enemy file except
  VS_UFO's EEE0 bank, whose colours differ; the launcher reads the banks
  from VS_HABU and Yuina's UFO set with VS_UFO's. The club sets are the
  player's club skill (the hero performing it, the effects and the
  enemy's reactions, e.g. the Boss turned to stone in Drama's). All
  decoded (`BATTLE_SPRITES`, 25 sets), file offsets in the table there.
  **Not checked:** against the game's screen; the other companions'
  colours in the UFO battle (VS_UFO's bank).

### Sports day instruction cards (`TAIIKU/*SETU.BIN`, `TAIIKU.EXN`)
- Each event opens with a parchment card explaining the controls, drawn by
  the font-less **tile picture** system of the EXE, not by text: SPSETU
  (spoon relay), KASETU (borrowing race), TASETU (ball rolling), NINSETU
  (three-legged race, two pictures: a casual and a polite version). The
  file loads at 0x8018F000. The card is a full screen, 320×256 8bpp,
  uploaded to VRAM (0x140, 0) in 1280 8×8 pieces.
- **Format** (all little-endian):
  - CLUT at file 0.
  - Tile header `u32 pages, u8 8,8,4,4, u32 0x400, u32 blocks`. Its offset
    varies: SPSETU 0xE000, KASETU 0xE008, TASETU 0x12008, NINSETU 0x1E008
    and 0x1F020.
  - Then `blocks` block maps of 4×4 u32 entries, row-major. Entry byte 0
    holds the flips (bit 0 vertical, bit 1 horizontal), byte 2 the tile
    index within its page (16 per row), byte 3 the page.
  - Then a 20-byte screen header (`03 03 00 00 20 20 04 04 01 S 08 08 ...`),
    followed by 8 rows of 10 u32 block numbers. The row stride is S×0x20
    (0x800 or 0x40).
  - Pages are 128×128 8bpp (16 KiB). The file doesn't say where they are;
    they were found by decoding: 0x2000/0x6000, and for NINSETU 0xE000/0x12000
    (casual) and 0x16000/0x1A000 (polite). The loader fills in a page
    pointer table; SPSETU's file even contains one (0x129CC), saved from RAM.
- **Code:** the layer descriptors are at 0x801217A0 (20 bytes each: tile
  table pointer, map pointer, type, w, h, cell size).
  - **0x8004D1C8–0x8004D2C0** walks the screen map. It **skips entries
    whose low 16 bits are 0**: block 0 means "nothing here", and reusing it
    leaves VRAM garbage on screen.
  - **0x8004D3C8**(layer, block, …) draws one block.
  - **0x8004D6B8** copies a tile with its flips, then **0x8004435C**
    uploads it (`ra` 0x8004D64C).
- `tools/make_sports_cards.py` decodes each card, draws the English and
  re-encodes it with minimal changes (`sports_day_cards.json`). The changes:
  the Japanese glyph tiles are reused, blocks no longer on screen are
  renumbered (never block 0), and the decode is checked against the
  intended picture. The cards' text area (x 50–270, y 36–172) is plain
  colour 0x17. Ink is 0x11, red 0x2A, and the title uses hollow letters.
- The girl standing by the card and the pointing hand are sprites that the
  original also shows. The three-legged race's ひだり/みぎ (left/right)
  speech bubbles are separate minigame sprites, still Japanese.

## 8. Open questions / next research targets

1. **Dialogue beyond the prologue** (§6e): confirm the SERIFU load addresses
   in the game, find which scene code drives each file (and any line-timed
   events like Rei's), and where the remaining name codes (`S O W A M p m F`)
   come from. The ordinary speaker-label source and `{Y}` are now mapped.
   Check `BUNKA/`, `SPEAKTST/`, `EVENT/`.
2. **Text renderer leftovers:** the sprite drawer that places cached glyphs (for
   a true variable-width font later). Dialogue does go through
   `add_text`/`layout_string` (§6e).
3. **Pointer tables:** systematically map them in the EXE and overlays, so strings
   can be relocated into free space instead of only fitting in place.
4. **Data-file LBA tables:** *Mapped (§12, 2026-11-29): 825 of the 841
   read calls take a constant LBA; the picture and sound libraries go
   through tables.* Still open: the tables' layouts (BS, BUSTUP, VAB_*; a portrait's own layout is in §7 "Portraits"),
   needed before one of those files can grow.
5. Where `GYOZI.EXN` and `O.BIN` are loaded from. `EVENT.EXN` looks like a
   stale build that is never loaded (§6j).
6. Which title-menu graphics remain: the logo (ときめきメモリアル) is Japanese art
   in the same file and hasn't been touched.
7. **More room for code.** *Resolved for data by the extension segment
   (§10, 2026-11-28): 40 KB of RAM at 0x800F34A0, loaded from disc. The
   EXE regions have 16 + 268 bytes left (the font moved there; the strcat
   wrapper of §11 took 296).* Code
   in the segment would also need an I-cache flush after loading (the
   loader's flush already follows it) and a fallback for the moments it is
   missing (before the first overlay load). The notes below are kept for
   more EXE-resident room. The renderer hook (§6f) fills three unused EXE
   functions. Anything more needs more: the
   dead-code scan in §6f lists six further candidates, each to be checked
   the same way before use. **RAM below the EXE** (it loads at
   0x80041000): `lui`/`addiu` pairs in the EXE and TT.EXN build 0x80012000,
   0x80016000, 0x8001A000, 0x8001C000 and 0x8002E800 (buffers, sizes unknown);
   none builds an address in 0x80010000–0x80011FFF (static, 2026-11-28).
   The RAM census (§9) found no region that is free by design; the best
   candidate is the unused top of primitive pool A, which would need a cap.
   The seven dead-function candidates (§6f) had 0 hits at runtime in the
   modes checked.
8. **The rest of the main loop** (§6g): what each command icon opens (study
   choices, outing places at 0x72B40–, club commands, phone list, the
   stat-result messages after a week), where the stat-name strings at
   0x72AD0 are used, and the `MAINROM.NBN` art not translated yet (girl-info
   labels, town-news banners, date-spot art). The command grid's hand
   doesn't respond predictably to the test driver's key holds (testing.md),
   so reaching each command needs a better input method first.
9. **Regular dates** (§6k): the other places' flows (step lists) and how to
   reach the Theme Park parade (section 9) without walking every ride.
   Resolved 2026-10-07: section 7 is place 0, the `n` marker, the museum's
   variant-5 selector, and DATE2.EXN, which loads `GROUP_D.BIN` (group
   dates; its table at `0x8013A384` holds `GROUP_D` offsets at base
   `0x80197000`), `G_BIRTH`/`P_BIRTH`/`KARADATA.BIN` to `0x801B0000` and
   `TARA_OBJ` files, and never reads `DATE_FU.BIN`.

## 9. RAM map (census, 2026-11-28)

Done to find room for new code and text (open question 7). Method:
`tools/emu/ram_census.py` dumps the 2 MB of RAM and fills candidate ranges
with an address-derived **canary**; `tools/emu/census_run.ps1` launches the
unpatched 95/4/23 Sunday state, places the canary, plays one forced game mode
and reports every changed byte (testing.md, "RAM census"). A range that keeps
its canary was not written in that mode. Candidates came from a dump of the
Sunday state (runs of zero bytes).

**Modes run** (12): 40 weeks of study in the main loop; a forced Theme Park
date (run twice); the culture festival; the school trip; the Christmas
party; New Year's Day; the ending; sports day up to the spoon-relay
minigame; the shrine fair's goldfish minigame (state 0x82); a trip battle
(state 0x81, a UFO fight, which then returned to the title and album
screen); an in-game save to the memory card; a real boot (opening movie,
attract loop, title, Options, album screen; canary placed 20 s after power-on).

**Highest address written in each candidate, over all runs:**

| Range | What it is | Written up to | Never written in any run |
|---|---|---|---|
| `0x800E3800`–`0x800E5B00` | EXE BSS; library code at `0x80089xxx` addresses `0x800E3D10`–`0x800E451C` | nothing | 8.75 KB, but referenced by code: **not free** |
| `0x800E94A0`–`0x800F34A0`, `0x800F34A0`–`0x800FD4A0` | **primitive pool A**, one 40 KB half per frame buffer: `0x80042320`/`0x8004234C` set the base `0x800E94A0 + buffer·0xA000` each frame (in the patched game `buffer·0x5000`, §10) | `+0xF70` (the memory-card save screen; every other mode less); `+0x2B54` in the shooter (state 0x90, below) | the top ~29 KB of each half |
| `0x800FD4A0`–`0x8010E0A0`, `0x8010E0A0`–`0x8011ECA0` | **primitive pool B** (bases in the allocator table `0x800E6280` + 12·buffer, +0x24) used by `0x800490F0`, e.g. every text glyph's two sprites | `0x8010ADAC` / `0x8011B9AC` (the battle) | ~12 KB at the top of each half |
| `0x80126000`–`0x80128A00` | `0x80126080`–`0x80126680` written in most modes; TACO.EXN addresses `0x80127080`–`0x80128894` | 0x80126680 | not free (TACO uses it) |
| `0x8012A000`–`0x80132000` (below the overlay) | records with function pointers from `0x8012A030`; the ending clears `0x8012A000`–`0x8012B530` | `0x8012B530` | 26 KB, but it looks like managed memory: **unknown** |
| `0x80171100`–`0x80180000` | overlay BSS | `0x8017417E` (the trip) | ~48 KB, but TT.EXN addresses `0x80176000`–`0x8017E000` and DATE.EXN `0x8017DE40`: **not free** |
| `0x801FA800`–`0x801FEA00` | stack (top `0x801FFF00`) | down to `0x801FD9A8` (the date) | deep stack: not usable |

**Nothing is free by design.** The primitive allocator `0x800490F0(size,
buffer)` is a bump allocator with **no limit check**: it adds `size` (rounded
to 4) to the word index at `+0x20` and returns `base + old index·4`. Pool A's
two 40 KB halves are almost empty in every mode seen (at most 3.9 KB used,
by the save screen), so their tops are the best candidate for a persistent
region. Using them means capping pool A: either a guard in the allocator that
pool A uses, or proof that no screen draws more than the remaining size. The
pool is rebuilt every frame and nothing else points into it (static: only
the never-loaded `EVENT.EXN`/`GYOZI.EXN` build addresses there), but data
placed there would be overwritten by any screen that draws more than
expected. **Correction (2026-11-28):** pool A is libgs's packet area
(`0x800985E0` is `GsSetWorkBase`), except in state 0x90 where it holds the
game's own primitives (below). The patcher now halves its stride, which
frees `0x800F34A0`–`0x800FD4A0` for the extension segment (§10).

**The two minigames (2026-11-28).** State 0x90 is the game club's 3D
shooter *Stardust Symphony EX* (TACO.EXN, entered from MASTER.EXN and the
title Options' Extras). It is the one state in which the frame set-up
`0x800422C8` swaps the pools: the game's own primitives go to pool A (via
`0x800490C0`), libgs's packets to pool B. A census run of its title and of
gameplay with a crowded screen (`census_run.ps1 -Name state90play -Tool
"tools/emu/force_state.py 0x90"`): pool A written up to `+0x2B54` of a half
(11 KB of 40), pool B (libgs) up to `+0x5479`. Sampling the allocator
index (`0x800E6280 + 12*buffer + 0x20`, in words) during play on the
patched build: at most `0x2B90` bytes. State 0xD0 is TwinBee (TT.EXN, from
the festival and the Extras): it sets up its own buffers and left every
candidate range above `+0xF60` of pool A intact.

Static checks done on the same ranges: data words and `lui`+`addiu/ori/load`
pairs in the EXE and every overlay. For pool A and the segment
(`0x800E94A0`-`0x800FD4A0`) only the two frame set-up sites (`0x80042320`,
`0x8004234C`) build an address there, apart from the never-loaded
EVENT.EXN/GYOZI.EXN; one EXE data word (`0x800BA7E4` = `0x800F24BE`, odd,
so not a pointer) falls in pool A's first half. `$gp` isn't used: the header's gp is
`0x800EB670`, but no instruction sets `$gp`, and every apparent `$gp`-relative
load found by the scan is Shift-JIS text or a pointer table decoded as code.

## 10. The extension segment (`tokipatch/segment.py`, 2026-11-28)

40 KB of RAM for new data, filled from unused sectors, so translations and
new code no longer have to fit the game's own files.

**RAM.** The frame set-up computes pool A's half for each frame buffer as
`0x800E94A0 + buffer * 5 << 13` (stride 0xA000) at `0x8004232C` (`sll
t9,t9,13`, state 0x90) and `0x80042354` (`sll t1,t1,13`, every other
state). Both shifts become 12: the halves are now `0x800E94A0` and
`0x800EE4A0`, 20 KB each, the most any mode used is 11 KB (§9), and
`0x800F34A0`-`0x800FD4A0` (40 KB, pool B starts at its end) is written by
nothing. Checked on screen: the census modes' screens and the shooter on
the patched build, the allocator bases read back as `0x800E94A0` /
`0x800EE4A0`, and the segment's sum stayed good.

**Disc.** The segment is written to LBA 298350 onwards, the unused Form 1
sectors at the end of track 1 (§1); the patcher refuses if they aren't
zero. Layout: `TKX1`, payload size in words, the payload's 32-bit word sum,
0; the payload (the string bank, then the renderer's 5x12 font, 768 bytes);
zeros; and the game's own file trailer (`[sum16][12 10]`) in the last
sector's last 4 bytes, without which `read` never finishes (§4). Up to 19
sectors, 38,892 bytes of payload (20 sectors, the most below pool B, until
2026-11-29; the disc still keeps 20 for it, `segment.DISC_SECTORS`, so
grown files start at the same LBA). The normal build uses 2 sectors (the
font and 17 bank strings).

**The writable tail (2026-11-29).** The segment's last 2 KB,
`0x800FCCA0`–`0x800FD4A0` (`segment.WRITABLE`), is now outside every
segment read, so it is RAM that nothing writes: the census (§9) saw pool A
use at most 11 KB of its old halves, and since the stride change the
segment area is written by nothing but the segment loader, whose reads stop
at 19 sectors. Static: no code in the EXE or a loaded overlay builds an
address there, and no data word points into it, apart from the
never-loaded EVENT.EXN (`tests/test_name_buffer.py` re-checks). Unlike
the segment it survives a reload of the segment, so it can hold buffers
the game writes. First use: the `{G}` buffer, 24 bytes at `0x800FCCA0`
(`segment.G_BUFFER`, moved from `0x800CA190`, §6e). It is not cleared at
boot (BIOS leftovers until set_girl writes it), which matters only for a
`{G}` drawn before any girl is set, as in the original, where it held the
EXE file's bytes. An emulator save state made with an older build has
whatever the old build left there: the next set_girl fixes it.

**Loading.** The overlay loader (§3) calls the cache flush `0x80042458`
after an overlay passes its checksum (`jal` at `0x80079044`, with the
loader state `0x800B6D34` just set to 3). That call now goes to the
segment loader (`seg_check`, in the EXE's region B, §6f): if the segment in
RAM has the magic, a sane size and the right sum, it jumps to the flush;
otherwise it calls `read(sectors, 0x800F34A0, 298350)` and sets the loader
state back to 1. The loader polls that read like its own, verifies the
overlay again (still good) and calls `seg_check` again, which now passes.
Cost: one 2 ms sum per overlay load; one extra read the first time.
`tools/check_renderer.py` runs `seg_check` in its MIPS interpreter with a
good, a damaged (payload, magic, size, sum) and an empty segment.
Seen on screen (`.emu/seg/`, a scratch build with one bank string):
- at the title, before any overlay load, the segment is still zero (no
  English is drawn there); the first overlay load (OPTION.EXN for Options,
  NAME_ENT.EXN for GAME START's album screen) brings it in, and the
  Options list and the album panel draw in English;
- it survives the attract loop (title idle, the opening narration and the
  opening movie) and the shooter;
- `tools/emu/segment_check.py --damage` flipped a payload bit during an
  event; the next state change back to the main loop didn't load an
  overlay (GEKO.EXN stayed), the next one (a meeting, SHOUGATU.EXN) did,
  and the segment was whole again. So repairs wait for the next load of a
  *different* overlay. A request for the overlay that is already loaded
  (`0x80078F98`) skips the loader's check and so ours.

**String bank.** `patcher.apply_dialogue` moves movable strings (pointers
in data, none from code) that don't fit back into their file into the
segment, longest first, until the rest packs; identical strings are stored
once. Their pointers then hold addresses from `0x800F34B0` up, below the
file's own range: on screen, Yuko's staff-room scene (`meet_run.ps1 -Girl 8
-Scene 1 -Type 0x45`) showed a 6-line bank string from EVENT_AS.BIN
(scrolling, the game's closing `)`) and went on normally. Blocks that fit
keep their exact layout: the normal build differs from the previous one
only in the EXE (sectors 27, 31, 45, 46, 64, 137) and LBA 298350.

**Strings the code addresses (2026-11-28).** Most UI text in the EXE and
the overlays is reached by `lui` + `addiu`/`ori` (or a load at the low
half) building its address right where it is used. `tokipatch/coderefs.py`
follows the register of every `lui` with the string's high half along all
paths (both sides of a branch, over calls for `s` registers, from the
branch's targets for a `lui` in a delay slot) until it is overwritten or
dies (a call for caller-saved registers, a return for everything but
`v0`). A reference is the string's own only if the register is read
exactly once, by the instruction adding its low half, and nothing outside
those paths branches into them. It then follows the built address
(straight-line, through `move`s) to the first call: an `addu` of it with
another register means a table base; `strcpy` `0x800AE0F0`, `strcat`
`0x800AE100`, `strncat` `0x800AE110`, `strncpy` `0x800AE090` and
`memcpy` `0x800AE0A0` (BIOS A-function trampolines) with it in `a1` mean a
copy into the caller's buffer. Functions that only draw or measure:
`add_text` `0x8004E788`; `0x80050D78` and `0x80050DFC` (two-line message
and centred label: `strlen`, then `add_text`); `0x8006612C` (a title:
`add_text`, then `strlen` for its frame) and its wrapper `0x80066104`;
the second renderer `0x80050E8C`/`0x80051010` (`strncpy` 256/64);
speak `0x8007EF48` (its 532-byte copy, §6e). `patcher.CodeBank` moves a
string that doesn't fit to the bank when all of that holds and rewrites
the pairs (and any pointer words, in the overlays too for an EXE string);
the original bytes stay. Survey of the strings the translation patches:
in the EXE 229 could move by themselves, 16 with `"bank": true`, 92 not
(424 of all refusals are `strcpy` copies, 691 strings have no `lui` pair
or pointer at all, i.e. tables; 23 have a shared `lui` or a branch into
it, 3 are indexed). On screen (`.emu/seg2/`): the save/load prompt
`0x6F80C`/`0x6F830` (both `add_text`, `lui a3` at `0x8005C034` and
`0x8005C0AC`) lengthened to 43 letters drew from the bank, word-aligned
at `0x800F34C4` (bank strings start on a 4-byte boundary like the game's
literals, although `layout_string` reads byte by byte); the
memory-card title `0x6F7EC` (`lui a0` at `0x8005BCFC`, to `0x80066104`)
reached `0x8006612C` with the bank address. The text trace (testing.md)
shows why it isn't seen: in the default menu mode these titles are drawn
at (−206, −152), off screen.

**What isn't covered.** Nothing reloads the segment if something writes
over it and the game then draws text before loading a different overlay;
the only known writer would be pool A growing past 20 KB, which no mode
seen comes near. The check proves the segment is whole, not that it
matches the disc: an emulator save state of one build loaded with
another build's disc keeps its old segment, and bank pointers in the new
files then read the old bank (seen once, testing.md). Text drawn before the first overlay load would show
blank letters (the font isn't there yet); none was found. Code placed in
the segment later would have to cope with both.

## 11. Sentences the code assembles (`tokipatch/grammar.py`, 2026-11-28)

**Where they are.** `tools/string_builds.py FILE` lists every sentence a
function builds in a stack buffer with `strcpy`/`strcat`/`strncat`/
`strncpy` (the BIOS trampolines, §10): the buffer (`sp` offset; room up to
the next stack slot the function uses), each piece in order (a literal in
the file with its English, or a value: a table entry, a name buffer, the
digits of a date) and the sentence as it reads now, values shown as «·».
TEL.EXN has 13 (greetings, Yoshio's info, the invitation, its
confirmation, the missed-date thoughts), the EXE 23 (album panel labels,
the club notice, "Date with «·» today!", meeting-place lines).

**Reordering.** English often needs the values in another order. The
BIOS strcat trampoline `0x800AE100` (`addiu t2,zero,0xA0; jr t2; addiu
t1,zero,0x15`) now jumps to `strcat_hook` (region B, §6f): it calls the
BIOS strcat, and if the appended text starts with `1F 1E`, rewrites the
buffer: the text before the template is cut into pieces at `1F` bytes,
and the template (after `1E`) is copied with each byte `10`+k replaced by
piece k+1. The result is never longer than the buffer was, so it can't
overflow; buffers over 255 bytes are left alone. Bytes `10`–`1F` occur in
no game text (Shift-JIS trail bytes are ≥ `0x40`, control codes are
letters or `0x20`, pair-encoded English is ≥ `0xA0`). `grammar.reorder`
is the Python reference; `tools/check_renderer.py` runs the wrapper in its
MIPS interpreter against it (random pieces and templates, an ordinary
strcat, a too-long buffer). Seen on screen (`.emu/grammar/`, real boot,
calling Shiori from the 4/29 holiday): TEL's invitation, built month 月
day 日 に、 place へ行かない？ (`0x80136724`, buffer `sp+0x78`, 260 bytes),
now reads "How about / Theme Park / on 4／30?", and its confirmation
"Okay, meet at the / Theme Park entrance / on 4／30. See you!"; the call
then went on normally.

**Name suffixes.** `{P}` (the player's name as a girl says it) is built by
`0x80051508(buf, girl)` (`0x80051540`–`0x80051A60`, a jump table by
girl): the family `0x800E6354` or given name `0x800E635C`, then `strcat`
of 君 (`0x800B3634`, 16 call sites) or さん (`0x800B3638`, 7); at high
affection the nickname `0x800E6364` alone. Callers: set_girl and DATE2
into `0x800CA17C` (12 bytes, up to the label buffer), the second renderer
into `sp+0x48` (20), TEL into `sp+0x2C` (16). Names are 3 characters at
most (§6d), so at least 6 bytes are left for the suffix. **The
translation keeps the honorifics in English letters (the user's decision,
2026-11-29):** さん → "-san" in place, 君 → "-kun" in the bank (its slot is
4 bytes; `copy_limit` 6; CodeBank repoints all 16 pairs), SHOUGATU's
`%sさん` (`0x11890`, `sprintf(0x800CA17C, fmt, family)` at `0x8013B0C0`,
Yumi's scenes) → `%s-san` (the patcher keeps its `%s`, below). No other
standalone 君/さん/ちゃん string exists in the EXE or a loaded overlay.
Seen: "Oh, ま-kun." (Shiori, Nozomi, Yuina), "ま-san!" (Yumi's
first meeting).

**Format strings.** A `strings` patch whose original contains printf
conversions (`%s`, `%d`, ...) must keep the same conversions in the same
order; they are written as raw ASCII (pair-encoded they would no longer be
seen by `sprintf`) and only the text around them is encoded. The New
Year fortunes (§6w) were done the same way by hand as `bytes` patches.

## 12. Where files are loaded from, and growing them (2026-11-29)

**Every load is a `read` call with constants** (§4). `tokipatch/loadmap.py`
scans the EXE and the 24 loaded overlays for calls to `read` (0x80046318)
and follows a0 (sectors), a1 (buffer) and a2 (LBA) back to the
instructions that set them, within the call's own run of code: it stops at
an earlier call, jump or branch, at an instruction in a delay slot (an
earlier call's delay slot sets *that* call's arguments), and where another
path joins (a jump target). `tools/lba_map.py` prints the result:

- 841 read calls; 825 with a constant LBA (756 with a constant count, 809
  with a constant buffer). The pattern is nearly always
  `lui a1 / ori a1` (buffer), `addiu a0, zero, N`, `jal read`,
  `ori a2, zero, LBA` in the delay slot. LBAs below 65536 are a single
  `ori`.
- The 16 calls whose LBA isn't a constant (`--unresolved`): the overlay
  loader (`0x80078FBC`, LBA from `0x800B6D40`, set by the switch in §3);
  the EXE's `0x80062CE0` (45 sectors to `0x80180000`) and the three pairs
  at `0x80074270`–`0x80077640` (41 sectors to `0x801E0000`; at runtime
  MAIN_SD/HOLI_SD pictures, from tables); BUNKAKEN's two (`0x8013B5F8`,
  `0x801440E0`; the LBA table at `0x80155F0C`); six in ETC.EXN.
- Per directory, files whose LBA reaches a read call as a constant:
  SERIFU 45/46, EVENT 78/79, BUNKA 34/47, END_OBJ 33/35, BATTLE 32/35,
  FUKUTEST 22/28. The picture and sound libraries (BS, BUSTUP, VAB_SE,
  VAB_SEQ, CLUB_SD, MAIN_SD, LASTPHOT, XA_G) are found only through
  tables: their LBAs sit in data words.
- `--buffers CODE` lists each code file's read buffers. The script files
  load at `0x80197000` (the scene's main file: GEKO.BIN 36 sectors,
  SHOGATU.BIN 52, SHUGAKU.BIN 45) and `0x80198000` (DATE_xx 20–23 sectors,
  EVENT_xx 3–6), event pictures at `0x801B0000`.

**Growing a file** (`tokipatch/relocate.py`, a `"grow"` entry in a
translation file, translation-guide "Growing a file"). The file moves to
free sectors; every read call that loads it (from its first sector or a
later one) gets the new LBA, and those that load all of it the new count;
its ISO 9660 record gets the new extent and size (the game never reads it,
our tools do); the checksum trailer moves to the new end. The old sectors
are left as they were. Where it goes:
- the extents of `EVENT.EXN` (37898), `GYOZI.EXN` (38090) and `O.BIN`
  (38474), 96 sectors each, never loaded (§3). The scan confirms that no
  read call or constant reaches any of their 288 sectors, apart from two
  data words in BUNKAKEN (`0x80155E08`) and BUNKASAI (`0x80160468`) that
  equal 38529 but are text (`81 96 00 00`, a full-width `＊` and its NUL;
  `relocate.NOT_LBAS`). Below 65536, so the existing `ori` still reaches
  them. Their directory records are left alone; whatever reads those
  files now reads part of a grown file;
- LBA 298370 to the end of track 1 (after the segment's 20 sectors), only
  for a file every reference to which holds 32 bits.
The new sectors get the subheaders a file's sectors carry: `00 00 08 00`,
and `00 00 89 00` (end of record and file) on the last one; the extents
above already carry them, the end of track 1 has zero subheaders.

**RAM.** The loaded file grows too, so the memory after it must be free
while it is in use. The patcher's static rule: in every code file that
loads it, another read must already load at least the new size at the same
buffer (that memory is the mode's file buffer). Otherwise the entry has to
give the evidence (`"room"`). For the event files at `0x80198000` the
covering reads are the DATE files (DATE.EXN), GEKO.BIN (GEKO.EXN),
SHOGATU.BIN (SHOUGATU.EXN) and SHUGAKU.BIN (SHUGAKU.EXN). A subtlety the
static rule can't see: in a date, the event file loads **over the date's
own script** at `0x80198000`. A read trace of Yuko's library event
(`trace_reads.py`, 2026-11-29) shows the date **reloads `DATE_AS.BIN`**
(20 sectors, same buffer) once the event ends, so a bigger event file
can't damage the date's later lines.

**Tested** (`.emu/grow1/`, 2026-11-29, visible emulator): `EVENT_AS.BIN`
grown from 4 to 5 sectors and moved to LBA 37898; its two bank lines went
back into the file, five of the library scene's lines into the new
sector. Yuko's staff room (GEKO.EXN) and library scene (DATE.EXN) played
in full with every line in English, the date ended normally and the week
went on; the read trace shows `lba=37898 sectors=5 buf=80198000`
(`trace_reads.py` names it EVENT.EXN, whose record still covers those
sectors). SHOUGATU.EXN's and SHUGAKU.EXN's loads were rewritten the same
way but not played.

## 13. The code as a whole: functions, libraries, hardware use (native port P0, 2026-11-30)

For the native port (docs/native-port.md). `tools/native/survey.py` (on
the original disc's `extracted/` files) finds the functions by recursive
descent and propagates register constants through each one;
`tools/native/mipsinfo.py` is its R3000 decoder. Output names functions
by address only; `--json` goes under `extracted/native/`.

**Functions.** From the EXE entry `0x800420D0`, each overlay's first word
(`0x80132000`, an init routine), every `jal` target, GCC jump tables
(`sltiu`/`lui`/`addu`/`lw`/`jr`, 1,206 resolved), then data words
pointing at code not yet reached (scene step machines and other function
pointer tables). Data seeds are explored in ascending address order so a
switch's dispatcher claims its case labels first. Result, original disc:

| | Functions | Code | Jump tables | `jalr` sites |
|---|---|---|---|---|
| `SLPM_86.053` | 1,330 | 402 KB of 650 | 80 | 57 |
| 24 loaded overlays | 6,070 | 1,616 KB of 4,608 | 1,126 | 219 |

About 2.0 MB of code, ~517,000 instructions (gta-recomp's EE code is
~920,000). Big overlays are mostly code: BUNKASAI 166 KB, TACO 170 KB,
RPG_BAT 159 KB, DATE 148 KB, BUNKAKEN 132 KB. Unresolved `jr`: the BIOS
stubs (below) and one computed jump in libgs, `0x8009B4D4`, into
8-byte-spaced blocks from `0x8009B4DC` (GPU primitive code dispatch,
"GPU CODE %02xH not assigned."), plus one in BUNKA_SD.EXN (`0x8013A378`).

**Hardware access.** No instruction in the EXE or any overlay accesses a
hardware register (`1F801000`-`1F802FFF`) at a constant address, and the
overlays never touch hardware at all. Every access goes through pointer
words in the EXE's library data, read by these functions:

| Library (by its registers and strings) | Functions reading hardware pointers | Data |
|---|---|---|
| libpress (MDEC, DMA0/1): "MDEC_rest:bad option", "MDEC_in_sync", "MDEC_out_sync" | `0x800869EC`-`0x80086D40` | `0x800CA488`- |
| libcd (CD, DMA3): "CdInit: Init failed" `0x80087730`, CdRead2 `0x800880C0` ("old type streaming mode in CdRead2"), CdSearchFile `0x80088E34`, CD_sync `0x80089CC4`, CD_cw `0x8008A1E0`, CD_read `0x8008AF18`, CD_datasync `0x8008B1B4`, the CD interrupt handler `0x800897B0` | `0x80088070`-`0x8008B1B4` | `0x800DC570`-, `0x800DC8E4`-, `0x800DC93C`- |
| libspu/libsnd (SPU, DMA4): "Can't Open Sequence data any more" `0x800900A0`, "This is not SEQ Data." `0x80090E60`, "SPU:T/O" waits | `0x8008D1DC`-`0x800976AC` | `0x800DC9C0`, `0x800DCBD0`- |
| libgs (no hardware; GsSetWorkBase `0x800985E0`, §9) | | |
| libgpu (GPU, DMA2, DMA6 OTC): ResetGraph `0x8009C210`, SetDispMask `0x8009C5E0`, DrawSync `0x8009C674`, ClearImage `0x8009C7F8`, LoadImage `0x8009C884`, StoreImage `0x8009C8E0`, MoveImage `0x8009C93C`, PutDrawEnv `0x8009CC04`, PutDispEnv `0x8009CCF4`, "GPU timeout" queue `0x8009EA48` (names from each function's own debug string) | `0x8009D908`-`0x8009EBA8` | `0x800DD658`- |
| libgte (COP2, no hardware) | 76 EXE functions use COP2, `0x8009F680`-`0x800AB170` and libgs; no overlay does | |
| libetc/libapi (IRQ, timers, DMA control): the interrupt dispatcher `0x800AD410`-`0x800AD8A8` ("intr timeout", "unexpected interrupt"), VSync `0x800AD950` (reads GP1 and timer 1, the hblank counter), root counters `0x800AF030`- | `0x800AD3F8`-`0x800AF168` | `0x800E358C`-, `0x800E3660`- |

So the game's own code runs from `0x80041000` to about `0x800869C8`, the
libraries from about `0x800869EC` to `0x800AF340`. The game reaches the
hardware only through them. Kernel memory (below `0x80010000`) is never
accessed at a constant address, and `GetB0Table`/`GetC0Table` aren't
called: nothing patches the BIOS's tables.

**BIOS calls.** 57 stubs (`li t2,0xA0|B0|C0; jr t2; li t1,N`), at
`0x800ADFC0`-`0x800AE120` and `0x800AEEB0`-`0x800AF330`. Called:
- A0: the C library (strcpy 334 callers, rand 171, printf 104, strcat 58,
  memcpy 50, srand 50, strlen, strncpy, bzero, abs, strncat, bcopy,
  strcmp, strncmp, memchr, setjmp 1), InitHeap, FlushCache, GPU_cw,
  LoadAndExecute, CdInit/CdRemove (libcd's start-up), `_bu_init`,
  `_card_info`, `_card_async_load_directory`, `set_card_auto_format`.
- B0: events (Open/Close/Wait/Test/Enable/DisableEvent), the BIOS pad
  (InitPad, StartPad, StopPad, ChangeClearPad: the BIOS fills the
  game's pad buffers each vblank), exceptions (ReturnFromException,
  SetDefault/SetCustomExitFromException: libetc's interrupt hook), card
  files (FileOpen/Read/Write/Close/Delete, FormatDevice, InitCard,
  StartCard, write_card_sector, allow_new_card, get_card_status), exit,
  puts.
- C0: ChangeClearRCnt.
The patched strcat stub `0x800AE100` jumps to `strcat_hook` (§11).

**The game's CD layer.** `read` (`0x80046318`, §4) doesn't read: it
calls `0x80044750(6)`, fills a request with `0x800462BC(count, buf,
sp+0x28)`, queues it with `0x80045414(6, lba, sp+0x28)` and sets
`0x800B3D60` = 1. The game's own CD state machine `0x800455C4` (polls
libcd: `0x800879D0`, `0x80087C64`, `0x800880C0` CdRead2,
`0x80087E6C`) performs it and updates the status byte `0x8012512A` that
`0x800460CC` returns. `0x80046478` sets CD mode 0x84 with `0x80087C64(0x0E,
...)` (0x0E is CdlSetmode), retrying until it succeeds, then waits 512
VSyncs.

**Poll loops** (`survey.py --section polls`): the game waits on its CD
wrappers and on VSync; libcd, libspu ("wait (reset)", "wait (dmaf
clear/W)") and libgpu (`0x8009D920` on DMA6) wait on hardware. Each is
answered by replacing the function that waits (native-port.md).


### 13a. What the native port learned booting the game (P2, 2026-11-30)

Found by running the recompiled game headless (`tkn run --trace-reads
--log-stray`, docs/native-port.md) until each stop, on the English disc.
The hooks are listed with their evidence in `native/data/hooks.txt`.

**libetc** calls through a table at `0x800E3568` (`*0x800E3588`): +4
DMACallback (wrapper `0x800AD2E0`), +8 InterruptCallback (`0x800AD2B0`,
setIntr `0x800AD6B8`), +0xC ResetCallback (`0x800AD280`, startIntr
`0x800AD410`: setjmp, CdRemove, HookEntryInt), +0x10 StopCallback
(`0x800AD370`), +0x14 VSyncCallbacks (`0x800AD310`; the setter
`0x800ADCC8` stores into `0x800E35C0[8]`), +0x18 RestartCallback.
CheckCallback `0x800AD3D0` returns the in-callback flag (`0x800E2502`),
SetIntrMask `0x800AD3F8`, VSync `0x800AD950`, GetVideoMode `0x800ADBE4`.
Root counters (libapi): SetRCnt `0x800AF030` (programs only counters
0-2), GetRCnt `0x800AF0CC`, StartRCnt `0x800AF104`, StopRCnt
`0x800AF134`, ResetRCnt `0x800AF168`.

**Frame timing.** Start-up `0x80042488` opens event `(0xF2000003
RCntCNT3, EvSpINT, EvMdINTR, 0x800423D4)` and starts counter 3, the
vblank: the handler increments the frame counter `0x800E7374` (read by
the helpers `0x80085ED0`/`0x80085EEC`) and adds 0x377 to `0x800E7D10`.
The frame function `0x80043510` reads the hblank count with GsGetVcount
`0x80098650` (= GetRCnt(RCntCNT1)) and calls `VSync(0)` only when it is
below the threshold `*0x800E7370`: a frame that ran long doesn't wait.

**CD.** The game's request queue `0x800455C4` keeps 12-byte requests at
`0x80125130`, indexed by CdlXXX code through the jump table `0x800AF880`
(2 Setloc, 3 Play, 6 ReadN, 9 Pause, 10 Init, 13 Setfilter, 14 Setmode,
21 SeekL, 27 ReadS). A data read: CdControlB(Setmode, 0x84),
CdIntToPos, CdControlB(Setloc), StUnSetRing `0x80088070`, then CdRead
`0x80087E6C(sectors, buf, 0x80)` until accepted, CdReadSync
`0x80087E4C(1, result)` until it returns 0. XA voice: CdRead2
`0x800880C0(0xC8)` after Setloc (double speed, real-time ADPCM, subheader
filter). libcd API: CdInit `0x80087730`, CdSync `0x80087954`,
CdReadyCallback `0x800879A8` (`0x800DC624`), CdControl `0x800879D0`,
CdControlF `0x80087B1C`, CdControlB `0x80087C64`, CdFlush `0x80087DC8`,
CdDataCallback `0x80087E08` (DMACallback(3, f)), CdIntToPos
`0x80087EE8`, CdPosToInt `0x80087FF0`, CdSearchFile `0x80088E34`;
streaming: StSetRing `0x80088150` (`0x80128A9C`/`0x80128AB0`),
StSetStream `0x80088180`, ring helpers `0x80088CB0`/`0x80088D70`.

**libgpu**: each function names itself (game-internals §13 table).
GetDrawEnv `0x8009CCBC` and GetDispEnv `0x8009D10C` copy the stored
environments at `0x800DD598` (92 bytes) and `0x800DD5F4` (20 bytes);
SetDrawMode `0x8009D294` only builds a packet. libgpu's RECT check
`0x8009C6D8` only prints; the GPU wraps coordinates and transfer sizes
(1-1024 by 1-512). The drawing area's corners come from `get_cs`
`0x8009D5E4` (E3) and `get_ce` `0x8009D6B0` (E4): a coordinate <= 0
becomes **1**, a larger one is clamped to `*(s16*)0x800DD58C - 1` (x) and
`*(s16*)0x800DD58E - 1` (y); the GPU type byte `0x800DD588` (1 or 2)
selects the 12-bit field layout instead of 10-bit. So the game's
`clip (0, 0, 320, 240)` becomes `E3 x 1 y 1` and `clip (0, 240, …)`
`E3 x 1 y 240` (read from DuckStation's RAM at `0x800DD5B8`, the packet
after the DRAWENV copy): column 0 of both buffers and row 0 of the top one
are never drawn and keep the clear color (seen in DuckStation's VRAM
view, 2026-11-30).

**libgte.** InitGeom `0x8009F680` calls `_patch_gte` `0x800AA110`: an
inline `jalr` to 0xB0 with t1 = 0x56 (GetC0Table), then 14 words copied
into the kernel's exception handler and FlushCache. Its square root
(`0x800A1168`) branches into another branch's delay slot.

**Sound.** The game's sound layer is `0x80079D28`-`0x8007C030`. libspu's
SpuIsTransferCompleted `0x80094B80` returns 1 in I/O mode
(`*0x800DCFC0`) or when `0x800DCBF0` is set, else polls
TestEvent(`*0x800DCFFC`). The game's card code opens SwCARD
(`0xF4000001`) events for IOE, ERROR, TIMEOUT and NEW in polled mode at
`0x80053838`.

**Movies.** The movie player is `0x80056BA8(movie, 0xA7, 0x190)`, called
only from `0x80062C28`: DecDCTReset, StSetRing via `0x80056414`,
CdSearchFile, frame loop `0x8005680C`, SetDispMask(1) at the end; it
returns 0 when the file isn't found. `0x80062C28` then re-initializes
libpress (`0x80053650`) for the BS stills.

**Overlays.** The EXE's per-mode entry switch `0x800790EC`-`0x80079498`
stores each overlay's entry function (e.g. NAME_ENT.EXN's `0x80144AD0`)
at `0x80123110`; `0x80042760` calls it. Overlay entry points are built
with `lui`/`addiu` in the EXE, not stored as words.

**The patch's own MIPS**, as recompiled: `seg_check` `0x8004B834`
tail-jumps back to the flush `0x80042458`; the renderer's `expand`
returns with `move a0, ra` ... `jr a0`. In the native boot the segment is
read at frame 2003, right after NAME_ENT.EXN, as §10 describes.

**Attract cycle timing** (native, 59.94 frames a second, no input): title
from frame 27, NAME_ENT.EXN and the opening images from frame 2000,
OPEN.NBN at 4564, the title again at 5329. Not yet compared with
DuckStation.

## 14. Music (launcher's Music Player, 2026-12-02)

The music comes from three places on the disc. File LBAs are in
`extracted/files.tsv`.

### Sequenced music: `CDROM/VAB_SEQ/`

There are 63 `.SEQ` files, each with a `.VH`/`.VB` bank, plus 4 `.BAK`. The
`VAB_SE/` banks next to them are sound effects.

**The SEQ container.**
- Bytes 0x00–0x3F: 16 u32 offsets, one per slot.
- Each used slot's sequence starts at its offset + 0x10, as a standard
  `pQES` version 1 sequence.
- Bytes 0x40–0x4F: one byte per slot. Its meaning is unknown: often
  repeated (`37 37 …`), sometimes leftover text. It is **not** the volume
  the game uses.
- The files hold 177 sequences in all.

**The events used** (from a parse of all 177):
- note-on, with velocity 0 meaning off. There are no 0x8n events;
- pitch bend, two data bytes;
- program change;
- CC 1, 6, 7, 10 and 99;
- the metas FF 51 (tempo: 3 bytes, no length byte) and FF 2F (end).

Loops use NRPN: CC 99 = 20 at the start and CC 99 = 30 at the end. In 146
sequences, CC 6 = 127 comes *before* the start marker, so libsnd never arms
the count. At the end marker the count drops from 0 to 255, so the loop
runs 255 times. In 3 sequences the count is armed at 127, which loops
forever.

**The VH banks** are `pBAV` version 6:
- a 32-byte header with the bank volume at 0x18;
- 128 program records of 16 bytes;
- 16 tone slots of 32 bytes for each program that has tones;
- 256 VAG sizes (u16, in 8-byte units; entry 0 is 0).

The VB is the VAGs one after another. For all 63 banks, the tone tables and
the VB sizes add up. The largest VB is 164 KB.

### Streamed music: `CDROM/XA_G/BGM378.XA`

LBA 69670, 28,776 sectors, 8-way interleaved.

- Each stream, a (file, channel) pair from subheader bytes 16/17, is **one
  contiguous run** with a sector every 8th.
- There are 38 streams of 5 s or more. All are stereo 37.8 kHz 4-bit except
  file 8 channel 0, which is mono 18.9 kHz.
- The longest are: 2-7 (192 s), 9-0 and 9-2 (138 s), 10-4 and 11-3 (105 s),
  11-4 (81 s), 8-5 (67 s), 5-5 (54 s), 8-2 (49 s), 5-0 (46 s), 6-5 (45 s).
- The 9.5 s streams 1-3, 2-3, 5-3 and 6-3 are silence.
- Channel 6, files 8–18, are the attract narration's pieces (17 and 18 play
  in it).
- The others measure as stereo with almost no pauses: music.

No table on the disc lists clip boundaries in this file. The game builds
each clip's record at run time: file index 15 is BGM378 (the per-character
XA table at EXE `0x800B3648`, 16 entries), followed by the channel, start
and end; `0x8007A6AC` turns these into sectors. The other `XA_G` files are
voices, mono 18.9 kHz on 32 channels.

### CD audio: Track 2

Track 2 is 256 s of 44.1 kHz stereo, starting with the 2 s pregap. It holds
two pieces separated by silence: sectors 244–3342 (41 s) and 3628–19071
(206 s).

**The game never plays it** (found 2026-12-02): the only CdlPlay is case 3
of the CD request queue `0x800455C4` (CdControl(3) at `0x800456A8`),
queued only through `0x80045414` with command 3, and no call to
`0x80045414` in the EXE or any overlay passes 3 (they pass 0, 6, 9, 10,
13, 14, 0x74). The two pieces are for a CD player (docs/native-port.md
"Pops, and the hardware's filters").

### How the game plays the sequences

This is the game's libsnd, read from the recompiled code; the launcher's
`app/src/music/seq.jai` follows it.

**Set-up** (around `0x8007B878`):
- SsUtSetReverbType(3);
- SsUtReverbOn;
- SsUtSetReverbDepth(60, 60). The depth register is `d*0x7FFF/127`, from
  `0x8008FF5C`;
- SsSetMVol(127, 127).

**Sequence volume.** On a song change (around `0x8007B0A8`) the game reads
the bank's header (SsVabGetHead, `0x80090270`) and sets the sequence volume
to **the bank volume (VH +0x18) − 25**. It subtracts 24 more while bit 5 of
`0x80125D10` is set. At the title this gives 0x66 (127 − 25), read in RAM
at the sequence-volume table `0x800E5D90`.

**Timing** (`0x80090F40`, then `0x80092500`):
- Deltas are counted in tenths of a sequence tick.
- One 60 Hz tick advances `T = round(10*resolution*bpm / 3600)` tenths.
- bpm is `60000000/us`, rounded at open and truncated by FF 51.

**Pitch** (`0x8008D6CC`, `0x8008D798`):
- The table at `0x800DC9C4` holds `floor(4096*2^(i/192))`: 16 steps per
  semitone.
- The index is `x = note − center + 60` together with `shift/8`, and the
  result is shifted by octaves `x/12 − 5`.
- Pitch bend uses only its high byte. It re-pitches every keyed voice of
  the channel's *program*: up by `b*pbmax/63`, down by `b*pbmin/64`.

**Volume** (`0x8008CA48`):
```
vel = velocity * CC7 / 127
a   = vel * mvol * 0x3FFF / 0x3F01
a   = a * program volume * tone volume / 0x3F01
L = R = a * sequence volume / 127
then each pan in turn: tone pan, program pan, channel CC10
    pan < 64:  R = (R*pan) >> 6
    otherwise: L = (L*(127 − pan)) >> 6
finally squared: v*v/0x3FFF
```
CC 7 and CC 10 only affect later notes.

**Voices** (`0x8008C810`, 24 voices):
1. A free, silent voice.
2. Otherwise, of the released voices, the lowest priority, then the
   quietest.
3. Otherwise, of the keyed voices with no higher priority, the same.

A note sounds every tone whose key range contains it. Tone `mode` bit 2
turns the voice's reverb on. ADSR is the tone's (ADSR2 + 2 while CC 64 is
held). Key-off matches the note and the program, not the channel.

**Checked** against the PC version's recording of the title (`NARR_VOL`
sequence 0): the loudness envelope correlates 0.994, and the level is
within 2% (docs/native-app.md "Music player").

## 15. Save data on the memory card (launcher's Save Viewer, 2026-12-02)

Found statically in `SLPM_86.053` (`tools/mipsdis.py`) and checked
against the nine test cards in `.emu/memcard_backup/` (95/4/4 and 95/4/23
saves) and `native/.build/scene/saves/card1.mcd`. The launcher's Save
Viewer (`app/src/saves/tokisave.jai`, docs/native-app.md "Save Viewer")
reads exactly this.

**Files.** Each save is one 8 KB block on the card. The album N file is
`BISLPS-00065N` (the original release's product code, so saves are
shared with SLPS-00065). The **system file** is `BISLPS-000650`. The game
opens files through the BIOS stubs at `0x800AF210` (FileOpen),
`0x800AF230` (FileRead), `0x800AF240` (FileWrite) and `0x800AF1F0`
(FileClose). There are three paths:
- **Read** at `0x8005478C`: the whole 8 KB block goes into the buffer
  `0x80123120`.
- **Write** at `0x80054884(album)`: album 0 is the system file.
- **Exists** at `0x80054AF4`.

**Block layout** (built by `0x80054884` in the buffer `0x80123120`):

| Block offset | What |
|---|---|
| `+0x000` | `SC`, then `0x13` (3 icon frames), `1` (blocks) |
| `+0x004` | 64-byte Shift-JIS title: 「ときめきメモリアル」 (from `0x800AFBFC`) plus the album's full-width number (table `0x800B32CC`, 6 bytes) or 「・システム」 (`0x800AFC10`) |
| `+0x060` | the icon CLUT (16 BGR555 colours): 32 bytes from `0x800B4390 + 32·k` |
| `+0x080` | 3 icon frames (16×16, 4 bpp): 0x180 bytes from the pointer `0x800B58B0[k]` |
| `+0x200` | **payload, copy 0**: 0xF00 bytes |
| `+0x1100` | **payload, copy 1**: the same 0xF00 bytes (copied by `0x80054A50`) |

The icon index k (0–12) comes from `0x8006C988`, which picks the girl
seen most recently in the history log at `0x800E69DE`. The viewer uses
the icon stored in the block.

**Checksum.** The first word of each payload copy is the plain byte sum
of the rest of that copy, payload bytes 4..0xEFF (`0x800559E8` for an
album, `0x80055290` for the system file). The loader `0x80055A38`
accepts the first copy whose sum matches **and** whose bytes are not all
zero. It stores the copy index in `0x800E7397`, so a damaged copy 0 is
recovered from copy 1. All test cards have both copies equal and valid.

**Album payload** (built by `0x8005557C`; payload offset = block offset
− 0x200). It is a packed copy of RAM ranges, not one contiguous image:

| Payload | RAM | Size | What |
|---|---|---|---|
| `+0x000` | | 4 | checksum |
| `+0x004` | `0x800E62BD` | 5 | `62BD` (not decoded); **year** (95–97 = 1st–3rd year), **month**, **day**, **weekday** (0 = Monday … 6 = Sunday) |
| `+0x00A` | `0x800E62C2` | 2 | day count since 95/4/4 (0 on the first day, 19 on 95/4/23) |
| `+0x00C` | `0x800E62C4` | 0x40 | holiday table (§6g, "Date in RAM") |
| `+0x04C` | `0x800E6304` | 0x40 | not decoded |
| `+0x08C` | `0x800E6344` | 0x7C | **the player**, below |
| `+0x108` | `0x800E643C` | 16 × 0x38 | **per-character records**, below |
| `+0x488` | `0x800E67BC` | 16 | per-girl ending flags: the in-game Load panel counts the nonzero bytes of the first 13 as "Cleared" (`0x80069BAC`) |
| `+0x498` | `0x800E67CC` | 32 | the eight appointment slots (§6j) |
| `+0x4B8` | `0x800E68EC` | 48 | the 12 club levels, u32 each (§6x) |
| `+0x4E8` | `0x800E67EC` | 0x100 | one-shot event flags (§6j; 7 per girl) and `0x800E68EA`/`68EB`, set just before saving (`0x800B6708`, `0x8004EC14()`) |
| `+0x5E8` | `0x800E69A8` | 4 + 3 × 16 | `69A8`–`69DB`, not decoded (the meeting bytes of §6l sit just before, at `69A4`) |
| `+0x61C` | `0x800E69DE` | 0x800 | 256 × 8-byte history log (the icon picker reads it) |
| `+0xE1C` | `0x800E71EC`, `71ED`, `7312`, `71EE`, `62BC` | 1 each | not decoded except `7312` = Menu Mode (0–3, §6i) |
| `+0xE24` | `0x800E71E8` | 4 | not decoded |
| `+0xE28` | `0x800E71EF`, `71F0`, `71F3`, `71F5` | 1 each | not decoded |
| `+0xE2C` | `0x800E71E4` | 4 | not decoded |

**The player** (RAM `0x800E6344`, payload `+0x08C`):
- `0x6344` (16 bytes): full name, Shift-JIS. The test saves hold まま.
- `0x6354` (8): family name; `0x635C` (8): given name. Each is at most
  3 full-width characters; the Load panel appends 6 bytes of each.
- `0x6364` (16): nickname (the panel appends 13 bytes).
- `u16 0x6374 >> 12`: **club**, an index into the club-name table
  `0x800B3908`: 0 Literature, 1 Drama, 2 Science, 3 Computer, 4 Art,
  5 Band, 6 Baseball, 7 Soccer, 8 Tennis, 9 Swimming, 10 Basketball,
  11 None (`clubs.json`).
- `u32 0x6378`: **birthday and blood type**. Month is bits 0–3, day bits
  4–8, blood type bits 9–10. The name entry writes them as index + 1
  (`NAME_ENT 0x80138E0C`). The summary decodes the blood type as
  `(bits + 3) & 3` into A, B, AB, O (`NAME_ENT 0x8013E770`), so the
  stored values are 1 = A, 2 = B, 3 = AB, 0 = O.
- `0x637C` + 4·i, i = 0–8: **the nine stats** as 16.16 fixed point
  (the integer part is the u16 at +2, which the game's comparisons read,
  e.g. `0x80052774`). The order is that of the stat-name table
  (strings at file `0x72AD0`, `outings.json`): Health, Literature, Science, Art,
  Sports, Trivia, Looks, Guts, Stress.
  - New game (95/4/4): 100, 40, 40, 40, 40, 32, 60, 5, 0.
  - The 95/4/23 save: 98.75, 59.69, 41.31, 41.31, 33.25, 36.62, 54.75,
    3.81, 13.5.
- `0x63A0`–`0x63BF`: flags, not decoded.

**Per-character records** (RAM `0x800E643C + 0x38·g`, payload
`+0x108 + 0x38·g`). g follows the short-name table `0x800B35F4`:
0 Shiori, 1 Mio, 2 Yuina, 3 Ayako, 4 Saki, 5 Yukari, 6 Nozomi, 7 Mira,
8 Yuko, 9 Megumi, 10 Yumi, 11 Miharu, 12 Ijuin, 13 Yoshio,
14 Sotoi, 15 (Yumi's second entry). The first 13 are the girls counted
for clears.
- `s16 +0x02`: the base of the second score B (`0x80052648`), weighted
  by `0x800B4100[g]` and adjusted by the player's stats through
  per-girl tables at `0x800B4110`–`0x800B419E`. Shiori 25 on 95/4/23.
- `s16 +0x06`: **affection**, the base of score A (`0x80052C88`):
  A = weight `0x800B41A0[g]` × affection / 100, clamped to 0–100.
  Unmet girls hold 50 (0x32). Shiori is 48 on 95/4/23.
- `u32 +0x0C`: flags.
  - Bit 1: **met**. Shiori and Ijuin are set from the prologue.
  - Bit 3: set by NAME_ENT and TEL, not decoded.
  - Bit 12 (byte `+0x0D` bit 4): **Yoshio's warning**. TEL's
    `0x8013C3E0` picks the first met girl (0–10) with it set whose mood
    isn't 4, and clears it after his call (`0x8013C3BC`). The code that
    sets it wasn't found. This is the nearest proven thing to the
    "bomb", so the viewer calls it Yoshio's warning, not a bomb.
  - Bits 20–23 (byte `+0x0E >> 4`): the girl's **club** (same table as
    the player's). On 95/4/23 Mio is Drama, Yuina Computer, Ayako Band,
    Saki Baseball, Yukari Tennis, Nozomi Swimming; on 95/4/4 all are
    None.
- `u32 +0x10`: birthday and blood type, the same format as the player's.
  Shiori's comes from the name entry (`0x80138E8C`); the others are the
  game's: Mio 2/3, Yuina 7/7.
- `+0x15`: 20 interaction counters (§6j). The rest is not decoded.

**Mood and rank.** Both are computed, not stored.
- `0x80051A68(g)`: A < 10 → 4; A < 30 → 3; A < 50 → 3 if B < 50, else 1;
  A < 80 → 2 if B < 50, else 1; otherwise 0x80 if B < 50, else 0x82.
- `0x80051B48(g)` (rank): A < 10 → 4; A < 50 → 3; B < 50 → 2;
  B < 80 → 1; else 0.

Both need B, and B needs the EXE's tables, so the viewer shows the
stored values only (affection, the B base, met, club, birthday, warning).

**System file payload** (built by `0x80054FC0`, read by `0x800552DC`):

| Payload | RAM | Size | What |
|---|---|---|---|
| `+0x004` | `0x800E7D14` | 16 | album state by album number (index 0 unused): 0 empty, 0xFF damaged (the panel's two other messages, `0x80069800`/`0x8006982C`), otherwise in use |
| `+0x014` | `0x800E7D24` | 16 | clears by girl (13 used): the album panel's "Cleared" is the count of nonzero bytes (`0x80069734`) |
| `+0x024` | `0x800E7D34`, `7D35`, `7D36` | 3 | `7D34` OR-merged on load, `7D35`, and the current album number (mod 15) |
| `+0x028` | `0x800E7D3C` | 20 | not decoded; loaded only when `0x800E7D4F` bit 0 is clear |
| `+0x03C` | `0x800E7D50` | 24 | not decoded; loaded only when its own bit 0 is clear |
| `+0x054` | `0x800E7D37`, `7D38` | 2 | not decoded |
| `+0x056` | `0x800E7D68` | 0x800 | not decoded |
| `+0x856` | `0x800E8568` | 16 | **album summaries** by album number: year |
| `+0x866`, `+0x876` | `0x800E8578`, `8588` | 16 each | month, day |
| `+0x886` | `0x800E8598` | 16 × 8 | family name (the panel's `0x800699E0`) |
| `+0x906` | `0x800E8618` | 16 × 8 | given name |
| `+0x986` | `0x800E8698` | 16 × 16 | nickname |
| `+0xA86` | `0x800E8BD8` | 16 | club |
| `+0xA98` | `0x800E8798` | 0x240 | not decoded |
| `+0xCD8` | `0x800E89D8` | 0x100 | not decoded |
| `+0xDD8` | `0x800E8AD8` | 0x100 | not decoded |

The title screen's album panel (`0x80069758`, §6i) draws from these
summaries without opening the albums. The in-game Load panel reads the
album itself from the buffer (`0x80069B88`).
