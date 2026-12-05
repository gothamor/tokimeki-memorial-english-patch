// The desktop's icons: selecting, dragging, opening, renaming in place,
// and the keys of the desktop.

// --- Icons ---

icon_position :: (it: *Desk_Item) -> cx: float, top: float {
    cx, top := place_position(it.place);
    return cx, top;
}

// Where a place is on screen (kept inside the desktop).
place_position :: (p: Icon_Place) -> cx: float, top: float {
    S := ui_scale();
    a := desk_area();
    cx := ifx p.right then window_w - p.x * S else a.x + (p.x - STRIP_WIDTH) * S;
    top := ifx p.bottom then a.y + a.h - p.y * S else p.y * S;
    lo_x, hi_x, lo_y, hi_y := icon_bounds();
    return clamp(cx, lo_x, hi_x), clamp(top, lo_y, hi_y);
}

// How far an icon's center and top may go: its cell stays on the desktop.
icon_bounds :: () -> lo_x: float, hi_x: float, lo_y: float, hi_y: float {
    S := ui_scale();
    a := desk_area();
    return a.x + ICON_CELL_W * S / 2, a.x + a.w - ICON_CELL_W * S / 2, a.y + 4 * S, a.y + a.h - ICON_CELL_H * S;
}

// Keeps an icon's distance from the nearer edges, so it stays put when the
// window is resized.
set_icon_position :: (it: *Desk_Item, cx: float, top: float) {
    S := ui_scale();
    a := desk_area();
    p: Icon_Place;
    p.right = cx > window_w / 2.0;
    p.bottom = top > a.y + a.h / 2;
    p.x = ifx p.right then (window_w - cx) / S else (cx - a.x) / S + STRIP_WIDTH;
    p.y = ifx p.bottom then (a.y + a.h - top) / S else top / S;
    p.set = true;
    it.place = p;
}

icon_cell :: (cx: float, top: float) -> Rect {
    S := ui_scale();
    return .{cx - ICON_CELL_W * S / 2, top, ICON_CELL_W * S, ICON_CELL_H * S};
}

