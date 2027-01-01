// What each kind of window is, in one place: its size, how it can be
// sized, its menu bar, title, icon, status bar and contents. Adding an app
// means a Win_Kind, a row in WIN_CLASSES, and its cases below (and its
// file in apps/).

Win_Kind :: enum u8 { LAUNCHER; CHAT; LETTER; PHOTO; NOTEPAD; PROPERTIES; TRASH; DISPLAY; MESSAGE; MUSIC; EXPLORER; FILE_DIALOG;
                    FIND_TEXT; CONTROL; PANEL; HELP; RUN; FIND_FILES; CALC; MINES; SHUTDOWN; SAVES_VIEWER; IMAGE_VIEWER; CRT_PREVIEW; ABOUT; ALBUM; }

Win_Class :: struct {
    kind:       Win_Kind;
    key:        string;          // its remembered place in desktop.ini
    w, h:       float;           // the size it opens at (logical pixels)
    min_w:      float = 260;     // the smallest it can be sized to
    min_h:      float = 160;
    resizable:  bool = true;     // edges and corners, and Maximize
    status:     bool = true;     // a status bar
    per_item:   bool;            // one window per desktop item (a note, a Properties sheet), else one in all
}

WIN_CLASSES :: Win_Class.[
    .{kind = .LAUNCHER, key = "launcher", w = 0, h = 0, resizable = false, status = true},
    .{kind = .CHAT, key = "chat_dock", w = 0, h = 0, resizable = false, status = false},
    .{kind = .LETTER, key = "letter", w = 440, h = 440, min_w = 320, min_h = 300},
    .{kind = .PHOTO, key = "photo", w = 540, h = 450},
    .{kind = .NOTEPAD, key = "notepad", w = 480, h = 380, per_item = true},
    .{kind = .PROPERTIES, key = "properties", w = 360, h = 430, resizable = false, status = false, per_item = true},
    .{kind = .TRASH, key = "trash", w = 500, h = 360},
    .{kind = .DISPLAY, key = "display", w = 470, h = 500, resizable = false, status = false},
    .{kind = .MESSAGE, key = "", w = 400, h = 190, resizable = false, status = false},
    .{kind = .MUSIC, key = "music", w = 480, h = 460, min_w = 400, min_h = 340},
    .{kind = .EXPLORER, key = "explorer", w = 560, h = 400, min_w = 340, min_h = 240},
    .{kind = .FILE_DIALOG, key = "file_dialog", w = 470, h = 360, resizable = false, status = false},
    .{kind = .FIND_TEXT, key = "", w = 470, h = 178, resizable = false, status = false},
    .{kind = .CONTROL, key = "control", w = 460, h = 346, min_w = 330, min_h = 346},
    .{kind = .PANEL, key = "panel", w = 440, h = 470, resizable = false, status = false, per_item = true},
    .{kind = .HELP, key = "help", w = 680, h = 470, min_w = 480, min_h = 300, status = false},
    .{kind = .RUN, key = "", w = 420, h = 190, resizable = false, status = false},
    .{kind = .FIND_FILES, key = "find", w = 560, h = 400, min_w = 460, min_h = 300},
    .{kind = .CALC, key = "calc", w = 330, h = 330, resizable = false, status = false},
    .{kind = .MINES, key = "mines", w = 236, h = 339, resizable = false, status = false},
    .{kind = .SHUTDOWN, key = "", w = 460, h = 250, resizable = false, status = false},
    .{kind = .SAVES_VIEWER, key = "saveview", w = 720, h = 520, min_w = 560, min_h = 400},
    .{kind = .IMAGE_VIEWER, key = "imageview", w = 760, h = 540, min_w = 480, min_h = 340},
    // A companion: its height 0 is its owner's (companion.jai).
    .{kind = .CRT_PREVIEW, key = "crtpreview", w = 400, h = 0, resizable = false, status = false},
    .{kind = .ABOUT, key = "", w = 520, h = 530, resizable = false, status = false},
    .{kind = .ALBUM, key = "album", w = 640, h = 534, resizable = false},
];
#assert WIN_CLASSES.count == #run enum_highest_value(Win_Kind) + 1;

win_class :: (kind: Win_Kind) -> *Win_Class { return *WIN_CLASSES[cast(s64) kind]; }

// The Music Player's mini mode (music.jai) changes its class's answers: a
// fixed size, no status bar, no maximizing. Not before there's music: the
// empty player's offer needs the room.
win_is_mini   :: (w: *Desk_Win) -> bool { return w.kind == .MUSIC && music.mini && music.lib.ok; }
win_resizable :: (w: *Desk_Win) -> bool { return win_class(w.kind).resizable && !win_is_mini(w); }
win_status    :: (w: *Desk_Win) -> bool { return win_class(w.kind).status && !win_is_mini(w); }

// Message boxes and the file dialogs: no taskbar button, no minimizing, not cascaded.
is_dialog :: (kind: Win_Kind) -> bool { return kind == .MESSAGE || kind == .FILE_DIALOG || kind == .FIND_TEXT || kind == .RUN || kind == .SHUTDOWN || kind == .ABOUT; }

