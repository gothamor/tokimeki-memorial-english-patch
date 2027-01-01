// What's on the PC side's desktop, kept like a real desktop folder:
//
//   %APPDATA%\TokimekiPatcher\Desktop\...   the notes (.txt), folders and any
//                                            other files, as on disk
//   %APPDATA%\TokimekiPatcher\Trash\        what's been deleted (top level)
//   %APPDATA%\TokimekiPatcher\desktop.ini   where each desktop icon is, where
//                                            each deleted thing came from, the
//                                            windows' places, the settings
//
// The other icons are built in (My Computer, the CD-ROM, ときめき.exe...).
// Shortcuts, the letter and the photo can go to the Trash too, and come
// back; emptying the Trash deletes files for good and hides the built-in
// ones until "Restore default icons". What's added or removed in the folder
// from Windows' Explorer shows on Refresh. Moves, copies, renames and
// deletions can be undone (files.undo). In the screenshot harness (no
// settings folder) nothing is read or written: notes live in memory.

Item_Kind :: enum u8 { COMPUTER; CDROM; APP; SAVES; CARD; PATCH; WEB; LETTER; PHOTO; MUSIC; IMAGES; ALBUM; TRASH; NOTE; FOLDER; FILE; }

ITEM_KEYS :: string.["computer", "cdrom", "app", "saves", "card", "patch", "web", "letter", "photo", "music", "images", "album", "trash", "note", "folder", "file"];

Desk_Item :: struct {
    uid:        s64;
    kind:       Item_Kind;
    name:       string;       // heap: a file's or folder's name ("memo.txt")
    parent:     s64;          // the folder it's in (its uid); 0: the desktop
    place:      Icon_Place;   // on the desktop
    before_drag: Icon_Place;  // where it was when a drag began (dropped on the Trash, it's restored there)
    selected:   bool;         // on the desktop
    trashed:    bool;         // in the Trash
    origin:     string;       // heap: in the Trash, the folder it came from ("" the desktop, "a/b")
    gone:       bool;         // emptied from the Trash (built-in ones; files are removed)
    trashed_at: s64;          // the order things were deleted in
    memory:     string;       // heap: a note's text when there's no folder (screenshot harness)
    size:       s64;          // its file's (item_stat, looked at every two seconds)
    mtime:      Apollo_Time;
    stat_at:    float;
    stat_ok:    bool;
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
    saver:        s32 = 1;        // the screen saver (0: none)
    saver_minutes: s32 = 5;
    sounds:       bool = true;
    start_sound:  bool;           // the chime when ときめき OS starts (off by default)
    clock_24h:    bool = true;
    show_clock:   bool = true;
    skip_boot:    bool = true;    // no ときめき OS boot screen (Display Properties)
    double_click: float = 0.45;   // seconds between the clicks of a double click
    mines_best:   [3] s32;        // Heart Sweeper's best times (seconds; 0: none)
}

Undo_Kind :: enum u8 { DELETE; RENAME; MOVE; COPY; NEW; }

Undo :: struct {
    kind:    Undo_Kind;
    uids:    [..] s64;
    names:   [..] string;   // heap: RENAME's old names
    parents: [..] s64;      // MOVE's old folders
    places:  [..] Icon_Place;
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
    undo:          [..] Undo;     // the last things done, newest last
    recent:        [..] string;   // heap: the documents opened lately (relative paths), newest first
    note_no_wrap:  bool;          // Notepad's Format > Word Wrap turned off (new windows follow the last choice)
}

NOTE_DEFAULT :: "Things to do this year:\n- Study hard (Shiori is top of the class!)\n- Join a club\n- Exercise, and look after my appearance\n- Find out when Shiori's birthday is\n\n";

desktop_dir :: () -> string { return path_combine(files.folder, "Desktop"); }
trash_dir   :: () -> string { return path_combine(files.folder, "Trash"); }

// Where a file or folder is on disk.
item_path :: (it: *Desk_Item) -> string {
    if it.trashed  return path_combine(trash_dir(), it.name);
    return path_combine(folder_path(it.parent), it.name);
}

// A folder's place on disk (0: the Desktop folder).
folder_path :: (uid: s64) -> string {
    if uid == 0  return desktop_dir();
    f := find_item(uid);
    if !f  return desktop_dir();
    return item_path(f);
}