// The icons: click to select (Ctrl+click adds), double-click to open, drag
// to move (all the selected ones; onto the Trash to delete), a rubber band
// on the bare desktop to select several; right-click for a menu. With the
// desktop's keyboard: Delete, F2 (rename), Enter (open), Ctrl+A, the menu key.
draw_desktop_icons :: () {
    S := ui_scale();
    files_load();
    reflow_icons();
    m_x, m_y := input.mouse_x, input.mouse_y;
    live := desk_interactive() && !menu_is_open() && !desk.modal && !ui.blocked && input.mouse_inside;
    covered := desk_covered(m_x, m_y);
    on_desk := contains(desk_area(), m_x, m_y) && !covered;

    hover: *Desk_Item;
    if live && on_desk  for files.items {
        if !item_on_desk(it)  continue;
        cx, top := icon_position(it);
        if contains(icon_cell(cx, top), m_x, m_y)  hover = it;
    }
    hover_uid := ifx hover then hover.uid else 0;
    if hover_uid != desk.hover_item { desk.hover_item = hover_uid; desk.hover_since = ui.time; }

    // The rename field takes clicks inside it; a click elsewhere ends it.
    renaming := find_item(desk.renaming);
    in_rename := renaming && contains(desk.rename_box, m_x, m_y);
    if renaming && live && (input.mouse_pressed || input.right_pressed) && !in_rename  commit_rename();

    if live && on_desk && input.mouse_pressed && !in_rename {
        if hover {
            double := desk.last_click_item == hover.uid && ui.time - desk.last_click_time < files.display.double_click;
            if input.ctrl  hover.selected = !hover.selected;
            else if !hover.selected { deselect_all(); hover.selected = true; }
            if double {
                desk.last_click_item = 0;
                cx, top := icon_position(hover);
                for files.items  if it.selected && item_on_desk(it) { ix, itop := icon_position(it); open_item(it, .{ix - 17 * S, itop + 3 * S, 34 * S, 34 * S}); }
            } else {
                desk.last_click_item = hover.uid;
                desk.last_click_time = ui.time;
                desk.pressed_item = ifx hover.selected then hover.uid else 0;   // (a Ctrl+click that unselected it drags nothing)
                desk.press_at = .{m_x, m_y};
            }
        } else {
            if !input.ctrl  deselect_all();
            desk.band = true;
            desk.band_from = .{m_x, m_y};
            desk.last_click_item = 0;
        }
    }
    if live && on_desk && input.right_released && !in_rename {
        if hover {
            if !hover.selected { deselect_all(); hover.selected = true; }
            menu_open(.ICON, hover.uid, m_x, m_y);
        } else {
            deselect_all();
            menu_open(.DESKTOP, 0, m_x, m_y);
        }
    }

    // Dragging the selected icons: each is placed at where it started plus
    // how far the mouse has gone, the whole group kept on the desktop, so
    // the icons keep their places around each other. Esc puts them back.
    cancelled := false;
    if desk.pressed_item {
        end_drag :: () {
            desk.pressed_item = 0;
            desk.dragging = false;
            desk.drop_trash = false;
            desk.drop_folder = 0;
        }
        escape := false;
        for k: 0..input.key_count - 1  if input.keys[k] == .ESCAPE  escape = true;
        if desk.dragging && escape {
            for files.items  if it.selected && item_on_desk(it)  it.place = it.before_drag;
            end_drag();
            cancelled = true;
        } else if !input.mouse_down || !desk_interactive() {
            if desk.dragging  drop_icons();
            end_drag();
        } else {
            if !desk.dragging && abs(m_x - desk.press_at.x) + abs(m_y - desk.press_at.y) > 5 * S {
                desk.dragging = true;
                for files.items  if it.selected && item_on_desk(it)  it.before_drag = it.place;
            }
            if desk.dragging {
                dx, dy := m_x - desk.press_at.x, m_y - desk.press_at.y;
                lo_x, hi_x, lo_y, hi_y := icon_bounds();
                min_x, max_x, min_y, max_y := FLOAT32_MAX, -FLOAT32_MAX, FLOAT32_MAX, -FLOAT32_MAX;
                for files.items  if it.selected && item_on_desk(it) {
                    cx, top := place_position(it.before_drag);
                    min_x = min(min_x, cx); max_x = max(max_x, cx);
                    min_y = min(min_y, top); max_y = max(max_y, top);
                }
                dx = max(min(dx, hi_x - max_x), lo_x - min_x);
                dy = max(min(dy, hi_y - max_y), lo_y - min_y);
                for files.items  if it.selected && item_on_desk(it) {
                    cx, top := place_position(it.before_drag);
                    set_icon_position(it, cx + dx, top + dy);
                }
                desk.drop_trash = false;
                desk.drop_folder = 0;
                if !covered  for files.items  if (it.kind == .TRASH || it.kind == .FOLDER) && item_on_desk(it) && !it.selected {
                    cx, top := icon_position(it);
                    if !contains(icon_cell(cx, top), m_x, m_y)  continue;
                    if it.kind == .TRASH  desk.drop_trash = true;
                    else desk.drop_folder = it.uid;
                }
            }
        }
    }

    // The rubber band.
    band: Rect;
    if desk.band {
        x0, y0 := min(desk.band_from.x, m_x), min(desk.band_from.y, m_y);
        band = .{x0, y0, abs(m_x - desk.band_from.x), abs(m_y - desk.band_from.y)};
        if !input.mouse_down  desk.band = false;
        else if band.w + band.h > 3 * S  for files.items  if item_on_desk(it) {
            cx, top := icon_position(it);
            c := icon_cell(cx, top);
            it.selected = c.x < band.x + band.w && c.x + c.w > band.x && c.y < band.y + band.h && c.y + c.h > band.y;
        }
    }

    if desk.drag.active && on_desk && !desk.modal {
        under: *Desk_Item;
        for files.items  if item_on_desk(it) && !being_dragged(it) {
            cx, top := icon_position(it);
            if contains(icon_cell(cx, top), m_x, m_y)  under = it;
        }
        if under && under.kind == .TRASH  drag_target(0, 0, trash = true);
        else if under && under.kind == .FOLDER  drag_target(0, under.uid);
        else drag_target(0, 0);
    }

    if desk.focus == 0 && desk_interactive() && !menu_is_open() && !desk.modal && !cancelled  desktop_keys();

    // Drawn: the icons (the dragged ones last), the band.
    for files.items  if item_on_desk(it) && !(desk.dragging && it.selected) {
        cx, top := icon_position(it);
        target := desk.drag.valid && desk.drag.window == 0 && ((desk.drag.trash && it.kind == .TRASH) || (!desk.drag.trash && desk.drag.folder == it.uid));
        draw_desk_icon(cx, top, it, hovered = it == hover || target || (desk.drop_trash && it.kind == .TRASH) || desk.drop_folder == it.uid);
    }
    if desk.dragging  for files.items  if item_on_desk(it) && it.selected {
        cx, top := icon_position(it);
        draw_desk_icon(cx, top, it, hovered = false, ghost = true);
    }
    if desk.band && band.w + band.h > 3 * S
        draw_shape(.DASHED, band, .{fill = rgb(0xFFFFFF, 0.08), border = 1 * S, border_color = rgb(0xFFFFFF, 0.95), p1 = 3 * S});

    if hover && !desk.dragging && !desk.pressed_item && ui.time - desk.hover_since > 0.7 && !renaming {
        tip := item_tooltip(hover);
        if tip.count { desk.tip = tip; desk.tip_x = m_x; desk.tip_y = m_y + 22 * S; }
    }
}

