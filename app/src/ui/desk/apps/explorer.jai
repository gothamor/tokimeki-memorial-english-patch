// Exploring: a folder window, as Windows 95's. It shows a folder of the
// desktop (or the desktop itself), My Computer, the game's disc in the
// CD-ROM (read-only: the files really on it), or the memory cards in
// save-data. Large Icons, List or Details; Back and Up; an address bar; a
// toolbar (Cut, Copy, Paste, Undo, Delete, Properties); the items opened,
// renamed in place, dragged between windows and the desktop (Ctrl copies),
// cut, copied and pasted.

Explore_Loc :: enum u8 { FOLDER; COMPUTER; DISC; SAVES; }

Explore_Place :: struct {
    loc:  Explore_Loc;
    uid:  s64;      // FOLDER: the folder (0: the desktop)
    path: string;   // heap: DISC: the folder on the disc ("" the root, "CDROM/EXEDIR")
}

Explore_View :: enum u8 { ICONS; LIST; DETAILS; }

Entry_Open :: enum u8 { ITEM; FOLDER; COMPUTER; DISC; SAVES; DISC_FILE; SAVE_FILE; CONTROL; TRASH; NO_DISC; }

Explore_Entry :: struct {
    label:    string;
    icon:     Icon_Kind;
    type:     string;
    size:     s64 = -1;     // -1: none shown
    time:     Apollo_Time;
    has_time: bool;
    uid:      s64;          // a desktop item (FOLDER places)
    open:     Entry_Open;
    path:     string;       // the disc's or save-data's
    lba:      s64;          // the disc's
}

// A folder window: where it is, where it's been.
explore_place :: (w: *Desk_Win) -> Explore_Place { return .{w.loc, w.loc_uid, w.loc_path}; }

explore_title :: (w: *Desk_Win) -> string {
    if w.loc == {
      case .COMPUTER; return "My Computer";
      case .DISC;
        if !w.loc_path.count  return tprint("% (D:)", disc_volume_label());
        return path_filename(w.loc_path);
      case .SAVES;    return "save-data";
    }
    if w.loc_uid == 0  return "Desktop";
    f := find_item(w.loc_uid);
    return ifx f then f.name else "Desktop";
}

// The address bar's text.
explore_address :: (w: *Desk_Win) -> string {
    if w.loc == {
      case .COMPUTER; return "My Computer";
      case .DISC;     return tprint("D:\\%", replace(w.loc_path, "/", "\\",, temp));
      case .SAVES;    return "My Computer\\save-data";
    }
    rel := relative_path(w.loc_uid);
    return ifx rel.count then tprint("Desktop\\%", replace(rel, "/", "\\",, temp)) else "Desktop";
}

// Opens a folder window at a place (or brings forward one already there).
open_explorer :: (loc: Explore_Loc, uid := 0, path := "", from := Rect.{}) -> *Desk_Win {
    for desk.wins  if it.kind == .EXPLORER && !it.closed && it.loc == loc && it.loc_uid == uid && it.loc_path == path {
        if it.minimized  desk_restore(it);
        else { desk_raise(it); desk.focus = it.id; }
        return it;
    }
    w := desk_new_window(.EXPLORER);
    w.loc = loc;
    w.loc_uid = uid;
    w.loc_path = copy_string(path);
    w.view = explore_default_view;
    w.home = desk_app_rect(w);
    desk_zoom(w, from, w.home, true);
    if loc == .DISC  disc_listing_load();
    return w;
}

explore_default_view: Explore_View = .ICONS;

// Goes somewhere in this window (Back remembers where it was).
explore_go :: (w: *Desk_Win, loc: Explore_Loc, uid := 0, path := "", back := false) {
    if !back  array_add(*w.history, .{w.loc, w.loc_uid, copy_string(w.loc_path)});
    free(w.loc_path);
    w.loc = loc;
    w.loc_uid = uid;
    w.loc_path = copy_string(path);
    array_reset_keeping_memory(*w.sel);
    w.scroll = 0;
    if loc == .DISC  disc_listing_load();
    files_changed();   // (where it is comes back next time)
}

explore_back :: (w: *Desk_Win) {
    if !w.history.count  return;
    p := pop(*w.history);
    explore_go(w, p.loc, p.uid, p.path, back = true);
    free(p.path);
}

