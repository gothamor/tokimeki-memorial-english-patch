// The game's window on Linux: game_window.jai's procedures, on X11
// (linux/game_x11.jai) or Wayland (linux/game_wayland.jai), chosen when the
// window is made: Wayland when WAYLAND_DISPLAY is set and its libraries
// load, else X11; TOKI_VIDEO=x11 or wayland picks one. Both are opened with
// dlopen, as the launcher's are (docs/native-app.md "On Linux"). The
// presenter (render/present_vulkan.jai) draws into it with Vulkan; the
// keyboard is the first controller and the mouse can be a PlayStation
// Mouse, as on the other systems; the gamepads are input.jai's (evdev).
//
// Keys are the player's (settings.jai), as Windows virtual-key codes by
// position (linux_keys.jai), so settings.ini means the same everywhere.
// F11: fullscreen. F4/F5: the CRT display's TV and white (Shift+F4 its
// curvature). F10: a screenshot into --screenshots DIR. Esc: Game
// Properties (overlay_vulkan.jai takes every event first while it's open).
//
// Sizes: width/height are the window's pixels (the swapchain's); the
// player's window size in settings.ini is in logical pixels (at 96 DPI),
// so a 2x display shows the same size as a standard one, as on the Mac.

MOUSE_LEFT  :: 0x08;
MOUSE_RIGHT :: 0x04;

Game_Window :: struct {
    hwnd:        *void;      // the window (non-null once made: points at game_window)
    width, height: s32;      // the window in pixels
    resized:     bool;
    fullscreen:  bool;

    // The mouse (the window thread writes, the game thread reads).
    mouse_x, mouse_y: s32;   // the pointer, window pixels from the top left
    mouse_buttons: u8;       // MOUSE_LEFT | MOUSE_RIGHT held
    mouse_mode:  bool;       // the first port is a PlayStation Mouse
    mouse_travel: s32;       // the pointer's movement (pixels) while the port is a pad

    // Linux
    backend:     enum u8 { NONE; X11; WAYLAND; };
    x_display:   *void;      // Display* (X11)
    x_window:    u64;
    x_visual:    u64;
    wl_display:  *void;      // wl_display* (Wayland)
    wl_surface:  *void;
    dpi:         u32 = 96;   // the window's scale as a DPI
    maximized:   bool;
    occluded:    bool;       // minimized, hidden or on no output: presenting would block
    inside:      bool;       // the pointer is over the window
    focused:     bool;
}

game_window: Game_Window;

// The launcher comes to the front by itself when the game ends (it asks
// the window system with its own last input).
game_allow_foreground :: () {}

mouse_mode_off :: () {
    game_window.mouse_travel = 0;
    if !game_window.mouse_mode  return;
    game_window.mouse_mode = false;
    print("The first controller is a pad again\n");
}

mouse_mode_on :: () {
    if !game_settings.mouse || game_window.mouse_mode  return;
    game_window.mouse_mode = true;
    print("The mouse is now the first controller (a PlayStation Mouse)\n");
}

game_window_create :: (title: string) -> bool {
    gw_context = context;
    want := env("TOKI_VIDEO");
    wayland_display := getenv("WAYLAND_DISPLAY");
    problem: string;
    ok := false;
    if want != "x11" && (want == "wayland" || (wayland_display && wayland_display[0])) {
        ok, problem = gwl_create(title);
        if ok  game_window.backend = .WAYLAND;
        else if want == "wayland" { print("Wayland: %\n", problem); return false; }
        else print("Wayland isn't usable (%); trying X11\n", problem);
    }
    if !ok {
        ok, problem = gx_create(title);
        if !ok { print("X11: %\n", problem); return false; }
        game_window.backend = .X11;
    }
    game_window.hwnd = *game_window;
    game_window.resized = true;
    if !runtime.screen.hidden  gw_show();
    if game_settings.fullscreen && !runtime.screen.hidden  toggle_fullscreen(save = false);
    print("Window: %x% pixels (% DPI) on %\n", game_window.width, game_window.height, game_window.dpi,
          ifx game_window.backend == .WAYLAND then "Wayland" else "X11");
    return true;
}

