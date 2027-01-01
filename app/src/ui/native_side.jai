// The launcher's PC side: build the native version from the player's disc,
// then play it (docs/native-app.md "The launcher", docs/native-port.md).
//
//   SELECT   -> pick or drop the disc (the original or an English copy)
//   BUILD    -> the disc is right; game.dll is missing or out of date
//   BUILDING -> downloading the build tools, recompiling, compiling
//   PLAY     -> game.dll is current: Play, display, memory card
//   PLAYING  -> the game runs in its own process (this exe with --play)
//   FAILED
//
// Everything slow runs on a Task (tasks.jai): checking the disc and the
// build, the build itself, the file pickers, importing a card, and the
// game's process, which a task starts and waits for.

Native_Screen :: enum u8 { SELECT; BUILD; BUILDING; PLAY; PLAYING; FAILED; }

nat: struct {
    screen:        Native_Screen;
    shown_screen:  Native_Screen;   // the one in front (`screen` from halfway through the transition)
    prev_screen:   Native_Screen;   // the one fading out during the transition
    transition:    float = 1;
    panel_height:  Spring;
    dialogue:      string;      // heap
    dialogue_start: float;

    check:         Disc_Check;  // the chosen disc (heap)
    has_check:     bool;
    disc_path:     string;      // heap: what to remember (the .cue, or the .bin)
    error_title:   string;      // heap
    error_text:    string;      // heap
    state:         Game_Build_State;
    code_hash:     string;      // heap: expected by the checked disc and translation
    tools_download: s64;        // bytes still to download, 0 = the tools are there
    build_dir:     string;      // heap
    saves_dir:     string;      // heap

    check_task:    *Native_Check_Task;
    queued_pick:   string;      // heap
    build:         *Build_Job;
    play:          *Play_Task;
    card_task:     *Card_Task;
    dialog_task:   *Dialog_Task;

    result_title:  string;      // heap: FAILED's banner
    result_error:  string;      // heap
    built_seconds: float64;
    note:          string;      // heap: a line under Play (an imported card)

    crt:           s32 = cast(s32) CRT_DEFAULT_PRESET;   // index into CRT_PRESET_NAMES
    initial_check: bool;        // checking the remembered disc at start: no messages
}

// The real computer, in what the launcher says. (The desk's own system,
// ときめき OS, keeps its Windows-like names on both: Explorer, Start.)
#if OS == .WINDOWS {
    HOST_MACHINE :: "PC";  HOST_SYSTEM :: "Windows";
    HOST_SHOW         :: "Open in Windows";            // a real folder, in the system's file manager
    HOST_SHOW_FOLDER  :: "Open Folder in Windows";
    HOST_SHOW_FOLDER_MENU :: "Open &Folder in Windows";
    HOST_SHOW_TIP     :: "Open the % folder in Windows";
    HOST_KEYS_TAKEN   :: "Esc, F4, F5, F10, F11, Alt, Shift and the Windows key are the game's own.";
} else #if OS == .LINUX {
    HOST_MACHINE :: "PC";  HOST_SYSTEM :: "Linux";
    HOST_SHOW         :: "Show in Files";               // the desktop's file manager
    HOST_SHOW_FOLDER  :: "Show Folder in Files";
    HOST_SHOW_FOLDER_MENU :: "Show &Folder in Files";
    HOST_SHOW_TIP     :: "Show the % folder in your file manager";
    HOST_KEYS_TAKEN   :: "Esc, F4, F5, F10, F11, Alt, Shift and the Super key are the game's own.";
} else {
    HOST_MACHINE :: "Mac"; HOST_SYSTEM :: "Mac";
    HOST_SHOW         :: "Show in Finder";
    HOST_SHOW_FOLDER  :: "Show Folder in Finder";
    HOST_SHOW_FOLDER_MENU :: "Show &Folder in Finder";
    HOST_SHOW_TIP     :: "Show the % folder in the Finder";
    HOST_KEYS_TAKEN   :: "Esc, F4, F5, F10, F11, Option, Shift and Cmd are the game's own.";
}

processor_count :: () -> s64 {
    if !cached_processors  cached_processors = get_number_of_processors();
    return cached_processors;
}
cached_processors: s64;

native_init :: (saved_disc: string, saved_crt: string) {
    nat.build_dir = default_build_dir();
    nat.saves_dir = default_saves_dir();
    for CRT_PRESET_NAMES  if it == saved_crt  nat.crt = cast(s32) it_index;
    spring_snap(*nat.panel_height, 300);
    nat_say(tprint("This side plays the game right on your %, no emulator needed. Bring your copy of the disc: I'll build it once, and then it's one click to play.", HOST_MACHINE));
    if saved_disc.count && app.bundle_ok {
        nat.initial_check = true;
        nat_pick_path(saved_disc);
    }
}

// What the launcher says, in its chat. With the launcher closed the chat
// isn't seen: an `important` line (an answer to something the player did,
// an error, a result) shows as a tray balloon too, whose click opens it.
nat_say :: (text: string, important := false) {
    if important && desk.launcher && !desk_visible(desk.chat)  desk_balloon("ときめき.exe", text, .APP, .LAUNCHER);
    if text == nat.dialogue  return;
    free(nat.dialogue);
    nat.dialogue = copy_string(text);
    nat.dialogue_start = ui.time;
}

