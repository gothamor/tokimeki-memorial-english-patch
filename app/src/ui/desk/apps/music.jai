// The desktop's Music Player (music/player.jai plays, music/library.jai
// lists): a lit display with the title, time and a scope; the pieces in
// groups; at the bottom a deck in the style of Windows XP's Media Player,
// with the seek bar and its knob over round transport buttons and the
// volume. The deck's Visualizations button (or V) puts moving pictures in
// the list's place (music_vis.jai); the title bar's Mini Player button
// shrinks the window to the display and the deck. With no
// library yet it offers to copy the music from the disc, and shows the
// copy's progress. Space plays or pauses, Up/Down choose (with the
// visualizations shown: change them), Enter plays, Left/Right seek.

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
    display := Rect.{body.x + pad, body.y + pad, body.w - 2 * pad, MUSIC_DISPLAY_H * S};
    draw_field(display, rgb(0x0D2633));
    inner := inset(display, 2 * S);
    {
        push_clip(inner);
        draw_shape(.SCANLINES, inner, .{fill = TRANSPARENT, border_color = rgb(0x000000, 0.25), p1 = 3 * S});
        scope := Rect.{inner.x + inner.w * 0.55, inner.y + 6 * S, inner.w * 0.45 - 8 * S, inner.h - 12 * S};
        // The mini player has no list to swap: its visualizations go here.
        if music.mini && music.visuals  draw_music_visuals(scope, salt, compact = true);
        else draw_music_scope(scope);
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

    current := ifx music.current >= 0 && music.current < tracks.count then *tracks[music.current] else null;
    can_seek := current && current.kind != .SEQ && current.seconds > 0;
    draw_music_deck(.{body.x, body.y + body.h - MUSIC_DECK_H * S, body.w, MUSIC_DECK_H * S}, salt, current, can_seek, w);

    if focused {
        for k: 0..input.key_count - 1  if input.keys[k] == .V && !input.ctrl  music_toggle_visuals();
    }
    if music.mini {
        // Only the transport's keys: there's no list.
        if focused  for k: 0..input.key_count - 1 {
            key := input.keys[k];
            if key == .SPACE  music_toggle_pause();
            if (key == .LEFT || key == .RIGHT) && can_seek  music_send(.SEEK, seek = music.position + (ifx key == .LEFT then -5.0 else 5.0));
            if (key == .UP || key == .DOWN) && music.visuals  music_vis_step(ifx key == .UP then -1 else 1);
        }
        return;
    }

    // --- The list: a heading per group, a row per piece (or the visualizations).
    list_y := display.y + display.h + 8 * S;
    list := Rect.{body.x + pad, list_y, body.w - 2 * pad, body.y + body.h - MUSIC_DECK_H * S - 8 * S - list_y};
    if list.h < 30 * S  return;
    if music.visuals {
        draw_music_visuals(list, salt);
        if focused  for k: 0..input.key_count - 1 {
            key := input.keys[k];
            if key == .SPACE  music_toggle_pause();
            if key == .ENTER && music.selected >= 0  music_play(music.selected);
            if key == .UP || key == .DOWN  music_vis_step(ifx key == .UP then -1 else 1);
            if (key == .LEFT || key == .RIGHT) && can_seek  music_send(.SEEK, seek = music.position + (ifx key == .LEFT then -5.0 else 5.0));
        }
        return;
    }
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
        // Right-click: select it, and its menu (Play, Open File Location).
        if over && input.right_released && desk.owner == w.id && !menu_is_open() && contains(r, input.mouse_x, input.mouse_y) {
            music.selected = it_index;
            desk.focus = w.id;
            menu_open(.MEDIA_ITEM, w.id, input.mouse_x, input.mouse_y);
        }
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

// --- The deck at the bottom, after Windows XP's Media Player: a silver
// panel with the seek bar and its knob, under it the round glass transport
// (Stop, Prev, a bigger blue Play in a bezel, Next, Repeat) in the middle,
// and the volume at the right.

MUSIC_DECK_H :: 92.0;   // logical pixels
MUSIC_DISPLAY_H :: 64.0;

// The mini player: the display over the deck, nothing else (no status bar,
// not resizable). Its top right corner stays where the full window's is, so
// the title bar's button stays under the mouse.
MUSIC_MINI_W :: 420.0;   // room for the volume
MUSIC_MINI_H :: DESK_FRAME + DESK_TITLE + 2 + 10 + MUSIC_DISPLAY_H + 8 + MUSIC_DECK_H + DESK_FRAME;

music_toggle_mini :: (w: *Desk_Win) {
    music.mini = !music.mini;
    if w { w.last = .{}; w.home = desk_app_rect(w); }
    files_changed();   // kept in desktop.ini (music_view=)
}

// desktop.ini's music_view=<visuals>|<style>|<mini>.
music_view_line :: () -> string { return tprint("music_view=%|%|%\n", cast(s32) music.visuals, music.vis_style, cast(s32) music.mini); }

read_music_view :: (value: string) {
    parts := split(value, "|",, allocator = temp);
    number :: (i: s64) -> s64 #expand { if i >= parts.count  return 0; v, _ := string_to_int(parts[i]); return v; }
    music.visuals = number(0) != 0;
    music.vis_style = cast(s32) clamp(number(1), 0, VIS_STYLES.count - 1);
    music.mini = number(2) != 0;
}

Music_Glyph :: enum u8 { PLAY; PAUSE; STOP; PREV; NEXT; REPEAT; VISUALS; FOLDER; }

draw_music_deck :: (deck: Rect, salt: u64, current: *Music_Track, can_seek: bool, w: *Desk_Win) {
    S := ui_scale();
    pad := 12 * S;
    draw_rect(deck, rgb(0xF4F7FB), fill_bottom = rgb(0xC9D4E2));
    draw_rect(.{deck.x, deck.y, deck.w, 1 * S}, rgb(0x93A5BB));
    draw_rect(.{deck.x, deck.y + 1 * S, deck.w, 1 * S}, rgb(0xFFFFFF, 0.9));

    // The seek bar: elapsed time, the groove filled up to a knob, the length.
    // A SEQ song loops and has no length: its groove stays empty.
    seek_cy := deck.y + 18 * S;
    time_style := Text_Style.{font = .BOLD, size = 11.5 * S, color = Desk.ink_soft};
    right_text := ifx !current then "" else ifx current.kind == .SEQ then tprint("loop %", music.loops + 1) else format_time(current.seconds);
    lab_w := max(text_width("00:00", time_style), text_width(right_text, time_style));
    track := Rect.{deck.x + pad + lab_w + 10 * S, seek_cy - 3 * S, deck.w - 2 * pad - 2 * (lab_w + 10 * S), 6 * S};
    fraction := ifx can_seek then clamp(music.position / current.seconds, 0, 1) else 0.0;
    seek_id := hash_id("seek", salt);
    hit := Rect.{track.x - 8 * S, seek_cy - 9 * S, track.w + 16 * S, 18 * S};
    _, a := interact(seek_id, ifx can_seek then hit else Rect.{}, focusable = false);
    if can_seek && ui.active_id == seek_id {
        fraction = clamp((input.mouse_x - track.x) / track.w, 0, 1);
        if input.mouse_released  music_send(.SEEK, seek = fraction * current.seconds);
    }
    draw_rect(track, rgb(0xAFBCCC), track.h / 2, fill_bottom = rgb(0xEBF0F6), border = 1 * S, border_color = rgb(0x7A8CA3));
    if can_seek {
        fill := Rect.{track.x, track.y, max(track.h, track.w * fraction), track.h};
        draw_rect(fill, rgb(0x2B6BD0), track.h / 2, fill_bottom = rgb(0x8CC3F8), border = 1 * S, border_color = rgb(0x1B4C9A));
        draw_music_knob(track.x + track.w * fraction, seek_cy, 7.5 * S, a.hover.value, a.press.value);
    }
    if current {
        shown := ifx can_seek then fraction * current.seconds else music.position;
        left_text := format_time(shown);
        th := text_line_height(time_style);
        draw_text(left_text, track.x - 10 * S - text_width(left_text, time_style), seek_cy - th / 2, time_style);
        draw_text(right_text, track.x + track.w + 10 * S, seek_cy - th / 2, time_style);
    }

    // The transport, centered: Play in the middle.
    tracks := music.lib.tracks;
    cy := deck.y + 58 * S;
    big := 19 * S;
    small := 14 * S;
    gap := 9 * S;
    cx := deck.x + deck.w / 2;
    x_stop := cx - big - 4 * S - gap - small * 3 - gap;
    x_prev := cx - big - 4 * S - gap - small;
    x_next := cx + big + 4 * S + gap + small;
    x_rep  := cx + big + 4 * S + gap + small * 3 + gap;
    playing := music_playing();
    if music_orb(hash_id("stop", salt), x_stop, cy, small, .STOP, enabled = music.current >= 0)  music_stop();
    if music_orb(hash_id("prev", salt), x_prev, cy, small, .PREV)
        music_play(max(0, ifx music.current >= 0 then music.current - 1 else music.selected - 1));
    if music_orb(hash_id("play", salt), cx, cy, big, ifx playing then .PAUSE else .PLAY, big = true)  music_toggle_pause();
    if music_orb(hash_id("next", salt), x_next, cy, small, .NEXT)
        music_play(min(tracks.count - 1, (ifx music.current >= 0 then music.current else music.selected) + 1));
    if music_orb(hash_id("repeat", salt), x_rep, cy, small, .REPEAT, lit = music.repeat)  music.repeat = !music.repeat;

    // Visualizations, at the left, lit while shown; then the music's folder in Windows.
    orb_tip :: (x: float, text: string) #expand {
        if !ui.blocked && input.mouse_inside && abs(input.mouse_x - x) < `small && abs(input.mouse_y - `cy) < `small {
            desk.tip = text;
            desk.tip_x = input.mouse_x; desk.tip_y = input.mouse_y + 22 * `S;
        }
    }
    x_vis := deck.x + pad + small + 2 * S;
    if x_vis + small + 8 * S < x_stop - small {
        if music_orb(hash_id("visuals", salt), x_vis, cy, small, .VISUALS, lit = music.visuals)  music_toggle_visuals();
        orb_tip(x_vis, ifx music.visuals then "Show the list" else "Visualizations");
    }
    x_folder := x_vis + 2 * small + 6 * S;
    if x_folder + small + 8 * S < x_stop - small {
        folder := media_folder(w);
        if music_orb(hash_id("folder", salt), x_folder, cy, small, .FOLDER, enabled = folder.count > 0)  open_folder(folder);
        orb_tip(x_folder, "Open the music's folder in Windows");
    }

    // The volume at the right, when there's room: a speaker and a slider.
    room := deck.x + deck.w - pad - (x_rep + small + 12 * S);
    vol_w := min(80 * S, room - 38 * S);   // (the speaker and its gap take 32.5)
    if vol_w >= 36 * S {
        groove := Rect.{deck.x + deck.w - pad - 6 * S - vol_w, cy - 2.5 * S, vol_w, 5 * S};
        draw_music_speaker(groove.x - 10 * S - 15 * S * SPEAKER_WIDTH, cy, 15 * S, music.volume);
        id := hash_id("volume", salt);
        _, va := interact(id, .{groove.x - 8 * S, cy - 10 * S, groove.w + 16 * S, 20 * S}, focusable = false);
        if ui.active_id == id && input.mouse_down  music.volume = clamp((input.mouse_x - groove.x) / groove.w, 0, 1);
        draw_rect(groove, rgb(0xAFBCCC), groove.h / 2, fill_bottom = rgb(0xEBF0F6), border = 1 * S, border_color = rgb(0x7A8CA3));
        level := Rect.{groove.x, groove.y, max(groove.h, groove.w * music.volume), groove.h};
        draw_rect(level, rgb(0x2B6BD0), groove.h / 2, fill_bottom = rgb(0x8CC3F8), border = 1 * S, border_color = rgb(0x1B4C9A));
        draw_music_knob(groove.x + groove.w * music.volume, cy, 6.5 * S, va.hover.value, va.press.value);
    }
}