// Handle pending events; returns false when the game should end. On
// Wayland it waits (a few ms) for the compositor while the last frame
// hasn't been shown, so a hidden window doesn't spin the loop.
game_window_pump :: () -> bool {
    if game_window.backend == {
      case .X11;     gx_pump();
      case .WAYLAND; gwl_pump();
    }
    input_poll();   // the gamepads (evdev)
    update_cursor();
    save_size_when_settled();
    // TOKI_WINDOW_SHOT_FRAME=N (development): the window's picture once the
    // game reaches frame N, into --screenshots DIR (window_N.png).
    // TOKI_WINDOW_SHOT_WITH=menu opens the Esc window at frame N (the game
    // pauses), =notify shows a notification; the picture is taken 0.5 s on.
    if !gw_shot_taken && runtime.screenshot_dir {
        at := env("TOKI_WINDOW_SHOT_FRAME");
        if at.count && runtime.libetc.vblanks >= cast(u32) string_to_int(at) {
            now := seconds_since_init();
            if !gw_shot_start {
                gw_shot_start = now;
                with := env("TOKI_WINDOW_SHOT_WITH");
                if with == "menu"    overlay_open_menu();
                if with == "notify"  game_notify("TV", CRT_PRESET_TITLES[cast(s64) crt_preset]);
            }
            if now - gw_shot_start >= 0.5 || !env("TOKI_WINDOW_SHOT_WITH").count {
                gw_shot_taken = true;
                name := tprint("%/window_%.png", runtime.screenshot_dir, at);
                if save_window_picture(name)  print("Saved the window's picture: %\n", name);
            }
        }
    }
    return !runtime.screen.quit;
}

// Fullscreen (the window manager's or compositor's); the backend calls
// gw_fullscreen_changed when it's done. Kept for the next start.
toggle_fullscreen :: (save := true) {
    gw_save_fullscreen = save;
    on := !game_window.fullscreen;
    if game_window.backend == {
      case .X11;     gx_set_fullscreen(on);
      case .WAYLAND; gwl_set_fullscreen(on);
    }
}

// The window at N times 240 logical pixels (4:3), fitted to the monitor.
// Not while fullscreen or maximized.
game_window_set_scale :: (scale: s32) {
    if scale <= 0 || game_window.fullscreen || game_window.maximized  return;
    h := 240 * scale;
    w := h * 4 / 3;
    gw_programmatic_until = seconds_since_init() + 1;
    if game_window.backend == {
      case .X11;     gx_set_logical_size(w, h);
      case .WAYLAND; gwl_set_logical_size(w, h);
    }
    print("Window: % times 240 lines\n", scale);
}

// The window's DPI (the Esc window's scale: game_menu.jai).
game_window_dpi :: () -> u32 { return game_window.dpi; }

// The refresh rate of the display the window is on (display_output_linux.jai), 0 if unknown.
game_window_refresh_hz :: () -> float64 {
    if game_window.backend == {
      case .X11;     return gx_refresh_hz();
      case .WAYLAND; return gwl_refresh_hz();
    }
    return 0;
}

// The mouse where it is, in window pixels (the Esc window, on opening).
game_window_mouse :: () -> x: float, y: float, inside: bool {
    if !game_window.inside  return -10000, -10000, false;
    return cast(float) game_window.mouse_x, cast(float) game_window.mouse_y, true;
}

// --- For the backends ---

// The window's size in pixels and its DPI changed.
gw_resized :: (w: s32, h: s32, dpi: u32) {
    if w <= 0 || h <= 0  return;
    if w == game_window.width && h == game_window.height && dpi == game_window.dpi  return;
    game_window.width, game_window.height = w, h;
    game_window.dpi = dpi;
    game_window.resized = true;
    gw_size_changed_at = seconds_since_init();
}

gw_fullscreen_changed :: (on: bool) {
    if on == game_window.fullscreen  return;
    game_window.fullscreen = on;
    game_window.resized = true;
    gw_programmatic_until = seconds_since_init() + 1;
    print("Fullscreen: % (%x%)\n", ifx on then "on" else "off", game_window.width, game_window.height);
    if gw_save_fullscreen && game_settings.fullscreen != on {
        game_settings.fullscreen = on;
        game_settings_save();
    }
    gw_save_fullscreen = true;
}

gw_close_requested :: () { overlay_quit_game(); }   // the runtime ends the process once the cards are written

// The modifier keys as the window system says they are.
gw_set_modifiers :: (shift: bool, ctrl: bool, alt: bool) {
    gw_shift, gw_ctrl, gw_alt = shift, ctrl, alt;
}

