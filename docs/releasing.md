# Releasing

How a GitHub release is made (prepared 2026-12-04; nothing released yet).

| File | What it does |
|---|---|
| `.github/workflows/ci.yml` | Every push and pull request, on GitHub's machines: `python -m unittest discover tests` on Python 3.8 (Ubuntu 22.04) and the latest 3.x on Ubuntu, Windows and macOS, then `python -m tokipatch --help`. There's no disc there: the 12 disc tests skip, and `test_bundle.py` still fails if `app/data/english.tkp` is stale. |
| `.github/workflows/release.yml` | A pushed `v*` tag, or run by hand: checks the tag against `APP_VERSION`, runs the Python tests, builds and tests the app on the self-hosted runners (Windows x64; macOS arm64 and x86_64 on one Mac; Linux x86-64), then makes a **draft** release with the four packages and one `SHA256SUMS.txt`. |
| `.github/release-notes/vX.Y.md` | A version's release notes, when written (`v1.0.md`); otherwise `.github/release-notes.md`, the general ones. `{{VERSION}}` is filled in; the checksums and GitHub's list of changes are added after it. |
| `tools/release/build_windows.ps1` | The Windows build the workflow runs, and the same by hand. |
| `tools/release/build_posix.sh` | The macOS and Linux build the workflow runs, and the same by hand. |
| `tools/release/make_appimage.sh` | The Linux AppImage, from a release build (`build_posix.sh` runs it). |
| `tools/release/make_update_ini.py` | Writes `update.ini`, the launcher's updater's manifest, from the packages ("Updates" below). The release job runs it. |
| `.github/actionlint.yaml` | Tells actionlint about the runners' `jai` label. |

What a release holds:

| Package | Made by |
|---|---|
| `TokimekiPatcher.exe` | `jai app/build.jai` on Windows |
| `TokimekiPatcher-macos-arm64.zip` | `jai app/build.jai` on the Mac: the `.app`, ad-hoc signed, zipped with `ditto` (docs/native-app.md "The `.app` and the release zips") |
| `TokimekiPatcher-macos-x86_64.zip` | The same with the compiler's x86-64 half under Rosetta (`arch -x86_64 jai-macos`) |
| `TokimekiPatcher-linux-x86_64.AppImage` | `jai app/build.jai` on Linux, then `make_appimage.sh`: the app, its desktop entry and icons in an AppImage, made with a pinned `appimagetool` 1.9.1 and static type-2 runtime 20251108 (SHA-256 checked, cached in `~/.cache/tokimeki-release/`); the program is extracted back out and compared with the build (docs/native-app.md "The AppImage") |
| `SHA256SUMS.txt` | Each build's checksum, joined and checked again by the release job |
| `update.ini` | The launcher's updater's manifest: each package's size and SHA-256 ("Updates" below) |

