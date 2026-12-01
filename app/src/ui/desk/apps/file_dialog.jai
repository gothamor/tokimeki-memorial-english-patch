// Open and Save As: Windows 95's common file dialogs, for Notepad. They
// browse the desktop's folders (Look in / Save in, with Up), list the
// folders and text documents there, and take a file name. While one is
// open it's the only window that takes the mouse and keys (with its
// messages: "not found", "replace it?").

file_dialog_open :: (note: *Desk_Win, save: bool) {
    for desk.wins  if it.kind == .FILE_DIALOG && !it.closed { desk_raise(it); desk.modal = it.id; return; }
    w := desk_new_window(.FILE_DIALOG);
    w.msg_target = note.id;
    w.dlg_save = save;
    w.edit.multiline = false;
    w.edit.max = 120;
    // It starts where the note is.
    it := find_item(note.item);
    w.loc_uid = ifx it && item_alive(it) then it.parent else 0;
    if save && it  te_set(*w.edit, it.name);
    te_select_all(*w.edit);
    w.home = desk_app_rect(w);
    desk.modal = w.id;
}

// A file dialog takes the keyboard back after its own message box.
file_dialog_modal :: () {
    if desk.modal  return;
    for desk.wins  if it.kind == .FILE_DIALOG && !it.closed { desk.modal = it.id; desk_raise(it); return; }
}

draw_file_dialog :: (w: *Desk_Win, body: Rect) {
    S := ui_scale();
    note := desk_find(w.msg_target);
    if !note { file_dialog_close(w); return; }
    f := find_item(w.loc_uid);
    if w.loc_uid && (!f || !item_alive(f))  w.loc_uid = 0;
    draw_rect(body, Desk.face);
    label_style := Text_Style.{font = .BOLD, size = 12.5 * S, color = Desk.ink};
    salt := hash_id(tprint("fd%", w.id));
    m_x, m_y := input.mouse_x, input.mouse_y;
    live := desk.modal == w.id && !menu_is_open();

    // Look in: the folder, and Up.
    x := body.x + 12 * S;
    y := body.y + 12 * S;
    draw_text(ifx w.dlg_save then "Save in:" else "Look in:", x, y + 5 * S, label_style);
    field := Rect.{x + 72 * S, y, body.w - 72 * S - 24 * S - 40 * S, 26 * S};
    draw_field(field, rgb(0xFFFFFF));
    draw_icon_glyph(.FOLDER, field.x + 13 * S, field.y + 4 * S, 17 * S);
    where := ifx w.loc_uid then tprint("Desktop\\%", replace(relative_path(w.loc_uid), "/", "\\",, temp)) else "Desktop";
    draw_text(ellipsize_middle(where, field.w - 36 * S, label_style), field.x + 26 * S, field.y + (field.h - text_line_height(label_style)) / 2, label_style);
    up := Rect.{field.x + field.w + 8 * S, y, 30 * S, 26 * S};
    {
        clicked, a := interact(hash_id("up", salt), ifx w.loc_uid then up else Rect.{}, focusable = false);
        draw_bevel(up, sunken = a.press.value > 0.5);
        old := global_alpha;
        if !w.loc_uid  global_alpha *= 0.4;
        draw_icon_glyph(.UP, up.x + up.w / 2, up.y + 4 * S, 18 * S);
        global_alpha = old;
        if clicked { f := find_item(w.loc_uid); w.loc_uid = ifx f then f.parent else 0; w.selected = 0; w.scroll = 0; }
    }
    y += 36 * S;

    // The folders and text documents here, as a list (in columns).
    list := Rect.{x, y, body.w - 24 * S, body.h - (y - body.y) - 112 * S};
    draw_field(list, rgb(0xFFFFFF));
    entries: [..] *Desk_Item;
    entries.allocator = temp;
    for folder_children(w.loc_uid)  if it.kind == .FOLDER || it.kind == .NOTE  array_add(*entries, it);
    quick_sort(entries, (a: *Desk_Item, b: *Desk_Item) -> s64 {
        if a.kind != b.kind  return ifx a.kind == .FOLDER then -1 else 1;
        return compare_nocase(a.name, b.name);
    });
    row_h := 22 * S;
    col_w := 180 * S;
    inner := inset(list, 4 * S);
    rows := max(1, cast(s64) (inner.h / row_h));
    accept := false;
    {
        push_clip(inner);
        for it, i: entries {
            r := Rect.{inner.x + (i / rows) * col_w, inner.y + (i % rows) * row_h, col_w - 6 * S, row_h};
            selected := w.selected == it.uid;
            hit := live && contains(r, m_x, m_y) && contains(inner, m_x, m_y);
            if hit && input.mouse_pressed {
                double := w.selected == it.uid && ui.time - desk.last_click_time < files.display.double_click;
                w.selected = it.uid;
                desk.last_click_time = ui.time;
                if it.kind == .NOTE  { te_set(*w.edit, it.name); te_select_all(*w.edit); }
                if double {
                    if it.kind == .FOLDER { w.loc_uid = it.uid; w.selected = 0; break; }
                    accept = true;
                }
            }
            draw_icon_glyph(item_icon(it), r.x + 10 * S, r.y + (r.h - 16 * S) / 2, 16 * S);
            text := ellipsize_middle(it.name, r.w - 28 * S, label_style);
            s := label_style;
            if selected {
                draw_rect(.{r.x + 21 * S, r.y + 2 * S, text_width(text, s) + 6 * S, r.h - 4 * S}, Desk.aqua_dark);
                s.color = rgb(0xFFFFFF);
            }
            draw_text(text, r.x + 24 * S, r.y + (r.h - text_line_height(s)) / 2, s);
        }
    }
    if !entries.count  draw_text_centered("(No text documents here)", list.x + list.w / 2, list.y + 16 * S, Text_Style.{font = .BOLD, size = 12.5 * S, color = Desk.ink_dim});
    y = list.y + list.h + 12 * S;

    // File name, and the type.
    draw_text("File name:", x, y + 5 * S, label_style);
    name_box := Rect.{x + 96 * S, y, body.w - 96 * S - 24 * S - 104 * S, 26 * S};
    draw_field(name_box, rgb(0xFFFFFF));
    e := *w.edit;
    lh := text_line_height(label_style);
    lines := te_layout(e, 10000 * S, label_style);
    te_mouse(e, name_box, lines, name_box.x + 6 * S, name_box.y + (name_box.h - lh) / 2, lh, label_style);
    if live && ui.time > w.opened_at {
        r := te_keys(e, 10000 * S, label_style);
        if r.enter  accept = true;
        if r.escape { file_dialog_close(w); return; }
    }
    {
        push_clip(inset(name_box, 2 * S));
        te_draw(e, te_layout(e, 10000 * S, label_style), name_box.x + 6 * S, name_box.y + (name_box.h - lh) / 2, lh, label_style, name_box, focused = live);
    }
    bw := 92 * S;
    ok := Rect.{body.x + body.w - 12 * S - bw, y, bw, 28 * S};
    if button(ifx w.dlg_save then "Save" else "Open", ok, .GEL_SMALL, tprint("fd%", w.id))  accept = true;
    y += 36 * S;
    draw_text("Files of type:", x, y + 5 * S, label_style);
    type_box := Rect.{name_box.x, y, name_box.w, 26 * S};
    draw_bevel(type_box, sunken = true, face = Desk.face);
    draw_text("Text Documents (*.txt)", type_box.x + 6 * S, type_box.y + (type_box.h - lh) / 2, label_style);
    cancel := Rect.{ok.x, y, bw, 28 * S};
    if button("Cancel", cancel, .GEL_SMALL, tprint("fd%", w.id)) { file_dialog_close(w); return; }

    if accept  file_dialog_accept(w);
}

