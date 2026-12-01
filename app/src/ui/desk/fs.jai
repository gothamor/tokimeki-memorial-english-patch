// What's on the PC side's desktop, kept like a real desktop folder:
//
//   %APPDATA%\TokimekiPatcher\Desktop\*.txt   the notes (memo.txt the first time)
//   %APPDATA%\TokimekiPatcher\Trash\*.txt     notes in the Trash
//   %APPDATA%\TokimekiPatcher\desktop.ini     where each icon is, what's in the
//                                             Trash, the display settings
//
// The other icons are built in (the CD-ROM, ときめき.exe...). Shortcuts and
// the letter and photo can go to the Trash too, and come back; emptying the
// Trash deletes notes for good and hides the built-in ones until "Restore
// default icons" (Display Properties). Notes added to the folder from
// Explorer show up on Refresh. In the screenshot harness (no settings
// folder) nothing is read or written: notes live in memory.

Item_Kind :: enum u8 { CDROM; APP; SAVES; CARD; PATCH; WEB; LETTER; PHOTO; MUSIC; TRASH; NOTE; }

ITEM_KEYS :: string.["cdrom", "app", "saves", "card", "patch", "web", "letter", "photo", "music", "trash", "note"];

Desk_Item :: struct {
    uid:        s64;
    kind:       Item_Kind;
    name:       string;       // heap: a note's file name ("memo.txt")
    place:      Icon_Place;
    before_drag: Icon_Place;  // where it was when a drag began (dropped on the Trash, it's restored there)
    selected:   bool;
    trashed:    bool;         // in the Trash
    gone:       bool;         // emptied from the Trash (built-in ones; notes are removed)
    trashed_at: s64;          // the order things were deleted in (Undo Delete)
    memory:     string;       // heap: a note's text when there's no folder (screenshot harness)
}

Wallpaper :: struct { name: string; top, bottom: u32; art: bool; }

WALLPAPERS :: Wallpaper.[
    .{"Aqua",           0xA4E6EE, 0x3EA6BD, true},
    .{"Sakura",         0xFFE0EB, 0xE98FB3, true},
    .{"Twilight",       0x9C9CE8, 0x37296F, true},
    .{"Mint",           0xD0F4E0, 0x52B08A, true},
    .{"Teal (classic)", 0x008080, 0x008080, false},
];

Display_Settings :: struct {
    wallpaper:    s32;
    scanlines:    bool = true;
    band:         bool = true;    // the bright band rolling down the screen
    auto_arrange: bool;
}

files: struct {
    loaded:        bool;
    folder:        string;        // heap: %APPDATA%\TokimekiPatcher; "" = nothing is saved
    items:         [..] *Desk_Item;
    next_uid:      s64 = 1;
    trash_counter: s64;
    display:       Display_Settings;
    ini_dirty:     bool;
    ini_changed_at: float;
    ini_task:      *Settings_Task;
}

NOTE_DEFAULT :: "Things to do this year:\n- Study hard (Shiori is top of the class!)\n- Join a club\n- Exercise, and look after my appearance\n- Find out when Shiori's birthday is\n\n";

desktop_dir :: () -> string { return path_combine(files.folder, "Desktop"); }
trash_dir   :: () -> string { return path_combine(files.folder, "Trash"); }
note_path   :: (it: *Desk_Item) -> string { return path_combine(ifx it.trashed then trash_dir() else desktop_dir(), it.name); }

item_label :: (it: *Desk_Item) -> string {
    if it.kind == {
      case .CDROM;  return ifx nat.has_check then "TOKIMEKI (D:)" else "CD-ROM (D:)";
      case .APP;    return "ときめき.exe";
      case .SAVES;  return "save-data";
      case .CARD;   return "Memory Card";
      case .PATCH;  return "English Patch";
      case .WEB;    return "homepage";
      case .LETTER; return "love-letter";
      case .PHOTO;  return "tree.jpg";
      case .MUSIC;  return "Music Player";
      case .TRASH;  return "Trash";
    }
    return it.name;
}

item_type_name :: (it: *Desk_Item) -> string {
    if it.kind == {
      case .CDROM;  return "CD-ROM Drive";
      case .APP;    return "Application";
      case .SAVES;  return "File Folder";
      case .CARD;   return "Memory Card";
      case .PATCH;  return "Shortcut";
      case .WEB;    return "Internet Shortcut";
      case .LETTER; return "Letter";
      case .PHOTO;  return "JPEG Image";
      case .MUSIC;  return "Application";
      case .TRASH;  return "Trash";
    }
    return "Text Document";
}

