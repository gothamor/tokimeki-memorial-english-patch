// The patcher's screens and their flow:
//
//   SELECT  -> pick or drop the disc (or click one found on this PC)
//   READY   -> the right disc: shows where the English copy goes
//   PATCHING-> progress, with the calendar strip flipping through the school years
//   DONE / FAILED
//
// Layout is computed every frame (immediate mode); animation state lives in
// springs so every change of size, focus or screen moves smoothly.

Screen :: enum u8 { SELECT; READY; PATCHING; DONE; FAILED; }

PROJECT_URL :: "https://github.com/gothamor/tokimeki-memorial-english-patch";

app: struct {
    bundle:        Bundle;
    bundle_ok:     bool;
    bundle_error:  string;
    bundle_source: string;

    screen:        Screen;
    shown_screen:  Screen;      // what's drawn (lags `screen` during the transition)
    transition:    float = 1;   // 0..1, 1 = settled
    panel_height:  Spring;

    check:         Disc_Check;  // the chosen disc (heap)
    has_check:     bool;
    error_title:   string;      // last problem with a picked file (heap), "" if none
    error_text:    string;
    output:        string;      // heap
    output_problem: string;     // heap, "" if fine
    output_not_empty: bool;
    replace_ok:    bool;

    job:           Patch_Job;
    job_running:   bool;
    result_seconds: float64;
    result_error:  string;

    dialogue:      string;      // heap
    dialogue_start: float;

    last_folder:   string;      // heap
    settings_path: string;      // heap

    petals:        [22] Petal;
    burst:         [..] Particle;
    rng:           u64 = 0x9E3779B97F4A7C15;
    hand_x, hand_y: Spring;
    hand_alpha:    Spring;
    cal_flip:      Spring;      // calendar page flip
    cal_day:       s64 = -1;
    drop_glow:     Spring;
    error_flash:   Spring;
    done_pop:      Spring;
    intro_time:    float;       // seconds since the content first appeared
    intro_backdrop: float;      // 0..1, fade of the backdrop lettering
}

Petal :: struct {
    x, y, size, rotation, spin, sway, speed, depth: float;
}

Particle :: struct {
    x, y, vx, vy, rotation, spin, size, life, max_life: float;
    heart: bool;
}

random01 :: () -> float {
    x := app.rng;
    x ^= x << 13; x ^= x >> 7; x ^= x << 17;
    app.rng = x;
    return cast(float) (x >> 40) / cast(float) (1 << 24);
}

app_init :: (picked_on_start: string) {
    reduced_motion = system_reduced_motion();
    app.bundle, app.bundle_ok, app.bundle_error, app.bundle_source = load_bundle();
    if !app.bundle_ok  app.bundle_error = copy_string(app.bundle_error);

    appdata := known_folder(.APPDATA);
    if appdata.count {
        folder := path_combine(appdata, "TokimekiPatcher");
        os_make_directory(folder);
        app.settings_path = copy_string(path_combine(folder, "settings.ini"));
        text, ok := read_entire_file(app.settings_path, log_errors = false);
        if ok {
            for line: split(text, "\n",, allocator = temp) {
                l := trim(line);
                if begins_with(l, "last_folder=")  app.last_folder = copy_string(slice(l, 12, l.count - 12));
            }
        }
    }

    for *p: app.petals  reset_petal(p, initial = true);
    spring_snap(*app.panel_height, 300);
    spring_snap(*app.hand_alpha, 0);
    spring_snap(*app.cal_flip, 1);

    if app.bundle_ok  scan_start(*app.bundle, app.last_folder);
    say("Hi! Bring your own copy of Tokimeki Memorial: forever with you, and I'll make an English copy of it. Your original stays untouched.");
    if !app.bundle_ok  say(tprint("The patch data inside this app is damaged (%). Please download the app again.", app.bundle_error));
    if picked_on_start.count  pick_path(picked_on_start);
}

save_settings :: () {
    if !app.settings_path.count  return;
    write_entire_file(app.settings_path, tprint("last_folder=%\n", app.last_folder));
}

say :: (text: string) {
    if text == app.dialogue  return;
    free(app.dialogue);
    app.dialogue = copy_string(text);
    app.dialogue_start = ui.time;
}

go :: (s: Screen) {
    if s == app.screen  return;
    app.screen = s;
    app.transition = 0;
}

set_error :: (title: string, text: string) {
    free(app.error_title);
    free(app.error_text);
    app.error_title = copy_string(title);
    app.error_text = copy_string(text);
    if title.count { app.error_flash.value = 1; app.error_flash.target = 0; }
}

pick_path :: (path: string) {
    if !app.bundle_ok  return;
    check := check_disc(path, *app.bundle);
    title, text := describe(*check);
    if check.status == .OK {
        if app.has_check  disc_check_free(*app.check);
        app.check = disc_check_to_heap(check);
        app.has_check = true;
        set_error("", "");
        free(app.last_folder);
        app.last_folder = copy_string(check.disc.folder);
        save_settings();
        set_output(default_output_folder(*app.check.disc));
        app.replace_ok = false;
        go(.READY);
        if check.bare_bin  say(text);
        else say("That's the one! I'll put the English copy in a new folder next to it. Your original files won't be changed.");
    } else {
        set_error(title, text);
        say(tprint("Hmm... I can't use that one. %.", title));
        go(.SELECT);
    }
}

set_output :: (folder: string) {
    free(app.output);
    app.output = copy_string(folder);
    refresh_output_check();
}

refresh_output_check :: () {
    problem, not_empty := check_output_folder(*app.check.disc, app.output, overwrite = true);
    _, not_empty = check_output_folder(*app.check.disc, app.output, overwrite = false);
    free(app.output_problem);
    app.output_problem = copy_string(problem);
    app.output_not_empty = not_empty;
}

start_patch :: () {
    app.job = .{};
    app.job.bundle = *app.bundle;
    app.job.disc = app.check.disc;
    app.job.output = app.output;
    start_patch_job(*app.job);
    app.job_running = true;
    go(.PATCHING);
    say("Hang on! I'm writing the English text into your copy: over 31,000 lines of dialogue, plus the menus and pictures.");
}

poll_patch :: () {
    if !app.job_running || !patch_job_finished(*app.job)  return;
    app.job_running = false;
    app.result_seconds = app.job.seconds;
    if app.job.stage == .DONE {
        go(.DONE);
        spawn_burst();
        say("All done! Open the .cue file in the new folder with your emulator. Have fun at Kirameki High ♥");
    } else if app.job.stage == .CANCELLED {
        go(.READY);
        say("Okay, I stopped. Nothing was left behind in the output folder.");
    } else {
        free(app.result_error);
        app.result_error = copy_string(app.job.error);
        go(.FAILED);
        say("Oh no, something went wrong. Nothing half-finished was kept, so you can simply try again.");
    }
    refresh_output_check();
}