explore_up :: (w: *Desk_Win) {
    if w.loc == {
      case .FOLDER;
        if w.loc_uid == 0 { explore_go(w, .COMPUTER); return; }
        f := find_item(w.loc_uid);
        explore_go(w, .FOLDER, ifx f then f.parent else 0);
      case .DISC;
        if !w.loc_path.count { explore_go(w, .COMPUTER); return; }
        slash := find_index_from_right(w.loc_path, #char "/");
        explore_go(w, .DISC, 0, ifx slash > 0 then slice(w.loc_path, 0, slash) else "");
      case .SAVES; explore_go(w, .COMPUTER);
    }
}

explore_can_up :: (w: *Desk_Win) -> bool { return w.loc != .COMPUTER; }

// --- What's in it ---

explore_entries :: (w: *Desk_Win) -> [..] Explore_Entry {
    list: [..] Explore_Entry;
    list.allocator = temp;
    if w.loc == {
      case .FOLDER;
        // A folder in the desktop folder (or the desktop): its items, folders first.
        f := find_item(w.loc_uid);
        if w.loc_uid && (!f || !item_alive(f)) { desk_close(w); return list; }   // the folder's gone (as Windows closes its window)
        for folder_children(w.loc_uid) {
            e: Explore_Entry;
            e.label = item_label(it);
            e.icon = item_icon(it);
            e.type = item_type_name(it);
            e.uid = it.uid;
            if it.kind != .FOLDER && item_is_file(it) {
                item_stat(it);
                if it.stat_ok { e.size = it.size; e.time = it.mtime; e.has_time = files.folder.count > 0; }
            }
            array_add(*list, e);
        }
        quick_sort(list, (a: Explore_Entry, b: Explore_Entry) -> s64 {
            fa := ifx a.icon == .FOLDER then 0 else 1;
            fb := ifx b.icon == .FOLDER then 0 else 1;
            if fa != fb  return fa - fb;
            return compare_nocase(a.label, b.label);
        });
      case .COMPUTER;
        array_add(*list, .{label = "Desktop", icon = .FOLDER, type = "System Folder", open = .FOLDER});
        if nat.has_check  array_add(*list, .{label = tprint("% (D:)", disc_volume_label()), icon = .CDROM, type = "CD-ROM Disc", open = .DISC});
        else array_add(*list, .{label = "CD-ROM (D:)", icon = .CDROM, type = "CD-ROM Drive", open = .NO_DISC});
        array_add(*list, .{label = "save-data", icon = .FOLDER_TEAL, type = "Memory Cards", open = .SAVES});
        array_add(*list, .{label = "Control Panel", icon = .CONTROL, type = "System Folder", open = .CONTROL});
        array_add(*list, .{label = "Trash", icon = ifx trash_count() then Icon_Kind.TRASH_FULL else .TRASH, type = "Trash", open = .TRASH});
      case .DISC;
        if !disc_listing.ok  return list;
        prefix := ifx w.loc_path.count then tprint("%/", w.loc_path) else "";
        for disc_listing.entries {
            if !begins_with(it.path, prefix)  continue;
            rest := slice(it.path, prefix.count, it.path.count - prefix.count);
            if !rest.count || find_index_from_left(rest, #char "/") >= 0  continue;
            e: Explore_Entry;
            e.label = rest;
            e.path = it.path;
            e.lba = it.lba;
            if it.is_dir { e.icon = .FOLDER; e.type = "File Folder"; e.open = .FOLDER; }
            else {
                e.icon = disc_file_icon(rest);
                e.type = disc_file_type(rest);
                e.size = it.size;
                e.open = .DISC_FILE;
            }
            array_add(*list, e);
        }
        quick_sort(list, (a: Explore_Entry, b: Explore_Entry) -> s64 {
            fa := ifx a.icon == .FOLDER then 0 else 1;
            fb := ifx b.icon == .FOLDER then 0 else 1;
            if fa != fb  return fa - fb;
            return compare_nocase(a.label, b.label);
        });
      case .SAVES;
        for card_files() {
            e: Explore_Entry;
            e.label = path_filename(it.path);
            e.icon = .CARD;
            e.type = "Memory Card";
            e.path = it.path;
            e.open = .SAVE_FILE;
            e.size = it.size;
            e.time = it.time;
            e.has_time = true;
            array_add(*list, e);
        }
    }
    return list;
}

disc_file_icon :: (name: string) -> Icon_Kind {
    if ends_with_nocase(name, ".XA") || ends_with_nocase(name, ".STR") || ends_with_nocase(name, ".VB")  return .MUSIC;
    if ends_with_nocase(name, ".CNF") || ends_with_nocase(name, ".TXT")  return .TEXT;
    if ends_with_nocase(name, ".EXE") || ends_with_nocase(name, ".EXN") || begins_with(name, "SLPM")  return .APP;
    if ends_with_nocase(name, ".TIM") || ends_with_nocase(name, ".NBN")  return .IMAGE;
    return .FILE;
}

disc_file_type :: (name: string) -> string {
    dot := find_index_from_right(name, #char ".");
    if begins_with(name, "SLPM")  return "PlayStation Program";
    if dot < 0  return "File";
    ext := slice(name, dot + 1, name.count - dot - 1);
    if ext == {
      case "EXN"; return "Game Module";
      case "CNF"; return "System Settings";
      case "STR"; return "Movie";
      case "XA";  return "CD Audio (XA)";
      case "BIN"; return "Game Data";
      case "NBN"; return "Graphics";
    }
    return tprint("% File", ext);
}

// The memory cards in save-data (looked at again every two seconds).
Card_Entry :: struct { path: string; size: s64; time: Apollo_Time; }
cards_seen: struct { list: [..] Card_Entry; at: float = -100; dir: string; };

card_files :: () -> [] Card_Entry {
    if ui.time - cards_seen.at < 2 && cards_seen.dir == nat.saves_dir  return cards_seen.list;
    cards_seen.at = ui.time;
    free(cards_seen.dir);
    cards_seen.dir = copy_string(nat.saves_dir);
    for cards_seen.list  free(it.path);
    array_reset_keeping_memory(*cards_seen.list);
    if !nat.saves_dir.count || os_path_kind(nat.saves_dir) != .DIRECTORY  return cards_seen.list;
    names: [..] string;
    names.allocator = temp;
    visit_files(nat.saves_dir, false, *names, (info: *File_Visit_Info, names: *[..] string) {
        if ends_with_nocase(info.short_name, ".mcd") || ends_with_nocase(info.short_name, ".mcr") || ends_with_nocase(info.short_name, ".gme")
            array_add(names, copy_string(info.full_name,, temp));
    });
    quick_sort(names, (a: string, b: string) -> s64 { return compare_nocase(a, b); });
    for names {
        e: Card_Entry;
        e.path = copy_string(it);
        modtime, size, ok := file_modtime_and_size(it);
        if ok { e.size = size; e.time = modtime; }
        array_add(*cards_seen.list, e);
    }
    return cards_seen.list;
}

// A file's size and time, looked at again every two seconds.
item_stat :: (it: *Desk_Item) {
    if ui.time - it.stat_at < 2 && it.stat_at > 0  return;
    it.stat_at = ui.time;
    if !files.folder.count { it.size = it.memory.count; it.stat_ok = true; return; }
    modtime, size, ok := file_modtime_and_size(item_path(it));
    it.stat_ok = ok;
    if ok { it.size = size; it.mtime = modtime; }
}

// --- The disc's files (read once, on a worker) ---

disc_listing: struct {
    ok:       bool;
    loading:  bool;
    error:    string;          // heap
    disc:     string;          // heap: the disc they're from
    label:    string;          // heap: its volume name
    entries:  [..] Iso_Entry;  // paths on the heap
    task:     *Disc_List_Task;
}

Disc_List_Task :: struct {
    #as using task: Task;
    disc_path: string;   // heap
    bundle:    *Bundle;
    entries:   [..] Iso_Entry;
    label:     string;   // heap
    error:     string;   // heap
}

disc_volume_label :: () -> string {
    if disc_listing.label.count  return disc_listing.label;
    return "TOKIMEKI";
}

disc_listing_load :: () {
    if !nat.has_check || disc_listing.task  return;
    if disc_listing.ok && disc_listing.disc == nat.disc_path  return;
    t := New(Disc_List_Task);
    t.disc_path = copy_string(nat.disc_path);
    t.bundle = *app.bundle;
    work :: (task: *Task) {
        t := cast(*Disc_List_Task) task;
        check := check_disc(t.disc_path, t.bundle);   // in temporary storage: nothing to free
        vd, ok, error := vdisc_open(*check, t.bundle);
        if !ok { t.error = copy_string(error); return; }
        defer vdisc_close(*vd);
        entries, problem := iso_list(*vd);
        defer { for entries  free(it.path); array_free(entries); }
        if problem.count { t.error = copy_string(problem); return; }
        for entries {
            e := it;
            e.path = copy_string(it.path);
            array_add(*t.entries, e);
        }
        // The volume's name (the primary volume descriptor, at byte 40).
        pvd: [2048] u8;
        if !vdisc_read_user(*vd, 16, pvd.data) {
            label := trim(string.{32, pvd.data + 40});
            t.label = copy_string(label);
        }
        reset_temporary_storage();
    }
    task_start(t, work);
    disc_listing.task = t;
    disc_listing.loading = true;
}

disc_listing_poll :: () {
    t := disc_listing.task;
    if !t || !task_finished(t)  return;
    disc_listing.task = null;
    disc_listing.loading = false;
    for disc_listing.entries  free(it.path);
    array_free(disc_listing.entries);
    free(disc_listing.error);
    free(disc_listing.disc);
    free(disc_listing.label);
    disc_listing.entries = t.entries;
    disc_listing.error = t.error;
    disc_listing.label = t.label;
    disc_listing.disc = t.disc_path;
    disc_listing.ok = !t.error.count;
    free(t);
}

// --- Opening ---

explore_open :: (w: *Desk_Win, e: Explore_Entry, from: Rect) {
    if e.open == {
      case .ITEM;
        it := find_item(e.uid);
        if !it  return;
        if it.kind == .FOLDER  explore_go(w, .FOLDER, it.uid);
        else open_item(it, from);
      case .FOLDER;
        if w.loc == .DISC  explore_go(w, .DISC, 0, e.path);
        else explore_go(w, .FOLDER, 0);
      case .COMPUTER; explore_go(w, .COMPUTER);
      case .DISC;     explore_go(w, .DISC, 0, "");
      case .NO_DISC;  desk_message(.ERROR, "D:\\", "D:\\ is not accessible.\n\nThe device is not ready. Choose a disc: right-click the CD-ROM and choose Choose Another Disc.");
      case .SAVES;    explore_go(w, .SAVES);
      case .CONTROL;  desk_do(.CONTROL_PANEL, from = from);
      case .TRASH;    for files.items  if it.kind == .TRASH { open_item(it, from); break; }
      case .DISC_FILE;
        if ends_with_nocase(e.label, ".BS") || ends_with_nocase(e.label, ".TIM") { open_image_viewer_on(e.path, nat.disc_path, from); return; }
        desk_message(.INFO, e.label, tprint("%\n\n% bytes, at sector % of the disc.\nThis file is part of the game's disc; it can only be read.", e.type, e.size, e.lba));
      case .SAVE_FILE;
        open_save_viewer_on(e.path, from);
    }
}

// A card file in the Save Viewer: the game's card 1 or 2 as itself, any other as a file.
open_save_viewer_on :: (path: string, from := Rect.{}) {
    same :: (a: string, b: string) -> bool {
        if a.count != b.count  return false;
        for i: 0..a.count - 1 {
            x, y := to_lower(a[i]), to_lower(b[i]);
            if x == #char "\\"  x = #char "/";
            if y == #char "\\"  y = #char "/";
            if x != y  return false;
        }
        return true;
    }
    for slot: 1..2 {
        if nat.saves_dir.count && same(path, saves_card_path(cast(s32) slot)) {
            open_save_viewer(slot = cast(s32) slot, from = from);
            return;
        }
    }
    open_save_viewer(path, from = from);
}

// A memory card's saves (its Properties). The Save Viewer shows more.
open_card_properties :: (path: string, from: Rect) {
    data, ok := read_entire_file(path, log_errors = false);
    names: [..] string;
    if ok {
        image := card_image_from_file(cast([] u8) data);   // a .gme has a header first
        names = card_file_names(image);
        free(image.data);
    }
    defer { for names  free(it); array_free(names); }
    text := tprint("%\n\n", path_filename(path));
    if !ok                text = tprint("%Can't read this card.", text);
    else if !names.count  text = tprint("%No saves on this card.", text);
    else {
        text = tprint("%% save%:\n", text, names.count, ifx names.count == 1 then "" else "s");
        for names  text = tprint("%- %\n", text, it);
    }
    free(data);
    desk_message(.INFO, "Memory Card", text);
}

// --- Drawing and the mouse ---

draw_explorer :: (w: *Desk_Win, window_body: Rect, active: bool) {
    S := ui_scale();
    body := window_body;
    line := max(1.0, floor(S));
    disc_listing_poll();
    entries := explore_entries(w);
    salt := hash_id(tprint("ex%", w.id));
    is_folder := w.loc == .FOLDER;

    // The toolbar: Back, Up, Cut, Copy, Paste, Undo, Delete, Properties, the views.
    bar := Rect.{body.x, body.y, body.w, 32 * S};
    draw_rect(bar, Desk.face);
    draw_etched(bar.x, bar.x + bar.w, bar.y + bar.h - 2 * line);
    bx := bar.x + 4 * S;
    tool :: (label: string, icon: Icon_Kind, enabled: bool) -> bool #expand {
        tw := toolbar_button_width(label);
        clicked := toolbar_button(.{`bx, `bar.y + 3 * `S, tw, `bar.h - 8 * `S}, label, icon, enabled, hash_id(label, `salt));
        `bx += tw + 2 * `S;
        return clicked;
    }
    sel := explore_selection(w);
    any_file, any_deletable := false, false;
    for sel { item := find_item(it); if item && item_is_file(item)  any_file = true; if item && item_deletable(item)  any_deletable = true; }
    if tool("Back", .BACK, w.history.count > 0)  explore_back(w);
    if tool("Up", .UP, explore_can_up(w))  explore_up(w);
    bx += 6 * S;
    if bx < bar.x + bar.w - 200 * S {
        if tool("Cut", .CUT, is_folder && any_file)   desk_do(.EX_CUT, w.id);
        if tool("Copy", .COPY, is_folder && any_file)  desk_do(.EX_COPY, w.id);
        if tool("Paste", .PASTE, is_folder && can_paste())  desk_do(.EX_PASTE, w.id);
        if tool("Delete", .DELETE, is_folder && any_deletable)  desk_do(.EX_DELETE, w.id);
    }
    // The views, at the right.
    vx := bar.x + bar.w - 3 * 30 * S - 4 * S;
    for v: 0..2 {
        r := Rect.{vx + v * 30 * S, bar.y + 4 * S, 28 * S, bar.h - 10 * S};
        clicked, a := interact(hash_id(tprint("view%", v), salt), r, focusable = false);
        on := cast(s64) w.view == v;
        if on || a.press.value > 0.5  draw_bevel(r, sunken = true, face = ifx on then rgb(0xF4F7FA) else Desk.face);
        else if a.hover.value > 0.3  draw_bevel(r);
        cx, cy := rect_center(r);
        g := 4 * S;
        if v == 0 { for k: 0..3  draw_rect(.{cx - g * 1.5 + (k % 2) * g * 1.6, cy - g * 1.5 + (k / 2) * g * 1.6, g * 1.2, g * 1.2}, Desk.aqua_dark); }
        else for k: 0..2 {
            draw_rect(.{cx - g * 1.8, cy - g * 1.4 + k * g * 1.2, g * 0.7, g * 0.7}, Desk.aqua_dark);
            draw_rect(.{cx - g * 0.8, cy - g * 1.25 + k * g * 1.2, g * (ifx v == 2 then 2.8 else 1.6), g * 0.4}, Desk.ink);
        }
        if clicked { w.view = cast(Explore_View) v; explore_default_view = w.view; }
    }
    body.y += bar.h;
    body.h -= bar.h;

    // The address bar.
    addr_h := 26 * S;
    addr := Rect.{body.x + 4 * S, body.y + 3 * S, body.w - 8 * S, addr_h - 6 * S};
    label_style := Text_Style.{font = .BOLD, size = 12 * S, color = Desk.ink_soft};
    lw := draw_text("Address", addr.x, addr.y + (addr.h - text_line_height(label_style)) / 2, label_style) + 6 * S;
    field := Rect.{addr.x + lw, addr.y, addr.w - lw, addr.h};
    draw_field(field, rgb(0xFFFFFF));
    draw_icon_glyph(explore_icon(w), field.x + 12 * S, field.y + (field.h - 15 * S) / 2, 15 * S);
    text_style := Text_Style.{font = .BOLD, size = 12.5 * S, color = Desk.ink};
    draw_text(ellipsize_middle(explore_address(w), field.w - 34 * S, text_style), field.x + 24 * S, field.y + (field.h - text_line_height(text_style)) / 2, text_style);
    body.y += addr_h;
    body.h -= addr_h;

    // The view.
    view := inset(body, 2 * line);
    draw_field(body, rgb(0xFFFFFF));
    if w.loc == .DISC && !disc_listing.ok {
        msg := ifx disc_listing.loading then "Reading the disc..." else ifx disc_listing.error.count then disc_listing.error else "No disc.";
        draw_text_centered(msg, view.x + view.w / 2, view.y + view.h / 2 - 10 * S, Text_Style.{font = .BOLD, size = 13 * S, color = Desk.ink_dim});
        return;
    }
    if !entries.count {
        draw_text_centered("This folder is empty.", view.x + view.w / 2, view.y + 30 * S, Text_Style.{font = .BOLD, size = 13 * S, color = Desk.ink_dim});
    }
    rects := explore_layout(w, entries, view);
    content_h := 0.0;
    for rects  content_h = max(content_h, it.y + it.h + w.scroll - view.y + 8 * S);

    // The mouse: clicks select (Ctrl adds), a double click opens, right
    // clicks open menus, a drag picks the selection up.
    m_x, m_y := input.mouse_x, input.mouse_y;
    over := !ui.blocked && input.mouse_inside && contains(view, m_x, m_y) && !menu.open && desk.owner == w.id;
    hit := -1;
    if over  for rects  if contains(it, m_x, m_y)  hit = it_index;
    if over && input.wheel != 0  w.scroll -= input.wheel * 60 * S;
    if over && input.mouse_pressed {
        renaming := find_item(desk.renaming);
        if renaming && !contains(desk.rename_box, m_x, m_y)  commit_rename();
        desk.focus = w.id;
        if hit >= 0 {
            key := entry_key(entries[hit]);
            double := w.last_click == key && ui.time - desk.last_click_time < files.display.double_click && !input.ctrl;
            if input.ctrl  explore_toggle(w, key);
            else if !explore_selected(w, key) { explore_clear(w); explore_toggle(w, key); }
            if double {
                w.last_click = 0;
                explore_open(w, entries[hit], rects[hit]);
                return;
            }
            w.last_click = key;
            desk.last_click_time = ui.time;
            if is_folder && entries[hit].uid  drag_begin(w.id, explore_selection(w), m_x, m_y);
        } else if !input.ctrl { explore_clear(w); w.last_click = 0; }
    }
    if over && input.right_released {
        if hit >= 0 {
            key := entry_key(entries[hit]);
            if !explore_selected(w, key) { explore_clear(w); explore_toggle(w, key); }
            if is_folder && entries[hit].uid  menu_open(.EX_ITEM, w.id, m_x, m_y);
            else menu_open(.EX_OTHER, w.id, m_x, m_y);
            w.menu_entry = hit;
        } else if is_folder  menu_open(.EX_BACKGROUND, w.id, m_x, m_y);
    }
    if (desk.drag.active || desk.dragging) && desk.owner == w.id && contains(view, m_x, m_y) {
        e := ifx hit >= 0 then *entries[hit] else null;
        f := ifx e then find_item(e.uid) else null;
        if f && f.kind == .FOLDER && !being_dragged(f)  drag_target(w.id, f.uid);
        else if e && w.loc == .COMPUTER && e.open == .TRASH  drag_target(w.id, 0, trash = true);
        else if e && w.loc == .COMPUTER && e.open == .FOLDER  drag_target(w.id, 0);
        else if is_folder  drag_target(w.id, w.loc_uid);
    }
    if active && desk.focus == w.id && !menu.open && !desk.modal && ui.time > w.opened_at && !desk.renaming  explore_keys(w, entries, rects);

    // Drawn.
    {
        push_clip(view);
        if w.view == .DETAILS  draw_details_header(w, view);
        for e, i: entries {
            r := rects[i];
            if r.y + r.h < view.y || r.y > view.y + view.h  continue;
            selected := explore_selected(w, entry_key(e));
            cut := e.uid && array_find(desk.clip, e.uid) && desk.clip_cut;
            target := desk.drag.valid && desk.drag.window == w.id && !desk.drag.trash && desk.drag.folder == e.uid && e.uid != 0;
            if desk.drag.valid && desk.drag.window == w.id && desk.drag.trash && e.open == .TRASH  target = true;
            draw_explore_entry(w, e, r, selected, active, cut, target);
        }
        // A drop on the background, highlighted.
        if desk.drag.valid && desk.drag.window == w.id && !desk.drag.trash && desk.drag.folder == w.loc_uid && is_folder && (hit < 0 || entries[hit].uid != desk.drag.folder || !desk.drag.folder)
            draw_rect(view, TRANSPARENT, 0, border = 2 * S, border_color = rgb(0x1A66A8, 0.7));
    }
    draw_v_scrollbar(.{view.x + view.w - 16 * S, view.y, 16 * S, view.h}, *w.scroll, *w.grab, content_h, view.h, 40 * S, salt);
}

explore_icon :: (w: *Desk_Win) -> Icon_Kind {
    if w.loc == {
      case .COMPUTER; return .COMPUTER;
      case .DISC;     return ifx w.loc_path.count then Icon_Kind.FOLDER else .CDROM;
      case .SAVES;    return .FOLDER_TEAL;
    }
    return .FOLDER;
}

// Each entry's rect, for the window's view (scrolled).
explore_layout :: (w: *Desk_Win, entries: [] Explore_Entry, view: Rect) -> [..] Rect {
    S := ui_scale();
    rects: [..] Rect;
    rects.allocator = temp;
    inner_w := view.w - 18 * S;
    if w.view == {
      case .ICONS;
        cell_w, cell_h := 92 * S, 80 * S;
        cols := max(1, cast(s64) ((inner_w - 8 * S) / cell_w));
        for entries  array_add(*rects, .{view.x + 8 * S + (it_index % cols) * cell_w, view.y + 8 * S + (it_index / cols) * cell_h - w.scroll, cell_w, cell_h});
      case .LIST;
        row_h, col_w := 22 * S, 190 * S;
        rows := max(1, cast(s64) ((view.h - 12 * S) / row_h));
        for entries  array_add(*rects, .{view.x + 6 * S + (it_index / rows) * col_w, view.y + 6 * S + (it_index % rows) * row_h - w.scroll, col_w - 6 * S, row_h});
      case .DETAILS;
        row_h := 22 * S;
        for entries  array_add(*rects, .{view.x + 2 * S, view.y + 26 * S + it_index * row_h - w.scroll, inner_w - 2 * S, row_h});
    }
    return rects;
}

DETAILS_COLUMNS :: struct { label: string; at: float; }.[.{"Name", 0}, .{"Size", 0.46}, .{"Type", 0.6}, .{"Modified", 0.8}];

draw_details_header :: (w: *Desk_Win, view: Rect) {
    S := ui_scale();
    style := Text_Style.{font = .BOLD, size = 12 * S, color = Desk.ink};
    inner_w := view.w - 18 * S;
    for c, i: DETAILS_COLUMNS {
        x := view.x + c.at * inner_w;
        next := ifx i + 1 < DETAILS_COLUMNS.count then view.x + DETAILS_COLUMNS[i + 1].at * inner_w else view.x + inner_w;
        r := Rect.{x, view.y, next - x, 22 * S};
        draw_bevel(r);
        draw_text(c.label, r.x + 6 * S, r.y + (r.h - text_line_height(style)) / 2, style);
    }
}

draw_explore_entry :: (w: *Desk_Win, e: Explore_Entry, r: Rect, selected: bool, active: bool, cut: bool, target: bool) {
    S := ui_scale();
    old := global_alpha;
    defer global_alpha = old;
    if cut  global_alpha *= 0.5;
    style := Text_Style.{font = .BOLD, size = 12 * S, color = Desk.ink};
    hilite := ifx active then Desk.aqua_dark else rgb(0xC9D3DD);
    renaming := e.uid && desk.renaming == e.uid;
    if w.view == .ICONS {
        cx := r.x + r.w / 2;
        draw_icon_glyph(e.icon, cx, r.y + 4 * S, 34 * S);
        if target  draw_rect(.{cx - 21 * S, r.y + 1 * S, 42 * S, 42 * S}, rgb(0x1A66A8, 0.3), 3 * S);
        it := find_item(e.uid);
        if it && item_shortcut(it)  draw_shortcut_arrow(cx - 17 * S, r.y + 4 * S + 23 * S, 11 * S);
        if renaming { draw_rename_field(it, cx, r.y + 44 * S, style, bounds = w.rect); return; }
        lines := wrap_text(e.label, r.w - 8 * S, style);
        if lines.count > 2  lines.count = 2;
        lh := text_line_height(style);
        if selected {
            lw := 0.0;
            for lines  lw = max(lw, min(text_width(it, style), r.w - 8 * S));
            draw_rect(.{cx - lw / 2 - 3 * S, r.y + 43 * S, lw + 6 * S, lh * lines.count + 2 * S}, hilite);
        }
        for lines {
            text := ellipsize_middle(it, r.w - 8 * S, style);
            s := style;
            if selected && active  s.color = rgb(0xFFFFFF);
            draw_text(text, cx - text_width(text, s) / 2, r.y + 44 * S + it_index * lh, s);
        }
        return;
    }
    // List and Details: a small icon and the name on one line.
    draw_icon_glyph(e.icon, r.x + 11 * S, r.y + (r.h - 17 * S) / 2, 17 * S);
    if target  draw_rect(r, rgb(0x1A66A8, 0.2));
    name_x := r.x + 24 * S;
    name_w := ifx w.view == .DETAILS then r.w * 0.46 - 28 * S else r.w - 28 * S;
    if renaming { draw_rename_field(find_item(e.uid), name_x + 60 * S, r.y + 4 * S, style, left = name_x, bounds = w.rect); return; }
    text := ellipsize_middle(e.label, name_w, style);
    tw := text_width(text, style);
    s := style;
    if selected { draw_rect(.{name_x - 2 * S, r.y + 2 * S, tw + 4 * S, r.h - 4 * S}, hilite); if active  s.color = rgb(0xFFFFFF); }
    draw_text(text, name_x, r.y + (r.h - text_line_height(s)) / 2, s);
    if w.view == .DETAILS {
        soft := style;
        soft.color = Desk.ink_soft;
        ty := r.y + (r.h - text_line_height(soft)) / 2;
        if e.size >= 0 {
            size := ifx e.size < 1024 then tprint("% bytes", e.size) else tprint("%KB", (e.size + 1023) / 1024);
            draw_text(size, r.x + r.w * 0.58 - text_width(size, soft) - 6 * S, ty, soft);
        }
        draw_text(ellipsize_middle(e.type, r.w * 0.19, soft), r.x + r.w * 0.6 + 6 * S, ty, soft);
        if e.has_time  draw_text(format_time_short(e.time), r.x + r.w * 0.8 + 6 * S, ty, soft);
    }
}

format_time_short :: (t: Apollo_Time) -> string {
    c := to_calendar(t, .LOCAL);
    return tprint("%/%/% %:%", c.month_starting_at_0 + 1, c.day_of_month_starting_at_0 + 1, c.year % 100, c.hour, formatInt(c.minute, minimum_digits = 2));
}

// --- Its selection (each entry by a key: an item's uid, or a hash of its path) ---

entry_key :: (e: Explore_Entry) -> s64 {
    if e.uid  return e.uid;
    return cast,no_check(s64) (hash_id(tprint("%|%", e.label, e.path)) | 0x4000_0000_0000_0000);
}

explore_selected :: (w: *Desk_Win, key: s64) -> bool { return array_find(w.sel, key); }
explore_toggle :: (w: *Desk_Win, key: s64) { if !array_find(w.sel, key)  array_add(*w.sel, key); else array_unordered_remove_by_value(*w.sel, key); }
explore_clear :: (w: *Desk_Win) { array_reset_keeping_memory(*w.sel); }

// The desktop items selected in it.
explore_selection :: (w: *Desk_Win) -> [..] s64 {
    list: [..] s64;
    list.allocator = temp;
    for w.sel {
        if it <= 0 || it >= 0x4000_0000_0000_0000  continue;
        item := find_item(it);
        if item && item_alive(item) && w.loc == .FOLDER && item.parent == w.loc_uid  array_add(*list, it);
    }
    return list;
}

explore_keys :: (w: *Desk_Win, entries: [] Explore_Entry, rects: [] Rect) {
    S := ui_scale();
    current := -1;
    for entries  if explore_selected(w, entry_key(it))  current = it_index;
    select :: (i: s64) #expand {
        if i < 0 || i >= `entries.count  return;
        explore_clear(`w);
        explore_toggle(`w, entry_key(`entries[i]));
    }
    for k: 0..input.key_count - 1 {
        key := input.keys[k];
        if key == {
          case .ENTER;     if current >= 0  explore_open(w, entries[current], rects[current]);
          case .BACKSPACE; explore_up(w);
          case .LEFT;
            if input.alt  explore_back(w);
            else select(max(current - 1, 0));
          case .RIGHT;     select(min(current + 1, entries.count - 1));
          case .UP; #through;
          case .DOWN;
            if current < 0 { select(0); continue; }
            // The nearest entry above or below.
            best, best_d := -1, FLOAT32_MAX;
            dir := ifx key == .DOWN then 1.0 else -1.0;
            for r, i: rects {
                dy := (r.y - rects[current].y) * dir;
                if dy <= 1  continue;
                d := dy + abs(r.x - rects[current].x) * 2;
                if d < best_d { best_d = d; best = i; }
            }
            if best >= 0  select(best);
          case .DELETE;    desk_do(.EX_DELETE, w.id);
          case .F2;        desk_do(.EX_RENAME, w.id);
          case .F5;        files_refresh();
          case .A;         if input.ctrl { for entries  if !explore_selected(w, entry_key(it))  explore_toggle(w, entry_key(it)); }
          case .C;         if input.ctrl  desk_do(.EX_COPY, w.id);
          case .X;         if input.ctrl  desk_do(.EX_CUT, w.id);
          case .V;         if input.ctrl  desk_do(.EX_PASTE, w.id);
          case .Z;         if input.ctrl  undo_last();
          case .MENU;      if current >= 0 { menu_open(ifx entries[current].uid then Menu_Context.EX_ITEM else .EX_OTHER, w.id, rects[current].x + 20 * S, rects[current].y + 20 * S); w.menu_entry = current; }
        }
    }
}