native_go :: (s: Native_Screen) {
    if s == nat.screen  return;
    nat.prev_screen = nat.shown_screen;
    nat.screen = s;
    nat.transition = 0;
}

nat_set_error :: (title: string, text: string) {
    free(nat.error_title);
    free(nat.error_text);
    nat.error_title = copy_string(title);
    nat.error_text = copy_string(text);
    if title.count { app.error_flash.value = 1; app.error_flash.target = 0; }
}

native_busy :: () -> bool { return nat.build != null || nat.play != null; }

nat_checking_slowly :: () -> bool {
    return nat.check_task != null && task_age(nat.check_task) > SLOW_TASK_SECONDS;
}

nat_pick_path :: (path: string) {
    if !app.bundle_ok || nat.build  return;   // (while the game runs, another disc can be chosen for next time)
    if nat.check_task {
        free(nat.queued_pick);
        nat.queued_pick = copy_string(path);
        return;
    }
    nat.check_task = start_native_check(path, *app.bundle, nat.build_dir);
}

nat_browse :: () {
    if nat.dialog_task || app.dialog_task { window_focus_popup(); return; }   // one's open already: bring it forward
    nat.dialog_task = start_dialog_task(.DISC, "Choose the game's .cue file", app.last_folder);
}

// --- Checking a disc and its build ---

Native_Check_Task :: struct {
    #as using task: Task;
    path:      string;     // heap
    bundle:    *Bundle;
    build_dir: string;
    check:     Disc_Check; // heap
    state:     Game_Build_State;
    code_hash: string;         // heap
    problem:   string;     // heap
    download:  s64;
    translation_recheck: bool;
}

start_native_check :: (path: string, bundle: *Bundle, build_dir: string) -> *Native_Check_Task {
    t := New(Native_Check_Task);
    t.path = copy_string(path);
    t.bundle = bundle;
    t.build_dir = build_dir;
    work :: (task: *Task) {
        t := cast(*Native_Check_Task) task;
        check := check_disc(t.path, t.bundle);
        t.check = disc_check_to_heap(check);
        if check.status == .OK || check.status == .ALREADY_ENGLISH {
            vd, ok, error := vdisc_open(*check, t.bundle);
            if !ok  t.problem = copy_string(error);
            else {
                expected, problem := expected_code_hash(*vd, HOOKS_TXT);
                if !problem {
                    t.code_hash = expected;
                    t.state = game_build_state(expected, t.build_dir);
                }
                t.problem = copy_string(problem);
                vdisc_close(*vd);
            }
            _, tools_found := find_toolchain();
            #if OS == .WINDOWS  t.download = ifx tools_found then 0 else toolchain_download_size();
            else                t.download = ifx tools_found then 0 else -1;   // the Command Line Tools (macOS installs them) or the distribution's clang
        }
        reset_temporary_storage();
    }
    task_start(t, work);
    return t;
}

native_check_finished :: (t: *Native_Check_Task) {
    quiet := nat.initial_check;
    nat.initial_check = false;
    usable := t.check.status == .OK || t.check.status == .ALREADY_ENGLISH;
    if usable && !t.problem.count {
        if nat.has_check  disc_check_free(*nat.check);
        nat.check = t.check;
        nat.has_check = true;
        nat.state = t.state;
        free(nat.code_hash);
        nat.code_hash = t.code_hash;
        album_close();
        nat.tools_download = t.download;
        nat_set_error("", "");
        free(nat.disc_path);
        nat.disc_path = copy_string(ifx nat.check.disc.cue_path.count then nat.check.disc.cue_path else nat.check.disc.track1_path);
        if !quiet && !t.translation_recheck {
            free(app.last_folder);
            app.last_folder = copy_string(nat.check.disc.folder);
            open_launcher();   // chosen with the launcher closed (the CD-ROM, a drop): it shows what's next
        }
        save_settings();
        if nat.play {
            // The game is still running: the screen stays; it's for next time.
            nat_say("Got it! That's the disc for next time.");
        } else if nat.state == .CURRENT {
            native_go(.PLAY);
            nat_say("All set! Press Play whenever you're ready ♥");
        } else {
            native_go(.BUILD);
            if nat.state == .OUT_OF_DATE {
                nat_say("The English patch was updated since your last build. One quick rebuild and you're set.");
                desk_balloon("An update for the PC version", "The English patch was updated. Click here to rebuild.", .APP, .REBUILD);
            }
            else
                nat_say("That's the one! The first build takes about a minute. After that, it's ready whenever you are.");
        }
        free(t.path);
        free(t.problem);
        free(t);
        return;
    }
    if !quiet {
        title, text := describe(*t.check);
        if usable { title = "Couldn't read the game's code"; text = t.problem; }
        if t.translation_recheck && t.check.status == .DIFFERENT_DUMP {
            title = "Choose the original Japanese disc";
            text = "A copy made with another translation can't be patched again. Choose the original Japanese CUE.";
        }
        nat_set_error(title, text);
        open_launcher();
        nat_say(tprint("Hmm... I can't use that one. %.", title));
        native_go(.SELECT);
    }
    disc_check_free(*t.check);
    free(t.path);
    free(t.problem);
    free(t);
}

// --- The build ---

