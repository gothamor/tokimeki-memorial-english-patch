// The Control Panel: a folder of settings, each a property sheet with OK,
// Cancel and Apply. Display is Display Properties; Game, Date/Time, Mouse,
// Taskbar and Sounds are panels here; Add/Remove Programs is apps/install.jai, Updates apps/updates.jai. Settings live in desktop.ini (the
// game's default TV in settings.ini, as the launcher's own button).

Panel :: enum u8 { DISPLAY; GAME; DATE_TIME; MOUSE; TASKBAR; SOUNDS; PROGRAMS; UPDATES; TRANSLATIONS; }

PANEL_NAMES :: string.["Display", "Game", "Date/Time", "Mouse", "Taskbar", "Sounds", "Add/Remove Programs", "Updates", "Translations"];
PANEL_ICONS :: Icon_Kind.[.MONITOR, .GAMEPAD, .CLOCK, .MOUSE, .KEYS, .SOUND, .INSTALL, .WEB, .TEXT];
PANEL_TIPS  :: string.[
    "Changes the wallpaper and the effects of the screen.",
    "Chooses the game's disc, its TV and how each TV looks, and where its saves and build are.",
    "Shows the date and the time, and how the clock reads.",
    "Changes how fast a double click must be.",
    "Changes what the taskbar shows.",
    "Turns the system's sounds on or off.",
    INSTALL_PANEL_TIP,
    UPDATES_PANEL_TIP,
    "Chooses the English translation used for Play on PC and Patch Game.",
];

open_panel :: (panel: Panel, from := Rect.{}) {
    if panel == .DISPLAY { desk_open_window(.DISPLAY, from = from); return; }
    // (item 0 would be "no item": the panels are 1 up)
    w := desk_open_window(.PANEL, cast(s64) panel + 1, from);
    if ui.time - w.opened_at < 0.01 {
        if panel == .TRANSLATIONS { translation_start(.REFRESH); return; }
        w.display = files.display;
        w.crt = nat.crt;
        game_panel.looks = crt_looks;
        game_panel.white = crt_white;
        game_panel.curvature = crt_curvature;
        game_panel.scroll = 0;
        game_panel.settings = game_settings;
        game_panel.capture = -1;
        game_panel.controls_scroll = 0;
        game_panel.note = "";
    }
}

// The Game panel's settings before Apply (one Game panel at a time). In
// the game's Esc window (game_menu.jai) the same pages change the game at
// once: these are copied into it every frame.
game_panel: struct {
    looks:  [CRT_LOOKS.count] Crt_Look;
    white:  Crt_White;        // the colour temperature (all TVs)
    curvature: bool = true;   // curves on (all TVs; a TV may still be flat)
    scroll: float;    // the settings list, in pixels (whole rows)
    grab:   float;
    settings: Game_Settings;   // the Window and Controls tabs (native/src/settings.jai)
    capture: s32 = -1;         // the key box waiting for a key: button * 2 + slot
    controls_scroll, controls_grab: float;
    note:   string;            // a constant or temporary line under the Controls' intro
    close_menu: bool;          // the game's Esc window: go back to the game (a slot's Save or Load)
}

// What the Window and Controls tabs change (the window's last size is the
// game's, not the panel's).
game_panel_changed :: () -> bool {
    a := *game_panel.settings;
    b := *game_settings;
    if a.fullscreen != b.fullscreen || a.window_scale != b.window_scale || a.mouse != b.mouse  return true;
    if game_panel.white != crt_white || game_panel.curvature != crt_curvature  return true;
    if game_settings_options_differ(a, b)  return true;
    for 0..PAD_BUTTON_COUNT - 1 {
        if a.keys[it][0] != b.keys[it][0] || a.keys[it][1] != b.keys[it][1] || a.pad[it] != b.pad[it]  return true;
    }
    return false;
}

game_panel_apply :: () {
    a := *game_panel.settings;
    b := *game_settings;
    b.fullscreen = a.fullscreen;
    b.window_scale = a.window_scale;
    b.mouse = a.mouse;
    b.keys = a.keys;
    b.pad = a.pad;
    game_settings_copy_options(b, a);
    crt_white = game_panel.white;
    crt_curvature = game_panel.curvature;
    crt_settings_serial += 1;
}

CRT_WHITE_TITLES :: string.["The TV's own", "9300K, cool", "7500K", "6500K, warm"];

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
    if item == cast(s64) Panel.TRANSLATIONS + 1  return 470, 444;
    if item == cast(s64) Panel.GAME + 1  return 520, 580;
    if item == cast(s64) Panel.PROGRAMS + 1  return 460, 495;
    if item == cast(s64) Panel.UPDATES + 1  return 470, 540;
    return c.w, c.h;
}