// A round glass button: silver, or blue in a silver bezel for Play.
music_orb :: (id: u64, cx: float, cy: float, r: float, glyph: Music_Glyph, big := false, lit := false, enabled := true) -> bool {
    S := ui_scale();
    clicked := false;
    h, p: float;
    if enabled {
        c, a := interact(id, .{cx - r, cy - r, 2 * r, 2 * r}, focusable = false);
        clicked = c;
        h = a.hover.value;
        p = a.press.value;
    }
    ball :: (cx: float, cy: float, r: float) -> Rect { return .{cx - r, cy - r, 2 * r, 2 * r}; }
    ink: Color;
    if big {
        bezel := r + 4 * S;
        draw_shadow(ball(cx, cy, bezel), bezel, 4 * S, rgb(0x0A2340, 0.30), 1.5 * S);
        draw_rect(ball(cx, cy, bezel), rgb(0xFFFFFF), bezel, fill_bottom = rgb(0xA5B3C6), border = 1 * S, border_color = rgb(0x74869F));
        if h > 0.01  draw_shape(.ROUND_RECT, ball(cx, cy, r + 2 * S), .{fill = rgb(0x8FD0FF, 0.55 * h), radius = r + 2 * S, softness = 5 * S});
        top    := mix(mix(rgb(0x1C52B8), rgb(0x3478E0), h), rgb(0x0F3A8C), p);
        bottom := mix(mix(rgb(0x67AAF0), rgb(0x95D0FF), h), rgb(0x3474C6), p);
        draw_rect(ball(cx, cy, r), top, r, fill_bottom = bottom, border = 1 * S, border_color = rgb(0x0C2F70));
        // Light coming up through the glass from below.
        draw_shape(.ELLIPSE, .{cx - r * 0.62, cy + r * 0.02, r * 1.24, r * 0.84}, .{fill = rgb(0xBDEBFF, 0.45 + 0.2 * h), softness = r * 0.3});
        ink = rgb(0xFFFFFF);
    } else {
        draw_shadow(ball(cx, cy, r), r, 3 * S, rgb(0x0A2340, 0.28), 1 * S);
        top    := mix(rgb(0xFFFFFF), rgb(0xF4F9FF), h);
        bottom := mix(rgb(0xBFC9D8), rgb(0xA8CDF3), h);
        if lit { top = rgb(0xE4F1FE); bottom = mix(rgb(0x8EC0F2), rgb(0x7DB6F0), h); }
        top    = mix(top, rgb(0xAEBED3), p);
        bottom = mix(bottom, rgb(0xEDF2F8), p);
        edge := ifx lit then rgb(0x2F65B0) else mix(rgb(0x7A8BA3), rgb(0x3D72BE), h);
        if !enabled { top = rgb(0xF3F5F8); bottom = rgb(0xD6DDE6); edge = rgb(0xA9B5C4); }
        draw_rect(ball(cx, cy, r), top, r, fill_bottom = bottom, border = 1 * S, border_color = edge);
        ink = ifx !enabled then rgb(0xA6B2C0) else ifx lit then rgb(0x1858C4) else rgb(0x223C63);
    }
    // The gloss over the top half.
    draw_shape(.ELLIPSE, .{cx - r * 0.68, cy - r * 0.93, r * 1.36, r * 0.9}, .{fill = rgb(0xFFFFFF, ifx big then 0.62 else 0.9), fill_bottom = rgb(0xFFFFFF, 0.06)});
    if big  { shadow := rgb(0x082a66, 0.45); draw_music_glyph(glyph, cx, cy + 1 * S + p * S, r * 0.78, shadow); }
    draw_music_glyph(glyph, cx, cy + p * S, ifx big then r * 0.78 else r * 1.0, ink);
    return clicked;
}

