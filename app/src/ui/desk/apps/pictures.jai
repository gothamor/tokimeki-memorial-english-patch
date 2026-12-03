// The desktop's Image Viewer: the game's pictures, decoded off the disc
// after a patch or a build (pictures/extract.jai) into PNG files in
// %LOCALAPPDATA%\TokimekiPatcher\Pictures (pictures/library.jai).
//
// Browsing: the categories at the left, thumbnails at the right (made on a
// worker, pictures/viewer.jai). A double click (or Enter) shows a picture:
// fitted to the window, or zoomed with the wheel, + and -, and dragged
// around; its pixels stay square unless View > Smooth is on. Left and
// Right go through the category, Backspace goes back to the thumbnails.
// It also opens a PNG from the desktop's folders, and a BS or TIM picture
// straight off the disc from the CD-ROM's window.

Pictures_View :: struct {
    category:   s64 = -1;     // index into pictures.lib.categories; -1: all
    selected:   s64 = -1;     // index into pictures.lib.entries
    viewing:    bool;         // a picture, rather than the thumbnails

    shown:      s64 = -1;     // the entry being shown; -2: a picture from elsewhere
    other_path: string;       // heap: that picture (a PNG, or a path on the disc)
    other_disc: string;       // heap: its disc, when it's on the disc
    load:       *Picture_Load_Task;
    load_for:   s64 = -1;
    image:      s32;          // the shown picture's texture
    image_w, image_h: s64;
    disc_pixels: [] u8;       // heap: a picture read off the disc (for Copy to Desktop)
    error:      string;       // heap: why it can't be shown

    zoom:       float;        // 0: fitted to the window; else picture pixels per logical pixel
    pan_x, pan_y: float;
    grab_x, grab_y: float;
    smooth:     bool;

    grid_scroll, grid_grab: float;
    last_click: s64 = -1;
    last_click_time: float;
    reveal:     bool;         // scroll the selection into view
}

pictures_view_free :: (st: *Pictures_View) {
    if !st  return;
    pictures_view_unload(st);
    free(st.other_path);
    free(st.other_disc);
    free(st);
}

// The library changed (a new copy): back to the thumbnails.
pictures_view_reset :: (st: *Pictures_View) {
    pictures_view_unload(st);
    st.category = -1;
    st.selected = -1;
    st.viewing = false;
    st.shown = -1;
    st.grid_scroll = 0;
}

pictures_view_unload :: (st: *Pictures_View) {
    if st.load { while !task_finished(st.load)  sleep_milliseconds(1); free_picture_load(st.load); st.load = null; }
    if st.image  renderer_free_image(st.image);
    st.image = 0;
    st.image_w, st.image_h = 0, 0;
    array_free(st.disc_pixels);
    st.disc_pixels = .[];
    free(st.error);
    st.error = "";
}

// The viewer, opened from its icon, the Start menu or Run.
open_image_viewer :: (from := Rect.{}) -> *Desk_Win {
    w := desk_open_window(.IMAGE_VIEWER, from = from);
    if !w.pics  w.pics = New(Pictures_View);
    if !pictures.lib.loaded  picture_library_load(*pictures.lib);
    return w;
}

// A picture from elsewhere: a PNG on the desktop, or a file on the disc.
open_image_viewer_on :: (path: string, disc := "", from := Rect.{}) {
    w := open_image_viewer(from);
    st := w.pics;
    pictures_view_unload(st);
    free(st.other_path);
    free(st.other_disc);
    st.other_path = copy_string(path);
    st.other_disc = copy_string(disc);
    st.shown = -2;
    st.viewing = true;
    st.zoom = 0;
    st.pan_x, st.pan_y = 0, 0;
}

pictures_window_closed :: (w: *Desk_Win) {
    pictures_view_free(w.pics);
    w.pics = null;
    thumbs_reset(*pictures.thumbs);   // made again next time
}

pictures_window_title :: (w: *Desk_Win) -> string {
    st := w.pics;
    if st && st.viewing {
        name := pictures_shown_name(st);
        if name.count  return tprint("% - Image Viewer", name);
    }
    return "Image Viewer";
}