Build_Job :: struct {
    #as using task: Task;
    disc_path:  string;    // heap
    bundle:     *Bundle;
    build_dir:  string;
    progress:   Build_Progress;
    download:   bool;      // the tools had to be fetched (for the progress bar's weights)
    fresh:      bool;      // "Rebuild": compile everything again
    ok:         bool;
    cancelled:  bool;
    error:      string;    // heap
    seconds:    float64;
    compiled:   s64;
}

start_build :: (fresh := false) {
    if nat.build || !nat.has_check  return;
    j := New(Build_Job);
    j.disc_path = copy_string(nat.disc_path);
    j.bundle = *app.bundle;
    j.build_dir = nat.build_dir;
    j.download = nat.tools_download > 0;
    j.fresh = fresh;
    work :: (task: *Task) {
        j := cast(*Build_Job) task;
        started := seconds_since_init();
        defer j.seconds = seconds_since_init() - started;
        fail :: (message: string) #expand { j.error = copy_string(message); return,invoker; }

        check := check_disc(j.disc_path, j.bundle);
        vd, ok, error := vdisc_open(*check, j.bundle);
        if !ok  fail(error);
        defer vdisc_close(*vd);

        if j.fresh {
            // Every object again (an incremental build only compiles changed C files).
            obj := tprint("%/obj", j.build_dir);
            if os_path_kind(obj) == .DIRECTORY  for file_list(obj)  if ends_with(it, tprint(".%", OBJECT_EXTENSION))  file_delete(it);
        }
        tc, found := find_toolchain();
        if !found {
            j.progress.stage = .TOOLS;
            tc, found, error = install_toolchain(null, *j.progress);
            if !found {
                if j.progress.cancel { j.cancelled = true; return; }
                fail(tprint("Couldn't get the build tools: %", error));
            }
        }
        r := recompile(*vd, .{build_dir = j.build_dir, toolchain = tc, jobs = cast(s32) processor_count(),
                               hooks_text = HOOKS_TXT, progress = *j.progress});
        j.compiled = r.compiled;
        if r.cancelled { j.cancelled = true; return; }
        if !r.ok {
            log_path := tprint("%/../last_build.log", j.build_dir);
            write_entire_file(log_path, r.error);
            fail(r.error);
        }
        j.ok = true;
        reset_temporary_storage();
    }
    task_start(j, work);
    nat.build = j;
    native_go(.BUILDING);
    nat_say(tprint("Building! Your % is turning the game's own code into a % program. This only happens once.", HOST_MACHINE, HOST_SYSTEM));
}

build_fraction :: (j: *Build_Job) -> float {
    p := *j.progress;
    tools := ifx j.download then 0.3 else 0.0;
    rest := 1 - tools;
    if p.stage == {
      case .STARTING;  return 0;
      case .TOOLS;     return tools * cast(float) p.bytes_done / max(p.bytes_total, 1);
      case .READING;   return tools + rest * 0.01;
      case .ANALYSING; return tools + rest * 0.02;
      case .WRITING;   return tools + rest * 0.04;
      case .COMPILING;
        return tools + rest * (0.08 + 0.88 * cast(float) p.done / max(p.total, 1));
      case .LINKING;   return tools + rest * 0.97;
      case .DONE;      return 1;
    }
    return 0;
}

build_stage_text :: (j: *Build_Job) -> string {
    p := *j.progress;
    if p.cancel  return "Stopping...";
    if p.stage == {
      case .STARTING;  return "Getting ready...";
      case .TOOLS;     return tprint("Downloading the build tools: % of % MB", p.bytes_done / 1048576, (p.bytes_total + 524287) / 1048576);
      case .READING;   return "Reading the game's code from your disc...";
      case .ANALYSING; return "Finding every function...";
      case .WRITING;   return "Writing it out as C...";
      case .COMPILING;
        if !p.total  return "Compiling...";
        return tprint("Compiling: % of % pieces", p.done, p.total);
      case .LINKING;   return "Putting it together...";
      case .DONE;      return "Done!";
    }
    return "";
}

poll_build :: () {
    j := nat.build;
    if !j || !j.thread.data || !task_finished(j)  return;   // (no thread: the screenshot harness's)
    nat.build = null;
    if j.ok {
        nat.state = .CURRENT;
        nat.tools_download = 0;
        nat.built_seconds = j.seconds;
        native_go(.PLAY);
        spawn_burst(window_w * 0.53);
        nat_say(tprint("All built in % seconds! Press Play whenever you're ready ♥", cast(s64) (j.seconds + 0.5)));
        desk_balloon("The PC version is ready", tprint("Built in % seconds. Click here to play Tokimeki Memorial.", cast(s64) (j.seconds + 0.5)), .APP, .PLAY);
        music_extract_after(nat.disc_path);   // the soundtrack for the desktop's Music Player
        pictures_extract_after(nat.disc_path);   // and the pictures for its Image Viewer
    } else if j.cancelled {
        native_go(.BUILD);
        nat_say("Okay, I stopped. What's already compiled is kept, so the next build picks up from there.");
    } else {
        native_failed("The build didn't finish", j.error);
        nat_say("Oh no, the build stopped. Your disc is fine; you can simply try again.");
        desk_balloon("The build didn't finish", "Your disc is fine. Click here to try again.", .APP, .BUILD);
        play_system_sound(.ERROR);
    }
    free(j.disc_path);
    free(j.error);
    free(j);
}

