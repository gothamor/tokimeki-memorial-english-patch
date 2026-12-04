English patch for *Tokimeki Memorial: forever with you* (PS1, **PlayStation the Best, SLPM-86053**), version {{VERSION}}.

### Downloads

- **TokimekiPatcher.exe**: the Windows app. One file, nothing to install: run it, drop your `.cue` on it (or pick a copy it found), and it writes an English copy next to your original. It can also build and run the native PC version of the English game. To keep it like a regular program, use its Control Panel ▸ **Add/Remove Programs** ▸ Install (Start menu entry, listed in Windows' apps; no administrator needed).
- **tokipatch-cli.exe**: the same patcher on the command line (`tokipatch-cli.exe game.cue`).
- **Source code**: the Python patcher (`python -m tokipatch game.cue`, Python 3.8+, Windows, macOS and Linux). See the README.

No game data is included. You need your own redump-style BIN/CUE of the PlayStation the Best disc (SLPM-86053); other releases and formats are refused before anything is written, and your original files are never changed.

The executables aren't code-signed, so Windows SmartScreen may warn the first time: **More info ▸ Run anyway**. The checksums are below.