// The status bar: how many objects, and how big what's selected is.
explore_status :: (w: *Desk_Win) -> string, string {
    entries := explore_entries(w);
    sel := 0;
    bytes: s64;
    for entries  if explore_selected(w, entry_key(it)) { sel += 1; if it.size > 0  bytes += it.size; }
    left := ifx sel then tprint("% object% selected", sel, ifx sel == 1 then "" else "s") else tprint("% object%", entries.count, ifx entries.count == 1 then "" else "s");
    right := ifx bytes then tprint("% bytes", bytes) else ifx w.loc == .DISC then "Read-only" else "";
    return left, right;
}

// --- Dragging files and folders between windows, the desktop and the Trash ---
//
// A drag from a folder window (the desktop's own icons drag in icons.jai).
// While drawing, the desktop and then the windows on top say what's under
// the mouse that takes a drop (drag_target); the drop, at the release,
// uses what they said last frame. Dropped, the things move (with Ctrl:
// are copied); on the Trash, they're deleted.

Drag_State :: struct {
    pending:     bool;          // pressed on something, not moved far yet
    active:      bool;
    from_window: s64;
    uids:        [..] s64;
    press:       Desk_Offset;
    // This frame's target (and last frame's, for the drop).
    valid, trash: bool;
    window, folder: s64;
    last_valid, last_trash: bool;
    last_window, last_folder: s64;
}