file_dialog_close :: (w: *Desk_Win) {
    w.closed = true;
    if desk.modal == w.id  desk.modal = 0;
    note := desk_find(w.msg_target);
    if note { desk_raise(note); desk.focus = note.id; }
}

// Open, or Save: the name typed (or a folder's: then it goes in).
file_dialog_accept :: (w: *Desk_Win) {
    name := trim(te_string(*w.edit));
    if !name.count  return;
    for folder_children(w.loc_uid)  if it.kind == .FOLDER && equal_nocase(it.name, name) {
        w.loc_uid = it.uid;
        w.selected = 0;
        te_set(*w.edit, "");
        return;
    }
    title := ifx w.dlg_save then "Save As" else "Open";
    for c: cast([] u8) name  if c < 32 || array_find(cast([] u8) "\\/:*?\"<>|", c) {
        desk_message(.ERROR, title, "A file name can't contain any of the following characters:\n\\ / : * ? \" < > |");
        return;
    }
    if !ends_with_nocase(name, ".txt")  name = tprint("%.txt", name);
    existing: *Desk_Item;
    for folder_children(w.loc_uid)  if it.kind == .NOTE && equal_nocase(it.name, name)  existing = it;
    note := desk_find(w.msg_target);
    if !w.dlg_save {
        if !existing { desk_message(.ERROR, title, tprint("%\nFile not found.\nCheck the file name and try again.", name)); return; }
        file_dialog_close(w);
        open_item(existing, ifx note then note.rect else Rect.{});
        return;
    }
    if existing && note && existing.uid == note.item { file_dialog_close(w); notepad_save(note); return; }
    if existing { desk_message(.REPLACE_FILE, title, tprint("% already exists.\nDo you want to replace it?", name), w.id); return; }
    file_dialog_save(w, name, null);
}

// Save As: the note's text written to the new file (or over `replace`),
// and the Notepad now shows that one.
file_dialog_save :: (w: *Desk_Win, name: string, replace: *Desk_Item) {
    note := desk_find(w.msg_target);
    if !note { file_dialog_close(w); return; }
    target := replace;
    if !target {
        if files.folder.count && !write_entire_file(path_combine(folder_path(w.loc_uid), name), "") {
            desk_message(.ERROR, "Save As", tprint("Couldn't create %.", name));
            return;
        }
        target = new_item(.NOTE, name, w.loc_uid);
        if w.loc_uid == 0 {
            a := desk_area();
            col, row := nearest_free_cell(a.x + a.w, a.y + a.h * 0.6);
            place_at_cell(target, col, row);
        }
        files_changed();
    }
    note.item = target.uid;
    notepad_save(note);
    note_opened(target);
    file_dialog_close(w);
}

// "Replace it?" answered Yes.
file_dialog_replace :: (w: *Desk_Win) {
    name := trim(te_string(*w.edit));
    if !ends_with_nocase(name, ".txt")  name = tprint("%.txt", name);
    for folder_children(w.loc_uid)  if it.kind == .NOTE && equal_nocase(it.name, name) { file_dialog_save(w, it.name, it); return; }
    file_dialog_save(w, name, null);
}
