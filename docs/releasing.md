# Releasing

Open [Actions ▸ Release ▸ Run workflow](https://github.com/gothamor/tokimeki-memorial-english-patch/actions/workflows/release.yml) on `main`.

- **Test** with the defaults. Clear platform checkboxes for a smaller build.
- **Draft** after pushing a new `APP_VERSION` to `main`. Tick **Draft a release**,
  leave **tag** blank and run. Review the draft before publishing by hand.
- **Rebuild an existing tag** by entering it in **tag**. This enables drafting
  even with the draft checkbox off. A pushed `v*` tag also requests a draft.

Only drafts require every platform. A full test runs the same packaging checks.
No workflow publishes a release.

Only `gothamor` (GitHub account ID `339028930`) can start jobs in these
versions of CI and Release. Each job checks the original actor and the
person requesting a rerun, including retries of individual jobs. A run
from another account may appear in Actions with its jobs skipped.
After a login rename, update both workflows before the next build.

| File | What it does |
|---|---|
| `.github/workflows/ci.yml` | Owner pushes and pull requests run `python -m unittest discover tests` on GitHub-hosted Python 3.8 (Ubuntu 22.04) and the latest 3.x on Ubuntu, Windows and macOS, then `python -m tokipatch --help`. Disc tests skip. `test_bundle.py` still fails if `app/data/english.tkp` is stale. |
| `.github/workflows/release.yml` | A pushed `v*` tag, or run by hand: checks the tag against `APP_VERSION`, runs the Python tests, builds and tests the app on the self-hosted runners (Windows x64; macOS arm64 and x86_64 on one Mac; Linux x86-64), then optionally drafts a release. |
| `.github/release-notes/vX.Y.md` | A version's release notes, when written (`v1.0.md`); otherwise `.github/release-notes.md`, the general ones. `{{VERSION}}` is filled in; the checksums and GitHub's list of changes are added after it. |
| `tools/release/build_windows.ps1` | The Windows build the workflow runs, and the same by hand. |
| `tools/release/build_posix.sh` | The macOS and Linux build the workflow runs, and the same by hand. |
| `tools/release/make_appimage.sh` | The Linux AppImage, from a release build (`build_posix.sh` runs it). |
| `tools/release/assemble.py` | Checks all four packages against their individual checksums and prepares the combined checksums, updater manifest and notes. |
| `tools/release/make_update_ini.py` | Writes `update.ini`, the launcher's updater's manifest, from the packages ("Updates" below). The assembly script imports it. |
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
  and verifying the packages. Only the final draft job gets write access.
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
   `toki-linux`.) For background operation on Windows run `.\config.cmd` in
   an elevated PowerShell and accept the service option. On macOS and
   Linux use `./svc.sh install` and `./svc.sh start` after configuration
   (use `sudo` on Linux). Skip registration for an existing service.
3. The compiler: the runner doesn't read shell aliases or your shell's
   startup files, so if Jai isn't where the table above says, add its path
   to the runner folder's `.env` file: `JAI=/path/to/jai-linux`.
4. Optional, and worth it on the Mac and Linux: the byte-for-byte check
   against the Python patcher. Add to the runner folder's `.env`:

   ```
   TOKI_CUE=/path/to/Tokimeki Memorial - Forever with You (Japan) (PlayStation the Best).cue
   ```

   The patched copies stay on the runner. The scripts clean up after the
   comparison. Without this variable, the disc checks skip.
5. Keep **Settings ▸ Actions ▸ General ▸ Fork pull request workflows**
   set to **Require approval for all external contributors**. Review changes
   to workflows and scripts before approving them. Only run trusted refs on
   these machines. Use isolated accounts or machines with limited access.
   The owner checks live in the workflow files. A pull request can change
   them or add another workflow, and older refs can lack the checks.
   Review the code before approving a run, merging or tagging it.

Check [runner status](https://github.com/gothamor/tokimeki-memorial-english-patch/settings/actions/runners)
before a run. Services should show as idle when the machines are awake.
Restart the service after editing its environment. Without a service, use
`./run.sh` or `.\run.cmd` in the runner's folder.

**Privacy** — This repository is public. Runner names can appear in job
metadata. Setup and build logs can also show the computer name and local
paths even with a generic runner name. Deleting a test run removes its
artifacts and logs along with the run history. A draft keeps the release
unpublished, but the workflow run is still visible.

## Testing the builds on GitHub without releasing

Use the defaults above, or run `gh workflow run release.yml --ref main`.
Each selected build keeps its package and checksum for 14 days (Windows
also has its PDB). With all systems selected, download **release-bundle**
for `notes.md` and the six files in `dist/`. Partial builds skip assembly.
Test builds never create a tag or access the draft job.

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
- `engine_test`, `crt_test`, `settings_test`, `save_test`, `pictures_test`
  and `update_test`;
- `recomp_test`, when a compiler is found: on Windows clang on `PATH`, in
  `TKN_CLANG_DIR`, or the launcher's download in
  `%LOCALAPPDATA%\TokimekiNative\toolchain`; on Linux clang; on a Mac,
  Xcode's. Windows builds the test and passes `--skip-if-unavailable`
  so the same code as the launcher checks for the compiler and linker.
  An invalid explicit `TKN_CLANG_DIR` still fails the build. Running
  `recomp_test.exe` directly without the flag requires the tools.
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
2. Push the intended source and version to `main`. Check CI and that all
   three runners are online. An already published version such as `v1.0`
   needs a version bump before another draft.
3. Tick **Draft a release** on `main` and leave **tag** empty, or run
   `gh workflow run release.yml --ref main -f draft=true`. The workflow
   uses one commit for all builds and targets it for the new tag. There
   is no separate tagging command. If you prefer to tag first,
   `git tag v1.1 && git push github v1.1` triggers the same draft process.
   Existing tags must match the version and commit.
4. Open the draft from the job summary or **Releases**, check the notes
   and all six files, and press **Publish release** when ready. A rerun
   can refresh an unpublished draft. A failed build or checksum check
   stops before writing to GitHub Releases.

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

## Historical checks for 1.0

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

The first release workflow (47530958096) built all four packages on
2026-12-05 at `a3fa1dc`, prepared the notes from `.github/release-notes/v1.0.md`
and attached the checksums and updater manifest. [v1.0](https://github.com/gothamor/tokimeki-memorial-english-patch/releases/tag/v1.0)
has been published.

For a local update test, serve a newer package and its manifest
(`make_update_ini.py DIR --version 1.0.1`, for example) on `127.0.0.1`.
Run the previous version with `TOKI_UPDATE_URL` set to the local URL and
`--update` (see docs/native-app.md, “Updates”). Check both the AppImage
and installed copy on Linux and a writable app folder on macOS.

## Not done yet

- Windows code signing and macOS notarization. See the release notes
  for SmartScreen and Gatekeeper instructions.
- AppImage update information (zsync) for AppImageUpdate. The launcher
  already updates its own AppImage.
