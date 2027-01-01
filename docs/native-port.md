# The native PC port (`native/`)

A native Windows program that runs the English game: **no emulation**.
The game's MIPS code is recompiled into C on the player's own PC; what it
asks of the PlayStation's libraries and BIOS is answered by native code
written in Jai. Direct3D 11 on Windows now; Vulkan (Linux) and Metal
(macOS) later, behind the same split as `app/`.

Status: **P0-P3 done, P4 in progress** (2026-11-30). The game plays in a
window (`tkn play`), drawn by the native Authentic renderer (pixel-exact
with DuckStation on the screens compared), with the keyboard, Xbox pads, DualShock 4, DualSense,
Switch Pro or other HID gamepads. Memory cards are `.mcd` files; a
DuckStation card imports and its save loads into the main game; a new game
goes from album creation through name entry and the English prologue into
the main game; an in-game save, quitting and loading it back work. Keys
and gamepad buttons can be remapped, the mouse plays as a PlayStation
Mouse, and the settings (TV, window, fullscreen, controls) are kept
between runs since 2026-12-02. Fast-forward, save states, frame pacing
that follows the display, and the CRT beam simulator since 2026-12-03. Not done yet: other controllers than the
DualSense tried on hardware. Music, sound effects, the XA voices and the two movies play since
2026-11-30. BS stills (the main screen's scenes, name
entry, the prologue) are decoded natively since 2026-11-30.

## Decisions (with the user, 2026-11-29/30)

- **No game code or data in the repo or in releases.** The program the
  player downloads contains none. On the player's PC it reads the
  player's own original disc, applies `app/data/english.tkp` in memory,
  recompiles the code to C and compiles that with clang.
- **Jai for everything hand-written** (runtime, native libraries,
  renderers, launcher, the recompiler itself). **Generated code is plain
  C**, because players can't get the Jai compiler (closed beta). clang
  (an existing install, or llvm-mingw downloaded once and checked by
  SHA-256) is needed only to build; the built game needs only OS DLLs.
- **Native, not emulated.** No instruction interpreter, no emulated
  GPU/SPU/CD/MDEC registers, no BIOS ROM, no simulated interrupts or cycle
  counting. The recompiled game still keeps its data in its own 2 MB
  block and its values in MIPS-named registers: that is its data layout
  (its pointers are PS1 addresses), as in every recompilation. Any game
  function can later be replaced by hand-written native code.
- **One renderer: Authentic** (CPU, pixel-exact 320×240, also the test
  reference), shown 4:3 and optionally through the CRT display. A D3D11
  high-resolution renderer (P3) and native text in a real font (P7) were
  built and then removed on 2026-11-30, the user's call: the port shows
  the original's picture ("P7: removed" below).
- **From scratch:** controllers (XInput, Raw Input HID for DualShock 4,
  DualSense, Switch Pro, generic HID), WASAPI audio, the SEQ/VAB
  sequencer, XA and STR/MDEC decoding, the download and unzip. No SDL,
  ImGui or other libraries.
- Model: `D:\aislop\gta-recomp` (a PS2 game made native the same way:
  `docs/NATIVE_PORT_ROADMAP.md`, `docs/FULLY_NATIVE.md` there).

## How it works

### Player's flow
The launcher, `TokimekiPatcher.exe` (`app/`, Jai, no game code), is both
launcher and game: its right side builds and starts the PC version
(docs/native-app.md "The launcher's two sides"). Since 2026-11-30:
1. **Disc:** the player's BIN/CUE, checked with `check_disc`
   (`app/src/patch/disc.jai`): `OK` or `ALREADY_ENGLISH`.
2. **Build tools:** a clang 18+ already installed, or a pinned llvm-mingw
   (only `clang` and `lld` unpacked). The generated C is freestanding
   (`-ffreestanding -nostdlib`, no headers, no CRT), so no Windows SDK.
