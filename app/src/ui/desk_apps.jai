// The desktop's windows other than the launcher's (desk_shell.jai runs
// them): the love letter, a picture viewer with a photo of the Legendary
// Tree (drawn, not an image file), Notepad (one window per note, saved to
// its file in the Desktop folder), Properties sheets, the Trash, Display
// Properties, and Windows 95's message boxes.

draw_app_window :: (w: *Desk_Win, r: Rect, active: bool) {
    S := ui_scale();
    status, right: string;
    has_status := true;
    if w.kind == {
      case .LETTER;
        status = "Found in your shoe locker";
        right = "1 page";
      case .PHOTO;
        img := photo_rect(desk_body(r));
        status = "640 × 480 pixels  ·  JPEG";
        right = tprint("Zoom %1%2", cast(s64) (img.w / S / 640 * 100 + 0.5), "%");
      case .NOTEPAD;
        status = tprint("Ln %, Col %", w.scroll_line + 1, w.scroll_column + 1);
        right = ifx w.save then "Saving..." else ifx w.modified || w.edit.changed then "Modified" else ifx files.folder.count then "Saved" else "Not saved";
      case .TRASH;
        n := trash_count();
        status = tprint("% object%", n, ifx n == 1 then "" else "s");
        right = "Trash";
      case .MUSIC;
        status, right = music_window_status();
      case;
        has_status = false;
    }
    // A message box flashes when clicked around.
    lit := active;
    if w.kind == .MESSAGE && ui.time < desk.flash_until  lit = cast(s64) (ui.time * 12) % 2 == 0;
    message := w.kind == .MESSAGE;
    can_size := !message && w.kind != .PROPERTIES && w.kind != .DISPLAY;
    _, pressed := draw_desk_window(r, window_title(w), status, right, lit, tprint("win%", w.id),
                                   ifx w.maximized then null else *w.offset, ifx can_size then *w.maximized else null,
                                   has_status = has_status, close_only = !can_size);
    w.rect = r;
    body := desk_body(r, has_status);
    if w.kind == {
      case .LETTER;     draw_letter(body);
      case .PHOTO;      draw_photo(body);
      case .NOTEPAD;    draw_notepad(w, body, active);
      case .PROPERTIES; draw_properties(w, body);
      case .TRASH;      draw_trash(w, body, active);
      case .DISPLAY;    draw_display(w, body);
      case .MESSAGE;    draw_message(w, body);
      case .MUSIC;      draw_music(w, body, active);
    }
    if pressed == .CLOSE && message  answer_message(w, .CANCEL);
    else handle_title(w, pressed);
}

// --- The love letter ---

LETTER_TEXT :: string.[
    "To you,",
    "",
    "There's something I've wanted to tell you for a long time. Every time I see you, the words just won't come out.",
    "So I'll tell you in the one place that matters.",
    "After the graduation ceremony, I'll be waiting for you under the Legendary Tree.",
];
LETTER_SIGNATURE :: "Someone who's always watching you ♥";