pictures_window_status :: (w: *Desk_Win) -> string, string {
    st := w.pics;
    lib := *pictures.lib;
    if pictures.extract  return tprint("Extracting the pictures from the disc... %1%2", cast(s64) (pictures_extract_fraction(pictures.extract) * 100), "%"), "";
    if !st  return "", "";
    if st.viewing {
        left := pictures_shown_name(st);
        if st.image_w  left = tprint("%  ·  % × % pixels", left, st.image_w, st.image_h);
        right := "";
        if st.shown >= 0 && st.shown < lib.entries.count {
            list := pictures_in_category(st);
            n := index_in(list, st.shown);
            right = tprint("% of %", n + 1, list.count);
        } else if st.other_disc.count  right = "On the disc";
        return left, right;
    }
    if !lib.ok  return "No pictures yet", "";
    list := pictures_in_category(st);
    sel := ifx st.selected >= 0 && st.selected < lib.entries.count then lib.entries[st.selected].title else "";
    return tprint("% picture%", list.count, ifx list.count == 1 then "" else "s"), sel;
}

pictures_shown_name :: (st: *Pictures_View) -> string {
    if st.shown == -2  return path_name(st.other_path);
    if st.shown >= 0 && st.shown < pictures.lib.entries.count  return pictures.lib.entries[st.shown].title;
    return "";
}

// The entries of the chosen category, in order.
pictures_in_category :: (st: *Pictures_View) -> [..] s64 {
    list: [..] s64;
    list.allocator = temp;
    lib := *pictures.lib;
    category := ifx st.category >= 0 && st.category < lib.categories.count then lib.categories[st.category] else "";
    for lib.entries  if !category.count || it.category == category  array_add(*list, it_index);
    return list;
}

pictures_show :: (st: *Pictures_View, index: s64) {
    if index < 0 || index >= pictures.lib.entries.count  return;
    if st.shown != index  pictures_view_unload(st);
    st.shown = index;
    st.selected = index;
    st.viewing = true;
    st.pan_x, st.pan_y = 0, 0;
}

pictures_step :: (w: *Desk_Win, delta: s64) {
    st := w.pics;
    if !st || st.shown < 0  return;
    list := pictures_in_category(st);
    n := index_in(list, st.shown);
    if n < 0 || !list.count  return;
    pictures_show(st, list[(n + delta + list.count) % list.count]);
}

pictures_to_list :: (w: *Desk_Win) {
    st := w.pics;
    if !st  return;
    if st.shown == -2 { pictures_view_unload(st); st.shown = -1; }
    st.viewing = false;
    st.reveal = true;
}

// The zoom shown, for the menus and the status bar.
pictures_zoom_now :: (w: *Desk_Win) -> float {
    st := w.pics;
    if !st || !st.image_w  return 1;
    if st.zoom > 0  return st.zoom;
    c := win_class(w.kind);
    area := pictures_picture_area(desk_body(ifx w.last.w > 0 then w.last else w.home, c.status, true));
    return pictures_fit_zoom(st, area);
}

pictures_set_zoom :: (w: *Desk_Win, zoom: float) {
    if w.pics  w.pics.zoom = clamp(zoom, 0.25, 16);
}

pictures_copy_to_desktop :: (w: *Desk_Win) {
    st := w.pics;
    if !st || !st.image  return;
    if !files.folder.count { desk_message(.ERROR, "Image Viewer", "There's no desktop folder to copy it to."); return; }
    name := tprint("%.png", path_strip_extension(pictures_shown_name(st)));
    target := path_combine(desktop_dir(), unique_name(0, name));
    ok: bool;
    if st.shown >= 0 && !st.other_disc.count {
        ok = copy_on_disk(picture_path(*pictures.lib, *pictures.lib.entries[st.shown]), target, false);
    } else if st.shown == -2 && !st.other_disc.count {
        ok = copy_on_disk(st.other_path, target, false);
    } else {
        // Straight from the disc: written from what's shown.
        ok = st.disc_pixels.count && write_png_rgba(target, st.image_w, st.image_h, st.disc_pixels);
    }
    if !ok { desk_message(.ERROR, "Image Viewer", tprint("Couldn't copy the picture to the desktop:\n%", target)); return; }
    files_refresh();
    nat_say(tprint("I put a copy of % on the desktop ♥", path_name(target)), important = true);
}