// A menu bar's menus: their labels (& before the mnemonic) and what's in them (menu.jai).
Bar_Menu :: struct { label: string; id: Menu_Id; }

window_menu_bar :: (w: *Desk_Win) -> [] Bar_Menu {
    if w.kind == {
      case .NOTEPAD; return Bar_Menu.[.{"&File", .FILE}, .{"&Edit", .EDIT}, .{"&Search", .SEARCH}, .{"F&ormat", .FORMAT}, .{"&Help", .HELP}];
      case .CONTROL; return Bar_Menu.[.{"&File", .FILE}, .{"&Help", .HELP}];
      case .FIND_FILES; return Bar_Menu.[.{"&File", .FILE}, .{"&Help", .HELP}];
      case .CALC;    return Bar_Menu.[.{"&Edit", .EDIT}, .{"&Help", .HELP}];
      case .MINES;   return Bar_Menu.[.{"&Game", .GAME}, .{"&Help", .HELP}];
      case .PHOTO;   return Bar_Menu.[.{"&File", .FILE}, .{"&View", .VIEW}, .{"&Help", .HELP}];
      case .TRASH;   return Bar_Menu.[.{"&File", .FILE}, .{"&Edit", .EDIT}, .{"&Help", .HELP}];
      case .LETTER;  return Bar_Menu.[.{"&File", .FILE}, .{"&Help", .HELP}];
      case .EXPLORER; return Bar_Menu.[.{"&File", .FILE}, .{"&Edit", .EDIT}, .{"&View", .VIEW}, .{"&Help", .HELP}];
      case .SAVES_VIEWER; return Bar_Menu.[.{"&File", .FILE}, .{"&View", .VIEW}, .{"&Help", .HELP}];
      case .IMAGE_VIEWER; return Bar_Menu.[.{"&File", .FILE}, .{"&View", .VIEW}, .{"&Help", .HELP}];
    }
    return .[];
}

window_title :: (w: *Desk_Win) -> string {
    if w.kind == {
      case .LAUNCHER;   return "ときめき.exe";
      case .CHAT;       return "Chat";
      case .CRT_PREVIEW; return "Live Preview";
      case .LETTER;     return "love-letter - Letter";
      case .PHOTO;      return "tree.jpg - Picture Viewer";
      case .NOTEPAD;
        it := find_item(w.item);
        return tprint("%1% - Notepad", ifx notepad_modified(w) then "*" else "", ifx it then it.name else "Untitled");
      case .PROPERTIES;
        it := find_item(w.item);
        return tprint("% Properties", ifx it then item_label(it) else "");
      case .TRASH;      return "Trash";
      case .DISPLAY;    return "Display Properties";
      case .MESSAGE;    return w.msg_title;
      case .MUSIC;      return music_window_title();
      case .EXPLORER;   return explore_title(w);
      case .FILE_DIALOG; return ifx w.dlg_save then "Save As" else "Open";
      case .FIND_TEXT;  return ifx w.dlg_save then "Replace" else "Find";
      case .CONTROL;    return "Control Panel";
      case .PANEL;      return panel_title(w);
      case .HELP;       return "Help Topics: ときめき OS Help";
      case .RUN;        return "Run";
      case .FIND_FILES; return "Find: All Files";
      case .CALC;       return "Calculator";
      case .MINES;      return "Heart Sweeper";
      case .SHUTDOWN;   return "Shut Down ときめき OS";
      case .ALBUM;    return "Memory Album";
      case .SAVES_VIEWER; return saves_window_title(w);
      case .IMAGE_VIEWER; return pictures_window_title(w);
      case .ABOUT;      return "About Tokimeki Memorial English Patch";
    }
    return "";
}

window_icon :: (w: *Desk_Win) -> Icon_Kind {
    if w.kind == {
      case .LETTER;     return .MAIL;
      case .PHOTO;      return .IMAGE;
      case .NOTEPAD;    return .TEXT;
      case .PROPERTIES; it := find_item(w.item); return ifx it then item_icon(it) else .TEXT;
      case .TRASH;      return ifx trash_count() then Icon_Kind.TRASH_FULL else .TRASH;
      case .DISPLAY;    return .MONITOR;
      case .MUSIC;      return .MUSIC;
      case .EXPLORER;   return explore_icon(w);
      case .CONTROL;    return .CONTROL;
      case .PANEL;      return PANEL_ICONS[panel_of(w)];
      case .HELP;       return .HELP;
      case .RUN;        return .RUN;
      case .FIND_FILES; return .FIND;
      case .FIND_TEXT;  return .FIND;
      case .CALC;       return .CALC;
      case .MINES;      return .GAME;
      case .ALBUM;    return .ALBUM;
      case .SAVES_VIEWER; return .CARD;
      case .IMAGE_VIEWER; return .IMAGE_VIEWER;
      case .ABOUT;      return .HELP;
    }
    return .APP;
}