draw_letter :: (body: Rect) {
    S := ui_scale();
    push_clip(body);
    draw_rect(body, rgb(0xEAD9E0), fill_bottom = rgb(0xDCC5CF));   // the desk under the paper
    paper := inset(body, 14 * S);
    draw_shadow(paper, 2 * S, 8 * S, rgb(0x6A2E46, 0.25), 3 * S);
    draw_rect(paper, rgb(0xFFF8FA), 2 * S, fill_bottom = rgb(0xFFEBF2), border = 1 * S, border_color = rgb(0xF2B5C8));
    draw_rect(inset(paper, 7 * S), TRANSPARENT, 1 * S, border = 1 * S, border_color = rgb(0xF7C6D6, 0.8));

    // Petals in the top-left corner, and the heart seal at the top right.
    for k: 0..4 {
        a := -0.6 + k * 0.55;
        px := paper.x + 20 * S + cos(a) * 11 * S;
        py := paper.y + 20 * S + sin(a) * 11 * S;
        size := (9 + (k % 2) * 3) * S;
        draw_shape(.PETAL, .{px - size / 2, py - size * 0.65, size, size * 1.3}, .{fill = rgb(0xFFE4EE), fill_bottom = rgb(0xF59AB8), rotation = a + PI / 2});
    }
    sx := paper.x + paper.w - 32 * S;
    sy := paper.y + 30 * S;
    draw_circle(sx, sy + 1.5 * S, 14 * S, rgb(0x8A1A3A, 0.3));
    draw_circle(sx, sy, 14 * S, rgb(0xE8445E), border = 1.5 * S, border_color = rgb(0xB82E48));
    draw_circle(sx, sy, 10.5 * S, TRANSPARENT, border = 1 * S, border_color = rgb(0xFFB3C1, 0.7));
    draw_heart_small(sx, sy + 0.5 * S, 6 * S, rgb(0xFFF0F4));

    // The ruled lines, and the letter written on them.
    pen := Text_Style.{font = .BOLD, size = 15 * S, color = rgb(0x5B3A86)};
    lh := 25 * S;
    tx := paper.x + 30 * S;
    tw := paper.w - 64 * S;
    y0 := paper.y + 44 * S;
    rule := y0 + text_line_height(pen) + 2 * S;
    while rule < paper.y + paper.h - 12 * S {
        draw_rect(.{paper.x + 18 * S, rule, paper.w - 36 * S, 1 * S}, rgb(0xF5B8CB, 0.55));
        rule += lh;
    }
    n := 0;
    for para: LETTER_TEXT {
        if !para.count { n += 1; continue; }
        for wrap_text(para, tw, pen) { draw_text(it, tx, y0 + n * lh, pen); n += 1; }
    }
    n += 1;
    sig := pen;
    sig.font = .HEAVY;
    draw_text(LETTER_SIGNATURE, paper.x + paper.w - 30 * S - text_width(LETTER_SIGNATURE, sig), y0 + n * lh, sig);
}

// --- The photo of the Legendary Tree ---

// The picture, 4:3, fitted into the viewer.
photo_rect :: (body: Rect) -> Rect {
    S := ui_scale();
    a := inset(body, 16 * S);
    w := a.w;
    h := w * 0.75;
    if h > a.h { h = a.h; w = h / 0.75; }
    return .{a.x + (a.w - w) / 2, a.y + (a.h - h) / 2, w, h};
}

draw_photo :: (body: Rect) {
    S := ui_scale();
    push_clip(body);
    draw_rect(body, rgb(0x4C5864), fill_bottom = rgb(0x36404A));
    img := photo_rect(body);
    draw_shadow(img, 0, 12 * S, rgb(0x000000, 0.5), 4 * S);
    draw_legendary_tree(img);
}

