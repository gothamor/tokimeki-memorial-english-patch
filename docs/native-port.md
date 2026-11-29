# The native PC port (`native/`)

A native Windows program that runs the English game: **no emulation**.
The game's MIPS code is recompiled into C on the player's own PC; what it
asks of the PlayStation's libraries and BIOS is answered by native code
written in Jai. Direct3D 11 on Windows now; Vulkan (Linux) and Metal
(macOS) later, behind the same split as `app/`.

Status: **P0 (research) under way** (2026-11-30). Nothing under `native/`
exists yet. The phases are below; update the status table as they move.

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
- **Two renderers, chosen by the player:** *Authentic* (CPU, pixel-exact
  320×240, also the test reference) and *D3D11 high resolution*.
- **From scratch:** controllers (XInput, Raw Input HID for DualShock 4,
  DualSense, Switch Pro, generic HID), WASAPI audio, the SEQ/VAB
  sequencer, XA and STR/MDEC decoding, the download and unzip. No SDL,
  ImGui or other libraries.
- Model: `D:\aislop\gta-recomp` (a PS2 game made native the same way:
  `docs/NATIVE_PORT_ROADMAP.md`, `docs/FULLY_NATIVE.md` there).

## How it works

### Player's flow
`Tokimeki.exe` (Jai, no game code) is both launcher and game:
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
4. **Play:** `Tokimeki.exe` loads `game.dll`; game data is read from the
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
- Both renderers draw the same native draw list. Native game layers later
  replace the game's text (`add_text` `0x8004E788`, pair-encoded English
  decoded to Unicode, a real font), sprite (`0x80047804`) and tile
  (`0x8004D1C8`) drawers: sharp text, widescreen, HD art replacement.
- WASAPI by hand; controllers from scratch; window after
  `app/src/platform/window_windows.jai`.

## Phases

| Phase | Work | Done when | Status |
|---|---|---|---|
| P0 Research | Survey tools; libraries and hook points (§13); `patch_one_sector` shared | §13 written; HLE scope decided; patcher byte-identical | **In progress**: survey, §13 and `patch_one_sector` done; per-function naming of the library APIs continues with each hook |
| P1 Pipeline | Recompiler, toolchain, build driver, `game.dll` loading | All modules compile and link with only the downloaded clang; headless start to the first unhooked call; build time measured | Not started |
| P2 System | BIOS, game thread, frame loop, virtual disc, CD layer, VSync | Headless boot issues the boot reads in `trace_reads.py`'s order; title loop | Not started |
| P3 Picture | Images, draw list, both renderers, window | Logo, title, English menu; Authentic = DuckStation at 1× | Not started |
| P4 Input, saves | Controllers, saves | New game to main loop; save/load; `.mcd` import | Not started |
| P5 Sound, movies | Sequencer, XA, CD-DA, STR, WASAPI | Title music, voiced prologue, opening movie | Not started |
| P6 Whole game | GDB stub, instrumented builds, every scene and minigame | `scene.py` catalog matches DuckStation; ending; 0 stray accesses | Not started |
| P7 Native presentation | Native text, sprites, widescreen, HD art | Text sharp at 4K; Authentic unchanged | Not started |
| P8 Product, mods | Launcher, updates, C mod API | Clean PC from disc to play | Not started |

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

## Testing

- `tools/native/survey.py` must keep running cleanly on the extracted disc.
- `app/tests/engine_test.jai` covers `patch_one_sector` (plain, refused,
  grown-file copy); the CLI's `--verify` proves the patcher still writes
  the reference English track (checked 2026-11-30: CRC32 6ab6f5dc).
- From P2 on: DuckStation is the reference. The native build will speak
  the GDB protocol `tools/emu/gdbstub.py` uses, so the forcers,
  `text_trace.py`, `scene.py`, `trace_reads.py` and `ram_census.py` run
  against both.
