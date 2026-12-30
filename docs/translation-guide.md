# Translation guide

How to add English to the patch. Read [game-internals.md](game-internals.md)
for the formats, and the rules in [../AGENTS.md](../AGENTS.md) first. What
the English should sound like (voices, punctuation, honorifics, set
phrases) is in [style-guide.md](style-guide.md).

## Translation files

`python -m tokipatch` applies every `translation/*.json` (not subfolders).
Put work that isn't ready in `translation/extra/`, and apply it on purpose
with `-t translation/extra/<file>.json` (`-t` replaces the default set, so
list every file you want).

**After testing, promote the translation into normal builds.** This is the
user's standing preference: once the relevant on-screen checks pass, move the
tested JSON from `translation/extra/` into `translation/`, update its references
and verification status, and build without `-t` to check default inclusion.
Do not leave a successfully tested translation opt-in. Retain specific notes
about untested conditional paths; a known failure blocking promotion must be
reported explicitly. For a path-only promotion, compare the normal build's
game files with the tested candidate to confirm the output is unchanged.

One JSON file per screen or feature. It can have a `strings` list, an
`images` list, or both:

```json
{
  "description": "What this file covers.",
  "strings": [ ... ],
  "images":  [ ... ]
}
```

## Text (`strings`)

```json
{
  "file": "CDROM/EXEDIR/OPTION.EXN",
  "offset": "0xA880",
  "original": "文字表示速度",
  "text": "Text Speed"
}
```

- `file`: path on the disc (case-insensitive, no `;1`).
- `offset`: file offset of the first byte of the string (hex string).
- `original`: the exact Japanese currently there. The patcher refuses to run
  if it doesn't match and isn't NUL-terminated.
- `text`: plain English.
- `encoding` (optional): `"pairs"` (default) or `"fullwidth"`.

### Encodings

**`pairs` (default, use this).** The game can't draw ASCII (game-internals
§6b), so English is written as *letter pairs*: each 2-byte character code
holds two letters (ASCII with the top bit set), and a hook in the game's text
renderer draws the pair from a narrow font as it lays the text out
(game-internals §6f). On screen that's 7 px per letter; on disc it's 1 byte
per letter (odd lengths are padded with a space).
- Supported characters: `A–Z a–z 0–9`, space, `. , ! ? ' " - : ; ( ) / & + %`,
  and the long dash `—` (U+2014, an em dash: write the real character in
  the JSON, no spaces around it, e.g. `"Wait—what?"`, `"I just—"`).
  Anything else is rejected with an error, including a literal backtick
  and `~`.
- The long dash is for being cut off and for breaking off mid-sentence;
  `...` is for trailing off and pauses. On screen it is as wide as a letter
  (5 px, the whole letter cell), on the hyphen's row, so it's only 2 px
  longer than `-`: never use it for a hyphenated word or a range, and don't
  write `--`. Automatic wrapping breaks only at spaces, so `Wait—what` stays
  on one line.
- To add a character, draw it in `tokipatch/pairfont.py` (5 px wide, same
  metrics as the rest); the hook's font table covers all of ASCII
  0x20–0x7F, so no code change is needed. A character outside ASCII (like
  `—`) is stored as a spare ASCII code no translation writes
  (`pairfont.STAND_INS`; `—` is the backtick, byte 0xE0); the encoders and
  width checks take it through `pairfont.code`/`char`/`english`. Spare
  codes left: `$ * < = > @ [ \ ] ^ _ | ~` (`#` is the pad, `{ }` are
  tokens). Prefer codes whose byte lies in 0xA1–0xFA, the range English
  already uses on screen.
- Every pair is available, so there's no glyph budget: vocabulary costs
  nothing, only bytes do.
- The hook is in the EXE's shared renderer, so pair-encoded text works on any
  screen that draws through it (every text screen seen so far). Graphics
  baked into images (like the title menu) still need image patches.

**`fullwidth`.** Each letter becomes a full-width Shift-JIS character
(`Name?` → `Ｎａｍｅ？`): 2 bytes and 12 px per letter, using the font's
original Latin glyphs. Space → ideographic space, `'` → `’`, `"` → `”`,
`-` → `−`, `~` → `〜`. It has no long dash (`—` is rejected). Only use it
where pair glyphs can't be used.

### Space budget
Original bytes + 1 (NUL) + NUL padding up to the next 4-byte boundary.
With `pairs` that's `budget - 1` letters (rounded down to even); with
`fullwidth`, `(budget - 1) // 2` letters. Too-long text is rejected with the
limit in the error. Shorten the English; don't touch the rule, or let it
go to the string bank (below).