native_failed :: (title: string, error: string) {
    free(nat.result_title);
    free(nat.result_error);
    nat.result_title = copy_string(title);
    nat.result_error = copy_string(last_lines(error, 6, 600));
    native_go(.FAILED);
}

// The end of a long message (a compiler's output), for the error banner.
last_lines :: (text: string, max_lines: s64, max_bytes: s64) -> string {
    t := trim(text);
    lines := 0;
    i := t.count - 1;
    while i > 0 {
        if t[i] == #char "\n" { lines += 1; if lines >= max_lines  break; }
        if t.count - i >= max_bytes  break;
        i -= 1;
    }
    if i <= 0  return t;
    return tprint("...%", trim(slice(t, i, t.count - i)));
}

// --- Playing: this exe again, with --play, in its own process ---

Play_Task :: struct {
    #as using task: Task;
    args:      [..] string;   // heap
    log_path:  string;        // heap
    error:     string;        // heap: couldn't start
    exit_code: u32;
    log_tail:  string;        // heap: the end of the game's output, when it failed
}

start_play :: (load_slot: s32 = 0) {
    if nat.play || !nat.has_check  return;
    t := New(Play_Task);
    exe := own_exe_path();
    array_add(*t.args, copy_string(exe), copy_string("--play"), copy_string(nat.disc_path),
              copy_string("--out"), copy_string(nat.build_dir), copy_string("--saves"), copy_string(nat.saves_dir));
    array_add(*t.args, copy_string("--bundle"), copy_string(app.bundle_source),
              copy_string("--bundle-sha256"), copy_string(translations.active_hash));
    if load_slot  array_add(*t.args, copy_string("--load-slot"), copy_string(tprint("%", load_slot)));
    if app.settings_path.count {
        // The game reads every setting there (the TV and its adjustments,
        // the window, the controls) and writes back what changes in it.
        save_settings_now();
        array_add(*t.args, copy_string("--settings"), copy_string(app.settings_path));
    } else {
        array_add(*t.args, copy_string("--crt"), copy_string(CRT_PRESET_NAMES[nat.crt]));
        tweaks := crt_tweaks_text(crt_looks, "", ",");   // every TV's, for F4 in the game
        if tweaks.count  array_add(*t.args, copy_string("--crt-tweaks"), copy_string(tweaks));
    }
    t.log_path = default_play_log();
    #if OS == .LINUX {
        // The game's window may come to the front (the click on Play is the
        // reason). Set for the child here, on the window thread.
        name, value := child_activation();
        if name.count  setenv(temp_c_string(name), temp_c_string(value), 1);
    }
    work :: (task: *Task) {
        t := cast(*Play_Task) task;
        process, error := start_detached(t.args, t.log_path);
        if !process { t.error = copy_string(error); return; }
        t.exit_code = wait_process(process);
        if t.exit_code != 0 {
            text, ok := read_entire_file(t.log_path, log_errors = false);
            if ok  t.log_tail = copy_string(last_lines(text, 6, 600));
            free(text);
        }
        reset_temporary_storage();
    }
    task_start(t, work);
    nat.play = t;
    native_go(.PLAYING);
    nat_say("Have fun at Kirameki High! I'll be right here when you get back.");
    music_pause();
    window_minimize();
}

poll_play :: () {
    t := nat.play;
    if !t || !t.thread.data || !task_finished(t)  return;
    nat.play = null;
    #if OS == .LINUX { unsetenv("XDG_ACTIVATION_TOKEN"); unsetenv("DESKTOP_STARTUP_ID"); }   // used
    window_restore();
    reload_game_settings();
    // An open Control Panel must not reapply the old slot on Apply.
    game_panel.settings.state_slot = game_settings.state_slot;
    album_close();   // reread any states changed while playing
    desk_reload_notes();   // notes written or renamed in the game's Esc window
    if t.error.count {
        native_failed("The game didn't start", t.error);
        nat_say("Oh no, I couldn't start the game.", important = true);
    } else if t.exit_code != 0 {
        text := ifx t.log_tail.count then t.log_tail else tprint("It ended with code %.", t.exit_code);
        native_failed("The game stopped unexpectedly", tprint("%\n(The whole report is in %.)", text, t.log_path));
        nat_say("Oh no, the game stopped. Your saves are written as you go, so you can pick up again.", important = true);
    } else {
        native_go(ifx !nat.has_check then Native_Screen.SELECT else ifx nat.state == .CURRENT then Native_Screen.PLAY else .BUILD);
        nat_say("Welcome back! Your saves are kept on the memory cards in the saves folder.");
    }
    for t.args  free(it);
    array_free(t.args);
    free(t.log_path);
    free(t.error);
    free(t.log_tail);
    free(t);
}

// --- Importing a memory card (a DuckStation .mcd) into slot 1 ---

Card_Task :: struct {
    #as using task: Task;
    source:    string;   // heap
    saves_dir: string;
    ok:        bool;
    message:   string;   // heap
}