// The app keeps drawing frames while anything moves; otherwise it sleeps.
app_wants_animation :: () -> bool {
    if app.job_running  return true;
    if !input.focused && !input.drag_hover  return false;
    return true;   // the backdrop drifts while the window has focus
}

// Only the slow ambient drift is moving: the loop can run at a lower rate
// (input still wakes it at once).
app_is_calm :: () -> bool {
    if app.job_running || app.transition < 1 || app.intro_time < 1.5 || app.burst.count  return false;
    if input.mouse_down || input.drag_hover  return false;
    if !spring_settled(app.panel_height) || !spring_settled(app.hand_x) || !spring_settled(app.hand_y) ||
       !spring_settled(app.hand_alpha) || !spring_settled(app.drop_glow) || !spring_settled(app.cal_flip) ||
       !spring_settled(app.error_flash) || !spring_settled(app.done_pop)  return false;
    if ui.time - app.dialogue_start < 0.3 + count_codepoints(app.dialogue) / 55.0 + 0.2  return false;
    if ui.hand_target_set  return false;   // the hand bobs
    return !widget_animating();
}

app_shutdown :: () {
    if app.job_running {
        app.job.cancel = 1;
        while !patch_job_finished(*app.job)  Sleep(5);
    }
}

// --- Frame ---

app_frame :: (dt: float) {
    S := ui_scale();
    ui_begin_frame(dt);
    poll_patch();
    if input.dropped.count && (app.screen == .SELECT || app.screen == .READY || app.screen == .DONE || app.screen == .FAILED)
        pick_path(input.dropped);

    for k: 0..input.key_count - 1 {
        if input.keys[k] == .O && input.ctrl && app.screen != .PATCHING  browse_for_disc();
        if input.keys[k] == .ESCAPE {
            if app.screen == .READY || app.screen == .DONE || app.screen == .FAILED { go(.SELECT); set_error("", ""); }
        }
    }

    // Screen transition: the old content fades out, then the new fades in.
    if app.transition < 1 {
        app.transition = min(1.0, app.transition + dt / (ifx reduced_motion then 0.15 else 0.36));
        if app.transition >= 0.5  app.shown_screen = app.screen;
    } else app.shown_screen = app.screen;

    // Intro: the lettering fades in, the card rises into place with a little
    // overshoot, then the dialogue box, then the calendar slides in.
    app.intro_time += dt;
    fade :: (t: float, delay: float, duration: float) -> float { return clamp((t - delay) / duration, 0, 1); }
    it := ifx reduced_motion then 10.0 else app.intro_time;
    app.intro_backdrop = ease_out_cubic(fade(it, 0, 0.7));
    card_a := ease_out_cubic(fade(it, 0.03, 0.3));
    card_dy := (1 - ease_out_back(fade(it, 0.03, 0.6))) * 30 * S;
    dlg_a := ease_out_cubic(fade(it, 0.15, 0.3));
    dlg_dy := (1 - ease_out_back(fade(it, 0.15, 0.6))) * 24 * S;
    cal_a := ease_out_cubic(fade(it, 0.25, 0.3));
    cal_dx := (1 - ease_out_back(fade(it, 0.25, 0.65))) * 46 * S;

    draw_backdrop(dt);
    draw_title_bar();

    // Vertical stack: card, dialogue box, footer, centered in the window.
    caption := CAPTION_HEIGHT * S;
    dialogue_h: float;   // set below, once the card width is known
    footer_h := 30 * S;
    gap := 18 * S;
    card_w := min(window_w - 2 * 40 * S, CARD_MAX_WIDTH * S);
    show_calendar := window_w - card_w >= 2 * 100 * S;
    if show_calendar  card_w = min(card_w, window_w - 2 * 104 * S);

    dialogue_h = dialogue_height(card_w);
    spring_update(*app.panel_height, dt, 220, 26);
    card_h := app.panel_height.value + 2 * CARD_FRAME * S;
    stack_h := 22 * S + card_h + gap + dialogue_h;

    top := caption + max(8 * S, (window_h - caption - footer_h - stack_h) / 2);
    card := Rect.{(window_w - card_w) / 2, top + 22 * S + card_dy, card_w, card_h};

    global_alpha = card_a;
    draw_card(card);
    panel := inset(card, CARD_FRAME * S);

    // Content, sliding with the transition.
    phase := ifx app.transition < 0.5 then app.transition * 2 else (app.transition - 0.5) * 2;
    alpha: float;
    offset: float;
    if app.transition >= 1 { alpha = 1; offset = 0; }
    else if app.transition < 0.5 { alpha = 1 - ease_in_out(phase); offset = -26 * S * ease_in_out(phase); }
    else { alpha = ease_out_cubic(phase); offset = 26 * S * (1 - ease_out_cubic(phase)); }
    if reduced_motion  offset = 0;

    ui.blocked = app.transition < 0.5 || card_a < 0.9;
    global_alpha = alpha * card_a;
    content := Rect.{panel.x + PANEL_PADDING * S + offset, panel.y + PANEL_PADDING * S, panel.w - 2 * PANEL_PADDING * S, 0};
    used: float;
    if app.shown_screen == {
      case .SELECT;   used = screen_select(content);
      case .READY;    used = screen_ready(content);
      case .PATCHING; used = screen_patching(content);
      case .DONE;     used = screen_done(content);
      case .FAILED;   used = screen_failed(content);
    }
    global_alpha = card_a;
    ui.blocked = false;
    app.panel_height.target = used + 2 * PANEL_PADDING * S;

    draw_title_tab(card);
    if show_calendar {
        global_alpha = cal_a;
        draw_calendar(.{card.x + cal_dx, card.y - card_dy, card.w, card.h});
    }

    global_alpha = dlg_a;
    dialogue := Rect.{card.x, card.y - card_dy + card.h + gap + dlg_dy, card.w, dialogue_h};
    draw_dialogue(dialogue);
    global_alpha = 1;
    draw_footer();
    draw_burst(dt);
    draw_hand();
    draw_drag_overlay(dt);
    ui_end_frame();
}

browse_for_disc :: () {
    path := pick_file("Choose the game's .cue file", ifx app.last_folder.count then app.last_folder else known_folder(.DOWNLOADS));
    if path.count  pick_path(path);
}

// --- Backdrop: pastel pink with drifting lettering and falling petals ---

reset_petal :: (p: *Petal, initial := false) {
    p.depth = 0.4 + random01() * 0.6;
    p.x = random01();
    p.y = ifx initial then random01() * 1.2 - 0.1 else -0.08 - random01() * 0.1;
    p.size = (13 + random01() * 11) * p.depth;
    p.rotation = random01() * TAU;
    p.spin = (random01() - 0.5) * 2.2;
    p.sway = random01() * TAU;
    p.speed = (0.025 + random01() * 0.03) * p.depth;
}