// The Legendary Tree on its hill behind Kirameki High, on a spring
// afternoon: drawn from shapes, `r` being the picture.
draw_legendary_tree :: (r: Rect) {
    push_clip(r);
    u := r.w / 640;
    X :: (f: float) -> float #expand { return `r.x + f * `r.w; }
    Y :: (f: float) -> float #expand { return `r.y + f * `r.h; }
    t := ifx reduced_motion then 0.0 else ui.time;

    // Sky and sun.
    draw_rect(r, rgb(0x7DB6EA), fill_bottom = rgb(0xFFD8C2));
    sx, sy := X(0.82), Y(0.30);
    draw_shape(.ELLIPSE, .{sx - 170 * u, sy - 140 * u, 340 * u, 280 * u}, .{fill = rgb(0xFFF1C9, 0.55), softness = 90 * u});
    draw_circle(sx, sy, 30 * u, rgb(0xFFF8E0));
    // Clouds.
    Cloud :: struct { x, y, s: float; };
    for Cloud.[.{0.16, 0.16, 1.0}, .{0.56, 0.10, 0.8}, .{0.95, 0.46, 0.7}, .{0.70, 0.22, 0.5}] {
        cx, cy, s := X(it.x), Y(it.y), it.s * u;
        draw_shape(.ELLIPSE, .{cx - 60 * s, cy - 14 * s, 120 * s, 30 * s}, .{fill = rgb(0xFFFFFF, 0.8), softness = 6 * s});
        draw_shape(.ELLIPSE, .{cx - 34 * s, cy - 32 * s, 60 * s, 44 * s}, .{fill = rgb(0xFFFFFF, 0.85), softness = 6 * s});
        draw_shape(.ELLIPSE, .{cx + 2 * s, cy - 24 * s, 46 * s, 34 * s}, .{fill = rgb(0xFFFFFF, 0.8), softness = 6 * s});
    }

    // Far hills, and the school on the horizon with its clock tower.
    draw_shape(.ELLIPSE, .{X(-0.25), Y(0.60), r.w * 1.0, r.h * 0.6}, .{fill = rgb(0xA9CDB9)});
    draw_shape(.ELLIPSE, .{X(0.40), Y(0.58), r.w * 0.9, r.h * 0.6}, .{fill = rgb(0x9CC3AD)});
    school := Rect.{X(0.66), Y(0.585), r.w * 0.26, r.h * 0.075};
    draw_rect(school, rgb(0xF4F0E8), 0, fill_bottom = rgb(0xD9D1C4));
    draw_rect(.{school.x - 2 * u, school.y - 3 * u, school.w + 4 * u, 4 * u}, rgb(0xB8A898));
    tower := Rect.{X(0.775), Y(0.515), r.w * 0.035, r.h * 0.075};
    draw_rect(tower, rgb(0xF4F0E8), 0, fill_bottom = rgb(0xE2DACE));
    draw_shape(.TRIANGLE, .{tower.x - 2 * u, tower.y - 11 * u, tower.w + 4 * u, 12 * u}, .{fill = rgb(0xB8A898), rotation = PI});
    draw_circle(tower.x + tower.w / 2, tower.y + 9 * u, 5 * u, rgb(0xFFFFFF), border = 1 * u, border_color = rgb(0x8C7B6A));
    for row: 0..1  for k: 0..8 {
        draw_rect(.{school.x + 7 * u + k * school.w / 9.3, school.y + 7 * u + row * 13 * u, 8 * u, 6 * u}, rgb(0x9DB8D0));
    }

    // The hill.
    draw_shape(.ELLIPSE, .{X(-0.30), Y(0.66), r.w * 1.6, r.h * 0.95}, .{fill = rgb(0x95D27C), fill_bottom = rgb(0x4E9A45)});
    draw_shape(.ELLIPSE, .{X(0.25), Y(0.70), r.w * 0.36, r.h * 0.05}, .{fill = rgb(0x2E6B33, 0.35), softness = 6 * u});

    // The tree: trunk, roots, branches, then the crown in three shades.
    tx := X(0.40);
    trunk := Rect.{tx - 15 * u, Y(0.40), 30 * u, Y(0.73) - Y(0.40)};
    draw_rect(trunk, rgb(0x8A6040), 6 * u, fill_bottom = rgb(0x5C3D26));
    for side: 0..1 {
        sgn := ifx side then 1.0 else -1.0;
        draw_shape(.ROUND_RECT, .{tx + sgn * 16 * u - 12 * u, Y(0.70), 24 * u, 9 * u}, .{fill = rgb(0x5C3D26), radius = 4 * u, rotation = sgn * 0.5});
        draw_shape(.ROUND_RECT, .{tx + sgn * 40 * u - 40 * u, Y(0.40) - 30 * u, 80 * u, 11 * u}, .{fill = rgb(0x6E4B30), radius = 5 * u, rotation = -sgn * 0.75});
    }
    Blob :: struct { x, y, rx, ry: float; };
    CROWN :: Blob.[
        .{0.40, 0.31, 0.20, 0.16}, .{0.27, 0.35, 0.13, 0.11}, .{0.53, 0.34, 0.13, 0.11}, .{0.32, 0.22, 0.12, 0.10},
        .{0.48, 0.21, 0.12, 0.10}, .{0.40, 0.14, 0.11, 0.09}, .{0.21, 0.41, 0.08, 0.07}, .{0.59, 0.41, 0.08, 0.07},
        .{0.40, 0.41, 0.16, 0.07},
    ];
    for CROWN  draw_shape(.ELLIPSE, .{X(it.x - it.rx) + 6 * u, Y(it.y - it.ry) + 9 * u, 2 * it.rx * r.w, 2 * it.ry * r.h}, .{fill = rgb(0x3B7A3C)});
    for CROWN  draw_shape(.ELLIPSE, .{X(it.x - it.rx), Y(it.y - it.ry), 2 * it.rx * r.w, 2 * it.ry * r.h}, .{fill = rgb(0x5EAB50), fill_bottom = rgb(0x4A9443)});
    // Sunlit leaves towards the top left, soft-edged.
    for CROWN {
        k := 0.62;
        draw_shape(.ELLIPSE, .{X(it.x - it.rx * k) - 12 * u, Y(it.y - it.ry * k) - 14 * u, 2 * it.rx * k * r.w, 2 * it.ry * k * r.h}, .{fill = rgb(0x86CC6A, 0.75), softness = 10 * u});
    }
    for CROWN {
        k := 0.3;
        draw_shape(.ELLIPSE, .{X(it.x - it.rx * k) - 20 * u, Y(it.y - it.ry * k) - 22 * u, 2 * it.rx * k * r.w, 2 * it.ry * k * r.h}, .{fill = rgb(0xC4EBA6, 0.45), softness = 9 * u});
    }

    // Petals drifting down past it.
    for i: 0..9 {
        f := fraction(t * (0.035 + hash01(i * 7 + 3) * 0.03) + hash01(i * 11 + 5));
        px := X(0.20 + hash01(i * 13 + 1) * 0.55 + f * 0.25) + sin(t * 1.3 + i) * 8 * u;
        py := Y(0.18 + f * 0.75);
        size := (7 + hash01(i * 17) * 4) * u;
        tumble := abs(cos(t * (1.5 + hash01(i) * 2) + i));
        draw_shape(.PETAL, .{px - size / 2, py - size * 0.65, size, size * 1.3},
                   .{fill = rgb(0xFFF0F5), fill_bottom = rgb(0xF6A2BF), rotation = t * 0.8 + i, p2 = tumble});
    }

    // A camera's date stamp, and the lens's dark corners.
    stamp := Text_Style.{font = .HEAVY, size = 17 * u, color = rgb(0xFF9A3C), tracking = 1.5 * u};
    label := "'95  4  6";
    draw_text(label, r.x + r.w - 16 * u - text_width(label, stamp), r.y + r.h - 16 * u - text_line_height(stamp), stamp);
    draw_shape(.ROUND_RECT, inset(r, -30 * u), .{fill = TRANSPARENT, border = 90 * u, border_color = rgb(0x000000, 0.2), radius = 60 * u, softness = 70 * u});
}

