// The launcher's two sides and the patcher's screens.
//
// It opens split down the middle: on the left the patcher (an English copy
// of the disc for emulators), on the right the PC version (native_side.jai:
// build the game from the disc, then play it). Clicking a side opens it
// over the window; the other shrinks to a strip at the edge, which opens it
// in turn (Mode, app.divider).
//
// The patcher's screens and their flow:
//
//   SELECT  -> pick or drop the disc (or click one found on this PC)
//   READY   -> the right disc: shows where the English copy goes
//   PATCHING-> progress
//   DONE / FAILED
//
// Layout is computed every frame (immediate mode); animation state lives in
// springs so every change of size, focus or screen moves smoothly.

Screen :: enum u8 { SELECT; READY; PATCHING; DONE; FAILED; }

// Which side is open: both (the split screen), the patcher or the PC version.
Mode :: enum u8 { SPLIT; PATCH; NATIVE; }

STRIP_WIDTH :: 58.0;   // logical pixels: a closed side, at the window's edge

PROJECT_URL :: "https://github.com/gothamor/tokimeki-memorial-english-patch";

app: struct {
    bundle:        Bundle;
    bundle_ok:     bool;
    bundle_error:  string;
    bundle_source: string;

    mode:          Mode;
    divider:       Spring;      // where the sides meet, as a fraction of the window width
    split_fade:    float = 1;   // 1 on the split screen: its cards, heart and dialogue (not shown
                                // when the divider only passes the middle going from side to side)
    split_dialogue_start: float;
    open_time:     [3] float = .[-100, -100, -100];   // when each Mode last opened: its elements fade in
    close_time:    [3] float = .[-100, -100, -100];   // when each Mode last closed: its elements fade out
    // The morph between a side's card on the split screen and the open
    // side: the ときめき.exe card and the PC side's launcher are one window
    // (launcher.jai), the patcher's card and its open card one card
    // (draw_patch_morph); they grow into each other.
    morph_side:    Mode;        // PATCH or NATIVE
    morph_from:    Rect;        // where it was when the side opened (or closed)
    morph_start:   float = -100;
    morph_open:    bool;        // true: card -> open side; false: back to the card
    teaser_cards:  [3] Rect;    // each side's card, where it was last drawn on the split screen
    patch_card:    Rect;        // the open patcher card, where it was last drawn

    screen:        Screen;
    shown_screen:  Screen;      // the one in front (`screen` from halfway through the transition)
    prev_screen:   Screen;      // the one fading out during the transition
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
    settings_task: *Settings_Task;
    settings_queued: string;    // heap: a newer save waiting for the running one

    petals:        [32] Petal;
    burst:         [..] Particle;
    rng:           u64 = 0x9E3779B97F4A7C15;
    hand_x, hand_y: Spring;
    hand_alpha:    Spring;
    drop_glow:     Spring;
    error_flash:   Spring;
    done_pop:      Spring;
    intro_time:    float;       // seconds since the content first appeared
    intro_backdrop: float;      // 0..1, fade of the backdrop lettering

    // Background work (tasks.jai); the UI thread never waits for any of it.
    disc_task:     *Disc_Task;
    queued_pick:   string;      // picked while a check was running (heap)
    output_task:   *Output_Task;
    queued_output_check: bool;
    dialog_task:   *Dialog_Task;
}

// A falling cherry blossom petal (drawn by the shader's sakura shape).
Petal :: struct {
    x, y:          float;   // 0..1 of the window
    size:          float;   // length, logical pixels
    depth:         float;   // 0.35 far .. 1 near: size, speed, opacity, focus
    angle, spin:   float;   // turning in the picture plane
    rock_phase, rock_speed:     float;   // swinging like a pendulum as it falls
    tumble_phase, tumble_speed: float;   // turning over (seen edge-on, then its back)
    sway_phase, sway_speed:     float;   // drifting side to side
    fall:          float;   // of the window height per second
    tint:          float;   // 0 = pink .. 1 = nearly white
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
    app.bundle, app.bundle_ok, app.bundle_error = parse_bundle(EMBEDDED_BUNDLE);
    app.bundle_source = "built-in";
    music_init();
    if !app.bundle_ok  app.bundle_error = copy_string(app.bundle_error);

    saved_disc, saved_crt: string;
    appdata := app_folder(.SETTINGS);
    if appdata.count {
        folder := path_combine(appdata, "TokimekiPatcher");
        os_make_directory(folder);
        translations.folder = copy_string(path_combine(folder, "Translations"));
        app.settings_path = copy_string(path_combine(folder, "settings.ini"));
        text, ok := read_entire_file(app.settings_path, log_errors = false);
        if ok {
            defer free(text);
            for line: split(text, "\n",, allocator = temp) {
                l := trim(line);
                if translation_setting(l)  continue;
                if begins_with(l, "last_folder=")  app.last_folder = copy_string(slice(l, 12, l.count - 12));
                if begins_with(l, "native_disc=")  saved_disc = copy_string(slice(l, 12, l.count - 12),, temp);
                if begins_with(l, "crt=")          saved_crt = copy_string(slice(l, 4, l.count - 4),, temp);
                if begins_with(l, "crt.")          crt_apply_tweak(crt_looks, slice(l, 4, l.count - 4));   // a TV's adjustment
                else if update_settings_parse_line(l) {}   // checking for updates (update/update.jai)
                else if install_offer_settings_parse_line(l) {}   // "Not now" to updating the installed copy (apps/install.jai)
                else if !begins_with(l, "crt=")    game_settings_parse_line(*game_settings, l);   // the game's window, controls, white and curve
            }
            game_settings_resolve(*game_settings);
        }
    }

    for *p: app.petals  reset_petal(p, initial = true);
    spring_snap(*app.panel_height, 300);
    spring_snap(*app.hand_alpha, 0);
    spring_snap(*app.divider, 0.5);

    if app.bundle_ok  translation_restore();
    if app.bundle_ok  scan_start(*app.bundle, app.last_folder);
    say("Bring your own copy of Tokimeki Memorial: forever with you, and I'll make an English copy of it for your emulator. Your original stays untouched.");
    if !app.bundle_ok  say(tprint("The patch data inside this app is damaged (%). Please download the app again.", app.bundle_error));
    native_init(saved_disc, saved_crt);
    install_cleanup();
    if !app.bundle_ok  nat_say(tprint("The patch data inside this app is damaged (%). Please download the app again.", app.bundle_error));
    if picked_on_start.count { set_mode(.PATCH, snap = true); pick_path(picked_on_start); }
}

// Opens a side (or goes back to the split screen). The side that opens
// types its line again.
set_mode :: (m: Mode, snap := false) {
    if snap  spring_snap(*app.divider, mode_target(m));
    if m == app.mode  return;
    old := app.mode;
    app.mode = m;
    app.close_time[old] = ifx snap then ui.time - 100 else ui.time;
    if m == .NATIVE  desk_reset_for_open();
    // Between the split screen and a side, its card and the open side morph.
    app.morph_start = -100;
    morph :: (side: Mode, from: Rect, opening: bool) #expand {
        app.morph_side = side;
        app.morph_from = from;
        app.morph_open = opening;
        app.morph_start = ui.time;
    }
    if !snap && !reduced_motion {
        if old == .SPLIT && m != .SPLIT && app.teaser_cards[m].w > 0 && app.split_fade > 0.98 {
            if m == .PATCH || desk.launcher  morph(m, app.teaser_cards[m], true);
        } else if old == .NATIVE && m == .SPLIT && desk.launcher && desk_visible(desk.launcher) && desk.launcher.last.w > 0 {
            morph(.NATIVE, desk.launcher.last, false);
        } else if old == .PATCH && m == .SPLIT && app.patch_card.w > 0 {
            morph(.PATCH, app.patch_card, false);
        }
    }
    app.open_time[m] = ifx snap then ui.time - 100 else ui.time;
    spring_snap(*app.hand_alpha, 0);   // the hand pointed at the other side's button
    delay := ifx snap then 0.0 else 0.3;
    if m == {
      case .PATCH;  app.dialogue_start = ui.time + delay;
      case .NATIVE; nat.dialogue_start = ui.time + delay;
      case .SPLIT;  app.split_dialogue_start = ui.time + delay;
    }
}

// Where the divider rests for a mode, as a fraction of the window width.
mode_target :: (m: Mode) -> float {
    W := cast(float) max(window_w, 1);
    strip := STRIP_WIDTH * ui_scale();
    if m == {
      case .PATCH;  return (W - strip) / W;
      case .NATIVE; return strip / W;
    }
    return 0.5;
}

// settings.ini's text: the launcher's lines, the TV, its adjustments and
// the game's settings (native/src/settings.jai).
settings_text :: () -> string {
    text := tprint("last_folder=%\nnative_disc=%\ncrt=%\n%", app.last_folder, nat.disc_path, CRT_PRESET_NAMES[nat.crt], tprint("%1%2", update_settings_lines(), install_offer_settings_lines()));
    text = tprint("%1%2", text, translation_settings());
    // The rest of the game's (settings.jai): the TVs' adjustments, white, curve, game.*.
    for game_settings_lines(*game_settings)  if !begins_with(it, "crt=")  text = tprint("%1%2\n", text, it);
    return text;
}

// settings.ini now, on this thread (the game is about to read it).
save_settings_now :: () {
    if !app.settings_path.count  return;
    if app.settings_task {
        while !task_finished(app.settings_task)  sleep_milliseconds(2);
        free_settings_task(app.settings_task);
        app.settings_task = null;
        free(app.settings_queued);
        app.settings_queued = "";
    }
    write_entire_file(app.settings_path, settings_text());
}

// After the game: what the player changed while playing (any game setting:
// Esc's Game Properties, the function keys, the window's size; settings.jai).
reload_game_settings :: () {
    if !app.settings_path.count  return;
    if !game_settings_load(app.settings_path, *game_settings)  return;
    nat.crt = cast(s32) crt_preset;
}

// settings.ini: written on a worker thread, the newest text last.
save_settings :: () {
    if !app.settings_path.count  return;
    text := settings_text();
    if app.settings_task {
        free(app.settings_queued);
        app.settings_queued = copy_string(text);
        return;
    }
    app.settings_task = start_settings_task(app.settings_path, text);
}

poll_settings :: () {
    if !app.settings_task || !task_finished(app.settings_task)  return;
    free_settings_task(app.settings_task);
    app.settings_task = null;
    if app.settings_queued.count {
        text := app.settings_queued;
        app.settings_queued = "";
        app.settings_task = start_settings_task(app.settings_path, text);
        free(text);
    }
}