drag_begin :: (from_window: s64, uids: [] s64, x: float, y: float) {
    d := *desk.drag;
    array_reset_keeping_memory(*d.uids);
    array_add(*d.uids, ..uids);
    d.pending = uids.count > 0;
    d.active = false;
    d.from_window = from_window;
    d.press = .{x, y};
}

drag_target :: (window: s64, folder: s64, trash := false) {
    d := *desk.drag;
    d.valid = true;
    d.window = window;
    d.folder = folder;
    d.trash = trash;
}

// Whether an item is among what's being dragged (from a window, or the desktop's selection).
being_dragged :: (item: *Desk_Item) -> bool {
    if desk.drag.active && array_find(desk.drag.uids, item.uid)  return true;
    if desk.dragging && item.selected && item_on_desk(item)  return true;
    // Nor into what's inside it.
    if desk.drag.active  for desk.drag.uids  if inside(item.uid, it)  return true;
    return false;
}

// At the start of each frame (desk_begin_frame).
drag_frame :: () {
    d := *desk.drag;
    d.last_valid, d.last_trash, d.last_window, d.last_folder = d.valid, d.trash, d.window, d.folder;
    d.valid = false; d.trash = false; d.window = 0; d.folder = 0;
    if !d.pending && !d.active  return;
    if !desk_interactive() || desk.modal { d.pending = false; d.active = false; return; }
    if !input.mouse_down {
        if d.active  drag_drop();
        d.pending = false;
        d.active = false;
        return;
    }
    if d.pending && abs(input.mouse_x - d.press.x) + abs(input.mouse_y - d.press.y) > 5 * ui_scale() {
        d.pending = false;
        d.active = true;
    }
}