// Dropped: on the Trash, they go to the Trash; anywhere else they snap to
// the grid (or the icons are arranged again, with Auto Arrange).
drop_icons :: () {
    uids: [..] s64;
    uids.allocator = temp;
    for files.items  if it.selected && item_on_desk(it)  array_add(*uids, it.uid);
    back_where_they_were :: () { for files.items  if it.selected && item_on_desk(it)  it.place = it.before_drag; }
    under := desk_window_under(input.mouse_x, input.mouse_y);
    into := 0;
    if desk.drop_folder  into = desk.drop_folder;
    else if desk.drag.last_valid && desk.drag.last_window && desk.drag.last_window == desk.owner && !desk.drag.last_trash  into = -1;
    if desk.drop_trash || (under && under.kind == .TRASH) || (desk.drag.last_valid && desk.drag.last_trash && desk.drag.last_window == desk.owner && desk.owner > 0) {
        back_where_they_were();   // Undo puts them back there; what can't go in the Trash stays there
        n := trash_selected();
        if !n  nat_say("Those can't go in the Trash. They're part of the computer!", important = true);
    } else if into {
        // Into a folder (its icon, or a folder window): files go, the rest stay where they were.
        back_where_they_were();
        folder := ifx into > 0 then into else desk.drag.last_folder;
        if input.ctrl  copy_items(uids, folder);
        else {
            n := move_items(uids, folder);
            if !n  nat_say("Only files and folders go in folders. The rest belong on the desktop!", important = true);
        }
    } else if under {
        back_where_they_were();   // dropped on a window that takes nothing
    } else if files.display.auto_arrange {
        arrange_icons(by_type = false, keep_order = true);
    } else {
        snap_dropped_icons();
    }
    files_changed();
}

// The dropped icons onto the grid, as a group: the one that was grabbed
// goes to its nearest cell and the rest move by the same amount (they were
// on the grid, so they land on it too). One that would land on another icon
// takes the nearest free cell. The dropped icons not snapped yet aren't in
// the way: earlier, each one avoided the others' unsnapped places, so a
// column dragged by half a cell pushed itself sideways.
snap_dropped_icons :: () {
    S := ui_scale();
    Pending :: struct { it: *Desk_Item; d: float; }
    list: [..] Pending;
    list.allocator = temp;
    lead := find_item(desk.pressed_item);
    for files.items  if it.selected && item_on_desk(it) {
        array_add(*list, .{it, 0});
        if !lead || !lead.selected || !item_on_desk(lead)  lead = it;
    }
    if !list.count  return;
    lx, ltop := icon_position(lead);
    lc, lr := cell_of(lx, ltop);
    gx, gy := cell_position(lc, lr);
    dx, dy := gx - lx, gy - ltop;
    // Nearest the grabbed one first, so the group settles around it.
    for *list { x, t := icon_position(it.it); it.d = (x - lx) * (x - lx) + (t - ltop) * (t - ltop); }
    quick_sort(list, (a: Pending, b: Pending) -> s64 { return ifx a.d < b.d then -1 else ifx a.d > b.d then 1 else 0; });
    pending: [..] *Desk_Item;
    pending.allocator = temp;
    for list  array_add(*pending, it.it);
    // The targets first (where each would land), then the places: an icon
    // placed moves, so its target must be taken before it does.
    targets: [..] Vector2;
    targets.allocator = temp;
    for pending { cx, top := icon_position(it); array_add(*targets, .{cx + dx, top + dy}); }
    for it, i: list {
        array_ordered_remove_by_index(*pending, 0);
        t := targets[i];
        col, row := cell_of(t.x, t.y);
        if !cell_free(col, row, it.it, pending)  col, row = nearest_free_cell(t.x, t.y + 30 * S, it.it, pending);
        place_at_cell(it.it, col, row);
    }
}

