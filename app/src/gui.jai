// TokimekiPatcher.exe: the native patcher app and the launcher of the
// native PC version (Windows, Direct3D 11).
//
//   TokimekiPatcher.exe [game.cue | folder]
//   TokimekiPatcher.exe --install [--desktop-shortcut] [--quiet]
//   TokimekiPatcher.exe --uninstall [--quiet]
//                       install this copy on the PC, or remove the installed
//                       one (Control Panel ▸ Add/Remove Programs does the
//                       same; platform/install_windows.jai)
//   TokimekiPatcher.exe --update [--check-only]
//                       check for a newer version and install it, without
//                       the window (Control Panel ▸ Updates; update/update.jai)
//   TokimekiPatcher.exe --play <game.cue> [--bundle built-in|FILE] [--bundle-sha256 HASH] [--settings FILE] [--hidden] [--mute] [--screenshots DIR] [--crt off|trinitron|tv|pvm|pal|portable|rf|aged|1084s|author] [--crt-tweaks TV.KEY=VALUE,...] [--out DIR] [--saves DIR] [--load-slot N]
//                       the native game in its own window (the launcher
//                       starts this once game.dll is built; native/)
//   TokimekiPatcher.exe --screenshot out.png [--screen split|select|ready|patching|done|failed|
//                       native-select|native-build|native-update|native-building|native-play|native-playing|native-failed|native-game|native-album|native-translations|native-closed|morph-open|morph-close|morph-patch|morph-patch-close|fade-ready|leave-desk]
//                       [--size 900x680] [--dpi 144] [--time 1.5] [--disc game.cue] [--hover left|right|crt[:NAME]|tv:NAME]
//
// The screenshot mode renders one frame offscreen and saves it, for checking
// the design without clicking through the app.

#import "Basic";
#import "String";
#import "File";
#import "Math";
#import "Thread";
#import "Atomics";
#import "Hash_Table";
#import "Sort";
#import "Process";
#import "System";
#import "File_Utilities";
#if OS != .LINUX  #import "Clipboard";   // (Linux: window_linux.jai; the module would link libX11 and libGL)
#if OS == .WINDOWS {
    #import "Windows";
    #import "Windows_Utf8";
    #import "d3d11"()(INCLUDE_DEBUG_BINDINGS = false);
    #import "dxgi";
    #load "platform/files_windows.jai";
    #load "platform/window_windows.jai";
    #load "platform/install_windows.jai";
    #load "render/d3d11.jai";
    GRAPHICS_FAILED :: "Couldn't start Direct3D 11. Please make sure your graphics drivers are installed.";
} else #if OS == .LINUX {
    #import "POSIX";
    #load "platform/files_posix.jai";
    #load "platform/window_linux.jai";
    #load "platform/linux/x11_window.jai";
    #load "platform/linux/wayland_window.jai";
    #load "platform/linux/portal.jai";
    #load "platform/install_linux.jai";
    #load "render/vulkan.jai";
    GRAPHICS_FAILED :: "Couldn't start Vulkan. Please make sure your graphics drivers are installed (Mesa's Vulkan drivers, or NVIDIA's).";
} else #if OS == .MACOS {
    #import "POSIX";
    #load "platform/objc.jai";
    #load "platform/files_posix.jai";
    #load "platform/window_macos.jai";
    #load "platform/install_macos.jai";
    #load "render/metal.jai";
    GRAPHICS_FAILED :: "Couldn't start Metal: this Mac can't draw the app.";
}

#load "version.jai";
#load "update/update.jai";
#load "patch/patch.jai";
#load "render/draw.jai";
#load "render/text.jai";
#load "render/png.jai";
#load "ui/anim.jai";
#load "ui/theme.jai";
#load "ui/widgets.jai";
#load "ui/scan.jai";
#load "ui/tasks.jai";
#load "ui/desk/look.jai";
#load "ui/desk/text_edit.jai";
#load "ui/desk/fs.jai";
#load "ui/desk/classes.jai";
#load "ui/desk/wm.jai";
#load "ui/desk/companion.jai";
#load "ui/desk/actions.jai";
#load "ui/desk/icons.jai";
#load "ui/desk/taskbar.jai";
#load "ui/desk/menu.jai";
#load "ui/desk/launcher.jai";
#load "ui/desk/apps/letter.jai";
#load "ui/desk/apps/photo.jai";
#load "ui/desk/apps/notepad.jai";
#load "ui/desk/apps/properties.jai";
#load "ui/desk/apps/trash.jai";
#load "ui/desk/apps/display.jai";
#load "ui/desk/apps/message.jai";
#load "ui/desk/apps/music.jai";
#load "ui/desk/apps/music_vis.jai";
#load "ui/desk/apps/explorer.jai";
#load "ui/desk/apps/file_dialog.jai";
#load "ui/desk/apps/find_text.jai";
#load "ui/desk/apps/control.jai";
#load "ui/desk/apps/translations.jai";
#load "ui/desk/game_menu.jai";   // the game's Esc window (play mode)
#load "ui/desk/apps/crt_preview.jai";
#load "ui/desk/apps/help.jai";
#load "ui/desk/apps/run.jai";
#load "ui/desk/apps/calc.jai";
#load "ui/desk/apps/mines.jai";
#load "ui/desk/apps/saves.jai";
#load "ui/desk/apps/pictures.jai";
#load "ui/desk/apps/install.jai";
#load "ui/desk/apps/updates.jai";
#load "ui/desk/apps/about.jai";
#load "saves/tokisave.jai";
#load "ui/desk/sounds.jai";
#load "ui/desk/system.jai";
#load "music/library.jai";
#load "music/titles.jai";
#load "music/extract.jai";
#load "music/player.jai";
#load "music/seq.jai";
#load "pictures/decode.jai";
#load "pictures/library.jai";
#load "pictures/extract.jai";
#load "pictures/viewer.jai";
#load "ui/native_side.jai";
#load "ui/app.jai";
#load "../../native/src/port.jai";   // the native PC version: recompiler, runtime, renderer