`tokipatch-cli` is built on every system for the scripts' checks, but isn't
released (the user's call, 2026-12-04). Linux releases are an AppImage,
not a tarball (also the user's call, 2026-12-04).

## Why self-hosted runners

The app is written in Jai, which is in a closed beta: the compiler's
`Copyright.txt` says it's "for private distribution only" and "not to be
publicly reproduced". So GitHub's machines can't have it: there's no public
download, and putting it in this public repository, a release, a cache or
an artifact would publish it. (An encrypted copy fetched with a secret
would still copy it onto GitHub's machines; not done without the beta's
permission.)

What runs where:

- **GitHub's machines:** the Python tests (CI and the release's first job)
  and drafting the release (uploading the files the runners built).
- **Self-hosted runners** (the developer's own machines that have Jai,
  each labelled `jai`): the builds. A job waits in the queue until its
  runner is started; GitHub fails a job still queued after 24 hours.

| Runner | Labels | Needs |
|---|---|---|
| Windows PC | `self-hosted, Windows, X64, jai` | Jai on `PATH` (or `JAI`), the MSVC build tools and a Windows 10 SDK, PowerShell 5.1 (always there) |
| Mac (Apple Silicon) | `self-hosted, macOS, ARM64, jai` | Jai for macOS at `~/bin/jai/bin/jai-macos` (or `JAI`), Xcode's command line tools, Rosetta (for the Intel build). Runs both macOS jobs, one after the other |
| Linux PC | `self-hosted, Linux, X64, jai` | Jai for Linux at `~/jai/bin/jai-linux` (or `JAI`), `glslc`, clang (for `recomp_test`), binutils (`readelf`, `objdump`), `curl` and `sha256sum` (the AppImage tools are downloaded once) |

Python 3 is needed only for the comparison with the Python patcher.

The Windows build was checked from a fresh clone on 2026-12-04, after the
macOS and Linux ports were merged: about 70 s for the build and every test
(Jai beta 0.2.032, VS 2019 Build Tools 14.29, SDK 10.0.19041). That run
found `engine_test`'s Shift-JIS cue check failing on Windows: it had been
added with the Linux port, and it holds only where `os_ansi_to_utf8` falls
back to Shift-JIS (macOS, Linux), not on a Windows whose ANSI code page
isn't 932. It's now checked off Windows only.

The Linux build was checked on 2026-12-04 on the Linux PC (Ubuntu, Intel
HD 520, clang-20, Jai beta 0.2.032), from `main` at 48208a9 with
`TOKI_CUE` set: `build_posix.sh` passed every step (the AppImage, 5.6 MB,
its program identical to the build; the six Jai tests; only `libc.so.6`,
glibc 2.34 at most; the CLI's output byte-identical to Python's; the
pinned `appimagetool` and runtime downloaded and their SHA-256 matched).
The AppImage itself, copied elsewhere and run (an isolated `HOME`):
- through FUSE and with `--appimage-extract-and-run`: launcher screens
  drawn offscreen; the mount is released when it quits;
- `--screen run` from inside the mount: the patched copy byte-identical to
  `python -m tokipatch`;
- the disc scan finds a disc in a folder beside the AppImage (`$APPIMAGE`),
  and not when there's none;
- `--install --desktop-shortcut` (with `TOKI_INSTALL_TEST`): the program
  copied out is the build, runs without the AppImage, both desktop entries
  pass `desktop-file-validate`; reinstall, uninstall, uninstall again
  (error);
- live in the private sway (Wayland) of `tools/linux/session.sh`: "Set it
  up", the found disc, "Build the PC version" (game.so in 219 s on 4
  cores, the music and pictures extracted), Play (the game started from
  the mount with `--play`): the attract sequence, the album screen in
  English, Esc's Game Properties, Quit Game back to the launcher
  ("Welcome back!"), the launcher closed; in X11 (Xwayland in weston) the
  launcher's window, remembering the build.