**Fixed-size records (`slot`).** Some tables store each string in a
fixed-size record, read with a fixed stride, e.g. the 33-byte place names in
`DATE.EXN` (game-internals §6l). There a string may use its whole record:

```json
{"file": "CDROM/EXEDIR/DATE.EXN", "offset": "0x29C0D", "original": "海",
 "text": "the beach", "slot": 33}
```

The patcher checks that every byte from the original's end to the record's
end is NUL, and allows English up to `slot - 1` bytes. Only use it where
the record size is proven from the code that reads the table (a copy loop,
a stride multiply) and documented in game-internals. A wrong slot size
usually runs into the next record and is refused.

**Too long for its place: the string bank (2026-11-28).** In the EXE and
the overlays, English that doesn't fit its place can move to the string
bank (game-internals §10) instead of being cut. The patcher finds every
`lui` pair that builds the string's address (`tokipatch/coderefs.py`) and
rewrites them to the bank; the Japanese stays where it was. It does this
**by itself** when the English is too long and every reference is
provably the string's own (a `lui` read once, no branch into it) and only
hands the string to code known to draw it without copying it: `add_text`,
the message and title helpers, the dialogue renderers, `strlen`/`strcmp`.
The log then says `-> bank 0x800F....`. Otherwise the error says why:
- **copied** (`strcpy at 0x... copies it`): the string is copied into a
  buffer of the caller's, often a stack buffer sized for the Japanese
  (the album panel's labels, game-internals §6i). Prove the buffer's size
  from the code (the frame layout, the next buffer) and give
  `"copy_limit": N` (bytes, NUL included); the English must fit it.
- **another function** (`reached by code that isn't known to only draw
  it`): give `"bank": true` after checking what that function does, and
  check the screen.
- **shared lui, branch into it, indexed** (a table): it can't move.
- **no code or pointer reaches it**: it's read through a table or an
  offset the patcher can't follow; it can't move.
`"bank": false` keeps the old in-place rule. A `dialogue` line the code
addresses (its own slot only, until now) takes `"bank"` and `"copy_limit"`
the same way. Bank strings are at most 255 bytes. Wider text is still
wider on screen: the test prompt in §10 ran past its box.

Screen width matters too: menus are sized for the Japanese. With `pairs`,
English that uses **no more letters than the original had bytes** is never
wider than the Japanese was. The patch log (`-v`) prints a `note:` for any string
that goes beyond that (using the padding), so check those on screen. For
multi-line text (description boxes), keep every line within its original
width.

**Line breaks and codes in in-place strings.** Overlay strings drawn by
the dialogue renderer can contain its 0x20 line break and name codes
(ETC.EXN's exam thoughts, ENDING.EXN's `{M}残念ながら`). Write them as in
dialogue, `\n` and `{G}`/`{M}`, in both `original` (as `exn_words.py`
prints them) and `text`; `text` may also hold full-width characters such
as `○` or `『』`. Plain strings encode exactly as before (the normal build
stayed byte-identical when this was added, 2026-10-10). The room is the
encoded size: every odd run of letters is padded with the pad byte, once
per line, so a three-line string can need up to three bytes more than its
letter count.

### Drafting a whole file

`tools/draft.py` (NEXT_STEPS.md "The per-file loop") builds a file's
draft: it lists every string, fills the ones any committed translation
already has (the translation memory: same Japanese, same English), keeps
punctuation-only pauses, and writes the rest to a todo list in
`extracted/todo/`. Translations go in a table in `extracted/tables/`
(Japanese keys, so not committed; `"@0x1c"` keys override one offset).
`python tools/draft.py --check translation/<file>.json` runs the same
checks on any file: the patcher's own (structure, widths, ceilings,
looking at the English after automatic wrapping), `)` kept, the patcher's
packing and, for files not drawn proportionally, odd runs before names, odd
names followed by text, thought and menu-option endings. It then prints the
style lint summary below (warnings only; the exit code counts only the
problems above).

**Rewriting a translated file** (`--rewrite`). For the naturalness pass
([style-guide.md](style-guide.md)), draft an already translated file with
`python tools/draft.py CDROM/SERIFU/GEKO.BIN -o translation/extra/walk_home.json
--rewrite --table extracted/tables/GEKO_rewrite.json`. Each line then starts
from the file's current English at its offset (from the `-o` file if it
exists, so repeated runs keep the work so far, else from the committed
`translation/*.json` that has that file); table entries still win
(`"@0x1c"` first, then plain Japanese keys). The translation memory never
fills a line, so the same Japanese can get different English in different
scenes; where the memory's English differs from the current line it's
printed as a suggestion (offset and English). The todo file lists every
offset no table entry covers as a ready `"@0x1c": "current English",` line,
followed by the Japanese and the memory's suggestion as a comment. With no
table the draft is the committed file again, line for line.

