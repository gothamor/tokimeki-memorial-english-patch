// The game's window (Windows): a resizable window the presenter draws
// into, the keyboard as the first controller, the mouse as a PlayStation
// Mouse, and Raw Input from gamepads (input/input.jai). Runs on the main
// thread; the game runs on its own.
//
// Keys: the player's (settings.jai, Control Panel ▸ Game ▸ Controls); by
// default the Japanese convention, as the test harness: C = Circle
// confirms, X = Cross goes back, arrows D-pad, S Square, D Triangle, Enter
// Start, Backspace Select, Q L1, W R1, E L2, R R2. F11 or Alt+Enter:
// fullscreen. Esc: Game Properties over the game (render/overlay.jai,
// app/src/ui/desk/game_menu.jai; it pauses the game and takes the keys
// and the mouse while it's open). F4: the next TV
// (the CRT display), Shift+F4 its curvature, F5 its colour temperature;
// each shows a notification. The window's size and fullscreen are kept
// for the next start (--settings).
//
// The mouse (game.mouse): moving it over the window or clicking turns the
// first controller port into a PlayStation Mouse, which the game supports
// (it reads the port's type; game-internals §6c, "The PlayStation Mouse");
// a key or a gamepad button turns it back into a pad. The game's pointer
// then follows the PC's (display.jai, update_pads), whose arrow is hidden
// over the window; left click is the mouse's left button (○), right click
// its right (×).

#scope_file
user32_game :: #system_library "user32";
GetDpiForWindow_ :: (hwnd: HWND) -> u32 #foreign user32_game "GetDpiForWindow";
SetProcessDpiAwarenessContext_ :: (value: *void) -> BOOL #foreign user32_game "SetProcessDpiAwarenessContext";
GetWindowLongPtrW :: (hwnd: HWND, index: s32) -> s64 #foreign user32_game;
SetForegroundWindow :: (hwnd: HWND) -> BOOL #foreign user32_game;
AllowSetForegroundWindow_ :: (pid: u32) -> BOOL #foreign user32_game "AllowSetForegroundWindow";
GetKeyState_ :: (vk: s32) -> s16 #foreign user32_game "GetKeyState";
SetCapture_ :: (hwnd: HWND) -> HWND #foreign user32_game "SetCapture";
IsZoomed_ :: (hwnd: HWND) -> BOOL #foreign user32_game "IsZoomed";
GetWindowPlacement_ :: (hwnd: HWND, placement: *Window_Placement) -> BOOL #foreign user32_game "GetWindowPlacement";
SetWindowPlacement_ :: (hwnd: HWND, placement: *Window_Placement) -> BOOL #foreign user32_game "SetWindowPlacement";
WM_DPICHANGED_    :: 0x02E0;
WM_EXITSIZEMOVE_  :: 0x0232;
WM_LBUTTONDOWN_   :: 0x0201;
WM_LBUTTONUP_     :: 0x0202;
WM_RBUTTONDOWN_   :: 0x0204;
WM_RBUTTONUP_     :: 0x0205;
#scope_export

Window_Placement :: struct {   // WINDOWPLACEMENT
    length, flags, show_cmd: u32;
    min_position, max_position: POINT;
    normal_position: RECT;
}

// The PlayStation Mouse's buttons, as its report has them (active low).
MOUSE_LEFT  :: 0x08;
MOUSE_RIGHT :: 0x04;

// Ending: the game is in front, and Windows only lets the process in front
// hand the foreground on. Allowing it lets the launcher (which started the
// game) come back to the front by itself, without tricks.
game_allow_foreground :: () { AllowSetForegroundWindow_(0xFFFF_FFFF); }   // ASFW_ANY

Game_Window :: struct {
    hwnd:        HWND;
    width, height: s32;
    resized:     bool;
    fullscreen:  bool;
    saved_style: s64;
    saved_place: Window_Placement;

    // The mouse (the window thread writes, the game thread reads).
    mouse_x, mouse_y: s32;   // the pointer, client pixels
    mouse_buttons: u8;       // MOUSE_LEFT | MOUSE_RIGHT held
    mouse_mode:  bool;       // the first port is a PlayStation Mouse
    mouse_travel: s32;       // the pointer's movement (pixels) while the port is a pad
}