#scope_file
test_device_lost_at: float64;
cancel_at: float64;   // --screen run: cancel the patch after this many seconds
last_frame_time: float64;
in_frame: bool;
startup_time: float64;
first_frame_ms: float64 = -1;

frame :: () {
    if in_frame || window_minimized || window_w <= 0 || window_h <= 0  return;
    in_frame = true;
    defer in_frame = false;
    now := seconds_since_init();
    dt := cast(float) clamp(now - last_frame_time, 0, 1.0 / 20.0);
    last_frame_time = now;
    array_reset_keeping_memory(*draw_list);
    app_frame(dt);
    renderer_frame(draw_list, Theme.backdrop_top, ui.time, vsync = !window_resizing());
    input_end_frame();
    reset_temporary_storage();
    window_apply_requests();   // a minimize asked for during the frame
    if first_frame_ms < 0  first_frame_ms = (seconds_since_init() - startup_time) * 1000;
}

#scope_export
main :: () {
    startup_time = seconds_since_init();
    args := os_command_line_arguments();
    if args.count >= 3 && args[1] == "--play"  exit(play_mode(args));
    if args.count >= 2 && args[1] == "--uninstall"  exit(uninstall_mode(args));   // Windows' list of apps
    if args.count >= 2 && args[1] == "--install"  exit(install_mode(args));
    if args.count >= 2 && args[1] == "--update"   exit(update_mode(args));
    if args.count >= 2 && args[1] == "--music"  exit(music_dev_mode(args));
    if args.count >= 2 && args[1] == "--pictures"  exit(pictures_dev_mode(args));
    screenshot, screen_name, size_text, disc_arg, open_path, output_arg: string;
    dpi_override: u32;
    shot_time: float = 1.2;
    timing := false;
    updated := false;   // started by the copy that updated it (update_exit)
    i := 1;
    while i < args.count {
        a := args[i];
        next :: () -> string #expand { i += 1; return ifx i < args.count then args[i] else ""; }
        if      a == "--screenshot" screenshot = next();
        else if a == "--screen"     screen_name = next();
        else if a == "--size"       size_text = next();
        else if a == "--disc"       disc_arg = next();
        else if a == "--output"     output_arg = next();
        else if a == "--dpi"        dpi_override = cast(u32) string_to_int(next());
        else if a == "--time"       shot_time = cast(float) string_to_float(next());
        else if a == "--timing"     timing = true;
        else if a == "--cancel-at"  cancel_at = string_to_float(next());
        else if a == "--hover"      hover_side = next();
        else if a == "--update-state"  update_shot = next();
        else if a == "--install-offer" offer_shot = next();
        else if a == "--test-device-lost"  test_device_lost_at = seconds_since_init() + 1.5;
        else if a == "--updated"    updated = true;
        else if !open_path.count    open_path = a;
        i += 1;
    }

    phase_mark :: (name: string) #expand {
        if timing  print("  % at % ms\n", name,formatFloat((seconds_since_init() - startup_time) * 1000, trailing_width = 1));
    }
    phase_mark("start");
    #if OS == .LINUX  window_headless = screenshot.count > 0;   // no display server needed
    if !screenshot.count  renderer_start_device_creation();   // in parallel with everything below
    if !window_create("Tokimeki Memorial English Patch", 960, 720) {
        fatal("Couldn't create the window.");
        return;
    }
    phase_mark("window");
    if !screenshot.count {
        // Show the window at once in the backdrop color; the graphics driver
        // loads on a worker thread meanwhile, and the content fades in.
        window_show();
        app_init(open_path);
        update_startup(updated);   // (not for --screenshot: no network, no files touched)
        install_offer_start();     // a newer download than the installed copy: offer to update it
        phase_mark("app init (while the driver loads)");
        while true {
            done, ok := renderer_device_ready();
            if done { if !ok { fatal(GRAPHICS_FAILED); return; } break; }
            window_pump(wait = false);
            // Closing while the driver loads: quit now (the loader thread
            // ends with the process).
            if input.closing || input.close_requested { window_destroy(); exit(0); }
            sleep_milliseconds(1);
        }
        phase_mark("graphics device");
    }
    if !renderer_init(window_handle) {
        fatal(GRAPHICS_FAILED);
        return;
    }
    phase_mark("swap chain");
    if !text_init() { fatal("The app's font data is damaged."); return; }
    phase_mark("font atlas");

    if screenshot.count {
        take_screenshot(screenshot, screen_name, size_text, dpi_override, shot_time, disc_arg, output_arg);
        return;
    }

    window_frame_callback = frame;
    last_frame_time = seconds_since_init();
    frame();
    if timing  print("first frame after % ms\n", formatFloat(first_frame_ms, trailing_width = 1));

    frames := 0;
    build_seconds: float64 = 0;
    wall := seconds_since_init();
    while !input.closing {
        if window_minimized && app_working_in_background()  window_pump(wait = true, 250);   // the game or a build: check on it
        else if window_minimized || !app_wants_animation()  window_pump(wait = true);   // asleep until input: 0% CPU
        else if renderer_occluded() window_pump(wait = true, 250);    // completely covered: check 4 times a second
        else if app_is_calm()      window_pump(wait = true, 25);      // ambient drift: ~40 fps
        else                       window_pump(wait = false);         // anything moving: every vblank
        if input.close_requested {
            // The close button, Alt+F4, the taskbar's Close: unsaved notes are asked about first.
            input.close_requested = false;
            if app_request_close()  input.closing = true;
        }
        if input.closing  break;
        if window_minimized {
            // Not drawn, but finished work is still collected: the game
            // ending restores the window (poll_play).
            native_poll();
            translation_poll();
            reset_temporary_storage();
            continue;
        }
        if test_device_lost_at > 0 && seconds_since_init() > test_device_lost_at {
            test_device_lost_at = 0;
            renderer_simulate_device_lost();
        }
        if renderer_device_lost() {
            // Rebuild the renderer; if the GPU isn't back yet, try again shortly.
            if !renderer_recover(window_handle) { window_pump(wait = true, 500); continue; }
            renderer_resize(window_w, window_h);
            if timing  print("graphics device rebuilt\n");
        }
        if !window_resizing()  renderer_wait_for_frame();
        t0 := seconds_since_init();
        frame();
        build_seconds += seconds_since_init() - t0;
        frames += 1;
        if timing && frames % 120 == 0 {
            now := seconds_since_init();
            print("% fps, frame() takes % ms, % instances\n", formatFloat(120 / (now - wall), trailing_width = 1),
                  formatFloat(build_seconds / 120 * 1000, trailing_width = 2), draw_list.count);
            build_seconds = 0;
            wall = now;
        }
    }
    app_shutdown();
    window_destroy();
    if install_panel.start_installed_on_exit  install_open_installed();   // after settings and notes are written
    update_exit();   // Restart Now: the new version
}

