// The Control Panel: a folder of settings, each a property sheet with OK,
// Cancel and Apply. Display is Display Properties; Game, Date/Time, Mouse,
// Taskbar and Sounds are panels here. Settings live in desktop.ini (the
// game's default TV in settings.ini, as the launcher's own button).

Panel :: enum u8 { DISPLAY; GAME; DATE_TIME; MOUSE; TASKBAR; SOUNDS; }

PANEL_NAMES :: string.["Display", "Game", "Date/Time", "Mouse", "Taskbar", "Sounds"];
PANEL_ICONS :: Icon_Kind.[.MONITOR, .GAMEPAD, .CLOCK, .MOUSE, .KEYS, .SOUND];
PANEL_TIPS  :: string.[
    "Changes the wallpaper and the effects of the screen.",
    "Chooses the game's disc, its TV and how each TV looks, and where its saves and build are.",
    "Shows the date and the time, and how the clock reads.",
    "Changes how fast a double click must be.",
    "Changes what the taskbar shows.",
    "Turns the system's sounds on or off.",
];

open_panel :: (panel: Panel, from := Rect.{}) {
    if panel == .DISPLAY { desk_open_window(.DISPLAY, from = from); return; }
    // (item 0 would be "no item": the panels are 1 up)
    w := desk_open_window(.PANEL, cast(s64) panel + 1, from);
    if ui.time - w.opened_at < 0.01 {
        w.display = files.display;
        w.crt = nat.crt;
        game_panel.looks = crt_looks;
        game_panel.scroll = 0;
    }
}

// The Game panel's CRT settings before Apply (one Game panel at a time).
game_panel: struct {
    looks:  [CRT_LOOKS.count] Crt_Look;
    scroll: float;    // the settings list, in pixels (whole rows)
    grab:   float;
}

draw_control_panel :: (w: *Desk_Win, body: Rect, active: bool) {
    S := ui_scale();
    draw_field(body, rgb(0xFFFFFF));
    salt := hash_id(tprint("cp%", w.id));
    cell_w, cell_h := 96 * S, 84 * S;
    cols := max(1, cast(s64) ((body.w - 16 * S) / cell_w));
    style := Text_Style.{font = .BOLD, size = 12 * S, color = Desk.ink};
    m_x, m_y := input.mouse_x, input.mouse_y;
    over := !ui.blocked && desk.owner == w.id && contains(body, m_x, m_y);
    for name, i: PANEL_NAMES {
        r := Rect.{body.x + 8 * S + (i % cols) * cell_w, body.y + 10 * S + (i / cols) * cell_h, cell_w, cell_h};
        cx := r.x + r.w / 2;
        selected := w.selected == i + 1;
        if over && contains(r, m_x, m_y) {
            if input.mouse_pressed {
                double := selected && ui.time - desk.last_click_time < files.display.double_click;
                w.selected = i + 1;
                desk.last_click_time = ui.time;
                if double  open_panel(cast(Panel) i, .{cx - 17 * S, r.y + 4 * S, 34 * S, 34 * S});
            }
            if ui.time - desk.hover_since > 0.7 { desk.tip = PANEL_TIPS[i]; desk.tip_x = m_x; desk.tip_y = m_y + 22 * S; }
        }
        draw_icon_glyph(PANEL_ICONS[i], cx, r.y + 4 * S, 34 * S);
        tw := text_width(name, style);
        s := style;
        if selected {
            draw_rect(.{cx - tw / 2 - 3 * S, r.y + 43 * S, tw + 6 * S, text_line_height(style) + 2 * S}, ifx active then Desk.aqua_dark else rgb(0xC9D3DD));
            if active  s.color = rgb(0xFFFFFF);
        }
        draw_text(name, cx - tw / 2, r.y + 44 * S, s);
    }
    if over && input.mouse_pressed {
        hit := false;
        for i: 0..PANEL_NAMES.count - 1 {
            r := Rect.{body.x + 8 * S + (i % cols) * cell_w, body.y + 10 * S + (i / cols) * cell_h, cell_w, cell_h};
            if contains(r, m_x, m_y)  hit = true;
        }
        if !hit  w.selected = 0;
    }
    if active && desk.focus == w.id && !menu_is_open() && !desk.modal && ui.time > w.opened_at  for k: 0..input.key_count - 1 {
        key := input.keys[k];
        if key == .ENTER && w.selected  open_panel(cast(Panel) (w.selected - 1));
        if key == .RIGHT  w.selected = min(w.selected + 1, PANEL_NAMES.count);
        if key == .LEFT   w.selected = max(w.selected - 1, 1);
    }
}