say :: (text: string) {
    if text == app.dialogue  return;
    free(app.dialogue);
    app.dialogue = copy_string(text);
    app.dialogue_start = ui.time;
}

go :: (s: Screen) {
    if s == app.screen  return;
    app.prev_screen = app.shown_screen;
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

// Identifying the picked disc happens on a worker thread (it reads the disc
// image, which can be slow on a USB or network drive); see poll_tasks.
pick_path :: (path: string) {
    if !app.bundle_ok  return;
    if app.disc_task {
        // One check at a time: the newest pick runs next.
        free(app.queued_pick);
        app.queued_pick = copy_string(path);
        return;
    }
    app.disc_task = start_disc_task(path, *app.bundle);
}

disc_check_finished :: (t: *Disc_Task) {
    check := *t.check;
    title, text := describe(check);
    if check.status == .OK {
        if app.has_check  disc_check_free(*app.check);
        app.check = t.check;
        app.has_check = true;
        set_error("", "");
        free(app.last_folder);
        app.last_folder = copy_string(check.disc.folder);
        save_settings();
        free(app.output);
        free(app.output_problem);
        app.output = t.output;
        app.output_problem = t.output_problem;
        app.output_not_empty = t.output_not_empty;
        free_disc_task(t, keep_results = true);
        app.replace_ok = false;
        go(.READY);
        if app.check.bare_bin  say(text);
        else say("That's the one! I'll put the English copy in a new folder next to it. Your original files won't be changed.");
    } else {
        set_error(title, text);
        say(tprint("Hmm... I can't use that one. %.", title));
        free_disc_task(t);
        go(.SELECT);
    }
}

// Changing the output folder: shown at once, checked in the background.
set_output :: (folder: string) {
    free(app.output);
    app.output = copy_string(folder);
    refresh_output_check();
}

refresh_output_check :: () {
    if app.output_task { app.queued_output_check = true; return; }
    app.output_task = start_output_task(*app.check.disc, app.output);
}

// Collects finished background work. Called at the start of every frame.
poll_tasks :: () {
    if app.disc_task && task_finished(app.disc_task) {
        t := app.disc_task;
        app.disc_task = null;
        disc_check_finished(t);
        if app.queued_pick.count {
            next := app.queued_pick;
            app.queued_pick = "";
            pick_path(next);
            free(next);
        }
    }
    if app.output_task && task_finished(app.output_task) {
        t := app.output_task;
        app.output_task = null;
        if t.output == app.output {   // still the folder shown
            free(app.output_problem);
            app.output_problem = t.problem;
            t.problem = "";
            app.output_not_empty = t.not_empty;
        }
        free_output_task(t);
        if app.queued_output_check { app.queued_output_check = false; refresh_output_check(); }
    }
    if app.dialog_task && task_finished(app.dialog_task) {
        t := app.dialog_task;
        app.dialog_task = null;
        if t.result.count {
            if t.purpose == .DISC  pick_path(t.result);
            // The copy gets its own folder inside the chosen one.
            else if app.has_check  set_output(path_combine(t.result, path_name(default_output_folder(*app.check.disc))));
        }
        free_dialog_task(t);
    }
}

// For the screenshot harness only: let background work finish.
app_wait_for_tasks :: () {
    while app.disc_task || app.output_task || app.queued_pick.count { poll_tasks(); sleep_milliseconds(2); }
    native_wait_for_tasks();
}

checking_disc_slowly :: () -> bool {
    return app.disc_task != null && task_age(app.disc_task) > SLOW_TASK_SECONDS;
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
        spawn_burst(window_w * 0.47);
        say("All done! Open the .cue file in the new folder with your emulator. Have fun at Kirameki High ♥");
        music_extract_after(disc_path_of(*app.check));   // the soundtrack for the desktop's Music Player
        pictures_extract_after(disc_path_of(*app.check));   // and the pictures for its Image Viewer
    } else if app.job.stage == .CANCELLED {
        go(.READY);
        say("Okay, I stopped. Nothing was left behind in the output folder.");
    } else {
        free(app.result_error);
        app.result_error = copy_string(app.job.error);
        go(.FAILED);
        say("Oh no, something went wrong. Nothing half-finished was kept, so you can simply try again.");
    }
    if app.has_check  refresh_output_check();
}

// The backdrop always moves, so the app always draws while it can be seen
// (also behind other windows: e.g. Explorer after "Open folder"). It only
// sleeps when minimized or completely covered (see the main loop).
app_wants_animation :: () -> bool {
    return true;
}

// Work that must be looked at even while the window is minimized.
app_working_in_background :: () -> bool {
    return translations.job != null || nat.play != null || nat.build != null || app.job_running || music.extract != null || music_playing() || pictures.extract != null;
}

// Only the slow ambient drift is moving: the loop can run at a lower rate
// (input still wakes it at once).
app_is_calm :: () -> bool {
    if !input.focused && !input.drag_hover && !app.job_running && !nat.build  return true;   // in the background: the calm rate is plenty
    if app.job_running || app.transition < 1 || app.intro_time < 1.5 || app.burst.count  return false;
    if !spring_settled(app.divider) || !native_calm() || (app.split_fade > 0 && app.split_fade < 1)  return false;
    if input.mouse_down || input.drag_hover  return false;
    if !spring_settled(app.panel_height) || !spring_settled(app.hand_x) || !spring_settled(app.hand_y) ||
       !spring_settled(app.hand_alpha) || !spring_settled(app.drop_glow) ||
       !spring_settled(app.error_flash) || !spring_settled(app.done_pop)  return false;
    if ui.time - app.dialogue_start < 0.3 + count_codepoints(app.dialogue) / 55.0 + 0.2  return false;
    if app.mode == .SPLIT && ui.time - app.split_dialogue_start < 0.3 + count_codepoints(SPLIT_DIALOGUE) / 55.0 + 0.2  return false;
    if ui.hand_target_set  return false;   // the hand bobs
    if music_playing() && desk_find_kind(.MUSIC) && app.mode == .NATIVE  return false;   // the scope moves
    if music_vis_moving() && app.mode == .NATIVE  return false;   // the visualizations settle or change
    if pictures.thumbs.task || pictures.extract  return false;   // thumbnails or the copy's progress come in
    return !widget_animating();
}

app_shutdown :: () {
    if app.job_running {
        // Cancelling deletes the half-written copy, which can take a moment
        // on a slow drive: the window is already gone by then.
        window_hide();
        app.job.cancel = 1;
        while !patch_job_finished(*app.job)  sleep_milliseconds(5);
    }
    // A confirmed install or removal must finish before exiting. Do not
    // start another scan when all we need now is the persisted selection.
    if translations.job {
        j := translations.job;
        if !j.done  while !task_finished(j)  sleep_milliseconds(2);
        if j.activate {
            translations.active = j.name;
            translations.active_hash = copy_string(translation_digest(j.bundle));
            save_settings();
        }
    }
    music_shutdown();
    pictures_shutdown();
    native_shutdown();
    desk_flush();
    // Flush the latest queued selection even when the previous write is still in flight.
    while app.settings_task { poll_settings(); sleep_milliseconds(2); }
}

// --- Frame ---

// The intro: the lettering fades in, then the cards, the dialogue box and
// the version tag, one after another, in place.
intro: struct {
    card_a, dlg_a, tag_a: float;
}

#if OS == .WINDOWS  SPLIT_DIALOGUE :: "Hi! There are two ways to play in English: make an English copy of your disc for an emulator, or build the game to run right on this PC. Pick a side!";
else #if OS == .LINUX  SPLIT_DIALOGUE :: "Hi! There are two ways to play in English: make an English copy of your disc for an emulator, or build the game to run right on this PC. Pick a side!";
else                SPLIT_DIALOGUE :: "Hi! There are two ways to play in English: make an English copy of your disc for an emulator, or build the game to run right on this Mac. Pick a side!";

