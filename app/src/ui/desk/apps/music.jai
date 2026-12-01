// The desktop's Music Player (music/player.jai plays, music/library.jai
// lists): a lit display with the title, time and a scope; the transport
// buttons, Repeat and the volume; a seek bar; the pieces in groups. With no
// library yet it offers to copy the music from the disc, and shows the
// copy's progress. Space plays or pauses, Up/Down choose, Enter plays,
// Left/Right seek.

music_window_status :: () -> string, string {
    if music.extract  return tprint("Copying the music from the disc... %1%2", cast(s64) (music_extract_fraction(music.extract) * 100), "%"), "";
    if !music.lib.ok  return "No music yet", "";
    n := music.lib.tracks.count;
    if music.current >= 0 && music.current < n {
        t := *music.lib.tracks[music.current];
        state := ifx music.paused then "Paused" else "Playing";
        right := ifx t.kind == .SEQ then tprint("% · loop %", format_time(music.position), music.loops + 1)
                 else tprint("% / %", format_time(music.position), format_time(t.seconds));
        return tprint("% · %", state, t.title), right;
    }
    return tprint("% pieces", n), "Stopped";
}

music_window_title :: () -> string {
    if music.current >= 0 && music.current < music.lib.tracks.count  return tprint("Music Player - %", music.lib.tracks[music.current].title);
    return "Music Player";
}

music_window_closed :: () { music_stop(); }

