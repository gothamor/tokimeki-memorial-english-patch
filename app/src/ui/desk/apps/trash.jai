// --- The Trash ---

draw_trash :: (w: *Desk_Win, body: Rect, active: bool) {
    S := ui_scale();
    draw_rect(body, Desk.face);
    salt := tprint("trash%", w.id);
    selected := find_item(w.selected);
    if selected && !selected.trashed { w.selected = 0; selected = null; }

    // The toolbar.
    bx := body.x + 8 * S;
    by := body.y + 7 * S;
    tool :: (label: string, enabled: bool) -> bool #expand {
        bw := text_width(label, Text_Style.{font = .BOLD, size = 13 * S}) + 26 * S;
        clicked := button(label, .{`bx, `by, bw, 28 * `S}, .GEL_SMALL, `salt, enabled = enabled);
        `bx += bw + 8 * `S;
        return clicked;
    }
    if tool("Restore", selected != null)  restore_item(selected);
    if tool("Delete", selected != null)  desk_do(.DELETE_FOR_GOOD, w.selected);
    if tool("Empty Trash", trash_count() > 0)  desk_do(.EMPTY_TRASH);

    // The items, as large icons on a white field.
    list := Rect.{body.x + 6 * S, body.y + 42 * S, body.w - 12 * S, body.h - 48 * S};
    draw_field(list, rgb(0xFFFFFF));
    items: [..] *Desk_Item;
    items.allocator = temp;
    for files.items  if it.trashed  array_add(*items, it);
    if !items.count {
        draw_text_centered("The Trash is empty.", list.x + list.w / 2, list.y + list.h / 2 - 10 * S, Text_Style.{font = .BOLD, size = 13 * S, color = Desk.ink_dim});
        return;
    }
    push_clip(inset(list, 2 * S));
    cell_w := 92 * S;
    cell_h := 82 * S;
    cols := max(1, cast(s64) ((list.w - 12 * S) / cell_w));
    m_x, m_y := input.mouse_x, input.mouse_y;
    over_list := !ui.blocked && input.mouse_inside && contains(list, m_x, m_y);
    if over_list && input.mouse_pressed  w.selected = 0;
    for it, i: items {
        cell := Rect.{list.x + 8 * S + (i % cols) * cell_w, list.y + 8 * S + (i / cols) * cell_h, cell_w, cell_h};
        cx := cell.x + cell.w / 2;
        hit := over_list && contains(cell, m_x, m_y);
        if hit && input.mouse_pressed {
            if w.selected == it.uid && ui.time - desk.last_click_time < 0.45  desk_open_window(.PROPERTIES, it.uid, cell);
            w.selected = it.uid;
            desk.last_click_time = ui.time;
        }
        if hit && input.right_released { w.selected = it.uid; menu_open(.TRASH_ITEM, it.uid, m_x, m_y); }
        draw_icon_glyph(item_icon(it), cx, cell.y + 4 * S, 34 * S);
        style := Text_Style.{font = .BOLD, size = 12 * S, color = Desk.ink};
        label := ellipsize_middle(item_label(it), cell.w - 8 * S, style);
        lw := text_width(label, style);
        ly := cell.y + 46 * S;
        if w.selected == it.uid {
            draw_rect(.{cx - lw / 2 - 3 * S, ly - 1 * S, lw + 6 * S, text_line_height(style) + 2 * S}, ifx active then Desk.aqua_dark else rgb(0xC9D3DD));
            if active  style.color = rgb(0xFFFFFF);
        }
        draw_text(label, cx - lw / 2, ly, style);
    }
    // Delete with the keyboard deletes the selected one for good (after asking).
    if active && desk.focus == w.id && !desk.modal && !menu_is_open() && ui.time > w.opened_at  for k: 0..input.key_count - 1 {
        if input.keys[k] == .DELETE && w.selected  desk_do(.DELETE_FOR_GOOD, w.selected);
        if input.keys[k] == .ENTER && w.selected  restore_item(find_item(w.selected));
    }
}