**Rewriting in place** (`tools/apply_rewrite.py`). draft.py writes a whole
new file with one dialogue block; for a file with several blocks (the
festival files) or with `strings`/`bytes` entries, put the new English
straight into the committed file instead: `python tools/apply_rewrite.py
translation/<file>.json TABLE.json [--file=CDROM/BUNKA/FU_S6W.BIN]`, where
the table is English only, keyed by offset (`{"0x3104": "No sign of {G}
yet."}`). Only those `text` values change; without `--exact`, every other
line of the block with the same Japanese and the same old English changes
with it, so a repeated stock line stays identical and shared. Then run
`draft.py --check`. Used for the pilot (testing.md "Pilot of the
natural-English rewrite").

**Reading a file as it plays** (`tools/scene_script.py`). draft.py's todo
list shows each Japanese string once, out of its scene. `python
tools/scene_script.py CDROM/SERIFU/DATE_FU.BIN` (or a `translation/*.json`:
every file it has a dialogue block for) writes
`extracted/rewrite/DATE_FU.BIN.txt`, the file grouped by section and part
in the order the section tables list them: for each string its offset, code
byte and speaker (player 『, the section's girl 「, her reply, choice,
thought, note, narration, sound; an in-string label such as `{>Capt}`
names the speaker instead), whether its lines are fixed
(`timing.fixed_lines`, with the reason) or free, the Japanese, the current
English (choice options numbered one per line), and its budget as
`dialogue_budget.py --all` counts it: own slot, the gap it belongs to, the
English bytes after wrapping, `over-slot` / `OVER-GAP` (longer than the
file's largest gap). Pauses are marked and stay Japanese (a few already
have English, e.g. EVENT_AS `0x1878`, GASSHUKU's nine `......`: shown as
"translated anyway", which is why those files' JSON have a line or more
than draft.py's count); strings no
section reaches come last under "unplaced". `--section N` (or `unplaced`)
prints one section, `--json` writes `.json` instead, `-o -` prints to the
console. The sections come from `date_sections.py` (DATE_*: the girl's 27
sections, named by place), `geko_sections.py`'s tables (GEKO, G_INVITE,
G_APPEAR, NYUBU, XMAS, WHITE, VALEN, SHOGATU, GASSHUKU, GASSH_FU, SHUGAKU:
one section per girl), the prologue's list in NAME_ENT.EXN (the rest of
that overlay is unplaced; its code-addressed `strings` entries aren't
listed, as in draft.py), and otherwise `script_survey.py`'s tables (EVENT_*:
the shared event table's entries; BUNKA: one code-built section per file,
a second pointer into the same list dropped). The string set is draft.py's,
so the counts agree (DATE_FU 471, GEKO 996, EVENT_AS 84, KT_S61 641,
NAME_ENT 125 to translate). The output is the game script: it stays in
`extracted/` (AGENTS.md rule 9).

**Style lint.** `python tools/style_lint.py translation/<file>.json` lists,
per dialogue string with English (offset and English only, never the
Japanese): `...`/`…`, stutters (`I-is`), "huh", stock phrases ("well then",
"I see", "is that so", "it seems", "excuse me", "I'm in your hands", "so
then", "I suppose"), manual line breaks copied from the Japanese (the
English has breaks and exactly as many lines as the Japanese, in a string
whose lines are free: `timing.fixed_lines`), a line ending on a name code
like `{G}` with no punctuation (proportional files, not choice lists), and
a missing honorific where the Japanese has 君/くん/さん/ちゃん/先輩 right
after a character's name or a person code (`{G}` `{P}` `{p}` `{F}` `{m}`
`{Y}`). Then a summary of each warning's share of the strings (copied
breaks: share of the strings with free lines). `--summary` prints only the
table, `--kind breaks` only one kind, `--all` one row per
`translation/*.json` plus a total. These are warnings: a stutter or an
ellipsis can be right for the line; the rates show where a file reads like a
gloss. Baseline before the rewrite (2026-11-29, 31,310 strings): `...` 20.8%,
stutters 5.4%, "huh" 3.7%, stock phrases 5.2%, copied breaks 75.2%, name at
line end 7.5%, missing honorifics 0.6%.

### Code and data patches (`bytes`)

