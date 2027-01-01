# Testing a patch in an emulator

A patch that builds cleanly can still break the game. The first build passed
every static check (strings matched, EDC/ECC valid, one sector changed) and
still hung, because of the file checksum. **Always boot the result.**

The tools in `tools/emu/` drive DuckStation on Windows without touching the
user's own install, settings, memory cards or focused window.

## One-time setup

```bash
python tools/emu/setup_duckstation.py --bios "D:\Emulation\PS1 BIOS"
```

This copies the installed DuckStation (default
`%LOCALAPPDATA%\Programs\DuckStation`, override with `--source`) to
`.emu/duckstation/` as a **portable** install (`portable.txt`), so all its data
stays in that folder. It seeds settings from the user's `settings.ini` and
then sets:
- keyboard controls: arrows, `C`=Circle (**confirm**), `X`=Cross (**back**),
  `Z`=Square, `S`=Triangle,
  `Enter`=Start, `Backspace`=Select
- GDB stub on port 2345
- no power-off confirmation, no save state on exit
- RetroAchievements **off**. The user's `[Cheevos]` section is not copied, so
  their login token never ends up in `.emu/`. With achievements on, a login
  prompt appears every boot, and hardcore mode disables save states.
- **Memory cards in `.emu/duckstation/memcards`.** Portable mode does *not*
  redirect absolute paths inherited from the user's settings. An early harness
  version kept the user's `[MemoryCards] Directory` (`G:\Emulation\PS1_MEM`),
  and a test run created an album + system file on the user's real
  Tokimeki card. After setup, check that the only absolute path left in
  `settings.ini` is the BIOS folder.

Hotkeys inherited from DuckStation defaults: `F10` screenshot, `F2` save
state, `F1` load state.

The current dev box only has a PAL BIOS (SCPH-1002) and the unpatched game
runs fine with it, so BIOS region isn't a factor in the bugs seen so far.

## Build, boot, look

```bash
python -m tokipatch "<game>.cue" -o .emu/build --force
```