draw_backdrop :: (dt: float) {
    S := ui_scale();
    t := ui.time;
    draw_rect(.{0, 0, xx window_w, xx window_h}, Theme.backdrop_top, fill_bottom = Theme.backdrop_bottom);

    // Lettering pattern, like the game's title backdrop: alternating rows of
    // "ときめき" in blue and "English Patch" in pink, all drifting slowly.
    row_h := 62 * S;
    jp := Text_Style.{font = .HEAVY, size = 44 * S, color = Theme.watermark_blue, outline = 0.10, outline_color = Theme.watermark_outline};
    en := Text_Style.{font = .HEAVY, size = 25 * S, color = Theme.watermark_pink, outline = 0.12, outline_color = Theme.watermark_outline};
    jp_word :: "ときめき";
    en_word :: "English Patch ♥";
    period := max(text_width(jp_word, jp), text_width(en_word, en)) + 64 * S;
    drift := ifx reduced_motion then 0.0 else t;
    ox := wrap_value(drift * 11 * S, period);
    oy := wrap_value(drift * 7 * S, row_h * 2);
    old_alpha := global_alpha;
    global_alpha = app.intro_backdrop;
    defer global_alpha = old_alpha;
    rows := cast(s64) (window_h / row_h) + 3;
    cols := cast(s64) (window_w / period) + 3;
    for r: -1..rows - 1 {
        y := r * row_h + oy - row_h;
        even := (r & 1) == 0;
        shift := ifx even then 0.0 else period / 2;
        for c: -1..cols - 1 {
            x := c * period + ox + shift - period;
            if even  draw_text(jp_word, x, y, jp);
            else     draw_text(en_word, x, y + 12 * S, en);
        }
    }

    // A soft light in the middle keeps the card readable.
    glow := Rect.{window_w * 0.1, window_h * 0.12, window_w * 0.8, window_h * 0.8};
    draw_shape(.ELLIPSE, glow, .{fill = rgb(0xFFF4F8, 0.55), softness = 140 * S});

    // Soft fades under the title bar and the footer keep their text readable.
    global_alpha = old_alpha;
    top_fade := Rect.{0, 0, xx window_w, CAPTION_HEIGHT * S * 1.5};
    draw_rect(top_fade, rgb(0xFFEAF2, 0.92), fill_bottom = rgb(0xFFEAF2, 0));
    bottom_fade := Rect.{0, window_h - 54 * S, xx window_w, 54 * S};
    draw_rect(bottom_fade, rgb(0xFFDAE8, 0), fill_bottom = rgb(0xFFDAE8, 0.95));

    for *p: app.petals {
        if !reduced_motion {
            p.y += p.speed * dt;
            p.x += sin(t * 0.9 + p.sway) * 0.012 * dt;
            p.rotation += p.spin * dt;
            if p.y > 1.1  reset_petal(p);
        }
        px := p.x * window_w;
        py := p.y * window_h;
        size := p.size * S;
        squash := 0.6 + 0.4 * abs(sin(t * 1.3 + p.sway));   // tumbling
        draw_shape(.PETAL, .{px - size * squash / 2, py - size / 2, size * squash, size},
                   .{fill = rgb(0xFFD3E0, 0.95), fill_bottom = rgb(0xF48DB0, 0.95), rotation = p.rotation});
    }
}

wrap_value :: (x: float, m: float) -> float {
    r := x - floor(x / m) * m;
    return r;
}

// --- Title bar ---

draw_title_bar :: () {
    S := ui_scale();
    h := CAPTION_HEIGHT * S;
    chrome_caption_height = h;
    chrome_button_count = 0;

    heart := Rect.{16 * S, h / 2 - 8 * S, 18 * S, 16 * S};
    beat := 1 + 0.06 * max(0.0, sin(ui.time * 4.0)) * (ifx reduced_motion then 0.0 else 1.0);
    draw_shape(.HEART, scale_rect(heart, beat), .{fill = rgb(0xFF6A8B), fill_bottom = Theme.heart_red});
    title := Text_Style.{font = .HEAVY, size = 15 * S, color = Theme.brown_text};
    sub := Text_Style.{font = .HEAVY, size = 15 * S, color = Theme.pink_text};
    x := 42 * S;
    y := h / 2 - text_line_height(title) / 2;
    x += draw_text("Tokimeki Memorial", x, y, title);
    draw_text("  English Patcher", x, y, sub);

    bw := 40 * S;
    bh := 30 * S;
    close := Rect.{window_w - bw - 8 * S, (h - bh) / 2, bw, bh};
    minimize := Rect.{close.x - bw - 4 * S, close.y, bw, bh};
    chrome_buttons[0] = close;
    chrome_buttons[1] = minimize;
    chrome_button_count = 2;
    if button("close", close, .CHROME_CLOSE)  input.closing = true;
    if button("minimize", minimize, .CHROME)  window_minimize();
}

// --- The card: wooden frame around a green panel, like the game's menus ---

draw_card :: (card: Rect) {
    S := ui_scale();
    draw_shadow(card, 22 * S, 26 * S, rgb(0x7A3B12, 0.28), 12 * S);
    draw_rect(card, Theme.wood_light, 22 * S, fill_bottom = Theme.wood_dark, border = 2 * S, border_color = Theme.wood_edge);
    draw_rect(inset(card, 4 * S), TRANSPARENT, 18 * S, border = 1.5 * S, border_color = Theme.wood_highlight);
    // Small brass studs in the corners.
    for i: 0..3 {
        sx := ifx i & 1 then card.x + card.w - 7 * S else card.x + 7 * S;
        sy := ifx i & 2 then card.y + card.h - 7 * S else card.y + 7 * S;
        draw_circle(sx, sy, 2.6 * S, rgb(0xFFD77A), border = 0.8 * S, border_color = rgb(0x7A4A10));
    }
    panel := inset(card, CARD_FRAME * S);
    draw_rect(panel, Theme.green_top, 14 * S, fill_bottom = Theme.green_bottom, border = 2 * S, border_color = Theme.green_edge);
    // Soft sheen across the top.
    sheen := Rect.{panel.x + 3 * S, panel.y + 3 * S, panel.w - 6 * S, min(70 * S, panel.h * 0.4)};
    draw_rect(sheen, rgb(0xFFFFFF, 0.10), 12 * S, fill_bottom = rgb(0xFFFFFF, 0));
}

draw_title_tab :: (card: Rect) {
    S := ui_scale();
    label: string;
    if app.shown_screen == {
      case .SELECT;   label = "Choose your game";
      case .READY;    label = "Ready to patch";
      case .PATCHING; label = "Patching";
      case .DONE;     label = "All done!";
      case .FAILED;   label = "Something went wrong";
    }
    style := Text_Style.{font = .HEAVY, size = 17 * S, color = Theme.gold_text};
    w := text_width(label, style) + 52 * S;
    tab := Rect.{card.x + 26 * S, card.y - 20 * S, w, 40 * S};
    draw_shadow(tab, 20 * S, 6 * S, rgb(0x5A2A00, 0.30), 3 * S);
    draw_rect(tab, Theme.gold_top, 20 * S, fill_bottom = Theme.gold_bottom, border = 2 * S, border_color = Theme.gold_edge);
    draw_rect(.{tab.x + 8 * S, tab.y + 4 * S, tab.w - 16 * S, 13 * S}, rgb(0xFFFFFF, 0.45), 7 * S, fill_bottom = rgb(0xFFFFFF, 0.05));
    draw_heart_small(tab.x + 15 * S, tab.y + tab.h / 2, 5.5 * S, Theme.heart_red);
    draw_label_centered(label, .{tab.x + 14 * S, tab.y, tab.w - 14 * S, tab.h}, style);
}