// `TokimekiPatcher.exe --install [--desktop-shortcut] [--quiet]`: installs
// this copy as Control Panel ▸ Add/Remove Programs does, without the window.
install_mode :: (args: [] string) -> s32 {
    quiet := array_find(args, "--quiet");
    ok, error := install_launcher(desktop_shortcut = array_find(args, "--desktop-shortcut"));
    if !ok {
        if quiet  print("%\n", error);
        else      os_message_box(INSTALL_NAME, error, .ERROR);
        return 1;
    }
    #if OS == .WINDOWS     where := "it's in the Start menu";
    else #if OS == .LINUX  where := "it's in your applications menu";
    else                   where := "it's in Applications";
    if !quiet  os_message_box(INSTALL_NAME, tprint("% is installed: %.", INSTALL_NAME, where), .INFO);
    return 0;
}

// `TokimekiPatcher.exe --uninstall [--quiet]`: what Windows' list of apps
// runs (the registered UninstallString). Asks first unless --quiet.
uninstall_mode :: (args: [] string) -> s32 {
    quiet := array_find(args, "--quiet");
    if !quiet {
        text := tprint("Remove % from this %?\n\nYour saves, settings, notes and the PC build are kept.", INSTALL_NAME, HOST_MACHINE);
        if !os_message_box(INSTALL_NAME, text, .QUESTION)  return 0;
    }
    ok, error := uninstall_launcher();
    if !ok {
        if quiet  print("%\n", error);
        else      os_message_box(INSTALL_NAME, error, .ERROR);
        return 1;
    }
    if !quiet  os_message_box(INSTALL_NAME, tprint("% was removed from this %.", INSTALL_NAME, HOST_MACHINE), .INFO);
    return 0;
}