app_frame :: (dt: float) {
    S := ui_scale();
    ui_begin_frame(dt);
    poll_tasks();
    poll_patch();
    native_poll();
    install_poll();
    install_offer_poll();
    install_offer_take_keys();
    update_poll();
    music_poll();
    pictures_poll();
    poll_settings();
    desk_begin_frame();
    translation_poll();
    translation_migration_poll();

    // A dropped disc goes to the open side; on the split screen, to the
    // side it was dropped on.
    if input.dropped.count {
        side := app.mode;
        if side == .SPLIT  side = ifx input.drag_x < app.divider.value * window_w then Mode.PATCH else .NATIVE;
        if side == .PATCH {
            if !app.dialog_task && (app.screen == .SELECT || app.screen == .READY || app.screen == .DONE || app.screen == .FAILED) {
                set_mode(.PATCH);
                pick_path(input.dropped);
            }
        } else if app.mode == .NATIVE && desk_drop_file(input.dropped, input.drag_x, input.drag_y) {
            // (a note, or a memory card: the desktop took it)
        } else if !nat.dialog_task && !nat.build {
            set_mode(.NATIVE);
            native_drop(input.dropped);
        }
    }

    // Alt+F4: on the PC side's desktop it closes the active window (with
    // none, Shut Down asks), as on a desktop; elsewhere it closes the app.
    for k: 0..input.key_count - 1  if input.keys[k] == .F4 && input.alt {
        if desk_interactive()  desk_alt_f4();
        else input.close_requested = true;
    }
    if !ui.keyboard_taken  for k: 0..input.key_count - 1 {
        key := input.keys[k];
        if key == .O && input.ctrl {
            if app.mode == .PATCH && app.screen != .PATCHING  browse_for_disc();
            else if app.mode == .NATIVE && !nat.build        nat_browse();
        }
        if key == .ESCAPE {
            if app.mode == .PATCH {
                if app.screen == .READY || app.screen == .DONE || app.screen == .FAILED { go(.SELECT); set_error("", ""); }
                else if app.screen == .SELECT  set_mode(.SPLIT);
            } else if app.mode == .NATIVE {
                if !native_escape()  set_mode(.SPLIT);
            }
        }
    }

    // Each side's screen transition: the old content fades out as the new
    // fades in over it (screen_fades).
    if app.transition < 1 {
        app.transition = min(1.0, app.transition + dt / (ifx reduced_motion then 0.15 else SCREEN_CHANGE_TIME));
        if app.transition >= 0.5  app.shown_screen = app.screen;
    } else app.shown_screen = app.screen;
    if nat.transition < 1 {
        nat.transition = min(1.0, nat.transition + dt / (ifx reduced_motion then 0.15 else SCREEN_CHANGE_TIME));
        if nat.transition >= 0.5  nat.shown_screen = nat.screen;
    } else nat.shown_screen = nat.screen;

    app.intro_time += dt;
    fade :: (t: float, delay: float, duration: float) -> float { return clamp((t - delay) / duration, 0, 1); }
    it := ifx reduced_motion then 10.0 else app.intro_time;
    app.intro_backdrop = ease_out_cubic(fade(it, 0, 0.7));
    intro.card_a = ease_out_cubic(fade(it, 0.03, 0.35));
    intro.dlg_a = ease_out_cubic(fade(it, 0.15, 0.35));
    intro.tag_a = ease_out_cubic(fade(it, 0.25, 0.35));

    // The divider. On the split screen the side under the mouse leans out a
    // touch (kept small so the cards don't swim); a closed side's strip
    // peeks out when hovered.
    W := cast(float) window_w;
    H := cast(float) window_h;
    caption := CAPTION_HEIGHT * S;
    frac := app.divider.value;
    dx := frac * W;
    left := Rect.{0, 0, dx, H};
    right := Rect.{dx, 0, W - dx, H};
    hover_area :: (r: Rect) -> Rect #expand {
        // Not the title bar, and on the split screen not the dialogue box.
        bottom := ifx app.mode == .SPLIT then H - split_dialogue_height() - 60 * S else H;
        return .{r.x, caption, r.w, max(bottom - caption, 0)};
    }
    // (The open side takes no clicks: its own things do.)
    clicked_l, hover_l := interact(hash_id("side-patch"), ifx app.mode == .PATCH then Rect.{} else hover_area(left), focusable = false);
    clicked_r, hover_r := interact(hash_id("side-native"), ifx app.mode == .NATIVE then Rect.{} else hover_area(right), focusable = false);
    target := mode_target(app.mode);
    lean := 0.006 * (hover_l.hover.value - hover_r.hover.value);
    if app.mode == {
      case .SPLIT;  target += lean;
      case .PATCH;  target -= 10 * S * hover_r.hover.value / W;
      case .NATIVE; target += 10 * S * hover_l.hover.value / W;
    }
    app.divider.target = target;
    spring_update(*app.divider, dt, 190, 25);
    if clicked_l && app.mode != .PATCH   set_mode(.PATCH);
    if clicked_r && app.mode != .NATIVE  set_mode(.NATIVE);

    app.split_fade = approach(app.split_fade, ifx app.mode == .SPLIT then 1.0 else 0.0, 16, dt);
    if abs(app.split_fade - (ifx app.mode == .SPLIT then 1.0 else 0.0)) < 0.002  app.split_fade = ifx app.mode == .SPLIT then 1.0 else 0.0;

    // How far each side is open (0 split, 1 filling the window) and closed (1 = a strip).
    open_l := clamp((frac - 0.5) / max(mode_target(.PATCH) - 0.5, 0.01), 0, 1);
    open_r := clamp((0.5 - frac) / max(0.5 - mode_target(.NATIVE), 0.01), 0, 1);

    {
        push_clip(left);
        draw_backdrop(left);
        draw_petals(dt);
    }
    desk.open = open_r;
    {
        push_clip(right);
        draw_desk_backdrop(right);
    }

    // While a menu is open, it alone takes the mouse (or the card offering
    // to update the installed copy, over everything).
    offer := install_offer_showing();
    ui.blocked = menu_is_open() || offer;
    draw_side(.PATCH, left, open_l, open_r);
    draw_side(.NATIVE, right, open_r, open_l);
    ui.blocked = offer;
    {
        push_clip(right);
        draw_desk_taskbar(right);
    }
    draw_seam(dx, (1 - max(open_l, open_r)) * app.split_fade);

    // The split screen's own dialogue box, across both sides.
    split_a := (1 - smoothstep(0.05, 0.35, max(open_l, open_r))) * app.split_fade;
    if split_a > 0.01 {
        w := min(W - 2 * 40 * S, 780 * S);
        h := split_dialogue_height();
        sa := fade_in(ui.time - app.open_time[Mode.SPLIT], 0.14);
        global_alpha = intro.dlg_a * split_a * sa;
        draw_dialogue(.{(W - w) / 2, H - 42 * S - h, w, h}, "Guide", SPLIT_DIALOGUE, app.split_dialogue_start);
        global_alpha = 1;
    }

    // The title bar's text sits over the left side, its buttons over the right.
    chrome_desk = 1 - open_l;
    draw_title_bar(dx);
    draw_burst(dt);
    draw_hand();
    draw_desk_overlay();
    draw_drag_overlay(dt);
    ui.blocked = false;
    draw_install_offer();
    ui_end_frame();
}

split_dialogue_height :: () -> float {
    S := ui_scale();
    return dialogue_height(min(window_w - 2 * 40 * S, 780 * S), SPLIT_DIALOGUE);
}

smoothstep :: (a: float, b: float, x: float) -> float {
    t := clamp((x - a) / (b - a), 0, 1);
    return t * t * (3 - 2 * t);
}

// Elements fade in, in place, when their side opens (and the split
// screen's cards when it comes back), one after another: `since` is the
// time since it opened, `delay` the element's turn.
FADE_TIME :: 0.46;

fade_in :: (since: float, delay: float) -> float {
    if reduced_motion  return 1;
    return ease_out_cubic(clamp((since - delay) / FADE_TIME, 0, 1));
}

// A side closing: its elements fade out together, `since` it closed.
FADE_OUT_TIME :: 0.36;

fade_out :: (since: float) -> float {
    if reduced_motion  return 0;
    return 1 - ease_in_out(clamp(since / FADE_OUT_TIME, 0, 1));
}

// A side's screen change (`transition` 0..1 over SCREEN_CHANGE_TIME): a
// crossfade. The old screen fades out over the first 60%; the new one
// starts fading in at 30%, over it, so neither waits for the other to be
// gone. Returns each one's alpha.
SCREEN_CHANGE_TIME :: 0.6;

screen_fades :: (transition: float) -> old: float, new: float {
    if transition >= 1  return 0, 1;
    old := 1 - ease_in_out(clamp(transition / 0.6, 0, 1));
    new := ease_in_out(clamp((transition - 0.3) / 0.7, 0, 1));
    return old, new;
}

// A side's morph (set_mode): how far it is, 0..1, eased; false when none
// is running for that side.
MORPH_TIME :: 0.5;

morph_progress :: (side: Mode) -> float, bool {
    if side != app.morph_side  return 1, false;
    t := (ui.time - app.morph_start) / MORPH_TIME;
    if t < 0 || t >= 1  return 1, false;
    return ease_out_cubic(t), true;
}

// One side: its card on the split screen (the teaser), its whole flow when
// open, or the strip it shrinks to, cross-fading as the divider moves. All
// of it is cut at the divider.
draw_side :: (side: Mode, pane: Rect, open: float, closed: float) {
    S := ui_scale();
    W := cast(float) window_w;
    push_clip(pane);

    // (While a side morphs, its card is the morphing one.)
    morph_e, morphing := morph_progress(side);
    teaser_fade := (1 - smoothstep(0.06, 0.45, max(open, closed))) * intro.card_a * app.split_fade;
    if teaser_fade > 0.01 && !morphing {
        a := fade_in(ui.time - app.open_time[Mode.SPLIT], ifx side == .PATCH then 0.0 else 0.07);
        was_blocked := ui.blocked;   // (a menu or the install offer)
        ui.blocked = was_blocked || teaser_fade * a < 0.9;
        draw_teaser(side, pane, teaser_fade * a);
        ui.blocked = was_blocked;
    }

    // Laid out at its open size, so the divider uncovers it as it moves. It
    // fades in once the side opens, and out when it closes: everything on
    // it, the desktop's open windows too, over FADE_OUT_TIME from the click
    // (not cut off when the divider passes the middle). Fading out, it
    // takes no input.
    opened := app.mode == side;
    leaving := ifx opened then 1.0 else fade_out(ui.time - app.close_time[side]);
    if opened || leaving > 0.01 {
        strip := STRIP_WIDTH * S;
        area := ifx side == .PATCH then Rect.{0, 0, W - strip, xx window_h} else Rect.{strip, 0, W - strip, xx window_h};
        since := ifx opened then ui.time - app.open_time[side] else 100.0;
        was_blocked := ui.blocked;
        if !opened  ui.blocked = true;
        draw_side_content(side, area, leaving, since);
        ui.blocked = was_blocked;
    }

    // The open side shrinking back into its card, which rests where the
    // split screen puts it (where the divider is going, with the hover's lean).
    if morphing && !app.morph_open {
        rest_x := app.divider.target * W;
        if side == .NATIVE  draw_launcher_morph(app.morph_from, teaser_card_rect(.NATIVE, .{rest_x, 0, W - rest_x, xx window_h}), 1 - morph_e);
        else                draw_patch_morph(app.morph_from, teaser_card_rect(.PATCH, .{0, 0, rest_x, xx window_h}), 1 - morph_e);
    }

    strip_a := smoothstep(0.55, 1.0, closed);
    if strip_a > 0.01  draw_strip(side, pane, strip_a);
}