game_window: Game_Window;

// The first port goes back to a pad (a key or a gamepad button was used).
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
    SetProcessDpiAwarenessContext_(cast(*void) -4);   // per-monitor aware v2
    instance := GetModuleHandleW(null);
    class_name := utf8_to_wide("TokimekiNativeWindow");
    wc: WNDCLASSEXW;
    wc.cbSize = size_of(WNDCLASSEXW);
    wc.lpfnWndProc = xx game_window_proc;
    wc.hInstance = instance;
    wc.hCursor = LoadCursorW(null, xx IDC_ARROW);
    wc.hbrBackground = GetStockObject(BLACK_BRUSH);
    wc.lpszClassName = class_name;
    if !RegisterClassExW(*wc)  return false;

    style: u32 = WS_OVERLAPPEDWINDOW;
    hwnd := CreateWindowExW(0, class_name, utf8_to_wide(title), style,
                            xx CW_USEDEFAULT, xx CW_USEDEFAULT, 100, 100, null, null, instance, null);
    if !hwnd  return false;
    game_window.hwnd = hwnd;

    // 4:3 at three times the PlayStation's height (in logical pixels), or
    // the player's size: N times 240 lines, or the size it had last time;
    // fitted to the monitor's work area.
    dpi := GetDpiForWindow_(hwnd);
    if !dpi  dpi = 96;
    ch := 720 * cast(s32) dpi / 96;
    cw := ch * 4 / 3;
    gs := *game_settings;
    if gs.window_scale > 0 { ch = 240 * gs.window_scale; cw = ch * 4 / 3; }
    else if gs.window_w > 0 && gs.window_h > 0 { cw = gs.window_w; ch = gs.window_h; }
    mi: MONITORINFO;
    mi.cbSize = size_of(MONITORINFO);
    GetMonitorInfoW(MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST), *mi);
    work := mi.rcWork;
    max_h := (work.bottom - work.top) * 9 / 10;
    max_w := (work.right - work.left) * 95 / 100;
    if ch > max_h { cw = cw * max_h / ch; ch = max_h; }
    if cw > max_w { ch = ch * max_w / cw; cw = max_w; }
    r := RECT.{0, 0, cw, ch};
    AdjustWindowRectEx(*r, style, 0, 0);
    w := r.right - r.left; h := r.bottom - r.top;
    x := work.left + (work.right - work.left - w) / 2;
    y := work.top + (work.bottom - work.top - h) / 2;
    SetWindowPos(hwnd, null, x, y, w, h, 0x0004 /* NOZORDER */);
    rc: RECT;
    GetClientRect(hwnd, *rc);
    game_window.width = rc.right - rc.left;
    game_window.height = rc.bottom - rc.top;
    // --hidden: never shown (nor brought to the front), so someone working on
    // the same desktop can't disturb a test; the harness posts its keys.
    if !runtime.screen.hidden { ShowWindow(hwnd, SW_SHOW); SetForegroundWindow(hwnd); }
    if gs.fullscreen  toggle_fullscreen(save = false);
    print("Window: %x%\n", game_window.width, game_window.height);
    return true;
}

// Handle pending messages; returns false when the window is closed.
game_window_pump :: () -> bool {
    msg: MSG;
    while PeekMessageW(*msg, null, 0, 0, PM_REMOVE) {
        if msg.message == WM_QUIT  return false;
        TranslateMessage(*msg);
        DispatchMessageW(*msg);
    }
    return !runtime.screen.quit;
}