drag_drop :: () {
    d := *desk.drag;
    under := desk_window_under(input.mouse_x, input.mouse_y);
    if under && under.kind == .TRASH { trash_items(d.uids); return; }
    if !d.last_valid  return;
    if d.last_trash { trash_items(d.uids); return; }
    x, y := input.mouse_x, input.mouse_y;
    if input.ctrl  copy_items(d.uids, d.last_folder, x, y);
    else move_items(d.uids, d.last_folder, x, y);
}

// What's dragged, at the mouse (over everything).
draw_drag_ghost :: () {
    S := ui_scale();
    d := *desk.drag;
    uids: [..] s64;
    uids.allocator = temp;
    if d.active  array_add(*uids, ..d.uids);
    else if desk.dragging && desk.owner > 0  for files.items  if it.selected && item_on_desk(it)  array_add(*uids, it.uid);
    if !uids.count  return;
    old := global_alpha;
    defer global_alpha = old;
    global_alpha *= 0.6;
    x, y := input.mouse_x, input.mouse_y;
    for uid, i: uids {
        if i >= 4  break;
        it := find_item(uid);
        if !it  continue;
        draw_icon_glyph(item_icon(it), x + i * 6 * S, y - 10 * S + i * 6 * S, 30 * S);
    }
    global_alpha = old;
    // A + when it'll be a copy.
    if input.ctrl && !d.last_trash {
        r := Rect.{x + 12 * S, y + 16 * S, 14 * S, 14 * S};
        draw_rect(r, rgb(0xFFFFFF), 0, border = 1 * S, border_color = Desk.ink);
        draw_rect(.{r.x + 3 * S, r.y + r.h / 2 - 1 * S, r.w - 6 * S, 2 * S}, Desk.ink);
        draw_rect(.{r.x + r.w / 2 - 1 * S, r.y + 3 * S, 2 * S, r.h - 6 * S}, Desk.ink);
    }
    if uids.count > 1 {
        style := Text_Style.{font = .HEAVY, size = 11 * S, color = rgb(0xFFFFFF)};
        n := tprint("%", uids.count);
        r := Rect.{x + 20 * S, y - 16 * S, text_width(n, style) + 10 * S, 16 * S};
        draw_rect(r, rgb(0xC9343E), 8 * S);
        draw_text(n, r.x + 5 * S, r.y + (r.h - text_line_height(style)) / 2, style);
    }
}