// An open side: the card with its screen, the title tab, the version tag
// and the dialogue box, centered in `area` (the PC side's are windows on
// its desktop: draw_native_windows, launcher.jai). Each fades in, in turn:
// the card, its contents, the dialogue box, the version tag.
draw_side_content :: (side: Mode, area: Rect, alpha: float, since: float) {
    if side == .NATIVE { draw_native_windows(area, alpha, since); return; }
    S := ui_scale();
    dt := ui.dt;
    caption := CAPTION_HEIGHT * S;
    footer_h := 30 * S;
    gap := 18 * S;
    card_w := min(area.w - 2 * 40 * S, CARD_MAX_WIDTH * S);
    show_version := area.w - card_w >= 2 * 100 * S;
    if show_version  card_w = min(card_w, area.w - 2 * 104 * S);

    // Grown out of the split screen's card: the dialogue box and the
    // version tag wait for it.
    morph_e, morphing := morph_progress(.PATCH);
    grew := app.morph_side == .PATCH && app.morph_open && app.morph_start == app.open_time[Mode.PATCH];
    after := ifx grew then MORPH_TIME * 0.6 else 0.0;
    card_sa := fade_in(since, 0.02);
    inner_sa := fade_in(since, 0.12);
    dlg_sa := fade_in(since, 0.09 + after);
    tag_sa := fade_in(since, 0.18 + after);

    dialogue_h := dialogue_height(card_w, app.dialogue);
    spring_update(*app.panel_height, dt, 220, 26);
    card_h := app.panel_height.value + 2 * CARD_FRAME * S;
    tab_h := 22 * S;
    stack_h := tab_h + card_h + gap + dialogue_h;

    top := caption + max(8 * S, (area.h - caption - footer_h - stack_h) / 2);
    card := Rect.{area.x + (area.w - card_w) / 2, top + tab_h, card_w, card_h};

    app.patch_card = card;
    card_a := intro.card_a * alpha * card_sa;
    if morphing {
        // Growing out of its card here; shrinking back, it's drawn by
        // draw_side, towards its card.
        global_alpha = intro.card_a * alpha;
        if app.morph_open  draw_patch_morph(card, app.morph_from, morph_e);
    } else {
        global_alpha = card_a;
        draw_card(card);
        panel := inset(card, CARD_FRAME * S);
        content := Rect.{panel.x + PANEL_PADDING * S, panel.y + PANEL_PADDING * S, panel.w - 2 * PANEL_PADDING * S, 0};

        // Content: on a screen change the old one fades out as the new one
        // fades in over it.
        transition := app.transition;
        old_a, new_a := screen_fades(transition);

        was_blocked := ui.blocked;
        ui.blocked = was_blocked || transition < 0.6 || card_a * inner_sa < 0.9;
        used: float;
        {
            push_clip(panel);
            if old_a > 0.01 && app.prev_screen != app.screen {
                hand := ui.hand_target_set;   // (the hand points into the new screen)
                global_alpha = old_a * card_a * inner_sa;
                patch_screen(content, app.prev_screen);
                ui.hand_target_set = hand;
            }
            global_alpha = new_a * card_a * inner_sa;
            used = patch_screen(content, app.screen);
        }
        global_alpha = card_a;
        ui.blocked = was_blocked;
        app.panel_height.target = used + 2 * PANEL_PADDING * S;

        draw_title_tab(card, patch_tab_label());
    }
    if show_version {
        global_alpha = intro.tag_a * alpha * tag_sa;
        draw_version_tag(card);
    }

    global_alpha = intro.dlg_a * alpha * dlg_sa;
    dialogue := Rect.{card.x, card.y + card.h + gap, card.w, dialogue_h};
    draw_dialogue(dialogue, "Patcher", app.dialogue, app.dialogue_start);
    global_alpha = 1;
}

CHANGE_TRANSLATION :: "Change English translation";

// A patcher's screen in `content` (x, y, width). Returns the height used.
patch_screen :: (content: Rect, screen: Screen) -> float {
    used: float;
    if screen == {
      case .SELECT;   used = screen_select(content);
      case .READY;    used = screen_ready(content);
      case .PATCHING; return screen_patching(content);
      case .DONE;     return screen_done(content);
      case .FAILED;   return screen_failed(content);
    }
    S := ui_scale();
    w := text_width(CHANGE_TRANSLATION, .{font = .BOLD, size = 13 * S}) + 32 * S;
    link := Rect.{content.x + (content.w - w) / 2, content.y + used + 12 * S, w, 30 * S};
    if button(CHANGE_TRANSLATION, link, .SMALL, ifx screen == .SELECT then "select" else "ready")
        desk_do(.TRANSLATION_PANEL);
    return used + 42 * S;
}

// The patcher's card on the split screen and its open card are one card:
// opening the side grows it into place, going back shrinks it into the
// split screen's card. As the launcher's morph (draw_launcher_morph): the
// wooden frame moves and resizes with an ease-out and a warm light behind
// it, the split screen's contents fade out early and the open screen fades
// in late, each at its own size and centred, and the title tab widens
// from "PlayStation" to the screen's name, the two crossfading. `l` is how
// far it is the open card, 0 to 1. It takes no input.
draw_patch_morph :: (open_card: Rect, teaser: Rect, l: float) {
    S := ui_scale();
    r := lerp_rect(teaser, open_card, l);
    was_blocked := ui.blocked;
    ui.blocked = true;
    defer ui.blocked = was_blocked;
    base_alpha := global_alpha;
    defer global_alpha = base_alpha;

    glow := sin(PI * clamp(l, 0, 1));
    if glow > 0.01  draw_shape(.ROUND_RECT, inset(r, -14 * S), .{fill = rgb(0xFFF1A0, 0.30 * glow), radius = 24 * S, softness = 24 * S});
    draw_card(r);
    panel := inset(r, CARD_FRAME * S);

    card_a := 1 - smoothstep(0.0, 0.45, l);
    if card_a > 0.01 {
        push_clip(panel);
        global_alpha = base_alpha * card_a;
        draw_teaser_body(.PATCH, .{r.x + (r.w - teaser.w) / 2, r.y, teaser.w, teaser.h}, 0);
    }
    {
        push_clip(panel);
        global_alpha = base_alpha * smoothstep(0.38, 0.95, l);
        content_w := open_card.w - 2 * (CARD_FRAME + PANEL_PADDING) * S;
        used := patch_screen(.{panel.x + (panel.w - content_w) / 2, panel.y + PANEL_PADDING * S, content_w, 0}, app.screen);
        app.panel_height.target = used + 2 * PANEL_PADDING * S;
    }
    global_alpha = base_alpha;
    draw_title_tab(r, "PlayStation", patch_tab_label(), l);
    ui.hand_target_set = false;   // the pointing hand waits for the card to settle
}

// --- The split screen: a card for each side ---

teaser_texts :: (native: bool) -> title: string, sub: string, body: string {
    if native  return tprint("Play on this %", HOST_MACHINE), "The native PC version: no emulator",
                      tprint("Builds the game into a % program from your own disc, once. Then it's one click to play, in a window or fullscreen.", HOST_SYSTEM);
    return "Make an English disc", "For DuckStation and other emulators",
           "Writes the English translation into a copy of your BIN/CUE. Your original files stay untouched.";
}

teaser_styles :: (native: bool) -> title: Text_Style, sub: Text_Style, body: Text_Style {
    S := ui_scale();
    title := Text_Style.{font = .HEAVY, size = 23 * S, color = ifx native then Desk.ink else Theme.cream};
    sub := Text_Style.{font = .BOLD, size = 13.5 * S, color = ifx native then Desk.aqua_dark else rgb(0xFFE36E)};
    body := Text_Style.{font = .BOLD, size = 13.5 * S, color = ifx native then Desk.ink_soft else Theme.cream_soft};
    return title, sub, body;
}

teaser_body_lines :: (native: bool, card_w: float) -> [] string {
    S := ui_scale();
    _, _, body := teaser_texts(native);
    _, _, body_style := teaser_styles(native);
    inner_w := card_w - 2 * (ifx native then DESK_SIDE else CARD_FRAME + PANEL_PADDING) * S;
    return wrap_text(body, inner_w, body_style);
}

// Where a side's card sits on the split screen, in `pane` (its half),
// without the hover's lift.
teaser_card_rect :: (side: Mode, pane: Rect) -> Rect {
    S := ui_scale();
    native := side == .NATIVE;
    caption := CAPTION_HEIGHT * S;
    _, _, body_style := teaser_styles(native);
    w := min(pane.w - 2 * 30 * S, 380 * S);
    lines := teaser_body_lines(native, w);
    lh := text_line_height(body_style) * 1.12;
    content_h := 74 * S + 34 * S + 24 * S + 10 * S + lines.count * lh + 16 * S + 26 * S + 18 * S + 48 * S;
    card_h := content_h + (ifx native then (DESK_TOP + DESK_BOTTOM) - 14 else 2 * (CARD_FRAME + PANEL_PADDING)) * S;
    bottom := window_h - split_dialogue_height() - 60 * S;
    cx := pane.x + pane.w / 2;
    y := caption + 24 * S + max(0.0, (bottom - caption - 24 * S - card_h) / 2);
    return .{cx - w / 2, y, w, card_h};
}

draw_teaser :: (side: Mode, pane: Rect, alpha: float) {
    S := ui_scale();
    native := side == .NATIVE;
    a := anim_for(hash_id(ifx native then "side-native" else "side-patch"));
    h := a.hover.value;

    card := teaser_card_rect(side, pane);
    app.teaser_cards[side] = card;
    card.y -= 2 * S * h;   // hovered, it lifts a little

    global_alpha = alpha;
    c: Rect;
    if native {
        if h > 0.01  draw_shape(.ROUND_RECT, inset(card, -10 * S), .{fill = rgb(0xFFFFFF, 0.45 * h), radius = 16 * S, softness = 16 * S});
        pressed: Title_Button;
        c, pressed = draw_desk_window(card, "ときめき.exe", "The PC version", "", true, "teaser", null);
        if pressed == .MAXIMIZE  set_mode(.NATIVE);   // the window fills the screen: the side opens
    } else {
        if h > 0.01  draw_shape(.ROUND_RECT, inset(card, -10 * S), .{fill = rgb(0xFFF1A0, 0.40 * h), radius = 22 * S, softness = 16 * S});
        draw_card(card);
        draw_title_tab(card, "PlayStation");
    }
    draw_teaser_body(side, card, h);
    global_alpha = 1;
}