```powershell
Start-Process .emu\duckstation\duckstation-qt-x64-ReleaseLTCG.exe -ArgumentList '-batch','-fastboot','".emu\build\<game>.cue"'
```

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File tools\emu\drive.ps1 -Seq "wait:26000,Return,until:title:60000,shot:title,Down,wait:500,shot:options_highlighted"
```

Screenshots land in `.emu/shots/<name>.png`.

`drive.ps1` steps: `KEY[:holdms]`, `wait:ms`, `shot:name`, `until:screen:ms`.
Keys go to the emulator window with `PostMessage`, so the window doesn't need
focus and no other window ever receives input.

The driver also accepts a hidden game window and matches its title (including
the Japanese title's `forever with you` suffix). It stops if no matching window
exists. Screenshots must be newly created after F10; a timeout is an error,
not permission to reuse the previous file. These checks fixed a test run that
previously continued after null-window input errors and falsely reported a
screen match from a stale screenshot. Launch an isolated test with
`Start-Process -WindowStyle Hidden` and wait for the game window to exist.

### Getting to screens reliably
- **Don't rely on fixed delays.** Boot time varies between runs, so a sequence
  that hit the title once lands in the attract movie the next time.
- **Use `until:<screen>:<ms>`.** It screenshots in a loop until
  `tools/emu/screens.py` recognises the screen (currently `title`: mostly white
  plus the pink logo), then continues immediately. Add detectors to
  `screens.py` for other screens you need to reach.
- **Do the whole interaction in one `drive.ps1` call.** Each launch of
  `drive.ps1` costs ~3 s (PowerShell start + `Add-Type` compile). Detecting the
  title in one call and pressing keys in the next was slow enough for the
  title to time out (~10 s idle) back into the attract loop.
- **Timing reference (DuckStation, fast boot):** the opening movie is playing
  ~25 s after launch. `Start` skips to a white fade, then the title.
- **Always compare with the unpatched game** at the same point before blaming
  the patch.

### Save states
- **`F2` saves** to `savestates/SLPM-86053_1.sav`. **`F1` (hotkey load) doesn't
  work** through the driver (black screen, then the attract movie). Not
  investigated.
- **Loading at launch works:** pass `-statefile` on the command line.
  ```powershell
  Start-Process .emu\duckstation\duckstation-qt-x64-ReleaseLTCG.exe -ArgumentList '-batch','-statefile','"<abs path>\SLPM-86053_1.sav"','"<abs path>\game.cue"'
  ```
  Wait ~8 s before driving it.
- A state holds RAM, so files already loaded (e.g. the `NAME_ENT.EXN`
  overlay, the EXE's font) are whatever build made the state. To test new
  text without replaying, **poke it in** with `tools/emu/poke_file.py`:
  ```bash
  python tools/emu/poke_file.py .emu/b2/NAME_ENT.EXN 0x80132000 0x1B1D0 0x1BA04   # prologue strings + pointer table
  python tools/emu/poke_file.py .emu/b2/SLPM_86.053 0x80040800 0x3C3C 0x3F00    # renderer hook code + scratch
  python tools/emu/poke_file.py .emu/b2/SLPM_86.053 0x80040800 0xAF78 0xB32C    # hook's 5x12 font
  python tools/emu/poke_file.py .emu/b2/SLPM_86.053 0x80040800 0xEACC 0xEAD4    # jump into the hook
  ```
  A state made with a build that already has the renderer hook only needs
  the text poked; the hook code doesn't change with the translation. Poking
  the hook itself into a state from an older build is **untested** (the
  emulator's recompiler may keep stale code), so prefer a state from a hook
  build. If you do poke it, write the jump last, as above.
  (read the patched files out of a build with `Track.read_file`). Poking the
  *original* bytes instead gives an exact unpatched comparison at the same
  point; that's how the Rei hang was pinned on the translation.
  Always finish with one real boot of the build.
- The patcher can't overwrite a build the emulator has open. Build into a
  second folder (`-o .emu/build2`).

### New-game flow (album screen → name entry)
On a blank test card (`rm -rf .emu/duckstation/memcards/*` first):

```
Return,until:title:60000,C,wait:18000,            # GAME START → "no save data" prompt
C,wait:3000,                                       # Yes → "Which album?"
Down,wait:300,Left:1500,wait:300,Up:900,wait:300,  # steer the free hand cursor...
Down:290,wait:300,Right:80,wait:600,               # ...onto album slot 1
C,wait:2500,C,wait:2500,                           # pick slot 1, system-file explanation
C,wait:9000                                        # "Make a system file?" Yes → name entry
```
At normal emulator speed, the hand moved at roughly 0.8 screenshot px per ms
of key hold (≈ 4.8 per game px) in one calibration. On the initial family-name
screen, `Right:150` selected み and `Down:540` reached the Exit button; a
screenshot after the move and another after `C` confirmed that the next name
field opened. Treat these as starting values, not fixed coordinates.

Directional holds are timed in host wall-clock milliseconds, while cursor
movement advances in emulated frames. GDB read/watch/execution breakpoints
slow the emulator enough that the same hold covers fewer game frames and
therefore **undershoots**. Navigate and verify the cursor at normal speed
before arming a watchpoint whenever possible. If the watchpoint must already
be armed, recalibrate the hold under that exact tracing load; adding only a
longer `wait:` after the hold does not recover the missed movement.

With an album already on the test card, GAME START opens the album screen
in Load mode with the hand on slot 1. Pressing `C` twice loads it; an album
whose name was never finished goes straight back to name entry. From name
entry: `Down:180,Left:130,C` opens the 記号 page. Then `Right:1450,Right:110`
puts the hand on the ▼ scroll arrow; each `C` scrolls one row-block.

### ABC name keyboard (Windows, built-in bundle `1c200899f05c`)

Boot a fresh game using the album steps above. A state saved inside
name entry can still contain the previous overlay and keyboard table.

- In both the rebuilt Windows PC game and DuckStation, the family name,
  given name and nickname opened on ABC, with A in the top left. The
  unpatched disc opened on hiragana in a separate DuckStation instance.
  With isolated cards and scripted pad inputs, checked ABC highlighted
  and inactive, Hira, Kata, Kanji, scrolling, Done and the birthday form.
  In DuckStation the letters A and a survived scrolling, and leaving the
  given name on Kanji still opened the nickname on ABC. Entered z there
  and verified all three fields on the confirmation screen. Accepted
  both birthdays and saw the entered family name in the prologue.
- In `tkn run`, start with the Windows album sequence below through
  frame 3390. From (25,103), move to (46,79), then use 16 px steps.
  Press circle on each key and cross to back up. The first two bytes
  at `0x8014CC74` matched all 64 full-width codes in these four rows:

  ```text
  ABCDEFGHIJKLMNOP
  QRSTUVWXYZ012345
  abcdefghijklmnop
  qrstuvwxyz6789!?
  ```

- Scrolled twice and selected ABC again in each field. The row at
  `0x8014CCAC` went from 2 to 0 each time. Also advanced directly from
  a scrolled family name to the given name and checked row 0. Filled
  all slots (`AZz`, `Pa5`, `APZaz`) in the native runtime and the hidden
  Windows launcher game. The native run showed AZz in the prologue.
  A separate run entered へほろ, ア and 亜 via Hira, Kata and Kanji.
  Physical controller and mouse input were not tested.
- Relative to `3e7f899551ac`, the track changed only at LBAs 38384–38386
  and 38473 (NAME_ENT.EXN and checksum), 40387 (NAME_KAN.NBN) and
  43491–43492 (button art). Both original NBN files fail the standard
  byte-sum test in `has_checksum`, so the patcher leaves their trailers
  alone. The keyboard permutation preserves the original byte sum.

### Name-entry selection regression (2026-12-30, before ABC)

Booted the original disc, the previous English build and the normal patched
copy in PCSX ReARMed (libretro, HLE BIOS, scripted pad input, no card).
From GAME START, accept the no-card prompt and start a new game. Use a
fresh boot for each disc because a state includes the old renderer.

- Pick Sym and press the lower scroll arrow four times. Look at the
  rightmost letter on the K–Z row. In the old English build the fingertip
  at (255,139) covered Z but entered X (`0x8277` at `0x8014CC74`).
  In the original and fixed builds Z is at column 15 and (284,142)
  enters Z (`0x8279`). Coordinates are in the 320×240 image.
- Starting at (46,78) and stepping by 16 px per cell, confirm each digit
  and letter and back up with ×. At scroll offset 4 the digits start at
  row 2 column 12, capitals at row 3 column 6, lowercase at row 5 column
  0 (zero-based). Scroll once more for q–z. All 62 selections matched the
  expected full-width Shift-JIS value in the family-name buffer. The up
  arrow returned to offset 4.
- Checked Hira, Kata, Sym, Kanji and Done. The same inputs on the original
  and fixed discs gave family Z, given そあこ, nickname ソ, player 12/31 O
  and Shiori 1/1 AB. Both summaries and the prologue matched the selections.
  Compared the form buffers (`0x8014CC74–0x8014CCA7`) and the saved player
  fields in RAM (`0x800E6354–0x800E637B`). Also checked No returning to
  family name, the rightmost kanji in a row, and all five nickname slots
  in the fixed build. Other kanji pages and physical mouse input untested.
- Restored a same-build state before each player birthday selection.
  Confirming the centre of each of the 12 months, 31 days (in December)
  and four blood types wrote the expected index at `0x8014CC90`,
  `0x8014CC94` and `0x8014CC98`, respectively.
- Linux x86-64 `tkn run` with the regenerated bundle and a blank test card
  reached name entry via album 1. Sym, four down-arrow clicks and the
  rightmost Z gave Z in the family field (frames 4145 and 4200).
- `tools/check_renderer.py` checks sprites for 14 px dialogue and both
  monospaced advances. Relative to the previous English bundle only LBAs
  45–46 (renderer), 38378 (original init) and 38473 (NAME_ENT checksum)
  changed.

### Reaching the prologue (dialogue)
From name entry, type one character in each field and accept the default
birthdays. The sequence below used the original かな page. With ABC the
same positions enter Latin letters instead.

```
$name = "Up:540,wait:200,Right:230,wait:300,C,wait:600,Down:540,wait:200,Left:230,wait:300,C,wait:1500"
wait:22000,Return,until:title:60000,C,wait:16000,C,wait:2500,C,wait:9000,  # title → album 1 → name entry
Right:130,wait:300,C,wait:800,Down:540,wait:200,Left:230,wait:300,C,wait:1500,  # family name, 終了
$name,$name,wait:500,                                                       # given name, nickname
C,wait:1500,C,wait:1500,C,wait:3500,                                        # birthday/blood: 終了 ×3
Right:640,wait:300,C,wait:8000,                                             # "Is this OK?" → はい (save a state here: F2)
Left:700,wait:300,C,wait:1500,C,wait:1500,C,wait:3500,                      # Shiori's birthday: 終了 ×3
Right:670,wait:300,C,wait:12000                                             # はい → prologue starts
```
Then `C,wait:4500,shot:...` per line. Text types out letter by letter and
voiced lines also advance by themselves, so a shot can catch a line
half-typed or skip one; that's normal. To review many lines, crop the text
box (screenshot y 700–1000) from each shot into one contact sheet.

**Keep your hands off the emulator during a scripted run.** Input from the
user mid-run (they were also playing) made one comparison misleading.

### The main game loop (weekly command screen)
- **Making an in-game save:** saving is only possible on the **Sunday-night
  planning screen** ((明日から何をしようかな？) with the night view). The
  memory-card icon at the bottom right of the command grid is then lit
  instead of grey; select it → セーブ → slot → ○ to overwrite. (Told by the
  user; done once.) After that, a boot with that card goes title → GAME START
  → `C,wait:3000,C` straight to the main screen, about a minute.
- `.emu/memcard_backup/mainloop_*.mcd` is a card with such a save (album 1,
  95/4/23). Copy it over the card in `.emu/duckstation/memcards/` to use it;
  back up whatever is there first.
- From the planning screen, `C` on the first icon (study) runs a week and
  lands on the next Sunday, either the holiday screen (今日は…) or, after a
  day off, the planning screen again.
- **Check the loaded save's menu behavior before calibrating.** In the review
  run using the backed-up 95/4/23 card, `Down:300` advanced one item in list
  order (book → science → art → fitness → school icon), even across a row;
  `Up:300` reversed it. This is discrete selection, not free cursor movement.
  The exact saved Menu Mode value has not been traced. Don't interpret every
  sideways move as a timing error, or reuse name-entry free-hand timings here.
  Take screenshots after moves; short holds and behavior in other modes still
  need calibration.
- **Graphics live in VRAM from boot.** `MAINROM.NBN` is uploaded once at boot,
  so a save state shows the art of the build that made it. Test graphics
  changes with a real boot and the save card.

### Controls: ○ confirms, × goes back
This is a Japanese game: **○ (Circle, key `C`) confirms and × (Cross, key `X`)
cancels/goes back.** Use `C` to select menu items and advance text. Early test
runs pressed `X` to "confirm", which explains some of the confusing results
(e.g. landing back in the attract loop). Treat any old note that says `X`
selected something as unverified.

### What failure looks like
- **Hang on a white or black screen during a transition:** almost certainly a
  file checksum mismatch. The loader retries forever (game-internals §3/§4).
  Confirm with the GDB stub: loader state `*(u8*)0x800B6D34 == 1` and LBA at
  `0x800B6D40` stuck on the patched file.
- **Garbage or missing glyphs:** wrong encoding, or a character the font
  doesn't have.
- **A dialogue line that never advances** (text fully shown, ○ does nothing,
  no CD error): the scene is waiting for a display line that doesn't exist,
  because the translation has fewer lines than the Japanese (game-internals
  §6e). The patcher now rejects this. To diagnose another case, set GDB
  breakpoints on the scene's *run line* routine to see whether it's still
  called, and compare `0x8004ECF0`'s result with what the scene step waits
  for.

## Debugging with the GDB stub

`tools/emu/gdbstub.py` is a minimal client. **Connecting halts the emulator**;
call `detach()` to resume it.

```python
import sys; sys.path.insert(0, "tools/emu")
from gdbstub import Gdb
g = Gdb()
print(hex(g.regs()["pc"]))
print(g.mem(0x800B6D34, 1).hex())          # overlay loader state
open(".emu/ram.bin", "wb").write(g.mem(0x80000000, 0x200000))
g.detach()
```

Register replies contain `xxxxxxxx` for unavailable registers; they're read as 0.

### Which files does the game load?

```bash
python tools/emu/trace_reads.py "<game>.cue" 60
```

This breaks on the CD read routine `0x80046318` and prints LBA, sector count,
buffer and the matching disc file for each read. The game runs slower while
traced. Run it in the background and drive the game with `drive.ps1` at the
same time.

### Which code reads a string? (read watchpoints)

```bash
python tools/emu/watch_reads.py 0x8013C880 60 --skip 0x8004636C-0x800463E8
```

This arms a GDB read watchpoint (`Z3`) on an address and logs pc/ra/args for
each read while the game keeps running. Drive the game with `drive.ps1` in
parallel. Tips:
- **Arm it before the screen opens.** Menu text is laid out once when a screen
  opens, so a watchpoint set while the screen is already showing never fires.
  Go back to the previous screen, arm, then re-enter.
- RAM address of a string in an overlay = `0x80132000 + file offset`. In the
  EXE it's `0x80040800 + file offset`.
- `--skip` the checksum loop (`0x8004636C`–`0x800463E8`), which reads every
  byte of a freshly loaded overlay.
- This is how the text renderer was found: the first hit was `add_text`
  (`0x8004E788`), the second `layout_string` (`0x8004F268`).

### Does this code ever run? (execution breakpoints)

```bash
python tools/emu/watch_exec.py 900 0x8004443C 0x8004B778
```

This sets execution breakpoints and logs every hit (pc, ra, a0–a3) while
the game keeps running. `--stack N` also prints N stack words (arguments 5+),
`--max N` stops after N hits. `watch_exec.py 80 0x8004435c --stack 6 --max 120`
during a boot logs every VRAM upload (x, y, w, h, source address): that's how
`MAINROM.NBN`'s chunk layout was found. Drive the game in parallel. It's how the two EXE
functions the renderer hook reuses were shown to be unused (game-internals
§6f): run it on the **unpatched** game and play through as much as you can.
- The emulator runs noticeably slower while breakpoints are armed (a page
  fade took ~10 s instead of ~4 s), so give `drive.ps1` steps longer waits.
  Free-moving cursors also travel less during a fixed directional hold; see
  the calibration warning under "New-game flow" above.
- The Options page and the in-game command grid use the free-moving hand
  (Mouse-like menu mode), so a short `Down` doesn't step one item. `X` on the
  Options page jumps the hand to オプション終了; `C` there returns to the title.
- Pressing `C` repeatedly on the first in-game screen picks the first command
  (study) each week and advances the calendar. It reached a SERIFU event
  (meeting 如月) after ~30 presses, a handy way to exercise dialogue files.

### Which girl events happen? (event watcher)

```bash
python tools/emu/watch_events.py 420 --states > .emu/events.log
```

Breaks where the main loop starts a girl's scene from the daily event queue
and logs the date, record (type, girl, scene) and the queue (game-internals
§6j). `--states` also logs every main-loop state change. Drive the game in
parallel, e.g. `C,wait:2500` repeated to study through the weeks.

First run (2026-10-07, **unpatched** original, 95/4/23 test card, 45 presses
of `C`, about 2 minutes): reached 95/5/17. Two meeting events (type `0x48`,
girl 1 on 5/10 and girl 8 on 5/17), no Shiori special event. Replay
assets from that run:
- `.emu/savestates_backup/shiori_0423_unpatched.sav`: unpatched, 95/4/23
  Sunday night, hand on Study. Only for unpatched comparisons; it holds the
  original EXE and text.
- `.emu/memcard_backup/pre_shiori_<timestamp>_*.mcd`: the harness card from
  before this run (it had the user's 95/4/9 and 95/4/16 saves). The
  95/4/23 test card is installed in its place.

The unpatched original is in the repo folder
`Tokimeki Memorial - Forever with You (Japan) (PlayStation the Best)/`
(gitignored; checked byte-identical to `extracted/` for the EXE, GEKO.EXN and
EVENT_FU.BIN).

### Forcing a girl event (Shiori's morning walk)

Rare special events can be forced on a test card, with the user's agreement
(given 2026-10-07 for Shiori's walk). Do the same forcing on the unpatched
game for the comparison. Recipe, about one minute:

```powershell
Start-Process -WindowStyle Hidden .emu\duckstation\duckstation-qt-x64-ReleaseLTCG.exe -ArgumentList '-batch','-statefile','"<abs>\.emu\savestates_backup\shiori_0423_unpatched.sav"','"<abs>\<game>.cue"'
```

Wait ~9 s, then start the forcer and choose Study:

```bash
python tools/emu/force_event.py 0 2 --clear-flag 0x800E67ED --timeout 120
```

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File tools\emu\drive.ps1 -Seq "C,wait:4000,shot:walk_01,wait:3000,shot:walk_02,wait:3000,shot:walk_03,C,wait:2500,shot:walk_04,wait:2500,shot:walk_05,C,wait:2500,shot:walk_06,C,wait:2500,shot:walk_07,C,wait:2500,shot:walk_08"
```

The forcer prints `forced 45 00 02 00 at 0x800e6924` (Tuesday 95/4/25). The
first line appears about 10 s after `C`; each later `C` advances one box
(4 boxes, game-internals §6j), and the week then continues to the weekend
command screen. Done twice on the unpatched game, once with
`trace_reads.py` chained after the forcer (`EVENT_FU.BIN` → `0x80198000`).

**English test (2026-10-07).** Candidate `.emu/review_shiori/` (15 default
files plus the draft; log `.emu/review_shiori.log`): only LBAs 44581 and
44586 (EVENT_FU's first and last sectors) differ from the default build,
with valid EDC/ECC and headers; the file keeps its size and checksum; all
five pointers resolve to their English. Real boot, card save loaded, walk
forced on 95/4/25, every box screenshotted (`.emu/shots/q_*.png`) and
compared with the unpatched run (`f_*.png`). The first attempt showed the
thought lines' `)` doubled, because these strings don't contain `）`; fixed,
rebuilt, retested: all four boxes correct, Shiori's label and her 3-line box
fit, and the game returns to the day command screen as in the unpatched run.
After promotion, the normal build (no `-t`, `.emu/default_shiori/`) is
byte-identical to the tested candidate. Not tested: the natural trigger
(needs mid-game affection), other names in `{P}`.

**Rain and phone call (2026-10-07).** Same recipe with `force_event.py 0 1
--clear-flag 0x800E67EC` (rain) and `force_event.py 0 8` (phone call; no
flag needed). Forcers can be chained in one week:
`force 0 1 && force 0 8 && force 0 2 --clear-flag 0x800E67ED` puts the three
scenes on Tuesday, Wednesday and Thursday. Unpatched references:
`.emu/shots/r_*.png` (rain), `h_*.png` (phone). Candidate
`.emu/review_shiori2/` (15 defaults minus the promoted `shiori_events.json`,
plus the revised draft): only EVENT_FU's sectors 44581, 44585, 44586 differ
from the default build, EDC/ECC and headers valid, checksum valid, all 68
strings' pointers resolve, and no byte outside the string slots and their
pointers changed. First on-screen pass showed "happy. )": two thought lines
ended in an odd-length run, padded with a space before the game's bracket;
fixed to even lengths, rebuilt, retested. Every box of the three scenes was
then seen (`ex_*`, plus `fz_*`/`fw_*` for two boxes whose screenshots had
caught them mid-typing). Screenshots need at least ~1.5 s between them;
0.7 s makes `drive.ps1` fail. Promoted; the normal build
`.emu/default_shiori2/` is byte-identical to the candidate.

### Forcing a date with Shiori, and her date events

On the Sunday-night screen of the 95/4/23 test save (state or card save):

```bash
python tools/emu/force_date.py 0 PLACE 4 30 [--scene N] --timeout 400
```

then drive `C,wait:12000,C,wait:12000,C,wait:7000` (Study for the week,
Study on the 4/29 holiday, then the heart icon on 4/30 starts the date) and
step through with `C,wait:2800`. Places are 1-based outing ids (1 Kirameki
Park, 12 Theme Park, 16 Pool), 0 is the neighborhood park. `--scene` jumps to
Shiori's date event when the date reaches its step: 3 (place 0), 4 (place 1;
also happens by itself), 5 (place 12), 6 (place 16). One date per boot; the
event appears about 15–20 presses in, and the date ends back home.

### Forcing the walk home after the Christmas party

```bash
python tools/emu/force_christmas.py --timeout 400
```

Start it on Sunday night and choose Study; at the next weekday it switches to
the Christmas-party flow at Shiori's stage. It can follow a
`force_event.py` chain (it waits for the next weekday). Leftover weekday
graphics show behind the scene.

**All of EVENT_FU (2026-10-07).** Unpatched references: `d3_*`, `dg_*`
(park), `tp_*` (theme park), `d6_*` (pool), `ny_*` (Christmas). Candidate
`.emu/review_shiori3/`: only EVENT_FU's six sectors differ from the default
build, EDC/ECC and headers valid, checksum valid, all 157 strings' pointers
resolve, nothing else in the file changed. Real boots of the candidate:
boot 1 chained rain (4/25), phone (4/26), walk (4/27) and Christmas (4/28),
`p1_*`; boots 2–5 one date event each, `p3_* p4_* p5_* p6_*`. Every box was
English and fit; first lines of 4-/5-line strings scroll away before a
screenshot. Promoted; the normal build `.emu/default_shiori3/` is
byte-identical to the candidate.

Card note: the harness card's frame 63 of block 0 (`0x1F80`, the memory
card write-test frame) changes during these runs; no save data changes.

**For a patched build** the save state can't be used: it holds the original
EXE and text. Boot the patched CUE, load the 95/4/23 card save
(title → GAME START → `C,wait:3000,C`), then run the forcer and the same
drive sequence. The forcer only writes RAM; nothing is saved unless you save
in the game, and a forced run must not be saved over the test card.

### Testing date conversations (`DATE_FU.BIN`, 2026-10-07)

**A save state reopens the disc it was made with**, whatever CUE is passed
on the command line. A state made from `.emu/review_dates/` always reads
`.emu/review_dates/`, so rebuild candidates **into that same folder** (with
the emulator closed) and keep reusing the state. Building to a second folder
and passing its CUE silently tests the old text. The EXE in the state must
come from a build with the renderer hook; DATE files are read from disc when
the date starts, so they always come from the state's disc.

Recipe used for the museum pilot:
1. Boot the candidate from `.emu/review_dates/`, load the 95/4/23 card save
   (`wait:22000,Return,until:title:60000,C,wait:16000,C,wait:3000,C,wait:20000`),
   then `F2` on the Sunday screen. Backed up as
   `.emu/savestates_backup/dates_sunday_0423_candidate.sav`.
2. Per run: launch that state (`-batch -statefile`), wait ~9 s, start
   `python tools/emu/force_date.py 0 7 4 30 --set-at 0x80134F74 0x800CA2FC N`
   (museum, exhibition N = 0–5; game-internals §6k), then drive
   `C,wait:12000,C,wait:12000,C,wait:7000` and `C,wait:3200` per box. The
   meeting before the place is random (4–8 boxes), so screenshot each box.
3. On the choice screen press `F2` and copy the state; relaunch it and press
   `C`, `Down,C` or `Down,Down,C` to see each reply. The options' screen
   order is shuffled per date but fixed in the state; the reply follows the
   option, not its position.
4. Variant 5's other lines: raising Shiori's affection in RAM (s16 at
   `0x800E6442`, 48 → 200) on the Sunday state gave `0x688`; `0x660` was
   shown by writing master entry 16's value over entry 18
   (`0x80198718` ← `*(u32*)0x80198710`) once DATE_FU was loaded.

`watch_reads.py` on DATE_FU's master entries is swamped by an unrelated
reader (`pc 0x80082B3C`) before the file loads; prefer static tracing.

**Tools (2026-10-07).** All run from the repo root with `powershell.exe`
(5.1) and the isolated emulator; they change RAM only.
- `tools/emu/launch_state.ps1 -State X.sav [-Build review_dates|orig]`:
  restart the emulator (visible) from a state. It stops only the isolated
  `.emu\duckstation` instance, never another DuckStation.
- `tools/emu/date_run.ps1 -Place P [-Version N] [-Girl G] [-Presses K]
  [-Prefix name] [-Break "rules"]`: launch the Sunday state, force a 4/30
  date with girl G (default 0, Shiori) at place P
  (and version N), drive into it and screenshot K boxes; contact sheet in
  `.emu/shots/<prefix>_sheet.png`, forcer log in `.emu/date_run.log` (the
  forcer runs detached so late rules still fire).
- `tools/emu/date_choices.ps1 -Prefix name [-Pre keys]`: from just before a
  choice, save a state there and try every option (sheet
  `<prefix>_choices.png`, state `.emu/savestates_backup/<prefix>_choice.sav`).
- `tools/emu/break_set.py --at PC [--times N] [--reg R=V] [--mem8 A=V]
  [--mem16 A=V] [--sp16 OFF=V] [--pc NEWPC] ...`: breakpoint rules, also
  accepted by `force_date.py` after `--`. Rules used (game-internals §6k):
  meeting `--at 0x80132570 --reg v0=RANK --mem8 0x8015B654=ARRIVAL`
  (RANK 0/2/3 → mood 0/1/2), run-away meeting `--at 0x80132570 --mem16
  0x800E6396=10`, small talk `--at 0x8013B0D4 --mem16 0x8015BF0C=N --pc
  0x8013B0E4`, ending `--at 0x8013B6F8 --times 0 --sp16 0x3a=N` (the value
  is recomputed every frame, so rewrite it at every hit), going home
  `--at 0x8013B810 --mem16 0x8015BF14=BAND`, park (place 0) talk
  `--at 0x8013A8B0 --reg v0=RANK`, museum "seen before" line
  `--at 0x801392F0 --reg v0=RANK` (with `--version 5`).
- `tools/emu/contact_sheet.py OUT NAME...`: stack screenshots' text boxes.
- `tools/date_sections.py`: the section/place checklist and forcing
  addresses; `tools/dialogue_budget.py FILE.json [--all] [--range A B]`:
  per-string space (own slot, gap, English) and a dry-run pack.

Example, every shared selector in one unpatched-section date (checked on
screen: meeting part 4–5, small talk part 0, ending part 9, going home
band 1):

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File tools\emu\date_run.ps1 -Place 7 -Version 0 -Presses 20 -Prefix sh2 -Break "--at 0x80132570 --reg v0=3 --mem8 0x8015B654=0 --at 0x8013B0D4 --mem16 0x8015BF0C=0 --pc 0x8013B0E4 --at 0x8013B6F8 --times 0 --sp16 0x3a=9 --at 0x8013B810 --mem16 0x8015BF14=1"
```

`--version` was also checked on Kirameki Park (version 2: the cherry-blossom
lines; afterwards Shiori's spring park event from EVENT_FU starts by itself
on 4/30) and the Stadium (version 3: wrestling). Also seen: a place-0
(neighborhood park) date with its hobby choice and note, the Shrine's yukata
choice with both options (the `{n}` empty option), and museum version 5
with `v0 = 0` at `0x801392F0` (line `0x660`). A forcer left waiting on a
rule keeps the GDB connection; `launch_state.ps1` restarting the emulator
ends it.

**Museum pilot results.** Unpatched reference `mu_*` (exhibition 0, the top
option chosen). Candidate `.emu/review_dates/` (16 default files plus the
draft): only DATE_FU's first and last sectors (LBA 44329, 44351) differ from
the default build; checksum and EDC/ECC valid; 30/30 pointers resolve; file
bytes change only in `0x0`–`0x6CD` and the trailer. On screen (`m0_*`–`m5_*`,
`v1_*`, `h5_*`, `p5_*`): all five exhibitions' going-in, remark, choice list
and all three replies each, English, within the box; variant 5's three
lines (two of them caught while typing); dates end normally and the week
continues. Fixed on the way: odd-length options showed a space before `』`.
Not tested: the natural trigger of each exhibition (by year/month and
whether it was seen) and variant 5's natural selection by standing. After
promotion the normal build `.emu/default_dates/` is byte-identical to the
candidate.

**Batch 1 (shared sections 22, 23, 24, 26).** Candidate in
`.emu/review_dates/` (all default files plus the draft): only six DATE_FU
sectors in LBA 44329–44351 differ from the default build. Three forced
museum dates with `-Break` rules (sheets `b1a`, `b1b`, `b1c`): meeting
arrival 0 / mood 2 (parts 4–5), arrival 2 / mood 0 (part 9 with its
thought), the run-away (parts 12–13, the date ends and the week goes on);
small talk parts 0 and 4; ending parts 15 (anthology thanks, last line
caught while typing) and 9 (the `‥‥‥‥。` line with an English thought on
its second line); going home bands 0 (`{P}` inserted) and 3. All English,
within the box, no stalls, the week continues. The other parts were checked
only statically (structure, width, packing). After promotion the normal
build is byte-identical to the candidate.

**Batch 2 (section 7, neighborhood park; section 25, hobby notes).** Only
DATE_FU sectors differ from the default build. One forced place-0 date
(`date_run.ps1 -Place 0` with `--at 0x80132570 --reg v0=0 --mem8
0x8015B654=1` for a fixed 3-box meeting and `--at 0x8013A8B0 --reg v0=3`
for park part 4), then `date_choices.ps1 -Options 2` (sheets `b2a`, `b2`,
`b2_nar`, `b2e`): meeting part 6, her part-4 remark, the narration, the
action choice, both options each followed by the centered pause and a note
(part 0 "listening to music", part 1 "watching sports"), ending part 6 and
going home band 1–2; the week continues. Parts 0 and 2 and the other notes
were checked only statically. Normal build byte-identical to the candidate.

**Batch 3 (section 21, Kirameki Park; section 14, Shopping).** Only DATE_FU
sectors differ. In April a Kirameki Park date plays Shiori's spring park
event (EVENT_FU scene 4) right after the walk starts, in place of the
version's remark and choice; setting its one-shot flag in the meeting rule
(`--mem8 0x800E67EF=1`) skips it. Seen (sheets `b3k`, `b3kc`, `b3s`): the
pond version (`-Version 1`) going in, remark, all three options and
replies; a Shopping date choosing clothes, then "can I go look?", the
pause, the waiting choice (three options listed, one taken) and its reply,
ending and going home. Not seen: Kirameki Park versions 0 and 2 on this
build, Shopping's other first choices and its carrying, cute-item, necklace
and junk-shop branches (static checks only). Normal build byte-identical to
the candidate.

**Batch 4 (sections 1, 6, 10, 12, 13, 15, 16, 19: the two-version
places).** Only DATE_FU sectors differ. With the on-time meeting rule:
Bowling version 0 and Beach version 1 driven through to the end (one option
each; sheets `b4bo`, `b4be`), and Karaoke version 1 with all three
requests and replies (`b4kc`). Pool, Botanical Garden, Skating Rink, Ski
Resort and Library, and the other version of each place, were checked only
statically. Normal build byte-identical to the candidate.

**Batch 5 (sections 3 Zoo, 18 Aquarium, 11 Planetarium, 5 Arcade, 17
Stadium).** Only DATE_FU sectors differ. Forced with the on-time meeting
rule and driven through one option each: Zoo version 2 (koala), Aquarium
1 (sharks), Planetarium 1 (which picked the Cygnus choice, part 12),
Stadium 3 (wrestling), Arcade versions 0 and 1 (sheets `b5zs`, `b5ap`,
`b5arc`, `b5ar1`). On the Arcade, `date_choices.ps1` was started too early
(on the remark), so its two runs saw the version-0 choice list in two
shuffles and two different replies. The Arcade's version picks the part
directly (version 0 → part 2, 1 → part 4); the video/medal action choice
(part 1) did not come up in either and is checked only statically, like
the other versions of every place in this batch. Normal build
byte-identical to the candidate.

**Batch 6 (sections 2 Concert Hall, 8 Cinema, 4 Shrine).** Only DATE_FU
sectors differ. Forced with the on-time meeting rule (sheets `b6cc`,
`b6coe`, `b6shc`): the Cinema up to its `07` announcement (full-width 「
and indent kept, renders in place); the Concert Hall's seat exchange,
choice and the part-3 reply, then the ending; the Shrine's remark and
yukata action choice with both options (praise → compliment and thanks;
say nothing → both skipped, straight to the goldfish offer). The goldfish
minigame then needs real input (its instruction banner is a graphic) and
was not played, so the reactions after the minigames (parts 7–11), the
shooting gallery and the fireworks choice, and the Cinema's choice and
replies, were checked only statically. The film and concert description
thoughts shown in these dates come from another file and are still
Japanese. Normal build byte-identical to the candidate.

**Batch 7 (section 20 Theme Park, section 9 parade).** Only DATE_FU sectors
differ. A forced Theme Park date (on-time meeting rule) went to "where to
next?", the Ghost House and the ending (sheets `b7a`); then a state saved
on that choice (`.emu/savestates_backup/b7w_choice.sav`) was replayed for
each ride (`b7w`): Ferris wheel, Ghost House and roller coaster, each with
its going-in line, remark, choice list and the reply to the first-listed
option. The hero show (parts 1–8), the later ride rounds (parts 25–56),
the Virtual Ship and the parade did not come up and were checked only
statically. Careful: pressing on past the end of a date runs the next
week's commands (here a library event) in RAM; nothing was saved. The
normal build (all of DATE_FU) is byte-identical to the candidate.

### SERIFU.BIN, the shared date lines (2026-10-08)

Candidate `.emu/review_dates/` (all default files plus the draft): only
SERIFU.BIN (LBA 44870–44871) and DATE.EXN's place-name sector and trailer
(LBA 37501, 37513) differed from the default build. Forced dates from the
Sunday state (sheets `s1p`, `s1m0`, `s1m1`, `s2`, `s3st`, `s3w`, `s3x`):
- **Impressions.** A Pool version-1 date replayed for all three options
  (state `.emu/savestates_backup/s1p_choice.sav`): levels 2, 3 and 4 after
  the replies, and after the boast ("Swimming's my specialty.") the swim lie
  line, then level 3. Levels 0 and 1 forced on museum dates with
  `--at 0x8013B174 --mem16 0x800CA22C=N --mem16 0x800CA22E=N --mem16
  0x800CA230=N`. Use a single hit: with `--times 0` the forcer stops the
  game every frame and the screenshots missed the thought. Levels 3 and 4
  showed a space before `)` (odd last line); fixed, but the new wording
  wasn't re-shot.
- **Blurbs.** `--at 0x8013BAD4 --mem8 0x8015B688=N` on Concert Hall dates
  (N = 11, the 5-line Rinsu blurb, scrolls; N = 0) and `--at 0x8013B964
  --mem8 0x8015B684=N` on Cinema dates (N = 3, 6): the forced blurb shows.
- **Missed meeting.** Stood up: `--at 0x8013F008 --reg v0=4`. Wrong place:
  `--at 0x8013F03C --mem8 0x800E69A4=4 --mem8 0x800E69A5=1 --mem8
  0x800E69A6=12 --mem8 0x800E69A7=4` (three options: here, the theme park,
  Kirameki Park, which is the agreed place) and `69A4=1 69A5=4 69A6=12
  69A7=255` (two options). Every option replayed from a state on the
  choice: waiting or a wrong place lead to "never showed up" and the
  answering-machine message (TEL.EXN, Japanese); the agreed place leads to
  the late arrival, and the date continues at Kirameki Park.
- Odd-length names ("Kirameki Park") show a padding space before the
  option's `』`, as expected.

Not seen: the other ten concert and nine movie blurbs, the skate lie line,
the other place names, natural triggers, other girls' dates.

The same odd-ending space also affected nine DATE_FU notes and thoughts
(hobby notes, the parade and hero-show thoughts); their endings were made
even in `shiori_dates.json`. That repacks the whole of DATE_FU, so a park
date was replayed on the new build (both action options and notes, one of
them an edited note, the ending, the week continuing). EVENT_FU's 157
strings were checked statically: all its `04`/`06` thoughts already end
evenly. The normal build is byte-identical to the candidate.

### Phone calls (TEL.EXN, 2026-10-08)

No forcer needed: the phone works from any holiday screen. State
`.emu/savestates_backup/phone_sat0429.sav` (Saturday 95/4/29, made from
`.emu/review_dates/` by pressing `C` on the Sunday state, so a week of
study runs) has the cursor on the first command icon. From it:
- phone book: `Down` ×8 (one icon per press, waits of ~900 ms; faster
  presses get dropped), `C`. In the book `Down` goes Yoshio → Shiori; from
  Yoshio, `Down`,`Down` reaches Rei Ijuin.
- **Shiori**: `Down`, `C`, then `C` through her greeting, the day picker
  (the first offered day, 4/30), the place book (`Down`, `C`: Theme Park),
  the invitation, her yes, the confirmation, "Click.", the thoughts.
- **Yoshio**: `C` through the greeting to the two-item menu (`Down` is
  "date spots", the cursor starts there), then the girl list (the cursor
  starts on an empty row; `Up` reaches Shiori) and her info card.
- **Ijuin**: the full call, then back to the holiday screen.
- **Missed date**: the SERIFU wrong-place state
  `.emu/savestates_backup/s3w_choice.sav`, `C` and on: waiting, going home,
  the answering-machine message and the thoughts.

Results (candidate in `.emu/review_dates/`; only TEL.EXN's text sectors and
trailer and one EXE sector, the full-name table, changed): all of the above
in English and within the boxes, including the composed lines (the
greeting "Hi, it's / ま.", the invitation "4／30, would / Theme Park / work
for you?", the date confirmation). On the info card "BWH." and "Notes"
overlapped the game's colon (compared with the unpatched card from
`shiori_0423_unpatched.sav` on the same path); shortened to "B W H" and
"Memo" and re-checked. A fresh boot of the candidate (load the card save,
a week of study, phone book) shows "S. Fujisaki"; the save states still
show 藤崎詩織 because they keep the old EXE in RAM. The normal build is
byte-identical to the candidate.

Not seen: other girls' calls (only Shiori is in this save's book), a
declined date, cold or stood-up calls, Yoshio's warnings and Yumi
answering, Miharu's wrong numbers, the anthology thanks, Tome, the club
captain, the girl-ratings screen.

### Walking home (GEKO.BIN, 2026-10-08)

`tools/emu/force_walk.py GIRL [--rank R] [--topic P]` (game-internals §6n)
marks the girl as met, turns Monday's day record into a walk-home record
`44 GIRL 00 00`, and with `--rank` makes every rank call in the walk return
R (0/1 she waited for you, 2 you call out and she agrees, 3 she has plans,
4 she runs off); `--topic P` makes the walk end with the talk on the way,
part P (23-38). `tools/emu/walk_run.ps1 -Girl G [-Rank R] [-Topic P]
[-Presses K]` launches the Sunday state, runs it detached (log
`.emu/walk_run.log`), picks the first weekly command and screenshots K
boxes (`C` also takes the first option of each choice). The walk plays
on Monday 4/25, straight after the week starts.

Results on the candidate in `.emu/review_dates/` (only GEKO.BIN's sectors,
LBA 44744-44779, changed): Shiori rank 0 (she waits and asks, the choice,
accepting, "Shiori and I had a nice walk home") and with topic 23 (exams:
"And then...", her question, his answers, the closing thought); Yuko rank 2
(he calls out, the shared `0C`/`0D` box "Oh, {P}. / Heading home?", the
choice, "grab a drink", topic 34: the four-line winter-plans string
scrolls); Mira rank 3 (plans with another boy); Megumi rank 4 (she runs
off); Mira rank 2 (her line-break choice shows as two options). Before the translation, an unpatched-text run of Shiori (`gw`) showed
the same flow in Japanese (she declined). The section-10 thought
"Phew, what a long day" opens every walk.

Not seen: the other girls' sections (Mio, Yuina, Ayako, Saki, Yukari,
Nozomi, Yumi), the declined-invitation paths and regret thoughts, the
other topics, Saki's and Mira's extra parts, natural triggers.

### A girl asks the player out (G_INVITE.BIN, 2026-10-08)

`force_event.py GIRL 0 --type 0x46` on the Sunday state, then pick a
weekly command: on Monday 4/25 the girl asks about Sunday. Boxes: greeting
(two boxes), "are you free?", the choice (`Down` for "busy"), her
invitation for a place, the yes/no choice, her reply, "Meet at {M}?", her
goodbye, the player's thought. Give each press ~3.5 s and screenshot
before pressing `Down`; early presses get eaten.

Results on the candidate (only G_INVITE.BIN's sectors and GEKO.EXN's
place-name sector and trailer changed): Shiori accepted (zoo invitation,
"Meet at {M}", the thought) and refused (her "it can't be helped" and the
player's "Was I a little too cold...?"); Yuko accepted (arcade, "Meet at
the arcade," with the English place name), after which the Sunday date
with her starts (her date file is still Japanese). Not seen: the other
nine girls, the other places and meeting-place names, natural triggers.

### Yuko's dates (DATE_AS.BIN, 2026-10-08)

`date_run.ps1 -Girl 8` forces a Yuko date (the forcer's first argument).
Checked first: the date's girl byte `0x800E69DD` reads 8 during and after
the date, the label says Yuko, and the lines come from `DATE_AS.BIN` (her
Library lines exist only there). Same rules as Shiori's; the on-time
meeting rule `--at 0x80132570 --reg v0=0 --mem8 0x8015B654=1` gives a fixed
3-box meeting, then 7 presses reach most places' first choice.
`date_choices.ps1` now waits 2 s after relaunching its state: right after a
state loads, early presses were dropped (a Bowling run "chose" nothing).

- **Library version 1, unpatched first** (`yl1`): going in, "図書館はもういいよ"
  (she gives up), then an empty choice box (the part read past her list,
  game-internals §6k), the bad-impression thought, the ending. The English
  build (`y4l`) does exactly the same.
- **Her Arcade event.** A forced 4/30 Arcade date played EVENT_AS's crane
  game scene instead of the section-5 part (spring, game-internals §6k);
  `--mem8 0x800E6823=1` in the meeting rule suppresses it.
- Candidate in `.emu/review_dates/` (all default files plus the draft):
  only DATE_AS's sectors (LBA 44309–44328) differed from a default build,
  checksum valid, after every batch.
- Batch 1 (sheets `y1a`, `y1b`, `y1c`, `y2e`): meeting arrival 0 / mood 2
  (parts 4–5), arrival 2 / mood 0 (part 9, the "(Truth is...)" thought),
  arrival 0 / mood 0 (part 1 with her late-arrival thought); small talk 0,
  1, 4; ending parts 12 (poetry book) and 3, plus the player's replies;
  going home bands 0 (`{P}` shows as the name + 君), 1–2 and 3. In runs
  forcing a poor ending her line passed during a screen fade; a slower
  replay (`y2e`) caught part 3.
- Batch 2 (`y2m`, `y2p`): museum exhibition 0 with every option; a park-0
  date (`--at 0x8013A8B0 --reg v0=3`) with both actions, the pause and two
  notes.
- Batch 3 (`y3k`, `y3s`, `y3a`): Kirameki Park version 2 (cherry blossoms;
  no spring event for Yuko) with every option; Shopping's first choice with
  every option, then the accessories list and one reply.
- Batch 4 (`y4l`, `y4b`, `y4e`): Library version 1; Bowling version 0 and
  Beach version 1 with every option (the kept "‥‥‥‥‥。" option shows as
  is).
- Batch 5 (`y5s`, `y5z`, `y5a`, `y5p`, `y5q`): Stadium version 1 (the
  "(Explain it to her.)" option) and Arcade version 1 with every option, the
  Zoo with two of three, Planetarium and Aquarium driven through.
- Batch 6 (`y6c`, `y6s`, `y6m`): Concert Hall and Cinema choices with every
  reply; the Shrine up to the goldfish minigame (needs real input).
- Batch 7 (`y7a`, `y7w`): the Theme Park's ride choice, then each ride from
  a state on it (`.emu/savestates_backup/y7w_choice.sav`): going in, the
  remark, the choice and a reply.

Every forced date ended normally. Not seen: other versions and moods, the
Shrine after the minigames, the hero show, later ride rounds, the parade,
the Arcade's medal branch, natural triggers. After promotion the normal
build (`.emu/default_yuko/`, 22 files, no `-t`) is byte-identical to the
candidate.

### Running the emulator hidden

When the user is working on the same desktop, start the isolated emulator
with a hidden window so their input can't reach it:
`launch_state.ps1 -Hidden`, `meet_run.ps1 -Hidden`, or set
`$env:TOKI_EMU_HIDDEN = "1"` for scripts that call `launch_state.ps1`
(`date_run.ps1`, `walk_run.ps1`, `date_choices.ps1`). `drive.ps1` posts
keys to the hidden window and F10 screenshots still work; every G_APPEAR
test below ran this way. The default stays visible.

**Muted (2026-12-02).** `launch_state.ps1 -Muted` (or
`$env:TOKI_EMU_MUTED = "1"`) sets `OutputMuted` in
`.emu/duckstation/settings.ini` before each launch (and clears it
without the switch). The native port has the same pair: `tkn play
--hidden` never shows its window (keys still arrive as posted messages,
F10 still saves screenshots; a hidden window's Present returns at once,
so it draws nothing and sleeps 8 ms a loop instead) and `tkn play --mute`
plays silence (the sound still runs at its pace: each WASAPI buffer is
released with `AUDCLNT_BUFFERFLAGS_SILENT`). `scene.py ... --hidden
--mute` passes both to whichever side it runs, as do
`TOKI_EMU_HIDDEN=1`/`TOKI_EMU_MUTED=1`. Never use headless `tkn run` for
these tests; `tkn play --hidden` is the hidden form.

### A second emulator (2026-12-04)

Sessions share `.emu/duckstation`, and `launch_state.ps1` stops whatever
runs there, so a second session testing at the same time would kill the
first one's run. A second session uses its own isolated copy instead:
1. Copy `.emu/duckstation` to `.emu/duckstation2` without `savestates`,
   `screenshots`, `cache` and `videos` (`robocopy /E /XD ...`; 175 MB),
   and create empty `savestates` and `screenshots`.
2. In the copy's `settings.ini`: `[MemoryCards] Directory` to the copy's
   own `memcards`, and `GDBServerPort = 2346`. Then grep it for absolute
   paths as `setup_duckstation.py` says: only the BIOS folder may remain.
3. Set `TOKI_EMU_DIR=<repo>\.emu\duckstation2` and `TOKI_GDB_PORT=2346`
   for every harness command; `launch_state.ps1`, `drive.ps1` and
   `scene.py` (its final stop too) then use the copy and stop only it, and
   the forcers and tracer talk to its stub. Also set `TOKI_TRACE_DIR` and
   `TOKI_SHOTS_DIR` to folders of your own, so traces and shots don't
   overwrite the other session's (`drive.ps1` still prints `.emu\shots`
   in its "saved" lines).
4. A state for a build is made the usual way, with the copy: a hidden,
   muted `-fastboot` boot, the "Names as in Japanese" key sequence, `F2`,
   and the newest file of the copy's `savestates` copied to
   `.emu/savestates_backup/`.
First used for "Free line counts in the ending" below.

**Settings, keys and the mouse, hidden (2026-12-02).** The native game's
saved settings (docs/native-port.md "Saved settings, remapping,
fullscreen and the mouse") are tested on a hidden, muted `tkn play` with
`--settings` pointing at a scratch file, never the player's
`%APPDATA%\TokimekiPatcher\settings.ini`. Messages are posted to that
process's `TokimekiNativeWindow` only (found by its process ID):
`WM_KEYDOWN`/`WM_KEYUP` for keys (`--log-input` prints what the game got),
`WM_MOUSEMOVE` several times over more than a twentieth of the window's
height to make the first port a mouse, then the target point, and
`WM_LBUTTONDOWN`/`UP` for a click. `GetClientRect` works on a hidden
window, so a fullscreen toggle shows as the monitor's size. With `--gdb`,
the game's mouse state is read through the stub: `0x800E71F4` (0 mouse,
1 pad), the pointer at `0x800E71FA`/`FC` (s16, around the middle of
320x240), the buttons at `0x800E7200`. The launcher's play mode takes
`--hidden --mute` too (`TokimekiPatcher.exe --play CUE --settings FILE
--hidden --mute --out DIR --saves DIR`). Without `--settings` the harness
keys are the defaults (C ○, X ×, ...), so `drive.ps1` and `scene.py
--native` are unchanged; a test file with other keys must not be passed
to them.

**Fast-forward and save states, hidden (2026-12-03).** The same setup:
`tkn play` (or the launcher's `--play`, which takes `--press` and
`--fast-until` too) with `--press 1400:start,2000:circle,2400:circle
--fast-until 2900` to reach the Sunday-night screen, keys posted to that
process's window (Tab held for fast-forward, F2/F3/F6/F7 for states, F10
for a picture). `TOKI_FRAME_STATS=1` prints the frames per 5 s (300 at
normal speed). `TOKI_WINDOW_SHOTS=1` (development) makes F10 save the
window's picture always, badges and the CRT included, not only with the
Esc window open. A hidden window draws only for F10's picture, so a
posted click in the Esc window is acted on when the next picture is
taken: click, then F10. The posting script must be DPI-aware. With
scripted presses, a state saved before a press and loaded later replays
the press by itself (the frame count is part of the state).

**Memory Album.** Run `jai native/tests/state_preview_test.jai` and the
resulting `native/tests/state_preview_test` executable. It writes a synthetic
state under `native/.build/test/preview`, checks its pixel order and stride,
and exercises missing, truncated, oversized-section and wrong-build cases.
It also checks desktop preview without a running game and startup restore
of the return address, pixels, RAM and active slot.

For a live check use the launcher's `--play` with scratch `--saves` and
`--settings` paths. On Linux use the private session below. Save with F2,
change slots with F7 and save a different scene. In Esc → Memory Album,
check the pictures, local timestamps and the enlarged selection. Browse
another slot, leave with Esc and verify F3 still loads the active slot.
Save to an empty slot, reopen, cancel an overwrite and check the file
is unchanged. Confirm a replacement and load it from Memory Album.
Check Play only contains fast-forward settings. Switch tabs and close
directly from the album while it has photos to exercise texture cleanup.

On the desktop, open Memory Album and check that empty and damaged slots
have Load disabled. Load a compatible photo, advance, save to a different
slot, quit and check the open album refreshes. For layout checks, use
`--screenshot album.png --screen native-album --disc game.cue --output SAVES`
with the same scratch folder as `--saves`. Try long bindings in Controls
and check the shortcuts stay above the photos.

Windows x64 (2027-01-01), release launcher built with `jai app/build.jai`.
Ran `app/build/TokimekiPatcher.exe --play` hidden and muted with scratch
settings and saves. F2 created slot 01. Esc, a click on Memory Album and
F10 showed its thumbnail, enlarged picture, local time and nine empty
slots at 1340×1005. Load and overwrite were outside this check. Rebuild
the launcher after menu changes. Rebuilding `tkn` or `game.dll` alone
leaves the launcher's Esc menu unchanged.

Windows x64 follow-up with the desktop album. An offscreen test driver
double-clicked the desktop icon, tried empty slot 02 and damaged slot 06,
then used Load on 08. The hidden, muted release game resumed at frame
1369. F7 and F2 saved slot 09 at frame 1505. Checked the Esc album at
1340×1005 and the refreshed desktop album after quit. The release launcher
also rendered the desktop album at 96 and 144 DPI with Backspace, Page Down,
Page Up and an unbound key. Checked the minimum 720×640 layout at 96 DPI.
Used isolated saves and synthetic input. Physical clicks, overwriting
a state and the new desktop path on macOS and Linux remain untested.

### First meetings (G_APPEAR.BIN, 2026-10-08)

`tools/emu/meet_run.ps1 -Girl G [-Scene V] [-Presses K] [-Hidden]`
launches the Sunday state, writes a type-`0x48` record `48 G V 00` for the
next weekday (`force_event.py G V --type 0x48`, log `.emu/meet_run.log`),
picks the first weekly command and screenshots K boxes. The meeting plays
on Tuesday 4/25 straight after the week starts. V is the girl's variant
(game-internals §6p). The location banner shows only in the first ~3 s of
the scene: to see it, screenshot every 0.6 s right after `C` (`bn_*`).

Unpatched-text runs first (`gy0`: Yuko variant 0 with the 女生徒 label;
`gm10`: Yumi with the ？？？ labels and `{P}` = まさん; `gb_*`: the 学校前
banner). Candidate in `.emu/review_dates/` (all default files plus the
draft): only G_APPEAR (LBA 44797–44812) and SHOUGATU.EXN's banner sector
and trailer (LBA 39084, 39085, 39145) differ from the default build, both
checksums valid. The default build itself was unchanged by the new
speaker-label code in `script.py`.

Seen in English (sheets `e8a`, `e8d`, `e2c`, `e3a`, `e7a`, `e1d`, `e5a`,
`e6a`, `e4a`, `e10`, `bn_sheet`): Yuko's first collision ("Girl" label) and
her whole introduction by Yoshio (girl 8, variants 0 and 3); Yuina's lab
scene (girl 2 variant 2, Computer Club branch); Ayako painting outside
(girl 3 variant 0, parts 6–7); Mira (girl 7); Mio's drama-club scene with
the "Capt" labels (girl 1 variant 4); Yukari's tennis ball (girl 5); Nozomi's
morning run (girl 6); Saki's baseball recruiting (girl 4); Yumi's whole
scene with the "???" labels (girl 10); banners Hall, Local Park, Drama.
Lines of 27–28 letters on the box's lower lines touched the page icon and
were shortened. "(It's Mio )" shows the odd-length name's pair padding.
Not seen: the other variants (Yuko's 2nd/3rd collision, Yuina's other
scenes, Ayako's band and art-club scenes, Mio's library/book/literature
scenes, Yukari's doubles, Nozomi's swim-team scenes, Saki's soccer and
manager scenes), the other banners, natural triggers. Normal build
(`.emu/default_meet/`, 23 files) byte-identical to the candidate.

### Club welcome (NYUBU.BIN, 2026-10-08)

`meet_run.ps1 -Girl G -Welcome [-Club C] [-Part N] -Hidden` runs
`tools/emu/force_club_welcome.py`: at the next weekday's day record it
sets the scene's girl (`0x800E69DD`) and makes the day handler enter main
state `0x60` (KANGEI.EXN's club-welcome entry), optionally setting the
player's club and the part (game-internals §6q). The scene plays on Monday
4/25 right after the week starts. A first attempt with a forced day
record type `0x42` reached the training camp instead (same overlay,
other entry), and type `0x20` the sports day.

**Give Shiori a club.** On the 95/4/23 save the player has none (11);
Shiori's background is looked up by club, and her scene sat on an empty
box forever. The same happened with the untranslated NYUBU (an unpatched
build swapped into `.emu/review_dates/`), so it's the forcing, not the
patch; with `-Club 6` / `7` / `0` it plays.

Candidate in `.emu/review_dates/`: only NYUBU's three sectors (LBA
44860–44862) differ from the default build; checksum valid. Seen in
English (sheets `w*`, `x*`): Shiori's baseball (club 6, part 2), soccer
(club 7, part 5) and general (part 0) welcomes; Yuina; Ayako's Art Club
and Band; Mio; Yukari; Nozomi; Saki's soccer part; section 7 (girl 10,
label Yumi). The player's "{G}," lines showed a space before the comma
for Mio, Yuina and Ayako; reworded to end on the name ("Hi, {G}" /
"Oh, {G}") and re-checked. Not seen: the other parts, the natural trigger.
Normal build (`.emu/default_nyubu/`, 24 files) byte-identical to the
candidate.

### Yuko's special events (EVENT_AS.BIN, 2026-10-08)

All six scenes, emulator hidden (`$env:TOKI_EMU_HIDDEN = "1"` for
`date_run.ps1`), from the Sunday state:
- **Staff room:** `meet_run.ps1 -Girl 8 -Scene 1 -Type 0x45` (a `45 08 01
  00` record; plays on Monday 4/25). Sheets `ev0`, `ev0b`: the "Tchr" label,
  the centered pause, and the whole talk.
- **Crane game:** `date_run.ps1 -Girl 8 -Place 9` with no flag rule; the
  event plays by itself on the 4/30 date (`ev1`).
- **Concert, skating, library:** `date_run.ps1 -Girl 8 -Place 15/19/8
  -Extra "--scene 4/5/6"` (`ev3`, `ev4`, `ev5`; `force_date.py --scene` now
  takes Yuko's scenes 2–6; don't add `-Break` rules, which make
  `force_date.py` skip `--scene`). Each forcer stopped at its step (1/0x11, 1/8,
  1/0) and the date ended normally.
- **Parade:** `-Place 12 -Extra "--scene 3"` didn't fire: the date took
  the Ferris wheel and ended at step 1/0x38, before 0x3C. With
  `--scene 3 --any-step` it played at the date's first step (`ev2b`) and
  the date ended normally.

Candidate in `.emu/review_dates/`: only EVENT_AS's 4 sectors (LBA
44577–44580) differ from the default build; checksum valid. The first
draft didn't pack (2,827 of 2,704 bytes): sixteen lines were shortened,
with `dialogue_budget.py`'s per-string overrun list as the guide. Normal
build (`.emu/default_evas/`, 25 files) byte-identical to the candidate.
Not tested: natural triggers, the parade at its own step.

### The player's birthday (P_BIRTH.BIN, 2026-10-08)

`meet_run.ps1 -Girl G -Birthday -Hidden` (or `-Girl -1` for nobody) runs
`tools/emu/force_birthday.py`: it sets the player's birthday to 4/25 on
the Sunday state, so the scene plays by itself on Monday after the first
weekly command (game-internals §6r), and with a girl it sets her as the
one bringing a present. First attempts broke at KANGEI's selector and
watched `0x800B6D40` for KANGEI's LBA; neither worked, because the scene
ran in GEKO and that address holds the last CD read's LBA. The forcer now
polls for GEKO's or KANGEI's code at the selector.

Untranslated reference: nobody (`pb1`), Shiori (`pbs`). Candidate in
`.emu/review_dates/`: only P_BIRTH's 3 sectors (LBA 44867–44869) differ
from the default build; checksum valid. Seen in English (sheets `pbx_*`,
`pbA`–`pbD`): nobody, and every girl's present (girls 0–10; Yumi's via the
default section). "Yuina , for me?" and "(Yuina  gave me" showed the
odd-length name's padding; both reworded to end the line on the name and
re-checked (`pbz`). Not seen: section 2 (KANGEI's flow). Normal build
(`.emu/default_pbirth/`, 26 files) byte-identical to the candidate.

### The girls' birthdays (G_BIRTH.BIN, 2026-10-08)

`meet_run.ps1 -Girl G -GirlBirthday [-Date M/D] -Hidden` runs
`force_birthday.py --her 0 [--as G]`: Shiori's birthday (u32 at
`0x800E644C`) is set to 4/25, so her birthday scene plays on Monday by
itself; for another girl, the scene's girl byte is switched to G at GEKO's
G_BIRTH section switch (game-internals §6s). That plays G's section (her
gift list, lines and reactions), but the speaker label and `{G}` keep
Shiori's name, set before the switch. Setting an unmet girl's birthday and
met bit instead (first attempt, `gbg_*`) played her first-meeting scene,
not a birthday. `C` takes the first option of each choice; `-Date 4/29`
puts the birthday on the Saturday holiday, which plays the phone version.

Candidate in `.emu/review_dates/`: G_BIRTH's sectors, GEKO's banner and
gift-table sectors, and the gift-table sectors of DATE, DATE2, KANGEI,
SHOUGATU and SHUGAKU changed (42 sectors), checksums valid. Seen in
English (`gbs`, `gbh0`, `gbt2`, `gbt3b`, `gbA`–`gbC`): Shiori's school-day
birthday (gift list, `{A}` gift name, greeting, thanks, "fine" reaction)
and her holiday phone version in full (the call, "Click.", meeting at the
front door, the present); every other girl's section with the swap. Mio's,
Saki's, Yuko's, Megumi's and Yumi's lists etc. read fine; **Megumi's and
Yumi's 1995 gift lists are empty boxes**: part 3·girl + (year − 1995) of
section 11 hits the original's two empty placeholder strings (parts 27,
30), so the same would happen unpatched; Yumi only starts school in 1996.
Not seen: other ranks' greetings and reactions, Yuina's and Nozomi's
phone versions, the 1996/97 lists. Normal build (`.emu/default_gbirth/`,
27 files) byte-identical to the candidate.

### The Christmas party (XMAS.BIN, 2026-10-09)

`xmas_run.ps1 -Opts "..." [-Presses N] [-Wait 4000] [-Prefix p]` launches
the Sunday state, runs `force_christmas.py --party` with the options
(game-internals §6t; the tool's docstring lists them), picks the first
weekly command, and screenshots every box, in sheets of 15. The next
weekday becomes the party: arrival, Ijuin's speech, Shiori, two girls,
the present exchange, then the week goes on. Runs used (unpatched first,
`x0`/`x1`, then the English candidate):
- default stats: turned away, evening at home (`x0`); `--visit`: Megumi
  visits with a present first (`f1`); `--looks 999`: let in politely
  (`f2`); `--physique 999`: Sotoi's "physique" lines (`e1`–`e9`);
  `--physique 999 --sotoi 1 --visits 1`: "you've come again" (`f3`);
- `--girls A,B` for first meetings (`e1` Yuko/Mio, `e2` Yuina/Ayako, `e3`
  Mira/Yukari, `e4` Nozomi/Saki); `--intro --girls 9,10 --met 10`:
  Shiori introduces Megumi, then Yumi chats (`e5`); `--met` chats and
  `--mood 4` brush-offs, `--visits 1`/`2` for the later speeches (`e6`–`e9`);
- `--present P` for each run's present (it overrides the opened box's
  part; the closing thought still follows the real box, so a forced
  girl's present can be followed by the "a girl's present would've been
  nicer" thought).

Use `-Wait 4000` or more: the present-exchange announcement types slowly
and at 3.5 s its second line is still half drawn (the Japanese too).
Sound lines (`Thud`) advance by themselves between screenshots. The first
`--intro` run stalled the emulator once at stage 2 (no breakpoint hit, the
driver's screenshots stopped); the same run passed on a retry.

Candidate in `.emu/review_dates/`: XMAS's 14 sectors and SHOUGATU's word
sector + checksum changed (16 sectors), checksums valid. Seen in English:
see the AGENTS.md row. Normal build (`.emu/default_xmas/`, 28 files)
byte-identical to the candidate.

### White Day and Valentine's Day (WHITE.BIN, VALEN.BIN, 2026-10-09)

Both are forced with `xmas_run.ps1 -Tool <forcer> -Opts "..." -Hidden`
from the Sunday state (game-internals §6u/§6v; options in each tool's
docstring). The forcer writes a White Day (`30`) or Valentine (`31`) day
record over the next ordinary one, then polls for the overlay's code
before arming its breakpoints.
- `force_white.py --gave G,... --pick G --mood M [--year97]`: `w1` Yuko
  mood 0 with Shiori also in the menu, `w2` nobody (Ijuin's "no" branch),
  `w3` Yuina mood 2 with Ijuin's 1997 lines, `w4` Mira mood 3, `w5` Yumi
  mood 4 ("give it to my brother"), `w6` Mio and `w7`/`w8` Saki mood 0.
  The girl menu lists the `--gave` girls with their English names.
- `force_valen.py --girls G,... --parts P,... [--intro] [--year N]`: `v1`
  Yuko heartfelt, Shiori and Megumi courtesy; `v2` Shiori, Yuina, Mio
  heartfelt; `v3` year 1, Megumi's introduction by Shiori and Shiori's
  apology; `v4` year 2, Ayako, Mira, Yukari, Nozomi heartfelt; `v5` Saki,
  Yumi heartfelt, Mio, Ayako courtesy; `v7`/`v8`/`v9` the other courtesy
  versions and Megumi's heartfelt one (`v8` stalled the emulator once
  after Ijuin; the retry passed). A six-girl list (`v6`) played Shiori's courtesy scene six
  times: keep to four girls.

The forced list skips the ranking that seems to pick the later
"part 2" scenes (game-internals §6v), so those weren't seen. Each forced
day ends normally and the week continues (Mio's library meeting followed
in several runs). Candidate in `.emu/review_dates/`: WHITE's 9, VALEN's 7
and VALEN.EXN's 2 sectors changed (18), checksums valid.

### New Year's Day (SHOGATU.BIN, 2026-10-09)

`xmas_run.ps1 -Tool tools/emu/force_newyear.py -Opts "..." -Hidden` from
the Sunday state: the next weekday's state `0x40` becomes `0x53`
(game-internals §6w). `--visit G --met G` makes G ring the doorbell
(best-mood girl forced at `0x8013296C`); `--call G --met G` makes the
phone menu's choice G (the menu shows Shiori and the met girls; any
entry works). `--year 1`/`2` writes the year byte for the second and third
New Year's lines. With the default `-Keys C` every choice takes its first
option (accept, Grades); `-Keys "Down,wait:600,C"` takes the second
(refuse, then go alone, Health).
- English runs: `n1` calling Shiori (her kimono at the door, the fortune
  "Lucky me! Best!!"), `n2` Yuko visits, `n3` calling Yuina (third year),
  `n5` calling Mira ("Uh, Doom..."), `n6` Mio visits (second year), `n7`
  calling Yukari (her kimono choice, "Oh, Fair."), `n8` Nozomi visits,
  `n9` calling Megumi, `n10` Saki visits ("Uh, Poor...", the UFO trick),
  `n11` calling Yumi (second year), `n12` Shiori visits (third year), and
  the re-runs `m1`–`m5` (Ayako, Shiori's and Saki's third-year endings,
  Mio, refusing Yuko and going alone).
- Not reached: the third-year "we graduate" endings (year 97 alone still
  plays the usual one), Nozomi's unused section 8, the phone answers for
  other moods, refusing and then picking the same girl (part 8), a girl
  with no known number (section 14).
- After the shrine the week continues normally (Mio's library meeting
  followed in several runs).

**Harness stalls.** Five of the twelve runs (`n4`, `n6`, `n10`, `n11`,
`n12`) ended early with `drive.ps1`'s "DuckStation did not produce a new
screenshot": the hidden emulator stopped writing screenshot files, while
the forcer's log shows the game had already been forced normally. The
same happened once each in the party and Valentine runs. It's the
harness, not the patch: re-running the same options worked. Check a
run's shot count (`ls .emu/shots | grep -c ^PREFIX_`) before reading its
sheets. Since the camp work (2026-10-09) `drive.ps1` re-presses F10 up to
four times before giving up and `gdbstub.Gdb.detach()` waits for the
stub's reply; the 9 camp runs and the re-check after it all completed.

### The training camp (GASSHUKU.BIN, GASSH_FU.BIN, 2026-10-09)

`xmas_run.ps1 -Tool tools/emu/force_camp.py -Opts "--club C --girl G
[--met G] [--year N]" -Presses 45 -Hidden` from the Sunday state
(game-internals §6x). The forcer sets the player's club and puts G in it,
then writes a camp day record and makes the week's first record a camp
day too; the camp then runs by itself (arrival, G's scene in stage 9, the
other days without text, the last day's bath with its choices) and the
week continues (Mio's library meeting followed in every run). Without
`--met` G plays her first meeting, with it her chat.
- English runs: `k1` Yuina chat (Science) and the girls'-bath window,
  `k2` Ayako's test of courage (Art), `k3` Mio chat (Literature), `k4`
  Yukari fainting at practice (Tennis; `k4b` re-checked a shortened line),
  `k5` Nozomi's first meeting (Swimming), `k6` Saki chat (Baseball) and the
  boys'-bath window, `k7` Yumi chat (Basketball, 1996), `k8`/`k9` Shiori
  (GASSH_FU: Drama, Soccer) and Ijuin's statue window.
- Not reached: the technique box (`{A}` secret / `{M}` / mastered, probably
  at a high club level), later years' chat levels, the rumors, Saki's
  missed-Koshien lines.

Two harness traps found here:
- A forcer that waits on a breakpoint holds the GDB connection: a second
  script can't attach until it exits.
- The camp replays its arrival forever if only the forced day is a camp
  day (game-internals §6x), which first looked like a hang on the
  unpatched disc too.

### The school trip (SHUGAKU.BIN, 2026-10-09)

`xmas_run.ps1 -Tool "tools/emu/force_trip.py --year 1" -Opts "--met G
--girl G [--mood M]" -Presses 50 -KeyList ";Down+C" -Hidden` from the
Sunday state (game-internals §6y). The forcer writes one trip day record
(plus the week's first record, as for the camp); the six days then play by
themselves and the week continues. `-KeyList` (new in `xmas_run.ps1`,
";"-separated presses, "+" between keys of one press) picks the
destination on the second press: `C` Kyoto/Nara, `Down+C` Okinawa,
`Down+Down+C` Hokkaido. At the "ask a girl / go alone" choice `C` asks a
girl; the menu lists only met girls, so `--met G --girl G` swaps the pick.
- English runs (`t1`–`t12`, `u1`–`u6`): Shiori (all three destinations),
  Yuko, Yuina, Ayako, Mira, Mio, Yukari, Nozomi, Megumi and Saki, each
  through both free days, the danger and the escape; `u1` Yuina with
  "leave this to me" (the habu RPG battle, then her after-fight lines);
  `u2` Yuina inviting him herself (`--invite 2`); `u3` Mio refusing
  (`--mood 4`); `u4` Yoshio (go alone), the three-way choice and the bear
  battle; `u5` the sick-day start (`--sick`); `u6` a single record: the
  trip ends and the week goes on.
- Fixed on the way: Yuina's and Mio's odd-length names showed their pair
  padding before punctuation ("Yuina ," / "Mio !"): their sections' lines
  end on `{G}` or put no punctuation after it (per-offset overrides, since
  the shared lines are fine for even names). `{S}` lines end on the place
  name for the same reason ("Okinawa " is odd). "Right, I remember now."
  first ran to 34 cells with `{S}`.
- Odd, but from files this patch doesn't touch: Ayako's Okinawa run ended in her
  EVENT_KA special event (Japanese: lost, asking a foreigner); the
  battles are `RPG_BAT.EXN`'s own Japanese text (ハブ・ロード, キラーヒグマ,
  攻撃/防御); a blank box between scenes; the first sick-day line
  (くぅー → "Ugh...") wasn't captured.
- `--week N` makes later records trip days too; the trip then restarts
  from day 1 after the last day (not a hang; the real game queues one
  record).
- Not reached: the other moods' answers (parts 18/21) for most girls,
  most girls' invitations and refusals, the softer Nozomi section 7, other
  battle outcomes.

### The other girls' special events (EVENT_*.BIN, 2026-10-10)

All from the Sunday state, emulator hidden, batch script
`.emu/ev_runs.sh` (local). Four ways in (game-internals §6z):
- **GEKO scenes:** `xmas_run.ps1 -Tool "tools/emu/force_event.py GIRL
  SCENE" -Presses 30` (runs `g01`–`g22`): Yuina 1, 7; Ayako 1; Nozomi 1,
  8; Mio 1; Yukari 1, 2; Megumi 1, 2; Saki 1; Mira 1; Yumi 1, 2, 7;
  Ijuin 1–3; Miharu 1, 2, 4; Yoshio's.
- **Christmas walks:** `force_christmas.py --girl 7` / `--girl 9` (`s01`
  Mira, `s02` Megumi; new stages in the forcer).
- **Date events:** `date_run.ps1 -Girl G -Place P -Extra "--event N"
  -Presses 32` (new `force_date.py --event`, `d01`–`d37`): every DATE
  entry of all nine girls. The scene plays after the meeting whatever the
  place, then the date ends; the end-of-date lines and the
  answering-machine messages that follow are other files (still Japanese
  where they belong to other girls' DATE_* files).
- **School-trip events:** `force_trip.py --event-mood` (`t21`/`t25`
  Yuina, Hokkaido, through the crop circle into the alien battle; `t22`
  Ayako, Okinawa, the expat; `t24` Yukari's bath). Saki's cold (`t23`)
  didn't start: it needs a birthday-dependent flag (§6z).
- Seen in English: every scene above, labels Tchr/Boss/Minion/Tyke/Mu/
  Expat/Girl/???, the event banners. Fixed before the runs: Yuina's file
  needed 78 bytes more than the original had; 18 long lines shortened.
  The trip's Ayako lines (school_trip.json) got the same odd-name fix as
  Yuina's and Mio's (§6y).
- Odd but not caused by this patch: forced date events end with the date
  girl's Japanese goodbye lines (her DATE_* file, not translated yet), and
  the standing-up message then plays because the forced jump skips the
  date's normal end; "Mio  and I had" in that message (phone_calls.json)
  shows the double space of an odd name before " and".
- Not reached: Saki's trip cold, Miharu's mix-up (DATE entry 76), Nozomi's
  soft/tomboy alternatives beyond one each, the battles' outcomes.

### The other girls' dates (DATE_*.BIN, 2026-10-10)

Nine files, one forced date per place, all from the Sunday state with the
emulator hidden: `date_run.ps1 -Girl G -Place P -Version -1 -Presses 30
-Prefix X` (the game picks the version). Batch scripts `.emu/ky_runs.sh`
and `.emu/dt_runs.sh` (local), logs `ky_runs.txt` / `dt_runs.txt`. To keep
the runs down (one per variant family), each girl got a third of the
places, rotating so every place was seen with three girls:
- `k00`–`k20`: Nozomi, every place 0–20.
- `mi00`…`mi18` Megumi and `ko00`…`ko18` Yukari: places 0, 3, 6 … 18
  (neighborhood park, Aquarium, Planetarium, Arcade, Theme Park, Concert
  Hall, Shrine).
- `hi01`…`hi19` Yuina, `ni01`…`ni19` Saki, `kg01`…`kg19` Mira: places
  1, 4 … 19 (Kirameki Park, Zoo, Art Museum, Bowling, Stadium, Pool,
  Skating Rink).
- `sa02`…`sa20` Yumi, `ka02`…`ka20` Ayako, `ki02`…`ki20` Mio: places
  2, 5 … 20 (Shopping, Botanical Garden, Library, Karaoke, Cinema, Beach,
  Ski Resort).

Each run shows the meeting, the place's first choice with the pick the
driver makes (the first option), her reply, the impression thought, her
verdict, the player's answer and the way home, then the week resumes.
Review with `review_sheets.py` or a side-by-side of two prefixes. The
location banner is visible only in each run's second screenshot, still
sliding in from the top left, so its first letter is cut off by the screen
edge there; the meeting runs (`bn_*`) show the settled box whole.

- **Null ski sections.** Mio, Yuina, Ayako and Megumi have no ski date
  (section 16 is a null entry in their fill function, game-internals §6k).
  Forcing place 20 for them (`ka20`, `ki20`) plays the meeting and then
  returns to the title screen; reloading continues normally. That's the
  forcer reaching a date the game never offers, not the patch.
- **Odd-length names in options** (Mio, Yuina, Ayako): an option ending on
  `{G}` shows a space before 』 ("You can get it, Yuina 』"), accepted as
  for Mio's cinema line above.
- Fixed after the runs (wording only, then re-checked with `draft.py
  --check`): Mira's bowling "Your turn. Let's see you manage it, then.",
  Ayako's "there are free seats", Megumi's horror-film note, Saki's and
  Yuina's skating replies, Yuko's goldfish line ("wanna scoop some goldfish?"). The
  promoted build differs from the tested candidate only in those strings
  (and the repacked bytes after them).
- `tools/date_sections.py` now skips a section whose table entries point
  outside the file (the null ski sections) instead of reading garbage.

### The culture festival (BUNKA/*.BIN, 2026-10-10)

`xmas_run.ps1 -Tool "tools/emu/force_festival.py --only G --club C"
-Presses 60 -Hidden` from the Sunday state: the forcer marks only girl G
as met (so the first menu item is her) and sets the player's club, then
writes the festival day record. Batch scripts `.emu/fest_runs*.sh`
(local), game-internals §6ab for the flow.
- `fa00`–`fa10`: each girl invited with no exhibiting club (11); the club
  menu then defaults to Literature. Club girls (Shiori, Mio, Yuina, Ayako)
  decline and the player tours alone; the others come along (S6S, S6W).
- `fb0`–`fb5`: the player in each exhibiting club; Shiori visits.
- `fc01b`, `fc02c`, `fc03c`: Mio, Yuina, Ayako's own exhibits, choosing
  Drama / Computers / Band. `-KeyList` with **one key per press** after
  16 empty entries ("Right+C" in one press lost the move); the club menu
  moves linearly, so Computers is three Downs and Band five.
- `fu09b`: Megumi's tour with the festival drafts left out, to compare
  with `fa09`: both go back to the title after the club menu. Since the
  save state reopens its own disc, the comparison build has to be
  rebuilt into `review_dates` (`python tools/candidate.py` with no
  drafts).
- Fixed after the runs: the PC fortune's doubled name (a nop per overlay),
  "if you'll have me" (Saki, Yukari, and Saki's line in
  school_trip.json), Mira's "You expect me to do it?", Yuko's "All that
  text..." and her missing "?", the gym announcements. `fb3b` re-checked
  the PC fortune.
- Stage shows (`stage_shows.json`, `.emu/fest_runs5.sh`): `sd10`, `sd11`,
  `sd12` with `--club 1 --year 0/1/2` (Kintaro Samurai, Cultman, Romeo and
  Julietta), `sd02` with `--club 0 --year 2` (the speech contest: Shiori's
  speech); `sd01` (`--year 1`) is the essays exhibit, no show. Each run is
  70 presses. Labels match the unpatched `fb1`. Short labels put the 「
  right after the name ("Shiori「"): the label slots have no room for a
  space.

### The ending (ENDING.BIN, EPILOG.BIN, 2026-10-11)

`xmas_run.ps1 -Tool "tools/emu/force_ending.py G" -Presses 90 -Wait 1500
-Keys Up -KeyList "C;C;C;C;C;C" -Hidden` (`.emu/end_runs3.sh`, runs
`en00`–`en10`, `en12`, `en13`): six presses through the classroom, then
`Up` (which advances nothing) with a shot every 1.5 s, because the tree
scene and the epilogue advance by themselves. The review sheets crop to
the dialogue box, so these runs are reviewed with full screenshots
(scratchpad `endsheet.py`: drops near-identical frames, three per row).
`eu00`/`eut` were the unpatched Shiori run and an `add_text` trace
(`--trace`): the girls' lines at the tree are never drawn.

### Sickbed, encouragement, group date (OMIMAI, HAGEMASI, GROUP_D, 2026-10-11)

`.emu/d_runs.sh` (local), Sunday state, hidden:
- `om00`, `om01`, `om05`, `om08`, `om10`: `force_event.py G 0 --type
  0x47`. Despite the NEXT_STEPS guess, record 0x47 plays **HAGEMASI**
  (a girl's short encouragement, "Please don't push yourself too hard")
  on the next weekday, not the sickbed visit.
- `hg0`: `force_state.py 0x62` plays **OMIMAI**, the sickbed visit
  (Shiori's here: "Shiori's come to visit you. Come on, get up.").
- `gd0`–`gd2`: `force_event.py 0 S --type 0x49` (scene 0–2 make no
  difference): Yoshio's call, the theme park with Shiori and Mio, the
  Ferris wheel, roller coaster and haunted-house choices. "Ride with Mio
  』" shows the accepted odd-name space.
- `kd0`: `force_state.py 0x5c` jumps straight to a karaoke song (its
  on-screen lyrics are song data, left Japanese) and then back to the
  title screen; KARADATA's chatter needs the real karaoke date. Not found
  yet, like ZAKOSEN's thugs (DATE.EXN `0x8013CADC`): both files were
  later promoted unverified on the user's request (AGENTS.md).

### Club contests (MASTER/*.BIN, 2026-10-11)

`.emu/e_runs.sh`, `.emu/e_runs2.sh` (local), Sunday state, hidden,
`xmas_run.ps1 -Tool "tools/emu/force_event.py 0 0 --type T --club C"
-Presses 40`: `mc0` (0x25, baseball), `m27c0`–`m27c5` (0x27, each
culture club), `mt7`, `m26c9`, `m26c10` (0x26, soccer, swimming,
basketball). `m26c0` and `mu8` (0x26 with a culture club, 0x27 with a
sports club) and `rs7` (state 0x73) went back to the title screen.

### Overlay words and small files (2026-10-11)

`.emu/f_runs.sh` (local), hidden:
- `fb1`: Yuina's Okinawa trip with "leave this to me" (as `u1`): the habu
  battle in English (Habu Lord, Mongoose, "220 damage dealt", "Loot:
  Habu"). The run showed the player's "No good! I'm done for!" glued to
  his name: the English had dropped the original's opening 「; restored on
  seven lines (two shortened to fit) after the run, statically checked.
- `fe43` (record 0x43): career counselling; `fe4a` (0x4A): the
  university exam day. "I want college." became "College for me." (it is
  both the option and the spoken line).
- `fol` (state 0x3A): OLH.EXN is the in-game help (Q&A) screen.
- `fta` (record 0x20): sports day prompt and event menu, then the spoon
  relay minigame (needs input; its caption bubble is graphics).
- `fn13`/`fn14` (states 0x13/0x14): the album panel and the family-name
  entry; neither plays the opening narration, which needs a real new
  game (`opening_words.json` was promoted unverified).
- `fic*`: Yoshio's info card from `phone_sat0429.sav` with `drive.ps1`.
  Presses sent while text is still typing get dropped, so the fixed
  sequences drifted (ratings path, date spots) and never opened the card;
  `info_card.json` was promoted unverified. The phone book in that old state still
  shows 藤崎詩織 (RAM from before the name patch; a fresh boot shows the
  English name).

### Tools for the whole-game loop (2026-10-10)

The per-file loop in NEXT_STEPS.md uses these (details in each docstring):
- `tools/script_survey.py FILE` / `--all`: loaders, base, section tables
  and their coverage, each string's speaker code (game-internals §6aa).
- `tools/draft.py FILE -o DRAFT [--table T] [--name GIRL]`: the draft with
  the translation memory filled in, the todo list, and the checks;
  `tools/draft.py --check JSON` checks any translation file. Its "code"
  per line comes from the tables; where a string is reached with
  conflicting codes it's unknown, and the option checks become `warn:`.
- `tools/candidate.py [DRAFT ...]`: reference + candidate builds, changed
  files with checksums; with no drafts it confirms a promotion is
  byte-identical.
- `tools/exn_words.py EXN`: an overlay's in-place strings with their room.
- `tools/emu/force_state.py STATE [--stage N] [--girl G] [--scene S]`:
  any overlay at any stage; `force_event.py ... --type T --first` for day
  records (the map is in game-internals §6aa).
- `tools/emu/review_sheets.py PREFIX...`: 30 boxes per review image.

Probes `pb1`–`pb12` (2026-10-10, unpatched text in the normal build):
day-record types 0x24, 0x25, 0x26, 0x27, 0x47, 0x49, 0x20, 0x40, 0x43,
0x4A, 0x10, 0x2C forced from the Sunday state; what each showed is in
game-internals §6aa. `d17b` re-checked Mio's cinema menu after its options
were made even ("Yep. You're pretty anyway." / "Nah, not at all.");
"Crying? Mio )" in the same scene is the odd name before the game's
bracket and can't be avoided (the name must end the box).
`draft.py --check` over every committed file then found one real bug the
earlier checks missed: the trip's destination menu showed "『Okinawa 』"
(an odd option). Now "Kyoto/Nara / Naha/Okinawa / Sapporo/Hokkaido",
re-checked on screen (`tr2`).

### Disassembly

```bash
uv run --with capstone python tools/mipsdis.py .emu/ram.bin 0x80000000 0x8004636C 40
uv run --with capstone python tools/mipsdis.py extracted/SLPM_86.053 0x80040800 0x80078DC0 80
```

Don't name a script `dis.py`: it shadows the stdlib module that capstone imports.
When scanning a whole binary with capstone, set `md.skipdata = True`.
Otherwise it stops at the first data word and silently returns a fraction of
the code (an early search for BIOS calls found nothing because of this).

### RAM census (2026-11-28)

Which RAM does the game never write? (game-internals §9)

```powershell
powershell.exe -File tools\emu\census_run.ps1 -Name date -Tool "tools/emu/force_date.py 0 12 4 30" -Seq "C,wait:12000,C,wait:12000,C,wait:7000,C,wait:3000,..."
```

It launches the unpatched Sunday state, fills the candidate ranges with an
address-derived pattern (`ram_census.py canary`), starts the forcer, presses
the keys, stops the forcer (it holds the GDB stub), then saves RAM to
`.emu\census\<Name>.bin` and the check to `<Name>.txt`. `ram_census.py
analyze` lists zero/unchanged runs over the saved dumps. For the span written
per range, compare each dump with `ram_census.pattern()`.
- **Put screenshots in the key sequence** (every 10 presses) and look at
  them: the first date run ended in a meeting on 5/9 because a DuckStation
  pop-up at start-up swallowed the first presses, so it said nothing about
  the date. The re-run with checkpoints showed the whole date.
- The festival and trip forcers only write their record when the week starts,
  so they need the first `C` (`census_run.ps1` gives them `--timeout 600`).
- A canary write of non-zero bytes into memory the game expects to be zero
  could change its behaviour; in these runs nothing visible changed.
- For a real boot, start the CUE without a state, wait ~20 s, run `canary`,
  then drive. `until:title` often times out after the movie: press `Return`
  twice, and expect the title to fall back into the attract loop after ~10 s
  idle.

### Dead-code check (2026-11-28)

```powershell
powershell.exe -File tools\emu\deadcode_run.ps1 -Name festival -Tool "tools/emu/force_festival.py --only 0 --club 0" -Presses 45 -Seconds 300
```

Runs the forcer until it detaches, then `watch_exec.py` on the candidate
functions (default: the seven of game-internals §6f) while pressing `C`.
"done: 0 hit(s)" in `.emu\census\dead_<Name>.txt` means none ran. Waits are
long (4.5 s a press) because breakpoints slow the game.

### Long strings (2026-11-28)

```powershell
python tools/emu/force_date.py 0 12 4 30 --timeout 60
python tools/emu/long_line.py 8 --skip 2      # detached, then drive the date
```

`long_line.py` breaks on the speak function `0x8007EF48` and replaces the
(K+1)-th distinct script string with an N-line test string written to
`0x800F8000` (top of primitive pool A, unused in the census). Speak is
called every frame while a string shows, so the tool counts distinct
strings and swaps every call of the target one. Breaking on the renderer
`0x80081190` instead doesn't work for script strings: speak hands it a stack
copy. Take a screenshot every 1.5–2.5 s to see the scrolling. Results are in
game-internals §6e.

### Reflowed English strings (2026-11-28)

To test strings whose line count differs from the Japanese (AGENTS.md rule
10, `tokipatch/timing.py`) without touching `translation/`: copy the whole
folder (the image patches need `graphics/` next to the JSON) to a scratch
folder, edit the strings there, and build every file with `-t` into the
save state's own build folder:

```bash
cp -r translation "$SCRATCH/trans_test"     # edit the copies
args=(); for f in "$SCRATCH"/trans_test/*.json; do args+=(-t "$f"); done
python -m tokipatch "<game>.cue" -o .emu/review_dates --force "${args[@]}"
```

Then run the scene and **rebuild the normal build into the same folder**
afterwards (check it with `cmp` against a fresh normal build). `patcher.
prepare_dialogue` prints nothing about wrapping; the `-v` log shows each
string's final text with its `\n`s.

First run: seven XMAS.BIN strings, `xmas_run.ps1 -Opts "--physique 999
--intro --girls 9,10 --met 10" -Presses 40 -Wait 4000` (visible). Ijuin's
4-line welcome written as one paragraph wrapped to 8 lines; the 2- and
3-line strings at `0x5ACC`, `0x5B28`, `0x5B70`, `0x57C`, `0x654` cut to 1–2
lines; `0x61C` wrapped to 3 with a 28-cell first line. Everything drew and
the party went on to Megumi's introduction. Only XMAS's 14 sectors differed
from the normal build. Seen on screen: a speaker's next string continues in
the same box, scrolling on from the previous one's last line, without the
label (as the guard's and Ijuin's multi-string speeches do in the normal
build).

### Free line counts in the ending (2026-12-04)

ENDING.BIN and EPILOG.BIN were kept to the Japanese lines until this test
(game-internals §6ac has what ENDING.EXN does with lines). Second emulator
(above), hidden and muted throughout. Two builds, each with its own state
made by a real boot: the normal build (`.emu/endfree`) and a scratch build
(`.emu/endfree_t`, the two files taken out of `timing.FIXED_FILES` in a
scratch script and built with `-t` for every translation file) where
- the classroom's lines had more and fewer lines than the Japanese: 0xEC4
  4 → 2, 0x700C 3 → 2, 0x7040 4 → 3, and 0x7088 as a 5-line paragraph where
  the Japanese has 2;
- at the tree, the player's 0x86C had 4 lines (Japanese 1) and 0x18A0 (to
  Ijuin) 3 (1), others fewer (0xBD0, 0x1CE4, 0x1D90: 2 → 1; Shiori's 0x80C 4 → 3);
- every shared epilogue string (the intro, "Looking back", "Anyway", the
  closing) and Shiori's and Ijuin's own were one paragraph, wrapped
  automatically.

`scene.py run ending_shiori ending_ijuin --presses 300 --shots` on each
(the tree scenes play by themselves; the catalog's `ending_ijuin` was added
for this). Compared shot by shot and trace by trace:
- **Classroom:** the 5-line string scrolled in the box like any dialogue,
  the page icon at the end of each page, as in the normal build.
- **Tree:** the 4-line string was typed at y 72–120 and all four lines
  were on screen (a run with shots every ~2 s: `wait` 100, the presses
  "Up"); the scene went on to her next line. A 5th line would be below the
  screen, so the player's strings are kept to 4 (`tests/test_ending_layout.py`).
  The girls' confessions are hidden as before.
- **Epilogue:** the column stacked by the real line counts (the trace's y
  follows each string's own lines), scrolled up and ended; the logo, the
  staff roll and ETC.EXN's album screen followed, 2 shots earlier than
  in the normal build for the shorter column. Nothing hung.
- **Found on the way:** wrapped at the dialogue's 28 cells, the epilogue's
  lines ran past the right edge of its panel (the text starts at x −72,
  the panel ends at about x +100): `epilogue.json` now has
  `"max_cells": 22`. And Ijuin's epilogue string in the **normal** build
  (594 bytes after the rewrite) drew "I'llI'llI'll…" on screen (shot 100 of
  the normal run), a renderer buffer overrun (game-internals §6ac "535
  bytes a string"); the cap is now 535 bytes, and the scratch build's
  589-byte version broke the same way.

The rewrite itself (`ending.json`, `epilogue.json` as flowing sentences,
Ijuin's string at 481 bytes, the epilogue at 22 cells) was then built
normally (`.emu/endflow`, its own boot state) and both scenes played the
same way: the classroom strings at their new counts (0xEC4 3 lines,
Japanese 4; 0x7088 1, Japanese 2) with the page icon; every tree line
drawn; Shiori's column of 22 lines and Ijuin's of 27 (slots up to 324), every line inside the
panel and Ijuin's last line whole ("…will last forever too..."); the
logo, staff roll and album screen after each. Apart from the two files,
the build differs from the one before only in the string bank (its
pointers in NAME_ENT, EVENT_AS, EVENT_HI and the EXE moved 0x70 down, with
their checksums) and the extension segment. The Ijuin forcer once timed
out on the stub before the scene began (nothing ran); the rerun was clean.
Ijuin's hidden confession passes 384 glyph slots (371 + 19, 390 + 14 in
the trace) in both builds; nothing is visible on that screen.

### Proportional text (2026-11-28)

**Offline first.** `python tools/check_renderer.py` runs the patched EXE's
own `layout_string` → `render_glyph` → expander in a MIPS interpreter over
139 strings (fixed samples, every letter, random mixes with spaces, `‥`, a
kana name, `。`, `！`) in both contexts (add_text called from the dialogue
renderer and from a menu helper) and compares every uploaded sprite with
`tokipatch/vwf.py`. `--quick` runs 29. `tests/test_vwf.py` checks the
layout's guarantees (parts inside their sprite, splits clear of the next
sprite's shadow, text inside its slots, never wider than pairs).

**On screen.** A save state holds the EXE's code in RAM, so a hook change
needs a **real boot**: build into its own folder (`-o .emu/vwf`), start it
with `-fastboot`, `wait:20000,Return,until:title:60000,C` reaches the album
screen with the test card, `C,wait:3000,C` loads album 1 (Sunday 95/4/23).
Save a state there (`F2`) and keep a copy
(`.emu/savestates_backup/vwf_sunday_0423.sav`): forcers and
`date_run.ps1 -State ... -Build vwf` work from it. Seen in the first runs
(visible emulator):
- monospaced, unchanged: Options list and its sub-screens, the album panel,
  the save screen's file list and "OK to overwrite?" with the ○/× icons
  (cancelled with ×), the phone book, Yoshio's two menus and the girl list,
  Shiori's info card;
- proportional: "(What'll I do this week?)" / "(What should I do
  today?)"; a forced Theme Park date (`date_run.ps1 -Place 12`) from meeting
  to going home, with scrolling, both choice boxes (the closing 』 follows
  each option), thoughts and "ま君?" from `{P}`; the weeks after it with
  natural events (Mio, Yuina, a walk home with Shiori, the sports-day prompt
  and event menus); a phone call's dialogue (the second renderer).
- the prologue: from the state above, `force_state.py 0x14`, `C` to start
  the week; then one kana per field (`Right:130,C`, `Down:540` lands on
  Kanji, `Down:200` more on Done), birthdays by `C`, the summaries' Yes
  (`Right:880` for the player's, `Left:960,C,C,C,Right:650` for Shiori's);
  then `C,wait:4300` per box. Every box drew proportionally, Rei's entrance
  played (the box clears for his animation, then his speech continues), and
  the weeks after it went on. The player's answers about Shiori are built
  from her values plus `NAME_ENT.EXN` 0x1A92C/0x1A930/0x1A938 (月 / 日。/
  型。), now "/", "." and "." in `prologue.json`: "2 /11." and "B.".
  `.emu/savestates_backup/vwf_prologue_start.sav` is at Shiori's "Is this
  OK?" with Yes highlighted (one `C` starts the prologue). Voiced lines
  advance by themselves, so to catch a short box press slowly and shoot
  every 450 ms.
- the ending: `xmas_run.ps1 -Tool "tools/emu/force_ending.py 0" -Presses 90
  -Wait 1500 -Keys Up -KeyList "C;C;C;C;C;C"` from the vwf state; and
  career counselling: `xmas_run.ps1 -Tool "tools/emu/force_event.py 0 0
  --type 0x43" -Presses 30`.
The first build moved a glyph that crossed a sprite's edge to the next
sprite; the gaps showed ("Wh at'll"), which led to the split (game-internals
§6f). With the split no gaps or shadow notches showed in close-ups.

**Dead-code check of `0x80054C74`** before the hook used it (Phase 1 build,
where it's still original; `watch_exec.py 1500 0x80054C74` started after
launch, with the forcer stopped first when one is used): album screen, album
load, the main loop and a week, the save screen up to the file list, the
phone (Saturday: `Down` × 7 from the first icon reaches it) with Yoshio's
ratings; name entry from the Sunday state with `force_state.py 0x14` (one
kana per field: `Right:130,C`, then about `Down:740,Left:230` to Done under
the breakpoint, which slows the hand), both summaries and the whole
prologue; the title Options page and every sub-screen. 0 hits; a hit prints
at once. Title tip: a second `Return` while the movie fades can start the
game; one `Return` then `until:title` is enough.

### Extension segment (2026-11-28)

The segment (game-internals §10) is loaded by the EXE, so like the hook it
needs a **real boot**; a save state made on an older build has neither.
`python tools/emu/segment_check.py` (emulator running) prints the segment's
magic, size and whether its sum matches, plus the loader and main states;
`--damage` flips a payload bit to test the repair. Offline,
`tools/check_renderer.py` runs the loader routine first (good, damaged,
empty segment).

Seen on a scratch build (`.emu/seg/`, visible emulator), with one
lengthened line of Yuko's staff-room talk that goes to the bank:
- fresh boot: zero at the title, loaded with the first overlay (OPTION.EXN
  via Options, or NAME_ENT.EXN via GAME START); Options list and album
  panel in English;
- the attract loop (narration, opening movie) and back: still whole;
- album 1 loaded, state saved as
  `.emu/savestates_backup/seg_sunday_0423.sav` (this build);
- `meet_run.ps1 -Girl 8 -Scene 1 -Type 0x45 -State
  .emu\savestates_backup\seg_sunday_0423.sav -Build seg`: the bank line
  shows over 6 lines and scrolls, and the scene goes on;
- `segment_check.py --damage` during that scene, then ~55 `C`: the sum
  stays bad back in the main loop (no overlay load) and is good again once
  a meeting loads SHOUGATU.EXN; Mio's meeting plays normally;
- the shooter (`force_state.py 0x90` from that state, ~65 s of play): no
  glitches, allocator bases `0x800E94A0`/`0x800EE4A0`, at most 0x2B90 bytes
  a half, segment whole.
- code-addressed strings (`.emu/seg2/`, real boot, state
  `.emu/savestates_backup/seg2_sunday_0423.sav`): from the Sunday screen
  `Up:300` puts the hand on the memory-card icon, `C` opens the save/load
  page; the lengthened prompt is the bank string. A breakpoint on the title
  function (`gdbstub` `break_at(0x8006612C)`) showed `a0` = the bank
  address. `X`,`X` back to the week.
- restored lines (`.emu/restore/`, real boot, state
  `.emu/savestates_backup/restore_sunday_0423.sav`, visible): Yuko's staff
  room (`meet_run.ps1 -Girl 8 -Scene 1 -Type 0x45`, eight restored lines,
  `0x25C` from the bank); the sports day (`meet_run.ps1 -Girl 0 -Type 0x20`:
  its prompt from the bank, "Pick another event" in the menu); the festival
  tours (`xmas_run.ps1 -Tool "tools/emu/force_festival.py --only 2 --club
  11"`, Yuina; `force_state.py 0x71` played Shiori's: "Wanna look around
  together?", "Guess I'll go alone."); the whole prologue
  (`force_state.py 0x15` from the Sunday state starts it directly, no name
  entry; the main screen's icons stay drawn), with Rei's entrance and the
  bank string "They say if a girl..."; Ijuin's epilogue (`force_ending.py
  12`, its 33-line bank string scrolling). For a BUNKA bank string, a scratch
  build with one HI_S6I line lengthened went into the same folder: the line
  showed the *old* bank's text at that address, because the save state's
  segment (from the first build) still had a good sum. **A save state and
  the disc must come from the same build** (the hook code in RAM already
  required that); a memory-card save is unaffected.
- reordered sentences (`.emu/grammar/`, real boot, states
  `grammar_sunday_0423.sav` and `grammar_sat0429.sav`): from the Sunday
  state one `C` runs the week and stops on the 4/29 holiday (more presses
  run on into later weeks); there `Down:300` ×8 (waits of 900 ms) reaches
  the phone, `C`, `Down` for Shiori, `C` through the greeting and the day
  picker; in the place book the hand starts on "Prev. Page": `Down:300`
  puts it on Theme Park; then `C` per box. The invitation and the
  confirmation read in English order; the call ends normally.
The first segment had no file trailer: the read never finished (the CD task
re-reads data that doesn't end in `12 10`, game-internals §4) and Options
stayed white. The ring at `0x80125130` showed the read stuck at the tail.

### Growing a file (2026-11-29)

A grow (game-internals §12) changes where the game reads a file from, so
each overlay that loads it needs a scene played. Recipe used for
`EVENT_AS.BIN` (4 → 5 sectors):
1. `python tools/lba_map.py SERIFU/EVENT_AS.BIN`: the read calls (DATE,
   GEKO, SHOUGATU, SHUGAKU), nothing else.
2. A scratch translation `{"grow": [{"file": "CDROM/SERIFU/EVENT_AS.BIN",
   "sectors": 5}]}`, built with every `translation/*.json` (`-t` each) into
   `.emu/grow1/`. The log shows the move, every rewritten load, and which
   strings went into the new sector (offsets from 0x1FFC on).
3. A real boot of that build, the 4/23 card save, `F2` on the Sunday screen:
   `.emu/savestates_backup/grow1_sunday_0423.sav`.
4. `scene.py run yuko_staffroom` and `scene.py run yuko_library` (the
   latter added to the catalog for this) with `--state` that state and
   `--build grow1`: both scenes complete with every line in English.
5. The library scene again with `trace_reads.py` attached once the forcer
   has let go: `lba=37898 sectors=5 buf=80198000`, then `DATE_AS.BIN`
   reloaded after the event.
6. `python -m tokipatch.bundle` on the same translation set, then
   `tokipatch-cli.exe --bundle` that file: the output equals the Python
   build byte for byte.

## Text trace: what was drawn, and coverage (2026-11-29)

Screenshots miss boxes that scroll away and can't say which translated
strings a run showed. The tracer records every string the game draws:

```powershell
powershell.exe -File tools\emu\trace_run.ps1 -Name yuina_g1 -Seconds 170 `
    -Run "xmas_run.ps1 -Tool 'tools/emu/force_event.py 2 1' -Presses 30"
python tools/text_coverage.py                       # every .emu/trace/*.jsonl
python tools/text_coverage.py --unseen yuina_events.json
```

- `tools/emu/text_trace.py SECONDS` breaks on `add_text` (0x8004E788),
  which screens call once per string or display line when it appears (9
  calls in 25 s of a played week; a still screen calls it never), and
  writes one JSON line per call: x, y, attribute, caller, glyph slots
  already used (0x800B3F62) and the bytes. It only reads RAM.
- `trace_run.ps1` starts any run script in the background and attaches
  the tracer once no forcer is running. DuckStation's stub **accepts a
  second client and then mixes up both conversations** (the first date run
  got garbled replies), so the tracer must not overlap a forcer; forcers
  detach as soon as their scene starts, so its text is still traced.
- `tools/text_coverage.py` matches the traces against the translation as
  the patcher encodes it (dialogue wrapped and split into display lines,
  the game's brackets stripped, name codes matching any name). A string
  counts when **all** its lines were drawn, and a line common to several
  files ("Yeah.") counts only for a file that also had an unambiguous line
  in that trace. It reports strings seen per file, Japanese text drawn that
  matches nothing (untranslated screens; short kana-only lines are taken
  for the player's name), text drawn off screen, and warnings: a dialogue
  line over the box width (px), a monospaced string past the screen's
  right edge, a screen past its 384 glyph slots (three 128-slot VRAM
  columns, game-internals §6a; 128 is **not** a limit). Text that is
  laid out but hidden (an entry whose visible byte stays 0, like the
  ending's confessions) still counts as drawn.
- First runs (`.emu/grammar/` build): Yuina's walking-home scenes 1 and 7
  (`force_event.py 2 1`/`2 7`) showed 27 of her 97 event strings, including
  the restored `0x26C` and `0x1950`; the weekday/holiday prompts; a
  meeting. The menu titles 平日コマンド画面/休日コマンド画面 are drawn at
  (−206, −152), off screen, in the default menu mode (they're the
  untranslated 0x8006612C titles). `date_run.ps1 -Extra "--event 15"`
  from the grammar state forced the event but the run fell back into
  ordinary weeks; not followed up.

### Scene runner (2026-11-29)

One entry point for the forcers and their run scripts:

```powershell
python tools/emu/scene.py list
python tools/emu/scene.py run yuko_staffroom christmas [--shots] [--hidden]
python tools/emu/scene.py run --all          # the baseline, about 1.5 h
python tools/emu/scene.py report             # coverage of every scene trace
```

**Use a state made on the same build.** A DuckStation save state reopens
the disc it was saved with, whatever `--build` says: a batch-4 run with the
batch-3 state played the batch-3 disc and drew the old text (2026-11-30).
After any change to the translation, boot the new build once and save its
own Sunday state (`F2`, as in "Names as in Japanese" step 2), then pass it
with `--state`.

`tools/emu/scenes.json` names each scene: the forcer and its arguments,
the keys that start it (default: the first weekly command), the presses
that follow (key, wait, a per-press key list) and the translation files it
is for. `run` loads the Sunday 4/23 state of the build (`--state`,
`--build`; default the `grammar` build's state), starts the forcer, presses
the keys, traces the scene once the forcer has let go
(`.emu/trace/scene_NAME.jsonl`) and prints the scene's coverage, marking a
file it is for that showed nothing. A scene whose forcer never fires
before the presses end is reported as such. The old `*_run.ps1` scripts
still work and remain the way to take screenshot sheets of one scene;
add a scene to the catalog rather than a new script.

**Baseline (2026-11-29, `.emu/grammar/` build, visible emulator, all 24
scenes, about 80 minutes).** Every forcer fired; 2,135 strings drawn;
1,431 translated strings seen in 34 files (`scene.py report` lists them,
with distinct texts beside strings, since many strings share their
English). No untranslated Japanese on screen apart from the off-screen menu
titles, and no line over its box or past the screen edge. Findings:
- The report first warned of screens past 128 glyph slots (the ending's
  confessions, and an epilogue line starting at slot 122). **That limit
  was wrong**: `render_glyph` has three 128-slot columns (§6a). Checked
  on screen the same day (`scene.py run ending_shiori --shots`): Shiori's
  whole epilogue scrolls past complete, "paths, so we may" included, and
  its last line was laid out at slot 226. The check now warns past 384.
- **Why the confessions show no text:** a probe at the tree (break on
  `add_text` with attribute 1, then dump the entry list 0x800B3DC0 every
  0.7 s) showed Shiori's lines added, typed (0x800B3F68 climbing) and
  scrolled, with every entry's visible byte (byte 7) at 0, so the drawer
  skips them. The player's entries in the same scene have 1
  (game-internals §6ac).
- The ending scene needs 160 presses to reach the epilogue (90 didn't).

**Forcers that ride (2026-12-02).** The GDB stub takes one client. A
forcer whose rules act on every hit (`force_walk.py --rank`,
`force_trip.py --girl/--mood/--dest`) never lets go of it, so the tracer
never got in (no trace of `walk_nozomi` or `trip_okinawa`, on either
side). A scene marked `"rides": true` now has the forcer trace the text
itself: the runner passes `TOKI_TRACE_OUT` (the trace file) and
`TOKI_TRACE_STOP` (a file it touches when the presses are over), and the
forcer's loop (`text_trace.ride`) adds add_text's breakpoint to its own,
logs each string as the tracer would, and applies its rules at its own
stops. `break_set.run` (behind `force_walk.py`) and `force_trip.py` ride.

**Comparing two traces:** `python tools/emu/compare_traces.py [NAME ...]
[--diff]` lines up a DuckStation trace with the native port's
(`.emu/trace/native/`) by their raw bytes and prints how many of
DuckStation's strings the other drew in the same order, and how many of
those were drawn at another x/y or attribute. `--diff` decodes the
strings missing and what came in their place (docs/native-port.md "P6:
the whole catalog compared").

### Long dash (2026-11-29)

The long dash `—` (pairfont `STAND_INS`, game-internals §6f) only changes
font bytes in the extension segment, so a save state made from another
build can't show it: the segment in RAM passes its check and isn't
reloaded, and the RAM EXE's font address depends on that build's bank.
Recipe used:
1. A scratch tree (the working `tokipatch/` and a copy of `translation/`)
   with two of Yuko's staff-room lines in `yuko_events.json` rewritten
   with dashes (`0x1BC` "I was—like—\na teeny bit late—", `0x214` "No
   way—not really.\nThree—four times a week?"), built into `.emu/dash/`.
2. A fresh boot of `.emu/dash/` (visible), the 95/4/23 card save loaded
   (`wait:22000,Return,until:title:60000,C,wait:16000,C,wait:3000,C,wait:20000`),
   `F2` on the Sunday screen, copied to
   `.emu/savestates_backup/dash_sunday_0423.sav` (the quick-save slot
   restored afterwards).
3. `python tools/emu/scene.py run yuko_staffroom --state
   .emu/savestates_backup/dash_sunday_0423.sav --build dash --shots`.

The trace shows the four dashed lines drawn (`text_coverage.readable`
prints the byte 0xE0 as `—`); in the screenshots each dash is a clean 5 px
rule on the hyphen's row with the usual 1 px spacing and shadow, at the
end of a line and between words, and the scene ends and the week goes on.
At normal size it reads as a long hyphen: 5 px is the whole letter cell,
2 px more than `-`. A longer or gapless dash would need the hook's advance
rule changed (`vwf.layout` and its MIPS). Not seen on screen: the dash in
monospaced pairs (menus; `tools/check_renderer.py` covers both contexts).

### Names as in Japanese (2026-11-29)

Labels became bare family names, `{G}` the family name + "-san" (moved to
`0x800FCCA0`) and `{P}` the name + "-kun"/"-san" (game-internals §6e,
§10, "Name suffixes"). The EXE changed (the buffer move, `label_c`, the
hook's dialogue range), so a fresh state was made:
1. `python -m tokipatch <cue> -o .emu/names --force`.
2. A real boot (visible): `-fastboot`, then
   `wait:22000,Return,until:title:60000,C,wait:16000,C,wait:3000,C,wait:20000`,
   `F2` on the Sunday screen: `.emu/savestates_backup/names_sunday_0423.sav`.
   From it one `C` and 40 s reach the 4/29 holiday: `F2`,
   `names_sat0429.sav` (the quick-save slot restored afterwards).
3. Scenes (`--state` the Sunday state, `--build names --shots`), traced:
   - `walk_shiori`: label "Fujisaki" at x −136, ending left of 「;
     "Oh, ま-kun."; `{G}` "Shiori".
   - `invite_nozomi` (new): label "Kiyokawa"; the player's
     "Kiyokawa-san. / What's up?" (`{G}` from the moved buffer).
   - `meet_yumi`: `{P}` "ま-san!" (SHOUGATU's `%s-san`); label "Saotome".
   - `miharu_1`, `miharu_2`, `miharu_4` (new): "???", "Girl", then
     "Tatebayashi" at x −152, which starts over the box's left frame (63 px
     where the Japanese label had 28; accepted for now); Mio's meeting
     after them with "Kisaragi". The GDB stub showed `0x800CA188` =
     "Tatebayashi" and `0x800FCCA0` = "Tatebayashi-san" after GEKO's
     strcpy; no line drawing Miharu's `{G}` was reached.
   - The school trip (`xmas_run.ps1 -Tool "tools/emu/force_trip.py --week 7
     --year 2" -Opts "--met 2 --girl 2 --mood 0"`, as `u1`; it went to
     Kyoto this time): label "Himoo", "Oh, ま-kun.", SHUGAKU's own builder
     call into the moved buffer: "I'll be with Himoo-san", then the deer
     battle (no partner line reached).
   - `festival_pc` (new, `force_festival.py --only 0 --club 3`): the PC
     fortune read "FujisakiShiori" until both given names moved to x −0x40;
     re-run: "Fujisaki Shiori Blood O".
   - `prologue`: `label_c` labels Yoshio, Ijuin, Fujisaki, Girl,
     proportional; Rei's entrance played.
4. The phone from `names_sat0429.sav` (`Down:300` ×8 at 900 ms, `C`):
   Shiori's call first showed "Fujisak「i": `label_c` drew the 8-letter
   label monospaced at −0x80. After the `label_c` rewrite and the hook
   range change (a new boot and states): "Fujisaki 「Hello, Fujisaki
   here." Yoshio (`C` on the first entry, `C` ×4, `Up`, `C` ×4, `Up`, `C`):
   his proportional label, the girl list (Fujisaki, Ijuin), "Fujisaki,
   Fujisaki...hmm."
Not seen: RPG_BAT's "covered" message and partner name, the grid at
`0x80051C74`, the screen `0x800602C4` draws, Yumi-chan as `{G}`,
Miharu's `{G}` on screen, TEL's Miharu label (2 sites).

### Right-aligned speaker labels (2026-12-06)

The user saw "Fujisaki" start over the dialogue box's left frame (walking
home). speak's label sites now call `label_x` (`tokipatch/labels.py`,
game-internals §6e "The label's x"). The EXE changed, so a fresh state:
1. `python -m tokipatch <cue> -o .emu/labels --force`; against the same
   build without the change only sectors 31, 45, 46, 64 (the hook's three
   regions, the variables moved), 150-153 (speak) and 298350 (segment)
   differ.
2. A real boot, hidden and muted (`-fastboot`, the "Names as in Japanese"
   key sequence), `F2` on the Sunday screen:
   `.emu/savestates_backup/labels_sunday_0423.sav` (the quick-save slot
   restored afterwards). The player's own label ま is unchanged.
3. `scene.py run walk_shiori walk_nozomi miharu_4 group_date --state` that
   state `--build labels --hidden --mute --shots`: the traced x match
   `labels.label_x` exactly: Fujisaki −126 (two sites), Kiyokawa −130,
   Kisaragi −127, Tatebayashi −148, and the literal paths of the group date,
   Fujisaki −126 (`0x80080864`) and Yoshio −118 (`0x80080B38`).
   Screenshots: "Fujisaki 「Oh, ま-kun." and "Kiyokawa 「Oh, ま-kun." both
   inside the green, a few px before 「. Every scene played to its end.
   **Not seen:** "Tatebayashi" still starts on the frame (63 px, no room);
   the player's name in SHUGAKU's label (ま, x −98 by `label_x`, checked in
   the interpreter only).

### Pilot of the natural-English rewrite (2026-11-29)

The first rewritten scenes (style-guide.md): in `shiori_dates.json`
DATE_FU sections 3 (Zoo), 22–24, 26; in `yuko_dates.json` DATE_AS 5
(Arcade), 22, 23; in `mira_dates.json` DATE_KG 3 (Zoo), 22, 23; FU_S6W
parts 0–28 in `festival_shiori.json`; XMAS section 11 in `christmas.json`;
three prologue lines. Stock player lines were changed in every identical
copy of the same file. `draft.py --check`: 0 problems in each; the build
packs every file without new bank strings (the prologue's one bank string
grew by 2 bytes, so states of earlier builds hold a shifted bank: a fresh
state was made). State: `.emu/savestates_backup/pilot_sunday_0423.sav` (a
real boot of `.emu/pilot/`, visible, as in "Names as in Japanese" step 2).
`scene.py run date_themepark date_yuko_arcade date_mira_zoo christmas
festival_shiori prologue --build pilot --shots` (two new catalog scenes:
`date_yuko_arcade`, `date_mira_zoo`): every forcer fired and every scene
played to its end. Seen: Shiori's and Yuko's meeting and end-of-date lines,
"Okay, let's head home, ま-kun."; Mira's whole meeting with the late
arrival, the zoo's monkey remark wrapped to 3 lines, its choice (with
"Kagami-san" from `{G}`) and reply, her verdict; the Christmas guard's
lines and the turned-away evening at home; the prologue's three changed
lines with Rei's entrance. Wrapped lines stay inside the box and clear of
the page icon. **Not reached in this run:** the Zoo for Shiori, Yuko's
Arcade conversation (her plushie version played), Ijuin's welcome and the
cocktail-glass exchange (the forced player was turned away at the door),
Shiori's Literature tour (the forced festival played her own exhibit, FU_S6).

**Batch 2, the core loop (2026-11-29).** `walk_home`, `invitations`,
`club_welcome`, `meetings`, the rest of `shiori_dates`, `shiori_events`,
`date_shared`, `phone_calls`, and the dialogue of `main_events` and
`main_screen` rewritten, each read against the Japanese by a second
reader (6 fixes). `draft.py --check` 0 problems on all; no new bank
strings; against the pilot build only GEKO, DATE_FU, TEL, G_APPEAR,
G_INVITE, EVENT_FU, NYUBU, SERIFU.BIN and 3 EXE sectors changed. The EXE
changed, so new states: `b2_sunday_0423.sav` and `b2_sat0429.sav` (real
boot of `.emu/b2/`, visible; Saturday = one `C` and 40 s). Seen:
- the phone from the Saturday state (`Down` ×8, `C`, `Down`, `C`, then
  `C`s, `Down`,`C` at the place book): "Hello, Fujisaki residence." / "Um...
  This is まま." (the player's own line has no suffix) / "Oh, ま-kun?!
  What's the occasion?", the assembled "How about / Theme Park / on
  4／30?", her refusal (a 4-line string: its first line and 「 scroll
  away, as before), "Click.", the closing thought;
- `scene.py run ... --build b2 --state .emu/savestates_backup/b2_sunday_0423.sav`:
  `walk_shiori` (her refusal), `invite_shiori` (through the meeting place
  "the zoo gate" and the date's start), `invite_nozomi`, `meet_yuko` and
  Mio's meeting, `meet_yumi`, `welcome_mio`, `date_themepark`; every line
  inside its box. `walk_nozomi`'s forcer didn't fire on this state in two runs (it did on the names build's state; not investigated).
Not seen: Shiori's special events, the shared date blurbs, the rumor
thoughts of `main_events`.

**Batch 3, the other girls (2026-11-30).** Every `<girl>_dates`,
`<girl>_events` and `festival_<girl>` of Yuko, Mio, Yuina, Ayako, Mira,
Yukari, Nozomi, Saki, Megumi and Yumi, all of `festival_shiori` and
`other_events` rewritten; each girl's files read against the Japanese by a
second reader (about 50 fixes, no systematic drift); a consistency pass
(the player's "she ran off" thought, the sketching student's line).
`draft.py --check` 0 problems on every translation file; the string bank
went down from 17 to 14 strings (1,208 bytes; HI_S6I now packs alone);
against the batch-2 build only the rewritten files' sectors, DATE_FU, the
segment and the files that point into it (NAME_ENT, TAI_TX, 2 EXE sectors:
the segment's sector count) changed. New state `b3_sunday_0423.sav` (real
boot of `.emu/b3/`, visible). `scene.py run ... --build b3 --shots`, every
forcer fired: dates with Yuko (Arcade), Mira (Zoo), Ayako (Art Museum),
Yukari (Planetarium), Megumi (Kirameki Park), each through the meeting, a
choice, her reply, the impression, the goodbye and "let's head home";
Yuko's staff room (the `{>Tchr}` label), Yuina's GEKO scene 1, Miharu's
scene 1, Yuko's and Shiori's festival tours, the PC fortune. Every line
inside its box, no Japanese drawn (the player's kana name aside). New
catalog scenes: `date_ayako_museum`, `date_yukari_planetarium`,
`date_megumi_park`, `festival_yuko`.

**Batches 4 and 5, seasonal scenes, ending and the rest (2026-11-30).**
Batch 4: `new_year`, `training_camp` (both blocks), `school_trip`,
`girl_birthdays`, `birthday`, the rest of `christmas`, `valentine`,
`white_day`, `encouragement`, `sickbed`, `group_dates`. Batch 5: `ending`,
`epilogue` (line counts kept: both stay in `timing.FIXED_FILES`), the
eight `contest_*`, `festival_player`, `practice_matches`, the three
`sports_day*`, `folk_dance`, `karaoke`, `thugs`; `group_date_words`'s
ride name now "Frightmare" as on the date banner. Every file read
against the Japanese by a second reader (about 40 fixes); the folk dance's
and practice matches' speakers confirmed from the code (game-internals,
after "Practice matches"). `draft.py --check` 0 problems everywhere; the
string bank went down to 12 strings (1,129 bytes; TAI_TX now packs
alone). A first scene run reused the batch-3 state and so played the
batch-3 disc ("Use a state made on the same build" above); re-run on a
fresh state of the batch 4+5 build (`b5_sunday_0423.sav`, real boot of
`.emu/b5/`, visible): `new_year`, `christmas`, `valentine`, `white_day`,
`birthday_player`, `birthday_shiori`, `sickbed`, `encouragement`,
`group_date`, `camp_yuina` and `camp_shiori` (new), `sports_day`,
`festival_pc`, `ending_shiori` (the classroom, the letter, Shiori's
confession and her epilogue): every forcer fired and drew the new text,
every line inside its box. The epilogue's "Still, I'm not worried." (about
meeting less) collided with the next string's "I worry a little" (about
her popularity) when joined; it now reads "Still, that doesn't worry
me." `trip_okinawa` (new): its forcer didn't fire on this state; the
school trip is checked only statically in this batch.

**Batch 6, in-place strings and the stage shows (2026-11-30).**
`stage_shows`, `help_qa`, `etc_words`, `room_hints`, `opening_words`,
`trip_battles`, `info_card`, `town_news`, `album`, `system_settings`,
`options`: only stiff or wrong strings changed, each within its slot (no
bank use); a second reader fixed meaning and layout (stage lines over 28
letters run off the screen: `prefixed_lines.py` now refuses them,
game-internals "Stage shows"; the "unformatted card" prompts share one
row, confirmed from the code, and two old album copies were fixed the
same way). Fresh state `b6_sunday_0423.sav` (real boot of `.emu/b6/`,
visible); `scene.py run career stage_kintaro stage_romeo ending_shiori`:
career counselling ("With your grades, work hard, or no college will take
you!"), Kintaro Samurai and Romeo and Julietta with the new script inside
the screen (the coverage report shows 0 for `stage_shows.json` because
it can't attribute `bytes` patches), the epilogue's "Still, that doesn't
worry me." New catalog scenes: `stage_kintaro`, `stage_romeo`. Not seen:
Yoshio's info card (the phone sequence of "Names as in Japanese" landed
on another menu item from this state), the help screen, the RPG battle,
the Town News.

**The four screens left by the rewrite (2026-12-04).** Build `.emu/rv4/`
(the current translation), a hidden, muted `-fastboot` boot with the
"Names as in Japanese" key sequence, `F2` on the Sunday screen
(`rv4_sunday_0423.sav`), one `C` and 40 s, `F2` again
(`rv4_sat0429.sav`); the quick-save slot restored afterwards. Every run
hidden and muted.
- **Yoshio's info card** from the Saturday state, one press at a time
  with a screenshot after each (the fixed sequence had landed on another
  menu item): `Down` ×8 at 900 ms, `C` (phone book, cursor on Yoshio), `C`
  ×6 through the ringing and greeting to his menu (the cursor starts on
  "Ask about date spots"), `Up`, `C`, `C` ×3 (to the Girls' Ratings page),
  `C` ×2 (the thought, the girl list), `C` on Fujisaki, `C` ×4 to the card.
  Sign "Aquar.", blood type, B W H, club "Lit." and both memo lines inside
  the card; the call ends and the next day comes. The game's hand stays
  over the first letters of the lines after the girl list: the unpatched
  game, driven the same way from `shiori_0423_unpatched.sav`, leaves it in
  the same place.
- **The help screen** (scene `help`, new: `force_state.py 0x3a`; in it
  `C` opens an item and closes an answer once typed, `X` leaves a list):
  the Icon Mode answer read "Free mode, where you can put icons an /
  ywhere. Enjoy whatever l / ayout you like.": every line after the
  answer's empty line drew its letters 8 glyph slots late. A RAM dump
  showed a hidden stale entry ("『Menu Mode 2』", 8 glyphs) where the empty
  line's entry should be: `add_text` doesn't write an entry for an empty
  string (game-internals §6a). The 16 empty lines of `help_qa.json` are
  now `"  "` (the font's blank); only OLH.EXN's sectors changed. Re-run:
  the menu, every topic's list and every answer that can be picked (40)
  inside the page, and "Back to Game" back to the week. Not reached: the
  TwinBee and Stardust Symphony answers (the cursor skips them, likely
  until those sub-games are unlocked).
- **The RPG battle** (scene `battle_habu`, new: `trip_okinawa`'s trip
  with `u1`'s key list, "leave this to me"): the habu battle traced and
  seen in English: Habu Lord, the Fight/Guard menu, hits and damage
  dealt/taken with the game's digits, Tail Punch, Astral Fang, healing,
  "It's over! I'm done for!", the Mongoose's rescue and Steelcutter,
  "Battle won!!", EXP, money, loot, then Yuina's after-fight lines; no
  width or off-screen warnings. Not seen: the other battles.
- **The Town News**: the first issue opens from the Saturday state with
  the Info command (`Down` ×10 at 900 ms, `C`): "This section covers / the
  newest spots.", Movie "Closed", Concert "KNM Symphony", the event box,
  the News banner and the 5-line thought (its first lines scroll away, as
  in Japanese); `C` returns to the week. The intro starts at the screen's
  left edge in the unpatched issue too. Not seen: later issues (they come
  in later months).

**The rewrite as a whole** (`style_lint.py --all --summary`, 31,310
dialogue strings), before (2026-11-29) → after (2026-11-30): `...` 20.8% →
15.9%, stutters 5.4% → 3.9%, "huh" 3.7% → 0.7%, stock phrases 5.2% →
0.3%, copied Japanese line breaks 75.2% → 0.5%, name code at a line end
7.5% → 0%, missing honorifics 0.6% → 0%. The remaining ellipses and
stutters are mostly where the Japanese trails off or stammers (Megumi,
Mio, confessions, cold-mood pauses).

## Finding graphics (VRAM dumps)

1. In `.emu/duckstation/settings.ini` set `[Debug] DumpCPUToVRAMCopies = true`.
2. Boot and get to the screen. Every CPU→VRAM upload is saved as
   `.emu/duckstation/cpu_to_vram_copy_<n>.png`. Movies produce thousands of
   these, so stop soon after the screen appears.
3. Group by size: 24×240 are movie slices, 64×128 are 16 KiB pixel blocks,
   256×1 are 256-colour CLUTs, 16×1 are 16-colour CLUTs. The blocks and CLUTs
   that arrive together belong to the file just loaded (`trace_reads.py`).
4. Render the file's bytes as 8bpp with 128-byte rows (or 4bpp, 256 px) to find
   the art. 4bpp rendering of 8bpp data shows vertical striping.
5. **Matching CLUTs:** DuckStation's PNGs expand 5-bit colour to 8-bit, so
   don't compare with `c<<3`. Convert the dump back with `round(v*31/255)` and
   search the file for the 15-bit words (ignore bit 15). The CLUTs in
   `TITLE.NBN` are stored out of upload order (game-internals §7).
6. Set `DumpCPUToVRAMCopies = false` again afterwards.

## Testing on macOS (2026-12-03)

The DuckStation harness (`tools/emu/`, `scene.py`, the forcers) is
Windows-only, and so is everything above that drives the emulator. On a
Mac, these checks are available (docs/native-app.md "On macOS",
docs/native-port.md "macOS"). Build output and pictures go to a scratch
folder, never the repo. Test the Intel build with the x86_64 compiler
under Rosetta (`arch -x86_64 ~/bin/jai/bin/jai-macos …`); it runs
Apple's GPU, not an Intel or AMD one.

- **The patcher:** `tokipatch-cli <cue> -o DIR` must write output
  byte-identical to `python -m tokipatch` (`cmp` all three files), on both
  CPUs.
- **The Windows code:** `arch -x86_64 ~/bin/jai/bin/jai-macos
  tools/check_windows.jai` type-checks the Windows launcher, CLI, `tkn`
  and tests; 0 `Error:` lines. It doesn't replace a Windows build and run.
- **App tests:** `engine_test`, `save_test`, `pictures_test`,
  `settings_test`, `crt_test` (`app/tests/`) and
  `native/tests/recomp_test.jai`.
- **Launcher screens:** `TokimekiPatcher --screenshot FILE --screen NAME
  [--hover …]` draws a screen offscreen, as on Windows (no window shown,
  no input). Run it from the `.app`'s `Contents/MacOS/` to check the
  bundle; `open -n -W APP --args …` goes through LaunchServices.
- **The game, headless:** `tkn run <cue> --frames N --screenshot FILE`;
  the same frame from the arm64 and x86_64 builds must be byte-identical.
- **The game, in a window:** `tkn play <cue> --hidden --mute
  --screenshots DIR` (or the launcher's `--play` with the same flags and
  `--settings`/`--saves` copies). A test can't press F10 or capture the
  screen without the Screen Recording permission, so:
  - `TOKI_WINDOW_SHOT_FRAME=N` saves the window's picture at frame N;
  - `TOKI_WINDOW_SHOT_WITH=menu|notify` first opens the Esc window or
    shows a notification (the picture is taken 0.5 s later);
  - `TOKI_FRAME_STATS=1` prints frames, refreshes and sound dry-outs
    every 5 s; `TOKI_BEAM_SHOTS=1` saves the beam simulator's refreshes.
- **Input:** never send keys to the focused window. Synthesized events can
  be posted only to the app's own window (`sendEvent:` from a scratch
  build), so the live window is mostly checked by hand.
- **Install:** `TOKI_INSTALL_TEST=<folder> … --install --quiet` (and
  `--uninstall`) uses that folder for Applications and deletes instead of
  trashing.
- **The bundle:** `lipo -archs` shows only the build's own CPU;
  `codesign --verify --strict` passes on the `.app` and on a copy
  unzipped with `ditto -x -k`.
- **GDB stub:** `tkn play … --gdb PORT` takes the same packets as on
  Windows (docs/native-port.md).

## Testing on Linux (2026-12-03)

The DuckStation harness (`tools/emu/`, `scene.py`, the forcers) is
Windows-only. On Linux these checks are available (docs/native-app.md
"On Linux", docs/native-port.md "Linux"). Build output and pictures go to a
scratch folder, never the repo.

**Never draw on or type into the desktop the user is working in.** Every
live-window test runs in a private, headless display server started by
`tools/linux/session.sh start DIR [SCALE]` (and stopped with `stop DIR`).
It starts two servers, each with its runtime folder in DIR, and prints the
environment for each:
- **Wayland:** sway, headless, at a fractional scale (1.5 by default), with
  a 60 Hz output. `tools/linux/wl_drive.py` (a small Wayland client in plain
  Python) takes screenshots through wlr-screencopy and drives a virtual
  pointer and keyboard (`serve FIFO W H`, then lines like `move X Y`,
  `click 1`, `key EVDEV_CODE`, `type TEXT`). It refuses the desktop's own
  runtime folder (`/run/user/UID`).
- **X11:** Xwayland inside a headless weston. `tools/linux/x_drive.py
  :N` drives it with XTest (`find NAME`, `move`, `click`, `key KEYSYM`,
  `type`). It refuses `:0` (or the desktop's display named in
  `TOKI_DESKTOP_DISPLAY`).

Leftover servers from an earlier run hold the sockets: stop them with
`session.sh stop` (it kills only the PIDs it recorded) before starting
again. Never `pkill -f` with a pattern that's also in your own shell's
command line.

The checks:
- **The patcher:** `tokipatch-cli <cue> -o DIR` must write output
  byte-identical to `python -m tokipatch` (`cmp` all three files).
- **Windows and macOS code:** `~/jai/bin/jai-linux tools/check_os.jai -
  windows macos linux` type-checks every program and test for each
  system; 0 `Error:` lines. macOS's launcher is skipped (it needs a Mac).
  It doesn't replace a build and run there. (`jai` is often a shell alias:
  give the binary's path to `timeout` and the like.)
- **Libraries:** `readelf -d` on `tkn`, `TokimekiPatcher` and
  `tokipatch-cli` lists only `libc.so.6`.
- **App tests:** `engine_test`, `save_test`, `pictures_test`,
  `settings_test`, `crt_test` (`app/tests/`), `native/tests/recomp_test.jai`,
  `native/tests/alsa_test.jai` (sound through ALSA's `file` device, no
  speakers needed).
- **The game's window without the disc:** `native/tests/window_test.jai
  [OUT_DIR] [input|hidden]` (in a private session). It checks the real
  window, presenter, overlay, every TV, the beam simulator, frame pacing
  and fullscreen with colour bars standing in for the game. With `input`,
  it waits 20 s for a driver's events (Down, F11 twice, Esc, a click,
  pointer moves); with `hidden`, nothing may be shown or presented.
- **Launcher screens:** `TokimekiPatcher --screenshot FILE --screen NAME
  [--hover …]` draws offscreen with no display server at all (unset
  `DISPLAY` and `WAYLAND_DISPLAY`).
- **GPUs:** `TOKI_VK_DEVICE=llvmpipe` uses Mesa's CPU Vulkan;
  `TOKI_VK_DEVICE=list` lists the devices. `TOKI_VK_VALIDATE=1` turns on
  the Khronos validation layer (`vulkan-validationlayers`); a run must
  print no validation messages.
- **X11 or Wayland:** `TOKI_VIDEO=x11` forces X11 (with `DISPLAY` set);
  otherwise Wayland is used when `WAYLAND_DISPLAY` is set.
- **The game, in a window:** `tkn play <cue> --hidden --mute
  --screenshots DIR` (or the launcher's `--play`) with
  `TOKI_WINDOW_SHOT_FRAME=N`, `TOKI_WINDOW_SHOT_WITH=menu|notify`,
  `TOKI_FRAME_STATS=1` and `TOKI_BEAM_SHOTS=1`, as on the Mac. A hidden
  window is never mapped (on Wayland a present would map it), and its
  pictures are drawn offscreen.
- **File pickers:** the desktop portal runs in a private `dbus-run-session`
  over the test session's display, so no dialog opens on the user's
  desktop. `TOKI_FILE_DIALOG=portal|zenity|kdialog` picks one.
- **Install:** `TOKI_INSTALL_TEST=<folder> … --install --quiet` (and
  `--uninstall`) installs into that folder in place of `~/.local/share`
  and the desktop.

## Windows-specific gotchas
- Run `drive.ps1` with **Windows PowerShell 5.1** (`powershell.exe`). In pwsh 7,
  its `Add-Type` code doesn't compile without extra assembly references.
- `SetForegroundWindow` is blocked for background processes (foreground lock),
  and sending real keystrokes risks typing into the user's windows. That's why
  the driver uses `PostMessage`.
- `PrintWindow` returns black for DuckStation's GPU-rendered area. Use
  DuckStation's own screenshot hotkey (what `shot:` does).
- DuckStation keeps the screenshot file locked briefly after writing it. The
  driver waits 1.2 s before moving it.
- Kill only the isolated instance:
  `Get-Process | ? { $_.Path -like "*\.emu\duckstation\*" } | Stop-Process`.

## Club correction handoff (2026-10-07)

The current test image is `.emu/review_clubs/` (open its CUE), built from the
default 13 translation files; `.emu/review_clubs.log` is the build log.
It includes Literature and the revised Club Day fragments. Real boot and
loading the 95/4/23 test card succeeded, and play continued to the 4/29 holiday.
The first News issue also displayed its English introduction, Movie “Closed”,
Concert “KNM Symphony” and event announcement; later issues are unverified.
No unpatched comparison at the corrected club screens has been completed.

Final static checks passed: a full raw-track comparison found exactly the 37
sectors predicted by the patch plan, with valid regenerated EDC/ECC on each.
Every patched file retained its size, and all files that originally had valid
checksum trailers still validate. `SLPM_86.053` and `MAINROM.NBN` do not have
those trailers; earlier session claims of an EXE checksum update were mistaken.
All 12 club-table pointers resolve to their expected English strings, and the
three adjacent notice-fragment pairs fit their fixed x-coordinate gaps.
The driver passes PowerShell syntax validation. The isolated emulator was
stopped after the review.

Follow-up user verification (screenshots and play test):

1. Club List: Literature replaces 文芸 and fits the column. Its selected state
   extends slightly beyond the green selector rectangle; the user accepts this
   for now. The first screenshot shows Literature highlighted.
2. Joining Soccer: the user confirms successful joining and the second
   screenshot shows the corrected captain's notice: “Capt. Each 3rd Sunday is”
   / “Club Day, so” / “don't   miss it.”. There is no text overlap. The wide
   gap before “miss it.” is noticeable but accepted by the user for now.

Leave both cosmetic issues unchanged, as requested. Continuation after this
corrected notice was not explicitly reported; the earlier build's club flow
had already been checked for continuation. For future text tests, boot the CUE
and load a memory-card save: older emulator states retain old EXE strings and
pointer tables.

The test harness's previous card was backed up under
`.emu/memcard_backup/review_before_*` before the main-loop test card was copied
in. This run did not operate the user's DuckStation installation or cards.

## Save/Load panel and settings handoff (2026-10-07)

Candidate: `.emu/review_settings/` (open its CUE); log:
`.emu/review_settings.log`. It originally included the 13 default translation
files plus the two drafts, now at `translation/album_panel_exe.json` and
`translation/system_settings.json`: 397
in-place strings, 173 pooled dialogue entries, 4 images and 3 byte patches
from 15 JSON files. The user has now reported successful visual verification
of populated Load panels and all settings submenus (details below). Both
translations have now been promoted into normal builds at the user's request.
This candidate preserves the user-accepted club selector overhang and notice
gap. It does not translate the title Options' graphics-based choices or the
new-game album panel's graphics.

Changes from the drafts:

- Both Save/Load panel copies now use `Name: `, `Nickname: `, `Club: ` and
  `Cleared: ` before their saved values. Their destination buffers were checked
  as well as the literal byte budgets. Slot headings intentionally use a colon
  after the number: the game only appends two bytes, so `: Album` was misleading.
- All four Menu Mode confirmations now read `Menu mode:` / `<mode>` /
  `selected.` on the original three rows. Other settings translations remain
  as drafted; no coordinates, selector sizes or settings logic were changed.
- Consumer addresses, fixed copy limits, row coordinates and the two Cursor
  Speed label sets are documented in game-internals §6i. The translation guide
  now explains these patterns rather than recommending empty trailing pieces
  without first checking their layout.

Static checks completed on the candidate:

- The normal patcher planned against the original disc and built successfully;
  all 135 extra strings passed original-byte checks and in-place budgets.
- Every output file matched the planned bytes and retained its original size;
  all files with original valid checksum trailers still validate. The EXE and
  `MAINROM.NBN` do not have those trailers.
- A full raw Track 1 comparison found exactly the 37 planned changed sectors;
  every changed sector is Mode 2 Form 1 with valid regenerated EDC/ECC and an
  unchanged header/subheader. Compared with `.emu/review_clubs/`, only EXE
  sectors 247, 248 and 249 differ. The CUE and audio track are identical to
  the originals. All 1,981 incremental EXE byte differences are confined to
  the two documented literal blocks (`0x6FA08`–`0x7028F` and
  `0x70790`–`0x70853`); no code or other default translations changed.
- Slot/date appends obey their two-byte limits. The panel's maximum current
  label/value lengths stay inside their 32-byte stack buffers, including NUL.

### Follow-up user verification

The user supplied four screenshots and reported that these screens were
successfully translated, adding that **all system settings submenus were
visually verified**, although not all were photographed. Record that report
as visual evidence without treating it as an exhaustive per-string test.

1. Settings main screen: `System Settings`, Text Speed, Icon Mode, Mouse,
   Menu Mode, Cursor Speed, Voice Mode and Exit render in English. Icon Mode
   is highlighted; the help reads `Change system settings.`. Mascot is not
   visible in this screenshot, so no unlock-condition conclusion follows.
2. Text Speed submenu: `Text Spd`, Slow (highlighted), Normal, Fast and
   `Change the text display speed.` are legible, without apparent clipping.
   In particular, the padding-using `Normal` label fits.
3. Load slot 1: number/colon heading, date 95/4/9, Name/Nickname/Club/Cleared
   labels and saved values render correctly; the club is None and cleared
   count is 0. The prompt is `Choose a file to load.`. Japanese player-entered
   names remain intact; these are saved user values, not missing translations.
4. Populated slot 2: heading and date change to 2 and 95/4/16, and the club
   changes to Soccer. Labels and values remain readable with separators and
   no apparent overlap. The blank prompt in this screenshot is not evidence
   of Save mode; the screenshots explicitly establish populated Load panels.

The other settings submenus are user-reported visually verified, not individually
screenshot-verified. Individual setting-change confirmations (including the
three-row Menu Mode messages), every highlighted state, which Cursor Speed
label set appeared, and mouse-accessory/unlock-dependent paths were not
separately itemized. Do not infer their detailed coverage from the general
submenu report. The panel's Save-mode copy, empty/error/System entries,
longest club values and nonzero cleared counts also remain unverified.
An unpatched comparison and continuation after these particular screens
were not explicitly reported. No emulator instance, settings or memory cards
were operated by the agent during this documentation update; no screenshots
or game data were added to the repository.

Original test checklist (retain for remaining branch checks; the visual
coverage above has already been completed and should not be discarded):

1. Boot the candidate CUE fresh and load a **memory-card save**, not an old
   emulator save state. Old states preserve old EXE strings and pointer tables.
2. On Sunday night, open the memory-card command. Check populated and empty
   slots in **both Save and Load**, without overwriting a valued save just to
   test. Look at the slot number, date, name, nickname, club and cleared count:
   there should be visible separators, intact values, and no clipping or
   overlap. A saved club such as Literature/Basketball is a useful width test.
   The full-width digits and spaces around date slashes are expected for now.
3. Open **in-game System Settings**, not title OPTIONS. Check the item list,
   highlighted/unselected choices, help text and confirmation for Text Speed,
   Icon Mode, all four Menu Modes, all five Cursor Speeds, Voice Mode and
   available Mascot choices. In particular check `Normal` and the longest
   Menu Mode; its confirmation should have three readable rows. Note which
   Cursor Speed label set appears; both sets exist but may require different
   input/device conditions. Mouse settings need the mouse accessory and can
   remain explicitly unverified without one.
4. Restore preferred settings, exit to the game and play through the next
   transition. Do not force memory-card errors or corrupt saves to exercise
   `Bad data`; leave unseen error branches unverified. If a problem appears,
   compare the original game at the same point before blaming the patch.

The verification table in `AGENTS.md` reflects the user's results. Both JSONs
have now been moved into `translation/`, so the normal command includes them.
Unverified-path notes are retained; inaccessible mouse/error paths are not
marked as seen. The user's standing preference is to promote tested new
translation files into normal builds after testing, not leave them opt-in.

### Normal-build promotion verification

Built `.emu/default_promoted_settings/` from the original CUE with
`python -m tokipatch <original cue> -o .emu/default_promoted_settings --force`,
**without any `-t` options**. Log: `.emu/default_promoted_settings.log`.
Default discovery loaded all 15 JSON files (397 strings, 173 pooled dialogue
entries, 4 images and 3 byte patches). The two old `extra/` paths no longer
exist; their patch entries are unchanged, with only description metadata
updated alongside the moves.

SHA-256 comparisons confirmed that the CUE and both BIN tracks are identical
to `.emu/review_settings/`, the candidate the user tested. An independent
check against the original confirmed exact planned output bytes, unchanged
file sizes, valid applicable checksum trailers, exactly 37 expected changed
sectors and valid EDC/ECC on every changed sector. The original source files
were only read. No new emulator run was performed for this path-only promotion;
the user's candidate verification applies to the byte-identical output, with
the same branch-coverage limitations recorded above.

Rebuild recipe after promotion (PowerShell; no `-t` flags are needed):

```powershell
$env:PYTHONIOENCODING = 'utf-8'
python -m tokipatch '<original game.cue>' -o .emu/review_settings --force
```

### Sports day cards (2026-10-11)

- Force the sports day with `force_event.py 0 0 --type 0x20` while the first
  weekly command runs (start it in the background, then press C). After
  "Which event to enter?" the menu is Spoon relay / Borrowing race / Other
  events. "Other events" switches to 3-leg race / Ball rolling / Other
  events, **with the cursor staying on the third line**, so one Down picks
  the 3-leg race and two pick Ball rolling. The card shows about 20 s after
  the pick.
- **The Sunday state reopens `.emu/review_dates` whatever `-Build` says**
  (DuckStation takes the disc from the save state). To compare with an
  unpatched card, build without the JSON into review_dates
  (`candidate.py`), then rebuild.
- A VRAM upload trace (`watch_exec.py ... 0x8004435c --max 4000`) counts
  1280 uploads (ra 0x8004D64C) per card. A lower count means a block was
  skipped (block number 0, game-internals 7).

### The info card (2026-10-11)

From `phone_sat0429.sav`, sending the presses one at a time with a
screenshot after each worked where the fixed `fic*` sequences drifted:
`Down` ×8 at 900 ms, `C` (phone book, Yoshio), `C` ×5 through the
greeting, `Up` to "Ask girls' views", `C`, `C` ×2 (the ratings page),
`C` (the thought), `C` on Shiori in the girl list, then `C` ×4 to the card.


## Custom translation checks on Linux

Use a private `XDG_DATA_HOME` and `XDG_STATE_HOME` for the launcher and a
scratch directory under `.emu/` for all disc copies, builds, memory cards
and screenshots. The [custom translation walkthrough](custom-translations.md)
uses the same album edit checked here. None of the example changes belong
in the default translation.

- With the original SLPM-86053 disc, the Python default copy matched the
  pre-change English copy byte for byte. Regenerating the committed bundle
  changed its source revision and trailer. Its 1,398 sector entries and
  patched Track 1 CRC32 (`a923010d`) stayed identical.
- In a scratch translation folder, changed `album.json` at `0x199B4`
  in `CDROM/EXEDIR/NAME_ENT.EXN` to “No saves here yet.” The two bundles
  differed in sectors 38429 and 38473, the prompt and the file checksum.
  The Python copy, CLI with `--bundle` and launcher's `--screen run`
  with a saved selection matched (Track 1 CRC32 `3d23ed14`). Compared
  each output with the original by LBA, regenerated EDC/ECC and checked
  all 136 changed files that carried checksums.
- Checked a private Xvfb desktop with llvmpipe. Opened the Control Panel
  item, installed via the old adjacent-file offer, XDND and KDialog, tested
  both install choices, duplicates, switching with Apply and OK, Cancel,
  same-name replacement, truncated input and active removal. Restarted
  with the saved selection. Separate runs with the active file missing,
  corrupt or replaced produced the built-in game. Checked the manager
  at 96 and 144 DPI, plus the About window and Patch Game summary.
- The native build detected the changed NAME_ENT module and recompiled
  one C file. With fresh test cards and `--press 1400:start,2000:circle`,
  the edited prompt appeared at frame 2500. Continued to the next album
  question. The launcher's muted `--play` process with an explicit bundle
  and SHA-256 showed the same wording at frame 2540. An incorrect SHA-256
  stopped it before loading the game. A separate wording change in
  `DATE_FU.BIN` at `0x50` reused the previous compiled build and booted
  to the album screen. The date itself was outside this test.

DuckStation and a PlayStation BIOS were unavailable on this Linux host.
The equivalent emulator boot, unpatched comparison, Windows and macOS
runtime checks remain outstanding. Cross-target checks skip the macOS GUI.
