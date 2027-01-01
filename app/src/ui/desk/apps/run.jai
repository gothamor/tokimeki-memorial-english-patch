// Start > Run... and Start > Find: Windows 95's Run box (a program, a
// folder or a note by name) and Find: All Files (notes and folders by name
// and by what's written in them).

// --- Run ---

run_memory: string;   // heap: the last thing run (the box starts with it)

open_run :: () {
    w := desk_open_window(.RUN);
    if ui.time - w.opened_at < 0.01 {
        w.edit.multiline = false;
        te_set(*w.edit, run_memory);
        te_select_all(*w.edit);
        a := desk_area();
        S := ui_scale();
        w.frame.x = 8;
        w.frame.y = max(0.0, a.h / S - w.frame.h - 8);
        w.home = desk_app_rect(w);
    }
}

draw_run :: (w: *Desk_Win, body: Rect, active: bool) {
    S := ui_scale();
    draw_rect(body, Desk.face);
    style := Text_Style.{font = .BOLD, size = 12.5 * S, color = Desk.ink};
    draw_icon_glyph(.RUN, body.x + 30 * S, body.y + 14 * S, 34 * S);
    lines := wrap_text("Type the name of a program, folder or document, and ときめき OS will open it for you.", body.w - 80 * S, style);
    for lines  draw_text(it, body.x + 62 * S, body.y + 14 * S + it_index * 19 * S, style);
    y := body.y + 70 * S;
    draw_text("Open:", body.x + 14 * S, y + 5 * S, style);
    focused := active && desk.focus == w.id && !menu_is_open() && !desk.modal && ui.time > w.opened_at;
    r := desk_text_field(*w.edit, .{body.x + 62 * S, y, body.w - 76 * S, 26 * S}, focused);
    bw := 88 * S;
    by := body.y + body.h - 42 * S;
    bx := body.x + body.w - 2 * (bw + 8 * S) - 6 * S;
    command := trim(te_string(*w.edit));
    if button("OK", .{bx, by, bw, 28 * S}, .GEL_SMALL, tprint("run%", w.id), enabled = command.count > 0) || (r.enter && command.count) {
        free(run_memory);
        run_memory = copy_string(command);
        if run_command(command, w.rect)  w.closed = true;
    }
    if button("Cancel", .{bx + bw + 8 * S, by, bw, 28 * S}, .GEL_SMALL, tprint("run%", w.id)) || r.escape  w.closed = true;
}