// A card's contents: its emblem, title, what it does, its status and its
// button. `card` is the card's frame (the PC side's: its window).
draw_teaser_body :: (side: Mode, card: Rect, h: float) {
    S := ui_scale();
    native := side == .NATIVE;
    title, sub, _ := teaser_texts(native);
    title_style, sub_style, body_style := teaser_styles(native);
    lines := teaser_body_lines(native, card.w);
    lh := text_line_height(body_style) * 1.12;
    c := ifx native then Rect.{card.x + DESK_SIDE * S, card.y + (DESK_TOP - 14) * S, card.w - 2 * DESK_SIDE * S, 0}
                    else inset(card, (CARD_FRAME + PANEL_PADDING) * S);
    cx := card.x + card.w / 2;
    iy := c.y + 34 * S;
    if native  draw_monitor(cx, iy, 34 * S, h);
    else       draw_disc(cx, iy, 32 * S, spin = ui.time * (0.6 + 4 * h));
    ty := c.y + 74 * S;
    draw_text_centered(title, cx, ty, title_style);
    ty += 34 * S;
    draw_text_centered(sub, cx, ty, sub_style);
    ty += 24 * S + 10 * S;
    for lines { draw_text_centered(it, cx, ty, body_style); ty += lh; }
    ty += 16 * S;

    // A status chip: what's waiting on that side.
    chip_text, chip_color := teaser_status(side);
    if chip_text.count {
        chip := Text_Style.{font = .HEAVY, size = 12 * S, color = rgb(0x3A2400)};
        cw := text_width(chip_text, chip) + 24 * S;
        r := Rect.{cx - cw / 2, ty, cw, 24 * S};
        draw_rect(r, chip_color, r.h / 2);
        draw_label_centered(chip_text, r, chip);
    }
    ty += 26 * S + 18 * S;

    bw := min(250 * S, c.w);
    label := ifx native then (ifx nat.state == .CURRENT && nat.has_check then "Play ♥" else "Set it up ♥") else "Make a copy ♥";
    if button(label, .{cx - bw / 2, ty, bw, 46 * S}, ifx native then Button_Kind.GEL else .PRIMARY, ifx native then "teaser-native" else "teaser-patch")
        set_mode(side);
}

teaser_status :: (side: Mode) -> string, Color {
    ready := rgb(0x9CF0A8);
    info := rgb(0xFFE36E);
    if side == .PATCH {
        if app.job_running  return "Patching...", info;
        if app.screen == .DONE  return "English copy made", ready;
        for scan_results()  if it.check.status == .OK  return tprint("Your disc is on this %", HOST_MACHINE), ready;
        return "Takes under a second", info;
    }
    if nat.build  return tprint("Building... %1%2", cast(s64) (build_fraction(nat.build) * 100), "%"), info;
    if nat.play  return "Playing now", ready;
    if nat.check_task && nat.initial_check  return "Checking...", info;
    if nat.has_check {
        if nat.state == .CURRENT      return "Built and ready to play", ready;
        if nat.state == .OUT_OF_DATE  return "An update is ready to build", info;
    }
    return "A one-time build, about a minute", info;
}

// A little computer screen with a heart on it (the PC side's emblem).
draw_monitor :: (cx: float, cy: float, size: float, hover: float) {
    S := ui_scale();
    w := size * 2.1;
    h := size * 1.45;
    screen := Rect.{cx - w / 2, cy - h / 2 - size * 0.18, w, h};
    draw_shadow(screen, 8 * S, 8 * S, rgb(0x0A2A12, 0.35), 3 * S);
    // Stand and foot.
    draw_rect(.{cx - size * 0.16, screen.y + screen.h - 2 * S, size * 0.32, size * 0.42}, rgb(0xE8D9C0), 2 * S, fill_bottom = rgb(0xC9B596));
    draw_rect(.{cx - size * 0.62, screen.y + screen.h + size * 0.34, size * 1.24, size * 0.16}, rgb(0xF5EBD8), size * 0.08, fill_bottom = rgb(0xCDB999));
    // Bezel and glass.
    draw_rect(screen, rgb(0xFFF8E6), 7 * S, fill_bottom = rgb(0xE6D6BA), border = 1.5 * S, border_color = rgb(0x7A3B12, 0.5));
    glass := inset(screen, size * 0.13);
    draw_rect(glass, rgb(0x2B3F7A), 4 * S, fill_bottom = rgb(0x6A4C9C));
    for k: 0..2  draw_rect(.{glass.x, glass.y + glass.h * (0.2 + k * 0.3), glass.w, 1 * S}, rgb(0xFFFFFF, 0.06));
    beat := 1 + (ifx reduced_motion then 0.0 else (0.05 + 0.10 * hover) * max(0.0, sin(ui.time * (3 + 3 * hover))));
    hr := size * 0.36 * beat;
    hy := glass.y + glass.h / 2;
    draw_shape(.HEART, .{cx - hr, hy - hr * 0.9, 2 * hr, 2 * hr * 0.92}, .{fill = rgb(0xFF7C99), fill_bottom = Theme.heart_red});
    draw_rect(.{glass.x + 3 * S, glass.y + 3 * S, glass.w * 0.45, glass.h * 0.3}, rgb(0xFFFFFF, 0.10), 3 * S, fill_bottom = rgb(0xFFFFFF, 0));
}

// A closed side: a strip at the window's edge with its name along it.
// Clicking it opens that side.
draw_strip :: (side: Mode, pane: Rect, alpha: float) {
    S := ui_scale();
    native := side == .NATIVE;
    caption := CAPTION_HEIGHT * S;
    a := anim_for(hash_id(ifx native then "side-native" else "side-patch"));
    h := a.hover.value;
    global_alpha = alpha;
    defer global_alpha = 1;

    // A light veil over the side's backdrop.
    draw_rect(pane, rgb(0xFFFFFF, 0.28 + 0.22 * h));
    edge_x := ifx native then pane.x else pane.x + pane.w;
    cx := ifx native then pane.x + STRIP_WIDTH * S / 2 else pane.x + pane.w - STRIP_WIDTH * S / 2;
    // The name, read along the edge (upwards on the left, downwards on the right).
    angle := ifx native then PI / 2 else -PI / 2;
    style := Text_Style.{font = .HEAVY, size = 15 * S, color = ifx native then Desk.aqua_dark else Theme.pink_text, tracking = 1.4 * S};
    label := ifx native then "PC VERSION" else "ENGLISH DISC";
    status: string;
    if native && nat.build  status = tprint("BUILDING %1%2", cast(s64) (build_fraction(nat.build) * 100), "%");
    else if native && nat.play  status = "PLAYING";
    else if !native && app.job_running  status = "PATCHING";
    if status.count  label = tprint("%  ·  %", label, status);
    mid := (caption + window_h) / 2.0;
    draw_text_rotated(label, cx, mid, style, angle);

    // Its emblem above, and an arrow towards the window below.
    iy := caption + 40 * S;
    if native  draw_monitor(cx, iy, 13 * S, h);
    else       draw_disc(cx, iy, 15 * S, spin = ui.time * (0.6 + 4 * h));
    nudge := (ifx reduced_motion then 0.0 else sin(ui.time * 4) * 2 * S * h) + 3 * S * h;
    ay := window_h - 70 * S;
    dir := ifx native then -1.0 else 1.0;   // the arrow points into the window
    arrow := Rect.{cx - 6 * S + dir * nudge, ay - 7 * S, 12 * S, 14 * S};
    draw_shape(.TRIANGLE, arrow, .{fill = style.color, rotation = ifx native then PI / 2 else -PI / 2});
}

// Where the sides meet: a light seam, with a heart on it on the split screen.
draw_seam :: (x: float, split: float) {
    S := ui_scale();
    caption := CAPTION_HEIGHT * S;
    draw_shape(.ROUND_RECT, .{x - 3 * S, caption, 6 * S, window_h - caption}, .{fill = rgb(0x7A3B12, 0.16), softness = 6 * S});
    draw_rect(.{x - 1.2 * S, 0, 2.4 * S, xx window_h}, rgb(0xFFFFFF, 0.85));   // up through the title bar
    if split > 0.01 {
        global_alpha = split * intro.card_a;
        r := 19 * S;
        cy := caption + (window_h - split_dialogue_height() - 60 * S - caption) / 2 + 12 * S;
        draw_shadow(.{x - r, cy - r, 2 * r, 2 * r}, r, 8 * S, rgb(0x7A3B12, 0.3), 3 * S);
        draw_circle(x, cy, r, rgb(0xFFF8E6), border = 2 * S, border_color = rgb(0xE8A0B8));
        beat := 1 + (ifx reduced_motion then 0.0 else 0.08 * max(0.0, sin(ui.time * 4)));
        hr := 9 * S * beat;
        draw_shape(.HEART, .{x - hr, cy - hr * 0.85, 2 * hr, 2 * hr * 0.92}, .{fill = rgb(0xFF6A8B), fill_bottom = Theme.heart_red});
        global_alpha = 1;
    }
}

browse_for_disc :: () {
    if app.dialog_task || nat.dialog_task { window_focus_popup(); return; }   // one's open already: bring it forward
    app.dialog_task = start_dialog_task(.DISC, "Choose the game's .cue file", app.last_folder);
}

// --- Backdrop: pastel pink with drifting lettering and falling petals ---

reset_petal :: (p: *Petal, initial := false) {
    p.depth = 0.35 + random01() * 0.65;
    p.size = lerp(11, 27, p.depth) * (0.85 + random01() * 0.3);
    if initial {
        p.x = random01() * 1.1;
        p.y = random01() * 1.2 - 0.1;
    } else if random01() < 0.7 {
        // The breeze carries them to the bottom left, so they come in from
        // the top or the right edge.
        p.x = random01() * 1.2;
        p.y = -0.06;
    } else {
        p.x = 1.06;
        p.y = random01() * 0.8;
    }
    p.angle = random01() * TAU;
    p.spin = (random01() - 0.5) * 0.8;
    p.rock_phase = random01() * TAU;
    p.rock_speed = 1.2 + random01() * 1.6;
    p.tumble_phase = random01() * TAU;
    p.tumble_speed = (0.8 + random01() * 2.2) * (ifx random01() < 0.5 then -1.0 else 1.0);
    p.sway_phase = random01() * TAU;
    p.sway_speed = 0.6 + random01() * 0.9;
    p.fall = (0.035 + random01() * 0.03) * (0.6 + 0.4 * p.depth);
    p.tint = random01() * 0.6;
}

update_petal :: (p: *Petal, t: float, dt: float) {
    // A gentle breeze to the left, coming in gusts.
    wind := -(0.022 + 0.014 * sin(t * 0.21) + 0.006 * sin(t * 0.53));
    p.y += p.fall * dt * (1 + 0.25 * sin(t * p.sway_speed * 2 + p.sway_phase));   // flutters: slows and speeds up
    p.x += (wind * (0.5 + 0.5 * p.depth) + cos(t * p.sway_speed + p.sway_phase) * 0.018) * dt;
    p.angle += p.spin * dt;
    p.tumble_phase += p.tumble_speed * dt;
    if p.y > 1.08 || p.x < -0.08  reset_petal(p);
}