// The Game panel is taller than the others: its CRT settings list.
panel_size :: (item: s64) -> w: float, h: float {
    c := win_class(.PANEL);
    if item == cast(s64) Panel.GAME + 1  return 470, 580;
    return c.w, c.h;
}

panel_of :: (w: *Desk_Win) -> Panel { return cast(Panel) clamp(w.item - 1, 0, PANEL_NAMES.count - 1); }

panel_title :: (w: *Desk_Win) -> string {
    p := panel_of(w);
    if p == .GAME  return "Game Properties";
    if p == .DATE_TIME  return "Date/Time Properties";
    return tprint("% Properties", PANEL_NAMES[p]);
}

draw_panel :: (w: *Desk_Win, body: Rect) {
    S := ui_scale();
    draw_rect(body, Desk.face);
    salt := hash_id(tprint("panel%", w.id));
    p := panel_of(w);
    tab_names: [2] string;
    tab_names[0] = ifx p == .GAME then "Tokimeki Memorial" else ifx p == .DATE_TIME then "Date & Time" else ifx p == .TASKBAR then "Taskbar Options" else PANEL_NAMES[p];
    tab_names[1] = "CRT settings";
    tabs: [] string = tab_names;
    if p != .GAME { tabs.count = 1; w.tab = 0; }
    page := desk_property_sheet(body, tabs, *w.tab, salt);
    d := *w.display;
    style := Text_Style.{font = .BOLD, size = 12.5 * S, color = Desk.ink};
    soft := Text_Style.{font = .BOLD, size = 12 * S, color = Desk.ink_soft};
    x := page.x + 16 * S;
    y := page.y + 16 * S;
    inner_w := page.w - 32 * S;
    changed := false;

    if p == {
      case .GAME;
        changed = w.crt != nat.crt;
        for crt_looks  if crt_look_differs(*game_panel.looks[it_index], *it)  changed = true;
        if w.tab == 1  draw_crt_page(w, page, salt);
        else {
            draw_icon_glyph(.CDROM, x + 18 * S, y, 36 * S);
            draw_text("Tokimeki Memorial ~forever with you~", x + 48 * S, y + 2 * S, Text_Style.{font = .HEAVY, size = 13.5 * S, color = Desk.ink});
            status := ifx !nat.has_check then "No disc chosen yet" else ifx nat.state == .CURRENT then "Built for this PC, ready to play" else "Not built yet (or out of date)";
            draw_text(status, x + 48 * S, y + 22 * S, soft);
            y += 52 * S;
            draw_etched(page.x + 12 * S, page.x + page.w - 12 * S, y);
            y += 12 * S;
            desk_heading("TV", x, y, page.x + page.w - 14 * S);
            y += 24 * S;
            tv := CRT_PRESET_TITLES[w.crt];
            def := crt_default_look(w.crt);
            if crt_look_differs(*game_panel.looks[w.crt], *def)  tv = tprint("%, adjusted", tv);
            draw_text(tv, x + 8 * S, y, style);
            y += text_line_height(style) + 2 * S;
            draw_text("The TV and how it looks are on the CRT settings tab.", x + 8 * S, y, soft);
            y += text_line_height(soft) + 14 * S;
            desk_heading("FOLDERS", x, y, page.x + page.w - 14 * S);
            y += 24 * S;
            row :: (label: string, path: string, id: string) #expand {
                draw_text(label, `x, `y + 5 * `S, `style);
                box := Rect.{`x + 70 * `S, `y, `inner_w - 70 * `S - 84 * `S, 26 * `S};
                draw_bevel(box, sunken = true, face = rgb(0xF4F7FA));
                draw_text(ellipsize_middle(path, box.w - 12 * `S, `soft), box.x + 6 * `S, box.y + (box.h - text_line_height(`soft)) / 2, `soft);
                if button("Open", .{box.x + box.w + 8 * `S, `y - 1 * `S, 76 * `S, 28 * `S}, .GEL_SMALL, id, enabled = path.count > 0)  open_folder(path);
                `y += 34 * `S;
            }
            row("Saves:", nat.saves_dir, tprint("saves%", w.id));
            row("Build:", nat.build_dir, tprint("build%", w.id));
            y += 6 * S;
            busy := native_busy();
            built := nat.has_check && nat.state == .CURRENT;
            if button("Choose Disc...", .{x, y, 130 * S, 28 * S}, .GEL_SMALL, tprint("disc%", w.id), enabled = !nat.build)  desk_do(.DISC);
            if button(ifx built then "Rebuild" else "Build", .{x + 138 * S, y, 100 * S, 28 * S}, .GEL_SMALL, tprint("rb%", w.id), enabled = nat.has_check && !busy)
                desk_do(ifx built then Desk_Action.REBUILD else .BUILD);
        }

      case .DATE_TIME;
        now := to_calendar(current_time_consensus(), .LOCAL);
        // The month, with today.
        MONTHS :: string.["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];
        cal := Rect.{x, y, inner_w * 0.56, page.h - 32 * S};
        draw_text(tprint("% %", MONTHS[now.month_starting_at_0], now.year), cal.x, cal.y, Text_Style.{font = .HEAVY, size = 13.5 * S, color = Desk.ink});
        grid := Rect.{cal.x, cal.y + 26 * S, cal.w, cal.h - 30 * S};
        draw_field(grid, rgb(0xFFFFFF));
        draw_month(grid, now);
        // The clock.
        cr := min(inner_w * 0.2, 70 * S);
        ccx := x + inner_w * 0.8;
        ccy := y + 26 * S + cr + 4 * S;
        draw_analog_clock(ccx, ccy, cr, now);
        time := clock_text(now, d.clock_24h, seconds = true);
        draw_text_centered(time, ccx, ccy + cr + 12 * S, Text_Style.{font = .HEAVY, size = 14 * S, color = Desk.ink});
        desk_checkbox(ccx - cr - 10 * S, ccy + cr + 42 * S, cr * 2 + 40 * S, "24-hour clock", *d.clock_24h, salt);
        changed = d.clock_24h != files.display.clock_24h;

      case .MOUSE;
        desk_heading("DOUBLE-CLICK SPEED", x, y, page.x + page.w - 14 * S);
        y += 26 * S;
        draw_text("Slow", x, y + 6 * S, soft);
        draw_text("Fast", x + inner_w - text_width("Fast", soft), y + 6 * S, soft);
        // Fast at the right: the trackbar runs from 0.9 s down to 0.2 s.
        speed := 1.1 - d.double_click;
        desk_trackbar(.{x + 44 * S, y, inner_w - 88 * S, 30 * S}, *speed, 0.2, 0.9, salt);
        d.double_click = 1.1 - speed;
        y += 44 * S;
        draw_text(tprint("A double click is two clicks within % s.", formatFloat(d.double_click, trailing_width = 2)), x, y, soft);
        y += 30 * S;
        // The test area: a heart that opens with a double click this fast.
        test := Rect.{x, y, inner_w, page.y + page.h - 16 * S - y};
        draw_field(test, rgb(0xFFF6FA));
        draw_text("Test area: double-click the heart.", test.x + 10 * S, test.y + 8 * S, soft);
        hx, hy := test.x + test.w / 2, test.y + test.h / 2 + 8 * S;
        hr := min(test.h * 0.3, 30 * S);
        hit := Rect.{hx - hr, hy - hr, 2 * hr, 2 * hr};
        clicked, _ := interact(hash_id("heart", salt), hit, focusable = false);
        if clicked {
            if ui.time - w.grab_x < d.double_click { w.zoom = ifx w.zoom > 0 then 0.0 else 1.0; w.grab_x = 0; }
            else w.grab_x = ui.time;
        }
        open := w.zoom > 0;
        draw_shape(.HEART, .{hx - hr, hy - hr * 0.9, 2 * hr, 2 * hr * 0.92}, .{fill = ifx open then Desk.heart else TRANSPARENT, border = 2 * S, border_color = Desk.pink});
        if open  draw_text_centered("♥ Doki doki!", hx, hy + hr + 4 * S, Text_Style.{font = .HEAVY, size = 12 * S, color = Desk.pink});
        changed = d.double_click != files.display.double_click;

      case .TASKBAR;
        // A little taskbar showing the choice.
        bar := Rect.{x, y + 10 * S, inner_w, 30 * S};
        draw_rect(bar, rgb(0xE4EAF0), border = 1 * S, border_color = Desk.shade);
        draw_bevel(.{bar.x + 4 * S, bar.y + 4 * S, 60 * S, bar.h - 8 * S});
        draw_text("start", bar.x + 18 * S, bar.y + 7 * S, Text_Style.{font = .HEAVY, size = 12 * S, color = Desk.ink});
        if d.show_clock {
            tray := Rect.{bar.x + bar.w - 70 * S, bar.y + 4 * S, 66 * S, bar.h - 8 * S};
            draw_bevel(tray, sunken = true, face = rgb(0xE4EAF0));
            now := to_calendar(current_time_consensus(), .LOCAL);
            t := clock_text(now, d.clock_24h);
            draw_text(t, tray.x + tray.w - text_width(t, soft) - 6 * S, tray.y + 4 * S, soft);
        }
        y += 60 * S;
        desk_checkbox(x, y, inner_w, "Show the clock", *d.show_clock, salt);
        y += 30 * S;
        draw_text("The clock shows the date when the mouse rests on it, and a click", x, y, soft);
        draw_text("opens a calendar.", x, y + 18 * S, soft);
        changed = d.show_clock != files.display.show_clock;

      case .SOUNDS;
        draw_icon_glyph(.SOUND, x + 18 * S, y, 36 * S);
        draw_text("ときめき OS can play little sounds: when it starts,", x + 48 * S, y + 2 * S, soft);
        draw_text("for an error, and when the Trash is emptied.", x + 48 * S, y + 20 * S, soft);
        y += 56 * S;
        desk_checkbox(x, y, inner_w, "Play system sounds", *d.sounds, salt);
        y += 34 * S;
        for name, i: SOUND_NAMES {
            if button(tprint("▶ %", name), .{x + (i % 2) * 180 * S, y + (i / 2) * 36 * S, 170 * S, 28 * S}, .GEL_SMALL, tprint("snd%", w.id))  play_system_sound(cast(System_Sound) i, force = true);
        }
        changed = d.sounds != files.display.sounds;
    }

    apply :: () #expand {
        if `p == .GAME { nat.crt = `w.crt; crt_looks = game_panel.looks; save_settings(); }
        else {
            files.display = `d.*;
            files_changed();
        }
    }
    pressed := desk_sheet_buttons(body, changed, tprint("panel%", w.id));
    if pressed == .OK { apply(); w.closed = true; }
    if pressed == .CANCEL  w.closed = true;
    if pressed == .APPLY  apply();
}

// The clock's text: "13:05" or "1:05 PM" (with seconds when asked).
clock_text :: (now: Calendar_Time, h24: bool, seconds := false) -> string {
    sec := ifx seconds then tprint(":%", formatInt(now.second, minimum_digits = 2)) else "";
    if h24  return tprint("%1:%2%3", now.hour, formatInt(now.minute, minimum_digits = 2), sec);
    hour := now.hour % 12;
    if hour == 0  hour = 12;
    return tprint("%1:%2%3 %4", hour, formatInt(now.minute, minimum_digits = 2), sec, ifx now.hour < 12 then "AM" else "PM");
}

// A month's days in a grid, today circled.
draw_month :: (grid: Rect, now: Calendar_Time) {
    S := ui_scale();
    DAYS :: string.["S", "M", "T", "W", "T", "F", "S"];
    cw := grid.w / 7;
    ch := (grid.h - 4 * S) / 7;
    head := Text_Style.{font = .HEAVY, size = 11.5 * S, color = Desk.ink_soft};
    num := Text_Style.{font = .BOLD, size = 12 * S, color = Desk.ink};
    for d, i: DAYS  draw_text_centered(d, grid.x + cw * (i + 0.5), grid.y + 4 * S, head);
    // The weekday of the 1st, from today's.
    today := now.day_of_month_starting_at_0;
    first := (now.day_of_week_starting_at_0 - today % 7 + 7) % 7;
    MONTH_DAYS :: s64.[31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];
    days := MONTH_DAYS[now.month_starting_at_0];
    if now.month_starting_at_0 == 1 && ((now.year % 4 == 0 && now.year % 100 != 0) || now.year % 400 == 0)  days = 29;
    for k: 0..days - 1 {
        cell := first + k;
        cx := grid.x + cw * (cell % 7 + 0.5);
        cy := grid.y + 4 * S + ch * (cell / 7 + 1);
        if k == today  draw_circle(cx, cy + ch * 0.4, min(cw, ch) * 0.46, Desk.pink);
        s := num;
        if k == today  s.color = rgb(0xFFFFFF);
        else if cell % 7 == 0  s.color = Desk.pink;
        draw_text_centered(tprint("%", k + 1), cx, cy + ch * 0.4 - text_line_height(s) / 2, s);
    }
}

draw_analog_clock :: (cx: float, cy: float, r: float, now: Calendar_Time) {
    S := ui_scale();
    draw_circle(cx + 2 * S, cy + 3 * S, r, rgb(0x05303D, 0.2));
    draw_circle(cx, cy, r, rgb(0xFFFFFF), border = 2 * S, border_color = Desk.ink_soft);
    for k: 0..11 {
        a := k * TAU / 12;
        len := ifx k % 3 == 0 then r * 0.16 else r * 0.08;
        d := r - 4 * S - len / 2;
        mx, my := cx + sin(a) * d, cy - cos(a) * d;
        draw_shape(.ROUND_RECT, .{mx - 1.2 * S, my - len / 2, 2.4 * S, len}, .{fill = Desk.ink, rotation = a, radius = 1 * S});
    }
    hand :: (angle: float, length: float, width: float, color: Color) #expand {
        // A thin rect from the middle, turned.
        mx, my := `cx + sin(angle) * length / 2, `cy - cos(angle) * length / 2;
        draw_shape(.ROUND_RECT, .{mx - width / 2, my - length / 2, width, length}, .{fill = color, rotation = angle, radius = width / 2});
    }
    seconds := cast(float) now.second;
    minutes := now.minute + seconds / 60;
    hours := (now.hour % 12) + minutes / 60;
    hand(hours * TAU / 12, r * 0.5, 4 * S, Desk.ink);
    hand(minutes * TAU / 60, r * 0.75, 3 * S, Desk.ink);
    hand(seconds * TAU / 60, r * 0.82, 1.4 * S, Desk.pink);
    draw_circle(cx, cy, 3 * S, Desk.pink);
}

// The Game panel's CRT settings tab: the TV, its description, Restore
// Defaults, and what can be adjusted in that TV's look (present_d3d11.jai's
// CRT_KNOBS) as a list scrolled a row at a time. A change touches only the
// chosen TV; Apply keeps it in settings.ini (crt.TV.KEY=VALUE) and the game
// gets it when it starts (--crt-tweaks).
draw_crt_page :: (w: *Desk_Win, page: Rect, salt: u64) {
    S := ui_scale();
    style := Text_Style.{font = .BOLD, size = 12.5 * S, color = Desk.ink};
    soft := Text_Style.{font = .BOLD, size = 12 * S, color = Desk.ink_soft};
    x := page.x + 16 * S;
    y := page.y + 14 * S;
    inner_w := page.w - 32 * S;
    right := page.x + page.w - 14 * S;

    // The Live Preview beside it (a companion, companion.jai): opened by
    // itself the first time this tab shows, then by this box or the
    // window menu.
    preview_def := -1;
    for COMPANIONS  if it.kind == .CRT_PREVIEW  preview_def = it_index;
    if preview_def >= 0 && !(w.companions_offered & cast(u32) (1 << preview_def)) {
        w.companions_offered |= cast(u32) (1 << preview_def);
        desk_open_companion(w, preview_def);
    }
    preview_label := "Live preview";
    box_w := text_width(preview_label, style) + 30 * S;
    shown := companion_shown(w, .CRT_PREVIEW);
    if desk_checkbox(right - box_w, y - 5 * S, box_w, preview_label, *shown, salt)  desk_toggle_companion(w, preview_def);
    desk_heading("TV", x, y, right - box_w - 8 * S);
    y += 22 * S;
    restore_w := 136 * S;
    pick := desk_dropdown(.{x + 8 * S, y, inner_w - 16 * S - restore_w, 28 * S}, CRT_PRESET_TITLES, w.crt, hash_id("crt", salt));
    if pick >= 0 && pick != w.crt { w.crt = cast(s32) pick; game_panel.scroll = 0; }
    look := *game_panel.looks[w.crt];
    def := crt_default_look(w.crt);
    adjusted := crt_look_differs(look, *def);
    if button("Restore Defaults", .{x + inner_w - restore_w, y - 1 * S, restore_w, 28 * S}, .GEL_SMALL, tprint("crtdef%", w.id), enabled = adjusted)
        look.* = def;
    y += 34 * S;
    about := CRT_PRESET_ABOUT[w.crt];
    if adjusted  about = tprint("% Adjusted: the changes have a pink dot.", about);
    for line: wrap_text(about, inner_w - 8 * S, soft) {
        draw_text(line, x + 8 * S, y, soft);
        y += text_line_height(soft);
    }
    y += 8 * S;
    draw_etched(page.x + 12 * S, page.x + page.w - 12 * S, y);
    y += 8 * S;
    if w.crt == 0 {
        y += 6 * S;
        for line: wrap_text("With no TV, the game's picture is shown as it is, pixel for pixel, so there's nothing to adjust. Choose a TV above to change its screen, signal, scanlines, mask, glow and colour.", inner_w - 8 * S, soft) {
            draw_text(line, x + 8 * S, y, soft);
            y += text_line_height(soft);
        }
        return;
    }

    // The rows: a heading before each group, then its knobs.
    Row :: struct { heading: string; knob: s64; }
    rows: [..] Row;
    rows.allocator = temp;
    for CRT_KNOBS {
        if it.group.count  array_add(*rows, .{heading = it.group, knob = -1});
        array_add(*rows, .{knob = it_index});
    }
    rh := 30 * S;
    list := Rect.{page.x + 4 * S, y, page.w - 8 * S, page.y + page.h - 6 * S - y};
    visible := max(1, cast(s64) (list.h / rh));
    sb_w := 16 * S;
    sb := Rect.{list.x + list.w - sb_w, list.y, sb_w, visible * rh};
    sb_salt := hash_id("crtsb", salt);
    if !ui.blocked && desk.owner == w.id && contains(list, input.mouse_x, input.mouse_y) && input.wheel != 0
        game_panel.scroll -= input.wheel * rh;
    draw_v_scrollbar(sb, *game_panel.scroll, *game_panel.grab, rows.count * rh, visible * rh, rh, sb_salt);
    first := clamp(cast(s64) (game_panel.scroll / rh + 0.5), 0, max(0, rows.count - visible));
    if ui.active_id != hash_id("thumb", sb_salt)  game_panel.scroll = first * rh;   // whole rows, except while the thumb is dragged

    lx := list.x + 14 * S;
    label_w := 150 * S;
    value_w := 50 * S;
    end := sb.x - 8 * S;
    cx := lx + label_w;
    cw := end - value_w - 6 * S - cx;
    curved := crt_knob_get(look, CRT_KNOBS[0]) != 0;
    for r: 0..visible - 1 {
        i := first + r;
        if i >= rows.count  break;
        ry := list.y + r * rh;
        row := rows[i];
        if row.knob < 0 {
            desk_heading(row.heading, lx - 6 * S, ry + 9 * S, end);
            continue;
        }
        k := CRT_KNOBS[row.knob];
        v := crt_knob_get(look, k);
        moved := !crt_knob_same(v, crt_knob_get(*def, k));
        kid := hash_id(k.key, salt);
        if moved  draw_circle(lx - 7 * S, ry + rh / 2, 2.5 * S, Desk.pink);
        if k.kind == .ON || k.kind == .CURVED {
            on := v != 0;
            if desk_checkbox(lx, ry + 3 * S, end - lx, k.title, *on, kid)  crt_knob_set(look, k, ifx on then 1.0 else 0.0);
            continue;
        }
        // The bends mean nothing on a flat screen.
        enabled := curved || (k.key != "bend_x" && k.key != "bend_y");
        ls := style;
        if !enabled  ls.color = Desk.ink_dim;
        draw_text(ellipsize_middle(k.title, label_w - 8 * S, ls), lx, ry + (rh - text_line_height(ls)) / 2, ls);
        if k.kind == .SIGNAL || k.kind == .MASK {
            choices := ifx k.kind == .SIGNAL then CRT_SIGNAL_TITLES else CRT_MASK_TITLES;
            got := desk_dropdown(.{cx, ry + 3 * S, min(end - cx, 190 * S), rh - 6 * S}, choices, cast(s64) v, kid);
            if got >= 0  crt_knob_set(look, k, cast(float) got);
            continue;
        }
        value := v;
        desk_trackbar(.{cx, ry + 2 * S, cw, rh - 4 * S}, *value, k.lo, k.hi, kid, ticks = 5, enabled = enabled);
        if enabled && value != v  crt_knob_set(look, k, value);
        v = crt_knob_get(look, k);
        digits := ifx k.step >= 1 then 0 else ifx k.step >= 0.1 then 1 else ifx k.step >= 0.01 then 2 else 3;
        text := ifx k.kind == .KELVIN then tprint("%K", cast(s64) v) else tprint("%", formatFloat(v, trailing_width = digits, zero_removal = .NO));
        vs := soft;
        if !enabled       vs.color = Desk.ink_dim;
        else if moved     vs.color = Desk.pink;
        draw_text(text, end - text_width(text, vs), ry + (rh - text_line_height(vs)) / 2, vs);
    }
}
