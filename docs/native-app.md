# The native patcher app (`app/`)

`TokimekiPatcher.exe` is a double-clickable patcher for players. It is
written in [Jai](https://jai.community/), renders with Direct3D 11, and needs
no Python. You pick or drop your own disc image and get the same English copy
as `python -m tokipatch` writes, byte for byte.

The renderer and platform layers are split so that Vulkan (Linux) and Metal
(macOS) backends can be added later. Only Windows/D3D11 exists today.

## How it relates to the Python patcher

Python stays the single source of truth. The app doesn't read
`translation/*.json`. Instead it carries a **patch bundle**
(`app/data/english.tkp`), computed by the Python patcher from a real disc:

```
python -m tokipatch.bundle <original game.cue>      # writes app/data/english.tkp
```

`tokipatch/bundle.py` runs the normal `patcher.plan()` (every check and the
checksum fixes included) and records, for every Track 1 sector whose user
data changes:
- the CRC32 of its original 2048 user bytes;
- the CRC32 of its patched 2048 user bytes;
- the exact runs of bytes that differ.

Runs are never merged across unchanged bytes, so the bundle holds only new
bytes (English text, the renderer hook, redrawn pixels) and no game data.
EDC/ECC isn't stored; the app regenerates it.

**Regenerate and commit the bundle after any change to `translation/` or
`tokipatch/`.** `tests/test_bundle.py` fails when the bundle's
`translation_id` doesn't match the current files. The id is a SHA-256 over
`translation/` (minus `extra/`) and `tokipatch/*.py` (minus `bundle.py` and
`__main__.py`), with CRLF→LF, so it is the same on every OS. A newer
`english.tkp` placed next to the exe overrides the built-in one.

Current bundle: 1,388 sectors, 80,263 runs, 1,355,448 new bytes, 2.0 MB
(format v2, 2026-11-29).

The extension segment (game-internals §10) is just more sectors in the
bundle: LBA 298350 onwards, unused Form 1 sectors at the end of track 1
whose user data the patch fills, so the format didn't change. Checked
2026-11-28: the CLI (rebuilt with that bundle) wrote all three files
byte-identical to `python -m tokipatch`, segment sector included.

**Grown files (format v2, 2026-11-29).** A file given more sectors
(`"grow"`, `tokipatch/relocate.py`, game-internals §12) is written to new
sectors. Storing its bytes as runs would put game data in the bundle, so a
v2 sector entry can name a **source** sector: the app copies that sector's
original user data first, then applies the runs (only the bytes the
translation changed), and can set the sector's **subheader** (`08` for a
file's data, `89` on its last sector). A source is never itself patched,
and both readers reject a bundle where it is. Checked 2026-11-29 with a
scratch bundle that grows Yuko's `EVENT_AS.BIN`: the CLI's output was
byte-identical to the Python build of the same translation, and the normal
bundle's to the normal build.

### Bundle format v2 (little-endian)

| Part | Layout |
|---|---|
| Header (68 bytes) | `"TKPB"`, u16 version = 2, u16 flags, u64 Track 1 size, u32 CRC32 of the original Track 1, u32 CRC32 of the patched Track 1, 32-byte translation_id, u32 sector count, u32 run count, u32 data size |
| Sector table, sorted by LBA (32 bytes each) | u32 lba, u32 source lba (= lba unless a copy), u32 original CRC32 (this sector's user data), u32 source CRC32 (the source's), u32 patched CRC32, u32 first run, u16 run count, u16 flags (bit 0 copy, bit 1 set subheader), 4-byte subheader |
| Run table (8 bytes each) | u16 offset in user data, u16 length, u32 offset in the data blob |
| Data blob | The new bytes |
| Trailer | u32 CRC32 of everything above |

CRC32 is zlib's. Both readers (`tokipatch/bundle.py` `decode`,
`app/src/patch/bundle.jai` `parse_bundle`) validate every table before use:
flags, a copy's source in range and not itself a patched sector. Version 1
bundles (no copies) are no longer read; the app only ever carries its own.

## Building

Requirements:
- Jai beta 0.2.032 or later (`jai` on PATH; tested with `C:\bin\jai`);
- the MSVC linker (Visual Studio Build Tools), which Jai uses on Windows.

```
jai app/build.jai               # debug
jai app/build.jai - release     # optimized (LLVM)
jai app/build.jai - cli         # only the command-line tool
jai app/build.jai - release out=DIR   # executables to DIR (app/build's copy can't be replaced while it runs)
```