draw_petal :: (p: Petal, t: float) {
    S := ui_scale();
    length := p.size * S;
    width := length / 1.3;
    cx := p.x * window_w;
    cy := p.y * window_h;
    rock := sin(t * p.rock_speed + p.rock_phase) * 0.55;
    turn := cos(p.tumble_phase);
    tip := mix(rgb(0xFFD6E3), rgb(0xFFEEF4), p.tint);
    base := mix(rgb(0xEC6E96), rgb(0xF4A2BE), p.tint);
    alpha := 0.72 + 0.28 * p.depth;
    draw_shape(.PETAL, .{cx - width / 2, cy - length / 2, width, length}, .{
        fill = with_alpha(tip, alpha), fill_bottom = with_alpha(base, alpha),
        rotation = p.angle + rock,
        softness = ifx p.depth < 0.6 then (0.6 - p.depth) * 4 * S + 0.6 else 0.0,   // far ones a little out of focus
        p1 = ifx turn < 0 then 0.35 else 0.0,     // the paler back
        p2 = max(abs(turn), 0.08),                // edge-on when turning over
    });
}

// The patcher's backdrop, the game's pink, drawn over the whole window and
// cut to `area` by the caller's clip, so the lettering stays put while the
// divider moves. (The PC side's is draw_desk_backdrop.)
draw_backdrop :: (area: Rect) {
    S := ui_scale();
    t := ui.time;
    draw_rect(area, Theme.backdrop_top, fill_bottom = Theme.backdrop_bottom);

    // Lettering pattern, like the game's title backdrop: alternating rows of
    // "ときめき" in blue and "English Patch" in pink, scrolling diagonally from
    // the top-right corner to the bottom-left, forever. The pattern repeats
    // every `period` across and every two rows down, so wrapping the offsets
    // there is seamless.
    row_h := 62 * S;
    jp := Text_Style.{font = .HEAVY, size = 44 * S, color = Theme.watermark_blue, outline = 0.10, outline_color = Theme.watermark_outline};
    en := Text_Style.{font = .HEAVY, size = 25 * S, color = Theme.watermark_pink, outline = 0.12, outline_color = Theme.watermark_outline};
    jp_word :: "ときめき";
    en_word :: "English Patch ♥";
    period := max(text_width(jp_word, jp), text_width(en_word, en)) + 64 * S;
    drift := ifx reduced_motion then 0.0 else t;
    BACKDROP_SPEED :: 16.0;   // logical pixels per second, along each axis (45°)
    ox := -wrap_value(drift * BACKDROP_SPEED * S, period);   // leftwards
    oy :=  wrap_value(drift * BACKDROP_SPEED * S, row_h * 2); // downwards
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
            if x > area.x + area.w || x + period < area.x  continue;   // outside this side
            if even  draw_text(jp_word, x, y, jp);
            else     draw_text(en_word, x, y + 12 * S, en);
        }
    }

    // A soft light in the middle keeps the card readable.
    glow := Rect.{area.x + area.w * 0.1, window_h * 0.12, area.w * 0.8, window_h * 0.8};
    draw_shape(.ELLIPSE, glow, .{fill = rgb(0xFFF4F8, 0.55), softness = 140 * S});

    // Soft fades under the title bar and the footer keep their text readable.
    global_alpha = old_alpha;
    tint := rgb(0xFFEAF2);
    top_fade := Rect.{area.x, 0, area.w, CAPTION_HEIGHT * S * 1.5};
    draw_rect(top_fade, with_alpha(tint, 0.92), fill_bottom = with_alpha(tint, 0));
    bottom_tint := rgb(0xFFDAE8);
    bottom_fade := Rect.{area.x, window_h - 54 * S, area.w, 54 * S};
    draw_rect(bottom_fade, with_alpha(bottom_tint, 0), fill_bottom = with_alpha(bottom_tint, 0.95));
}

// The falling petals, over both sides.
draw_petals :: (dt: float) {
    t := ui.time;
    if !reduced_motion  for *p: app.petals  update_petal(p, t, dt);
    // Far petals first, so near ones pass in front.
    for app.petals  if it.depth < 0.6   draw_petal(it, t);
    for app.petals  if it.depth >= 0.6  draw_petal(it, t);
}

// For design review (--screenshot --screen petals): petals drawn large, in
// several tumbles and turns, over the real backdrop.
draw_petal_sheet :: () {
    S := ui_scale();
    draw_rect(.{0, 0, xx window_w, xx window_h}, Theme.backdrop_top, fill_bottom = Theme.backdrop_bottom);
    cols := 6;
    rows := 3;
    for r: 0..rows - 1  for c: 0..cols - 1 {
        p: Petal;
        p.x = (c + 0.5) / cols;
        p.y = (r + 0.5) / rows;
        p.depth = ifx r == 2 then 0.45 else 1.0;
        p.size = (ifx r == 2 then 40.0 else 80.0) / S * S;
        p.tint = ifx r == 1 then 0.5 else 0.0;
        p.angle = c * 0.5 - 1.0;
        p.tumble_phase = c * 0.55;      // edge-on and turned over towards the right
        p.rock_speed = 0;
        draw_petal(p, 0);
    }
}

wrap_value :: (x: float, m: float) -> float {
    r := x - floor(x / m) * m;
    return r;
}

// --- Title bar ---

// The title in brown over the patcher's pink and navy over the PC side's
// desktop, cut at the divider (`divider_x`). It starts past a closed side's
// strip in every mode, so the divider never runs through it when the PC
// side is open (its strip is on the left then).
draw_title_bar :: (divider_x: float) {
    S := ui_scale();
    h := CAPTION_HEIGHT * S;
    chrome_caption_height = h;
    chrome_button_count = 0;

    left := (STRIP_WIDTH + 16) * S;
    heart := Rect.{left, h / 2 - 8 * S, 18 * S, 16 * S};
    beat := 1 + 0.06 * max(0.0, sin(ui.time * 4.0)) * (ifx reduced_motion then 0.0 else 1.0);
    draw_shape(.HEART, scale_rect(heart, beat), .{fill = rgb(0xFF6A8B), fill_bottom = Theme.heart_red});
    for dark: 0..1 {
        push_clip(ifx dark then Rect.{divider_x, 0, window_w - divider_x, h} else Rect.{0, 0, divider_x, h});
        title := Text_Style.{font = .HEAVY, size = 15 * S, color = ifx dark then Desk.ink else Theme.brown_text};
        sub := Text_Style.{font = .HEAVY, size = 15 * S, color = ifx dark then Desk.pink else Theme.pink_text};
        x := left + 26 * S;
        y := h / 2 - text_line_height(title) / 2;
        x += draw_text("Tokimeki Memorial", x, y, title);
        x += draw_text("  English Patch", x, y, sub);
        // The translation's ID (the About window has it too).
        id := Text_Style.{font = .BOLD, size = 12 * S, color = ifx dark then Desk.ink_soft else rgb(0x7A3B12, 0.62)};
        draw_text(tprint("   Revision %", about_patch_id()), x, h / 2 - text_line_height(id) / 2 + 1 * S, id);
    }

    bw := 40 * S;
    bh := 30 * S;
    close := Rect.{window_w - bw - 8 * S, (h - bh) / 2, bw, bh};
    maximize := Rect.{close.x - bw - 4 * S, close.y, bw, bh};
    minimize := Rect.{maximize.x - bw - 4 * S, close.y, bw, bh};
    chrome_buttons[0] = close;
    chrome_buttons[1] = maximize;
    chrome_buttons[2] = minimize;
    chrome_button_count = 3;
    if button("close", close, .CHROME_CLOSE)  input.close_requested = true;
    if button(ifx window_maximized then "restore" else "maximize", maximize, .CHROME)  window_toggle_maximize();
    if button("minimize", minimize, .CHROME)  window_minimize();
    draw_update_pill(minimize.x - 10 * S, h);
}

// --- The card: wooden frame around a green panel, like the game's menus ---

draw_card :: (card: Rect) {
    S := ui_scale();
    draw_shadow(card, 12 * S, 26 * S, rgb(0x7A3B12, 0.28), 12 * S);
    panel, panel_radius := draw_wood_frame(card, CARD_FRAME * S, 12 * S);
    draw_green_panel(panel, panel_radius);
}

// The game's wooden window frame, redrawn: a dark outer edge, an orange band
// with a light bevel along the outside and a dark one along the inside,
// carved grooves with notches down the side posts, and a bright inner lip
// around the opening. Returns the opening and its corner radius; the rings
// around the opening are concentric with it, so their corners match.
draw_wood_frame :: (r: Rect, frame: float, radius: float, grooves := true) -> Rect, float {
    S := ui_scale();
    line := max(1.0, 1.1 * S);
    opening_radius := radius * 0.5;
    draw_rect(r, rgb(0x3E1504), radius);
    band := inset(r, line * 1.4);
    draw_rect(band, rgb(0xDC8138), max(radius - line, 0), fill_bottom = rgb(0xA4441A));
    // Bevel: light near the outer edge, dark near the inner edge.
    draw_rect(inset(band, line * 1.6), TRANSPARENT, max(radius - 3 * line, 0), border = line, border_color = rgb(0xFFCB86, 0.85));
    draw_rect(inset(r, frame - 3.2 * line), TRANSPARENT, opening_radius + 3.2 * line, border = line, border_color = rgb(0x5C2208, 0.85));

    if grooves {
        // A carved groove down each side post, with notches at the ends and middle.
        gw := max(2.0, frame * 0.26);
        top := r.y + frame + 3 * S;
        bottom := r.y + r.h - frame - 3 * S;
        for side: 0..1 {
            gx := ifx side == 0 then r.x + frame * 0.5 else r.x + r.w - frame * 0.5;
            draw_rect(.{gx - gw / 2, top, gw, bottom - top}, rgb(0x5A2008), gw * 0.3);
            draw_rect(.{gx - gw / 2 + line * 0.6, top + line, line, bottom - top - 2 * line}, rgb(0xFFB76E, 0.45));
            for k: 0..2 {
                ny := ifx k == 0 then top + 3 * S else ifx k == 1 then (top + bottom) / 2 else bottom - 3 * S;
                nw := frame * 0.66;
                nh := max(3.0, 3.6 * S);
                notch := Rect.{gx - nw / 2, ny - nh / 2, nw, nh};
                draw_rect(notch, rgb(0x3E1504), line);
                draw_rect(.{notch.x + line, notch.y + nh - line, notch.w - 2 * line, line}, rgb(0xFFCB86, 0.6));
            }
        }
        // The top and bottom rails get a thin carved line too.
        for edge: 0..1 {
            ly := ifx edge == 0 then r.y + frame * 0.5 else r.y + r.h - frame * 0.5;
            x0 := r.x + frame + 6 * S;
            x1 := r.x + r.w - frame - 6 * S;
            draw_rect(.{x0, ly - line * 0.5, x1 - x0, line}, rgb(0x5A2008, 0.75));
            draw_rect(.{x0, ly + line * 0.5, x1 - x0, line * 0.8}, rgb(0xFFCB86, 0.35));
        }
    }

    // Inner lip: a bright orange line, then the dark edge of the opening.
    opening := inset(r, frame);
    draw_rect(inset(opening, -1.6 * line), rgb(0xF5A456), opening_radius + 1.6 * line);
    draw_rect(opening, rgb(0x2A0E03), opening_radius);
    return inset(opening, line), max(opening_radius - line, 0);
}

