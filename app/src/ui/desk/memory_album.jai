// The Esc window's Memory Album. Read each slot once while paused, and
// share one texture between the print and its enlargement. Browsing
// never changes the hotkey slot until the player chooses Save or Load.

Album_Print :: struct {
    exists:   bool;
    problem:  string;
    saved_at: u64;
    image:    s32;
}

album: struct {
    prints: [STATE_SLOTS] Album_Print;
    selected: s32;    // 1..10, 0 until first draw
    confirm: bool;
}

album_close :: () {
    for album.prints  if it.image  renderer_free_image(it.image);
    album = .{};
}

draw_memory_album :: (page: Rect, salt: u64) {
    if !album.selected {
        album.selected = game_panel.settings.state_slot;
        for * photo, i: album.prints {
            preview := state_preview(cast(s32) i + 1);
            photo.exists = preview.exists;
            photo.problem = preview.problem;
            photo.saved_at = preview.saved_at;
            if preview.rgba.count  photo.image = renderer_create_image(preview.w, preview.h, preview.rgba.data);
        }
    }

    S := ui_scale();
    paper := inset(page, 4 * S);
    draw_rect(paper, rgb(0xFFF8FA), fill_bottom = rgb(0xF3DBE5), border = S, border_color = rgb(0xD7AFC1));
    draw_rect(inset(paper, 4 * S), TRANSPARENT, border = S, border_color = rgb(0xFFFFFF, 0.8));

    // Two rows of five prints. The game's TV is 4:3 even in video modes
    // whose stored pixels aren't square.
    caption := Text_Style.{font = .BOLD, size = 11 * S, color = Desk.ink_soft};
    for photo, i: album.prints {
        n := cast(s32) i + 1;
        card := Rect.{page.x + (18 + (i % 5) * 118) * S, page.y + (228 + (i / 5) * 108) * S, 108 * S, 100 * S};
        id := hash_id(tprint("album%", n), salt);
        clicked, anim := interact(id, card);
        if clicked {
            album.selected = n;
            album.confirm = false;
        }
        selected := n == album.selected;
        focused := ui.focus_visible && ui.focus_id == id;
        card.y -= 2 * S * anim.hover.value;
        if focused || ui.hot_id == id  draw_rect(inset(card, -3 * S), Desk.aqua, 4 * S);
        album_photo(card, photo, selected, false);
        label := Rect.{card.x + 5 * S, card.y + 80 * S, card.w - 10 * S, 18 * S};
        number := tprint("%", formatInt(n, minimum_digits = 2));
        draw_text(number, label.x + 2 * S, label.y + S, .{font = .HEAVY, size = 12 * S, color = ifx selected then Desk.pink else Desk.ink});
        when := ifx photo.problem.count then "Unavailable" else ifx photo.exists then state_time_text(photo.saved_at) else "Empty";
        draw_text(when, label.x + label.w - text_width(when, caption) - 2 * S, label.y + 2 * S, caption);
    }

    n := album.selected;
    photo := album.prints[n - 1];
    album_photo(.{page.x + 18 * S, page.y + 16 * S, 266 * S, 202 * S}, photo, false, true);
    x := page.x + 308 * S;
    y := page.y + 26 * S;
    w := page.w - 336 * S;
    draw_heart_small(x + 8 * S, y + 9 * S, 8 * S, Desk.pink);
    draw_text("MEMORY ALBUM", x + 24 * S, y, .{font = .HEAVY, size = 13 * S, tracking = 1.6 * S, color = rgb(0xA63966)});
    draw_rect(.{x, y + 26 * S, w, S}, rgb(0xEDB8CF));
    draw_text(tprint("Slot %", formatInt(n, minimum_digits = 2)), x, y + 36 * S, .{font = .HEAVY, size = 24 * S, color = Desk.ink});
    details := ifx photo.problem.count then photo.problem else ifx photo.exists then tprint("Saved %", state_time_text(photo.saved_at, full = true)) else "Empty slot";
    if album.confirm  details = tprint("Replace the save state in slot %?", n);
    draw_text(details, x, y + 72 * S, .{font = .BOLD, size = 13 * S, color = ifx album.confirm then rgb(0xA63966) else Desk.ink_soft});

    left := Rect.{x, y + 104 * S, (w - 12 * S) / 2, 32 * S};
    right := left;
    right.x += left.w + 12 * S;
    action := State_Request.NONE;
    if album.confirm {
        if button("Cancel", left, .GEL_SMALL, "album")  album.confirm = false;
        if button("Replace", right, .GEL_SMALL, "album")  action = .SAVE;
    } else {
        if button("Save", left, .GEL_SMALL, "album", enabled = runtime.memcards.saves_dir.count > 0) {
            if photo.exists  album.confirm = true;
            else  action = .SAVE;
        }
        if button("Load", right, .GEL_SMALL, "album", enabled = photo.exists && !photo.problem.count)  action = .LOAD;
    }
    if action != .NONE {
        game_panel.settings.state_slot = n;
        game_panel.state_action = action;
    }
    help := Text_Style.{font = .BOLD, size = 12 * S, color = Desk.ink_soft};
    draw_text("Select a slot to preview its save state.", x, y + 151 * S, help);
    draw_text("Your memory card saves stay separate.", x, y + 170 * S, help);
}

#scope_file

album_photo :: (card: Rect, photo: Album_Print, selected: bool, large: bool) {
    S := ui_scale();
    draw_shadow(card, 2 * S, 5 * S, rgb(0x6A2E46, 0.25), 2 * S);
    draw_rect(card, rgb(0xFFFFFF), 2 * S, border = (ifx selected then 2 else 1) * S,
              border_color = ifx selected then Desk.pink else rgb(0xCEB9C3));
    pic := inset(card, 5 * S);
    pic.h = pic.w * 0.75;
    if photo.image {
        draw_image(pic, photo.image, smooth = true);
    } else {
        draw_rect(pic, rgb(0xF4EDF2), fill_bottom = rgb(0xE9E0E9));
        cx, cy := rect_center(pic);
        draw_heart_small(cx, cy, (ifx large then 20 else 10) * S, rgb(0xD9BDCD));
        if large {
            text := ifx photo.exists then "Preview unavailable" else "No memory yet";
            draw_text_centered(text, cx, cy + 24 * S, .{font = .BOLD, size = 13 * S, color = Desk.ink_soft});
        }
    }
}
