// --- Display Properties ---

draw_display :: (w: *Desk_Win, body: Rect) {
    S := ui_scale();
    draw_rect(body, Desk.face);
    salt := tprint("display%", w.id);
    TABS :: string.["Background", "Screen Saver"];
    page := desk_property_sheet(body, TABS, *w.tab, hash_id(salt));
    // The monitor, showing the choice.
    mw := min(220 * S, page.w * 0.6);
    mh := mw * 0.7;
    mon := Rect.{page.x + (page.w - mw) / 2, page.y + 14 * S, mw, mh};
    draw_rect(.{mon.x + mw * 0.42, mon.y + mh - 2 * S, mw * 0.16, 16 * S}, rgb(0xE8D9C0), 2 * S, fill_bottom = rgb(0xC9B596));
    draw_rect(.{mon.x + mw * 0.28, mon.y + mh + 12 * S, mw * 0.44, 7 * S}, rgb(0xF5EBD8), 3 * S, fill_bottom = rgb(0xCDB999));
    draw_rect(mon, rgb(0xFFF8E6), 8 * S, fill_bottom = rgb(0xE6D6BA), border = 1.5 * S, border_color = rgb(0x7A3B12, 0.5));
    if w.tab == 1  draw_display_saver(w, page, mon);
    else           draw_display_background(*w.display, page, mon, salt);

    // Both tabs edit the same pending settings.
    d := *w.display;
    changed := d.wallpaper != files.display.wallpaper || d.scanlines != files.display.scanlines || d.band != files.display.band || d.auto_arrange != files.display.auto_arrange
            || d.saver != files.display.saver || d.saver_minutes != files.display.saver_minutes || d.skip_boot != files.display.skip_boot;
    pressed := desk_sheet_buttons(body, changed, ifx w.tab == 1 then tprint("saverb%", w.id) else salt);
    if pressed == .OK || pressed == .APPLY {
        arrange := d.auto_arrange && !files.display.auto_arrange;
        files.display = d.*;
        if arrange  arrange_icons(by_type = false, keep_order = true);
        files_changed();
    }
    if pressed == .OK || pressed == .CANCEL  w.closed = true;
}

draw_display_background :: (d: *Display_Settings, page: Rect, mon: Rect, salt: string) {
    S := ui_scale();
    text_style := Text_Style.{font = .BOLD, size = 12.5 * S, color = Desk.ink};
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
    y := mon.y + mon.h + 30 * S;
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
    cy := y + 22 * S;
    cw := page.x + page.w - 14 * S - cx;
    draw_text("Effects:", cx, y, text_style);
    Option :: struct { label: string; value: *bool; }
    options := Option.[
        .{"Scanlines", *d.scanlines},
        .{"Rolling refresh band", *d.band},
        .{"Auto Arrange icons", *d.auto_arrange},
        .{"Skip the startup screen", *d.skip_boot},
    ];
    for option, row: options  desk_checkbox(cx, cy + row * 28 * S, cw, option.label, option.value, hash_id(salt));
    restore := Rect.{cx, cy + options.count * 28 * S + 6 * S, cw, 28 * S};
    if button("Restore Default Icons", restore, .GEL_SMALL, salt)  restore_default_icons();
}

// The Screen Saver page: a monitor showing it, the list, the wait, Preview.
draw_display_saver :: (w: *Desk_Win, page: Rect, mon: Rect) {
    S := ui_scale();
    d := *w.display;
    salt := hash_id(tprint("saver%", w.id));
    style := Text_Style.{font = .BOLD, size = 12.5 * S, color = Desk.ink};
    glass := inset(mon, 12 * S);
    if d.saver > 0  draw_saver(d.saver, glass, ui.time);
    else {
        paper := WALLPAPERS[d.wallpaper];
        draw_rect(glass, rgb(paper.top), fill_bottom = rgb(paper.bottom));
    }
    y := mon.y + mon.h + 30 * S;
    draw_text("Screen saver:", page.x + 14 * S, y, style);
    list := Rect.{page.x + 14 * S, y + 22 * S, page.w * 0.5 - 20 * S, SAVER_NAMES.count * 22 * S + 6 * S};
    draw_field(list, rgb(0xFFFFFF));
    for name, i: SAVER_NAMES {
        r := Rect.{list.x + 3 * S, list.y + 3 * S + i * 22 * S, list.w - 6 * S, 22 * S};
        clicked, _ := interact(hash_id(name, salt), r, focusable = false);
        if clicked  d.saver = cast(s32) i;
        s := style;
        if d.saver == i { draw_rect(r, Desk.aqua_dark); s.color = rgb(0xFFFFFF); }
        draw_text(name, r.x + 8 * S, r.y + (r.h - text_line_height(s)) / 2, s);
    }
    cx := page.x + page.w * 0.5 + 6 * S;
    draw_text("Wait:", cx, y, style);
    box := Rect.{cx, y + 22 * S, 60 * S, 26 * S};
    draw_field(box, rgb(0xFFFFFF));
    draw_text(tprint("%", d.saver_minutes), box.x + 8 * S, box.y + 4 * S, style);
    if button("-", .{box.x + box.w + 6 * S, box.y - 1 * S, 30 * S, 28 * S}, .GEL_SMALL, tprint("sv-%", w.id), enabled = d.saver_minutes > 1)  d.saver_minutes -= 1;
    if button("+", .{box.x + box.w + 40 * S, box.y - 1 * S, 30 * S, 28 * S}, .GEL_SMALL, tprint("sv+%", w.id), enabled = d.saver_minutes < 60)  d.saver_minutes += 1;
    draw_text("minutes", box.x + box.w + 78 * S, box.y + 4 * S, style);
    if button("Preview", .{cx, box.y + 40 * S, 110 * S, 28 * S}, .GEL_SMALL, tprint("svp%", w.id), enabled = d.saver > 0)  saver_preview(d.saver);
    draw_text("Not while the game runs.", cx, box.y + 80 * S, Text_Style.{font = .BOLD, size = 11.5 * S, color = Desk.ink_soft});
}