// --- Notepad ---

// A note is saved only when asked (Save, Ctrl+S, or answering Yes when it
// closes), as in Notepad. Editing marks it modified (a * in its title).
notepad_poll :: (w: *Desk_Win) {
    if w.edit.changed { w.edit.changed = false; w.modified = true; }
}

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

// A toolbar button, flat as Windows 95's: raised when the mouse is over
// it, pressed in when clicked, grey when it can't be used.
toolbar_button :: (r: Rect, label: string, icon: Icon_Kind, enabled: bool, id: u64) -> bool {
    S := ui_scale();
    clicked, a := interact(id, ifx enabled then r else Rect.{}, focusable = false);
    down := enabled && a.press.value > 0.5;
    if down  draw_bevel(r, sunken = true);
    else if enabled && a.hover.value > 0.3  draw_bevel(r);
    push := ifx down then 1 * S else 0.0;
    old := global_alpha;
    if !enabled  global_alpha *= 0.4;
    draw_icon_glyph(icon, r.x + 15 * S + push, r.y + (r.h - 18 * S) / 2 + push, 18 * S);
    global_alpha = old;
    style := Text_Style.{font = .BOLD, size = 12.5 * S, color = ifx enabled then Desk.ink else Desk.ink_dim};
    draw_text(label, r.x + 29 * S + push, r.y + (r.h - text_line_height(style)) / 2 + push, style);
    return enabled && clicked;
}

toolbar_button_width :: (label: string) -> float {
    S := ui_scale();
    return text_width(label, Text_Style.{font = .BOLD, size = 12.5 * S}) + 38 * S;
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
    if toolbar_button(.{bx, bar.y + 3 * S, sw, bar.h - 8 * S}, "Save", .FLOPPY, w.modified || w.edit.changed, hash_id("save", tools))  notepad_save(w);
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

    focused := active && desk.focus == w.id && !desk.modal && !menu_is_open();
    if focused && ui.time > w.opened_at {
        for k: 0..input.key_count - 1  if input.ctrl {
            if input.keys[k] == .S  notepad_save(w);
            if input.keys[k] == .N  desk_do(.NEW_NOTE_WINDOW, from = w.rect);
        }
        te_keys(e, text_r.w, style);
        for k: 0..input.key_count - 1  if input.keys[k] == .MENU {
            lines := te_layout(e, text_r.w, style);
            li := te_line_of(lines, e.caret);
            menu_open(.TEXT, w.id, text_r.x + te_x_of(e, lines, e.caret, style), text_r.y + (li + 1) * lh - w.scroll);
        }
    }
    lines := te_layout(e, text_r.w, style);
    te_mouse(e, view, lines, text_r.x, text_r.y - w.scroll, lh, style);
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
    te_draw(e, lines, text_r.x, text_r.y - w.scroll, lh, style, view, focused);
}

