# Making your own English translation

You can change one line or rewrite the whole English script with a text
editor, Python 3.8 or newer, and your original Japanese disc image. The
repository includes the translation and everything Python needs. You can
build a shareable `.tkp` file without the launcher, Jai or an emulator.

## Get the project

1. On [GitHub](https://github.com/gothamor/tokimeki-memorial-english-patch),
   choose **Code → Download ZIP** and extract it, or clone the repository.
2. Install [Python](https://www.python.org/downloads/) if needed. On Windows
   enable **Add Python to PATH**. Open a terminal in the folder containing
   `README.md` and `tokipatch`. On Windows you can type `cmd` in Explorer's
   address bar. On macOS or Linux use **Open in Terminal** or `cd`.
3. Check `python --version`. Use `py` on Windows or `python3` on macOS and
   Linux in all the commands below if that's how you run Python.
4. Keep your original **PlayStation the Best, SLPM-86053** BIN/CUE files
   together. Replace `path/to/game.cue` below with the actual path. Keep
   the quotes around paths with spaces. The Track 1 BIN also works for
   building a bundle. Use the CUE for a complete emulator copy.

## Try one edit

Copy the entire [translation](../translation/) folder to a sibling folder
named `my-english`, including `graphics`. This keeps your changes separate.
You can also edit `translation` directly and omit `--translation-dir my-english`
from every command. The selected folder provides the full patch. Files in
`extra/` stay excluded.

For an edit you can see early in the game, open `my-english/album.json` in
a UTF-8 text editor. Find the following field.

```json
"text": "No save data for this game."
```

Change just that field and save.

```json
"text": "No saves here yet."
```

For dialogue, search the JSON files for a few words of the line you saw.
Keep `file`, `offset`, `base` and `original` intact. Preserve tokens like
`{P}` (player), `{G}` (girl), `{q}` and `{n}` (choices), as well as any
`%s` or number placeholders. Keep the existing `\n` line breaks when
starting out. The prologue and some other scenes rely on exact timing.
Escape a double quote within a string as `\"`. Keep meaningful spaces at
the start of lines, especially beside button icons.

## Check and build

```sh
python -m tokipatch.bundle "path/to/game.cue" --translation-dir my-english --check
python -m tokipatch.bundle "path/to/game.cue" --translation-dir my-english -o "My English.tkp"
```

The first command checks the changes against your disc without writing a
bundle or copying the game. The second repeats the checks and writes a
complete translation, including the graphics and text renderer. The
last line reports the file size and translation revision. Use `-o` for a
custom file. Omitting it targets the project's official `app/data/english.tkp`.

| If you see | What to do |
|---|---|
| JSON error with a line and column | Check quotes, commas and escaped line breaks near that position. |
| Wrong name codes, choices or line breaks | Compare tokens and their positions with the original entry. |
| Too many pixels, cells or bytes | Shorten the line. For a menu, even a few letters can matter. |
| Unsupported character | Try plain English punctuation. See the [translation guide](translation-guide.md) for supported symbols. |
| Original bytes or text don't match | Check the disc release and start from an unmodified Japanese image. |

The [translation guide](translation-guide.md) covers more complex patches.
The [style guide](style-guide.md) covers voices and terminology.

## Test and share

To check the wording in an emulator, build a copy from the same folder.

```sh
python -m tokipatch "path/to/game.cue" --translation-dir my-english -o "Test Game"
```

Open the CUE in **Test Game** in DuckStation. For the example above, use a
fresh test memory card and choose **GAME START**. Check that the new wording
fits above the Yes/No line, then continue to the album selection. Use a fresh
output folder for each test or add `--force` only for a disposable test copy.

Share **My English.tkp**. Keep the original and patched disc images, BIOS,
memory cards and extracted game files private. Players need their own disc.

## Install or switch translations

1. Click **Change English translation** on the English disc side or under
   **Play** on the PC side. Both shortcuts open **Translation Properties**
   in the PC desktop's Control Panel. You can also use **Start → Settings →
   Control Panel → Translations**. No PC build is needed.
2. Choose **Import…** or drop a `.tkp` onto the Play on PC desktop. Only
   install files from people you trust. A bundle can change game code.
3. Choose **Install & Use** to activate it for both modes, or **Install Only**
   to keep it for later. The launcher keeps a copy, so you can move the
   downloaded file afterwards.
4. To switch, select an entry and choose **Apply** or **OK**. **Cancel**
   discards a pending selection. Imports and confirmed removals take effect
   immediately. **Built-in English** is always available.

If the game is running, quit it before switching. Wait for any patching,
building or disc checks to finish. Play on PC will offer a rebuild if the
compiled game needs one. Your memory cards stay in place. Save states can
depend on the game build, so make a normal in-game save before switching.

For Patch Game, return to the other side and create a fresh copy from the
Japanese disc. Existing patched images stay as they were. If the launcher
rejects a previously patched image, select the original Japanese CUE.

An older `english.tkp` beside the launcher gets a one-time import offer on
the PC desktop. If an installed selection disappears or changes outside
the app, the launcher warns you and goes back to built-in English. Import
the replacement through Control Panel to review and select it.