// The green interior: bright at the top, darker towards the bottom, with a
// soft shade along the edges like the game's message window.
draw_green_panel :: (r: Rect, radius: float) {
    S := ui_scale();
    draw_rect(r, rgb(0x3FA34B), radius, fill_bottom = rgb(0x17602A));
    draw_shape(.ROUND_RECT, r, .{fill = TRANSPARENT, border = 7 * S, border_color = rgb(0x0B3A14, 0.35), radius = radius, softness = 5 * S});
    sheen := Rect.{r.x + 3 * S, r.y + 3 * S, r.w - 6 * S, min(60 * S, r.h * 0.35)};
    draw_rect(sheen, rgb(0xFFFFFF, 0.09), max(radius - 3 * S, 0), fill_bottom = rgb(0xFFFFFF, 0));
}

patch_tab_label :: () -> string {
    if app.shown_screen == {
      case .SELECT;   return "Choose your game";
      case .READY;    return "Ready to patch";
      case .PATCHING; return "Patching";
      case .DONE;     return "All done!";
      case .FAILED;   return "Something went wrong";
    }
    return "";
}

// The gold tab on a card's top edge. Morphing (`to`, `t` 0..1), it widens
// or narrows from `label`'s width to `to`'s, the two names crossfading.
draw_title_tab :: (card: Rect, label: string, to := "", t := 0.0) {
    S := ui_scale();
    style := Text_Style.{font = .HEAVY, size = 17 * S, color = Theme.gold_text};
    w := text_width(label, style) + 52 * S;
    if to.count  w += (text_width(to, style) + 52 * S - w) * t;
    tab := Rect.{card.x + 26 * S, card.y - 20 * S, w, 40 * S};
    draw_shadow(tab, 20 * S, 6 * S, rgb(0x5A2A00, 0.30), 3 * S);
    draw_rect(tab, Theme.gold_top, 20 * S, fill_bottom = Theme.gold_bottom, border = 2 * S, border_color = Theme.gold_edge);
    draw_rect(.{tab.x + 8 * S, tab.y + 4 * S, tab.w - 16 * S, 13 * S}, rgb(0xFFFFFF, 0.45), 7 * S, fill_bottom = rgb(0xFFFFFF, 0.05));
    draw_heart_small(tab.x + 15 * S, tab.y + tab.h / 2, 5.5 * S, Theme.heart_red);
    text_r := Rect.{tab.x + 14 * S, tab.y, tab.w - 14 * S, tab.h};
    if !to.count { draw_label_centered(label, text_r, style); return; }
    base_alpha := global_alpha;
    defer global_alpha = base_alpha;
    push_clip(.{tab.x + 22 * S, tab.y, tab.w - 30 * S, tab.h});
    global_alpha = base_alpha * (1 - smoothstep(0.25, 0.55, t));
    draw_label_centered(label, text_r, style);
    global_alpha = base_alpha * smoothstep(0.45, 0.8, t);
    draw_label_centered(to, text_r, style);
}

draw_heart_small :: (cx: float, cy: float, r: float, color: Color) {
    draw_shape(.HEART, .{cx - r, cy - r, 2 * r, 2 * r * 0.92}, .{fill = color});
}

// --- The version tag, in the style of the main game screen's calendar strip
// (teal checker border, wooden frame, numbers stacked vertically): the
// launcher's version where the game shows the date, "(Ver)" in the weekday slot.

draw_version_tag :: (card: Rect) {
    S := ui_scale();
    parts := split(APP_VERSION, ".",, allocator = temp);
    big := Text_Style.{font = .HEAVY, size = 21 * S, color = Theme.cream};
    small := Text_Style.{font = .HEAVY, size = 13 * S, color = rgb(0xFFF8E6, 0.7)};
    label := Text_Style.{font = .HEAVY, size = 15 * S, color = rgb(0x9CCBFF)};
    NUMBER_H :: 26.0;
    DOT_H    :: 14.0;
    content_h := (parts.count * NUMBER_H + (parts.count - 1) * DOT_H + NUMBER_H) * S;

    w := 62 * S;
    h := content_h + 2 * (5 + 5 + 8) * S - 4 * S;
    r := Rect.{card.x + card.w + 18 * S, card.y + 18 * S, w, h};
    draw_shadow(r, 10 * S, 10 * S, rgb(0x7A3B12, 0.25), 5 * S);
    draw_shape(.CHECKER, r, .{fill = Theme.teal_a, fill_bottom = Theme.teal_b, radius = 10 * S, p1 = 7 * S});
    wood := inset(r, 5 * S);
    inner, inner_radius := draw_wood_frame(wood, 6 * S, 5 * S, grooves = false);
    draw_rect(inner, rgb(0x2C7A34), inner_radius, fill_bottom = rgb(0x12481C));

    centered :: (text: string, y: float, style: Text_Style) #expand {
        draw_text(text, inner.x + (inner.w - text_width(text, style)) / 2, y, style);
    }
    y := inner.y + 8 * S;
    for part, i: parts {
        if i > 0 { centered(".", y - 3 * S, small); y += DOT_H * S; }
        centered(part, y, big);
        y += NUMBER_H * S;
    }
    centered("(Ver)", y + 2 * S, label);
}

// --- The dialogue box at the bottom, like the game's: a speaker label and
// text that types itself out. The patcher's side speaks as "Patcher", the
// PC side as "Launcher", the split screen as "Guide".

DIALOGUE_SPEAKER :: "Launcher";   // the widest label: every box's text starts at the same place
DIALOGUE_FRAME   :: 13.0;

dialogue_styles :: () -> speaker: Text_Style, text: Text_Style {
    S := ui_scale();
    return .{font = .HEAVY, size = 15 * S, color = Theme.cream}, .{font = .BOLD, size = 15 * S, color = Theme.cream};
}

// Where the text starts and how wide it can be, for a box of this width.
dialogue_text_area :: (box_x: float, box_w: float) -> x: float, width: float {
    S := ui_scale();
    speaker, text := dialogue_styles();
    inner_x := box_x + DIALOGUE_FRAME * S;
    inner_w := box_w - 2 * DIALOGUE_FRAME * S;
    tx := inner_x + 16 * S + text_width(DIALOGUE_SPEAKER, speaker) + 12 * S + text_width("「", text);
    return tx, inner_x + inner_w - 16 * S - tx;
}

dialogue_height :: (box_w: float, dialogue: string) -> float {
    S := ui_scale();
    _, text := dialogue_styles();
    _, width := dialogue_text_area(0, box_w);
    lines := wrap_text(tprint("%」", dialogue), width, text);
    n := clamp(lines.count, 2, 3);
    return DIALOGUE_FRAME * S + 12 * S + n * text_line_height(text) * 1.12 + 20 * S + DIALOGUE_FRAME * S;
}

draw_dialogue :: (r: Rect, speaker_name: string, dialogue: string, start: float) {
    S := ui_scale();
    draw_shadow(r, 10 * S, 16 * S, rgb(0x7A3B12, 0.22), 8 * S);
    inner, inner_radius := draw_wood_frame(r, DIALOGUE_FRAME * S, 10 * S);
    draw_green_panel(inner, inner_radius);

    speaker, text_style := dialogue_styles();
    x := inner.x + 16 * S;
    y := inner.y + 12 * S;
    draw_text(speaker_name, x, y, speaker);
    tx, text_w := dialogue_text_area(r.x, r.w);
    draw_text("「", tx - text_width("「", text_style), y, text_style);

    chars_per_second :: 55.0;
    elapsed := max(0.0, ui.time - max(start, 0.3));
    reveal := ifx reduced_motion then -1 else cast(s64) (elapsed * chars_per_second);
    lines := wrap_text(tprint("%」", dialogue), text_w, text_style);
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
    whole := Rect.{0, 0, xx window_w, xx window_h};
    dx := app.divider.value * window_w;
    side := app.mode;
    if side == .SPLIT  side = ifx input.drag_x < dx then Mode.PATCH else .NATIVE;
    if app.mode == .SPLIT  whole = ifx side == .PATCH then Rect.{0, 0, dx, xx window_h} else Rect.{dx, 0, window_w - dx, xx window_h};
    r := inset(whole, 8 * S);
    draw_shape(.DASHED, r, .{fill = rgb(0xFFFFFF, 0.10 * g), border = 3 * S, border_color = rgb(0xE25A8A, 0.9 * g), radius = 18 * S, p1 = 14 * S, p2 = 2});
    showing_drop_zone := (side == .PATCH && app.mode == .PATCH && (app.screen == .SELECT || app.screen == .READY)) ||
                         (side == .NATIVE && app.mode == .NATIVE && nat.screen == .SELECT);
    translation := app.mode == .NATIVE && ends_with_nocase(input.drag_name, ".tkp");
    if translation || !showing_drop_zone {
        label := Text_Style.{font = .HEAVY, size = 22 * S, color = with_alpha(Theme.pink_text, g)};
        text := ifx side == .PATCH then "Drop to make an English copy" else tprint("Drop to play it on this %", HOST_MACHINE);
        if translation  text = "Drop to import a translation";
        draw_text_centered(text, r.x + r.w / 2, r.y + r.h / 2, label);
    }
}

// --- Petal and heart burst when done ---

spawn_burst :: (x: float) {
    if reduced_motion  return;
    array_reset(*app.burst);
    for 1..46 {
        angle := random01() * TAU;
        speed := 160 + random01() * 360;
        p: Particle;
        p.x = x;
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
        else {
            turn := cos(p.rotation * 1.7);
            draw_shape(.PETAL, .{p.x - size * 0.385, p.y - size / 2, size * 0.77, size},
                       .{fill = rgb(0xFFE4ED), fill_bottom = rgb(0xF2879F), rotation = p.rotation,
                         p1 = ifx turn < 0 then 0.35 else 0.0, p2 = max(abs(turn), 0.08)});
        }
        global_alpha = old;
        i += 1;
    }
}