draw_heart_small :: (cx: float, cy: float, r: float, color: Color) {
    draw_shape(.HEART, .{cx - r, cy - r, 2 * r, 2 * r * 0.92}, .{fill = color});
}

// --- The calendar strip from the main game screen: year / month / day / weekday.
// It shows today's date; while patching it flips through the three school
// years, from the entrance ceremony to graduation.

draw_calendar :: (card: Rect) {
    S := ui_scale();
    w := 62 * S;
    h := 188 * S;
    r := Rect.{card.x + card.w + 18 * S, card.y + 18 * S, w, h};

    year, month, day, weekday: s64;
    if app.screen == .PATCHING || app.screen == .DONE {
        // 1995-04-07 to 1998-03-01, following the progress.
        progress := ifx app.screen == .DONE then 1.0 else patch_progress(*app.job);
        start := days_from_civil(1995, 4, 7);
        finish := days_from_civil(1998, 3, 1);
        d := start + cast(s64) ((finish - start) * progress);
        year, month, day = civil_from_days(d);
        weekday = (d + 4) % 7;   // 1970-01-01 was a Thursday
        if d != app.cal_day { app.cal_day = d; app.cal_flip.value = 0; app.cal_flip.target = 1; }
    } else {
        now := to_calendar(current_time_consensus(), .LOCAL);
        year = now.year;
        month = now.month_starting_at_0 + 1;
        day = now.day_of_month_starting_at_0 + 1;
        weekday = now.day_of_week_starting_at_0;
    }
    spring_update(*app.cal_flip, ui.dt, 500, 30);

    draw_shadow(r, 10 * S, 10 * S, rgb(0x7A3B12, 0.25), 5 * S);
    draw_shape(.CHECKER, r, .{fill = Theme.teal_a, fill_bottom = Theme.teal_b, radius = 10 * S, p1 = 7 * S});
    wood := inset(r, 5 * S);
    draw_rect(wood, Theme.wood_light, 7 * S, fill_bottom = Theme.wood_dark, border = 1.5 * S, border_color = Theme.wood_edge);
    inner := inset(wood, 5 * S);
    draw_rect(inner, rgb(0x235F2E), 4 * S, fill_bottom = rgb(0x163F1E), border = 1 * S, border_color = rgb(0x0C2E13));

    names :: string.["Su", "Mo", "Tu", "We", "Th", "Fr", "Sa"];
    lines: [7] string;
    lines[0] = tprint("%", formatInt(year % 100, minimum_digits = 2));
    lines[1] = "/";
    lines[2] = tprint("%", month);
    lines[3] = "/";
    lines[4] = tprint("%", day);
    lines[5] = "/";
    lines[6] = tprint("(%)", names[weekday]);
    big := Text_Style.{font = .HEAVY, size = 21 * S, color = Theme.cream};
    small := Text_Style.{font = .HEAVY, size = 13 * S, color = rgb(0xFFF8E6, 0.7)};
    y := inner.y + 8 * S;
    flip := app.cal_flip.value;
    for line, i: lines {
        style := ifx line == "/" then small else big;
        if i == 6 {
            style.size = 15 * S;
            if weekday == 0  style.color = rgb(0xFF9EC0);
            if weekday == 6  style.color = rgb(0x9CCBFF);
        }
        lh := ifx line == "/" then 14 * S else 26 * S;
        // The changing numbers drop in from above as the page flips.
        dy := ifx i == 4 || i == 6 then (1 - flip) * -8 * S else 0.0;
        a := ifx i == 4 || i == 6 then clamp(flip * 1.5, 0, 1) else 1.0;
        old := global_alpha;
        global_alpha *= a;
        w2 := text_width(line, style);
        draw_text(line, inner.x + (inner.w - w2) / 2, y + dy, style);
        global_alpha = old;
        y += lh;
    }
}

days_from_civil :: (y: s64, m: s64, d: s64) -> s64 {
    yy := ifx m <= 2 then y - 1 else y;
    era := (ifx yy >= 0 then yy else yy - 399) / 400;
    yoe := yy - era * 400;
    mp := (m + 9) % 12;
    doy := (153 * mp + 2) / 5 + d - 1;
    doe := yoe * 365 + yoe / 4 - yoe / 100 + doy;
    return era * 146097 + doe - 719468;
}

