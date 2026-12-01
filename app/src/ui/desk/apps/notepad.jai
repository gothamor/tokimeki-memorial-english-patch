// --- Notepad ---

// A note is saved only when asked (Save, Ctrl+S, or answering Yes when it
// closes), as in Notepad. Editing marks it modified (a * in its title).
notepad_poll :: (w: *Desk_Win) {
    if w.edit.changed { w.edit.changed = false; w.modified = true; }
}

notepad_modified :: (w: *Desk_Win) -> bool { return w.modified || w.edit.changed; }

// Saves it, on a worker (like settings.ini); `wait` writes it now (closing).
notepad_save :: (w: *Desk_Win, wait := false) {
    it := find_item(w.item);
    if !it  return;
    notepad_wait(w);
    w.edit.changed = false;
    w.modified = false;
    if !files.folder.count { free(it.memory); it.memory = copy_string(te_string(*w.edit)); return; }
    if wait  write_entire_file(note_path(it), te_string(*w.edit));
    else     w.save = start_settings_task(note_path(it), te_string(*w.edit));
}

// Its save still being written, finished.
notepad_wait :: (w: *Desk_Win) {
    while w.save && !task_finished(w.save)  Sleep(2);
    if w.save { free_settings_task(w.save); w.save = null; }
}

// At exit: saves still being written, and desktop.ini.
desk_flush :: () {
    for desk.wins  if it.kind == .NOTEPAD  notepad_wait(it);
    files_flush();
}