// --- Screens. Each draws into `c` (x, y, width) and returns the height used. ---

// Picking the disc, for either side: the PC side also takes an English copy.
screen_select :: (c: Rect, native := false) -> float {
    S := ui_scale();
    y := c.y;
    error_title := ifx native then nat.error_title else app.error_title;
    error_text := ifx native then nat.error_text else app.error_text;
    salt := hash_id(ifx native then "native" else "patch");

    if error_title.count {
        y += error_banner(.{c.x, y, c.w, 0}, error_title, error_text) + 16 * S;
    }

    found := scan_results();
    max_rows := ifx error_title.count then 2 else 3;
    compact := found.count > 0 || error_title.count > 0;

    // The stacked drop zone, translation shortcut and three-line dialogue
    // need about 560 logical pixels before the found rows and error banner.
    rows := min(found.count, max_rows);
    inline_browse := !native && compact && window_h / S < (y - c.y) / S + 570 + rows * 56;
    zone := Rect.{c.x, y, c.w, (ifx compact then 176.0 else 196.0) * S};
    if inline_browse  zone.h = 76 * S;
    clicked, a := interact(hash_id("dropzone", salt), zone, focusable = false);
    h := max(a.hover.value, app.drop_glow.value);
    draw_shape(.DASHED, zone, .{fill = ifx native then rgb(0x2C8FD6, 0.04 + 0.06 * h) else rgb(0xFFFFFF, 0.05 + 0.08 * h), border = 2 * S,
                                border_color = ifx native then mix(rgb(0x2C8FD6, 0.5), rgb(0x2C8FD6, 1), h) else mix(rgb(0xFFF8E6, 0.55), rgb(0xFFE36E, 1), h),
                                radius = 16 * S, p1 = 12 * S, p2 = 0.6 + 1.6 * h});
    cx := zone.x + zone.w / 2;
    lift := -6 * S * h + (ifx reduced_motion then 0.0 else sin(ui.time * 2.2) * 2 * S);
    // Positions inside the zone: roomy, or compact when more is shown below.
    disc_y  := ifx compact then 40.0 else 52.0;
    disc_r  := ifx compact then 24.0 else 30.0;
    title_y := ifx compact then 72.0 else 92.0;
    sub_y   := ifx compact then 99.0 else 122.0;
    button_h := ifx compact then 34.0 else 38.0;
    bw := (ifx inline_browse then 150.0 else 190.0) * S;
    browse := Rect.{cx - bw / 2, zone.y + zone.h - (button_h + 14) * S, bw, button_h * S};
    text_w := zone.w - 40 * S;
    if inline_browse {
        browse.x = zone.x + zone.w - bw - 16 * S;
        browse.y = zone.y + (zone.h - browse.h) / 2;
        cx = (zone.x + browse.x) / 2;
        text_w -= bw;
        title_y = 11;
        sub_y = 40;
    }
    checking := ifx native then nat_checking_slowly() else checking_disc_slowly();
    spin := ifx checking then ui.time * 9 else ui.time * (0.6 + 4 * h);
    if !inline_browse  draw_disc(cx, zone.y + disc_y * S + lift, disc_r * S, spin = spin);
    title := Text_Style.{font = .HEAVY, size = 21 * S, color = ifx native then Desk.ink else Theme.cream};
    sub := Text_Style.{font = .BOLD, size = 13.5 * S, color = ifx native then Desk.ink_soft else Theme.cream_soft};
    if checking {
        draw_text_centered("Checking your disc...", cx, zone.y + title_y * S, title);
        checking_path := ifx native then nat.check_task.path else app.disc_task.path;
        draw_text_centered(ellipsize_middle(path_name(checking_path), text_w, sub), cx, zone.y + sub_y * S, sub);
    } else {
        draw_text_centered("Drop your game here", cx, zone.y + title_y * S, title);
        draw_text_centered("the .cue file, its .bin, or the folder they're in", cx, zone.y + sub_y * S, sub);
    }
    busy := app.dialog_task != null || nat.dialog_task != null || (ifx native then nat.check_task != null else app.disc_task != null);
    if (button("Choose file...", browse, ifx native then Button_Kind.GEL else .PRIMARY, ifx native then "native" else "", enabled = !checking) || clicked) && !busy {
        if native  nat_browse(); else browse_for_disc();
    }
    if !ui.focus_visible && ui.focus_id == 0  ui.focus_id = hash_id("Choose file...", hash_id(ifx native then "native" else ""));
    y = zone.y + zone.h + 18 * S;

    // Found on this PC.
    draw_text("FOUND ON THIS PC", c.x + 2 * S, y, Text_Style.{font = .HEAVY, size = 12 * S, color = ifx native then Desk.aqua_dark else rgb(0xFFF8E6, 0.6), tracking = 1.2 * S});
    y += 24 * S;
    if !found.count {
        msg := ifx scan_finished() then "Nothing found in Downloads, Desktop or Documents. Use the button above." else "Looking for your game";
        draw_text(msg, c.x + 2 * S, y, sub);
        if !scan_finished() && !reduced_motion {
            w := text_width(msg, sub);
            for d: 0..2 {
                bounce := max(0.0, sin(ui.time * 6 - d * 0.7)) * 4 * S;
                draw_circle(c.x + w + 10 * S + d * 9 * S, y + 11 * S - bounce, 2.4 * S, sub.color);
            }
        }
        y += 24 * S;
    }
    // The usable copies first (the PC side can use an English copy too).
    usable :: (f: Found_Disc) -> bool #expand {
        return f.check.status == .OK || (native && f.check.status == .ALREADY_ENGLISH);
    }
    sorted: [..] Found_Disc;
    sorted.allocator = temp;
    for found  if usable(it)   array_add(*sorted, it);
    for found  if !usable(it)  array_add(*sorted, it);
    for f, i: sorted {
        if i >= max_rows  break;
        row := Rect.{c.x, y, c.w, 50 * S};
        if found_row(f, row, native) {
            if native  nat_pick_path(f.check.disc.cue_path); else pick_path(f.check.disc.cue_path);
        }
        y += 56 * S;
    }
    return y - c.y - 8 * S;
}

found_row :: (f: Found_Disc, r: Rect, native: bool) -> bool {
    S := ui_scale();
    clicked, a := interact(hash_id(f.check.disc.cue_path, hash_id(ifx native then "native" else "patch")), r);
    h := max(a.hover.value, a.focus.value);
    rr := r;
    rr.x += 4 * S * h;
    if native {
        draw_rect(rr, rgb(0xFFFFFF, 0.85), 4 * S, border = 1 * S, border_color = rgb(0x2C8FD6, 0.3 + 0.6 * h));
        if h > 0.01  draw_rect(inset(rr, 1 * S), rgb(0x2C8FD6, 0.08 * h), 3 * S);
    } else draw_rect(rr, rgb(0xFFFFFF, 0.06 + 0.09 * h), 12 * S, border = 1 * S, border_color = rgb(0xFFF8E6, 0.18 + 0.4 * h));
    draw_disc(rr.x + 28 * S, rr.y + rr.h / 2, 15 * S, spin = ui.time * h * 3);
    name := Text_Style.{font = .BOLD, size = 14.5 * S, color = ifx native then Desk.ink else Theme.cream};
    path := Text_Style.{font = .REGULAR, size = 12 * S, color = ifx native then Desk.ink_soft else Theme.cream_soft};
    badge_text: string;
    badge_color: Color;
    if f.check.status == {
      case .OK;              badge_text = "Ready"; badge_color = rgb(0xFFE36E);
      case .ALREADY_ENGLISH;
        badge_text = "Already English";
        badge_color = ifx native then rgb(0x9CF0A8) else rgb(0xBFD8C4);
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

// A compact disc (the shader's shade_disc): a silver mirror with pink and
// blue diffraction fans that stay put as it spins (only the hub's marks
// turn), shifting a little as it gently tilts.
draw_disc :: (cx: float, cy: float, radius: float, spin: float = 0) {
    S := ui_scale();
    draw_shadow(.{cx - radius, cy - radius, 2 * radius, 2 * radius}, radius, 6 * S, rgb(0x0A2A12, 0.35), 3 * S);
    tilt := 0.35 * sin(ui.time * 0.7) + 0.08 * sin(spin * 0.5);
    draw_shape(.DISC, .{cx - radius, cy - radius, 2 * radius, 2 * radius}, .{fill = rgb(0xFFFFFF), p1 = spin, p2 = tilt});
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
    draw_text(ellipsize_middle(tprint("Save location   ·   Translation: %", translation_title(translations.active)), c.w, label), c.x, y, label);
    y += 24 * S;
    pill := Rect.{c.x, y, c.w - 112 * S, 40 * S};
    draw_rect(pill, Theme.green_deep, 10 * S, border = 1 * S, border_color = rgb(0xFFFFFF, 0.12));
    draw_folder_icon(pill.x + 14 * S, pill.y + 11 * S, 22 * S);
    path_style := Text_Style.{font = .BOLD, size = 13.5 * S, color = Theme.cream};
    draw_text(ellipsize_middle(app.output, pill.w - 56 * S, path_style), pill.x + 46 * S, pill.y + 10 * S, path_style);
    out_change := Rect.{pill.x + pill.w + 12 * S, y + 4 * S, 100 * S, 32 * S};
    if button("Change...", out_change, .SMALL, "output") && !app.dialog_task
        app.dialog_task = start_dialog_task(.OUTPUT, "Choose where to put the English copy", path_parent(app.output), pick_folder = true);
    y += 52 * S;

    // While the folder is being re-checked the button waits; it only looks
    // disabled if that takes long enough to notice.
    checking_output := app.output_task != null;
    can_patch := app.output_problem.count == 0 && !checking_output;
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
    looks_enabled := can_patch || (checking_output && task_age(app.output_task) < SLOW_TASK_SECONDS && app.output_problem.count == 0);
    if button("Make the English copy ♥", go_button, .PRIMARY, enabled = looks_enabled) && can_patch  start_patch();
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

    // A heart rides the tip of the bar, beating.
    y += progress_bar(.{c.x, y, c.w, 26 * S}, progress);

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
