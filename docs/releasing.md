# Releasing

How a GitHub release is made (prepared 2026-12-04; nothing released yet).

| File | What it does |
|---|---|
| `.github/workflows/ci.yml` | Every push and pull request, on GitHub's machines: `python -m unittest discover tests` on Python 3.8 (Ubuntu 22.04) and the latest 3.x on Ubuntu, Windows and macOS, then `python -m tokipatch --help`. There's no disc there: the 12 disc tests skip, and `test_bundle.py` still fails if `app/data/english.tkp` is stale. |
| `.github/workflows/release.yml` | A pushed `v*` tag, or run by hand: checks the tag against `APP_VERSION`, runs the Python tests, builds and tests the Windows app on the self-hosted runner, then makes a **draft** release with `TokimekiPatcher.exe` and `SHA256SUMS.txt`. `tokipatch-cli.exe` is built too, for the checks below, but isn't released (the user's call, 2026-12-04). |
| `.github/release-notes/vX.Y.md` | A version's release notes, when written (`v1.0.md`); otherwise `.github/release-notes.md`, the general ones. `{{VERSION}}` is filled in; the checksums and GitHub's list of changes are added after it. |
| `tools/release/build_windows.ps1` | The Windows build the workflow runs, and the same by hand: build, the Jai tests, the version check, the comparison with the Python patcher when the disc is there, the checksums. |

## Why a self-hosted runner

The app is written in Jai, which is in a closed beta: the compiler's
`Copyright.txt` says it's "for private distribution only" and "not to be
publicly reproduced". So GitHub's machines can't have it: there's no public
download, and putting it in this public repository, a release, a cache or
an artifact would publish it. (An encrypted copy fetched with a secret
would still copy it onto GitHub's machines; not done without the beta's
permission.)

What runs where:

- **GitHub's machines:** the Python tests (CI and the release's first job)
  and drafting the release (uploading the files the runner built).
- **The self-hosted runner** (the PC that has Jai, labelled `jai`): only the
  `build` job. A release run waits in the queue until the runner is
  started; a queued job is cancelled by GitHub after 24 hours.

The build needs, on that machine: Jai on `PATH` (or `JAI` set to
`jai.exe`), the MSVC build tools and a Windows 10 SDK (Jai's linker step
and `d3d_compiler`), and PowerShell 5.1 (`powershell.exe`, always there).
Python is needed only for the comparison with the Python patcher. Checked
2026-12-04 from a fresh clone of the repository (no untracked files): the
release build takes about 52 s (Jai beta 0.2.032, VS 2019 Build Tools
14.29, SDK 10.0.19041).

## Setting up the runner (once)

1. GitHub ▸ the repository ▸ **Settings ▸ Actions ▸ Runners ▸ New
   self-hosted runner** ▸ Windows, x64. Follow its download steps into a
   folder **outside** this repository (e.g. `C:\actions-runner`).
2. Configure it with the extra label `jai`:

   ```
   .\config.cmd --url https://github.com/gothamor/tokimeki-memorial-english-patch --token <token from that page> --labels jai --name toki-pc --unattended
   ```

   Answer **no** to running it as a service.
3. Optional: the byte-for-byte check against the Python patcher. Add a line
   to the runner folder's `.env` file:

   ```
   TOKI_CUE=D:\path\to\Tokimeki Memorial - Forever with You (Japan) (PlayStation the Best).cue
   ```

   The patched copies are written to the runner's temp folder and deleted;
   only their hashes are printed in the log.
4. **Settings ▸ Actions ▸ General ▸ Fork pull request workflows**: choose
   **Require approval for all external contributors**. The repository is
   public, and a pull request can change a workflow to run on the
   self-hosted runner, which is a real PC. Neither workflow here runs on it
   for pull requests (only tags and runs started by hand), and the approval
   keeps it that way.

Start the runner only while releasing (`.\run.cmd` in its folder, Ctrl+C
to stop). Not leaving it on is the simplest way to keep other people's
code off the PC.

## Testing the build on GitHub without releasing

Start the runner, then **Actions ▸ Release ▸ Run workflow**, leaving *tag*
empty. It runs everything except the release: the version check, the
Python tests, the build and the Jai tests. The app is kept for 14
days as the run's artifact (`TokimekiPatcher-<version>-windows-x64`, with
its `.pdb`).

The same without GitHub:

```
powershell -NoProfile -ExecutionPolicy Bypass -File tools/release/build_windows.ps1 [-Out dist] [-Cue <game.cue>]
```

What the script checks:

- the release build of the app (and of the CLI, for the checks), into `dist/` (not `app/build/`,
  so it works while the launcher there is open);
- `engine_test`, `crt_test`, `settings_test`, `save_test` and
  `pictures_test`;
- `recomp_test`, when clang is found: on `PATH`, in `TKN_CLANG_DIR`, or in
  the launcher's download in `%LOCALAPPDATA%\TokimekiNative\toolchain`;
- that `tokipatch-cli --version` prints `APP_VERSION`;
- with `-Cue` or `TOKI_CUE`: that `python -m tokipatch` and
  `tokipatch-cli --verify` write byte-identical copies;
- the checksums, in `dist/SHA256SUMS.txt`.

## Making a release

1. Update `APP_VERSION` in `app/src/version.jai` (e.g. `1.1`), write
   `.github/release-notes/v1.1.md` if the release needs more than the
   general notes, and commit.
   If `translation/` or `tokipatch/` changed, regenerate the bundle first
   (`python -m tokipatch.bundle <cue>`); CI fails while it's stale.
2. Start the runner.
3. Tag and push: `git tag v1.1 && git push github v1.1`. A tag that
   doesn't match `APP_VERSION` stops the run before the build.
4. When the run is green, open the draft (**Releases**, or the link in the
   run's summary), read the notes, and press **Publish**. Until then
   nothing is public.

Running it again for the same tag replaces the files of a draft; it refuses
to touch a release that's already published (make a new version instead).

## Not done yet

- Code signing (SmartScreen warns on the unsigned exe; the release notes
  say how to get past it).
- The workflows haven't run on GitHub yet. Checked locally only: the
  script on a fresh clone; the Python tests without the disc on 3.8 and
  3.15.