The macOS builds were checked on 2026-12-04 on the Mac (Apple Silicon,
Jai beta 0.2.032, macOS SDK 27.0), from `main` at c6d8ac7 with `TOKI_CUE`
set: `build_posix.sh` for arm64 (about 2.5 min) and `JAI_ARCH=x86_64`
(about 3.5 min under Rosetta) passed every step: the six Jai tests,
`pictures_test` decoding all 313 BS stills, each bundle's executable only
its own CPU with a verifying signature, `CFBundleShortVersionString` 1.0,
the CLI byte-identical to Python (CRC32 `45cc2f1e`). Each zip unpacked
with `ditto` like a download: the signature verifies (`--deep`), the
screens draw, and `--screen run` (the GUI's patch path) wrote copies
byte-identical to `python -m tokipatch` (the Intel app under Rosetta).
That run found two problems in the scripts, fixed:
- `recomp_test` built its objects in one `native/.build/test` for both
  CPUs, rebuilding only what was older than its C, so the x86_64 run right
  after the arm64 one linked arm64 objects and failed. It now has a folder
  per CPU. (The game's own build was already per CPU: `build/arm64`,
  `build/x86_64`, `native/src/launch.jai`.)
- Neither script gave `pictures_test` the disc, so its BS check always
  skipped (it looked in a relative default path). Both now pass `--disc`
  with `TOKI_CUE`/`-Cue`.

Then on Windows (2026-12-04, fresh clone of `main` at cfab1cf with the
disc): `build_windows.ps1` passed every step with both fixes in
(`pictures_test` given the disc decoded all 313 BS stills, the portraits,
event pictures, cut-ins and ending pictures; `recomp_test` in its x86_64
folder; the CLI byte-identical to Python). And the game itself, which
hadn't run on Windows since the ports changed the shared runtime: `tkn
build` from the same clone (game.dll, 80 s with the launcher's
llvm-mingw) and a hidden, muted `tkn play --frames 2400` to the title
screen with GAME START / OPTIONS in English, 0 errors in its log.

The macOS minimum: the Mac builds used macOS SDK 27.0, but Jai links with
its own `minimum_os_version` (11.0 for arm64, 10.13 for x86_64, not the
SDK's), the game is compiled for `macos13` (`recompile.jai`), and the
`Info.plist` says 13.0: the release runs on macOS 13 and later, as the
notes say.

## Setting up the runners (once per machine)

1. GitHub ▸ the repository ▸ **Settings ▸ Actions ▸ Runners ▸ New
   self-hosted runner** ▸ the machine's system and CPU. Follow its download
   steps into a folder **outside** this repository (e.g.
   `C:\actions-runner`, `~/actions-runner`).
2. Configure it with the extra label `jai` (the system and CPU labels are
   added by GitHub):

   ```
   ./config.sh --url https://github.com/gothamor/tokimeki-memorial-english-patch --token <token from that page> --labels jai --name toki-mac --unattended
   ```

   (`.\config.cmd` on Windows; `--name` is anything: `toki-pc`, `toki-mac`,
   `toki-linux`.) Don't install it as a service.
3. The compiler: the runner doesn't read shell aliases or your shell's
   startup files, so if Jai isn't where the table above says, add its path
   to the runner folder's `.env` file: `JAI=/path/to/jai-linux`.
4. Optional, and worth it on the Mac and Linux: the byte-for-byte check
   against the Python patcher. Add to the runner folder's `.env`:

   ```
   TOKI_CUE=/path/to/Tokimeki Memorial - Forever with You (Japan) (PlayStation the Best).cue
   ```

   The patched copies are written to the runner's temp folder and deleted;
   only their names (and on Windows their hashes) are printed in the log.
5. Once for the repository: **Settings ▸ Actions ▸ General ▸ Fork pull
   request workflows**: choose **Require approval for all external
   contributors**. The repository is public, and a pull request can change
   a workflow to run on a self-hosted runner, which is a real computer.
   Neither workflow here runs on one for pull requests (only tags and runs
   started by hand), and the approval keeps it that way.

Start the runners only while releasing (`./run.sh` or `.\run.cmd` in the
runner's folder, Ctrl+C to stop). Not leaving them on is the simplest way
to keep other people's code off those machines.

## Testing the builds on GitHub without releasing

Start the runners, then **Actions ▸ Release ▸ Run workflow**, leaving *tag*
empty and ticking the systems to build (all three by default). It runs
everything except the release: the version check, the Python tests, the
builds and their tests. Each package is kept for 14 days as the run's
artifact (`TokimekiPatcher-<version>-windows-x64`, `-macos-arm64`,
`-macos-x86_64`, `-linux-x86_64`; Windows with its `.pdb`).

The same without GitHub:

```
powershell -NoProfile -ExecutionPolicy Bypass -File tools/release/build_windows.ps1 [-Out dist] [-Cue <game.cue>]
sh tools/release/build_posix.sh [dist]                 # macOS (Apple Silicon) or Linux
JAI_ARCH=x86_64 sh tools/release/build_posix.sh dist   # the Intel Mac build, on an Apple Silicon Mac
```

What the scripts check:

- the release build of the app and its package (and of the CLI, for the
  checks; on Linux the AppImage, whose program must be the one built), into `dist/` (not `app/build/`, so it works while the copy
  there is open);
- `engine_test`, `crt_test`, `settings_test`, `save_test` and
  `pictures_test`;
- `recomp_test`, when a compiler is found: on Windows clang on `PATH`, in
  `TKN_CLANG_DIR`, or the launcher's download in
  `%LOCALAPPDATA%\TokimekiNative\toolchain`; on Linux clang; on a Mac,
  Xcode's;
- that `tokipatch-cli --version` prints `APP_VERSION`;
- macOS: the bundle's executable has only the build's CPU (`lipo -archs`)
  and its signature verifies; Linux: the programs need only `libc.so.6`
  and no glibc newer than 2.34 (what the release notes promise);
- with `-Cue` / `TOKI_CUE`: `python -m tokipatch` and `tokipatch-cli
  --verify` write byte-identical copies;
- the checksum, in `dist/SHA256SUMS.txt`.

## Making a release

1. Update `APP_VERSION` in `app/src/version.jai` (e.g. `1.1`), write
   `.github/release-notes/v1.1.md` if the release needs more than the
   general notes, and commit.
   If `translation/` or `tokipatch/` changed, regenerate the bundle first
   (`python -m tokipatch.bundle <cue>`); CI fails while it's stale.
2. Start the three runners.
3. Tag and push: `git tag v1.1 && git push github v1.1`. A tag that
   doesn't match `APP_VERSION` stops the run before the builds. A release
   needs all four packages: if one build fails, nothing is drafted.
4. When the run is green, open the draft (**Releases**, or the link in the
   run's summary), read the notes, and press **Publish**. Until then
   nothing is public. Copies of the launcher see the new version within a
   day (or at once with Control Panel ▸ Updates ▸ Check Now).

Running it again for the same tag replaces the files of a draft; it refuses
to touch a release that's already published (make a new version instead).

## Updates (2026-12-05)

The launcher updates itself (docs/native-app.md "Updates"): it reads the
newest published release's `update.ini` from
`https://github.com/gothamor/tokimeki-memorial-english-patch/releases/latest/download/update.ini`
and installs this system's package from that release. The release job
writes `update.ini` with `tools/release/make_update_ini.py` from the four
packages, checks each package's SHA-256 is in it, and uploads it with
them; there's nothing to do by hand. Copies of the launcher see a new
version once it's **published**, within a day (or at once with Control
Panel ▸ Updates ▸ Check Now). A draft is never offered.