Output goes to `app/build/` (gitignored):
- `TokimekiPatcher.exe`: the app, one self-contained file of about 5 MB.
  The bundle, font atlas and shader bytecode are embedded. Its only runtime
  dependencies are Windows system DLLs.
- `tokipatch-cli.exe`: the same engine without a window.

`app/build.jai` first runs `app/bake.jai` (metaprogram only, never in the
app), which writes to `app/.build/gen/`:
- `fonts.tkfa`: an SDF glyph atlas, rasterized with FreeType's SDF renderer
  (40 px base size, 8 px spread) from the subset fonts in `app/assets/fonts/`;
- `ui_vs.cso` and `ui_ps.cso`: `app/src/render/shaders.hlsl` compiled with
  d3dcompiler (vs_4_0 / ps_4_0);
- `app.ico`: the app icon. It is drawn from SDFs at 9 sizes: a pink rounded
  square with a cream heart and a gold sparkle.

After linking it adds a per-monitor DPI manifest and the icon to the exe
(`Windows_Resources`).

**Fonts.** *M PLUS Rounded 1c* (SIL OFL 1.1, no reserved font name),
subset with fonttools to Latin, Latin-1, kana and the punctuation the UI
uses:

```
uv run --with fonttools pyftsubset MPLUSRounded1c-Bold.ttf --text=... --unicodes=U+00A0-00FF,U+3041-3096,U+30A1-30FA
```

The OFL text is in `app/assets/fonts/OFL.txt`. To add a character to the
UI, add it to the subset and to the matching set in `bake.jai`. Its `…`
is the centered Japanese form, so English UI text uses `...`.

## Command line

```
tokipatch-cli <game.cue | Track 1 .bin | folder> [-o FOLDER] [-f] [--verify] [--bundle FILE] [--version]
```

Its defaults are those of `python -m tokipatch`. `--verify` then reads the
whole output data track and compares its CRC32 with the patched-track CRC
in the bundle, i.e. with what the Python patcher writes.

The GUI accepts a path too (`TokimekiPatcher.exe game.cue`, or a file
dropped on the exe), plus developer flags:
- `--timing`: startup phases and frame times;
- `--test-device-lost`: simulates a lost graphics device after 1.5 s, to test the recovery;
- `--screenshot out.png --screen select|ready|patching|done|failed|error|run|petals [--disc cue] [--output dir] [--dpi 144] [--size 900x720] [--time 2]`:
  renders one frame offscreen with simulated time and saves it. `--screen run`
  performs a real patch through the GUI's own code (`--disc`, `--output`,
  and `--cancel-at <seconds>` to cancel it). `--screen petals` draws a
  review sheet of large petals in different tumbles.

## Source layout