// The transport's symbols, in a g-sized square around (cx, cy).
draw_music_glyph :: (glyph: Music_Glyph, cx: float, cy: float, g: float, ink: Color) {
    S := ui_scale();
    // TRIANGLE points down; a quarter turn points it left or right.
    RIGHT :: -PI / 2;
    LEFT  ::  PI / 2;
    tri :: (x: float, y: float, s: float, rotation: float) #expand {
        draw_shape(.TRIANGLE, .{x - s / 2, y - s / 2, s, s}, .{fill = `ink, rotation = rotation});
    }
    if glyph == {
      case .PLAY;
        tri(cx + g * 0.08, cy, g * 0.8, RIGHT);
      case .PAUSE;
        bw := g * 0.24;
        draw_rect(.{cx - g * 0.32, cy - g * 0.36, bw, g * 0.72}, ink, 1 * S);
        draw_rect(.{cx + g * 0.08, cy - g * 0.36, bw, g * 0.72}, ink, 1 * S);
      case .STOP;
        s := g * 0.56;
        draw_rect(.{cx - s / 2, cy - s / 2, s, s}, ink, 1.5 * S);
      case .NEXT;
        tri(cx - g * 0.2,  cy, g * 0.46, RIGHT);
        tri(cx + g * 0.08, cy, g * 0.46, RIGHT);
        draw_rect(.{cx + g * 0.25, cy - g * 0.23, g * 0.11, g * 0.46}, ink, 0.5 * S);
      case .PREV;
        tri(cx + g * 0.2,  cy, g * 0.46, LEFT);
        tri(cx - g * 0.08, cy, g * 0.46, LEFT);
        draw_rect(.{cx - g * 0.36, cy - g * 0.23, g * 0.11, g * 0.46}, ink, 0.5 * S);
      case .FOLDER;
        // A folder: its tab, and the front a little lower.
        fw, fh := g * 0.84, g * 0.6;
        fx, fy := cx - fw / 2, cy - fh / 2 + g * 0.04;
        draw_rect(.{fx, fy - g * 0.1, fw * 0.42, g * 0.2}, ink, 1 * S);
        draw_rect(.{fx, fy, fw, fh}, ink, 1.2 * S);
      case .VISUALS;
        // An equalizer: three bars of different heights on a baseline.
        bw := g * 0.18;
        base := cy + g * 0.34;
        heights := float.[0.42, 0.72, 0.56];
        for h, i: heights  draw_rect(.{cx - g * 0.37 + i * g * 0.28, base - g * h, bw, g * h}, ink, 0.6 * S);
        draw_rect(.{cx - g * 0.44, base + 0.8 * S, g * 0.88, max(1.0, g * 0.07)}, ink, 0.5 * S);
      case .REPEAT;
        // The usual loop: a rounded rectangle with two gaps, an arrow
        // going right along the top and one going left along the bottom.
        t := max(g * 0.11, 1.4 * S);
        loop := Rect.{cx - g * 0.44, cy - g * 0.3, g * 0.88, g * 0.6};
        gap_a := cx + g * 0.04;   // the top arrow's tip; the gap runs to gap_b
        gap_b := cx + g * 0.3;
        pieces := Rect.[
            .{loop.x - 2 * S, loop.y - 2 * S, gap_a - loop.x + 2 * S, loop.h / 2 + 2 * S},                     // top left
            .{gap_b, loop.y - 2 * S, loop.x + loop.w - gap_b + 2 * S, loop.h / 2 + 2 * S},                     // top right
            .{loop.x - 2 * S, cy, (2 * cx - gap_b) - loop.x + 2 * S, loop.h / 2 + 2 * S},                      // bottom left
            .{2 * cx - gap_a, cy, loop.x + loop.w - (2 * cx - gap_a) + 2 * S, loop.h / 2 + 2 * S},             // bottom right
        ];
        for piece: pieces {
            push_clip(piece);
            draw_rect(loop, TRANSPARENT, g * 0.2, border = t, border_color = ink);
        }
        head := g * 0.34;
        tri(gap_a - head * 0.15, loop.y + t / 2, head, RIGHT);
        tri(2 * cx - gap_a + head * 0.15, loop.y + loop.h - t / 2, head, LEFT);
    }
}

// A slider's knob: a small glossy ball with a blue center.
draw_music_knob :: (cx: float, cy: float, r: float, hover: float, press: float) {
    S := ui_scale();
    rr := r * (1 + 0.12 * hover);
    knob := Rect.{cx - rr, cy - rr, 2 * rr, 2 * rr};
    draw_shadow(knob, rr, 3 * S, rgb(0x0A2340, 0.35), 1 * S);
    draw_rect(knob, mix(rgb(0xFFFFFF), rgb(0xDCE6F2), press), rr, fill_bottom = mix(rgb(0xBCC8D8), rgb(0x9CC6F2), hover),
              border = 1 * S, border_color = mix(rgb(0x4A6C99), rgb(0x2059B5), hover));
    draw_shape(.ELLIPSE, .{cx - rr * 0.62, cy - rr * 0.88, rr * 1.24, rr * 0.8}, .{fill = rgb(0xFFFFFF, 0.9), fill_bottom = rgb(0xFFFFFF, 0.1)});
    draw_circle(cx, cy + 0.5 * S, rr * 0.34, mix(rgb(0x2B6BD0), rgb(0x1A56C0), press));
}

// The volume's speaker, `h` tall from `x`, 1.5 h wide: a box, a cone
// flaring from it to the full height, and up to two round-ended waves by
// the level.
SPEAKER_WIDTH :: 1.5;

draw_music_speaker :: (x: float, cy: float, h: float, level: float) {
    S := ui_scale();
    ink := rgb(0x223C63);
    bw := h * 0.3;
    bh := h * 0.5;
    draw_rect(.{x, cy - bh / 2, bw, bh}, ink, h * 0.06);
    // The cone: a left-pointing triangle cut where it meets the box, so it
    // opens from the box's height (half) to the full height.
    joint := x + bw;
    right := joint + h * 0.5;
    {
        push_clip(.{joint - 0.5 * S, cy - h, h, 2 * h});
        draw_shape(.TRIANGLE, .{right - h, cy - h / 2, h, h}, .{fill = ink, rotation = PI / 2});
    }
    // The waves: arcs of 104 degrees around a point at the cone's mouth.
    t := max(h * 0.1, 1.5 * S);
    c := right - h * 0.04;
    wave :: (r: float) #expand {
        ANGLE :: 0.9;
        mid := r - `t / 2;
        ey := mid * sin(ANGLE);
        {
            push_clip(.{`c, `cy - ey, r + 2 * `S, 2 * ey});
            draw_circle(`c, `cy, r, TRANSPARENT, border = `t, border_color = `ink);
        }
        ex := `c + mid * cos(ANGLE);
        draw_circle(ex, `cy - ey, `t / 2, `ink);
        draw_circle(ex, `cy + ey, `t / 2, `ink);
    }
    if level > 0.02  wave(h * 0.42);
    if level > 0.5   wave(h * 0.74);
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
