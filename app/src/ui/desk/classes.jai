// What each kind of window is, in one place: its size, how it can be
// sized, its menu bar, title, icon, status bar and contents. Adding an app
// means a Win_Kind, a row in WIN_CLASSES, and its cases below (and its
// file in apps/).

Win_Kind :: enum u8 { LAUNCHER; CHAT; LETTER; PHOTO; NOTEPAD; PROPERTIES; TRASH; DISPLAY; MESSAGE; MUSIC; EXPLORER; FILE_DIALOG; }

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
    .{kind = .CHAT, key = "chat", w = 0, h = 0, resizable = false, status = false},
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
];
#assert WIN_CLASSES.count == #run enum_highest_value(Win_Kind) + 1;

win_class :: (kind: Win_Kind) -> *Win_Class { return *WIN_CLASSES[cast(s64) kind]; }

// Message boxes and the file dialogs: no taskbar button, no minimizing, not cascaded.
is_dialog :: (kind: Win_Kind) -> bool { return kind == .MESSAGE || kind == .FILE_DIALOG; }

// A menu bar's menus: their labels (& before the mnemonic) and what's in them (menu.jai).
Bar_Menu :: struct { label: string; id: Menu_Id; }

window_menu_bar :: (w: *Desk_Win) -> [] Bar_Menu {
    if w.kind == {
      case .NOTEPAD; return Bar_Menu.[.{"&File", .FILE}, .{"&Edit", .EDIT}, .{"F&ormat", .FORMAT}, .{"&Help", .HELP}];
      case .PHOTO;   return Bar_Menu.[.{"&File", .FILE}, .{"&View", .VIEW}, .{"&Help", .HELP}];
      case .TRASH;   return Bar_Menu.[.{"&File", .FILE}, .{"&Edit", .EDIT}, .{"&Help", .HELP}];
      case .LETTER;  return Bar_Menu.[.{"&File", .FILE}, .{"&Help", .HELP}];
      case .EXPLORER; return Bar_Menu.[.{"&File", .FILE}, .{"&Edit", .EDIT}, .{"&View", .VIEW}, .{"&Help", .HELP}];
    }
    return .[];
}

window_title :: (w: *Desk_Win) -> string {
    if w.kind == {
      case .LAUNCHER;   return "ときめき.exe";
      case .CHAT;       return "Chat - Launcher";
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
    }
}

// Help > About: the app's About box.
window_about :: (w: *Desk_Win) -> title: string, text: string {
    if w.kind == {
      case .NOTEPAD; return "About Notepad", "Notepad\nVersion 4.00 for ときめき OS\n\nWrites your notes into the Desktop folder. Nothing is saved until you choose Save.";
      case .PHOTO;   return "About Picture Viewer", "Picture Viewer\nVersion 1.0 for ときめき OS\n\nShows tree.jpg, a photo of the Legendary Tree on its hill behind Kirameki High.";
      case .TRASH;   return "About the Trash", "Trash\nfor ときめき OS\n\nWhat you delete waits here until you empty it. Restore puts it back on the desktop.";
      case .LETTER;  return "About Letter", "Letter\nfor ときめき OS\n\nIt was in your shoe locker. Nobody signed it.";
      case .EXPLORER; return "About Exploring", "Exploring\nVersion 4.00 for ときめき OS\n\nShows the folders on your desktop, the game's disc (read-only) and your memory cards.";
    }
    return "About", "ときめき OS";
}