// --- The Edit menu's and the toolbar's actions in a folder window ---

explore_action :: (action: Desk_Action, w: *Desk_Win, from: Rect) {
    sel := explore_selection(w);
    if action == {
      case .EX_OPEN;
        entries := explore_entries(w);
        for entries  if explore_selected(w, entry_key(it)) { explore_open(w, it, from); break; }
      case .EX_CUT;    clip_set(sel, cut = true);
      case .EX_COPY;   clip_set(sel, cut = false);
      case .EX_PASTE;  if w.loc == .FOLDER  clip_paste(w.loc_uid);
      case .EX_DELETE; if sel.count  trash_items(sel);
      case .EX_RENAME;
        if sel.count == 1 { it := find_item(sel[0]); if it && item_renamable(it)  start_rename(it, w.id); }
      case .EX_PROPERTIES;
        if sel.count { desk_open_window(.PROPERTIES, sel[0], from); return; }
        entries := explore_entries(w);
        for e: entries  if explore_selected(w, entry_key(e)) {
            builtin :: (kind: Item_Kind) #expand { for files.items  if it.kind == kind { desk_open_window(.PROPERTIES, it.uid, `from); break; } }
            if e.open == {
              case .SAVE_FILE; open_card_properties(e.path, from);
              case .DISC_FILE; explore_open(w, e, from);
              case .NO_DISC; #through;
              case .DISC;     builtin(.CDROM);
              case .SAVES;    builtin(.SAVES);
              case .TRASH;    builtin(.TRASH);
              case .FOLDER;   if w.loc == .COMPUTER  desk_do(.DISPLAY_PROPERTIES, from = from);
            }
            return;
        }
        // Nothing selected: the folder's own.
        if w.loc == .FOLDER && w.loc_uid  desk_open_window(.PROPERTIES, w.loc_uid, from);
        else if w.loc == .FOLDER  desk_do(.DISPLAY_PROPERTIES, from = from);
        else if w.loc == .COMPUTER  builtin_properties(.COMPUTER, from);
        else if w.loc == .SAVES  builtin_properties(.SAVES, from);
        else if w.loc == .DISC  builtin_properties(.CDROM, from);
      case .EX_NEW_FOLDER; #through;
      case .EX_NEW_NOTE;
        if w.loc != .FOLDER  return;
        it := create_item(ifx action == .EX_NEW_FOLDER then Item_Kind.FOLDER else .NOTE, w.loc_uid, -1, -1);
        if !it { desk_message(.ERROR, "Error", "Couldn't create it in this folder."); return; }
        if w.loc_uid == 0 { deselect_all(); it.selected = true; }
        explore_clear(w);
        explore_toggle(w, it.uid);
        start_rename(it, w.id);
      case .EX_VIEW_ICONS;   w.view = .ICONS;   explore_default_view = w.view;
      case .EX_VIEW_LIST;    w.view = .LIST;    explore_default_view = w.view;
      case .EX_VIEW_DETAILS; w.view = .DETAILS; explore_default_view = w.view;
      case .EX_SELECT_ALL;
        for explore_entries(w)  if !explore_selected(w, entry_key(it))  explore_toggle(w, entry_key(it));
      case .EX_UP;    explore_up(w);
      case .EX_BACK;  explore_back(w);
    }
}

