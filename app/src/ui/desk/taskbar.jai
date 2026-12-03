// The taskbar: the start button, a button for each window, the footer's
// line and the tray.

// --- The taskbar ---

// Along the bottom: the start button, a button for each window (sharing the
// room, as Windows' do: their titles when there's space, else their icons),
// the footer's line (draw_footer) and the tray with the clock. Drawn over
// the windows, as a taskbar is.
draw_desk_taskbar :: (area: Rect) {
    S := ui_scale();
    W := cast(float) window_w;
    H := cast(float) window_h;
    line := max(1.0, floor(S));
    live := desk_interactive() && !desk.modal;
    bar := Rect.{area.x, H - TASKBAR_H * S, area.w, TASKBAR_H * S};
    draw_rect(bar, rgb(0xF0F4F8, 0.97), fill_bottom = rgb(0xD0DAE3, 0.97));
    draw_rect(.{bar.x, bar.y, bar.w, line}, Desk.shade);
    draw_rect(.{bar.x, bar.y + line, bar.w, line}, rgb(0xFFFFFF));
    m_x, m_y := input.mouse_x, input.mouse_y;
    over_bar := live && input.mouse_inside && contains(bar, m_x, m_y);
    handled_right := false;

    // Start.
    start := Rect.{STRIP_WIDTH * S + 5 * S, bar.y + 5 * S, 86 * S, bar.h - 9 * S};
    desk.start_button = start;
    clicked, a := interact(hash_id("desk-start"), ifx live then start else Rect.{}, focusable = false);
    start_open := menu.open && menu.ctx == .START;
    if clicked || (over_bar && input.right_released && contains(start, m_x, m_y)) {
        if start_open  menu_close(); else menu_open(.START, 0, start.x, start.y);
        handled_right = true;
    }
    down := start_open || a.press.value > 0.5;
    draw_bevel(start, sunken = down);
    push := ifx down then 1 * S else 0.0;
    draw_heart_small(start.x + 15 * S + push, start.y + start.h / 2 + push, 6.5 * S, rgb(0xE8445E));
    start_style := Text_Style.{font = .HEAVY, size = 14 * S, color = Desk.ink};
    draw_text("start", start.x + 27 * S + push, start.y + (start.h - text_line_height(start_style)) / 2 + push, start_style);

    // The windows' buttons share the room left of the shortest footer line.
    shortest := text_width("Fan translation, not affiliated with Konami  ·  Project page", Text_Style.{font = .BOLD, size = 12 * S});
    x := start.x + start.w + 6 * S;
    room := max(0.0, desk_footer_right() - 12 * S - shortest - 8 * S - x);
    tasks: [..] *Desk_Win;
    tasks.allocator = temp;
    for desk.wins  if !it.closed && !is_companion(it) && !is_dialog(it.kind)  array_add(*tasks, it);   // (a companion is under its owner's)
    // In the order they were opened (by id), as a taskbar keeps them.
    quick_sort(tasks, (a: *Desk_Win, b: *Desk_Win) -> s64 { return a.id - b.id; });
    gap := 4 * S;
    bw := ifx tasks.count then clamp((room - gap * (tasks.count - 1)) / tasks.count, 24 * S, 150 * S) else 0.0;
    if desk_compact()  bw = min(bw, start.h + 8 * S);
    top := desk_top();
    for w: tasks {
        if app.mode != .NATIVE  break;   // (on the split screen the buttons would run into the footer)
        r := Rect.{x, start.y, bw, start.h};
        w.task = r;
        for desk.wins  if it.companion_of == w.id  it.task = r;
        active := app.mode == .NATIVE && desk_visible(w) && (top == w || (top && group_root(top) == w));
        title := window_title(w);
        b_clicked, ba := interact(hash_id(tprint("%", w.id), hash_id("desk-task")), ifx live && !menu_is_open() then r else Rect.{}, focusable = false);
        if b_clicked  desk_task_click(w);
        if over_bar && input.right_released && contains(r, m_x, m_y) { menu_open(.WINDOW, w.id, m_x, m_y); handled_right = true; }
        pressed := active || ba.press.value > 0.5;
        draw_bevel(r, sunken = pressed, face = ifx active then rgb(0xF4F7FA) else Desk.face);
        kind := window_icon(w);
        if bw >= 80 * S {
            draw_icon_glyph(kind, r.x + 14 * S, r.y + (r.h - 16 * S) / 2, 16 * S);
            style := Text_Style.{font = ifx active then .HEAVY else .BOLD, size = 12.5 * S, color = Desk.ink};
            draw_text(ellipsize_middle(title, r.w - 34 * S, style), r.x + 26 * S, r.y + (r.h - text_line_height(style)) / 2, style);
        } else {
            draw_icon_glyph(kind, r.x + r.w / 2, r.y + (r.h - 16 * S) / 2, 16 * S);
        }
        if ba.hover.value > 0.5 && bw < 80 * S { desk.tip = title; desk.tip_x = r.x; desk.tip_y = r.y - 30 * S; }
        x += bw + gap;
    }
    desk.footer_left = x + 6 * S;

    // The clock (the real one), with the date when hovered.
    clock_style := Text_Style.{font = .BOLD, size = 12.5 * S, color = Desk.ink};
    now := to_calendar(current_time_consensus(), .LOCAL);
    clock := clock_text(now, files.display.clock_24h);
    show_clock := files.display.show_clock;
    extra := ifx nat.build then 22 * S else 0.0;
    tray_w := ifx show_clock then text_width(clock, clock_style) + 40 * S else 28 * S;
    tray_w = max(tray_w, ifx show_clock then 68 * S else 28 * S) + extra;
    tray := Rect.{W - tray_w - 6 * S, bar.y + 6 * S, tray_w, bar.h - 11 * S};
    draw_bevel(tray, sunken = true, face = rgb(0xE4EAF0));
    // The tray's one icon: a heart, beating while the game runs.
    beat := ifx nat.play && !reduced_motion then 1 + 0.25 * max(0.0, sin(ui.time * 6)) else 1.0;
    draw_tray_icons(tray.x + 4 * S + extra, tray.y + tray.h / 2);
    draw_heart_small(tray.x + 12 * S + extra, tray.y + tray.h / 2, 4.5 * S * beat, ifx nat.play then rgb(0xE8445E) else Desk.pink);
    tw := text_width(clock, clock_style);
    if show_clock  draw_text(clock, tray.x + tray.w - tw - 8 * S, tray.y + (tray.h - text_line_height(clock_style)) / 2, clock_style);
    clock_hit := Rect.{tray.x + extra, tray.y, tray.w - extra, tray.h};
    clock_clicked, clock_anim := interact(hash_id("desk-clock"), ifx live then clock_hit else Rect.{}, focusable = false);
    if clock_clicked  toggle_calendar();
    if clock_anim.hover.value > 0.5 && !desk_system.calendar {
        DAYS :: string.["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"];
        MONTHS :: string.["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];
        desk.tip = tprint("%, % %, %", DAYS[now.day_of_week_starting_at_0], MONTHS[now.month_starting_at_0], now.day_of_month_starting_at_0 + 1, now.year);
        if nat.play  desk.tip = tprint("Tokimeki Memorial is running  ·  %", desk.tip);
        desk.tip_x = W - 8 * S;
        desk.tip_y = bar.y - 30 * S;
    }

    // A right click anywhere else on the taskbar: its own menu.
    if over_bar && input.right_released && !handled_right && !menu_is_open()  menu_open(.TASKBAR, 0, m_x, m_y);
}