// Borderless fullscreen on the window's monitor, and back to the window as
// it was (its place, its size, maximized or not). Kept for the next start.
toggle_fullscreen :: (save := true) {
    w := *game_window;
    if !w.fullscreen {
        w.saved_style = GetWindowLongPtrW(w.hwnd, GWL_STYLE);
        w.saved_place.length = size_of(Window_Placement);
        GetWindowPlacement_(w.hwnd, *w.saved_place);
        mi: MONITORINFO;
        mi.cbSize = size_of(MONITORINFO);
        GetMonitorInfoW(MonitorFromWindow(w.hwnd, MONITOR_DEFAULTTONEAREST), *mi);
        // A hidden window (--hidden) stays hidden.
        visible: u32 = ifx runtime.screen.hidden then cast(u32) 0 else WS_VISIBLE;
        SetWindowLongPtrW(w.hwnd, GWL_STYLE, cast(s64) (WS_POPUP | visible));
        m := mi.rcMonitor;
        SetWindowPos(w.hwnd, null, m.left, m.top, m.right - m.left, m.bottom - m.top, 0x0020 /* FRAMECHANGED */ | 0x0004 /* NOZORDER */);
        w.fullscreen = true;
    } else {
        SetWindowLongPtrW(w.hwnd, GWL_STYLE, w.saved_style);
        place := w.saved_place;
        if runtime.screen.hidden  place.show_cmd = 0;   // SW_HIDE
        if place.length  SetWindowPlacement_(w.hwnd, *place);
        SetWindowPos(w.hwnd, null, 0, 0, 0, 0, 0x0020 | 0x0004 | 0x0001 /* NOSIZE */ | 0x0002 /* NOMOVE */);
        w.fullscreen = false;
    }
    rc: RECT;
    GetClientRect(w.hwnd, *rc);
    w.width = rc.right - rc.left;
    w.height = rc.bottom - rc.top;
    w.resized = true;
    print("Fullscreen: % (%x%)\n", ifx w.fullscreen then "on" else "off", w.width, w.height);
    if save {
        game_settings.fullscreen = w.fullscreen;
        game_settings_save();
    }
}

// The window at N times the PlayStation's 240 lines (4:3), fitted to its
// monitor's work area, kept centred where it is. Not while fullscreen or
// maximized (it applies when the window comes back).
game_window_set_scale :: (scale: s32) {
    w := *game_window;
    if scale <= 0 || w.fullscreen || IsZoomed_(w.hwnd)  return;
    ch := 240 * scale; cw := ch * 4 / 3;
    mi: MONITORINFO;
    mi.cbSize = size_of(MONITORINFO);
    GetMonitorInfoW(MonitorFromWindow(w.hwnd, MONITOR_DEFAULTTONEAREST), *mi);
    work := mi.rcWork;
    max_h := (work.bottom - work.top) * 9 / 10;
    max_w := (work.right - work.left) * 95 / 100;
    if ch > max_h { cw = cw * max_h / ch; ch = max_h; }
    if cw > max_w { ch = ch * max_w / cw; cw = max_w; }
    style := cast(u32) GetWindowLongPtrW(w.hwnd, GWL_STYLE);
    r := RECT.{0, 0, cw, ch};
    AdjustWindowRectEx(*r, style, 0, 0);
    nw := r.right - r.left; nh := r.bottom - r.top;
    now: RECT;
    GetWindowRect(w.hwnd, *now);
    x := clamp((now.left + now.right - nw) / 2, work.left, max(work.left, work.right - nw));
    y := clamp((now.top + now.bottom - nh) / 2, work.top, max(work.top, work.bottom - nh));
    SetWindowPos(w.hwnd, null, x, y, nw, nh, 0x0004 /* NOZORDER */);
    print("Window: % times 240 lines\n", scale);
}

// The keyboard's buttons from the keys held (two keys may share a button).
keyboard_update :: () {
    b: u16;
    for down, vk: controllers.keys_down  if down  b |= key_buttons(cast(u32) vk);
    controllers.keyboard = b;
}