#scope_file

TOOLBAR_H :: 32.0;
PANE_W    :: 168.0;
CELL_W    :: 136.0;
CELL_H    :: 124.0;
THUMB_SHOW_W :: 120.0;   // logical pixels: a thumbnail cell's picture area
THUMB_SHOW_H :: 90.0;

#scope_export

pictures_picture_area :: (body: Rect) -> Rect {
    S := ui_scale();
    return .{body.x, body.y + TOOLBAR_H * S, body.w, body.h - TOOLBAR_H * S};
}

pictures_fit_zoom :: (st: *Pictures_View, area: Rect) -> float {
    S := ui_scale();
    if !st.image_w || !st.image_h  return 1;
    // In physical pixels: a whole number of them a picture pixel, so the
    // pixels stay even (unless smooth, or it has to shrink).
    room_w := area.w - 24 * S;
    room_h := area.h - 24 * S;
    z := min(room_w / st.image_w, room_h / st.image_h);
    if !st.smooth && z >= 1  z = floor(z);
    return max(z / S, 0.05);
}

// The PNG of the shown picture, or else of the selected thumbnail ("" for
// a picture read straight off the disc).
pictures_item_file :: (st: *Pictures_View) -> string {
    lib := *pictures.lib;
    if st.viewing && st.shown == -2  return ifx st.other_disc.count then "" else st.other_path;
    index := ifx st.viewing then st.shown else st.selected;
    if !lib.folder.count || index < 0 || index >= lib.entries.count  return "";
    return path_combine(lib.folder, lib.entries[index].file);
}

draw_image_viewer :: (w: *Desk_Win, body: Rect, active: bool) {
    S := ui_scale();
    if !w.pics  w.pics = New(Pictures_View);
    st := w.pics;
    lib := *pictures.lib;
    if !lib.loaded  picture_library_load(lib);
    draw_rect(body, Desk.face);
    salt := hash_id(tprint("pics%", w.id));
    focused := active && desk.focus == w.id && !desk.modal && !menu_is_open() && ui.time > w.opened_at;

    if !st.viewing && !lib.ok {
        draw_pictures_empty(body, salt);
        return;
    }

    // --- The toolbar.
    bar := Rect.{body.x, body.y, body.w, TOOLBAR_H * S};
    draw_rect(bar, Desk.face);
    line := max(1.0, floor(S));
    draw_etched(bar.x, bar.x + bar.w, bar.y + bar.h - 2 * line);
    bx := bar.x + 4 * S;
    tool :: (label: string, icon: Icon_Kind, enabled: bool) -> bool #expand {
        tw := toolbar_button_width(label);
        clicked := toolbar_button(.{`bx, `bar.y + 3 * `S, tw, `bar.h - 8 * `S}, label, icon, enabled, hash_id(label, `salt));
        `bx += tw + 2 * `S;
        return clicked;
    }
    can_step := st.viewing && st.shown >= 0;
    if tool("Thumbnails", .FOLDER, st.viewing && lib.ok)  pictures_to_list(w);
    bx += 6 * S;
    if arrow_tool(*bx, bar, "Previous", false, can_step, salt)  pictures_step(w, -1);
    if arrow_tool(*bx, bar, "Next", true, can_step, salt)  pictures_step(w, 1);
    // (Copy to Desktop is in the File menu only.)
    // At the right: the pictures' folder in Windows (the Finder on a Mac).
    {
        label := HOST_SHOW;
        tw := toolbar_button_width(label);
        r := Rect.{bar.x + bar.w - tw - 4 * S, bar.y + 3 * S, tw, bar.h - 8 * S};
        if r.x > bx + 8 * S {
            folder := media_folder(w);
            if toolbar_button(r, label, .FOLDER_TEAL, folder.count > 0, hash_id(label, salt))  open_folder(folder);
            if !ui.blocked && input.mouse_inside && contains(r, input.mouse_x, input.mouse_y) {
                desk.tip = tprint(HOST_SHOW_TIP, "pictures'");
                desk.tip_x = input.mouse_x; desk.tip_y = input.mouse_y + 22 * S;
            }
        }
    }

    area := pictures_picture_area(body);
    if st.viewing  draw_picture_view(w, st, area, salt, focused);
    else           draw_thumbnails(w, st, area, salt, focused);
}

