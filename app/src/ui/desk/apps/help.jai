// Help Topics (F1, Start > Help, each app's Help menu): Windows 95's help,
// its contents as a list of books on the left and the topic on the right.
// F1 in an app opens its topic.

Help_Topic :: struct { title: string; icon: Icon_Kind; text: string; }

HELP_TOPICS :: Help_Topic.[
    .{"Welcome to ときめき OS", .APP,
"This is the PC side of the Tokimeki Memorial English patch: a little desktop around the PC version of the game.\n\nTo play, double-click ときめき.exe. The first time, it builds the PC version from your copy of the game's disc (the CD-ROM icon), which takes a few minutes; after that it starts at once.\n\nEverything else here is a small desktop of its own: notes, folders, the Trash, the Music Player, a Control Panel. None of it touches your computer's own files, except the notes and folders you make, which are kept in the app's Desktop folder."},
    .{"Playing the game", .GAMEPAD,
"Double-click ときめき.exe (or Start > Play Tokimeki Memorial). The game opens in its own window and this one waits.\n\nControls: the arrow keys move, C confirms and X goes back (the game is Japanese-style: ○ confirms, × goes back). Enter is Start. F11 toggles full screen, F4 cycles the TV look, Esc opens the game's settings (and Quit game).\n\nGamepads work too: Xbox, DualShock 4, DualSense and Switch Pro controllers."},
    .{"The disc and the build", .CDROM,
"The CD-ROM (D:) holds your copy of the game: a .cue file and its .bin. To choose one, right-click the CD-ROM and choose Choose Another Disc, or drop the .cue on the window.\n\nWith a disc in, double-clicking the CD-ROM shows the files really on it, read-only, as on a PlayStation disc.\n\nThe PC version is built from the disc by this app, on your computer. If the English patch is updated, ときめき.exe offers to rebuild."},
    .{"Memory cards and saves", .CARD,
"Open Memory Album on the desktop to resume a save state. In the game, press Esc and choose Memory Album to save, load or see your hotkeys.\n\nMemory card saves are separate. Find them in the save-data folder under My Computer.\n\nThe Memory Card icon opens the Save Viewer: the saves on card 1 (Card 2 in the toolbar), each with its icon. Choose an album to see its date, your name, club and stats, and the girls you've met; Raw shows the save's bytes. It only reads the card, so it can't harm a save. File > Open Card looks at any card file (.mcd, .mcr or .gme) without importing it.\n\nTo bring saves from an emulator, drop a DuckStation memory card on the desktop, or choose File > Import into Card 1 in the Save Viewer. It becomes card 1; the card that was there is kept as card1.mcd.bak."},
    .{"The desktop", .MONITOR,
"Click an icon to select it, Ctrl+click to add more, or draw a band around several. Double-click to open. Drag icons to move them; drop them on the Trash to delete them, or on a folder to move them in.\n\nRight-click the desktop for its menu: Arrange Icons, Paste, Undo, New (Folder, Text Document) and Properties (the wallpaper).\n\nWith the desktop selected: the arrows move between icons, typing a name selects it, Enter opens, Delete deletes, F2 renames, Ctrl+Z undoes."},
    .{"Files and folders", .FOLDER,
"My Computer shows the desktop's folder, the CD-ROM, save-data, the Control Panel and the Trash. A folder window has Back and Up, an address bar and three views (Large Icons, List and Details).\n\nDrag files between folders, windows and the desktop; hold Ctrl to copy instead. Cut, Copy and Paste work on the desktop and in folders, and Undo takes back the last delete, rename, move or copy.\n\nDeleted things wait in the Trash until it's emptied; Restore puts them back where they were."},
    .{"Notepad", .TEXT,
"Notepad writes notes into the desktop's folder. Nothing is saved until you choose Save (Ctrl+S); closing asks first.\n\nFile: New, Open, Save, Save As. Edit: Undo, Cut, Copy, Paste, Select All, Time/Date (F5). Search: Find (Ctrl+F), Find Next (F3), Replace (Ctrl+H). Format: Word Wrap."},
    .{"The Music Player", .MUSIC,
"The Music Player plays the game's music, taken from your disc the first time it opens (after the PC version is built, or a patched disc is chosen). Double-click a piece to play it."},
    .{"Control Panel", .CONTROL,
"Display: the wallpaper, the screen's effects and the screen saver. Game: the disc, its TV look, where saves and the build are. Date/Time: a calendar, and a 12- or 24-hour clock. Mouse: how fast a double click must be. Taskbar: whether the clock shows. Sounds: the system's little sounds. Translations: import a trusted .tkp file or choose the translation for both Play on PC and Patch Game."},
    .{"Keyboard shortcuts", .KEYS,
"Alt+F4  closes the active window (with none, Shut Down)\nAlt, F10  the menu bar; Alt+letter  a menu\nF1  Help\nF2  rename\nF3  find next (Notepad)\nF5  refresh (a folder); time and date (Notepad)\nCtrl+A  select all\nCtrl+C, Ctrl+X, Ctrl+V  copy, cut, paste\nCtrl+Z  undo\nDelete  delete\nBackspace  up one folder\nAlt+Left  back"},
    .{"The Image Viewer", .IMAGE_VIEWER,
"The Image Viewer shows the game's pictures: the scenes behind the dialogue, the dates and events, every character's portraits with each face, the prologue, the sports day's cards and more. They're extracted from your disc after a patch or a build (or with the viewer's own button), as plain PNG files.\n\nChoose a category at the left; double-click a thumbnail (or press Enter) to look at it. The wheel, + and - zoom, dragging moves it around, Home fits it to the window. Left and Right go to the previous and next picture, Backspace back to the thumbnails. Pixels stay square unless View > Smooth is on.\n\nFile > Copy to Desktop puts a copy on the desktop. It also opens PNG files on the desktop, and the BS and TIM pictures on the CD-ROM."},
];