// The game itself, started by the launcher (start_play): no launcher window.
play_mode :: (args: [] string) -> s32 {
    disc := args[2];
    source, fingerprint: string;
    out := default_build_dir();
    saves := default_saves_dir();
    load_slot: s32;
    i := 3;
    while i < args.count {
        a := args[i];
        // Tests: never shown, silent (tools/emu's harness; tkn play's flags).
        if a == "--hidden" { runtime.screen.hidden = true; i += 1; continue; }
        if a == "--mute"   { audio_out.muted = true; i += 1; continue; }
        if a == "--load-slot" {
            if i + 1 >= args.count  return 2;
            slot, ok, rest := string_to_int(args[i + 1]);
            if !ok || rest.count || slot < 1 || slot > STATE_SLOTS  return 2;
            load_slot = cast(s32) slot;
            i += 2;
            continue;
        }
        if i + 1 >= args.count  break;
        if a == "--crt" {
            preset, found := crt_preset_from_name(args[i + 1]);
            if found  crt_preset = preset;
        } else if a == "--crt-tweaks"  crt_apply_tweaks(crt_looks, args[i + 1]);   // Control Panel ▸ Game ▸ CRT settings
        else if a == "--settings" {   // settings.ini: the TV, the window, the controls; changes in the game go back
            game_settings_path = copy_string(args[i + 1]);
            game_settings_load(game_settings_path, *game_settings);
        }
        else if a == "--screenshots" {   // F10 saves here (the harness; with the Esc window open, the whole window)
            runtime.screenshot_dir = copy_string(args[i + 1]);
            make_directory_if_it_does_not_exist(runtime.screenshot_dir, recursive = true);
        }
        else if a == "--bundle"  source = args[i + 1];
        else if a == "--bundle-sha256"  fingerprint = args[i + 1];
        else if a == "--out"   out = copy_string(args[i + 1]);
        else if a == "--saves"   saves = copy_string(args[i + 1]);
        // Tests, as tkn play: scripted presses, no pacing before a frame.
        else if a == "--press" {
            ok: bool;
            runtime.presses, ok = parse_presses(args[i + 1]);
            if !ok  return 2;
        }
        else if a == "--fast-until"  runtime.screen.fast_until = cast(u32) string_to_int(args[i + 1]);
        i += 2;
    }
    game_menu_install();   // Esc: Game Properties over the game, in the desk's look
    return play_built_game(disc, out, saves, source, fingerprint, load_slot);
}

fatal :: (message: string) {
    os_message_box("Tokimeki Memorial English Patch", message, .ERROR);
}

#scope_file
hover_side: string;   // --hover left|right: the mouse over a side of the split screen
offer_shot: string;   // --install-offer ask|working|done|failed: the card offering to update the installed copy
update_shot: string;  // --update-state available|problem|downloading|ready|failed|current: the updater as if so