The manifest (`format=1`; the app refuses other formats and says to
download by hand):

```
# Tokimeki Memorial English Patch: what the app's updater installs.
format=1
version=1.1
tag=v1.1
windows-x64=TokimekiPatcher.exe <size> <sha256>
macos-arm64=TokimekiPatcher-macos-arm64.zip <size> <sha256>
macos-x86_64=TokimekiPatcher-macos-x86_64.zip <size> <sha256>
linux-x86_64=TokimekiPatcher-linux-x86_64.AppImage <size> <sha256>
```

It isn't signed: the app trusts it because it comes from this
repository's releases over https (a signed manifest with an offline key
was built and dropped the same day as too much for releasing). So anyone
who can publish a release here can update every player's app: keep the
GitHub account safe (two-factor authentication), and keep "Require
approval for all external contributors" on (above).

Renaming a package means the updater can't find it: `PACKAGES` in
`make_update_ini.py` and `UPDATE_PLATFORM` in `app/src/update/update.jai`
name them. A new `format` makes older copies refuse to update (they say
to download by hand), so add fields instead where possible: unknown
lines are ignored.

The first real update will be 1.0 → 1.1: 1.0 is the first version with
the updater, and nothing has been released yet.

## Plan for 1.0 (updated 2026-12-05)

Where each package stands (details in the sections above, AGENTS.md's
port rows and NEXT_STEPS.md):

