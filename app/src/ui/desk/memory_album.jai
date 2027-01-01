// Shared by the desktop and the game's Esc window (separate processes).
// Browsing leaves the active hotkey slot alone until Save or Load.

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

// Disk reads on the desktop run off the UI thread. Only the renderer's
// thread creates textures. A closed or invalidated album discards its job.
Album_Task :: struct {
    #as using task: Task;
    saves_dir, code_hash: string;
    previews: [STATE_SLOTS] State_Preview;
    discard: bool;
}

album_task: *Album_Task;

album_start :: () {
    t := New(Album_Task);
    t.saves_dir = copy_string(nat.saves_dir);
    t.code_hash = copy_string(ifx nat.has_check then nat.code_hash else "");
    work :: (task: *Task) {
        t := cast(*Album_Task) task;
        for * p, i: t.previews {
            p.* = state_preview_at(cast(s32) i + 1, t.saves_dir, t.code_hash);
            p.rgba = cast([] u8) copy_string(cast(string) p.rgba);
            reset_temporary_storage();
        }
    }
    album_task = t;
    task_start(t, work);
}

album_set_print :: (i: s64, preview: State_Preview) {
    photo := *album.prints[i];
    photo.exists = preview.exists;
    photo.problem = preview.problem;   // static message
    photo.saved_at = preview.saved_at;
    if preview.rgba.count  photo.image = renderer_create_image(preview.w, preview.h, preview.rgba.data);
}

album_poll :: () {
    t := album_task;
    if !t || !task_finished(t)  return;
    if !t.discard  album.selected = game_settings.state_slot;
    for preview, i: t.previews {
        if !t.discard  album_set_print(i, preview);
        free(preview.rgba.data);
    }
    free(t.saves_dir);
    free(t.code_hash);
    free(t);
    album_task = null;
}

album_close :: () {
    if album_task  album_task.discard = true;
    for album.prints  if it.image  renderer_free_image(it.image);
    album = .{};
}

album_status :: () -> string {
    if nat.play  return "The game is running. Use Esc to open Memory Album there.";
    if nat.check_task || translations.job  return "Checking the game...";
    if nat.build  return "Building the PC game...";
    if nat.card_task  return "Importing a memory card...";
    if !nat.has_check  return "Choose your disc to view save states.";
    if nat.state != .CURRENT  return "Build the PC game before loading a save state.";
    if !album.selected  return "Opening Memory Album...";
    return "Choose a picture and click Load to resume the PC game.";
}

draw_memory_album :: (page: Rect, salt: u64) {
    S := ui_scale();
    gs := ifx desk_in_game then *game_panel.settings else *game_settings;
    if !album.selected {
        if !desk_in_game {
            if !album_task && !nat.check_task  album_start();
            draw_text_centered(album_status(), page.x + page.w / 2, page.y + page.h / 2,
                               .{font = .BOLD, size = 13 * S, color = Desk.ink_soft});
            return;
        }
        album.selected = gs.state_slot;
        for 1..STATE_SLOTS  album_set_print(it - 1, state_preview(cast(s32) it));
    }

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
    y := page.y + 18 * S;
    w := page.w - 336 * S;
    draw_heart_small(x + 8 * S, y + 9 * S, 8 * S, Desk.pink);
    draw_text("MEMORY ALBUM", x + 24 * S, y, .{font = .HEAVY, size = 13 * S, tracking = 1.6 * S, color = rgb(0xA63966)});
    draw_rect(.{x, y + 23 * S, w, S}, rgb(0xEDB8CF));
    draw_text(tprint("Slot %", formatInt(n, minimum_digits = 2)), x, y + 29 * S, .{font = .HEAVY, size = 20 * S, color = Desk.ink});
    details := ifx photo.problem.count then photo.problem else ifx photo.exists then tprint("Saved %", state_time_text(photo.saved_at, full = true)) else "Empty slot";
    if album.confirm  details = tprint("Replace the save state in slot %?", n);
    draw_text(details, x, y + 55 * S, .{font = .BOLD, size = 13 * S, color = ifx album.confirm then rgb(0xA63966) else Desk.ink_soft});

    left := Rect.{x, y + 80 * S, (w - 12 * S) / 2, 30 * S};
    right := left;
    right.x += left.w + 12 * S;
    action := State_Request.NONE;
    if !desk_in_game {
        load := Rect.{left.x, left.y, w, left.h};
        busy := native_busy() || nat.check_task || nat.card_task || translations.job;
        if !nat.has_check {
            if button("Choose Disc...", load, .GEL_SMALL, "album", enabled = !busy)  desk_do(.DISC);
        } else if nat.state != .CURRENT {
            if button("Set Up PC Game", load, .GEL_SMALL, "album", enabled = !busy)  open_launcher();
        } else if button("Load", load, .GEL_SMALL, "album", enabled = !busy && photo.exists && !photo.problem.count) {
            start_play(n);
        }
    } else if album.confirm {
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
    // Keep the keycaps within the height of the large print, clear of
    // the first row of photos even when a hovered card lifts up.
    album_shortcuts(gs, .{x, page.y + 140 * S, w, 66 * S});
}

#scope_file

album_shortcuts :: (gs: *Game_Settings, box: Rect) {
    S := ui_scale();
    label := Text_Style.{font = .BOLD, size = 11.5 * S, color = Desk.ink_soft};
    draw_text("In-game shortcuts", box.x, box.y, .{font = .HEAVY, size = 11.5 * S, color = rgb(0xA63966)});
    active := tprint("Active slot %", formatInt(gs.state_slot, minimum_digits = 2));
    draw_text(active, box.x + box.w - text_width(active, label), box.y, label);

    keys :: Hotkey.[.SAVE_STATE, .LOAD_STATE, .PREV_SLOT, .NEXT_SLOT];
    titles :: string.["Save", "Load", "Previous slot", "Next slot"];
    // Align each column to its longer binding. Leave room for a gap
    // between columns even for bindings like Page Down and Backspace.
    for col: 0..1 {
        x := box.x + col * (box.w + 12 * S) / 2;
        width := (box.w - 12 * S) / 2;
        first := hotkey_words(gs, keys[col]);
        second := hotkey_words(gs, keys[col + 2]);
        cap := max(30 * S, max(text_width(first, label), text_width(second, label)) + 10 * S);
        lower := titles[col + 2];
        if !col && cap + 6 * S + text_width(lower, label) > width  lower = "Prev slot";
        cap = min(cap, width - 6 * S - text_width(lower, label));
        for row: 0..1 {
            y := box.y + box.h - (42 - row * 23) * S;
            name := ifx row then second else first;
            key_style := label;
            tw := text_width(name, label);
            if tw > cap - 8 * S  key_style.size *= (cap - 8 * S) / tw;
            draw_rect(.{x, y, cap, 19 * S}, rgb(0xFFFDFE), 4 * S, border = S, border_color = rgb(0xD7AFC1));
            draw_text_centered(name, x + cap / 2, y + (19 * S - text_line_height(key_style)) / 2, key_style);
            draw_text(ifx row then lower else titles[col], x + cap + 6 * S, y + (19 * S - text_line_height(label)) / 2, label);
        }
    }
}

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