open_help :: (topic := 0, from := Rect.{}) {
    w := desk_open_window(.HELP, from = from);
    w.selected = clamp(topic, 0, HELP_TOPICS.count - 1);
    w.scroll = 0;
}

// The topic for a window (F1 there).
help_topic_for :: (w: *Desk_Win) -> s64 {
    if !w  return 4;
    if w.kind == {
      case .NOTEPAD; #through;
      case .FIND_TEXT; return 6;
      case .MUSIC;    return 7;
      case .IMAGE_VIEWER; return 10;
      case .ALBUM; #through;
      case .SAVES_VIEWER; return 3;
      case .EXPLORER; #through;
      case .TRASH;    #through;
      case .FILE_DIALOG; return 5;
      case .CONTROL;  #through;
      case .PANEL;    #through;
      case .DISPLAY;  return 8;
      case .LAUNCHER; #through;
      case .CHAT;     return 1;
    }
    return 0;
}

draw_help :: (w: *Desk_Win, body: Rect, active: bool) {
    S := ui_scale();
    draw_rect(body, Desk.face);
    salt := hash_id(tprint("help%", w.id));
    style := Text_Style.{font = .BOLD, size = 12.5 * S, color = Desk.ink};
    // The contents: the books.
    list := Rect.{body.x + 8 * S, body.y + 8 * S, min(230 * S, body.w * 0.38), body.h - 16 * S};
    draw_field(list, rgb(0xFFFFFF));
    m_x, m_y := input.mouse_x, input.mouse_y;
    for t, i: HELP_TOPICS {
        r := Rect.{list.x + 4 * S, list.y + 4 * S + i * 26 * S, list.w - 8 * S, 26 * S};
        clicked, _ := interact(hash_id(t.title, salt), r, focusable = false);
        if clicked && w.selected != i { w.selected = i; w.scroll = 0; }
        selected := w.selected == i;
        draw_icon_glyph(ifx selected then Icon_Kind.HELP else .HELP, r.x + 11 * S, r.y + 4 * S, 18 * S);
        text := ellipsize_middle(t.title, r.w - 30 * S, style);
        s := style;
        if selected {
            draw_rect(.{r.x + 23 * S, r.y + 3 * S, text_width(text, s) + 6 * S, r.h - 6 * S}, ifx active then Desk.aqua_dark else rgb(0xC9D3DD));
            if active  s.color = rgb(0xFFFFFF);
        }
        draw_text(text, r.x + 26 * S, r.y + (r.h - text_line_height(s)) / 2, s);
    }
    if active && desk.focus == w.id && !menu_is_open() && !desk.modal  for k: 0..input.key_count - 1 {
        if input.keys[k] == .UP    { w.selected = max(w.selected - 1, 0); w.scroll = 0; }
        if input.keys[k] == .DOWN  { w.selected = min(w.selected + 1, HELP_TOPICS.count - 1); w.scroll = 0; }
    }

    // The topic, on paper.
    page := Rect.{list.x + list.w + 8 * S, list.y, body.x + body.w - 8 * S - (list.x + list.w + 8 * S), list.h};
    draw_field(page, rgb(0xFFFDF5));
    t := HELP_TOPICS[clamp(w.selected, 0, HELP_TOPICS.count - 1)];
    inner := Rect.{page.x + 16 * S, page.y + 14 * S, page.w - 32 * S - 16 * S, page.h - 28 * S};
    title := Text_Style.{font = .HEAVY, size = 16 * S, color = Desk.aqua_dark};
    body_style := Text_Style.{font = .BOLD, size = 13 * S, color = Desk.ink};
    lh := 20 * S;
    // Measure, then draw scrolled.
    lines: [..] string;
    lines.allocator = temp;
    for para: split(t.text, "\n",, allocator = temp) {
        if !para.count { array_add(*lines, ""); continue; }
        for wrap_text(para, inner.w, body_style)  array_add(*lines, it);
    }
    total := 34 * S + lines.count * lh;
    if desk.owner == w.id && contains(page, m_x, m_y) && input.wheel != 0  w.scroll -= input.wheel * 3 * lh;
    {
        push_clip(inset(page, 2 * S));
        y := inner.y - w.scroll;
        draw_text(t.title, inner.x, y, title);
        y += 34 * S;
        for lines { draw_text(it, inner.x, y, body_style); y += lh; }
    }
    draw_v_scrollbar(.{page.x + page.w - 18 * S, page.y + 2 * S, 16 * S, page.h - 4 * S}, *w.scroll, *w.grab, total, inner.h, lh, salt);
}