// The status bar's two panels.
window_status :: (w: *Desk_Win, r: Rect) -> string, string {
    S := ui_scale();
    if w.kind == {
      case .LETTER;  return "Found in your shoe locker", "1 page";
      case .PHOTO;   return "640 × 480 pixels  ·  JPEG", tprint("Zoom %1%2", cast(s64) (photo_zoom(w, desk_body(r, true, true)) * 100 + 0.5), "%");
      case .NOTEPAD;
        state := ifx w.save then "Saving..." else ifx notepad_modified(w) then "Modified" else ifx files.folder.count then "Saved" else "Not saved";
        return tprint("Ln %, Col %", w.scroll_line + 1, w.scroll_column + 1), state;
      case .TRASH;
        n := trash_count();
        return tprint("% object%", n, ifx n == 1 then "" else "s"), "Trash";
      case .MUSIC;   a, b := music_window_status(); return a, b;
      case .EXPLORER; a, b := explore_status(w); return a, b;
      case .CONTROL;  return tprint("% objects", PANEL_NAMES.count), "";
      case .FIND_FILES; return find_files_status(w), "";
      case .ALBUM;    return album_status(), "";
      case .SAVES_VIEWER; a, b := saves_window_status(w); return a, b;
      case .IMAGE_VIEWER; a, b := pictures_window_status(w); return a, b;
    }
    return "", "";
}

// The window's contents.
draw_window_body :: (w: *Desk_Win, body: Rect, active: bool) {
    if w.kind == {
      case .LETTER;     draw_letter(body);
      case .PHOTO;      draw_photo(w, body);
      case .NOTEPAD;    draw_notepad(w, body, active);
      case .PROPERTIES; draw_properties(w, body);
      case .TRASH;      draw_trash(w, body, active);
      case .DISPLAY;    draw_display(w, body);
      case .MESSAGE;    draw_message(w, body);
      case .MUSIC;      draw_music(w, body, active);
      case .EXPLORER;   draw_explorer(w, body, active);
      case .FILE_DIALOG; draw_file_dialog(w, body);
      case .FIND_TEXT;  draw_find_text(w, body, active);
      case .CONTROL;    draw_control_panel(w, body, active);
      case .PANEL;      draw_panel(w, body);
      case .HELP;       draw_help(w, body, active);
      case .RUN;        draw_run(w, body, active);
      case .FIND_FILES; draw_find_files(w, body, active);
      case .CALC;       draw_calculator(w, body, active);
      case .MINES;      draw_mines(w, body, active);
      case .SHUTDOWN;   draw_shutdown(w, body);
      case .ALBUM;    draw_memory_album(inset(body, 8 * ui_scale()), hash_id("desktop-album"));
      case .SAVES_VIEWER; draw_save_viewer(w, body, active);
      case .IMAGE_VIEWER; draw_image_viewer(w, body, active);
      case .ABOUT;      draw_about(w, body, active);
    }
}

// Help > About: the app's About box.
window_about :: (w: *Desk_Win) -> title: string, text: string {
    if w.kind == {
      case .NOTEPAD; return "About Notepad", "Notepad\nVersion 4.00 for ときめき OS\n\nWrites your notes into the Desktop folder. Nothing is saved until you choose Save.";
      case .PHOTO;   return "About Picture Viewer", "Picture Viewer\nVersion 1.0 for ときめき OS\n\nShows tree.jpg, a photo of the Legendary Tree on its hill behind Kirameki High.";
      case .TRASH;   return "About the Trash", "Trash\nfor ときめき OS\n\nWhat you delete waits here until you empty it. Restore puts it back on the desktop.";
      case .LETTER;  return "About Letter", "Letter\nfor ときめき OS\n\nIt was in your shoe locker. Nobody signed it.";
      case .CONTROL; return "About Control Panel", "Control Panel\nfor ときめき OS\n\nEach icon opens a page of settings.";
      case .FIND_FILES; return "About Find", "Find: All Files\nfor ときめき OS\n\nLooks for notes and folders on the desktop by their name and by what's written in them.";
      case .CALC;    return "About Calculator", "Calculator\nVersion 4.00 for ときめき OS\n\nFor working out how many weeks are left until graduation.";
      case .MINES;   return "About Heart Sweeper", "Heart Sweeper\nVersion 1.0 for ときめき OS\n\nOpen every square without a broken heart. Right-click to mark one with a love letter.";
      case .SAVES_VIEWER; return "About Save Viewer", "Save Viewer\nVersion 1.0 for ときめき OS\n\nShows what's on a memory card and what's in Tokimeki Memorial's saves: the date, your stats, the girls you've met. It only reads the card; it never changes a save.";
      case .IMAGE_VIEWER; return "About Image Viewer", "Image Viewer\nVersion 1.0 for ときめき OS\n\nShows the game's pictures, extracted from your disc: the scenes behind the dialogue, the dates and events, the characters' portraits, the prologue and more. They're plain PNG files in your Pictures library, so other programs can open them too.";
      case .EXPLORER; return "About Exploring", "Exploring\nVersion 4.00 for ときめき OS\n\nShows the folders on your desktop, the game's disc (read-only) and your memory cards.";
    }
    return "About", "ときめき OS";
}
