// Notepad's Find and Replace (Search menu, Ctrl+F, Ctrl+H; F3 finds the
// next one). Modeless, as Windows 95's: it stays open beside its Notepad.
// What was looked for is kept for F3 and the next time it opens.

find_memory: struct {
    what:       string;   // heap
    with:       string;   // heap
    match_case: bool;
    up:         bool;
}

find_open :: (note: *Desk_Win, replace: bool) {
    for desk.wins  if it.kind == .FIND_TEXT && !it.closed && it.msg_target == note.id {
        if it.dlg_save != replace { it.dlg_save = replace; it.frame.h = find_height(replace); }
        desk_raise(it);
        desk.focus = it.id;
        return;
    }
    w := desk_new_window(.FIND_TEXT);
    w.msg_target = note.id;
    w.dlg_save = replace;
    w.edit.multiline = false;
    w.edit2.multiline = false;
    // What's selected (one line) is what's looked for; else the last one.
    selected := te_selected_text(*note.edit);
    te_set(*w.edit, ifx selected.count && find_index_from_left(selected, #char "\n") < 0 then selected else find_memory.what);
    te_select_all(*w.edit);
    te_set(*w.edit2, find_memory.with);
    w.frame.h = find_height(replace);
    // Off the text it will find: under its Notepad, or over it, else at its side.
    aw, ah := desk_area().w / ui_scale(), desk_area().h / ui_scale();
    nf := note.frame;
    if note.maximized  nf = .{0, 0, aw, ah};
    w.frame.x = clamp(nf.x + nf.w - w.frame.w, 0, max(0.0, aw - w.frame.w));
    if nf.y + nf.h + 4 + w.frame.h <= ah        w.frame.y = nf.y + nf.h + 4;
    else if nf.y - 4 - w.frame.h >= 0           w.frame.y = nf.y - 4 - w.frame.h;
    else if nf.x + nf.w + 4 + w.frame.w <= aw { w.frame.x = nf.x + nf.w + 4; w.frame.y = clamp(nf.y + 60, 0, max(0.0, ah - w.frame.h)); }
    else if nf.x - 4 - w.frame.w >= 0        { w.frame.x = nf.x - 4 - w.frame.w; w.frame.y = clamp(nf.y + 60, 0, max(0.0, ah - w.frame.h)); }
    else w.frame.y = max(0.0, ah - w.frame.h);   // no room around it: the desktop's bottom, off the first lines
    w.home = desk_app_rect(w);
}

find_height :: (replace: bool) -> float { return ifx replace then 226.0 else 178.0; }

draw_find_text :: (w: *Desk_Win, body: Rect, active: bool) {
    S := ui_scale();
    note := desk_find(w.msg_target);
    if !note { w.closed = true; return; }
    draw_rect(body, Desk.face);
    salt := hash_id(tprint("find%", w.id));
    style := Text_Style.{font = .BOLD, size = 12.5 * S, color = Desk.ink};
    focused := active && desk.focus == w.id && !menu_is_open() && !desk.modal && ui.time > w.opened_at;
    x := body.x + 12 * S;
    y := body.y + 12 * S;
    field_x := x + 96 * S;
    field_w := body.w - 96 * S - 24 * S - 112 * S;
    draw_text("Find what:", x, y + 5 * S, style);
    // Which box has the keys: the first, unless the second was clicked.
    if input.mouse_pressed && !ui.blocked {
        if contains(.{field_x, y, field_w, 26 * S}, input.mouse_x, input.mouse_y)  w.selected = 0;
        if w.dlg_save && contains(.{field_x, y + 34 * S, field_w, 26 * S}, input.mouse_x, input.mouse_y)  w.selected = 1;
    }
    r1 := desk_text_field(*w.edit, .{field_x, y, field_w, 26 * S}, focused && w.selected == 0);
    enter := r1.enter;
    escape := r1.escape;
    if w.dlg_save {
        y += 34 * S;
        draw_text("Replace with:", x, y + 5 * S, style);
        r2 := desk_text_field(*w.edit2, .{field_x, y, field_w, 26 * S}, focused && w.selected == 1);
        enter |= r2.enter;
        escape |= r2.escape;
        if focused  for k: 0..input.key_count - 1  if input.keys[k] == .TAB  w.selected = 1 - w.selected;
    }
    y += 52 * S;
    desk_checkbox(x, y, 120 * S, "Match case", *find_memory.match_case, salt);
    if !w.dlg_save {
        // Direction: Up or Down.
        group := Rect.{x + 130 * S, y - 10 * S, 150 * S, 44 * S};
        draw_bevel(group, sunken = true, face = Desk.face);
        caption := Text_Style.{font = .BOLD, size = 11 * S, color = Desk.ink_soft};
        draw_rect(.{group.x + 5 * S, group.y - 2 * S, text_width("Direction", caption) + 6 * S, 4 * S}, Desk.face);
        draw_text("Direction", group.x + 8 * S, group.y - text_line_height(caption) / 2, caption);
        if desk_radio(group.x + 10 * S, group.y + 12 * S, 60 * S, "Up", find_memory.up, salt)  find_memory.up = true;
        if desk_radio(group.x + 76 * S, group.y + 12 * S, 70 * S, "Down", !find_memory.up, salt)  find_memory.up = false;
    }

    // The buttons, down the right.
    bw := 100 * S;
    bx := body.x + body.w - 12 * S - bw;
    by := body.y + 12 * S;
    what := te_string(*w.edit);
    find_remember(w);
    if button("Find Next", .{bx, by, bw, 28 * S}, .GEL_SMALL, tprint("find%", w.id), enabled = what.count > 0) || (enter && what.count)
        find_next(note, report = true);
    by += 34 * S;
    if w.dlg_save {
        if button("Replace", .{bx, by, bw, 28 * S}, .GEL_SMALL, tprint("find%", w.id), enabled = what.count > 0)  find_replace(note);
        by += 34 * S;
        if button("Replace All", .{bx, by, bw, 28 * S}, .GEL_SMALL, tprint("find%", w.id), enabled = what.count > 0)  find_replace_all(note);
        by += 34 * S;
    }
    if button("Cancel", .{bx, by, bw, 28 * S}, .GEL_SMALL, tprint("find%", w.id)) || escape {
        w.closed = true;
        desk_raise(note);
        desk.focus = note.id;
    }
}

find_remember :: (w: *Desk_Win) {
    what := te_string(*w.edit);
    if what != find_memory.what { free(find_memory.what); find_memory.what = copy_string(what); }
    if w.dlg_save {
        with := te_string(*w.edit2);
        if with != find_memory.with { free(find_memory.with); find_memory.with = copy_string(with); }
    }
}

// Where `what` is in `text` from `from` (forward) or before `from` (up); -1 if not.
find_in :: (text: string, what: string, from: s64, up: bool, match_case: bool) -> s64 {
    if !what.count || what.count > text.count  return -1;
    same :: (a: u8, b: u8, match_case: bool) -> bool {
        if match_case  return a == b;
        x, y := a, b;
        if x >= #char "A" && x <= #char "Z"  x += 32;
        if y >= #char "A" && y <= #char "Z"  y += 32;
        return x == y;
    }
    at :: (i: s64) -> bool #expand {
        for k: 0..what.count - 1  if !same(text[i + k], what[k], match_case)  return false;
        return true;
    }
    if up {
        for < i: 0..min(from - what.count, text.count - what.count)  if at(i)  return i;
    } else {
        for i: max(from, 0)..text.count - what.count  if at(i)  return i;
    }
    return -1;
}

// Selects the next one after (or before) the selection. Returns whether found.
find_next :: (note: *Desk_Win, report := false) -> bool {
    e := *note.edit;
    what := find_memory.what;
    if !what.count  return false;
    a, b := te_selection(e);
    at := find_in(te_string(e), what, ifx find_memory.up then a else b, find_memory.up, find_memory.match_case);
    if at < 0 {
        if report  desk_message(.INFO, "Notepad", tprint("Cannot find \"%\"", what));
        return false;
    }
    te_select(e, at, at + what.count);
    e.typing = false;
    return true;
}

// Replace: the selection, if it's what's looked for; then the next one.
find_replace :: (note: *Desk_Win) {
    e := *note.edit;
    selected := te_selected_text(e);
    matches := ifx find_memory.match_case then selected == find_memory.what else equal_nocase(selected, find_memory.what);
    if selected.count && matches  te_replace(e, find_memory.with);
    old_up := find_memory.up;
    find_memory.up = false;
    find_next(note, report = true);
    find_memory.up = old_up;
}

find_replace_all :: (note: *Desk_Win) {
    e := *note.edit;
    text := te_string(e);
    what := find_memory.what;
    b: String_Builder;
    b.allocator = temp;
    n := 0;
    i := 0;
    while true {
        at := find_in(text, what, i, false, find_memory.match_case);
        if at < 0  break;
        append(*b, slice(text, i, at - i));
        append(*b, find_memory.with);
        i = at + what.count;
        n += 1;
    }
    if !n { desk_message(.INFO, "Notepad", tprint("Cannot find \"%\"", what)); return; }
    append(*b, slice(text, i, text.count - i));
    result := builder_to_string(*b,, temp);
    te_select_all(e);
    te_replace(e, result);   // one step to undo
    te_select(e, 0, 0);
}