// --- Properties ---

draw_properties :: (w: *Desk_Win, body: Rect) {
    S := ui_scale();
    it := find_item(w.item);
    if !it { w.closed = true; return; }
    draw_rect(body, Desk.face);
    // A "General" tab over its page, as a property sheet has.
    page := Rect.{body.x + 8 * S, body.y + 30 * S, body.w - 16 * S, body.h - 80 * S};
    tab := Rect.{page.x, page.y - 24 * S, 86 * S, 26 * S};
    draw_bevel(page);
    draw_bevel(tab);
    draw_rect(.{tab.x + 1 * S, page.y - 1 * S, tab.w - 3 * S, 3 * S}, Desk.face);
    tab_style := Text_Style.{font = .BOLD, size = 12.5 * S, color = Desk.ink};
    draw_label_centered("General", tab, tab_style);

    x := page.x + 16 * S;
    y := page.y + 16 * S;
    draw_icon_glyph(item_icon(it), x + 18 * S, y, 36 * S);
    if item_shortcut(it)  draw_shortcut_arrow(x, y + 25 * S, 11 * S);
    name_box := Rect.{x + 54 * S, y + 6 * S, page.w - 86 * S, 26 * S};
    draw_field(name_box, rgb(0xFFFFFF));
    draw_text(ellipsize_middle(item_label(it), name_box.w - 12 * S, tab_style), name_box.x + 6 * S, name_box.y + (name_box.h - text_line_height(tab_style)) / 2, tab_style);
    y += 52 * S;
    draw_etched(page.x + 12 * S, page.x + page.w - 12 * S, y);
    y += 12 * S;

    label_style := Text_Style.{font = .BOLD, size = 12.5 * S, color = Desk.ink_soft};
    value_style := Text_Style.{font = .BOLD, size = 12.5 * S, color = Desk.ink};
    value_x := x + 96 * S;
    value_w := page.x + page.w - 14 * S - value_x;
    row :: (label: string, value: string) #expand {
        draw_text(label, `x, `y, `label_style);
        lines := wrap_text(value, `value_w, `value_style);
        if lines.count > 3  lines.count = 3;
        for lines  draw_text(ellipsize_middle(it, `value_w, `value_style), `value_x, `y + it_index * 18 * `S, `value_style);
        `y += max(1, lines.count) * 18 * `S + 8 * `S;
    }
    row("Type:", item_type_name(it));
    location := ifx it.trashed then "Trash" else "Desktop";
    if it.kind == .NOTE && files.folder.count  location = ifx it.trashed then trash_dir() else desktop_dir();
    row("Location:", location);
    if it.kind == {
      case .NOTE;
        if files.folder.count {
            modtime, size, ok := file_modtime_and_size(note_path(it));
            if ok {
                row("Size:", tprint("% byte%", size, ifx size == 1 then "" else "s"));
                row("Modified:", format_time(modtime));
            }
        } else row("Size:", tprint("% bytes", it.memory.count));
      case .CDROM;
        row("Contains:", ifx nat.has_check then tprint("Tokimeki Memorial (%)", ifx nat.check.status == .ALREADY_ENGLISH then "English copy" else "original disc") else "No disc");
        if nat.has_check  row("Image:", nat.disc_path);
      case .APP;
        status := ifx !nat.has_check then "Needs your disc" else ifx nat.state == .CURRENT then "Built and ready to play" else ifx nat.state == .OUT_OF_DATE then "Out of date: rebuild to update" else "Not built yet";
        row("Status:", status);
        row("Built in:", nat.build_dir);
      case .SAVES;
        row("Folder:", nat.saves_dir);
      case .CARD;
        row("Opens:", "Imports a memory card file (.mcd, .mcr, .gme) into card 1");
      case .PATCH;
        row("Target:", "The English disc patcher, on the other side of this app");
      case .WEB;
        row("URL:", PROJECT_URL);
      case .LETTER;
        row("From:", "(No name)");
        row("Found:", "In your shoe locker");
      case .PHOTO;
        row("Dimensions:", "640 × 480");
        row("Taken:", "April 6, 1995");
      case .TRASH;
        n := trash_count();
        row("Contains:", tprint("% item%", n, ifx n == 1 then "" else "s"));
    }

    ok := Rect.{body.x + body.w - 96 * S, body.y + body.h - 40 * S, 84 * S, 28 * S};
    if button("OK", ok, .GEL_SMALL, tprint("props%", w.id))  w.closed = true;
}

