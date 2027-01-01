# The native patcher app (`app/`)

`TokimekiPatcher.exe` is a double-clickable patcher and launcher for
players. It is written in [Jai](https://jai.community/), renders with
Direct3D 11, and needs no Python. On macOS it's `Tokimeki Memorial English
Patch.app`, rendering with Metal ("On macOS" below). It has two sides:
- **Make an English disc** (left): you pick or drop your own disc image and
  get the same English copy as `python -m tokipatch` writes, byte for byte.
- **Play on this PC** (right): it builds the native PC version
  ([native-port.md](native-port.md)) from your disc and starts it. The
  native port is compiled into the exe; the game runs as a second process
  of the same exe (`--play`).

## The launcher's two sides

The window opens **split down the middle**: the patcher on the left, the
PC version on the right, each with a card (what it does, a status chip, a
button) and a "Guide" dialogue box across both. The side under the mouse
leans out a touch (0.6% of the width since 2026-12-02, was 2.2%: the
user asked for less movement on the split screen) and its card lifts
2 px.

**Two looks** (the user asked for the PC side to be "completely different,
still Tokimeki, more technology", 2026-11-30, then for "a pseudo PC" in the
style of the PC backgrounds of Chaos;Head, after Windows 95 and the first
Aqua, "as real and as solid as a real desktop, almost verging on
functional", 2026-12-01):
- *The patcher* keeps the game's look: the pink title backdrop with its
  lettering, falling petals, wooden frames around green panels, gold
  buttons, the game's dialogue box.
- *The PC side* is a make-believe late-90s desktop seen close up on the
  monitor (`app/src/ui/desk.jai`): a pale cyan wallpaper with scanlines, a
  slow bright band rolling down and dark corners, its line art (rings with
  "TOKIMEKI MEMORIAL" across them, a big heart, long curves); desktop icons
  down the left and a Trash at the bottom right; a taskbar with a start
  button, a button for each window and a tray with the real clock. Windows (`draw_desk_window`) mix Windows 95 (a
  bevelled frame, square title buttons, a status bar with sunken panels,
  sunken list boxes and check boxes, the dotted focus rectangle, the
  minimize "zoom" outlines, a start menu with a side banner, yellow
  tooltips) with the first Aqua (glossy gel title bars, blue when active
  and grey when not; white pinstriped paper; a pink gel default button
  that throbs (`GEL`) and clear gel buttons (`GEL_SMALL`); the segmented
  control; the striped progress bar; the spinner). The dialogue box is a
  chat window ("Chat - Launcher") with a text cursor (the version is in
  Start ▸ About; the sticky note that showed it on the desktop was removed
  on 2026-12-05); the controls are beige keycaps; the
  heartbeat runs on a little dark monitor while the game plays.
  The title bar is drawn in two inks, cut at the divider: brown over the
  pink, navy over the desktop. Since 2026-12-05 it carries the
  translation's revision ID after the name ("Revision 8994acfc318e"); the footer
  line (patch ID, disclaimer, "Project page") is gone, and its contents
  are in the About window (Start ▸ About, or Run ▸ `about`/`winver`;
  `apps/about.jai`): name, version and revision ID, what the app is, links
  (the GitHub project, its releases and issues, the author's X account and
  email, opened with a click), the not-affiliated-with-Konami disclaimer,
  the no-game-data note, the system, and Copy Info (version, revision, system
  and project URL to the clipboard, for a bug report). `--screen
  native-about` draws it. Its buttons are Minimize,
  Maximize (two overlapping windows, Restore, while maximized) and Close;
  double-clicking the title bar maximizes too.

**The desktop works like a real one** (the user asked for it to feel "as
real and as solid as a real desktop", then for right-click menus "like a
real OS", 2026-12-01). Only while the PC side is open. Files, in
`app/src/ui/desk/`: `look.jai` (the look, icons' glyphs, the shared
scrollbar and toolbar buttons), `wm.jai` (windows, focus, resizing,
menu bars), `classes.jai` (each kind of window in one place),
`actions.jai` (what everything does), `icons.jai` (the desktop's icons),
`taskbar.jai`, `menu.jai`, `fs.jai` (what's on the desktop: files,
folders, the Trash, undo), `launcher.jai`, `text_edit.jai` (editable
text), and `apps/` (one file per kind of window).

- *A desktop folder.* Notes and folders are real files:
  `%APPDATA%\TokimekiPatcher\Desktop\` and its subfolders (`memo.txt`
  the first time; the earlier version's `memo.txt` beside `settings.ini`
  is moved in), the Trash is `...\Trash\`, and `desktop.ini` keeps each
  desktop icon's place (`icon=`), where each deleted thing came from
  (`trash=`, so Restore puts it back in its folder), the recent documents
  (`recent=`), the windows' places and the settings (written on a worker
  0.5 s after a change, and at exit). The other icons are built in. Files
  added or removed in the folder from Windows' Explorer show on Refresh
  (F5); `.txt` files are notes, other files show as files that nothing
  here opens. In the screenshot harness nothing is read or written.
- *Icons.* Click selects, Ctrl+click adds, a rubber band on the bare
  desktop selects several; double-click opens; dragging moves all the
  selected ones and snaps them to the grid (78 px cells), and dropping
  them on the Trash deletes them (built-in ones refuse). Icons keep their
  distance from the nearer edges when the window is resized. With the
  desktop focused: Delete, F2 (rename), Enter (open), Ctrl+A, Ctrl+Z
  (Undo Delete), the menu key. What each opens: the CD-ROM (TOKIMEKI with
  a disc in it) the file picker, ときめき.exe plays or builds, save-data
  the saves folder, Memory Card the Save Viewer ("Save Viewer" below), English Patch the
  patcher side, homepage the project page, love-letter and tree.jpg their
  windows, notes Notepad, the Trash its window (its icon shows paper when
  it isn't empty).
- *Renaming* happens in place (F2, the menu, or right after New): the
  name without `.txt` is selected, Enter keeps it, Esc cancels, a click
  elsewhere keeps it. Bad characters, a name already used or a failed
  rename get a Windows 95 error box, then renaming goes on.
- *Right-click menus* (`desk_menu.jai`, Windows 95 style: up to three
  levels, submenus on hover or with the arrow keys, flipped to stay on the
  screen and above the taskbar, embossed grey when disabled, the default
  in bold, shortcuts at the right, a quick slide open; Up/Down, Right/Left,
  Enter, Esc; a click elsewhere closes):
  - the desktop: Arrange Icons ▸ (by Name, by Type, Auto Arrange ✓),
    Line up Icons, Refresh, Undo Delete, New ▸ Text Document, Properties
    (Display Properties);
  - an icon: Open (bold), then per icon Choose Another Disc / Eject
    (CD-ROM), Build or Rebuild (ときめき.exe), Save Viewer and Import
    Memory Card (save-data), Empty Trash (the Trash); Delete, Rename, Properties;
  - a title bar (right-click, or click its heart) and a taskbar button:
    Restore, Minimize, Maximize, Close;
  - the taskbar: Cascade Windows, Tile Windows Horizontally/Vertically,
    Minimize All Windows;
  - a note's text: Undo, Cut, Copy, Paste, Delete, Select All;
  - an item in the Trash: Restore, Delete (for good), Properties.
- *The start menu* is the same kind of menu with a banner: Programs ▸
  (ときめき.exe, Notepad, Picture Viewer, English Disc Patcher,
  Internet), Documents ▸ (the notes, the letter, the photo), Settings ▸
  (Display), the launcher's actions, and Shut Down..., which asks first.
- *Windows* (`desk.wins`, back to front; any number): each moves by its
  title bar, comes to the front and takes the keyboard when clicked, has
  a taskbar button (they share the room, titles when there's space; a
  click restores, raises or minimizes, as Windows 95's do), and minimizes
  and restores with the zoom. Windows other than the launcher maximize to
  fill the desktop. The mouse belongs to the topmost window under it, so
  the widgets of windows behind don't react. Message boxes are modal: a
  click elsewhere makes them flash; Enter is yes (OK), Esc no.
- *The windows:* the launcher and its chat (since 2026-12-02 the
  launcher closes like any other window, from its title bar's ×, its
  window menu or Alt+F4, and its chat closes with it: both are hidden,
  not freed, `open_launcher` in `wm.jai`. ときめき.exe, the desktop icon or
  Programs ▸ ときめき.exe, opens them again; while the launcher shows, the
  icon plays as before. Coming back from the split screen or a Restart
  opens it too, and so does choosing a disc (the CD-ROM, a drop). While
  it's closed the chat's important lines (answers to what the player
  did, errors, results; `nat_say(..., important = true)`) also show as a
  tray balloon whose click opens it. Before, its close went back to the
  split screen; the English Patch icon still does); love-letter; tree.jpg in a
  picture viewer; Notepad, one window per note (word wrap, a selection
  with the mouse, Shift and double clicks, Ctrl+A/C/X/V, Windows 95's
  one-step Undo that undoes itself, the wheel and a scrollbar; a toolbar
  with New (a new note on the desktop, open at once) and Save. Nothing
  is saved by itself (the user asked for no autosave, 2026-12-02): Save
  or Ctrl+S writes the file (on a worker), Ctrl+N is New; while there are
  unsaved changes the title has a * and the status bar says Modified;
  closing the note asks "Do you want to save the changes?" (Yes, No,
  Cancel), and closing the app (its close button, Alt+F4, Shut Down) asks
  once for all of them (Save All, Don't Save, Cancel; `app_request_close`,
  `input.close_requested`). A note sent to the Trash while open stays
  open (Save then writes into the Trash); deleted for good, its window
  closes);
  Properties sheets (type, location, size and date for notes, the disc,
  the build, the folders); the Music Player ("Music player" below); the Trash (Restore, Delete, Empty Trash, with
  confirmation); Display Properties (five wallpapers including Windows'
  classic teal, scanlines, the refresh band, Auto Arrange, Restore Default
  Icons; a monitor previews it; OK, Cancel, Apply).
- *Windows behave like windows* (2026-12-02, the "mini OS" plan's first
  phase; the code is in `app/src/ui/desk/`, each kind of window described
  once in `classes.jai`: its sizes, menu bar, title, icon, status bar and
  contents). Resizable kinds size from any edge or corner (resize cursors,
  minimum sizes; `wm.jai` "Resizing by the edges"). Each kind remembers
  where it was and how big (`window=` lines in `desktop.ini`; the launcher
  and chat their offsets). Notepad, the picture viewer, the Trash and the
  letter have menu bars (File, Edit, Format, View, Help) with underlined
  letters: Alt alone or F10 opens the first menu, Alt+letter a menu, a
  letter an item; Left/Right move along the bar, as does the mouse. Help >
  About shows an About box. Notepad: Word Wrap (on by default; off, the
  view follows the cursor sideways; the last choice is kept for new
  windows, `word_wrap=` in desktop.ini) and Time/Date (F5). The wrap
  (`te_wrap_paragraph`, one pass with `char_advance`) breaks at a line's
  last space, between Japanese characters (never before 、。」 and the
  like), and inside a word too long for the line, as Notepad does. The picture viewer zooms (View, the
  wheel, + and -) and is dragged around when bigger than its window.
  Alt+F4 closes the active window (the launcher too); with none, Shut Down
  asks, as on a desktop; off the PC side it closes the app. On the
  desktop the arrows move the selection and typing selects an icon by its
  name (the same letter again, the next one); icons pushed together when
  the window shrinks move to free cells.
- *Files and folders* (2026-12-02, the plan's second phase). New ▸
  Folder (desktop, folder windows), folders inside folders. My Computer
  (a built-in icon, and Start ▸ My Computer) opens a folder window
  (`apps/explorer.jai`): the Desktop folder, the CD-ROM, save-data, the
  Control Panel and the Trash. Folder windows have Back and Up, an
  address bar, Large Icons / List / Details (size, type, modified), a
  toolbar (Cut, Copy, Paste, Delete) and File/Edit/View/Help menus;
  right-click menus for items and for the background (View, Paste, Undo,
  New, Properties); keys: Enter, Backspace (up), Alt+Left (back), arrows,
  Delete, F2, F5, Ctrl+A/C/X/V/Z. Files and folders are dragged between
  the desktop, folder icons, folder windows and the Trash (Ctrl copies;
  the built-in icons stay on the desktop); dragged from a window, a ghost
  follows the mouse. Cut/Copy/Paste on the desktop and in windows; a copy
  beside its original is "Copy of …". Undo (the last 20: delete, rename,
  move, copy, new) on the desktop's menu, the Edit menus and Ctrl+Z. A
  folder sent to the Trash takes what's in it; Restore puts it back where
  it was. The CD-ROM with a disc browses the disc's real files read-only
  (its ISO 9660 directory, read on a worker with the native port's
  `iso_list`; the window's title is the disc's volume name); without one
  it asks for the disc as before. save-data lists the memory cards;
  opening one shows it in the Save Viewer (its Properties list the saves,
  `card_file_names`). Notepad's File menu has
  Open… and Save As… (`apps/file_dialog.jai`): Windows 95's dialogs, Look
  in / Save in with Up, the folders and text documents, a file name,
  "not found" and "replace it?"; Save As writes the note's text to the
  new file and the Notepad then shows that one. A `.txt` dropped from
  Windows onto the desktop, a folder icon or a folder window is copied in
  (on a worker); a memory card file (`.mcd`, `.mcr`, `.gme`) is imported
  into card 1; a disc image goes to the launcher as before. Dialogs have
  no taskbar button. Free icon cells are found by distance, so icons kept
  at their distance from the right or bottom edge (between the grid's
  cells) are never overlapped; overlapping ones move apart at startup.
- *Apps and settings* (2026-12-02, the plan's third phase, with the
  optional Calculator, Heart Sweeper and system sounds). The start menu
  is Windows 95's: the game's own items at the top, then Programs ▸
  (Accessories ▸ Calculator, Notepad, Picture Viewer; Games ▸ Heart
  Sweeper, Tokimeki Memorial; the Music Player, Exploring, the patcher),
  Documents ▸ (the notes opened lately, `recent=` in `desktop.ini`),
  Settings ▸ (Control Panel, Display, Taskbar), Find ▸ Files or Folders,
  Help, Run…, Shut Down. Notepad has a Search menu: Find (Ctrl+F), Find
  Next (F3), Replace (Ctrl+H), modeless as Windows' (`apps/find_text.jai`;
  Match case, Up/Down, Replace All as one undo step; it opens under or
  over its Notepad so the text found stays visible). The Control Panel
  (`apps/control.jai`) opens property sheets with OK, Cancel and Apply:
  Display (the earlier Display Properties), Game (the TV the game starts
  with, as the same drop-down as the launcher's with its description; the
  saves and build folders, Choose Disc, Rebuild), Date/Time (the
  month with today, an analog clock, 12- or 24-hour clock for the
  taskbar), Mouse (double-click speed, with a heart to test it), Taskbar
  (show the clock), Sounds. Help Topics (`apps/help.jai`; F1 anywhere
  opens the focused window's topic; every Help menu has it). Run…
  (`apps/run.jai`): notepad [note], explorer, control, display, help,
  find, music, tokimeki/play, calc, mines, `d:`, or a note or folder by
  its path; anything else gets Windows' "Cannot find the file". Find:
  All Files: by name and by the text in notes, results opened with a
  double click. Calculator (`apps/calc.jai`): Windows 95's standard one,
  by mouse or keys, memory, Copy/Paste. Heart Sweeper (`apps/mines.jai`):
  Minesweeper in pink (broken hearts, love letters for flags, a face that
  falls in love when it's cleared), three levels, best times kept. System
  sounds (`sounds.jai`): a start chime, error and notice dings, the Trash
  emptying, Shut Down; made in memory as WAVs and played with winmm's
  `PlaySound`, so the Music Player's WASAPI output is never involved; off
  in Control Panel ▸ Sounds, and never while the game runs. The start
  chime has its own checkbox there, "Play a sound when ときめき OS starts"
  (`start_sound=` in `desktop.ini`), **off by default** since 2026-12-05. Shared
  controls are in `look.jai` (checkbox, radio button, trackbar, property
  sheet, text field, scrollbar, and a drop-down list drawn as Aqua's
  pop-up button, `desk_dropdown`, whose choices open as a menu of the
  menu system, `Menu_Context.DROPDOWN`, the current one checked, so the
  arrows, Enter and Esc work as in any menu). Find, Run and the file dialogs have no
  taskbar button.
- *The system around it* (2026-12-02, the plan's fourth phase and
  optional items C and D; `system.jai`). The first time the PC side opens
  in a session, "Starting ときめき OS..." shows for 2.4 s under the app's
  title bar (a click or key skips it), then the start chime (if it's on), and the
  windows that were open last time come back (`open=` lines in
  `desktop.ini`: Notepads by their note's path, folder windows by their
  place, the Control Panel's sheets, the apps; the launcher stays in
  front). The clock opens a calendar (the time with seconds, the date, the
  month). While the PC version builds, the tray shows a turning disc with
  the progress around it (its tooltip gives the percent). Balloons over
  the tray, as Windows 98's: the build finished (click: play) or failed
  (click: build again), the patch updated (click: rebuild), a memory card
  imported (click: save-data). The Shut Down dialog (Start, Alt+F4 with no
  window) offers Shut down (notes not saved are asked about, then "ときめき
  OS is shutting down..." and the app closes), Restart (every window
  closes, the desktop is read again, the boot screen plays; refused while a
  note has unsaved changes) and Go to the patcher. A screen saver starts
  after the wait set in Display Properties' new Screen Saver tab (Flying
  Hearts, Falling Petals, Marquee; a live preview in the tab's monitor, and
  Preview for the real thing), never while the game runs or the window is
  minimized; any mouse or key ends it, and that input doesn't reach what's
  under it (nor does the boot screen's).
  Since 2026-12-02 the boot screen is off by default: Display Properties'
  Effects has "Skip the startup screen" (`skip_boot=` in `desktop.ini`, on
  unless it says 0). Skipped, the chime and the windows come at once
  (`system_boot`), also after Restart.
- *It stays usable around the game* (reported 2026-12-02: after playing,
  files wouldn't open and things stopped working). Clicking Play
  minimized the window in the middle of a frame; Windows makes the client
  area 0x0 at once, so the rest of that frame laid the desktop out at
  that size and stored it (every window's place clamped into nothing,
  text wrapped at no width). Now `window_minimize` is carried out between
  frames (`window_apply_requests`), no frame runs at 0x0, and `desk_place`
  only stores a clamped place on a desktop of a real size. Losing the
  mouse or the keyboard (minimized, another window activated, capture
  taken: `WM_CAPTURECHANGED`, `WM_NCACTIVATE`) releases the button and the
  modifiers, so nothing stays pressed (playing from the icon's double
  click minimized it with the button down). The game, about to end,
  allows the launcher to take the foreground (`game_allow_foreground`,
  AllowSetForegroundWindow). Activating the window while a file picker
  is open brings the picker forward (`WM_ACTIVATE`, GetLastActivePopup),
  and asking for another picker does too. While the game runs, the
  launcher and its desktop keep working: another disc can be chosen (for
  next time; the screen stays on Playing until it ends, then shows the
  screen that disc needs); only building, playing again and importing a
  memory card wait. A window opened by a key doesn't get that key
  (`Desk_Win.opened_at`).
- *The keyboard goes to what has the focus*: the launcher's widgets
  (Tab, Enter, Esc back to the split screen) only while the launcher is
  focused; otherwise a menu, a message box, the rename field, the desktop
  or the focused window (`ui.keyboard_taken`). Text fields show the I-beam
  cursor.
- The tray's heart beats while the game runs; hovering the clock shows the
  date. In a short window the chat tucks under the launcher's bottom edge;
  in a narrow one (under 900 px) the taskbar's buttons shrink to icons.
- Hit tests made before the windows are drawn (the icons) use last
  frame's window rects (`Desk_Win.last`).

**Elements fade in, in place** (`fade_in`, `app.open_time`; since
2026-12-02, at the user's request, instead of sliding in from their side
with an overshoot): when a side opens, its card fades in, its contents a
beat later, then the dialogue box, then the version tag (0.46 s each,
an ease-out, staggered). Back on the split screen, the two cards and
the Guide's box fade in the same way. A side's screen change is a
crossfade over 0.6 s (`screen_fades`, `SCREEN_CHANGE_TIME`; the user
found the earlier 0.36 s fade-out-then-in too abrupt): the old screen
(`prev_screen`) fades out over the first 60% while the new one fades in
from 30%, drawn over it; neither takes clicks until 60%. There's no
slide (there was a 26 px one). A side that closes fades out as a whole
over 0.36 s from the click (`fade_out`, `app.close_time`), the desktop's
open windows, the launcher, its chat and the version note together; it
used to be cut off when the divider passed the middle, so windows on the
desktop seemed to vanish (the user asked for them to fade, 2026-12-02).
Fading out, it takes no input. The first appearance (`intro`) is fades only too.

**The launcher morphs** (`draw_launcher_morph`, `launcher.jai`;
`app.morph_*`, `morph_progress`): the split screen's ときめき.exe card and
the PC side's launcher are one window. Opening the PC side from the
split screen grows the card into the launcher where it sits on the
desktop; going back shrinks the launcher into the card's resting place
(computed for where the divider is going, `teaser_card_rect`). The frame
moves and resizes over 0.5 s with an ease-out (no overshoot; it stays
ahead of the divider, so the divider's clip never cuts it), with a soft
light behind it; the card's contents fade out in the first 45% and the
launcher's screen fades in from 38%, each at its own size and centred.
It takes no input while it runs. The chat, the version note and other
windows fade in after it. **The patcher's card morphs the same way**
(`draw_patch_morph`, `app.jai`): its wooden card grows into the open
patcher card and back, with a warm light behind it, the split screen's
contents fading out and the screen fading in, and the gold title tab
widening from "PlayStation" to the screen's name (`draw_title_tab`'s
`to`/`t`, the two names crossfading); the dialogue box and the version
tag fade in after it. Opening a side from the other side's strip has no
card to grow from: everything fades. Not with reduced motion.

**Clicking a side opens it**: the divider (`app.divider`, a spring over
the window width's fraction) sweeps to the far edge, the opening side's
whole flow fades in (above), laid out at its open size so the moving
divider uncovers it, and the other side shrinks to a **strip** at the edge
(`STRIP_WIDTH`, 58 px) with its name read along it (upwards on the left,
downwards on the right), its emblem and an arrow. The strip peeks out when
hovered; clicking it opens that side. Esc goes back (a screen, then the
split). Everything of a side is cut at the divider by a per-instance clip
rect (below). The split screen's cards fade with the mode, not with the
divider's position, so going straight from one side to the other doesn't
show them in passing. A disc dropped on the split screen goes to the side
it's dropped on.

**The PC side** (`app/src/ui/native_side.jai`), speaker "Launcher":

| Screen | |
|---|---|
| Choose your game | The patcher's drop zone and found list; an English copy is usable too (the port reads both) |
| Build for your PC / Time for an update | The disc; a checklist with status marks, not check boxes (a box looked clickable; `draw_step_mark` in `look.jai`: gel beads: green with a white tick done, small grey to do, pearl with a blue spinner running, the same on the Building list): build tools (installed, or "52 MB, fetched once") and the game (not built, or out of date because the English patch changed); *Build the PC version* |
| Building | Stage, percent and bar: downloading the tools (bytes), reading, finding functions, writing C, compiling *n of m pieces*, linking; cores and time; Cancel |
| Ready to play | Display (a drop-down of every CRT preset of the PC version, `CRT_PRESET_TITLES` in `present_d3d11.jai`, with the chosen one's description under it; passed as `--crt`), the controls, *Play*, *Change English translation*, *Manage memory card*, *Saves folder*, *Rebuild* (deletes the objects first) |
| Playing | While the game's process runs; the launcher minimizes itself and comes back when the game ends |
| Something went wrong | The end of the compiler's or the game's output; the whole of it is in `%LOCALAPPDATA%\TokimekiNative\last_build.log` / `last_play.log` |

How it works, all off the UI thread (`Task`s):
- **Checking** (`Native_Check_Task`): `check_disc`, the virtual disc,
  `game_build_state` (the hash `game.dll` was made from against this disc
  and bundle's, `native/src/launch.jai`), and whether the tools are there.
  The last disc is remembered (`native_disc=` in `settings.ini`) and
  checked at start, so the card says "Built and ready to play" at once.
- **Building** (`Build_Job`): `install_toolchain` if needed, then
  `recompile` into `%LOCALAPPDATA%\TokimekiNative\build`, the folder `tkn`
  uses by default. Both report through a `Build_Progress` (stage, counts,
  bytes, cancel) that the UI reads. clang runs through `run_tool`: no
  console window, below-normal priority, killed if the launcher closes
  (a job object). A cancel stops the running clangs at once; finished
  objects are kept, so the next build is incremental.
- **Playing** (`Play_Task`): starts `TokimekiPatcher.exe --play <disc>
  --crt <preset> --out <build> --saves <saves>` with its output to
  `last_play.log`, waits for it and reads its exit code. The game's process
  is not in the launcher's job: closing the launcher leaves the game
  running. While minimized, the launcher's loop wakes 4 times a second to
  notice the game ending.

`settings.ini` (`%APPDATA%\TokimekiPatcher`) now holds `last_folder=`,
`native_disc=` and `crt=`, written by a `Settings_Task` (the disc check
no longer writes it), and since 2026-12-02 one `crt.TV.KEY=VALUE` line for
each TV setting the player changed from the TV's own (below).

**Control Panel ▸ Game** (`apps/control.jai`, 520 x 580, taller than the
other panels: `panel_size`). Five tabs; *Window* is called *Display*
since 2026-12-03 and has a Motion section: frame pacing (Automatic,
Variable refresh, the console's own clock; in the game, a line on what
the display does), the CRT beam simulator and its brightness
(native-port.md "Frame pacing", "CRT beam simulator"). *Play* (2026-12-03,
`draw_play_page`): fast-forward's speed (2 to 8 times, or as fast as it
goes), how its key works (held, or press to start and stop), the sound
sped up or silent.

*Memory Album* (`ui/desk/memory_album.jai`) is available on the desktop,
in Start → Programs and in the game's Esc window. Select one of ten photos
to enlarge it and see its local timestamp down to the second. The active
slot and four shortcuts reflect the current settings. Browsing leaves the
hotkey slot alone. In the game, Save asks before overwriting an occupied
slot. Save and Load apply the chosen slot before queuing the action.
Desktop Load starts the native game directly from the selected state
(native-port.md "Fast-forward and save states").

*Controls* has a Hotkeys section (fast-forward, save and load state, the
previous and next slot: one key box each, the same rules as the buttons'
boxes) and a gamepad row for the stick click that fast-forwards. *Tokimeki Memorial*: the disc and
build status, the TV chosen (", adjusted" when it is), the Saves and
Build folders, Choose Disc and Build/Rebuild. *CRT settings*
(`draw_crt_page`): the TV drop-down, Restore Defaults (enabled when that
TV differs from its own look; it puts back only that TV), its description,
and a list of every knob of `CRT_KNOBS` (native-port.md "Adjusting a TV")
under the headings Screen, Signal, Scanlines, Mask, Glow and Colour:
checkboxes, trackbars with their value, and drop-downs for the connection
and the mask. Above the list (2026-12-03), the two settings that are for
every TV: *White (F5)* (the TV's own, 9300K, 7500K, 6500K: `crt_white`)
and *Curves on (Shift+F4)* (`crt_curvature`, the switch over every TV's
own curve), held in `game_panel.white`/`curvature` until Apply; the Live
Preview shows them before Apply (`crt_white_kelvin_for`). They were the
only game settings the launcher had no control for. A changed setting has a pink dot and a pink value; the
bends are dimmed while the screen isn't curved. The list scrolls a whole
row at a time (wheel, arrows, thumb), so no row is ever half hidden under
another control. Changes are kept per TV in `game_panel.looks` until OK
or Apply (`crt_looks`, `save_settings`); Cancel drops them. The game
reads them at Play from settings.ini (`--settings`; before 2026-12-02,
`--crt-tweaks`). The PC side's CRT filter row (named Display before 2026-12-05) says
"Adjusted in Control Panel." before the description of an adjusted TV.
A "Live preview" box on the TV heading's line shows or hides the Live
Preview beside the panel (below); it opens by itself the first time the
tab shows in a panel window (`companions_offered`).

*Window* and *Controls* (2026-12-02, `draw_window_page`,
`draw_controls_page`) edit the game's settings (`native/src/settings.jai`;
native-port.md "Saved settings, remapping, fullscreen and the mouse"),
held in `game_panel.settings` until OK or Apply (`game_panel_apply`; the
window's last size stays the game's). *Window*: "Start in fullscreen"
(the same setting F11 and Esc's window change; "Fullscreen" there) and the
window's size: "As I left it" (the size last given by hand, shown) or
640x480 to 1600x1200 (2x to 5x the 240 lines); a section on the game's
own settings page and function keys. *Controls*: Restore Defaults, then a
list scrolled a row at a time as the CRT settings are: *Keyboard*, two
key boxes per PlayStation button (a click waits for a key, shown "Press a
key..." in pink; Esc gives up, a right-click clears; the game's own keys
are refused with a line saying so; a key taken from another button says
so too); *Gamepads*, "Confirm with the bottom button (as on Xbox pads)"
(swaps the right and bottom buttons) and a drop-down per button by its
place ("Right button (Xbox B)" ...) for what it sends; *Mouse*, "Use the
mouse as a PlayStation Mouse" and what that does. Changed rows have the
pink dot. Keys are read from `input.vk_pressed` (`window_windows.jai`,
the frame's last `WM_KEYDOWN` as a virtual-key code), and the frame's
keys are dropped once a box took one. The buttons are named in words
("Circle (confirm)", "Square"): the app's fonts have ○ and × but not □
or △. Settings.ini gets the game's lines (`settings_text`); Play writes
it at once (`save_settings_now`) and passes `--settings`, and the
launcher reads back what the game changed when it ends
(`reload_game_settings`, every game line from its default, so a TV put
back in the game is put back here). `app/tests/settings_test.jai` tests
the lines and the write-back.

**The game's Esc window** (`ui/desk/game_menu.jai`, 2026-12-03): these
same three pages, as tabs TV, Window and Controls of one "Game
Properties" window over the paused game, plus a *Notes* tab with the
desktop's notes in Notepad's editor (`draw_note_text`, split out of
`draw_notepad`). It runs in the game's process (`--play`), with
`desk_in_game` set (`desk_interactive` true, `desk_area` the game's
window) and its own `Desk_Win`s (no desk windows exist there); changes
apply to the game at once. In the game the TV page's "Live preview" box
is "Dim the game" instead (the game behind is the preview). After the game, the launcher looks at the
Desktop folder again and reloads every open note without changes of its
own (`desk_reload_notes`). Details: native-port.md "Settings page and
notifications".

**Companion windows** (`ui/desk/companion.jai`, 2026-12-02): a window
that belongs to another, its owner, and lives beside it. `COMPANIONS`
lists which windows have which: the launcher's chat (ときめき.exe's, below
it) and the Live Preview (Game Properties', right of it). A companion
(`Desk_Win.companion_of`, `dock`):

- is docked to one side of its owner (`companion_docked_rect`, a 16 px
  gap; its `offset` is from the docked place) and, while linked
  (`Desk_Win.linked`, below), moves with it. Not linked, the two move on
  their own: when the owner moves, the companion's offset takes the move
  back (`companion_follow`, from the owner's place last frame, in logical
  pixels so a DPI change isn't a move). So a companion pulled away from
  its owner parts from it and stays where it's left; brought back near,
  it links again and moves with it from there. Dropped within 18 px of a
  docked place on any side, it docks there (`companion_settle`); a double
  click on its title, or "Dock to Owner" in its window menu, docks it on
  its own side; shown again after being closed, it's docked. Docking
  links it. It's kept on the desktop
  without changing the offset, so it stays docked when its owner goes
  near an edge. Opening beside an owner near the edge moves the owner
  over to make room (`companion_make_room`);
- hides while its owner is minimized (`desk_visible`), and minimizing or
  restoring it does its owner; closes when its owner closes
  (`close_companions`); closed on its own (its ×), the owner's window
  menu lists its companions with a check mark to show it again
  (`WIN_COMPANION`). The chat and the launcher are kept when closed:
  ときめき.exe opens both again; an important line while the chat isn't
  shown is a tray balloon;
- has no taskbar button (the owner's stands for the group and is pressed
  while any of it is in front); `desk_raise` raises the group (the owner,
  then its companions, the one clicked in front); an owner and its
  companions show active together; a companion's keyboard focus counts
  as its owner's (the launcher's widgets keep the keys while its chat has
  the focus); Alt+F4 closes the focused window, a companion on its own;
  Cascade and Tile leave companions with their owners;
- shows its owner in its title bar (`draw_companion_frame`, a 22 px bar):
  a link badge (two chain links) for the heart, "Owner ▸ Title" with the
  owner's name dimmer (the ▸ is drawn: the font has none), only a close
  button;
- is joined to its owner by one gel link while linked
  (`draw_companion_link`, 2026-12-02; it replaced two clasps). It's drawn
  behind both windows (just before the owner, which is under its
  companions), between their facing edges, level with the middle of what
  the two have side by side (slanted when they have nothing). It's an
  hourglass tube, like water between the windows (the shader's `LINK`
  shape, `shade_link`: two halves, each curving in from its window to the
  middle): 13 px half thick where it meets the windows, pinched to about
  three quarters of that between them when docked, both thinner the
  farther it's pulled (to a quarter at its reach). Past 60 px
  between its ends it breaks in the middle (no longer linked): each half
  draws back into its window, its tip rounded (a round cap that thickens
  a little after the break, never fuller than the half where it meets its
  window). Within 40 px it grows out of both again and joins, linked again (`Desk_Win.link`, a slightly
  under-damped spring, so it wobbles; it draws back a little slower than
  it joins). Shown again (the owner restored, the companion reopened), it
  grows out the same way. Blue while the group is active, grey when not;
- remembers its offset (desktop.ini `window=`, the class's key; the
  chat's is now `chat_dock`, and its old free-standing `chat` place is
  dropped). The class's `w`/`h` is its size; 0 is the owner's along the
  docked side.

**Live Preview** (`apps/crt_preview.jai`, 400 px wide, the owner's
height): a picture through the game's own CRT pipeline
(`native/src/render/crt_d3d11.jai`, the same code the game presents
with), run on the launcher's device (`renderer_device`) into a GPU
target picture (`renderer_create_target`) every frame, with the TV and
settings being edited, before Apply. Every frame is a new source frame,
so afterglow, dot crawl and RF snow move as in the game. *Picture*: a
scene (a date background from the Image Viewer's library, `D_01_54`, or a
painted sky without the library, over a dialogue box as the game draws
it) or a test card (bars, a grey ramp, 1 and 2 px stripes, a 1 px
checkerboard, text, a grid and a circle), both 320 x 240, drawn once with
the UI's own drawing offscreen (`renderer_capture`). *Size*: Fit (the
whole screen in the window; the phosphor mask only shows from 900 lines,
as in the game, which the caption says), Game window (the size the game's
window opens at on this monitor: 720 lines at 96 DPI, scaled) or Full
screen (the monitor), each one pixel for one and dragged to look around.
With no TV it shows the picture's pixels as squares. The caption names
the TV (", adjusted", "(not applied yet)"). On another device (after a
device loss) the pipeline is made again on the new one (`crt_release`,
`crt_init`).

**Names.** The launcher loads the native sources (`native/src/port.jai`)
next to its own, so names can't clash: the native `Input`/`input` became
`Controllers`/`controllers` and `Screen` `Screen_State`. File-scoped
names (`#scope_file`, e.g. the presenter's `device`) shadow the launcher's
globals and are fine.

The renderer and platform layers are split per system: D3D11 on Windows,
Metal on macOS ("On macOS"), Vulkan on Linux ("On Linux").

## Music player (2026-12-02)

The PC side's desktop has a **Music Player**. It's on the desktop as an icon (a CD behind a blue glass ball with ♫, like the player's Play button; `look.jai`) and under Start ▸ Programs ▸
Music Player, and it plays the game's soundtrack live in the launcher.

It's a launcher feature only. `tokipatch/` (Python), the bundle, the patched
output and `tokipatch-cli.exe` don't know about it, and the patcher's
output is unchanged.

### Where the music comes from

The launcher copies the music from the player's disc when either of these
finishes, unless a current library is already there:
- it has patched the disc (`poll_patch`, `.DONE`);
- it has built the PC version (`poll_build`).

The copy runs on a worker (`Music_Task`, `app/src/music/extract.jai`). The
disc is opened read-only through the virtual disc (`vdisc_open`, `iso_list`).

When there's a checked disc but no library, the player also offers "Copy the
music", and the icon's menu has "Copy the Music from the Disc". Nothing is
copied in the screenshot harness.

The library is in `%LOCALAPPDATA%\TokimekiPatcher\Music`, about 115 MB:

| Path | What |
|---|---|
| `seq\NAME.SEQ`, `.VH`, `.VB` | The 63 sequenced-music containers and their banks from `CDROM/VAB_SEQ`, as they are |
| `xa\BGM378.xa` | The raw 2352-byte sectors of `CDROM/XA_G/BGM378.XA` (68 MB) |
| `cdda\track02.pcm` | Track 2 (45 MB), when the cue names it |
| `reverb.bin` | The game's reverb preset (mode 3) from the libspu table in its EXE (`0x800DCCF0`) |
| `music.ini` | The index of everything above, written last |

`music.ini` goes through a `.part` file and a rename, so a copy that stopped
halfway is never played. Its lines:
- `format`: `MUSIC_FORMAT`, currently 2. A library of another format counts
  as missing and is copied again.
- `reverb_work`: the reverb work area, from the EXE's table at `0x800DCCA0`.
- `seq=NAME,slot,byte`: one per sequence (177).
- `xa=file,chan,first,last,coding`: one per stream of 5 s or more (38).
- `cd=first,last`: one per piece of Track 2. A piece is a run of sound
  between silences; there are 2.

### Playing

`app/src/music/player.jai` runs a feeder thread that keeps the WASAPI ring
(`native/src/audio/wasapi.jai`) 0.15 s ahead. The music doesn't depend on the
UI loop, which slows down when calm and stops when minimized. The launcher
has no runtime context, so the thread starts the output with
`audio_out_start_from` and stops it with `audio_out_stop`.

The UI sends commands under a mutex: play, pause, resume, stop, seek. The
thread reports the piece, the position, the loops and a scope.

There are three sources:
- **CD audio:** `track02.pcm` between the piece's sectors. Seekable.
- **XA:** every 8th sector of `BGM378.xa` from the stream's first. It's
  decoded and resampled by the PC version's own `xa_decode_sector` and
  `xa_resample` (`native/src/audio/cd.jai`). Seekable.
- **SEQ:** `app/src/music/seq.jai`, a sequencer that does what the game's
  libsnd does (game-internals §14). It drives the PC version's sound chip
  (`native/src/audio/spu.jai`) through its global `spu`. That global is free
  in the launcher's process because the game runs in its own.

**Repeat** is on by default:
- On: a piece plays again forever, and a SEQ song loops as it does in the
  game.
- Off: playback goes on to the next piece. A looping song fades out over
  8 s after its second loop.

Playing the game (`start_play`) pauses the music. Closing the window stops
the music and closes the audio device.

### The window

`app/src/ui/desk/apps/music.jai`, `Win_Kind.MUSIC`, has:
- a lit display: title, group, time or loop count, and a scope;
- the pieces, in groups. Right-clicking one selects it and opens its menu
  (`Menu_Context.MEDIA_ITEM`, 2026-12-03): Play, **Open File Location**
  (Explorer opened on the file it plays from, selected: `seq\NAME.SEQ`,
  which may hold several songs; `xa\BGM378.xa` for every streamed piece;
  `cdda\track02.pcm` for the CD audio; these are the game's own formats,
  not files a media player opens) and **Open Folder in Windows**;
- next to Visualizations on the deck, a folder button that opens the
  library's folder in Windows (also in the title bar's window menu);
- at the bottom, a deck in the style of Windows XP's Media Player
  (`draw_music_deck`, redesigned 2026-12-02):
  - a seek bar with a round knob at the playhead, the elapsed time on its
    left and the length on its right. Only XA and CD pieces can be
    dragged; a SEQ song loops, so its groove stays empty and the right
    side shows the loop;
  - round glass buttons centred under it (`music_orb`): Stop, Prev, a
    bigger blue Play/Pause in a silver bezel, Next, and Repeat, which is
    lit while on;
  - the volume at the right, a speaker and a slider with the same knob,
    shown when the window is wide enough;
  - at the left, **Visualizations** (an equalizer glyph, lit while on).

**Visualizations** (2026-12-03, `apps/music_vis.jai`), after Windows Media
Player's of the early 2000s, take the list's place; the button again (or V)
brings the list back. The player's thread keeps every frame it queues in a
mono ring (`music.wave`, 16384 frames); each UI frame takes the 2048 being
heard now (the ring's newest less `audio_out_queued()`), runs a Hann-windowed
FFT, and reduces it to 40 log-spaced bands from 50 Hz to 11 kHz (lifted
4 dB an octave above 300 Hz), bass/mid/treble levels and a beat. Four styles:
**Bars** (falling caps, a mirrored floor), **Sakura Swirl** (petals turning
with the bands and the bass, sparks on the treble), **Ring** (the waveform
round a circle with spreading afterimages), **Waterfall** (the spectrum's
last 1.5 s going back into the distance). A click on the picture goes to the
next style; the name with arrows shows in the corner while the mouse is
over it; Up/Down change it from the keyboard.

**Mini Player** (2026-12-03): a button left of Minimize in the title bar
(only once there's music), the window menu's *Mini Player*, or a double
click on the mini player's title to come back. The window becomes 420×214:
the display over the deck, no list, no status bar, not resizable, its top
right corner where the full window's is (so the button stays under the
mouse). With Visualizations on, the display's scope shows the chosen style
small. The full window's place and size are what `window=music` keeps.
`music_view=<visuals>|<style>|<mini>` in desktop.ini keeps all three.

`--screenshot … --screen native-music` draws the window as if playing (the
library from `--output`, or the user's, only read; `--hover` takes
`:`-separated words: `paused`, `visuals`, `mini`, `name` (the style's label)
and a style number, e.g. `mini:visuals:1`; the visualizations are fed from
the piece's own sound, rendered by `music_prime_wave`, not heard).

The disc has no song titles, so the names come from the file names
(`app/src/music/titles.jai`). NARR_VOL is the title theme.

Keys:

| Key | Action |
|---|---|
| Double-click or Enter | Play |
| Space | Play or pause |
| Up, Down | Choose a piece (with the visualizations shown: change them) |
| V | Visualizations or the list |
| Left, Right | Seek 5 s |

### Development modes

These run the same code as the player, without a window:
- `TokimekiPatcher.exe --music extract <disc> <dir>`
- `TokimekiPatcher.exe --music list <dir>`
- `TokimekiPatcher.exe --music render <dir> <piece> <out.wav> [seconds]`

### Checked (2026-12-02)

- Extraction from the real disc.
- A render of the title through `--music render`, against the PC version's
  recording of the title (`tkn play --wav`):
  - the loudness envelope correlates 0.994 at 0.25 s;
  - the level is within 2% (0.978);
  - left and right match.
- No clipping in the SEQ, XA or CD renders.
- The optimized build renders a minute of SEQ in 1.3 s.
- The PC version's audio is byte-identical before and after
  `xa_decode_sector` was made shared: 70 s from boot through the narrated
  attract, recorded with `tkn play --wav`.

**Not checked:**
- the other 176 sequences against the game (only the title was compared);
- which XA streams are music and which are narration (sorted by
  measurement only: pauses and stereo width);
- what the two CD pieces are;
- the window on screen at other DPIs;
- a device change while playing.

## Save Viewer (2026-12-02)

The desktop's **Memory Card** icon and **Manage memory card** under Play
open the Save Viewer (`app/src/ui/desk/apps/saves.jai`) on card 1.
Viewing a card and its Tokimeki Memorial saves is read-only. **Import**
copies a card into slot 1 and keeps the old one as `card1.mcd.bak`
(`start_card_import`). Import is available from the viewer's File menu
and toolbar, the Start menu and save-data's right-click menu. You can
also drop a card on the desktop to import it.

**What it reads.** The parser is `app/src/saves/tokisave.jai`, a reading
of game-internals §15:
- **The card:** every save's file name, blocks, Shift-JIS title (code
  page 932, `sjis_to_utf8` in `files_windows.jai`), icon (CLUT and up to
  three 16×16 4-bpp frames), and the directory frames' checksums.
- **Each Tokimeki file:** both payload copies' checksums, and the copy
  the game would load.
- **An album:**
  - the date and school year;
  - the player's name, nickname, club, birthday and blood type;
  - the nine stats (16.16, shown as the whole number the game shows);
  - each character record: affection, the base of the second score, met,
    Yoshio's warning flag, club and birthday;
  - the endings seen.
- **The system file:** the endings seen, the album played last, and each
  album's summary (date, names, club).

The card-image basics (`CARD_SIZE`, `format_card`,
`card_image_from_file`, `card_file_names`) moved from the port's
`hle/memcard.jai` to `native/src/hle/card_image.jai`, which needs no
runtime, so the launcher and `app/tests/save_test.jai` share it with the
port.

**The window.**
- **The toolbar:** Card 1 and Card 2 (the game's `card1.mcd` and
  `card2.mcd` in save-data), Open... (any `.mcd`, `.mcr` or `.gme`,
  looked at without importing it), Import... and Refresh (F5).
- **At the left:** the card's saves, each with its animated icon (drawn
  as 256 small rects at about 5 frames a second, still with reduced
  motion), and under them a meter of the blocks used out of 15.
- **At the right:** the chosen save as a property sheet.
  - An album has four tabs:
    - **Profile:** the name, date and school year, nickname, club,
      birthday, blood type, school day, endings seen, whether the save
      data is OK (both copies, one copy, or damaged) and its file.
    - **Stats:** the nine stats as bars on one scale (the next hundred
      above the highest). Stress is pink.
    - **Girls:** the twelve girls. Each met girl shows her affection,
      club and birthday, with ♥ (met), ★ (her ending seen in this album)
      or ! (Yoshio's warning). An unmet girl shows "???", as the game
      does.
    - **Raw:** the payload in hex, with the field under the mouse named.
  - The system file has Albums and Raw.
  - Another game's save shows a General page.
- **The status bar:** the saves and blocks used, and the card's file
  name. While the game runs it adds that the card may change.

The viewer reads the card again within a second after the file changes
(the game writes it 30 frames after a save). One window in all; it
reopens on its card after a restart (`open=saveview|1`). Double-clicking
a card in save-data opens it there (Properties still lists the names,
now reading `.gme` correctly). Run accepts `saves`.

**Not shown on purpose:**
- The girls' mood and rank. The game computes them from the affection,
  a second score built from the player's stats, and per-girl tables in
  the EXE (game-internals §15). The viewer shows the stored values only,
  with a note that they aren't the whole story.
- The bomb. No bomb flag was found; the stored flag that's proven is
  Yoshio's warning, so that's what it's called.
- The girls' blood types: what the stored bits mean for them isn't
  proven.

**Japanese text.** The atlas has kana but only a few kanji
(`app/bake.jai`), and the bundled fonts are subsets, so the kanji can't
simply be added. Full-width letters and digits are shown as ASCII, and a
character the font lacks is shown as "?". A player name in kanji shows
as "?" (only on the screen; the save is untouched).

**Development mode.** `--screenshot out.png --screen native-saves
[--output card.mcd] [--hover profile|stats|girls|raw|system]` draws the
viewer on a card file. Without `--output` it uses the player's card 1,
read only.

### Checked (2026-12-02)

- `app/tests/save_test.jai`:
  - a card built in the test: names, Shift-JIS, signed scores, flags,
    birthday and blood type, the icon's pixels and colours, a system file
    with copy 0 damaged loaded from copy 1, another game's save;
  - when present, every card in `.emu/memcard_backup/` (95/4/4 and
    95/4/23): both copies valid, Shiori 48/25 on 4/23, the girls' clubs,
    the player's 1/1 and A.
- Screenshots (`--screen native-saves`) of every page on copies of the
  95/4/23 and 95/4/4 cards and of a missing card, at 96 and 144 DPI and
  at 1100×760, debug and release builds. The card file's SHA-256 was the
  same before and after.
- `engine_test`, the Python tests, `tkn` and the release launcher build.

**Not checked:**
- the live window: the double-click on the icon, the menus, the
  Open/Import pickers, the Card 1/Card 2 switch, the reload when the game
  saves, reopening after a restart;
- a card from another game or a DexDrive `.gme` on screen;
- an album later than 95/4/23 (no such test save): stats over 100, met
  girls other than Shiori, endings, Yoshio's warning;
- the system file's summaries for more than one album.

## Image Viewer (2026-12-02)

The desktop's **Image Viewer** (`app/src/ui/desk/apps/pictures.jai`) shows
the game's pictures. It's on the desktop, under Start ▸ Programs, and Run
`pictures` or `imgview`. Like the Music Player it's a launcher feature
only: the patcher, the bundle and its output don't change.

### Where the pictures come from

`app/src/pictures/extract.jai` decodes them off the disc on a worker,
through the virtual disc (`native/src/vdisc.jai`), so they're the
English-patched bytes (the sports-day cards come out in English). It runs
where the music copy runs, unless a library is already there:
- after a patch (`app.jai`, `pictures_extract_after`) or a native build
  (`native_side.jai`);
- from the viewer's empty window (*Extract the pictures*), File ▸ *Extract
  the Pictures from the Disc*, and the icon's right-click menu.

What it decodes (`app/src/pictures/decode.jai`; formats in game-internals
§7):
- every BS still (313; categories Main screen, Dates, Events, Prologue,
  Specials, Menus), with the MDEC decoder shared with the PC version
  (`native/src/hle/mdec_decode.jai`) and the tables read from the EXE;
- the 164 portraits of `BUSTUP/` (Portraits): each pose with each of its
  different faces, 1,436 pictures, head, body, side strips and face put
  together as the game does (`portrait_decode`; game-internals §7
  "Portraits"), named `HU02_03` and titled "Shiori 02, face 3";
- the event pictures of `EVENT/` (Events, beside the `I_` stills): 77
  pictures of 320×160 from 75 files, two of them (Mira's and Mio's
  event 10) in a summer and a winter version (`event_decode`;
  game-internals §7 "Event pictures"), titled "Shiori event 01", and
  the prologue's eight cut-ins (`PROLODIR/CUT_xx`, Prologue, the same
  layout with the CLUT at `0x18000`; `FUKUTEST/NOZOKI` too, in Events);
- the scene animations of `MAIN_SD/`, `CLUB_SD/`, `HOLI_SD/` and
  `ETC_SD/` (Animations): 139 storyboards from 72 files, one per outcome,
  the player and the girl who joins in placed as the game places them, a
  panel each time a frame changes, four to a row (`sd_board`;
  game-internals §7 "Scene animations"), titled "Weekday 00, version 1
  (summer)";
- the ending pictures of `END_OBJ/`, `LASTPHOT/` and `STAFF2/` (Endings):
  each girl at the tree (17, with Mio without glasses, Nozomi's second
  and unused versions and the ending alone), the 13 last photos and the
  all-clear picture, and the staff roll's 28 sets of three portraits
  (`grid_decode`, `staff_decode`; game-internals §7 "Ending pictures"),
  titled "Shiori's ending", "Last photo: Shiori", "Staff roll: Shiori";
- the sprite sheets of `BUNKASD/`, `TARA_OBJ/`, `FUKUTEST/` and `EVENT/EV_HI06` (Sprite
  sheets; the prologue's pictures in Prologue): 32 files, each file's
  128×128 sheets side by side, three or four to a row, each with the CLUT
  its sprite parts name (`SHEET_SETS`, `sheet_set_decode`; game-internals
  §7 "Sprite sheets"), titled "Festival stage: Kintaro Samurai";
- the menu sheets of `TITLE.NBN`, `OPTION.NBN` and `MAINROM.NBN` (Menus;
  5 pictures: the attract photos, the lawn, the title's sprites, the
  Options page, the main screen), the goldfish game's, the shooter's,
  TwinBee's, the shooting gallery's and the club contest matches' sheets (Minigames), the ending's two layers (Endings), name entry's strip and Shiori picture and the calendar's 36 month pages (Menus) and the sports day races' (Sports day), each sprite in the CLUT the game drew it with, from tables
  made from the native port's VRAM dumps (`UI_PICTURES`, `ui_sheets.jai`,
  `ui_picture_decode`; game-internals §7 "Menu and minigame sheets"),
  titled "Title screen: the photos";
- the school trip's seven battle backgrounds (Battles; 320×168, frame 0
  of each `BATTLE/` file's own frame table, `battle_decode`;
  game-internals §7 "BATTLE"), titled "Battle: the habu snake"; and the
  sprites of the six enemies, three helpers, the hero, the twelve
  companions and the twelve club skills (35 sets), every frame of a set in
  one grid (`battle_sprites_decode`), titled "Battle sprites: Shiori";
- `FUKUTEST/EFONT162.TIM` (Other);
- the five sports-day cards (Sports day; the tile pictures of
  `tools/make_sports_cards.py`);
- the 13 save icons from the EXE (Save icons, the three frames side by
  side).

2,173 pictures, about 61 MB, 13 s in a release build (332, 28 MB and
3.6 s before the portraits). They're PNG files in
`%LOCALAPPDATA%\TokimekiPatcher\Pictures\<Category>\NAME.png`, indexed by
`pictures.ini` (`format=20`, then `pic=category|file|title|w|h|disc
file|offset`; for a portrait the offset is its face tile's), written as
`.part` and renamed last, like `music.ini`. Each category lists its
pictures by file name. A
higher `PICTURES_FORMAT` (`library.jai`) makes the next patch or build copy
them again: that's how later families get added to an existing library
(format 2 added the portraits, 3 the event pictures, 4 the scene
animations, 5 the ending pictures, 6 the sprite sheets, 7 the battle
backgrounds, 8 the battle sprites, 9 the party's and helpers'
sprites, 10 the menu sheets, 11 the goldfish game, 12 the sports day's races and `EV_HI06`, 13 the shooter and TwinBee, 14 the ending's layers, 15 name entry, 16 the calendar, 17 the prologue's cut-ins, 18 `FUKUTEST/NOZOKI`, 19 the contest matches, 20 the shooting gallery).
Problems with single files are skipped and listed, not fatal.

`render/png.jai` writes them compressed (LZ77 with fixed Huffman codes,
`zlib_compress`), RGB when opaque, and reads PNGs back (`read_png`: 8-bit
grey/RGB/RGBA and palettes of 1–8 bits, not interlaced) through the
toolchain's `inflate`.

### The window

- **Open in Windows** at the right of the toolbar (and File ▸ Open Folder in
  Windows) opens the library's folder in Windows; right-clicking a
  thumbnail or the shown picture, or File ▸ Open File Location, opens
  Explorer with that picture's PNG selected (2026-12-03; not for a
  picture read straight off the disc).
- **Thumbnails:** the categories at the left with their counts, a grid at
  the right. A worker reads and shrinks each picture (tiny ones enlarged
  by whole pixels), and the UI packs them into 1280×960 pages of 160×120
  cells, one texture a page (`pictures/viewer.jai`). Arrows, Home/End and
  Enter work in the grid; a double click opens.
- **A picture:** fitted to the window at a whole number of physical
  pixels per picture pixel, so the pixels stay square and even. The wheel,
  + and − zoom, dragging pans, Home fits, Left/Right go through the
  category, Backspace/Esc go back. View ▸ *Smooth* filters it instead.
  The status bar gives the name, its size and its place in the category.
- File ▸ *Copy to Desktop* copies the PNG into the desktop's folder.
- A `.png` on the desktop opens in it, and so does a `.BS` or `.TIM` in
  the CD-ROM's window: decoded straight off the disc on a worker.
- It's in the windows reopened after a restart, and has a Help topic.

### Pictures in the renderer

Images are RGBA textures beside the font atlas (`render/d3d11.jai`):
`renderer_create_image`, `renderer_update_image`, `renderer_free_image`.
`draw_image(rect, id, uv, tint, smooth)` adds a quad of kind 2 (linear) or
3 (nearest) that samples `t1`; the draw list is split into runs that share
a picture. The renderer keeps each image's pixels (premultiplied), so the
textures are made again after a device loss.

**Development mode.**
- `--pictures extract <cue> <dir>`, `--pictures list <dir>`, `--pictures
  decode <exe> <file> <out.png>`.
- `--screenshot out.png --screen native-pictures [--output dir] [--hover
  view|smooth|empty|disc|portraits|portrait] [--disc cue]` draws the
  viewer on a library (without `--output`, the player's, only read): the
  thumbnails, the first picture (`smooth` with View ▸ Smooth), the empty
  window, a still read off `--disc`, or the Portraits category's
  thumbnails and its first picture.

### Checked (2026-12-02)

- `app/tests/pictures_test.jai`: compress/inflate round trips with the
  Adler-32, PNG write and read (RGB, RGBA, a palette with a clear colour),
  junk refused; with the disc, all 313 stills decode, the `C_` and `X_`
  ones at their sizes, none a flat colour.
- The decoded pictures looked at: the school gate, the cherry blossoms of
  NAME_SAK, the prologue's 640-wide pan, the library strip, a bedroom, the
  English Spoon Relay card, a save icon, the shooter's two version-3
  pictures, the TIM font.
- Screenshots of the thumbnails (96 and 144 DPI), a picture (debug and
  release), the empty window and a still off the disc.
- The MDEC decoder moved to `mdec_decode.jai` unchanged (the same lines);
  `tkn` builds.

**Not checked:**
- the live window: the icon, Start menu and Run, scrolling the grid,
  zoom, pan, prev/next by mouse and keys, Copy to Desktop, a `.png` on
  the desktop, the CD-ROM's `.BS`, reopening after a restart, a device
  loss;
- the copy after a real patch or build in the live window, and its
  announcement;
- the BS stills against the PC version's own frames (the decoder is the
  same, the VLC stage is the launcher's).

**Not in it yet** (later phases): the portraits (`BUSTUP/`), event
pictures (`EVENT/`), the scene animations (`*_SD/`), the ending's pictures
(`LASTPHOT/`, `END_OBJ/`, `STAFF2/`), the UI sheets, the battle
backgrounds, the movies.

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
the selected translation folder (minus `extra/` and generated `.tkp` files)
and `tokipatch/*.py` (minus `bundle.py` and `__main__.py`). Logical paths
start with `translation/` and `tokipatch/`. Text uses LF for hashing so
copies in different locations and CRLF checkouts have the same ID.

### Custom translations

See [Making your own English translation](custom-translations.md) for the
Python workflow. **Change English translation** appears on the English disc
selection and ready screens and under Play on the PC side. Both shortcuts
open Control Panel with Translations selected and Translation Properties
in front. On first entry, `system_frame` waits until `reopen_windows`
has restored the desktop so the launcher won't cover the settings.

Control Panel → Translations manages the v2 files in
`Translations/` alongside `settings.ini`. The launcher starts with the
embedded bundle. The `translation` setting selects a managed filename
(empty for built-in) and `translation_sha256` pins the installed bytes.
The revision shown in About identifies the source inputs. Neither value
authenticates an author. Import checks the format, CRC, nonempty tables
and target track size and original CRC against the embedded bundle.
Installation stages a copy and checks its SHA-256 again before renaming.

The GUI offers a legacy adjacent `english.tkp` once on the PC desktop
(`translation_migrated`). Standalone CLI tools retain the adjacent file
override and tokipatch-cli still accepts `--bundle FILE`. Selection
waits for users of the previous bundle to finish before replacing it,
restarting discovery and checking both disc selections again.
`--screenshot FILE --screen native-translations` shows the property sheet.
Add `--output PATH.tkp` to preview an import without installing it.

### Bundle contents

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
bundles (no copies) are no longer supported.

## Building

Requirements:
- Jai beta 0.3.003 (`jai` on PATH, or `~/jai/bin/jai-linux` on Linux)
- the MSVC linker (Visual Studio Build Tools), which Jai uses on Windows.

```
jai app/build.jai               # optimized (LLVM): the default
jai app/build.jai - debug       # unoptimized, quick to compile: UI work only
jai app/build.jai - cli         # only the command-line tool
jai app/build.jai - assets      # check or regenerate just the launcher's assets
jai app/build.jai - out=DIR     # executables to DIR (app/build's copy can't be replaced while it runs)
```

**Jai 0.3 macros.** Local macros can refer directly to the surrounding
procedure's locals. Use `return,invoker` for exits from the procedure
(for example, a failed read in `pictures/decode.jai`). An ordinary
`return` exits only the macro. In `render/draw.jai`, `push_clip` uses
`defer,scope(caller)` to restore the clip when the caller's block ends.
`sd_frame_pixels` binds only `x`, `y` and `v` for the inserted pixel code.

**The default build is optimized** (since 2026-11-30; `- release` is
still accepted). The game the launcher starts runs this exe's own native
code (software renderer, sound, movies), so an unoptimized launcher plays
it choppily. Measured with `TOKI_FRAME_STATS=1` on the attract screens:
the debug build's frames took 9–23 ms (up to 49 ms) and 30–98% missed
their 16.7 ms tick; the optimized build's 1.4–3.8 ms, none late, the same
through the launcher's Play. A debug build says so under *Play*
(`LAUNCHER_DEBUG_BUILD`, set by `app/build.jai`).

Output goes to `app/build/` (gitignored):
- `TokimekiPatcher.exe`: the app, one self-contained file of about 6 MB.
  The bundle, font atlas and shader bytecode are embedded. Its only runtime
  dependencies are Windows system DLLs.
- `tokipatch-cli.exe`: the same engine without a window.

Since the launcher contains the native port, `app/build.jai` also compiles
the presenter's shaders into `native/.build/gen` (`native/shaders.jai`).
The exe is about 6.3 MB (11.6 MB unoptimized).

For fonts and icons, `app/build.jai` compiles and runs the optimized host
program `app/bake_assets.jai` on demand, even in a debug build. It runs
`app/bake.jai`'s rasterization and supersampling loops as native code.
The helper stays in `app/.build/` and never ships. On Windows the generated
files in `app/.build/gen/` include
- `fonts.tkfa`: an SDF glyph atlas, rasterized with FreeType's SDF renderer
  (40 px base size, 8 px spread) from the subset fonts in `app/assets/fonts/`;
- `ui_vs.cso` and `ui_ps.cso`: `app/src/render/shaders.hlsl` compiled with
  d3dcompiler (vs_4_0 / ps_4_0);
- `app.ico`: the app icon. It is drawn from SDFs at 9 sizes: a pink rounded
  square with a cream heart and a gold sparkle.

After linking it adds a per-monitor DPI manifest and the icon to the exe
(`Windows_Resources`).

**Asset cache.** The launcher and `tkn` use the same shader compiler
and cache in `native/shaders.jai`. Each self-contained HLSL entry point
has its own stamp. Fonts and icons have one stamp per group.
`native/build_cache.jai` fingerprints the recipes, source files and generated
contents. A missing, empty or modified output triggers a rebuild, including
empty placeholders from `check_os.jai`. Changing a font leaves the icons
alone. Shader keys include the profile, entry point and, on Linux,
`glslc --version`. Metal shaders remain embedded as source. To force
regeneration after replacing a system library, remove the relevant
`.stamp` files in `app/.build/gen` or `native/.build/gen`.
Run `python3 tools/check_bake.py ~/jai/bin/jai-linux` to test the cache
in a temporary tree without a disc.

**Fonts.** *M PLUS Rounded 1c* (SIL OFL 1.1, no reserved font name),
subset with fonttools to Latin, Latin-1, kana and the punctuation the UI
uses:

```
uv run --with fonttools pyftsubset MPLUSRounded1c-Bold.ttf --text=... --unicodes=U+00A0-00FF,U+3041-3096,U+30A1-30FA
```

The OFL text is in `app/assets/fonts/OFL.txt`. To add a character to the
UI, add it to the subset and to the matching set in `bake.jai`. Its `…`
is the centered Japanese form, so English UI text uses `...`.

### On macOS (2026-12-03)

The launcher and the PC version are being ported to macOS with Metal, for
Apple Silicon and Intel Macs, released as **two separate builds** (never a
universal binary). The phases are in NEXT_STEPS.md "Port the launcher and
the PC version to macOS". `tokipatch-cli`, the app's tests and the
launcher build there and ship as an `.app` (below), the game builds and
plays (docs/native-port.md "Building the game on macOS", "Playing on
macOS").

Requirements: Jai for macOS (`jai-macos`, universal) and Xcode's command
line tools (Jai links with Apple's `ld`). If macOS refuses to load a
library from the Jai install ("library load disallowed by system policy",
e.g. `freetype.dylib` while baking), the download still has its quarantine
flag: clear it on the Jai folder.

```
jai app/build.jai - cli                             # Apple Silicon: app/build/macos-arm64/
arch -x86_64 ~/bin/jai/bin/jai-macos app/build.jai - cli   # Intel: app/build/macos-x86_64/
```

**The CPU built for is the compiler's own.** The programs run code at
compile time (`#run`), and a cross-compile runs the *target's* code: the
arm64 compiler can't run x86-64 code (it refuses Basic's `#asm`), so Intel
builds use the compiler's x86-64 half under Rosetta (`arch -x86_64`;
`jai` is a shell alias, so give the full path). arm64 builds use the LLVM
backend even in debug: Jai's own backend makes only x86-64 code.

**Files** (`app/src/platform/files_posix.jai`, the same procedures as
`files_windows.jai`):
- positioned reads and writes are `pread`/`pwrite`; `os_move_replace` is
  `rename`;
- `os_copy_file` first tries an APFS clone (`clonefile`: instant, the
  blocks are shared until written), else copies in 8 MB pieces with the
  same progress and cancel. A whole patch takes about 0.12 s;
- a `.cue`'s text is UTF-8 when it is valid UTF-8, else Shift-JIS (a cue
  made on a Japanese Windows), as Windows reads it in its ANSI code page;
- `sjis_to_utf8` uses CoreFoundation's `kCFStringEncodingDOSJapanese`
  (0x0420, code page 932, Windows' own Shift-JIS). 0x0421 is *Chinese*
  (GBK) and turns ときめき into 偲偒傔偒;
- paths use `/`; `path_absolute` resolves `.`/`..` without touching the
  disk, like `GetFullPathNameW`.

**Checked (2026-12-03):** `tokipatch-cli` on macOS, arm64 natively and the
x86_64 build under Rosetta, wrote output byte-identical to `python -m
tokipatch` (all three files, `cmp`), and `--verify` matched the reference
CRC. `engine_test`, `save_test`, `pictures_test` (with the disc: every BS
still, sheet and set), `settings_test` and `crt_test` pass on macOS.

**Checking the Windows side from a Mac.** `tools/check_windows.jai`
type-checks the Windows launcher, CLI, `tkn` and every test without
building them (Jai's `.NO_OUTPUT`, `os_target = .WINDOWS`):

```
arch -x86_64 ~/bin/jai/bin/jai-macos tools/check_windows.jai
```

It writes empty `.cso` placeholders for the D3D shaders (they can't be
compiled off Windows; a Windows build compiles them again first) and bakes
the font atlas if it's missing. It needs every compile-time file read to
run on the compiling machine: **a `#run` that reads a file is
`#run,host`**, with its own `#import "Basic"; #import "File";` inside
(the host workspace sees none of the program's declarations) and an
explicit return type. `pictures/decode.jai`'s VLC table is
`#run,stallable` (it stalled only in the cross-compile of
`pictures_test`). A deliberate type error in `files_windows.jai` was
reported, so a clean check means the Windows code still compiles; it
still has to be built and run on Windows.

**The launcher on macOS (M1, 2026-12-03).** `jai app/build.jai - debug`
(or `arch -x86_64 ~/bin/jai/bin/jai-macos app/build.jai - debug`) builds
`TokimekiPatcher` beside the CLI. The load lists in `gui.jai`,
`native/src/common.jai` and `native/src/port.jai` pick a file per system;
the macOS ones:

| File | What it does |
|---|---|
| `app/src/platform/objc.jai` | Calls Objective-C: `objc_msg(obj, "selector:", R, args...)` / `objc_send` (no result) / `objc_rect` (an `NSRect` result: `objc_msgSend_stret` on x86-64), `ns_string`, `objc_define_class` for the window's own classes. `objc_msgSend` is looked up once with `dlsym`: a `#foreign` declaration clashes with the Objective_C module's (another type), which some module pulls in on x86-64. Frameworks reached only through `objc_msgSend` are `#library,system,link_always`. |
| `app/src/platform/window_macos.jai` | The window (`window_windows.jai`'s procedures and globals): an `NSWindow` with a full-size content view and the title bar's buttons hidden, so the app draws its own chrome; clicks in `chrome_caption_height` go to `performWindowDragWithEvent` (a double click zooms), the edges are AppKit's. `window_dpi` is 96 × `backingScaleFactor`. Keys become Windows virtual-key codes, so `settings.ini` and remapped keys mean the same on both systems; Cmd acts as Ctrl, Option as Alt (menu mnemonics), Cmd+W as Alt+F4, Ctrl+click as a right click. Closing (the red button's place, Cmd+Q) sets `close_requested` and is refused to AppKit, so unsaved notes are asked about as on Windows. During a live resize an 8 ms timer in the common run-loop modes draws through `window_frame_callback`. `pick_file` from a worker thread runs `NSOpenPanel` on the main thread (`performSelectorOnMainThread`) and waits. `os_message_box` is an `NSAlert`; shell calls go through `NSWorkspace`. |
| `app/src/render/metal.jai`, `shaders.metal` | The renderer (`d3d11.jai`'s interface). `shaders.metal` is `shaders.hlsl` translated by hand; its source is embedded and compiled at startup (`newLibraryWithSource`), so neither the build nor the player needs Metal's compiler. Check it with `xcrun -sdk macosx metal -c app/src/render/shaders.metal -o /dev/null`. Textures are *managed* and filled with `replaceRegion` (Intel Macs can't have shared textures); `renderer_capture` synchronizes with a blit and reads back with `getBytes`. Instances go into three shared buffers in turn, each waiting for its last command buffer. The `CAMetalLayer` is BGRA8 with an **sRGB colour space**, so macOS's colour management leaves the colours as drawn. There's no device loss on Metal (those procedures do nothing). |
| `app/src/platform/install_macos.jai` | Add/Remove Programs and `--install`/`--uninstall` on a Mac: installing is **moving the app to Applications** (below). |
| `native/src/platform/win32_posix.jai` | The few Win32 calls the shared runtime makes, under their Windows names: events, semaphores, threads (with the stack size asked for; a thread's handle is signalled when it ends), `WaitForSingleObject`, the performance counter (nanoseconds), FILETIME. `runtime.jai`, `pacing.jai`, `debug.jai` (BSD sockets in Winsock's shapes), `display.jai` and `states.jai` keep one body each; a per-file `#if OS == .WINDOWS` picks the declarations. |
| `native/src/platform/game_window_macos.jai`, `native/src/render/*_metal.jai` | The game's window, presenter, CRT display, beam simulator and overlay on macOS (docs/native-port.md "Playing on macOS", and its M5 paragraph). In the launcher's `--play`, the Esc window (`game_menu.jai`) draws with `renderer_init_shared`/`renderer_draw_over` on the presenter's Metal device. The game view's NSEvents reach the UI's `input` through `window_macos.jai`'s `input_handle_event`, which runs the launcher view's own handlers with the game's view and window. The Live Preview (`crt_preview.jai`) runs the Metal CRT in its own command buffer on the UI's queue, into an RGBA8 target. |
| `native/src/audio/coreaudio.jai`, `audio_out.jai` | The sound output (M2): `wasapi.jai`'s system-neutral half moved to `audio_out.jai`; `coreaudio.jai` feeds a DefaultOutput AudioUnit from it. |
| `native/src/toolchain/process_posix.jai` | `run_tool` (`posix_spawnp`, a pipe, its own process group: a cancel kills the whole group), `start_detached` (it makes the log's folder first: `posix_spawn` fails with "No such file or directory" when it can't open the log, which stopped the Play button on a Mac without `~/Library/Logs/TokimekiNative`, 2026-12-03), `wait_process`. macOS has no job object: a launcher that crashes mid-build can leave a compiler running until it finishes. |

Folders (`app_folder`): settings, notes, saves, the build and the Music and
Image libraries in `~/Library/Application Support/` (`TokimekiPatcher`,
`TokimekiNative`); not Caches, which macOS may empty (a rebuild takes
minutes); logs in `~/Library/Logs/`.

Two things to know when writing shared code: the desk's `system` global is
`desk_system` (the POSIX module declares `system()`), and Basic declares
`nanosleep` with another type than the POSIX module does, so calling
`nanosleep` fails to compile: use `usleep` or `sleep_milliseconds`.

**The `.app` and the release zips (M2, 2026-12-03).** On macOS,
`app/build.jai` also makes `Tokimeki Memorial English Patch.app` in the
output folder once the launcher is written (`make_bundle`, intercepting
the compiler's messages as the Windows build does for its resources):

- `Contents/MacOS/TokimekiPatcher` (a copy of the executable),
  `Contents/Resources/app.icns`, `Contents/Info.plist` (bundle ID
  `io.github.gothamor.tokimeki-memorial-english-patch`, version
  `APP_VERSION`, `LSMinimumSystemVersion` 13.0, `NSHighResolutionCapable`,
  category Games);
- the icon is `bake.jai`'s `make_icns`: Windows' heart (`render_icon`)
  drawn at 824/1024 of the square with a margin, as macOS icons are, seven
  sizes from 16 to 1024 as PNG entries (`png_encode_rgba`) in an `.icns`
  written directly (no `iconutil`);
- signed ad hoc (`codesign --force --sign -`), since there's no developer
  ID;
- release builds (the default) zip it with `ditto -c -k --keepParent
  --norsrc --noextattr --noacl` into `TokimekiPatcher-macos-arm64.zip` or
  `-x86_64.zip` beside it. Without `--noextattr` the zip carries `._` files
  for the build's extended attributes. The signature survives the zip.

Each CPU's bundle has only its own architecture (`lipo -archs`). A player
opening the downloaded app the first time meets Gatekeeper (no developer
ID, not notarized): on macOS 13 and 14 right-click ▸ Open; on macOS 15 and
later, System Settings ▸ Privacy & Security ▸ Open Anyway.

**Moving to Applications (M2).** `install_macos.jai` implements
`install_windows.jai`'s procedures, and the page, the Start menu item
("Move to Applications...") and `--install`/`--uninstall` call them
unchanged:

- **Install** copies this copy's `.app` to `/Applications` (or
  `~/Applications` when `/Applications` isn't writable: a standard
  account) under a hidden temporary name. Any older installed copy goes to
  the Trash, and the new copy is renamed into place. "Start it now" runs
  `open -n` on the installed copy as this one quits.
- **Uninstall** moves the installed copy to the Trash (an app may move
  itself while it runs).
- **No shortcuts:** Launchpad and Spotlight find apps in Applications by
  themselves. The page has no desktop-shortcut checkbox on a Mac, and its
  Install button is disabled when this copy is the one in Applications.
- **Detecting it:** "installed" means the bundle exists in either
  Applications folder. Its version is read from its Info.plist
  (`NSBundle`), "this copy is the installed one" compares inodes, and
  "same build" compares the executables' bytes.
- **Testing:** `TOKI_INSTALL_TEST=<folder>` stands in for both Applications
  folders and deletes instead of trashing.

The page's text comes from per-system constants at the top of
`ui/desk/apps/install.jai`. The real host is named by `HOST_MACHINE`,
`HOST_SHOW` and related constants in `native_side.jai`: "Show in Finder" for
Windows' "Open in Windows", "this Mac", Cmd and Option in the reserved-keys
note, and `GAME_LIBRARY` (`game.dylib`). The desk's own ときめき OS names
(Explorer, Start, "PC version") stay as they are on both systems.

**Not checked:** a quarantined download. Gatekeeper's app translocation
runs such an app from a random read-only path, which only affects where
the copy comes from. A copy made by the app keeps the quarantine flag, so
macOS may translocate the installed copy too until the player has opened it
once from the Finder. In that case the page reports "running from where
you downloaded it". Also not checked: the real `/Applications` and Trash,
and "Start it now".

**Checked (2026-12-03):** the launcher builds for arm64 and x86_64;
`--screenshot` of `split` (2x), `ready`, `native-game`, `native-music` and
`native-saves` (1x) look like the Windows ones, the x86_64 build under
Rosetta the same (only the clock differs); the live window opened, drew and
animated for a few seconds on both CPUs (first frame after 172 ms on
arm64), with no input given. The app's tests, the Python tests and the
Windows check pass. **Not tried yet:** anything done in the live window
(resizing, dragging, the menus, typing, Cmd shortcuts, the file picker,
dropping a `.cue`, patching from it), Retina/non-Retina moves, and the
Intel build on a real Intel Mac.

### On Linux (2026-12-03)

The launcher and the PC version run on Linux with **Vulkan**, on **X11 and
Wayland** (picked at run time), with sound through **ALSA**. Milestones
L0–L6 are on the `linux-port` branch; the game's side is in
docs/native-port.md "Linux", how to test in testing.md "Testing on Linux".

**One binary for every distro.** Nothing graphical, sound or desktop is
linked when the program starts. Vulkan, X11 (and Xcursor, XRandR, XSS),
Wayland (and wayland-cursor, xkbcommon, libdecor), ALSA and D-Bus are
opened with `dlopen` into function tables (`native/src/platform/linux/
dynlib.jai`'s `dl_load`). So `readelf -d` shows only `libc.so.6` for
`TokimekiPatcher`, `tokipatch-cli` and `tkn`. A missing library gives a
message, or the other display server, instead of a program that won't
start.
- FreeType (the overlay's glyphs, the bake) is linked in statically by
  Jai's module.
- Jai's `Clipboard` module isn't used on Linux: its X11 version links
  libX11 and libGL at load time. The window layer has its own clipboard.
- Built against glibc 2.39, the programs need **glibc 2.34 or later**
  (Ubuntu 22.04, Debian 12, Fedora 35, RHEL 9 and newer); check with
  `objdump -T`. x86-64 only for now.

Requirements to build:
- Jai for Linux, beta 0.3.003
- `glslc` (shaderc: `sudo apt install glslc`), which compiles the same HLSL
  as Direct3D to SPIR-V.

To play, the player needs a Vulkan 1.2 driver with dynamic rendering and
synchronization2 (Mesa 22 and later, NVIDIA 515 and later), and clang for
building the game (docs/native-port.md "Building the game on Linux").

```
jai app/build.jai          # app/build/linux-x86_64/: TokimekiPatcher, tokipatch-cli
jai app/build.jai - cli    # only the command-line tool
sh tools/release/make_appimage.sh app/build/linux-x86_64
                           # after a release build: TokimekiPatcher-linux-x86_64.AppImage
```

| File | What it does |
|---|---|
| `app/src/platform/files_posix.jai` (Linux branches) | `/proc/self/exe`. `posix_fadvise` for sequential reads. `os_copy_file` tries a reflink (`FICLONE`: Btrfs, XFS), then `copy_file_range` in 8 MB pieces, then the plain copy. CP932 through glibc's `iconv`. `os_move_replace` flushes the file before the rename, since a laptop or a Steam Deck can lose power. |
| `app/src/platform/vulkan/vk_bindings.jai` | Generated by `tools/vk_gen.py` from the system's `vk.xml`: only the types and functions used, as pointers filled through `vkGetInstanceProcAddr` (libvulkan.so.1 with `dlopen`). Jai's own Vulkan module is v1.1.85 and links libvulkan when the program starts, so it isn't used. |
| `app/src/platform/vulkan/vk_common.jai` | Shared by the launcher and the game. Instance and device: the loader's order, filtered to devices that can present to the window. llvmpipe comes last, like WARP; `TOKI_VK_DEVICE` picks another. Also: memory, images with tracked layouts (`vk_transition`), buffers, uploads, readbacks, SPIR-V modules, pipelines, push descriptors, swapchains, and `vk_async_*` (work submitted without waiting). Vulkan 1.3, or 1.2 with dynamic rendering and synchronization2. `robustImageAccess` is on, so an out-of-range HLSL `Load` reads 0 as in Direct3D. `TOKI_VK_VALIDATE=1` adds the validation layer. |
| `app/src/render/vulkan.jai` | The renderer (`d3d11.jai`'s interface) with `app/src/render/shaders.hlsl` as SPIR-V. D3D's clip space is kept with a flipped viewport and no culling; three frames in flight; BGRA8 FIFO swapchain. `--screenshot` renders offscreen with no display server. `renderer_init_shared`/`renderer_draw_over`: the Esc window drawn with the game's device. |
| `app/src/platform/window_linux.jai` | The window layer (`window_windows.jai`'s procedures). Wayland when `WAYLAND_DISPLAY` is set and libwayland-client loads, else X11; `TOKI_VIDEO=x11` or `wayland` picks one. Also: message boxes (zenity or kdialog, else stderr), pickers, the shell (`xdg-open`; Show in Files through `org.freedesktop.FileManager1`), and the activation token handed to the game (`child_activation`). |
| `app/src/platform/linux/x11_window.jai` | X11. Motif hints remove the window manager's frame, since the app draws its own. A press on the caption or an edge becomes `_NET_WM_MOVERESIZE`. `Xft.dpi` for the scale; XIM text (ibus, fcitx); the CLIPBOARD selection (UTF8_STRING); XDND for dropping a `.cue`; startup notification. |
| `app/src/platform/linux/wayland_window.jai` | Wayland. Client-side decorations (the app's own chrome), with `xdg_toplevel.move`/`resize`. Fractional scale with viewporter; xkbcommon with compose, and **key repeat done by the app** (Wayland doesn't repeat keys). `wl_data_device` for the clipboard and dropping; wp_cursor_shape, else the cursor theme; frame callbacks gate the presents. |
| `native/src/platform/linux/wayland_protocols.jai` | Generated by `tools/wayland_gen.py` (wayland-scanner's job, for Jai): the interfaces and requests of xdg-shell, xdg-decoration, fractional-scale, viewporter, cursor-shape, xdg-activation, idle-inhibit, presentation-time. |
| `native/src/platform/linux_keys.jai` | evdev key codes (X11's keycodes are these plus 8) to Windows virtual-key codes, by position, so `settings.ini` means the same keys on every system. |
| `app/src/platform/linux/portal.jai` | File pickers: the desktop portal's FileChooser over D-Bus (libdbus with `dlopen`), with filters, the start folder and the parent window. Then zenity, then kdialog. |
| `native/src/audio/alsa.jai` | Sound: ALSA's `default` device (PipeWire and PulseAudio provide it), S16 stereo 44.1 kHz, about 40 ms asked for. It runs on a thread like WASAPI's: underruns are recovered, and a lost device is opened again. No libasound: silent, with a message. |
| `app/src/platform/install_linux.jai` | Add/Remove Programs and `--install`/`--uninstall` (below). |

Folders (`app_folder`):
- Settings, notes, saves, the build and the libraries go under
  `$XDG_DATA_HOME` (`~/.local/share`), not `~/.config`, since they hold the
  saves.
- Logs go under `$XDG_STATE_HOME` (`~/.local/state`).

**Installing** copies the program (and the CLI, when it's beside it: not in a release) to
`~/.local/share/tokimeki-patcher/`. It then writes:
- the menu entry `~/.local/share/applications/tokimeki-patcher.desktop`;
- the icon in eight sizes into the hicolor theme;
- if asked, a desktop shortcut.

Uninstalling removes them, also from the installed copy itself.

**The AppImage (2026-12-04).** Linux releases are one
`TokimekiPatcher-linux-x86_64.AppImage` (the tarball before it was
dropped, the user's call). `tools/release/make_appimage.sh` makes it after
a release build: an AppDir with `AppRun` → `usr/bin/TokimekiPatcher`, the
desktop entry, the icons, then a pinned `appimagetool` (1.9.1) with a
pinned static type-2 runtime (20251108), both checked by SHA-256; it then
extracts the program back out and compares it with the build. Inside an
AppImage `/proc/self/exe` is in the AppImage's read-only mount, so:
- `os_executable_folder` returns the folder of `$APPIMAGE` (the disc scan
  looks next to the AppImage, not in the mount);
- **Installing copies the program out of the mount**, so the installed
  copy is the plain binary and runs without FUSE; "same build" compares
  that binary as before;
- Play starts the game with the program in the mount (`--play`), which
  stays mounted while the launcher waits for the game.

Players need FUSE (`fusermount3`/`fusermount`), not libfuse; without it,
`--appimage-extract-and-run`.

Checked on 2026-12-04 with the disc (docs/releasing.md "The Linux build
was checked"): each point above, the patch from inside the mount
byte-identical to Python's, and a build and a short play from the
AppImage on Wayland.

Found on the way:
- **The swapchain extension must be enabled on a device made before the
  window.** `--screenshot` makes one offscreen, and the window may come
  later.
- The window layer must pass every resize to the renderer.
- **Show in Files (the patcher's "Open folder") never worked until
  2026-12-04.** `file_uri` percent-encoded with `print_to_builder(*b,
  "%%%", …)`, but Jai's print has no `%%` escape: that's three insertions
  for one argument, so a space came out as `2020` and the file manager was
  asked for a file that doesn't exist (every output folder has spaces and
  `[English]`). The app's own metaprogram doesn't run the default print
  check, which would have refused it. And `dbus-send` without
  `--print-reply` exits 0 without waiting, so the `xdg-open` fallback
  never ran when no file manager took the call either. Checked in the
  private Xwayland with a private D-Bus session: a real patch into
  `mygames [English]`, then "Open folder" opened Thunar there with the
  `.cue` selected; with no FileManager1 service, `dbus-send` now exits 1.
- **A FIFO present blocks while a Wayland window can't be seen.** Presents
  wait for the frame callback.
- A swapchain image's change from UNDEFINED must wait at the colour-output
  stage, where its acquire semaphore is waited for.
- `@optional` goes after the `;` of a function-table field.

**Not supported yet** (follow-up):
- SteamOS and immutable distros (Silverblue, Bazzite), where clang can't
  be installed as a package: they need a pinned toolchain download like
  Windows';
- AppImage update information (zsync), so AppImageUpdate can update it;
- gamescope;
- Wayland's text-input-v3 (an input method on Wayland, for Notepad's
  Japanese);
- Linux on ARM.

## Installing on this PC (2026-12-03)

`TokimekiPatcher.exe` ships as one file in GitHub releases and runs from
wherever it was downloaded (portable). The PC side's Control Panel ▸
**Add/Remove Programs** (and Start ▸ Settings ▸ Add/Remove Programs, Run
`appwiz.cpl` or `install`) installs it like a regular program. While the
running copy isn't the installed one, the Start menu also offers
**Install on this PC...** (or **Update the installed copy...** when a
different build is installed). `app/src/platform/install_windows.jai`
does the work; `app/src/ui/desk/apps/install.jai` is the page.

**A newer download with an older copy installed (2026-12-05).** Once the
window is up, a card over whatever screen shows (the patcher's wood and
green, the screen dimmed, nothing behind it clickable) asks "Update the
installed copy?": version X is installed, this copy is version Y.
**Update it** (Enter) does what the page's Update does, keeping the
desktop shortcut if there was one, and the card then offers **Start it
now** (this copy quits and the installed one starts) or **Later**; a
failure says why. **Not now** (Esc) isn't asked again for this version
(`install_offer_declined=` in `settings.ini`). It's asked only when the
installed version is known and strictly older (`update_version_newer`);
never over the same or a newer version. When the installed copy is
*newer*, the page says so ("use that one"), its button reads **Newer
Installed** (disabled), and the Start menu doesn't offer "Update the
installed copy...". What's installed is read on a worker at startup.
Screenshots: `--install-offer ask|working|done|failed` (any `--screen`).
Checked on Windows (2026-12-05, debug builds of 1.0 and a test 1.0.1,
`TOKI_INSTALL_TEST`, test registry key removed after), live with posted
keys: 1.0 installed, the 1.0.1 download asked; **Update it** made the
installed copy the 1.0.1 build with DisplayVersion 1.0.1; **Start it
now** quit the download and started the installed copy; **Not now** left
it unchanged and wasn't asked again on the next start. Screenshots of
every card state, and the page and Start menu with a newer copy
installed. Linux type-checked; **not checked:** macOS (moving the app to
Applications) and Linux for real.

Per user, with no administrator prompt:

| What | Where |
|---|---|
| The program | `%LOCALAPPDATA%\Programs\TokimekiPatcher\TokimekiPatcher.exe` (the usual place for per-user programs) |
| Start menu | `%APPDATA%\Microsoft\Windows\Start Menu\Programs\Tokimeki Memorial English Patch.lnk` (always) |
| Desktop | `<Desktop>\Tokimeki Memorial English Patch.lnk` (the page's checkbox; unticking it removes it on the next install) |
| Windows' list of apps | `HKCU\Software\Microsoft\Windows\CurrentVersion\Uninstall\TokimekiPatcher`: `DisplayName`, `DisplayVersion` (`APP_VERSION`), `DisplayIcon`, `Publisher`, `InstallLocation`, `InstallDate`, `URLInfoAbout`, `EstimatedSize`, `NoModify`/`NoRepair`, `UninstallString` = `"…\TokimekiPatcher.exe" --uninstall`, `QuietUninstallString` adds `--quiet` |

- **Data isn't moved.** Settings, notes, the PC build, saves, music and
  pictures were always in AppData, never beside the exe, so a downloaded
  copy and the installed one share them, and uninstalling keeps them.
- **Installing** copies this exe to `TokimekiPatcher.exe.new`, renames an
  installed copy to `.old` (Windows allows renaming a running exe, so an
  update works while the installed copy is open), moves the new one in,
  and deletes `.old` (or, if that copy is still running, it's deleted on
  the installed copy's next start: `install_cleanup`). The shortcuts are
  made through `IShellLinkW`/`IPersistFile`; then `SHChangeNotify`. It
  runs on a worker thread (`install_start`), as shell calls can wait on
  Explorer. Installing from the installed copy itself only remakes the
  shortcuts and registration (the button reads **Make Shortcuts**).
- After installing from a download, a message box offers **Start It Now**:
  this copy quits (its settings and notes written first), then starts the
  installed one.
- **Uninstalling** from a downloaded copy deletes the installed exe first
  (refused, with nothing changed, while that copy runs), then the
  shortcuts, the registry key and the folder. From the installed copy
  (the page's Uninstall, or Windows' Uninstall button, which runs
  `--uninstall`), the shortcuts and key go at once, and a hidden `cmd`
  (working folder `%TEMP%`) retries deleting the folder every second for
  30 s once the app has quit.
- Command line: `TokimekiPatcher.exe --install [--desktop-shortcut]
  [--quiet]` and `--uninstall [--quiet]` (without `--quiet` they ask and
  report in message boxes; with it, errors go to stdout and the exit code
  is 1).
- **Tests:** `TOKI_INSTALL_TEST=<folder>` puts the program and both
  shortcuts under that folder and the registration under
  `HKCU\Software\TokimekiPatcherTest\…`, which Windows doesn't read.

Checked (2026-12-03, debug build, with `TOKI_INSTALL_TEST` in a scratch
folder and the test key deleted after): a script ran `--install
--desktop-shortcut` from a "downloaded" copy (exe identical, both
shortcuts pointing at it with its folder as working folder, every
registry value); `--install` from a different build while the installed
copy ran (started suspended): replaced, the running one moved to `.old`,
the desktop shortcut removed; `--uninstall` from a download while the
installed copy ran: refused with nothing removed; the installed copy
installing itself (exe untouched); `--uninstall` from a download
(folder, shortcuts and key gone, the download kept); `--uninstall` from
the installed copy (shortcuts and key gone at once, the folder 1.5 s
after it quit). Screenshots (`--screen native-game --hover programs`,
`programs:start` with the Start menu open) of the page not installed,
another build installed (**Update**) and running installed (**Make
Shortcuts**, no Start menu entry), at 96 and 144 DPI. **Not tried:** the
real locations (the real Start menu, Windows' Settings ▸ Apps listing it
and its Uninstall button), the page's buttons and message boxes in the
live window (the worker, **Start It Now**), a OneDrive-redirected
Desktop, a non-ASCII user folder.

## Updates (2026-12-05)

The launcher updates itself from the project's GitHub releases
(`app/src/update/`). Checking is on by default, at most once a day, and
can be turned off in Control Panel ▸ Updates.

**What the player sees.** A few seconds after the app opens it checks in
the background. If there's a newer version, a pink **Update to 1.1**
button appears in the title bar (on every screen: the split screen, the
patcher, the PC side), a tray balloon says so on the PC side's desktop,
and the Start menu gets "Update to version 1.1...". One click downloads
and installs it: the button shows **Updating... 40%**, then **Restart to
update**. A second click quits (asking about unsaved notes first, and
refusing while the game, a build or a patch runs) and starts the new
version, which says "Updated to version 1.1" on the desktop. Without the
restart, the new version is simply the one that opens next time.
Control Panel ▸ **Updates** (also Start ▸ Settings ▸ Updates...) shows the
state, Check Now, Update Now / Restart Now / Download Page, What's New
(the release page) and the "Check for updates automatically" box.
Settings: `update_check=0|1` and `update_last=` (when a check last worked)
in `settings.ini`.

**How it works.**
1. The manifest: `https://github.com/gothamor/tokimeki-memorial-english-patch/releases/latest/download/update.ini`.
   GitHub redirects that to the newest *published* release's file (drafts
   and pre-releases are never "latest"), so no API, rate limits or JSON.
   The release workflow writes it (`tools/release/make_update_ini.py`):
   the version, the tag and, per system (`windows-x64`, `macos-arm64`,
   `macos-x86_64`, `linux-x86_64`), the package's file name, size and
   SHA-256 (format in docs/releasing.md "Updates"). It isn't signed (a
   signed manifest was tried and dropped on 2026-12-05 as too much for
   releasing): it's trusted because both addresses are fixed to the
   project's GitHub releases over https. A newer version is required, so
   nothing is ever downgraded.
2. The package comes from the same release (`.../releases/download/<tag>/<file>`,
   both limited to `[A-Za-z0-9._-]`), and must have the manifest's size
   and SHA-256, or it's deleted unused (a cut-off or damaged download).
3. It replaces this copy at once (`update_platform.jai`):
   - **Windows:** the running `.exe`, wherever it is: the download is written
     beside it as `.download`, the running exe renamed to `.old` (Windows
     allows renaming a running program), the new one renamed in. The next
     start deletes `.old` (again 15 s later, once the old process has
     surely quit). The installed copy also sets its `DisplayVersion` in
     Windows' list of apps on its next start (`install_cleanup`). A file
     the app downloads itself carries no "downloaded from the internet"
     mark, so SmartScreen doesn't stop the new version.
   - **macOS:** the running `.app`, unpacked with `ditto` beside it and
     swapped by renaming (the old one is deleted at the next start); then
     `open -n` starts it. Not when macOS translocated the app (run straight
     from a quarantined download: it runs from a hidden read-only copy) or
     its folder can't be written: the page then says to move it to
     Applications first (Start ▸ Move to Applications...).
   - **Linux:** the AppImage (`$APPIMAGE`) is replaced by renaming. The
     installed copy (`~/.local/share/tokimeki-patcher`) is updated by
     running the new AppImage's own `--appimage-extract-and-run --install
     --quiet`. A bare build can't update itself (the page says so).
   - macOS and Linux download with `curl` (`wget` if there's no curl), so
     they show "Updating..." without a percentage.
4. Nothing is sent but the requests themselves: no identifiers, no system
   details (WinHTTP's user agent is the generic `TokimekiNative/0.1`).

**Tests and tools.**
- `app/tests/update_test.jai`: reading a manifest as `make_update_ini.py`
  writes it (and with CRLF line ends), refusing a newer format, none, a
  web page, paths in names, bad sizes and checksums; version comparison;
  safe names. `tests/test_make_update_ini.py` checks the generator.
- `TokimekiPatcher --update [--check-only]` does the same as the GUI,
  printing what happens (exit 0 newest or updated, 1 failed, 3 an update
  exists with `--check-only` or can't be installed here).
- `TOKI_UPDATE_URL=http://127.0.0.1:PORT/update.ini` (or `localhost`)
  reads the manifest there and the packages beside it; any other address
  is ignored, so updates still only come from GitHub. WinHTTP does plain
  http only to this computer. A local test release: the packages in a
  folder and `make_update_ini.py DIR --version X.Y`.
- `--screenshot ... --update-state available|problem|downloading|ready|failed|current`
  draws the updater as if so (no network), with `--screen native-updates`
  for the Updates page.

**Checked (2026-12-05, Windows, debug builds of 1.0 and a 1.0.1 made for
the test, a local test release, the app's folders redirected to scratch
ones):** from the command line, the update replacing the running exe
(the new build's bytes), the new copy then "the newest" and its cleanup
removing `.old`; a package with one changed byte ("doesn't match the
release's checksum", the copy untouched), a damaged manifest, no
manifest (404), nothing listening, a non-local `TOKI_UPDATE_URL` ignored.
In the live window with posted clicks: the automatic check 4 s after
start, **Update to 1.0.1** replacing the running exe, **Restart to
update** quitting and starting the new exe with `--updated`, the `.old`
gone 15 s later, `update_check=1` and `update_last` in `settings.ini`;
with `update_check=0`, no request at all. An installed copy
(`TOKI_INSTALL_TEST`, test registry key removed after) updated in place,
its `DisplayVersion` 1.0 → 1.0.1 on its next start. (These ran with the
signed manifest first, then the live and command-line runs again
without it.) Screenshots of the title bar button (available,
downloading, ready, failed) and the Updates page in every state, at 96
and 144 DPI. The optimized build against the real address: "no update
information on GitHub yet" (nothing released). Linux's code type-checked
(`check_os.jai - linux`, with a planted error caught). **Not checked:**
macOS's code at all (the launcher can only be type-checked on a Mac),
Linux and macOS for real, a real GitHub release (the first real update
will be 1.0 → 1.1), the workflow's new step on GitHub, the tray balloons
and Start menu items in the live window, a proxy.

## Command line

```
tokipatch-cli <game.cue | Track 1 .bin | folder> [-o FOLDER] [-f] [--verify] [--bundle FILE] [--version]
```

Its defaults are those of `python -m tokipatch`. `--verify` then reads the
whole output data track and compares its CRC32 with the patched-track CRC
in the bundle, i.e. with what the Python patcher writes.

The GUI accepts a path too (`TokimekiPatcher.exe game.cue`, or a file
dropped on the exe), `--install [--desktop-shortcut] [--quiet]` and
`--uninstall [--quiet]` ("Installing on this PC"), `--update [--check-only]`
("Updates"), plus developer flags:
- `--timing`: startup phases and frame times;
- `--test-device-lost`: simulates a lost graphics device after 1.5 s, to test the recovery;
- `--screenshot out.png --screen split|select|ready|patching|done|failed|error|run|petals|native-select|native-build|native-update|native-building|native-play|native-playing|native-failed|native-music|native-display|native-explorer|native-saves|native-album|native-pictures|native-game|native-closed [--disc cue] [--output dir] [--dpi 144] [--size 960x720] [--time 2] [--hover left|right]`
  (`native-explorer` opens My Computer. `native-display` opens Display Properties
  on Background, or on Screen Saver with `--hover saver`.
  `native-album` opens Memory Album and waits for previews. Use
  `--disc game.cue --output SAVES` with the folder containing `states/`.
  `native-closed` is the desktop after the launcher is closed, `--hover reopen` with it opened again from ときめき.exe;
  `morph-open`, `morph-close`, `morph-patch` and `morph-patch-close` show the PC side or the patcher's side opening from the split screen (their morphs) and going back, `fade-ready` the patcher's crossfade from Choose to Ready, and `leave-desk` the desktop with windows open fading as the patcher's side opens, `--hover SECONDS` after the switch;
  `native-play` and `native-game`, Control Panel ▸ Game, take `--hover crt[:NAME]` to open the TV drop-down, on that TV, or `tv:NAME` to show it closed; `native-game` takes `tab:NAME` for the CRT settings tab on that TV, with its Live Preview, `tab:NAME:adjust` with three settings changed and the list scrolled to the mask, `tab:NAME:signal` with the Connection drop-down open, `tab:NAME:window`, `tab:NAME:full` or `tab:NAME:test` for the preview's size or test card, `tab:NAME:apart` with the preview pulled away (the link stretched), `tab:NAME:part` pulled past its reach 1.5 s in (`--time 1.6`: the link parting), `tab:NAME:far` far away (no link) and Game Properties moved 1.5 s in (the preview stays), `tab:NAME:move` docked and Game Properties moved 1.5 s in (the preview follows); `page:window`, `page:play`, `page:controls`, `page:controls:capture` (○'s first box waiting for a key, a few keys and buttons changed), `page:controls:hotkeys`, `page:controls:pads` and `page:controls:mouse` for the Window, Play and Controls tabs; `programs` for Add/Remove Programs instead, `programs:start` with the Start menu open; `native-music` and `native-pictures` take `menu` (or `view:menu`) for the right-click menu of the selected track or picture):
  renders one frame offscreen with simulated time and saves it (the
  patcher's screens open its side, the `native-*` ones the PC side; it
  never writes `settings.ini`). `--screen run`
  performs a real patch through the GUI's own code (`--disc`, `--output`,
  and `--cancel-at <seconds>` to cancel it). `--screen petals` draws a
  review sheet of large petals in different tumbles.

## Source layout

| Path | What |
|---|---|
| `app/src/patch/` | The engine, portable, no UI: `crc32.jai` (slicing-by-8, `crc32_combine`), `sector.jai` (EDC/ECC, a port of `cd.py`), `bundle.jai`, `disc.jai` (cue parsing, identification, messages), `engine.jai` (copy + patch + verify), `patch.jai` (loads them and embeds the bundle) |
| `app/src/platform/` | Windows: `files_windows.jai` (UTF-8 ↔ `\\?\` wide paths, positioned I/O, `CopyFileExW`, directory listing), `window_windows.jai` (window, chrome, input, `IDropTarget`, `IFileOpenDialog`, shell helpers), `install_windows.jai` (installing and uninstalling the app: copy, shortcuts, registration) |
| `app/src/render/` | `draw.jai` (instance list, shapes), `text.jai` (SDF atlas, measure, wrap, ellipsize), `d3d11.jai` (the backend), `shaders.hlsl`, `png.jai` (screenshots) |
| `app/src/ui/` | `anim.jai` (springs, easing), `theme.jai` (palette), `widgets.jai` (buttons, focus, the pointing hand), `scan.jai` (finding the game on the PC), `tasks.jai` (background work), `app.jai` (the split screen and the patcher's screens), `native_side.jai` (the PC side's flow and screens) |
| `app/src/ui/desk/` | The PC side's desktop: `look.jai`, `wm.jai`, `companion.jai` (companion windows), `classes.jai`, `actions.jai`, `icons.jai`, `taskbar.jai`, `menu.jai`, `fs.jai`, `launcher.jai`, `text_edit.jai`; `apps/` has each window's contents: `letter`, `photo`, `notepad`, `properties`, `trash`, `display`, `message`, `music`, `explorer` (folder windows, drag and drop, the file clipboard), `file_dialog` (Open, Save As), `find_text` (Notepad's Find and Replace), `control` (Control Panel and its sheets), `crt_preview` (the Live Preview), `help`, `run` (Run and Find: All Files), `calc`, `mines` (Heart Sweeper), `saves` (the Save Viewer), `install` (Add/Remove Programs); `sounds.jai` makes and plays the system sounds; `system.jai` the boot and shutdown screens, the screen savers, the clock's calendar, the tray's balloons and build icon, the Shut Down dialog and the windows reopened |
| `app/src/update/` | The updater ("Updates"): `update.jai` (state, checking, installing, settings, `--update`), `update_platform.jai` (per system: what's replaced, downloading, swapping, restarting), `manifest.jai` (reading and checking `update.ini`, versions); the page and title bar button are `ui/desk/apps/updates.jai` |
| `app/src/saves/` | `tokisave.jai`: Tokimeki Memorial's saves on a card, read for the Save Viewer (game-internals §15) |
| `app/src/music/` | The Music Player's library (`library.jai`, `titles.jai`), copy from the disc (`extract.jai`), playback thread (`player.jai`) and SEQ sequencer (`seq.jai`) |
| `app/src/gui.jai`, `app/src/cli.jai` | Entry points; `gui.jai` also loads the native port (`native/src/port.jai`) and has the `--play` mode |
| `app/src/version.jai` | `APP_VERSION`, the launcher's version (1.0); bump it for each release (docs/releasing.md) |
| `app/tests/engine_test.jai` | CRC, `crc32_combine`, EDC/ECC against values from `cd.py`, cue parsing, bundle validation |
| `app/tests/update_test.jai` | The updater's manifest: reading it, refusing damaged ones, versions |
| `app/tests/save_test.jai` | The save parser on a card built in the test, and on `.emu/memcard_backup/` when present |
| `app/tests/crt_test.jai` | The TVs' knobs (every field found, every TV's value in range, keys unique) and the `crt.TV.KEY=VALUE` / `--crt-tweaks` text: one TV's change stays on it, snapping, clamping, skipped input, round trips |
| `app/tests/settings_test.jai` | The game's settings lines (`native/src/settings.jai`): defaults, a round trip, refused keys and nonsense, the game's write-back keeping the other lines once each, two keys on one button, the pad remap, key names |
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

Everything is one instanced draw of `Instance` quads (144 bytes each,
`draw.jai` ↔ `shaders.hlsl`). Each carries a clip rect (`clip_rect` when it
was drawn; `push_clip` intersects it for a scope); the pixel shader
discards outside it. `draw_text_rotated` turns a line of text about its
center (the strips' labels). The pixel shader evaluates a signed distance
function per instance:
- rounded rect (gradient, border, soft shadow);
- ellipse, heart, petal, ▼ triangle, check, cross;
- a compact disc (`shade_disc`): a silver mirror with faint grooves; two
  horizontal light beams widening from the hub to the edge (soft pink to
  lilac to blue across each) with a white glint along the middle, fixed by
  the light (they only turn a little as the disc gently tilts); a clear plastic hub
  whose printed marks turn as it spins; a real hole;
- scanlines (1-pixel lines every p1 px, drifting: the PC side's monitor
  and pinstripes, `desk.jai`) and a floor grid in perspective, scrolling
  towards the viewer (unused since the desktop look);
- moving stripes (the progress bar), checker (the version tag's border),
  marching dashed border (drop zone, focus ring);
- or samples the SDF font atlas (with outline and weight).

Rotation is applied in the vertex shader. Apart from the atlas, the only
textures are pictures (the Image Viewer's, "Pictures in the renderer"), so
everything else is resolution-independent and crisp at any DPI.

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
| The main screen's vertical calendar strip with its teal checker border | The version tag: the launcher's version (`APP_VERSION` in `app/src/version.jai`, now 1.0) stacked like the date, "(Ver)" in the weekday slot. Hidden when the window is too narrow |
| The green dialogue box with a speaker label and 「 」 text | "Patcher" talks you through each step, typing at about the game's speed, with a bobbing ▼ |
| The white pointing-hand cursor | Points at the keyboard-focused item and the main action, bobbing |

Palette: `app/src/ui/theme.jai`. Motion uses springs (`anim.jai`) for hover,
press, focus, the card height, screen transitions (fades), the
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
Ctrl+O opens the file picker (for the open side). On the split screen
Tab reaches the two cards' buttons.

## Testing

**The launcher's two sides, checked 2026-11-30** (live window driven by
posted clicks, captured with `PrintWindow`; visible on the dev box):
- the split screen, hovering, opening each side, going from one side
  straight to the other (no split cards in passing, after a fix), the
  strips, Esc back to the split; every `native-*` screen in `--screenshot`;
- with the debug build: a build from the BUILD screen (incremental, 27 s),
  no clang or lld window ever seen during it (`MainWindowHandle` 0), and
  closing the launcher mid-build stopping every clang (none left running);
- Play: the game's window in 0.1–0.6 s, the launcher minimized; the game
  closed → it exited in 0.13 s and the launcher came back in 0.18 s with
  "Welcome back!" (release build: 0.07 s); a game that panicked also
  brought the launcher back, with the end of `last_play.log`;
- with the release build (`app/build/`, 6.3 MB): Play and return as
  above, and *Rebuild* from scratch: 76 s on this 8-thread box;
- the patcher side through the GUI's code (`--screen run`): output
  byte-identical to `python -m tokipatch`; `native/tests/recomp_test`
  passes (clang now through `run_tool`).

Found while testing: the debug launcher has Jai's cast checks, which the
native libraries trip where they reinterpret guest values on purpose
(`spu.jai` `vol`, `sound.jai` `hle_spu_fset_rxxa`: fixed with
`cast,no_check`; `spu.jai:342` still reports). The launcher's debug build
makes them non-fatal (printed to `last_play.log`); release builds don't
check.

**Not tested yet:** the tools download from inside the launcher (they were
installed already), cancelling with the Cancel button (only by closing),
*Import memory card...* and *Saves folder*, a failed build's screen with
a real compiler error, the build tools on PATH instead of downloaded,
a disc that moved since it was remembered.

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