// Runs a command. Returns false when it couldn't (and says so).
run_command :: (command: string, from: Rect) -> bool {
    c := trim(command);
    lower := to_lower_copy(c,, temp);
    word := lower;
    rest := "";
    space := find_index_from_left(lower, #char " ");
    if space > 0 { word = slice(lower, 0, space); rest = trim(slice(c, space + 1, c.count - space - 1)); }
    if ends_with(word, ".exe")  word = slice(word, 0, word.count - 4);
    if word == {
      case "notepad";
        if rest.count {
            it := item_at(replace(rest, "\\", "/",, temp));
            if !it || it.kind != .NOTE  it = item_at(tprint("%.txt", replace(rest, "\\", "/",, temp)));
            if it && it.kind == .NOTE { open_item(it, from); return true; }
            return run_not_found(rest);
        }
        desk_do(.NOTEPAD, from = from); return true;
      case "explorer"; #through;
      case "mycomp";   open_explorer(.COMPUTER, from = from); return true;
      case "control";  desk_do(.CONTROL_PANEL, from = from); return true;
      case "desk.cpl"; #through;
      case "display";  open_panel(.DISPLAY, from); return true;
      case "appwiz.cpl"; #through;
      case "install";  open_panel(.PROGRAMS, from); return true;
      case "help"; #through;
      case "winhelp";  open_help(from = from); return true;
      case "find";     open_find(); return true;
      case "album";    desk_do(.ALBUM, from = from); return true;
      case "music"; #through;
      case "mplayer";  desk_do(.MUSIC, from = from); return true;
      case "pictures"; #through;
      case "imgview";  desk_do(.IMAGE_VIEWER, from = from); return true;
      case "tokimeki"; #through;
      case "ときめき"; #through;
      case "play";     desk_do(.PLAY, from = from); return true;
      case "patcher";  desk_do(.PATCHER, from = from); return true;
      case "calc";     desk_do(.CALCULATOR, from = from); return true;
      case "about"; #through;
      case "winver";   desk_do(.ABOUT_APP, from = from); return true;
      case "saves"; #through;
      case "saveview"; desk_do(.CARD, from = from); return true;
      case "winmine"; #through;
      case "mines";    desk_do(.MINES, from = from); return true;
      case "d:"; #through;
      case "d:\\";
        if !nat.has_check { desk_message(.ERROR, "Run", "D:\\ is not accessible.\n\nThe device is not ready."); return false; }
        open_explorer(.DISC, from = from); return true;
    }
    if begins_with(lower, "c:") || begins_with(lower, "a:") {
        desk_message(.ERROR, "Run", tprint("% is not accessible.\n\nThis computer only has the CD-ROM (D:) and the desktop.", slice(c, 0, 2)));
        return false;
    }
    // A note or folder on the desktop, by its path ("Folder\\note").
    path := replace(c, "\\", "/",, temp);
    if begins_with_nocase(path, "desktop/")  path = slice(path, 8, path.count - 8);
    it := item_at(path);
    if !it  it = item_at(tprint("%.txt", path));
    if it { open_item(it, from); return true; }
    if equal_nocase(path, "desktop") { open_explorer(.FOLDER, 0, from = from); return true; }
    return run_not_found(c);
}

run_not_found :: (what: string) -> bool {
    desk_message(.ERROR, what, tprint("Cannot find the file '%' (or one of its components). Make sure the path and filename are correct.", what));
    return false;
}

// --- Find: All Files ---

open_find :: () {
    w := desk_open_window(.FIND_FILES);
    if ui.time - w.opened_at < 0.01 {
        w.edit.multiline = false;
        w.edit2.multiline = false;
    }
}

draw_find_files :: (w: *Desk_Win, body: Rect, active: bool) {
    S := ui_scale();
    draw_rect(body, Desk.face);
    salt := hash_id(tprint("ff%", w.id));
    style := Text_Style.{font = .BOLD, size = 12.5 * S, color = Desk.ink};
    focused := active && desk.focus == w.id && !menu_is_open() && !desk.modal && ui.time > w.opened_at;
    x := body.x + 12 * S;
    y := body.y + 12 * S;
    fw := body.w - 24 * S - 110 * S - 130 * S;
    if input.mouse_pressed && !ui.blocked {
        if contains(.{x + 130 * S, y, fw, 26 * S}, input.mouse_x, input.mouse_y)  w.menu_entry = 0;
        if contains(.{x + 130 * S, y + 34 * S, fw, 26 * S}, input.mouse_x, input.mouse_y)  w.menu_entry = 1;
    }
    draw_text("Named:", x, y + 5 * S, style);
    r1 := desk_text_field(*w.edit, .{x + 130 * S, y, fw, 26 * S}, focused && w.menu_entry == 0);
    draw_text("Containing text:", x, y + 39 * S, style);
    r2 := desk_text_field(*w.edit2, .{x + 130 * S, y + 34 * S, fw, 26 * S}, focused && w.menu_entry == 1);
    if focused  for k: 0..input.key_count - 1  if input.keys[k] == .TAB  w.menu_entry = 1 - w.menu_entry;
    draw_text("Look in:  Desktop (and the folders in it)", x, y + 72 * S, Text_Style.{font = .BOLD, size = 12 * S, color = Desk.ink_soft});
    bw := 100 * S;
    bx := body.x + body.w - 12 * S - bw;
    if button("Find Now", .{bx, y, bw, 28 * S}, .GEL_SMALL, tprint("ff%", w.id)) || r1.enter || r2.enter  find_files(w);
    if button("New Search", .{bx, y + 34 * S, bw, 28 * S}, .GEL_SMALL, tprint("ff%", w.id)) {
        te_set(*w.edit, ""); te_set(*w.edit2, ""); array_reset_keeping_memory(*w.sel); w.loc_uid = 0;
    }
    if r1.escape || r2.escape { w.closed = true; return; }

    // The results: name, folder, size.
    list := Rect.{body.x + 6 * S, y + 98 * S, body.w - 12 * S, body.y + body.h - (y + 98 * S) - 6 * S};
    draw_field(list, rgb(0xFFFFFF));
    if w.loc_uid == 0 && !w.sel.count {
        draw_text_centered("Type a name or a word, then Find Now.", list.x + list.w / 2, list.y + 20 * S, Text_Style.{font = .BOLD, size = 12.5 * S, color = Desk.ink_dim});
        return;
    }
    header := Rect.{list.x + 2 * S, list.y + 2 * S, list.w - 4 * S, 22 * S};
    cols := float.[0, 0.45, 0.82];
    names := string.["Name", "In Folder", "Size"];
    for c, i: cols {
        nx := header.x + c * header.w;
        next := ifx i + 1 < cols.count then header.x + cols[i + 1] * header.w else header.x + header.w;
        draw_bevel(.{nx, header.y, next - nx, header.h});
        draw_text(names[i], nx + 6 * S, header.y + 3 * S, style);
    }
    m_x, m_y := input.mouse_x, input.mouse_y;
    push_clip(.{list.x, header.y + header.h, list.w, list.h - header.h - 2 * S});
    for uid, i: w.sel {
        it := find_item(uid);
        if !it || !item_alive(it)  continue;
        r := Rect.{header.x, header.y + header.h + i * 22 * S, header.w, 22 * S};
        if desk.owner == w.id && contains(r, m_x, m_y) && input.mouse_pressed {
            double := w.selected == uid && ui.time - desk.last_click_time < files.display.double_click;
            w.selected = uid;
            desk.last_click_time = ui.time;
            if double  open_item(it, r);
        }
        draw_icon_glyph(item_icon(it), r.x + 11 * S, r.y + 3 * S, 16 * S);
        s := style;
        name := ellipsize_middle(it.name, header.w * 0.45 - 30 * S, s);
        if w.selected == uid {
            draw_rect(.{r.x + 22 * S, r.y + 2 * S, text_width(name, s) + 6 * S, r.h - 4 * S}, ifx active then Desk.aqua_dark else rgb(0xC9D3DD));
            if active  s.color = rgb(0xFFFFFF);
        }
        draw_text(name, r.x + 25 * S, r.y + 3 * S, s);
        soft := Text_Style.{font = .BOLD, size = 12 * S, color = Desk.ink_soft};
        folder := relative_path(it.parent);
        draw_text(ellipsize_middle(ifx folder.count then tprint("Desktop\\%", replace(folder, "/", "\\",, temp)) else "Desktop", header.w * 0.36, soft), r.x + header.w * 0.45 + 6 * S, r.y + 3 * S, soft);
        if it.kind != .FOLDER { item_stat(it); draw_text(tprint("%KB", (it.size + 1023) / 1024), r.x + header.w * 0.82 + 6 * S, r.y + 3 * S, soft); }
    }
}

// Finds the notes and folders whose name has the first box's text and
// (notes) whose text has the second's. w.sel holds what was found.
find_files :: (w: *Desk_Win) {
    named := trim(te_string(*w.edit));
    containing := trim(te_string(*w.edit2));
    array_reset_keeping_memory(*w.sel);
    w.loc_uid = 1;   // (a search was made)
    for files.items {
        if !item_alive(it) || !item_is_file(it)  continue;
        if named.count && find_in(it.name, named, 0, false, false) < 0  continue;
        if containing.count {
            if it.kind != .NOTE  continue;
            text := note_read(it);
            found := find_in(text, containing, 0, false, false) >= 0;
            if files.folder.count  free(text);
            if !found  continue;
        }
        array_add(*w.sel, it.uid);
    }
}

find_files_status :: (w: *Desk_Win) -> string {
    if !w.loc_uid  return "";
    n := w.sel.count;
    return tprint("% file% found", n, ifx n == 1 then "" else "s");
}
