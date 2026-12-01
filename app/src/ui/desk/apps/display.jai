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