desktop_keys :: () {
    for k: 0..input.key_count - 1 {
        key := input.keys[k];
        if desk.renaming  return;
        if key == {
          case .DELETE; if selection_count()  trash_selected();
          case .F2;
            for files.items  if it.selected && item_on_desk(it) && item_renamable(it) && selection_count() == 1  start_rename(it);
          case .ENTER;
            for files.items  if it.selected && item_on_desk(it)  open_item(it, .{});
          case .A; if input.ctrl  desk_do(.SELECT_ALL);
          case .Z; if input.ctrl  undo_last();
          case .C; if input.ctrl  desk_do(.COPY);
          case .X; if input.ctrl  desk_do(.CUT);
          case .V; if input.ctrl  desk_do(.PASTE);
          case .F5; files_refresh();
          case .MENU;
            first: *Desk_Item;
            for files.items  if it.selected && item_on_desk(it) { first = it; break; }
            if first { cx, top := icon_position(first); menu_open(.ICON, first.uid, cx, top + 40 * ui_scale()); }
            else { a := desk_area(); menu_open(.DESKTOP, 0, a.x + a.w / 2, a.y + a.h / 2); }
          case .ESCAPE; deselect_all();
          case .LEFT;  select_toward(-1, 0);
          case .RIGHT; select_toward(1, 0);
          case .UP;    select_toward(0, -1);
          case .DOWN;  select_toward(0, 1);
        }
    }
    // Typing selects the icon whose name starts with what's typed (the
    // letters typed within a second make up the name).
    if input.text_count && !input.ctrl {
        if ui.time - desk.type_time > 1  desk.type_len = 0;
        desk.type_time = ui.time;
        for i: 0..input.text_count - 1  if desk.type_len < desk.typed.count { desk.typed[desk.type_len] = input.text[i]; desk.type_len += 1; }
        prefix := string.{desk.type_len, desk.typed.data};
        // The same letter again goes to the next icon starting with it.
        same := true;
        for i: 1..desk.type_len - 1  if desk.typed[i] != desk.typed[0]  same = false;
        if same  prefix = slice(prefix, 0, 1);
        list := icons_in_reading_order();
        current := -1;
        for list  if it.selected  current = it_index;
        start := ifx same then current + 1 else max(current, 0);   // a longer name may still be the one selected
        for k: 0..list.count - 1 {
            i := (start + k) % list.count;
            if begins_with_nocase(item_label(list[i]), prefix) {
                deselect_all();
                list[i].selected = true;
                break;
            }
        }
    }
}

// The icons left to right, top to bottom (as they're read).
icons_in_reading_order :: () -> [..] *Desk_Item {
    list: [..] *Desk_Item;
    list.allocator = temp;
    for files.items  if item_on_desk(it)  array_add(*list, it);
    quick_sort(list, (a: *Desk_Item, b: *Desk_Item) -> s64 {
        ax, at := icon_position(a);
        bx, bt := icon_position(b);
        if abs(at - bt) > 20  return ifx at < bt then -1 else 1;
        return ifx ax < bx then -1 else ifx ax > bx then 1 else 0;
    });
    return list;
}

// The arrow keys: the nearest icon that way (from the selected one, or the first).
select_toward :: (dx: float, dy: float) {
    current: *Desk_Item;
    for files.items  if it.selected && item_on_desk(it) { current = it; break; }
    if !current {
        list := icons_in_reading_order();
        if list.count { list[0].selected = true; }
        return;
    }
    cx, ct := icon_position(current);
    best: *Desk_Item;
    best_d := FLOAT32_MAX;
    for files.items {
        if it == current || !item_on_desk(it)  continue;
        x, t := icon_position(it);
        along := (x - cx) * dx + (t - ct) * dy;
        if along < 10  continue;
        across := abs((x - cx) * dy) + abs((t - ct) * dx);
        d := along + across * 2;
        if d < best_d { best_d = d; best = it; }
    }
    if best { deselect_all(); best.selected = true; }
}