start_card_import :: (source: string) {
    if nat.card_task  return;
    t := New(Card_Task);
    t.source = copy_string(source);
    t.saves_dir = nat.saves_dir;
    work :: (task: *Task) {
        t := cast(*Card_Task) task;
        ok, result := import_card(t.source, t.saves_dir, 0);
        t.ok = ok;
        if ok {
            data, read_ok := read_entire_file(result, log_errors = false);
            names := card_file_names(cast([] u8) data);
            t.message = copy_string(tprint("Imported % into memory card 1 (% save%).", path_name(t.source), names.count, ifx names.count == 1 then "" else "s"));
        } else t.message = copy_string(result);
        reset_temporary_storage();
    }
    task_start(t, work);
    nat.card_task = t;
}

poll_card :: () {
    t := nat.card_task;
    if !t || !task_finished(t)  return;
    nat.card_task = null;
    free(nat.note);
    nat.note = copy_string(t.message);
    if t.ok  nat_say("Got it! Your saves are on memory card 1 now; the card that was there is kept as card1.mcd.bak.");
    if t.ok  desk_balloon("Memory card imported", tprint("%\nClick here to look at its saves.", t.message), .CARD, .CARD);
    else     nat_say("Hmm, I couldn't use that file as a memory card.", important = true);
    free(t.source);
    free(t.message);
    free(t);
}

// Collects finished background work. Called at the start of every frame.
native_poll :: () {
    if nat.check_task && task_finished(nat.check_task) {
        t := nat.check_task;
        nat.check_task = null;
        native_check_finished(t);
        if nat.queued_pick.count {
            next := nat.queued_pick;
            nat.queued_pick = "";
            nat_pick_path(next);
            free(next);
        }
    }
    if nat.dialog_task && task_finished(nat.dialog_task) {
        t := nat.dialog_task;
        nat.dialog_task = null;
        if t.result.count {
            if t.purpose == .CARD  start_card_import(t.result);
            else if t.purpose == .CARD_VIEW  open_save_viewer(t.result);
            else if t.purpose == .TRANSLATION  translation_offer(t.result);
            else nat_pick_path(t.result);
        }
        free_dialog_task(t);
    }
    poll_build();
    poll_play();
    poll_card();
    album_poll();
}

native_wait_for_tasks :: () {
    while nat.check_task || nat.queued_pick.count { native_poll(); sleep_milliseconds(2); }
}

native_shutdown :: () {
    album_close();
    while album_task { album_poll(); sleep_milliseconds(2); }
    if nat.build {
        window_hide();
        nat.build.progress.cancel = 1;
        while !thread_is_done(*nat.build.thread, 0)  sleep_milliseconds(5);
    }
}

native_calm :: () -> bool {
    if nat.build || nat.transition < 1 || !spring_settled(nat.panel_height)  return false;
    if ui.time - nat.dialogue_start < 0.3 + count_codepoints(nat.dialogue) / 55.0 + 0.2  return false;
    return true;
}

native_tab_label :: () -> string {
    if nat.shown_screen == {
      case .SELECT;   return "Choose your game";
      case .BUILD;    return ifx nat.state == .OUT_OF_DATE then "Time for an update" else tprint("Build for your %", HOST_MACHINE);
      case .BUILDING; return "Building";
      case .PLAY;     return "Ready to play";
      case .PLAYING;  return "Playing";
      case .FAILED;   return "Something went wrong";
    }
    return "";
}

native_escape :: () -> bool {
    if nat.screen == .FAILED { native_go(ifx nat.has_check then (ifx nat.state == .CURRENT then Native_Screen.PLAY else .BUILD) else .SELECT); return true; }
    return false;
}

native_drop :: (path: string) {
    if nat.build  return;
    nat_pick_path(path);
}

// --- Screens. Each draws into `c` (x, y, width) and returns the height used. ---

native_screen :: (c: Rect, screen: Native_Screen) -> float {
    if screen == {
      case .SELECT;   return screen_select(c, native = true);
      case .BUILD;    return native_screen_build(c);
      case .BUILDING; return native_screen_building(c);
      case .PLAY;     return native_screen_play(c);
      case .PLAYING;  return native_screen_playing(c);
      case .FAILED;   return native_screen_failed(c);
    }
    return 0;
}

// The chosen disc, with Change (shared by BUILD and PLAY).
native_disc_header :: (c: Rect, y: float, line: string) -> float {
    S := ui_scale();
    title := Text_Style.{font = .HEAVY, size = 19 * S, color = Desk.ink};
    sub := Text_Style.{font = .BOLD, size = 13 * S, color = Desk.ink_soft};
    cx := c.x + 34 * S;
    cy := y + 32 * S;
    // The disc in a little sunken tray.
    tray := Rect.{cx - 36 * S, cy - 36 * S, 72 * S, 72 * S};
    draw_field(tray, rgb(0xE9EFF4));
    draw_disc(cx, cy, 30 * S, spin = ui.time * 0.8);
    tx := c.x + 88 * S;
    change := Rect.{c.x + c.w - 92 * S, y + 16 * S, 92 * S, 30 * S};
    draw_text(ellipsize_middle("Tokimeki Memorial ~forever with you~", change.x - tx - 12 * S, title), tx, y + 4 * S, title);
    badge := Rect.{tx, y + 36 * S, 22 * S, 22 * S};
    draw_circle(badge.x + 11 * S, badge.y + 11 * S, 11 * S, rgb(0x4CBF7A));
    draw_shape(.CHECK, inset(badge, 5 * S), .{fill = rgb(0xFFFFFF), p1 = 1.3 * S});
    draw_text(ellipsize_middle(line, change.x - tx - 44 * S, sub), tx + 30 * S, y + 37 * S, sub);
    if button("Change", change, .GEL_SMALL, "native-disc") { native_go(.SELECT); nat_set_error("", ""); nat_say("Sure, pick another copy."); }
    y += 86 * S;
    // An etched divider with a little heart in the middle.
    mid := c.x + c.w / 2;
    draw_etched(c.x, mid - 12 * S, y - 1 * S);
    draw_etched(mid + 12 * S, c.x + c.w, y - 1 * S);
    draw_heart_small(mid, y, 5 * S, Desk.pink);
    return y + 20 * S;
}