#scope_file

arrow_tool :: (bx: *float, bar: Rect, label: string, right: bool, enabled: bool, salt: u64) -> bool {
    S := ui_scale();
    style := Text_Style.{font = .BOLD, size = 12.5 * S, color = ifx enabled then Desk.ink else Desk.ink_dim};
    tw := text_width(label, style) + 34 * S;
    r := Rect.{bx.*, bar.y + 3 * S, tw, bar.h - 8 * S};
    bx.* += tw + 2 * S;
    clicked, a := interact(hash_id(label, salt), ifx enabled then r else Rect.{}, focusable = false);
    down := enabled && a.press.value > 0.5;
    if down  draw_bevel(r, sunken = true);
    else if enabled && a.hover.value > 0.3  draw_bevel(r);
    push := ifx down then 1 * S else 0.0;
    g := 6 * S;
    cx := r.x + 15 * S + push;
    cy := r.y + r.h / 2 + push;
    color := ifx enabled then Desk.aqua_dark else with_alpha(Desk.ink_dim, 0.6);
    // TRIANGLE points down: turned a quarter to point left or right.
    draw_shape(.TRIANGLE, .{cx - g, cy - g, 2 * g, 2 * g}, .{fill = color, rotation = ifx right then -PI / 2 else PI / 2});
    draw_text(label, r.x + 27 * S + push, r.y + (r.h - text_line_height(style)) / 2 + push, style);
    return enabled && clicked;
}

draw_pictures_empty :: (body: Rect, salt: u64) {
    S := ui_scale();
    cx := body.x + body.w / 2;
    draw_icon_glyph(.IMAGE_VIEWER, cx, body.y + 30 * S, 48 * S);
    head := Text_Style.{font = .HEAVY, size = 16 * S, color = Desk.ink};
    text := Text_Style.{font = .BOLD, size = 13 * S, color = Desk.ink_soft};
    y := body.y + 96 * S;
    width := body.w - 60 * S;
    if pictures.extract {
        draw_text_centered("Extracting the pictures from your disc...", cx, y, head);
        y += 34 * S;
        draw_aqua_progress(.{body.x + 40 * S, y, body.w - 80 * S, 16 * S}, pictures_extract_fraction(pictures.extract));
        y += 28 * S;
        for wrap_text("About 30 MB: the scenes behind the dialogue, the dates and events, and more. It only happens once.", width, text) {
            draw_text_centered(it, cx, y, text);
            y += text_line_height(text) * 1.2;
        }
        return;
    }
    draw_text_centered("No pictures yet", cx, y, head);
    y += 32 * S;
    disc := music_known_disc();
    message := ifx disc.count then "The pictures come from your game's disc. Extract them now, and they're kept here to look at whenever you like."
               else "The pictures come from your game's disc. They're extracted when you patch the disc or build the PC version.";
    for wrap_text(message, width, text) {
        draw_text_centered(it, cx, y, text);
        y += text_line_height(text) * 1.2;
    }
    y += 14 * S;
    if disc.count {
        bw := 200 * S;
        if button("Extract the pictures", .{cx - bw / 2, y, bw, 30 * S}, .GEL_SMALL, tprint("%", salt), enabled = !native_busy())
            pictures_extract_after(disc);
    }
}

// --- The thumbnails ---