item_icon :: (it: *Desk_Item) -> Icon_Kind {
    if it.kind == {
      case .CDROM;  return .CDROM;
      case .APP;    return .APP;
      case .SAVES;  return .FOLDER_TEAL;
      case .CARD;   return .CARD;
      case .PATCH;  return .DISC;
      case .WEB;    return .WEB;
      case .LETTER; return .MAIL;
      case .PHOTO;  return .IMAGE;
      case .MUSIC;  return .MUSIC;
      case .TRASH;  return ifx trash_count() > 0 then Icon_Kind.TRASH_FULL else .TRASH;
    }
    return .TEXT;
}

item_shortcut  :: (it: *Desk_Item) -> bool { return it.kind == .PATCH || it.kind == .WEB; }
item_deletable :: (it: *Desk_Item) -> bool { return it.kind == .PATCH || it.kind == .WEB || it.kind == .LETTER || it.kind == .PHOTO || it.kind == .MUSIC || it.kind == .NOTE; }
item_renamable :: (it: *Desk_Item) -> bool { return it.kind == .NOTE; }
item_on_desk   :: (it: *Desk_Item) -> bool { return !it.trashed && !it.gone; }

find_item :: (uid: s64) -> *Desk_Item {
    for files.items  if it.uid == uid  return it;
    return null;
}

trash_count :: () -> s64 {
    n := 0;
    for files.items  if it.trashed  n += 1;
    return n;
}

new_item :: (kind: Item_Kind, name := "") -> *Desk_Item {
    it := New(Desk_Item);
    it.uid = files.next_uid;
    files.next_uid += 1;
    it.kind = kind;
    it.name = copy_string(name);
    array_add(*files.items, it);
    return it;
}

free_item :: (it: *Desk_Item) {
    array_unordered_remove_by_value(*files.items, it);
    free(it.name);
    free(it.memory);
    free(it);
}

// --- Loading and saving ---