disc_line :: () -> string {
    name := path_name(nat.disc_path);
    kind := ifx nat.check.status == .ALREADY_ENGLISH then "English copy" else "original disc";
    return tprint("% (%)", name, kind);
}

// A step of the build checklist: its status mark, a title and a note.
checklist_row :: (c: Rect, y: float, state: Step_State, title: string, note: string) -> float {
    S := ui_scale();
    draw_step_mark(c.x + 10 * S, y + 10 * S, state);
    draw_text(title, c.x + 30 * S, y, Text_Style.{font = .HEAVY, size = 15 * S, color = Desk.ink});
    note_style := Text_Style.{font = .BOLD, size = 13 * S, color = Desk.ink_soft};
    lines := wrap_text(note, c.w - 30 * S, note_style);
    lh := text_line_height(note_style) * 1.08;
    for lines  draw_text(it, c.x + 30 * S, y + 22 * S + it_index * lh, note_style);
    return 22 * S + lines.count * lh + 12 * S;
}

native_screen_build :: (c: Rect) -> float {
    S := ui_scale();
    y := native_disc_header(c, c.y, disc_line());

    desk_heading("SETUP", c.x, y, c.x + c.w);
    y += 24 * S;
    #if OS == .WINDOWS {
        tools_note := ifx nat.tools_download > 0
            then tprint("clang and lld from llvm-mingw, % MB, fetched once and checked", (nat.tools_download + 524287) / 1048576)
            else "Installed: clang and lld";
    } else #if OS == .LINUX {
        tools_note := ifx nat.tools_download != 0
            then tprint("clang isn't installed yet. Install it with: %", clang_install_command())
            else "Installed: clang";
    } else {
        tools_note := ifx nat.tools_download != 0
            then "Apple's Command Line Tools: not on this Mac yet. macOS offers to install them when you build"
            else "Installed: Apple's Command Line Tools (clang)";
    }
    y += checklist_row(c, y, ifx nat.tools_download == 0 then Step_State.DONE else .TODO, "Build tools", tools_note);
    game_note := ifx nat.state == .OUT_OF_DATE
        then "Out of date: the English patch was updated since the last build"
        else tprint("Not built yet. Your % turns the game's code into a % program; nothing of the game is downloaded", HOST_MACHINE, HOST_SYSTEM);
    y += checklist_row(c, y, .TODO, tprint("The game for this %", HOST_MACHINE), game_note);

    bw := min(330 * S, c.w);
    go_button := Rect.{c.x + (c.w - bw) / 2, y + 6 * S, bw, 48 * S};
    label := ifx nat.state == .OUT_OF_DATE then "Update the PC version ♥" else "Build the PC version ♥";
    if button(label, go_button, .GEL, "native")  start_build();
    if !ui.focus_visible  ui.focus_id = hash_id(label, hash_id("native"));
    if !ui.hand_target_set { ui.hand_target = go_button; ui.hand_target_set = true; }
    y += 68 * S;
    hint := ifx nat.tools_download > 0 then "About a minute, plus the download. Only needed once." else "About a minute. Only needed once.";
    draw_text_centered(hint, c.x + c.w / 2, y, Text_Style.{font = .BOLD, size = 12 * S, color = Desk.ink_dim});
    y += 18 * S;
    return y - c.y;
}