// A key went down. `position` is the key's code by position (the game's
// and the hotkeys'), `layout` the same with letters as the layout types
// them (the Esc window's shortcuts), `text` what it types (UTF-8).
gw_key_down :: (position: u32, layout: u32, repeat: bool, text: string) {
    e := make_event(.KEY_DOWN);
    e.vk = layout;
    e.repeat = repeat;
    set_text(*e, text);
    if overlay_event(*e)  return;   // Esc, and every key while its window is open
    vk := position;
    if vk == {
      case 0x7A;   // F11
        if !repeat  toggle_fullscreen();
        return;
      case 0x73;   // F4: the next TV, Shift+F4 its curvature
        if !repeat { if gw_shift  present_toggle_curvature(); else present_next_crt(); }
        return;
      case 0x74;   // F5: its colour temperature
        if !repeat  present_next_white();
        return;
      case 0x79;   // F10: a screenshot
        if !repeat  screenshot();
        return;
    }
    key_down(vk, repeat);
}

gw_key_up :: (position: u32, layout: u32) {
    e := make_event(.KEY_UP);
    e.vk = layout;
    if overlay_event(*e)  return;
    key_up(position);
}

// Text the input method made (no key of its own).
gw_text :: (text: string) {
    if !text.count  return;
    e := make_event(.TEXT);
    set_text(*e, text);
    overlay_event(*e);
}

gw_mouse_move :: (x: s32, y: s32) {
    // (The first position after entering isn't a move: the window may
    // have appeared under the pointer.)
    moved := ifx game_window.inside then iabs(x - game_window.mouse_x) + iabs(y - game_window.mouse_y) else 0;
    game_window.mouse_x, game_window.mouse_y = x, y;
    game_window.inside = true;
    e := make_event(.MOUSE_MOVE);
    e.x, e.y = x, y;
    if overlay_event(*e)  return;
    // A real move, not a nudge: a twentieth of the window's height.
    if game_settings.mouse && !game_window.mouse_mode {
        game_window.mouse_travel += moved;
        if game_window.mouse_travel > max(game_window.height / 20, 8)  mouse_mode_on();
    }
}

// button: 1 left, 2 middle, 3 right.
gw_mouse_button :: (button: u8, down: bool, x: s32, y: s32) {
    game_window.mouse_x, game_window.mouse_y = x, y;
    e := make_event(ifx down then .MOUSE_DOWN else .MOUSE_UP);
    e.x, e.y = x, y;
    e.button = button;
    if overlay_event(*e) { game_window.mouse_buttons = 0; return; }
    bit: u8 = ifx button == 1 then cast(u8) MOUSE_LEFT else ifx button == 3 then cast(u8) MOUSE_RIGHT else 0;
    if !bit  return;
    if down {
        if !game_settings.mouse  return;
        mouse_mode_on();
        game_window.mouse_buttons |= bit;
    } else {
        game_window.mouse_buttons &= ~bit;
    }
}

// Notches, up positive (only the Esc window scrolls).
gw_wheel :: (notches: float) {
    e := make_event(.WHEEL);
    e.wheel = notches;
    overlay_event(*e);
}

gw_mouse_leave :: () {
    game_window.inside = false;
    e := make_event(.LEAVE);
    overlay_event(*e);
}

gw_focus :: (focused: bool) {
    game_window.focused = focused;
    if focused  return;
    e := make_event(.FOCUS_OUT);
    overlay_event(*e);
    input_release_all();
    game_window.mouse_buttons = 0;
}

#scope_file

gw_context:  #Context;
gw_shot_start: float64;   // TOKI_WINDOW_SHOT_WITH: when it was shown
gw_shot_taken: bool;
gw_save_fullscreen := true;
gw_shift, gw_ctrl, gw_alt: bool;
gw_cursor_shown: string = "?";   // the cursor last set ("" hidden)
gw_size_changed_at: float64;
gw_programmatic_until: float64;  // a size change before then is the program's, not the player's

gw_show :: () {
    if game_window.backend == {
      case .X11;     gx_show();
      case .WAYLAND; gwl_show();
    }
}

make_event :: (kind: Os_Event_Kind) -> Os_Event {
    e: Os_Event;
    e.kind = kind;
    e.shift, e.ctrl, e.alt = gw_shift, gw_ctrl, gw_alt;
    e.x, e.y = game_window.mouse_x, game_window.mouse_y;
    return e;
}

set_text :: (e: *Os_Event, text: string) {
    n := min(text.count, e.text.count);
    // Whole characters only.
    while n > 0 && n < text.count && (text[n] & 0xC0) == 0x80  n -= 1;
    memcpy(e.text.data, text.data, n);
    e.text_count = cast(s32) n;
}