format_time :: (t: Apollo_Time) -> string {
    c := to_calendar(t, .LOCAL);
    MONTHS :: string.["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];
    return tprint("% %, %, %:%", MONTHS[c.month_starting_at_0], c.day_of_month_starting_at_0 + 1, c.year, c.hour, formatInt(c.minute, minimum_digits = 2));
}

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

// --- Display Properties ---

draw_display :: (w: *Desk_Win, body: Rect) {
    S := ui_scale();
    draw_rect(body, Desk.face);
    salt := tprint("display%", w.id);
    page := Rect.{body.x + 8 * S, body.y + 30 * S, body.w - 16 * S, body.h - 80 * S};
    tab := Rect.{page.x, page.y - 24 * S, 104 * S, 26 * S};
    draw_bevel(page);
    draw_bevel(tab);
    draw_rect(.{tab.x + 1 * S, page.y - 1 * S, tab.w - 3 * S, 3 * S}, Desk.face);
    text_style := Text_Style.{font = .BOLD, size = 12.5 * S, color = Desk.ink};
    draw_label_centered("Background", tab, text_style);
    d := *w.display;

    // The monitor, showing the choice.
    mw := min(220 * S, page.w * 0.6);
    mh := mw * 0.7;
    mon := Rect.{page.x + (page.w - mw) / 2, page.y + 14 * S, mw, mh};
    draw_rect(.{mon.x + mw * 0.42, mon.y + mh - 2 * S, mw * 0.16, 16 * S}, rgb(0xE8D9C0), 2 * S, fill_bottom = rgb(0xC9B596));
    draw_rect(.{mon.x + mw * 0.28, mon.y + mh + 12 * S, mw * 0.44, 7 * S}, rgb(0xF5EBD8), 3 * S, fill_bottom = rgb(0xCDB999));
    draw_rect(mon, rgb(0xFFF8E6), 8 * S, fill_bottom = rgb(0xE6D6BA), border = 1.5 * S, border_color = rgb(0x7A3B12, 0.5));
    glass := inset(mon, 12 * S);
    {
        push_clip(glass);
        paper := WALLPAPERS[d.wallpaper];
        draw_rect(glass, rgb(paper.top), fill_bottom = rgb(paper.bottom));
        if paper.art {
            r := glass.h * 0.36;
            draw_circle(glass.x + glass.w * 0.62, glass.y + glass.h * 0.47, r, TRANSPARENT, border = 1 * S, border_color = rgb(0xFFFFFF, 0.5));
            hr := r * 0.8;
            draw_shape(.HEART, .{glass.x + glass.w * 0.3 - hr, glass.y + glass.h * 0.62 - hr * 0.9, 2 * hr, 2 * hr * 0.92}, .{fill = TRANSPARENT, border = 1 * S, border_color = rgb(0xFFFFFF, 0.4)});
        }
        for k: 0..3  draw_icon_glyph(ifx k == 0 then Icon_Kind.CDROM else ifx k == 1 then Icon_Kind.APP else ifx k == 2 then Icon_Kind.FOLDER_TEAL else .TEXT, glass.x + 12 * S, glass.y + 4 * S + k * 20 * S, 13 * S);
        draw_rect(.{glass.x, glass.y + glass.h - 9 * S, glass.w, 9 * S}, rgb(0xE4EAF0));
        draw_rect(.{glass.x + 2 * S, glass.y + glass.h - 8 * S, 22 * S, 7 * S}, rgb(0xFFFFFF), 1 * S);
        if d.scanlines  draw_shape(.SCANLINES, glass, .{fill = TRANSPARENT, border_color = rgb(0x0B4E5E, 0.2), p1 = 2 * S});
    }

    // The wallpapers.
    y := mon.y + mh + 30 * S;
    draw_text("Wallpaper:", page.x + 14 * S, y, text_style);
    list := Rect.{page.x + 14 * S, y + 22 * S, page.w * 0.5 - 20 * S, WALLPAPERS.count * 22 * S + 6 * S};
    draw_field(list, rgb(0xFFFFFF));
    for paper, i: WALLPAPERS {
        r := Rect.{list.x + 3 * S, list.y + 3 * S + i * 22 * S, list.w - 6 * S, 22 * S};
        clicked, _ := interact(hash_id(paper.name, hash_id(salt)), r, focusable = false);
        if clicked  d.wallpaper = cast(s32) i;
        selected := d.wallpaper == i;
        if selected  draw_rect(r, Desk.aqua_dark);
        draw_rect(.{r.x + 5 * S, r.y + 5 * S, 12 * S, 12 * S}, rgb(paper.top), 1 * S, fill_bottom = rgb(paper.bottom), border = 1 * S, border_color = Desk.shade);
        s := text_style;
        if selected  s.color = rgb(0xFFFFFF);
        draw_text(paper.name, r.x + 24 * S, r.y + (r.h - text_line_height(s)) / 2, s);
    }

    // The effects, and the icons.
    cx := page.x + page.w * 0.5 + 6 * S;
    checkbox :: (label: string, value: *bool) #expand {
        r := Rect.{`cx, `y + 22 * `S + `row * 28 * `S, `page.x + `page.w - 14 * `S - `cx, 24 * `S};
        clicked, _ := interact(hash_id(label, hash_id(`salt)), r, focusable = false);
        if clicked  value.* = !value.*;
        box := Rect.{r.x, r.y + 4 * `S, 15 * `S, 15 * `S};
        draw_field(box, rgb(0xFFFFFF));
        if value.*  draw_shape(.CHECK, inset(box, 2.5 * `S), .{fill = Desk.ink, p1 = 1.2 * `S});
        draw_text(label, r.x + 22 * `S, r.y + 3 * `S, `text_style);
        `row += 1;
    }
    draw_text("Effects:", cx, y, text_style);
    row := 0;
    checkbox("Scanlines", *d.scanlines);
    checkbox("Rolling refresh band", *d.band);
    checkbox("Auto Arrange icons", *d.auto_arrange);
    restore := Rect.{cx, y + 22 * S + row * 28 * S + 6 * S, page.x + page.w - 14 * S - cx, 28 * S};
    if button("Restore Default Icons", restore, .GEL_SMALL, salt)  restore_default_icons();

    // OK, Cancel, Apply.
    changed := d.wallpaper != files.display.wallpaper || d.scanlines != files.display.scanlines || d.band != files.display.band || d.auto_arrange != files.display.auto_arrange;
    bw := 84 * S;
    bx := body.x + body.w - 3 * (bw + 8 * S);
    by := body.y + body.h - 40 * S;
    apply :: () #expand {
        arrange := `d.auto_arrange && !files.display.auto_arrange;
        files.display = `d.*;
        if arrange  arrange_icons(by_type = false, keep_order = true);
        files_changed();
    }
    if button("OK", .{bx, by, bw, 28 * S}, .GEL_SMALL, salt) { apply(); w.closed = true; }
    if button("Cancel", .{bx + bw + 8 * S, by, bw, 28 * S}, .GEL_SMALL, salt)  w.closed = true;
    if button("Apply", .{bx + 2 * (bw + 8 * S), by, bw, 28 * S}, .GEL_SMALL, salt, enabled = changed)  apply();
}

// --- Message boxes ---

message_height :: (w: *Desk_Win) -> float {
    S := ui_scale();
    style := Text_Style.{font = .BOLD, size = 13 * S};
    n := 0;
    for split(w.msg_text, "\n",, allocator = temp)  n += max(1, wrap_text(it, (w.frame.w - 90) * S, style).count);
    return DESK_FRAME * 2 + DESK_TITLE + 2 + 28 + n * 19 + 70;
}

draw_message :: (w: *Desk_Win, body: Rect) {
    S := ui_scale();
    draw_rect(body, Desk.face);
    // The icon: a question, or an error.
    ic := Rect.{body.x + 20 * S, body.y + 18 * S, 34 * S, 34 * S};
    cx, cy := rect_center(ic);
    question := w.msg != .ERROR;
    draw_circle(cx + 1.5 * S, cy + 2 * S, 17 * S, rgb(0x05303D, 0.25));
    if question {
        draw_circle(cx, cy, 17 * S, rgb(0xFFFFFF), border = 1.5 * S, border_color = rgb(0x1A66A8));
        draw_text_centered("?", cx, cy - 14 * S, Text_Style.{font = .HEAVY, size = 22 * S, color = rgb(0x1A66A8)});
    } else {
        draw_circle(cx, cy, 17 * S, rgb(0xE8445E), border = 1.5 * S, border_color = rgb(0x9E1E34));
        draw_shape(.CROSS, inset(ic, 10 * S), .{fill = rgb(0xFFFFFF), p1 = 2 * S});
    }
    style := Text_Style.{font = .BOLD, size = 13 * S, color = Desk.ink};
    y := body.y + 20 * S;
    tw := body.w - 90 * S;
    for para: split(w.msg_text, "\n",, allocator = temp) {
        for wrap_text(para, tw, style) { draw_text(it, body.x + 72 * S, y, style); y += 19 * S; }
        if !para.count  y += 19 * S;
    }

    // The buttons each question has; Enter picks the first, Esc cancels.
    Choice :: struct { label: string; answer: Answer; };
    choices: [] Choice;
    if w.msg == {
      case .ERROR;           choices = Choice.[.{"OK", .CANCEL}];
      case .SHUT_DOWN;       choices = Choice.[.{"Shut Down", .YES}, .{"Cancel", .CANCEL}];
      case .SAVE_CHANGES;    choices = Choice.[.{"Yes", .YES}, .{"No", .NO}, .{"Cancel", .CANCEL}];
      case .SAVE_ON_EXIT;    choices = Choice.[.{"Save All", .YES}, .{"Don't Save", .NO}, .{"Cancel", .CANCEL}];
      case;                  choices = Choice.[.{"Yes", .YES}, .{"No", .CANCEL}];
    }
    salt := tprint("msg%", w.id);
    bw := 88 * S;
    for choices  bw = max(bw, text_width(it.label, Text_Style.{font = .BOLD, size = 13 * S}) + 28 * S);
    gap := 10 * S;
    by := body.y + body.h - 42 * S;
    bx := body.x + (body.w - choices.count * bw - (choices.count - 1) * gap) / 2;
    for choices {
        if button(it.label, .{bx, by, bw, 28 * S}, .GEL_SMALL, salt)  answer_message(w, it.answer);
        bx += bw + gap;
    }
    if desk.modal == w.id && ui.time > w.opened_at  for k: 0..input.key_count - 1 {
        if input.keys[k] == .ENTER   answer_message(w, choices[0].answer);
        if input.keys[k] == .ESCAPE  answer_message(w, .CANCEL);
    }
}

answer_message :: (w: *Desk_Win, answer: Answer) {
    if w.closed  return;
    w.closed = true;
    if desk.modal == w.id  desk.modal = 0;
    if w.msg == {
      case .EMPTY_TRASH;     if answer == .YES  empty_trash();
      case .DELETE_FOR_GOOD; if answer == .YES { it := find_item(w.msg_target); if it  delete_for_good(it); }
      case .SHUT_DOWN;       if answer == .YES  desk_do(.CONFIRM_SHUT_DOWN);
      case .SAVE_CHANGES;
        note := desk_find(w.msg_target);
        if !note || answer == .CANCEL  return;
        if answer == .YES  notepad_save(note, wait = true);
        note.modified = false;
        note.edit.changed = false;
        desk_close(note);
      case .SAVE_ON_EXIT;
        if answer == .CANCEL  return;
        for desk.wins  if it.kind == .NOTEPAD && !it.closed {
            if answer == .YES && (it.modified || it.edit.changed)  notepad_save(it, wait = true);
            it.modified = false;
            it.edit.changed = false;
        }
        input.closing = true;
    }
}