builtin_properties :: (kind: Item_Kind, from: Rect) {
    for files.items  if it.kind == kind { desk_open_window(.PROPERTIES, it.uid, from); return; }
}

// --- The clipboard of files (Cut, Copy, Paste) ---

clip_set :: (uids: [] s64, cut: bool) {
    array_reset_keeping_memory(*desk.clip);
    for uids { item := find_item(it); if item && item_is_file(item)  array_add(*desk.clip, item.uid); }
    desk.clip_cut = cut;
}

// Pastes into a folder (0: the desktop, at a point).
clip_paste :: (folder: s64, x := -1.0, y := -1.0) {
    live: [..] s64;
    live.allocator = temp;
    for desk.clip { item := find_item(it); if item && item_alive(item)  array_add(*live, item.uid); }
    if !live.count  return;
    if desk.clip_cut {
        move_items(live, folder, x, y);
        array_reset_keeping_memory(*desk.clip);   // a cut is pasted once
    } else copy_items(live, folder, x, y);
}

can_paste :: () -> bool {
    for desk.clip { item := find_item(it); if item && item_alive(item)  return true; }
    return false;
}

// --- Renaming in place (on the desktop and in folder windows) ---

draw_rename_field :: (it: *Desk_Item, cx: float, ty: float, style: Text_Style, left := -1.0, bounds := Rect.{}) {
    if !it  return;
    S := ui_scale();
    e := *desk.rename;
    field_style := style;
    field_style.color = Desk.ink;
    lh := text_line_height(style);
    lines := te_layout(e, 1000 * S, field_style);
    w := max(ICON_CELL_W * S - 8 * S, text_width(te_string(e), field_style) + 10 * S);
    a := ifx bounds.w > 0 then bounds else desk_area();
    x := ifx left >= 0 then left - 3 * S else cx - w / 2;
    box := Rect.{clamp(x, a.x + 2 * S, max(a.x + 2 * S, a.x + a.w - w - 2 * S)), ty - 2 * S, w, lh + 4 * S};   // kept on the screen
    desk.rename_box = box;
    draw_rect(box, rgb(0xFFFFFF), 0, border = 1 * S, border_color = Desk.ink);
    origin_x := box.x + 5 * S;
    te_mouse(e, box, lines, origin_x, box.y + 2 * S, lh, field_style);
    if !desk.modal && !menu_is_open() && ui.time > desk.rename_from {
        r := te_keys(e, 1000 * S, field_style);
        if r.enter  commit_rename();
        else if r.escape  cancel_rename();
    }
    push_clip(box);
    te_draw(e, te_layout(e, 1000 * S, field_style), origin_x, box.y + 2 * S, lh, field_style, box, focused = true);
}