native_screen_building :: (c: Rect) -> float {
    S := ui_scale();
    y := c.y;
    j := nat.build;
    if !j  return 120 * S;
    p := *j.progress;
    progress := build_fraction(j);
    desk_heading("BUILDING", c.x, y);
    y += 18 * S;
    draw_text("The PC version", c.x, y, Text_Style.{font = .HEAVY, size = 21 * S, color = Desk.ink});
    pct := Text_Style.{font = .HEAVY, size = 30 * S, color = Desk.aqua_dark};
    p_text := tprint("%1%2", cast(s64) (progress * 100), "%");
    draw_text(p_text, c.x + c.w - text_width(p_text, pct), y - 10 * S, pct);
    y += 38 * S;
    y += draw_aqua_progress(.{c.x, y, c.w, 18 * S}, progress) + 18 * S;

    // The log: every step, in a list box, the running one highlighted.
    Step :: struct { stage: Build_Stage; text: string; }
    steps: [..] Step;
    steps.allocator = temp;
    if j.download  array_add(*steps, .{.TOOLS, tprint("Download the build tools  (% of % MB)", p.bytes_done / 1048576, (p.bytes_total + 524287) / 1048576)});
    array_add(*steps, .{.READING, "Read the game's code from your disc"});
    array_add(*steps, .{.ANALYSING, "Find every function"});
    array_add(*steps, .{.WRITING, "Write it out as C"});
    array_add(*steps, .{.COMPILING, ifx p.total > 0 && p.stage >= .COMPILING then tprint("Compile it  (% of % pieces)", min(p.done, p.total), p.total) else "Compile it"});
    array_add(*steps, .{.LINKING, tprint("Put % together", GAME_LIBRARY)});
    row_h := 26 * S;
    list := Rect.{c.x, y, c.w, steps.count * row_h + 8 * S};
    draw_field(list, rgb(0xFFFFFF));
    ry := list.y + 4 * S;
    for steps {
        state := ifx p.stage > it.stage then Step_State.DONE else ifx p.stage == it.stage then Step_State.RUNNING else .TODO;
        row := Rect.{list.x + 3 * S, ry, list.w - 6 * S, row_h};
        if state == .RUNNING  draw_rect(row, Desk.aqua_dark, 0, fill_bottom = Desk.aqua);
        color := ifx state == .RUNNING then rgb(0xFFFFFF) else ifx state == .DONE then Desk.ink else Desk.ink_dim;
        draw_step_mark(row.x + 14 * S, row.y + row_h / 2, state, on_dark = state == .RUNNING);
        draw_text(it.text, row.x + 32 * S, row.y + 4 * S, Text_Style.{font = ifx state == .RUNNING then .HEAVY else .BOLD, size = 14 * S, color = color});
        ry += row_h;
    }
    y += list.h + 12 * S;

    info := Text_Style.{font = .BOLD, size = 12.5 * S, color = Desk.ink_soft};
    elapsed := cast(s64) task_age(j);
    status := ifx p.cancel then "Stopping..." else tprint("Time so far  %:%", elapsed / 60, formatInt(elapsed % 60, minimum_digits = 2));
    draw_text(status, c.x, y + 7 * S, info);
    cancel := Rect.{c.x + c.w - 110 * S, y, 110 * S, 30 * S};
    if button("Cancel", cancel, .GEL_SMALL, "build") && nat.build  nat.build.progress.cancel = 1;
    y += 34 * S;
    return y - c.y;
}

// The patcher's striped gold bar with a heart riding its tip. Returns the height used.
progress_bar :: (bar: Rect, progress: float) -> float {
    S := ui_scale();
    draw_rect(bar, rgb(0x0C3014, 0.55), bar.h / 2, border = 1.5 * S, border_color = rgb(0xFFF8E6, 0.3));
    fill_w := max(bar.h, bar.w * clamp(progress, 0, 1));
    fill := Rect.{bar.x + 3 * S, bar.y + 3 * S, fill_w - 6 * S, bar.h - 6 * S};
    draw_shape(.STRIPES, fill, .{fill = Theme.gold_top, fill_bottom = Theme.gold_bottom, border_color = rgb(0xFFFFFF, 0.35),
                                radius = fill.h / 2, p1 = 14 * S, p2 = ifx reduced_motion then 0.0 else 1.2});
    beat := 1 + (ifx reduced_motion then 0.0 else 0.12 * max(0.0, sin(ui.time * 8)));
    hx := fill.x + fill.w;
    hr := 15 * S * beat;
    draw_shape(.HEART, .{hx - hr, bar.y + bar.h / 2 - hr * 0.95, 2 * hr, 2 * hr * 0.92}, .{fill = rgb(0xFFFFFF), softness = 0});
    draw_shape(.HEART, .{hx - hr * 0.8, bar.y + bar.h / 2 - hr * 0.76, 1.6 * hr, 1.6 * hr * 0.92}, .{fill = rgb(0xFF6A8B), fill_bottom = Theme.heart_red});
    return 52 * S;
}