draw_notepad :: (w: *Desk_Win, window_body: Rect, active: bool) {
    S := ui_scale();
    body := window_body;
    line_px := max(1.0, floor(S));

    // The toolbar: New and Save.
    bar := Rect.{body.x, body.y, body.w, 34 * S};
    draw_rect(bar, Desk.face);
    draw_etched(bar.x, bar.x + bar.w, bar.y + bar.h - 2 * line_px);
    tools := hash_id(tprint("np-tools%", w.id));
    bx := bar.x + 4 * S;
    nw := toolbar_button_width("New");
    if toolbar_button(.{bx, bar.y + 3 * S, nw, bar.h - 8 * S}, "New", .TEXT, true, hash_id("new", tools))  desk_do(.NEW_NOTE_WINDOW, from = w.rect);
    bx += nw + 2 * S;
    sw := toolbar_button_width("Save");
    if toolbar_button(.{bx, bar.y + 3 * S, sw, bar.h - 8 * S}, "Save", .FLOPPY, notepad_modified(w), hash_id("save", tools))  notepad_save(w);
    body.y += bar.h;
    body.h -= bar.h;
    draw_field(body, rgb(0xFFFFFF));
    view_all := inset(body, 2 * line_px);
    sb_w := 17 * S;
    view := Rect.{view_all.x, view_all.y, view_all.w - sb_w, view_all.h};
    draw_rect(view_all, rgb(0xFFFFFF));
    style := Text_Style.{font = .BOLD, size = 14.5 * S, color = Desk.ink};
    lh := text_line_height(style) * 1.15;
    pad := 8 * S;
    text_r := Rect.{view.x + pad, view.y + pad * 0.6, view.w - 2 * pad, view.h - pad * 1.2};
    e := *w.edit;
    // Word Wrap off: lines as long as they are, the view following the caret sideways.
    wrap_w := ifx w.no_wrap then 1000000.0 else text_r.w;

    focused := active && desk.focus == w.id && !desk.modal && !menu_is_open();
    if focused && ui.time > w.opened_at {
        for k: 0..input.key_count - 1  if input.ctrl {
            if input.keys[k] == .S  notepad_save(w);
            if input.keys[k] == .N  desk_do(.NEW_NOTE_WINDOW, from = w.rect);
        }
        for k: 0..input.key_count - 1  if input.keys[k] == .F5  te_replace(e, time_date_text());
        te_keys(e, wrap_w, style);
        for k: 0..input.key_count - 1  if input.keys[k] == .MENU {
            lines := te_layout(e, wrap_w, style);
            li := te_line_of(lines, e.caret);
            menu_open(.TEXT, w.id, text_r.x - w.scroll_x + te_x_of(e, lines, e.caret, style), text_r.y + (li + 1) * lh - w.scroll);
        }
    }
    lines := te_layout(e, wrap_w, style);
    te_mouse(e, view, lines, text_r.x - w.scroll_x, text_r.y - w.scroll, lh, style);
    over := !ui.blocked && input.mouse_inside && contains(view, input.mouse_x, input.mouse_y);
    if over && input.wheel != 0  w.scroll -= input.wheel * 3 * lh;
    if over && input.right_released  menu_open(.TEXT, w.id, input.mouse_x, input.mouse_y);

    li := te_line_of(lines, e.caret);
    l := lines[li];
    w.scroll_line = li;
    w.scroll_column = count_codepoints(slice(te_line_text(e, l), 0, clamp(e.caret - l.start, 0, l.count)));
    total := lines.count * lh;
    max_scroll := max(0.0, total - text_r.h);
    if e.moved {
        cy := li * lh;
        if cy < w.scroll  w.scroll = cy;
        if cy + lh > w.scroll + text_r.h  w.scroll = cy + lh - text_r.h;
        if w.no_wrap {
            cx := te_x_of(e, lines, e.caret, style);
            if cx < w.scroll_x  w.scroll_x = max(0.0, cx - text_r.w * 0.25);
            if cx > w.scroll_x + text_r.w - 4 * S  w.scroll_x = cx - text_r.w * 0.75;
        } else w.scroll_x = 0;
        e.moved = false;
    }

    // The scrollbar: arrows, the dotted track and the thumb (dragged to scroll).
    sb := Rect.{view.x + view.w, view.y, sb_w, view.h};
    up := Rect.{sb.x, sb.y, sb_w, sb_w};
    down := Rect.{sb.x, sb.y + sb.h - sb_w, sb_w, sb_w};
    track := Rect.{sb.x, sb.y + sb_w, sb_w, sb.h - 2 * sb_w};
    draw_shape(.CHECKER, track, .{fill = rgb(0xFFFFFF), fill_bottom = rgb(0xD6DEE5), p1 = line_px});
    salt := hash_id(tprint("np%", w.id));
    for arrow: 0..1 {
        r := ifx arrow then down else up;
        clicked, a := interact(hash_id(ifx arrow then "down" else "up", salt), r, focusable = false);
        if clicked  w.scroll += (ifx arrow then 1.0 else -1.0) * lh;
        pressed := a.press.value > 0.5;
        draw_bevel(r, sunken = pressed);
        g := r.w * 0.22;
        cx, cy := rect_center(r);
        draw_shape(.TRIANGLE, .{cx - g + (ifx pressed then line_px else 0.0), cy - g * 0.6, 2 * g, 1.2 * g}, .{fill = Desk.ink, rotation = ifx arrow then 0.0 else PI});
    }
    if max_scroll > 0 {
        th := max(18 * S, track.h * text_r.h / total);
        id := hash_id("thumb", salt);
        w.scroll = clamp(w.scroll, 0, max_scroll);
        ty := track.y + (track.h - th) * w.scroll / max_scroll;
        thumb := Rect.{track.x, ty, sb_w, th};
        interact(id, thumb, focusable = false);
        if ui.active_id == id && input.mouse_down {
            if input.mouse_pressed  w.grab = input.mouse_y - ty;
            else w.scroll = (input.mouse_y - w.grab - track.y) / max(track.h - th, 1) * max_scroll;
        }
        draw_bevel(thumb);
    }
    w.scroll = clamp(w.scroll, 0, max_scroll);

    push_clip(view);
    te_draw(e, lines, text_r.x - w.scroll_x, text_r.y - w.scroll, lh, style, view, focused);
}