// --- Files dropped from Windows' Explorer onto the desktop ---
//
// A text file becomes a note (a copy, where it was dropped: on the desktop,
// a folder icon or a folder window); a memory card is imported into card 1;
// anything else (a disc image) goes on to the launcher as before.

Drop_Task :: struct {
    #as using task: Task;
    from, to: string;   // heap
    ok:       bool;
    folder:   s64;
    x, y:     float;
}

drop_tasks: [..] *Drop_Task;

desk_drop_file :: (path: string, x: float, y: float) -> bool {
    if !desk_interactive()  return false;
    is :: (ext: string) -> bool #expand { return ends_with_nocase(path, ext); }
    if is(".mcd") || is(".mcr") || is(".gme") {
        if nat.play { nat_say("The game is using the memory cards right now. Import one after you quit it.", important = true); return true; }
        start_card_import(path);
        return true;
    }
    if !is(".txt")  return false;
    // Where: the folder window or folder icon under the drop, else the desktop.
    folder := 0;
    under := desk_window_under(x, y);
    if under && under.kind == .EXPLORER && under.loc == .FOLDER  folder = under.loc_uid;
    else if !under  for files.items  if item_on_desk(it) && it.kind == .FOLDER {
        cx, top := icon_position(it);
        if contains(icon_cell(cx, top), x, y)  folder = it.uid;
    }
    name := unique_name(folder, path_filename(path));
    if !files.folder.count  return true;
    t := New(Drop_Task);
    t.from = copy_string(path);
    t.to = copy_string(path_combine(folder_path(folder), name));
    t.folder = folder;
    t.x, t.y = x, y;
    work :: (task: *Task) {
        t := cast(*Drop_Task) task;
        t.ok = copy_on_disk(t.from, t.to, false);
        reset_temporary_storage();
    }
    task_start(t, work);
    array_add(*drop_tasks, t);
    return true;
}

// Each frame: a dropped file copied in gets its icon (where it was dropped).
drop_poll :: () {
    for < i: 0..drop_tasks.count - 1 {
        t := drop_tasks[i];
        if !task_finished(t)  continue;
        array_ordered_remove_by_index(*drop_tasks, i);
        if t.ok {
            scan_files();
            name := path_filename(t.to);
            for files.items  if item_alive(it) && item_is_file(it) && it.parent == t.folder && it.name == name {
                if t.folder == 0 {
                    col, row := nearest_free_cell(t.x, t.y, except = it);
                    place_at_cell(it, col, row);
                    deselect_all();
                    it.selected = true;
                }
                undo_push(.COPY, it.uid);
                break;
            }
            place_new_items();
            files_changed();
        } else desk_message(.ERROR, "Error Copying File", tprint("Couldn't copy \"%\" to the desktop.", path_filename(t.from)));
        free(t.from);
        free(t.to);
        free(t);
    }
}