| Path | What |
|---|---|
| `app/src/patch/` | The engine, portable, no UI: `crc32.jai` (slicing-by-8, `crc32_combine`), `sector.jai` (EDC/ECC, a port of `cd.py`), `bundle.jai`, `disc.jai` (cue parsing, identification, messages), `engine.jai` (copy + patch + verify), `patch.jai` (loads them and embeds the bundle) |
| `app/src/platform/` | Windows: `files_windows.jai` (UTF-8 ↔ `\\?\` wide paths, positioned I/O, `CopyFileExW`, directory listing), `window_windows.jai` (window, chrome, input, `IDropTarget`, `IFileOpenDialog`, shell helpers) |
| `app/src/render/` | `draw.jai` (instance list, shapes), `text.jai` (SDF atlas, measure, wrap, ellipsize), `d3d11.jai` (the backend), `shaders.hlsl`, `png.jai` (screenshots) |
| `app/src/ui/` | `anim.jai` (springs, easing), `theme.jai` (palette), `widgets.jai` (buttons, focus, the pointing hand), `scan.jai` (finding the game on the PC), `app.jai` (screens and flow) |
| `app/src/gui.jai`, `app/src/cli.jai` | Entry points |
| `app/src/version.jai` | `APP_VERSION`, the launcher's version (0.0.1); bump it for each release |
| `app/tests/engine_test.jai` | CRC, `crc32_combine`, EDC/ECC against values from `cd.py`, cue parsing, bundle validation |
| `tools/app/capture.ps1` | Launches the app, sends clicks/keys, saves a picture of its own window |

## The engine

**Identification** (`check_disc`) takes about 20 ms. It reads only the
1,380 patched sectors, in coalesced reads. A dropped folder or a bare `.bin`
leads to its `.cue`. The results:

| Status | Meaning |
|---|---|
| `OK` | Every patched sector holds the original bytes |
| `ALREADY_ENGLISH` | Every patched sector holds the English bytes |
| `NOT_FOUND`, `NO_CUE_IN_FOLDER`, `NOT_A_CUE`, `MISSING_FILE` | The path is missing, has no game `.cue`, or the `.cue` names a missing file |
| `UNSUPPORTED_FORMAT` | `.chd`, `.pbp`, `.iso`, `.ecm`, `.ccd`, `.mds`, archives …, with a conversion hint |
| `WRONG_GAME` | `SYSTEM.CNF`'s BOOT line, found via the ISO 9660 root, isn't `cdrom:SLPM_86.053`. The same check as `patcher.check_disc` |
| `DIFFERENT_DUMP` | Right game, but the track size or some patched sectors differ (another release, or a modified copy), or a grown file's source sectors do |

`describe()` turns each status into the title and text the GUI and the CLI
show.

**Patching** (`run_patch`, on a worker thread):
1. Copy every file the `.cue` names, plus the `.cue`, in parallel with
   `CopyFileExW` (the OS's fast path), to `<name>.part`.
2. In the Track 1 copy, for each group of nearby patched sectors:
   - read them;
   - check the original CRC again (the source might have changed since the
     check);
   - for a grown file's sector, read its source sector, check that CRC too,
     and start from its user data; set the subheader if the entry has one;
   - apply the runs and regenerate EDC/ECC;
   - write them back.
3. Read every patched sector back and check its patched CRC.
4. Rename the `.part` files to their final names (`MoveFileExW`, replacing).

Cancel or any error deletes the `.part` files and removes the output folder
if it is then empty. The CUE and Track 2 are copied unchanged, as Python
does. The output-folder rules are Python's: it must differ from the input
folder, and a non-empty folder needs consent (`-f`, or the "Replace them?"
heart in the GUI).

`hash_file` CRCs a file in 8 parallel pieces and joins them with
`crc32_combine`. It runs at about 1.2–1.3 GB/s from the file cache.

## Rendering

Everything is one instanced draw of `Instance` quads (128 bytes each,
`draw.jai` ↔ `shaders.hlsl`). The pixel shader evaluates a signed distance
function per instance:
- rounded rect (gradient, border, soft shadow);
- ellipse, heart, petal, ▼ triangle, check, cross;
- a compact disc (`shade_disc`): a silver mirror with faint grooves; two
  horizontal light beams widening from the hub to the edge (soft pink to
  lilac to blue across each) with a white glint along the middle, fixed by
  the light (they only turn a little as the disc gently tilts); a clear plastic hub
  whose printed marks turn as it spins; a real hole;
- moving stripes (the progress bar), checker (the version tag's border),
  marching dashed border (drop zone, focus ring);
- or samples the SDF font atlas (with outline and weight).

Rotation is applied in the vertex shader. There are no textures besides the
atlas, so everything is resolution-independent and crisp at any DPI.

**D3D11 backend:**
- flip-model swap chain (`FLIP_DISCARD`, `FLIP_SEQUENTIAL` fallback),
  `DXGI_SCALING_NONE`, frame-latency waitable object with max latency 1;
- premultiplied alpha;
- WARP fallback when there's no GPU driver.

A **Vulkan or Metal backend** implements the procedures under "Backend
interface" in `d3d11.jai`:
- `renderer_create_device`, `renderer_init(window)`, `renderer_resize`;
- `renderer_upload_atlas`, `renderer_wait_for_frame`, `renderer_frame`,
  `renderer_capture`.

It also needs the same shader compiled to SPIR-V (dxc, which ships with Jai)
or MSL. Linux and macOS also need `files_posix.jai` and a window layer with
the same `Input` fields and procedures as `window_windows.jai`.

## Startup and frame pacing

Measured on the dev box (release build, 144 Hz display):

| | |
|---|---|
| Window on screen | about 20 ms, painted in the backdrop color by the class brush |
| D3D11 device | about 160–200 ms; this is the graphics driver loading. It runs on a worker thread started first thing, in parallel with the window and app setup |
| First frame | about 240 ms after launch. The content then fades and springs in (intro animation), so the wait reads as motion |
| Frame cost | 0.4–0.6 ms CPU for about 1,600 instances |
| Patch | 0.3–0.4 s for the whole game (cached input); detection 20 ms |

Started from a terminal, the window used to open behind the other windows.
Windows' foreground lock lets only the process that had the user's last
input change the foreground. That process is the terminal window, but the
app's parent is the shell behind it, so `ShowWindow` didn't activate it.
`window_show` therefore calls `bring_to_front` once at launch:
1. `SetForegroundWindow`.
2. If that is refused, attach to the foreground window's input queue
   (`AttachThreadInput`, never to a hung window), then `BringWindowToTop`
   and `SetForegroundWindow`.
3. If it's still refused, a `HWND_TOPMOST`/`NOTOPMOST` toggle at least
   raises it above the others.

The backdrop always moves, so the loop always draws while the window can be
seen:
- **every vblank** while anything moves (springs, transitions, typing,
  patching);
- **about 40 fps** when only the slow backdrop drift is left, or the window
  is in the background;
- **4 times a second** while the window is completely covered (`Present`
  returns `DXGI_STATUS_OCCLUDED`; measured about 0% CPU);
- **asleep** while minimized.

Input wakes it at once. Every presented frame takes one count from the
swap chain's frame-latency object, including frames drawn from
`WM_SIZE`/`WM_PAINT`. Skipping it let the counts pile up: the main loop's
wait then returned at once and `Present` blocked instead, adding a frame of
input lag (frames looked like 6.9 ms instead of 0.5 ms).

**Resizing.** Every `WM_SIZE` resizes the buffers and draws a frame
immediately. A timer keeps drawing during Windows' modal sizing loop, so the
window never shows a stretched frame. While resizing (and for 0.25 s after
any size change), frames are presented **without vsync**
(`window_resizing()`). With a vsync'd present, Windows waits two or three
refreshes for a frame of the new size on every step: measured 27 ms per step
at 144 Hz, versus 4.8 ms. The flip-model swap chain still doesn't tear, since
DWM composes whole frames. Measure with 200 `SetWindowPos` calls from
another process.
Animations always play: the app ignores Windows' "Show animations in
Windows" setting (the user's choice; it's off on the dev box, which had
frozen the backdrop). The reduced-motion paths are still in the code,
behind `reduced_motion :: false` in `anim.jai`.

## Responsiveness: nothing blocks the UI thread

The UI thread only draws and handles input. Anything that can wait on a
disk, the network, Explorer or the GPU driver runs elsewhere, and the UI
polls it each frame without waiting (`app/src/ui/tasks.jai`):

| Work | Where it runs |
|---|---|
| Identifying a picked disc (drop, *Choose file...*, a found disc, a path given at start), its default output folder, saving the last folder | `Disc_Task`. One at a time; a newer pick queues behind it. After 0.15 s the drop zone shows "Checking your disc..." with a fast-spinning disc |
| Re-checking the output folder (after *Change...*, after a patch) | `Output_Task`. The patch button waits for it, and only looks disabled if that takes over 0.15 s |
| File and folder pickers | `Dialog_Task`, with its own COM apartment. Owned by the app window, so Windows keeps it on top and disables the window behind it, while the app keeps animating |
| *Open folder*, *Project page* | Shell request threads (`explorer.exe /select`, `ShellExecuteW`) |
| Looking for the game on the PC, including finding Downloads/Desktop/Documents | The scan thread. The found list is reserved up front, so the UI can read it without the lock |
| Patching | The patch job and its copy threads; Cancel takes effect within one copy chunk |
| Loading the graphics driver at start | A worker thread; the window is already up. Closing during it quits at once |

On the UI thread:
- Drag-and-drop handlers only record state; drawing there would make the
  drag source wait for vsync on every mouse move.
- `ellipsize_middle` is a single pass, since it runs for several paths every
  frame.

Other failure cases:
- **Graphics device lost** (driver update or crash, `DXGI_ERROR_DEVICE_REMOVED/RESET`
  from `Present` or `ResizeBuffers`): the main loop releases every D3D
  object and rebuilds the device, swap chain, shaders and atlas
  (`renderer_recover`). If that fails, it retries twice a second.
  `--test-device-lost` forces a loss after 1.5 s.
- **Closing during a patch:** the window hides at once, the patch is
  cancelled and its files removed, then the process exits.

Measured on 2026-11-28:
- the file picker opened in 121 ms, and the app kept drawing behind it;
- a forced device loss was rebuilt, and frames continued at 0.27 ms;
- a cancel during the copy (`--screen run --cancel-at 0.05`) stopped in
  0.08 s and left no output folder.

**Still on the UI thread, by design:**
- reading `settings.ini` from `%APPDATA%` at start. It overlaps the driver
  load;
- uploading the atlas;
- the small writes of state between threads.

## Design

The look is taken from the game's own screens. **No game art, logo,
character, sprite or sound is used**; everything is drawn from the shapes
above, in our own words and font:

| In the game | In the app |
|---|---|
| Pastel pink title/options backdrop with blue and pink lettering, scrolling diagonally | Rows of "ときめき" (blue) and "English Patch ♥" (pink) with white outlines, scrolling from the top-right corner to the bottom-left forever at 45°, 16 px/s per axis (`BACKDROP_SPEED`). Offsets wrap at the pattern's repeat (one column across, two rows down), so the loop has no seam. Plus 32 falling cherry blossom petals (`draw_petal`, `sd_petal` in the shader). Each is a rounded teardrop with the sakura's V cleft at the tip: pale at the tip, deeper pink at the base, with a centre vein, a light rim and a thin rose edge line. They rock like pendulums, tumble edge-on and over (showing the paler back), and drift down-left on a gusting breeze. Far ones are smaller, paler and slightly soft; they enter from the top and right edges |
| Wooden frames around green panels | `draw_wood_frame` (card, dialogue box, version tag): a dark outer edge, an orange band with a light outer and dark inner bevel, carved grooves with three notches down each side post and a line along the rails, and a bright inner lip around a green panel shaded at its edges (`draw_green_panel`) |
| Gold pill headers ("Menu Mode") | The title tab and primary buttons |
| The main screen's vertical calendar strip with its teal checker border | The version tag: the launcher's version (`APP_VERSION` in `app/src/version.jai`, now 0.0.1) stacked like the date, "(Ver)" in the weekday slot. Hidden when the window is too narrow |
| The green dialogue box with a speaker label and 「 」 text | "Patcher" talks you through each step, typing at about the game's speed, with a bobbing ▼ |
| The white pointing-hand cursor | Points at the keyboard-focused item and the main action, bobbing |

Palette: `app/src/ui/theme.jai`. Motion uses springs (`anim.jai`) for hover,
press, focus, the card height, screen transitions (fade and slide), the
heart toggle, the "done" heart pop and a burst of petals and hearts.

The flow:
1. **Choose your game.** Drop a `.cue`, `.bin` or folder anywhere on the
   window, use *Choose file...*, or click a copy found on this PC. The
   background scan looks in the last-used folder (`%APPDATA%\TokimekiPatcher\settings.ini`),
   the exe's folder, Downloads, Desktop and Documents, two levels deep.
2. **Ready to patch.** The disc is identified; the output defaults to
   `<folder> [English]`, *Change...* puts it in a folder of your choice.
3. **Patching.** Progress, stage, MB and sectors, Cancel.
4. **All done!** *Open folder* selects the `.cue` in Explorer.

   It starts `explorer.exe /select,"<cue>"` on a worker thread, as the
   *Project page* link does with `ShellExecuteW` (`start_shell_request`).
   It used to call `SHOpenFolderAndSelectItems` on the UI thread, which on
   the dev box never opened a window and returned only after a 20 s
   timeout, freezing the app. The UI now returns in 0.1 ms and the window
   appears in under a second.

Keyboard: Tab / arrows move focus, Enter or Space activates, Esc goes back,
Ctrl+O opens the file picker.

## Testing

- `python -m unittest discover tests`. `test_bundle.py` covers the format,
  staleness, and, when the disc is present, every sector's original and
  patched CRC against the disc.
- `jai app/tests/engine_test.jai && app/tests/engine_test.exe`.
- **Equivalence with Python:**

  ```
  python -m tokipatch <cue> -o A -f
  app/build/tokipatch-cli.exe <cue> -o B -f --verify
  ```

  Then compare the three files in A and B byte for byte. Verified identical
  on 2026-11-28, also for `--screen run` (the GUI's code path) and a patch
  clicked through in the real window.
- **Error paths verified with the CLI:**
  - an existing output folder without `-f`;
  - `.chd`;
  - a missing file;
  - already English;
  - a folder without a `.cue`;
  - the same input and output folder;
  - a `.cue` without its Track 1;
  - a non-PlayStation track;
  - one flipped byte in a patched sector, reported as "1 of the 1380 sectors";
  - a Japanese output path over 260 characters.
- **Visual:** use `--screenshot` for every screen, at 96/144/192 DPI. For
  the live window, `tools/app/capture.ps1`; it captures only the app's own
  window.

**Not tested yet:**
- drag and drop from Explorer (it needs a real drag);
- the file and folder pickers, maximize, and moving between monitors with
  different DPI;
- Windows 11 rounded corners;
- cancelling a slow copy (on this machine a patch finishes in 0.3 s);
- WARP.