draw_thumbnails :: (w: *Desk_Win, st: *Pictures_View, area: Rect, salt: u64, focused: bool) {
    S := ui_scale();
    lib := *pictures.lib;
    thumbs_want(*pictures.thumbs);

    // The categories, at the left.
    pane := Rect.{area.x + 6 * S, area.y + 6 * S, PANE_W * S, area.h - 12 * S};
    draw_field(pane, rgb(0xFFFFFF));
    {
        push_clip(inset(pane, 2 * S));
        row_h := 24 * S;
        y := pane.y + 6 * S;
        style := Text_Style.{font = .BOLD, size = 13 * S, color = Desk.ink};
        count_style := Text_Style.{font = .BOLD, size = 11.5 * S, color = Desk.ink_soft};
        for c: -1..lib.categories.count - 1 {
            label := ifx c < 0 then "All pictures" else lib.categories[c];
            n := 0;
            for lib.entries  if c < 0 || it.category == label  n += 1;
            r := Rect.{pane.x + 4 * S, y, pane.w - 8 * S, row_h};
            clicked, a := interact(hash_id(tprint("cat%", c), salt), r, focusable = false);
            on := st.category == c;
            if on  draw_rect(r, Desk.aqua_dark, 3 * S);
            else if a.hover.value > 0.3  draw_rect(r, rgb(0xDDEBF3), 3 * S);
            ink := style;
            soft := count_style;
            if on { ink.color = rgb(0xFFFFFF); soft.color = rgb(0xFFFFFF, 0.8); }
            draw_icon_glyph(ifx c < 0 then Icon_Kind.FOLDER_TEAL else .FOLDER, r.x + 12 * S, r.y + (r.h - 15 * S) / 2, 15 * S);
            draw_text(label, r.x + 26 * S, r.y + (r.h - text_line_height(ink)) / 2, ink);
            count := tprint("%", n);
            draw_text(count, r.x + r.w - 6 * S - text_width(count, soft), r.y + (r.h - text_line_height(soft)) / 2, soft);
            if clicked && st.category != c { st.category = c; st.grid_scroll = 0; st.selected = -1; }
            y += row_h + 2 * S;
        }
    }

    // The grid.
    grid_all := Rect.{pane.x + pane.w + 6 * S, pane.y, area.x + area.w - 6 * S - (pane.x + pane.w + 6 * S), pane.h};
    if grid_all.w < 60 * S  return;
    draw_field(grid_all, rgb(0xFFFFFF));
    inner := inset(grid_all, 2 * S);
    sb_w := 17 * S;
    view := Rect.{inner.x, inner.y, inner.w - sb_w, inner.h};
    list := pictures_in_category(st);
    cw, ch := CELL_W * S, CELL_H * S;
    cols := max(1, cast(s64) ((view.w - 8 * S) / cw));
    gap := (view.w - cols * cw) / (cols + 1);
    rows := (list.count + cols - 1) / cols;
    total := rows * ch + 12 * S;
    cell_rect :: (k: s64) -> Rect #expand {
        return .{view.x + gap + (k % cols) * (cw + gap), view.y + 6 * `S + (k / cols) * ch - st.grid_scroll, cw, ch};
    }

    // Keys: the arrows move, Enter opens, Home/End.
    sel_k := index_in(list, st.selected);
    if focused && list.count {
        for k: 0..input.key_count - 1 {
            key := input.keys[k];
            move := 0;
            if key == .LEFT   move = -1;
            if key == .RIGHT  move = 1;
            if key == .UP     move = -cols;
            if key == .DOWN   move = cols;
            if key == .HOME { sel_k = 0; st.reveal = true; }
            if key == .END  { sel_k = list.count - 1; st.reveal = true; }
            if move {
                sel_k = ifx sel_k < 0 then 0 else clamp(sel_k + move, 0, list.count - 1);
                st.reveal = true;
            }
            if key == .ENTER && sel_k >= 0  { pictures_show(st, list[sel_k]); return; }
        }
        if sel_k >= 0  st.selected = list[sel_k];
    }
    if st.reveal && sel_k >= 0 {
        r := cell_rect(sel_k);
        if r.y < view.y                st.grid_scroll -= view.y - r.y + 6 * S;
        if r.y + r.h > view.y + view.h  st.grid_scroll += r.y + r.h - (view.y + view.h) + 6 * S;
    }
    st.reveal = false;

    over := !ui.blocked && input.mouse_inside && contains(view, input.mouse_x, input.mouse_y) && desk.owner == w.id && !menu.open;
    if over && input.wheel != 0  st.grid_scroll -= input.wheel * 60 * S;
    draw_v_scrollbar(.{view.x + view.w, view.y, sb_w, view.h}, *st.grid_scroll, *st.grid_grab, total, view.h, 40 * S, salt);

    push_clip(view);
    label_style := Text_Style.{font = .BOLD, size = 12 * S, color = Desk.ink};
    hit := -1;
    first_row := max(0, cast(s64) (st.grid_scroll / ch) - 1);
    last_row := cast(s64) ((st.grid_scroll + view.h) / ch) + 1;
    for k: first_row * cols..min(list.count, (last_row + 1) * cols) - 1 {
        index := list[k];
        e := *lib.entries[index];
        r := cell_rect(k);
        if r.y + r.h < view.y || r.y > view.y + view.h  continue;
        if over && contains(r, input.mouse_x, input.mouse_y)  hit = k;
        selected := st.selected == index;
        box := Rect.{r.x + (r.w - THUMB_SHOW_W * S) / 2, r.y + 6 * S, THUMB_SHOW_W * S, THUMB_SHOW_H * S};
        if selected  draw_rect(inset(box, -4 * S), rgb(0xCFE3EF), 3 * S, border = 1 * S, border_color = Desk.aqua_dark);
        th := ifx index < pictures.thumbs.thumbs.count then *pictures.thumbs.thumbs[index] else null;
        if th && th.page {
            // The thumbnail fitted into the box, on a checkerboard where it's clear.
            scale := min(box.w / th.w, box.h / th.h);
            dw, dh := th.w * scale, th.h * scale;
            pic := Rect.{box.x + (box.w - dw) / 2, box.y + (box.h - dh) / 2, dw, dh};
            draw_shadow(pic, 0, 4 * S, rgb(0x000000, 0.25), 1 * S);
            draw_shape(.CHECKER, pic, .{fill = rgb(0xFFFFFF), fill_bottom = rgb(0xE4E8EC), p1 = 4 * S});
            uv := float32.[cast(float32) th.x / PAGE_W, cast(float32) th.y / PAGE_H, cast(float32) (th.x + th.w) / PAGE_W, cast(float32) (th.y + th.h) / PAGE_H];
            draw_image(pic, th.page, uv, smooth = true);
        } else if th && th.failed {
            draw_icon_glyph(.FILE, box.x + box.w / 2, box.y + box.h / 2 - 12 * S, 24 * S);
        } else {
            draw_rect(inset(box, 10 * S), rgb(0xEEF2F5), 2 * S);
        }
        name := ellipsize_middle(e.title, r.w - 8 * S, label_style);
        ls := label_style;
        if selected  ls.color = Desk.aqua_dark;
        draw_text_centered(name, r.x + r.w / 2, box.y + box.h + 8 * S, ls);
    }

    if over && input.right_released && hit >= 0 {
        // Right-click: select it, and its menu (Open, Open File Location).
        desk.focus = w.id;
        st.selected = list[hit];
        menu_open(.MEDIA_ITEM, w.id, input.mouse_x, input.mouse_y);
    }
    if over && input.mouse_pressed {
        desk.focus = w.id;
        if hit >= 0 {
            index := list[hit];
            double := st.last_click == index && ui.time - st.last_click_time < files.display.double_click;
            st.selected = index;
            if double { st.last_click = -1; pictures_show(st, index); return; }
            st.last_click = index;
            st.last_click_time = ui.time;
        } else st.selected = -1;
    }
}

// --- One picture ---

draw_picture_view :: (w: *Desk_Win, st: *Pictures_View, area: Rect, salt: u64, focused: bool) {
    S := ui_scale();
    lib := *pictures.lib;
    push_clip(area);
    draw_rect(area, rgb(0x4C5864), fill_bottom = rgb(0x36404A));

    // Load what's to be shown.
    want := st.shown;
    if !st.image && !st.load && !st.error.count {
        if want >= 0 && want < lib.entries.count {
            st.load = start_picture_load(picture_path(lib, *lib.entries[want]));
        } else if want == -2 {
            st.load = start_picture_load(st.other_path, st.other_disc);
        }
        st.load_for = want;
    }
    if st.load && task_finished(st.load) {
        t := st.load;
        st.load = null;
        if st.load_for == st.shown {   // still the one wanted
            if t.error.count  st.error = copy_string(t.error);
            else {
                st.image = renderer_create_image(t.w, t.h, t.rgba.data);
                st.image_w, st.image_h = t.w, t.h;
                if st.other_disc.count { st.disc_pixels = t.rgba; t.rgba = .[]; }
            }
        }
        free_picture_load(t);
    }

    // Keys: Left/Right step, Backspace/Esc back, + and - zoom.
    if focused {
        for k: 0..input.key_count - 1 {
            key := input.keys[k];
            if key == .LEFT && st.shown >= 0   pictures_step(w, -1);
            if key == .RIGHT && st.shown >= 0  pictures_step(w, 1);
            if (key == .BACKSPACE || key == .ESCAPE) && lib.ok { pictures_to_list(w); return; }
            if key == .HOME { st.zoom = 0; st.pan_x, st.pan_y = 0, 0; }
        }
        for k: 0..input.text_count - 1 {
            if input.text[k] == #char "+" || input.text[k] == #char "="  pictures_set_zoom(w, pictures_zoom_now(w) * 1.25);
            if input.text[k] == #char "-"  pictures_set_zoom(w, pictures_zoom_now(w) / 1.25);
        }
    }

    text := Text_Style.{font = .BOLD, size = 13 * S, color = rgb(0xFFFFFF, 0.85)};
    if st.error.count {
        draw_text_centered(st.error, area.x + area.w / 2, area.y + area.h / 2 - 10 * S, text);
        return;
    }
    if !st.image {
        if st.load && task_age(st.load) > SLOW_TASK_SECONDS
            draw_text_centered(ifx st.other_disc.count then "Reading the disc..." else "Loading...", area.x + area.w / 2, area.y + area.h / 2 - 10 * S, text);
        return;
    }

    zoom := ifx st.zoom > 0 then st.zoom else pictures_fit_zoom(st, area);
    scale := zoom * S;   // physical pixels a picture pixel
    if !st.smooth && scale >= 1  scale = floor(scale + 0.5);   // square pixels, all the same size
    iw, ih := st.image_w * scale, st.image_h * scale;
    max_x, max_y := max(0.0, (iw - area.w) / 2 + 12 * S), max(0.0, (ih - area.h) / 2 + 12 * S);
    st.pan_x = clamp(st.pan_x, -max_x, max_x);
    st.pan_y = clamp(st.pan_y, -max_y, max_y);
    // Whole physical pixels, so square pixels stay even.
    img := Rect.{floor(area.x + (area.w - iw) / 2 + st.pan_x), floor(area.y + (area.h - ih) / 2 + st.pan_y), iw, ih};

    over := !ui.blocked && input.mouse_inside && contains(area, input.mouse_x, input.mouse_y) && desk.owner == w.id && !menu.open;
    if over && input.wheel != 0  pictures_set_zoom(w, zoom * (ifx input.wheel > 0 then 1.25 else 1 / 1.25));
    id := hash_id("pan", salt);
    _, a := interact(id, ifx over then area else Rect.{}, focusable = false);
    if over && input.mouse_pressed  desk.focus = w.id;
    if over && input.right_released && contains(img, input.mouse_x, input.mouse_y) {
        desk.focus = w.id;
        menu_open(.MEDIA_ITEM, w.id, input.mouse_x, input.mouse_y);
    }
    if ui.active_id == id && input.mouse_down {
        if !input.mouse_pressed { st.pan_x += input.mouse_x - st.grab_x; st.pan_y += input.mouse_y - st.grab_y; }
        st.grab_x, st.grab_y = input.mouse_x, input.mouse_y;
    }

    draw_shadow(img, 0, 12 * S, rgb(0x000000, 0.5), 4 * S);
    draw_shape(.CHECKER, img, .{fill = rgb(0xFFFFFF), fill_bottom = rgb(0xD8DDE2), p1 = 8 * S});
    draw_image(img, st.image, smooth = st.smooth);
}

#scope_file

// Where `value` is in `list` (-1: not there).
index_in :: (list: [] s64, value: s64) -> s64 {
    _, i := array_find(list, value);
    return ifx i >= 0 && i < list.count && list[i] == value then i else -1;
}