draw_music :: (w: *Desk_Win, body: Rect, active: bool) {
    S := ui_scale();
    if !music.lib.loaded  music_library_load(*music.lib);
    draw_rect(body, Desk.face);
    salt := hash_id(tprint("music%", w.id));
    pad := 10 * S;

    if !music.lib.ok {
        draw_music_empty(body, salt);
        return;
    }
    tracks := music.lib.tracks;
    focused := active && desk.focus == w.id && !desk.modal && !menu_is_open();

    // --- The display: the title and time over a scope, lit like a car stereo.
    display := Rect.{body.x + pad, body.y + pad, body.w - 2 * pad, 64 * S};
    draw_field(display, rgb(0x0D2633));
    inner := inset(display, 2 * S);
    {
        push_clip(inner);
        draw_shape(.SCANLINES, inner, .{fill = TRANSPARENT, border_color = rgb(0x000000, 0.25), p1 = 3 * S});
        draw_music_scope(.{inner.x + inner.w * 0.55, inner.y + 6 * S, inner.w * 0.45 - 8 * S, inner.h - 12 * S});
        lit := Text_Style.{font = .HEAVY, size = 15 * S, color = rgb(0x7DE8FF)};
        dim := Text_Style.{font = .BOLD, size = 12 * S, color = rgb(0x7DE8FF, 0.6)};
        title := "Not playing";
        sub := tprint("% pieces · choose one and press Play", tracks.count);
        if music.current >= 0 && music.current < tracks.count {
            t := *tracks[music.current];
            title = t.title;
            sub = ifx t.kind == .SEQ then tprint("%   % · loop %", t.group, format_time(music.position), music.loops + 1)
                  else tprint("%   % / %", t.group, format_time(music.position), format_time(t.seconds));
            if music.paused  sub = tprint("%   (paused)", sub);
        }
        tw := inner.w * 0.55 - 12 * S;
        draw_text(ellipsize_middle(title, tw, lit), inner.x + 10 * S, inner.y + 9 * S, lit);
        draw_text(ellipsize_middle(sub, tw, dim), inner.x + 10 * S, inner.y + 33 * S, dim);
    }

    // --- The transport, Repeat and the volume.
    row_y := display.y + display.h + 8 * S;
    bh := 28 * S;
    bx := body.x + pad;
    tool :: (label: string, enabled := true) -> bool #expand {
        bw := text_width(label, Text_Style.{font = .BOLD, size = 13 * `S}) + 24 * `S;
        clicked := button(label, .{`bx, `row_y, bw, `bh}, .GEL_SMALL, tprint("music%", `w.id), enabled = enabled);
        `bx += bw + 6 * `S;
        return clicked;
    }
    playing := music_playing();
    if tool("Prev")  music_play(max(0, ifx music.current >= 0 then music.current - 1 else music.selected - 1));
    if tool(ifx playing then "Pause" else "Play")  music_toggle_pause();
    if tool("Stop", music.current >= 0)  music_stop();
    if tool("Next")  music_play(min(tracks.count - 1, (ifx music.current >= 0 then music.current else music.selected) + 1));
    if tool(ifx music.repeat then "Repeat: on" else "Repeat: off")  music.repeat = !music.repeat;

    // The volume: a slider like a scrollbar's thumb on a groove.
    vol_w := min(140 * S, body.x + body.w - pad - bx - 8 * S);
    if vol_w > 50 * S {
        groove := Rect.{body.x + body.w - pad - vol_w, row_y + bh / 2 - 2 * S, vol_w, 4 * S};
        draw_bevel(groove, sunken = true);
        knob_w := 11 * S;
        kx := groove.x + (groove.w - knob_w) * music.volume;
        knob := Rect.{kx, row_y + 4 * S, knob_w, bh - 8 * S};
        id := hash_id("volume", salt);
        interact(id, .{groove.x - knob_w / 2, row_y, groove.w + knob_w, bh}, focusable = false);
        if ui.active_id == id && input.mouse_down
            music.volume = clamp((input.mouse_x - groove.x - knob_w / 2) / max(groove.w - knob_w, 1), 0, 1);
        draw_bevel(knob);
        style := Text_Style.{font = .BOLD, size = 11 * S, color = Desk.ink_soft};
        draw_text("Volume", groove.x, row_y - 13 * S, style);
    }

    // --- The seek bar (XA and CD; a SEQ song loops, so it has none).
    seek := Rect.{body.x + pad, row_y + bh + 8 * S, body.w - 2 * pad, 12 * S};
    current := ifx music.current >= 0 && music.current < tracks.count then *tracks[music.current] else null;
    can_seek := current && current.kind != .SEQ && current.seconds > 0;
    fraction := ifx can_seek then music.position / current.seconds else ifx current then 1.0 else 0.0;
    seek_id := hash_id("seek", salt);
    interact(seek_id, ifx can_seek then seek else Rect.{}, focusable = false);
    if can_seek && ui.active_id == seek_id {
        fraction = clamp((input.mouse_x - seek.x) / seek.w, 0, 1);
        if input.mouse_released  music_send(.SEEK, seek = fraction * current.seconds);
    }
    if current  draw_aqua_progress(seek, fraction);
    else        draw_rect(seek, rgb(0xD2DDE7), seek.h / 2, border = 1 * S, border_color = rgb(0x8EA2B4));

    // --- The list: a heading per group, a row per piece.
    list := Rect.{body.x + pad, seek.y + seek.h + 10 * S, body.w - 2 * pad, body.y + body.h - pad - (seek.y + seek.h + 10 * S)};
    if list.h < 30 * S  return;
    draw_field(list, rgb(0xFFFFFF));
    view_all := inset(list, 2 * S);
    sb_w := 17 * S;
    view := Rect.{view_all.x, view_all.y, view_all.w - sb_w, view_all.h};
    row_h := 21 * S;
    head_h := 26 * S;
    total := 0.0;
    for tracks {
        if it_index == 0 || tracks[it_index - 1].group != it.group  total += head_h;
        total += row_h;
    }
    max_scroll := max(0.0, total - view.h);

    // Keys.
    if focused {
        for k: 0..input.key_count - 1 {
            key := input.keys[k];
            if key == .SPACE  music_toggle_pause();
            if key == .ENTER && music.selected >= 0  music_play(music.selected);
            if key == .UP    { music.selected = max(0, music.selected - 1); music_reveal(view, row_h, head_h); }
            if key == .DOWN  { music.selected = min(tracks.count - 1, music.selected + 1); music_reveal(view, row_h, head_h); }
            if (key == .LEFT || key == .RIGHT) && can_seek
                music_send(.SEEK, seek = music.position + (ifx key == .LEFT then -5.0 else 5.0));
        }
    }
    over := !ui.blocked && input.mouse_inside && contains(view, input.mouse_x, input.mouse_y);
    if over && input.wheel != 0  music.scroll -= input.wheel * 3 * row_h;

    // The scrollbar.
    sb := Rect.{view.x + view.w, view.y, sb_w, view.h};
    draw_shape(.CHECKER, sb, .{fill = rgb(0xFFFFFF), fill_bottom = rgb(0xD6DEE5), p1 = max(1.0, floor(S))});
    if max_scroll > 0 {
        th := max(18 * S, sb.h * view.h / total);
        id := hash_id("thumb", salt);
        music.scroll = clamp(music.scroll, 0, max_scroll);
        ty := sb.y + (sb.h - th) * music.scroll / max_scroll;
        thumb := Rect.{sb.x, ty, sb_w, th};
        interact(id, thumb, focusable = false);
        if ui.active_id == id && input.mouse_down {
            if input.mouse_pressed  music.grab = input.mouse_y - ty;
            else music.scroll = (input.mouse_y - music.grab - sb.y) / max(sb.h - th, 1) * max_scroll;
        }
        draw_bevel(thumb);
    }
    music.scroll = clamp(music.scroll, 0, max_scroll);

    push_clip(view);
    y := view.y - music.scroll;
    head := Text_Style.{font = .HEAVY, size = 11.5 * S, color = Desk.aqua_dark, tracking = 1.4 * S};
    style := Text_Style.{font = .BOLD, size = 13 * S, color = Desk.ink};
    time_style := Text_Style.{font = .BOLD, size = 12 * S, color = Desk.ink_soft};
    for * t: tracks {
        if it_index == 0 || tracks[it_index - 1].group != t.group {
            if y + head_h > view.y && y < view.y + view.h  desk_heading(to_upper_copy(t.group,, temp), view.x + 8 * S, y + 8 * S, view.x + view.w - 8 * S);
            y += head_h;
        }
        r := Rect.{view.x, y, view.w, row_h};
        y += row_h;
        if r.y + r.h < view.y || r.y > view.y + view.h  continue;
        id := hash_id(tprint("row%", it_index), salt);
        clicked := interact(id, ifx contains(view, input.mouse_x, input.mouse_y) then r else Rect.{}, focusable = false);
        if clicked {
            if music.last_row == it_index && ui.time - music.last_click < 0.45  music_play(it_index);
            music.selected = it_index;
            music.last_row = it_index;
            music.last_click = ui.time;
        }
        is_current := it_index == music.current;
        is_selected := it_index == music.selected;
        ink := Desk.ink;
        if is_selected {
            draw_rect(r, ifx focused then Desk.aqua_dark else rgb(0xB7C9DA));
            if focused  ink = rgb(0xFFFFFF);
        }
        mark := ifx is_current then (ifx music.paused then "•" else "▶") else "";
        style.color = ifx is_current && !is_selected then Desk.pink else ink;
        time_style.color = ifx is_selected && focused then rgb(0xFFFFFF, 0.8) else Desk.ink_soft;
        ty := r.y + (row_h - text_line_height(style)) / 2;
        if mark.count  draw_text(mark, r.x + 10 * S, ty, style);
        length := ifx t.kind == .SEQ then "loop" else format_time(t.seconds);
        lw := text_width(length, time_style);
        draw_text(ellipsize_middle(t.title, r.w - 40 * S - lw - 16 * S, style), r.x + 28 * S, ty, style);
        draw_text(length, r.x + r.w - lw - 10 * S, r.y + (row_h - text_line_height(time_style)) / 2, time_style);
    }
}

// Keeps the selected row in view.
music_reveal :: (view: Rect, row_h: float, head_h: float) {
    y := 0.0;
    tracks := music.lib.tracks;
    for tracks {
        if it_index == 0 || tracks[it_index - 1].group != it.group  y += head_h;
        if it_index == music.selected {
            if y < music.scroll  music.scroll = y - (ifx it_index == 0 then head_h else 0.0);
            if y + row_h > music.scroll + view.h  music.scroll = y + row_h - view.h;
            return;
        }
        y += row_h;
    }
}

// The last output as a line, or a flat glow when nothing plays.
draw_music_scope :: (r: Rect) {
    S := ui_scale();
    mid := r.y + r.h / 2;
    playing := music_playing();
    steps := 96;
    prev_x, prev_y: float;
    end := music.scope_pos;
    for k: 0..steps {
        f := cast(float) k / steps;
        x := r.x + f * r.w;
        v := 0.0;
        if playing {
            i := end - SCOPE_SIZE + cast(s64) (f * (SCOPE_SIZE - 1));
            v = cast(float) music.scope[(i % SCOPE_SIZE + SCOPE_SIZE) % SCOPE_SIZE] / 32768.0;
        }
        y := mid - clamp(v * 2.2, -1, 1) * r.h / 2;
        if k > 0 {
            dx := x - prev_x;
            dy := y - prev_y;
            len := sqrt(dx * dx + dy * dy);
            fade := smoothstep(0.0, 0.08, f) * (1 - smoothstep(0.92, 1.0, f));
            seg := Rect.{(prev_x + x) / 2 - len / 2 - 0.5 * S, (prev_y + y) / 2 - 1 * S, len + 1 * S, 2 * S};
            draw_shape(.ROUND_RECT, seg, .{fill = with_alpha(Desk.heart, 0.9 * fade), radius = 1 * S, rotation = atan2(dy, dx)});
        }
        prev_x = x;
        prev_y = y;
    }
}

// No library: why, and the way to get one.
draw_music_empty :: (body: Rect, salt: u64) {
    S := ui_scale();
    cx := body.x + body.w / 2;
    draw_icon_glyph(.MUSIC, cx - 24 * S, body.y + 30 * S, 48 * S);
    head := Text_Style.{font = .HEAVY, size = 16 * S, color = Desk.ink};
    text := Text_Style.{font = .BOLD, size = 13 * S, color = Desk.ink_soft};
    y := body.y + 96 * S;
    width := body.w - 60 * S;
    if music.extract {
        draw_text_centered("Copying the music from your disc...", cx, y, head);
        y += 34 * S;
        draw_aqua_progress(.{body.x + 40 * S, y, body.w - 80 * S, 16 * S}, music_extract_fraction(music.extract));
        y += 28 * S;
        for wrap_text("About 110 MB: the songs, the streamed music and the CD track. It only happens once.", width, text) {
            draw_text_centered(it, cx, y, text);
            y += text_line_height(text) * 1.2;
        }
        return;
    }
    draw_text_centered("No music yet", cx, y, head);
    y += 32 * S;
    disc := music_known_disc();
    message := ifx disc.count then "The music comes from your game's disc. Copy it now, and it's kept here to listen to whenever you like."
               else "The music comes from your game's disc. It's copied when you patch the disc or build the PC version.";
    for wrap_text(message, width, text) {
        draw_text_centered(it, cx, y, text);
        y += text_line_height(text) * 1.2;
    }
    y += 14 * S;
    if disc.count {
        bw := 190 * S;
        if button("Copy the music", .{cx - bw / 2, y, bw, 30 * S}, .GEL_SMALL, tprint("%", salt), enabled = !native_busy())
            music_extract_after(disc);
    }
}