// When the desktop gets smaller, icons pushed onto the same spot move to
// free ones (as Windows lines them up again).
reflow_icons :: () {
    a := desk_area();
    if a.w == desk.last_area.w && a.h == desk.last_area.h  return;
    desk.last_area = a;
    if a.w < 300 || a.h < 200  return;
    S := ui_scale();
    kept: [..] *Desk_Item;
    kept.allocator = temp;
    for files.items {
        if !item_on_desk(it) || !it.place.set  continue;
        cx, top := icon_position(it);
        clash := false;
        for other: kept {
            ox, otop := icon_position(other);
            if abs(ox - cx) < GRID_X * S * 0.75 && abs(otop - top) < GRID_Y * S * 0.75  clash = true;
        }
        if clash {
            col, row := nearest_free_cell(cx, top + 30 * S, except = it);
            place_at_cell(it, col, row);
        }
        array_add(*kept, it);
    }
}

// --- Renaming a note, in place ---

start_rename :: (it: *Desk_Item, in_window := 0) {
    desk.renaming = it.uid;
    desk.rename_window = in_window;
    desk.rename_from = ui.time;
    desk.rename.multiline = false;
    desk.rename.max = 120;
    te_set(*desk.rename, it.name);
    dot := find_index_from_right(it.name, #char ".");
    stem := ifx it.kind != .FOLDER && dot > 0 then dot else it.name.count;
    te_select(*desk.rename, 0, stem);   // the name without its extension, as Windows does
    desk.focus = in_window;
}

commit_rename :: () {
    it := find_item(desk.renaming);
    desk.renaming = 0;
    if !it  return;
    flush_item_windows(it.uid);
    error := rename_item(it, te_string(*desk.rename));
    if error.count {
        desk_message(.ERROR, "Error Renaming File", error);
        desk.renaming = it.uid;   // back to renaming once it's answered
    }
}

cancel_rename :: () { desk.renaming = 0; }

draw_desk_icon :: (cx: float, top: float, it: *Desk_Item, hovered: bool, ghost := false) {
    S := ui_scale();
    selected := it.selected && desk_interactive();
    size := 34 * S;
    old_alpha := global_alpha;
    defer global_alpha = old_alpha;
    if ghost  global_alpha *= 0.65;
    if hovered && !selected  draw_rect(icon_cell(cx, top), rgb(0xFFFFFF, 0.14), 4 * S, border = 1 * S, border_color = rgb(0xFFFFFF, 0.3));
    draw_icon_glyph(item_icon(it), cx, top + 3 * S, size);
    if item_shortcut(it)  draw_shortcut_arrow(cx - size / 2, top + 3 * S + size - 11 * S, 11 * S);
    if selected  draw_rect(.{cx - size / 2 - 2 * S, top + 1 * S, size + 4 * S, size + 4 * S}, rgb(0x1A66A8, 0.38), 3 * S);

    style := Text_Style.{font = .BOLD, size = 11.5 * S, color = rgb(0xFFFFFF)};
    ty := top + size + 9 * S;
    lh := text_line_height(style);

    // The rename field, in place of the label.
    if desk.renaming == it.uid && !desk.rename_window && !ghost {
        draw_rename_field(it, cx, ty, style);
        return;
    }

    // The label, wrapped onto two lines at most.
    max_w := ICON_CELL_W * S - 6 * S;
    lines := wrap_text(item_label(it), max_w, style);
    if lines.count > 2  lines.count = 2;
    if selected {
        w := 0.0;
        for lines  w = max(w, min(text_width(it, style), max_w));
        r := Rect.{cx - w / 2 - 3 * S, ty - 1 * S, w + 6 * S, lh * lines.count + 2 * S};
        draw_rect(r, Desk.aqua_dark);
        if desk.focus == 0  draw_shape(.DASHED, inset(r, -1 * S), .{fill = TRANSPARENT, border = 1 * S, border_color = rgb(0xFFFFFF, 0.8), p1 = 3 * S});
    }
    for lines {
        text := ellipsize_middle(it, max_w, style);
        w := text_width(text, style);
        y := ty + it_index * lh;
        if !selected {
            shadow := style;
            shadow.color = rgb(0x0B3440, 0.75);
            draw_text(text, cx - w / 2 + 1 * S, y + 1 * S, shadow);
        }
        draw_text(text, cx - w / 2, y, style);
    }
}
