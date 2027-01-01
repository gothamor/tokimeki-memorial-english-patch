// The system around the desktop: the clock's calendar, the tray's build
// icon and its balloons, the screen saver, "Starting ときめき OS..." and
// the shutdown screen, the Shut Down dialog, and the windows that were
// open last time coming back.

desk_system: struct {
    calendar:     bool;           // the clock's calendar is open
    calendar_rect: Rect;
    balloons:     [..] Balloon;
    last_input:   float;          // the last time the mouse or keyboard did anything
    last_mouse:   Desk_Offset;
    saver:        bool;           // the screen saver is on
    saver_kind:   s32;            // which one (a preview may show another)
    saver_from:   float;
    booted:       bool;           // the boot screen has been shown this session
    boot_at:      float = -100;   // when it began (it shows for BOOT_SECONDS)
    down_at:      float = -100;   // the shutdown screen
    down_then:    Shutdown_Choice;
    reopen:       [..] string;    // heap: "open=" records from desktop.ini, until they're reopened
    open_translations: bool;     // launcher shortcut, after startup restores the other windows
}

BOOT_SECONDS :: 2.4;
DOWN_SECONDS :: 1.5;

// --- The tray's balloons ---

Balloon :: struct {
    title:  string;   // heap
    text:   string;   // heap
    icon:   Icon_Kind;
    action: Desk_Action;   // what a click on it does
    at:     float;
}

desk_balloon :: (title: string, text: string, icon := Icon_Kind.APP, action := Desk_Action.NONE) {
    // One at a time, as Windows does: the newest replaces the one showing.
    for desk_system.balloons { free(it.title); free(it.text); }
    array_reset_keeping_memory(*desk_system.balloons);
    array_add(*desk_system.balloons, .{copy_string(title), copy_string(text), icon, action, ui.time});
}

draw_balloons :: () {
    if !desk_system.balloons.count || !desk_interactive()  return;
    S := ui_scale();
    b := *desk_system.balloons[0];
    age := ui.time - b.at;
    LIFE :: 8.0;
    if age > LIFE { free(b.title); free(b.text); array_reset_keeping_memory(*desk_system.balloons); return; }
    alpha := clamp(age / 0.2, 0, 1) * clamp((LIFE - age) / 0.5, 0, 1);
    old := global_alpha;
    defer global_alpha = old;
    global_alpha *= alpha;
    W := cast(float) window_w;
    H := cast(float) window_h;
    title_style := Text_Style.{font = .HEAVY, size = 13 * S, color = Desk.ink};
    text_style := Text_Style.{font = .BOLD, size = 12.5 * S, color = Desk.ink};
    lines := wrap_text(b.text, 250 * S, text_style);
    w := 300 * S;
    h := 40 * S + lines.count * 18 * S;
    r := Rect.{W - w - 12 * S, H - TASKBAR_H * S - h - 14 * S, w, h};
    draw_shadow(r, 8 * S, 6 * S, rgb(0x05303D, 0.3), 2 * S);
    draw_rect(r, Desk.tooltip, 8 * S, border = 1 * S, border_color = Desk.ink);
    // The tail, at the tray.
    draw_shape(.TRIANGLE, .{W - 60 * S, r.y + r.h - 1 * S, 14 * S, 10 * S}, .{fill = Desk.tooltip});
    draw_icon_glyph(b.icon, r.x + 20 * S, r.y + 8 * S, 20 * S);
    draw_text(b.title, r.x + 38 * S, r.y + 10 * S, title_style);
    for lines  draw_text(it, r.x + 14 * S, r.y + 34 * S + it_index * 18 * S, text_style);
    close := Rect.{r.x + r.w - 22 * S, r.y + 8 * S, 14 * S, 14 * S};
    draw_shape(.CROSS, inset(close, 3 * S), .{fill = Desk.ink_soft, p1 = 1.2 * S});
    if input.mouse_pressed && contains(r, input.mouse_x, input.mouse_y) && !menu_is_open() && !desk.modal {
        action := ifx contains(close, input.mouse_x, input.mouse_y) then Desk_Action.NONE else b.action;
        free(b.title); free(b.text);
        array_reset_keeping_memory(*desk_system.balloons);
        input.mouse_pressed = false;   // (not also a click on what's under it)
        if action != .NONE  desk_do(action);
    }
}

// --- The tray: the build's icon, the clock's calendar ---