```json
{"file": "CDROM/EXEDIR/SHOUGATU.EXN", "offset": "0x11680",
 "original": "257382be8145814581450000", "replacement": "d5e8aca02573aeaeaea00000",
 "comment": "sprintf format: 'Uh, ' %s '...' (pair-encoded around a raw %s)"}
```
These are raw bytes, verified against `original` before patching. Patches
that only serve one translation file live in that file (`new_year.json`'s `%s` formats,
`school_trip.json`'s place names). Give each one a comment saying what the
instruction is, and document the reasoning in game-internals.

**Repacking strings the code addresses directly.** When a few in-place
words can't fit their slots but sit next to each other, and nothing else
points into that stretch (search the overlay for data words and
`lui`/`addiu` immediates aimed at it), one `bytes` patch can rewrite the
whole stretch with the English laid out freely, and one more per `addiu`
points each reader at its new string (game-internals §6y: Okinawa,
Hokkaido, Sapporo in SHUGAKU.EXN). Strings that keep their place still go
in `strings` with their `original`. `tools/repack_words.py FILE --region
START END --texts TABLE -o OUT` does the whole job for a run: it checks
that only `lui`/`addiu` pairs reach the run (each at a string start, no
data words pointing in, every string read somewhere), lays the English out
from START (identical English stored once), and writes the `bytes`
patches: one for the run, one per `addiu` immediate. `--max-len` (default
20) guards the strcpy destination. First used for DATE.EXN's 73 place
banners (game-internals §6k).

### Patterns to watch for
- **Icons and numbers drawn over text cells.** The game draws ○/× icons and
  numbers at fixed character cells, over blank characters in the string. Keep
  a blank glyph (`"  "`, i.e. two spaces, which maps to the font's blank
  0x8140) in exactly those cells, and arrange the English around them.
  Examples: the Yes/No lines (`"    Yes...       No...  "` keeps "Yes..."
  ending at cell 4 and "No..." at cell 10). A leading full-width space before
  an icon becomes a leading `"  "`. Strings after a game-drawn number (3番…)
  start with `": "`.
- **Messages split into pieces.** Some messages are several adjacent strings
  (e.g. `メニュー設定を` + `マウスライク` + `にしました`). You can't always tell
  whether the pieces share a line. Inspect the consumers before settling the
  wording: they may concatenate, draw on separate rows, or use fixed x positions.
  The in-game Menu Mode confirmations are now mapped to three separate rows
  (§6i in game-internals): `"Menu mode:"` / `"Mouse-like"` / `"selected."`.
  Concatenated field labels instead need their own trailing separators, e.g.
  `"Name: "` before a saved name. Do not remove dialogue display lines when
  adapting pieces; dialogue's structural checks still apply.
  For example, the Club Day notice (§6h in game-internals) has only 56 px
  between its last two fragments: the first must fit eight pair-font letters,
  even though its disc slot can hold ten. Preserve intentional padding and
  verify the combined result; fitting each byte slot alone cannot catch overlap.
- **Bounded appends.** A whole string literal may be present on disc while its
  consumer copies only the first glyph. The Save/Load panel appends two bytes
  from its slot-number and date suffixes (§6i). Its slot suffix must fit one
  pair, `": "`; writing `": Album"` cannot make the unused tail appear.
  Check the destination buffer as well as each literal's in-place budget.
- **The same words as graphics.** A screen can show text that isn't a string
  at all (Options ▸ Text Speed / Icon Mode / Cursor Speed / Voice Mode use
  pre-drawn glyph cells). If a translated string doesn't change the screen,
  dump RAM via the GDB stub and search for the Japanese. No hit means it's
  graphics (testing.md).
- **Blank lines must not be empty.** A string the game draws as its own
  line through `add_text` must keep at least one glyph: write `"  "` (the
  font's blank, 0x8140) for a line left blank, never `""`. For an empty
  string `add_text` only clears the entry's visible byte and counts it
  (`0x8004E7BC`–`0x8004E808`, game-internals §6a); the entry keeps the
  glyph count the previous screen left there, and the drawer still counts
  those glyphs, so every later line on the page draws its letters from the
  wrong glyph slots (found 2026-12-04 on the help screen: an answer read
  "icons an / ywhere"). Empty pieces that the code appends to another
  string (the album's 番/日 suffixes) are fine.
- **Pointers into the middle of a string.** Possible in principle (code can
  point past a prefix), so if an on-screen label is a suffix of a string you
  translated, check it. (The suspected case on the Voice screen turned out to
  be graphics.)

**Finding strings:**

```bash
python tools/extract.py path/to/game.cue extracted
python tools/find_text.py extracted/CDROM/EXEDIR --grep "名前"
```

Columns: file, offset, budget in bytes (`-` = not NUL-terminated, usually
script bytecode: **don't patch** until the script format is understood), text.
`find_text.py` is pure Python and slow over the whole `extracted/` tree
(minutes), so point it at a directory or file. To find where a known on-screen
phrase lives, search for its Shift-JIS bytes directly (`data.find(text.encode("shift_jis"))`),
which is instant.

A string often exists in **more than one file**. The Options items appear
both in `OPTION.EXN` (title Options page) and in `SLPM_86.053` (in-game
settings). Translate each copy that a screen uses, and check which screen
you're looking at.

Strings with capacity `-` are usually dialogue: use the `dialogue` format
below, not `strings`.

## Dialogue (`dialogue`)

Dialogue strings are repacked instead of fitted one by one: the space of every
translated string in a block is pooled, the English is packed into it, and
every pointer to a moved string is rewritten (game-internals §6e). Example:
[translation/prologue.json](../translation/prologue.json).

```json
{
  "dialogue": [{
    "file": "CDROM/EXEDIR/NAME_ENT.EXN",
    "base": "0x80132000",
    "lines": [
      {"offset": "0x1b1d0",
       "original": "俺の名前は{P}。\nここ、私立きらめき高校の\n新入生だ。",
       "text": "My name's {P}.\nI'm a freshman at\nKirameki High."}
    ]
  }]
}
```

- `base`: the file's load address (its pointers are absolute). Overlays are
  0x80132000; SERIFU bases are listed in game-internals §6e.
- `\n` is a line break; `{P}`, `{G}`, ... insert names; `{q}` separates choice
  options (game-internals §6e has the full list).
- A line with `"text": ""` is left alone, so a file can be translated a bit at
  a time.
- Start from a dump: `python tools/dump_dialogue.py extracted/CDROM/SERIFU/EVENT_KI.BIN -o extracted/dumps/EVENT_KI.json`
  (it finds the base). **Keep dumps out of the repo** (they're the Japanese
  script; AGENTS.md rule 9). Only commit lines you've translated.
- The dumper prints how many pointer targets decode as text but were left
  out; `--rejected` lists them. "No Japanese text" entries seen so far are
  binary records. A Japanese target reported as "not at a string start"
  means a pointer into the middle of a string or a wrong base: work out which
  before translating that file (game-internals §6e). Dumps made before
  2026-10-07 missed every string that follows a pointer table; regenerate them.
- After changing the dumper or `script.py`, run `python -m unittest discover tests`.

**Rules the patcher enforces** (`patcher.prepare_dialogue`):
- **Most strings may have any number of lines.** Write as many or as few
  lines as the English needs, or write a whole paragraph on one line: a line
  wider than the box is **wrapped at spaces** (the first line of a string up
  to the full width, later lines 2 letters (14 px) less, clear of the page
  icon; widths below). Lines you break yourself are kept as written if they
  fit the full width. The box scrolls one
  line at a time, so long strings are fine (game-internals §6e, "More lines
  than the original"). Keep the same **speaker label** and the same **name
  codes** (each `{P}`, `{G}`, ... as often as in the Japanese, anywhere in
  the string).
- **Some strings must keep the Japanese lines exactly** (the same number of
  lines and choices, the same name codes on each line), listed in
  `tokipatch/timing.py` with the reason, and not wrapped:
  - every string with `{q}` or `{n}` (choices and replies: the choice box
    splits options on line breaks too), plus three choices that separate
    their options with a line break only;
  - the prologue (`NAME_ENT.EXN`: Rei's entrance waits for his 4th line;
    with a different count the game waits forever);
  - the phone (`TEL.EXN`) and the EXE's strings, until they are tested
    with other line counts. (The ending and epilogue, `ENDING.BIN` and
    `EPILOG.BIN`, were freed on 2026-12-04 after that test: testing.md
    "Free line counts in the ending".)
  The patcher's error says which rule applies.
- **Line width.** Dialogue is drawn **proportionally** (game-internals
  §6f): a letter takes its own width plus 1 px (`i` 4 px, `m` 6 px), a space
  4 px. In the script files (`SERIFU/`, `BUNKA/`, `MASTER/`, `TAIIKU/`,
  `SHIAI/`) a line may be up to **194 px**, where a 28-letter line of the
  old monospaced pairs ended: typically 32–36 letters. Automatic wrapping
  uses the same measure (first line 194 px, later lines 180). Other files
  (`TEL.EXN`, the EXE, the prologue) are measured as before, **28 letters**
  (`max_cells`), which is never narrower. A name code counts as its longest
  name (`script.TOKEN_CELLS`, e.g. `{P}` = 12 cells = 6 full-width
  characters), every full-width character as 14 px. `draft.py --check`
  prints the px of a line that's too wide. A single word wider than the
  line can't be wrapped and is an error.
- **One string fits one box's ceilings:** at most 20 lines, 220 glyphs (a
  glyph is 2 letters or one full-width character) and 440 bytes; 255 bytes
  in `TEL.EXN`, `ETC.EXN` and the EXE (their renderer copies 256 bytes);
  the ending and epilogue 40 lines and 535 bytes (game-internals §6e,
  "Overall ceilings", §6ac). The epilogue column is wrapped narrower
  (`"max_cells": 22`) and as a whole must fit 384 glyph slots and 52 lines;
  the player's strings in ENDING.BIN at most 4 lines (the tree has no box
  to scroll them). `tests/test_ending_layout.py` checks both. In practice
  the file's string space runs out first.
- **The English must fit in the space of the strings it replaces.** It's
  about 1 byte per letter, the same as the Japanese bytes for a typical
  translation, so write tightly. The log line `dialogue: N string(s),
  X of Y bytes used` shows the margin.
- **The pool is in pieces.** Script files interleave strings with pointer
  lists, so the free space is many small gaps, and a string must fit one gap.
  The patcher packs in file order first; if that strands a string it retries
  longest-first, each in the tightest gap (blocks that already fit keep their
  exact layout). If it still fails with plenty of bytes free, the longest
  strings are too long for any gap: keep each long reply near its own
  original size. (The museum pilot failed at 1322 of 1624 bytes until two
  122/124-byte replies were cut below the largest gap.) Check while
  translating with `python tools/dialogue_budget.py FILE.json`: it lists
  each string's own slot, its gap and the English bytes, flags strings that
  can't fit (`OVER-GAP`) or must borrow (`over-slot`), and runs the real
  packing. On a dump, `--all --range START END` shows a section's budgets
  before anything is written. In `DATE_FU.BIN` 57 strings over 100 bytes
  sit alone in their gap, so those replies get roughly their own size.
- **The string bank (2026-11-28).** When a block doesn't fit, the patcher
  no longer stops: it moves the longest movable strings, one at a time,
  into the string bank of the extension segment (game-internals §10) until
  the rest packs, and points their pointers there. The build log says
  `N in the string bank (B bytes)` for the block and the segment's total
  (40,940 bytes, shared by every file and the renderer's font). So lines
  cut only to fit a full file (the `EVENT_*` files, the prologue) can be
  restored. Strings the code addresses directly (below) and strings with
  no pointer still have to fit their own slot. `dialogue_budget.py` and
  `draft.py --check` report a block that needs the bank as "packs with the
  string bank". Prefer the file's own space where it's free: the bank is
  the same for the whole game, so it's for real overflow, not padding.
- **Lines restored from the bank (2026-11-28).** The lines once cut to fit
  their file were found in the old session transcripts (the replacement
  lists that shortened them) and put back where today's text still equals
  the cut version: 16 in `yuko_events.json`, 18 in `yuina_events.json`, 9
  in `prologue.json`, 11 in `festival_yuina.json`, 10 in
  `festival_shiori.json`, 4 in `sports_day.json`, 4 in `epilogue.json`. Not
  restored: lines reworded since (most of the prologue's), two prologue
  lines whose longer form had a third line the Japanese doesn't
  (NAME_ENT keeps its line counts), the epilogue's "Come to think of it,"
  → "By the way," (equally faithful), and the museum pilot's two replies
  (not found). Everything still passes the width and structure checks;
  13 strings (11 distinct, 1,293 bytes) now come from the bank.
- **Plan a `DATE_FU` batch with `python tools/date_sections.py`**: section
  ranges, parts, choices/replies and how to force each version (§6k of
  game-internals; testing.md "Testing date conversations").

**Strings the code addresses directly** (overlays like `TEL.EXN`,
game-internals §6m) can go in a `dialogue` block too: the patcher finds
their `lui`/`addiu` references and keeps each in its own slot (original
bytes + NUL + padding) instead of moving it; `dialogue_budget.py` reports
the space. Use a separate block for them. Many are fragments the code
glues together with `strcpy`/`strcat` (a name or date goes between them),
so translate them as pieces of one sentence and check the joined result on
screen. `python tools/code_strings.py FILE --range A B` (needs capstone)
lists each such string with the call it feeds.

**Sentences the code assembles: reordering (2026-11-28).** Some sentences
are glued together by the code from fragments and values in Japanese
order. `python tools/string_builds.py FILE` lists them with their pieces,
the buffer's room and how they read now. To put the values in English
order, translate the fragments with tokens (in `strings` entries, `pairs`
encoding):
- `{|}` ends a piece; piece 1 is everything before the first `{|}`
  (values and text alike), piece 2 what follows, and so on;
- the fragment the code appends **last** begins with `{|}{=}` and is the
  template: its text with `{$n}` where piece n goes (each at most once).

The phone invitation (TEL.EXN): month 月 day 日 に、 place へ行かない？
became 月 → `{|}`, 日 → `{|}`, に、 → `{|}`, へ行かない？ →
`{|}{=}How about\n{$4}\non {$1}／{$2}?` (pieces: month, day, the empty
piece between 日 and に、, place). The patcher refuses tokens in a
fragment the code doesn't copy into the buffer (a template must be
appended by strcat). The template is usually longer than its slot, so it
goes to the bank with `"copy_limit"` set to the buffer's room from
`string_builds.py`. A fragment can't be both a template and a format
string.

**Format strings.** A string whose original contains `%s`/`%d` (a
`sprintf` format, e.g. SHOUGATU's `%sさん`) must keep the same
conversions in the same order; the patcher writes them as raw ASCII.

**`"share_identical": true`** (per `dialogue` block): strings whose English
encodes to the same bytes are stored once and all their pointers point at
that copy. `DATE_FU.BIN` repeats "shall we go inside?" 31 times; sharing
saves about a fifth of its pool. Safe because the game copies a string
before cutting it up (game-internals §6k). Translate repeated lines
identically so they can share.

**Choices (`{q}`).** A string with `{q}` is either a set of options
(code `03`/`08`: the game lists them, in shuffled order, each in `『』`) or
a reply with one option per choice (code `02`: the game shows only the one
matching the chosen option, game-internals §6k). Keep the option count and
order. (Options used to need an even number of letters, or the pad showed
as a space before `』`; in proportional dialogue the pad takes no room.)

**Empty options (`{n}`).** In the `DATE_*` yukata exchange a line ends in
`{n}{n}` and a reply's second option is just `{n}{n}`: the game skips an
option starting with `n`. Keep each `{n}` run exactly where it is (the
patcher's structure check enforces it); write the English before it.
Not every girl's date file has this exchange (game-internals §6k).

**Speaker labels in a string (`{>部長}`, `{-？？？}`).** A narration line
(code `07`) can carry its own speaker label: a prefix byte and a fixed
number of label bytes before the text (`>` and `<` 4, `-` 6, `+` 2;
game-internals §6p). Keep the token at the start and write an English label
of at most that many letters (`{>Capt}`, `{-???}`); the patcher pads it
with spaces. The label isn't counted in the line width.

**Lines near the page icon.** The "next" hand icon sits at the right end of
the box's lower lines; lines 2–3 reaching the full width (194 px, or 27–28
monospaced letters) touch it. The patcher allows the full width on lines
you break yourself, but keep those lines at 180 px (26 letters) or less
where it's easy (automatic wrapping does; `draft.py --check` warns).

**Style notes (from the prologue):**
- The box shows 3 lines at a time; longer strings scroll, which is fine.
  Several strings by one speaker can also share a box: the next string's
  lines continue scrolling in it (Ijuin's welcome speech).
- The game draws the speaker label and the opening bracket (`「`, `『`, or `（`
  for thoughts). Never write an opening `(`. End a line with `)` **only if
  the Japanese ends with `）`**: prologue thoughts do, but `EVENT_FU.BIN`'s
  don't, because the game draws both brackets there. The patcher enforces
  this.
- **Odd and even letter counts no longer matter in dialogue.** An odd run
  of letters ends with the pad byte `#`, which takes no room in proportional
  text, so nothing shows before `)`, `』` or an inserted name. (In the
  monospaced UI strings outside dialogue the pad still fills half a cell.)

`TOKEN_CELLS` must cover the widest text a control code can insert after name
tables are translated, not merely the width of the original Japanese value.
The current conservative widths are 18 cells for `{S}`, `{O}`, `{W}`,
`{A}` and `{M}`, 16 for `{G}` ("Tatebayashi-san"; its writers are all
known, game-internals §6e), 6 for `{Y}`, and 12 for `{P}` (a 3-character
name and "-kun"). `script.TOKEN_TEXT` gives `{G}`'s widest value as text,
so the proportional check measures it as drawn (85 px) rather than as
eight full-width characters. Since 2026-11-29 `{G}` already carries the
honorific (family name + "-san", "Yumi-chan"; only "Shiori" and "Ijuin"
have none) and `{P}` carries "-kun"/"-san", so English never adds one
after them. If an inserted-name table is
changed, update these limits and revalidate every translated line containing
the affected code; otherwise the static width check can accept a line that
overruns the dialogue box.

Only UI strings with a numeric budget go through `strings`. Pair encoding
halves the bytes English needs, which makes many more UI strings fit in place
than full-width did.

## Growing a file (`grow`)

When a script file's English doesn't fit even with the string bank, or you'd
rather keep a file's text in the file, give the file more sectors:

```json
{"grow": [{"file": "CDROM/SERIFU/EVENT_AS.BIN", "sectors": 5}]}
```

The patcher (`tokipatch/relocate.py`, game-internals §12) moves the file to
free sectors, rewrites the LBA and sector count at every read call that
loads it, updates its directory record and moves the checksum trailer to the
new end. A `dialogue` block in the same file then packs into the new room
before anything goes to the bank. It refuses when:
- the file's LBA also appears outside read calls (a table, or an unrelated
  equal number). Check each one with `python tools/lba_map.py FILE`; list
  the real references as `"refs": ["CODE:0xADDR", ...]`;
- a read call loading it has no constant count or buffer;
- the RAM after the file isn't already a file buffer in every overlay that
  loads it (another read there loads at least the new size at the same
  address). Otherwise give the evidence as `"room": "..."` and write it into
  game-internals §12;
- there are no free sectors left (288 below LBA 65536, 130 above).

A grow changes where the game reads the file from, so test it like code:
play a scene from **every overlay** that loads the file (`lba_map.py` lists
them) and run `tools/emu/trace_reads.py` once to see the new LBA and count.
Then regenerate `app/data/english.tkp`; grown files are bundle copies
(native-app.md, format v2).

## Graphics (`images`)

```json
{
  "file": "CDROM/FUKUTEST/TITLE.NBN",
  "png": "graphics/title_menu.png",
  "pixels": "0x60000",
  "stride": 128,
  "x": 0,
  "y": 68,
  "rects": [[0, 0, 128, 32], [0, 32, 48, 16]],
  "original_crc32": "0xe7038d68"
}
```

- `pixels`: file offset of the 8bpp bitmap. `stride`: bytes per row.
- `x`, `y`: where the PNG's top-left pixel lands in that bitmap.
- `rects`: `[x, y, w, h]` areas *of the PNG* that are written. Everything else
  in the PNG is ignored, so it can contain the surrounding original art for
  context.
- `original_crc32`: CRC32 of the original pixel values under all `rects`
  (one byte per pixel), row by row, rect by rect. The patcher refuses to run
  on a mismatch.
- `bpp` (optional): 8 (default) or 4. For 4bpp, `stride` is still bytes per
  row, `x`/`y` are pixels, and two pixels share a byte (low nibble = left
  pixel). The PNG may only use indices 0–15.
- `png`: path relative to the JSON file. It must be an **8-bit indexed PNG**
  whose pixel values are the game's palette indices.

**Editing PNGs:** use an editor that keeps palette indices (Aseprite, GIMP in
Indexed mode with the embedded palette, Pro Motion). RGB PNGs are rejected.
The embedded palette is the game's CLUT for that graphic, so what you see is
what the game shows.

**Generated art:** `tools/make_title_menu.py <cue>` regenerates
`translation/graphics/title_menu.png` and `title_menu_options_selected.png`
from a built-in pixel font, using the original outline and gradient indices,
and prints each `original_crc32`. Follow that pattern for new menus: export
the original region with the right CLUT, draw, record the CRC of the replaced
cells.

**Sprite cells shared by two meanings.** UI sprites are built from frame
definitions that point at cells of a sheet (game-internals §7, "Sprite
frames"). One cell can serve two purposes: on the main screen 月 is both the
month suffix and Monday, and 日 both the day suffix and Sunday. Don't redraw
such a cell for one meaning. Redraw a cell only one frame uses, and repoint
the other frame's part with a `bytes` patch on its `cell` field. Example:
`tools/make_main_screen.py` turns 年 into "/" and `main_screen.json` points
the 月/日 suffix parts at it, so the weekday cells can become Mo…Su. Search
the frame table for every use of a cell before changing it.

**Every state of a graphic is separate art.** Menus usually have a highlighted
and an unselected version, and they may live in different places in the file.
The title menu's highlighted OPTIONS was a separate strip, missed the first
time. When you replace a graphic, check every state on screen (highlight each
item). To find the other versions, shape-match the cells you already know
(zero/non-zero masks) across the file; matching colour indices isn't enough.

**Finding a graphic and its palette:** see
[testing.md](testing.md#finding-graphics-vram-dumps). In short:
dump CPU→VRAM uploads in the isolated emulator, identify the block, then find
those bytes in the file that was loaded (`trace_reads.py`), and match the CLUT
by 5-bit colour values.

## Before you call it done
Run the checklist in [../AGENTS.md](../AGENTS.md#checklist-for-any-change-that-affects-the-output).
At minimum, build to a scratch folder, boot it, look at the changed screen, and
continue past it.

After adding or promoting translations, refresh the progress bar at the top
of the README with `python tools/progress.py --update-readme` (needs
`extracted/`; `--by-file` lists every file's share). It counts Japanese
characters in NUL-terminated strings with kana, skipping the `SPEAKTST/`
voice-test copies, so kanji-only labels and pre-drawn graphics aren't in it.