3. **Build:** read the EXE and the overlays through the *virtual disc*
   (the original track with the bundle applied per sector by
   `patch_one_sector`), analyse, emit C, compile in parallel, link
   `game.dll` (`lld-link /dll /noentry /nodefaultlib`; it imports
   nothing, exports `tk_game_init`). Into
   `%LOCALAPPDATA%\TokimekiNative\build\`, incremental by input hash.
4. **Play:** the launcher starts itself again as
   `TokimekiPatcher.exe --play <disc>`, which loads `game.dll`; game data is read from the
   disc through the virtual disc while playing.

### Recompiler (`native/src/recomp/`)
- Functions found as `tools/native/survey.py` does (game-internals §13):
  recursive descent from the entry, each overlay's first word and every
  `jal`; GCC jump tables become `switch`es; data words pointing at code
  are entries. `tools/native/mipsinfo.py` is the Python reference for the
  decoder.
- One C function per guest function; `jal` is a C call, `jr ra` a return;
  delay slots and load delays resolved by the generator.
- Memory: `ram[addr & 0x1FFFFF]`; the scratchpad classified when the
  address is constant. **Hardware register addresses go to a stray-access
  handler** that logs; each one found is removed by hooking its function.
  (§13: the game never accesses hardware at a constant address; only the
  libraries do, through pointer tables.)
- COP2 (GTE) instructions call inline math in `native/c/tk_gte.h`.
- Each of the 24 loaded overlays is its own module; the overlay loader is
  hooked, so the active module is always known.
- Indirect calls look up the active module's table; a miss stops with a
  report (no fallback interpreter).
- **Hooks** (`native/data/hooks.txt`: address → native function, with the
  evidence): a call to a hooked address calls native code instead. Library
  replacement, native game layers and later mods all use it.
- The patch's own MIPS (renderer hook, `seg_check`, `strcat_hook`,
  CodeBank rewrites) is recompiled like the rest: a translation update is
  a rebuild, nothing more.
- Dev builds (`--instrument`): a check at each block start and around
  memory accesses, for the GDB stub's breakpoints and watchpoints and for
  coverage.

### Native libraries (`native/src/hle/`)
Each PsyQ library is replaced at its call boundary (§13 has where they are
and how they were identified):

| PS1 | Native |
|---|---|
| BIOS A0/B0/C0 (57 stubs) | Native functions at the vectors; the patched strcat stub stays guest code |
| libetc (VSync `0x800AD950`, callbacks, interrupts) | The game on its own thread; `VSync` hands over a frame and waits for the next 59.94 Hz tick; callbacks become calls |
| libcd and the game's CD layer (`read`, the state machine `0x800455C4`, status `0x8012512A`) | Reads from the virtual disc, finished at once; XA and CD-DA to the audio layer |
| libgpu/libgs (LoadImage `0x8009C884` …, DrawOTag, PutDrawEnv/PutDispEnv) | Ordering tables → a native draw list; a native texture store addressed as the game addresses it |
| libsnd/libspu | A native SEQ sequencer and VAB sampler |
| libpress/MDEC, STR streaming | A native STR player |
| BIOS pad (InitPad/StartPad) | Native input fills the game's pad buffers each frame |
| BIOS card files (`bu00:`), libcard | Save files in `%APPDATA%\TokimekiNative\saves\`, import/export of DuckStation `.mcd` |

### Rendering, audio, input
- The Authentic renderer draws the native draw list into the native VRAM
  as DrawOTag walks it; the presenter shows the display area.
- WASAPI by hand; controllers from scratch; window after
  `app/src/platform/window_windows.jai`.

## Phases

| Phase | Work | Done when | Status |
|---|---|---|---|
| P0 Research | Survey tools; libraries and hook points (§13); `patch_one_sector` shared | §13 written; HLE scope decided; patcher byte-identical | **Done** 2026-11-30. Per-function naming of the library APIs continues with each hook (P2 on) |
| P1 Pipeline | Recompiler, toolchain, build driver, `game.dll` loading | All modules compile and link with only the downloaded clang; headless start to the first unhooked call; build time measured | **Done** 2026-11-30 (below) |
| P2 System | BIOS, game thread, frame loop, virtual disc, CD layer, VSync | Headless boot issues the boot reads in `trace_reads.py`'s order; title loop | **Done** 2026-11-30 (below). Not yet compared read-for-read with a fresh `trace_reads.py` run |
| P3 Picture | Images, draw list, both renderers, window | Logo, title, English menu; Authentic = DuckStation at 1× | **Done** 2026-11-30 (below): title, menus, album screen and attract images in both renderers (the high-resolution one since removed, P7); Authentic pixel-exact with DuckStation on the title and album. The Konami logo is a movie and name entry's picture an MDEC still (P5) |
| P4 Input, saves | Controllers, saves | New game to main loop; save/load; `.mcd` import | **Mostly done** 2026-11-30 (below): all three checked in the window; controllers written, not yet button-checked by hand (only a DualSense); remapping, the mouse, fullscreen and saved settings done 2026-12-02 ("Saved settings, remapping, fullscreen and the mouse") |
| P5 Sound, movies | Sequencer, XA, CD-DA, STR, WASAPI | Title music, voiced prologue, opening movie | **Done** 2026-11-30 (below): music, sound effects and XA voices play (the user heard the title music); the Konami logo and the opening movie play with their sound, framed as in DuckStation. Refinements open: XA/reverb resampling filters, CD-DA not yet heard |
| P6 Whole game | GDB stub, instrumented builds, every scene and minigame | `scene.py` catalog matches DuckStation; ending; 0 stray accesses | **Done** 2026-12-02 ("P6: the whole catalog compared" below): all 49 catalog scenes run natively (hidden, muted), 0 crashes and 0 stray accesses; against DuckStation baselines of the same build every matched string is drawn at the same place and attribute but two shuffled choice options, and every string missing in order is a random pick or a press landing elsewhere; the ending, the album after the credits, the sports races, the goldfish game, TwinBee (its ranking screen fixed), a trip battle and the shooter match DuckStation on screen |
| P7 Native presentation | Native text, sprites, widescreen, HD art | Text sharp at 4K; Authentic unchanged | **Dropped** 2026-11-30 (the user's call): native text worked in the high-resolution renderer, then both were removed; the port shows only the original's picture ("P7: removed" below). Mouse and saved settings were left for P8, and done on 2026-12-02 (P4) |
| P8 Product, mods | Launcher, updates, C mod API | Clean PC from disc to play | **Launcher started** 2026-11-30: the patcher app's right side picks the disc, downloads the tools, builds (progress, cancel) and plays (docs/native-app.md "The launcher's two sides"). Updates and the mod API not started |

## P0 findings so far

All in game-internals §13. In short:
- ~7,400 functions, ~2.0 MB of code (~517,000 instructions) in the EXE
  and 24 loaded overlays; 1,206 jump tables resolved statically.
- Only the EXE's PsyQ libraries (`0x800869EC`-`0x800AF340`) touch
  hardware, all through pointer tables; the overlays never do. So the hook
  surface is the library API, not scattered register accesses.
- No BIOS-table patching, no constant kernel-memory access. The BIOS is
  used for the C library, events, pad, card files and exception hooks.
- GTE only in the EXE (libgte, libgs), used by the 3D shooter (TACO.EXN).
- `read` queues a request for the game's own CD state machine; that layer
  (not libcd) is where reads will be answered natively.
- Two computed jumps the recompiler needs a pattern for: libgs
  `0x8009B4D4` (8-byte blocks) and BUNKA_SD `0x8013A378`.

## Building and running (P1)

```
jai native/build.jai [- release]                 # native/.build/bin/tkn.exe
tkn install-tools                                # fetch and check clang + lld (once)
tkn build <game.cue> [--out DIR] [--jobs N] [--clang-dir DIR] [--O1] [--emit-only]
tkn run   <game.cue> [--out DIR]
jai native/tests/recomp_test.jai && native/tests/recomp_test.exe
```

`DIR` defaults to `%LOCALAPPDATA%\TokimekiNative\build`; for development
use `--out native/.build/game` (gitignored). The build folder holds
generated C, i.e. game code: never commit or share it. `build` downloads
the tools itself when none are found.

**Measured** (2026-11-30, this 8-thread dev box): 25 modules, 7,403
functions, 446,035 instructions emitted into 29 C files. Analysis 0.1 s,
C 0.9 s, **compile 46 s** with the downloaded clang (`-O2`, 8 jobs), link
0.4 s. `game.dll` is 12 MB, imports nothing and exports `tk_run`,
`tk_call` and the ABI checks. A rebuild with nothing changed takes about
a second (only changed C files are recompiled).

**First run** (`tkn run`): the EXE is loaded into RAM as the BIOS would
(header `gp`, `sp` from SYSTEM.CNF's STACK), `tk_run` calls the entry on a
thread with a 256 MB stack, the game's start-up code runs natively and
stops at its first service request: BIOS `A0(39) InitHeap(0x801FF800,
0x7F0)` from `0x800420F4`.

### Source layout

| Path | What |
|---|---|
| `native/c/tk_runtime.h` | The contract with the generated code: `Tk` (registers, RAM, scratchpad, active overlay), `Tk_Api` (native services), inline memory access (RAM and scratchpad inline; anything else is a service call, i.e. a stray hardware access), lwl/lwr/swl/swr, mult/div with the R3000's divide-by-zero results. Hand-written, no game code |
| `native/src/recomp/mips.jai` | R3000 decoder (Python twin: `tools/native/mipsinfo.py`) |
| `native/src/recomp/analysis.jai` | Function discovery, as `survey.py`; jump tables; BIOS stub detection |
| `native/src/recomp/emit_c.jai` | C generation: labels and gotos, delay slots, jal as a C call, `jr ra` as return, `j` to a function as a `musttail` call, switches for jump tables, BIOS stubs as `api->bios`, `jalr`/computed jumps through `tk_icall`, load-delay hazards emitted exactly |
| `native/src/recomp/recompile.jai` | Reads the EXE and the 24 loaded overlays from the virtual disc, writes `decls.h`, `game_NNN.c` (about 20,000 instructions each) and `dispatch.c` (per-module address → function switches, `tk_icall`, the exports), compiles in parallel, links |
| `native/src/toolchain/` | `toolchain.jai` (pinned llvm-mingw 20261117 members), `http_windows.jai` (WinHTTP, range requests), `inflate.jai` (DEFLATE), `sha256.jai`: all from scratch |
| `native/src/vdisc.jai` | The virtual disc and an ISO 9660 walker (with the `/CDROM` subheader quirk, game-internals §1) |
| `native/src/runtime/` | `abi.jai` (Jai mirror of `tk_runtime.h`, size-checked against the DLL), `runtime.jai` (loads `game.dll`, sets up RAM and registers, runs; P1's services report and stop) |
| `native/src/tkn.jai`, `common.jai` | The developer tool; shared imports |
| `native/src/port.jai` | **The list of native sources** (`#load`s), loaded by `common.jai` and by the launcher (`app/src/gui.jai`). Add new native files here, not to `common.jai` |
| `native/src/launch.jai` | What tkn and the launcher share to build and start the game: default folders, `game_build_state` (is `game.dll` current?), `play_built_game` (the launcher's `--play`) |
| `native/src/toolchain/process_windows.jai` | `run_tool`: clang and lld without a console window (`CREATE_NO_WINDOW`), at below-normal priority, output captured, cancellable, killed with the process (a job object). `start_detached`: the game's process, its output to a log |
| `native/shaders.jai` | **The presenter's shader list**, compiled by `native/build.jai` and `app/build.jai`. Add new shaders here |
| `TOKI_FRAME_STATS=1` | Every 5 s, the game's frame work time (average, max) and how many frames missed their tick (`display.jai` `frame_stats`), on stdout (or `last_play.log` from the launcher). Release builds: about 1.5–4 ms; unoptimized builds miss most ticks |
| `native/tests/recomp_test.jai` | Hand-assembled snippets (not game code) for each tricky rule, recompiled, compiled, run |

### The build tools

The generated C is freestanding (`-ffreestanding -fno-builtin -nostdlib
-mno-stack-arg-probe`, no headers), so the only tools needed are a clang
driver and lld. From the llvm-mingw 20261117 UCRT release, only seven
files: `clang-23.exe` (the real driver; llvm-mingw's `clang.exe` is a
MinGW target wrapper), `ld.lld.exe` (run as `ld.lld -flavor link`),
`libLLVM-23.dll`, `libclang-cpp.dll`, `libc++.dll`, `libunwind.dll`,
`libwinpthread-1.dll`. They are fetched with HTTP range requests at their
local-header offsets in the release zip (52 MB instead of 191 MB; 3.8 s
here), inflated and checked against pinned CRC32 and SHA-256 values
(`toolchain.jai`), into `%LOCALAPPDATA%\TokimekiNative\toolchain\<release>\`.
Checked with only System32 on PATH: clean build and run as above. Found
before the download: an installed toolchain, then `clang.exe` +
`lld-link.exe` on PATH (e.g. an LLVM install), or `--clang-dir`.

GitHub refuses suffix ranges (`bytes=-N`, answer 501); explicit ranges
work through the redirect.

### What the generator found in the game

- **No load-delay hazards** anywhere (no instruction reads a register the
  previous load writes), so GCC's scheduling never relies on the delay.
  The generator still handles the case exactly (tested).
- 10 computed jumps (`jr` that isn't `ra`, a table or a BIOS stub): libgs
  `0x8009B4D4` and nine others; they become calls through `tk_icall`.
- 3 branches in delay slots, all in TT.EXN functions found only through
  data words (`0x8014E2B8`, `0x8014E2C8`, `0x80156804`) whose "code" jumps
  to `0x80000020` or `0x842404B4`: data decoded as code, never called. They
  report if they ever are.
- 52 BIOS stubs reached by the code.

## P2: the system layer

`tkn run <cue> [--frames N] [--trace-reads] [--log-stray]` runs headless:
`--frames` stops after N frames, `--trace-reads` prints every CdRead
(frame, LBA, sectors, buffer, file, caller) and the active overlay,
`--log-stray` lists each stray hardware access once and goes on (reads
give 0) instead of stopping. Two development aids are always on: a
watchdog that, after 5 s without a frame, prints where the game thread
is (offsets into `game.dll` and `tkn.exe`; `llvm-symbolizer --obj=game.dll
0x180000000+OFFSET` names the function) and a crash report for access
violations and stack overflows in the game's code.

**Hooks** (`native/data/hooks.txt`, 66 functions; the generator replaces
each body with `t->api->hook(t, index)`, the runtime binds names in
`native/src/hle/hooks.jai`):

| Library | Native (`native/src/hle/`) |
|---|---|
| BIOS (`bios.jai`) | The C library (strcpy, strcat, memcpy forward like the BIOS, rand with the BIOS's generator, printf to the log), InitHeap, FlushCache, events (Open/Close/Wait/Test/Enable/DisableEvent; handler-mode events call their function on delivery), the pad buffers (InitPad/StartPad), the card calls, exception hooks as no-ops. syscall 1/2 (Enter/ExitCriticalSection). COP0 and GTE registers kept as written |
| libetc (`libetc.jai`) | ResetCallback, InterruptCallback, DMACallback, VSyncCallbacks, StopCallback, CheckCallback, SetIntrMask, GetVideoMode, VSync (each wait is a frame boundary: the vblank event, InterruptCallback(0) and the VSync callbacks run there), root counters (counter 1 reads 0: a frame takes no hblank time, so the frame function always waits for the next vblank) |
| libcd (`libcd.jai`) | The commands on a native drive model over the virtual disc: Setloc, Setmode, Setfilter, ReadN/ReadS (a stream whose position advances at 75 or 150 sectors a second), Play, Pause, Stop, GetlocL/P, GetTN/TD, Seek; CdSync and CdReadSync report done; CdRead copies the sectors at once and sets the active overlay when it reads one to `0x80132000`; CdSearchFile from the ISO directory |
| libgpu (`libgpu.jai`) | VRAM as a native 1024x512 array; Load/Store/Move/ClearImage, ClearOTagR, DrawOTag (walks the ordering table: environment commands, fills, VRAM transfers; drawing primitives are collected per frame for P3), PutDrawEnv/PutDispEnv (also keeping libgpu's own copies for GetDrawEnv/GetDispEnv), ResetGraph, SetDispMask, DrawSync |
| GTE (`gte.jai`) | All 22 commands, the register read/write rules and flags, the UNR division (psx-spx) |
| Memory card (`memcard.jai`) | 128 KB cards in the standard format: slot 1 formatted and empty, slot 2 empty; SwCARD events |
| libgte `_patch_gte` | Nothing to patch (no kernel) |

**P2 scaffolding, replaced later:** 26 `Silent_` hooks on the sound and
MDEC functions that touch the SPU, MDEC or their DMA (nothing plays),
SpuIsTransferCompleted (always done), and `PlayMovie`, the game's movie
player `0x80056BA8`, which returns at once. P5 replaces them with the
native sequencer, XA and STR players.

**Recompiler fixes found by booting** (each has a test in
`native/tests/recomp_test.jai`):
- a function whose code reaches below its entry must start at the entry
  (`seg_check` jumped back to `0x80042458` and the generated code ran the
  flush first, so the segment was never loaded);
- a `jr` through a copy of `ra` is a return (the patch's `expand`);
- jump tables whose base is built before a loop (`lui`+`addiu`, up to 40
  instructions back; libgs `0x8009B4D4`), with the `sltiu` bound still
  found: unresolved, every iteration became a nested call and overflowed
  the stack;
- entries: addresses built with `lui`+`addiu`/`ori` (event handlers),
  addresses inside code another function reaches, and EXE references into
  the overlay window (tried in every overlay); inline BIOS calls (`jalr
  t2` after `li t2, 0xB0`); a branch into another branch's delay slot.

Build after these: 7,917 functions, 481,900 instructions, 32 C files,
compile 32 s. Headless speed: 6000 frames in 3.8 s (about 1,580 frames a
second, debug runtime, no pacing).

## P3: the picture

```
tkn play <cue>                       # the game in a window
tkn run <cue> --frames N --press 1400:start --shots 1410,1500 --screenshot out.png
             [--dump-prims FRAME] [--dump-vram FRAME]
```

Keys: arrows, C Circle (confirm), X Cross (back), S Square, D Triangle,
Enter Start, Backspace Select, Q/W L1/R1, E/R L2/R2; Esc the settings
page ("Settings page and notifications" below); F4 the next TV (the CRT
display; `tkn play --crt NAME` starts with one), Shift+F4 its curvature,
F5 its colour temperature (`--crt-white tv|9300|7500|6500`;
`--crt-tweaks TV.KEY=VALUE,...` adjusts a TV, "Adjusting a TV" below), F11 or
Alt+Enter fullscreen. `--press FRAME:BUTTON[+BUTTON],...` holds buttons for 6 frames in a
headless run (circle cross square triangle start select up down left
right l1 r1 l2 r2); `--shots` saves the given frames next to
`--screenshot`; `--dump-prims` prints a frame's primitives, `--dump-vram`
saves all of VRAM. Headless runs are deterministic: the same command gives
the same pixels.

**Threads.** The game thread runs the recompiled game. At each vertical
blank (`frame_tick`, render/display.jai) it converts the display area
(PutDispEnv) to BGRA for the presenter, waits for the next frame time
(59.826 Hz, NTSC non-interlaced, a high-resolution waitable timer and a
short spin) and writes the keyboard state into the pad buffers the game
gave InitPad (status 0, ID 0x41, buttons active low; port 2 empty). The
main thread runs the window (platform/game_window.jai) and the presenter.

**Authentic renderer** (render/soft.jai): each GP0 primitive is drawn
into the native VRAM as DrawOTag walks the ordering table, by the
PlayStation's rules: polygons flat/gouraud/textured (4-, 8-, 15-bit
through the CLUT, texture window), rectangles, lines, the four
semi-transparency modes (textured: only texels with bit 15), dithering
(not for rectangles), the mask bit, drawing area and offset, the size
limits; a texel of 0 is transparent. VRAM stays exact for the game's own
reads.

**CRT display** (render/crt.hlsl, `crt_present` in crt_d3d11.jai,
2026-11-30; split out of present_d3d11.jai on 2026-12-02 so the
launcher's Live Preview runs the same pipeline on its own device:
`crt_init(device, ctx)`, and `crt_present` takes the look, its id, a
settings serial, the curvature switch, the white point and the target
it draws into, which the presenter fills from its settings and back
buffer): an optional presentation filter over the picture, as a
1995 Japanese TV showed the picture. It only reads the shown frame: the
Authentic frame, `tkn run` screenshots, F10 shots and VRAM are unchanged,
and with the preset off the presenter takes its old path. It's our own
implementation of the published techniques (Guest's crt-guest-advanced,
CRT-Royale and CRT-Lottes are the references; the first two are GPL, so
no code is taken from them). Passes, each a full-target triangle:

1. *Source*: the picture on the console's grid (the video mode's width ×
   240 or 480).
2. *Signal*. RGB and S-Video: Y and I/Q low-passed separately, with sigmas
   given in microseconds and turned into pixels by the GPU's dot clock
   (53.693175 MHz / 10, 8, 7, 5, 4 for the 256, 320, 368, 512, 640 modes).
   Composite: 4× oversampled. Y + C go on the NTSC subcarrier, which is
   that clock / 15, so it lasts 1.875 pixels in the 320 mode. Its phase
   flips each line and each frame (227.5 cycles a line), which gives the dot
   crawl. The TV demodulates I/Q (a box over two periods) and subtracts the
   re-modulated chroma from the luma, so colour edges fringe as on a
   real set.
3. *Phosphor*: the CRT's gamma (2.4) into linear light, and the afterglow
   (`max(this, last × decay)`, once per game frame).
4. *Glow*: a separable Gaussian on the console grid. Halation mixes it in
   before the mask (it moves light, it doesn't add any); bloom adds its
   square after the mask.
5. *Scanline reconstruction*: each line resampled to the output width
   with the beam spot's Gaussian.
6. *Screen*, at the window's resolution:
   - curvature, overscan and the tube's rounded edge;
   - the four nearest lines as Gaussian beams of constant energy (×1.2
     for the five later TVs), wider when brighter, averaged at three points per output pixel so
     non-integer scales (1080 / 240 = 4.5) show no beat pattern;
   - the phosphor mask, aligned to output pixels: aperture grille, slot
     mask or dot (delta) mask, 3-pixel triads from 1700 px high (from
     900 px for the coarse-pitch sets), 2-pixel magenta/green below that,
     none under 900 px (it would alias), its darkening made up by 75-80%
     (Trinitron, TV, PVM) or in full (the later TVs);
   - misconvergence (the old family TV): the red and blue beams drawn a
     third of a console pixel off the green one, so edges get fringes;
   - vignette;
   - the tube's SMPTE C / P22 phosphors balanced to the set's white (its
     own, or the colour temperature setting's: 9300K is NTSC-J's point,
     the others on the daylight locus), each gun's output scaled for a
     worn tube (blue first);
   - sRGB encoding, with ±½ LSB noise against banding.
   480-line modes are interlaced fields, so their beams are twice as wide
   in line units.

| Preset | Signal | Mask | Curvature | Overscan | White |
|---|---|---|---|---|---|
| `trinitron` (Sony Trinitron, S-Video, the S端子 most Japanese sets had) | S-Video | aperture grille | top/bottom only | 4% | 9300K (NTSC-J) |
| `tv` (Japanese living-room set, composite) | composite | slot | both axes | 5% | 9300K (NTSC-J) |
| `pvm` (Sony PVM, RGB) | RGB | fine aperture grille, strongest scanlines | flat; height a whole multiple of the lines | none | 9300K (NTSC-J) |
| `pal` (European living-room set, Philips or Grundig, RGB SCART) | RGB | coarse slot, gentle scanlines | both axes | 5% | 6500K |
| `portable` (14-inch bedroom portable) | composite, low bandwidth | coarse dot; wide beams | rounder | 6% | 6500K |
| `rf` (the portable through the aerial socket, the PlayStation's RF adapter) | RF: composite, lower bandwidth still, a ghost 2.5 px later at 10%, snow | coarse dot | rounder | 6% | 6500K |
| `aged` (a mid-80s family set still in use) | composite | coarse slot; worn wide beams, more glow and afterglow | both axes | 6% | 6500K, blue phosphor at 80%, green 95%; red/blue misconverged |
| `1084s` (Commodore 1084S monitor, S-Video) | S-Video | coarse dot, mild scanlines | slight | 3% | 7000K |
| `author` ("Author's pick", 2026-12-05: the user's own adjustments of `1084s` made a preset; **the launcher's default TV**, `CRT_DEFAULT_PRESET`) | S-Video | coarse dot; beam 0.43, dark lines 0.5, bright 0.33, brightness 1.45 | flat | none, square corners | 7000K, edges 10% darker |

The launcher starts on `author` until the player picks a TV (`nat.crt`'s
default; a `crt=` line in settings.ini wins). `tkn play` still shows no
CRT unless given `--crt`, so the harness's pictures are unchanged.

**Colour temperature** (Esc's and the launcher's TV page, F5, `--crt-white`): the TV's
own white (the table), or 9300K, 7500K or 6500K for every TV (Japanese
sets had a cool/medium/warm setting too).

**Adjusting a TV** (2026-12-02): the table above is `CRT_LOOKS`, in
`render/crt_looks.jai` (no Direct3D there, so the launcher and
`app/tests/crt_test.jai` load it too). The looks in use are `crt_looks`, a
copy the player can adjust per TV through `CRT_KNOBS`: 33 knobs, each one
`Crt_Look` field (or array element) with a key, a range and a step (curved
screen and its two bends, overscan, corners, vignette; connection,
softness, colour bleed, RF ghost/distance/snow; beam width, the two line
heights, brightness, even scanlines; mask type, strength, make-up, coarse
pitch; glow size, halation, bloom, afterglow; white point, each phosphor,
the red and blue beams' offsets). "Curved screen" is the new `flat` field
(the PVM is flat by default; its bends stay 0 until the player raises
them), separate from Shift+F4, which turns curvature off for every TV.
`tkn play --crt-tweaks TV.KEY=VALUE,...` (and the launcher's `--play`)
applies adjustments at start and prints each one taken or skipped; values
are clamped and snapped to the knob's steps. The launcher writes every
TV's adjustments (all of them, so F4 in the game shows each TV as
adjusted). The colour matrix is also rebuilt when `crt_settings_serial`
changes.

**RF** (`ps_encode`): the composite signal plus its reflection a little
later (multipath ghosting; the level kept) and triangular noise per game
frame (snow), before the TV's decoder.

The signal passes run once per game frame (keyed on the frame's serial),
and the scanline and screen passes once per presented frame.

**Brightness and warmth.** Trinitron, TV and PVM are the authentic
Japanese sets: 9300K white, the mask's darkening only partly made up.
Measured on the album screen in a 1340x1005 window (linear light, the
picture without the CRT 53%): Trinitron 34%, TV 31%, PVM 33%. A brighter,
7500K version of them (48/46/43%) was tried on 2026-11-30 and reverted on
2026-12-01 at the user's request, once the warmer sets existed; 7500K
stays a colour temperature choice. The five warmer, softer TVs (`pal` …
`1084s`, 2026-11-30, the user asked for them) measure 50-55% the same
way: their whites are warmer, so less of the tube's light is held back.

**Shared contexts crash threads** (found 2026-11-30 while testing the
CRT). The audio render thread ran under `push_context runtime.main_ctx`,
the context the window procedure pushes too. `push_context` makes that
one struct the current context, not a copy, so both threads linked Jai's
stack-trace nodes through it and each wrote into the other's stack. The
window thread crashed at random, from 30 s to several minutes in, with or
without the CRT:
- a corrupted local (a garbage `Crt_Target` pointer in `crt_present`);
- a return into free memory;
- a fault in `hw_render` (the high-resolution renderer, since removed).

It happened more often with a DualSense, whose reports run the window
procedure hundreds of times a second. The audio thread now has its own
context and temporary storage, like the GDB server thread (wasapi.jai
`audio_out_start`). **Rule: a context is never pushed by two threads;
every thread gets its own copy and temporary storage.** Afterwards, a
visible run went 9+ minutes, through the renderer keys and the F4 presets, without a
fault. Before the fix every run had died within 5 minutes. The crash
report was also stopping the game on access violations inside other
modules (the NVIDIA driver's, which may handle their own), and printing
through the game thread's context from other threads. Now it reports
outside the game thread without a context, names the module or memory
(`crash_where`), and passes faults inside other modules on to their
handlers, listing the first five as `[exception] passed on`.

**Seen in visible runs** (`tkn play`, release build, 2026-11-30): all four presets on the title and the attract images, F4
cycling; scanlines
even at 1005 px (2-pixel grille), PVM snapped to 960 lines. The five
added TVs on the album screen (1340x1005), each with its own look: the
European set warm and clean, the portable soft with colour bleed, RF the
softest with the ghost on every edge, the old TV yellow-warm with red/blue
fringes, the 1084S's dot mask; F5's 9300K on the attract screen.
**Not checked:** Shift+F4 (a posted key can't hold Shift), 4K and the
3-pixel masks, fullscreen, the opening movie (24-bit), dialogue text
legibility, the snow's look in motion.

### Settings page and notifications

`render/overlay.jai` (2026-11-30) draws over the game, in the window's own
pixels after the picture and the CRT, so the frame, screenshots and VRAM
never see it.

- **Esc** opens Game Properties over the game and **pauses it**:
  `runtime_frame_hook` waits between frames while
  `runtime.screen.menu_open` is set (the sound runs dry, the stall report
  is off). Esc, the title bar's x, "Back to Game", or Start or Cross on a
  gamepad close it; "Quit Game", Alt+F4 or the window's close quit as
  closing the window always did (memory cards written).
- **The window (2026-12-03, `app/src/ui/desk/game_menu.jai`)** is the
  launcher's own: the game runs as `TokimekiPatcher.exe --play`, so the
  ときめき OS code is in its process. `game_menu_install` (play mode)
  fills `overlay.jai`'s `game_menu_hooks`; the presenter calls its `draw`
  after the picture, which draws with the launcher's renderer on the
  presenter's own device into the back buffer (`renderer_init_shared`,
  `renderer_draw_over`; the context's state is cleared after), and the
  game window hands its mouse and keyboard messages to the launcher's
  `input` (`overlay_message` → `input_handle_message`) while it's open.
  It is one "Game Properties" window (`draw_desk_window`, the property
  sheet, gel buttons) over the game dimmed under a teal veil with the
  desk's scanlines (the TV tab's "Dim the game", in the place of the
  launcher's "Live preview" box, turns the veil off for the session, so
  the CRT can be judged as it is: `game_menu_dim`). *TV*, *Display*,
  *Controls* and *Play* share the launcher's Control Panel ▸ Game pages
  (native-app.md). *Memory Album* shows the save states below, and *Notes*
  lists the .txt files of the desktop's folder (`Desktop` beside the
  `--settings` file, all the way down) with Notepad's editor
  (`draw_note_text`), a name box that renames the file, New Note and
  Save. Settings change the game at once (the game behind is the
  preview; F4/F5/Shift+F4/F11 while it's open show on the pages) and are
  written to settings.ini when the mouse lets go. Notes are saved when
  another note is chosen, the tab changes or the window closes, or with
  Save/Ctrl+S. L1/R1 change the tab. It scales with the monitor's DPI,
  smaller when the game's window is smaller than 640x600. The function
  keys still work while it's open.
- **tkn** has no launcher inside: there Esc shows a small "Paused" card
  (Esc, Enter, X or a click: back; Q: quit; a gamepad's Circle, Cross or
  Start: back).
- **F10** with the window open saves the window's picture as shown (the
  game, the CRT, the window; drawn again offscreen, so a hidden window
  works too: `save_window_picture`) into `--screenshots DIR`, which
  `TokimekiPatcher.exe --play` takes too; without it, the game's frame as
  before.
- **Notifications:** `game_notify(title, value)` shows a pill at the top
  for 2.2 s (fades in and out; a new one replaces it; hidden while the
  window is open). F4, Shift+F4 and F5 use it for the setting they change,
  F10 for the screenshot it saved. Its text: the launcher's font
  rasterized with `GetGlyphOutline` into a coverage atlas
  (`overlay.hlsl`), as the old settings page had.
- Checked (2026-12-03) in hidden, muted runs of a debug
  `TokimekiPatcher.exe --play` with a copy of settings.ini and a scratch
  Desktop folder, by posted messages and F10 pictures: every tab; the TV
  page's White/Curves row; "Curves on" turned off (crt_curvature=0
  written, the other lines kept); the Notes tab listing a desktop note and
  one in a folder, typing into a note, New Note, renaming it with the name
  box, both notes on disk with what was typed, saved on Esc and on
  choosing another note; WM_CLOSE quitting; and tkn's Paused card.
  **Not checked:** a visible window, a real mouse, keyboard and gamepad,
  fullscreen and other DPIs, the drop-downs and sliders by hand, the
  launcher reading the notes and settings back after a real play.
- Harness: `tools/native/capture_window.ps1 -ProcessId N` captures and
  sends keys to that process's game window only (another session or the
  launcher may have one open). A posting script must be DPI-aware
  (`SetProcessDPIAware`), or Windows rescales the mouse coordinates it
  posts.

Later phases: the Blur Busters CRT beam simulator (Rejhon and Lottes,
MIT) for CRT motion clarity on ≥120 Hz displays, a rolling scan over
subframes; and HDR output (scRGB), so the mask can run at full strength
without dimming the picture.

**What the screens showed** (native, compared with DuckStation where the
same moment could be caught): the title logo, the English GAME START /
OPTIONS menu, the album screen in English ("No save data for this game.
Create a new album and start playing?", Copy/New/Clear/Load, Name,
Nickname, Club, Clears), the opening's images. The title menu draws GAME
START and the hand only every other frame (the display alternates between
the buffers at rows 0 and 240; the frames showing row 240 have the 4 extra
sprites): a 30 Hz flicker, which DuckStation shows the same way. Where the
background was still, it matched DuckStation pixel for pixel; whole-frame
comparisons failed only on animation (fades, pans, a scrolling pattern)
caught at different moments. **The attract cycle differs in timing**:
DuckStation leaves the title for the opening after about 8 s, the native
build after about 33 s; most likely the title waits for its music
sequence to end, which the silent sound stand-ins never report (P5).

**Comparing with DuckStation.** `.emu/duckstation_native` is a second
isolated copy for the port (software renderer, screenshots at internal
resolution, its own memory cards, GDB port 2346), so the translation
harness's emulator isn't touched; drive it with `tools/emu/drive.ps1
-EmuDir .emu/duckstation_native`. `.emu/native_ref` is the English disc
written by the CLI from the same `english.tkp` the native build embeds.
`tools/native/compare_png.py A B [--region] [--tolerance] [--diff]` compares
two screenshots; `tools/native/capture_window.ps1` captures the native
window (and can send it keys).

DuckStation's screenshots must be taken with `ScreenshotMode =
UncorrectedInternalResolution`, `CropMode = Borders`, `Scaling = Nearest`
and `DitheringMode = Unscaled` (set in `.emu/duckstation_native/settings.ini`,
2026-11-30). `InternalResolution` still corrects the aspect ratio (240
lines become 263, rows repeated), `Overscan` crops to about 224 lines and
stretches them bilinearly, and `TrueColor` turns dithering off, so no frame
could match. `[Debug] ShowVRAM = true` makes the screenshots show all of
VRAM (1024x512), which settles whether a difference is drawn or displayed.
`tkn run --shots` saves every frame asked for, so the native frame equal
to a DuckStation shot can be searched for; where something animates,
compare only the pixels that stay the same across several DuckStation
shots.

**Result:** the Authentic renderer is pixel-exact with DuckStation on the
title screen (three shots) and the album screen (three shots, the moving
hand included): 0 differing pixels in each. The last difference found was
column 0: this libgpu's `get_cs` `0x8009D5E4` and `get_ce` `0x8009D6B0`
turn a drawing-area coordinate <= 0 into 1 (game-internals §13a), so the
game never draws column 0 or row 0, and the HLE PutDrawEnv does the same
now. The card check differs in timing only: DuckStation shows "Checking
the memory card..." for a while, the native card answers at once.

**Bugs found on the way:** Jai's `cast` binds looser than `<<`, so
`cast(u32) x << n` shifts the narrow value first. It had broken the GTE's
RGBC and color-FIFO reads, its packed-register reads with a negative low
half, and PutDrawEnv's background color; all fixed, and the native
sources were searched for the pattern.

## P4: input and saves

**Memory cards** (hle/memcard.jai). A card is the standard 128 KB image,
the format of DuckStation's `.mcd` (raw) files. `tkn play` keeps slot 1 in
`%APPDATA%\TokimekiNative\saves\card1.mcd` (created formatted when
missing, written when the game first saves) and slot 2 in `card2.mcd`
only if that file exists; `--saves DIR` puts them elsewhere; `tkn run`
keeps them in memory unless `--saves` is given. A changed card is written
30 frames after the game's last change to it, and at once when the game
stops (closing the window, "Quit game", `--frames`), through `cardN.mcd.tmp` and
an atomic replace, so a crash can't leave half a card. `tkn import-card
FILE [--slot 1|2] [--saves DIR]` copies a raw (`.mcd`, `.mcr`) or DexDrive
(`.gme`) card in and keeps the replaced one as `cardN.mcd.bak`.

BIOS card calls answered natively: InitCard, StartCard, _bu_init,
_card_info, _card_async_load_directory, FileOpen/Read/Write/Close/Delete,
FormatDevice on `bu00:`/`bu10:`, and get_card_status/wait_card_status
(B0:5C/5D: 0x01 ready, 0x11 no card). The game polls get_card_status at
`0x80053DDC` and switches on 0x01/0x02/0x04/0x08/0x11/0x21 (jump table
`0x800AFC80`), closing the open file in each case and counting errors for
0x11 and 0x21.

**Checked** (in the window, 2026-11-30):
- Import: the DuckStation card `.emu/memcard_backup/mainloop_*.mcd` copied
  byte for byte (its files `BISLPS-000650` system, `-000651` album 1).
  GAME START and ○ load album 1: Sunday 95/4/23 night, as DuckStation
  shows it; the game's update of its system file is written back.
- The weekend played from it matches DuckStation: on 4/29 and 4/30 the
  same stats and the prompt "(What should I do today?)".
- Save: on the Sunday-night planning screen (4/30) the card icon, Save,
  slot 1, "OK to overwrite?" ○ rewrote blocks 1 (album) and 2 (system),
  and the card was written on exit. Load in a fresh run: Sunday 4/30
  night with exactly the saved stats.
- New game from a blank card: "No save data" → Yes → "Which album?" → the
  hand on slot 1 → the system-file explanation → "Make a system file?" Yes
  wrote both files (valid directory checksums, `SC` headers, the same names
  as DuckStation's); name entry, the birthday pages, Shiori's details, the
  whole prologue in English (Yoshio, Rei Ijuin's entrance with his banner,
  Shiori; voiced lines advancing by themselves), then the main game, whose
  first weeks ran.
- Test runs always pass `--saves` with a folder under `native/.build/`:
  without it `tkn play` uses the player's real cards in `%APPDATA%`.
- Loads are instant natively: one ○ loads an album, and a button still
  held when the main screen appears is taken by it (in DuckStation the
  load takes long enough that a second ○ is needed). Harmless in play,
  but scripted presses have to allow for it.

**The main screen's command grid** behaves as a list: any direction moves
the hand to the next (down, right) or previous (up, left) enabled icon in
reading order, skipping disabled ones; left from the first icon wraps to
the last, the memory card (enabled only on the Sunday-night planning
screen). The album and name entry move a free hand, about 3 px a frame
while a direction is held.

**A stale game.dll garbles English** (found 2026-11-30). The renderer
hook's code builds the address of the English font inside the extension
segment with `lui`/`addiu` (region B, `0x8004B778`), and the font sits
after the string bank, so its address moves whenever the translation's
bank strings change. When `app/data/english.tkp` was regenerated after
game.dll had been built, the data (read through the virtual disc with
the new bundle) and the code (compiled from the old one) disagreed by
0x54 bytes, about ten 8-byte glyphs, and the main screen's prompt came
out as other letters. game.dll now carries a SHA-256 of everything it was
generated from (`tk_code_hash`: each module's name, base and bytes after
the English patch, plus `hooks.txt`). `tkn run`/`play` compare it with
the hash the disc and bundle give and rebuild game.dll first when it is
missing, from another runtime version, or stale (incremental: a few C
files, seconds), so a regenerated `english.tkp` never runs against old
code.

**Launcher translation selection.** The launcher passes `--bundle built-in`
or `--bundle PATH` and `--bundle-sha256 HASH` to its separate `--play`
process. It checks the chosen bytes before opening the virtual disc, then
checks the compiled code hash as above. A data-only translation can reuse
the current build when all compiled modules still match. Control Panel
changes leave memory cards and the existing save-state compatibility
checks intact. See [custom translations](custom-translations.md).

**Controllers** (input/input.jai), all mapped onto the first pad and by
position (right face button = ○ confirm, bottom = × back, left = □, top
= △; sticks also steer the D-pad):
- keyboard: arrows, C ○, X ×, S □, D △, Enter Start, Backspace Select,
  Q/W L1/R1, E/R L2/R2;
- Xbox pads through XInput (`xinput1_4.dll`, else `xinput9_1_0.dll`,
  loaded at run time), polled each frame; an empty slot is asked again
  only every 120 frames (asking is slow);
- HID gamepads through Raw Input (joystick and gamepad usages, with
  arrival/removal notices): DualShock 4 (054C:05C4/09CC/0BA0; USB report
  0x01, Bluetooth 0x11 or the simple 0x01), DualSense (054C:0CE6/0DF2; USB
  0x01, Bluetooth 0x31 or the simple 0x01), Switch Pro (057E:2009;
  Bluetooth 0x3F simple and 0x30 full reports; over USB it is first sent
  the handshake 80 02 and 80 04), and any other gamepad through hid.dll's
  parser (buttons 1-10, X/Y, hat). XInput pads (`IG_` in the device path)
  are skipped in Raw Input.
- A DualSense (054c:0ce6, USB) checked by the user on 2026-11-30 with
  `tkn play --log-input` (prints the combined buttons whenever they
  change): every button, the D-pad and the left stick report the right
  PlayStation button. DualShock 4, Switch Pro, Xbox and generic pads are
  written but not yet tried on hardware.

### Saved settings, remapping, fullscreen and the mouse (2026-12-02)

**One settings file** (`native/src/settings.jai`) is shared by the
launcher's Control Panel ▸ Game and the game: the launcher's
`%APPDATA%\TokimekiPatcher\settings.ini`, a `key=value` per line. The
launcher writes it before Play (`save_settings_now`, so an Apply just
before is in it) and starts the game with `--settings PATH` instead of
`--crt`/`--crt-tweaks`. The game reads it before its window opens and
writes back what the player changes while playing (F4, Shift+F4, F5,
Esc's Game Properties, F11/Alt+Enter, a window resized by hand),
replacing only its own lines (`game_settings_owns_line`) and keeping the
launcher's; since 2026-12-03 its own lines include every TV's
adjustments (`crt.TV.KEY`), which Esc's window can change. Loading starts
from the defaults (a TV or key put back as it was has no line), and the
launcher reads everything back the same way when the game ends
(`reload_game_settings` → `game_settings_load`).
`tkn play` reads nothing unless given `--settings`, so the harness always
has the default keys and window. Lines: `crt`, `crt.TV.KEY`, `crt_white`,
`crt_curvature`, `game.fullscreen`, `game.window` (0 = the size it was
left at, N = N times 240 lines), `game.window_size` (WxH, the client area
in physical pixels), `game.key.BUTTON=VK,VK` (Windows virtual-key codes,
only for buttons not at their defaults), `game.pad.BUTTON=BUTTON` (only
when remapped), `game.mouse`.

- **Window:** created at N×240 lines, or the saved size, or the old
  default (720 logical pixels high), fitted to 90% of the work area's
  height and 95% of its width. `WM_EXITSIZEMOVE` saves a size given by
  hand (not maximized or fullscreen). `WM_DPICHANGED` applies Windows'
  suggested rectangle (a monitor with another scale).
- **Fullscreen** is borderless on the window's monitor; F11, Alt+Enter
  and Esc's Window tab toggle it, and it is saved,
  so the game starts as it was left (`game.fullscreen=1`: fullscreen at
  once). Leaving it restores the window's placement
  (`GetWindowPlacement`), maximized or not. A `--hidden` window stays
  hidden through both.
- **Keys:** two per PlayStation button (the defaults are the old fixed
  map: arrows, C, X, S, D, Enter, Backspace, Q, W, E, R). The window keeps
  the keys held (`controllers.keys_down`), so two keys on one button don't
  release each other. Esc, F4, F5, F10, F11, Alt, Shift and the Windows
  keys can't be bound. (The old settings page took the bound keys too;
  Esc's window, 2026-12-03, takes the keyboard as the launcher does.)
- **Window size** chosen in Esc's Window tab resizes the window at once
  (`game_window_set_scale`: N×240 lines, fitted, centred where it was;
  not while fullscreen or maximized).
- **Gamepads:** every pad's buttons, read by position as before, go
  through `pad_remap`: for each position, the button it sends
  (`game.pad.circle=cross` and `game.pad.cross=circle` is "confirm with
  the bottom button"). L3/R3 pass through.

**The mouse** is a PlayStation Mouse in the first port, which the game
supports itself (game-internals §6c "The PlayStation Mouse"). Moving the
pointer over the window by more than a twentieth of its height, or a
click, makes the port a mouse (type `0x12` in the pad buffer: buttons,
then X and Y movement as signed bytes); a bound key or any gamepad button
makes it a pad again (`0x41`). The game notices the change itself and
switches. While it's a mouse the PC's arrow is hidden over the window
(`WM_SETCURSOR`) and the game's hand follows the PC's pointer: each frame
`update_pads` reads the game's pointer (`0x800E71FA`/`FC`) and its mouse
speed (`0x800E71EF`) and sends the movement that brings the hand under the
pointer (`mouse_step`; the game moves by movement × speed / 3). The
pointer is placed in the picture as the presenter shows it, through the
CRT's whole lines, curve and overscan when a TV is on
(`pointer_in_picture`). Left click is the mouse's left button (the game
makes it ○), right click × (`SetCapture` keeps the release). The settings
page still takes the mouse as before. `game.mouse=0` turns it off.
With the mouse, the shared Yes/No prompts show the mouse's button instead
of ○/× (game-internals §6c); it was 左/右, now L/R
(`translation/common.json`, `etc_words.json`). The prompt picks them when
it opens, so switching while it's open keeps ○/×.

**Checked** (hidden and muted, release build, posted messages,
2026-12-02; `app/tests/settings_test.jai` for the file):
- `--settings` with `game.window=2`: a 640x480 window; Z bound to ○ gave
  circle, C (unbound) nothing, M (×'s second key) cross (`--log-input`).
- F11: the window covered the monitor (2560x1440), `game.fullscreen=1`
  written with the other lines kept (the launcher's, a TV adjustment, the
  keys); F11 again: back to 640x480, `=0` written. F4 and F5 wrote
  `crt=trinitron` and `crt_white=9300`.
- A restart with `game.fullscreen=1` came up fullscreen on the saved TV;
  the settings page's Fullscreen row (Right) turned it off and saved it.
- The launcher's play mode (`TokimekiPatcher.exe --play ... --settings
  FILE --hidden --mute`): the 2x window, F4 written back to the same file,
  a clean exit.
- The mouse on the Sunday-night planning screen (stub reads): the port
  became a mouse (`0x800E71F4` = 0), the game's pointer at exactly the
  target for four points of the window, without a TV and through the
  composite TV's curve and overscan; screenshots show the hand at those
  points. A left click on the Study icon chose it and the week played
  (Lit. went up, Saturday came). A key gave the pad back (`0x800E71F4` = 1).
- A catalog scene through the P6 harness without `--settings`
  (`yuko_staffroom`): 84 of DuckStation's 86 strings in order, the two
  missing ones empty.
- Not checked: anything with the window shown (the hidden arrow, the
  look of fullscreen, dragging the edge, a second monitor's DPI), a real
  mouse and real key presses, the game's own Mouse options sub-screen
  (speed, swapped buttons), the album and name entry with the mouse, the
  Control Panel's tabs in the live window (screenshots only).

**Threads and temporary storage.** The game thread has its own
`Temporary_Storage` (in `runtime.ctx`) and resets it every frame; the
main thread (window, input, presenter) uses its own context and resets
after each presented frame. Sharing one had crashed the game as soon as
Raw Input reports arrived.

**Scripted runs in the window.** `tkn play` takes the same `--press`,
`--shots`, `--screenshot` and `--frames` as `tkn run`, plus
`--fast-until FRAME` (no pacing before that frame), `--log-input` (prints
the buttons the game gets whenever they change) and `--dump-ram
FRAME[,...]` (development: the 2 MB of guest RAM to
`<screenshot>_ram_FRAME.bin`; never commit it). `--press` holds take
`*FRAMES` (e.g. `2150:left*30`).

### Fast-forward and save states (2026-12-03)

Two things the PC adds to the game, on keys the player can change
(Control Panel ▸ Game ▸ Controls ▸ Hotkeys, `game.hotkey.NAME=VK`;
settings.jai `Hotkey`). A key belongs to one button or one hotkey: a
hotkey's key never reaches the game, and a key line from before hotkeys
existed keeps its key (`game_settings_resolve`).

**Fast-forward** (Tab, or a gamepad's stick click, `game.pad_ff`, R3 by
default). The PlayStation's digital pad has no stick clicks, so the game
never reads them: they're decoded now (XInput 0x40/0x80, the DualShock 4
and DualSense shoulder byte's bits 6 and 7, the Switch Pro's shared byte
0x04/0x08, generic buttons 11 and 12) and cleared before the pad buffer.
The game thread reads the key each frame (`fast_forward_update`): while
held, or switched on and off by presses (`game.ff_toggle`). Its speed
(`game.ff_speed`: 2, 3, 4, 6, 8, or 0 as fast as it goes) divides
`pace_frame`'s period; as fast as it goes skips the wait. The sound
follows (`audio_out_frame`, wasapi.jai): each frame's samples go through
`convert_rate` with N input samples per output sample, the average of the
N (a higher pitch, no aliasing to speak of), or none at all when the
setting is off or there's no limit (the ring runs dry with its fade and
fills again afterwards). A badge ("▶▶ 3×", overlay.jai `ov_build_fast`)
sits at the top right while it runs; `[fast] 3x at frame N` is logged.
Losing the window's focus releases every key, fast-forward's too.

**Save states** (F2 save, F3 load, F6/F7 the slot; ten slots,
`game.state_slot`; runtime/states.jai). A state holds the guest machine
(registers, 2 MB RAM, scratchpad, COP0, GTE) and every native library's
state: the BIOS's events and pads, libetc (callbacks, frame count), the
root counters, libcd with its sector, the CD audio stream (decoder,
resampler, what's decoded and not yet played), the MDEC's tables and
pending output, the GPU (drawing state, display, 1 MB VRAM), the sound
chip with its 512 KB of sound RAM, the open memory card files, and the
last frame (shown at once after a load). Not the memory cards: a state
never changes the player's saves. A file is a header (magic, version,
resume address, frame, time, the frame's size, game.dll's code hash) and
named sections, about 4 MB, at `SAVES/states/slot_N.tks`; it's written
to a `.new` file and moved over the old one. Loading checks the code hash
("Made with another build of the game") and every fixed section's size
(the runtime's layouts: "Made by another version") before changing
anything.

*Where a state is taken.* Only at the end of VSync (`hle_vsync` calls
`state_point`), and only when the game called VSync from its own code,
not from a callback the runtime ran (`call_guest` counts the nesting).
The recompiled code keeps the guest's whole call chain in the guest's
registers and RAM: every function saved its return address on the
guest's own stack. So loading needs no native stack at all: it ends the
game thread (`ExitThread`: its stack holds the chain being left) and
starts a new one in game.dll's `tk_continue(t, pc)`, which calls the
function holding `pc` with `t->enter_pc = pc`; the function's entry
switch (emitted only for functions with calls) jumps to the label there.
When that function returns (`jr ra`), `tk_continue` goes on at `r31` in
its caller, and so on up to the game's main loop, which never returns.
The recompiler emits a resume table per module (`resume_PREFIX`, every
return site: the instruction after a call's delay slot, `return_sites`
in emit_c.jai), and functions that return through a computed jump
(`jr a0` after `move a0, ra`) take it as a return when resumed (their
entry `ra` is unknown, 1). This bumped `RECOMP_VERSION` to 4 and the ABI
to 4 (`Tk.enter_pc`): an older game.dll is refused and rebuilt. The
check costs one load and branch per call.

One trap, found the hard way: every service pushes `runtime.ctx`, and
Jai's `push_context` works on that variable itself, so its stack-trace
pointer still pointed into the ended thread's stack. Every procedure's
entry reads the node before it (for the depth), so the new thread crashed
on its first call (and with the pointer set to null, on reading address
0x18). `state_point` now points it at a static root node first.

The window thread asks (`state_request`) and the game thread acts at its
next VSync; what happened comes back as a notification (`state_poll`).
In Esc → Memory Album, Save and Load act on the paused frame as the
menu closes. Both are unavailable while a debugger is attached.

**Memory Album** on the desktop and in the game's Esc window uses the
same ten files. `state_preview_at` and `state_load` share `state_check`,
which checks the build, section lengths, resume address and packed frame
before either uses the data. The desktop uses the code hash from the
disc and translation check. A worker reads the files and the UI thread
creates the textures. The album refreshes after the game exits or the
launcher checks a new disc or translation. In game the album reads each
file once on entering the tab.
It converts the saved BGRA pixels to opaque RGBA (a blank display can
have zero alpha) and shows them at the TV's 4:3 aspect ratio. Each print
and its enlargement share one texture. No extra files or format change.
An unreadable, damaged or incompatible state has Load disabled.

Desktop Load passes `--load-slot N` (1–10) to the launcher's normal
`--play` child. After validating the game and initializing the runtime,
`state_resume` rechecks and restores the file, then selects the hotkey
slot. The first game thread continues at the saved VSync return address.
If the file changed and fails validation, startup reports the error and
leaves the active slot unchanged.

Leaving the tab or closing the menu releases the textures. On a closing
frame `gm_draw` must return before `renderer_draw_over`. On Vulkan the
presenter submits its command buffer after the menu returns, so recording
a draw and freeing the images on that same frame crashed llvmpipe.

Tested (hidden, muted, the 95/4/23 card; testing.md "Fast-forward and
save states"):
- Fast-forward: 300 frames per 5 s, 898 with Tab held (3×), back to 300
  after; the toggle and "as fast as it goes" with the badge in a window
  picture; 20 s at 3× with the sound sped up and the ring never ran dry.
- Save states: saved on Sunday night, played the week, loaded: Sunday
  again with the same stats, and the replayed week ended on Saturday 4/29
  with the same stats as the first time; a state loaded by a new process
  from the attract loop; a state saved on the album screen (an overlay)
  loaded from the main game, the scripted presses then replaying by
  themselves (the frame count goes back too); a state saved during the
  week's animation (Wednesday's classroom) loaded back; loading from the
  Esc window's Load button in the launcher's play mode.
- Not checked: loading during a movie, a minigame, a voiced line or a
  memory card access; the sound across a load (muted runs); with the
  second memory card in use; a state kept across a rebuild (refused by
  design).

### Frame pacing (2026-12-03)

The console shows 59.826 frames a second; a PC display refreshes at its
own rate. With the game on its own clock (`pace_frame`) and the newest
frame presented every refresh, a 60 Hz display showed one frame twice
every 6 s and a 144 Hz display showed frames for two and three refreshes
in turn: a judder on every scroll. The presenter also let Windows queue
three frames (about 50 ms). Now (render/pacing.jai, `game.pacing`,
Control Panel ▸ Game ▸ Display):

- **One frame queued** (`IDXGIDevice1::SetMaximumFrameLatency(1)`).
- **A vertical-blank clock.** A thread at high priority waits on the
  monitor's own blank (`IDXGIOutput::WaitForVBlank` on the window's
  output, checked again every 60 presents; the first output when a hidden
  window is on none, or `TOKI_PACING_OUTPUT=N`, development). It counts
  blanks (a second return within half a refresh is the same blank; a wake
  1.6 refreshes or more after the last counts the blanks it slept
  through) and measures the rate as blanks over 8 seconds of the clock,
  so one late wake doesn't move it. Measured here: 59.99 Hz and 144.00 Hz.
- **Automatic** (the default): when the rate is within 1% of a multiple of
  59.826 Hz (59.94, 60, 120, 180, 240 Hz), the game follows it. The clock
  thread releases a semaphore on each blank where a game frame starts
  (a phase accumulator, so a rate that moves a little as it's measured
  never skips one), `pace_frame` waits on it, and the window thread
  presents each new frame as soon as it's made (waiting for it up to 60%
  of a refresh), so every frame stays on screen the same number of
  refreshes. The game then runs at the display's rate (0.27% fast at
  59.99 Hz); the sound is resampled by that difference, steered by the
  ring's level (`audio_lock_step`). Otherwise the console's own clock.
  Ticks that pile up while the Esc window has the game paused are dropped.
- **Variable refresh** (G-SYNC, FreeSync): the console's own clock, and a
  frame presented as soon as it's made and only then, so the display can
  refresh at 59.826 Hz. Not tried: neither monitor here has it on.
- **The console's own clock**: the old behaviour, minus two queued frames.
- The sound ring is also kept from piling up: when far more than its
  target is queued (the game ran unpaced: `--fast-until`, a stall), the
  game's sound is dropped until it's back at the target, instead of
  steering it down by 0.5% for a minute.

Tested (hidden, muted, `TOKI_FRAME_STATS=1`, which now also prints the
sound queued and, from the clock thread, `[blanks]` counted and frames
released): on the 59.99 Hz monitor, Automatic locked, 300 frames per 5 s
(299 on the console's clock), frame to frame within 0.3 ms, the queue
steady at about 3,140 sample frames, no dry-out in 30 s; on the 144 Hz
monitor it kept the console's clock (144 isn't a multiple). **Not checked:**
the picture with the window shown (the judder gone, to the eye), a
120/240 Hz display, variable refresh, moving the window between monitors.

### CRT beam simulator (2026-12-03)

On a display of 100 Hz or more (`game.beam`, Display ▸ "CRT beam
simulator"), each refresh lights only the band of the picture a CRT's
beam would be drawing then, and lets it fade like a phosphor, so motion is
as clear as on a tube. The algorithm is Blur Busters' CRT Beam Simulator
(Mark Rejhon and Timothy Lottes, MIT; `getPixelFromSimulatedCRT` of
`crt-simulator.glsl`), written again in HLSL in render/beam.hlsl with its
license and credit: in linear light, a channel of brightness L, scaled by
refreshes per CRT frame and a gain (`game.beam_gain`, the Brightness
drop-down: 100 to 40%), stays lit for that many refreshes from when the
beam reaches its line; a refresh shows how much of that falls in it, from
the frame being scanned and the tail of the one before. The original's
third term (the next frame lighting the top edge on a fractional ratio)
is left out: that frame isn't made yet.

It runs over the finished picture (the frame through the TV, at the
window's size: beam_d3d11.jai keeps the last two), before the Esc window
and notifications, which stay steady. It paces the game itself: a CRT
frame every `fph` refreshes, a whole number where the display fits (2 at
120 Hz), else the rate over the console's (2.407 at 144 Hz), the game
ticked on the blank where each starts and the window thread presenting
every blank with that refresh's place in the CRT frame. Fast-forward
turns it off while it runs.

Tested (hidden, on the 144 Hz monitor with the composite TV):
`TOKI_BEAM_SHOTS=1` makes F10 save each refresh of a CRT frame
(beam_K.png): the top, middle and bottom bands lit in turn with bright
parts fading into the next; 720 blanks and 299 game frames per 5 s, the
sound queue steady (its one dry-out was F10's own stall: the frame lock
is held while the pictures are written). **Not checked:** how it looks
and flickers on the real display (the window was hidden), 120/240 Hz,
the brightness choices by eye.

HDR output (to run the masks and the beam at full strength) was looked
at and left for later: neither monitor here has HDR on, so it couldn't be
checked.

## MDEC: the pictures (2026-11-30)

The game's scene pictures are BS stills (MDEC-compressed). libpress's
DecDCTvlc (`0x80086870`) turns them into a run-length stream on the CPU
and stays recompiled; the six functions that drove the MDEC chip are
replaced in `hle/mdec.jai` (hooks.txt has the evidence, read from the
original MIPS):
- `MDEC_rest(0)` `0x800869EC` calls `MDEC_in(0x800CA380, 32)` (command
  0x40000001, the luminance and chrominance quantization tables) and
  `MDEC_in(0x800CA404, 32)` (command 0x60000000, the IDCT table), as the
  original does: the tables come from the game's own data.
- `MDEC_in(buf, words)` `0x80086AE0`: buf[0] is the command, `words` words
  follow; a decode command is decoded at once into a native buffer.
- `MDEC_out(buf, words)` `0x80086B74`: the next `words` (rounded down to
  32) of pixels; the two syncs return 0.
The game's still decoder `0x800536AC` calls DecDCTReset, DecDCTvlc,
`DecDCTin(buf, 2)` (15-bit with bit 15 set), then per 16-pixel column
DecDCTout, DecDCToutSync and LoadImage of a 16 x h strip. Callbacks are
switched off; the movie player (stubbed until P5) is the other user.

The decoder follows DuckStation (Mednafen's model): coefficients times 16
with a bias of 8 toward zero, clamped to -0x4000..0x3FFF, the DC one not
multiplied by the block's scale; the IDCT in two passes of
`(sum + 0x4000) >> 15` with the table divided by 8, **columns first**; a
9-bit wrap and clamp; YCbCr to RGB with `(359*Cr+0x80)>>8`,
`(((-88*Cb)&~0x1F)+((-183*Cr)&~7)+0x80)>>8`, `(454*Cb+0x80)>>8`; 8 to 5
bits **rounded** `(v+4)>>3`, capped at 31. Measured on the main screen's
room picture against DuckStation: truncating to 5 bits left 14,876 of
19,475 pixels a step darker; rows-first 903; columns-first 103 (each a
single 5-bit step); psx-spx's float colour formulas 3,130. The last 103
are open.

**Name entry's background** (cherry blossoms behind Shiori) is decoded
into VRAM (320,256) at its start, faded in as two 15-bit sprites
(brightness 0x6C to 0x80) into the drawing buffer, and at frame ~2954 the
ordering table copies the drawing buffer (0,240) back over (320,256) as
the screen's background from then on.

**A rasterizer bug it exposed:** the Authentic renderer's texture
modulation read `cr = (tr << 3) * r >> 7`, which Jai parses as
`(tr << 3) * (r >> 7)` (shifts bind tighter than `*` and `+`). Every
textured primitive drawn at a brightness below 0x80 came out black, and
above it unscaled; the screens compared in P3 were all drawn at 0x80, so
they matched. Name entry's fade put a black frame into that copy. Fixed
in soft.jai; the native sources have no other multiply or add mixed with
an unparenthesized shift. The album stays pixel-exact with DuckStation.

## P5: sound (2026-11-30)

**What runs where.** libsnd's sequencer and voice allocator stay
recompiled: they keep per-voice register shadows in RAM, and once a tick
`_SsVmFlush` pushes the changed ones to the sound chip. The 20 library
functions that touched the chip (hooks.txt "Sound") are native in
`hle/sound.jai`: each does the original's RAM bookkeeping (translated from
its MIPS) and drives the native voices by meaning. `audio/spu.jai` is the
sampler they drive, `audio/cd.jai` the CD audio, `audio/wasapi.jai` the
output.

- **Voices** (audio/spu.jai): 512 KB of sound RAM, 24 voices: ADPCM with
  the loop flags (filters 0/0, 60/0, 115/-52, 98/-55, 122/-60), 4-point
  Gaussian interpolation with the hardware table (`audio/gauss.jai`: found
  in the DuckStation executable by its property that each index's four
  taps sum to about 0x8000, 512 values consistent across their two
  appearances), pitch and pitch modulation, ADSR as a rate counter
  (DuckStation's model), volume sweeps, noise (psx-spx's timer, since
  2026-12-02), the reverb (psx-spx's formula at 22,050 Hz, work area from
  mBase to the end of sound RAM; its input filtered down and its output
  back up through the hardware's 39-tap filter since 2026-12-02), the
  CD input with its volume and the capture buffers at sound RAM
  0x000/0x400 (the game reads their peak for the speakers' mouth,
  `0x8007C030`), main volume. 737.1 stereo frames per video frame, at the
  frame hook.
- **CD audio** (audio/cd.jai): libcd's streaming read moves the head at
  the drive's speed; each frame the real-time audio sectors it passed that
  match the game's file/channel filter are decoded (XA ADPCM, 4/8-bit,
  mono/stereo, 37.8/18.9 kHz) and resampled to 44.1 kHz as the drive does
  (since 2026-12-02, below); CdlPlay reads Track 2 (CD-DA,
  `vdisc_read_audio`: the cue's second FILE starts at LBA 298500), which
  the game never asks for (below). `--trace-reads` logs each stream's
  start.
- **Output** (audio/wasapi.jai): the default endpoint in shared mode,
  44.1 kHz 16-bit stereo with Windows' converter (AUTOCONVERTPCM), an
  event-driven thread reading a ring the game thread fills; reopened when
  the device goes away. `tkn play --wav FILE` records the mix (dev);
  with it or `--trace-reads`, the game prints at the end how often CD
  audio had a gap and the output ran dry (`[sound]`).

**Three bugs found on the way** (all would have kept it silent):
- `0x800AD310` is `VSyncCallback(func)` (libetc's table +0x14 with slot
  0), not a (slot, func) setter: libsnd's tick `0x80090F40` was never
  registered.
- `ResetCallback` cleared every callback on each call; the real
  `startIntr` `0x800AD410` returns at once while its flag `0x800E2500` is
  set, so _SsInit's ResetCallback after the game's own set-up must not
  clear anything. Now only the first call (until StopCallback) does.
- Uploads: SpuIsTransferCompleted must set the idle flag `0x800DCBF0` back
  to 1 (SsVabOpenHeadSticky refuses while it is 0), and `_spu_FsetRXXa`
  `0x800976AC` (the address arithmetic of SpuSetTransferStartAddr) must
  return the address in 8-byte units, not 0.

**Checked** (in the window, 2026-11-30): the title music plays (the user
heard it on their speakers: "sounds good"); a recording of the title
shows steady levels from the first second (RMS 600-3,000, peaks to
14,000, no clipping), the tick runs 60 times a second and notes key on.
The attract sequence's narrated opening plays two XA streams (file 17
then 18, from LBA 93788); a new game logs XA streams for the album's and
name entry's music and for each voiced prologue line (LBA 275,900 to
281,500), each with sound (RMS 3,600-5,800). The title still goes to the
attract sequence at the same frame as without sound, so the music was not
what it waits for (P3's guess was wrong); the skipped Konami movie is the
likelier difference.

**Shared with the launcher** (2026-12-02): the XA decoder and resampler
are pure functions, `xa_decode_sector(raw, decoder, out)` and
`xa_resample(resampler, ...)`, with their state in `Xa_Decoder` and
`Xa_Resampler`; `decode_xa_sector` keeps the drive's filter and calls
them. The launcher's Music Player uses them (docs/native-app.md "Music
player"). `tkn play --wav` from boot through the narrated attract (70 s)
is byte-identical before and after. `audio_out_start_from(ctx)` and
`audio_out_stop()` let a process without the runtime use the output.
`tick_noise` casts the noise level with `no_check`: a negative level
failed the bounds check in debug builds (release builds behaved the same).

### Pops, and the hardware's filters (2026-12-02)

**Pops.** The user heard the sound "peak and pop" now and then. Two
causes, both measured on a hidden, muted run from boot through the
narrated attract sequence (4,300 frames, `--trace-reads --wav`):
- **The output ran dry** 9 times. The game paces its frames by the PC's
  clock (`pace_frame`) and the sound card plays by its own; nothing kept
  the ring between them filled, so it sat near empty, and a late frame,
  the settings page's pause or the clocks drifting apart left the device a
  burst of silence in the middle of a wave. Now (`audio/wasapi.jai`) the
  render thread waits until `AUDIO_TARGET` (1,800 frames, 40 ms) is queued
  before playing, again after running dry; running dry fades the last
  frame out over 96 frames (2 ms) and starting again fades in; and
  `audio_pace_factor` lengthens or shortens each frame by up to 0.5% so
  the ring stays at that level (its level smoothed over about a second;
  1 while no device plays). After: 0 times in the same run; a 3-second
  pause on the settings page, once (the pause itself, faded).
- **CD audio had gaps**: sectors are decoded once a video frame, so the
  next sector could land after the samples before it ran out; in the
  narration, two frames in thirty began with 562 or 703 of their 737
  frames, and the voice stopped for the rest of the frame. Now a stream
  (`cd_audio_frame`) is held back until one sector (`sector_frames`,
  1,176 to 4,704 frames by format) and `CD_PREBUFFER` (1,500 frames) are
  decoded: 1,500 frames (34 ms) later than before, which the speakers'
  mouth follows too (it reads what is played). The counter (`starved`: a playing stream
  ran short and then went on) gave 0 gaps; with the hold-back at 0 it
  gave 102, so it sees them.
- No sample of either recording reaches full scale (before or after).

**The drive's XA resampling** (`xa_resample`): psx-spx's zigzag
interpolation, seven outputs for every six 37,800 Hz inputs, each a
29-tap filter of the last samples (18,900 Hz samples go in twice), with
the tables read from DuckStation's executable (its second copy of seven
rows of 29 values starting 0, 0, 0, 0, 0, -2, 10, -34: the start of
psx-spx's Table1; each sums to about 0x7400, so the drive's XA is about
0.9 dB below full scale). Which way the taps run was checked with a
1 kHz sine: newest sample first gives a clean 1 kHz at 44.1 kHz (0.11%
residual), the other way 53%. The narration's level went down by about
that (RMS 4,632 to 4,284). The launcher's Music Player uses the same
function.

**The reverb's resampling** (`spu_sample`, `reverb_fir`): the wet input
is filtered down to 22,050 Hz and the reverb's output, with zeros
between its samples, filtered back up with twice the gain, through
psx-spx's 39-tap filter (every other tap zero but the middle 0x4000; the
other half, -1 .. 0x2806, is in DuckStation's executable as 16-bit
pairs). It replaced averaging two inputs and holding each output for two
samples.

**The noise generator** (`tick_noise`): psx-spx's countdown (the step
subtracted each sample, a reload of 0x20000 >> shift, twice if once
isn't enough). The old version counted up by step << shift and took off
0x20000 once a sample, so at the fastest clocks its counter grew without
end.

**Track 2 is never played.** The only CdlPlay in the code is case 3 of
the CD request queue (`0x800455C4`, sending CdControl(3) at
`0x800456A8`); requests come through `0x80045414` (command 3 queues
SetMode, SetLoc and Play), and no call to it anywhere on the disc (the
EXE and every overlay, scanned for `jal 0x80045414`) passes 3: they pass
0, 6, 9, 10, 13, 14 or 0x74. The other direct CdControl calls take their
command from a register: TwinBee's (TT.EXN `0x80142FA4`) is a SetLoc
before a CdRead. So Track 2's two pieces (41 s and 206 s) are for a CD
player; the CD-DA path stays wired but can't be heard in the game.

**Not done:** a sample-level comparison with DuckStation (it has no audio
dump); the sound heard on the user's speakers since these changes (the
runs were muted).

## Movies (2026-11-30)

The game's own player `0x80056BA8 (frames, lba)` now runs recompiled:
KONAMIC3.STR (from the EXE `0x80062C28`, LBA 400, 320x240, 168 frames, 15
fps) at boot and OPENXA.STR (from NAME_ENT.EXN `0x80142D48`, LBA 2080,
288x192, 829 frames, 10 fps) in the attract sequence. Both are 24-bit
(`*0x800B5900` = 1, never written). Per frame: StGetNext, DecDCTvlc
(recompiled), `DecDCTin(vlc, 3)`, `DecDCTout(img, 2880)`; the DMA1
callback `0x8005658C` loads each 16-pixel strip and asks for the next.
It ends at the last frames, on the stream's end, or on a button
(`*0x800E7208 & 0x860`; Start skips it, checked).

Sectors reach it through libcd's streaming library: CdRead2(0x1C0)
installs StCdInterrupt `0x80088210` as the ready callback and `0x8008B630`
as the DMA3 callback; StCdInterrupt files each STR sector into the ring
StSetRing set up (`0x80180044`, 32 slots: a 32-byte header copy whose
first halfword is the status, 0 free / 1 wrap / 2 frame ready / 3 filled
/ 4 held, and 2016 data bytes), and the frame's last sector's DMA3
completion marks the frame ready. Natively:
- **StCdInterrupt and StGetNext are native** (hooks.txt): they wrote CD,
  DMA3 and DMA1 registers inline. Same RAM bookkeeping as the originals;
  the DMA3 completion runs after StCdInterrupt returns, as the interrupt
  would. StGetNext lets a vblank pass when no frame is ready: the player
  polls it in a tight loop with no VSync (up to 0x800000 tries), and the
  drive head only moves at vblanks here.
- **libcd delivers data sectors:** each vblank, every sector the head
  passed in a streaming read goes to the ready callback (real-time audio
  sectors excepted, the drive plays those). CdRead2's stream mode (0x100)
  installs the two callbacks and the "old type" flag `0x80128AE8`;
  CdControl/F/B do libcd's implicit Setloc for Play, ReadN, SeekL, SeekP
  and ReadS with a parameter (table `0x800DC4F0`): the player seeks with
  `CdControl(SeekL, pos)`.
- **MDEC completion:** MDEC_in/MDEC_out run the DMA0/DMA1 callbacks
  (DecDCTin/outCallback) when they finish (`dma_complete`).
- **The display** is captured at the video mode's size, which libgpu's
  PutDispEnv picks from the display rectangle (up to 280 wide: 256, 352:
  320, 400: 368, 560: 512, else 640; over 256 high: 480): the opening's
  288x192 shows as 320x240 with the picture at (16,16)-(303,207), exactly
  where DuckStation shows it.

**Checked** in the window against DuckStation: the Konami logo (the same
dark top in its first frames, the finished logo, then the intro with
Shiori and the flying photos, which the old stub had skipped), and the
opening movie's frames in the same place. Start during the logo skips
it. The XA sound of both plays (`--trace-reads` logs the streams).

## P6: the GDB stub (2026-11-30)

`tkn play/run --gdb PORT` serves the GDB remote protocol on
127.0.0.1:PORT (`native/src/runtime/debug.jai`), the dialect DuckStation's
stub speaks and `tools/emu/gdbstub.py` uses, so the forcers, `text_trace.py`
and `scene.py` run unchanged against the native game. `gdbstub.py` reads
`TOKI_GDB_PORT` (default 2345, DuckStation's); the native runs use 2347.

- **The debug build.** `--gdb` (or `--debug`) builds and loads a second
  `game.dll` in `OUT/debug` (the code hash includes "debug", so each is
  rebuilt on its own). Before every instruction it runs `TK_DBG(pc)`: one
  test of `t->dbg` when nothing is set, else a call to `svc_debug`. The
  memory helpers call `TK_WATCH` while watchpoints are set (`t->dbg & 2`).
  Hooked functions check at their entry. ABI version 3 (`Tk.dbg`,
  `Tk.resume_pc`, `Tk_Api.debug/watch`).
- **Setting pc.** Every instruction in the debug build has a label, and
  each function ends with `L_dbg_resume`, a switch over `t->resume_pc`. A
  client that writes pc at a stop resumes at that instruction if it's in
  the stopped function (the forcers use this to skip a branch). A pc at
  another function's entry is called (`tk_dcall`), with ra as the client
  left it, and the game goes on at ra: in the stopped function, or out of
  it when ra is its own return address. `force_club_welcome.py` does this
  (pc = set_state `0x80042878`, ra = the day handler's epilogue
  `0x800722B4`); before, it stopped as "jump table index out of range".
  Anything else is a bad jump, reported as one (`RECOMP_VERSION` 3).
- **Stops.** A stop blocks the game thread in `debugger_stop` until the
  client continues; the server thread answers packets meanwhile. Attaching
  halts the game at its next instruction; Ctrl-C the same (S02); a
  breakpoint or watchpoint is S05. A watchpoint stops after the access, at
  the next instruction check, with pc there, as DuckStation's does (a
  client reading a watched word after a write sees the new value). Without a debug build a halt waits for
  the next frame boundary, enough for memory reads and writes. Detaching
  clears breakpoints and watchpoints and lets the game run.
- **Packets:** `?`, `g`, `p`/`P` (r0-r31, sr, lo, hi, bad, cause, pc, as
  DuckStation numbers them), `m`/`M`, `Z0/z0` (and `Z1`), `Z2-4/z2-4`,
  `c`, `s`, `D`, `k`, `H`, `qSupported`, `qAttached`.
- **Fixed on the way:** a stop signal left over from the attach halt made
  the next `c` answer at once with a stale stop, so the replies fell out of
  step. `resume()` now clears it and waits until the game really runs.
  `load_game` unloads a DLL it rejects, so a stale one can be rebuilt in
  place (it was locked). The server thread had borrowed the window thread's
  context, so each freed the other's temporary strings: a crash on the
  server thread after minutes of tracing (reported as a 275 MB "stack
  depth", the distance between the two threads' stacks, not an overflow).
  It has its own temporary storage now. `resume()` waited for the game's
  `stopped` flag to go false; when the game resumed and hit the next
  breakpoint at once (`add_text` twice in a row) the flag was true again
  before the server looked, and both threads waited on each other (the
  sweep's "timed out" scenes, and forcers that "never fired"). It waits
  for a resume counter the game thread bumps instead.
- **Cost:** the debug build runs the opening and title at full speed in
  the window; the stack stays as in the normal build (5-6 KB of native
  stack through the opening, checked every second with a print).

Checked: attach, registers and memory; Ctrl-C answers in 0.02 s; a
breakpoint on libsnd's tick (`0x80090F40`) stops once a frame;
`text_trace.py` reads the opening's English text (its 5 strings, the
right callers); `force_event.py` forces Shiori's invitation (record
`46 00 00 00` at `0x800E6924`).

### The scene runner on the native build

`python tools/emu/scene.py run NAME... --native` (or `--all --native`):
per scene a fresh visible `tkn play --gdb 2347` on a copy of the 95/4/23
test card in `native/.build/scene/saves` (never the player's own cards),
GAME START, album 1 and Load pressed (frames 1400, 2000, 2400) and
fast-forwarded to frame 2900; the runner then waits for the album load's
last tty line (`zero 0`): the Sunday-night planning screen, the save
state's point. Then the scene's forcer, keys (`drive.ps1 -Native`,
posted to the native window) and tracer. Traces go to `.emu/trace/native/`
beside DuckStation's in `.emu/trace/`. `tkn play --screenshots DIR` makes
F10 save a PNG there, so `--shots` works too.

- **Keys while the game is held:** a key pressed and released between two
  pad reads (a tap shorter than a frame, or one posted while a debugger
  holds the game) counts for the next read (`input.keyboard_tapped`).
- **Scene length:** the native game runs at full speed while traced,
  whereas DuckStation slows down at each traced string, so the same presses
  cover less of a scene natively. Natively the runner keeps pressing the
  scene's key until the DuckStation trace's length.
- **Stalls:** `tkn play` reports where the game thread is when no frame
  has passed for 5 s and no debugger stop holds it (as `tkn run`'s
  watchdog, without ending the game). A crash report names the module
  (`game.dll` or `tkn.exe`, offsets for `llvm-symbolizer`), the thread
  and, for a thread other than the window's, where it was started. The
  runner keeps each scene's whole log as `.emu/trace/native/tkn_NAME.log`.
- **Driver exceptions aren't crashes.** In the first full sweep 13 of 41
  scenes "crashed" at the same address, `0x7ff85721fe31`, on a thread that
  was neither the game's nor the window's, reading a sign-extended
  pointer: inside the NVIDIA D3D11 driver (`nvwgf2umx.dll +0x17fe31`, on
  its own worker thread). The driver raises and handles access violations
  itself while probing memory; the vectored handler runs before its SEH
  handler and ended the process. On that small stack even the report
  faulted (`tkn.exe +0xbc467`), and `GetModuleHandleExW`/`VirtualQuery`
  returned nothing for the address. Now the vectored handler judges only
  the game thread's exceptions (game.dll's faults, as before); any other
  thread's go to their own handlers, and one nobody handles reaches the
  unhandled-exception filter, which reports it. A fault inside a report
  just exits.

Comparing a scene: the strings in order (`difflib` over the raw bytes),
against a DuckStation trace **of the same build**: the traces in
`.emu/trace/` from before the natural-English rewrite and the Japanese-style
names differ in wording alone ("Yuina" → "Himoo", rewrapped lines), which
looks like a mismatch.
`invite_shiori`: 68 strings on both, 58 in the same order; the rest are the
game's random choices (who arrives first at the zoo, which remark), which
come out differently because loads finish instantly natively (plan risk 3).
Scripted presses can land differently for the same reason: in
`ending_shiori` one of the six ○ presses fell into a load natively and the
letter waited for a seventh (one more ○ and it went on to "In that case,
I'd better hurry.").

**Voiced lines advance by themselves natively** (checked with no presses
in the prologue: a line every 5-7 s, as in DuckStation). How the game
knows a clip ended (found with watchpoints in DuckStation, the same chain
seen natively): the XA set-up `0x80046290` stores the clip at
`0x800B3D70`; `0x8007A6AC` turns it into start and end sectors
(`0x80125D20`/`0x80125D24`, copied to `0x80125D1C` when it plays); the CD
request machine's status byte `0x801255B4` is 4 while playing, and in that
state `0x800460FC` asks `CdControlB(CdlGetlocL)` (retried up to 16 times)
and stores `CdPosToInt` of the header at `0x801255B0`; once a frame
`0x80079E9C` compares it with the end and calls `0x8007AB24(0xB4)`, which
queues a Pause (`0x8004575C`: CdSync, `CdControl(9)`); the status goes 0,
then 2 (`0x80045CBC`), which scene code reads through `0x800460EC` (bit 2,
e.g. NAME_ENT.EXN `0x80144E8C`). Between those it reads the voice level
for the mouth (`0x8007C030`).

**Sweep status (2026-11-30).** Over the 42 catalog scenes, after the
fixes above, every scene traced natively except three whose forcers did
their first step and then waited for a second breakpoint that never came:
`yuko_library`, `walk_nozomi` and `birthday_player`. Not the stub: the
runner pressed only GAME START and album 1, so at "ready" the game was
still on the album screen with slot 1 selected, and the scene's own first
○ did the Load, after the forcer had written. The save then overwrote it
(Nozomi's met flag read `00 00 90 00` at the walk-home check
`0x80072030`: case 0x44 of the day handler's table `0x800B1340` sets
state 0x59 only if bit 1 is set, the previous record isn't 0x28/0x47 and
the low nibble of `0x800E6375` isn't 3). Shiori's walk passed because
her met bit is set in the save. Every earlier native scene was also one
press behind DuckStation's script, which accounts for some of the
mid-scene differences. With the Load pressed and the runner waiting for
it, `yuko_library` traces (127 strings). `birthday_player` then got to
GEKO.EXN but missed its selector: `force_birthday.py` polled RAM every
0.2 s for the overlay's code, and natively the overlay loads at once and
the selector runs before a poll sees it. It now breaks at the overlay
loader (`0x80078FBC`, a2 = LBA) until GEKO or KANGEI loads, then at the
selector, counting a hit once the overlay's code bytes are there; Shiori
brings her present (21 `birthday.json` strings). `walk_nozomi`'s forcer
now fires too (rank 2 at each walk step, as in DuckStation), but its
`--rank` rules act on every hit, so it holds the stub until its timeout
and the tracer never gets in. DuckStation does the same: there is no
DuckStation trace of it either. That's for the catalog to change (rules
that let go), not the port.

**The trip, the ending and the shooter (2026-11-30).**
- `trip_okinawa`: the trip plays natively (the girl menu, Yuina picked,
  her answer; no stops or strays), but its forcer, like `walk_nozomi`'s,
  holds the stub with every-hit rules, so nothing is traced (no
  DuckStation trace either). SHUGAKU.EXN came 70 s in, not 7: with the
  year set to 1997 the native week had a first meeting with Mio (record
  `48 01 01 00`) before the forced day, DuckStation's didn't. The week's
  events come from the random state, which differs (plan risk 3); the
  0x41 record itself (`0x80071FF0`) always calls set_state(0x51).
  `force_trip.py` now waits at the overlay loader too (its RAM poll was
  correct here, only slow).
- The ending: `ending_shiori` (107 strings), then the credits roll, the
  © 1995 Konami picture, the "Album" title, four empty album frames (not
  compared with DuckStation; the test save has nothing collected), and
  ETC.EXN's "Save this Album Mode data to the Tokimeki Memorial system
  file?" and "Choose a file to save to." The ETC.EXN entry fix holds.
- The shooter (`force_state.py 0x90`, TACO.EXN): the title "Stardust
  Symphony EX" and a minute of play with ○ only: textured 3D asteroids,
  shots, explosions, shield and timer in its 512-wide mode, score 48,201;
  the GTE works. □/arrow presses left it for the game's title.
- **The freeze leaving the shooter (fixed).** Once in two exits the game
  stood still for 5 s: `DrawOTag(0x800E909C)` (ordering table 0's top
  entry) found GsSortClear's packet `0x800E6110` linked to itself. The
  shooter's exit routine (TACO.EXN `0x801428DC`: DrawSync, ResetGraph(3),
  GsInitGraph 320×240, then the re-init `0x8005907C`) resets libgs's
  active buffer mid-frame, and the buffer index `0x8011ECA0` with it. When
  the frame before had drawn ordering table 0, the main loop's frame end
  (`0x80043510`: GsSwapDispBuff `0x8009AC20`, GsSortClear `0x8009824C`,
  GsDrawOt) adds the clear packet a second time to the table it already
  heads, which the frame start (`0x800422C8`, GsClearOt on the other
  table) didn't clear: AddPrim makes it point to itself. That's the game's
  own doing: the console's DrawOTag only starts the DMA, which keeps
  sending that fill until the next mode's ResetGraph while the CPU goes
  on, so nothing shows. The native DrawOTag drew it synchronously, 200,000
  times. It now detects a loop (Brent's algorithm, O(1) per entry), draws
  it once round and reports it once (`[gpu] DrawOTag(...): the list loops
  at ...`); verified on an exit that looped: no freeze, the title and the
  album followed.
  Found with **trace points**: `TKN_TRACE_PCS="800422c8,80043510,..."`
  (hex pcs) in the environment of a debug build (`--gdb`) records each hit
  (pc, ra, a0, a1, frame) in a 256-entry ring without stopping, and the
  ring is printed with the loop report (`debugger_dump_trace`). Breakpoints
  and watchpoints there hid the bug: each stop's round trip shifted which
  frame the exit landed on.
`trip_okinawa` hasn't traced yet (its game ended in the driver "crash");
`camp_yuina`, `camp_shiori`, `stage_kintaro` and `ending_shiori` traced in
earlier sweeps but not since the driver fix.
The comparison against DuckStation waits for baselines of the current
build: `--build b6 --state .emu/savestates_backup/b6_sunday_0423.sav` is
byte-identical to it; the old traces are kept in `.emu/trace/pre_b6/`.

**ETC.EXN's entry was missing** (the save prompt after the credits: an
indirect call to `0x80142974`, "isn't a known function"). The EXE's
per-mode switch builds it as `beq v1, 0xC2, case` with `lui t0, 0x8014` in
the delay slot and `addiu t0, t0, 0x2974` at the case, so the analysis's
lui/addiu pairing (straight-line only) missed it; states 0xC3 and 0xC4
(`0x80145A6C`, `0x8014636C`) the same. A lui in a branch's delay slot now
also pairs with an addiu at the branch target; ETC.EXN gains its 0xC2
entry and about 40 functions it reaches. The code hash now includes the
generator's `RECOMP_VERSION` (2), so a generator change rebuilds
`game.dll` by itself.

### P6: the whole catalog compared (2026-12-02)

Every run hidden and muted, on both sides (the user shares the desktop):
`tkn play --hidden` never shows its window (keys still arrive as posted
messages; a hidden window's Present returns at once, so the loop sleeps
8 ms instead of drawing) and `--mute` releases each WASAPI buffer as
silence (`AUDCLNT_BUFFERFLAGS_SILENT`), so the sound keeps its pace;
`launch_state.ps1 -Muted` sets DuckStation's `OutputMuted`.
`scene.py ... --hidden --mute` passes both (testing.md "Running the
emulator hidden"). The sweeps used a release `tkn.exe` copied to
`native/.build/p6bin/` and named by `TOKI_NATIVE_TKN`, so another
session's rebuild of `native/.build/bin/tkn.exe` couldn't change it
mid-sweep.

- **A crash in the stub, only in non-release builds.** A sweep with a
  debug `tkn.exe` crashed every scene at the forcer's first `g`: "Cast
  bounds check failed ... Site is native/src/runtime/debug.jai:209"
  (`hex_u32le`'s `cast(u8)` of a whole register). It now truncates
  (`cast,trunc`); release builds don't check casts, which is why the
  earlier sweeps passed.
- **Forcers that hold the stub now ride.** `walk_nozomi` and
  `trip_okinawa` act on every hit, so the tracer never got in; their
  forcers now trace the text themselves (`text_trace.ride`, the scenes'
  `"rides": true`, testing.md "Forcers that ride"). Both traced on both
  sides.
- **The trip's destination is forced.** It's the day-1 menu pick, so the
  scene's presses chose Okinawa on DuckStation and Kyoto natively, where
  the trip started 66 s later (an extra day before the forced record).
  `force_trip.py --dest 1` sets it (v0 at `0x801381D0`, game-internals
  6y); natively 116 of the 117 strings drawn then matched DuckStation's
  in order (the native run ended earlier in the trip).
- **TwinBee's ranking screen was grey.** TT.EXN draws its backdrop as a
  `0x61` packet (a flat 256x232 rectangle, colour `0x00A6C1`) and its
  panel and edges as `0x63`/`0x61`, all with bit 0, the "raw texture"
  bit, set. The hardware ignores that bit on an untextured rectangle;
  `draw_rect` replaced the colour with the neutral 128 whenever it was
  set, so they came out (16,16,16) grey, the panel invisible on it.
  Found by stopping at DrawOTag (`0x8009CB9C`) through the stub and
  decoding the ordering table from RAM. Now only a textured rectangle
  takes it (as `draw_polygon` already did); the screen matches
  DuckStation (cyan backdrop, translucent teal panel, yellow edges).

**Results.** DuckStation baselines of the b6 build (`--build b6 --state
.emu/savestates_backup/b6_sunday_0423.sav`; its Track 1 has CRC32
`5a2dcdd1`, the patched CRC in `app/data/english.tkp`'s header then, so
it was the current English build; since the mouse's L/R labels the
header says `45cc2f1e`, four bytes in the EXE and ETC.EXN apart) for all 49 scenes, then the native runs, then
`tools/emu/compare_traces.py` (testing.md "Comparing two traces"):
- **0 crashes, stalls, loop reports or stray accesses** over all 49
  scenes' native logs (`.emu/trace/native/tkn_NAME.log`).
- About 3,950 of DuckStation's strings were drawn natively in the same
  order; **all of them at the same x, y and attribute** except two of
  the museum's choice options, one row apart: that choice list is
  shuffled.
- Scenes at 100%: `prologue`, `yuina_walk1`, `yuko_library`,
  `walk_shiori`, `birthday_shiori`, `christmas`, `sickbed`,
  `festival_shiori`, `sports_day`, `ending_shiori`. Most others are at
  92-99%. Every string missing in order was read with `--diff` and is the
  game's random state or a press landing elsewhere (plan risk 3: loads
  finish instantly natively): which of Mio's first meetings plays
  (handkerchief or book, `week`, `meet_yuko`, `date_themepark`), Mira
  late or on time (`date_mira_zoo`), the place Shiori proposes
  (`invite_shiori`), whether Mio was met before the festival (so in
  `stage_romeo` she's in the Drama Club natively, 56%), battle damage
  and the aliens' random symbols (`yuina_walk7`, `battle`), and the
  sports day's "Sports" banner, drawn before the native tracer attaches.
  None is a wrong string.
- `stage_kintaro`'s seven "runs off screen" warnings come on both sides:
  the stage show's lines are padded with full-width spaces
  (`tools/prefixed_lines.py`), which the check counts.
- **On screen** (`--shots`, the same scenes on both sides): the sports day
  spoon relay and borrowing race (their instruction cards, then the
  racer, who doesn't move with ○ alone), the three-legged race with its
  ひだり/みぎ bubbles through to the following weeks, the goldfish pool
  (state 0x82, drawn over the main screen as on DuckStation), the
  trip battle (state 0x81: the alien, Fight/Guard, damage lines, then the
  title), TwinBee (title, play, game over, the ranking) and the shooter
  (asteroids, the boss, the stage's end).
- **The album after the credits:** what looked like "four empty album
  frames" is the "Album: The Pleasant Daily Life" title held while the
  scene's presses go on, with Shiori's picture under the tree between;
  DuckStation shows the same frames at the same presses.

Not done: the polite Three-Legged Race card and other minigame branches
(the forcers reach one each), the battle's other enemies.

## P7: removed (2026-11-30)

P7 began with native text: in the D3D11 high-resolution renderer the
game's 12x12 bitmap glyphs were replaced by a real font (an SDF atlas of
Kosugi Maru, with the game's kanji), sharp at any scale. It worked on
screen (weekly thoughts, Yuko's staff room, the album values). The user
then asked for everything that makes the game high resolution to be
removed, so the native text, the high-resolution renderer (P3's
`hw.hlsl` replay of each frame's drawing record at N times the
resolution, F2/F3) and their options are gone; the CRT display stays, over
the Authentic picture. The native-text code was never committed; the
renderer is in the history up to `2e9bdc4`.

What it showed about the game, for anyone who returns to it:
- add_text `0x8004E788` can be observed without changing it: its string
  (a3), the first glyph slot (`u16 0x800B3F62`), the advance
  (`0x800B3F6A`) and the entry count (`u8 0x800B3F60`, 0 = the list
  starts again). Dialogue callers are the patch hook's ranges
  (`tokipatch/renderer.py` DIALOGUE).
- The glyph sprites are `SPRT_16` (0x7C/0x7D), 4-bit, texture page x
  0x300/0x340/0x380 at y 256 (the glyph cache's three columns), u =
  0x80 + 16·(slot & 7), v = 2·(slot & 0x78); CLUT x 0x110 is the shadow
  (+1,+1), the ink is the text CLUT's entry 1.
- Kosugi Maru, DotGothic16 and M PLUS Rounded 1c all run wider than the
  patch's proportional letters, so a dialogue line in any of them had to
  be squeezed to the game's own line width (its slots up to the last
  inked column of the last glyph) to stay inside the box.

## macOS (2026-12-03)

Decisions with the user:
- **Apple Silicon and Intel Macs**, macOS 13 or later, released as two
  separate builds (never a universal binary). Each launcher builds the
  player's game for its own CPU.
- **The player's game is compiled with Xcode's command line tools only**
  (`xcrun clang`, ld64). Missing tools: the launcher offers `xcode-select
  --install`. No compiler download on macOS.
- **Ad-hoc signed `.app` in a zip** for now, no notarization. A notarized
  app would need the hardened runtime, whose library validation refuses
  to `dlopen` a locally linked `game.dylib` without the
  `com.apple.security.cs.disable-library-validation` entitlement.

Phases and their state: NEXT_STEPS.md "Port the launcher and the PC
version to macOS". The launcher side is in docs/native-app.md "On macOS",
and how to test on a Mac in testing.md "Testing on macOS". As of
2026-12-03 everything the Windows version does runs on macOS (M0–M5):
building, playing, the CRT and beam simulator, the Esc window, save
states, controllers, the GDB stub. **Still to do:** a frame-by-frame
comparison with the Windows build, real gamepads, the beam on a 100+ Hz
display, an Intel Mac's GPU, and a Windows build of the shared changes.

**Building the game on macOS (M3, 2026-12-03).** `recompile.jai` makes
`game.dylib` in place of `game.dll`, for the CPU the launcher or `tkn`
itself runs on (`MACOS_TARGET`: `arm64-apple-macos13` or
`x86_64-apple-macos13`):
- **The tools.** `find_toolchain` runs `/usr/bin/xcode-select -p` first:
  with no developer tools, `xcrun` and `/usr/bin/clang` open macOS's
  "install the tools?" dialog by themselves. Then `xcrun --find clang` and
  `xcrun --sdk macosx --show-sdk-path` (passed as `-isysroot`). Missing
  tools: `install_toolchain` runs `xcode-select --install` (macOS's own
  install dialog) and the build stops with a message to try again after.
  Xcode's clang works as well as the Command Line Tools'.
- **Compile:** `clang --target=MACOS_TARGET -O2 -ffreestanding -fno-builtin
  -fno-stack-protector -fno-strict-aliasing -fvisibility=hidden -w -g -c`,
  objects `obj/*.o`. The entry points are `TK_EXPORT` (`tk_runtime.h`:
  `__declspec(dllexport)` under `_WIN32`, else visibility default).
- **Link:** `clang -dynamiclib -nostdlib -lSystem
  -Wl,-install_name,@rpath/game.dylib` to `game.dylib.new`, then renamed
  over `game.dylib` (a loaded, signed library must not be rewritten in
  place). ld signs it ad hoc. The game's code imports nothing (`nm -u` is
  empty on both CPUs).
- **The code hash** also covers `MACOS_TARGET`, and the build writes it to
  `game.hash` beside the library; `game_build_state` reads that file
  instead of loading the library. The launcher builds into
  `~/Library/Application Support/TokimekiNative/build/arm64` or
  `/x86_64`, so the two builds never overwrite each other.
- **Loading** is `dlopen(RTLD_NOW | RTLD_LOCAL)` and `dlsym`
  (`library_open`/`library_symbol` in `runtime.jai`).

`tkn` builds on macOS too (`jai native/build.jai`; under `arch -x86_64` for
Intel, same output path). `tkn build`, the headless `tkn run` and, since
M4, `tkn play` work.

**Checked (2026-12-03):** `tkn build` from the real disc on arm64: 25
modules, 32 C files, 45 s (34 s compiling, 4 jobs); exactly the twelve
`tk_*` symbols exported, no imports, ad-hoc signed. The x86_64 `tkn` under
Rosetta built an x86_64 `game.dylib` the same way (48 s). `tkn run
--frames 1500` played the attract sequence headless on both; frame 1500
is **byte-identical** on arm64 and x86_64. `native/tests/recomp_test.jai`
passes on macOS. **Not checked:** a build started from the launcher's
window, the Command Line Tools install path on a Mac without them, a
frame-by-frame comparison with the Windows build (M4).

What the generated C needs on macOS, checked with Apple clang 21 on
snippets (2026-12-03):
- **`-fno-strict-aliasing`.** RAM and the scratchpad are `u8*` read
  through `*(u32*)`/`*(u16*)` casts (`tk_runtime.h`). Clang turns strict
  aliasing off by itself for `x86_64-pc-windows-msvc` (the driver passes
  `-relaxed-aliasing`) but not for Darwin, where the IR carries TBAA: a
  store of one width followed by an overlapping load of another could be
  reordered. Silent miscompilation, so the flag is required there.
- `__declspec(dllexport)` is an error ("'__declspec' attributes are not
  enabled"): exports need `__attribute__((visibility("default")))`, with
  `-fvisibility=hidden` for the rest.
- `-mno-stack-arg-probe` is an error on Darwin; a 16 KB frame emitted no
  `___chkstk_darwin`.
- `musttail` (a `j` to another function) compiles to a plain branch on
  arm64 at -O0 and -O2.
- Nothing else is x86-specific: no SIMD, `#asm`, `setjmp`, `rdtsc` or
  `cpu == .X64` test anywhere in `native/` or `app/src`. Integer types and
  the `Tk`/`Tk_Api` layout are the same under LP64.

What the runtime needs:
- The game thread's 256 MB stack must be asked for with
  `pthread_attr_setstacksize`: Jai's `Thread` gives 512 KB secondary
  stacks. The save-state restart ends its thread with `pthread_exit`.
- A loaded, signed Mach-O must never be overwritten in place (the process
  can be killed for an invalid signature): link to a temporary name and
  rename. `dlclose` may not unload, so the launcher should read the build's
  code hash from a file beside the library, not by loading it.
- The crash and stall reports read x64 `CONTEXT`s; on macOS they become a
  signal handler on `sigaltstack` and Mach thread state, per CPU.
- The CoreAudio render callback runs on a thread Jai didn't create: it
  pushes its own context ("Shared contexts crash threads") and allocates
  nothing. On arm64 the ring's read and write positions need acquire and
  release ordering.
- `crt.hlsl` relies on `Load` outside the texture returning 0; in Metal
  that read is undefined, so the MSL clamps or samples with
  `clamp_to_zero`.
- On Intel Macs, Metal textures can't use shared storage: they're
  *managed* (one path on both CPUs), filled with `replaceRegion` and read
  back after a blit's `synchronizeResource` (the launcher's `metal.jai`
  does this since M1).
- Since M1 (2026-12-03) the runtime's shared files compile on macOS:
  `native/src/platform/win32_posix.jai` gives the few Win32 calls they make
  (events, semaphores, threads, waits, the performance counter, FILETIME)
  under the same names. Its `CreateThread` honours the stack size and asks
  for the `USER_INTERACTIVE` QoS class (the performance cores).
- `settings.ini` keeps Windows key codes; the macOS window layer
  translates `kVK_*` to them, so the file and remapped keys are portable.

**Playing on macOS (M4, 2026-12-03).** `tkn play` and the launcher's
`--play` show the game in a window, with sound and the keyboard and mouse:
- `platform/game_window_macos.jai`: an `NSWindow` whose view hosts the
  presenter's `CAMetalLayer`, on the main thread (AppKit's rule). Sizes are
  in points (N times 240 lines is N times 240 points, so a Retina display
  shows the same window size); `width`/`height` and the mouse are in the
  drawable's pixels, which `display.jai`'s pointer maths expects. Keys go
  through `mac_keys.jai` (`kVK_*` to Windows virtual-key codes, shared with
  the launcher) to `key_buttons` and the hotkeys; Shift, Control and
  Option count as keys (by their flag). F11 or Ctrl+Cmd+F (and View ▸
  Enter Full Screen): fullscreen in its own Space; F10 a screenshot; Cmd
  keys belong to the menu (Cmd+Q and the close button quit as the Esc
  window's Quit does, cards written first). Losing the keyboard focus
  releases every key. A manual resize is kept for the next start
  (`window_w`/`window_h`, in points on macOS); a timer keeps presenting
  while AppKit runs its live-resize loop.
- `render/present_metal.jai` + `present.metal` (`present.hlsl`'s twin,
  compiled at startup): the frame into a managed 1024x512 BGRA texture with
  `replaceRegion`, drawn 4:3 letterboxed with point sampling; `nextDrawable`
  waits for the display. `save_window_picture` draws the same offscreen and
  reads it back. `TOKI_WINDOW_SHOT_FRAME=N` (development, with
  `--screenshots DIR`) saves the window's picture once the game reaches
  frame N, since a test can't press F10 or capture the screen without the
  Screen Recording permission.
- `runtime/crash_posix.jai`: a crash (SIGSEGV, SIGBUS, SIGILL, SIGFPE,
  SIGTRAP) is reported from a `sigaltstack` (one per thread: the game
  thread sets its own) with `write(2)` only: the place and the return
  addresses up the frame-pointer chain as `game.dylib +0x…`/`tkn +0x…`
  with the nearest symbol (`dladdr` finds the generated `f_8005…` names),
  then the guest registers; exit code 5, as on Windows. The stall report
  suspends the game thread, reads it with `thread_get_state`
  (`ARM_THREAD_STATE64` or `x86_THREAD_STATE64`) and walks its frames.
- `audio/coreaudio.jai`: the four-character codes are written as numbers:
  Jai's compile-time evaluation of the shifts gave wrong values (117 for
  `'auou'`), so the default output unit wasn't found.

Left for M5 at the time: the CRT display and the beam simulator, the
Esc window, gamepads, the GDB stub, and following the display's refresh.
They're done since (next paragraph).

**Checked (2026-12-03):** release `tkn play` on arm64 and the x86_64 build
under Rosetta, and the release launcher's `--play`, each from the real
disc: 300 frames every 5 s (`TOKI_FRAME_STATS=1`), no sound dry-out after
the start; the window's picture at frame 900 (1920x1440 on a 2x display)
the attract sequence's frame, 4:3 and the right way up. A debug launcher is
too slow for the game (20 ms frames), as on Windows. A sampled run: the
game thread works about 3.5 ms a frame and sleeps the rest. A stall report
(forced in a scratch build) and a crash report (SIGSEGV sent to the
process) printed as described. `check_windows.jai`: 0 errors. The user then played it on the Mac and
confirmed it works (the individual keys and window actions tried weren't
reported). **Not checked:** a frame-by-frame comparison with the Windows
build.

## Testing

- `tools/native/survey.py` must keep running cleanly on the extracted disc.
- `native/tests/recomp_test.jai`: branch and return delay slots, jal with
  its argument in the delay slot, a GCC jump table, lwl/lwr/swl/swr,
  div/divu by zero and INT_MIN / -1, mult, sltiu/slti with -1, sra/srav,
  the load delay slot, `j` as a tail call, a BIOS stub, jalr. Needs the
  build tools (installed, PATH or `TKN_CLANG_DIR`).
- `app/tests/engine_test.jai` covers `patch_one_sector` (plain, refused,
  grown-file copy); the CLI's `--verify` proves the patcher still writes
  the reference English track (its patched CRC32 is in the bundle's
  header: `45cc2f1e` on 2026-12-02 after the mouse's L/R labels,
  `5a2dcdd1` earlier that day after the natural-English rewrite;
  6ab6f5dc on 2026-11-30).
- From P2 on: DuckStation is the reference. The native build speaks
  the GDB protocol `tools/emu/gdbstub.py` uses (P6), so the forcers,
  `text_trace.py`, `scene.py`, `trace_reads.py` and `ram_census.py` run
  against both.

**Everything else in the PC version on macOS (M5, 2026-12-03):**
- **CRT display** (`render/crt_metal.jai` + `crt.metal`, `crt.hlsl`'s
  twin): the same nine passes into RGBA16F targets, each its own render
  encoder on the presenter's command buffer; the last into the drawable
  (BGRA8) or an RGBA8 target (the Live Preview). The constants, the colour
  matrix and the picture's size moved from `crt_d3d11.jai` into
  `crt_looks.jai` (`crt_constants`, `crt_color_matrix`,
  `crt_picture_size`), so both backends compute them the same way.
  Translation rules, each needed for the same picture:
  - `Texture2D.Load` outside the texture returns 0 in HLSL and is undefined
    in MSL: an `ld()` helper bounds-checks every load.
  - The BORDER sampler is `address::clamp_to_zero`; `ddy` is `dfdy`.
  - Vector ternaries are `select()`.
  - The noise hashes use `precise::sin`, so fast-math doesn't change them.
  Check a `.metal` file offline with
  `xcrun -sdk macosx metal -c FILE -o /dev/null`; the game compiles the
  source at startup (`newLibraryWithSource`), so players need no tools.
- **Beam simulator** (`render/beam_metal.jai` + `beam.metal`, Blur
  Busters' MIT header kept): two private BGRA8 pictures at the window's
  size, this refresh's band of them drawn into the drawable.
  `TOKI_BEAM_SHOTS=1` with F10 saves each refresh, as on Windows.
- **Following the display** (`platform/display_link_macos.jai`): a
  `CVDisplayLink` for the window's display gives `pacing.jai` its blanks.
  Its callback runs on CoreVideo's thread with no Jai context, so it only
  calls `SetEvent_c` (`win32_posix.jai`, `#c_call`). Every 60 frames
  `display_output_check` looks at the window's display (`NSScreenNumber`);
  when it changes, `pacing_set_output` gets the new one, as Windows does
  with `IDXGIOutput`.
- **Overlay** (`render/overlay.jai` shared, `overlay_d3d11.jai` /
  `overlay_metal.jai` + `overlay.metal`): the state, the glyph atlas, the
  layout of the notification, the fast-forward badge and tkn's Paused card
  are shared.
  - Each backend draws the vertex list and rasterizes glyphs
    (`ov_raster_glyph`): GDI's `GetGlyphOutline` on Windows, CoreText
    (`CTFontDrawGlyphs` into a grey `CGBitmapContext`, font smoothing off)
    on macOS, from the same embedded M PLUS Rounded files.
  - `Game_Menu_Hooks` takes neutral types: `Overlay_Target` (D3D11 device,
    context and RTV; Metal device, queue, command buffer and drawable
    texture) and `Os_Event` (a window message, or an NSEvent).
  - On macOS the game view gives every key and mouse event to
    `overlay_event` first. While the window is open the Cmd keys go there
    too (copy and paste in Notes), except Ctrl+Cmd+F.
  - The launcher's Esc window (`game_menu.jai`) passes NSEvents to
    `window_macos.jai`'s `input_handle_event`, which runs the launcher
    view's handlers as if the game's view were its own.
  - The cursor is the app's on macOS, so the `cursor` hook sets it and
    returns null.
- **Controllers** (`input/input.jai`'s macOS branches):
  - IOKit's HID manager matches joysticks and gamepads (usage page 1,
    usages 4 and 5; no Input Monitoring permission is needed for those) on
    the main run loop, which the window's pump runs.
  - Each pad's input reports go to the same parsers. IOKit's reports start
    with the report ID byte, as Raw Input's do.
  - A generic pad is read element by element (buttons 1–12, X, Y, the hat)
    with `IOHIDDeviceGetValue`.
  - The Switch Pro's USB handshake goes out with `IOHIDDeviceSetReport`.
  - Microsoft's pads are skipped there: Xbox pads come through the
    GameController framework (`extendedGamepad`, polled each pump on the
    main thread, A bottom, B right), as XInput does on Windows.
- **GDB stub**: `debug.jai`'s BSD-socket branch (from M1) ran for the first
  time: `tkn play --gdb PORT` builds the debug `game.dylib` (about 25 s).
- **Development aid:** `TOKI_WINDOW_SHOT_WITH=menu|notify` with
  `TOKI_WINDOW_SHOT_FRAME=N` opens the Esc window (the game pauses) or
  shows a notification at frame N; the window's picture is taken half a
  second later.

**Checked (2026-12-03), every run muted, from the real disc:**
- **Pacing:** release `tkn` locks to the 60 Hz built-in display
  ("[pacing] display 60.0 Hz: the game follows it"; 300 blanks and 300
  frames every 5 s, the sound queue steady).
- **CRT:** window pictures (1920x1440) of `trinitron`, `tv` (composite)
  and `pvm` look like the Windows ones.
- **Beam simulator:** its three refreshes at 2.4 refreshes a frame,
  through a forced call: the lit band top, middle, bottom. This Mac's
  display is 60 Hz, so the simulator can't run live here.
- **Overlay:** tkn's Paused card and a notification ("TV Japanese TV,
  composite").
- **Esc window:** the launcher's `--play` with Game Properties over the
  paused game (TV tab, composite and Trinitron). A temporary test posted a
  synthesized click to the game's own window (`sendEvent:`, never to the
  focused window) on the Notes tab: it opened, listing a scratch Desktop
  folder's note with its text.
- **Live Preview:** the launcher's Live Preview on the composite TV
  (screenshot).
- **GDB stub:** connecting stopped the game; registers and memory read; a
  breakpoint hit three times (`S05`); Ctrl-C stopped the running game; the
  game ran on after a detach.
- **Controllers:** with none connected, the HID manager opens quietly.
- **x86_64 under Rosetta:** the PVM with a notification in `tkn`, and
  Game Properties on the Trinitron in the launcher.
- `check_windows.jai` 0 errors, `crt_test` and `settings_test` pass.

**Not checked:**
- any real gamepad (none at hand): the DualSense over USB and Bluetooth,
  an Xbox pad, the Switch Pro's handshake, a generic pad's element
  mapping, and whether the GameController framework leaves Sony pads'
  HID reports to the HID manager;
- the Esc window with a real mouse and keyboard (typing, dragging the
  sliders, the drop-downs, Cmd+C/V);
- the beam simulator live (it needs 100 Hz or more: a ProMotion display);
- a display change while playing;
- the Windows build of the shared changes (`overlay.jai` split,
  `crt_d3d11.jai` on `crt_looks.jai`'s helpers, `game_menu.jai`, the
  Live Preview, `input.jai`), which has only been type-checked.

## Linux (2026-12-03)

Decisions with the user: **X11 and Wayland from the start**, picked at run
time (Wayland when `WAYLAND_DISPLAY` is set, `TOKI_VIDEO=x11` forces X11);
**Vulkan** for drawing; **ALSA** for sound. Every system library (Vulkan,
X11, Wayland, xkbcommon, libdecor, ALSA, D-Bus) is opened with `dlopen`,
so one x86-64 binary runs on any distro with glibc 2.34 or later: `readelf
-d` lists only `libc.so.6` for `tkn`, the launcher and the CLI (FreeType
is linked in statically by Jai's module). Milestones L0–L6 are on the
`linux-port` branch; the launcher side is in docs/native-app.md.

### Building the game on Linux (L1)

`game.so` is compiled with the system's C compiler: `$TOKI_CC`, then
`clang` and the versioned `clang-NN` on `PATH` (newest first), then `gcc`
and `cc`, each kept only if a test compile of `__attribute__((musttail))`
passes (`recompile.jai` `find_toolchain`). clang has it; GCC only from 15
(gcc 13 is refused). Without it every guest `j` to another function would
grow the stack. Linked
`-shared -nostdlib -lc -Wl,-z,defs`, written as `game.so.new` and renamed
over `game.so`, with `game.hash` beside it. With no compiler, the launcher
shows the distro's install command (from `/etc/os-release`); it never runs
`sudo`. SteamOS and immutable distros, where a package can't be added,
aren't supported yet (a pinned toolchain download is follow-up work).

### Playing on Linux (L4)

| File | What |
|---|---|
| `native/src/platform/game_window_linux.jai` | The window's shared part: picks the backend, sizes (logical pixels × scale), fullscreen (F11, saved), mouse mode, hotkeys, cursors, `TOKI_WINDOW_SHOT_FRAME`. Backends call its `gw_*` hooks with evdev key codes, which `linux_keys.jai` turns into Windows VKs by position (`settings.ini` stays portable). |
| `native/src/platform/linux/game_x11.jai` | X11: the window manager's own frame, `_NET_WM_STATE_FULLSCREEN`, `_NET_WM_BYPASS_COMPOSITOR`, XIM text, detectable auto-repeat, `_NET_WM_PING`, `Xft.dpi`, the screensaver suspended (XScreenSaverSuspend), startup notification. |
| `native/src/platform/linux/game_wayland.jai` | Wayland: xdg-shell; the compositor's frame through xdg-decoration when offered (KDE, sway, Hyprland), else libdecor's (GNOME, weston; `libdecor-0.so.0` with `dlopen`, `TOKI_LIBDECOR=0` turns it off), else none. Fractional scale with viewporter, else the integer buffer scale. xkbcommon keys with compose, **key repeat done here** (from `repeat_info`: Wayland doesn't repeat). wp_cursor_shape or the cursor theme. idle-inhibit while shown. `XDG_ACTIVATION_TOKEN`. |
| `native/src/render/present_vulkan.jai` | The presenter: the 1024x512 BGRA frame texture filled through a per-frame staging buffer when the game made a new frame, `present.hlsl` as SPIR-V, letterboxed 4:3 with point sampling, then the overlay. FIFO swapchain, rebuilt on resize or out-of-date; two frames in flight. `save_window_picture` draws the same into an offscreen image. |
| `native/src/render/overlay_vulkan.jai` | The overlay (notifications, badges, tkn's Paused card, and the launcher's Esc window through `game_menu_hooks`), `overlay.hlsl` as SPIR-V, glyphs by FreeType (`FT_LOAD_TARGET_LIGHT`, like CoreText's shapes) from the embedded fonts. |
| `native/src/input/input.jai` (Linux branch) | Gamepads through **evdev**, not hidraw: the kernel's drivers already give buttons by position (`BTN_SOUTH` is the bottom face button on every pad), and the logged-in user can read joystick nodes (uaccess) with no udev rules. inotify on `/dev/input` for hotplug; Sony pads' motion-sensor nodes skipped (`INPUT_PROP_ACCELEROMETER`); `SDL_GAMECONTROLLER_IGNORE_DEVICES(_EXCEPT)` honoured, so Steam Input's virtual pad doesn't double the real one; hats, `BTN_DPAD_*`, the left stick, and analog triggers for pads without L2/R2 buttons (Xbox). |

Things that matter:
- **A FIFO present blocks while a Wayland window can't be seen**
  (minimized, on another workspace): Mesa waits for the compositor. So
  `present_frame` presents only after the last present's frame callback
  came back (`gwl_can_present`), and `game_window_pump` waits up to 8 ms
  for it, so the loop neither blocks nor spins.
- **On Wayland, presenting maps the window.** `--hidden` (tests) never
  presents at all; window pictures are drawn offscreen.
- **The swapchain image's layout change from UNDEFINED** must wait at
  `COLOR_ATTACHMENT_OUTPUT` (the stage the acquire semaphore is waited at),
  not `TOP_OF_PIPE`, or the transition can run before the image is
  acquired (`vk_common.jai`'s `vk_barrier`).
- **The first pointer position after entering isn't a move**: the window
  may appear under the pointer, and counting the jump from (0, 0) switched
  the game to the PlayStation Mouse at once.
- The launcher hands the game an activation token for the click on Play
  (`XDG_ACTIVATION_TOKEN` from xdg-activation on Wayland, a
  `DESKTOP_STARTUP_ID` with the click's time on X11), so focus-stealing
  prevention lets the game's window come to the front.

### The CRT, the beam simulator and frame pacing on Linux (L5)

| File | What |
|---|---|
| `native/src/render/crt_vulkan.jai` | The CRT display: `crt.hlsl`'s nine passes (the same source as Direct3D's, compiled to SPIR-V) into RGBA16F targets, the screen pass into the caller's BGRA8 or RGBA8 image. Every pass is its own dynamic rendering in the caller's command buffer; each target's layout is tracked and moved between drawing and reading around its pass. The constants go into an 8-slot uniform ring (256 bytes a slot). |
| `native/src/render/beam_vulkan.jai` | The beam simulator: two BGRA8 pictures at the window's size (the game's frame through the TV, the newest and the one before) and `beam.hlsl`'s band per refresh. |
| `native/src/platform/display_output_linux.jai` | The vertical blank for `pacing.jai`, as a clock (below). |
| `app/src/ui/desk/apps/crt_preview.jai` (Linux branch) | The launcher's Live Preview: the CRT passes in their own command buffers (`vk_async_begin`/`vk_async_submit`, `vk_common.jai`), submitted on the UI's queue before the frame that shows the target. The queue's order and the target's barriers keep them in turn. |

- `crt.hlsl` and `beam.hlsl` needed no change. Their constant buffers are all
  `float4`s (the beam's four floats), so SPIR-V's std140 layout is the same
  as Direct3D's packing. Their out-of-range `Load`s read 0 because the
  device has `robustImageAccess`.
- **There is no "wait for the vertical blank" call on Linux**, so
  `Display_Output` is a clock. It holds the display's period and the time
  of one blank, and `display_output_wait_blank` sleeps
  (`clock_nanosleep`, absolute, `CLOCK_MONOTONIC`) until its next tick.
  - **The period on Wayland** is the compositor's own: wp_presentation's
    `refresh`, else the `wl_output`'s mode.
  - **The period on X11** is XRandR's mode of the CRTC under the window's
    centre: the dot clock over the totals, the exact rate. Xwayland's
    reads 59.886 Hz, and the clock measured 59.886.
  - **The phase on Wayland** comes from each present's wp_presentation
    feedback. weston's clock is `CLOCK_MONOTONIC_RAW`, so its times are
    converted to `CLOCK_MONOTONIC`.
  - **The phase on X11** isn't known: X gives a Vulkan client no blank
    times. The FIFO swapchain still shows each frame on its own refresh,
    since the rate is the display's.
  - `display_output_check` follows a change of display or mode about once
    a second.
  - With no rate (sway's headless output has none unless given a mode;
    `tools/linux/session.sh` sets 60 Hz), the game keeps the console's
    clock.
- `TOKI_BEAM_SHOTS=1` and F10 save the beam's refreshes, as on Windows.

**Testing without the disc:** `native/tests/window_test.jai` opens the
real window, presenter and overlay with a synthetic frame (colour bars).
It reads the window's picture back and checks:
- the bars 4:3 with point sampling;
- a notification's antialiased text;
- every TV through the CRT, lit and changed;
- the beam simulator's three refreshes at 2.4 refreshes a frame, each
  lighting its own band;
- the pacing thread measuring the display's rate;
- fullscreen and back.

With
`input` it waits 20 s for a driver's events (Down as the D-pad, F11 twice,
Esc opening the Paused card and a click closing it, pointer moves); with
`hidden` it checks nothing is shown or presented. It runs only in a
private session (`tools/linux/session.sh`), never on the desktop in use.