native_screen_play :: (c: Rect) -> float {
    S := ui_scale();
    y := native_disc_header(c, c.y, tprint("Built for this %  ·  %", HOST_MACHINE, path_name(nat.disc_path)));
    label_w := 96 * S;

    // CRT filter: the TV the game is shown on (every CRT preset of the PC
    // version, present_d3d11.jai), as a drop-down, and what it looks like.
    desk_heading("CRT FILTER", c.x, y + 9 * S);
    box := Rect.{c.x + label_w, y + 3 * S, min(c.w - label_w, 300 * S), 28 * S};
    pick := desk_dropdown(box, CRT_PRESET_TITLES, nat.crt, hash_id("crt", hash_id("native")));
    if pick >= 0 && pick != nat.crt { nat.crt = cast(s32) pick; save_settings(); }
    about := Text_Style.{font = .BOLD, size = 12 * S, color = Desk.ink_dim};
    about_text := CRT_PRESET_ABOUT[nat.crt];
    def := crt_default_look(nat.crt);
    if crt_look_differs(*crt_looks[nat.crt], *def)  about_text = tprint("Adjusted in Control Panel. %", about_text);
    draw_text(ellipsize_middle(about_text, c.w - label_w, about), c.x + label_w, y + 37 * S, about);
    y += 66 * S;

    // Controls, as keycaps.
    desk_heading("CONTROLS", c.x, y + 7 * S);
    KEYS :: struct { key: string; what: string; }.[
        .{"Arrows", "Move"}, .{"C", "Confirm"}, .{"X", "Back"}, .{"Enter", "Start"},
        .{"F11", "Fullscreen"}, .{"F4", "CRT filter"}, .{"Esc", "Settings"},
    ];
    x := c.x + label_w;
    right := c.x + c.w;
    key_style := Text_Style.{font = .HEAVY, size = 12 * S};
    what_style := Text_Style.{font = .BOLD, size = 13 * S};
    for KEYS {
        w := max(28 * S, text_width(it.key, key_style) + 16 * S) + 7 * S + text_width(it.what, what_style);
        if x + w > right && x > c.x + label_w { x = c.x + label_w; y += 34 * S; }
        x += draw_keycap(x, y, it.key, it.what) + 16 * S;
    }
    y += 34 * S;
    draw_text("Gamepads work too: Xbox, DualShock 4, DualSense, Switch Pro.", c.x + label_w, y, Text_Style.{font = .BOLD, size = 12.5 * S, color = Desk.ink_dim});
    y += 32 * S;

    bw := min(300 * S, c.w);
    play := Rect.{c.x + (c.w - bw) / 2, y, bw, 50 * S};
    if button("Play ♥", play, .GEL, "native")  start_play();
    if !ui.focus_visible  ui.focus_id = hash_id("Play ♥", hash_id("native"));
    if !ui.hand_target_set { ui.hand_target = play; ui.hand_target_set = true; }
    y += 68 * S;

    // Smaller actions.
    small := Text_Style.{font = .BOLD, size = 13 * S};
    actions :: struct { label: string; action: Desk_Action; }.[
        .{CHANGE_TRANSLATION, .TRANSLATION_PANEL}, .{"Manage memory card", .CARD},
        .{"Saves folder", .SAVES}, .{"Rebuild", .REBUILD},
    ];
    gap := 10 * S;
    total := (actions.count - 1) * gap;
    for actions  total += text_width(it.label, small);
    padding := min(28 * S, (c.w - total) / actions.count);
    total += padding * actions.count;
    x = c.x + (c.w - total) / 2;
    for actions {
        w := text_width(it.label, small) + padding;
        if button(it.label, .{x, y, w, 30 * S}, .GEL_SMALL, "native-actions")  desk_do(it.action);
        x += w + gap;
    }
    y += 42 * S;
    if nat.note.count {
        draw_text_centered(nat.note, c.x + c.w / 2, y, Text_Style.{font = .BOLD, size = 12.5 * S, color = Desk.green});
        y += 22 * S;
    }
    #if LAUNCHER_DEBUG_BUILD {
        // Developers only: the game's native code is unoptimized in this exe.
        warning := "Debug build of the launcher: the game will run slowly. Build it without \"- debug\" to play.";
        draw_text_centered(warning, c.x + c.w / 2, y, Text_Style.{font = .BOLD, size = 12.5 * S, color = rgb(0xB06A00)});
        y += 22 * S;
    }
    return y - c.y;
}

native_screen_playing :: (c: Rect) -> float {
    S := ui_scale();
    y := c.y;
    cx := c.x + c.w / 2;
    label := "NOW PLAYING";
    heading := Text_Style.{font = .HEAVY, size = 12 * S, color = Desk.aqua_dark, tracking = 2.4 * S};
    draw_text_centered(label, cx, y, heading);
    blink := ifx reduced_motion then 1.0 else 0.5 + 0.5 * sin(ui.time * 4);
    draw_circle(cx - text_width(label, heading) / 2 - 12 * S, y + 9 * S, 4 * S, rgb(0xE8445E, 0.4 + 0.6 * blink));
    y += 26 * S;
    draw_heartbeat(.{c.x + c.w * 0.08, y, c.w * 0.84, 84 * S});
    y += 100 * S;
    draw_text_centered("The game is running", cx, y, Text_Style.{font = .HEAVY, size = 22 * S, color = Desk.ink});
    y += 34 * S;
    minutes := ifx nat.play then cast(s64) (task_age(nat.play) / 60) else 0;
    line := ifx minutes < 1 then "in its own window. Have fun!" else tprint("in its own window, for % minute%.", minutes, ifx minutes == 1 then "" else "s");
    draw_text_centered(line, cx, y, Text_Style.{font = .BOLD, size = 14 * S, color = Desk.ink_soft});
    y += 30 * S;
    draw_text_centered("Esc in the game opens its settings, where you can quit. Saves are written as you go.", cx, y, Text_Style.{font = .BOLD, size = 12 * S, color = Desk.ink_dim});
    y += 26 * S;
    return y - c.y;
}

native_screen_failed :: (c: Rect) -> float {
    S := ui_scale();
    y := c.y;
    y += error_banner(.{c.x, y, c.w, 0}, nat.result_title, nat.result_error) + 22 * S;
    bw := 180 * S;
    cx := c.x + c.w / 2;
    again := Rect.{cx - bw - 7 * S, y, bw, 44 * S};
    back := Rect.{cx + 7 * S, y + 6 * S, bw, 32 * S};
    if button("Try again", again, .GEL, "native-failed") {
        if nat.state == .CURRENT  start_play(); else start_build();
    }
    if !ui.focus_visible  ui.focus_id = hash_id("Try again", hash_id("native-failed"));
    if button("Back", back, .GEL_SMALL, "native-failed")  native_escape();
    y += 60 * S;
    return y - c.y;
}