take_screenshot :: (path: string, screen_name: string, size_text: string, dpi: u32, time: float, disc_arg: string, output_arg: string) {
    w: s64 = 960;
    h: s64 = 720;
    if size_text.count {
        parts := split(size_text, "x");
        if parts.count == 2 { w = string_to_int(parts[0]); h = string_to_int(parts[1]); }
    }
    if dpi  window_dpi = dpi;
    S := ui_scale();
    window_w = cast(s64) (w * S);
    window_h = cast(s64) (h * S);
    input.focused = true;
    input.mouse_x = -1000;
    input.mouse_y = -1000;

    app_init(ifx begins_with(screen_name, "native") then "" else disc_arg);
    app.settings_path = "";   // pictures only: never touch the real settings
    if update_shot.count  update_fake_state(update_shot);
    if offer_shot.count   install_offer_fake(offer_shot);
    // Let the scan finish so the found list is deterministic.
    while !scan_finished()  sleep_milliseconds(5);
    app_wait_for_tasks();
    if hover_side == "left"   { input.mouse_x = window_w * 0.25; input.mouse_y = window_h * 0.4; }
    if hover_side == "right"  { input.mouse_x = window_w * 0.75; input.mouse_y = window_h * 0.4; }
    if screen_name.count && screen_name != "split" && screen_name != "petals" && !begins_with(screen_name, "morph")
        set_mode(ifx begins_with(screen_name, "native") then Mode.NATIVE else .PATCH, snap = true);

    native_fake :: (state: Game_Build_State) #expand {
        if !nat.has_check {
            if disc_arg.count { nat_pick_path(disc_arg); native_wait_for_tasks(); }
            if !nat.has_check {
                nat.check.disc.cue_path = "D:\\Games\\Tokimeki Memorial - Forever with You (Japan) (PlayStation the Best)\\Tokimeki Memorial - Forever with You (Japan) (PlayStation the Best).cue";
                nat.disc_path = nat.check.disc.cue_path;
                nat.has_check = true;
            }
        }
        nat.state = state;
    }

    if screen_name == {
      case "native-build";
        native_fake(.MISSING);
        nat.tools_download = 52 * 1048576;
        native_go(.BUILD);
      case "native-update";
        native_fake(.OUT_OF_DATE);
        native_go(.BUILD);
      case "native-building";
        native_fake(.MISSING);
        j := New(Build_Job);
        j.started = seconds_since_init() - 23;
        j.progress.stage = .COMPILING;
        j.progress.done = 11;
        j.progress.total = 29;
        nat.build = j;
        native_go(.BUILDING);
        nat_say(tprint("Building! Your % is turning the game's own code into a % program. This only happens once.", HOST_MACHINE, HOST_SYSTEM));
      case "native-play";
        native_fake(.CURRENT);
        native_go(.PLAY);
        nat_say("All set! Press Play whenever you're ready ♥");
        // --hover crt[:NAME]: the TV drop-down open (on that TV); tv:NAME closed.
        screenshot_crt(hover_side);
        if begins_with(hover_side, "crt")  dropdown_open_for_shot = hash_id("crt", hash_id("native"));
      case "morph-open"; #through;
      case "morph-patch"; #through;
      case "morph-patch-close"; #through;
      case "morph-close";
        // The launcher's morph, --hover SECONDS after the split screen opens
        // the PC side (morph-open) or the PC side goes back (morph-close);
        // morph-patch and morph-patch-close: the same for the patcher's side.
        native_fake(.CURRENT);
        native_go(.PLAY);
        if screen_name == "morph-close"  set_mode(.NATIVE, snap = true);
        if screen_name == "morph-patch-close"  set_mode(.PATCH, snap = true);
      case "native-closed";
        // The launcher closed (its chat with it) once the desktop is up;
        // --hover reopen: then opened again from ときめき.exe.
        native_fake(.CURRENT);
        native_go(.PLAY);
      case "native-game";
        // Control Panel > Game; --hover crt[:NAME] opens its TV drop-down;
        // tab:NAME[:adjust] the CRT settings tab on that TV (adjust: some
        // of it changed and the list scrolled to the mask).
        native_fake(.CURRENT);
        native_go(.PLAY);
        screenshot_crt(hover_side);
        tab_parts: [] string;
        if begins_with(hover_side, "tab:") {
            tab_parts = split(hover_side, ":",, temp);
            preset, found := crt_preset_from_name(tab_parts[1]);
            if found  nat.crt = cast(s32) preset;
        }
        // programs: Add/Remove Programs instead; start: the Start menu open too.
        open_panel(ifx begins_with(hover_side, "programs") then Panel.PROGRAMS else .GAME);
        w := desk_find_kind(.PANEL);
        if w && begins_with(hover_side, "crt")  dropdown_open_for_shot = hash_id("crt", hash_id(tprint("panel%", w.id)));
        if w && tab_parts.count {
            w.tab = 1;
            // The Live Preview with it: tab:NAME:window|full|test picks its size or picture,
            // apart|far pulls it away from its owner (the link stretched, or none); part
            // pulls it past its reach 1.5 s in (--time 1.6: parting); far and
            // move (docked) also move its owner 1.5 s in (it stays, or follows).
            for COMPANIONS  if it.kind == .CRT_PREVIEW {
                w.companions_offered |= cast(u32) (1 << it_index);
                c := desk_open_companion(w, it_index);
                if c && tab_parts.count > 2 {
                    if tab_parts[2] == "window"  c.preview.size = 1;
                    if tab_parts[2] == "full"    c.preview.size = 2;
                    if tab_parts[2] == "test"    c.preview.source = 1;
                    if tab_parts[2] == "apart"   { c.offset = .{34, 50}; c.linked = true; }   // pulled away: the link stretched
                    if tab_parts[2] == "far"     c.offset = .{200, 40};   // past its reach: no link
                }
            }
            if tab_parts.count > 2 && tab_parts[2] == "adjust" {
                look := *game_panel.looks[nat.crt];
                for CRT_KNOBS {
                    if it.key == "curved"         crt_knob_set(look, it, 0);
                    if it.key == "mask_strength"  crt_knob_set(look, it, 0.8);
                    if it.key == "coarse_mask"    crt_knob_set(look, it, 0);
                }
                game_panel.scroll = 17 * 30 * ui_scale();
            }
            // tab:NAME:signal: the Connection drop-down open.
            if tab_parts.count > 2 && tab_parts[2] == "signal"
                dropdown_open_for_shot = hash_id("signal", hash_id(tprint("panel%", w.id)));
        }
        // page:window, page:play, page:controls[:capture|:hotkeys|:pads|:mouse]: the Window, Play or
        // Controls tab (capture: Circle's first box waiting for a key, with
        // some keys and buttons changed; pads/mouse: scrolled there).
        if w && begins_with(hover_side, "page:") {
            parts := split(hover_side, ":",, temp);
            w.tab = ifx parts[1] == "window" then cast(s32) 2 else ifx parts[1] == "play" then cast(s32) 4 else 3;
            if parts.count > 2 {
                gs := *game_panel.settings;
                if parts[2] == "capture" {
                    gs.keys[5][1] = 0x5A;   // Z for Cross too
                    gs.pad[4] = 5; gs.pad[5] = 4;
                    game_panel.capture = 8;
                }
                if parts[2] == "hotkeys" game_panel.controls_scroll = 15 * 30 * ui_scale();
                if parts[2] == "pads"   game_panel.controls_scroll = 21 * 30 * ui_scale();
                if parts[2] == "mouse"  game_panel.controls_scroll = 40 * 30 * ui_scale();
            }
        }
      case "native-playing";
        native_fake(.CURRENT);
        nat.play = New(Play_Task);
        nat.play.started = seconds_since_init() - 200;
        native_go(.PLAYING);
        nat_say("Have fun at Kirameki High! I'll be right here when you get back.");
      case "native-music";
        // The Music Player on the desktop, as if playing (no sound): the
        // library in --output, or the user's own (only read).
        native_fake(.CURRENT);
        native_go(.PLAY);
        music_dir_override = copy_string(ifx output_arg.count then output_arg else path_combine(path_combine(app_folder(.LOCAL), "TokimekiPatcher"), "Music"));
        music_library_load(*music.lib);
        for music.lib.tracks  if it.kind == .XA { music.current = it_index; music.selected = it_index; music.position = it.seconds * 0.4; break; }
        // --hover paused | visuals[:STYLE] | mini[:visuals[:STYLE]]: the
        // visualizations from the piece's own sound there (rendered, not heard).
        for part, i: split(hover_side, ":",, allocator = temp) {
            if part == "paused"  music.paused = true;
            if part == "visuals" music.visuals = true;
            if part == "mini"    music.mini = true;
            if part == "name"    music.vis.changed_at = ui.time;   // the style's name and arrows
            v, ok := string_to_int(part);
            if ok && i > 0  music.vis_style = cast(s32) clamp(v, 0, VIS_STYLES.count - 1);
        }
        if music.current >= 0 && (music.visuals || music.mini)  music_prime_wave(music.current, music.position);
        desk_open_window(.MUSIC);
      case "native-translations";
        native_fake(.CURRENT);
        native_go(.PLAY);
        if output_arg.count  translation_offer(output_arg);
        else open_panel(.TRANSLATIONS);
        while translations.job { translation_poll(); sleep_milliseconds(2); }
      case "native-updates";
        // Control Panel > Updates (with --update-state).
        native_fake(.CURRENT);
        native_go(.PLAY);
        open_panel(.UPDATES);
      case "native-about";
        // Start > About.
        native_fake(.CURRENT);
        native_go(.PLAY);
        open_about();
      case "native-sounds";
        // Control Panel > Sounds.
        native_fake(.CURRENT);
        native_go(.PLAY);
        open_panel(.SOUNDS);
      case "native-display";
        native_fake(.CURRENT);
        native_go(.PLAY);
        display := desk_open_window(.DISPLAY);
        if display && hover_side == "saver"  display.tab = 1;
      case "native-explorer";
        native_fake(.CURRENT);
        native_go(.PLAY);
        open_explorer(.COMPUTER);
      case "native-album";
        if disc_arg.count { nat_pick_path(disc_arg); native_wait_for_tasks(); }
        if output_arg.count  nat.saves_dir = output_arg;
        if nat.has_check  native_go(ifx nat.state == .CURRENT then Native_Screen.PLAY else .BUILD);
        desk_do(.ALBUM);
      case "native-saves";
        // The Save Viewer on a card file (--output; else the user's card 1,
        // only read). --hover picks the page: profile, stats, girls, raw,
        // system (the system file's Albums).
        native_fake(.CURRENT);
        native_go(.PLAY);
        open_save_viewer(output_arg);
        w := desk_find_kind(.SAVES_VIEWER);
        if w && w.saves && w.saves.has_info {
            st := w.saves;
            if hover_side == "system" {
                for st.info.saves  if it.tokimeki && it.album == 0  st.selected = it_index;
            } else {
                tabs :: string.["profile", "stats", "girls", "raw"];
                for tabs  if hover_side == it  w.tab = cast(s32) it_index;
                st.tab_of = 0;
            }
        }
      case "native-pictures";
        // The Image Viewer on a picture library (--output; else the user's,
        // only read). --hover: "view" shows the first picture, "smooth" too
        // with View > Smooth, "empty" the window with no library.
        native_fake(.CURRENT);
        native_go(.PLAY);
        if hover_side != "empty"  pictures_dir_override = copy_string(ifx output_arg.count then output_arg else path_combine(path_combine(app_folder(.LOCAL), "TokimekiPatcher"), "Pictures"));
        else                     pictures_dir_override = copy_string("Z:\\no-pictures-here");
        w := open_image_viewer();
        if pictures.lib.ok {
            // "portraits": that category's thumbnails ("portrait": its first picture).
            if hover_side == "portraits" || hover_side == "portrait"  for pictures.lib.categories  if it == "Portraits"  w.pics.category = it_index;
            if hover_side == "portrait"  pictures_show(w.pics, pictures_in_category(w.pics)[0]);
            thumbs_want(*pictures.thumbs);
            while pictures.thumbs.task && pictures.thumbs.task.done < pictures.thumbs.task.results.count  sleep_milliseconds(5);
            thumbs_poll(*pictures.thumbs);
            if hover_side == "view" || hover_side == "smooth" || hover_side == "view:menu" {
                pictures_show(w.pics, 0);
                w.pics.smooth = hover_side == "smooth";
            }
        }
        // "disc": a still read straight off --disc, as the CD-ROM's window opens one.
        if hover_side == "disc" && disc_arg.count  open_image_viewer_on("CDROM/BS/D_01_46.BS", disc_arg);
      case "native-failed";
        native_fake(.MISSING);
        native_failed("The build didn't finish", "game_012.c:4471:9: error: unknown type name 'u33'\n1 error generated.");
        nat_say("Oh no, the build stopped. Your disc is fine; you can simply try again.");
      case "leave-desk";
        // The PC side's desktop with windows open, --hover SECONDS after
        // the patcher's side is clicked: the windows fade out.
        native_fake(.CURRENT);
        native_go(.PLAY);
        set_mode(.NATIVE, snap = true);
        open_panel(.GAME);
        desk_open_window(.MUSIC);
      case "fade-ready";
        // The patcher's screen change, --hover SECONDS after Choose -> Ready.
        if !app.has_check  set_fake_disc();
      case "ready";
        if !app.has_check  set_fake_disc();
        go(.READY);
      case "patching";
        if !app.has_check  set_fake_disc();
        app.job.bundle = *app.bundle;
        app.job.stage = .COPYING;
        app.job.copy_count = 1;
        app.job.total_bytes = 747 * 1024 * 1024;
        app.job.copies[0].copied = 402 * 1024 * 1024;
        go(.PATCHING);
        say("Hang on! I'm writing the English text into your copy: over 31,000 lines of dialogue, plus the menus and pictures.");
      case "done";
        if !app.has_check  set_fake_disc();
        app.result_seconds = 0.42;
        go(.DONE);
        say("All done! Open the .cue file in the new folder with your emulator. Have fun at Kirameki High ♥");
      case "failed";
        if !app.has_check  set_fake_disc();
        app.result_error = "Copying Tokimeki Memorial (Track 1).bin failed: There is not enough space on the disk";
        go(.FAILED);
      case "error";
        pick_path("C:\\Games\\game.chd");
        app_wait_for_tasks();
      case "run";
        // A real patch through the app's own code path (--disc and --output).
        if !app.has_check { print("no usable disc\n"); return; }
        set_output(output_arg);
        app_wait_for_tasks();
        app.replace_ok = true;
        start_patch();
        started := seconds_since_init();
        while app.job_running {
            if cancel_at > 0 && seconds_since_init() - started > cancel_at  app.job.cancel = 1;
            array_reset_keeping_memory(*draw_list);
            app_frame(1.0 / 60.0);
            input_end_frame();
            reset_temporary_storage();
            sleep_milliseconds(16);
        }
        print("patch finished: % in % s %\n", app.job.stage, formatFloat(app.result_seconds, trailing_width = 2), app.result_error);
    }

    // Simulate frames up to `time` so springs and the typewriter settle.
    dt := 1.0 / 60.0;
    t: float = 0;
    pulled := false;
    while t < time {
        array_reset_keeping_memory(*draw_list);
        app_frame(dt);
        input_end_frame();
        reset_temporary_storage();
        t += dt;
        if ends_with(hover_side, ":part") && !pulled && t >= 1.5 {
            pulled = true;
            pv := desk_find_kind(.CRT_PREVIEW);
            if pv { pv.offset = .{60, 50}; pv.last = .{}; pv.rect = .{}; }   // the Live Preview pulled past its link's reach (not where it was: it would settle back)
        }
        if (ends_with(hover_side, ":far") || ends_with(hover_side, ":move")) && !pulled && t >= 1.5 {
            pulled = true;
            o := desk_find_kind(.PANEL);
            if o  o.offset.x -= 120;   // its owner moved: far away it stays put, linked it follows
        }
    }
    if begins_with(screen_name, "morph") || screen_name == "fade-ready" || screen_name == "leave-desk" {
        if screen_name == "fade-ready"  go(.READY);
        else if screen_name == "leave-desk" {
            // (opened before the desktop put the launcher up: in front of it)
            for desk.wins  if it.kind == .PANEL || it.kind == .MUSIC  desk_raise(it);
            set_mode(.PATCH);
        }
        else set_mode(ifx screen_name == "morph-open" then Mode.NATIVE else ifx screen_name == "morph-patch" then Mode.PATCH else .SPLIT);
        after := 0.2;
        if hover_side.count  after = cast(float) string_to_float(hover_side);
        elapsed := 0.0;
        while elapsed < after {
            array_reset_keeping_memory(*draw_list);
            app_frame(dt);
            input_end_frame();
            reset_temporary_storage();
            elapsed += dt;
        }
    }
    if screen_name == "native-closed" && desk.launcher {
        desk_close(desk.launcher);
        if hover_side == "reopen"  desk_do(.LAUNCHER);
        settle := 0.0;
        while settle < 0.6 {
            array_reset_keeping_memory(*draw_list);
            app_frame(dt);
            input_end_frame();
            reset_temporary_storage();
            settle += dt;
        }
    }
    if screen_name == "native-music" || screen_name == "native-display" || screen_name == "native-explorer" || screen_name == "native-album" || screen_name == "native-saves" || screen_name == "native-pictures" || screen_name == "native-game" || screen_name == "native-updates" || screen_name == "native-translations" || screen_name == "native-sounds" || screen_name == "native-about" {
        // In front of the launcher's window, which the desktop puts up first.
        kind := Win_Kind.DISPLAY;
        if screen_name == "native-music"  kind = .MUSIC;
        if screen_name == "native-explorer"  kind = .EXPLORER;
        if screen_name == "native-saves"  kind = .SAVES_VIEWER;
        if screen_name == "native-album" {
            kind = .ALBUM;
            while album_task { album_poll(); sleep_milliseconds(2); }
        }
        if screen_name == "native-game" || screen_name == "native-updates" || screen_name == "native-translations" || screen_name == "native-sounds"  kind = .PANEL;
        if screen_name == "native-about"  kind = .ABOUT;
        if screen_name == "native-pictures" {
            kind = .IMAGE_VIEWER;
            // The picture's load (a worker) finished before the shot.
            w := desk_find_kind(.IMAGE_VIEWER);
            if w && w.pics && w.pics.load {
                while !thread_is_done(*w.pics.load.thread, 0)  sleep_milliseconds(5);
                array_reset_keeping_memory(*draw_list);
                app_frame(dt);
                input_end_frame();
                reset_temporary_storage();
            }
        }
        w := desk_find_kind(kind);
        if w { desk_raise(w); desk.focus = w.id; }
        if screen_name == "native-album" || screen_name == "native-translations"  spring_snap(*app.hand_alpha, 0);
        // native-music/native-pictures --hover ...:menu (or menu): the right-click menu
        // of the selected track or picture (the fourth thumbnail).
        if w && (kind == .MUSIC || kind == .IMAGE_VIEWER) && (hover_side == "menu" || ends_with(hover_side, ":menu")) {
            if kind == .IMAGE_VIEWER && w.pics && !w.pics.viewing  w.pics.selected = 3;
            menu_open(.MEDIA_ITEM, w.id, w.last.x + w.last.w * 0.4, w.last.y + w.last.h * 0.45);
            menu.opened_at -= 1;
            menu.levels[0].opened_at -= 1;
        }
        if hover_side == "programs:start" { menu_open(.START, 0, 4 * ui_scale(), window_h - 36 * ui_scale()); menu.opened_at -= 1; menu.levels[0].opened_at -= 1; }
    }
    array_reset_keeping_memory(*draw_list);
    if screen_name == "petals"  draw_petal_sheet();
    else                        app_frame(dt);
    pixels := renderer_capture(window_w, window_h, draw_list, Theme.backdrop_top, ui.time);
    if !pixels.count || !write_png_bgra(path, window_w, window_h, pixels)  print("screenshot failed\n");
    else print("wrote % (%x%)\n", path, window_w, window_h);
}

// "crt:NAME" or "tv:NAME": the launcher's TV set to that preset (not
// saved: screenshots have no settings file).
screenshot_crt :: (hover: string) {
    if !begins_with(hover, "crt") && !begins_with(hover, "tv:")  return;
    colon := find_index_from_left(hover, #char ":");
    if colon < 0  return;
    preset, found := crt_preset_from_name(slice(hover, colon + 1, hover.count - colon - 1));
    if found  nat.crt = cast(s32) preset;
}

set_fake_disc :: () {
    app.check.disc.folder = "D:\\Games\\Tokimeki Memorial - Forever with You (Japan) (PlayStation the Best)";
    app.check.disc.cue_path = "D:\\Games\\Tokimeki Memorial - Forever with You (Japan) (PlayStation the Best)\\Tokimeki Memorial - Forever with You (Japan) (PlayStation the Best).cue";
    app.check.disc.track1_path = app.check.disc.cue_path;
    app.has_check = true;
    app.output = "D:\\Games\\Tokimeki Memorial - Forever with You (Japan) (PlayStation the Best) [English]";
}