game_window_proc :: (hwnd: HWND, msg: u32, wparam: WPARAM, lparam: LPARAM) -> s64 #c_call {
    push_context runtime.main_ctx {
        if msg == {
          case WM_CLOSE;
            overlay_quit_game();   // (the Esc window writes what it has first)
            return 0;
          case WM_SIZE;
            game_window.width = cast(s32) (lparam & 0xFFFF);
            game_window.height = cast(s32) ((lparam >> 16) & 0xFFFF);
            game_window.resized = true;
            return 0;
          case WM_EXITSIZEMOVE_;
            // A size the player gave it by hand is its size next time
            // (Control Panel ▸ Game ▸ Window, "As I left it").
            gw := *game_window;
            if !gw.fullscreen && !IsZoomed_(hwnd) && gw.width > 0 && gw.height > 0 &&
               (gw.width != game_settings.window_w || gw.height != game_settings.window_h) {
                game_settings.window_w = gw.width;
                game_settings.window_h = gw.height;
                game_settings_save();
            }
          case WM_DPICHANGED_;
            // Moved to a monitor with another scale: Windows' suggested
            // rectangle keeps the window as large to the eye.
            if !game_window.fullscreen {
                r := cast(*RECT) lparam;
                SetWindowPos(hwnd, null, r.left, r.top, r.right - r.left, r.bottom - r.top, 0x0004 | 0x0010 /* NOACTIVATE */);
            }
            return 0;
          case WM_SETCURSOR;
            if (lparam & 0xFFFF) == 1 /* HTCLIENT */ && overlay_menu_open() {
                cursor := overlay_cursor();
                SetCursor(ifx cursor then cursor else LoadCursorW(null, xx IDC_ARROW));
                return 1;
            }
            // The game draws its own pointer while the mouse is its controller.
            if (lparam & 0xFFFF) == 1 /* HTCLIENT */ && game_window.mouse_mode && !overlay_menu_open() {
                SetCursor(null);
                return 1;
            }
          case WM_KEYDOWN; #through;
          case WM_SYSKEYDOWN;
            vk := cast(u32) wparam;
            alt := (lparam & (1 << 29)) != 0;
            if vk == 0x7A /* F11 */ || (alt && vk == 0x0D) { if !(lparam & (1 << 30))  toggle_fullscreen(); return 0; }
            repeat := (lparam & (1 << 30)) != 0;
            if vk == 0x74 /* F5 */ { if !repeat  present_next_white(); return 0; }
            if vk == 0x73 /* F4 */ && !alt {   // Alt+F4 still closes the window
                if !(lparam & (1 << 30)) {
                    if GetKeyState_(0x10 /* Shift */) < 0  present_toggle_curvature();
                    else present_next_crt();
                }
                return 0;
            }
            if vk == 0x79 /* F10 */ {   // a screenshot into --screenshots DIR (the harness's drive.ps1 "shot:")
                if !(lparam & (1 << 30)) && runtime.screenshot_dir {
                    runtime.screenshot_count += 1;
                    lock(*runtime.screen.lock);
                    name := tprint("shot_%.png", formatInt(runtime.screenshot_count, minimum_digits = 4));
                    // With the Esc window open: the window as it's shown (the game's frame alone otherwise;
                    // TOKI_WINDOW_SHOTS=1, development: always the window, with the badges and the CRT).
                    if env("TOKI_BEAM_SHOTS") == "1" && beam_wanted() {
                        print("Saved % beam refreshes\n", save_beam_pictures(runtime.screenshot_dir, cast(float) pacing.beam_fph));
                    } else if overlay_menu_open() || env("TOKI_WINDOW_SHOTS") == "1" { if save_window_picture(tprint("%/%", runtime.screenshot_dir, name))  print("Saved the window's picture: %\n", name); }
                    else save_screenshot(tprint("%/%", runtime.screenshot_dir, name));
                    unlock(*runtime.screen.lock);
                    game_notify("Screenshot", name);
                }
                return 0;
            }
            if overlay_message(hwnd, msg, wparam, lparam)  return 0;   // Esc, and every key while its window is open
            if overlay_menu_open()  return DefWindowProcW(hwnd, msg, wparam, lparam);   // Alt's own keys
            // The PC's own keys (Controls ▸ Hotkeys): fast-forward is read
            // while held (settings.jai, fast_forward_input), the others act
            // once per press.
            hotkey := hotkey_of(vk);
            if hotkey >= 0 && vk < 256 {
                controllers.keys_down[vk] = true;
                if !repeat  hotkey_pressed(cast(Hotkey) hotkey);
                return 0;
            }
            pressed := key_buttons(vk);
            if pressed && vk < 256 {
                controllers.keys_down[vk] = true;
                keyboard_update();
                controllers.keyboard_tapped |= pressed;
                mouse_mode_off();
            }
            if msg == WM_KEYDOWN  return 0;
          case WM_KEYUP; #through;
          case WM_SYSKEYUP;
            if overlay_menu_open() && overlay_message(hwnd, msg, wparam, lparam)  return 0;
            vk := cast(u32) wparam;
            if vk < 256 && controllers.keys_down[vk] {
                controllers.keys_down[vk] = false;
                keyboard_update();
            }
            if msg == WM_KEYUP  return 0;
          case 0x0102; #through;   // WM_CHAR: typing in the Esc window
          case 0x0106; #through;   // WM_SYSCHAR
          case 0x020A; #through;   // WM_MOUSEWHEEL
          case 0x02A3; #through;   // WM_MOUSELEAVE
          case 0x0215;             // WM_CAPTURECHANGED
            if overlay_menu_open() && overlay_message(hwnd, msg, wparam, lparam)  return 0;
          case WM_KILLFOCUS;
            if overlay_menu_open()  overlay_message(hwnd, msg, wparam, lparam);
            input_release_all();
            game_window.mouse_buttons = 0;
          case 0x0200;   // WM_MOUSEMOVE
            x := cast(s32) cast(s16) (lparam & 0xFFFF);
            y := cast(s32) cast(s16) ((lparam >> 16) & 0xFFFF);
            moved := iabs(x - game_window.mouse_x) + iabs(y - game_window.mouse_y);
            game_window.mouse_x = x;
            game_window.mouse_y = y;
            if overlay_message(hwnd, msg, wparam, lparam)  return 0;
            // A real move, not a nudge: a twentieth of the window's height.
            if game_settings.mouse && !game_window.mouse_mode {
                game_window.mouse_travel += moved;
                if game_window.mouse_travel > max(game_window.height / 20, 8)  mouse_mode_on();
            }
            return 0;
          case WM_LBUTTONDOWN_; #through;
          case WM_RBUTTONDOWN_;
            x := cast(s32) cast(s16) (lparam & 0xFFFF);
            y := cast(s32) cast(s16) ((lparam >> 16) & 0xFFFF);
            if overlay_message(hwnd, msg, wparam, lparam)  return 0;
            if game_settings.mouse {
                game_window.mouse_x = x;
                game_window.mouse_y = y;
                mouse_mode_on();
                game_window.mouse_buttons |= cast(u8) ifx msg == WM_LBUTTONDOWN_ then MOUSE_LEFT else MOUSE_RIGHT;
                SetCapture_(hwnd);   // the release comes back even outside the window
            }
            return 0;
          case WM_LBUTTONUP_; #through;
          case WM_RBUTTONUP_;
            if overlay_message(hwnd, msg, wparam, lparam)  return 0;
            game_window.mouse_buttons &= ~cast(u8) (ifx msg == WM_LBUTTONUP_ then MOUSE_LEFT else MOUSE_RIGHT);
            if !game_window.mouse_buttons  ReleaseCapture();
            return 0;
          case 0x00FF;   // WM_INPUT
            input_raw(lparam);
          case 0x00FE;   // WM_INPUT_DEVICE_CHANGE
            input_device_change(wparam, lparam);
            return 0;
        }
    }
    return DefWindowProcW(hwnd, msg, wparam, lparam);
}