panel_of :: (w: *Desk_Win) -> Panel { return cast(Panel) clamp(w.item - 1, 0, PANEL_NAMES.count - 1); }

panel_title :: (w: *Desk_Win) -> string {
    p := panel_of(w);
    if p == .TRANSLATIONS  return "Translation Properties";
    if p == .GAME  return "Game Properties";
    if p == .DATE_TIME  return "Date/Time Properties";
    if p == .PROGRAMS  return "Add/Remove Programs Properties";
    if p == .UPDATES  return "Updates";
    return tprint("% Properties", PANEL_NAMES[p]);
}

draw_panel :: (w: *Desk_Win, body: Rect) {
    S := ui_scale();
    draw_rect(body, Desk.face);
    salt := hash_id(tprint("panel%", w.id));
    p := panel_of(w);
    tab_names: [5] string;
    tab_names[0] = ifx p == .GAME then "Tokimeki Memorial" else ifx p == .DATE_TIME then "Date & Time" else ifx p == .TASKBAR then "Taskbar Options" else ifx p == .PROGRAMS then "Install/Uninstall" else ifx p == .UPDATES then "Version" else PANEL_NAMES[p];
    tab_names[1] = "CRT settings";
    tab_names[2] = "Display";
    tab_names[3] = "Controls";
    tab_names[4] = "Play";
    tabs: [] string = tab_names;
    if p != .GAME { tabs.count = 1; w.tab = 0; }
    page := desk_property_sheet(body, tabs, *w.tab, salt);
    if p == .TRANSLATIONS { draw_translations(w, body, page, salt); return; }
    d := *w.display;
    style := Text_Style.{font = .BOLD, size = 12.5 * S, color = Desk.ink};
    soft := Text_Style.{font = .BOLD, size = 12 * S, color = Desk.ink_soft};
    x := page.x + 16 * S;
    y := page.y + 16 * S;
    inner_w := page.w - 32 * S;
    changed := false;

    if p == {
      case .GAME;
        changed = w.crt != nat.crt || game_panel_changed();
        for crt_looks  if crt_look_differs(*game_panel.looks[it_index], *it)  changed = true;
        if w.tab != 3  game_panel.capture = -1;
        if w.tab == 1  draw_crt_page(w, page, salt);
        else if w.tab == 2  draw_window_page(w, page, salt);
        else if w.tab == 3  draw_controls_page(w, page, salt);
        else if w.tab == 4  draw_play_page(w, page, salt);
        else {
            draw_icon_glyph(.CDROM, x + 18 * S, y, 36 * S);
            draw_text("Tokimeki Memorial ~forever with you~", x + 48 * S, y + 2 * S, Text_Style.{font = .HEAVY, size = 13.5 * S, color = Desk.ink});
            status := ifx !nat.has_check then "No disc chosen yet" else ifx nat.state == .CURRENT then tprint("Built for this %, ready to play", HOST_MACHINE) else "Not built yet (or out of date)";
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
            draw_text("The TV and how it looks are on the CRT settings tab; the window,", x + 8 * S, y, soft);
            y += text_line_height(soft);
            draw_text("the keys, gamepads and the mouse on Window and Controls.", x + 8 * S, y, soft);
            y += text_line_height(soft) + 14 * S;
            desk_heading("FOLDERS", x, y, page.x + page.w - 14 * S);
            y += 24 * S;
            row :: (label: string, path: string, id: string) #expand {
                draw_text(label, x, y + 5 * S, style);
                box := Rect.{x + 70 * S, y, inner_w - 70 * S - 84 * S, 26 * S};
                draw_bevel(box, sunken = true, face = rgb(0xF4F7FA));
                draw_text(ellipsize_middle(path, box.w - 12 * S, soft), box.x + 6 * S, box.y + (box.h - text_line_height(soft)) / 2, soft);
                if button("Open", .{box.x + box.w + 8 * S, y - 1 * S, 76 * S, 28 * S}, .GEL_SMALL, id, enabled = path.count > 0)  open_folder(path);
                y += 34 * S;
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

      case .PROGRAMS;
        draw_install_page(w, page, salt);

      case .UPDATES;
        draw_updates_page(w, page, salt);

      case .SOUNDS;
        draw_icon_glyph(.SOUND, x + 18 * S, y, 36 * S);
        draw_text("ときめき OS can play little sounds: when it starts,", x + 48 * S, y + 2 * S, soft);
        draw_text("for an error, and when the Trash is emptied.", x + 48 * S, y + 20 * S, soft);
        y += 56 * S;
        desk_checkbox(x, y, inner_w, "Play system sounds", *d.sounds, salt);
        y += 30 * S;
        desk_checkbox(x + 22 * S, y, inner_w - 22 * S, "Play a sound when ときめき OS starts", *d.start_sound, salt, enabled = d.sounds);
        y += 34 * S;
        for name, i: SOUND_NAMES {
            if button(tprint("▶ %", name), .{x + (i % 2) * 180 * S, y + (i / 2) * 36 * S, 170 * S, 28 * S}, .GEL_SMALL, tprint("snd%", w.id))  play_system_sound(cast(System_Sound) i, force = true);
        }
        changed = d.sounds != files.display.sounds || d.start_sound != files.display.start_sound;
    }

    apply :: () #expand {
        if p == .GAME { nat.crt = w.crt; crt_looks = game_panel.looks; game_panel_apply(); save_settings(); }
        else {
            files.display = d.*;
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
        mx, my := cx + sin(angle) * length / 2, cy - cos(angle) * length / 2;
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
    // (In the game, the game behind is the preview.)
    box_w := 0.0;
    if desk_in_game {
        // In the game's Esc window, in the Live preview box's place: the
        // game behind is the preview, so it can be shown undimmed.
        dim_label := "Dim the game";
        box_w = text_width(dim_label, style) + 30 * S;
        desk_checkbox(right - box_w, y - 5 * S, box_w, dim_label, *game_menu_dim, salt);
    } else {
        preview_def := -1;
        for COMPANIONS  if it.kind == .CRT_PREVIEW  preview_def = it_index;
        if preview_def >= 0 && !(w.companions_offered & cast(u32) (1 << preview_def)) {
            w.companions_offered |= cast(u32) (1 << preview_def);
            desk_open_companion(w, preview_def);
        }
        preview_label := "Live preview";
        box_w = text_width(preview_label, style) + 30 * S;
        shown := companion_shown(w, .CRT_PREVIEW);
        if desk_checkbox(right - box_w, y - 5 * S, box_w, preview_label, *shown, salt)  desk_toggle_companion(w, preview_def);
    }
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
    desk_paragraph(x + 8 * S, *y, inner_w - 8 * S, soft, about);
    // Every TV's: the colour temperature (F5 in the game) and the curve (Shift+F4).
    y += 4 * S;
    has_tv := w.crt != 0;
    ls := style;
    if !has_tv  ls.color = Desk.ink_dim;
    draw_text("White (F5):", x + 8 * S, y + 6 * S, ls);
    white := desk_dropdown(.{x + 92 * S, y, 160 * S, 28 * S}, CRT_WHITE_TITLES, cast(s64) game_panel.white, hash_id("white", salt), enabled = has_tv);
    if white >= 0  game_panel.white = cast(Crt_White) white;
    // The switch for every TV's curve (a TV's own is under SCREEN below).
    desk_checkbox(x + 268 * S, y + 3 * S, inner_w - 268 * S, "Curves on (Shift+F4)", *game_panel.curvature, hash_id("curve", salt), enabled = has_tv);
    y += 36 * S;
    draw_etched(page.x + 12 * S, page.x + page.w - 12 * S, y);
    y += 8 * S;
    if w.crt == 0 {
        y += 6 * S;
        desk_paragraph(x + 8 * S, *y, inner_w - 8 * S, soft, "With no TV, the game's picture is shown as it is, pixel for pixel, so there's nothing to adjust. Choose a TV above to change its screen, signal, scanlines, mask, glow and colour.");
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
            // A view of the constant itself: `choices := ifx ...` would copy
            // the [4] string onto the stack, and the open menu keeps the
            // view (dropdown.choices) after this frame.
            choices: [] string = CRT_MASK_TITLES;
            if k.kind == .SIGNAL  choices = CRT_SIGNAL_TITLES;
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

// --- Game Properties ▸ Display ---

WINDOW_SIZE_CHOICES :: string.["As I left it", "640 x 480 (2x)", "960 x 720 (3x)", "1280 x 960 (4x)", "1600 x 1200 (5x)"];

// Fullscreen and the window's size when the game starts. The game keeps
// both as the player leaves them (F11 or Alt+Enter, dragging the window's
// edge); these change what it starts with next time.
draw_window_page :: (w: *Desk_Win, page: Rect, salt: u64) {
    S := ui_scale();
    style := Text_Style.{font = .BOLD, size = 12.5 * S, color = Desk.ink};
    soft := Text_Style.{font = .BOLD, size = 12 * S, color = Desk.ink_soft};
    x := page.x + 16 * S;
    y := page.y + 14 * S;
    inner_w := page.w - 32 * S;
    right := page.x + page.w - 14 * S;
    gs := *game_panel.settings;

    desk_heading("SCREEN", x, y, right);
    y += 24 * S;
    desk_checkbox(x + 8 * S, y, inner_w - 8 * S, ifx desk_in_game then "Fullscreen" else "Start in fullscreen", *gs.fullscreen, hash_id("fullscreen", salt));
    y += 28 * S;
    desk_paragraph(x + 8 * S, *y, inner_w - 8 * S, soft, "F11 or Alt+Enter switch while you play; the game starts the way you left it.");
    y += 14 * S;

    desk_heading("WINDOW", x, y, right);
    y += 24 * S;
    draw_text("Size:", x + 8 * S, y + 6 * S, style);
    current := ifx gs.window_scale > 0 then gs.window_scale - 1 else 0;
    pick := desk_dropdown(.{x + 60 * S, y, 200 * S, 28 * S}, WINDOW_SIZE_CHOICES, current, hash_id("winsize", salt));
    if pick >= 0  gs.window_scale = cast(s32) ifx pick == 0 then 0 else pick + 1;
    y += 38 * S;
    if gs.window_scale == 0 {
        last := ifx game_settings.window_w > 0 then tprint("Last time it was % x %.", game_settings.window_w, game_settings.window_h)
                else "It hasn't been resized yet: three times the PlayStation's picture, as large as the screen allows.";
        desk_paragraph(x + 8 * S, *y, inner_w - 8 * S, soft, tprint("The size you last gave it by dragging its edge. %", last));
    } else {
        desk_paragraph(x + 8 * S, *y, inner_w - 8 * S, soft, tprint("% times the PlayStation's 240 lines, so every line of the picture is the same height (smaller if the screen is).", gs.window_scale));
    }
    y += 14 * S;

    desk_heading("MOTION", x, y, right);
    y += 24 * S;
    draw_text("Frame pacing:", x + 8 * S, y + 6 * S, style);
    label_w := 118 * S;
    pick = desk_dropdown(.{x + label_w, y, min(300 * S, inner_w - label_w), 28 * S}, PACING_TITLES, cast(s64) gs.pacing, hash_id("pacing", salt));
    if pick >= 0  gs.pacing = cast(Pacing) pick;
    y += 36 * S;
    desk_paragraph(x + 8 * S, *y, inner_w - 8 * S, soft, PACING_ABOUT[gs.pacing]);
    status := ifx desk_in_game then pacing_status() else "";
    if status.count { y += 2 * S; desk_paragraph(x + 8 * S, *y, inner_w - 8 * S, soft, status); }
    y += 10 * S;
    desk_checkbox(x + 8 * S, y, inner_w - 8 * S, "CRT beam simulator (displays of 120 Hz and more)", *gs.beam, hash_id("beam", salt));
    y += 30 * S;
    draw_text("Brightness:", x + 8 * S, y + 6 * S, style);
    gain := 2;
    for BEAM_GAINS  if it == gs.beam_gain  gain = it_index;
    pick = desk_dropdown(.{x + label_w, y, min(300 * S, inner_w - label_w), 28 * S}, BEAM_GAIN_TITLES, gain, hash_id("beamgain", salt), enabled = gs.beam);
    if pick >= 0  gs.beam_gain = BEAM_GAINS[pick];
    y += 36 * S;
    desk_paragraph(x + 8 * S, *y, inner_w - 8 * S, soft, "Each refresh lights only the band a TV's beam would be drawing, fading like a phosphor: motion as clear as on a tube, which it flickers like.");
}

PACING_TITLES :: string.["Automatic", "Variable refresh (G-SYNC, FreeSync)", "The console's own clock"];
PACING_ABOUT :: string.[
    "On a 60, 120 or 240 Hz display the game follows its refresh, so every frame is shown equally long. Otherwise, the console's own clock.",
    "For G-SYNC and FreeSync displays: each frame is shown as soon as it's made, so the display refreshes at the console's own 59.83 frames a second.",
    "The console's 59.83 frames a second, shown at each refresh: a frame is now and then shown twice.",
];
BEAM_GAIN_TITLES :: string.["Brightest (less clear)", "Brighter", "Balanced", "Clearer", "Clearest (dimmer)"];

// --- Game Properties ▸ Controls ---

// The pad's buttons by their place, as a PlayStation pad has them (an Xbox
// pad's in brackets): what each sends to the game can be changed.
PAD_PLACE_TITLES :: string.["D-pad up", "D-pad down", "D-pad left", "D-pad right",
                            "Right button (Xbox B)", "Bottom button (Xbox A)", "Left button (Xbox X)", "Top button (Xbox Y)",
                            "Start (Options, Menu)", "Select (Share, View)", "L1 (LB)", "R1 (RB)", "L2 (LT)", "R2 (RT)"];

MOUSE_ABOUT :: "The game was made for the PlayStation Mouse too. Move the mouse over the game or click, and it takes over: the game's pointer follows yours, left click is ○, right click ×. A key or a gamepad button brings the pad back.";

HOTKEY_CAPTURE :: 100;   // game_panel.capture for hotkey H: HOTKEY_CAPTURE + H
PAD_FF_TITLES :: string.["None", "Left stick click (L3)", "Right stick click (R3)"];

// The keys for each of the PlayStation pad's buttons (two each), what the
// gamepads' buttons send, and the mouse. A click on a key box waits for a
// key; a right-click clears it. A key belongs to one button: giving it to
// another takes it from the first.
draw_controls_page :: (w: *Desk_Win, page: Rect, salt: u64) {
    S := ui_scale();
    style := Text_Style.{font = .BOLD, size = 12.5 * S, color = Desk.ink};
    soft := Text_Style.{font = .BOLD, size = 12 * S, color = Desk.ink_soft};
    x := page.x + 16 * S;
    y := page.y + 14 * S;
    inner_w := page.w - 32 * S;
    gs := *game_panel.settings;

    // A key for the box waiting for one (Esc gives up).
    if game_panel.capture >= 0 && input.vk_pressed {
        vk := input.vk_pressed;
        hotkey := game_panel.capture - HOTKEY_CAPTURE;   // a hotkey's box (else a button's)
        button := game_panel.capture / 2;
        slot := game_panel.capture % 2;
        title := ifx hotkey >= 0 then HOTKEY_TITLES[hotkey] else PAD_BUTTON_TITLES[button];
        reserved := array_find(RESERVED_KEYS, vk) || vk >= 256;
        if vk == 0x1B {
            game_panel.note = "";
            game_panel.capture = -1;
        } else if reserved {
            game_panel.note = HOST_KEYS_TAKEN;
        } else {
            game_panel.note = "";
            // A key is one button's or one hotkey's: it leaves the other.
            for *k, b: gs.keys  for s: 0..1  if k.*[s] == vk && !(hotkey < 0 && b == button && s == slot) {
                k.*[s] = 0;
                game_panel.note = tprint("% was the key for %; now it's for %.", key_name(vk), PAD_BUTTON_TITLES[b], title);
            }
            for *h, i: gs.hotkeys  if h.* == vk && i != hotkey {
                h.* = 0;
                game_panel.note = tprint("% was the key for %; now it's for %.", key_name(vk), HOTKEY_TITLES[i], title);
            }
            if hotkey >= 0  gs.hotkeys[hotkey] = vk;
            else gs.keys[button][slot] = vk;
            game_panel.capture = -1;
        }
        input.key_count = 0;   // the key is the box's, not the window's
    }

    restore_w := 136 * S;
    defaults: Game_Settings;
    differs := gs.mouse != defaults.mouse || memcmp(gs.hotkeys.data, defaults.hotkeys.data, size_of(type_of(gs.hotkeys))) != 0 || gs.pad_ff != defaults.pad_ff;
    for 0..PAD_BUTTON_COUNT - 1 {
        if gs.keys[it][0] != defaults.keys[it][0] || gs.keys[it][1] != defaults.keys[it][1] || gs.pad[it] != defaults.pad[it]  differs = true;
    }
    intro := ifx game_panel.capture >= 0 then "Press a key for it (Esc: leave it as it was)." else "Click a box, then press a key; right-click clears it.";
    intro_lines := wrap_text(intro, inner_w - restore_w - 12 * S, soft);
    intro_y := y + (ifx intro_lines.count > 1 then -3 * S else 6 * S);
    for line: intro_lines { if it_index < 2  draw_text(line, x, intro_y, soft); intro_y += text_line_height(soft); }
    if button("Restore Defaults", .{x + inner_w - restore_w, y - 1 * S, restore_w, 28 * S}, .GEL_SMALL, tprint("ctldef%", w.id), enabled = differs) {
        gs.keys = defaults.keys;
        gs.pad = defaults.pad;
        gs.mouse = defaults.mouse;
        gs.hotkeys = defaults.hotkeys;
        gs.pad_ff = defaults.pad_ff;
        game_panel.capture = -1;
        game_panel.note = "";
    }
    y += 32 * S;
    if game_panel.note.count  draw_text(ellipsize_middle(game_panel.note, inner_w, soft), x, y, Text_Style.{font = .BOLD, size = 12 * S, color = Desk.pink});
    y += 20 * S;

    // The rows, scrolled a row at a time as the CRT settings are.
    Row_Kind :: enum u8 { HEADING; KEY; HOTKEY; SWAP; PAD; PAD_FF; MOUSE; TEXT; }
    Row :: struct { kind: Row_Kind; index: s64; text: string; }
    rows: [..] Row;
    rows.allocator = temp;
    rh := 30 * S;
    list := Rect.{page.x + 4 * S, y, page.w - 8 * S, page.y + page.h - 6 * S - y};
    sb_w := 16 * S;
    array_add(*rows, .{kind = .HEADING, text = "KEYBOARD"});
    for 0..PAD_BUTTON_COUNT - 1  array_add(*rows, .{kind = .KEY, index = it});
    array_add(*rows, .{kind = .HEADING, text = "HOTKEYS"});
    for 0..HOTKEY_COUNT - 1  array_add(*rows, .{kind = .HOTKEY, index = it});
    array_add(*rows, .{kind = .HEADING, text = "GAMEPADS"});
    array_add(*rows, .{kind = .SWAP});
    for 0..PAD_BUTTON_COUNT - 1  array_add(*rows, .{kind = .PAD, index = it});
    array_add(*rows, .{kind = .PAD_FF});
    array_add(*rows, .{kind = .HEADING, text = "MOUSE"});
    array_add(*rows, .{kind = .MOUSE});
    for wrap_text(MOUSE_ABOUT, list.w - sb_w - 30 * S, soft)  array_add(*rows, .{kind = .TEXT, text = it});

    visible := max(1, cast(s64) (list.h / rh));
    sb := Rect.{list.x + list.w - sb_w, list.y, sb_w, visible * rh};
    sb_salt := hash_id("ctlsb", salt);
    if !ui.blocked && desk.owner == w.id && contains(list, input.mouse_x, input.mouse_y) && input.wheel != 0
        game_panel.controls_scroll -= input.wheel * rh;
    draw_v_scrollbar(sb, *game_panel.controls_scroll, *game_panel.controls_grab, rows.count * rh, visible * rh, rh, sb_salt);
    first := clamp(cast(s64) (game_panel.controls_scroll / rh + 0.5), 0, max(0, rows.count - visible));
    if ui.active_id != hash_id("thumb", sb_salt)  game_panel.controls_scroll = first * rh;

    lx := list.x + 14 * S;
    end := sb.x - 8 * S;
    label_w := 190 * S;
    m_x, m_y := input.mouse_x, input.mouse_y;
    over_page := !ui.blocked && desk.owner == w.id;
    clicked_box := false;
    for r: 0..visible - 1 {
        i := first + r;
        if i >= rows.count  break;
        ry := list.y + r * rh;
        row := rows[i];
        if row.kind == {
          case .HEADING;
            desk_heading(row.text, lx - 6 * S, ry + 9 * S, end);
          case .TEXT;
            draw_text(row.text, lx, ry + (rh - text_line_height(soft)) / 2, soft);
          case .MOUSE;
            desk_checkbox(lx, ry + 3 * S, end - lx, "Use the mouse as a PlayStation Mouse", *gs.mouse, hash_id("mouse", salt));
          case .SWAP;
            swapped := gs.pad[4] == 5 && gs.pad[5] == 4;
            if desk_checkbox(lx, ry + 3 * S, end - lx, "Confirm with the bottom button (as on Xbox pads)", *swapped, hash_id("swap", salt)) {
                if swapped { gs.pad[4] = 5; gs.pad[5] = 4; }
                else       { gs.pad[4] = 4; gs.pad[5] = 5; }
            }
          case .KEY;
            b := row.index;
            if gs.keys[b][0] != DEFAULT_KEYS[b][0] || gs.keys[b][1] != DEFAULT_KEYS[b][1]  draw_circle(lx - 7 * S, ry + rh / 2, 2.5 * S, Desk.pink);
            draw_text(PAD_BUTTON_TITLES[b], lx, ry + (rh - text_line_height(style)) / 2, style);
            box_w := (end - lx - 130 * S - 8 * S) / 2;
            for slot: 0..1 {
                box := Rect.{lx + 130 * S + slot * (box_w + 8 * S), ry + 3 * S, box_w, rh - 6 * S};
                code := cast(s32) (b * 2 + slot);
                waiting := game_panel.capture == code;
                clicked, _ := interact(hash_id(tprint("key%", code), salt), box, focusable = false);
                if clicked { game_panel.capture = code; game_panel.note = ""; clicked_box = true; waiting = true; }
                if over_page && input.right_pressed && contains(box, m_x, m_y) {
                    gs.keys[b][slot] = 0;
                    if waiting { game_panel.capture = -1; waiting = false; }
                }
                draw_field(box, ifx waiting then rgb(0xFFF0F6) else rgb(0xFFFFFF));
                if waiting  draw_rect(inset(box, 1 * S), TRANSPARENT, 3 * S, border = 1.5 * S, border_color = Desk.pink);
                vk := gs.keys[b][slot];
                text := ifx waiting then "Press a key..." else ifx vk then key_name(vk) else "-";
                ks := style;
                if waiting   ks.color = Desk.pink;
                else if !vk  ks.color = Desk.ink_dim;
                draw_text_centered(ellipsize_middle(text, box.w - 8 * S, ks), box.x + box.w / 2, box.y + (box.h - text_line_height(ks)) / 2, ks);
            }
          case .HOTKEY;
            h := row.index;
            if gs.hotkeys[h] != DEFAULT_HOTKEYS[h]  draw_circle(lx - 7 * S, ry + rh / 2, 2.5 * S, Desk.pink);
            draw_text(HOTKEY_TITLES[h], lx, ry + (rh - text_line_height(style)) / 2, style);
            box_w := (end - lx - 130 * S - 8 * S) / 2;
            box := Rect.{lx + 130 * S, ry + 3 * S, box_w, rh - 6 * S};
            code := cast(s32) (HOTKEY_CAPTURE + h);
            waiting := game_panel.capture == code;
            clicked, _ := interact(hash_id(tprint("hotkey%", h), salt), box, focusable = false);
            if clicked { game_panel.capture = code; game_panel.note = ""; clicked_box = true; waiting = true; }
            if over_page && input.right_pressed && contains(box, m_x, m_y) {
                gs.hotkeys[h] = 0;
                if waiting { game_panel.capture = -1; waiting = false; }
            }
            draw_field(box, ifx waiting then rgb(0xFFF0F6) else rgb(0xFFFFFF));
            if waiting  draw_rect(inset(box, 1 * S), TRANSPARENT, 3 * S, border = 1.5 * S, border_color = Desk.pink);
            vk := gs.hotkeys[h];
            text := ifx waiting then "Press a key..." else ifx vk then key_name(vk) else "-";
            ks := style;
            if waiting   ks.color = Desk.pink;
            else if !vk  ks.color = Desk.ink_dim;
            draw_text_centered(ellipsize_middle(text, box.w - 8 * S, ks), box.x + box.w / 2, box.y + (box.h - text_line_height(ks)) / 2, ks);
          case .PAD_FF;
            if gs.pad_ff != 2  draw_circle(lx - 7 * S, ry + rh / 2, 2.5 * S, Desk.pink);
            draw_text(ellipsize_middle("Fast-forward", label_w - 8 * S, style), lx, ry + (rh - text_line_height(style)) / 2, style);
            got := desk_dropdown(.{lx + label_w, ry + 3 * S, min(end - lx - label_w, 170 * S), rh - 6 * S}, PAD_FF_TITLES, gs.pad_ff,
                                 hash_id("padff", salt));
            if got >= 0  gs.pad_ff = cast(u8) got;
          case .PAD;
            b := row.index;
            if gs.pad[b] != DEFAULT_PAD[b]  draw_circle(lx - 7 * S, ry + rh / 2, 2.5 * S, Desk.pink);
            draw_text(ellipsize_middle(PAD_PLACE_TITLES[b], label_w - 8 * S, style), lx, ry + (rh - text_line_height(style)) / 2, style);
            got := desk_dropdown(.{lx + label_w, ry + 3 * S, min(end - lx - label_w, 170 * S), rh - 6 * S}, PAD_BUTTON_TITLES, gs.pad[b],
                                 hash_id(tprint("pad%", b), salt));
            if got >= 0  gs.pad[b] = cast(u8) got;
        }
    }
    // A click anywhere else stops waiting for a key.
    if game_panel.capture >= 0 && input.mouse_pressed && !clicked_box  game_panel.capture = -1;
}

// --- Game Properties ▸ Play ---

FF_SPEED_TITLES :: string.["2 times as fast", "3 times as fast", "4 times as fast", "6 times as fast", "8 times as fast", "As fast as it goes"];
FF_MODE_TITLES  :: string.["While the key is held", "Press to start, press to stop"];
STATE_SLOT_TITLES :: string.["Slot 1", "Slot 2", "Slot 3", "Slot 4", "Slot 5", "Slot 6", "Slot 7", "Slot 8", "Slot 9", "Slot 10"];

// A hotkey's key for a sentence ("Tab", or "no key").
hotkey_words :: (gs: *Game_Settings, h: Hotkey) -> string {
    vk := gs.hotkeys[h];
    return ifx vk then key_name(vk) else "(no key)";
}

// Fast-forward and save states: what the PC adds to the game.
draw_play_page :: (w: *Desk_Win, page: Rect, salt: u64) {
    S := ui_scale();
    style := Text_Style.{font = .BOLD, size = 12.5 * S, color = Desk.ink};
    soft := Text_Style.{font = .BOLD, size = 12 * S, color = Desk.ink_soft};
    x := page.x + 16 * S;
    y := page.y + 14 * S;
    inner_w := page.w - 32 * S;
    right := page.x + page.w - 14 * S;
    gs := *game_panel.settings;
    label_w := 96 * S;
    field_w := min(240 * S, inner_w - label_w - 8 * S);

    desk_heading("FAST-FORWARD", x, y, right);
    y += 24 * S;
    draw_text("Speed:", x + 8 * S, y + 6 * S, style);
    speed := 1;
    for FF_SPEEDS  if it == gs.ff_speed  speed = it_index;
    pick := desk_dropdown(.{x + label_w, y, field_w, 28 * S}, FF_SPEED_TITLES, speed, hash_id("ffspeed", salt));
    if pick >= 0  gs.ff_speed = FF_SPEEDS[pick];
    y += 36 * S;
    draw_text("The key:", x + 8 * S, y + 6 * S, style);
    pick = desk_dropdown(.{x + label_w, y, field_w, 28 * S}, FF_MODE_TITLES, cast(s64) gs.ff_toggle, hash_id("ffmode", salt));
    if pick >= 0  gs.ff_toggle = pick == 1;
    y += 36 * S;
    desk_checkbox(x + 8 * S, y, inner_w - 8 * S, "Play the sound sped up (off: silent)", *gs.ff_sound, hash_id("ffsound", salt));
    y += 30 * S;
    pad := ifx gs.pad_ff then tprint(", and so does a gamepad's %", ifx gs.pad_ff == 1 then "left stick click" else "right stick click") else "";
    desk_paragraph(x + 8 * S, *y, inner_w - 8 * S, soft, tprint("% fast-forwards%. ▶▶ shows at the top right while it runs; as fast as it goes, there's no sound.", hotkey_words(gs, .FAST_FORWARD), pad));
    y += 14 * S;

    desk_heading("SAVE STATES", x, y, right);
    y += 24 * S;
    if desk_in_game {
        // In the game: every slot, and Save or Load there (done as the
        // window closes, at the paused frame).
        // Two columns of five.
        rh := 27 * S;
        bw := 50 * S;
        col_w := (inner_w - 12 * S) / 2;
        for info, i: state_slots() {
            n := cast(s32) i + 1;
            cx := x + (i / 5) * (col_w + 12 * S);
            ry := y + (i % 5) * rh;
            current := n == gs.state_slot;
            if current  draw_rect(.{cx, ry, col_w, rh - 2 * S}, rgb(0xFFF0F6), 4 * S);
            draw_text(tprint("%", n), cx + 8 * S, ry + (rh - 2 * S - text_line_height(style)) / 2, style);
            when_text := ifx info.exists then state_time_text(info.saved_at) else "Empty";
            draw_text(when_text, cx + 32 * S, ry + (rh - 2 * S - text_line_height(soft)) / 2, soft);
            salt_n := tprint("slot%", n);
            if button("Save", .{cx + col_w - 2 * bw - 6 * S, ry + 1 * S, bw, rh - 4 * S}, .GEL_SMALL, salt_n) {
                gs.state_slot = n; game_settings.state_slot = n;
                state_request(.SAVE);
                game_panel.close_menu = true;
            }
            if button("Load", .{cx + col_w - bw - 2 * S, ry + 1 * S, bw, rh - 4 * S}, .GEL_SMALL, salt_n, enabled = info.exists) {
                gs.state_slot = n; game_settings.state_slot = n;
                state_request(.LOAD);
                game_panel.close_menu = true;
            }
        }
        y += 5 * rh + 8 * S;
        desk_paragraph(x + 8 * S, *y, inner_w - 8 * S, soft, tprint("% saves, % loads, % and % change the slot while you play.",
                    hotkey_words(gs, .SAVE_STATE), hotkey_words(gs, .LOAD_STATE), hotkey_words(gs, .PREV_SLOT), hotkey_words(gs, .NEXT_SLOT)));
        return;
    }
    draw_text("Slot:", x + 8 * S, y + 6 * S, style);
    pick = desk_dropdown(.{x + label_w, y, min(140 * S, field_w), 28 * S}, STATE_SLOT_TITLES, clamp(gs.state_slot - 1, 0, STATE_SLOTS - 1), hash_id("slot", salt));
    if pick >= 0  gs.state_slot = cast(s32) pick + 1;
    y += 38 * S;
    desk_paragraph(x + 8 * S, *y, inner_w - 8 * S, soft, tprint("% keeps the game exactly as it is in the slot, % brings it back, % and % change the slot.",
                hotkey_words(gs, .SAVE_STATE), hotkey_words(gs, .LOAD_STATE), hotkey_words(gs, .PREV_SLOT), hotkey_words(gs, .NEXT_SLOT)));
    y += 6 * S;
    desk_paragraph(x + 8 * S, *y, inner_w - 8 * S, soft, "States are apart from the memory card: loading one never changes your saves. They're kept beside the card, and only fit the build of the game they were made with: after the game is built again, older states may not load.");
    y += 14 * S;
    desk_paragraph(x + 8 * S, *y, inner_w - 8 * S, soft, "The keys can be changed on the Controls tab, under Hotkeys.");
}