civil_from_days :: (z_in: s64) -> s64, s64, s64 {
    z := z_in + 719468;
    era := (ifx z >= 0 then z else z - 146096) / 146097;
    doe := z - era * 146097;
    yoe := (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
    y := yoe + era * 400;
    doy := doe - (365 * yoe + yoe / 4 - yoe / 100);
    mp := (5 * doy + 2) / 153;
    d := doy - (153 * mp + 2) / 5 + 1;
    m := ifx mp < 10 then mp + 3 else mp - 9;
    return ifx m <= 2 then y + 1 else y, m, d;
}

// --- The dialogue box at the bottom, like the game's: a speaker label and
// text that types itself out.

DIALOGUE_SPEAKER :: "Patcher";

dialogue_styles :: () -> speaker: Text_Style, text: Text_Style {
    S := ui_scale();
    return .{font = .HEAVY, size = 15 * S, color = Theme.cream}, .{font = .BOLD, size = 15 * S, color = Theme.cream};
}

// Where the text starts and how wide it can be, for a box of this width.
dialogue_text_area :: (box_x: float, box_w: float) -> x: float, width: float {
    S := ui_scale();
    speaker, text := dialogue_styles();
    inner_x := box_x + 6 * S;
    inner_w := box_w - 12 * S;
    tx := inner_x + 16 * S + text_width(DIALOGUE_SPEAKER, speaker) + 12 * S + text_width("「", text);
    return tx, inner_x + inner_w - 16 * S - tx;
}

dialogue_height :: (box_w: float) -> float {
    S := ui_scale();
    _, text := dialogue_styles();
    _, width := dialogue_text_area(0, box_w);
    lines := wrap_text(tprint("%」", app.dialogue), width, text);
    n := clamp(lines.count, 2, 3);
    return 6 * S + 12 * S + n * text_line_height(text) * 1.12 + 22 * S + 6 * S;
}

draw_dialogue :: (r: Rect) {
    S := ui_scale();
    draw_shadow(r, 16 * S, 16 * S, rgb(0x7A3B12, 0.22), 8 * S);
    draw_rect(r, rgb(0xC8642C), 16 * S, fill_bottom = rgb(0x8E3A12), border = 2 * S, border_color = Theme.wood_edge);
    inner := inset(r, 6 * S);
    draw_rect(inner, rgb(0x2F8A3C), 11 * S, fill_bottom = rgb(0x1C5F29), border = 1.5 * S, border_color = rgb(0xF2B46A, 0.7));

    speaker, text_style := dialogue_styles();
    x := inner.x + 16 * S;
    y := inner.y + 12 * S;
    draw_text(DIALOGUE_SPEAKER, x, y, speaker);
    tx, text_w := dialogue_text_area(r.x, r.w);
    draw_text("「", tx - text_width("「", text_style), y, text_style);

    chars_per_second :: 55.0;
    elapsed := ui.time - max(app.dialogue_start, 0.3);
    reveal := ifx reduced_motion then -1 else cast(s64) (elapsed * chars_per_second);
    lines := wrap_text(tprint("%」", app.dialogue), text_w, text_style);
    lh := text_line_height(text_style) * 1.12;
    shown := 0;
    total := 0;
    for lines  total += count_codepoints(it);
    for line, i: lines {
        if i >= 3  break;
        n := count_codepoints(line);
        visible := ifx reveal < 0 then -1 else clamp(reveal - shown, 0, n);
        draw_text(line, tx, y + i * lh, text_style, visible);
        shown += n;
    }
    if reveal < 0 || reveal >= total {
        // The "next" marker bobs when the text is complete.
        bob := ifx reduced_motion then 0.0 else abs(sin(ui.time * 4)) * 3 * S;
        tri := Rect.{inner.x + inner.w - 22 * S, inner.y + inner.h - 18 * S + bob, 11 * S, 8 * S};
        draw_shape(.TRIANGLE, tri, .{fill = Theme.cream});
    }
}

count_codepoints :: (s: string) -> s64 {
    n := 0;
    for i: 0..s.count - 1  if (s[i] & 0xC0) != 0x80  n += 1;
    return n;
}

draw_footer :: () {
    S := ui_scale();
    style := Text_Style.{font = .BOLD, size = 12 * S, color = rgb(0x7A3B12, 0.62)};
    id := ifx app.bundle_ok then translation_id_short(*app.bundle) else "none";
    text := tprint("Patch %  ·  Unofficial fan translation, not affiliated with Konami  ·  ", id);
    link := "Project page";
    w := text_width(text, style);
    link_style := style;
    link_style.color = Theme.pink_text;
    lw := text_width(link, link_style);
    x := (window_w - w - lw) / 2;
    y := window_h - 24 * S;
    draw_text(text, x, y, style);
    lr := Rect.{x + w - 4 * S, y - 4 * S, lw + 8 * S, 22 * S};
    clicked, a := interact(hash_id("footer-link"), lr, focusable = false);
    link_style.color = mix(Theme.pink_text, Theme.heart_red, a.hover.value);
    draw_text(link, x + w, y, link_style);
    draw_rect(.{x + w, y + 17 * S, lw * a.hover.value, 1.2 * S}, link_style.color);
    if clicked  open_url(PROJECT_URL);
}

draw_hand :: () {
    S := ui_scale();
    target := ui.hand_target;
    visible := ui.hand_target_set;
    if visible {
        tx := target.x - 44 * S;
        ty := target.y + target.h / 2;
        if app.hand_alpha.value < 0.05 { spring_snap(*app.hand_x, tx); spring_snap(*app.hand_y, ty); }
        app.hand_x.target = tx;
        app.hand_y.target = ty;
    }
    app.hand_alpha.target = ifx visible then 1.0 else 0.0;
    spring_update(*app.hand_x, ui.dt, 260, 22);
    spring_update(*app.hand_y, ui.dt, 260, 22);
    spring_update(*app.hand_alpha, ui.dt, 200, 22);
    if app.hand_alpha.value < 0.01  return;
    bob := ifx reduced_motion then 0.0 else sin(ui.time * 7) * 4 * S;
    draw_pointing_hand(app.hand_x.value + bob, app.hand_y.value, 36 * S, clamp(app.hand_alpha.value, 0, 1));
}

// While a file is dragged over the window: a gentle highlight everywhere.
draw_drag_overlay :: (dt: float) {
    S := ui_scale();
    app.drop_glow.target = ifx input.drag_hover then 1.0 else 0.0;
    spring_update(*app.drop_glow, dt, 300, 26);
    g := clamp(app.drop_glow.value, 0, 1);
    if g < 0.01  return;
    r := inset(Rect.{0, 0, xx window_w, xx window_h}, 8 * S);
    draw_shape(.DASHED, r, .{fill = rgb(0xFFFFFF, 0.10 * g), border = 3 * S, border_color = rgb(0xE25A8A, 0.9 * g), radius = 18 * S, p1 = 14 * S, p2 = 2});
    if app.screen != .SELECT && app.screen != .READY {
        label := Text_Style.{font = .HEAVY, size = 22 * S, color = with_alpha(Theme.pink_text, g)};
        draw_text_centered("Drop to use this disc", window_w / 2.0, window_h / 2.0, label);
    }
}

// --- Petal and heart burst when done ---

spawn_burst :: () {
    if reduced_motion  return;
    array_reset(*app.burst);
    for 1..46 {
        angle := random01() * TAU;
        speed := 160 + random01() * 360;
        p: Particle;
        p.x = window_w / 2.0;
        p.y = window_h * 0.42;
        p.vx = cos(angle) * speed;
        p.vy = sin(angle) * speed - 180;
        p.rotation = random01() * TAU;
        p.spin = (random01() - 0.5) * 8;
        p.size = 8 + random01() * 10;
        p.max_life = 1.6 + random01() * 1.2;
        p.life = p.max_life;
        p.heart = random01() < 0.35;
        array_add(*app.burst, p);
    }
}

draw_burst :: (dt: float) {
    S := ui_scale();
    i := 0;
    while i < app.burst.count {
        p := *app.burst[i];
        p.life -= dt;
        if p.life <= 0 { array_unordered_remove_by_index(*app.burst, i); continue; }
        p.vy += 420 * dt;
        p.vx *= exp(-1.6 * dt);
        p.vy *= exp(-0.8 * dt);
        p.x += p.vx * dt * S;
        p.y += p.vy * dt * S;
        p.rotation += p.spin * dt;
        a := clamp(p.life / 0.6, 0, 1);
        size := p.size * S;
        old := global_alpha;
        global_alpha = a;
        if p.heart  draw_shape(.HEART, .{p.x - size / 2, p.y - size / 2, size, size * 0.92}, .{fill = rgb(0xFF6A8B), fill_bottom = Theme.heart_red, rotation = p.rotation * 0.2});
        else        draw_shape(.PETAL, .{p.x - size * 0.35, p.y - size / 2, size * 0.7, size}, .{fill = Theme.petal_light, fill_bottom = Theme.petal, rotation = p.rotation});
        global_alpha = old;
        i += 1;
    }
}

// --- Screens. Each draws into `c` (x, y, width) and returns the height used. ---

screen_select :: (c: Rect) -> float {
    S := ui_scale();
    y := c.y;

    if app.error_title.count {
        y += error_banner(.{c.x, y, c.w, 0}, app.error_title, app.error_text) + 16 * S;
    }

    lock(*disc_scan.mutex);
    found := disc_scan.found;
    unlock(*disc_scan.mutex);
    max_rows := ifx app.error_title.count then 2 else 3;
    compact := found.count > 0 || app.error_title.count > 0;

    // The drop zone.
    zone := Rect.{c.x, y, c.w, (ifx compact then 176.0 else 196.0) * S};
    clicked, a := interact(hash_id("dropzone"), zone, focusable = false);
    h := max(a.hover.value, app.drop_glow.value);
    draw_shape(.DASHED, zone, .{fill = rgb(0xFFFFFF, 0.05 + 0.08 * h), border = 2 * S,
                                border_color = mix(rgb(0xFFF8E6, 0.55), rgb(0xFFE36E, 1), h),
                                radius = 16 * S, p1 = 12 * S, p2 = 0.6 + 1.6 * h});
    cx := zone.x + zone.w / 2;
    lift := -6 * S * h + (ifx reduced_motion then 0.0 else sin(ui.time * 2.2) * 2 * S);
    // Positions inside the zone: roomy, or compact when more is shown below.
    disc_y  := ifx compact then 40.0 else 52.0;
    disc_r  := ifx compact then 24.0 else 30.0;
    title_y := ifx compact then 72.0 else 92.0;
    sub_y   := ifx compact then 99.0 else 122.0;
    button_h := ifx compact then 34.0 else 38.0;
    zone.h = (ifx compact then 176.0 else 196.0) * S;
    draw_disc(cx, zone.y + disc_y * S + lift, disc_r * S, spin = ui.time * (0.6 + 4 * h));
    title := Text_Style.{font = .HEAVY, size = 21 * S, color = Theme.cream};
    sub := Text_Style.{font = .BOLD, size = 13.5 * S, color = Theme.cream_soft};
    draw_text_centered("Drop your game here", cx, zone.y + title_y * S, title);
    draw_text_centered("the .cue file, its .bin, or the folder they're in", cx, zone.y + sub_y * S, sub);
    bw := 190 * S;
    browse := Rect.{cx - bw / 2, zone.y + zone.h - (button_h + 14) * S, bw, button_h * S};
    if button("Choose file...", browse, .PRIMARY) || clicked  browse_for_disc();
    if !ui.focus_visible && ui.focus_id == 0  ui.focus_id = hash_id("Choose file...");
    y = zone.y + zone.h + 18 * S;

    // Found on this PC.
    draw_text("FOUND ON THIS PC", c.x + 2 * S, y, Text_Style.{font = .HEAVY, size = 12 * S, color = rgb(0xFFF8E6, 0.6), tracking = 1.2 * S});
    y += 24 * S;
    if !found.count {
        msg := ifx scan_finished() then "Nothing found in Downloads, Desktop or Documents. Use the button above." else "Looking for your game";
        draw_text(msg, c.x + 2 * S, y, sub);
        if !scan_finished() && !reduced_motion {
            w := text_width(msg, sub);
            for d: 0..2 {
                bounce := max(0.0, sin(ui.time * 6 - d * 0.7)) * 4 * S;
                draw_circle(c.x + w + 10 * S + d * 9 * S, y + 11 * S - bounce, 2.4 * S, Theme.cream_soft);
            }
        }
        y += 24 * S;
    }
    // The usable copies first.
    sorted: [..] Found_Disc;
    sorted.allocator = temp;
    for found  if it.check.status == .OK  array_add(*sorted, it);
    for found  if it.check.status != .OK  array_add(*sorted, it);
    for f, i: sorted {
        if i >= max_rows  break;
        row := Rect.{c.x, y, c.w, 50 * S};
        if found_row(f, row, i)  pick_path(f.check.disc.cue_path);
        y += 56 * S;
    }
    return y - c.y - 8 * S;
}

found_row :: (f: Found_Disc, r: Rect, index: s64) -> bool {
    S := ui_scale();
    clicked, a := interact(hash_id(f.check.disc.cue_path), r);
    h := max(a.hover.value, a.focus.value);
    rr := r;
    rr.x += 4 * S * h;
    draw_rect(rr, rgb(0xFFFFFF, 0.08 + 0.09 * h), 12 * S, border = 1 * S, border_color = rgb(0xFFF8E6, 0.18 + 0.4 * h));
    draw_disc(rr.x + 28 * S, rr.y + rr.h / 2, 15 * S, spin = ui.time * h * 3);
    name := Text_Style.{font = .BOLD, size = 14.5 * S, color = Theme.cream};
    path := Text_Style.{font = .REGULAR, size = 12 * S, color = Theme.cream_soft};
    badge_text: string;
    badge_color: Color;
    if f.check.status == {
      case .OK;              badge_text = "Ready"; badge_color = rgb(0xFFE36E);
      case .ALREADY_ENGLISH; badge_text = "Already English"; badge_color = rgb(0xBFD8C4);
      case;                  badge_text = "Can't use"; badge_color = Theme.error_red;
    }
    badge := Text_Style.{font = .HEAVY, size = 12 * S, color = rgb(0x3A2400)};
    bw := text_width(badge_text, badge) + 22 * S;
    badge_r := Rect.{rr.x + rr.w - bw - 14 * S, rr.y + (rr.h - 24 * S) / 2, bw, 24 * S};
    text_w := badge_r.x - (rr.x + 54 * S) - 10 * S;
    draw_text(ellipsize_middle(f.name, text_w, name), rr.x + 54 * S, rr.y + 6 * S, name);
    draw_text(ellipsize_middle(f.check.disc.folder, text_w, path), rr.x + 54 * S, rr.y + 27 * S, path);
    draw_rect(badge_r, badge_color, badge_r.h / 2);
    draw_label_centered(badge_text, badge_r, badge);
    return clicked;
}

// A CD drawn from circles: silver with a soft rainbow sheen and a pink label.
draw_disc :: (cx: float, cy: float, radius: float, spin: float = 0) {
    S := ui_scale();
    draw_shadow(.{cx - radius, cy - radius, 2 * radius, 2 * radius}, radius, 6 * S, rgb(0x0A2A12, 0.35), 3 * S);
    draw_circle(cx, cy, radius, rgb(0xF4F4FA), border = 1.2 * S, border_color = rgb(0x9A9AB0));
    // Sheen: two thin rotated ellipses.
    for k: 0..1 {
        angle := spin + k * PI / 2;
        sheen := Rect.{cx - radius * 0.92, cy - radius * 0.22, radius * 1.84, radius * 0.44};
        color := ifx k == 0 then rgb(0xFFB3D6, 0.55) else rgb(0x9FD4FF, 0.55);
        draw_shape(.ELLIPSE, sheen, .{fill = color, rotation = angle, softness = 3 * S});
    }
    draw_circle(cx, cy, radius * 0.42, rgb(0xFF9EBB), border = 1 * S, border_color = rgb(0xE06A8E));
    draw_heart_small(cx, cy - radius * 0.04, radius * 0.16, rgb(0xFFFFFF, 0.9));
    draw_circle(cx, cy, radius * 0.13 + 0.5 * S, rgb(0xDDE0EA), border = 1 * S, border_color = rgb(0x9A9AB0));
}

error_banner :: (r: Rect, title: string, text: string) -> float {
    S := ui_scale();
    spring_update(*app.error_flash, ui.dt, 120, 14);
    shake := ifx reduced_motion then 0.0 else app.error_flash.value * sin(ui.time * 40) * 5 * S;
    title_style := Text_Style.{font = .HEAVY, size = 15 * S, color = rgb(0xB0213A)};
    body := Text_Style.{font = .BOLD, size = 13 * S, color = rgb(0x6E2A36)};
    lines := wrap_text(text, r.w - 64 * S, body);
    lh := text_line_height(body) * 1.1;
    h := 40 * S + lines.count * lh;
    box := Rect.{r.x + shake, r.y, r.w, h};
    draw_shadow(box, 12 * S, 8 * S, rgb(0x0A2A12, 0.35), 3 * S);
    draw_rect(box, rgb(0xFFF3F6), 12 * S, fill_bottom = rgb(0xFFE3EA), border = 1.5 * S, border_color = rgb(0xF07C95));
    icon := Rect.{box.x + 14 * S, box.y + 14 * S, 22 * S, 22 * S};
    draw_circle(icon.x + icon.w / 2, icon.y + icon.h / 2, 11 * S, rgb(0xE8445E));
    draw_shape(.CROSS, inset(icon, 6 * S), .{fill = rgb(0xFFFFFF), p1 = 1.1 * S});
    draw_text(title, box.x + 48 * S, box.y + 12 * S, title_style);
    for line, i: lines  draw_text(line, box.x + 48 * S, box.y + 34 * S + i * lh, body);
    return h;
}

screen_ready :: (c: Rect) -> float {
    S := ui_scale();
    y := c.y + 4 * S;
    disc := *app.check.disc;

    draw_disc(c.x + 34 * S, y + 32 * S, 30 * S, spin = ui.time * 0.8);
    title := Text_Style.{font = .HEAVY, size = 19 * S, color = Theme.cream};
    sub := Text_Style.{font = .BOLD, size = 13 * S, color = Theme.cream_soft};
    tx := c.x + 82 * S;
    change := Rect.{c.x + c.w - 92 * S, y + 16 * S, 92 * S, 32 * S};
    draw_text(ellipsize_middle("Tokimeki Memorial ~forever with you~", change.x - tx - 12 * S, title), tx, y + 4 * S, title);
    badge := Rect.{tx, y + 36 * S, 22 * S, 22 * S};
    draw_circle(badge.x + 11 * S, badge.y + 11 * S, 11 * S, rgb(0xFFE36E));
    draw_shape(.CHECK, inset(badge, 5 * S), .{fill = rgb(0x3A2400), p1 = 1.3 * S});
    draw_text(ellipsize_middle(path_name(ifx disc.cue_path.count then disc.cue_path else disc.track1_path), change.x - tx - 44 * S, sub),
              tx + 30 * S, y + 37 * S, sub);
    if button("Change", change, .SMALL, "disc") { go(.SELECT); set_error("", ""); say("Sure, pick another copy."); }
    y += 84 * S;

    // Dotted divider.
    n := cast(s64) (c.w / (10 * S));
    for i: 0..n - 1  draw_circle(c.x + i * 10 * S + 5 * S, y, 1.4 * S, rgb(0xFFF8E6, 0.25));
    y += 18 * S;

    label := Text_Style.{font = .BOLD, size = 13 * S, color = Theme.cream_soft};
    draw_text("Your English copy will be saved in", c.x, y, label);
    y += 24 * S;
    pill := Rect.{c.x, y, c.w - 112 * S, 40 * S};
    draw_rect(pill, Theme.green_deep, 10 * S, border = 1 * S, border_color = rgb(0xFFFFFF, 0.12));
    draw_folder_icon(pill.x + 14 * S, pill.y + 11 * S, 22 * S);
    path_style := Text_Style.{font = .BOLD, size = 13.5 * S, color = Theme.cream};
    draw_text(ellipsize_middle(app.output, pill.w - 56 * S, path_style), pill.x + 46 * S, pill.y + 10 * S, path_style);
    out_change := Rect.{pill.x + pill.w + 12 * S, y + 4 * S, 100 * S, 32 * S};
    if button("Change...", out_change, .SMALL, "output") {
        chosen := pick_file("Choose where to put the English copy", path_parent(app.output), pick_folder = true);
        if chosen.count {
            // The copy gets its own folder inside the chosen one.
            set_output(path_combine(chosen, path_name(default_output_folder(*app.check.disc))));
        }
    }
    y += 52 * S;

    can_patch := app.output_problem.count == 0;
    if app.output_not_empty && can_patch {
        row := Rect.{c.x, y, c.w, 30 * S};
        clicked, a := interact(hash_id("replace-toggle"), row);
        if clicked  app.replace_ok = !app.replace_ok;
        heart := Rect.{c.x + 2 * S, y + 6 * S, 20 * S, 18 * S};
        draw_shape(.HEART, heart, .{fill = rgb(0xFFF8E6, 0.25 + 0.15 * a.hover.value)});
        if app.replace_ok {
            pop := 1 + 0.12 * a.press.value;
            draw_shape(.HEART, scale_rect(inset(heart, 2 * S), pop), .{fill = rgb(0xFF6A8B), fill_bottom = Theme.heart_red});
        }
        draw_text("That folder already has files in it. Replace them?", c.x + 32 * S, y + 5 * S,
                  Text_Style.{font = .BOLD, size = 13.5 * S, color = Theme.cream});
        y += 40 * S;
        can_patch = app.replace_ok;
    } else if app.output_problem.count {
        draw_text(app.output_problem, c.x, y, Text_Style.{font = .BOLD, size = 13.5 * S, color = Theme.error_red});
        y += 32 * S;
    }

    bw := min(330 * S, c.w);
    go_button := Rect.{c.x + (c.w - bw) / 2, y + 6 * S, bw, 52 * S};
    if button("Make the English copy ♥", go_button, .PRIMARY, enabled = can_patch)  start_patch();
    if !ui.focus_visible  ui.focus_id = hash_id("Make the English copy ♥");
    if !ui.hand_target_set && can_patch { ui.hand_target = go_button; ui.hand_target_set = true; }
    y += 72 * S;
    draw_text_centered("Your original files are never changed.", c.x + c.w / 2, y, Text_Style.{font = .BOLD, size = 12 * S, color = rgb(0xFFF8E6, 0.55)});
    y += 18 * S;
    return y - c.y;
}

draw_folder_icon :: (x: float, y: float, size: float) {
    S := ui_scale();
    draw_rect(.{x, y + size * 0.08, size * 0.45, size * 0.3}, rgb(0xF2C14E), 2 * S);
    draw_rect(.{x, y + size * 0.2, size, size * 0.62}, rgb(0xFFD970), 2.5 * S, fill_bottom = rgb(0xF2B23A));
}

stage_text :: (stage: Patch_Stage) -> string {
    if stage == {
      case .STARTING;  return "Getting ready...";
      case .COPYING;   return "Copying the game...";
      case .PATCHING;  return "Writing the English text...";
      case .VERIFYING; return "Checking every changed sector...";
      case .FINISHING; return "Finishing up...";
      case .DONE;      return "Done!";
    }
    return "";
}

screen_patching :: (c: Rect) -> float {
    S := ui_scale();
    y := c.y + 6 * S;
    progress := cast(float) patch_progress(*app.job);
    title := Text_Style.{font = .HEAVY, size = 21 * S, color = Theme.cream};
    draw_text("Making your English copy", c.x, y, title);
    pct := Text_Style.{font = .HEAVY, size = 30 * S, color = rgb(0xFFE36E)};
    p_text := tprint("%1%2", cast(s64) (progress * 100), "%");
    draw_text(p_text, c.x + c.w - text_width(p_text, pct), y - 6 * S, pct);
    y += 36 * S;
    draw_text(stage_text(app.job.stage), c.x, y, Text_Style.{font = .BOLD, size = 14 * S, color = Theme.cream_soft});
    y += 34 * S;

    bar := Rect.{c.x, y, c.w, 26 * S};
    draw_rect(bar, rgb(0x0C3014, 0.55), bar.h / 2, border = 1.5 * S, border_color = rgb(0xFFF8E6, 0.3));
    fill_w := max(bar.h, bar.w * progress);
    fill := Rect.{bar.x + 3 * S, bar.y + 3 * S, fill_w - 6 * S, bar.h - 6 * S};
    draw_shape(.STRIPES, fill, .{fill = Theme.gold_top, fill_bottom = Theme.gold_bottom, border_color = rgb(0xFFFFFF, 0.35),
                                radius = fill.h / 2, p1 = 14 * S, p2 = ifx reduced_motion then 0.0 else 1.2});
    // A heart rides the tip of the bar, beating.
    beat := 1 + (ifx reduced_motion then 0.0 else 0.12 * max(0.0, sin(ui.time * 8)));
    hx := fill.x + fill.w;
    hr := 15 * S * beat;
    draw_shape(.HEART, .{hx - hr, bar.y + bar.h / 2 - hr * 0.95, 2 * hr, 2 * hr * 0.92}, .{fill = rgb(0xFFFFFF), softness = 0});
    draw_shape(.HEART, .{hx - hr * 0.8, bar.y + bar.h / 2 - hr * 0.76, 1.6 * hr, 1.6 * hr * 0.92}, .{fill = rgb(0xFF6A8B), fill_bottom = Theme.heart_red});
    y += 52 * S;

    copied: s64 = 0;
    for i: 0..app.job.copy_count - 1  copied += app.job.copies[i].copied;
    info := Text_Style.{font = .BOLD, size = 12.5 * S, color = rgb(0xFFF8E6, 0.6)};
    draw_text(tprint("% of % MB copied  ·  % of % sectors patched", copied / (1024 * 1024), app.job.total_bytes / (1024 * 1024),
                     app.job.sectors_done, app.bundle.sectors.count), c.x, y, info);
    cancel := Rect.{c.x + c.w - 110 * S, y - 8 * S, 110 * S, 32 * S};
    if button("Cancel", cancel, .SMALL, "patch") && app.job_running  app.job.cancel = 1;
    y += 34 * S;
    return y - c.y;
}

screen_done :: (c: Rect) -> float {
    S := ui_scale();
    y := c.y;
    app.done_pop.target = 1;
    spring_update(*app.done_pop, ui.dt, 180, 12);
    pop := app.done_pop.value;
    cx := c.x + c.w / 2;
    hr := 30 * S * pop;
    draw_shape(.HEART, .{cx - hr - 2 * S, y + 34 * S - hr * 0.9, 2 * hr + 4 * S, 2 * hr * 0.92 + 4 * S}, .{fill = rgb(0xFFFFFF, 0.9)});
    draw_shape(.HEART, .{cx - hr, y + 34 * S - hr * 0.86, 2 * hr, 2 * hr * 0.92}, .{fill = rgb(0xFF7C99), fill_bottom = Theme.heart_red});
    y += 78 * S;
    draw_text_centered("Your English copy is ready!", cx, y, Text_Style.{font = .HEAVY, size = 22 * S, color = Theme.cream});
    y += 34 * S;
    seconds := formatFloat(app.result_seconds, trailing_width = 1, zero_removal = .NO);
    draw_text_centered(tprint("Done in % seconds", seconds), cx, y, Text_Style.{font = .BOLD, size = 14 * S, color = Theme.cream_soft});
    y += 34 * S;
    pill := Rect.{c.x, y, c.w, 40 * S};
    draw_rect(pill, Theme.green_deep, 10 * S, border = 1 * S, border_color = rgb(0xFFFFFF, 0.12));
    draw_folder_icon(pill.x + 14 * S, pill.y + 11 * S, 22 * S);
    path_style := Text_Style.{font = .BOLD, size = 13.5 * S, color = Theme.cream};
    draw_text(ellipsize_middle(app.output, pill.w - 56 * S, path_style), pill.x + 46 * S, pill.y + 10 * S, path_style);
    y += 58 * S;
    bw := 200 * S;
    gapx := 14 * S;
    open := Rect.{cx - bw - gapx / 2, y, bw, 48 * S};
    another := Rect.{cx + gapx / 2, y + 6 * S, bw, 36 * S};
    if button("Open folder", open, .PRIMARY) {
        target := path_combine(app.output, path_name(ifx app.check.disc.cue_path.count then app.check.disc.cue_path else app.check.disc.track1_path));
        show_in_explorer(target);
    }
    if !ui.focus_visible  ui.focus_id = hash_id("Open folder");
    if button("Patch another", another, .SECONDARY) { go(.SELECT); say("Okay! Pick another copy whenever you like."); }
    y += 64 * S;
    return y - c.y;
}

screen_failed :: (c: Rect) -> float {
    S := ui_scale();
    y := c.y;
    y += error_banner(.{c.x, y, c.w, 0}, "The English copy wasn't made", app.result_error) + 22 * S;
    bw := 180 * S;
    cx := c.x + c.w / 2;
    again := Rect.{cx - bw - 7 * S, y, bw, 46 * S};
    back := Rect.{cx + 7 * S, y + 5 * S, bw, 36 * S};
    if button("Try again", again, .PRIMARY)  start_patch();
    if !ui.focus_visible  ui.focus_id = hash_id("Try again");
    if button("Back", back, .SECONDARY, "failed")  go(.READY);
    y += 60 * S;
    return y - c.y;
}