keyboard_update :: () {
    b: u16;
    for down, vk: controllers.keys_down  if down  b |= key_buttons(cast(u32) vk);
    controllers.keyboard = b;
}

// A key the game (or a hotkey) may use went down.
key_down :: (vk: u32, repeat: bool) {
    if vk == 0 || vk >= 256  return;
    hotkey := hotkey_of(vk);
    if hotkey >= 0 {
        controllers.keys_down[vk] = true;
        if !repeat  hotkey_pressed(cast(Hotkey) hotkey);
        return;
    }
    pressed := key_buttons(vk);
    if pressed {
        controllers.keys_down[vk] = true;
        keyboard_update();
        controllers.keyboard_tapped |= pressed;
        mouse_mode_off();
    }
}

key_up :: (vk: u32) {
    if vk == 0 || vk >= 256 || !controllers.keys_down[vk]  return;
    controllers.keys_down[vk] = false;
    keyboard_update();
}

screenshot :: () {
    if !runtime.screenshot_dir  return;
    runtime.screenshot_count += 1;
    lock(*runtime.screen.lock);
    name := tprint("shot_%.png", formatInt(runtime.screenshot_count, minimum_digits = 4));
    // TOKI_BEAM_SHOTS=1 (development): each refresh of the beam simulator;
    // TOKI_WINDOW_SHOTS=1: the window as it's shown.
    if env("TOKI_BEAM_SHOTS") == "1" && beam_wanted() {
        print("Saved % beam refreshes\n", save_beam_pictures(runtime.screenshot_dir, cast(float) pacing.beam_fph));
    } else if env("TOKI_WINDOW_SHOTS") == "1" { if save_window_picture(tprint("%/%", runtime.screenshot_dir, name))  print("Saved the window's picture: %\n", name); }
    else save_screenshot(tprint("%/%", runtime.screenshot_dir, name));
    unlock(*runtime.screen.lock);
    game_notify("Screenshot", name);
}

// The game draws its own pointer while the mouse is its controller: the
// system's is hidden over the window then. While the Esc window is open,
// the one it asks for (a CSS cursor name: "default", "text", "pointer"...).
update_cursor :: () {
    want := "default";
    if overlay_menu_open() {
        name := cast(*u8) overlay_cursor();
        if name  want = to_string(name);
    } else if game_window.mouse_mode && game_window.inside {
        want = "";
    }
    if want == gw_cursor_shown  return;
    gw_cursor_shown = want;
    if game_window.backend == {
      case .X11;     gx_set_cursor(want);
      case .WAYLAND; gwl_set_cursor(want);
    }
}

// A size the player gave the window by hand is its size next time (in
// logical pixels), once it has settled.
save_size_when_settled :: () {
    if !gw_size_changed_at  return;
    now := seconds_since_init();
    if now - gw_size_changed_at < 0.7  return;
    changed_at := gw_size_changed_at;
    gw_size_changed_at = 0;
    if changed_at < gw_programmatic_until || game_window.fullscreen || game_window.maximized || runtime.screen.hidden  return;
    w := cast(s32) (cast(s64) game_window.width * 96 / game_window.dpi);
    h := cast(s32) (cast(s64) game_window.height * 96 / game_window.dpi);
    if w > 0 && h > 0 && (w != game_settings.window_w || h != game_settings.window_h) {
        game_settings.window_w = w;
        game_settings.window_h = h;
        game_settings_save();
    }
}

#scope_export

// The window's first size in logical pixels: N times 240 lines, or the
// size it had last time, or 4:3 at three times the PlayStation's height;
// fitted to the monitor's work area (logical).
gw_first_size :: (work_w: s64, work_h: s64) -> s32, s32 {
    gs := *game_settings;
    h: float64 = 720;
    w := h * 4 / 3;
    if gs.window_scale > 0 { h = 240.0 * gs.window_scale; w = h * 4 / 3; }
    else if gs.window_w > 0 && gs.window_h > 0 { w = cast(float64) gs.window_w; h = cast(float64) gs.window_h; }
    if work_w > 0 && work_h > 0 {
        max_h := work_h * 0.9;
        max_w := work_w * 0.95;
        if h > max_h { w = w * max_h / h; h = max_h; }
        if w > max_w { h = h * max_w / w; w = max_w; }
    }
    return cast(s32) w, cast(s32) h;
}