// A folder's path from the desktop ("a/b"; "" for the desktop itself).
relative_path :: (uid: s64) -> string {
    names: [..] string;
    names.allocator = temp;
    f := find_item(uid);
    depth := 0;
    while f && depth < 64 { array_insert_at(*names, f.name, 0); f = find_item(f.parent); depth += 1; }
    return join(..names, "/",, allocator = temp);
}

// The folder at a path from the desktop (0 for "" or one that's gone).
folder_at :: (path: string) -> s64 {
    parent := 0;
    for part: split(path, "/",, allocator = temp) {
        if !part.count  continue;
        found := 0;
        for files.items  if it.kind == .FOLDER && it.parent == parent && !it.trashed && equal_nocase(it.name, part)  found = it.uid;
        if !found  return 0;
        parent = found;
    }
    return parent;
}

note_path :: (it: *Desk_Item) -> string { return item_path(it); }

item_label :: (it: *Desk_Item) -> string {
    if it.kind == {
      case .COMPUTER; return "My Computer";
      case .CDROM;  return ifx nat.has_check then "TOKIMEKI (D:)" else "CD-ROM (D:)";
      case .APP;    return "ときめき.exe";
      case .SAVES;  return "save-data";
      case .CARD;   return "Memory Card";
      case .PATCH;  return "English Patch";
      case .WEB;    return "homepage";
      case .LETTER; return "love-letter";
      case .PHOTO;  return "tree.jpg";
      case .MUSIC;  return "Music Player";
      case .IMAGES; return "Image Viewer";
      case .ALBUM;  return "Memory Album";
      case .TRASH;  return "Trash";
    }
    return it.name;
}