// The tray's icons left of the heart (drawn by the taskbar). Returns the width used.
draw_tray_icons :: (x_right: float, cy: float) -> float {
    S := ui_scale();
    if !nat.build  return 0;
    // A disc turning, with the build's progress round it.
    cx := x_right - 10 * S;
    p := build_fraction(nat.build);
    draw_circle(cx, cy, 8 * S, rgb(0xFFFFFF), border = 1 * S, border_color = Desk.shade);
    draw_disc(cx, cy, 6 * S, spin = ui.time * 2);
    // The progress: a ring of dots filling.
    for k: 0..11 {
        a := k * TAU / 12;
        on := k < cast(s64) (p * 12 + 0.5);
        draw_circle(cx + sin(a) * 9.5 * S, cy - cos(a) * 9.5 * S, 1.3 * S, ifx on then Desk.green else rgb(0xC9D3DD));
    }
    hit := Rect.{cx - 10 * S, cy - 10 * S, 20 * S, 20 * S};
    if contains(hit, input.mouse_x, input.mouse_y) && !menu_is_open() {
        desk.tip = tprint("Building the PC version: %1%2", cast(s64) (p * 100), "%");
        desk.tip_x = cast(float) window_w - 8 * S;
        desk.tip_y = cast(float) window_h - TASKBAR_H * S - 30 * S;
    }
    return 22 * S;
}

toggle_calendar :: () { desk_system.calendar = !desk_system.calendar; }