files_load :: () {
    if files.loaded  return;
    files.loaded = true;
    for k: 0..cast(s64) Item_Kind.TRASH  new_item(cast(Item_Kind) k);
    if !app.settings_path.count {
        memo := new_item(.NOTE, "memo.txt");
        memo.memory = copy_string(NOTE_DEFAULT);
        place_new_items();
        return;
    }
    files.folder = copy_string(path_strip_filename(app.settings_path));
    first_time := os_path_kind(desktop_dir()) != .DIRECTORY;
    os_make_directory(desktop_dir());
    os_make_directory(trash_dir());
    if first_time {
        // The notepad of the earlier version kept memo.txt beside settings.ini.
        old := path_combine(files.folder, "memo.txt");
        if !file_exists(old) || !file_move(old, path_combine(desktop_dir(), "memo.txt"))
            write_entire_file(path_combine(desktop_dir(), "memo.txt"), NOTE_DEFAULT);
    }
    scan_note_files();

    text, ok := read_entire_file(path_combine(files.folder, "desktop.ini"), log_errors = false);
    if ok {
        for line: split(text, "\n",, allocator = temp) {
            l := trim(line);
            eq := find_index_from_left(l, #char "=");
            if eq < 0  continue;
            key := slice(l, 0, eq);
            value := slice(l, eq + 1, l.count - eq - 1);
            number :: () -> s64 #expand { v, _ := string_to_int(value); return v; }
            if key == {
              case "wallpaper";    files.display.wallpaper = cast(s32) clamp(number(), 0, WALLPAPERS.count - 1);
              case "scanlines";    files.display.scanlines = number() != 0;
              case "band";         files.display.band = number() != 0;
              case "auto_arrange"; files.display.auto_arrange = number() != 0;
              case "icon";         read_icon_record(value);
              case "window";       read_window_record(value);
            }
        }
        free(text);
    }
    place_new_items();
}

// icon=<kind>[:<note name>]|<x>|<y>|<right>|<bottom>|<trashed>|<gone>|<trashed_at>
read_icon_record :: (value: string) {
    parts := split(value, "|",, allocator = temp);
    if parts.count < 8  return;
    key := parts[0];
    kind_name := key;
    note_name := "";
    colon := find_index_from_left(key, #char ":");
    if colon >= 0 { kind_name = slice(key, 0, colon); note_name = slice(key, colon + 1, key.count - colon - 1); }
    target: *Desk_Item;
    for files.items {
        if ITEM_KEYS[cast(s64) it.kind] != kind_name  continue;
        if it.kind == .NOTE && it.name != note_name  continue;
        target = it;
        break;
    }
    if !target  return;
    flag :: (i: s64) -> bool #expand { v, _ := string_to_int(parts[i]); return v != 0; }
    x, _ := string_to_float(parts[1]);
    y, _ := string_to_float(parts[2]);
    target.place = .{x, y, flag(3), flag(4), true};
    if target.kind != .NOTE { target.trashed = flag(5); target.gone = flag(6); }
    at, _ := string_to_int(parts[7]);
    target.trashed_at = at;
    files.trash_counter = max(files.trash_counter, at);
}

// The notes in the Desktop and Trash folders (a Refresh finds new ones and
// lets go of those deleted outside).
scan_note_files :: () {
    if !files.folder.count  return;
    found :: (name: string, trashed: bool) -> bool {
        for files.items  if it.kind == .NOTE && it.trashed == trashed && equal_nocase(it.name, name)  return true;
        return false;
    }
    seen: [..] *Desk_Item;
    seen.allocator = temp;
    for trashed: 0..1 {
        dir := ifx trashed then trash_dir() else desktop_dir();
        for path: file_list(dir) {
            name := path_filename(path);
            if !ends_with_nocase(name, ".txt")  continue;
            if !found(name, trashed == 1) {
                it := new_item(.NOTE, name);
                it.trashed = trashed == 1;
            }
            for files.items  if it.kind == .NOTE && it.trashed == (trashed == 1) && equal_nocase(it.name, name)  array_add(*seen, it);
        }
    }
    gone: [..] *Desk_Item;
    gone.allocator = temp;
    for files.items  if it.kind == .NOTE && !array_find(seen, it)  array_add(*gone, it);
    for gone { close_item_windows(it.uid); free_item(it); }
}

files_refresh :: () {
    scan_note_files();
    place_new_items();
    files_changed();
}

// Something to save in desktop.ini: written a moment later, on a worker.
files_changed :: () {
    files.ini_dirty = true;
    files.ini_changed_at = ui.time;
}

files_ini_text :: () -> string {
    b: String_Builder;
    b.allocator = temp;
    d := files.display;
    print_to_builder(*b, "wallpaper=%\nscanlines=%\nband=%\nauto_arrange=%\n", d.wallpaper, cast(s32) d.scanlines, cast(s32) d.band, cast(s32) d.auto_arrange);
    for files.items {
        key := ifx it.kind == .NOTE then tprint("note:%", it.name) else ITEM_KEYS[cast(s64) it.kind];
        print_to_builder(*b, "icon=%|%|%|%|%|%|%|%\n", key, it.place.x, it.place.y, cast(s32) it.place.right, cast(s32) it.place.bottom,
                         cast(s32) it.trashed, cast(s32) it.gone, it.trashed_at);
    }
    window_memory_lines(*b);
    return builder_to_string(*b,, temp);
}

files_poll :: () {
    if files.ini_task && task_finished(files.ini_task) { free_settings_task(files.ini_task); files.ini_task = null; }
    if files.ini_dirty && !files.ini_task && files.folder.count && ui.time - files.ini_changed_at > 0.5 {
        files.ini_task = start_settings_task(path_combine(files.folder, "desktop.ini"), files_ini_text());
        files.ini_dirty = false;
    }
}

files_flush :: () {
    while files.ini_task && !task_finished(files.ini_task)  Sleep(2);
    if files.ini_dirty && files.folder.count  write_entire_file(path_combine(files.folder, "desktop.ini"), files_ini_text());
    files.ini_dirty = false;
}

// --- Notes ---

note_read :: (it: *Desk_Item) -> string {
    if !files.folder.count  return it.memory;
    text, ok := read_entire_file(note_path(it), log_errors = false);
    if !ok  return "";
    return text;
}

// A name that isn't on the desktop yet: "New Text Document.txt", "... (2).txt".
unique_note_name :: (dir: string, wanted: string, except: *Desk_Item = null) -> string {
    stem := ifx ends_with_nocase(wanted, ".txt") then slice(wanted, 0, wanted.count - 4) else wanted;
    n := 1;
    while true {
        name := ifx n == 1 then tprint("%.txt", stem) else tprint("% (%).txt", stem, n);
        clash := false;
        for files.items  if it != except && it.kind == .NOTE && it.trashed == (dir == "trash") && equal_nocase(it.name, name)  clash = true;
        if files.folder.count && !clash {
            folder := ifx dir == "trash" then trash_dir() else desktop_dir();
            if file_exists(path_combine(folder, name)) && !(except && equal_nocase(except.name, name))  clash = true;
        }
        if !clash  return name;
        n += 1;
    }
    return wanted;
}

// A new, empty note at a point on the desktop (the nearest free cell).
create_note :: (x: float, y: float) -> *Desk_Item {
    name := unique_note_name("desktop", "New Text Document.txt");
    if files.folder.count && !write_entire_file(path_combine(desktop_dir(), name), "")  return null;
    it := new_item(.NOTE, name);
    col, row := nearest_free_cell(x, y);
    place_at_cell(it, col, row);
    if files.display.auto_arrange  arrange_icons(by_type = false, keep_order = true);
    files_changed();
    return it;
}

// Renames a note. Returns an error to show, or "".
rename_note :: (note: *Desk_Item, wanted: string) -> string {
    name := trim(wanted);
    if !name.count  return "You must type a file name.";
    for c: cast([] u8) name  if c < 32 || array_find(cast([] u8) "\\/:*?\"<>|", c)
        return "A file name can't contain any of the following characters:\n\\ / : * ? \" < > |";
    if !ends_with_nocase(name, ".txt")  name = tprint("%.txt", name);
    if name == note.name  return "";
    clash := false;
    for other: files.items  if other != note && other.kind == .NOTE && !other.trashed && equal_nocase(other.name, name)  clash = true;
    if clash  return tprint("There is already a note named \"%\" on the desktop. Choose another name.", name);
    if files.folder.count && !equal_nocase(name, note.name) && file_exists(path_combine(desktop_dir(), name))
        return tprint("There is already a file named \"%\" in the Desktop folder. Choose another name.", name);
    if files.folder.count && !file_move(note_path(note), path_combine(desktop_dir(), name))
        return tprint("Couldn't rename \"%\". It may be open in another program.", note.name);
    free(note.name);
    note.name = copy_string(name);
    files_changed();
    return "";
}

// --- The Trash ---

trash_selected :: () -> s64 {
    files.trash_counter += 1;
    n := 0;
    for files.items {
        if !it.selected || !item_on_desk(it) || !item_deletable(it)  continue;
        trash_item(it, files.trash_counter);
        n += 1;
    }
    if files.display.auto_arrange  arrange_icons(by_type = false, keep_order = true);
    files_changed();
    return n;
}

trash_item :: (it: *Desk_Item, stamp: s64) {
    it.selected = false;
    if it.kind == .NOTE {
        // An open Notepad stays open: saving then writes into the Trash.
        flush_item_windows(it.uid);
        if files.folder.count {
            name := unique_note_name("trash", it.name);
            if !file_move(note_path(it), path_combine(trash_dir(), name))  return;
            free(it.name);
            it.name = copy_string(name);
        }
    }
    it.trashed = true;
    it.trashed_at = stamp;
}

restore_item :: (it: *Desk_Item) {
    if !it.trashed  return;
    if it.kind == .NOTE && files.folder.count {
        flush_item_windows(it.uid);
        name := unique_note_name("desktop", it.name);
        if !file_move(note_path(it), path_combine(desktop_dir(), name))  return;
        free(it.name);
        it.name = copy_string(name);
    }
    it.trashed = false;
    it.trashed_at = 0;
    // Back where it was, unless something's there now.
    cx, top := icon_position(it);
    col, row := nearest_free_cell(cx, top + 20 * ui_scale(), except = it);
    place_at_cell(it, col, row);
    if files.display.auto_arrange  arrange_icons(by_type = false, keep_order = true);
    files_changed();
}

// Undo Delete: what was deleted last comes back.
undo_delete :: () {
    last := 0;
    for files.items  if it.trashed  last = max(last, it.trashed_at);
    if !last  return;
    for files.items  if it.trashed && it.trashed_at == last  restore_item(it);
}

can_undo_delete :: () -> bool {
    for files.items  if it.trashed && it.trashed_at > 0  return true;
    return false;
}

delete_for_good :: (it: *Desk_Item) {
    if it.kind == .NOTE {
        close_item_windows(it.uid);
        if files.folder.count  file_delete(note_path(it));
        free_item(it);
    } else {
        it.trashed = false;
        it.gone = true;
    }
    files_changed();
}

empty_trash :: () {
    victims: [..] *Desk_Item;
    victims.allocator = temp;
    for files.items  if it.trashed  array_add(*victims, it);
    for victims  delete_for_good(it);
}

restore_default_icons :: () {
    for files.items  if it.kind != .NOTE && (it.gone || it.trashed) { it.gone = false; it.trashed = false; it.place.set = false; }
    place_new_items();
    files_changed();
}

// --- The icon grid ---

GRID_X :: 78.0;      // logical pixels between columns
GRID_Y :: 78.0;      // and rows

grid_size :: () -> columns: s64, rows: s64 {
    S := ui_scale();
    a := desk_area();
    return max(1, cast(s64) ((a.w / S - 16) / GRID_X)), max(1, cast(s64) ((a.h / S - 16) / GRID_Y));
}

// A cell's icon position (center x, top), in physical pixels.
cell_position :: (col: s64, row: s64) -> float, float {
    S := ui_scale();
    a := desk_area();
    return a.x + (8 + GRID_X / 2 + col * GRID_X) * S, a.y + (8 + row * GRID_Y) * S;
}

cell_of :: (cx: float, top: float) -> s64, s64 {
    S := ui_scale();
    a := desk_area();
    cols, rows := grid_size();
    col := clamp(cast(s64) floor((cx - a.x) / S / GRID_X), 0, cols - 1);
    row := clamp(cast(s64) floor((top - a.y) / S / GRID_Y + 0.5), 0, rows - 1);
    return col, row;
}

cell_free :: (col: s64, row: s64, except: *Desk_Item = null) -> bool {
    for files.items {
        if it == except || !item_on_desk(it) || !it.place.set  continue;
        cx, top := icon_position(it);
        c, r := cell_of(cx, top);
        if c == col && r == row  return false;
    }
    return true;
}

// The free cell nearest to a point (or the first free one, column by column).
nearest_free_cell :: (x: float, y: float, except: *Desk_Item = null) -> s64, s64 {
    S := ui_scale();
    cols, rows := grid_size();
    best_c, best_r := -1, -1;
    best_d := FLOAT32_MAX;
    for c: 0..cols - 1  for r: 0..rows - 1 {
        if !cell_free(c, r, except)  continue;
        cx, top := cell_position(c, r);
        dx := cx - x;
        dy := top + 30 * S - y;
        d := dx * dx + dy * dy;
        if d < best_d { best_d = d; best_c = c; best_r = r; }
    }
    if best_c < 0  return 0, 0;
    return best_c, best_r;
}

place_at_cell :: (it: *Desk_Item, col: s64, row: s64) {
    cx, top := cell_position(col, row);
    set_icon_position(it, cx, top);
}

// Gives the icons that have no place yet one: the built-in ones in their
// usual spots (down the left; the Trash at the bottom right), notes after them.
place_new_items :: () {
    S := ui_scale();
    for files.items {
        if it.place.set || !item_on_desk(it)  continue;
        if it.kind == .TRASH {
            cols, rows := grid_size();
            place_at_cell(it, cols - 1, rows - 1);   // the bottom right corner
            continue;
        }
        col, row := first_free_cell(from_right = it.kind == .NOTE);
        place_at_cell(it, col, row);
    }
}

// Column by column from the left; notes from the bottom right, above the
// Trash (where the windows don't cover them).
first_free_cell :: (from_right := false) -> s64, s64 {
    cols, rows := grid_size();
    if from_right {
        for < c: 0..cols - 1  for < r: 0..rows - 1  if cell_free(c, r)  return c, r;
    }
    for c: 0..cols - 1  for r: 0..rows - 1  if cell_free(c, r)  return c, r;
    return 0, 0;
}

// Arrange Icons (by name or by type), Auto Arrange, and Line up Icons.
arrange_icons :: (by_type: bool, keep_order := false) {
    list: [..] *Desk_Item;
    list.allocator = temp;
    for files.items  if item_on_desk(it) && it.kind != .TRASH  array_add(*list, it);
    if keep_order {
        // As they are now, column by column.
        rank :: (it: *Desk_Item) -> s64 { cx, top := icon_position(it); c, r := cell_of(cx, top); return c * 1000 + r; }
        quick_sort(list, (a: *Desk_Item, b: *Desk_Item) -> s64 { return rank(a) - rank(b); });
    } else if by_type {
        quick_sort(list, (a: *Desk_Item, b: *Desk_Item) -> s64 {
            if a.kind != b.kind  return cast(s64) a.kind - cast(s64) b.kind;
            return compare_nocase(item_label(a), item_label(b));
        });
    } else {
        quick_sort(list, (a: *Desk_Item, b: *Desk_Item) -> s64 { return compare_nocase(item_label(a), item_label(b)); });
    }
    for list  it.place.set = false;
    cols, rows := grid_size();
    for list  place_at_cell(it, it_index / rows, it_index % rows);
    files_changed();
}

line_up_icons :: () {
    for files.items {
        if !item_on_desk(it) || it.kind == .TRASH  continue;
        cx, top := icon_position(it);
        col, row := nearest_free_cell(cx, top + 30 * ui_scale(), except = it);
        place_at_cell(it, col, row);
    }
    files_changed();
}