item_type_name :: (it: *Desk_Item) -> string {
    if it.kind == {
      case .COMPUTER; return "System Folder";
      case .CDROM;  return "CD-ROM Drive";
      case .APP;    return "Application";
      case .SAVES;  return "File Folder";
      case .CARD;   return "Memory Card";
      case .PATCH;  return "Shortcut";
      case .WEB;    return "Internet Shortcut";
      case .LETTER; return "Letter";
      case .PHOTO;  return "JPEG Image";
      case .MUSIC;  return "Application";
      case .ALBUM;  #through;
      case .IMAGES; return "Application";
      case .TRASH;  return "Trash";
      case .FOLDER; return "File Folder";
      case .FILE;
        dot := find_index_from_right(it.name, #char ".");
        if dot > 0  return tprint("% File", to_upper_copy(slice(it.name, dot + 1, it.name.count - dot - 1),, temp));
        return "File";
    }
    return "Text Document";
}

item_icon :: (it: *Desk_Item) -> Icon_Kind {
    if it.kind == {
      case .COMPUTER; return .COMPUTER;
      case .CDROM;  return .CDROM;
      case .APP;    return .APP;
      case .SAVES;  return .FOLDER_TEAL;
      case .CARD;   return .CARD;
      case .PATCH;  return .DISC;
      case .WEB;    return .WEB;
      case .LETTER; return .MAIL;
      case .PHOTO;  return .IMAGE;
      case .MUSIC;  return .MUSIC;
      case .IMAGES; return .IMAGE_VIEWER;
      case .ALBUM;  return .ALBUM;
      case .TRASH;  return ifx trash_count() > 0 then Icon_Kind.TRASH_FULL else .TRASH;
      case .FOLDER; return .FOLDER;
      case .FILE;   return .FILE;
    }
    return .TEXT;
}

item_is_file   :: (it: *Desk_Item) -> bool { return it.kind == .NOTE || it.kind == .FOLDER || it.kind == .FILE; }
item_shortcut  :: (it: *Desk_Item) -> bool { return it.kind == .PATCH || it.kind == .WEB; }
item_deletable :: (it: *Desk_Item) -> bool { return item_is_file(it) || it.kind == .PATCH || it.kind == .WEB || it.kind == .LETTER || it.kind == .PHOTO || it.kind == .MUSIC || it.kind == .IMAGES || it.kind == .ALBUM; }
item_renamable :: (it: *Desk_Item) -> bool { return item_is_file(it); }
item_alive     :: (it: *Desk_Item) -> bool { return !it.trashed && !it.gone; }
item_on_desk   :: (it: *Desk_Item) -> bool { return item_alive(it) && it.parent == 0; }

find_item :: (uid: s64) -> *Desk_Item {
    if uid <= 0  return null;
    for files.items  if it.uid == uid  return it;
    return null;
}

trash_count :: () -> s64 {
    n := 0;
    for files.items  if it.trashed  n += 1;
    return n;
}

// The items in a folder (0: the desktop), alive.
folder_children :: (uid: s64) -> [..] *Desk_Item {
    list: [..] *Desk_Item;
    list.allocator = temp;
    for files.items  if item_alive(it) && it.parent == uid  array_add(*list, it);
    return list;
}

// Whether `uid` is `folder` or inside it.
inside :: (uid: s64, folder: s64) -> bool {
    f := find_item(uid);
    depth := 0;
    while f && depth < 64 {
        if f.uid == folder  return true;
        f = find_item(f.parent);
        depth += 1;
    }
    return false;
}

new_item :: (kind: Item_Kind, name := "", parent := 0) -> *Desk_Item {
    it := New(Desk_Item);
    it.uid = files.next_uid;
    files.next_uid += 1;
    it.kind = kind;
    it.name = copy_string(name);
    it.parent = parent;
    array_add(*files.items, it);
    return it;
}

free_item :: (it: *Desk_Item) {
    // What's in a folder goes with it.
    children: [..] *Desk_Item;
    children.allocator = temp;
    for other: files.items  if other.parent == it.uid && !other.trashed  array_add(*children, other);
    for children  free_item(it);
    close_item_windows(it.uid);
    array_unordered_remove_by_value(*files.items, it);
    free(it.name);
    free(it.origin);
    free(it.memory);
    free(it);
}

kind_of_file :: (name: string, is_dir: bool) -> Item_Kind {
    if is_dir  return .FOLDER;
    if ends_with_nocase(name, ".txt")  return .NOTE;
    return .FILE;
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
    scan_files();

    text, ok := read_entire_file(path_combine(files.folder, "desktop.ini"), log_errors = false);
    if ok {
        for line: split(text, "\n",, allocator = temp) {
            l := trim(line);
            eq := find_index_from_left(l, #char "=");
            if eq < 0  continue;
            key := slice(l, 0, eq);
            value := slice(l, eq + 1, l.count - eq - 1);
            number :: () -> s64 #expand { v, _ := string_to_int(value); return v; }
            d := *files.display;
            if key == {
              case "wallpaper";    d.wallpaper = cast(s32) clamp(number(), 0, WALLPAPERS.count - 1);
              case "scanlines";    d.scanlines = number() != 0;
              case "band";         d.band = number() != 0;
              case "auto_arrange"; d.auto_arrange = number() != 0;
              case "saver";        d.saver = cast(s32) clamp(number(), 0, 3);
              case "saver_minutes"; d.saver_minutes = cast(s32) clamp(number(), 1, 60);
              case "sounds";       d.sounds = number() != 0;
              case "start_sound";  d.start_sound = number() != 0;
              case "clock_24h";    d.clock_24h = number() != 0;
              case "show_clock";   d.show_clock = number() != 0;
              case "skip_boot";    d.skip_boot = number() != 0;
              case "double_click"; v, _ := string_to_float(value); d.double_click = clamp(v, 0.2, 0.9);
              case "mines_best";
                for part, i: split(value, ",",, allocator = temp)  if i < 3 { v, _ := string_to_int(part); d.mines_best[i] = cast(s32) max(v, 0); }
              case "icon";         read_icon_record(value);
              case "trash";        read_trash_record(value);
              case "window";       read_window_record(value);
              case "recent";       if files.recent.count < 10  array_add(*files.recent, copy_string(value));
              case "word_wrap";    files.note_no_wrap = number() == 0;
              case "music_view";   read_music_view(value);
              case "open";         array_add(*desk_system.reopen, copy_string(value));
            }
        }
        free(text);
    }
    place_new_items();
}

// icon=<kind>[:<name>]|<x>|<y>|<right>|<bottom>|<trashed>|<gone>|<trashed_at>
read_icon_record :: (value: string) {
    parts := split(value, "|",, allocator = temp);
    if parts.count < 8  return;
    key := parts[0];
    kind_name := key;
    name := "";
    colon := find_index_from_left(key, #char ":");
    if colon >= 0 { kind_name = slice(key, 0, colon); name = slice(key, colon + 1, key.count - colon - 1); }
    target: *Desk_Item;
    for files.items {
        if item_is_file(it) {
            if !(kind_name == "file" || kind_name == "note") || it.parent != 0 || it.trashed || !equal_nocase(it.name, name)  continue;
        } else if ITEM_KEYS[cast(s64) it.kind] != kind_name  continue;
        target = it;
        break;
    }
    if !target  return;
    flag :: (i: s64) -> bool #expand { v, _ := string_to_int(parts[i]); return v != 0; }
    x, _ := string_to_float(parts[1]);
    y, _ := string_to_float(parts[2]);
    target.place = .{x, y, flag(3), flag(4), true};
    if !item_is_file(target) { target.trashed = flag(5); target.gone = flag(6); }
    at, _ := string_to_int(parts[7]);
    if !item_is_file(target)  target.trashed_at = at;
    files.trash_counter = max(files.trash_counter, at);
}

// trash=<name in the Trash>|<the folder it came from>|<trashed_at>
read_trash_record :: (value: string) {
    parts := split(value, "|",, allocator = temp);
    if parts.count < 3  return;
    for files.items  if it.trashed && item_is_file(it) && equal_nocase(it.name, parts[0]) {
        free(it.origin);
        it.origin = copy_string(parts[1]);
        at, _ := string_to_int(parts[2]);
        it.trashed_at = at;
        files.trash_counter = max(files.trash_counter, at);
    }
}

// What's in the Desktop folder (all the way down) and the Trash: new
// things get items, things gone lose theirs (Refresh, and after each
// change made here).
scan_files :: () {
    if !files.folder.count  return;
    seen: [..] *Desk_Item;
    seen.allocator = temp;
    scan_folder :: (dir: string, parent: s64, trashed: bool, seen: *[..] *Desk_Item, depth: s64) {
        if depth > 16  return;
        Entry :: struct { name: string; dir: bool; };
        entries: [..] Entry;
        entries.allocator = temp;
        visit_files(dir, false, *entries, (info: *File_Visit_Info, entries: *[..] Entry) {
            array_add(entries, .{copy_string(info.short_name,, temp), info.is_directory});
        }, visit_files = true, visit_directories = true);
        for e: entries {
            if e.name == "." || e.name == ".."  continue;
            found: *Desk_Item;
            for files.items  if item_is_file(it) && it.parent == parent && it.trashed == trashed && equal_nocase(it.name, e.name)  found = it;
            if !found {
                found = new_item(kind_of_file(e.name, e.dir), e.name, parent);
                found.trashed = trashed;
            }
            array_add(seen, found);
            if e.dir && !trashed  scan_folder(path_combine(dir, e.name), found.uid, false, seen, depth + 1);
        }
    }
    scan_folder(desktop_dir(), 0, false, *seen, 0);
    scan_folder(trash_dir(), 0, true, *seen, 0);
    gone: [..] *Desk_Item;
    gone.allocator = temp;
    for files.items  if item_is_file(it) && !array_find(seen, it)  array_add(*gone, it);
    for gone  if array_find(files.items, it)  free_item(it);
}

files_refresh :: () {
    scan_files();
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
    print_to_builder(*b, "wallpaper=%\nscanlines=%\nband=%\nauto_arrange=%\nsaver=%\nsaver_minutes=%\nsounds=%\nclock_24h=%\nshow_clock=%\ndouble_click=%\n",
                     d.wallpaper, cast(s32) d.scanlines, cast(s32) d.band, cast(s32) d.auto_arrange, d.saver, d.saver_minutes,
                     cast(s32) d.sounds, cast(s32) d.clock_24h, cast(s32) d.show_clock, d.double_click);
    for files.items {
        if item_is_file(it) {
            if it.trashed  print_to_builder(*b, "trash=%|%|%\n", it.name, it.origin, it.trashed_at);
            if it.parent != 0 || it.trashed  continue;
        }
        key := ifx item_is_file(it) then tprint("file:%", it.name) else ITEM_KEYS[cast(s64) it.kind];
        print_to_builder(*b, "icon=%|%|%|%|%|%|%|%\n", key, it.place.x, it.place.y, cast(s32) it.place.right, cast(s32) it.place.bottom,
                         cast(s32) it.trashed, cast(s32) it.gone, it.trashed_at);
    }
    for files.recent  print_to_builder(*b, "recent=%\n", it);
    print_to_builder(*b, "mines_best=%,%,%\n", d.mines_best[0], d.mines_best[1], d.mines_best[2]);
    print_to_builder(*b, "word_wrap=%\n", cast(s32) !files.note_no_wrap);
    print_to_builder(*b, "skip_boot=%\n", cast(s32) d.skip_boot);
    print_to_builder(*b, "start_sound=%\n", cast(s32) d.start_sound);
    append(*b, music_view_line());
    window_memory_lines(*b);
    open_window_lines(*b);
    return builder_to_string(*b,, temp);
}

files_poll :: () {
    drop_poll();
    if files.ini_task && task_finished(files.ini_task) { free_settings_task(files.ini_task); files.ini_task = null; }
    if files.ini_dirty && !files.ini_task && files.folder.count && ui.time - files.ini_changed_at > 0.5 {
        files.ini_task = start_settings_task(path_combine(files.folder, "desktop.ini"), files_ini_text());
        files.ini_dirty = false;
    }
}

files_flush :: () {
    while files.ini_task && !task_finished(files.ini_task)  sleep_milliseconds(2);
    if files.ini_dirty && files.folder.count  write_entire_file(path_combine(files.folder, "desktop.ini"), files_ini_text());
    files.ini_dirty = false;
}

// Start > Documents: a note opened goes to the top of the list.
note_opened :: (it: *Desk_Item) {
    if !item_alive(it)  return;
    path := relative_path(it.uid);
    for < i: 0..files.recent.count - 1  if files.recent[i] == path { free(files.recent[i]); array_ordered_remove_by_index(*files.recent, i); }
    array_insert_at(*files.recent, copy_string(path), 0);
    while files.recent.count > 10 { free(files.recent[files.recent.count - 1]); files.recent.count -= 1; }
    files_changed();
}

// The item at a path from the desktop ("a/memo.txt"), or null.
item_at :: (path: string) -> *Desk_Item {
    slash := find_index_from_right(path, #char "/");
    parent := ifx slash >= 0 then folder_at(slice(path, 0, slash)) else 0;
    if slash >= 0 && !parent  return null;
    name := ifx slash >= 0 then slice(path, slash + 1, path.count - slash - 1) else path;
    for files.items  if item_alive(it) && item_is_file(it) && it.parent == parent && equal_nocase(it.name, name)  return it;
    return null;
}

// --- Notes ---

note_read :: (it: *Desk_Item) -> string {
    if !files.folder.count  return it.memory;
    text, ok := read_entire_file(item_path(it), log_errors = false);
    if !ok  return "";
    return text;
}

// A name not yet used in a folder (or the Trash): "New Folder", "New Folder (2)",
// "Copy of memo.txt"... The extension stays at the end.
unique_name :: (parent: s64, wanted: string, trashed := false, except: *Desk_Item = null) -> string {
    dot := find_index_from_right(wanted, #char ".");
    stem := ifx dot > 0 then slice(wanted, 0, dot) else wanted;
    ext := ifx dot > 0 then slice(wanted, dot, wanted.count - dot) else "";
    dir := ifx trashed then trash_dir() else folder_path(parent);
    n := 1;
    while true {
        name := ifx n == 1 then copy_string(wanted,, temp) else tprint("% (%)%", stem, n, ext);   // (a copy: callers free the name it came from)
        clash := false;
        for files.items  if it != except && item_is_file(it) && it.trashed == trashed && (trashed || it.parent == parent) && equal_nocase(it.name, name)  clash = true;
        if files.folder.count && !clash && os_path_kind(path_combine(dir, name)) != .NONE && !(except && equal_nocase(except.name, name))  clash = true;
        if !clash  return name;
        n += 1;
    }
    return wanted;
}

unique_note_name :: (dir: string, wanted: string, except: *Desk_Item = null) -> string {
    return unique_name(0, wanted, dir == "trash", except);
}

// A new, empty note or folder in a folder; on the desktop, at a point
// (the nearest free cell).
create_item :: (kind: Item_Kind, parent: s64, x: float, y: float) -> *Desk_Item {
    name := unique_name(parent, ifx kind == .FOLDER then "New Folder" else "New Text Document.txt");
    if files.folder.count {
        path := path_combine(folder_path(parent), name);
        if kind == .FOLDER { if !os_make_directory(path)  return null; }
        else if !write_entire_file(path, "")  return null;
    }
    it := new_item(kind, name, parent);
    if parent == 0 {
        col, row := nearest_free_cell(x, y);
        place_at_cell(it, col, row);
        if files.display.auto_arrange  arrange_icons(by_type = false, keep_order = true);
    }
    undo_push(.NEW, it.uid);
    files_changed();
    return it;
}

create_note :: (x: float, y: float) -> *Desk_Item { return create_item(.NOTE, 0, x, y); }

// Renames a file or folder. Returns an error to show, or "".
rename_item :: (item: *Desk_Item, wanted: string, record := true) -> string {
    name := trim(wanted);
    if !name.count  return "You must type a file name.";
    for c: cast([] u8) name  if c < 32 || array_find(cast([] u8) "\\/:*?\"<>|", c)
        return "A file name can't contain any of the following characters:\n\\ / : * ? \" < > |";
    if item.kind == .NOTE && !ends_with_nocase(name, ".txt")  name = tprint("%.txt", name);
    if name == item.name  return "";
    for other: files.items  if other != item && item_is_file(other) && item_alive(other) && other.parent == item.parent && equal_nocase(other.name, name)
        return tprint("There is already a file named \"%\" here. Choose another name.", name);
    flush_item_windows(item.uid);
    if files.folder.count && !equal_nocase(name, item.name) && os_path_kind(path_combine(folder_path(item.parent), name)) != .NONE
        return tprint("There is already a file named \"%\" in this folder. Choose another name.", name);
    if files.folder.count && !file_move(item_path(item), path_combine(folder_path(item.parent), name))
        return tprint("Couldn't rename \"%\". It may be open in another program.", item.name);
    if record  undo_push(.RENAME, item.uid, item.name);
    free(item.name);
    item.name = copy_string(name);
    files_changed();
    return "";
}

rename_note :: (note: *Desk_Item, wanted: string) -> string { return rename_item(note, wanted); }

// --- Moving and copying ---

// Moves files and folders into a folder (0: the desktop; there at a point).
// Returns how many moved; the rest (a folder into itself, the built-in
// icons into a folder) stay.
move_items :: (uids: [] s64, target: s64, x := -1.0, y := -1.0, record := true) -> s64 {
    moved := 0;
    op: Undo;
    op.kind = .MOVE;
    for uid: uids {
        it := find_item(uid);
        if !it || !item_alive(it)  continue;
        if it.parent == target  continue;
        if !item_is_file(it) && target != 0  continue;   // the built-in icons stay on the desktop
        if target != 0 && inside(target, it.uid)  continue;   // not into itself
        flush_item_windows(it.uid);
        name := unique_name(target, it.name);
        if files.folder.count && !file_move(item_path(it), path_combine(folder_path(target), name))  continue;
        array_add(*op.uids, uid);
        array_add(*op.parents, it.parent);
        array_add(*op.places, it.place);
        free(it.name);
        it.name = copy_string(name);
        it.parent = target;
        it.selected = false;
        if target == 0 {
            col, row := nearest_free_cell(ifx x >= 0 then x else desk_area().x + desk_area().w / 2, ifx y >= 0 then y else desk_area().y + 40, except = it);
            place_at_cell(it, col, row);
        }
        moved += 1;
    }
    if record && op.uids.count  undo_add(op);
    if files.display.auto_arrange  arrange_icons(by_type = false, keep_order = true);
    files_changed();
    return moved;
}

// Copies files and folders into a folder: "Copy of ..." beside the original.
copy_items :: (uids: [] s64, target: s64, x := -1.0, y := -1.0) -> s64 {
    op: Undo;
    op.kind = .COPY;
    for uid: uids {
        it := find_item(uid);
        if !it || !item_alive(it) || !item_is_file(it)  continue;
        if it.kind == .FOLDER && inside(target, it.uid)  continue;
        flush_item_windows(it.uid);
        name := unique_name(target, ifx it.parent == target then tprint("Copy of %", it.name) else it.name);
        if files.folder.count && !copy_on_disk(item_path(it), path_combine(folder_path(target), name), it.kind == .FOLDER)  continue;
        copy := new_item(it.kind, name, target);
        if it.kind == .NOTE && !files.folder.count  copy.memory = copy_string(it.memory);
        if it.kind == .FOLDER && files.folder.count  scan_files();   // what was inside
        if target == 0 {
            col, row := nearest_free_cell(ifx x >= 0 then x else desk_area().x + desk_area().w / 2, ifx y >= 0 then y else desk_area().y + 40);
            place_at_cell(copy, col, row);
        }
        array_add(*op.uids, copy.uid);
    }
    n := op.uids.count;
    if n  undo_add(op);
    files_changed();
    return n;
}

copy_on_disk :: (from: string, to: string, is_dir: bool) -> bool {
    if !is_dir {
        data, ok := read_entire_file(from, log_errors = false);
        if !ok  return false;
        defer free(data);
        return write_entire_file(to, data);
    }
    if !os_make_directory(to)  return false;
    Entry :: struct { name: string; dir: bool; };
    entries: [..] Entry;
    entries.allocator = temp;
    visit_files(from, false, *entries, (info: *File_Visit_Info, entries: *[..] Entry) {
        array_add(entries, .{copy_string(info.short_name,, temp), info.is_directory});
    }, visit_files = true, visit_directories = true);
    for entries  if it.name != "." && it.name != ".."  copy_on_disk(path_combine(from, it.name), path_combine(to, it.name), it.dir);
    return true;
}

// --- The Trash ---

// Deletes the desktop's selected icons (to the Trash).
trash_selected :: () -> s64 {
    uids: [..] s64;
    uids.allocator = temp;
    for files.items  if it.selected && item_on_desk(it) && item_deletable(it)  array_add(*uids, it.uid);
    return trash_items(uids);
}

trash_items :: (uids: [] s64) -> s64 {
    files.trash_counter += 1;
    op: Undo;
    op.kind = .DELETE;
    for uid: uids {
        it := find_item(uid);
        if !it || !item_alive(it) || !item_deletable(it)  continue;
        if trash_item(it, files.trash_counter)  array_add(*op.uids, uid);
    }
    n := op.uids.count;
    if n  undo_add(op);
    if files.display.auto_arrange  arrange_icons(by_type = false, keep_order = true);
    files_changed();
    return n;
}

trash_item :: (it: *Desk_Item, stamp: s64) -> bool {
    it.selected = false;
    if item_is_file(it) {
        // An open Notepad stays open: saving then writes into the Trash.
        flush_item_windows(it.uid);
        origin := relative_path(it.parent);
        if files.folder.count {
            name := unique_name(0, it.name, trashed = true);
            if !file_move(item_path(it), path_combine(trash_dir(), name))  return false;
            free(it.name);
            it.name = copy_string(name);
        }
        // What was inside a folder is in the Trash with it, not loose.
        inner: [..] *Desk_Item;
        inner.allocator = temp;
        for other: files.items  if other != it && inside(other.uid, it.uid)  array_add(*inner, other);
        for inner  if array_find(files.items, it) { close_item_windows(it.uid); array_unordered_remove_by_value(*files.items, it); }
        free(it.origin);
        it.origin = copy_string(origin);
        it.parent = 0;
    }
    it.trashed = true;
    it.trashed_at = stamp;
    return true;
}

restore_item :: (it: *Desk_Item) {
    if !it.trashed  return;
    parent := 0;
    if item_is_file(it) {
        parent = folder_at(it.origin);   // where it came from (the desktop if that's gone)
        if files.folder.count {
            flush_item_windows(it.uid);
            name := unique_name(parent, it.name);
            if !file_move(item_path(it), path_combine(folder_path(parent), name))  return;
            free(it.name);
            it.name = copy_string(name);
        }
        it.parent = parent;
    }
    it.trashed = false;
    it.trashed_at = 0;
    if it.kind == .FOLDER && files.folder.count  scan_files();   // what was inside
    if parent == 0 {
        // Back where it was, unless something's there now.
        cx, top := icon_position(it);
        col, row := nearest_free_cell(cx, top + 30 * ui_scale(), except = it);
        place_at_cell(it, col, row);
        if files.display.auto_arrange  arrange_icons(by_type = false, keep_order = true);
    }
    files_changed();
}

delete_for_good :: (it: *Desk_Item) {
    if item_is_file(it) {
        if files.folder.count {
            path := item_path(it);
            if it.kind == .FOLDER  delete_directory(path);
            else file_delete(path);
        }
        free_item(it);
    } else {
        it.trashed = false;
        it.gone = true;
    }
    files_changed();
}

empty_trash :: () {
    if trash_count()  play_system_sound(.EMPTY_TRASH);
    victims: [..] *Desk_Item;
    victims.allocator = temp;
    for files.items  if it.trashed  array_add(*victims, it);
    for victims  if array_find(files.items, it)  delete_for_good(it);
}

restore_default_icons :: () {
    for files.items  if !item_is_file(it) && (it.gone || it.trashed) { it.gone = false; it.trashed = false; it.place.set = false; }
    place_new_items();
    files_changed();
}

// --- Undo (Edit > Undo, Ctrl+Z on the desktop and in folders) ---

undo_push :: (kind: Undo_Kind, uid: s64, old_name := "") {
    op: Undo;
    op.kind = kind;
    array_add(*op.uids, uid);
    if old_name.count  array_add(*op.names, copy_string(old_name));
    undo_add(op);
}

undo_add :: (op: Undo) {
    array_add(*files.undo, op);
    if files.undo.count > 20 {
        undo_free(*files.undo[0]);
        array_ordered_remove_by_index(*files.undo, 0);
    }
}

undo_free :: (op: *Undo) {
    for op.names  free(it);
    array_free(op.uids);
    array_free(op.names);
    array_free(op.parents);
    array_free(op.places);
}

// "Undo Delete", "Undo Rename"... ("" when there's nothing to undo).
undo_label :: () -> string {
    if !files.undo.count  return "";
    names :: string.["Undo Delete", "Undo Rename", "Undo Move", "Undo Copy", "Undo New"];
    return names[cast(s64) files.undo[files.undo.count - 1].kind];
}

undo_last :: () {
    if !files.undo.count  return;
    op := files.undo[files.undo.count - 1];
    files.undo.count -= 1;
    defer undo_free(*op);
    if op.kind == {
      case .DELETE;
        for op.uids { item := find_item(it); if item  restore_item(item); }
      case .RENAME;
        it := find_item(op.uids[0]);
        if it && op.names.count  rename_item(it, op.names[0], record = false);
      case .MOVE;
        for uid, i: op.uids {
            it := find_item(uid);
            if !it  continue;
            move_items(.[uid], op.parents[i], record = false);
            if op.parents[i] == 0  it.place = op.places[i];
        }
      case .COPY; #through;
      case .NEW;
        // What was made goes (to the Trash, as Windows does).
        files.trash_counter += 1;
        for op.uids { item := find_item(it); if item && item_alive(item)  trash_item(item, files.trash_counter); }
    }
    files_changed();
}

can_undo_delete :: () -> bool { return files.undo.count > 0; }
undo_delete :: () { undo_last(); }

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

// The cell nearest to an icon's position (the inverse of cell_position).
cell_of :: (cx: float, top: float) -> s64, s64 {
    S := ui_scale();
    a := desk_area();
    cols, rows := grid_size();
    col := clamp(cast(s64) floor(((cx - a.x) / S - 8 - GRID_X / 2) / GRID_X + 0.5), 0, cols - 1);
    row := clamp(cast(s64) floor(((top - a.y) / S - 8) / GRID_Y + 0.5), 0, rows - 1);
    return col, row;
}

// Free: no icon near it (icons kept at their distance from the right or
// bottom edge can sit between the cells, so this goes by distance). Icons
// in `ignore` (dropped ones not placed yet) don't count.
cell_free :: (col: s64, row: s64, except: *Desk_Item = null, ignore: [] *Desk_Item = .[]) -> bool {
    S := ui_scale();
    x, y := cell_position(col, row);
    for files.items {
        if it == except || !item_on_desk(it) || !it.place.set  continue;
        if array_find(ignore, it)  continue;
        cx, top := icon_position(it);
        if abs(cx - x) < GRID_X * S * 0.75 && abs(top - y) < GRID_Y * S * 0.75  return false;
    }
    return true;
}

// The free cell nearest to a point (or the first free one, column by column).
nearest_free_cell :: (x: float, y: float, except: *Desk_Item = null, ignore: [] *Desk_Item = .[]) -> s64, s64 {
    S := ui_scale();
    cols, rows := grid_size();
    best_c, best_r := -1, -1;
    best_d := FLOAT32_MAX;
    for c: 0..cols - 1  for r: 0..rows - 1 {
        if !cell_free(c, r, except, ignore)  continue;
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
        col, row := first_free_cell(from_right = item_is_file(it));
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