draw_calendar_popup :: () {
    if !desk_system.calendar  return;
    if !desk_interactive() { desk_system.calendar = false; return; }
    S := ui_scale();
    W := cast(float) window_w;
    H := cast(float) window_h;
    now := to_calendar(current_time_consensus(), .LOCAL);
    r := Rect.{W - 262 * S, H - TASKBAR_H * S - 276 * S, 254 * S, 268 * S};
    desk_system.calendar_rect = r;
    draw_shadow(r, 0, 6 * S, rgb(0x05303D, 0.35), 3 * S);
    draw_rect(r, Desk.face, border = 1 * S, border_color = Desk.dark);
    time := clock_text(now, files.display.clock_24h, seconds = true);
    draw_text_centered(time, r.x + r.w / 2, r.y + 10 * S, Text_Style.{font = .HEAVY, size = 22 * S, color = Desk.ink});
    DAYS :: string.["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"];
    MONTHS :: string.["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];
    draw_text_centered(tprint("%, % %, %", DAYS[now.day_of_week_starting_at_0], MONTHS[now.month_starting_at_0], now.day_of_month_starting_at_0 + 1, now.year),
                       r.x + r.w / 2, r.y + 42 * S, Text_Style.{font = .BOLD, size = 12 * S, color = Desk.aqua_dark});
    grid := Rect.{r.x + 10 * S, r.y + 66 * S, r.w - 20 * S, r.h - 76 * S};
    draw_field(grid, rgb(0xFFFFFF));
    draw_month(grid, now);
    // A click anywhere else closes it (the clock's own click toggles it).
    if (input.mouse_pressed || input.right_pressed) && !contains(r, input.mouse_x, input.mouse_y) && input.mouse_y < H - TASKBAR_H * S
        desk_system.calendar = false;
}

// --- Activity, the screen saver, the boot and shutdown screens ---

// At the start of each frame: notes the mouse and keys, ends the screen
// saver (or the boot screen) on any input and keeps that input from
// reaching what's under it, and starts the saver after the idle time.
// Starts ときめき OS: the boot screen, then the start sound (if it's on in
// Control Panel ▸ Sounds; off by default) and the windows open last time. With "Skip the startup screen" (Display Properties, on by
// default) the sound and the windows come at once.
system_boot :: () {
    if !files.display.skip_boot { desk_system.boot_at = ui.time; return; }
    desk_system.boot_at = -100;
    if files.display.start_sound  play_system_sound(.START);
    reopen_windows();
}

system_frame :: () {
    moved := abs(input.mouse_x - desk_system.last_mouse.x) + abs(input.mouse_y - desk_system.last_mouse.y) > 2;
    desk_system.last_mouse = .{input.mouse_x, input.mouse_y};
    active := moved || input.mouse_pressed || input.right_pressed || input.key_count > 0 || input.text_count > 0 || input.wheel != 0 || input.mouse_down;
    if active  desk_system.last_input = ui.time;
    if !desk_interactive() { desk_system.saver = false; return; }

    // Starting ときめき OS: once a session, the first time the PC side opens.
    if !desk_system.booted { desk_system.booted = true; system_boot(); }
    booting := ui.time - desk_system.boot_at < BOOT_SECONDS;
    if booting && (input.mouse_pressed || input.key_count > 0)  desk_system.boot_at = ui.time - BOOT_SECONDS;   // skipped
    if !booting && desk_system.boot_at > 0 && ui.time - desk_system.boot_at < BOOT_SECONDS + 0.1 {
        if files.display.start_sound  play_system_sound(.START);
        desk_system.boot_at = -100;
        reopen_windows();
    }
    if booting || desk_system.saver || ui.time - desk_system.down_at < DOWN_SECONDS + 0.3 {
        if desk_system.saver && active && ui.time - desk_system.saver_from > 0.5  desk_system.saver = false;
        swallow_input();
        return;
    }
    // On the first visit from English Disc, reopen_windows raises the launcher.
    // Open the requested settings last so they keep the focus.
    if desk_system.open_translations {
        desk_system.open_translations = false;
        control := desk_open_window(.CONTROL);
        control.selected = cast(s64) Panel.TRANSLATIONS + 1;
        open_panel(.TRANSLATIONS);
    }
    d := files.display;
    if d.saver > 0 && !nat.play && !window_minimized && ui.time - desk_system.last_input > d.saver_minutes * 60.0 {
        desk_system.saver = true;
        desk_system.saver_kind = d.saver;
        desk_system.saver_from = ui.time;
        menu_close();
    }
}

// Starts the screen saver now (Display Properties' Preview).
saver_preview :: (kind: s32) {
    if kind <= 0  return;
    desk_system.saver = true;
    desk_system.saver_kind = kind;
    desk_system.saver_from = ui.time;
    desk_system.last_input = ui.time;
}

swallow_input :: () {
    input.mouse_pressed = false;
    input.mouse_released = false;
    input.right_pressed = false;
    input.right_released = false;
    input.key_count = 0;
    input.text_count = 0;
    input.wheel = 0;
    input.alt_char = 0;
}

// Over everything, at the end of the frame.
draw_system_overlay :: () {
    if !desk_interactive()  return;
    S := ui_scale();
    full := Rect.{0, 0, cast(float) window_w, cast(float) window_h};
    if desk_system.saver {
        fade := clamp((ui.time - desk_system.saver_from) / 0.6, 0, 1);
        old := global_alpha;
        global_alpha = fade;
        draw_saver(desk_system.saver_kind, full, ui.time - desk_system.saver_from);
        global_alpha = old;
    }
    // (under the app's own title bar, which stays usable)
    screen := Rect.{0, CAPTION_HEIGHT * S, full.w, full.h - CAPTION_HEIGHT * S};
    boot := ui.time - desk_system.boot_at;
    if boot >= 0 && boot < BOOT_SECONDS + 0.5  draw_boot_screen(screen, boot);
    down := ui.time - desk_system.down_at;
    if down >= 0 && down < DOWN_SECONDS + 0.3 {
        draw_down_screen(screen, down);
        if down >= DOWN_SECONDS && desk_system.down_then != .NONE {
            choice := desk_system.down_then;
            desk_system.down_then = .NONE;
            if choice == {
              case .SHUT_DOWN; input.close_requested = true;
              case .RESTART;   system_boot();   // and it starts again
            }
        }
    }
}

// "Starting ときめき OS...": the logo, a bar filling; fades out at the end.
draw_boot_screen :: (r: Rect, t: float) {
    S := ui_scale();
    old := global_alpha;
    defer global_alpha = old;
    global_alpha = clamp((BOOT_SECONDS + 0.5 - t) / 0.5, 0, 1);
    draw_rect(r, rgb(0x0E3A4A), fill_bottom = rgb(0x05202C));
    cx, cy := r.x + r.w / 2, r.y + r.h * 0.42;
    beat := 1 + 0.06 * sin(t * 7);
    hr := 54 * S * beat;
    draw_shape(.HEART, .{cx - hr, cy - hr * 0.9, 2 * hr, 2 * hr * 0.92}, .{fill = rgb(0xFF7EB6), fill_bottom = rgb(0xE8445E)});
    draw_text_centered("ときめき OS", cx, cy + 70 * S, Text_Style.{font = .HEAVY, size = 34 * S, color = rgb(0xFFFFFF)});
    draw_text_centered("forever with you", cx, cy + 116 * S, Text_Style.{font = .BOLD, size = 14 * S, color = rgb(0xA4E6EE), tracking = 4 * S});
    bar := Rect.{cx - 130 * S, cy + 160 * S, 260 * S, 12 * S};
    draw_rect(bar, rgb(0x000000, 0.3), 6 * S, border = 1 * S, border_color = rgb(0xA4E6EE, 0.5));
    p := clamp(t / (BOOT_SECONDS - 0.2), 0, 1);
    draw_rect(.{bar.x + 2 * S, bar.y + 2 * S, (bar.w - 4 * S) * p, bar.h - 4 * S}, rgb(0xA4E6EE), 4 * S, fill_bottom = rgb(0x3EA6BD));
    draw_text_centered("Starting ときめき OS...", cx, bar.y + 22 * S, Text_Style.{font = .BOLD, size = 12.5 * S, color = rgb(0xCFEFF4)});
    draw_text_centered("(click to skip)", cx, r.y + r.h - 40 * S, Text_Style.{font = .BOLD, size = 11 * S, color = rgb(0xCFEFF4, 0.5)});
}

draw_down_screen :: (r: Rect, t: float) {
    S := ui_scale();
    old := global_alpha;
    defer global_alpha = old;
    global_alpha = clamp(t / 0.3, 0, 1);
    draw_rect(r, rgb(0x0E3A4A), fill_bottom = rgb(0x05202C));
    cx, cy := r.x + r.w / 2, r.y + r.h * 0.45;
    hr := 40 * S * (1 - 0.3 * clamp(t / DOWN_SECONDS, 0, 1));
    draw_shape(.HEART, .{cx - hr, cy - hr * 0.9, 2 * hr, 2 * hr * 0.92}, .{fill = rgb(0xFF7EB6, 0.8)});
    text := ifx desk_system.down_then == .RESTART || (desk_system.down_then == .NONE && desk_system.boot_at > desk_system.down_at) then "ときめき OS is restarting..." else "ときめき OS is shutting down...";
    draw_text_centered(text, cx, cy + 60 * S, Text_Style.{font = .HEAVY, size = 18 * S, color = rgb(0xFFFFFF)});
    draw_text_centered("See you soon ♥", cx, cy + 92 * S, Text_Style.{font = .BOLD, size = 13 * S, color = rgb(0xA4E6EE)});
}

// --- The screen savers ---

SAVER_NAMES :: string.["(None)", "Flying Hearts", "Falling Petals", "Marquee"];

// Draws a screen saver into a rect (the whole window, or Display
// Properties' little monitor), `t` seconds in.
draw_saver :: (kind: s32, r: Rect, t: float) {
    S := ui_scale();
    push_clip(r);
    draw_rect(r, rgb(0x000000));
    rand :: (i: s64, salt: s64) -> float {
        x := cast,no_check(u32) (i * 2654435761 + salt * 40503 + 12345);
        x ^= x >> 13; x *= 1274126177; x ^= x >> 16;
        return cast(float) (x & 0xFFFF) / 65535.0;
    }
    scale := r.w / 1000.0;
    if kind == {
      case 1;
        // Hearts flying out of the screen, a starfield of them.
        cx, cy := r.x + r.w / 2, r.y + r.h / 2;
        N :: 110;
        for i: 0..N - 1 {
            speed := 0.18 + rand(i, 1) * 0.12;
            z := 1 - fmod_cycling(rand(i, 2) + t * speed, 1.0);   // 1 far .. 0 near
            if z < 0.02  continue;
            x := (rand(i, 3) - 0.5) * 2;
            y := (rand(i, 4) - 0.5) * 2;
            px := cx + x / z * r.w * 0.18;
            py := cy + y / z * r.h * 0.18;
            size := (1 - z) * 26 * scale + 1;
            hue := rand(i, 5);
            color := ifx hue < 0.33 then rgb(0xFF7EB6) else ifx hue < 0.66 then rgb(0xE8445E) else rgb(0xFFC2DA);
            old := global_alpha;
            global_alpha *= clamp((1 - z) * 2, 0, 1);
            draw_shape(.HEART, .{px - size, py - size * 0.9, 2 * size, 2 * size * 0.92}, .{fill = color});
            global_alpha = old;
        }
      case 2;
        // Cherry petals falling, swaying and turning.
        draw_rect(r, rgb(0x1A0F2E), fill_bottom = rgb(0x3A1F4E));
        N :: 70;
        for i: 0..N - 1 {
            fall := 0.05 + rand(i, 1) * 0.07;
            y := fmod_cycling(rand(i, 2) + t * fall, 1.0) * (r.h + 40 * scale) - 20 * scale;
            x := rand(i, 3) * r.w + sin(t * (0.6 + rand(i, 4)) + i) * 30 * scale;
            size := (8 + rand(i, 5) * 10) * scale;
            draw_shape(.PETAL, .{r.x + x - size, r.y + y - size, 2 * size, 2 * size}, .{fill = rgb(0xFFC2DA), fill_bottom = rgb(0xFF7EB6), rotation = t * (rand(i, 6) - 0.5) * 3 + i});
        }
      case 3;
        // A marquee: words crossing the screen at different heights, in turn.
        WORDS :: string.["ときめき メモリアル", "Tokimeki Memorial", "forever with you", "♥ Kirameki High ♥", "The Legendary Tree"];
        lane := cast(s64) (t / 9);
        p := fmod_cycling(t / 9, 1.0);
        word := WORDS[lane % WORDS.count];
        style := Text_Style.{font = .HEAVY, size = 64 * scale, color = rgb(0xFF7EB6)};
        if lane % 2  style.color = rgb(0xA4E6EE);
        tw := text_width(word, style);
        x := r.x + r.w - p * (r.w + tw);
        y := r.y + (0.15 + rand(lane, 7) * 0.6) * r.h;
        draw_text(word, x, y, style);
    }
}


// --- Shut Down ---

Shutdown_Choice :: enum u8 { NONE; SHUT_DOWN; RESTART; PATCHER; }

open_shutdown :: () {
    for desk.wins  if it.kind == .SHUTDOWN && !it.closed { desk_raise(it); desk.modal = it.id; return; }
    w := desk_new_window(.SHUTDOWN);
    w.selected = 1;
    w.home = desk_app_rect(w);
    desk.modal = w.id;
}

draw_shutdown :: (w: *Desk_Win, body: Rect) {
    S := ui_scale();
    draw_rect(body, Desk.face);
    salt := hash_id(tprint("sd%", w.id));
    draw_icon_glyph(.COMPUTER, body.x + 36 * S, body.y + 18 * S, 40 * S);
    style := Text_Style.{font = .BOLD, size = 13 * S, color = Desk.ink};
    draw_text("Are you sure you want to:", body.x + 72 * S, body.y + 18 * S, style);
    y := body.y + 48 * S;
    CHOICES :: string.["Shut down ときめき OS (close the app)", "Restart ときめき OS", "Go to the English disc patcher"];
    for label, i: CHOICES {
        if desk_radio(body.x + 72 * S, y, body.w - 90 * S, label, w.selected == i + 1, salt)  w.selected = i + 1;
        y += 28 * S;
    }
    bw := 84 * S;
    by := body.y + body.h - 42 * S;
    bx := body.x + body.w - 3 * (bw + 8 * S);
    yes := button("Yes", .{bx, by, bw, 28 * S}, .GEL_SMALL, tprint("sd%", w.id));
    no := button("No", .{bx + bw + 8 * S, by, bw, 28 * S}, .GEL_SMALL, tprint("sd%", w.id));
    if button("Help", .{bx + 2 * (bw + 8 * S), by, bw, 28 * S}, .GEL_SMALL, tprint("sd%", w.id))  open_help(0);
    if desk.modal == w.id && ui.time > w.opened_at  for k: 0..input.key_count - 1 {
        if input.keys[k] == .ENTER   yes = true;
        if input.keys[k] == .ESCAPE  no = true;
        if input.keys[k] == .UP      w.selected = max(w.selected - 1, 1);
        if input.keys[k] == .DOWN    w.selected = min(w.selected + 1, CHOICES.count);
    }
    if no { w.closed = true; desk.modal = 0; return; }
    if yes {
        w.closed = true;
        desk.modal = 0;
        shutdown_do(cast(Shutdown_Choice) w.selected);
    }
}

shutdown_do :: (choice: Shutdown_Choice) {
    if choice == {
      case .PATCHER; set_mode(.PATCH);
      case .SHUT_DOWN;
        // Notes not saved are asked about first (then the app closes).
        if !app_request_close()  return;
        play_system_sound(.SHUT_DOWN);
        desk_system.down_at = ui.time;
        desk_system.down_then = .SHUT_DOWN;
      case .RESTART;
        for desk.wins  if it.kind == .NOTEPAD && !it.closed && notepad_modified(it) {
            desk_message(.INFO, "Restart", "Save or close the notes you're writing first, then restart.");
            return;
        }
        play_system_sound(.SHUT_DOWN);
        // Every window closes; the desktop is read again.
        for desk.wins  if it.kind != .LAUNCHER && it.kind != .CHAT && !it.closed { remember_window(it); it.closed = true; }
        desk.focus = -1;
        menu_close();
        files_refresh();
        desk_system.down_at = ui.time;
        desk_system.down_then = .RESTART;
    }
}

// --- The windows that were open last time ---

// open=<kind>|<what> lines for desktop.ini, back to front.
open_window_lines :: (b: *String_Builder) {
    for desk.wins {
        if it.closed || is_dialog(it.kind)  continue;
        what := "";
        if it.kind == {
          case .NOTEPAD;
            note := find_item(it.item);
            if !note || !item_alive(note)  continue;
            what = relative_path(note.uid);
          case .EXPLORER;
            what = tprint("%:%", cast(s64) it.loc, ifx it.loc == .FOLDER then relative_path(it.loc_uid) else it.loc_path);
          case .PANEL;
            what = tprint("%", it.item);
          case .SAVES_VIEWER;
            if it.saves  what = ifx it.saves.slot then tprint("%", it.saves.slot) else it.saves.path;
          case .LETTER; #through;
          case .PHOTO; #through;
          case .TRASH; #through;
          case .DISPLAY; #through;
          case .ALBUM; #through;
          case .MUSIC; #through;
          case .IMAGE_VIEWER; #through;
          case .CONTROL; #through;
          case .HELP; #through;
          case .FIND_FILES; #through;
          case .CALC; #through;
          case .MINES;
          case; continue;   // the launcher and the chat are always there; the rest are passing
        }
        print_to_builder(b, "open=%|%\n", win_class(it.kind).key, what);
    }
}

// After the boot screen: they open again, where they were.
reopen_windows :: () {
    for line: desk_system.reopen {
        bar := find_index_from_left(line, #char "|");
        if bar < 0  continue;
        key := slice(line, 0, bar);
        what := slice(line, bar + 1, line.count - bar - 1);
        kind: Win_Kind;
        found := false;
        for WIN_CLASSES  if it.key == key && it.key.count { kind = it.kind; found = true; }
        if !found  continue;
        if kind == {
          case .NOTEPAD;
            note := item_at(what);
            if note && note.kind == .NOTE  desk_open_window(.NOTEPAD, note.uid);
          case .EXPLORER;
            colon := find_index_from_left(what, #char ":");
            if colon < 0  continue;
            loc_n, _ := string_to_int(slice(what, 0, colon));
            path := slice(what, colon + 1, what.count - colon - 1);
            loc := cast(Explore_Loc) clamp(loc_n, 0, 3);
            if loc == .FOLDER {
                uid := folder_at(path);
                if path.count && !uid  continue;
                open_explorer(.FOLDER, uid);
            } else if loc == .DISC {
                if nat.has_check  open_explorer(.DISC, 0, path);
            } else open_explorer(loc);
          case .PANEL;
            n, _ := string_to_int(what);
            open_panel(cast(Panel) clamp(n - 1, 0, PANEL_NAMES.count - 1));
          case .LETTER; for files.items  if it.kind == .LETTER && item_alive(it)  desk_open_window(.LETTER, it.uid);
          case .PHOTO;  for files.items  if it.kind == .PHOTO && item_alive(it)  desk_open_window(.PHOTO, it.uid);
          case .TRASH;  for files.items  if it.kind == .TRASH && item_alive(it)  desk_open_window(.TRASH, it.uid);
          case .HELP;   open_help();
          case .SAVES_VIEWER;
            n, ok, rest := string_to_int(what);
            if ok && !rest.count && (n == 1 || n == 2)  open_save_viewer(slot = cast(s32) n);
            else if what.count && file_exists(what)     open_save_viewer(what);
            else                                        open_save_viewer();
          case .FIND_FILES; open_find();
          case .IMAGE_VIEWER; open_image_viewer();
          case;         desk_open_window(kind);
        }
    }
    for desk_system.reopen  free(it);
    array_reset_keeping_memory(*desk_system.reopen);
    // The launcher stays in front, as it was the window last used to start.
    if desk.launcher { desk.launcher.closed = false; desk_raise(desk.launcher); desk.focus = desk.launcher.id; }
}