| Package | Built and tested by its release script | Patcher vs Python (disc) | The game | Still open |
|---|---|---|---|---|
| Windows `.exe` | Yes: fresh clone of `main` at 46c79b1 (2026-12-05, with the updater and `update_test`) | Byte-identical | Played many times before the ports; since them, `tkn play` hidden and muted to the title screen | The launcher's Play and Esc window by hand (optional) |
| Linux AppImage | Yes: `build_posix.sh` on the Linux PC | Byte-identical (also from inside the AppImage) | Built from the AppImage and played to the album screen, in a private Wayland session | Sound heard, save states and fast-forward, a real desktop session, a gamepad; NVIDIA/AMD (can't here) |
| macOS arm64 zip | Yes: `build_posix.sh` on the Mac (`main` at c6d8ac7) | Byte-identical, also through the unzipped app's GUI path | Played by the user on 2026-12-03, before the Linux port | Play a little from the zip; a real download through Gatekeeper (a quarantined zip) |
| macOS x86_64 zip | Yes, as above under Rosetta | Byte-identical, as above | Under Rosetta only | No real Intel Mac (said in the notes) |

Fixed while testing Linux (2026-12-04): "Open folder" never worked on
Linux (`file_uri`'s `%%`, and `dbus-send` not waiting for its answer;
docs/native-app.md "On Linux").

Every package was built and checked by its release script with the disc
on 2026-12-04. **Since then (2026-12-05) the launcher has an updater**
("Updates" above), the ending was reflowed and the install offer and
start chime were added. Windows was built and checked again with all of
it (`build_windows.ps1` on a fresh clone at 46c79b1: every test with
`update_test`, 313 stills, the CLI byte-identical to Python). The Mac and
Linux packages weren't: **the macOS updater code has never been compiled**
(`check_os.jai` skips the launcher off a Mac), and Linux's is only
type-checked. The updater in 1.0 is what fetches 1.1, so a bug there
leaves 1.0 players updating by hand.

Before tagging:

- ~~**Mac and Linux:** build again with the updater.~~ **Done
  2026-12-05** by the workflow on the runners (run 47521125990, below).
- **Recommended:** one local update on the Mac and on Linux, as was done
  on Windows (docs/native-app.md "Updates", "Tests and tools"): a 1.0
  build, a 1.0.1 build in a folder with `make_update_ini.py DIR --version
  1.0.1`, served on `127.0.0.1`, then `TOKI_UPDATE_URL=... TokimekiPatcher
  --update` (the Mac's from `/Applications` or another writable folder,
  Linux's as the AppImage and as the installed copy).

**Steps, in order:**

1. ~~**Push** `main`.~~ Done 2026-12-05 (3beacab).
2. **Runners:** the Mac (`toki-mac`) and the Linux laptop (`toki-linux`)
   are registered and ran the first workflow run on GitHub on 2026-12-05
   (**Actions ▸ Release ▸ Run workflow**, no tag, Windows off; run
   47521125990 at 3beacab, green in 8 minutes): both Mac CPUs and the
   AppImage built, every Jai test with `update_test` and `recomp_test`,
   313 stills, the bundle checks (one CPU, signature, version) and
   Linux's libc/glibc check, and with the runners' `TOKI_CUE` the CLI
   byte-identical to Python on all three. The Windows runner (`toki-windows`, this PC,
   `C:\actions-runner`, runner 2.338.2 with its published SHA-256
   checked, not a service; `.env` with `JAI` and `TOKI_CUE`) was added the
   same day and passed a Windows-only run (47522145266, 2.5 min): every
   Jai test, 313 stills, `recomp_test`, the CLI byte-identical to Python.
   **Tagged 2026-12-05:** `v1.0` on a3fa1dc, release run 47530958096
   green on all three runners (both Mac CPUs, the AppImage, Windows) and
   the drafting job: a draft "Tokimeki Memorial English Patch v1.0" with
   the four packages, `SHA256SUMS.txt` and `update.ini`, the notes from
   `.github/release-notes/v1.0.md`. **Left:** publishing the draft (the
   user's step).
3. **Spot checks** (optional; they don't change what's released): on the
   Mac, download the arm64 artifact through the browser (so it's
   quarantined), open it as a player would and play to the album screen;
   on Linux, start the AppImage from the file manager on your real desktop
   and play a minute with sound; on Windows, Play and the Esc window in the
   launcher.
4. **Release:** `git tag v1.0 && git push github v1.0`. Read the draft
   (`.github/release-notes/v1.0.md` plus the checksums and GitHub's list),
   then **Publish**.

## Not done yet

- Code signing and notarization (SmartScreen and Gatekeeper warn; the
  release notes say how to get past them).
- The release job (drafting) and the Windows job haven't run on GitHub yet;
  Mac and Linux have (step 2 of the plan). Checked locally:
  `build_windows.ps1` on a fresh clone with the disc; `build_posix.sh` and
  the AppImage on Linux with the disc; `build_posix.sh` for both Mac CPUs
  with the disc; the Python tests without the disc on 3.8 and 3.15;
  actionlint on the workflows; `sh -n` and shellcheck on the scripts.
- AppImage update information (zsync), so AppImageUpdate can update it.
  (Less needed now: the launcher updates its AppImage itself, "Updates".)
